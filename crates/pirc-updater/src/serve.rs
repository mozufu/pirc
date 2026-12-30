//! `pirc-updater compose serve`: the coordinator's control socket (M10 step
//! 6a). The Gateway asks it to prepare a plan, reads the plan, passes the
//! owner's consent after spending a bound grant, and cancels. The updater
//! takes nothing from the Gateway but the version to prepare and the plan it
//! approves: it checks the release on GitHub itself and accepts consent only
//! once, for a `ready` plan it prepared itself, with the same digest (P37).
//!
//! The socket is a file (never an abstract socket, which the chat node could
//! reach through the network namespace it shares with the Gateway), owner
//! only, in a volume only the Gateway and the updater mount. One request per
//! connection.
//!
//! A consented plan starts draining at once (**Update now**) or when the
//! Gateway reports it idle (**Update when idle**): the updater reads the
//! release again (a withdrawn or changed release aborts the plan) and records
//! `draining`, which the Gateway, polling `status`, answers with its drain
//! fence and then `drained`. A drain that does not finish by its limit
//! aborts the plan. Once drained, a worker backs up, swaps and commits as a
//! run by hand does ([`compose::apply`]), holding the install lock
//! throughout; the Gateway keeps its fence until the plan is `done` or
//! rolled back.

use std::fs::{self, File, OpenOptions};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::fs::{FileTypeExt, PermissionsExt, chown};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use pirc_release_fetch::Github;
use pirc_release_info::{Timestamp, Version};
use pirc_update_plan::socket::{
    Choice, ConsentRecord, ConsentRequest, DRAIN_LIMIT_SECONDS, Drain, Failure, MAX_EXTRA_MINUTES,
    MAX_LINE_BYTES, Op, Overrun, PROTOCOL, PlanView, Request, Response, Status,
    TOOL_BOUNDARY_GRACE_SECONDS, UPDATE_NOW_SECONDS, WHEN_IDLE_DEFAULT_SECONDS,
    WHEN_IDLE_MAX_SECONDS,
};
use pirc_update_plan::{Consent, Plan, State};

use crate::compose::{self, Install, LOCK, Options};
use crate::cross::{CANCELLED, Cross, Limits, Roster};
use crate::images::{FILE, Images};
use crate::journal::{Entry, Journal, now};
use crate::native::{self, Native};

/// How long one connection may take to send its request or read the answer.
const IO_TIMEOUT: Duration = Duration::from_secs(5);
/// How often plans waiting for the owner are checked for their deadline.
/// How often a recovery short of space is tried again.
const SPACE_RETRY: Duration = Duration::from_secs(300);
const TICK: Duration = Duration::from_secs(15);
/// The longest one image pull of a prepare may take.
const PULL_LIMIT: Duration = Duration::from_secs(30 * 60);

pub struct ServeOptions {
    pub socket: PathBuf,
    /// The socket's owner: the Gateway's user and group.
    pub owner: Option<(u32, u32)>,
    pub compose: Options,
    pub github_base: Option<String>,
    /// A native install's state directory; `None` serves the Compose
    /// install in the working directory.
    pub native: Option<PathBuf>,
    /// Members of this process's group may connect (system mode).
    pub group_socket: bool,
    /// How long a plan waits for the participants on node hosts.
    pub limits: Limits,
}

/// Makes the service manager's commands for each opened native install.
type Runners = Arc<dyn Fn() -> Box<dyn native::service::Runner + Send> + Send + Sync>;

/// What kind of install the server updates.
enum Kind {
    Compose,
    Native,
}

/// The install opened for one piece of work, holding its lock.
enum Held {
    Compose(Install),
    Native(Box<Native>),
}

/// What a prepared plan still downloads.
enum Fetch {
    Images(Images),
    Archive(pirc_release_info::Asset),
}

/// A checked update, before it is recorded.
struct Prepared {
    plan: Plan,
    keep: Option<String>,
    waiting_until: Timestamp,
    snapshot_transcripts: bool,
    fetch: Fetch,
}

struct Server {
    state_dir: PathBuf,
    /// The lock a run by hand holds while it works.
    lock: PathBuf,
    kind: Kind,
    /// The service manager's commands, for a native install (a stand-in in
    /// tests).
    runner: Runners,
    compose: Options,
    github_base: Option<String>,
    /// One writer of the journal at a time within this process; the install
    /// lock keeps out other processes (a run by hand).
    writing: Mutex<()>,
    /// A prepare's worker is pulling images: a hint for the timer, which
    /// looks without locks. What keeps the timer from aborting a live
    /// worker's plan is the install lock the worker holds until the plan is
    /// recorded.
    pulling: AtomicBool,
    /// A worker is reading the release again before draining: one at a time.
    starting: AtomicBool,
    /// A worker is backing up and swapping a drained plan.
    applying: AtomicBool,
    /// The participants on node hosts: who was heard from, and what a plan
    /// waits for (step 6a, P48).
    roster: Roster,
    /// When a recovery short of space was last tried again.
    retried: Mutex<Option<Instant>>,
}

/// Clears `pulling` when the worker ends, a panic included.
struct Pulling(Arc<Server>);

impl Drop for Pulling {
    fn drop(&mut self) {
        self.0.pulling.store(false, Ordering::SeqCst);
    }
}

/// Clears `starting` when the worker ends, a panic included.
struct Starting(Arc<Server>);

impl Drop for Starting {
    fn drop(&mut self) {
        self.0.starting.store(false, Ordering::SeqCst);
    }
}

/// Clears `applying` when the worker ends, a panic included.
struct Applying(Arc<Server>);

impl Drop for Applying {
    fn drop(&mut self) {
        self.0.applying.store(false, Ordering::SeqCst);
    }
}

fn log(message: &str) {
    report!(Info, "pirc-updater: {message}");
}

fn internal(problem: impl Into<String>) -> Failure {
    Failure::new(Failure::INTERNAL, problem)
}

