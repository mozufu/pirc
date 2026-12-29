use std::sync::{Arc, Mutex};

use rusqlite::Connection;

use super::service::Runner;
use super::*;

/// A service manager stand-in: every service runs in process 7 unless its
/// name is in `failing` while `current` names `failing_on`; commands are
/// recorded.
#[derive(Clone)]
pub(crate) struct Services {
    root: PathBuf,
    commands: Arc<Mutex<Vec<String>>>,
    failing: Option<(&'static str, &'static str)>,
    /// The Gateway's database: the new release writes to it when it starts.
    gateway_db: PathBuf,
    /// System mode: what systemd does when the state job's unit is
    /// restarted: it runs the job, as the state's owner.
    job: Option<Job>,
}

#[derive(Clone)]
pub(crate) struct Job {
    handoff: statejob::Handoff,
    gateway: PathBuf,
    chat: PathBuf,
}

impl Runner for Services {
    fn run(&self, program: &str, args: &[String]) -> Result<String, String> {
        let line = format!("{program} {}", args.join(" "));
        self.commands.lock().unwrap().push(line.clone());
        let current = Releases::new(&self.root).current().unwrap_or_default();
        if let (Some(job), true) = (
            &self.job,
            line == "systemctl restart pirc-updater-state.service",
        ) {
            return statejob::run(&job.handoff, &job.gateway, &job.chat)
                .map(|()| String::new())
                .map_err(|_| "Job for pirc-updater-state.service failed".to_owned());
        }
        if line.ends_with("restart pirc-gateway.service") && current == "0.11.1" {
            Connection::open(&self.gateway_db)
                .unwrap()
                .execute("INSERT INTO notes VALUES ('during')", [])
                .unwrap();
        }
        if args.iter().any(|arg| arg == "show") {
            let failed = self
                .failing
                .is_some_and(|(service, on)| line.contains(service) && current == on);
            return Ok(if failed {
                "ActiveState=failed\nMainPID=0\n".to_owned()
            } else {
                "ActiveState=active\nMainPID=7\n".to_owned()
            });
        }
        Ok(String::new())
    }
}

pub(crate) struct Fixture {
    _dir: tempfile::TempDir,
    pub state: PathBuf,
    pub root: PathBuf,
    gateway_db: PathBuf,
    pub commands: Arc<Mutex<Vec<String>>>,
    /// System mode: the state job's files, outside the updater's state.
    job: Option<Job>,
}

fn rows(path: &Path) -> i64 {
    Connection::open(path)
        .unwrap()
        .query_row("SELECT count(*) FROM notes", [], |row| row.get(0))
        .unwrap()
}

pub(crate) fn fixture() -> Fixture {
    fixture_in(NativeMode::User)
}

pub(crate) fn fixture_in(mode: NativeMode) -> Fixture {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("pirc");
    for version in ["0.11.0", "0.11.1"] {
        let bin = root.join("releases").join(version).join("bin");
        fs::create_dir_all(&bin).unwrap();
        for name in releases::EXECUTABLES {
            fs::write(bin.join(name), version).unwrap();
        }
    }
    Releases::new(&root).switch("0.11.0").unwrap();
    let gateway = dir.path().join("gateway-state");
    let chat = dir.path().join("chat-state");
    for state in [&gateway, &chat] {
        fs::create_dir_all(state).unwrap();
        Connection::open(state.join("gateway.sqlite"))
            .unwrap()
            .execute_batch(
                "PRAGMA journal_mode = WAL;
                 CREATE TABLE notes (body TEXT NOT NULL);
                 INSERT INTO notes VALUES ('before');",
            )
            .unwrap();
    }
    let state = dir.path().join("updater");
    let system = mode == NativeMode::System;
    Registration {
        mode,
        root: root.clone(),
        platform: "linux-x86_64".to_owned(),
        manager: if system {
            Manager::SystemdSystem
        } else {
            Manager::SystemdUser
        },
        services: vec![
            Registered {
                role: Role::Chat,
                name: "pirc-chat.service".to_owned(),
                state: Some(chat.clone()),
            },
            Registered {
                role: Role::Gateway,
                name: "pirc-gateway.service".to_owned(),
                state: Some(gateway.clone()),
            },
        ],
    }
    .write(&state)
    .unwrap();
    let job = system.then(|| Job {
        handoff: statejob::Handoff {
            request: dir.path().join("run-updater-request"),
            result: dir.path().join("run-state-result"),
            snapshots: dir.path().join("var-pirc-snapshots"),
        },
        gateway: gateway.clone(),
        chat,
    });
    Fixture {
        gateway_db: gateway.join("gateway.sqlite"),
        _dir: dir,
        state,
        root,
        commands: Arc::default(),
        job,
    }
}

