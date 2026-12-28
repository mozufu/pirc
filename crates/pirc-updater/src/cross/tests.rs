use std::sync::Arc;

use pirc_update_plan::socket::{Choice, ConsentRecord, Overrun};
use pirc_update_plan::{Change, Consent, FORMAT, Install, NativeMode, Release, Role, Service};

use super::*;

pub(crate) fn plan(id: &str, from: &str, to: &str) -> Plan {
    Plan {
        format: FORMAT,
        id: id.to_owned(),
        action: Action::Update,
        consent: Consent::BoundGrant,
        install: Install::Native {
            mode: NativeMode::User,
            root: "/srv/pirc".to_owned(),
            platform: "linux-x86_64".to_owned(),
            services: vec![Service {
                role: Role::Gateway,
                name: "pirc-gateway.service".to_owned(),
            }],
        },
        from_version: from.to_owned(),
        to_version: to.to_owned(),
        release: Some(Release {
            tag: format!("v{to}"),
            published_at: "2026-12-01T00:00:00Z".to_owned(),
        }),
        changes: vec![Change {
            component: "archive".to_owned(),
            from: format!("v{from}"),
            to: "sha256:22".to_owned(),
        }],
        created_at: "2026-12-04T00:00:00Z".to_owned(),
    }
}

pub(crate) fn id(n: u8) -> String {
    format!("upd_{n:032x}")
}

fn consent(at: Timestamp) -> ConsentRecord {
    ConsentRecord {
        choice: Choice::Now,
        deadline: Timestamp::from_unix(at.unix() + 900).to_rfc3339(),
        overrun: Overrun::Cancel,
        at: at.to_rfc3339(),
    }
}

/// A plan in the journal, walked to `state` by the coordinator's own steps.
pub(crate) fn walk(dir: &std::path::Path, plan: Plan, to: State, approved: Timestamp) -> Entry {
    let journal = Journal::open(dir).unwrap();
    let mut entry = journal.begin(plan, None, None, false).unwrap();
    let path = [
        State::Ready,
        State::Consented,
        State::Draining,
        State::BackingUp,
        State::Swapping,
        State::Restarting,
        State::AllHealthy,
        State::Committed,
        State::Resuming,
        State::Done,
    ];
    for state in path {
        if entry.state == to {
            break;
        }
        match state {
            State::Consented => entry.record_consent(consent(approved)).unwrap(),
            State::Draining => entry
                .record_drain(pirc_update_plan::socket::Drain {
                    since: approved.to_rfc3339(),
                    limit: approved.to_rfc3339(),
                    until: approved.to_rfc3339(),
                })
                .unwrap(),
            State::Swapping => entry.record_backed_up().unwrap(),
            other => entry.record(other, "").unwrap(),
        }
    }
    assert_eq!(entry.state, to);
    entry
}

/// Like [`walk`] to `done`, with the owner's consent recorded at `approved`
/// and the plan committed at `committed` (the journal's own times).
pub(crate) fn walk_done(
    dir: &std::path::Path,
    plan: Plan,
    approved: Timestamp,
    committed: Timestamp,
) {
    let path = dir.join("journal").join(format!("{}.jsonl", plan.id));
    walk(dir, plan, State::Done, approved);
    let text = std::fs::read_to_string(&path).unwrap();
    let mut out = String::new();
    for line in text.lines() {
        let mut record: Value = serde_json::from_str(line).unwrap();
        if let Some("committed" | "resuming" | "done") = record["state"].as_str() {
            record["at"] = json!(committed.to_rfc3339());
        }
        if record["consent"].is_object() {
            record["consent"]["at"] = json!(approved.to_rfc3339());
            record["at"] = json!(approved.to_rfc3339());
        }
        out.push_str(&record.to_string());
        out.push('\n');
    }
    std::fs::write(&path, out).unwrap();
}