pub fn serve(options: ServeOptions) -> Result<(), String> {
    let (kind, state_dir, lock) = match options.native {
        Some(state_dir) => {
            native::Registration::read(&state_dir)?;
            let lock = state_dir.join(native::LOCK);
            (Kind::Native, state_dir, lock)
        }
        None => {
            let install_dir = std::env::current_dir()
                .map_err(|error| format!("no working directory: {error}"))?;
            if !install_dir.join(FILE).is_file() {
                return Err(format!(
                    "no {FILE} in {}: run the updater from the install directory",
                    install_dir.display()
                ));
            }
            (Kind::Compose, compose::state_dir(), install_dir.join(LOCK))
        }
    };
    let state_dir_of_roster = state_dir.clone();
    let server = Arc::new(Server {
        state_dir,
        lock,
        kind,
        runner: Arc::new(|| Box::new(native::service::System)),
        compose: options.compose,
        github_base: options.github_base,
        writing: Mutex::new(()),
        pulling: AtomicBool::new(false),
        starting: AtomicBool::new(false),
        applying: AtomicBool::new(false),
        roster: Roster::new(state_dir_of_roster, options.limits),
        retried: Mutex::new(None),
    });
    let listener = bind(&options.socket, options.owner, options.group_socket)?;
    log(&format!("listening on {}", options.socket.display()));
    if let Kind::Native = server.kind {
        // For the job that updates the updater: where to ask the new one.
        native::write_private(
            &server.state_dir.join(native::selfupdate::SOCKET_FILE),
            &options.socket.display().to_string(),
        )?;
        let registration = native::Registration::read(&server.state_dir)?;
        native::selfupdate::ensure_link(&native::releases::Releases::new(&registration.root))?;
    }
    server.recover();
    let ticking = server.clone();
    std::thread::spawn(move || {
        loop {
            std::thread::sleep(TICK);
            ticking.tick();
        }
    });
    // A connection each on its own thread, so `status` answers while a
    // prepare reads GitHub; writers wait for each other on `writing`.
    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                let server = server.clone();
                std::thread::spawn(move || server.answer(stream));
            }
            Err(error) => log(&format!("cannot accept a connection: {error}")),
        }
    }
    Ok(())
}

/// Binds the socket owner-only (or, with `group`, for this process's group
/// too: the `pirc` group of a system-mode install, P46), replacing a socket
/// left by an earlier run (never another kind of file).
fn bind(path: &Path, owner: Option<(u32, u32)>, group: bool) -> Result<UnixListener, String> {
    let name = path.display();
    match fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_socket() => fs::remove_file(path)
            .map_err(|error| format!("cannot remove the old socket {name}: {error}"))?,
        Ok(_) => return Err(format!("{name} exists and is not a socket")),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(format!("cannot read {name}: {error}")),
    }
    let listener =
        UnixListener::bind(path).map_err(|error| format!("cannot listen on {name}: {error}"))?;
    let mode = if group { 0o660 } else { 0o600 };
    fs::set_permissions(path, fs::Permissions::from_mode(mode))
        .map_err(|error| format!("cannot set the mode of {name}: {error}"))?;
    if let Some((uid, gid)) = owner {
        chown(path, Some(uid), Some(gid))
            .map_err(|error| format!("cannot give {name} to {uid}:{gid}: {error}"))?;
    }
    Ok(listener)
}

/// The install lock, held while this process writes the journal, so a run
/// by hand never works beside it.
fn hold_install(path: &Path) -> Result<File, Failure> {
    let lock = OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(path)
        .map_err(|error| internal(format!("cannot open {}: {error}", path.display())))?;
    if !crate::install_lock::take(&lock) {
        return Err(Failure::new(
            Failure::BUSY,
            "the updater is working on this install; try again shortly",
        ));
    }
    Ok(lock)
}

pub(crate) fn runtime() -> Result<tokio::runtime::Runtime, String> {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(|error| format!("cannot start: {error}"))
}

impl Server {
    /// Opens the install, holding its lock.
    fn open(&self) -> Result<Held, String> {
        match self.kind {
            Kind::Compose => Install::open().map(Held::Compose),
            Kind::Native => Native::open_with(&self.state_dir, (self.runner)(), native::PAUSE)
                .map(|native| Held::Native(Box::new(native))),
        }
    }

    fn github(&self) -> Github {
        Github::new(self.github_base.clone(), crate::USER_AGENT, |builder| {
            builder
        })
    }

    fn native_options(&self, prereleases: bool) -> native::Options {
        native::Options {
            allow_prereleases: prereleases,
            inside_waiting_period: true,
            settle: self.compose.settle,
            backup: true,
        }
    }

    /// Reads the release of `wanted` on GitHub and checks it for the
    /// install: the plan, approved through the Gateway.
    fn check(&self, held: &Held, wanted: &Version, prereleases: bool) -> Result<Prepared, String> {
        let github = self.github();
        match held {
            Held::Compose(install) => {
                let current = install.read(FILE)?;
                current.check_names(&self.compose.registry)?;
                let options = Options {
                    allow_prereleases: prereleases,
                    // The owner decides inside the waiting period, with
                    // **Update now** only (P54); consent checks it.
                    inside_waiting_period: true,
                    settle: self.compose.settle,
                    registry: self.compose.registry.clone(),
                    backup: true,
                };
                let checked = runtime()?.block_on(compose::check_update(
                    install,
                    &current,
                    &github,
                    wanted,
                    &options,
                    Consent::BoundGrant,
                ))?;
                if let Some(updater) = &checked.updater {
                    crate::compose_self::record_next(
                        &self.state_dir,
                        &checked.plan.to_version,
                        updater,
                    )?;
                }
                Ok(Prepared {
                    plan: checked.plan,
                    keep: compose::kept(install),
                    waiting_until: checked.waiting_until,
                    snapshot_transcripts: checked.snapshot_transcripts,
                    fetch: Fetch::Images(checked.next),
                })
            }
            Held::Native(native) => {
                let checked = runtime()?.block_on(native.check_update(
                    &github,
                    wanted,
                    &self.native_options(prereleases),
                    Consent::BoundGrant,
                ))?;
                Ok(Prepared {
                    plan: checked.plan,
                    keep: None,
                    waiting_until: checked.waiting_until,
                    snapshot_transcripts: checked.snapshot_transcripts,
                    fetch: Fetch::Archive(checked.archive),
                })
            }
        }
    }

