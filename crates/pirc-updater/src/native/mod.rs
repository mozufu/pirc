//! Native installs (plans/updates.md step 6a): an archive unpacked into
//! `releases/<version>/` under the install root, the services started from
//! its `current` link by systemd or launchd ([`releases`], [`service`]).
//!
//! `pirc-updater install` registers the install in the updater's state
//! directory ([`Registration`]); `pirc-updater native update` and `native
//! rollback` run a plan by hand, as `compose update` does: the release is
//! read on GitHub, its archive downloaded and checked against the release
//! file, the Gateway's and the chat node's state backed up, `current`
//! switched and the services restarted; when a service does not stay up,
//! the previous release and the state are put back. The journal and its
//! states are the Compose updater's.

pub mod install;
pub mod releases;
pub mod selfupdate;
pub mod service;
pub mod statejob;

use std::fs::{self, File, OpenOptions};
use std::path::{Path, PathBuf};
use std::time::Duration;

use pirc_release_fetch::Github;
use pirc_release_info::{Timestamp, Version};
use pirc_update_plan::{
    Action, Change, Consent, FORMAT as PLAN_FORMAT, Install as PlanInstall, NativeMode, Plan,
    Release, Role, Service, State,
};
use serde_json::{Value, json};

use crate::backup::{Hosts, NodeHost, Snapshots};
use crate::cross::{Alone, CANCELLED, Cross};
use crate::journal::{Entry, Journal, new_id, now};
use crate::target::{self, Request};
use releases::Releases;
use service::{Manager, Runner};

/// The registration's file in the state directory.
const REGISTRATION: &str = "native.json";
const REGISTRATION_FORMAT: u64 = 1;
/// The lock a run holds, in the state directory.
pub const LOCK: &str = "native.lock";
/// The release `current` named before the last update, in the state
/// directory: what `native rollback` returns to.
pub(crate) const PREVIOUS: &str = "native-previous";
/// The plan whose snapshot has been restored, in the state directory: a
/// rollback that was interrupted afterwards does not restore it a second
/// time over what was written since.
pub(crate) const RESTORED: &str = "native-restored";
/// How often a settling service is looked at.
pub const PAUSE: Duration = Duration::from_secs(1);

/// The updater's state directory: `PIRC_UPDATER_STATE_DIR`, else
/// `/var/lib/pirc-updater` in system mode and the user's state directory in
/// same-user mode.
pub fn state_dir(system: bool) -> PathBuf {
    if let Some(dir) = std::env::var_os("PIRC_UPDATER_STATE_DIR").filter(|dir| !dir.is_empty()) {
        return PathBuf::from(dir);
    }
    if system {
        return PathBuf::from("/var/lib/pirc-updater");
    }
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_default();
    if cfg!(target_os = "macos") {
        return home.join("Library/Application Support/pirc-updater");
    }
    std::env::var_os("XDG_STATE_HOME")
        .filter(|dir| !dir.is_empty())
        .map_or_else(|| home.join(".local/state"), PathBuf::from)
        .join("pirc-updater")
}

/// A registered service: what it runs, its unit or label, and for the
/// Gateway and the chat node the state directory the backup copies.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Registered {
    pub role: Role,
    pub name: String,
    pub state: Option<PathBuf>,
}

/// What `pirc-updater install` recorded.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Registration {
    pub mode: NativeMode,
    pub root: PathBuf,
    pub platform: String,
    pub manager: Manager,
    pub services: Vec<Registered>,
}

fn role_name(role: Role) -> &'static str {
    match role {
        Role::Gateway => "gateway",
        Role::Chat => "chat",
        Role::Node => "node",
    }
}

pub fn parse_role(text: &str) -> Result<Role, String> {
    match text {
        "gateway" => Ok(Role::Gateway),
        "chat" => Ok(Role::Chat),
        "node" => Ok(Role::Node),
        _ => Err(format!("`{text}` is not gateway, chat or node")),
    }
}

