//! The node's browsers: a port of `node/browser.ts`'s `BrowserManager`. One
//! Chromium per profile (under `PIRC_BROWSER_PROFILES_DIR`; see
//! [`ProfileKey`]: one per workspace, one temporary profile per pot
//! session, and one kept per pot that keeps its logins), a tab group per
//! session, the agent's operations, the viewers (state, screencast, log), the
//! user/agent mode and handoff, recordings, the idle sweep and shutdown.
//!
//! Not a sandbox: the browser has the node account's network access and
//! its profile's logins; [`super::hosts`] limits where it goes.
//!
//! TS ran on one thread; here the manager's state is behind one mutex
//! ([`State`], the maps of the TS class) and one per session tab
//! ([`TabState`]), never held across an await, always taken in that order.
//! Agent requests run detached ([`BrowserService::handle`]): dropping the
//! returned future is TS's abort, which only ends waits for the user
//! (`waitForAgentMode`) and the check before an operation starts; an
//! operation already running (a launch, a navigation, a recording) finishes
//! and its result is discarded. The runner aborts through
//! [`BrowserService::handle_with_abort`] instead, which still waits for the
//! operation to settle (TS's `browser_cancel` kept the request in flight
//! until then).
//!
//! A page read ([`read`]) has a browser of its own, outside all of this:
//! one fresh Chromium per read, closed when the read ends.
//!
//! The engine is reached through [`seam`] (TS's `settings.launch` test
//! hook), so the session lifecycle is unit-tested with a fake context.

#[cfg(test)]
mod chromium_tests;
mod input;
mod ops;
mod pot_profile;
pub mod read;
#[cfg(test)]
mod read_tests;
pub(crate) mod seam;
#[cfg(test)]
mod tests;
mod view;

use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock, Weak};
use std::time::Duration;

use pirc_config::node::{BrowserSettings, NodeConfig};
use pirc_config::{Env, POTS_WORKSPACE_ID};
use serde_json::{Value, json};
use tokio::sync::{oneshot, watch};
use tokio::task::AbortHandle;
use tokio::time::Instant;

use self::seam::{ChromiumLauncher, ContextRef, Launcher, PageRef};
use super::chromium_version::{ChromiumVersion, Verdict};
use super::hosts::HostGuard;
use super::recording::Recording;
use super::{BoxFuture, BrowserService, BrowserTarget, Detach, FrameSink, IdleCloser, PotBrowser};
use crate::error::{ApiError, ApiResult};

/// Tabs (pages) one session may have open (`TABS_PER_SESSION`).
const TABS_PER_SESSION: usize = 8;
pub(super) const NO_CHROMIUM: &str = "No Chromium found on this node; set PIRC_BROWSER_EXECUTABLE";
/// Looks for the host Chromium ([`pirc_config::node::browser_executable`]).
type Search = Box<dyn Fn() -> Option<std::path::PathBuf> + Send + Sync>;
/// Log entries kept per session (`LOG_LIMIT`).
const LOG_LIMIT: usize = 150;
/// How often idle sessions are looked for.
const SWEEP_INTERVAL: Duration = Duration::from_secs(60);
/// How long closing a context may take before it is left alone.
const CONTEXT_CLOSE_TIMEOUT: Duration = Duration::from_secs(10);

/// The node's browsers ([`BrowserService`]). Nothing is launched until an
/// agent or a viewer opens a page.
pub struct BrowserManager {
    inner: Arc<Inner>,
}

impl BrowserManager {
    pub fn new(config: &NodeConfig, env: &Env) -> Self {
        let env_of_search = env.clone();
        Self::build(
            config.browser.clone(),
            pirc_config::env_allowlist::without_secrets(env, &[]),
            Arc::new(ChromiumLauncher),
            Box::new(move || pirc_config::node::browser_executable(&env_of_search)),
        )
    }

    /// With another engine behind [`seam::Launcher`] (tests). `env` is
    /// Chromium's and ffmpeg's whole environment.
    #[cfg(test)]
    pub(crate) fn with_launcher(
        settings: BrowserSettings,
        env: BTreeMap<String, String>,
        launcher: Arc<dyn Launcher>,
    ) -> Self {
        let executable = settings.executable.clone();
        Self::build(
            settings,
            env,
            launcher,
            Box::new(move || executable.clone()),
        )
    }

    /// `search` looks for the host Chromium again.
    fn build(
        settings: BrowserSettings,
        env: BTreeMap<String, String>,
        launcher: Arc<dyn Launcher>,
        search: Search,
    ) -> Self {
        // Reads of an earlier run of the node left behind (it stopped
        // during a read): no read is in flight before this manager exists.
        let _ = std::fs::remove_dir_all(settings.profiles_dir.join(read::READS_DIR));
        // Temporary pot profiles an earlier run left behind (it stopped or
        // crashed with a browser open): no browser uses one yet.
        pot_profile::sweep_temporary(&settings.profiles_dir);
        Self {
            inner: Arc::new(Inner {
                hosts: Arc::new(LazyHosts {
                    settings: settings.clone(),
                    guard: OnceLock::new(),
                }),
                found: Mutex::new(settings.executable.clone()),
                search,
                settings,
                env,
                launcher,
                read_slots: Arc::new(tokio::sync::Semaphore::new(read::READS_IN_FLIGHT_MAX)),
                state: Mutex::new(State::default()),
                seq: AtomicU64::new(1),
                sweeping: AtomicBool::new(false),
                sweeper: Mutex::new(None),
                chromium: Mutex::new(None),
                chromium_read: Arc::new(tokio::sync::Notify::new()),
                idle_closer: OnceLock::new(),
            }),
        }
    }
}

impl BrowserService for BrowserManager {
    fn holds_session(&self, session_id: &str) -> bool {
        let state = self.inner.lock();
        state.tabs.contains_key(session_id) || state.operations.contains_key(session_id)
    }

    fn enabled(&self) -> bool {
        self.inner.settings.enabled && self.inner.executable().is_some()
    }

