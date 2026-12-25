//! The backup and the restore of a native install in system mode (P68).
//!
//! The services keep their state private to their own account (`pirc`:
//! directories 0700, files 0600), so the updater, which runs as
//! `pirc-updater`, cannot read it, and nothing the unit's `UMask` says
//! changes that. The state's owner does the work instead: the updater
//! restarts a one-shot unit, [`UNIT`], that runs `pirc-updater native
//! state-job` as `pirc` and does what step 4's `snapshot` and its restore
//! do, on the Gateway's and the chat node's state directories that the
//! unit names.
//!
//! - **Where the snapshot lives.** In `/var/lib/pirc-snapshots` (the unit's
//!   `StateDirectory`), owned by `pirc` with mode 0700: no account but
//!   `pirc` (and root) can read what a snapshot holds, secrets included.
//!   The updater never reads it; it only learns whether the job succeeded.
//! - **What the job is asked.** The updater writes one request file in its
//!   runtime directory (`/run/pirc-updater`, which only the updater writes
//!   and the `pirc` group reads): the operation, the plan ID, the version
//!   the snapshot is taken from and whether transcripts are included. The
//!   state directories are not in the request: they are in the unit, which
//!   `install` writes as root. A request is a hint at what to do with the
//!   state the unit names, never a path.
//! - **What it answers.** The exit status of `systemctl restart`, and on
//!   failure the reason in a result file in the job's own runtime directory
//!   (`/run/pirc-updater-state`, which only the job writes and the `pirc`
//!   group reads), tied to the request by a nonce so a stale result is never
//!   taken for this one.
//!
//! The updater always *restarts* the unit: a job that outlived an updater
//! killed in the middle of a backup is stopped, not joined, so the discard
//! the recovery asks for never meets a snapshot that is still being written.

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use serde_json::{Value, json};

use super::service::Runner;
use crate::backup::{Hosts, Snapshots};
use crate::journal::new_id;

/// The one-shot unit that runs the job as the state's owner.
pub const UNIT: &str = "pirc-updater-state.service";
/// The unit's `StateDirectory=`: under `/var/lib`.
pub const SNAPSHOT_DIRECTORY: &str = "pirc-snapshots";
/// The unit's `RuntimeDirectory=`: under `/run`.
pub const RESULT_DIRECTORY: &str = "pirc-updater-state";

/// Where the request, the result and the snapshots are.
#[derive(Clone, Debug)]
pub struct Handoff {
    /// Written by the updater.
    pub request: PathBuf,
    /// Written by the job.
    pub result: PathBuf,
    /// Written by the job.
    pub snapshots: PathBuf,
}

impl Default for Handoff {
    fn default() -> Self {
        Self {
            request: PathBuf::from("/run/pirc-updater/state-request"),
            result: PathBuf::from("/run/pirc-updater-state/result"),
            snapshots: PathBuf::from("/var/lib/pirc-snapshots"),
        }
    }
}

/// What the job does.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Op {
    /// Writes and checks the snapshot of `plan`, taken from `version`.
    Snapshot { version: String, transcripts: bool },
    /// Puts back the snapshot of `plan`, with both services stopped.
    Restore { transcripts: bool },
    /// Removes the snapshot of `plan`.
    Discard,
    /// Keeps the newest snapshots and removes the others.
    Prune,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Request {
    pub plan: String,
    pub op: Op,
}

impl Request {
    fn to_json(&self, nonce: &str) -> Value {
        let (op, version, transcripts) = match &self.op {
            Op::Snapshot {
                version,
                transcripts,
            } => ("snapshot", version.as_str(), *transcripts),
            Op::Restore { transcripts } => ("restore", "", *transcripts),
            Op::Discard => ("discard", "", false),
            Op::Prune => ("prune", "", false),
        };
        json!({
            "nonce": nonce,
            "op": op,
            "plan": self.plan,
            "version": version,
            "transcripts": transcripts,
        })
    }