impl Registration {
    pub fn to_json(&self) -> Value {
        let manager = match &self.manager {
            Manager::Launchd { uid, agents } => {
                json!({ "kind": "launchd", "uid": uid, "agents": agents })
            }
            other => json!({ "kind": other.name() }),
        };
        json!({
            "format": REGISTRATION_FORMAT,
            "mode": match self.mode { NativeMode::User => "user", NativeMode::System => "system" },
            "root": self.root.to_string_lossy(),
            "platform": self.platform,
            "manager": manager,
            "services": self.services.iter().map(|service| json!({
                "role": role_name(service.role),
                "name": service.name,
                "state": service.state.as_ref().map(|state| state.to_string_lossy()),
            })).collect::<Vec<_>>(),
        })
    }

    pub fn from_json(value: &Value) -> Result<Self, String> {
        let bad = |what: &str| format!("the registration has no valid {what}");
        if value.get("format").and_then(Value::as_u64) != Some(REGISTRATION_FORMAT) {
            return Err("the registration has a format this updater does not know".to_owned());
        }
        let text = |key: &str| {
            value
                .get(key)
                .and_then(Value::as_str)
                .ok_or_else(|| bad(key))
        };
        let mode = match text("mode")? {
            "user" => NativeMode::User,
            "system" => NativeMode::System,
            _ => return Err(bad("mode")),
        };
        let manager_value = value.get("manager").ok_or_else(|| bad("manager"))?;
        let manager = match manager_value.get("kind").and_then(Value::as_str) {
            Some("systemd-user") => Manager::SystemdUser,
            Some("systemd") => Manager::SystemdSystem,
            Some("launchd") => Manager::Launchd {
                uid: manager_value
                    .get("uid")
                    .and_then(Value::as_u64)
                    .and_then(|uid| u32::try_from(uid).ok())
                    .ok_or_else(|| bad("launchd uid"))?,
                agents: manager_value
                    .get("agents")
                    .and_then(Value::as_str)
                    .ok_or_else(|| bad("LaunchAgents directory"))?
                    .to_owned(),
            },
            _ => return Err(bad("manager")),
        };
        let services = value
            .get("services")
            .and_then(Value::as_array)
            .ok_or_else(|| bad("services"))?
            .iter()
            .map(|service| {
                Ok(Registered {
                    role: parse_role(
                        service
                            .get("role")
                            .and_then(Value::as_str)
                            .ok_or_else(|| bad("service role"))?,
                    )?,
                    name: service
                        .get("name")
                        .and_then(Value::as_str)
                        .ok_or_else(|| bad("service name"))?
                        .to_owned(),
                    state: service
                        .get("state")
                        .and_then(Value::as_str)
                        .map(PathBuf::from),
                })
            })
            .collect::<Result<Vec<_>, String>>()?;
        Ok(Self {
            mode,
            root: PathBuf::from(text("root")?),
            platform: text("platform")?.to_owned(),
            manager,
            services,
        })
    }

    pub fn read(state_dir: &Path) -> Result<Self, String> {
        let path = state_dir.join(REGISTRATION);
        let text = fs::read(&path).map_err(|error| {
            format!(
                "no native install is registered in {} ({error}): run pirc-updater install first",
                state_dir.display()
            )
        })?;
        let value: Value = serde_json::from_slice(&text)
            .map_err(|error| format!("{} does not parse: {error}", path.display()))?;
        Self::from_json(&value)
    }

    pub fn write(&self, state_dir: &Path) -> Result<(), String> {
        fs::DirBuilder::new()
            .recursive(true)
            .mode_700()
            .create(state_dir)
            .map_err(|error| format!("cannot create {}: {error}", state_dir.display()))?;
        let path = state_dir.join(REGISTRATION);
        let temporary = state_dir.join(format!(".{REGISTRATION}.new"));
        let mut text = serde_json::to_string_pretty(&self.to_json()).expect("it serializes");
        text.push('\n');
        write_private(&temporary, &text)?;
        fs::rename(&temporary, &path)
            .map_err(|error| format!("cannot write {}: {error}", path.display()))
    }

    /// The roles a plan restarts.
    pub fn roles(&self) -> Vec<String> {
        self.ordered()
            .into_iter()
            .map(|service| role_name(service.role).to_owned())
            .collect()
    }

    /// The services a plan restarts whose state the backup does not hold.
    pub fn unsaved(&self) -> Vec<String> {
        self.services
            .iter()
            .filter(|service| service.role == Role::Node && !self.saves_node())
            .map(|service| service.name.clone())
            .collect()
    }