impl Fixture {
    pub fn runner(&self) -> Services {
        Services {
            root: self.root.clone(),
            commands: self.commands.clone(),
            failing: None,
            gateway_db: self.gateway_db.clone(),
            job: self.job.clone(),
        }
    }

    pub fn open(&self, failing: Option<(&'static str, &'static str)>) -> Native {
        let mut native = Native::open_with(
            &self.state,
            Box::new(Services {
                root: self.root.clone(),
                commands: self.commands.clone(),
                failing,
                gateway_db: self.gateway_db.clone(),
                job: self.job.clone(),
            }),
            Duration::ZERO,
        )
        .unwrap();
        if let Some(job) = &self.job {
            native.handoff = job.handoff.clone();
        }
        native
    }

    pub fn plan(&self, native: &Native, consent: Consent) -> Entry {
        let plan = Plan {
            format: PLAN_FORMAT,
            id: new_id().unwrap(),
            action: Action::Update,
            consent,
            install: native.registration.plan_install(),
            from_version: "0.11.0".to_owned(),
            to_version: "0.11.1".to_owned(),
            release: Some(Release {
                tag: "v0.11.1".to_owned(),
                published_at: "2026-12-01T00:00:00Z".to_owned(),
            }),
            changes: vec![archive_change("0.11.0", &"2".repeat(64))],
            created_at: now().to_rfc3339(),
        };
        let mut entry = native
            .journal()
            .unwrap()
            .begin(plan, None, None, false)
            .unwrap();
        entry.record(State::Ready, "").unwrap();
        entry
    }

    pub(crate) fn commands(&self) -> Vec<String> {
        std::mem::take(&mut *self.commands.lock().unwrap())
    }
}

#[test]
fn an_update_switches_current_and_restarts_the_gateway_first() {
    let f = fixture();
    let native = f.open(None);
    let mut entry = f.plan(&native, Consent::OwnerCli);
    native.apply(&mut entry, Duration::ZERO, true).unwrap();
    assert_eq!(entry.state, State::Done);
    assert!(entry.backed_up);
    assert_eq!(native.releases.current().unwrap(), "0.11.1");
    let restarts: Vec<String> = f
        .commands()
        .into_iter()
        .filter(|command| command.contains("restart"))
        .collect();
    assert_eq!(
        restarts,
        [
            "systemctl --user restart pirc-gateway.service",
            "systemctl --user restart pirc-chat.service",
        ]
    );
    assert_eq!(
        fs::read_to_string(f.state.join(PREVIOUS)).unwrap(),
        "0.11.0"
    );
    // The previous release stays for a rollback.
    assert!(native.releases.has("0.11.0"));
    let install = serde_json::to_value(&entry.plan.install).unwrap();
    assert_eq!(install["services"][0]["role"], "gateway");
}

#[test]
fn a_service_that_does_not_stay_up_puts_back_the_release_and_the_state() {
    let f = fixture();
    let native = f.open(Some(("pirc-chat.service", "0.11.1")));
    let mut entry = f.plan(&native, Consent::BoundGrant);
    // The Gateway has drained.
    entry.record(State::Consented, "").unwrap();
    entry.record(State::Draining, "").unwrap();
    entry.record(State::BackingUp, "").unwrap();
    // The new Gateway writes when it starts; then the chat node fails.
    let error = native.apply(&mut entry, Duration::ZERO, true).unwrap_err();
    assert!(
        error.contains("pirc-chat.service is not running"),
        "{error}"
    );
    assert!(error.contains("runs 0.11.0 again"), "{error}");
    assert_eq!(entry.state, State::RolledBack);
    assert_eq!(native.releases.current().unwrap(), "0.11.0");
    // The state from before the update is back: the new release's row is gone.
    assert_eq!(rows(&f.gateway_db), 1);
    let commands = f.commands();
    let stop = commands
        .iter()
        .position(|command| command == "systemctl --user stop pirc-gateway.service")
        .expect("the gateway is stopped to restore its state");
    let start = commands
        .iter()
        .position(|command| command == "systemctl --user start pirc-gateway.service")
        .unwrap();
    assert!(stop < start);
}