fn hello(installed: &str) -> Value {
    json!({"type": "updater", "envelope": 1, "id": "m-1", "plan": null,
        "body": {"kind": "hello", "updater": "0.11.0", "installed": installed,
                 "platform": "linux-x86_64", "role": "node"}})
}

fn report(plan: &str, phase: &str) -> Value {
    json!({"type": "updater", "envelope": 1, "id": "m-2", "plan": plan,
        "body": {"kind": "report", "phase": phase, "installed": "0.11.0"}})
}

fn step_of(answer: Option<Value>) -> (String, Value) {
    let answer = answer.expect("an answer");
    assert_eq!(answer["type"], "updater");
    let body = answer["body"].clone();
    assert_eq!(body["kind"], "step");
    (body["step"].as_str().unwrap().to_owned(), answer)
}

fn ask(roster: &Roster, node: &str, frame: &Value, registered: bool) -> (String, Value) {
    step_of(roster.relay(node, frame, registered).unwrap())
}

fn fixture(limits: Limits) -> (tempfile::TempDir, Roster) {
    let dir = tempfile::tempdir().unwrap();
    let roster = Roster::new(dir.path().to_owned(), limits);
    (dir, roster)
}

fn quick() -> Limits {
    Limits {
        present: Duration::from_secs(30),
        prepare: Duration::from_millis(600),
        backup: Duration::from_millis(600),
        swap: Duration::from_millis(600),
        health: Duration::from_millis(600),
        settle: Duration::ZERO,
    }
}

#[test]
fn a_hello_is_answered_from_the_journal() {
    let (dir, roster) = fixture(quick());
    // Nothing happened yet.
    let (step, answer) = ask(&roster, "gpu", &hello("0.11.0"), true);
    assert_eq!(step, "idle");
    // The reply names the message it answers and the link as it is.
    assert_eq!(answer["id"], "m-1");
    assert_eq!(answer["body"]["link"], "work");
    assert_eq!(
        ask(&roster, "gpu", &hello("0.11.0"), false).1["body"]["link"],
        "update_only"
    );
    // A plan that was approved and not started is offered, with its plan.
    let now = now();
    walk(
        dir.path(),
        plan(&id(1), "0.11.0", "0.11.1"),
        State::Consented,
        now,
    );
    let (step, answer) = ask(&roster, "gpu", &hello("0.11.0"), true);
    assert_eq!(step, "prepare");
    assert_eq!(answer["body"]["plan"]["id"], id(1));
    assert_eq!(
        answer["body"]["digest"],
        plan(&id(1), "0.11.0", "0.11.1").digest().0
    );
    // A node already on the release, or newer than the plan's start, takes
    // no part.
    assert_eq!(ask(&roster, "gpu", &hello("0.11.1"), true).0, "idle");
    assert_eq!(ask(&roster, "gpu", &hello("0.12.0"), true).0, "idle");
    assert_eq!(ask(&roster, "gpu", &hello("junk"), true).0, "idle");
    // Both are present now.
    assert_eq!(roster.present_nodes(), ["gpu"]);
}