    fn from_json(value: &Value) -> Result<(String, Self), String> {
        let text = |key: &str| value.get(key).and_then(Value::as_str).unwrap_or_default();
        let transcripts = value
            .get("transcripts")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let plan = text("plan").to_owned();
        let op = match text("op") {
            "snapshot" => Op::Snapshot {
                version: text("version").to_owned(),
                transcripts,
            },
            "restore" => Op::Restore { transcripts },
            "discard" => Op::Discard,
            "prune" => Op::Prune,
            other => return Err(format!("the request asks for `{other}`")),
        };
        // The plan ID and the version become path and manifest text: nothing
        // else than what the updater makes is taken.
        let word = |text: &str| {
            text.chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-' | '+'))
        };
        let named = plan.starts_with("upd_") && word(&plan) && !plan.contains("..");
        if !(named || (op == Op::Prune && plan.is_empty())) {
            return Err(format!("`{plan}` is not a plan ID"));
        }
        if let Op::Snapshot { version, .. } = &op
            && (version.is_empty() || !word(version))
        {
            return Err(format!("`{version}` is not a version"));
        }
        Ok((text("nonce").to_owned(), Self { plan, op }))
    }
}

fn readable_by_group(path: &Path, text: &str) -> Result<(), String> {
    let temporary = path.with_extension("new");
    let _ = fs::remove_file(&temporary);
    fs::write(&temporary, text)
        .and_then(|()| fs::set_permissions(&temporary, fs::Permissions::from_mode(0o640)))
        .and_then(|()| fs::rename(&temporary, path))
        .map_err(|error| format!("cannot write {}: {error}", path.display()))
}

/// The updater's side: writes the request and restarts [`UNIT`], which runs
/// it as the state's owner and ends when it is done.
pub fn ask(runner: &dyn Runner, handoff: &Handoff, request: &Request) -> Result<(), String> {
    let nonce = new_id()?;
    readable_by_group(&handoff.request, &request.to_json(&nonce).to_string())?;
    let args = vec!["restart".to_owned(), UNIT.to_owned()];
    match runner.run("systemctl", &args) {
        Ok(_) => Ok(()),
        Err(problem) => {
            let reason = fs::read(&handoff.result)
                .ok()
                .and_then(|text| serde_json::from_slice::<Value>(&text).ok())
                .filter(|result| result.get("nonce").and_then(Value::as_str) == Some(&nonce))
                .and_then(|result| result.get("error")?.as_str().map(str::to_owned));
            Err(match reason {
                Some(reason) => format!("{reason} (as the state's owner, by {UNIT})"),
                None => format!("{problem}; see journalctl -u {UNIT}"),
            })
        }
    }
}

/// The job's side, run as the state's owner: does what the request asks on
/// the state directories the unit names, and on failure leaves the reason in
/// the result file.
pub fn run(handoff: &Handoff, gateway: &Path, chat: &Path) -> Result<(), String> {
    let _ = fs::remove_file(&handoff.result);
    let asked = fs::read(&handoff.request)
        .map_err(|error| format!("cannot read {}: {error}", handoff.request.display()))
        .and_then(|text| {
            serde_json::from_slice::<Value>(&text)
                .map_err(|error| format!("{} does not parse: {error}", handoff.request.display()))
        })
        .and_then(|value| Request::from_json(&value));
    let (nonce, request) = asked?;
    let done = execute(handoff, gateway, chat, &request);
    if let Err(problem) = &done {
        let text = json!({ "nonce": nonce, "error": problem }).to_string();
        // A result that cannot be written leaves the exit status and the
        // journal to say what happened.
        if let Err(write) = readable_by_group(&handoff.result, &text) {
            report!(Error, "{write}");
        }
    }
    done
}

