//! The coordinator's journal (step 6): one append-only file per plan in the
//! updater's own state directory, outside anything a rollback restores (for
//! Compose, a volume only the updater mounts). Every state is flushed to disk
//! before the updater acts on it, so after a crash or a kill the next run
//! finds the plan and reconciles it instead of starting a second one.
//!
//! Each line is one JSON record. The first holds the plan, its digest, what
//! to put back on a rollback and when the release's waiting period ends; the
//! others hold a state and a note; the consent record holds the owner's
//! choice and the `draining` record the drain's times (6a). A last line cut
//! short by a crash is ignored, and moved to `<plan file>.cut` before
//! anything is written after it. At a line that is no record, a plan whose
//! records before it reached the swap is kept as they say, and the rest is
//! copied to `<plan file>.broken`: what it changed and its backup must still
//! be finished or put back. Any other plan file that cannot be read is set
//! aside as `<plan file>.broken`. A record of a newer format stops the
//! updater.

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use pirc_release_info::Timestamp;
use pirc_update_plan::socket::{Choice, ConsentRecord, Drain, PlanView, READY_LIFETIME_SECONDS};
use pirc_update_plan::{Consent, FORMAT, Plan, State};
use serde_json::{Map, Value, json};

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
    /// When the state was recorded (RFC 3339) and its note.
    pub updated_at: String,
    pub note: String,
    /// When the release's waiting period ends (RFC 3339), for an update.
    pub waiting_until: Option<String>,
    /// When the plan was committed (RFC 3339), once it was: the time of the
    /// `committed` record. A node that was away is caught up for a time
    /// counted from here (P66). It is read from the record's own time, which
    /// every record carries, so older journals have it too.
    pub committed_at: Option<String>,
    /// The owner's consent, once recorded (a plan approved by a bound grant).
    pub consent: Option<ConsentRecord>,
    /// The drain's times, once the plan started draining.
    pub drain: Option<Drain>,
    /// The snapshot copies the node's transcripts and uploads: the release
    /// rewrites them (P51).
    pub snapshot_transcripts: bool,
    /// The plan's snapshot was taken and checked before swapping: a rollback
    /// must restore it.
    pub backed_up: bool,
    /// Where the plan stands among the journal's plans (0: written before
    /// plans were numbered).
    order: u64,
    seq: u64,
    /// Where a damaged end of the file starts: cut off before the next
    /// record is written, which only the holder of the install does.
    cut: Option<u64>,
}

/// Why a plan file cannot be read.
#[derive(Debug)]
enum Unreadable {
    /// What it holds is not a plan: empty, cut or garbled. With the plan as
    /// the records before the damage hold it, and where they end.
    Damaged(String, Option<(Box<Entry>, u64)>),
    /// Anything else, a record of a newer updater among it.
    Failed(String),
}

impl From<String> for Unreadable {
    fn from(reason: String) -> Self {
        Self::Failed(reason)
    }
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
    pub fn begin(
        &self,
        plan: Plan,
        keep: Option<String>,
        waiting_until: Option<Timestamp>,
        snapshot_transcripts: bool,
    ) -> Result<Entry, String> {
        if let Some(active) = self.active()? {
            return Err(format!(
                "plan {} is still {}: one plan at a time",
                active.plan.id, active.state
            ));
        }
        let path = self.dir.join(format!("{}.jsonl", plan.id));
        // The caller holds the install, so no one else is writing: a file
        // still without a whole first record never became a plan.
        for unfinished in self.files()? {
            if matches!(Entry::read(&unfinished), Err(Unreadable::Damaged(_, None))) {
                set_aside(&unfinished);
            }
        }
        let order = self
            .entries()?
            .iter()
            .map(|entry| entry.order)
            .max()
            .unwrap_or(0)
            + 1;
        let at = now().to_rfc3339();
        let waiting_until = waiting_until.map(Timestamp::to_rfc3339);
        let record = json!({
            "format": FORMAT,
            "seq": 1,
            "at": at,
            "state": State::Preparing,
            "plan": plan,
            "digest": plan.digest(),
            "keep": keep,
            "waitingUntil": waiting_until,
            "snapshotTranscripts": snapshot_transcripts,
            "order": order,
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
            updated_at: at,
            note: String::new(),
            waiting_until,
            committed_at: None,
            consent: None,
            drain: None,
            snapshot_transcripts,
            backed_up: false,
            order,
            seq: 1,
            cut: None,
        })
    }