    fn chromium(&self) -> BoxFuture<'_, Option<pirc_protocol::ChromiumReport>> {
        Box::pin(async move {
            let minimum = ChromiumVersion::minimum();
            // The scheduled report looks for Chromium again.
            let report = match self.inner.look_for_chromium() {
                Some(executable) if self.inner.settings.enabled => self
                    .inner
                    .chromium_verdict(&executable)
                    .await
                    .report(minimum),
                _ => pirc_protocol::ChromiumReport {
                    minimum: minimum.to_string(),
                    version: None,
                    status: pirc_protocol::ChromiumStatus::Unavailable,
                },
            };
            Some(report)
        })
    }

    fn chromium_reads(&self) -> Option<Arc<tokio::sync::Notify>> {
        Some(self.inner.chromium_read.clone())
    }

    fn handle(
        &self,
        target: BrowserTarget,
        op: String,
        args: Value,
    ) -> BoxFuture<'_, ApiResult<Value>> {
        let signal = Signal::new();
        let task = tokio::spawn(super::effects::inherit(self.inner.clone().handle(
            target,
            op,
            args,
            signal.clone(),
        )));
        let abort = AbortOnDrop(signal);
        Box::pin(async move {
            let result = task.await;
            drop(abort);
            result.unwrap_or_else(|error| Err(panicked(error)))
        })
    }

    fn handle_with_abort(
        &self,
        target: BrowserTarget,
        op: String,
        args: Value,
        mut abort: watch::Receiver<bool>,
    ) -> BoxFuture<'_, ApiResult<Value>> {
        let signal = Signal::new();
        let mut task = tokio::spawn(super::effects::inherit(self.inner.clone().handle(
            target,
            op,
            args,
            signal.clone(),
        )));
        let abort_on_drop = AbortOnDrop(signal.clone());
        Box::pin(async move {
            let result = tokio::select! {
                result = &mut task => result,
                () = async { let _ = abort.wait_for(|aborted| *aborted).await; } => {
                    signal.abort();
                    task.await
                }
            };
            drop(abort_on_drop);
            result.unwrap_or_else(|error| Err(panicked(error)))
        })
    }

    fn attach(&self, session_id: &str, send: FrameSink) -> Detach {
        self.inner.attach(session_id, send)
    }

    fn input(
        &self,
        target: BrowserTarget,
        message: Value,
    ) -> BoxFuture<'_, ApiResult<Option<Value>>> {
        Box::pin(self.inner.clone().input(target, message))
    }

    fn run_stopped(&self, session_id: &str) {
        self.inner.end_handoff(session_id);
    }

    fn set_idle_closer(&self, close: IdleCloser) {
        let _ = self.inner.idle_closer.set(close);
    }

    fn close_session(&self, session_id: &str) -> BoxFuture<'_, ApiResult<()>> {
        Box::pin(self.inner.close_session(session_id))
    }

    fn remove_kept_profile(&self, pot_id: &str) -> BoxFuture<'_, ()> {
        let inner = self.inner.clone();
        let pot = pot_id.to_owned();
        Box::pin(async move { inner.remove_kept_profile(&pot).await })
    }

    fn shutdown(&self) -> BoxFuture<'_, ()> {
        let inner = self.inner.clone();
        Box::pin(async move { inner.shutdown().await })
    }
}

/// A workspace's browser profile directory name under the profiles
/// directory: its id with `[^a-zA-Z0-9_-]` as `_`.
pub fn profile_name(workspace_id: &str) -> String {
    sanitize(workspace_id)
}

/// The directory under the profiles directory that holds the temporary
/// profiles of pot sessions (P49). The `.` keeps it apart from every
/// [`profile_name`].
pub const POT_PROFILES_DIR: &str = "pots.d";
/// The directory that holds the profiles pots keep (their setting "Keep
/// browser logins"): one per pot. Never swept at start.
pub const POT_KEPT_PROFILES_DIR: &str = "pots.kept.d";

/// Which profile, and so which Chromium, a session's browser uses.
///
/// - A session of a workspace shares the workspace's profile, which stays
///   (a login made once serves every session there).
/// - A session a pot owns or opened (P49) never gets a workspace's profile:
///   its profile is temporary, a fresh directory under `pots.d` made when
///   its browser starts and removed once that browser has exited (idle
///   close, session end, shutdown; a leftover of a crash is removed when
///   the node starts). Nothing of one browser run reaches the next.
/// - When the pot keeps its logins, its sessions share one profile per pot
///   instead, which stays until the pot goes or turns the setting off.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub(crate) enum ProfileKey {
    Workspace(String),
    /// A pot session's temporary profile, by session id.
    Temporary(String),
    /// A pot's kept profile, by pot id.
    Kept(String),
}

impl ProfileKey {
    pub(crate) fn of(target: &BrowserTarget) -> Self {
        match &target.pot {
            Some(PotBrowser {
                pot_id: Some(pot),
                keep_logins: true,
            }) => Self::Kept(pot.clone()),
            Some(_) => Self::Temporary(target.session_id.clone()),
            // A session in the pots workspace is a pot's, whatever the
            // node knows of it.
            None if target.workspace_id == POTS_WORKSPACE_ID => {
                Self::Temporary(target.session_id.clone())
            }
            None => Self::Workspace(target.workspace_id.clone()),
        }
    }

    pub(crate) fn temporary(&self) -> bool {
        matches!(self, Self::Temporary(_))
    }

    /// `<profiles>/<profile_name(workspace)>`,
    /// `<profiles>/pots.kept.d/<pot id with [^a-zA-Z0-9_-] as _>`, or a
    /// fresh `<profiles>/pots.d/<session id as above>.<uuid>` on every call
    /// (so call it once per profile).
    pub(crate) fn dir(&self, profiles: &Path) -> std::path::PathBuf {
        match self {
            Self::Workspace(id) => profiles.join(profile_name(id)),
            Self::Kept(pot) => profiles.join(POT_KEPT_PROFILES_DIR).join(sanitize(pot)),
            Self::Temporary(session) => profiles.join(POT_PROFILES_DIR).join(format!(
                "{}.{}",
                sanitize(session),
                crate::util::uuid()
            )),
        }
    }
}

fn sanitize(id: &str) -> String {
    id.chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect()
}

/// A request task that panicked (an engine bug): what TS answered for an
/// unexpected exception, 500 `browser_error` with its message.
fn panicked(error: tokio::task::JoinError) -> ApiError {
    let message = match error.try_into_panic() {
        Ok(payload) => payload
            .downcast_ref::<&str>()
            .map(|text| (*text).to_owned())
            .or_else(|| payload.downcast_ref::<String>().cloned())
            .unwrap_or_else(|| "The browser failed".to_owned()),
        Err(_) => "The browser failed".to_owned(),
    };
    ApiError::new(500, "browser_error", message)
}

/// The host guard, created on first use: a node whose agents never browse
/// builds none.
pub(crate) struct LazyHosts {
    settings: BrowserSettings,
    guard: OnceLock<Arc<HostGuard>>,
}