    /// Downloads what a prepared plan installs; nothing the services run
    /// is changed.
    fn fetch(&self, held: &Held, fetch: &Fetch, plan: &Plan) -> Result<(), String> {
        match (held, fetch) {
            (Held::Compose(_), Fetch::Images(next)) => {
                compose::pull(next, &plan.to_version, Some(PULL_LIMIT))
            }
            (Held::Native(native), Fetch::Archive(archive)) => {
                runtime()?.block_on(native.fetch(&self.github(), plan, archive))
            }
            _ => Err("the plan does not fit the install".to_owned()),
        }
    }

    /// What a prepared plan downloaded is still here.
    fn still_fetched(&self, held: &Held, plan: &Plan) -> Result<(), String> {
        match held {
            Held::Compose(_) => compose::still_pulled(plan),
            Held::Native(native) => match native.releases.has(&plan.to_version) {
                true => Ok(()),
                false => Err(format!(
                    "{} is no longer unpacked: prepare the update again",
                    plan.to_version
                )),
            },
        }
    }

    /// Runs a drained plan: backs up, swaps and commits, or puts back.
    fn apply_granted(&self, held: &Held, entry: &mut Entry) -> Result<(), String> {
        match held {
            Held::Compose(install) => {
                compose::apply_granted(install, entry, self.compose.settle, &self.roster)
            }
            Held::Native(native) => {
                let checked = native
                    .releases
                    .current()
                    .and_then(|current| match current == entry.plan.from_version {
                        true => Ok(()),
                        false => Err(format!(
                            "the install runs {current}, not {}, since the plan was prepared",
                            entry.plan.from_version
                        )),
                    })
                    .and_then(|()| self.still_fetched(held, &entry.plan));
                match checked {
                    Ok(()) => native.apply_with(entry, self.compose.settle, true, &self.roster),
                    Err(problem) => {
                        let problem = format!("{problem}; nothing was changed");
                        entry.record(State::Aborted, &problem)?;
                        Err(problem)
                    }
                }
            }
        }
    }

    fn writing(&self) -> MutexGuard<'_, ()> {
        self.writing
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn journal(&self) -> Result<Journal, Failure> {
        Journal::open(&self.state_dir).map_err(internal)
    }

    /// Reads one request and writes one answer; a client that sends nothing
    /// in time or too much gets no answer.
    fn answer(self: &Arc<Self>, stream: UnixStream) {
        let _ = stream.set_read_timeout(Some(IO_TIMEOUT));
        let _ = stream.set_write_timeout(Some(IO_TIMEOUT));
        let mut line = Vec::new();
        let read = BufReader::new(&stream)
            .take(MAX_LINE_BYTES as u64 + 1)
            .read_until(b'\n', &mut line);
        let response = match read {
            Err(error) => {
                log(&format!("a request could not be read: {error}"));
                return;
            }
            Ok(_) if line.len() > MAX_LINE_BYTES => {
                Response::failure(Failure::new(Failure::INVALID, "the request is too long"))
            }
            Ok(_) => self.handle(&line),
        };
        let mut text = serde_json::to_string(&response).expect("an answer serializes");
        text.push('\n');
        if let Err(error) = (&stream).write_all(text.as_bytes()) {
            log(&format!("an answer could not be sent: {error}"));
        }
    }

    fn handle(self: &Arc<Self>, line: &[u8]) -> Response {
        let request = match parse(line) {
            Ok(request) => request,
            Err(failure) => return Response::failure(failure),
        };
        let result = match request {
            Op::Status {} => self
                .journal()
                .and_then(|journal| status(&journal))
                .map(|status| Response::status(self.with_hosts(status))),
            Op::Activity { busy } => {
                self.roster.activity(busy);
                Ok(Response::relayed(None))
            }
            Op::Prepare {
                version,
                prereleases,
            } => self.prepare(&version, prereleases).map(Response::plan),
            Op::Consent(consent_request) => {
                let consented = self.locked(|journal| consent(journal, &consent_request, now()));
                if consented.is_ok() && consent_request.choice == Choice::Now {
                    self.start_drain();
                }
                consented.map(Response::plan)
            }
            Op::Cancel { plan } => self.cancel_plan(&plan).map(Response::plan),
            Op::Idle { plan } => {
                let waiting = self.journal().and_then(|journal| idle(&journal, &plan));
                if waiting.is_ok() {
                    self.start_drain();
                }
                waiting.map(Response::plan)
            }
            Op::Drained { plan } => self.on_drained(&plan).map(Response::plan),
            Op::Renew { plan, digest } => self.renew(&plan, &digest).map(Response::plan),
            // A participant's message (P48, P69), answered from the journal.
            Op::Relay {
                node,
                envelope,
                registered,
            } => self
                .roster
                .relay(&node, &envelope, registered)
                .map(Response::relayed),
        };
        result.unwrap_or_else(|failure| {
            // Escaped: the message may repeat what the client sent.
            log(&format!(
                "refused ({}): {:?}",
                failure.code, failure.message
            ));
            Response::failure(failure)
        })
    }

    /// Adds what the status says about the hosts of the install.
    fn with_hosts(&self, mut status: Status) -> Status {
        status.hosts = self.roster.hosts();
        status.accepts = vec!["activity".to_owned()];
        if let Kind::Native = self.kind
            && let Ok(registration) = native::Registration::read(&self.state_dir)
        {
            status.restarts = registration.roles();
            status.unsaved = registration.unsaved();
            status.root = Some(registration.root.display().to_string());
        }
        status
    }

    /// The owner's cancel, taken until the swap begins: also while the
    /// updater's own workers hold the install for a download, the wait for
    /// the nodes or the backup.
    fn cancel_plan(&self, plan: &str) -> Result<PlanView, Failure> {
        let _writing = self.writing();
        let held = hold_install(&self.lock);
        let working = self.pulling.load(Ordering::SeqCst)
            || self.starting.load(Ordering::SeqCst)
            || self.applying.load(Ordering::SeqCst);
        if let Err(failure) = &held
            && !working
        {
            return Err(failure.clone());
        }
        let journal = self.journal()?;
        let entry = named(&journal, plan)?;
        if entry.state == State::BackingUp && entry.plan.consent == Consent::BoundGrant {
            // The worker owns the journal: it ends the plan before swapping.
            return match self.roster.cancel(plan) {
                true => Ok(entry.view()),
                false => Err(Failure::new(
                    Failure::CONFLICT,
                    format!("plan {plan} is swapping and cannot be cancelled now"),
                )),
            };
        }
        cancel(&journal, plan)
    }

