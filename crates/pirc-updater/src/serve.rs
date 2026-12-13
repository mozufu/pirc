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
//! Draining comes with the Gateway's drain fence: until then a consented
//! plan waits and expires at its deadline, and nothing is swapped from here.

use std::fs::{self, File, OpenOptions};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::fs::{FileTypeExt, PermissionsExt, chown};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use pirc_release_fetch::Github;
use pirc_release_info::{Timestamp, Version};
use pirc_update_plan::socket::{
    Choice, ConsentRecord, ConsentRequest, Failure, MAX_EXTRA_MINUTES, MAX_LINE_BYTES, Op, Overrun,
    PROTOCOL, PlanView, Request, Response, Status, UPDATE_NOW_SECONDS, WHEN_IDLE_DEFAULT_SECONDS,
    WHEN_IDLE_MAX_SECONDS,
};
use pirc_update_plan::{Consent, State};

use crate::compose::{self, Install, LOCK, Options};
use crate::images::FILE;
use crate::journal::{Entry, Journal, now};

/// How long one connection may take to send its request or read the answer.
const IO_TIMEOUT: Duration = Duration::from_secs(5);
/// How often plans waiting for the owner are checked for their deadline.
const TICK: Duration = Duration::from_secs(15);
/// The longest one image pull of a prepare may take.
const PULL_LIMIT: Duration = Duration::from_secs(30 * 60);

pub struct ServeOptions {
    pub socket: PathBuf,
    /// The socket's owner: the Gateway's user and group.
    pub owner: Option<(u32, u32)>,
    pub compose: Options,
    pub github_base: Option<String>,
}

struct Server {
    state_dir: PathBuf,
    install_dir: PathBuf,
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
}

/// Clears `pulling` when the worker ends, a panic included.
struct Pulling(Arc<Server>);

impl Drop for Pulling {
    fn drop(&mut self) {
        self.0.pulling.store(false, Ordering::SeqCst);
    }
}

fn log(message: &str) {
    eprintln!("pirc-updater: {message}");
}

fn internal(problem: impl Into<String>) -> Failure {
    Failure::new(Failure::INTERNAL, problem)
}