    /// Whether the state of a coding node on this host is in the backup:
    /// with its state directory registered, and not in system mode, where
    /// the state job reaches the Gateway's and the chat node's alone.
    fn saves_node(&self) -> bool {
        self.mode == NativeMode::User
            && self
                .service(Role::Node)
                .is_some_and(|service| service.state.is_some())
    }

    fn service(&self, role: Role) -> Option<&Registered> {
        self.services.iter().find(|service| service.role == role)
    }

    /// The services in the order they are restarted: the Gateway first.
    fn ordered(&self) -> Vec<&Registered> {
        let mut services: Vec<&Registered> = self.services.iter().collect();
        services.sort_by_key(|service| match service.role {
            Role::Gateway => 0,
            Role::Chat => 1,
            Role::Node => 2,
        });
        services
    }

    /// The plan's install: what the owner approves.
    pub fn plan_install(&self) -> PlanInstall {
        PlanInstall::Native {
            mode: self.mode,
            root: self.root.to_string_lossy().into_owned(),
            platform: self.platform.clone(),
            services: self
                .ordered()
                .into_iter()
                .map(|service| Service {
                    role: service.role,
                    name: service.name.clone(),
                })
                .collect(),
        }
    }

    /// A host with a node and no Gateway: the updater there is a participant
    /// of the Gateway host's coordinator (P48).
    pub fn is_node_host(&self) -> bool {
        self.service(Role::Gateway).is_none() && self.service(Role::Node).is_some()
    }

    /// The node's state, for the snapshot of a node host.
    pub(crate) fn node_host(&self) -> Result<NodeHost, String> {
        let service = self
            .service(Role::Node)
            .ok_or("no node is registered on this host")?;
        let state = service.state.as_ref().ok_or_else(|| {
            "no node state directory is registered: the backup needs it \
             (pirc-updater install --service node --state <dir>)"
                .to_owned()
        })?;
        NodeHost::at(state)
    }

    /// The Gateway's and the chat node's state, for the snapshot.
    fn hosts(&self) -> Result<Hosts, String> {
        let state = |role: Role| {
            self.service(role)
                .and_then(|service| service.state.clone())
                .ok_or_else(|| {
                    format!(
                        "no {} state directory is registered: the backup needs the Gateway's \
                         and the chat node's (pirc-updater install --service {} --state <dir>)",
                        role_name(role),
                        role_name(role)
                    )
                })
        };
        Hosts::at(&state(Role::Gateway)?, &[], &state(Role::Chat)?, &[])
    }
}

/// Removes the snapshot of `plan` (a backup that did not finish), as the
/// updater of this install would; the caller holds the install's lock.
pub fn discard_snapshot(state_dir: &Path, runner: &dyn Runner, plan: &str) {
    if let Ok(registration) = Registration::read(state_dir) {
        let handoff = statejob::Handoff::default();
        discard_with(&registration, state_dir, runner, &handoff, plan);
    }
}

fn discard_with(
    registration: &Registration,
    state_dir: &Path,
    runner: &dyn Runner,
    handoff: &statejob::Handoff,
    plan: &str,
) {
    if registration.mode == NativeMode::System {
        let request = statejob::Request {
            plan: plan.to_owned(),
            op: statejob::Op::Discard,
        };
        let _ = statejob::ask(runner, handoff, &request);
    } else {
        Snapshots::new(state_dir).discard(plan);
    }
}

/// `DirBuilder` with an owner-only mode, for the state directory.
trait Private {
    fn mode_700(&mut self) -> &mut Self;
}

impl Private for fs::DirBuilder {
    fn mode_700(&mut self) -> &mut Self {
        std::os::unix::fs::DirBuilderExt::mode(self, 0o700)
    }
}

pub(crate) fn write_private(path: &Path, text: &str) -> Result<(), String> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    let _ = fs::remove_file(path);
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)
        .map_err(|error| format!("cannot write {}: {error}", path.display()))?;
    file.write_all(text.as_bytes())
        .and_then(|()| file.sync_all())
        .map_err(|error| format!("cannot write {}: {error}", path.display()))
}

/// A native install opened for one run: its registration, releases and
/// the lock that keeps a second run out.
pub struct Native {
    pub state_dir: PathBuf,
    pub registration: Registration,
    pub releases: Releases,
    runner: Box<dyn Runner + Send>,
    pause: Duration,
    /// System mode: where the backup job's request, result and snapshots are.
    handoff: statejob::Handoff,
    _lock: File,
}