#[test]
fn a_plan_left_while_restarting_is_put_back_and_one_left_after_its_commit_is_done() {
    let f = fixture();
    let native = f.open(None);
    let mut entry = f.plan(&native, Consent::OwnerCli);
    entry
        .record(State::Swapping, "not backed up (--no-backup)")
        .unwrap();
    native.releases.switch("0.11.1").unwrap();
    entry.record(State::Restarting, "").unwrap();
    let id = entry.plan.id.clone();
    let done = native.reconcile(entry, Duration::ZERO, true).unwrap();
    assert!(done.contains("runs 0.11.0 again"), "{done}");
    assert_eq!(native.releases.current().unwrap(), "0.11.0");
    let last = native.journal().unwrap().last().unwrap().unwrap();
    assert_eq!(
        (last.plan.id.as_str(), last.state),
        (id.as_str(), State::RolledBack)
    );

    let mut entry = f.plan(&native, Consent::OwnerCli);
    entry.record(State::Swapping, "").unwrap();
    entry.record(State::Restarting, "").unwrap();
    entry.record(State::AllHealthy, "").unwrap();
    entry.record(State::Committed, "").unwrap();
    let done = native.reconcile(entry, Duration::ZERO, true).unwrap();
    assert!(done.contains("now done"), "{done}");
}

#[test]
fn a_plan_file_garbled_after_the_swap_is_still_put_back_from_its_backup() {
    let f = fixture();
    let native = f.open(None);
    let mut entry = f.plan(&native, Consent::BoundGrant);
    let id = entry.plan.id.clone();
    entry.record(State::Consented, "").unwrap();
    entry.record(State::Draining, "").unwrap();
    entry.record(State::BackingUp, "").unwrap();
    let hosts = native.registration.hosts().unwrap();
    native
        .snapshots()
        .take(&hosts, &id, "0.11.0", false)
        .unwrap();
    entry.record_backed_up().unwrap();
    native.releases.switch("0.11.1").unwrap();
    entry.record(State::Restarting, "").unwrap();
    // The new release wrote before the journal was damaged.
    Connection::open(&f.gateway_db)
        .unwrap()
        .execute("INSERT INTO notes VALUES ('by the new release')", [])
        .unwrap();
    let journal = f.state.join("journal").join(format!("{id}.jsonl"));
    let mut text = fs::read(&journal).unwrap();
    text.extend_from_slice(b"not a record\n");
    fs::write(&journal, text).unwrap();

    let entry = native.journal().unwrap().active().unwrap().unwrap();
    assert_eq!(entry.state, State::Restarting);
    let done = native.reconcile(entry, Duration::ZERO, true).unwrap();
    assert!(done.contains("runs 0.11.0 again"), "{done}");
    assert_eq!(rows(&f.gateway_db), 1);
    assert_eq!(
        native.journal().unwrap().last().unwrap().unwrap().state,
        State::RolledBack
    );
    assert!(journal.with_extension("jsonl.broken").exists());
}

#[test]
fn a_second_run_is_kept_out_and_the_registration_reads_back() {
    let f = fixture();
    let _first = f.open(None);
    let second = Native::open(&f.state).err().unwrap();
    assert!(second.contains("another pirc-updater"), "{second}");
    let registration = Registration::read(&f.state).unwrap();
    assert_eq!(
        Registration::from_json(&registration.to_json()).unwrap(),
        registration
    );
    let launchd = Registration {
        manager: Manager::Launchd {
            uid: 501,
            agents: "/Users/a/Library/LaunchAgents".to_owned(),
        },
        ..registration
    };
    assert_eq!(
        Registration::from_json(&launchd.to_json()).unwrap(),
        launchd
    );
}