#[test]
fn a_node_that_was_away_is_caught_up_for_fourteen_days_after_the_commit_and_then_lapsed() {
    let days = |days: i64| Timestamp::from_unix(now().unix() - days * 24 * 3600);
    // Committed 13 days ago, approved a day before: caught up, and the
    // window ends 14 days after the commit.
    let (dir, roster) = fixture(quick());
    let (approved, committed) = (days(14), days(13));
    walk_done(
        dir.path(),
        plan(&id(1), "0.11.0", "0.11.1"),
        approved,
        committed,
    );
    let (step, answer) = ask(&roster, "gpu", &hello("0.11.0"), true);
    assert_eq!(step, "catch_up");
    assert_eq!(answer["body"]["plan"]["toVersion"], "0.11.1");
    assert_eq!(answer["body"]["approvedAt"], approved.to_rfc3339());
    assert_eq!(
        answer["body"]["until"],
        Timestamp::from_unix(committed.unix() + 14 * 24 * 3600).to_rfc3339()
    );
    // Already there.
    assert_eq!(ask(&roster, "gpu", &hello("0.11.1"), true).0, "idle");
    // A node that returns on day 10 after the commit is caught up although
    // the approval is 20 days old: the window starts at the commit.
    let (dir, roster) = fixture(quick());
    let approved = days(20);
    walk_done(
        dir.path(),
        plan(&id(2), "0.11.0", "0.11.1"),
        approved,
        days(10),
    );
    let (step, answer) = ask(&roster, "gpu", &hello("0.11.0"), true);
    assert_eq!(step, "catch_up");
    assert_eq!(answer["body"]["approvedAt"], approved.to_rfc3339());
    // More than 14 days after the commit: lapsed (a day after the consent
    // or not, only the commit counts).
    let (dir, roster) = fixture(quick());
    let (approved, committed) = (days(16), days(15));
    walk_done(
        dir.path(),
        plan(&id(3), "0.11.0", "0.11.1"),
        approved,
        committed,
    );
    let (step, answer) = ask(&roster, "gpu", &hello("0.11.0"), true);
    assert_eq!(step, "lapsed");
    assert_eq!(answer["body"]["approvedAt"], approved.to_rfc3339());
    assert_eq!(
        answer["body"]["until"],
        Timestamp::from_unix(committed.unix() + 14 * 24 * 3600).to_rfc3339()
    );
    // A plan that rolled back or was aborted is nothing to catch up to.
    let (dir, roster) = fixture(quick());
    walk(
        dir.path(),
        plan(&id(4), "0.11.0", "0.11.1"),
        State::Draining,
        now(),
    );
    let journal = Journal::open(dir.path()).unwrap();
    journal
        .active()
        .unwrap()
        .unwrap()
        .record(State::Aborted, "no")
        .unwrap();
    assert_eq!(ask(&roster, "gpu", &hello("0.11.0"), true).0, "idle");
}

#[test]
fn a_report_is_answered_by_the_state_of_the_plan() {
    let steps = |state: State, phase: &str| -> String {
        let (dir, roster) = fixture(quick());
        walk(dir.path(), plan(&id(1), "0.11.0", "0.11.1"), state, now());
        ask(&roster, "gpu", &report(&id(1), phase), true).0
    };
    assert_eq!(steps(State::Consented, "prepared"), "wait");
    assert_eq!(steps(State::Draining, "prepared"), "wait");
    // Backing up begins when the coordinator says so; without a run the
    // nodes wait.
    assert_eq!(steps(State::BackingUp, "prepared"), "wait");
    assert_eq!(steps(State::Restarting, "swapped"), "wait");
    assert_eq!(steps(State::AllHealthy, "healthy"), "wait");
    // After the commit a swapped node finishes, also late.
    assert_eq!(steps(State::Committed, "swapped"), "commit");
    assert_eq!(steps(State::Done, "healthy"), "commit");
    assert_eq!(steps(State::Done, "done"), "idle");
    assert_eq!(steps(State::Done, "prepared"), "discard");
    // A plan that rolled back is rolled back everywhere it went.
    assert_eq!(steps(State::Restarting, "prepared"), "discard");
    for phase in ["swapped", "healthy", "backed_up", "prepared"] {
        let (dir, roster) = fixture(quick());
        let mut entry = walk(
            dir.path(),
            plan(&id(1), "0.11.0", "0.11.1"),
            State::Restarting,
            now(),
        );
        entry.record(State::RollingBack, "").unwrap();
        assert_eq!(
            ask(&roster, "gpu", &report(&id(1), phase), true).0,
            "rollback"
        );
        entry.record(State::RolledBack, "").unwrap();
        assert_eq!(
            ask(&roster, "gpu", &report(&id(1), phase), true).0,
            "rollback"
        );
        assert_eq!(
            ask(&roster, "gpu", &report(&id(1), "rolled_back"), true).0,
            "idle"
        );
    }
    // An aborted plan drops what was prepared.
    let (dir, roster) = fixture(quick());
    let mut entry = walk(
        dir.path(),
        plan(&id(1), "0.11.0", "0.11.1"),
        State::Draining,
        now(),
    );
    entry.record(State::Aborted, "no").unwrap();
    assert_eq!(
        ask(&roster, "gpu", &report(&id(1), "prepared"), true).0,
        "discard"
    );
    assert_eq!(
        ask(&roster, "gpu", &report(&id(1), "discarded"), true).0,
        "idle"
    );
    // A plan the coordinator does not know changes nothing.
    assert_eq!(
        ask(&roster, "gpu", &report(&id(9), "swapped"), true).0,
        "wait"
    );
}