impl LazyHosts {
    pub(crate) fn get(&self) -> Arc<HostGuard> {
        self.guard
            .get_or_init(|| Arc::new(HostGuard::new(&self.settings)))
            .clone()
    }
}

/// TS's `AbortSignal` for one agent request.
#[derive(Clone)]
pub(crate) struct Signal(Arc<watch::Sender<bool>>);

impl Signal {
    pub(crate) fn new() -> Self {
        Self(Arc::new(watch::channel(false).0))
    }

    pub(crate) fn abort(&self) {
        self.0.send_replace(true);
    }

    pub(crate) fn aborted(&self) -> bool {
        *self.0.borrow()
    }

    /// Resolves once aborted.
    pub(crate) async fn wait(&self) {
        let mut aborted = self.0.subscribe();
        let _ = aborted.wait_for(|aborted| *aborted).await;
    }
}

/// Aborts the request when the caller stops waiting (`browser_cancel`).
struct AbortOnDrop(Signal);

impl Drop for AbortOnDrop {
    fn drop(&mut self) {
        self.0.abort();
    }
}

/// An error raised inside an operation: the agent sees an [`ApiError`] as
/// is and an engine (Playwright) error cleaned (`cleanError`, 400) inside
/// `run`, verbatim (500 `browser_error`) elsewhere, as TS's runner
/// answered non-`ApiError` exceptions.
pub(crate) enum OpError {
    Api(ApiError),
    Engine(super::engine::Error),
}

impl From<ApiError> for OpError {
    fn from(error: ApiError) -> Self {
        Self::Api(error)
    }
}

impl From<super::engine::Error> for OpError {
    fn from(error: super::engine::Error) -> Self {
        Self::Engine(error)
    }
}

impl OpError {
    pub(crate) fn into_api(self) -> ApiError {
        match self {
            Self::Api(error) => error,
            Self::Engine(error) => ApiError::new(500, "browser_error", error.message),
        }
    }
}

pub(crate) type OpResult<T> = Result<T, OpError>;

pub(crate) fn closing_error() -> ApiError {
    ApiError::conflict("The browser session is closing")
}

/// A profile's launch: `None` while Chromium starts.
type Launch = watch::Receiver<Option<Result<ContextRef, String>>>;

/// `WorkspaceBrowser`: one context per profile ([`ProfileKey`]), and the
/// sessions that use or wait for it.
struct Profile {
    seq: u64,
    launch: Launch,
    sessions: HashSet<String>,
    dir: std::path::PathBuf,
    /// Removed once its browser has exited ([`ProfileKey::Temporary`]).
    temporary: bool,
}

/// The maps of the TS class.
#[derive(Default)]
struct State {
    closing: bool,
    profiles: HashMap<ProfileKey, Profile>,
    tabs: HashMap<String, Arc<Tab>>,
    viewers: HashMap<String, Vec<Viewer>>,
    /// Accepted requests per session (`sessionOperations`).
    operations: HashMap<String, usize>,
    operation_waiters: HashMap<String, Vec<oneshot::Sender<()>>>,
    closing_sessions: HashSet<String>,
    /// A failed close stays fenced and queryable; absence is not proof of exit.
    closures: HashMap<String, watch::Receiver<Option<ApiResult<()>>>>,
    unconfirmed_sessions: HashSet<String>,
    /// Page reads in progress ([`read`]), by id.
    reads: HashMap<u64, read::ActiveRead>,
    /// Kept profile directories being removed ([`Inner::remove_kept_profile`]):
    /// no browser starts on them meanwhile.
    removing_profiles: HashSet<std::path::PathBuf>,
}

/// An attached viewer (`attach`).
struct Viewer {
    id: u64,
    sink: FrameSink,
    /// The tab whose log the viewer got in full when it attached, and that
    /// log's length: that tab's earlier `log_entry`s are not sent again.
    log_from: Option<(Weak<Tab>, u64)>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Mode {
    Agent,
    User,
}

impl Mode {
    fn as_str(self) -> &'static str {
        match self {
            Self::Agent => "agent",
            Self::User => "user",
        }
    }
}

/// The latest screencast frame.
#[derive(Clone)]
pub(crate) struct LastFrame {
    pub jpeg: Arc<Vec<u8>>,
    pub width: u32,
    pub height: u32,
}

pub(crate) struct LogEntry {
    index: u64,
    at: i64,
    actor: &'static str,
    action: String,
    url: String,
    jpeg: Option<Arc<Vec<u8>>>,
}

impl LogEntry {
    /// What viewers get (`BrowserLogEntry`, without the image).
    fn view(&self) -> Value {
        json!({ "index": self.index, "at": self.at, "actor": self.actor,
            "action": self.action, "url": self.url, "image": self.jpeg.is_some() })
    }
}

pub(crate) struct ActiveRecording {
    seq: u64,
    recording: Recording,
    /// The 30-minute cap.
    limit: Option<AbortHandle>,
}

/// A mode waiter: woken with nothing (agent mode) or an error (closing).
type Waiter = (u64, oneshot::Sender<Option<ApiError>>);

/// `Tab` of `browser.ts`: a session's pages and everything viewers see.
pub(crate) struct Tab {
    target: BrowserTarget,
    /// [`ProfileKey::of`] the target.
    profile: ProfileKey,
    resource: Option<super::effects::Guard>,
    state: Mutex<TabState>,
    /// Agent operations run one at a time: they share the active page.
    busy: tokio::sync::Mutex<()>,
    /// Serializes screencast start/stop.
    cast: tokio::sync::Mutex<()>,
    /// The states emitted so far (numbered under the tab's lock) and how
    /// many of them went out: they go out in order (see
    /// `Inner::emit_state_with`).
    states_emitted: AtomicU64,
    states_sent: Arc<watch::Sender<u64>>,
    listeners: AtomicUsize,
    listeners_done: tokio::sync::Notify,
}

pub(crate) struct TabState {
    closed: bool,
    pages: Vec<PageRef>,
    active: Option<PageRef>,
    mode: Mode,
    handoff: Option<String>,
    waiting: usize,
    waiters: Vec<Waiter>,
    action: Option<String>,
    screencast: Option<PageRef>,
    last_frame: Option<LastFrame>,
    frame_timer: Option<AbortHandle>,
    last_sent: Option<Instant>,
    recording: Option<ActiveRecording>,
    /// A start in progress before its recording is installed (its seq):
    /// another start sees the slot taken (see `Inner::reserve_recording`).
    recording_starting: Option<u64>,
    /// The last recording that ended without being asked to: when, and the
    /// file that was kept.
    recording_ended: Option<Value>,
    log: VecDeque<LogEntry>,
    log_count: u64,
    last_activity: Instant,
}