pub fn serve(options: ServeOptions) -> Result<(), String> {
    let install_dir =
        std::env::current_dir().map_err(|error| format!("no working directory: {error}"))?;
    if !install_dir.join(FILE).is_file() {
        return Err(format!(
            "no {FILE} in {}: run the updater from the install directory",
            install_dir.display()
        ));
    }
    let server = Arc::new(Server {
        state_dir: compose::state_dir(),
        install_dir,
        compose: options.compose,
        github_base: options.github_base,
        writing: Mutex::new(()),
        pulling: AtomicBool::new(false),
    });
    let listener = bind(&options.socket, options.owner)?;
    log(&format!("listening on {}", options.socket.display()));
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

/// Binds the socket owner-only, replacing a socket left by an earlier run
/// (never another kind of file).
fn bind(path: &Path, owner: Option<(u32, u32)>) -> Result<UnixListener, String> {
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
    fs::set_permissions(path, fs::Permissions::from_mode(0o600))
        .map_err(|error| format!("cannot set the mode of {name}: {error}"))?;
    if let Some((uid, gid)) = owner {
        chown(path, Some(uid), Some(gid))
            .map_err(|error| format!("cannot give {name} to {uid}:{gid}: {error}"))?;
    }
    Ok(listener)
}

/// The install lock, held while this process writes the journal, so a run
/// by hand never works beside it.
fn hold_install(dir: &Path) -> Result<File, Failure> {
    let lock = OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(dir.join(LOCK))
        .map_err(|error| internal(format!("cannot open {LOCK}: {error}")))?;
    lock.try_lock().map_err(|_| {
        Failure::new(
            Failure::BUSY,
            "the updater is working on this install; try again shortly",
        )
    })?;
    Ok(lock)
}

impl Server {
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
                .map(Response::status),
            Op::Prepare {
                version,
                prereleases,
            } => self.prepare(&version, prereleases).map(Response::plan),
            Op::Consent(consent_request) => self
                .locked(|journal| consent(journal, &consent_request, now()))
                .map(Response::plan),
            Op::Cancel { plan } => self
                .locked(|journal| cancel(journal, &plan))
                .map(Response::plan),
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

    /// Runs `act` on the journal as its only writer.
    fn locked<T>(&self, act: impl FnOnce(&Journal) -> Result<T, Failure>) -> Result<T, Failure> {
        let _writing = self.writing();
        let _install = hold_install(&self.install_dir)?;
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
        let install = Install::open().map_err(|problem| {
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
        let current = install
            .read(FILE)
            .map_err(|problem| Failure::new(Failure::REFUSED, problem))?;
        current
            .check_names(&self.compose.registry)
            .map_err(|problem| Failure::new(Failure::REFUSED, problem))?;
        let options = Options {
            allow_prereleases: prereleases,
            // The owner decides inside the waiting period, with **Update
            // now** only (P54); consent checks it.
            inside_waiting_period: true,
            settle: self.compose.settle,
            registry: self.compose.registry.clone(),
        };
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|error| internal(format!("cannot start: {error}")))?;
        let github = Github::new(self.github_base.clone(), crate::USER_AGENT, |builder| {
            builder
        });
        let checked = runtime
            .block_on(compose::check_update(
                &install,
                &current,
                &github,
                &wanted,
                &options,
                Consent::BoundGrant,
            ))
            .map_err(|problem| Failure::new(Failure::REFUSED, problem))?;
        let id = checked.plan.id.clone();
        let to_version = checked.plan.to_version.clone();
        let entry = journal
            .begin(
                checked.plan,
                compose::kept(&install),
                Some(checked.waiting_until),
            )
            .map_err(internal)?;
        log(&format!(
            "plan {id}: preparing the update from {} to {to_version}",
            entry.plan.from_version
        ));
        let view = entry.view();
        let server = self.clone();
        let next = checked.next;
        self.pulling.store(true, Ordering::SeqCst);
        std::thread::spawn(move || {
            let pulling = Pulling(server.clone());
            let pulled = compose::pull(&next, &to_version, Some(PULL_LIMIT));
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

    /// At start: a plan a crash left while changing the install is finished
    /// or rolled back as a run by hand would; one left while preparing is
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
        if active.state.is_changing() {
            let recovered = Install::open().and_then(|install| {
                let current = install.read(FILE)?;
                compose::reconcile(&install, active, &current, self.compose.settle)
            });
            match recovered {
                Ok(done) => log(&done),
                Err(problem) => log(&format!("an unfinished plan is left: {problem}")),
            }
            return;
        }
        if !(active.plan.consent == Consent::BoundGrant
            && (active.state == State::Preparing || due(&active)))
        {
            return;
        }
        let Ok(_install) = hold_install(&self.install_dir) else {
            // A run by hand owns the plan.
            return;
        };
        if let Err(problem) = settle_waiting(active, now()) {
            log(&problem);
        }
    }

    /// Ends a plan whose deadline passed, or a `preparing` plan no worker
    /// is pulling for (left by a failed write, or by a start that found the
    /// install locked). It looks first without the install lock, so the
    /// timer never keeps a run by hand out.
    fn tick(&self) {
        let waiting = self
            .journal()
            .ok()
            .and_then(|journal| journal.active().ok().flatten());
        let orphaned = |entry: &Entry| {
            entry.plan.consent == Consent::BoundGrant
                && entry.state == State::Preparing
                && !self.pulling.load(Ordering::SeqCst)
        };
        if !waiting
            .as_ref()
            .is_some_and(|entry| due(entry) || orphaned(entry))
        {
            return;
        }
        let ended = self.locked(|journal| {
            let Some(active) = journal.active().map_err(internal)? else {
                return Ok(None);
            };
            let id = active.plan.id.clone();
            settle_waiting(active, now())
                .map(|ended| ended.then_some(id))
                .map_err(internal)
        });
        match ended {
            Ok(Some(id)) => log(&format!(
                "plan {id} ended: expired, or left while preparing"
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
    })
}

/// A plan waiting for the owner whose deadline has passed.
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

/// A plan prepared through the Gateway that is not under way: one left while
/// preparing is aborted (called only when no worker pulls for it); any one
/// past its deadline expires. True when the plan ended.
fn settle_waiting(mut entry: Entry, now: Timestamp) -> Result<bool, String> {
    if entry.plan.consent != Consent::BoundGrant {
        return Ok(false);
    }
    if entry.state == State::Preparing {
        entry.record(State::Aborted, "the updater stopped while preparing")?;
        return Ok(true);
    }
    match entry.expires_at() {
        Some(deadline) if now.unix() > deadline.unix() => {
            let note = if entry.state == State::Ready {
                "not approved in time"
            } else {
                "the update did not start before the consent's deadline"
            };
            entry.record(State::Expired, note)?;
            Ok(true)
        }
        _ => Ok(false),
    }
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
        settle_waiting(entry, now).map_err(internal)?;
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
    log(&format!("plan {}: consent recorded", entry.plan.id));
    Ok(entry.view())
}

/// Aborts a plan prepared through the Gateway that has not started
/// draining. A plan run by hand, or one under way, is not touched.
pub fn cancel(journal: &Journal, plan: &str) -> Result<PlanView, Failure> {
    let mut entry = named(journal, plan)?;
    if entry.plan.consent != Consent::BoundGrant {
        return Err(Failure::new(
            Failure::CONFLICT,
            format!("plan {plan} was started by hand"),
        ));
    }
    match entry.state {
        State::Ready | State::Consented | State::WaitingIdle => {
            entry
                .record(State::Aborted, "cancelled by the owner")
                .map_err(internal)?;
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