/// Recovery after the commit (plans/updates.md step 6's done-when): an
/// updater killed once the plan committed finishes it on the new release and
/// never restores the snapshot, so what the new Gateway wrote after the
/// commit stays. The services migrate their own databases as they start,
/// inside `restarting`, so a kill during a migration is a kill while
/// restarting: rolled back (the test above).
#[test]
fn recovery_after_the_commit_keeps_what_was_written_since() {
    let f = fixture();
    let native = f.open(None);
    let mut entry = f.plan(&native, Consent::BoundGrant);
    let id = entry.plan.id.clone();
    entry.record(State::Consented, "").unwrap();
    entry.record(State::Draining, "").unwrap();
    entry.record(State::BackingUp, "").unwrap();
    let hosts = native.registration.hosts().unwrap();
    native
        .snapshots()
        .take(&hosts, &id, "0.11.0", false)
        .unwrap();
    entry.record_backed_up().unwrap();
    let before = rows(&f.gateway_db);
    native.releases.switch("0.11.1").unwrap();
    entry.record(State::Restarting, "").unwrap();
    entry.record(State::AllHealthy, "").unwrap();
    entry.record(State::Committed, "").unwrap();
    // The new Gateway takes new work once it resumes.
    Connection::open(&f.gateway_db)
        .unwrap()
        .execute("INSERT INTO notes VALUES ('after the commit')", [])
        .unwrap();

    let done = native.reconcile(entry, Duration::ZERO, true).unwrap();
    assert!(done.contains("now done"), "{done}");
    let last = native.journal().unwrap().last().unwrap().unwrap();
    assert_eq!(
        (last.plan.id.as_str(), last.state),
        (id.as_str(), State::Done)
    );
    assert_eq!(native.releases.current().unwrap(), "0.11.1");
    // A return goes back one version.
    assert_eq!(
        fs::read_to_string(f.state.join(PREVIOUS)).unwrap(),
        "0.11.0"
    );
    assert_eq!(rows(&f.gateway_db), before + 1, "the new row is kept");
    assert!(
        f.commands()
            .iter()
            .all(|command| !command.contains(" stop ")),
        "nothing was stopped to restore a snapshot"
    );
}

mod system;

/// Participants on other hosts, played by a stand-in that records the order
/// of what the plan waits for and fails where it is told to.
struct Hosts {
    events: Arc<Mutex<Vec<String>>>,
    fail: Option<&'static str>,
    commands: Arc<Mutex<Vec<String>>>,
}

impl crate::cross::Cross for Hosts {
    fn await_prepared(&self, _: &str) -> Result<(), String> {
        Ok(())
    }
    fn backup(&self, _: &str) -> Result<(), String> {
        self.at("backup")
    }
    fn swap(&self, _: &str) -> Result<(), String> {
        self.at("swap")
    }
    fn healthy(&self, _: &str) -> Result<(), String> {
        self.at("healthy")
    }
    fn end(&self, _: &str) {
        self.events.lock().unwrap().push("end".to_owned());
    }
}

impl Hosts {
    fn at(&self, step: &'static str) -> Result<(), String> {
        // Where in the Gateway host's own commands this happens.
        let seen = self.commands.lock().unwrap().len();
        self.events.lock().unwrap().push(format!("{step}@{seen}"));
        match self.fail == Some(step) {
            true => Err(format!("node gpu failed at {step}")),
            false => Ok(()),
        }
    }
}

fn drained(f: &Fixture, native: &Native) -> Entry {
    let mut entry = f.plan(native, Consent::BoundGrant);
    entry.record(State::Consented, "").unwrap();
    entry.record(State::Draining, "").unwrap();
    entry.record(State::BackingUp, "").unwrap();
    entry
}

#[test]
fn the_nodes_back_up_and_swap_before_this_host_and_are_healthy_before_the_commit() {
    let f = fixture();
    let native = f.open(None);
    let mut entry = drained(&f, &native);
    let cross = Hosts {
        events: Arc::default(),
        fail: None,
        commands: f.commands.clone(),
    };
    native
        .apply_with(&mut entry, Duration::ZERO, true, &cross)
        .unwrap();
    assert_eq!(entry.state, State::Done);
    let events = cross.events.lock().unwrap().clone();
    let names: Vec<&str> = events
        .iter()
        .map(|e| e.split('@').next().unwrap())
        .collect();
    assert_eq!(names, ["backup", "swap", "healthy", "end"]);
    // The nodes swapped before this host restarted anything; health was
    // asked after the services were up.
    let at = |name: &str| -> usize {
        events
            .iter()
            .find(|event| event.starts_with(name))
            .and_then(|event| event.split('@').nth(1)?.parse().ok())
            .unwrap()
    };
    let commands = f.commands.lock().unwrap().clone();
    let restart = commands
        .iter()
        .position(|command| command.contains("restart pirc-gateway"))
        .unwrap();
    assert!(at("swap") <= restart, "{events:?} {commands:?}");
    assert!(at("healthy") > restart, "{events:?} {commands:?}");
}

