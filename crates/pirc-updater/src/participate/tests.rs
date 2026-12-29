use std::cell::Cell;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use pirc_release_info::Asset;
use pirc_update_plan::socket::Drain;
use pirc_update_plan::{NativeMode, Role};
use rusqlite::Connection;

use super::*;
use crate::cross::tests::{id, plan, walk, walk_done};
use crate::cross::{Cross, Limits, Roster};
use crate::journal::Journal;
use crate::native::releases::{EXECUTABLES, Releases};
use crate::native::service::Manager;
use crate::native::{Registered, archive_change};

/// The node's service manager: every service runs in process 7, unless the
/// release `current` names is the one that fails.
#[derive(Clone)]
struct Services {
    root: PathBuf,
    commands: Arc<Mutex<Vec<String>>>,
    failing_on: Arc<Mutex<Option<String>>>,
}

impl Runner for Services {
    fn run(&self, program: &str, args: &[String]) -> Result<String, String> {
        let line = format!("{program} {}", args.join(" "));
        self.commands.lock().unwrap().push(line);
        if args.iter().any(|arg| arg == "show") {
            let current = Releases::new(&self.root).current().unwrap_or_default();
            let failing = self.failing_on.lock().unwrap().clone();
            return Ok(if failing.as_deref() == Some(current.as_str()) {
                "ActiveState=failed\nMainPID=0\n".to_owned()
            } else {
                "ActiveState=active\nMainPID=7\n".to_owned()
            });
        }
        Ok(String::new())
    }
}

/// GitHub, played: the release is what the plan names, and its archive is
/// a directory of executables.
struct Offline {
    root: PathBuf,
    fail: Arc<Mutex<Option<String>>>,
}

impl Source for Offline {
    fn check(&self, native: &Native, offered: &Plan, id: &str) -> Result<Checked, String> {
        if let Some(problem) = self.fail.lock().unwrap().clone() {
            return Err(problem);
        }
        let installed = native.installed()?.to_string();
        Ok(Checked {
            plan: Plan {
                id: id.to_owned(),
                consent: Consent::Participant,
                install: native.registration.plan_install(),
                from_version: installed.clone(),
                changes: vec![archive_change(&installed, &"3".repeat(64))],
                created_at: now().to_rfc3339(),
                ..offered.clone()
            },
            archive: Asset {
                name: format!("pirc-v{}-linux-x86_64.tar.gz", offered.to_version),
                platform: "linux-x86_64".to_owned(),
                sha256: "3".repeat(64),
                size: 1,
            },
            waiting_until: Timestamp::from_unix(0),
            early: false,
            snapshot_transcripts: false,
        })
    }

    fn fetch(&self, _: &Native, checked: &Checked) -> Result<(), String> {
        let bin = self
            .root
            .join("releases")
            .join(&checked.plan.to_version)
            .join("bin");
        fs::create_dir_all(&bin).map_err(|error| error.to_string())?;
        for name in EXECUTABLES {
            fs::write(bin.join(name), &checked.plan.to_version).map_err(|e| e.to_string())?;
        }
        Ok(())
    }
}

struct Host {
    _dir: tempfile::TempDir,
    root: PathBuf,
    state: PathBuf,
    node_state: PathBuf,
    /// The coordinator's state directory.
    coordinator: PathBuf,
    commands: Arc<Mutex<Vec<String>>>,
    failing_on: Arc<Mutex<Option<String>>>,
    prepare_fails: Arc<Mutex<Option<String>>>,
}

fn rows(path: &Path) -> i64 {
    Connection::open(path)
        .unwrap()
        .query_row("SELECT count(*) FROM notes", [], |row| row.get(0))
        .unwrap()
}