impl Tab {
    fn new(target: BrowserTarget) -> Self {
        Self {
            profile: ProfileKey::of(&target),
            target,
            resource: super::effects::resource(),
            state: Mutex::new(TabState {
                closed: false,
                pages: Vec::new(),
                active: None,
                mode: Mode::Agent,
                handoff: None,
                waiting: 0,
                waiters: Vec::new(),
                action: None,
                screencast: None,
                last_frame: None,
                frame_timer: None,
                last_sent: None,
                recording: None,
                recording_starting: None,
                recording_ended: None,
                log: VecDeque::new(),
                log_count: 0,
                last_activity: Instant::now(),
            }),
            busy: tokio::sync::Mutex::new(()),
            cast: tokio::sync::Mutex::new(()),
            states_emitted: AtomicU64::new(0),
            states_sent: Arc::new(watch::channel(0).0),
            listeners: AtomicUsize::new(0),
            listeners_done: tokio::sync::Notify::new(),
        }
    }

    fn lock(&self) -> MutexGuard<'_, TabState> {
        lock(&self.state)
    }

    fn session(&self) -> &str {
        &self.target.session_id
    }

    fn active(&self) -> Option<PageRef> {
        self.lock().active.clone()
    }

    fn closed(&self) -> bool {
        self.lock().closed
    }

    fn touch(&self) {
        self.lock().last_activity = Instant::now();
    }
}

