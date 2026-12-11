//! The coordinator's journal (step 6): one append-only file per plan in the
//! updater's own state directory, outside anything a rollback restores (for
//! Compose, a volume only the updater mounts). Every state is flushed to disk
//! before the updater acts on it, so after a crash or a kill the next run
//! finds the plan and reconciles it instead of starting a second one.
//!
//! Each line is one JSON record. The first holds the plan, its digest and
//! what to put back on a rollback; the others hold a state and a note. A
//! last line cut short by a crash is ignored; any other unreadable line, or
//! a record of a newer format, stops the updater.

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use pirc_release_info::Timestamp;
use pirc_update_plan::{FORMAT, Plan, State};
use serde_json::{Value, json};

/// Where the journal lives unless `PIRC_UPDATER_STATE_DIR` says otherwise.
pub const DEFAULT_STATE_DIR: &str = "/var/lib/pirc/updater";

pub struct Journal {
    dir: PathBuf,
}

/// One plan and the states recorded for it.
#[derive(Debug)]
pub struct Entry {
    path: PathBuf,
    pub plan: Plan,
    /// The previous-images file as it was before the plan, to put back if
    /// the plan is rolled back (none: there was no such file).
    pub keep: Option<String>,
    pub state: State,
    seq: u64,
}

pub fn now() -> Timestamp {
    let seconds = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |elapsed| elapsed.as_secs());
    Timestamp::from_unix(i64::try_from(seconds).unwrap_or(i64::MAX))
}

/// A new plan ID: `upd_` and 32 random hex digits.
pub fn new_id() -> Result<String, String> {
    let mut bytes = [0u8; 16];
    File::open("/dev/urandom")
        .and_then(|mut random| random.read_exact(&mut bytes))
        .map_err(|error| format!("cannot read random bytes: {error}"))?;
    Ok(bytes.iter().fold("upd_".to_owned(), |mut id, byte| {
        id.push_str(&format!("{byte:02x}"));
        id
    }))
}

impl Journal {
    pub fn open(state_dir: &Path) -> Result<Self, String> {
        let dir = state_dir.join("journal");
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&dir)
            .map_err(|error| format!("cannot create {}: {error}", dir.display()))?;
        Ok(Self { dir })
    }

    /// Records a new plan in `preparing`. Refused while another plan is
    /// active.
    pub fn begin(&self, plan: Plan, keep: Option<String>) -> Result<Entry, String> {
        if let Some(active) = self.active()? {
            return Err(format!(
                "plan {} is still {}: one plan at a time",
                active.plan.id, active.state
            ));
        }
        let path = self.dir.join(format!("{}.jsonl", plan.id));
        let record = json!({
            "format": FORMAT,
            "seq": 1,
            "at": now().to_rfc3339(),
            "state": State::Preparing,
            "plan": plan,
            "digest": plan.digest(),
            "keep": keep,
        });
        let mut file = OpenOptions::new()
            .create_new(true)
            .append(true)
            .mode(0o600)
            .open(&path)
            .map_err(|error| format!("cannot create {}: {error}", path.display()))?;
        write_line(&mut file, &record, &path)?;
        File::open(&self.dir)
            .and_then(|dir| dir.sync_all())
            .map_err(|error| format!("cannot flush {}: {error}", self.dir.display()))?;
        Ok(Entry {
            path,
            plan,
            keep,
            state: State::Preparing,
            seq: 1,
        })
    }

    fn entries(&self) -> Result<Vec<(SystemTime, Entry)>, String> {
        let mut entries = Vec::new();
        let listing = fs::read_dir(&self.dir)
            .map_err(|error| format!("cannot read {}: {error}", self.dir.display()))?;
        for item in listing {
            let path = item
                .map_err(|error| format!("cannot read {}: {error}", self.dir.display()))?
                .path();
            if path.extension().and_then(|ext| ext.to_str()) != Some("jsonl") {
                continue;
            }
            let modified = fs::metadata(&path)
                .and_then(|metadata| metadata.modified())
                .unwrap_or(UNIX_EPOCH);
            entries.push((modified, Entry::read(&path)?));
        }
        entries.sort_by_key(|(modified, _)| *modified);
        Ok(entries)
    }

    /// The plan that is not over, if any. More than one is a damaged
    /// journal and stops the updater.
    pub fn active(&self) -> Result<Option<Entry>, String> {
        let mut active: Vec<Entry> = self
            .entries()?
            .into_iter()
            .map(|(_, entry)| entry)
            .filter(|entry| !entry.state.is_final())
            .collect();
        match active.len() {
            0 | 1 => Ok(active.pop()),
            _ => Err(format!(
                "the journal in {} has more than one unfinished plan",
                self.dir.display()
            )),
        }
    }

    /// The plan recorded last.
    pub fn last(&self) -> Result<Option<Entry>, String> {
        Ok(self.entries()?.pop().map(|(_, entry)| entry))
    }
}