/// A node host running 0.11.0 and a coordinator's state directory.
fn host() -> Host {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("pirc");
    let bin = root.join("releases/0.11.0/bin");
    fs::create_dir_all(&bin).unwrap();
    for name in EXECUTABLES {
        fs::write(bin.join(name), "0.11.0").unwrap();
    }
    Releases::new(&root).switch("0.11.0").unwrap();
    let node_state = dir.path().join("node-state");
    fs::create_dir_all(&node_state).unwrap();
    Connection::open(node_state.join("gateway.sqlite"))
        .unwrap()
        .execute_batch(
            "PRAGMA journal_mode = WAL;
             CREATE TABLE notes (body TEXT NOT NULL);
             INSERT INTO notes VALUES ('before');",
        )
        .unwrap();
    let state = dir.path().join("updater");
    Registration {
        mode: NativeMode::User,
        root: root.clone(),
        platform: "linux-x86_64".to_owned(),
        manager: Manager::SystemdUser,
        services: vec![Registered {
            role: Role::Node,
            name: "pirc-node.service".to_owned(),
            state: Some(node_state.clone()),
        }],
    }
    .write(&state)
    .unwrap();
    let coordinator = dir.path().join("coordinator");
    fs::create_dir_all(&coordinator).unwrap();
    Host {
        _dir: dir,
        root,
        state,
        node_state,
        coordinator,
        commands: Arc::default(),
        failing_on: Arc::default(),
        prepare_fails: Arc::default(),
    }
}

impl Host {
    fn participant(&self) -> Participant {
        let services = Services {
            root: self.root.clone(),
            commands: self.commands.clone(),
            failing_on: self.failing_on.clone(),
        };
        let mut setup = Setup::new(self.state.clone(), None, Duration::ZERO);
        setup.runner = Box::new(move || Box::new(services.clone()));
        setup.source = Box::new(Offline {
            root: self.root.clone(),
            fail: self.prepare_fails.clone(),
        });
        setup.pause = Duration::ZERO;
        setup.catch_up_health = Duration::from_secs(0);
        Participant::new(setup)
    }

    fn current(&self) -> String {
        Releases::new(&self.root).current().unwrap()
    }

    fn journal(&self) -> Journal {
        Journal::open(&self.state).unwrap()
    }

    fn last(&self) -> Option<Entry> {
        self.journal().last().unwrap()
    }
}

/// The line to the coordinator, in process: the message goes through the
/// coordinator's own answer, as the Gateway's relay would carry it.
struct Direct<'a> {
    roster: &'a Roster,
    /// The node's link is an ordinary one.
    registered: &'a Cell<bool>,
    /// No answer reaches the node (the Gateway restarts).
    down: &'a Cell<bool>,
    count: u64,
}

impl Line for Direct<'_> {
    fn ask(&mut self, plan: Option<&str>, message: &Message) -> Result<Option<Step>, String> {
        if self.down.get() {
            return Ok(None);
        }
        self.count += 1;
        let frame = json!({"type": "updater", "envelope": 1, "id": format!("m-{}", self.count),
            "plan": plan, "body": message});
        let answer = self
            .roster
            .relay("gpu", &frame, self.registered.get())
            .map_err(|failure| failure.message)?;
        Ok(answer.and_then(|answer| serde_json::from_value(answer["body"].clone()).ok()))
    }
}

fn quick() -> Limits {
    Limits {
        present: Duration::from_secs(30),
        prepare: Duration::from_secs(5),
        backup: Duration::from_secs(5),
        swap: Duration::from_secs(5),
        health: Duration::from_secs(5),
        settle: Duration::ZERO,
    }
}

/// Rounds until `done` says so (or too many).
fn rounds(participant: &mut Participant, line: &mut dyn Line, mut done: impl FnMut() -> bool) {
    for _ in 0..400 {
        if done() {
            return;
        }
        participant.round(line).unwrap();
        std::thread::sleep(Duration::from_millis(5));
    }
    panic!("the participant did not get there");
}

fn drain() -> Drain {
    let at = now().to_rfc3339();
    Drain {
        since: at.clone(),
        limit: at.clone(),
        until: at,
    }
}