/// What a run may skip.
pub struct Options {
    pub allow_prereleases: bool,
    pub inside_waiting_period: bool,
    pub settle: Duration,
    pub backup: bool,
}

impl Native {
    /// Opens the registered install, holding its lock.
    pub fn open(state_dir: &Path) -> Result<Self, String> {
        Self::open_with(state_dir, Box::new(service::System), PAUSE)
    }

    pub fn open_with(
        state_dir: &Path,
        runner: Box<dyn Runner + Send>,
        pause: Duration,
    ) -> Result<Self, String> {
        let registration = Registration::read(state_dir)?;
        let lock = OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(state_dir.join(LOCK))
            .map_err(|error| format!("cannot open {LOCK}: {error}"))?;
        if !crate::install_lock::take(&lock) {
            return Err("another pirc-updater is working on this install".to_owned());
        }
        Ok(Self {
            state_dir: state_dir.to_owned(),
            releases: Releases::new(&registration.root),
            registration,
            runner,
            pause,
            handoff: statejob::Handoff::default(),
            _lock: lock,
        })
    }

    fn snapshots(&self) -> Snapshots {
        Snapshots::new(&self.state_dir)
    }

    /// Takes the snapshot of the Gateway's and the chat node's state and
    /// reads it back. System mode: the state's owner takes it, by a job
    /// (the updater's account cannot read the state).
    pub(crate) fn take_snapshot(
        &self,
        plan: &str,
        from: &str,
        transcripts: bool,
    ) -> Result<(), String> {
        if self.registration.is_node_host() {
            return self.take_node_snapshot(plan, from, transcripts);
        }
        if self.registration.mode == NativeMode::System {
            let op = statejob::Op::Snapshot {
                version: from.to_owned(),
                transcripts,
            };
            return self.ask_job(plan, op);
        }
        let hosts = self.registration.hosts()?;
        self.snapshots().take(&hosts, plan, from, transcripts)?;
        if self.registration.saves_node() {
            let node = self.registration.node_host()?;
            self.snapshots().add_node(&node, plan, from, transcripts)?;
        }
        Ok(())
    }

    /// A node host's snapshot: user mode only (the node's own user runs the
    /// participant; in system mode the state is the `pirc` account's).
    fn take_node_snapshot(&self, plan: &str, from: &str, transcripts: bool) -> Result<(), String> {
        if self.registration.mode == NativeMode::System {
            return Err(
                "a node host in system mode is updated by hand: its participant is \
                        not supported yet"
                    .to_owned(),
            );
        }
        let host = self.registration.node_host()?;
        self.snapshots().take_node(&host, plan, from, transcripts)
    }

    /// Puts back the snapshot of `plan`, with the services stopped.
    fn restore_snapshot(&self, plan: &str, transcripts: bool) -> Result<(), String> {
        if self.registration.is_node_host() {
            return self
                .snapshots()
                .restore_node(plan, true, transcripts)
                .map(|_| ());
        }
        if self.registration.mode == NativeMode::System {
            return self.ask_job(plan, statejob::Op::Restore { transcripts });
        }
        self.snapshots()
            .restore(plan, true, transcripts)
            .map(|_| ())
    }

    /// Keeps the newest snapshots; a failure leaves them for the next time.
    /// Every registered service is running now.
    pub(crate) fn services_running(&self) -> bool {
        self.registration.ordered().into_iter().all(|service| {
            self.registration
                .manager
                .running(self.runner.as_ref(), &service.name)
                .is_ok_and(|running| running.active)
        })
    }

    pub(crate) fn prune_snapshots(&self) {
        if self.registration.mode == NativeMode::System {
            let _ = self.ask_job("", statejob::Op::Prune);
        } else {
            self.snapshots().prune(None);
        }
    }

    pub(crate) fn discard_snapshot(&self, plan: &str) {
        discard_with(
            &self.registration,
            &self.state_dir,
            self.runner.as_ref(),
            &self.handoff,
            plan,
        );
    }