    /// The plan files.
    fn files(&self) -> Result<Vec<PathBuf>, String> {
        let failed = |error: std::io::Error| format!("cannot read {}: {error}", self.dir.display());
        let mut files = Vec::new();
        for item in fs::read_dir(&self.dir).map_err(failed)? {
            let path = item.map_err(failed)?.path();
            if path.extension().and_then(|ext| ext.to_str()) == Some("jsonl") {
                files.push(path);
            }
        }
        Ok(files)
    }

    /// One plan file, unless there is no plan in it (yet).
    fn load(path: &Path) -> Result<Option<Entry>, String> {
        match Entry::read(path) {
            Ok(entry) => Ok(Some(entry)),
            // A first record without its end may still be being written by a
            // process this reader does not wait for (`status`).
            Err(Unreadable::Damaged(reason, kept)) => {
                if !fs::read(path).is_ok_and(|text| text.contains(&b'\n')) {
                    return Ok(None);
                }
                report!(Error, "{reason}");
                match kept {
                    Some((mut entry, end))
                        if entry.state.is_changing()
                            || matches!(entry.state, State::Committed | State::Resuming)
                            || entry.backed_up =>
                    {
                        entry.cut = Some(end);
                        Ok(Some(*entry))
                    }
                    _ => {
                        set_aside(path);
                        Ok(None)
                    }
                }
            }
            Err(Unreadable::Failed(reason)) => Err(reason),
        }
    }

    /// Every plan, the oldest first, by what the journal says.
    fn entries(&self) -> Result<Vec<Entry>, String> {
        let mut entries = Vec::new();
        for path in self.files()? {
            entries.extend(Self::load(&path)?);
        }
        entries
            .sort_by(|a, b| (a.order, &a.updated_at, a.seq).cmp(&(b.order, &b.updated_at, b.seq)));
        Ok(entries)
    }

    /// The plan that is not over, if any. More than one is a damaged
    /// journal and stops the updater.
    pub fn active(&self) -> Result<Option<Entry>, String> {
        let mut active: Vec<Entry> = self
            .entries()?
            .into_iter()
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

    /// Takes a plan out of the journal, keeping its file as
    /// `<plan file>.dropped`, so that it can begin again.
    pub fn forget(&self, id: &str) -> Result<(), String> {
        let path = self.dir.join(format!("{id}.jsonl"));
        fs::rename(&path, path.with_extension("jsonl.dropped"))
            .map_err(|error| format!("cannot set {} aside: {error}", path.display()))
    }

    /// The plan with this ID, if it is in the journal.
    pub fn find(&self, id: &str) -> Result<Option<Entry>, String> {
        if !id.starts_with("upd_") || !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') {
            return Ok(None);
        }
        let path = self.dir.join(format!("{id}.jsonl"));
        match fs::metadata(&path) {
            Ok(metadata) if metadata.len() > 0 => Self::load(&path),
            _ => Ok(None),
        }
    }

    /// The newest plan that updated this install and is done (a node that
    /// was away is caught up to it, P66).
    pub fn last_done_update(&self) -> Result<Option<Entry>, String> {
        Ok(self.entries()?.into_iter().rev().find(|entry| {
            entry.state == State::Done && entry.plan.action == pirc_update_plan::Action::Update
        }))
    }

    /// The newest plan that is done: what the install was last changed to.
    pub fn last_done(&self) -> Result<Option<Entry>, String> {
        Ok(self
            .entries()?
            .into_iter()
            .rev()
            .find(|entry| entry.state == State::Done))
    }

    /// The plan recorded last.
    pub fn last(&self) -> Result<Option<Entry>, String> {
        Ok(self.entries()?.pop())
    }
}