#[test]
fn a_plan_across_a_node_host_prepares_backs_up_swaps_and_commits_in_order() {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    let plan_id = id(1);
    let mut entry = walk(
        &host.coordinator,
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    let (registered, down) = (Cell::new(false), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let mut participant = host.participant();
    // The preflight: prepared before the Gateway drains.
    rounds(&mut participant, &mut line, || {
        host.last().is_some_and(|entry| entry.state == State::Ready)
    });
    assert_eq!(host.current(), "0.11.0");
    assert!(host.root.join("releases/0.11.1").is_dir());
    // It reports `prepared` on its next round.
    participant.round(&mut line).unwrap();
    roster.await_prepared(&plan_id).unwrap();
    entry.record_drain(drain()).unwrap();
    entry.record(State::BackingUp, "").unwrap();

    // The coordinator's worker, in a thread, as it runs a drained plan.
    let swap_done = Arc::new(AtomicBool::new(false));
    let gateway_up = Arc::new(AtomicBool::new(false));
    let handle = {
        let roster = roster.clone();
        let plan_id = plan_id.clone();
        let (swap_done, gateway_up) = (swap_done.clone(), gateway_up.clone());
        std::thread::spawn(move || {
            roster.backup(&plan_id).unwrap();
            entry.record_backed_up().unwrap();
            roster.swap(&plan_id).unwrap();
            entry.record(State::Restarting, "").unwrap();
            // The Gateway host restarts; the nodes may register with the
            // new one when it is up.
            swap_done.store(true, Ordering::SeqCst);
            while !gateway_up.load(Ordering::SeqCst) {
                std::thread::sleep(Duration::from_millis(5));
            }
            roster.healthy(&plan_id).unwrap();
            entry.record(State::AllHealthy, "").unwrap();
            entry.record(State::Committed, "").unwrap();
            entry.record(State::Resuming, "").unwrap();
            entry.record(State::Done, "").unwrap();
            roster.end(&plan_id);
        })
    };
    // The Gateway is away for a while after the node swapped (it restarts):
    // nothing gets through, and the participant carries on afterwards.
    let mut away = 0;
    rounds(&mut participant, &mut line, || {
        if swap_done.load(Ordering::SeqCst) {
            if away == 0 {
                down.set(true);
            }
            away += 1;
            if away == 20 {
                down.set(false);
                // The node registers with the new Gateway.
                registered.set(true);
                gateway_up.store(true, Ordering::SeqCst);
            }
        }
        host.last().map(|entry| entry.state) == Some(State::Done)
    });
    handle.join().unwrap();
    assert!(away >= 20);
    assert_eq!(host.current(), "0.11.1");
    let last = host.last().unwrap();
    assert_eq!(last.plan.id, plan_id);
    assert_eq!(last.plan.consent, Consent::Participant);
    assert!(last.backed_up);
    // The node was restarted once, after the release switched.
    let restarts = host
        .commands
        .lock()
        .unwrap()
        .iter()
        .filter(|command| command.contains("restart pirc-node.service"))
        .count();
    assert_eq!(restarts, 1);
    // The previous release stays for a rollback by hand.
    assert!(host.root.join("releases/0.11.0").is_dir());
    // Idle afterwards: it says hello again and is told nothing.
    participant.round(&mut line).unwrap();
    participant.round(&mut line).unwrap();
    assert_eq!(host.last().unwrap().state, State::Done);
}

#[test]
fn a_participant_lost_after_swapping_rolls_back_with_the_same_plan_when_it_returns() {
    let host = host();
    let roster = Arc::new(Roster::new(
        host.coordinator.clone(),
        Limits {
            health: Duration::from_millis(400),
            ..quick()
        },
    ));
    let plan_id = id(1);
    let mut entry = walk(
        &host.coordinator,
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    let (registered, down) = (Cell::new(false), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let mut participant = host.participant();
    rounds(&mut participant, &mut line, || {
        host.last().is_some_and(|entry| entry.state == State::Ready)
    });
    // It reports `prepared` on its next round.
    participant.round(&mut line).unwrap();
    roster.await_prepared(&plan_id).unwrap();
    entry.record_drain(drain()).unwrap();
    entry.record(State::BackingUp, "").unwrap();
    // Something the node wrote before the update.
    let before = rows(&host.node_state.join("gateway.sqlite"));
    let coordinator = {
        let roster = roster.clone();
        let plan_id = plan_id.clone();
        std::thread::spawn(move || {
            roster.backup(&plan_id).unwrap();
            entry.record_backed_up().unwrap();
            roster.swap(&plan_id).unwrap();
            entry.record(State::Restarting, "").unwrap();
            // The node is never heard from again: the plan rolls back.
            let error = roster.healthy(&plan_id).unwrap_err();
            assert!(error.contains("gpu"), "{error}");
            entry.record(State::RollingBack, &error).unwrap();
            entry.record(State::RolledBack, "").unwrap();
            roster.end(&plan_id);
        })
    };
    rounds(&mut participant, &mut line, || {
        host.last()
            .is_some_and(|entry| entry.state == State::Restarting)
    });
    assert_eq!(host.current(), "0.11.1");
    // It reports that it swapped, and then is lost.
    participant.round(&mut line).unwrap();
    participant.round(&mut line).unwrap();
    // The new release wrote to the node's database, then the host was lost.
    Connection::open(host.node_state.join("gateway.sqlite"))
        .unwrap()
        .execute("INSERT INTO notes VALUES ('new release')", [])
        .unwrap();
    down.set(true);
    coordinator.join().unwrap();
    // It returns: the same plan is rolled back, and the state with it.
    down.set(false);
    rounds(&mut participant, &mut line, || {
        host.last()
            .is_some_and(|entry| entry.state == State::RolledBack)
    });
    assert_eq!(host.current(), "0.11.0");
    assert_eq!(host.last().unwrap().plan.id, plan_id);
    assert_eq!(rows(&host.node_state.join("gateway.sqlite")), before);
    // The coordinator is told, and then it hears hello.
    participant.round(&mut line).unwrap();
    participant.round(&mut line).unwrap();
    assert_eq!(host.acked(), plan_id);
}

/// A participant that has prepared and backed up, with the coordinator's
/// plan about to swap: its own journal says `swapping`.
fn backed_up_host() -> (Host, Arc<Roster>, String, Entry) {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    let plan_id = id(1);
    let entry = walk(
        &host.coordinator,
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    let mut participant = host.participant();
    let (registered, down) = (Cell::new(false), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    rounds(&mut participant, &mut line, || {
        host.last().is_some_and(|entry| entry.state == State::Ready)
    });
    let native = participant.open().unwrap();
    let mut own = native.journal().unwrap().active().unwrap().unwrap();
    participant.backup(&native, &mut own).unwrap();
    assert_eq!(own.state, State::Swapping);
    drop(native);
    (host, roster, plan_id, entry)
}

/// The plan ends before the swap, both ways: the coordinator aborts it, or
/// rolls it back after another host failed. The node keeps what it wrote
/// since its backup, and drops the backup.
#[test]
fn a_plan_ended_before_the_swap_leaves_the_host_as_it_was() {
    for rolled_back in [false, true] {
        let (host, roster, plan_id, mut entry) = backed_up_host();
        entry.record_drain(drain()).unwrap();
        entry.record(State::BackingUp, "").unwrap();
        if rolled_back {
            entry.record_backed_up().unwrap();
            entry.record(State::RollingBack, "another node").unwrap();
            entry.record(State::RolledBack, "").unwrap();
        } else {
            entry.record(State::Aborted, "the backup failed").unwrap();
        }
        Connection::open(host.node_state.join("gateway.sqlite"))
            .unwrap()
            .execute("INSERT INTO notes VALUES ('after the backup')", [])
            .unwrap();
        let (registered, down) = (Cell::new(true), Cell::new(false));
        let mut line = Direct {
            roster: &roster,
            registered: &registered,
            down: &down,
            count: 0,
        };
        let mut participant = host.participant();
        rounds(&mut participant, &mut line, || {
            host.journal().active().unwrap().is_none()
        });
        assert_eq!(host.current(), "0.11.0");
        assert_eq!(rows(&host.node_state.join("gateway.sqlite")), 2);
        assert!(!host.state.join("snapshots").join(&plan_id).exists());
        // Nothing was stopped or restarted.
        assert!(
            host.commands
                .lock()
                .unwrap()
                .iter()
                .all(|command| { !command.contains(" stop ") && !command.contains(" restart ") })
        );
    }
}

/// A finished return by hand in `dir`'s journal.
fn returned(dir: &Path, n: u8, from: &str, to: &str) {
    let mut back = plan(&id(n), from, to);
    back.action = Action::Rollback;
    back.consent = Consent::OwnerCli;
    back.release = None;
    back.created_at = now().to_rfc3339();
    let journal = Journal::open(dir).unwrap();
    let mut entry = journal.begin(back, None, None, false).unwrap();
    for state in [
        State::Ready,
        State::Swapping,
        State::Restarting,
        State::AllHealthy,
    ] {
        entry.record(state, "").unwrap();
    }
    entry.record(State::Committed, "").unwrap();
    entry.record(State::Done, "").unwrap();
}

/// A return by hand, on either host, is the last word: the version taken
/// back is not installed again.
#[test]
fn a_version_taken_back_by_hand_is_not_installed_again() {
    for on_the_node in [false, true] {
        let host = host();
        let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
        let approved = Timestamp::from_unix(now().unix() - 3600);
        walk(
            &host.coordinator,
            plan(&id(1), "0.11.0", "0.11.1"),
            State::Done,
            approved,
        );
        // The journal orders plans by file time until it reads its own.
        std::thread::sleep(Duration::from_millis(20));
        if on_the_node {
            returned(&host.state, 2, "0.11.1", "0.11.0");
        } else {
            returned(&host.coordinator, 2, "0.11.1", "0.11.0");
        }
        let (registered, down) = (Cell::new(true), Cell::new(false));
        let mut line = Direct {
            roster: &roster,
            registered: &registered,
            down: &down,
            count: 0,
        };
        let mut participant = host.participant();
        for _ in 0..5 {
            participant.round(&mut line).unwrap();
        }
        assert_eq!(host.current(), "0.11.0", "on the node: {on_the_node}");
        assert!(host.journal().active().unwrap().is_none());
    }
}

/// A version that fails here is tried again after a wait that grows, and a
/// withdrawn one not at all.
#[test]
fn a_failing_catch_up_waits_longer_each_time() {
    for (problem, again) in [("no space left", true), ("0.11.1 was withdrawn", false)] {
        let host = host();
        let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
        walk(
            &host.coordinator,
            plan(&id(1), "0.11.0", "0.11.1"),
            State::Done,
            now(),
        );
        *host.prepare_fails.lock().unwrap() = Some(problem.to_owned());
        let (registered, down) = (Cell::new(true), Cell::new(false));
        let mut line = Direct {
            roster: &roster,
            registered: &registered,
            down: &down,
            count: 0,
        };
        let tries = || {
            std::fs::read_dir(host.state.join("journal"))
                .unwrap()
                .count()
        };
        let mut participant = host.participant();
        for _ in 0..8 {
            participant.round(&mut line).unwrap();
        }
        assert_eq!(tries(), 1, "{problem}");
        // The wait is over.
        let path = host.state.join(BACKOFF);
        let mut kept: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
        assert_eq!(kept["tries"], 1);
        kept["notBefore"] = json!(0);
        fs::write(&path, kept.to_string()).unwrap();
        for _ in 0..8 {
            participant.round(&mut line).unwrap();
        }
        assert_eq!(tries(), if again { 2 } else { 1 }, "{problem}");
        if again {
            let kept: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
            let wait = kept["notBefore"].as_i64().unwrap() - now().unix();
            assert!((110..=120).contains(&wait), "{wait}");
        }
    }
}

impl Host {
    fn restarts(&self) -> usize {
        self.commands
            .lock()
            .unwrap()
            .iter()
            .filter(|command| command.contains("restart pirc-node.service"))
            .count()
    }

    fn write_row(&self, text: &str) {
        Connection::open(self.node_state.join("gateway.sqlite"))
            .unwrap()
            .execute("INSERT INTO notes VALUES (?1)", [text])
            .unwrap();
    }

    fn rows(&self) -> i64 {
        rows(&self.node_state.join("gateway.sqlite"))
    }

    /// The participant's own unfinished entry, moved on by `change`, as if
    /// the updater was cut right after it.
    fn cut_after(&self, change: impl FnOnce(&mut Entry)) {
        let mut entry = self.journal().active().unwrap().unwrap();
        change(&mut entry);
    }
}

/// The updater is cut between recording the swap and restarting the node,
/// or between switching the release and recording it: the node is restarted
/// on the new release before anything counts.
#[test]
fn a_swap_cut_short_is_finished_at_the_next_start() {
    for recorded in [false, true] {
        let (host, ..) = backed_up_host();
        Releases::new(&host.root).switch("0.11.1").unwrap();
        if recorded {
            host.cut_after(|entry| entry.record(State::Restarting, "").unwrap());
        }
        let mut participant = host.participant();
        participant.recover().unwrap();
        assert_eq!(host.restarts(), 1, "recorded: {recorded}");
        assert_eq!(
            host.journal().active().unwrap().unwrap().state,
            State::Restarting
        );
        assert!(!participant.resume().unwrap());
        assert_eq!(host.restarts(), 1);
    }
}

/// A rollback cut at any point goes on by itself, also while the node is
/// down, and reports what it is doing.
#[test]
fn a_rollback_cut_short_is_finished_without_the_coordinator() {
    let (host, ..) = backed_up_host();
    Releases::new(&host.root).switch("0.11.1").unwrap();
    host.cut_after(|entry| entry.record(State::Restarting, "").unwrap());
    host.write_row("by the new release");
    host.cut_after(|entry| entry.record(State::RollingBack, "").unwrap());
    let mut participant = host.participant();
    let native = participant.open().unwrap();
    let (_, message, _) = participant.what_to_say(&native).unwrap();
    assert!(matches!(
        message,
        Message::Report {
            phase: Phase::Restoring,
            ..
        }
    ));
    drop(native);
    participant.recover().unwrap();
    assert_eq!(host.current(), "0.11.0");
    assert_eq!(host.rows(), 1);
    assert_eq!(host.last().unwrap().state, State::RolledBack);
}

/// Cut after the state was restored and before that was recorded: what the
/// node wrote since is kept.
#[test]
fn a_restored_snapshot_is_not_restored_again() {
    let (host, ..) = backed_up_host();
    Releases::new(&host.root).switch("0.11.1").unwrap();
    host.cut_after(|entry| entry.record(State::Restarting, "").unwrap());
    host.cut_after(|entry| entry.record(State::RollingBack, "").unwrap());
    let participant = host.participant();
    let native = participant.open().unwrap();
    let entry = native.journal().unwrap().active().unwrap().unwrap();
    native
        .put_back(&entry, "0.11.0", Duration::ZERO, true)
        .unwrap();
    drop(native);
    host.write_row("after the restore");
    host.participant().recover().unwrap();
    assert_eq!(host.rows(), 2);
    assert_eq!(host.last().unwrap().state, State::RolledBack);
}

/// A rollback that could not be done is tried again after a start.
#[test]
fn a_failed_rollback_is_tried_again() {
    let (host, ..) = backed_up_host();
    Releases::new(&host.root).switch("0.11.1").unwrap();
    host.cut_after(|entry| entry.record(State::Restarting, "").unwrap());
    *host.failing_on.lock().unwrap() = Some("0.11.0".to_owned());
    host.cut_after(|entry| entry.record(State::RollingBack, "").unwrap());
    host.participant().recover().unwrap();
    let entry = host.journal().active().unwrap().unwrap();
    assert_eq!(entry.state, State::RecoveryRequired);
    assert!(entry.note.contains("pirc-node.service"), "{}", entry.note);
    *host.failing_on.lock().unwrap() = None;
    host.participant().recover().unwrap();
    assert_eq!(host.last().unwrap().state, State::RolledBack);
}

impl Host {
    fn acked(&self) -> String {
        fs::read_to_string(self.state.join(ACK)).unwrap_or_default()
    }
}

#[test]
fn a_node_that_cannot_stay_up_puts_its_release_back_and_stops_the_plan() {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    let plan_id = id(1);
    let mut entry = walk(
        &host.coordinator,
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    *host.failing_on.lock().unwrap() = Some("0.11.1".to_owned());
    let (registered, down) = (Cell::new(false), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let mut participant = host.participant();
    rounds(&mut participant, &mut line, || {
        host.last().is_some_and(|entry| entry.state == State::Ready)
    });
    // It reports `prepared` on its next round.
    participant.round(&mut line).unwrap();
    roster.await_prepared(&plan_id).unwrap();
    entry.record_drain(drain()).unwrap();
    entry.record(State::BackingUp, "").unwrap();
    let coordinator = {
        let roster = roster.clone();
        let plan_id = plan_id.clone();
        std::thread::spawn(move || {
            roster.backup(&plan_id).unwrap();
            entry.record_backed_up().unwrap();
            let error = roster.swap(&plan_id).unwrap_err();
            roster.end(&plan_id);
            error
        })
    };
    rounds(&mut participant, &mut line, || {
        host.last()
            .is_some_and(|entry| entry.state == State::RolledBack)
    });
    // The end is reported: it cannot go on.
    participant.round(&mut line).unwrap();
    let error = coordinator.join().unwrap();
    assert!(
        error.contains("cannot go on") && error.contains("pirc-node.service"),
        "{error}"
    );
    assert_eq!(host.current(), "0.11.0");
}

#[test]
fn a_node_that_cannot_prepare_says_so_and_does_not_try_again() {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    let plan_id = id(1);
    walk(
        &host.coordinator,
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    *host.prepare_fails.lock().unwrap() = Some("no archive for linux-x86_64".to_owned());
    let (registered, down) = (Cell::new(true), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let mut participant = host.participant();
    // Hello, prepare (which fails), then the end is reported once.
    rounds(&mut participant, &mut line, || host.acked() == plan_id);
    let error = roster.await_prepared(&plan_id).unwrap_err();
    assert!(error.contains("no archive for linux-x86_64"), "{error}");
    assert_eq!(host.current(), "0.11.0");
    // The same plan is not tried again.
    participant.round(&mut line).unwrap();
    participant.round(&mut line).unwrap();
    assert_eq!(
        host.journal().last().unwrap().unwrap().state,
        State::Aborted
    );
}

#[test]
fn a_node_that_was_away_is_caught_up_on_its_own_while_the_update_is_fresh() {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    let approved = Timestamp::from_unix(now().unix() - 24 * 3600);
    walk(
        &host.coordinator,
        plan(&id(1), "0.11.0", "0.11.1"),
        State::Done,
        approved,
    );
    let (registered, down) = (Cell::new(false), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let mut participant = host.participant();
    // Swapped, but not registered yet: nothing is committed.
    rounds(&mut participant, &mut line, || {
        host.last()
            .is_some_and(|entry| entry.state == State::Restarting)
    });
    assert_eq!(host.current(), "0.11.1");
    assert!(host.last().unwrap().backed_up);
    // The node registers with the Gateway: it is done, on its own plan.
    registered.set(true);
    rounds(&mut participant, &mut line, || {
        host.last().is_some_and(|entry| entry.state == State::Done)
    });
    assert_ne!(host.last().unwrap().plan.id, id(1));
}

#[test]
fn a_catch_up_that_never_registers_is_put_back() {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    walk(
        &host.coordinator,
        plan(&id(1), "0.11.0", "0.11.1"),
        State::Done,
        now(),
    );
    let (registered, down) = (Cell::new(false), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let mut participant = host.participant();
    rounds(&mut participant, &mut line, || {
        host.last()
            .is_some_and(|entry| entry.state == State::RolledBack)
    });
    assert_eq!(host.current(), "0.11.0");
}

#[test]
fn a_node_that_was_away_for_more_than_fourteen_days_is_left_alone() {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    let committed = Timestamp::from_unix(now().unix() - 15 * 24 * 3600);
    walk_done(
        &host.coordinator,
        plan(&id(1), "0.11.0", "0.11.1"),
        committed,
        committed,
    );
    let (registered, down) = (Cell::new(true), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let mut participant = host.participant();
    for _ in 0..5 {
        participant.round(&mut line).unwrap();
    }
    assert_eq!(host.current(), "0.11.0");
    assert!(host.last().is_none());
    assert!(participant.lapsed.is_some());
    // The next plan the owner approves takes it along, from where it is.
    let next = id(2);
    walk(
        &host.coordinator,
        plan(&next, "0.11.1", "0.11.2"),
        State::Consented,
        now(),
    );
    rounds(&mut participant, &mut line, || {
        host.last().is_some_and(|entry| entry.state == State::Ready)
    });
    assert_eq!(host.last().unwrap().plan.id, next);
    assert_eq!(host.last().unwrap().plan.from_version, "0.11.0");
}

/// The `pirc-release.json` of 0.11.1, and its SHA-256 as GitHub's API gives it.
const RELEASE_FILE: &str = r#"{"format":1,"version":"0.11.1","tag":"v0.11.1","commit":"0123456789abcdef0123456789abcdef01234567","url":"https://github.com/mozufu/pirc/releases/tag/v0.11.1","apiVersion":2,"nodeProtocol":17,"schema":{"gateway":{"target":1,"from":[1]},"node":{"target":1,"from":[1]}},"rewrites":[],"chromiumMinimum":"131.0.6778.0","assets":[{"name":"pirc-v0.11.1-linux-x86_64.tar.gz","platform":"linux-x86_64","sha256":"3333333333333333333333333333333333333333333333333333333333333333","size":1}],"images":[]}"#;
const RELEASE_FILE_DIGEST: &str =
    "sha256:01110945af483e84a3a39d692a9c0aa9c7494e12afe24629f93840cd2f6dffd5";

/// A stand-in GitHub on a local port whose 0.11.1, published at `published`,
/// fixes a security advisory for coding nodes alone.
fn github_with_a_node_fix(published: &str) -> String {
    let index = json!({ "format": 1, "updatedAt": published,
        "releases": [{ "version": "0.11.1", "tag": "v0.11.1", "publishedAt": published,
            "status": "supported", "prerelease": false, "summary": { "en": "x" } }],
        "advisories": [{ "id": "PIRC-2026-0001", "kind": "security", "severity": "high",
            "components": ["node"], "affected": [{ "before": "0.11.1" }], "fixedIn": "0.11.1",
            "publishedAt": published, "title": { "en": "x" }, "summary": { "en": "x" },
            "action": "update", "state": "active" }] })
    .to_string();
    let release = json!({ "tag_name": "v0.11.1", "draft": false, "prerelease": false,
        "published_at": published, "immutable": true,
        "assets": [{ "name": "pirc-release.json", "digest": RELEASE_FILE_DIGEST }] })
    .to_string();
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let mut stream = stream.unwrap();
            let mut request = BufReader::new(stream.try_clone().unwrap()).lines();
            let first = request.next().unwrap().unwrap();
            // The headers, up to the empty line.
            request.find(|line| line.as_ref().unwrap().is_empty());
            let path = first.split(' ').nth(1).unwrap();
            let body = if path.ends_with("/release/index.json") {
                &index
            } else if path.ends_with("/releases/tags/v0.11.1") {
                &release
            } else {
                assert!(path.ends_with("/pirc-release.json"), "{path}");
                RELEASE_FILE
            };
            write!(
                stream,
                "HTTP/1.1 200 OK\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                body.len()
            )
            .unwrap();
        }
    });
    base
}

/// The participant's own check of a release, inside its waiting period: the
/// coordinator holds that, and the participant counts the same hours.
#[test]
fn a_participant_counts_the_waiting_period_as_the_coordinator_does() {
    let host = host();
    let published = Timestamp::from_unix(now().unix() - 3600);
    let mut offered = plan(&id(1), "0.11.0", "0.11.1");
    offered.release.as_mut().unwrap().published_at = published.to_rfc3339();
    let source = FromGithub {
        base: Some(github_with_a_node_fix(&published.to_rfc3339())),
    };
    let native = host.participant().open().unwrap();
    let checked = source.check(&native, &offered, &id(1)).unwrap();
    assert!(checked.early);
    assert_eq!(
        checked.waiting_until,
        Timestamp::from_unix(published.unix() + 24 * 3600)
    );
}

#[test]
fn only_a_node_host_takes_part() {
    let host = host();
    // A registration with a Gateway beside the node is not a participant's.
    let mut registration = Registration::read(&host.state).unwrap();
    registration.services.push(Registered {
        role: Role::Gateway,
        name: "pirc-gateway.service".to_owned(),
        state: Some(host.node_state.clone()),
    });
    registration.write(&host.state).unwrap();
    let participant = host.participant();
    assert!(participant.open().err().unwrap().contains("takes no part"));
}

/// A plan the host dropped when it expired is prepared again once it is
/// approved anew.
#[test]
fn a_dropped_plan_is_prepared_again() {
    let host = host();
    let roster = Arc::new(Roster::new(host.coordinator.clone(), quick()));
    let plan_id = id(1);
    walk(
        &host.coordinator,
        plan(&plan_id, "0.11.0", "0.11.1"),
        State::Consented,
        now(),
    );
    let mut participant = host.participant();
    let (registered, down) = (Cell::new(false), Cell::new(false));
    let mut line = Direct {
        roster: &roster,
        registered: &registered,
        down: &down,
        count: 0,
    };
    let ready = || host.last().is_some_and(|entry| entry.state == State::Ready);
    rounds(&mut participant, &mut line, ready);
    let native = participant.open().unwrap();
    let mut own = native.journal().unwrap().active().unwrap().unwrap();
    own.record(State::Aborted, "dropped: this host takes no part")
        .unwrap();
    drop(native);
    rounds(&mut participant, &mut line, ready);
}