    /// Runs `act` on the journal as its only writer.
    fn locked<T>(&self, act: impl FnOnce(&Journal) -> Result<T, Failure>) -> Result<T, Failure> {
        let _writing = self.writing();
        let _install = hold_install(&self.lock)?;
        act(&self.journal()?)
    }

    /// Checks the release, records the plan in `preparing` and pulls its
    /// images in the background; the plan becomes `ready` when they are
    /// pulled and labelled with the version.
    fn prepare(self: &Arc<Self>, version: &str, prereleases: bool) -> Result<PlanView, Failure> {
        let bare = version.strip_prefix('v').unwrap_or(version);
        let wanted = Version::parse(bare)
            .map_err(|_| Failure::new(Failure::INVALID, format!("`{version}` is not a version")))?;
        let _writing = self.writing();
        let install = self.open().map_err(|problem| {
            if problem.starts_with("another pirc-updater") {
                Failure::new(Failure::BUSY, problem)
            } else {
                Failure::new(Failure::REFUSED, problem)
            }
        })?;
        let journal = self.journal()?;
        if let Some(active) = journal.active().map_err(internal)? {
            return Err(Failure::new(
                Failure::BUSY,
                format!(
                    "plan {} is still {}: one plan at a time",
                    active.plan.id, active.state
                ),
            ));
        }
        let checked = self
            .check(&install, &wanted, prereleases)
            .map_err(|problem| Failure::new(Failure::REFUSED, problem))?;
        let id = checked.plan.id.clone();
        let plan = checked.plan.clone();
        let entry = journal
            .begin(
                checked.plan,
                checked.keep,
                Some(checked.waiting_until),
                checked.snapshot_transcripts,
            )
            .map_err(internal)?;
        log(&format!(
            "plan {id}: preparing the update from {} to {}",
            entry.plan.from_version, entry.plan.to_version
        ));
        let view = entry.view();
        let server = self.clone();
        let fetch = checked.fetch;
        self.pulling.store(true, Ordering::SeqCst);
        std::thread::spawn(move || {
            let pulling = Pulling(server.clone());
            let pulled = server.fetch(&install, &fetch, &plan);
            let _writing = server.writing();
            let finished = server
                .journal()
                .map_err(|failure| failure.message)
                .and_then(|journal| match journal.active()? {
                    Some(mut entry) if entry.plan.id == id && entry.state == State::Preparing => {
                        match &pulled {
                            Ok(()) => entry.record(State::Ready, "downloaded and checked"),
                            Err(problem) => entry.record(State::Aborted, problem),
                        }
                    }
                    _ => Ok(()),
                });
            match (pulled, finished) {
                (_, Err(problem)) => log(&format!("plan {id}: {problem}")),
                (Ok(()), Ok(())) => log(&format!("plan {id} is ready")),
                (Err(problem), Ok(())) => log(&format!("plan {id} is aborted: {problem}")),
            }
            // The install lock is held until the plan is recorded.
            drop(pulling);
            drop(install);
        });
        Ok(view)
    }

    /// Makes the last plan `ready` again when it expired before it started
    /// (P37): the release is read on GitHub again and must give the same
    /// plan, and the images it pulled must still be here. Nothing is
    /// downloaded; the owner approves it as a new plan.
    fn renew(self: &Arc<Self>, plan: &str, digest: &str) -> Result<PlanView, Failure> {
        let _writing = self.writing();
        let install = self.open().map_err(|problem| {
            if problem.starts_with("another pirc-updater") {
                Failure::new(Failure::BUSY, problem)
            } else {
                Failure::new(Failure::REFUSED, problem)
            }
        })?;
        let journal = self.journal()?;
        let mut entry = renewable(&journal, plan, digest, now())?;
        self.still_fetched(&install, &entry.plan)
            .map_err(|problem| Failure::new(Failure::REFUSED, problem))?;
        self.recheck(&install, &entry.plan)
            .map_err(|problem| Failure::new(Failure::REFUSED, problem))?;
        entry.record_renewed().map_err(internal)?;
        log(&format!("plan {plan}: renewed for a new approval"));
        // The install lock is held until the plan is recorded.
        drop(install);
        Ok(entry.view())
    }

    /// Reads the release of the consented plan again on a worker and records
    /// `draining`, or ends the plan: aborted when the release was withdrawn
    /// or changed since the plan was prepared, expired when its deadline
    /// passed meanwhile (step 6 item 3). The worker holds the install lock
    /// until the outcome is recorded; when a run by hand holds it, the timer
    /// tries again (**Update now**) or the Gateway reports idle again.
    fn start_drain(self: &Arc<Self>) {
        if self.starting.swap(true, Ordering::SeqCst) {
            return;
        }
        let server = self.clone();
        std::thread::spawn(move || {
            let _starting = Starting(server.clone());
            if let Err(problem) = server.drain_checked() {
                log(&problem);
            }
        });
    }