impl Entry {
    fn read(path: &Path) -> Result<Self, Unreadable> {
        let name = path.display();
        let text = fs::read(path).map_err(|error| format!("cannot read {name}: {error}"))?;
        let mut entry: Option<Entry> = None;
        // Where the next line starts.
        let mut end = 0;
        for (number, line) in text.split_inclusive(|byte| *byte == b'\n').enumerate() {
            let start = end;
            end += line.len();
            let record: Value = match serde_json::from_slice(line) {
                Ok(record) => record,
                // A write cut short by a crash: the state before it holds.
                Err(_) if !line.ends_with(b"\n") => break,
                Err(_) => {
                    let line = number + 1;
                    return Err(Unreadable::Damaged(
                        format!("{name}: line {line} is not JSON"),
                        entry.map(|entry| (Box::new(entry), start as u64)),
                    ));
                }
            };
            let at = |reason: &str| format!("{name}: line {}: {reason}", number + 1);
            match record.get("format").and_then(Value::as_u64) {
                Some(format) if format <= u64::from(FORMAT) => {}
                _ => return Err(at("written by a newer updater, or damaged").into()),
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
            let text_of = |key: &str| record.get(key).and_then(Value::as_str).map(str::to_owned);
            let updated_at = text_of("at").unwrap_or_default();
            let note = text_of("note").unwrap_or_default();
            let consent = match record.get("consent") {
                None | Some(Value::Null) => None,
                Some(consent) => Some(
                    serde_json::from_value::<ConsentRecord>(consent.clone())
                        .map_err(|error| at(&format!("the consent does not parse: {error}")))?,
                ),
            };
            let drain = match record.get("drain") {
                None | Some(Value::Null) => None,
                Some(drain) => Some(
                    serde_json::from_value::<Drain>(drain.clone())
                        .map_err(|error| at(&format!("the drain does not parse: {error}")))?,
                ),
            };
            match &mut entry {
                None => {
                    let plan = Plan::from_value(record.get("plan").cloned().unwrap_or_default())
                        .map_err(|error| at(&error))?;
                    if record.get("digest").and_then(Value::as_str) != Some(&plan.digest().0) {
                        return Err(at("the plan does not match its digest").into());
                    }
                    entry = Some(Entry {
                        path: path.to_owned(),
                        keep: text_of("keep"),
                        waiting_until: text_of("waitingUntil"),
                        committed_at: None,
                        plan,
                        state,
                        updated_at,
                        note,
                        consent,
                        drain,
                        snapshot_transcripts: record
                            .get("snapshotTranscripts")
                            .and_then(Value::as_bool)
                            .unwrap_or(false),
                        backed_up: false,
                        order: record.get("order").and_then(Value::as_u64).unwrap_or(0),
                        seq,
                        cut: None,
                    });
                }
                Some(entry) => {
                    if seq != entry.seq + 1 {
                        return Err(at("out of sequence").into());
                    }
                    entry.state = state;
                    if state == State::Committed {
                        entry.committed_at = Some(updated_at.clone());
                    }
                    entry.updated_at = updated_at;
                    entry.note = note;
                    if record.get("renewed") == Some(&Value::Bool(true)) {
                        // The earlier consent and drain no longer apply.
                        entry.consent = None;
                        entry.drain = None;
                    }
                    if consent.is_some() {
                        entry.consent = consent;
                    }
                    if drain.is_some() {
                        entry.drain = drain;
                    }
                    if record.get("snapshot") == Some(&Value::Bool(true)) {
                        entry.backed_up = true;
                    }
                    entry.seq = seq;
                }
            }
        }
        entry.ok_or_else(|| Unreadable::Damaged(format!("{name} is empty"), None))
    }

    /// Records `next` before the updater acts on it.
    pub fn record(&mut self, next: State, note: &str) -> Result<(), String> {
        self.append(next, note, None, None)
    }

    /// Records `swapping` after the snapshot was taken and checked.
    pub fn record_backed_up(&mut self) -> Result<(), String> {
        self.append_with(State::Swapping, "backed up", None, None, true)?;
        self.backed_up = true;
        Ok(())
    }

    /// Records that an expired plan is `ready` again (P37): its earlier
    /// consent no longer applies, and it expires like a new one.
    pub fn record_renewed(&mut self) -> Result<(), String> {
        if self.state != State::Expired {
            return Err(format!(
                "plan {} is {}, not expired",
                self.plan.id, self.state
            ));
        }
        self.append_full(
            State::Ready,
            "renewed for a new approval",
            None,
            None,
            false,
            true,
        )?;
        self.consent = None;
        self.drain = None;
        Ok(())
    }

    /// Records the owner's consent: the plan becomes `consented`.
    pub fn record_consent(&mut self, consent: ConsentRecord) -> Result<(), String> {
        let note = match consent.choice {
            Choice::Now => "approved by the owner: update now",
            Choice::WhenIdle => "approved by the owner: update when idle",
        };
        self.append(State::Consented, note, Some(consent), None)
    }

    /// Records that the updater asked the Gateway to drain: the plan becomes
    /// `draining`.
    pub fn record_drain(&mut self, drain: Drain) -> Result<(), String> {
        self.append(
            State::Draining,
            "asked the Gateway to drain",
            None,
            Some(drain),
        )
    }

    fn append(
        &mut self,
        next: State,
        note: &str,
        consent: Option<ConsentRecord>,
        drain: Option<Drain>,
    ) -> Result<(), String> {
        self.append_with(next, note, consent, drain, false)
    }

    fn append_with(
        &mut self,
        next: State,
        note: &str,
        consent: Option<ConsentRecord>,
        drain: Option<Drain>,
        snapshot: bool,
    ) -> Result<(), String> {
        self.append_full(next, note, consent, drain, snapshot, false)
    }

    fn append_full(
        &mut self,
        next: State,
        note: &str,
        consent: Option<ConsentRecord>,
        drain: Option<Drain>,
        snapshot: bool,
        renewed: bool,
    ) -> Result<(), String> {
        if !self.state.may_become(next, self.plan.consent) {
            return Err(format!(
                "plan {} cannot go from {} to {next}",
                self.plan.id, self.state
            ));
        }
        let at = now().to_rfc3339();
        let mut record = Map::new();
        record.insert("format".to_owned(), json!(FORMAT));
        record.insert("seq".to_owned(), json!(self.seq + 1));
        record.insert("at".to_owned(), json!(at));
        record.insert("state".to_owned(), json!(next));
        record.insert("note".to_owned(), json!(note));
        if let Some(consent) = &consent {
            record.insert("consent".to_owned(), json!(consent));
        }
        if let Some(drain) = &drain {
            record.insert("drain".to_owned(), json!(drain));
        }
        if snapshot {
            record.insert("snapshot".to_owned(), json!(true));
        }
        if renewed {
            record.insert("renewed".to_owned(), json!(true));
        }
        match self.cut.take() {
            Some(end) => cut_off(&self.path, end)?,
            None => end_last_line(&self.path)?,
        }
        let mut file = OpenOptions::new()
            .append(true)
            .open(&self.path)
            .map_err(|error| format!("cannot open {}: {error}", self.path.display()))?;
        write_line(&mut file, &Value::Object(record), &self.path)?;
        self.state = next;
        if next == State::Committed {
            self.committed_at = Some(at.clone());
        }
        self.updated_at = at;
        self.note = note.to_owned();
        if consent.is_some() {
            self.consent = consent;
        }
        if drain.is_some() {
            self.drain = drain;
        }
        self.seq += 1;
        Ok(())
    }

    /// When a plan prepared for a bound grant ends by itself: a `ready` plan
    /// 20 minutes after it became ready, a consented one at its consent's
    /// deadline, a `draining` one when its drain gives up.
    pub fn expires_at(&self) -> Option<Timestamp> {
        if self.plan.consent != Consent::BoundGrant {
            return None;
        }
        match self.state {
            State::Ready => Timestamp::parse(&self.updated_at)
                .ok()
                .map(|at| Timestamp::from_unix(at.unix() + READY_LIFETIME_SECONDS)),
            State::Consented | State::WaitingIdle => self
                .consent
                .as_ref()
                .and_then(|consent| Timestamp::parse(&consent.deadline).ok()),
            State::Draining => self
                .drain
                .as_ref()
                .and_then(|drain| Timestamp::parse(&drain.until).ok()),
            _ => None,
        }
    }

    /// The plan as the control socket shows it.
    pub fn view(&self) -> PlanView {
        PlanView {
            plan: serde_json::to_value(&self.plan).expect("a plan serializes"),
            digest: self.plan.digest().0,
            state: self.state,
            updated_at: self.updated_at.clone(),
            note: self.note.clone(),
            waiting_until: self.waiting_until.clone(),
            expires_at: self.expires_at().map(Timestamp::to_rfc3339),
            consent: self.consent.clone(),
            drain: self.drain.clone(),
        }
    }
}

/// Makes the file end with a whole line before anything is appended: a last
/// record that only lacks its end gets it; one cut short is moved to
/// `<file>.cut`.
fn end_last_line(path: &Path) -> Result<(), String> {
    let failed = |error: std::io::Error| format!("cannot repair {}: {error}", path.display());
    let text = fs::read(path).map_err(failed)?;
    if text.last().is_none_or(|last| *last == b'\n') {
        return Ok(());
    }
    let whole = text
        .iter()
        .rposition(|b| *b == b'\n')
        .map_or(0, |at| at + 1);
    let mut file = OpenOptions::new().append(true).open(path).map_err(failed)?;
    if serde_json::from_slice::<Value>(&text[whole..]).is_ok() {
        file.write_all(b"\n").map_err(failed)?;
    } else {
        // Kept for whoever looks into the crash; losing the copy (a full
        // disk) must not keep the journal from going on.
        let _ = fs::write(path.with_extension("jsonl.cut"), &text[whole..]);
        file.set_len(whole as u64).map_err(failed)?;
    }
    file.sync_all().map_err(failed)
}

/// Ends the plan file at `end`, keeping what followed in `<file>.broken`.
fn cut_off(path: &Path, end: u64) -> Result<(), String> {
    let failed = |error: std::io::Error| format!("cannot repair {}: {error}", path.display());
    let text = fs::read(path).map_err(failed)?;
    let Some(rest) = usize::try_from(end).ok().and_then(|end| text.get(end..)) else {
        return Ok(());
    };
    let aside = path.with_extension("jsonl.broken");
    let copied = OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(&aside)
        .and_then(|mut file| file.write_all(rest).and_then(|()| file.sync_all()));
    match copied {
        Ok(()) => report!(
            Error,
            "the plan of {} goes on from before the damage; the rest is in {}",
            path.display(),
            aside.display()
        ),
        // The plan and its backup matter more than the copy.
        Err(error) => report!(
            Error,
            "cannot keep the damaged end of {}: {error}",
            path.display()
        ),
    }
    let file = OpenOptions::new().write(true).open(path).map_err(failed)?;
    file.set_len(end)
        .and_then(|()| file.sync_all())
        .map_err(failed)
}

fn set_aside(path: &Path) {
    let aside = path.with_extension("jsonl.broken");
    match fs::rename(path, &aside) {
        Ok(()) => report!(Error, "set {} aside as {}", path.display(), aside.display()),
        Err(error) => report!(Error, "cannot set {} aside: {error}", path.display()),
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
    fn a_backed_up_plan_says_so_when_read_back() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut entry = journal.begin(plan(), None, None, false).unwrap();
        entry.record(State::Ready, "").unwrap();
        entry.record(State::BackingUp, "").unwrap();
        assert!(!journal.active().unwrap().unwrap().backed_up);
        entry.record_backed_up().unwrap();
        entry.record(State::Restarting, "").unwrap();
        let active = journal.active().unwrap().unwrap();
        assert_eq!(active.state, State::Restarting);
        assert!(active.backed_up);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_plan_is_recorded_and_read_back() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut entry = journal
            .begin(plan(), Some("kept".to_owned()), None, true)
            .unwrap();
        entry.record(State::Ready, "").unwrap();
        entry.record(State::Swapping, "").unwrap();
        // Not allowed from swapping: refused and not written.
        assert!(entry.record(State::Aborted, "").is_err());
        let active = journal.active().unwrap().unwrap();
        assert_eq!(active.plan, entry.plan);
        assert_eq!(active.state, State::Swapping);
        assert_eq!(active.keep.as_deref(), Some("kept"));
        assert!(active.snapshot_transcripts);
        assert!(!active.backed_up);
        // One plan at a time.
        assert!(
            journal
                .begin(plan(), None, None, false)
                .unwrap_err()
                .contains("one plan at a time")
        );
        entry.record(State::RollingBack, "").unwrap();
        entry.record(State::RolledBack, "").unwrap();
        assert!(journal.active().unwrap().is_none());
        assert_eq!(journal.last().unwrap().unwrap().state, State::RolledBack);
        journal.begin(plan(), None, None, false).unwrap();
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_torn_last_line_is_ignored_and_damage_sets_the_file_aside() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut entry = journal.begin(plan(), None, None, false).unwrap();
        entry.record(State::Ready, "").unwrap();
        let path = entry.path.clone();
        let mut file = OpenOptions::new().append(true).open(&path).unwrap();
        file.write_all(b"{\"format\":1,\"seq\":3,\"sta").unwrap();
        assert_eq!(journal.active().unwrap().unwrap().state, State::Ready);
        // A whole line that is no record: the file is set aside.
        file.write_all(b"\n").unwrap();
        assert!(journal.active().unwrap().is_none());
        assert!(path.with_extension("jsonl.broken").exists());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_newer_format_or_a_changed_plan_is_refused() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let entry = journal.begin(plan(), None, None, false).unwrap();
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

    /// Journals this release writes, kept as files: every later updater
    /// must read them (plans/updates.md, updating the updater). Never
    /// rewrite them; add the next release's beside them.
    #[test]
    fn journals_written_by_0_11_0_are_read() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let fixtures = Path::new(env!("CARGO_MANIFEST_DIR")).join("src/journal_fixtures");
        for (file, id, state, consent) in [
            (
                "compose-bound-done.jsonl",
                "upd_837ec26d5563424097a1711152fe6553",
                State::Done,
                Consent::BoundGrant,
            ),
            (
                "native-by-hand-rolled-back.jsonl",
                "upd_3f302a244f31487972488862e6c5a0e2",
                State::RolledBack,
                Consent::OwnerCli,
            ),
        ] {
            fs::copy(
                fixtures.join(file),
                dir.join("journal").join(format!("{id}.jsonl")),
            )
            .unwrap();
            let entry = Entry::read(&dir.join("journal").join(format!("{id}.jsonl"))).unwrap();
            assert_eq!(entry.plan.id, id, "{file}");
            assert_eq!(entry.state, state, "{file}");
            assert_eq!(entry.plan.consent, consent, "{file}");
        }
        let compose = Entry::read(
            &dir.join("journal")
                .join("upd_837ec26d5563424097a1711152fe6553.jsonl"),
        )
        .unwrap();
        assert!(compose.backed_up);
        // The commit time comes from the `committed` record of a journal
        // written before it was kept in the entry.
        assert_eq!(
            compose.committed_at.as_deref(),
            Some("2026-12-13T10:44:05Z")
        );
        assert!(compose.consent.is_some());
        assert!(compose.drain.is_some());
        let native = Entry::read(
            &dir.join("journal")
                .join("upd_3f302a244f31487972488862e6c5a0e2.jsonl"),
        )
        .unwrap();
        assert!(matches!(native.plan.install, Install::Native { .. }));
        assert_eq!(native.committed_at, None);
        assert!(journal.active().unwrap().is_none());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_record_cut_at_any_byte_leaves_every_command_working() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut entry = journal.begin(plan(), None, None, false).unwrap();
        entry.record(State::Ready, "ready").unwrap();
        let path = entry.path.clone();
        let text = fs::read(&path).unwrap();
        let first = text.iter().position(|b| *b == b'\n').unwrap() + 1;
        for length in 0..=text.len() {
            fs::write(&path, &text[..length]).unwrap();
            let read = journal.active().unwrap();
            journal.last().unwrap();
            match read {
                // Nothing was acted on before the first record was whole.
                None => assert!(length < first - 1, "{length}"),
                Some(mut entry) => {
                    entry.record(State::Aborted, "").unwrap();
                    let last = journal.last().unwrap().unwrap();
                    assert_eq!(last.state, State::Aborted, "{length}");
                    assert!(journal.active().unwrap().is_none(), "{length}");
                }
            }
        }
        // A file that never became a plan is set aside by the next one.
        fs::write(&path, &text[..first / 2]).unwrap();
        journal.begin(plan(), None, None, false).unwrap();
        assert!(!path.exists());
        assert!(path.with_extension("jsonl.broken").exists());
    }

    #[test]
    fn a_garbled_plan_file_is_set_aside_and_the_rest_reads() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let broken = dir.join("journal").join("upd_broken.jsonl");
        fs::write(&broken, "not a record\n").unwrap();
        assert!(journal.active().unwrap().is_none());
        assert!(!broken.exists());
        assert!(broken.with_extension("jsonl.broken").exists());
    }