#[test]
fn a_node_that_fails_to_back_up_stops_the_plan_before_anything_is_swapped() {
    let f = fixture();
    let native = f.open(None);
    let mut entry = drained(&f, &native);
    let cross = Hosts {
        events: Arc::default(),
        fail: Some("backup"),
        commands: f.commands.clone(),
    };
    let error = native
        .apply_with(&mut entry, Duration::ZERO, true, &cross)
        .unwrap_err();
    assert!(error.contains("node gpu failed at backup"), "{error}");
    assert_eq!(entry.state, State::Aborted);
    assert_eq!(native.releases.current().unwrap(), "0.11.0");
    assert!(
        !f.commands()
            .iter()
            .any(|command| command.contains("restart"))
    );
}

#[test]
fn a_node_that_fails_to_swap_or_to_be_healthy_rolls_the_plan_back() {
    for step in ["swap", "healthy"] {
        let f = fixture();
        let native = f.open(None);
        let mut entry = drained(&f, &native);
        let cross = Hosts {
            events: Arc::default(),
            fail: Some(step),
            commands: f.commands.clone(),
        };
        let error = native
            .apply_with(&mut entry, Duration::ZERO, true, &cross)
            .unwrap_err();
        assert!(error.contains("node gpu failed"), "{error}");
        assert!(error.contains("runs 0.11.0 again"), "{error}");
        assert_eq!(entry.state, State::RolledBack);
        assert_eq!(native.releases.current().unwrap(), "0.11.0");
        // The coordinator's own state is back, and the run ended so the
        // members learn of the rollback from the journal.
        assert_eq!(rows(&f.gateway_db), 1);
        assert_eq!(cross.events.lock().unwrap().last().unwrap(), "end");
    }
}

#[test]
fn a_cancel_during_the_backup_ends_the_plan_before_the_swap() {
    let f = fixture();
    let native = f.open(None);
    let mut entry = drained(&f, &native);
    let roster = crate::cross::Roster::new(f.state.clone(), crate::cross::Limits::default());
    assert!(roster.cancel(&entry.plan.id));
    let error = native
        .apply_with(&mut entry, Duration::ZERO, true, &roster)
        .unwrap_err();
    assert!(error.contains("cancelled by the owner"), "{error}");
    assert_eq!(entry.state, State::Aborted);
    assert_eq!(native.releases.current().unwrap(), "0.11.0");
    assert!(!f.state.join("snapshots").join(&entry.plan.id).exists());
}

/// A coding node registered with its state on the Gateway's host is in the
/// snapshot and comes back with it; one registered without is named as not
/// backed up.
#[test]
fn the_state_of_a_coding_node_on_this_host_is_in_the_snapshot() {
    let f = fixture();
    let node_state = f.state.join("../coding-node");
    fs::create_dir_all(&node_state).unwrap();
    let database = node_state.join("gateway.sqlite");
    Connection::open(&database)
        .unwrap()
        .execute_batch(
            "PRAGMA journal_mode = WAL;
             CREATE TABLE notes (body TEXT NOT NULL);
             INSERT INTO notes VALUES ('before');",
        )
        .unwrap();
    let mut registration = Registration::read(&f.state).unwrap();
    registration.services.push(Registered {
        role: Role::Node,
        name: "pirc-node.service".to_owned(),
        state: None,
    });
    registration.write(&f.state).unwrap();
    assert_eq!(registration.unsaved(), ["pirc-node.service"]);
    registration.services.last_mut().unwrap().state = Some(node_state);
    registration.write(&f.state).unwrap();
    assert!(registration.unsaved().is_empty());

    let native = f.open(None);
    let id = "upd_00000000000000000000000000000001";
    native.take_snapshot(id, "0.11.0", false).unwrap();
    let root = f.state.join("snapshots").join(id);
    let mut parts: Vec<String> = fs::read_dir(&root)
        .unwrap()
        .map(|item| item.unwrap().file_name().into_string().unwrap())
        .collect();
    parts.sort();
    assert_eq!(
        parts,
        ["chat", "gateway", "hosts.json", "node", "node.json"]
    );
    Connection::open(&database)
        .unwrap()
        .execute("INSERT INTO notes VALUES ('after')", [])
        .unwrap();
    native.snapshots().restore(id, true, false).unwrap();
    assert_eq!(rows(&database), 1);
}