    fn ask_job(&self, plan: &str, op: statejob::Op) -> Result<(), String> {
        let request = statejob::Request {
            plan: plan.to_owned(),
            op,
        };
        statejob::ask(self.runner.as_ref(), &self.handoff, &request)
    }

    pub fn installed(&self) -> Result<Version, String> {
        let current = self.releases.current()?;
        Version::parse(&current).map_err(|_| format!("`{current}` is not a version"))
    }

    pub(crate) fn journal(&self) -> Result<Journal, String> {
        Journal::open(&self.state_dir)
    }

    /// Restarts every service from the release `current` names, the
    /// Gateway first, each kept up for `settle`.
    pub(crate) fn start(&self, settle: Duration) -> Result<(), String> {
        for service in self.registration.ordered() {
            self.registration.manager.restart_and_settle(
                self.runner.as_ref(),
                &service.name,
                settle,
                self.pause,
            )?;
            println!("{} is running", service.name);
        }
        Ok(())
    }

    fn stop(&self) -> Result<(), String> {
        for service in self.registration.ordered().into_iter().rev() {
            self.registration
                .manager
                .stop(self.runner.as_ref(), &service.name)?;
        }
        Ok(())
    }

    /// Puts the release `version` back, and the state from the plan's
    /// snapshot when it was backed up and `restore`, with the services
    /// stopped while it is restored.
    pub(crate) fn put_back(
        &self,
        entry: &Entry,
        version: &str,
        settle: Duration,
        restore: bool,
    ) -> Result<(), String> {
        if entry.backed_up && restore {
            let done = self.state_dir.join(RESTORED);
            if fs::read_to_string(&done).is_ok_and(|plan| plan == entry.plan.id) {
                self.releases.switch(version)?;
            } else {
                self.stop()?;
                self.restore_snapshot(&entry.plan.id, entry.snapshot_transcripts)?;
                println!("the state from before plan {} is restored", entry.plan.id);
                self.releases.switch(version)?;
                write_private(&done, &entry.plan.id)?;
            }
            for service in self.registration.ordered() {
                self.registration
                    .manager
                    .start(self.runner.as_ref(), &service.name)?;
                self.registration.manager.settle(
                    self.runner.as_ref(),
                    &service.name,
                    settle,
                    self.pause,
                )?;
            }
            return Ok(());
        }
        if entry.backed_up {
            report!(
                Warn,
                "warning: --no-backup: the state from before plan {} is not restored; a service \
                 that migrated its database may not start on the old release",
                entry.plan.id
            );
        }
        self.releases.switch(version)?;
        self.start(settle)
    }

    /// Runs a plan from `ready` (by hand) or `backing_up` (approved through
    /// the Gateway, which has drained): backs up, switches `current`,
    /// restarts, and commits when every service stays up; otherwise puts
    /// back the release and the state it replaced.
    pub fn apply(&self, entry: &mut Entry, settle: Duration, backup: bool) -> Result<(), String> {
        self.apply_with(entry, settle, backup, &Alone)
    }