    #[test]
    fn plans_are_ordered_by_the_journal_not_by_file_times() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut paths = Vec::new();
        let mut ids = Vec::new();
        for _ in 0..2 {
            let mut entry = journal.begin(plan(), None, None, false).unwrap();
            entry.record(State::Aborted, "").unwrap();
            paths.push(entry.path.clone());
            ids.push(entry.plan.id.clone());
        }
        let epoch = SystemTime::UNIX_EPOCH;
        let later = epoch + std::time::Duration::from_secs(9_000_000_000);
        for times in [[epoch, epoch], [later, epoch]] {
            for (path, time) in paths.iter().zip(times) {
                let file = OpenOptions::new().append(true).open(path).unwrap();
                file.set_modified(time).unwrap();
            }
            assert_eq!(journal.last().unwrap().unwrap().plan.id, ids[1]);
        }
    }

    #[test]
    fn a_garbled_line_after_the_swap_keeps_the_plan_and_its_backup() {
        for (until_restarting, more) in [(false, false), (true, false), (true, true)] {
            let dir = scratch();
            let journal = Journal::open(&dir).unwrap();
            let mut entry = journal.begin(plan(), None, None, false).unwrap();
            entry.record(State::Ready, "").unwrap();
            entry.record(State::BackingUp, "").unwrap();
            entry.record_backed_up().unwrap();
            let mut state = State::Swapping;
            if until_restarting {
                entry.record(State::Restarting, "").unwrap();
                state = State::Restarting;
            }
            let mut text = fs::read(&entry.path).unwrap();
            text.extend_from_slice(b"\0\0 not a record \xff\n");
            if more {
                // Garbled in the middle: what follows cannot be trusted.
                let last = text.clone();
                text.extend_from_slice(&last[..last.iter().position(|b| *b == b'\n').unwrap() + 1]);
            }
            fs::write(&entry.path, &text).unwrap();
            let mut read = journal.active().unwrap().unwrap();
            assert_eq!((read.state, read.backed_up), (state, true));
            // Reading alone changes nothing.
            assert_eq!(fs::read(&entry.path).unwrap(), text);
            assert!(journal.begin(plan(), None, None, false).is_err());
            read.record(State::RollingBack, "").unwrap();
            assert!(entry.path.with_extension("jsonl.broken").exists());
            read.record(State::RolledBack, "").unwrap();
            assert_eq!(journal.last().unwrap().unwrap().state, State::RolledBack);
            journal.begin(plan(), None, None, false).unwrap();
        }
    }

    #[test]
    fn a_garbled_line_before_the_swap_sets_the_plan_aside() {
        let dir = scratch();
        let journal = Journal::open(&dir).unwrap();
        let mut entry = journal.begin(plan(), None, None, false).unwrap();
        entry.record(State::Ready, "").unwrap();
        entry.record(State::BackingUp, "").unwrap();
        let mut file = OpenOptions::new().append(true).open(&entry.path).unwrap();
        file.write_all(b"not a record\n").unwrap();
        assert!(journal.active().unwrap().is_none());
        assert!(!entry.path.exists());
        assert!(entry.path.with_extension("jsonl.broken").exists());
        journal.begin(plan(), None, None, false).unwrap();
    }
}