fn execute(
    handoff: &Handoff,
    gateway: &Path,
    chat: &Path,
    request: &Request,
) -> Result<(), String> {
    let snapshots = Snapshots::in_dir(&handoff.snapshots);
    let plan = request.plan.as_str();
    match &request.op {
        Op::Snapshot {
            version,
            transcripts,
        } => {
            let hosts = Hosts::at(gateway, &[], chat, &[])?;
            snapshots.take(&hosts, plan, version, *transcripts)
        }
        Op::Restore { transcripts } => snapshots.restore(plan, true, *transcripts).map(|_| ()),
        Op::Discard => {
            snapshots.discard(plan);
            Ok(())
        }
        Op::Prune => {
            snapshots.prune(None);
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use super::*;

    /// A service manager that, as systemd does, runs the job when asked to
    /// restart its unit.
    struct Systemd<'a> {
        handoff: &'a Handoff,
        gateway: PathBuf,
        chat: PathBuf,
        commands: RefCell<Vec<String>>,
    }

    impl Runner for Systemd<'_> {
        fn run(&self, program: &str, args: &[String]) -> Result<String, String> {
            self.commands
                .borrow_mut()
                .push(format!("{program} {}", args.join(" ")));
            run(self.handoff, &self.gateway, &self.chat)
                .map(|()| String::new())
                .map_err(|_| "Job for pirc-updater-state.service failed".to_owned())
        }
    }

    #[test]
    fn requests_read_back_and_refuse_what_the_updater_never_writes() {
        let request = Request {
            plan: "upd_0123abcd".to_owned(),
            op: Op::Snapshot {
                version: "0.11.0-dev.2".to_owned(),
                transcripts: true,
            },
        };
        let (nonce, read) = Request::from_json(&request.to_json("n1")).unwrap();
        assert_eq!((nonce.as_str(), read), ("n1", request));
        for (plan, op) in [
            ("../etc", "discard"),
            ("upd_../x", "discard"),
            ("upd_a/b", "restore"),
            ("", "discard"),
            ("x", "prune"),
        ] {
            let value = json!({ "nonce": "n", "plan": plan, "op": op });
            assert!(Request::from_json(&value).is_err(), "{plan} {op}");
        }
        let value = json!({ "nonce": "n", "plan": "", "op": "prune" });
        assert!(Request::from_json(&value).is_ok());
        let value = json!({ "nonce": "n", "plan": "upd_a", "op": "snapshot", "version": "a b" });
        assert!(Request::from_json(&value).is_err());
        let value = json!({ "nonce": "n", "plan": "upd_a", "op": "format" });
        assert!(Request::from_json(&value).is_err());
    }

    #[test]
    fn a_failed_job_says_why_and_a_stale_result_is_not_taken_for_it() {
        let dir = tempfile::tempdir().unwrap();
        let handoff = Handoff {
            request: dir.path().join("request"),
            result: dir.path().join("result"),
            snapshots: dir.path().join("snapshots"),
        };
        let manager = Systemd {
            handoff: &handoff,
            gateway: dir.path().join("no-gateway"),
            chat: dir.path().join("no-chat"),
            commands: RefCell::default(),
        };
        let snapshot = Request {
            plan: "upd_one".to_owned(),
            op: Op::Snapshot {
                version: "0.11.0".to_owned(),
                transcripts: false,
            },
        };
        let error = ask(&manager, &handoff, &snapshot).unwrap_err();
        assert!(error.contains("as the state's owner"), "{error}");
        assert!(error.contains("no-gateway"), "{error}");
        assert_eq!(
            *manager.commands.borrow(),
            ["systemctl restart pirc-updater-state.service"]
        );
        let mode = |path: &Path| fs::metadata(path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode(&handoff.request), 0o640);
        assert_eq!(mode(&handoff.result), 0o640);
        assert!(!handoff.snapshots.join("upd_one").exists());

        // A result left by an earlier run does not answer a request the job
        // never read (it did not start): the journal is named instead.
        fs::write(&handoff.result, r#"{"nonce":"old","error":"old failure"}"#).unwrap();
        struct Denied;
        impl Runner for Denied {
            fn run(&self, _: &str, _: &[String]) -> Result<String, String> {
                Err("Interactive authentication required".to_owned())
            }
        }
        let error = ask(&Denied, &handoff, &snapshot).unwrap_err();
        assert!(!error.contains("old failure"), "{error}");
        assert!(error.contains("journalctl -u pirc-updater-state.service"));
    }
}