pub(crate) fn same(a: &PageRef, b: &PageRef) -> bool {
    Arc::ptr_eq(a, b)
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// Run `task` in the background when there is a runtime (always, in the
/// node; the handle aborts it).
fn spawn(task: impl Future<Output = ()> + Send + 'static) -> Option<AbortHandle> {
    tokio::runtime::Handle::try_current()
        .ok()
        .map(|runtime| runtime.spawn(task).abort_handle())
}

/// A request's hold on its session (`beginSessionOperation`): released on
/// drop.
struct Lease {
    inner: Arc<Inner>,
    session: String,
}

impl Drop for Lease {
    fn drop(&mut self) {
        let mut state = self.inner.lock();
        let remaining = state.operations.get(&self.session).copied().unwrap_or(1) - 1;
        if remaining > 0 {
            state.operations.insert(self.session.clone(), remaining);
            return;
        }
        state.operations.remove(&self.session);
        for wake in state
            .operation_waiters
            .remove(&self.session)
            .unwrap_or_default()
        {
            let _ = wake.send(());
        }
    }
}

pub(crate) struct Inner {
    /// The Chromium last found, and how to look again.
    found: Mutex<Option<std::path::PathBuf>>,
    search: Search,
    settings: BrowserSettings,
    /// Chromium's and ffmpeg's environment (`withoutSecrets(process.env)`).
    env: BTreeMap<String, String>,
    hosts: Arc<LazyHosts>,
    launcher: Arc<dyn Launcher>,
    /// Page reads running at once, node-wide ([`read::READS_IN_FLIGHT_MAX`]).
    read_slots: Arc<tokio::sync::Semaphore>,
    state: Mutex<State>,
    seq: AtomicU64,
    sweeping: AtomicBool,
    sweeper: Mutex<Option<AbortHandle>>,
    /// What reading the host Chromium's version last came to (P53).
    chromium: Mutex<Option<Probed>>,
    /// Woken after each new read of that version
    /// ([`BrowserService::chromium_reads`]).
    chromium_read: Arc<tokio::sync::Notify>,
    /// Closes idle sessions ([`BrowserService::set_idle_closer`]).
    idle_closer: OnceLock<IdleCloser>,
}

/// How long a Chromium whose version could not be read is left alone before
/// it is read again.
const UNREAD_RETRY: Duration = Duration::from_secs(60);

/// The identity of an executable file: its path, and its size and
/// modification time while it can be read.
type FileId = (
    std::path::PathBuf,
    Option<(u64, Option<std::time::SystemTime>)>,
);

/// A read of the host Chromium's version. A version that was read stays
/// while the executable file is the same, so an updated Chromium is seen
/// without restarting the node.
struct Probed {
    file: FileId,
    at: Instant,
    verdict: Verdict,
}

impl Inner {
    fn lock(&self) -> MutexGuard<'_, State> {
        lock(&self.state)
    }

    fn next_seq(&self) -> u64 {
        self.seq.fetch_add(1, Ordering::Relaxed)
    }

    fn viewport(&self) -> (u32, u32) {
        (self.settings.viewport.width, self.settings.viewport.height)
    }

    fn hosts(&self) -> Arc<HostGuard> {
        self.hosts.get()
    }

    fn session_closing(&self, session: &str) -> bool {
        self.lock().closing_sessions.contains(session)
    }

    /// The Chromium to start: the known one while it is there, else what a
    /// new look finds.
    fn executable(&self) -> Option<std::path::PathBuf> {
        // A statement of its own: the look takes the lock again.
        let known = lock(&self.found).clone().filter(|known| known.is_file());
        known.or_else(|| self.look_for_chromium())
    }

    fn look_for_chromium(&self) -> Option<std::path::PathBuf> {
        let found = (self.search)();
        lock(&self.found).clone_from(&found);
        found
    }

    /// `require()`.
    fn require(&self) -> ApiResult<()> {
        if !self.settings.enabled {
            return Err(ApiError::forbidden(
                "The browser is disabled on this node (PIRC_BROWSER)",
            ));
        }
        if self.executable().is_none() {
            return Err(ApiError::runner_unavailable(NO_CHROMIUM));
        }
        if self.lock().closing {
            return Err(ApiError::runner_unavailable("The node is shutting down"));
        }
        Ok(())
    }

    /// `beginSessionOperation`: a lease for the full lifetime of an accepted
    /// request; a session close fences new ones and waits for these.
    fn begin_operation(self: &Arc<Self>, session: &str) -> ApiResult<Lease> {
        let mut state = self.lock();
        if state.closing {
            return Err(ApiError::runner_unavailable("The node is shutting down"));
        }
        if state.closing_sessions.contains(session) {
            return Err(closing_error());
        }
        *state.operations.entry(session.to_owned()).or_default() += 1;
        Ok(Lease {
            inner: self.clone(),
            session: session.to_owned(),
        })
    }

    /// Internal cleanup is tracked even after admission closes. It may close
    /// late popups or flush a recording; it never authorizes new user work.
    fn begin_cleanup(self: &Arc<Self>, session: &str) -> Lease {
        *self
            .lock()
            .operations
            .entry(session.to_owned())
            .or_default() += 1;
        Lease {
            inner: self.clone(),
            session: session.to_owned(),
        }
    }

    fn retire_popup(self: &Arc<Self>, tab: &Arc<Tab>, popup: PageRef) {
        let cleanup = self.begin_cleanup(tab.session());
        let inner = self.clone();
        let session = tab.session().to_owned();
        spawn(async move {
            let _cleanup = cleanup;
            let result = tokio::time::timeout(CONTEXT_CLOSE_TIMEOUT, popup.close()).await;
            if !matches!(result, Ok(Ok(()))) || !popup.is_closed() {
                inner.lock().unconfirmed_sessions.insert(session);
            }
        });
    }

    async fn wait_for_operations(&self, session: &str) {
        let wait = {
            let mut state = self.lock();
            if state.operations.get(session).copied().unwrap_or(0) == 0 {
                return;
            }
            let (wake, wait) = oneshot::channel();
            state
                .operation_waiters
                .entry(session.to_owned())
                .or_default()
                .push(wake);
            wait
        };
        let _ = wait.await;
    }

    // ---- lifecycle ----------------------------------------------------------

    /// The synchronous part of `context()`: the profile's launch, started
    /// now if there is none (directory [`ProfileKey::dir`], created 0700).
    /// `reserve` adds a session to the profile in the same step (`tab()`'s
    /// reservation before it awaits the launch).
    fn profile_launch(
        self: &Arc<Self>,
        key: &ProfileKey,
        reserve: Option<&str>,
    ) -> OpResult<(u64, Launch)> {
        let mut state = self.lock();
        let profile = match state.profiles.get(key) {
            Some(running) => running.dir.clone(),
            None => key.dir(&self.settings.profiles_dir),
        };
        if state.removing_profiles.contains(&profile) {
            return Err(closing_error().into());
        }
        if !state.profiles.contains_key(key) {
            create_private_dir(&profile)?;
            let seq = self.next_seq();
            let (done, launch) = watch::channel(None);
            state.profiles.insert(
                key.clone(),
                Profile {
                    seq,
                    launch,
                    sessions: HashSet::new(),
                    dir: profile.clone(),
                    temporary: key.temporary(),
                },
            );
            spawn(self.clone().launch(key.clone(), seq, profile, done));
        }
        let entry = state.profiles.get_mut(key).expect("inserted above");
        if let Some(session) = reserve {
            entry.sessions.insert(session.to_owned());
        }
        Ok((entry.seq, entry.launch.clone()))
    }

    async fn launch(
        self: Arc<Self>,
        id: ProfileKey,
        seq: u64,
        profile: std::path::PathBuf,
        done: watch::Sender<Option<Result<ContextRef, String>>>,
    ) {
        let executable = self.executable();
        // A Chromium older than this release's minimum is not started (P53).
        let refusal = match &executable {
            Some(executable) => self.chromium_refusal(executable).await,
            None => Some(NO_CHROMIUM.to_owned()),
        };
        let result = match (refusal, executable) {
            (Some(reason), _) => Err(reason),
            (None, None) => Err(NO_CHROMIUM.to_owned()),
            (None, Some(executable)) => {
                let launching = self.launcher.launch(
                    &executable,
                    &profile,
                    self.viewport(),
                    self.env.clone(),
                    self.hosts.clone(),
                    &[],
                );
                // A panicking engine fails the launch instead of leaving it
                // pending.
                tokio::spawn(launching)
                    .await
                    .unwrap_or_else(|error| Err(panicked(error).message))
            }
        };
        match result {
            Ok(context) => {
                let weak = Arc::downgrade(&self);
                let watched = context.clone();
                let id = id.clone();
                spawn(async move {
                    watched.closed().await;
                    if let Some(inner) = weak.upgrade() {
                        inner.context_closed(&id, seq);
                    }
                });
                done.send_replace(Some(Ok(context)));
            }
            Err(reason) => {
                let failed = {
                    let mut state = self.lock();
                    if state.profiles.get(&id).is_some_and(|w| w.seq == seq) {
                        state.profiles.remove(&id)
                    } else {
                        None
                    }
                };
                done.send_replace(Some(Err(reason)));
                // No browser started on a temporary profile: nothing of it
                // is to stay.
                if let Some(failed) = failed.filter(|profile| profile.temporary) {
                    self.remove_temporary_dir(failed.dir).await;
                }
            }
        }
    }

    /// What reading the version of the Chromium at `executable` came to: the
    /// earlier read of the same file while it holds (a read that failed is
    /// repeated after [`UNREAD_RETRY`]), else a new one.
    async fn chromium_verdict(&self, executable: &Path) -> Verdict {
        let file: FileId = (
            executable.to_owned(),
            std::fs::metadata(executable)
                .ok()
                .map(|meta| (meta.len(), meta.modified().ok())),
        );
        if let Some(known) = &*lock(&self.chromium)
            && known.file == file
            && (!matches!(known.verdict, Verdict::Unknown(_)) || known.at.elapsed() < UNREAD_RETRY)
        {
            return known.verdict.clone();
        }
        let verdict = Verdict::of(
            self.launcher.version(executable, &self.env).await,
            ChromiumVersion::minimum(),
        );
        if let Verdict::Unknown(reason) = &verdict {
            crate::log::warn(&format!("cannot read the version of Chromium: {reason}"));
        }
        *lock(&self.chromium) = Some(Probed {
            file,
            at: Instant::now(),
            verdict: verdict.clone(),
        });
        self.chromium_read.notify_one();
        verdict
    }

    /// Why the browser must not start on the Chromium at `executable`: it is
    /// older than the minimum, or its version cannot be read (P53).
    async fn chromium_refusal(&self, executable: &Path) -> Option<String> {
        self.chromium_verdict(executable)
            .await
            .refusal(ChromiumVersion::minimum())
    }

    /// The context closed (Chromium exited, or we closed it): forget it if
    /// it is still the profile's, and drop the profile's tabs.
    fn context_closed(self: &Arc<Self>, id: &ProfileKey, seq: u64) {
        let (gone, tabs): (Profile, Vec<Arc<Tab>>) = {
            let mut state = self.lock();
            if !state.profiles.get(id).is_some_and(|w| w.seq == seq) {
                return;
            }
            let gone = state.profiles.remove(id).expect("checked above");
            let tabs = state
                .tabs
                .values()
                .filter(|tab| tab.profile == *id)
                .cloned()
                .collect();
            (gone, tabs)
        };
        for tab in tabs {
            self.drop_tab(&tab);
        }
        // A browser that ended on its own (a crash) leaves its temporary
        // profile like one that was closed.
        if gone.temporary {
            let inner = self.clone();
            spawn(async move {
                let _ = inner.end_profile(gone).await;
            });
        }
    }

    /// `context(workspaceId)`: the profile's context, launched if needed.
    async fn context(self: &Arc<Self>, id: &ProfileKey) -> OpResult<ContextRef> {
        let (_, launch) = self.profile_launch(id, None)?;
        Ok(wait_launch(launch).await.map_err(could_not_start)?)
    }

    /// `tab(target, create)`: the session's tab; with `create`, launched and
    /// given a page if needed.
    async fn tab(
        self: &Arc<Self>,
        target: &BrowserTarget,
        create: bool,
    ) -> OpResult<Option<Arc<Tab>>> {
        let existing = self.lock().tabs.get(&target.session_id).cloned();
        if let Some(existing) = existing
            && !existing.closed()
        {
            if create && existing.active().is_none() {
                self.new_page(&existing).await?;
            }
            return Ok(Some(existing));
        }
        if !create {
            return Ok(None);
        }
        self.require()?;
        // Reserve the session before awaiting the shared launch: closing
        // another session of the profile must not dispose a context this
        // request still waits for.
        let key = ProfileKey::of(target);
        let (seq, launch) = self.profile_launch(&key, Some(&target.session_id))?;
        let mut created = None;
        match self.create_tab(target, launch, &mut created).await {
            Ok(tab) => Ok(Some(tab)),
            Err(error) => {
                // A failed initial page must not leave an empty tab.
                if let Some(tab) = created
                    && self.is_current(&tab)
                    && tab.lock().pages.is_empty()
                {
                    self.drop_tab(&tab);
                }
                let unused = {
                    let mut state = self.lock();
                    let mut unused = None;
                    if !state.tabs.contains_key(&target.session_id)
                        && let Some(profile) = state.profiles.get_mut(&key)
                        && profile.seq == seq
                    {
                        profile.sessions.remove(&target.session_id);
                        if profile.sessions.is_empty() {
                            unused = state.profiles.remove(&key);
                        }
                    }
                    unused
                };
                if let Some(profile) = unused
                    && self.end_profile(profile).await.is_err()
                {
                    self.lock()
                        .unconfirmed_sessions
                        .insert(target.session_id.clone());
                }
                Err(error)
            }
        }
    }

    async fn create_tab(
        self: &Arc<Self>,
        target: &BrowserTarget,
        launch: Launch,
        created: &mut Option<Arc<Tab>>,
    ) -> OpResult<Arc<Tab>> {
        let context = wait_launch(launch).await.map_err(could_not_start)?;
        super::effects::check()?;
        let (tab, owned) = {
            let mut state = self.lock();
            // closeSession fences work accepted earlier as well as later
            // requests: a pending launch installs no tab after it started.
            if state.closing || state.closing_sessions.contains(&target.session_id) {
                return Err(closing_error().into());
            }
            if let Some(again) = state.tabs.get(&target.session_id)
                && !again.closed()
            {
                return Ok(again.clone());
            }
            let tab = Arc::new(Tab::new(target.clone()));
            state.tabs.insert(target.session_id.clone(), tab.clone());
            let owned: Vec<PageRef> = state
                .tabs
                .values()
                .flat_map(|tab| tab.lock().pages.clone())
                .collect();
            (tab, owned)
        };
        *created = Some(tab.clone());
        self.start_sweeper();
        self.watch_resource(&tab);
        // A fresh persistent context opens with one blank page nobody owns.
        let spare = context
            .pages()
            .into_iter()
            .find(|page| !owned.iter().any(|o| same(o, page)) && page.url() == "about:blank");
        match spare {
            Some(page) => self.adopt(&tab, page)?,
            None => {
                self.new_page(&tab).await?;
            }
        }
        Ok(tab)
    }

    fn is_current(&self, tab: &Arc<Tab>) -> bool {
        self.lock()
            .tabs
            .get(tab.session())
            .is_some_and(|current| Arc::ptr_eq(current, tab))
    }

    /// `newPage(tab)`.
    async fn new_page(self: &Arc<Self>, tab: &Arc<Tab>) -> OpResult<PageRef> {
        super::effects::check()?;
        if tab.closed() || self.session_closing(tab.session()) {
            return Err(closing_error().into());
        }
        if tab.lock().pages.len() >= TABS_PER_SESSION {
            return Err(
                ApiError::conflict(format!("At most {TABS_PER_SESSION} tabs per session")).into(),
            );
        }
        let context = self.context(&tab.profile).await?;
        let page = context.new_page().await?;
        self.adopt(tab, page.clone())?;
        Ok(page)
    }

    /// Retire only this session's resources when its original environment is
    /// no longer authorized. Effect checks also run at each CDP write; this
    /// observer catches quiet resources with no incoming frames or commands.
    fn watch_resource(self: &Arc<Self>, tab: &Arc<Tab>) {
        let Some(guard) = tab.resource.clone() else {
            return;
        };
        let inner = Arc::downgrade(self);
        let tab = Arc::downgrade(tab);
        spawn(async move {
            loop {
                tokio::time::sleep(Duration::from_millis(250)).await;
                let (Some(inner), Some(tab)) = (inner.upgrade(), tab.upgrade()) else {
                    return;
                };
                if tab.closed() {
                    return;
                }
                if guard.run(|| ()).is_err() {
                    // Cleanup must remain possible after the resource grant is
                    // gone. No foreground/resource scope is inherited here.
                    let _ = inner.close_session(tab.session()).await;
                    return;
                }
            }
        });
    }

    /// `adopt(tab, page)`: admission and registration share the resource gate.
    fn adopt(self: &Arc<Self>, tab: &Arc<Tab>, page: PageRef) -> ApiResult<()> {
        let adopt = || {
            let state = self.lock();
            let mut st = tab.lock();
            if state.closing || state.closing_sessions.contains(tab.session()) || st.closed {
                return Err(closing_error());
            }
            if let Some(guard) = &tab.resource {
                page.bind_resource(guard.clone())?;
            }
            st.pages.push(page.clone());
            st.active = Some(page.clone());
            tab.listeners.fetch_add(1, Ordering::AcqRel);
            Ok(())
        };
        let events = page.subscribe();
        let result = match &tab.resource {
            Some(guard) => guard.run(adopt).and_then(|r| r),
            None => adopt(),
        };
        if let Err(error) = result {
            self.retire_popup(tab, page);
            return Err(error);
        }
        let overlay = page.clone();
        spawn(super::effects::background(
            tab.resource.clone(),
            async move {
                if super::effects::check().is_ok() {
                    let _ = overlay.show_actions().await;
                }
            },
        ));
        // Event cleanup remains unscoped; new page adoption is guarded above.
        spawn(listen(Arc::downgrade(self), tab.clone(), page, events));
        self.sync_screencast(tab);
        self.emit_state(tab);
        Ok(())
    }

    fn on_popup(self: &Arc<Self>, tab: &Arc<Tab>, popup: PageRef) {
        let closing = self.session_closing(tab.session());
        {
            let st = tab.lock();
            if st.pages.iter().any(|p| same(p, &popup)) {
                return;
            }
            if closing || st.closed || st.pages.len() >= TABS_PER_SESSION {
                drop(st);
                self.retire_popup(tab, popup);
                return;
            }
        }
        let url = popup.url();
        if self.adopt(tab, popup).is_ok() {
            self.log(tab, "agent", &format!("Popup opened: {url}"), None);
        }
    }

    fn on_page_closed(self: &Arc<Self>, tab: &Arc<Tab>, page: &PageRef) {
        {
            let mut st = tab.lock();
            st.pages.retain(|p| !same(p, page));
            if st.active.as_ref().is_some_and(|active| same(active, page)) {
                st.active = st.pages.last().cloned();
            }
        }
        self.sync_screencast(tab);
        self.emit_state(tab);
    }

    /// `dropTab(tab)`: forget the tab (its pages are closed by the caller,
    /// or already gone); viewers stay registered.
    fn drop_tab(self: &Arc<Self>, tab: &Arc<Tab>) {
        let (stop, empty_seq) = {
            let mut st = tab.lock();
            if st.closed {
                return;
            }
            st.closed = true;
            st.pages.clear();
            st.active = None;
            if let Some(timer) = st.frame_timer.take() {
                timer.abort();
            }
            st.mode = Mode::Agent;
            self.wake_waiters(tab, &mut st, None);
            // Numbered after the woken waiters' states: it goes out last.
            let empty_seq = tab.states_emitted.fetch_add(1, Ordering::Relaxed);
            (st.recording.take(), empty_seq)
        };
        if let Some(recording) = stop {
            // finish_recording starts an independent cleanup observer now.
            drop(self.finish_recording(tab, recording));
        }
        {
            let mut state = self.lock();
            if state
                .tabs
                .get(tab.session())
                .is_some_and(|current| Arc::ptr_eq(current, tab))
            {
                state.tabs.remove(tab.session());
            }
            if let Some(profile) = state.profiles.get_mut(&tab.profile) {
                profile.sessions.remove(tab.session());
            }
        }
        self.emit_dropped(tab, empty_seq);
    }

    /// `closeSession(sessionId)`: fence new requests, fail the waits for the
    /// user, drain accepted requests (pending launches included), then
    /// close the tab and, when no session uses it any more, the context.
    /// Concurrent calls share one closing.
    fn close_session(
        self: &Arc<Self>,
        session: &str,
    ) -> impl Future<Output = ApiResult<()>> + Send + 'static {
        let mut done = {
            let mut state = self.lock();
            match state.closures.get(session) {
                Some(done) => done.clone(),
                None => {
                    state.closing_sessions.insert(session.to_owned());
                    // A page read ends now (its browser closes) instead
                    // of the close waiting for its page to load.
                    for read in state.reads.values().filter(|read| read.session == session) {
                        read.signal.abort();
                    }
                    // Waking the waits as successful would let a queued
                    // action start after close was requested.
                    if let Some(tab) = state.tabs.get(session) {
                        let mut st = tab.lock();
                        self.wake_waiters(tab, &mut st, Some(closing_error()));
                    }
                    let (finished, done) = watch::channel(None);
                    state.closures.insert(session.to_owned(), done.clone());
                    let inner = self.clone();
                    let session = session.to_owned();
                    spawn(async move {
                        let result = inner.closing(&session).await;
                        if result.is_ok() {
                            let mut state = inner.lock();
                            state.closures.remove(&session);
                            state.closing_sessions.remove(&session);
                        }
                        finished.send_replace(Some(result));
                    });
                    done
                }
            }
        };
        async move {
            tokio::time::timeout(Duration::from_secs(30), async {
                done.wait_for(Option::is_some)
                    .await
                    .map_err(|_| super::journal::unresolved())?
                    .clone()
                    .unwrap_or_else(|| Err(super::journal::unresolved()))
            })
            .await
            .map_err(|_| super::journal::unresolved())?
        }
    }

    async fn closing(self: &Arc<Self>, session: &str) -> ApiResult<()> {
        self.wait_for_operations(session).await;
        let (tab, profile_ids) = {
            let state = self.lock();
            let tab = state.tabs.get(session).cloned();
            let mut ids: Vec<ProfileKey> = tab.iter().map(|tab| tab.profile.clone()).collect();
            for (id, profile) in &state.profiles {
                if profile.sessions.contains(session) && !ids.contains(id) {
                    ids.push(id.clone());
                }
            }
            (tab, ids)
        };
        let mut confirmed = !self.lock().unconfirmed_sessions.contains(session);
        let pages = tab
            .as_ref()
            .map(|tab| tab.lock().pages.clone())
            .unwrap_or_default();
        if let Some(tab) = &tab {
            if let Some(stopping) = self.stop_recording(tab) {
                // Encoding failure is distinct from an unconfirmed process exit.
                // The owned recorder observer records the latter in the manager.
                let _ = stopping.await;
            }
            self.drop_tab(tab);
        }
        let results = futures_util::future::join_all(pages.iter().map(|page| async move {
            let result = tokio::time::timeout(CONTEXT_CLOSE_TIMEOUT, page.close()).await;
            matches!(result, Ok(Ok(()))) && page.is_closed()
        }))
        .await;
        confirmed &= results.into_iter().all(|closed| closed);
        if let Some(tab) = &tab {
            // A Page close event follows its earlier popup events. Drain the
            // listeners before checking cleanup so those popups cannot be lost.
            confirmed &= tokio::time::timeout(CONTEXT_CLOSE_TIMEOUT, async {
                while tab.listeners.load(Ordering::Acquire) > 0 {
                    tab.listeners_done.notified().await;
                }
            })
            .await
            .is_ok();
        }
        confirmed &= tokio::time::timeout(CONTEXT_CLOSE_TIMEOUT, self.wait_for_operations(session))
            .await
            .is_ok();
        confirmed &= !self.lock().unconfirmed_sessions.contains(session);
        // The session may only have reserved a profile while its launch
        // was pending: remove that too, then close an unused context.
        for id in profile_ids {
            let unused = {
                let mut state = self.lock();
                let Some(profile) = state.profiles.get_mut(&id) else {
                    continue;
                };
                profile.sessions.remove(session);
                if !profile.sessions.is_empty() {
                    continue;
                }
                state.profiles.remove(&id)
            };
            if let Some(profile) = unused {
                confirmed &= self.end_profile(profile).await.is_ok();
            }
        }
        if confirmed {
            Ok(())
        } else {
            Err(super::journal::unresolved())
        }
    }

    fn start_sweeper(self: &Arc<Self>) {
        if self.sweeping.swap(true, Ordering::AcqRel) {
            return;
        }
        let weak = Arc::downgrade(self);
        // Often enough for an idle time shorter than the usual interval.
        let every = Duration::from_millis(self.settings.idle_ms)
            .clamp(Duration::from_secs(1), SWEEP_INTERVAL);
        let handle = spawn(async move {
            let mut ticks = tokio::time::interval_at(Instant::now() + every, every);
            loop {
                ticks.tick().await;
                let Some(inner) = weak.upgrade() else { return };
                inner.reap_idle();
            }
        });
        *lock(&self.sweeper) = handle;
    }

    /// `reapIdle()`: close sessions idle for `idle_ms`, unless recording,
    /// in user mode or watched.
    fn reap_idle(self: &Arc<Self>) {
        let Some(cutoff) = Instant::now().checked_sub(Duration::from_millis(self.settings.idle_ms))
        else {
            return;
        };
        let idle: Vec<String> = {
            let state = self.lock();
            state
                .tabs
                .values()
                .filter(|tab| {
                    let st = tab.lock();
                    st.last_activity < cutoff
                        && st.recording.is_none()
                        && st.mode == Mode::Agent
                        && !state
                            .viewers
                            .get(tab.session())
                            .is_some_and(|v| !v.is_empty())
                })
                .map(|tab| tab.session().to_owned())
                .collect()
        };
        for session in idle {
            if let Some(close) = self.idle_closer.get() {
                close(session);
                continue;
            }
            let closing = self.close_session(&session);
            spawn(async move {
                let _ = closing.await;
            });
        }
    }

    async fn shutdown(self: &Arc<Self>) {
        let sessions: Vec<String> = {
            let mut state = self.lock();
            state.closing = true;
            for read in state.reads.values() {
                read.signal.abort();
            }
            let mut sessions: Vec<String> = state.tabs.keys().cloned().collect();
            sessions.extend(state.operations.keys().cloned());
            for profile in state.profiles.values() {
                sessions.extend(profile.sessions.iter().cloned());
            }
            sessions.sort();
            sessions.dedup();
            sessions
        };
        if let Some(sweeper) = lock(&self.sweeper).take() {
            sweeper.abort();
        }
        futures_util::future::join_all(sessions.iter().map(|session| self.close_session(session)))
            .await;
        let profiles: Vec<Profile> = self
            .lock()
            .profiles
            .drain()
            .map(|(_, profile)| profile)
            .collect();
        futures_util::future::join_all(
            profiles
                .into_iter()
                .map(|profile| self.end_profile(profile)),
        )
        .await;
    }
}