    /// [`Native::apply`] for a plan with participants on other hosts
    /// (P48): every host backs up before any swaps, the nodes swap before
    /// this host, and the plan commits only when every host is healthy.
    pub fn apply_with(
        &self,
        entry: &mut Entry,
        settle: Duration,
        backup: bool,
        cross: &dyn Cross,
    ) -> Result<(), String> {
        let id = entry.plan.id.clone();
        let from = entry.plan.from_version.clone();
        let to = entry.plan.to_version.clone();
        if backup || entry.plan.consent == Consent::BoundGrant {
            if entry.state != State::BackingUp {
                entry.record(State::BackingUp, "")?;
            }
            let backed_up = self
                .take_snapshot(&id, &from, entry.snapshot_transcripts)
                .and_then(|()| {
                    cross
                        .backup(&id)
                        .and_then(|()| cross.begin_swap(&id))
                        .inspect_err(|_| self.discard_snapshot(&id))
                });
            if let Err(problem) = backed_up {
                cross.end(&id);
                let problem = match problem == CANCELLED {
                    true => format!("{CANCELLED}; nothing was changed"),
                    false => format!("the backup failed: {problem}; nothing was changed"),
                };
                entry.record(State::Aborted, &problem)?;
                return Err(problem);
            }
            progress!(Info, "the gateway's and the chat node's state is backed up");
            entry.record_backed_up()?;
        } else {
            report!(
                Warn,
                "warning: --no-backup: nothing is backed up, and a rollback restores no state"
            );
            entry.record(State::Swapping, "not backed up (--no-backup)")?;
        }
        // The nodes swap first, so that the Gateway host (which the nodes
        // reach through) swaps last, and no node waits on an old release.
        let swapped = cross
            .swap(&id)
            .map_err(|problem| format!("a node did not swap: {problem}"));
        let outcome = match swapped {
            Ok(()) => {
                self.releases.switch(&to)?;
                entry.record(State::Restarting, "")?;
                self.start(settle).and_then(|()| {
                    cross
                        .healthy(&id)
                        .map_err(|p| format!("a node is not healthy: {p}"))
                })
            }
            Err(problem) => Err(problem),
        };
        match outcome {
            Ok(()) => {
                entry.record(State::AllHealthy, "")?;
                entry.record(State::Committed, "")?;
                write_private(&self.state_dir.join(PREVIOUS), &from)?;
                if entry.plan.consent == Consent::BoundGrant {
                    entry.record(State::Resuming, "the Gateway resumes its queued work")?;
                }
                entry.record(State::Done, "")?;
                cross.end(&id);
                self.prune_snapshots();
                let left = selfupdate::previous(&self.state_dir);
                let mut needed = vec![from.as_str()];
                needed.extend(left.as_deref());
                self.releases.prune(&needed);
                Ok(())
            }
            Err(problem) => {
                report!(Error, "{problem}; returning to {from}");
                entry.record(State::RollingBack, &problem)?;
                // The members learn of the rollback from the journal.
                let put_back = self.put_back(entry, &from, settle, true);
                cross.end(&id);
                match put_back {
                    Ok(()) => {
                        entry.record(State::RolledBack, "")?;
                        self.prune_snapshots();
                        Err(format!("{problem}; the install runs {from} again"))
                    }
                    Err(second) => {
                        entry.record(State::RecoveryRequired, &second)?;
                        Err(format!(
                            "{problem}; returning to {from} failed too: {second}. The next \
                             update or rollback tries again (plan {id})"
                        ))
                    }
                }
            }
        }
    }

    /// Finishes an unfinished plan from its journal, as
    /// [`crate::compose::reconcile`] does: aborted before anything was
    /// switched, done after the commit, put back in between.
    pub fn reconcile(
        &self,
        mut entry: Entry,
        settle: Duration,
        restore: bool,
    ) -> Result<String, String> {
        let id = entry.plan.id.clone();
        let state = entry.state;
        if matches!(state, State::Committed | State::Resuming) {
            if state == State::Committed && entry.plan.consent == Consent::BoundGrant {
                entry.record(State::Resuming, "the Gateway resumes its queued work")?;
            }
            // The run may have ended before it wrote this.
            write_private(&self.state_dir.join(PREVIOUS), &entry.plan.from_version)?;
            entry.record(State::Done, "finished after an interruption")?;
            self.prune_snapshots();
            return Ok(format!(
                "plan {id} was interrupted after its commit and is now done"
            ));
        }
        if state == State::BackingUp {
            self.discard_snapshot(&id);
            entry.record(
                State::Aborted,
                "interrupted while backing up; nothing was changed",
            )?;
            return Ok(format!(
                "plan {id} was interrupted while backing up, before anything was switched; it \
                 is aborted"
            ));
        }
        if !state.is_changing() {
            let note = if entry.plan.consent == Consent::BoundGrant {
                "ended by a run of the updater by hand"
            } else {
                "interrupted before anything was switched"
            };
            entry.record(State::Aborted, note)?;
            return Ok(format!("plan {id} was {state}; it is aborted"));
        }
        if !matches!(state, State::RollingBack | State::RecoveryRequired) {
            entry.record(State::RollingBack, "interrupted while changing the install")?;
        }
        let from = entry.plan.from_version.clone();
        match self.put_back(&entry, &from, settle, restore) {
            Ok(()) => {
                entry.record(State::RolledBack, "restored after an interruption")?;
                Ok(format!(
                    "plan {id} was interrupted while {state}; the install runs {from} again"
                ))
            }
            Err(problem) => {
                if entry.state != State::RecoveryRequired {
                    entry.record(State::RecoveryRequired, &problem)?;
                }
                Err(format!(
                    "plan {id} was interrupted while {state} and could not be restored: {problem}"
                ))
            }
        }
    }