    /// The Gateway reports it drained: the plan becomes `backing_up`, and a
    /// worker, given the install lock taken here, backs up, swaps and
    /// commits, holding the lock until the plan ends. A report repeated while
    /// the worker runs (it holds the lock) is answered with the plan.
    fn on_drained(self: &Arc<Self>, plan: &str) -> Result<PlanView, Failure> {
        let _writing = self.writing();
        let install = match self.open() {
            Ok(install) => install,
            Err(problem) => {
                let entry = named(&self.journal()?, plan)?;
                if entry.plan.consent == Consent::BoundGrant && under_way(entry.state) {
                    return Ok(entry.view());
                }
                return Err(if problem.starts_with("another pirc-updater") {
                    Failure::new(Failure::BUSY, problem)
                } else {
                    Failure::new(Failure::REFUSED, problem)
                });
            }
        };
        let journal = self.journal()?;
        let view = drained(&journal, plan)?;
        if view.state == State::BackingUp && !self.applying.swap(true, Ordering::SeqCst) {
            let mut entry = named(&journal, plan)?;
            let server = self.clone();
            std::thread::spawn(move || {
                let _applying = Applying(server.clone());
                // Declared after the guard, so the install lock is released
                // before `applying` is cleared.
                let install = install;
                let id = entry.plan.id.clone();
                log(&format!("plan {id}: backing up and swapping"));
                // Nothing else writes the journal meanwhile: every other
                // writer needs the install lock this worker holds.
                match server.apply_granted(&install, &mut entry) {
                    Ok(()) => log(&format!("plan {id} is done")),
                    Err(problem) => log(&format!("plan {id}: {problem}")),
                }
            });
        }
        Ok(view)
    }

    fn drain_checked(&self) -> Result<(), String> {
        let Some(entry) = self
            .journal()
            .map_err(|failure| failure.message)?
            .active()?
            .filter(may_start_draining)
        else {
            return Ok(());
        };
        let install = self.open()?;
        // Every participant that is present prepares before the Gateway
        // drains; one that cannot, or does not in time, ends the plan
        // before anything has changed.
        let rechecked = self.recheck(&install, &entry.plan).and_then(|()| {
            self.roster
                .await_prepared(&entry.plan.id)
                .map_err(|problem| format!("a node cannot take part: {problem}"))
        });
        let _writing = self.writing();
        let journal = self.journal().map_err(|failure| failure.message)?;
        let started = start_or_end(&journal, &entry.plan.id, rechecked, now());
        // The install lock is held until the outcome is recorded.
        drop(install);
        started
    }

    /// The release of `plan` read on GitHub again: the plan must come out
    /// the same but for its ID and creation time.
    fn recheck(&self, install: &Held, plan: &Plan) -> Result<(), String> {
        let wanted = Version::parse(&plan.to_version)
            .map_err(|_| format!("the plan's version {} does not parse", plan.to_version))?;
        // The version is the plan's own, which was allowed when it was
        // prepared; the waiting period was checked at consent.
        let checked = self
            .check(install, &wanted, true)
            .map_err(|problem| format!("the release was checked again and refused: {problem}"))?;
        if same_plan(&checked.plan, plan) {
            Ok(())
        } else {
            Err("the release changed after the plan was prepared".to_owned())
        }
    }

    /// Finishes or rolls back a plan left under way, as a run by hand would.
    fn reconcile(&self, active: Entry) {
        let recovered = self.open().and_then(|held| match held {
            Held::Compose(install) => {
                let current = install.read(FILE)?;
                compose::reconcile(&install, active, &current, self.compose.settle, true)
            }
            Held::Native(native) => native.reconcile(active, self.compose.settle, true),
        });
        match recovered {
            Ok(done) => log(&done),
            Err(problem) => log(&format!("an unfinished plan is left: {problem}")),
        }
    }

    /// At start: a plan a crash left while backing up is aborted, one left
    /// while changing the install is rolled back, and one left after its
    /// commit is done, as a run by hand would; one left while preparing is
    /// aborted; one waiting for the owner keeps waiting until its deadline.
    fn recover(&self) {
        let _writing = self.writing();
        let Ok(journal) = self.journal() else {
            log("cannot open the journal");
            return;
        };
        let active = match journal.active() {
            Ok(Some(active)) => active,
            Ok(None) => return,
            Err(problem) => {
                log(&problem);
                return;
            }
        };
        if left_under_way(&active) {
            self.reconcile(active);
            return;
        }
        let unfinished = active.state == State::Preparing
            || (active.plan.consent == Consent::BoundGrant && due(&active));
        if !unfinished {
            return;
        }
        let Ok(_install) = hold_install(&self.lock) else {
            // A run by hand owns the plan.
            return;
        };
        let mut active = active;
        if let Err(problem) = settle(&mut active, now()) {
            log(&problem);
        }
    }

    /// Ends a plan whose deadline passed, or a `preparing` plan no worker
    /// is pulling for (left by a failed write, or by a start that found the
    /// install locked), and starts draining an **Update now** plan no worker
    /// started (after a restart, or when a run by hand held the lock). It
    /// looks first without the install lock, so the timer never keeps a run
    /// by hand out.
    /// A native updater updates itself once a plan is done (never during
    /// one): the job runs outside this process, which it restarts.
    fn update_itself(&self) {
        if let Kind::Compose = self.kind {
            self.update_compose_updater();
            return;
        }
        let Ok(registration) = native::Registration::read(&self.state_dir) else {
            return;
        };
        let releases = native::releases::Releases::new(&registration.root);
        let Some(to) = self
            .journal()
            .ok()
            .and_then(|journal| native::selfupdate::due(&releases, &journal, &self.state_dir))
        else {
            return;
        };
        if registration.mode == pirc_update_plan::NativeMode::System {
            // Tried again at a later look when the install is busy.
            match native::selfupdate::move_link(
                &releases,
                &self.state_dir,
                (self.runner)().as_ref(),
                &to,
            ) {
                Ok(next) => log(&next),
                Err(problem) => log(&problem),
            }
            return;
        }
        let attempt = self.state_dir.join(native::selfupdate::ATTEMPT_FILE);
        if let Err(problem) = native::write_private(&attempt, &format!("{to}\nstarting\n")) {
            log(&format!(
                "cannot record the updater's own update: {problem}"
            ));
            return;
        }
        log(&format!("updating the updater to {to}"));
        if let Err(problem) = native::selfupdate::start_job(&registration, &to) {
            log(&problem);
        }
    }