/// A page's events for the tab that adopted it (`page.on(...)` in
/// `adopt`). The listener outlives the tab, as TS's did.
async fn listen(
    inner: Weak<Inner>,
    tab: Arc<Tab>,
    page: PageRef,
    mut events: futures_util::stream::BoxStream<'static, seam::PageEvent>,
) {
    use futures_util::{FutureExt as _, StreamExt as _};
    struct Listening(Arc<Tab>);
    impl Drop for Listening {
        fn drop(&mut self) {
            if self.0.listeners.fetch_sub(1, Ordering::AcqRel) == 1 {
                self.0.listeners_done.notify_one();
            }
        }
    }
    let _listening = Listening(tab.clone());
    // If already closed, first consume any queued popup events that precede
    // Closed. Only an empty closed stream may synthesize the final event.
    loop {
        let event = if page.is_closed() {
            events
                .next()
                .now_or_never()
                .flatten()
                .unwrap_or(seam::PageEvent::Closed)
        } else {
            // A page whose events end is gone.
            events.next().await.unwrap_or(seam::PageEvent::Closed)
        };
        let Some(inner) = inner.upgrade() else { return };
        match event {
            seam::PageEvent::Popup(popup) => inner.on_popup(&tab, popup),
            seam::PageEvent::MainFrameNavigated | seam::PageEvent::Load => inner.emit_state(&tab),
            seam::PageEvent::Closed => {
                inner.on_page_closed(&tab, &page);
                return;
            }
        }
    }
}