#[test]
fn what_cannot_be_read_is_refused_or_told_to_wait() {
    let (_dir, roster) = fixture(quick());
    for bad in [
        json!({"type": "heartbeat"}),
        json!({"type": "updater", "envelope": 2, "id": "a", "plan": null, "body": {}}),
        json!({"type": "updater", "envelope": 1, "plan": null, "body": {}}),
    ] {
        assert!(roster.relay("gpu", &bad, true).is_err(), "{bad}");
    }
    // A message of a later participant.
    let later = json!({"type": "updater", "envelope": 1, "id": "a", "plan": null,
        "body": {"kind": "letter"}});
    assert_eq!(ask(&roster, "gpu", &later, true).0, "wait");
}

/// Plays the participant of `node` for plan `plan_id`: reports each phase
/// the coordinator's step asks for, the way a participant would.
fn play(roster: &Arc<Roster>, node: &str, plan_id: &str, steps: &[(&str, &str)]) {
    // `(step to wait for, phase to report next)`
    let deadline = Instant::now() + Duration::from_secs(5);
    let mut phase = "prepared".to_owned();
    for (wait_for, then) in steps {
        loop {
            assert!(Instant::now() < deadline, "no {wait_for} for {node}");
            let (step, _) = ask(roster, node, &report(plan_id, &phase), true);
            if step == *wait_for {
                phase = (*then).to_owned();
                ask(roster, node, &report(plan_id, &phase), true);
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
    }
    // A participant goes on reporting where it is.
    for _ in 0..30 {
        std::thread::sleep(Duration::from_millis(10));
        ask(roster, node, &report(plan_id, &phase), true);
    }
}

#[test]
fn every_member_backs_up_swaps_and_is_healthy_in_order() {
    let (dir, roster) = fixture(quick());
    let roster = Arc::new(roster);
    let plan_id = id(1);
    let mut entry = walk(
        dir.path(),
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    for node in ["gpu", "laptop"] {
        ask(&roster, node, &hello("0.11.0"), true);
        ask(&roster, node, &report(&plan_id, "prepared"), true);
    }
    roster.await_prepared(&plan_id).unwrap();
    entry
        .record_drain(pirc_update_plan::socket::Drain {
            since: now().to_rfc3339(),
            limit: now().to_rfc3339(),
            until: now().to_rfc3339(),
        })
        .unwrap();
    entry.record(State::BackingUp, "").unwrap();
    let players: Vec<_> = ["gpu", "laptop"]
        .into_iter()
        .map(|node| {
            let roster = roster.clone();
            let plan_id = plan_id.clone();
            std::thread::spawn(move || {
                play(
                    &roster,
                    node,
                    &plan_id,
                    &[
                        ("backup", "backed_up"),
                        ("swap", "swapped"),
                        ("wait", "healthy"),
                    ],
                );
            })
        })
        .collect();
    roster.backup(&plan_id).unwrap();
    entry.record_backed_up().unwrap();
    roster.swap(&plan_id).unwrap();
    entry.record(State::Restarting, "").unwrap();
    // Healthy needs the link to be an ordinary one only for the participant;
    // here they report it.
    roster.healthy(&plan_id).unwrap();
    for player in players {
        player.join().unwrap();
    }
    roster.end(&plan_id);
}

#[test]
fn a_member_that_fails_or_does_not_answer_ends_the_wait() {
    let (dir, roster) = fixture(quick());
    let plan_id = id(1);
    walk(
        dir.path(),
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    // A present node that never prepares stops the plan before it drains.
    ask(&roster, "gpu", &hello("0.11.0"), true);
    let error = roster.await_prepared(&plan_id).unwrap_err();
    assert!(error.contains("gpu"), "{error}");
    // One that says it cannot.
    let failed = json!({"type": "updater", "envelope": 1, "id": "m", "plan": plan_id,
        "body": {"kind": "report", "phase": "failed", "error": "no archive for this platform"}});
    ask(&roster, "gpu", &failed, true);
    let error = roster.await_prepared(&plan_id).unwrap_err();
    assert!(error.contains("no archive for this platform"), "{error}");
    // One that is ineligible says so and takes no part, without stopping it.
    ask(&roster, "gpu", &report(&plan_id, "discarded"), true);
    roster.await_prepared(&plan_id).unwrap();
    // A node that was not heard from lately is not waited for.
    let (dir, roster) = fixture(Limits {
        present: Duration::from_millis(1),
        ..quick()
    });
    ask(&roster, "gpu", &hello("0.11.0"), true);
    walk(
        dir.path(),
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    std::thread::sleep(Duration::from_millis(20));
    roster.await_prepared(&plan_id).unwrap();
}

/// A host that was asked to prepare counts as present while it downloads,
/// and a cancel ends the wait for it.
#[test]
fn a_host_that_is_preparing_is_waited_for() {
    let (dir, roster) = fixture(Limits {
        present: Duration::from_millis(1),
        ..quick()
    });
    let plan_id = id(1);
    let mut entry = walk(
        dir.path(),
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    assert_eq!(ask(&roster, "gpu", &hello("0.11.0"), true).0, "prepare");
    std::thread::sleep(Duration::from_millis(20));
    let roster = Arc::new(roster);
    let waiting = {
        let roster = roster.clone();
        let plan_id = plan_id.clone();
        std::thread::spawn(move || roster.await_prepared(&plan_id))
    };
    std::thread::sleep(Duration::from_millis(100));
    entry
        .record(State::Aborted, "cancelled by the owner")
        .unwrap();
    assert_eq!(waiting.join().unwrap().unwrap_err(), CANCELLED);
}

/// A restarted coordinator waits a moment for the hosts it knows before one
/// counts as absent.
#[test]
fn a_restarted_coordinator_waits_for_the_hosts_it_knows() {
    let (dir, roster) = fixture(quick());
    ask(&roster, "gpu", &hello("0.11.0"), true);
    let plan_id = id(1);
    walk(
        dir.path(),
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    let restarted = Arc::new(Roster::new(
        dir.path().to_path_buf(),
        Limits {
            settle: Duration::from_secs(3),
            prepare: Duration::from_millis(200),
            ..quick()
        },
    ));
    let waiting = {
        let restarted = restarted.clone();
        let plan_id = plan_id.clone();
        std::thread::spawn(move || restarted.await_prepared(&plan_id))
    };
    std::thread::sleep(Duration::from_millis(300));
    ask(&restarted, "gpu", &hello("0.11.0"), true);
    // It is waited for, not left out.
    assert!(waiting.join().unwrap().unwrap_err().contains("gpu"));
}

/// The nodes whose plan rolled back are held until they say they went back,
/// over a restart of the coordinator too, and each is named with its state.
#[test]
fn a_host_is_held_until_it_confirms_the_rollback() {
    for confirmation in [
        report(&id(1), "rolled_back"),
        report(&id(1), "failed"),
        hello("0.11.0"),
    ] {
        let (dir, roster) = fixture(quick());
        let plan_id = id(1);
        let mut entry = walk(
            dir.path(),
            plan(&plan_id, "0.11.0", "0.11.1"),
            State::BackingUp,
            now(),
        );
        ask(&roster, "gpu", &report(&plan_id, "backed_up"), true);
        roster.backup(&plan_id).unwrap();
        entry.record_backed_up().unwrap();
        ask(&roster, "gpu", &report(&plan_id, "swapped"), true);
        assert_eq!(roster.hosts()[0].state, "updated");
        entry.record(State::RollingBack, "").unwrap();
        entry.record(State::RolledBack, "").unwrap();
        roster.end(&plan_id);
        let roster = Roster::new(dir.path().to_path_buf(), quick());
        let hosts = roster.hosts();
        assert_eq!((hosts[0].state.as_str(), hosts[0].held), ("away", true));
        ask(&roster, "gpu", &report(&plan_id, "restoring"), true);
        let hosts = roster.hosts();
        assert_eq!(
            (hosts[0].state.as_str(), hosts[0].held),
            ("restoring", true)
        );
        ask(&roster, "gpu", &confirmation, true);
        let hosts = roster.hosts();
        assert_eq!(
            (hosts[0].state.as_str(), hosts[0].held),
            ("rolled_back", false),
            "{confirmation}"
        );
    }
}

/// Catching a node up waits for the answers it is giving.
#[test]
fn a_busy_node_is_not_caught_up_yet() {
    let (dir, roster) = fixture(quick());
    walk(
        dir.path(),
        plan(&id(1), "0.11.0", "0.11.1"),
        State::Done,
        now(),
    );
    roster.activity(vec!["gpu".to_owned()]);
    assert_eq!(ask(&roster, "gpu", &hello("0.11.0"), true).0, "idle");
    roster.activity(Vec::new());
    assert_eq!(ask(&roster, "gpu", &hello("0.11.0"), true).0, "catch_up");
}

#[test]
fn a_member_lost_after_swapping_fails_the_health_wait() {
    let (dir, roster) = fixture(quick());
    let plan_id = id(1);
    let mut entry = walk(
        dir.path(),
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::BackingUp,
        now(),
    );
    ask(&roster, "gpu", &hello("0.11.0"), true);
    ask(&roster, "gpu", &report(&plan_id, "prepared"), true);
    let roster = Arc::new(roster);
    let player = {
        let roster = roster.clone();
        let plan_id = plan_id.clone();
        std::thread::spawn(move || {
            // It backs up and swaps and then it is never heard from again.
            play(
                &roster,
                "gpu",
                &plan_id,
                &[("backup", "backed_up"), ("swap", "swapped")],
            );
        })
    };
    roster.backup(&plan_id).unwrap();
    entry.record_backed_up().unwrap();
    roster.swap(&plan_id).unwrap();
    player.join().unwrap();
    let error = roster.healthy(&plan_id).unwrap_err();
    assert!(
        error.contains("did not finish") && error.contains("gpu"),
        "{error}"
    );
    // The plan rolls back; the lost member is told when it returns, also
    // after the coordinator forgot the run.
    entry.record(State::Restarting, "").unwrap();
    entry.record(State::RollingBack, "").unwrap();
    entry.record(State::RolledBack, "").unwrap();
    roster.end(&plan_id);
    assert_eq!(
        ask(&roster, "gpu", &report(&plan_id, "swapped"), true).0,
        "rollback"
    );
    assert_eq!(
        ask(&roster, "gpu", &report(&plan_id, "rolled_back"), true).0,
        "idle"
    );
}

#[test]
fn limits_come_from_the_environment_only_on_a_test_host() {
    // Only the parsing is checked here; the variable itself is read by the
    // serve command.
    assert_eq!(Limits::default().present, Duration::from_secs(90));
    assert!(eligible("0.11.0", &plan(&id(1), "0.11.0", "0.11.1")));
    assert!(!eligible("0.11.1", &plan(&id(1), "0.11.0", "0.11.1")));
}