    /// A Compose updater updates itself once a plan is done: a one-off
    /// container from the new image does it (compose_self.rs).
    fn update_compose_updater(&self) {
        let Ok(journal) = self.journal() else {
            return;
        };
        let Ok(current) = fs::read_to_string(FILE)
            .map_err(|error| error.to_string())
            .and_then(|text| Images::parse(&text))
        else {
            return;
        };
        let Some(image) = crate::compose_self::due(&self.state_dir, &journal, &current) else {
            return;
        };
        let attempt = self.state_dir.join(crate::compose_self::ATTEMPT_FILE);
        if let Err(problem) = native::write_private(&attempt, &format!("{image}\nstarting\n")) {
            log(&format!(
                "cannot record the updater's own update: {problem}"
            ));
            return;
        }
        log(&format!("updating the updater to {image}"));
        let reference = image.to_string();
        std::thread::spawn(move || {
            let started = Install::open().and_then(|install| {
                let project = install.project.clone();
                // The helper takes the lock itself.
                drop(install);
                crate::docker::pull_within(&reference, PULL_LIMIT)?;
                crate::docker::run_helper(
                    &project,
                    &reference,
                    crate::compose_self::HELPER,
                    &["compose", "update-updater", "--to", &reference],
                )
            });
            if let Err(problem) = started {
                log(&format!("cannot update the updater: {problem}"));
            }
        });
    }

    /// Whether a recovery that ran out of space is due another try.
    fn may_retry(&self, entry: &Entry) -> bool {
        if !crate::space::ran_short(&entry.note) {
            return false;
        }
        let mut last = self
            .retried
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if last.is_some_and(|at| at.elapsed() < SPACE_RETRY) {
            return false;
        }
        *last = Some(Instant::now());
        true
    }

    fn tick(self: &Arc<Self>) {
        self.update_itself();
        let waiting = self
            .journal()
            .ok()
            .and_then(|journal| journal.active().ok().flatten());
        let orphaned = |entry: &Entry| {
            (entry.state == State::Preparing && !self.pulling.load(Ordering::SeqCst))
                || (entry.plan.consent == Consent::BoundGrant
                    && entry.state == State::BackingUp
                    && !self.applying.load(Ordering::SeqCst))
        };
        let unstarted = |entry: &Entry| {
            may_start_draining(entry)
                && entry.state == State::Consented
                && entry
                    .consent
                    .as_ref()
                    .is_some_and(|consent| consent.choice == Choice::Now)
                && !self.starting.load(Ordering::SeqCst)
        };
        if waiting
            .as_ref()
            .is_some_and(|entry| !due(entry) && unstarted(entry))
        {
            self.start_drain();
            return;
        }
        // A worker that stopped part-way (a journal write failed): finished
        // or rolled back now, not only at the next start. A plan that needs
        // recovery is retried at the next start or by a run by hand, and one
        // that failed for lack of space also every few minutes.
        if waiting.as_ref().is_some_and(|entry| {
            entry.plan.consent == Consent::BoundGrant
                && left_under_way(entry)
                && entry.state != State::BackingUp
                && (entry.state != State::RecoveryRequired || self.may_retry(entry))
                && !self.applying.load(Ordering::SeqCst)
        }) {
            let _writing = self.writing();
            // Read again: reconcile takes the install lock, so a worker or a
            // run by hand that holds it keeps the plan.
            if let Some(active) = self
                .journal()
                .ok()
                .and_then(|journal| journal.active().ok().flatten())
                .filter(left_under_way)
            {
                self.reconcile(active);
            }
            return;
        }
        if !waiting
            .as_ref()
            .is_some_and(|entry| due(entry) || orphaned(entry))
        {
            return;
        }
        let ended = self.locked(|journal| {
            let Some(mut active) = journal.active().map_err(internal)? else {
                return Ok(None);
            };
            if active.state == State::BackingUp && self.applying.load(Ordering::SeqCst) {
                return Ok(None);
            }
            let id = active.plan.id.clone();
            let backing_up = active.state == State::BackingUp;
            let ended = settle(&mut active, now()).map_err(internal)?;
            if ended && backing_up {
                match self.kind {
                    Kind::Compose => crate::backup::Snapshots::new(&self.state_dir).discard(&id),
                    Kind::Native => {
                        native::discard_snapshot(&self.state_dir, (self.runner)().as_ref(), &id);
                    }
                }
            }
            Ok(ended.then_some(id))
        });
        match ended {
            Ok(Some(id)) => log(&format!(
                "plan {id} ended: past its deadline, or left while preparing"
            )),
            Ok(None) => {}
            Err(failure) if failure.code == Failure::BUSY => {}
            Err(failure) => log(&failure.message),
        }
    }
}

fn parse(line: &[u8]) -> Result<Op, Failure> {
    let value: serde_json::Value = serde_json::from_slice(line)
        .map_err(|_| Failure::new(Failure::INVALID, "the request is not JSON"))?;
    let protocol = value.get("protocol").and_then(serde_json::Value::as_u64);
    if protocol != Some(u64::from(PROTOCOL)) {
        return Err(Failure::new(
            Failure::PROTOCOL,
            format!("this updater speaks protocol {PROTOCOL}"),
        ));
    }
    let request: Request = serde_json::from_value(value)
        .map_err(|error| Failure::new(Failure::INVALID, format!("the request: {error}")))?;
    Ok(request.request)
}

/// The active plan and the last one.
pub fn status(journal: &Journal) -> Result<Status, Failure> {
    let active = journal.active().map_err(internal)?;
    let last = match &active {
        Some(_) => None,
        None => journal.last().map_err(internal)?,
    };
    Ok(Status {
        version: env!("CARGO_PKG_VERSION").to_owned(),
        active: active.as_ref().map(Entry::view),
        last: last.as_ref().map(Entry::view),
        hosts: Vec::new(),
        restarts: Vec::new(),
        unsaved: Vec::new(),
        accepts: Vec::new(),
        root: None,
    })
}

/// A plan prepared for a bound grant whose deadline has passed.
fn due(entry: &Entry) -> bool {
    entry
        .expires_at()
        .is_some_and(|deadline| now().unix() > deadline.unix())
}

/// The active plan, when it is the one named.
fn named(journal: &Journal, plan: &str) -> Result<Entry, Failure> {
    journal
        .active()
        .map_err(internal)?
        .filter(|entry| entry.plan.id == plan)
        .ok_or_else(|| Failure::new(Failure::NOT_FOUND, format!("no active plan {plan}")))
}