    /// Opens the journal, finishing any unfinished plan first: a run that
    /// finds one does only that.
    fn open_journal(&self, options: &Options) -> Result<Journal, String> {
        let journal = self.journal()?;
        if let Some(entry) = journal.active()? {
            let done = self.reconcile(entry, options.settle, options.backup)?;
            return Err(format!(
                "{done}. Nothing else was done: run the command again"
            ));
        }
        Ok(journal)
    }

    /// Reads the release of `wanted` on GitHub and checks it as step 0
    /// says; the plan is approved by `consent`.
    pub async fn check_update(
        &self,
        github: &Github,
        wanted: &Version,
        options: &Options,
        consent: Consent,
    ) -> Result<Checked, String> {
        let installed = self.installed()?;
        let (index, facts) = crate::compose::read_release(github, wanted).await?;
        let chosen = target::choose_native(
            &index,
            facts,
            &Request {
                installed: &installed,
                wanted,
                allow_prereleases: options.allow_prereleases,
                inside_waiting_period: options.inside_waiting_period,
                now: now(),
                registry: "",
            },
            &self.registration.platform,
        )?;
        let plan = Plan {
            format: PLAN_FORMAT,
            id: new_id()?,
            action: Action::Update,
            consent,
            install: self.registration.plan_install(),
            from_version: installed.to_string(),
            to_version: chosen.version.to_string(),
            release: Some(Release {
                tag: format!("v{}", chosen.version),
                published_at: chosen.published_at.to_rfc3339(),
            }),
            changes: vec![archive_change(
                &installed.to_string(),
                &chosen.archive.sha256,
            )],
            created_at: now().to_rfc3339(),
        };
        Ok(Checked {
            plan,
            archive: chosen.archive,
            waiting_until: Timestamp::from_unix(
                chosen.published_at.unix() + chosen.wait_hours * 3600,
            ),
            early: chosen.early,
            snapshot_transcripts: chosen.rewrites,
        })
    }

    /// Downloads the archive of a checked update and unpacks it beside the
    /// current release. Nothing the services run is changed.
    pub async fn fetch(
        &self,
        github: &Github,
        plan: &Plan,
        archive: &pirc_release_info::Asset,
    ) -> Result<(), String> {
        let tag = plan
            .release
            .as_ref()
            .map(|release| release.tag.clone())
            .ok_or("the plan names no release")?;
        let downloads = self.state_dir.join("downloads");
        fs::DirBuilder::new()
            .recursive(true)
            .mode_700()
            .create(&downloads)
            .map_err(|error| format!("cannot create {}: {error}", downloads.display()))?;
        let file = downloads.join(format!("{}.tar.gz", plan.id));
        let _ = fs::remove_file(&file);
        // The archive, and what it unpacks to beside the release running.
        crate::space::require(
            &[
                (downloads.clone(), archive.size),
                (
                    self.registration.root.join("releases"),
                    archive.size.saturating_mul(3),
                ),
            ],
            crate::space::free,
        )?;
        github
            .asset(&tag, &archive.name, archive.size, &archive.sha256, &file)
            .await
            .map_err(|failure| format!("downloading {}: {}", archive.name, failure.as_str()))?;
        let unpacked = self.releases.unpack(&file, &plan.to_version);
        let _ = fs::remove_file(&file);
        unpacked
    }
}

/// The plan's one change: the archive, from the release running now to
/// the archive's digest.
pub(crate) fn archive_change(from: &str, sha256: &str) -> Change {
    Change {
        component: "archive".to_owned(),
        from: format!("v{from}"),
        to: format!("sha256:{sha256}"),
    }
}

/// A checked update: the plan to record and the archive it installs.
pub struct Checked {
    pub plan: Plan,
    pub archive: pirc_release_info::Asset,
    pub waiting_until: Timestamp,
    pub early: bool,
    pub snapshot_transcripts: bool,
}

fn github() -> Result<Github, String> {
    let (base, _) = crate::stand_ins()?;
    Ok(Github::new(base, crate::USER_AGENT, |builder| builder))
}