impl Entry {
    fn read(path: &Path) -> Result<Self, String> {
        let name = path.display();
        let text =
            fs::read_to_string(path).map_err(|error| format!("cannot read {name}: {error}"))?;
        let lines: Vec<&str> = text.lines().collect();
        let mut entry: Option<Entry> = None;
        for (number, line) in lines.iter().enumerate() {
            let last = number + 1 == lines.len();
            let record: Value = match serde_json::from_str(line) {
                Ok(record) => record,
                // A write cut short by a crash: the state before it holds.
                Err(_) if last && !text.ends_with('\n') => break,
                Err(_) => return Err(format!("{name}: line {} is not JSON", number + 1)),
            };
            let at = |reason: &str| format!("{name}: line {}: {reason}", number + 1);
            match record.get("format").and_then(Value::as_u64) {
                Some(format) if format <= u64::from(FORMAT) => {}
                _ => return Err(at("written by a newer updater, or damaged")),
            }
            let state: State = record
                .get("state")
                .cloned()
                .and_then(|state| serde_json::from_value(state).ok())
                .ok_or_else(|| at("no state"))?;
            let seq = record
                .get("seq")
                .and_then(Value::as_u64)
                .ok_or_else(|| at("no sequence number"))?;
            match &mut entry {
                None => {
                    let plan = Plan::from_value(record.get("plan").cloned().unwrap_or_default())
                        .map_err(|error| at(&error))?;
                    if record.get("digest").and_then(Value::as_str) != Some(&plan.digest().0) {
                        return Err(at("the plan does not match its digest"));
                    }
                    entry = Some(Entry {
                        path: path.to_owned(),
                        keep: record
                            .get("keep")
                            .and_then(Value::as_str)
                            .map(str::to_owned),
                        plan,
                        state,
                        seq,
                    });
                }
                Some(entry) => {
                    if seq != entry.seq + 1 {
                        return Err(at("out of sequence"));
                    }
                    entry.state = state;
                    entry.seq = seq;
                }
            }
        }
        entry.ok_or_else(|| format!("{name} is empty"))
    }

    /// Records `next` before the updater acts on it.
    pub fn record(&mut self, next: State, note: &str) -> Result<(), String> {
        if !self.state.may_become(next, self.plan.consent) {
            return Err(format!(
                "plan {} cannot go from {} to {next}",
                self.plan.id, self.state
            ));
        }
        let record = json!({
            "format": FORMAT,
            "seq": self.seq + 1,
            "at": now().to_rfc3339(),
            "state": next,
            "note": note,
        });
        let mut file = OpenOptions::new()
            .append(true)
            .open(&self.path)
            .map_err(|error| format!("cannot open {}: {error}", self.path.display()))?;
        write_line(&mut file, &record, &self.path)?;
        self.state = next;
        self.seq += 1;
        Ok(())
    }
}

fn write_line(file: &mut File, record: &Value, path: &Path) -> Result<(), String> {
    let mut line = record.to_string();
    line.push('\n');
    file.write_all(line.as_bytes())
        .and_then(|()| file.sync_all())
        .map_err(|error| format!("cannot write {}: {error}", path.display()))
}

#[cfg(test)]
mod tests {
    use pirc_update_plan::{Action, Change, Consent, Install};

    use super::*;

    fn plan() -> Plan {
        Plan {
            format: FORMAT,
            id: new_id().unwrap(),
            action: Action::Update,
            consent: Consent::OwnerCli,
            install: Install::Compose {
                project: "pirc".to_owned(),
                dir: "/srv/pirc".to_owned(),
            },
            from_version: "1.0.0".to_owned(),
            to_version: "1.0.1".to_owned(),
            release: None,
            changes: vec![Change {
                component: "gateway".to_owned(),
                from: "a".to_owned(),
                to: "b".to_owned(),
            }],
            created_at: now().to_rfc3339(),
        }
    }

    fn scratch() -> PathBuf {
        let dir = std::env::temp_dir().join(new_id().unwrap());
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn a_plan_is_recorded_and_read_back() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut entry = journal.begin(plan(), Some("kept".to_owned())).unwrap();
        entry.record(State::Ready, "").unwrap();
        entry.record(State::Swapping, "").unwrap();
        // Not allowed from swapping: refused and not written.
        assert!(entry.record(State::Aborted, "").is_err());
        let active = journal.active().unwrap().unwrap();
        assert_eq!(active.plan, entry.plan);
        assert_eq!(active.state, State::Swapping);
        assert_eq!(active.keep.as_deref(), Some("kept"));
        // One plan at a time.
        assert!(
            journal
                .begin(plan(), None)
                .unwrap_err()
                .contains("one plan at a time")
        );
        entry.record(State::RollingBack, "").unwrap();
        entry.record(State::RolledBack, "").unwrap();
        assert!(journal.active().unwrap().is_none());
        assert_eq!(journal.last().unwrap().unwrap().state, State::RolledBack);
        journal.begin(plan(), None).unwrap();
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_torn_last_line_is_ignored_and_damage_is_not() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut entry = journal.begin(plan(), None).unwrap();
        entry.record(State::Ready, "").unwrap();
        let path = entry.path.clone();
        let mut file = OpenOptions::new().append(true).open(&path).unwrap();
        file.write_all(b"{\"format\":1,\"seq\":3,\"sta").unwrap();
        assert_eq!(journal.active().unwrap().unwrap().state, State::Ready);
        file.write_all(b"\n").unwrap();
        assert!(journal.active().is_err());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_newer_format_or_a_changed_plan_is_refused() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let entry = journal.begin(plan(), None).unwrap();
        let text = fs::read_to_string(&entry.path).unwrap();
        fs::write(&entry.path, text.replace("\"1.0.1\"", "\"9.9.9\"")).unwrap();
        assert!(journal.active().unwrap_err().contains("digest"));
        fs::write(
            &entry.path,
            text.replace("\"format\":1,\"seq\"", "\"format\":2,\"seq\""),
        )
        .unwrap();
        assert!(journal.active().unwrap_err().contains("newer updater"));
        fs::remove_dir_all(dir).unwrap();
    }
}