/// A plan that has not changed the install, called only when no worker or
/// run by hand works on it: one left while preparing is aborted, however it
/// was started. One prepared through the Gateway and left while backing up
/// is aborted too, and one past its deadline expires, or is aborted when its
/// drain did not finish in time. True when the plan ended.
fn settle(entry: &mut Entry, now: Timestamp) -> Result<bool, String> {
    if entry.state == State::Preparing {
        entry.record(State::Aborted, "the updater stopped while preparing")?;
        return Ok(true);
    }
    if entry.plan.consent != Consent::BoundGrant {
        return Ok(false);
    }
    if entry.state == State::BackingUp {
        // Called only when no worker backs up for it: nothing was swapped.
        // The caller removes a partial snapshot.
        entry.record(
            State::Aborted,
            "the backup did not start or stopped; nothing was changed",
        )?;
        return Ok(true);
    }
    match entry.expires_at() {
        Some(deadline) if now.unix() > deadline.unix() => {
            match entry.state {
                State::Ready => entry.record(State::Expired, "not approved in time")?,
                State::Draining => entry.record(
                    State::Aborted,
                    "the Gateway did not drain in time; nothing was changed",
                )?,
                _ => entry.record(
                    State::Expired,
                    "the update did not start before the consent's deadline",
                )?,
            }
            Ok(true)
        }
        _ => Ok(false),
    }
}

/// Records the outcome of reading the release again for the consented plan
/// `id`: `draining`, or aborted with the reason; expired when its deadline
/// passed meanwhile. Nothing, when the plan changed state meanwhile.
fn start_or_end(
    journal: &Journal,
    id: &str,
    rechecked: Result<(), String>,
    at: Timestamp,
) -> Result<(), String> {
    let Some(mut entry) = journal
        .active()?
        .filter(|active| active.plan.id == id && may_start_draining(active))
    else {
        return Ok(());
    };
    if settle(&mut entry, at)? {
        log(&format!("plan {id} expired before it could drain"));
        return Ok(());
    }
    match rechecked {
        Err(problem) => {
            entry.record(State::Aborted, &problem)?;
            log(&format!("plan {id} is aborted: {problem}"));
        }
        Ok(()) => {
            let overrun = entry
                .consent
                .as_ref()
                .map_or(Overrun::Cancel, |consent| consent.overrun);
            entry.record_drain(drain_times(at, overrun))?;
            log(&format!("plan {id}: draining"));
        }
    }
    Ok(())
}

/// A plan past the drain: the worker is applying it (or was).
fn under_way(state: State) -> bool {
    !matches!(
        state,
        State::Preparing | State::Ready | State::Consented | State::WaitingIdle | State::Draining
    )
}

/// A plan a stopped worker or a crash left between backing up and done.
fn left_under_way(entry: &Entry) -> bool {
    entry.state.is_changing()
        || matches!(
            entry.state,
            State::BackingUp | State::Committed | State::Resuming
        )
}

/// A consented plan prepared for a bound grant that has not started
/// draining.
fn may_start_draining(entry: &Entry) -> bool {
    entry.plan.consent == Consent::BoundGrant
        && matches!(entry.state, State::Consented | State::WaitingIdle)
}

/// A drain asked for at `at`: the owner's overrun choice applies after
/// [`DRAIN_LIMIT_SECONDS`]; the plan is aborted then, or after the extra
/// wait the owner chose, or after [`TOOL_BOUNDARY_GRACE_SECONDS`] while
/// runs stop at their next tool boundary.
fn drain_times(at: Timestamp, overrun: Overrun) -> Drain {
    let limit = at.unix() + DRAIN_LIMIT_SECONDS;
    let until = match overrun {
        Overrun::Wait { extra_minutes } => limit + i64::from(extra_minutes) * 60,
        Overrun::ToolBoundary => limit + TOOL_BOUNDARY_GRACE_SECONDS,
        Overrun::Cancel => limit,
    };
    Drain {
        since: at.to_rfc3339(),
        limit: Timestamp::from_unix(limit).to_rfc3339(),
        until: Timestamp::from_unix(until).to_rfc3339(),
    }
}

/// Two plans for the same update: equal but for their IDs and creation
/// times.
fn same_plan(checked: &Plan, prepared: &Plan) -> bool {
    let fields = |plan: &Plan| {
        let mut value = serde_json::to_value(plan).expect("a plan serializes");
        if let Some(object) = value.as_object_mut() {
            object.remove("id");
            object.remove("createdAt");
        }
        value
    };
    fields(checked) == fields(prepared)
}

/// How long after it expired a plan may be renewed: past this its images
/// may be pruned and the release may have moved on, so it is prepared again.
pub const RENEW_WINDOW_SECONDS: i64 = 24 * 3600;

/// The plan named, when it can be renewed (P37): no plan is active, it is
/// the last one, prepared for a bound grant, expired within
/// [`RENEW_WINDOW_SECONDS`] and with the digest the owner saw. Only a plan
/// that never started draining expires, so nothing was changed.
pub fn renewable(
    journal: &Journal,
    plan: &str,
    digest: &str,
    now: Timestamp,
) -> Result<Entry, Failure> {
    let conflict = |message: String| Failure::new(Failure::CONFLICT, message);
    if let Some(active) = journal.active().map_err(internal)? {
        return Err(Failure::new(
            Failure::BUSY,
            format!(
                "plan {} is still {}: one plan at a time",
                active.plan.id, active.state
            ),
        ));
    }
    let entry = journal
        .last()
        .map_err(internal)?
        .filter(|entry| entry.plan.id == plan)
        .ok_or_else(|| {
            Failure::new(
                Failure::NOT_FOUND,
                format!("plan {plan} is not the last plan"),
            )
        })?;
    if entry.plan.consent != Consent::BoundGrant {
        return Err(conflict(format!("plan {plan} was started by hand")));
    }
    if entry.state != State::Expired {
        return Err(conflict(format!(
            "plan {plan} is {} and cannot be renewed; prepare the update again",
            entry.state
        )));
    }
    if entry.plan.digest().0 != digest {
        return Err(conflict(format!("plan {plan} has another digest")));
    }
    let expired = Timestamp::parse(&entry.updated_at).map_err(internal)?;
    if now.unix() > expired.unix() + RENEW_WINDOW_SECONDS {
        return Err(conflict(format!(
            "plan {plan} expired more than a day ago; prepare the update again"
        )));
    }
    Ok(entry)
}