/// `pirc-updater native update <version>`.
pub async fn update(state_dir: &Path, wanted: &Version, options: &Options) -> Result<(), String> {
    let native = Native::open(state_dir)?;
    let journal = native.open_journal(options)?;
    let github = github()?;
    let checked = native
        .check_update(&github, wanted, options, Consent::OwnerCli)
        .await?;
    let plan = &checked.plan;
    println!(
        "plan {}: update {} from {} to {} (published {}{})",
        plan.id,
        native.registration.root.display(),
        plan.from_version,
        plan.to_version,
        plan.release
            .as_ref()
            .map_or("", |release| release.published_at.as_str()),
        if checked.early {
            ", inside its waiting period"
        } else {
            ""
        }
    );
    println!(
        "a run by hand does not drain: replies in progress end, and if the update is rolled \
         back, what was written during it is lost (update from the App to drain first)"
    );
    let mut entry = journal.begin(
        checked.plan.clone(),
        None,
        Some(checked.waiting_until),
        checked.snapshot_transcripts,
    )?;
    if let Err(problem) = native.fetch(&github, &checked.plan, &checked.archive).await {
        entry.record(State::Aborted, &problem)?;
        return Err(format!("{problem}: nothing was changed"));
    }
    entry.record(State::Ready, "downloaded and checked")?;
    native.apply(&mut entry, options.settle, options.backup)?;
    progress!(Info, "updated to {}", entry.plan.to_version);
    Ok(())
}

/// `pirc-updater native rollback`: back to the release before the last
/// update, which must still be unpacked.
pub fn rollback(state_dir: &Path, options: &Options) -> Result<(), String> {
    let native = Native::open(state_dir)?;
    let journal = native.open_journal(options)?;
    let previous = fs::read_to_string(native.state_dir.join(PREVIOUS))
        .map(|text| text.trim().to_owned())
        .map_err(|_| "nothing to return to: no update has finished here".to_owned())?;
    if !native.releases.has(&previous) {
        return Err(format!("{previous} is no longer unpacked under releases/"));
    }
    let installed = native.releases.current()?;
    let plan = Plan {
        format: PLAN_FORMAT,
        id: new_id()?,
        action: Action::Rollback,
        consent: Consent::OwnerCli,
        install: native.registration.plan_install(),
        from_version: installed.clone(),
        to_version: previous.clone(),
        release: None,
        changes: vec![Change {
            component: "archive".to_owned(),
            from: format!("v{installed}"),
            to: format!("v{previous}"),
        }],
        created_at: now().to_rfc3339(),
    };
    progress!(Info, "plan {}: return to {previous}", plan.id);
    let mut entry = journal.begin(plan, None, None, false)?;
    entry.record(State::Ready, "")?;
    native.apply(&mut entry, options.settle, options.backup)?;
    progress!(Info, "the install runs {previous}");
    Ok(())
}

/// `pirc-updater native status`.
pub fn status(state_dir: &Path) -> Result<(), String> {
    let registration = Registration::read(state_dir)?;
    let releases = Releases::new(&registration.root);
    println!(
        "native install in {} ({}, {} mode, {})",
        registration.root.display(),
        registration.platform,
        match registration.mode {
            NativeMode::User => "same-user",
            NativeMode::System => "system",
        },
        registration.manager.name()
    );
    match releases.current() {
        Ok(version) => println!("current: {version}"),
        Err(problem) => println!("current: {problem}"),
    }
    for service in registration.ordered() {
        println!(
            "service {} ({}){}",
            service.name,
            role_name(service.role),
            service
                .state
                .as_ref()
                .map(|state| format!(", state in {}", state.display()))
                .unwrap_or_default()
        );
    }
    let journal = Journal::open(state_dir)?;
    match journal.last()? {
        Some(entry) => println!(
            "last plan {}: {} {} -> {}, {}{}",
            entry.plan.id,
            match entry.plan.action {
                Action::Update => "update",
                Action::Rollback => "rollback",
            },
            entry.plan.from_version,
            entry.plan.to_version,
            entry.state,
            if entry.note.is_empty() {
                String::new()
            } else {
                format!(" ({})", entry.note)
            }
        ),
        None => println!("no plan yet"),
    }
    Ok(())
}

#[cfg(test)]
pub(crate) mod tests;
