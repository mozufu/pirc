//! System mode (P68): the updater's account cannot read the services' state,
//! so the state's owner takes the snapshot and restores it, by the unit the
//! updater restarts. The stand-in service manager runs that job when asked.

use std::os::unix::fs::PermissionsExt;

use super::*;

const JOB: &str = "systemctl restart pirc-updater-state.service";

fn backed_up_by_the_job(f: &Fixture, handoff: &statejob::Handoff, id: &str) {
    let request = statejob::Request {
        plan: id.to_owned(),
        op: statejob::Op::Snapshot {
            version: "0.11.0".to_owned(),
            transcripts: false,
        },
    };
    statejob::ask(&f.runner(), handoff, &request).unwrap();
}

fn draining(native: &Native, f: &Fixture) -> Entry {
    let mut entry = f.plan(native, Consent::BoundGrant);
    entry.record(State::Consented, "").unwrap();
    entry.record(State::Draining, "").unwrap();
    entry.record(State::BackingUp, "").unwrap();
    entry
}

#[test]
fn a_service_that_does_not_stay_up_puts_back_the_state_by_the_job() {
    let f = fixture_in(NativeMode::System);
    let handoff = f.job.clone().unwrap().handoff;
    let native = f.open(Some(("pirc-chat.service", "0.11.1")));
    let mut entry = draining(&native, &f);
    let error = native.apply(&mut entry, Duration::ZERO, true).unwrap_err();
    assert!(error.contains("runs 0.11.0 again"), "{error}");
    assert_eq!(entry.state, State::RolledBack);
    assert!(entry.backed_up);
    // The new Gateway wrote a row while it ran; the restore took it away.
    assert_eq!(rows(&f.gateway_db), 1);
    assert_eq!(native.releases.current().unwrap(), "0.11.0");

    // The snapshot was never in the updater's own directory.
    assert!(!f.state.join("snapshots").exists());
    // The backup comes before the stop of the services, the restore after it.
    let commands = f.commands();
    let stop = commands
        .iter()
        .position(|command| command == "systemctl stop pirc-gateway.service")
        .unwrap_or_else(|| panic!("no stop in {commands:?}"));
    assert!(commands[..stop].iter().any(|command| command == JOB));
    assert!(
        commands[stop..].iter().any(|command| command == JOB),
        "the restore comes after the stop: {commands:?}"
    );
    assert!(!commands.iter().any(|command| command.contains("--user")));
    // The request file is the updater's, readable by the group only.
    let mode = fs::metadata(&handoff.request).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o640);
}

#[test]
fn a_snapshot_stays_with_the_state_s_owner_and_a_finished_update_prunes() {
    let f = fixture_in(NativeMode::System);
    let handoff = f.job.clone().unwrap().handoff;
    let native = f.open(None);
    let mut entry = f.plan(&native, Consent::OwnerCli);
    let id = entry.plan.id.clone();
    native.apply(&mut entry, Duration::ZERO, true).unwrap();
    assert_eq!(entry.state, State::Done);
    let snapshots = fs::metadata(&handoff.snapshots).unwrap();
    assert_eq!(snapshots.permissions().mode() & 0o777, 0o700);
    assert!(handoff.snapshots.join(&id).join("hosts.json").is_file());
    assert!(!f.state.join("snapshots").exists());
    // Backup, then the prune after the commit.
    let jobs = f
        .commands()
        .iter()
        .filter(|command| *command == JOB)
        .count();
    assert_eq!(jobs, 2);
}

#[test]
fn a_backup_that_fails_says_why_and_nothing_is_changed() {
    let f = fixture_in(NativeMode::System);
    let native = f.open(None);
    let mut entry = draining(&native, &f);
    fs::remove_file(&f.gateway_db).unwrap();
    let error = native.apply(&mut entry, Duration::ZERO, true).unwrap_err();
    assert!(error.contains("the backup failed"), "{error}");
    assert!(error.contains("the gateway's snapshot"), "{error}");
    assert!(error.contains("nothing was changed"), "{error}");
    assert_eq!(entry.state, State::Aborted);
    assert_eq!(native.releases.current().unwrap(), "0.11.0");
    assert!(
        f.commands()
            .iter()
            .all(|command| !command.contains("restart pirc-gateway")),
        "no service was touched"
    );
}

#[test]
fn an_updater_killed_while_backing_up_discards_the_snapshot_by_the_job() {
    let f = fixture_in(NativeMode::System);
    let handoff = f.job.clone().unwrap().handoff;
    let native = f.open(None);
    let entry = draining(&native, &f);
    let id = entry.plan.id.clone();
    // The snapshot was written; the updater died before it noted that.
    backed_up_by_the_job(&f, &handoff, &id);
    assert!(handoff.snapshots.join(&id).is_dir());

    let done = native.reconcile(entry, Duration::ZERO, true).unwrap();
    assert!(done.contains("it is aborted"), "{done}");
    assert!(!handoff.snapshots.join(&id).exists());
    let last = native.journal().unwrap().last().unwrap().unwrap();
    assert_eq!(
        (last.plan.id.as_str(), last.state),
        (id.as_str(), State::Aborted)
    );
    assert_eq!(native.releases.current().unwrap(), "0.11.0");
}

#[test]
fn an_updater_killed_while_restarting_restores_by_the_job_under_the_same_plan() {
    let f = fixture_in(NativeMode::System);
    let handoff = f.job.clone().unwrap().handoff;
    let native = f.open(None);
    let mut entry = draining(&native, &f);
    let id = entry.plan.id.clone();
    backed_up_by_the_job(&f, &handoff, &id);
    entry.record_backed_up().unwrap();
    native.releases.switch("0.11.1").unwrap();
    entry.record(State::Restarting, "").unwrap();
    Connection::open(&f.gateway_db)
        .unwrap()
        .execute("INSERT INTO notes VALUES ('new release')", [])
        .unwrap();
    assert_eq!(rows(&f.gateway_db), 2);

    let done = native.reconcile(entry, Duration::ZERO, true).unwrap();
    assert!(done.contains("runs 0.11.0 again"), "{done}");
    assert_eq!(rows(&f.gateway_db), 1, "the snapshot is back");
    let last = native.journal().unwrap().last().unwrap().unwrap();
    assert_eq!(
        (last.plan.id.as_str(), last.state),
        (id.as_str(), State::RolledBack)
    );
}