/// Records the owner's consent for a `ready` plan this updater prepared for
/// a bound grant, with the same digest, once.
pub fn consent(
    journal: &Journal,
    request: &ConsentRequest,
    now: Timestamp,
) -> Result<PlanView, Failure> {
    let conflict = |message: String| Failure::new(Failure::CONFLICT, message);
    let invalid = |message: &str| Failure::new(Failure::INVALID, message);
    let mut entry = named(journal, &request.plan)?;
    if entry.plan.consent != Consent::BoundGrant {
        return Err(conflict(format!(
            "plan {} was started by hand and takes no consent",
            entry.plan.id
        )));
    }
    if entry
        .expires_at()
        .is_some_and(|deadline| now.unix() > deadline.unix())
    {
        let id = entry.plan.id.clone();
        settle(&mut entry, now).map_err(internal)?;
        return Err(conflict(format!("plan {id} expired; prepare it again")));
    }
    if entry.state != State::Ready {
        return Err(conflict(format!(
            "plan {} is {}, not ready",
            entry.plan.id, entry.state
        )));
    }
    if request.digest != entry.plan.digest().0 {
        return Err(conflict(format!(
            "plan {} has another digest",
            entry.plan.id
        )));
    }
    let deadline = match request.choice {
        Choice::Now => {
            if request.deadline.is_some() {
                return Err(invalid("Update now takes no deadline"));
            }
            now.unix() + UPDATE_NOW_SECONDS
        }
        Choice::WhenIdle => {
            let waiting_until = entry
                .waiting_until
                .as_deref()
                .and_then(|at| Timestamp::parse(at).ok())
                .ok_or_else(|| {
                    Failure::new(Failure::REFUSED, "this plan can only be applied now")
                })?;
            if now.unix() < waiting_until.unix() {
                return Err(Failure::new(
                    Failure::REFUSED,
                    format!(
                        "the release's waiting period lasts until {}: only Update now is \
                         possible before then",
                        waiting_until.to_rfc3339()
                    ),
                ));
            }
            let deadline = match &request.deadline {
                None => now.unix() + WHEN_IDLE_DEFAULT_SECONDS,
                Some(text) => Timestamp::parse(text)
                    .map_err(|_| invalid("the deadline is not an RFC 3339 time"))?
                    .unix(),
            };
            if deadline <= now.unix() || deadline > now.unix() + WHEN_IDLE_MAX_SECONDS {
                return Err(invalid(
                    "the deadline must be in the future and at most 7 days ahead",
                ));
            }
            deadline
        }
    };
    if let Overrun::Wait { extra_minutes } = request.overrun
        && !(1..=MAX_EXTRA_MINUTES).contains(&extra_minutes)
    {
        return Err(invalid("the extra wait is 1 to 120 minutes"));
    }
    entry
        .record_consent(ConsentRecord {
            choice: request.choice,
            deadline: Timestamp::from_unix(deadline).to_rfc3339(),
            overrun: request.overrun,
            at: now.to_rfc3339(),
        })
        .map_err(internal)?;
    if request.choice == Choice::WhenIdle {
        entry
            .record(State::WaitingIdle, "waiting until pirc is idle")
            .map_err(internal)?;
    }
    log(&format!("plan {}: consent recorded", entry.plan.id));
    Ok(entry.view())
}

/// The Gateway reports it is idle: a plan waiting for that may start
/// draining (the caller starts the worker).
pub fn idle(journal: &Journal, plan: &str) -> Result<PlanView, Failure> {
    let entry = named(journal, plan)?;
    if !may_start_draining(&entry) {
        return Err(Failure::new(
            Failure::CONFLICT,
            format!("plan {plan} is {} and does not wait to drain", entry.state),
        ));
    }
    Ok(entry.view())
}

/// The Gateway holds its drain fence and has no run in progress: the plan
/// becomes `backing_up` (the caller starts the worker). A report repeated
/// while the plan is under way is answered with the plan.
pub fn drained(journal: &Journal, plan: &str) -> Result<PlanView, Failure> {
    let mut entry = named(journal, plan)?;
    if entry.plan.consent == Consent::BoundGrant
        && !matches!(
            entry.state,
            State::Ready | State::Consented | State::WaitingIdle | State::Draining
        )
    {
        return Ok(entry.view());
    }
    if entry.plan.consent != Consent::BoundGrant || entry.state != State::Draining {
        return Err(Failure::new(
            Failure::CONFLICT,
            format!("plan {plan} is {} and not draining", entry.state),
        ));
    }
    // Too late: the drain's time is up, and the plan ends as the timer would
    // end it.
    if settle(&mut entry, now()).map_err(internal)? {
        return Err(Failure::new(
            Failure::CONFLICT,
            format!("plan {plan} did not drain in time"),
        ));
    }
    log(&format!("plan {plan}: the Gateway drained"));
    entry
        .record(State::BackingUp, "the Gateway drained")
        .map_err(internal)?;
    Ok(entry.view())
}

/// Aborts a plan prepared through the Gateway that has not started backing
/// up (one backing up is cancelled by its worker). A plan run by hand, or one under way, is not touched.
pub fn cancel(journal: &Journal, plan: &str) -> Result<PlanView, Failure> {
    let mut entry = named(journal, plan)?;
    if entry.plan.consent != Consent::BoundGrant {
        return Err(Failure::new(
            Failure::CONFLICT,
            format!("plan {plan} was started by hand"),
        ));
    }
    match entry.state {
        State::Preparing
        | State::Ready
        | State::Consented
        | State::WaitingIdle
        | State::Draining => {
            entry.record(State::Aborted, CANCELLED).map_err(internal)?;
            log(&format!("plan {plan} was cancelled"));
            Ok(entry.view())
        }
        state => Err(Failure::new(
            Failure::CONFLICT,
            format!("plan {plan} is {state} and cannot be cancelled now"),
        )),
    }
}

#[cfg(test)]
mod tests;