/// The context of a launch, once it has started (or why it did not).
async fn wait_launch(mut launch: Launch) -> Result<ContextRef, String> {
    match launch.wait_for(Option::is_some).await {
        Ok(result) => result.clone().unwrap_or_else(|| Err("not started".into())),
        Err(_) => Err("The browser launch was abandoned".into()),
    }
}

/// 503 "Could not start the browser: <first line of the reason>".
fn could_not_start(reason: String) -> ApiError {
    ApiError::runner_unavailable(format!(
        "{COULD_NOT_START}{}",
        reason.split('\n').next().unwrap_or_default()
    ))
}

/// What the message of a browser that could not be started begins with
/// (the node's own text, before any page is loaded).
pub const COULD_NOT_START: &str = "Could not start the browser: ";

/// A close request is not a close event. Retain uncertainty on timeout.
async fn close_context(launch: Launch) -> ApiResult<()> {
    tokio::time::timeout(CONTEXT_CLOSE_TIMEOUT, async {
        if let Ok(context) = wait_launch(launch).await {
            context.close().await;
            context.closed().await;
        }
        Ok(())
    })
    .await
    .map_err(|_| super::journal::unresolved())?
}

/// `mkdirSync(dir, {recursive: true, mode: 0o700})`. A failure answers 500
/// `browser_error` with the I/O error (Rust's text, where TS's runner
/// forwarded Node's).
fn create_private_dir(dir: &Path) -> Result<(), ApiError> {
    use std::os::unix::fs::DirBuilderExt as _;
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(dir)
        .map_err(|error| ApiError::new(500, "browser_error", error.to_string()))
}
