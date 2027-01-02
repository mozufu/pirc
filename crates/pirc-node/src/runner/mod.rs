//! One agent process per session (`node/runner.ts`: `PiRunner`,
//! `RunnerManager`, `runOnHost`). Owner: **runner**.
//!
//! The public API below (the manager, [`Runner`], [`CommandPayload`],
//! [`Delivery`]) is what core's routes and the panels call; the layout fixes
//! it, the bodies are the runner worker's. Everything else (process spawn,
//! stdout handling, side channels, run bookkeeping, host exec) is private to
//! this module and may be split into files under `runner/` freely.
//!
//! What to reproduce (see the scout notes and `runner.ts`):
//!
//! - Start (`ensure`): `require_session_available`; reuse a live runner; one
//!   start in flight per session; runner state `starting`;
//!   `node.sandbox.prepare(...)` (503 `runner_unavailable` when the sandbox
//!   is unavailable); spawn `prepared.command()` with the agent flags
//!   (`--mode rpc --session-dir <private path>`, `--continue` with a
//!   `pi_session_id`), `cwd = chat::session_root`, its own process group,
//!   the environment `without_secrets(node.env)` plus the node's variables
//!   (`PI_CODING_AGENT_SESSION_DIR`, `PIRC_WRITE_BROKER=1`, `PIRC_GATEWAY=1`,
//!   `PIRC_MODE` or `PIRC_PROJECT_TRUST`,
//!   `PIRC_WORKSPACE_MEMORY_DIR`, `PIRC_BROWSER=1|0` from
//!   `node.browser.enabled()`, `PIRC_SANDBOX=srt`, `PIRC_SANDBOX_POLICY`)
//!   and `prepared.env`; epoch from `increment_epoch`, older epochs'
//!   interactions stale; the `configure` line first, `runner_ready`, sandbox
//!   warnings as notifications, `set_session_name` for user names,
//!   `get_state` for the agent's session id.
//! - stdout through [`framing::JsonlParser`]; a framing error publishes
//!   `runner_error` and kills the process group; stderr chunks as
//!   `runner_stderr` (first 8192 UTF-16 units).
//! - The agent's lines in `handleValue` order: responses to pending
//!   requests, `extension_ui_request` (interactions; node dialogs never come
//!   from the agent), `write_lease_request` ([`crate::write_broker`]),
//!   `gateway_request` (`recap.collect` locally via [`crate::recap`], else
//!   [`crate::agent_gateway`]; 8 in flight), `browser_request` and
//!   `browser_cancel` ([`crate::browser`]; 4 in flight), `sandbox_request`
//!   (`network` approvals widening `prepared.approve_domains`, `exec` on the
//!   host after the human's yes; 4 in flight) and `sandbox_cancel`,
//!   `session_name_changed`, then everything else through the
//!   [`reducer`], run bookkeeping and a `pi_event`.
//! - Exit: kill the group, fail pending requests, cancel side requests,
//!   `prepared.cleanup()`, dispatched commands `outcome_unknown`, the open
//!   run `interrupted`, runner state `failed`, `runner_exit`; no restart.
//! - Every run or lease change is followed by `node.activity.notify_one()`.
//!
//! Golden cases: `rpc-framing.test.ts` (framing), `events-reducer.test.ts`
//! (reducer), and the runner parts of `app.integration.test.ts`,
//! `gateway-agent.integration.test.ts`, `sandbox.integration.test.ts`
//! (through the conformance scenarios).
//!
//! Where the port differs, on purpose:
//!
//! - Lines go to the agent's stdin through one writer task, in order; a
//!   failed write closes stdin for good (TS's `stdin.writable`).
//!   `answer` publishes `interaction_answered` before the answer's line is
//!   queued (or a node dialog resolved), so the event always precedes
//!   whatever the agent does next.
//! - TS ran on one thread; steps it took at once stay atomic here: an agent
//!   line is reduced and published as one step for snapshots
//!   ([`Runner::state_at`]), a new runner waits for the old one's exit to
//!   finish, and `stop` returns after it.
//! - Shutdown (the node's `closing`) refuses new starts (503
//!   `runner_unavailable`) and waits for the starts in flight before
//!   stopping every runner (TS let a start in flight outlive it).
//! - On exit the group is killed first, then the agent's last stdout lines
//!   are handled (up to a second), then the exit: `runner_exit` always comes
//!   after the agent's last events (TS's `exit` could overtake `data`).
//! - After a fatal framing error the agent's further output is not read (TS
//!   kept parsing until the exit, publishing more errors or events).
//! - A spawn failure fails the start (503 `runner_unavailable`, the sandbox
//!   cleaned up, the runner state `failed`); TS published `runner_ready`
//!   and then `runner_error` from the child's `error` event. Store failures
//!   after the agent runs are logged rather than failing the start.
//! - Starts run in their own task: a start goes on when its asker (a
//!   relayed request) goes away.

mod command_gate;
mod deliveries;
#[cfg(test)]
mod drain_tests;
mod files;
pub mod framing;
pub(crate) mod host;
mod process;
pub mod reducer;
mod side;
mod stderr;
mod trace;

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use command_gate::CommandGate;
use serde::Deserialize;
use serde_json::{Map, Value, json};
use tokio::sync::watch;

use crate::error::{ApiError, ApiResult};
use crate::external::External;
use crate::services::{Node, WeakNode};
use crate::store::{CommandStatus, RunStatus, RunnerState, Store, UploadKind};
pub use process::Runner;
pub use reducer::ReducedState;

/// How long an agent may do nothing before the node ends it. The next message
/// starts it again.
const IDLE_LIMIT: Duration = Duration::from_secs(30 * 60);
/// How often idle agents are looked for.
const IDLE_SWEEP: Duration = Duration::from_secs(60);
/// How long a Stop waits for the agent to clear its queue and abort before
/// the runner is killed.
const STOP_UNRESPONSIVE: Duration = Duration::from_secs(10);
/// How long a Stop waits for the killed runner's exit and bookkeeping.
const STOP_EXIT_GRACE: Duration = Duration::from_secs(5);

/// Frozen settings for the single first-message command; callers cannot retarget
/// an existing admission identity by changing its current control lease.
#[derive(Clone, Debug)]
pub(crate) struct InitialSettings {
    pub provider: String,
    pub model_id: String,
    pub thinking: pirc_protocol::ThinkingLevel,
}

/// What a client asks a session's agent to do (`CommandPayload` in
/// `types.ts`, `commandPayload` in `node/app.ts`). Core's commands route
/// parses and validates it (lengths, counts) and stores its JSON as the
/// command's payload; the runner turns it into RPC commands.
#[derive(Clone, Debug, PartialEq, Deserialize, serde::Serialize)]
#[serde(
    tag = "type",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum CommandPayload {
    Prompt {
        message: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        upload_ids: Option<Vec<String>>,
    },
    Steer {
        message: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        upload_ids: Option<Vec<String>>,
    },
    FollowUp {
        message: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        upload_ids: Option<Vec<String>>,
    },
    EditMessage {
        entry_id: String,
        message: String,
    },
    SwitchBranch {
        entry_id: String,
    },
    Stop,
    StopTransition {
        operation_id: String,
        plan_hash: String,
    },
    ClearQueue,
    SendNow {
        /// `steering` or `followUp`.
        queue: String,
        index: u64,
        message: String,
    },
    /// Take one message back without sending it: a waiting one, or one that
    /// was not sent.
    RemoveQueued {
        /// `steering`, `followUp` or `notSent`.
        queue: String,
        index: u64,
        message: String,
    },
    SetModel {
        provider: String,
        model_id: String,
    },
    SetThinking {
        /// `off`, `minimal`, `low`, `medium`, `high`, `xhigh` or `max`.
        level: String,
    },
    /// This session's approval mode (security audit L14).
    SetApprovalMode {
        /// `read-only`, `auto` or `full-access`.
        mode: String,
    },
}

/// What the gateway pushes into a session (`deliverBody`): a
/// task, news of one, or a scheduled run. Validated by core.
#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Delivery {
    pub custom_type: String,
    pub content: String,
    #[serde(default)]
    pub details: Option<Map<String, Value>>,
    #[serde(default)]
    pub role: Option<String>,
    #[serde(default)]
    pub model: Option<DeliveryModel>,
    #[serde(default)]
    pub thinking: Option<String>,
    /// Files of the message, sent here before (incoming.rs).
    #[serde(default)]
    pub upload_ids: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DeliveryModel {
    pub provider: String,
    pub id: String,
}

/// A failure while dispatching: TS rethrew [`ApiError`]s to the route;
/// anything else was logged, and the route answered from the command row.
enum Failure {
    Api(ApiError),
    Other(String),
}

impl From<ApiError> for Failure {
    fn from(error: ApiError) -> Self {
        Self::Api(error)
    }
}

impl Failure {
    fn message(&self) -> String {
        match self {
            Self::Api(error) => error.message.clone(),
            Self::Other(message) => message.clone(),
        }
    }
}

use pirc_config::text::truthy;

/// `response.error ?? fallback`, as stored text.
fn error_text(response: &Map<String, Value>, fallback: &str) -> String {
    match response.get("error") {
        None | Some(Value::Null) => fallback.to_owned(),
        error => reducer::js_string(error),
    }
}

/// An admission failure may follow a partial journal commit. Never mark that
/// response retryable merely because the agent is still alive.
fn response_status(response: &Map<String, Value>) -> CommandStatus {
    if response.get("errorCode").and_then(Value::as_str) == Some("admission_outcome_unknown") {
        CommandStatus::OutcomeUnknown
    } else if truthy(response.get("success")) {
        CommandStatus::Accepted
    } else {
        CommandStatus::Rejected
    }
}

/// `path.basename`.
fn basename(text: &str) -> &str {
    text.split('/')
        .rfind(|part| !part.is_empty())
        .unwrap_or_default()
}

/// How long a round's report is sent again after a reconnect.
const REPORTS_KEPT: Duration = Duration::from_secs(60 * 60);

type Starting = watch::Receiver<Option<ApiResult<Arc<Runner>>>>;

#[derive(Default)]
struct Managed {
    runners: HashMap<String, Arc<Runner>>,
    /// Runners being prepared (the sandbox probe is async); one start per
    /// session.
    starting: HashMap<String, Starting>,
    /// Sessions with a round of verification checks under way: one at a
    /// time for each (P79).
    checking: HashMap<String, Checking>,
    /// Each session's last round report: sent again when the link comes back,
    /// for the Gateway may have missed it.
    reports: HashMap<String, (std::time::Instant, Value)>,
    /// Exact `(session id, run id)` pairs of queued slash-command prompts,
    /// not agent work: activity omits them and they settle without checks.
    command_runs: HashSet<(String, String)>,
}

/// What happened around a round of checks while it ran.
#[derive(Default)]
struct Checking {
    /// Why the round was stopped, once it was.
    stopped: Option<pirc_protocol::run_checks::Cancelled>,
    /// Another conversation was let write in the workspace.
    workspace_changed: bool,
}

/// A session's round of checks, held while it runs; dropping it lets the
/// next one start.
pub(crate) struct ChecksGuard {
    node: WeakNode,
    session_id: String,
}

impl Drop for ChecksGuard {
    fn drop(&mut self) {
        if let Some(node) = self.node.upgrade() {
            node.runners.lock().checking.remove(&self.session_id);
        }
    }
}

/// The node's agents, by session. Runners start without a limit; sessions
/// that only read never contend, and writers are serialized per path by the
/// [`crate::write_broker::WriteBroker`].
pub struct RunnerManager {
    node: WeakNode,
    state: Mutex<Managed>,
    /// Serialize all writers, including delivery, across a branch mutation
    /// and runner restart. Never hold the synchronous manager lock at await.
    commands: Mutex<HashMap<String, std::sync::Weak<CommandGate>>>,
    deliveries: deliveries::Deliveries,
}

impl RunnerManager {
    pub fn new(node: WeakNode) -> Self {
        Self {
            node,
            state: Mutex::default(),
            commands: Mutex::default(),
            deliveries: Default::default(),
        }
    }

    fn lock(&self) -> MutexGuard<'_, Managed> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// Keep one exact queued slash-command run out of the activity inventory
    /// until it settles or a real agent run takes over that run.
    pub(crate) fn hide_command_run(&self, session_id: &str, run_id: &str) {
        self.lock()
            .command_runs
            .insert((session_id.to_owned(), run_id.to_owned()));
    }

    pub(crate) fn unhide_command_run(&self, session_id: &str, run_id: &str) {
        self.lock()
            .command_runs
            .remove(&(session_id.to_owned(), run_id.to_owned()));
    }

    pub(crate) fn command_run_hidden(&self, session_id: &str, run_id: &str) -> bool {
        self.lock()
            .command_runs
            .contains(&(session_id.to_owned(), run_id.to_owned()))
    }

    fn command_lock(&self, session_id: &str) -> Arc<CommandGate> {
        let mut commands = self
            .commands
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(lock) = commands.get(session_id).and_then(std::sync::Weak::upgrade) {
            return lock;
        }
        commands.retain(|_, lock| lock.strong_count() > 0);
        let lock = Arc::new(CommandGate::default());
        commands.insert(session_id.to_owned(), Arc::downgrade(&lock));
        lock
    }

    fn node(&self) -> ApiResult<Node> {
        self.node
            .upgrade()
            .ok_or_else(|| ApiError::runner_unavailable("Runner is not available"))
    }

    /// Narrow a running session's network to a pot work's (it became a
    /// pot's work); when its sandbox cannot take that, its agent is stopped.
    /// A session with no runner has nothing to narrow: its next start reads
    /// the record, and a start in flight checks it once registered.
    pub fn confine_network(&self, session_id: &str) -> ApiResult<()> {
        match self.get(session_id) {
            Some(runner) => runner
                .confine_network_or_stop()
                .map_err(ApiError::runner_unavailable),
            None => Ok(()),
        }
    }

    /// The command domains changed: take the removed ones from the running
    /// agents. A start in flight checks once registered.
    pub fn keep_command_domains(&self) {
        let runners: Vec<Arc<Runner>> = self.lock().runners.values().cloned().collect();
        for runner in runners {
            runner.keep_command_domains();
        }
    }

    /// An update's drain limit: the session's run stops once its running
    /// tool call ends. False when the session has no live runner.
    pub async fn stop_at_tool_boundary(&self, session_id: &str) -> ApiResult<bool> {
        let Some(runner) = self.get(session_id).filter(|runner| runner.alive()) else {
            return Ok(false);
        };
        let mut command = Map::new();
        command.insert("type".into(), json!("abort_at_tool_boundary"));
        runner.request(command).await?;
        Ok(true)
    }

    /// Claim the session's one round of checks, or `None` while another one
    /// runs.
    pub(crate) fn begin_checks(&self, session_id: &str) -> Option<ChecksGuard> {
        match self.lock().checking.entry(session_id.to_owned()) {
            std::collections::hash_map::Entry::Occupied(_) => None,
            std::collections::hash_map::Entry::Vacant(slot) => {
                slot.insert(Checking::default());
                Some(ChecksGuard {
                    node: self.node.clone(),
                    session_id: session_id.to_owned(),
                })
            }
        }
    }

    pub(crate) fn keep_report(&self, session_id: &str, report: Value) {
        let mut state = self.lock();
        state
            .reports
            .retain(|_, (at, _)| at.elapsed() < REPORTS_KEPT);
        state
            .reports
            .insert(session_id.to_owned(), (std::time::Instant::now(), report));
    }

    /// The reports of the last [`REPORTS_KEPT`], by session.
    pub(crate) fn kept_reports(&self) -> Vec<(String, Value)> {
        self.lock()
            .reports
            .iter()
            .filter(|(_, (at, _))| at.elapsed() < REPORTS_KEPT)
            .map(|(session, (_, report))| (session.clone(), report.clone()))
            .collect()
    }

    /// Why the session's round of checks was stopped, if it was.
    pub(crate) fn checks_cancelled(
        &self,
        session_id: &str,
    ) -> Option<pirc_protocol::run_checks::Cancelled> {
        self.lock()
            .checking
            .get(session_id)
            .and_then(|round| round.stopped)
    }

    /// Whether another conversation wrote in the workspace of the session's
    /// round of checks.
    pub(crate) fn checks_saw_changes(&self, session_id: &str) -> bool {
        self.lock()
            .checking
            .get(session_id)
            .is_some_and(|round| round.workspace_changed)
    }

    /// `writer` was let write under `root`: the rounds of other sessions whose
    /// workspace that reaches no longer describe their runs.
    pub(crate) fn note_write(&self, writer: &str, root: &std::path::Path) {
        let others: Vec<String> = self
            .lock()
            .checking
            .keys()
            .filter(|session| *session != writer)
            .cloned()
            .collect();
        if others.is_empty() {
            return;
        }
        let Ok(node) = self.node() else {
            return;
        };
        let reached: Vec<String> = {
            let db = node.db.lock();
            others
                .into_iter()
                .filter(|session| {
                    db.get_session(session)
                        .and_then(|row| db.session_workspace(&row))
                        .is_ok_and(|workspace| {
                            let workspace = std::fs::canonicalize(&workspace.canonical_path)
                                .unwrap_or_else(|_| (&workspace.canonical_path).into());
                            crate::write_broker::paths_overlap(&workspace, root)
                        })
                })
                .collect()
        };
        let mut state = self.lock();
        for session in reached {
            if let Some(round) = state.checking.get_mut(&session) {
                round.workspace_changed = true;
            }
        }
    }

    /// Mark the session's round of checks as stopped for `why` and tell its
    /// agent, unless no round is running. The first reason stays.
    fn cancel_checks_request(
        &self,
        session_id: &str,
        why: pirc_protocol::run_checks::Cancelled,
    ) -> Option<Arc<Runner>> {
        let mut state = self.lock();
        let round = state.checking.get_mut(session_id)?;
        round.stopped.get_or_insert(why);
        state.runners.get(session_id).cloned()
    }

    /// Stop the session's round of checks (P79) and wait until its commands
    /// are gone: the agent is about to change the workspace, or the session
    /// was stopped, so a result would not describe the run. Nothing happens
    /// when no round is running.
    pub(crate) async fn cancel_checks(
        &self,
        session_id: &str,
        why: pirc_protocol::run_checks::Cancelled,
    ) {
        let Some(runner) = self.cancel_checks_request(session_id, why) else {
            return;
        };
        let mut command = Map::new();
        command.insert("type".into(), json!("cancel_checks"));
        // The agent answers once the commands have ended; a runner that is
        // gone has ended them with it.
        let _ = tokio::time::timeout(Duration::from_secs(15), runner.request(command)).await;
    }

    /// As [`Self::cancel_checks`], without waiting: for a run that began on
    /// its own, where the agent is already running.
    pub(crate) fn cancel_checks_now(
        &self,
        session_id: &str,
        why: pirc_protocol::run_checks::Cancelled,
    ) {
        let Some(runner) = self.cancel_checks_request(session_id, why) else {
            return;
        };
        let mut command = Map::new();
        command.insert("type".into(), json!("cancel_checks"));
        let _ = runner.send_request(command);
    }

    /// Ask the session's agent to run a round of checks (the `run_checks`
    /// command) and wait until it answers, which can take as long as the
    /// checks do. The agent is started if it is not running: its sandbox is
    /// the one the checks must run in. The command lock is held only to
    /// reach the runner and queue the command, never while the checks run.
    /// A round that was stopped while it waited for the lock is not started.
    pub(crate) async fn run_checks(
        &self,
        session_id: &str,
        command: Map<String, Value>,
    ) -> ApiResult<Map<String, Value>> {
        let stopped = || ApiError::conflict("The round of checks was stopped");
        let answer = {
            let lock = self.command_lock(session_id);
            let _command = lock.lock().await;
            if self.checks_cancelled(session_id).is_some() {
                return Err(stopped());
            }
            let node = self.node()?;
            let runner = self.ensure(session_id).await?;
            node.db.lock().require_session_available(session_id)?;
            if self.checks_cancelled(session_id).is_some() {
                return Err(stopped());
            }
            let answer = runner.send_admitted(command)?;
            // A run that began on its own does not take the command lock: its
            // request to cancel may have been written ahead of the round.
            if let Some(why) = self.checks_cancelled(session_id) {
                self.cancel_checks_now(session_id, why);
            }
            answer
        };
        answer
            .await
            .unwrap_or_else(|_| Err(ApiError::runner_unavailable("Runner exited")))
    }

    /// End the agents that have done nothing for [`IDLE_LIMIT`] and hold
    /// nothing that would be lost with them.
    pub(crate) async fn reap_idle(&self) {
        let runners: Vec<Arc<Runner>> = self.lock().runners.values().cloned().collect();
        let due = runners
            .into_iter()
            .filter(|runner| runner.idle_for() >= IDLE_LIMIT);
        futures_util::future::join_all(due.map(|runner| self.retire(runner))).await;
    }

    async fn retire(&self, runner: Arc<Runner>) {
        let Ok(node) = self.node() else {
            return;
        };
        // No command reaches the agent while it is looked at and ended.
        let lock = self.command_lock(&runner.session_id);
        let _command = lock.lock().await;
        if runner.idle_for() < IDLE_LIMIT || !self.unused(&node, &runner, Use::Kept).await {
            return;
        }
        runner.lock().retiring = true;
        runner
            .stop(Duration::from_millis(node.config.shutdown_grace_ms))
            .await;
    }

    /// The session's agent for a new message, with the folders the
    /// conversation has now (P90). One that still has those of before is
    /// started anew, unless something it runs would end with it.
    async fn ensure_with_folders(&self, node: &Node, session_id: &str) -> ApiResult<Arc<Runner>> {
        let mut approved = Vec::new();
        if let Some(runner) = self.get(session_id).filter(|runner| runner.alive())
            && crate::grants::waiting(Some(&runner), &node.db.lock())?
            && self.unused(node, &runner, Use::Running).await
        {
            {
                let mut inner = runner.lock();
                inner.retiring = true;
                approved.extend(inner.approved_domains.iter().cloned());
            }
            runner
                .stop(Duration::from_millis(node.config.shutdown_grace_ms))
                .await;
        }
        let runner = self.ensure(session_id).await?;
        // "For the rest of this session" outlives the process.
        runner.approve_again(&approved);
        Ok(runner)
    }

    /// Whether ending the agent loses nothing. Anything unknown counts as use.
    async fn unused(&self, node: &Node, runner: &Arc<Runner>, what: Use) -> bool {
        let session_id = &runner.session_id;
        if !runner.alive() {
            return false;
        }
        let external = runner.external().is_some();
        // An installed program's conversation is that program's to keep.
        if external && what == Use::Kept {
            return false;
        }
        {
            let inner = runner.lock();
            let state = &inner.state;
            if inner.current_run.is_some()
                || !inner.command_prompts.is_empty()
                || !inner.node_dialogs.is_empty()
                || !inner.sandbox_requests.is_empty()
                || !inner.browser_requests.is_empty()
                // Allowed "for this session": the agent's life, unless the
                // next one takes it over.
                || (what == Use::Kept && !inner.approved_domains.is_empty())
                || state.partial_message.is_some()
                || !state.operations.is_empty()
                || !state.queue.steering.is_empty()
                || !state.queue.follow_up.is_empty()
            {
                return false;
            }
        }
        {
            let db = node.db.lock();
            let open = db
                .latest_run(session_id)
                .map(|run| run.is_some_and(|run| run.status.is_open()));
            let asked = db
                .pending_interactions(session_id)
                .map(|waiting| !waiting.is_empty());
            if !matches!(open, Ok(false)) || !matches!(asked, Ok(false)) {
                return false;
            }
        }
        if self.lock().checking.contains_key(session_id)
            || node.host_commands.running_for(session_id)
        {
            return false;
        }
        // These outlive the process, but show that the session is in use.
        if what == Use::Kept
            && (node.terminals.list(session_id).iter().any(|it| !it.exited)
                || node.browser.holds_session(session_id))
        {
            return false;
        }
        let ask = |kind: &str| {
            let mut command = Map::new();
            command.insert("type".into(), json!(kind));
            let answer = runner.request(command);
            async move {
                let answer = tokio::time::timeout(Duration::from_secs(10), answer).await;
                answer.ok()?.ok()?.get("data").cloned()
            }
        };
        let Some(state) = ask("get_state").await else {
            return false;
        };
        if branch_state_busy(&state) {
            return false;
        }
        // Between two messages an installed program runs nothing.
        if external {
            return true;
        }
        ask("get_at_work")
            .await
            .is_some_and(|data| data.get("atWork") == Some(&Value::Bool(false)))
    }

    /// Whether the session's agent does anything besides waiting for a
    /// message. One that does not answer counts as working.
    pub(crate) async fn at_work(&self, session_id: &str) -> bool {
        let (Ok(node), Some(runner)) = (self.node(), self.get(session_id)) else {
            return false;
        };
        runner.alive() && !self.unused(&node, &runner, Use::Running).await
    }

    /// Look for idle agents for as long as the node runs.
    pub(crate) fn keep_reaping(&self) {
        let weak = self.node.clone();
        tokio::spawn(async move {
            let mut sweep = tokio::time::interval(IDLE_SWEEP);
            loop {
                sweep.tick().await;
                let Some(node) = weak.upgrade().filter(|node| !node.closing()) else {
                    return;
                };
                node.runners.reap_idle().await;
            }
        });
    }

    /// `runners.get(id)`: the session's runner until it exits.
    pub fn get(&self, session_id: &str) -> Option<Arc<Runner>> {
        self.lock().runners.get(session_id).cloned()
    }

    /// Removal must not mistake a start waiting to update its database row
    /// for idle. Avoid lock inversion with the store: uncertainty is busy.
    pub(crate) fn is_starting(&self, session_id: &str) -> bool {
        let state = match self.state.try_lock() {
            Ok(state) => state,
            Err(std::sync::TryLockError::Poisoned(state)) => state.into_inner(),
            Err(std::sync::TryLockError::WouldBlock) => return true,
        };
        state.starting.contains_key(session_id)
    }

    /// Called with the caller's lifecycle lock held. The manager can be busy
    /// starting a runner while waiting for that same lock, so neither lock may
    /// be acquired by waiting here. Uncertain state counts as an active writer.
    pub(crate) fn may_be_alive(&self, session_id: &str) -> bool {
        let state = match self.state.try_lock() {
            Ok(state) => state,
            Err(std::sync::TryLockError::Poisoned(state)) => state.into_inner(),
            Err(std::sync::TryLockError::WouldBlock) => return true,
        };
        state.starting.contains_key(session_id)
            || state
                .runners
                .get(session_id)
                .is_some_and(|r| r.may_be_alive())
    }

    /// A runner exited (its `onExit`).
    pub(crate) fn exited(&self, runner: &Runner) {
        {
            let mut state = self.lock();
            if state
                .runners
                .get(&runner.session_id)
                .is_some_and(|current| std::ptr::eq(Arc::as_ptr(current), runner))
            {
                state.runners.remove(&runner.session_id);
            }
        }
        if let Some(node) = runner.node() {
            node.writes.release(&runner.session_id);
        }
    }

    /// Test only: start or reuse a live runner through the normal `ensure` path.
    #[cfg(test)]
    pub(crate) async fn ensure_for_test(&self, session_id: &str) -> ApiResult<Arc<Runner>> {
        self.ensure(session_id).await
    }

    /// `ensure`: the live runner, or the one start in flight, or a new one.
    async fn ensure(&self, session_id: &str) -> ApiResult<Arc<Runner>> {
        let node = self.node()?;
        node.db.lock().require_session_available(session_id)?;
        node.session_mode(session_id)?;
        let mut starting = loop {
            let exiting = {
                let mut state = self.lock();
                // Checked under the manager's lock: `shutdown` sees every
                // start that got past it.
                if node.closing() {
                    return Err(ApiError::runner_unavailable("Runner is not available"));
                }
                match state.runners.get(session_id).cloned() {
                    Some(runner) if runner.alive() => {
                        if node.workspace_mode(&runner.workspace)? != runner.mode {
                            return Err(ApiError::runner_unavailable(
                                "Mode changed; runner is stopping",
                            ));
                        }
                        return Ok(runner);
                    }
                    // Its exit is under way (TS's was one synchronous step):
                    // the new agent starts after the old teardown (state,
                    // `runner_exit`, leases), which would otherwise hit it.
                    Some(runner) => runner,
                    None => break Self::start_slot(&mut state, &node, session_id),
                }
            };
            exiting.wait_exited().await;
            // `onExit` removed it; never spin on one left behind.
            let mut state = self.lock();
            if state
                .runners
                .get(session_id)
                .is_some_and(|current| Arc::ptr_eq(current, &exiting))
            {
                state.runners.remove(session_id);
            }
        };
        let result = starting
            .wait_for(Option::is_some)
            .await
            .map_err(|_| ApiError::runner_unavailable("Runner is not available"))?;
        result.clone().expect("a finished start")
    }

    /// The session's start in flight, or a new one (under the manager's lock).
    fn start_slot(state: &mut Managed, node: &Node, session_id: &str) -> Starting {
        if let Some(starting) = state.starting.get(session_id) {
            return starting.clone();
        }
        let (done, starting) = watch::channel(None);
        state
            .starting
            .insert(session_id.to_owned(), starting.clone());
        // Its own task: a start goes on when its asker goes away.
        let id = session_id.to_owned();
        let node = node.clone();
        tokio::spawn(async move {
            use futures_util::FutureExt;
            // A panic must not leave the slot behind.
            let result = std::panic::AssertUnwindSafe(start(&node, &id))
                .catch_unwind()
                .await
                .unwrap_or_else(|_| Err(ApiError::runner_unavailable("Runner is not available")));
            {
                let mut state = node.runners.lock();
                state.starting.remove(&id);
                if let Ok(runner) = &result {
                    state.runners.insert(id.clone(), runner.clone());
                }
            }
            if let Ok(runner) = &result {
                runner.confine_if_pot_work();
                // A domain removed while this runner started.
                runner.keep_command_domains();
            }
            done.send_replace(Some(result));
        });
        starting
    }

    /// `dispatch`: start the agent if needed and send the command (the
    /// command row is already `received`; this moves it through
    /// `dispatched` to `accepted`, `rejected` or `outcome_unknown`). The
    /// agent's response line. An `Err` is what TS threw as an `ApiError`
    /// (the route answers it); other failures are logged and answered
    /// `Ok` with an empty map, and the route reads the command row.
    pub async fn dispatch(
        &self,
        session_id: &str,
        command_id: &str,
        payload: &CommandPayload,
        user: &str,
        lease: (&str, i64),
    ) -> ApiResult<Map<String, Value>> {
        self.dispatch_configured(session_id, command_id, payload, user, lease, None)
            .await
    }

    pub(crate) async fn dispatch_initial(
        &self,
        session_id: &str,
        command_id: &str,
        payload: &CommandPayload,
        user: &str,
        lease: (&str, i64),
        settings: &InitialSettings,
    ) -> ApiResult<Map<String, Value>> {
        self.dispatch_configured(session_id, command_id, payload, user, lease, Some(settings))
            .await
    }

    /// Takes a not-sent message out of the list, tells the clients and
    /// accepts the command. Already gone is what was asked for.
    fn discard_not_sent(
        &self,
        node: &Node,
        session_id: &str,
        command_id: &str,
        index: u64,
        message: &str,
    ) -> ApiResult<Map<String, Value>> {
        let runner = self.get(session_id).filter(|runner| runner.alive());
        let mut response = Map::new();
        response.insert("type".into(), json!("response"));
        response.insert("command".into(), json!("remove_queued"));
        response.insert("success".into(), json!(true));
        let (epoch, list) = {
            let db = node.db.lock();
            db.require_session_available(session_id)?;
            let live = runner.as_ref().map(|runner| runner.epoch());
            crate::queued_messages::discard(&db, session_id, live, index, message)?;
            db.update_command(
                command_id,
                CommandStatus::Accepted,
                Some(&Value::Object(response.clone())),
                None,
            )?;
            (
                db.get_session(session_id)?.runner_epoch,
                crate::queued_messages::report(&db, session_id, live)?,
            )
        };
        node.events.publish(
            session_id,
            epoch,
            "pi_event",
            json!({ "type": "not_sent_update",
                "notSent": list.unwrap_or_else(|| json!([])) }),
        );
        Ok(response)
    }

    async fn dispatch_configured(
        &self,
        session_id: &str,
        command_id: &str,
        payload: &CommandPayload,
        user: &str,
        lease: (&str, i64),
        initial: Option<&InitialSettings>,
    ) -> ApiResult<Map<String, Value>> {
        let lock = self.command_lock(session_id);
        if matches!(payload, CommandPayload::Stop) {
            lock.note_stop();
        }
        // A Stop from here on cancels the message below.
        let stops = lock.stops();
        let _command = if matches!(payload, CommandPayload::Stop) {
            lock.stop_lock().await
        } else {
            Some(lock.lock().await)
        };
        let node = self.node()?;
        // The installed program the conversation is to run, if not the agent.
        let external = initial
            .and_then(|settings| External::of_reference(&settings.provider, &settings.model_id));
        // A plain Stop may come from any of the owner's clients without the
        // control lease (plans/roadmap.md M4 step 13); the Gateway has already
        // checked who is asking. Everything else, a stop of a transition
        // included, needs the lease.
        if !matches!(payload, CommandPayload::Stop)
            && let Err(error) = {
                let db = node.db.lock();
                db.validate_lease(session_id, lease.0, lease.1)
            }
        {
            return not_sent(&node, command_id, false, error);
        }
        if initial.is_some() {
            crate::session_creation::admission::require_sendable(
                &node.db.lock(),
                session_id,
                command_id,
                user,
            )?;
        }
        if !matches!(payload, CommandPayload::Stop) {
            crate::command_environment::require_current(&node, session_id, command_id, lease)
                .await?;
        }
        // A message that was not sent is only a row: no agent is needed.
        if let CommandPayload::RemoveQueued {
            queue,
            index,
            message,
        } = payload
            && queue == NOT_SENT
        {
            return self.discard_not_sent(&node, session_id, command_id, *index, message);
        }
        // The choice of a program is recorded before the first runner starts.
        if let Some(program) = external {
            let other = self
                .get(session_id)
                .is_some_and(|runner| runner.alive() && runner.external() != Some(program));
            let chosen = if other {
                Err(program.unavailable("This conversation already has a model"))
            } else {
                program.choose(&node, session_id)
            };
            if let Err(error) = chosen {
                node.db.lock().update_command(
                    command_id,
                    CommandStatus::Rejected,
                    None,
                    Some(&error.message),
                )?;
                return Err(error);
            }
        }
        let runner = if matches!(payload, CommandPayload::Stop) {
            self.get(session_id)
                .filter(|runner| runner.alive())
                .ok_or_else(|| ApiError::runner_unavailable("No live runner to stop"))?
        } else {
            if matches!(
                payload,
                CommandPayload::Prompt { .. }
                    | CommandPayload::Steer { .. }
                    | CommandPayload::FollowUp { .. }
            ) {
                let current = self.get(session_id);
                if crate::grants::waiting(current.as_deref(), &node.db.lock())? {
                    // A round of checks would keep the agent, and the message
                    // ends it below anyway.
                    self.cancel_checks(
                        session_id,
                        pirc_protocol::run_checks::Cancelled::Superseded,
                    )
                    .await;
                }
                self.ensure_with_folders(&node, session_id).await?
            } else {
                self.ensure(session_id).await?
            }
        };
        node.db.lock().require_session_available(session_id)?;
        if matches!(payload, CommandPayload::Stop) {
            node.browser.run_stopped(session_id);
        }
        if !matches!(payload, CommandPayload::Stop) {
            crate::command_environment::require_current(&node, session_id, command_id, lease)
                .await?;
            // A newly installed environment is announced before any new input.
            crate::execution_fences::install::deliver_notice(&node, &runner, session_id).await?;
        }
        // A command that starts a run would change the workspace under a round
        // of checks: the round is stopped first (P79). Before an edit restarts the runner, or the round
        // would end as one that could not run.
        if matches!(
            payload,
            CommandPayload::Prompt { .. }
                | CommandPayload::Steer { .. }
                | CommandPayload::FollowUp { .. }
                | CommandPayload::EditMessage { .. }
        ) {
            node.runners
                .cancel_checks(session_id, pirc_protocol::run_checks::Cancelled::Superseded)
                .await;
        }
        let mut changed = false;
        let branch = match payload {
            CommandPayload::EditMessage { entry_id, message } => Some((entry_id, Some(message))),
            CommandPayload::SwitchBranch { entry_id } => Some((entry_id, None)),
            _ => None,
        };
        let runner = match branch {
            Some((entry_id, message)) => {
                if let Err(error) = self
                    .change_branch(
                        &node,
                        runner,
                        entry_id,
                        message.map(String::as_str),
                        lease,
                        command_id,
                    )
                    .await
                {
                    return not_sent(&node, command_id, changed, error);
                }
                changed = true;
                match self.ensure(session_id).await {
                    Ok(runner) => runner,
                    Err(error) => return not_sent(&node, command_id, changed, error),
                }
            }
            None => runner,
        };
        // The second check, after the runner exists: a plain Stop is exempt for
        // the same reason as the first one above.
        if !matches!(payload, CommandPayload::Stop)
            && let Err(error) = {
                let db = node.db.lock();
                db.validate_lease(session_id, lease.0, lease.1)
            }
        {
            return not_sent(&node, command_id, changed, error);
        }
        if let Some(settings) = initial {
            crate::session_creation::admission::require_sendable(
                &node.db.lock(),
                session_id,
                command_id,
                user,
            )?;
            node.db
                .lock()
                .update_command(command_id, CommandStatus::Dispatched, None, None)?;
            let configured: ApiResult<()> = async {
                let mut commands = vec![
                    json!({"type":"set_model","provider":settings.provider,"modelId":settings.model_id}),
                ];
                // An installed program has no thinking level of pirc's.
                if external.is_none() {
                    commands.push(json!({"type":"set_thinking_level","level":settings.thinking}));
                }
                for rpc in commands {
                    let answer = {
                        let (mut inner, db) = runner.locks_for_admission(&node);
                        crate::session_creation::admission::require_sendable(
                            &db, session_id, command_id, user,
                        )?;
                        db.validate_lease(session_id, lease.0, lease.1)?;
                        runner
                            .send_request_locked(
                                &mut inner,
                                rpc.as_object().expect("literal RPC object").clone(),
                            )
                            .map_err(|_| ApiError::runner_unavailable("Initial settings could not be queued"))?
                    };
                    let response = answer
                        .await
                        .map_err(|_| ApiError::runner_unavailable("Initial settings response was lost"))?
                        .map_err(|_| ApiError::runner_unavailable("Initial settings failed"))?;
                    if !truthy(response.get("success")) {
                        return Err(ApiError::new(
                            409,
                            "initial_settings_rejected",
                            "Initial model settings were refused; the message was not queued",
                        ));
                    }
                }
                node.session_mode(session_id)?;
                Ok(())
            }
            .await;
            if let Err(error) = configured {
                node.db.lock().update_command(
                    command_id,
                    CommandStatus::Rejected,
                    None,
                    Some(&error.message),
                )?;
                return Err(error);
            }
        }
        // These inputs have not reached the Agent when construction fails.
        // Persist a final rejection so receipt queries cannot mistake a failed
        // saved attachment check for a message still waiting to be delivered.
        let input_not_queued = matches!(
            payload,
            CommandPayload::Prompt { .. }
                | CommandPayload::Steer { .. }
                | CommandPayload::FollowUp { .. }
        );
        let files = saved_files(&node, session_id, payload, user).await;
        // The user stopped while this message waited for its turn or for the
        // agent to start: it goes back to them.
        if input_not_queued && lock.stops() != stops {
            node.db.lock().update_command(
                command_id,
                CommandStatus::Rejected,
                None,
                Some("Stopped before the message was sent"),
            )?;
            return Ok(Map::new());
        }
        let built =
            files.and_then(|files| build_rpc(&node, &runner, session_id, payload, user, &files));
        let (rpc, run_id) = match built {
            Ok(built) => built,
            Err(Failure::Api(error)) => {
                if input_not_queued {
                    node.db.lock().update_command(
                        command_id,
                        CommandStatus::Rejected,
                        None,
                        Some(&error.message),
                    )?;
                }
                return Err(error);
            }
            Err(Failure::Other(message)) => {
                if input_not_queued {
                    node.db.lock().update_command(
                        command_id,
                        CommandStatus::Rejected,
                        None,
                        Some(&message),
                    )?;
                }
                // The message can name what was attached: not written.
                dispatch_failed(session_id, command_id);
                return Ok(Map::new());
            }
        };
        node.db
            .lock()
            .update_command(command_id, CommandStatus::Dispatched, None, None)?;
        if let Some(run) = &run_id {
            runner.trace_run_started(run, Some(command_id));
        }
        let kept = keep_waiting(&node, &runner, session_id, command_id, payload, &rpc)?;
        let text = kept.then(|| {
            rpc.get("message")
                .and_then(Value::as_str)
                .map(str::to_owned)
        });
        let mut admission_wait = None;
        let slash_track = match (payload, run_id.as_deref()) {
            (CommandPayload::Prompt { message, .. }, Some(run_id))
                if slash_command_message(message) =>
            {
                Some(run_id.to_owned())
            }
            _ => None,
        };
        let mut sent_prompt_id = None;
        let outcome: Result<Map<String, Value>, Failure> = async {
            if matches!(payload, CommandPayload::Stop) {
                let deadline = tokio::time::Instant::now() + STOP_UNRESPONSIVE;
                let _ = tokio::time::timeout_at(
                    deadline,
                    node.runners
                        .cancel_checks(session_id, pirc_protocol::run_checks::Cancelled::Stopped),
                )
                .await;
                let _host_stop = node.host_commands.stop(session_id);
                runner.cancel_sandbox_requests();
                let mut cleared = None;
                // Marked before the agent hears of it: however its events and
                // answers are ordered from here, the run ends `interrupted`.
                runner.mark_run_stopped();
                let attempted = tokio::time::timeout_at(deadline, async {
                    let mut clear = Map::new();
                    clear.insert("type".into(), json!("clear_queue"));
                    let answered = runner.request(clear).await?;
                    if !truthy(answered.get("success")) {
                        runner.unmark_run_stopped();
                        return Err(Failure::Other(error_text(
                            &answered,
                            "clear_queue rejected",
                        )));
                    }
                    cleared = answered.get("data").cloned();
                    let mut abort = Map::new();
                    abort.insert("type".into(), json!("abort"));
                    Ok(runner.request(abort).await?)
                })
                .await;
                let mut response = match attempted {
                    Ok(result) => result?,
                    Err(_) => {
                        // An unresponsive agent must not hold the command lock
                        // (and with it later sends and deletion). End this
                        // runner instance only; never look up a newer one.
                        if runner.alive() {
                            runner.kill(nix::sys::signal::Signal::SIGKILL);
                        }
                        if tokio::time::timeout(STOP_EXIT_GRACE, runner.wait_exited())
                            .await
                            .is_err()
                        {
                            return Err(Failure::Api(ApiError::runner_unavailable(
                                "The agent did not stop in time",
                            )));
                        }
                        let mut response = Map::new();
                        response.insert("type".into(), json!("response"));
                        response.insert("command".into(), json!("abort"));
                        response.insert("success".into(), json!(true));
                        response
                    }
                };
                node.host_commands.wait_session(&node, session_id).await?;
                if let Err(error) = runner.settle_stopped_queued_continuation(&node) {
                    crate::log::warn(&format!(
                        "settling a stopped slash command continuation failed: {}",
                        error.message
                    ));
                }
                let mut data = Map::new();
                if let Some(cleared) = cleared {
                    data.insert("cleared".into(), cleared);
                }
                response.insert("data".into(), Value::Object(data));
                Ok(response)
            } else if matches!(
                payload,
                CommandPayload::Prompt { .. }
                    | CommandPayload::Steer { .. }
                    | CommandPayload::FollowUp { .. }
            ) {
                // Keep ordinary commands/deliveries serialized. Stop can
                // overtake only once this RPC is actually queued, so it cannot
                // miss a not-yet-sent prompt or allow a model change to retarget it.
                let (answer, prompt_id) = if initial.is_some() {
                    // Synchronous enqueue shares the Stop fence's SQLite lock.
                    let (mut inner, db) = runner.locks_for_admission(&node);
                    crate::session_creation::admission::require_sendable(
                        &db, session_id, command_id, user,
                    )?;
                    db.validate_lease(session_id, lease.0, lease.1)?;
                    if let Some(run_id) = &slash_track {
                        let (prompt_id, answer) = runner.send_request_locked_tracked(
                            &mut inner,
                            rpc,
                            Some(run_id.as_str()),
                        )?;
                        (answer, Some(prompt_id))
                    } else {
                        (runner.send_request_locked(&mut inner, rpc)?, None)
                    }
                } else {
                    let (mut inner, db) = runner.locks_for_admission(&node);
                    crate::execution_fences::require_open(&db, session_id)?;
                    if let Some(run_id) = &slash_track {
                        let (prompt_id, answer) = runner.send_request_locked_tracked(
                            &mut inner,
                            rpc,
                            Some(run_id.as_str()),
                        )?;
                        (answer, Some(prompt_id))
                    } else {
                        (runner.send_request_locked(&mut inner, rpc)?, None)
                    }
                };
                sent_prompt_id = prompt_id;
                admission_wait = Some(lock.admission());
                Ok(answer
                    .await
                    .map_err(|_| Failure::Other("Agent response was lost".into()))??)
            } else {
                Ok(runner.request(rpc).await?)
            }
        }
        .await;
        match outcome {
            Ok(response) => {
                let status = response_status(&response);
                {
                    let db = node.db.lock();
                    if status == CommandStatus::Accepted {
                        db.update_command(
                            command_id,
                            CommandStatus::Accepted,
                            Some(&Value::Object(response.clone())),
                            None,
                        )?;
                    } else {
                        db.update_command(
                            command_id,
                            status,
                            Some(&Value::Object(response.clone())),
                            Some(&error_text(&response, "Agent rejected command")),
                        )?;
                    }
                }
                if status == CommandStatus::Accepted {
                    taken_from_queue(&node, &runner, session_id, payload, &response)?;
                    // A command of a feature is handled, never queued.
                    if let Some(Some(text)) = &text
                        && slash_command_message(text)
                        && !runner.queued(text)
                    {
                        crate::queued_messages::forget(&node.db.lock(), command_id)?;
                    }
                } else if kept && status == CommandStatus::Rejected {
                    crate::queued_messages::forget(&node.db.lock(), command_id)?;
                }
                if status != CommandStatus::Accepted {
                    if let Some(prompt_id) = &sent_prompt_id {
                        runner.lock().command_prompts.remove(prompt_id);
                    }
                    if let Some(run) = &run_id {
                        let run_status = if status == CommandStatus::OutcomeUnknown {
                            RunStatus::Interrupted
                        } else {
                            RunStatus::Failed
                        };
                        runner.trace_run_ended(run, "rejected", None);
                        runner.finish_queued_command_run(
                            &node,
                            run,
                            run_status,
                            Some(&error_text(&response, "Agent rejected prompt")),
                        )?;
                    }
                }
                Ok(response)
            }
            Err(failure) => {
                let message = failure.message();
                let alive = runner.alive();
                let uncertain_stop = matches!(payload, CommandPayload::Stop)
                    && matches!(&failure, Failure::Api(error) if error.code == "host_stop_unconfirmed");
                let status = if alive && admission_wait.is_none() && !uncertain_stop {
                    CommandStatus::Rejected
                } else {
                    CommandStatus::OutcomeUnknown
                };
                {
                    let db = node.db.lock();
                    db.update_command(command_id, status, None, Some(&message))?;
                    // Refused: the sender still has it.
                    if kept && status == CommandStatus::Rejected {
                        crate::queued_messages::forget(&db, command_id)?;
                    }
                }
                if let Some(prompt_id) = &sent_prompt_id {
                    runner.lock().command_prompts.remove(prompt_id);
                }
                if let Some(run) = &run_id {
                    let run_status = if alive {
                        RunStatus::Failed
                    } else {
                        RunStatus::Interrupted
                    };
                    runner.trace_run_ended(run, "failed", Some("dispatch_failed"));
                    runner.finish_queued_command_run(&node, run, run_status, Some(&message))?;
                }
                match failure {
                    // An uncertain message admission is read back from the
                    // durable receipt instead of discarding it. Every other
                    // explicit API error keeps its previous propagation.
                    Failure::Api(_)
                        if admission_wait.is_some() && status == CommandStatus::OutcomeUnknown =>
                    {
                        Ok(Map::new())
                    }
                    Failure::Api(error) => Err(error),
                    Failure::Other(_) => {
                        dispatch_failed(session_id, command_id);
                        Ok(Map::new())
                    }
                }
            }
        }
    }

    /// Durable branch changes are performed only after the idle
    /// process has fully exited. The caller holds the per-session writer lock,
    /// so neither another command nor a delivery can restart it in between.
    async fn change_branch(
        &self,
        node: &Node,
        runner: Arc<Runner>,
        entry_id: &str,
        message: Option<&str>,
        lease: (&str, i64),
        command_id: &str,
    ) -> ApiResult<()> {
        if let Some(program) = runner.external() {
            return Err(program.refuses("cannot be edited or branched"));
        }
        let session_id = runner.session_id.clone();
        let busy = || {
            ApiError::new(
                409,
                "session_busy",
                "Stop running work and clear queued messages before changing branches",
            )
        };
        let session = {
            let db = node.db.lock();
            if db
                .latest_run(&session_id)?
                .is_some_and(|run| run.status.is_open())
            {
                return Err(busy());
            }
            db.get_session(&session_id)?
        };
        let mut state = Map::new();
        state.insert("type".into(), json!("get_state"));
        let state = runner.request(state).await?;
        if !truthy(state.get("success")) {
            return Err(ApiError::runner_unavailable(
                "Cannot verify that the session is idle",
            ));
        }
        let data = state.get("data").ok_or_else(|| {
            ApiError::runner_unavailable("Cannot verify that the session is idle")
        })?;
        if branch_state_busy(data) {
            return Err(busy());
        }
        let approval_mode = data.get("approvalMode").and_then(Value::as_str);
        let reduced = runner.state();
        if reduced.partial_message.is_some()
            || !reduced.operations.is_empty()
            || !reduced.queue.steering.is_empty()
            || !reduced.queue.follow_up.is_empty()
        {
            return Err(busy());
        }
        let mut panel = Map::new();
        panel.insert("type".into(), json!("get_panel_state"));
        let panel = runner.request(panel).await?;
        if !truthy(panel.get("success")) {
            return Err(ApiError::runner_unavailable(
                "Cannot verify background tasks are idle",
            ));
        }
        if branch_background_busy(panel.get("data").unwrap_or(&Value::Null)) {
            return Err(busy());
        }
        runner
            .stop(Duration::from_millis(node.config.shutdown_grace_ms))
            .await;
        if runner.alive() {
            return Err(ApiError::runner_unavailable(
                "The chat process has not stopped yet; retry branch change",
            ));
        }
        crate::command_environment::require_current(node, &session_id, command_id, lease).await?;
        let dir = std::path::Path::new(&session.private_session_path);
        {
            let db = node.db.lock();
            db.require_session_available(&session_id)?;
            crate::execution_fences::require_open(&db, &session_id)?;
            // The controller may have expired or been replaced during idle RPCs
            // or process shutdown. Hold the DB fence through the disk mutation so
            // a competing lease acquisition cannot overtake this final check.
            db.validate_lease(&session_id, lease.0, lease.1)?;
            let result = match message {
                Some(message) => pirc_agent::session_store::edit_session_message(
                    dir,
                    entry_id,
                    message,
                    approval_mode,
                )
                .map(|_| ()),
                None => {
                    pirc_agent::session_store::select_session_branch(dir, entry_id, approval_mode)
                }
            };
            result.map_err(ApiError::bad_request)?;
        }
        node.branches.forget(dir);
        Ok(())
    }

    /// `deliver`: start the agent if needed; `set_role`, `set_model`,
    /// `set_thinking_level` (each must succeed, else 503; none for a pot's
    /// instruction, whose settings come with its claim), then `deliver`.
    /// The message runs next, after any run in progress.
    pub async fn deliver(&self, session_id: &str, delivery: &Delivery) -> ApiResult<()> {
        let node = self.node()?;
        crate::session_creation::admission::require_generic(&node.db.lock(), session_id)?;
        self.deliver_checked(session_id, delivery, || Ok(true))
            .await
            .map(|_| ())
    }

    /// Claim a backend send only after startup/configuration and the command lock.
    pub(crate) async fn deliver_checked(
        &self,
        session_id: &str,
        delivery: &Delivery,
        check: impl FnOnce() -> ApiResult<bool> + Send,
    ) -> ApiResult<bool> {
        let lock = self.command_lock(session_id);
        let _command = lock.lock().await;
        let node = self.node()?;
        let session = node.db.lock().get_session(session_id)?;
        // Nothing from outside wakes a conversation that runs an installed
        // program: not a schedule, a pot or delegated work.
        if let Some(program) = External::of_session(&session.private_session_path) {
            return Err(program.refuses("takes no delivered work"));
        }
        let runner = self.ensure_with_folders(&node, session_id).await?;
        node.db.lock().require_session_available(session_id)?;
        // A pot's work keeps no network the session was allowed before.
        if delivery.custom_type == crate::pot_gate::POT_INSTRUCTION {
            runner
                .confine_network_or_stop()
                .map_err(ApiError::runner_unavailable)?;
        }
        // The role first: the user's model and thinking level override the role's.
        // A pot's instruction changes none of the session's settings here: the
        // agent applies the model and thinking level the Gateway returns when
        // it claims the instruction, once it is about to run it.
        let mut commands = Vec::new();
        if delivery.custom_type != crate::pot_gate::POT_INSTRUCTION {
            if let Some(role) = delivery.role.as_deref().filter(|role| !role.is_empty()) {
                commands.push(json!({ "type": "set_role", "role": role }));
            }
            if let Some(model) = &delivery.model {
                commands.push(
                    json!({ "type": "set_model", "provider": model.provider, "modelId": model.id }),
                );
            }
            if let Some(thinking) = delivery
                .thinking
                .as_deref()
                .filter(|level| !level.is_empty())
            {
                commands.push(json!({ "type": "set_thinking_level", "level": thinking }));
            }
        }
        for command in commands {
            let Value::Object(command) = command else {
                continue;
            };
            let kind = command["type"].as_str().unwrap_or_default().to_owned();
            let set = runner.request(command).await?;
            if !truthy(set.get("success")) {
                return Err(ApiError::runner_unavailable(error_text(
                    &set,
                    &format!("The agent refused {kind}"),
                )));
            }
        }
        crate::execution_fences::install::deliver_notice(&node, &runner, session_id).await?;
        if !check()? {
            return Ok(false);
        }
        let mut content = delivery.content.clone();
        let mut details = delivery.details.clone();
        if !delivery.upload_ids.is_empty() {
            let user = session.owner_user.as_deref().unwrap_or_default();
            let brought = delivered_files(&node, &delivery.upload_ids, user, session_id).map_err(
                |failure| match failure {
                    Failure::Api(error) => error,
                    Failure::Other(message) => ApiError::runner_unavailable(message),
                },
            )?;
            content = with_files(&content, &brought.paths);
            if !brought.pictures.is_empty() {
                details
                    .get_or_insert_default()
                    .insert("images".into(), Value::Array(brought.pictures));
            }
        }
        let mut message = Map::new();
        message.insert("customType".into(), json!(delivery.custom_type));
        message.insert("content".into(), json!(content));
        if let Some(details) = details {
            message.insert("details".into(), Value::Object(details));
        }
        let mut deliver = Map::new();
        deliver.insert("type".into(), json!("deliver"));
        deliver.insert("message".into(), Value::Object(message));
        let response = runner.request(deliver).await?;
        if !truthy(response.get("success")) {
            return Err(ApiError::runner_unavailable(error_text(
                &response,
                "The agent refused the message",
            )));
        }
        Ok(true)
    }

    /// `answer`: 409 `stale_interaction` unless the session's live runner
    /// is in `epoch`; a node dialog is resolved locally, else
    /// `extension_ui_response` goes to the agent. The interaction
    /// (`interaction_id`) is already claimed by the route;
    /// `interaction_answered` is published here, before the answer reaches
    /// the agent or the node dialog.
    pub async fn answer(
        &self,
        session_id: &str,
        epoch: i64,
        rpc_id: &str,
        interaction_id: &str,
        answer: &Map<String, Value>,
        ended: &crate::store::InteractionRow,
    ) -> ApiResult<()> {
        self.node()?.session_mode(session_id)?;
        let runner = self.get(session_id);
        let Some(runner) = runner.filter(|runner| runner.alive() && runner.epoch() == epoch) else {
            return Err(ApiError::new(
                409,
                "stale_interaction",
                "Interaction belongs to an inactive runner epoch",
            ));
        };
        runner.answer(rpc_id, interaction_id, answer, ended).await
    }

    /// `stopSession` (chat deletion): wait for a start in flight, stop the
    /// runner (grace `config.shutdown_grace_ms`); 503 `runner_unavailable`
    /// "The chat process has not stopped yet; retry deletion" when it lives
    /// on; release its write leases.
    pub async fn stop_session(&self, session_id: &str) -> ApiResult<()> {
        self.stop_session_checked(session_id, || Ok(())).await
    }

    /// Recheck a backend dispatch fence after waiting for startup/commands.
    pub(crate) async fn stop_session_checked(
        &self,
        session_id: &str,
        check: impl FnOnce() -> ApiResult<()> + Send,
    ) -> ApiResult<()> {
        let lock = self.command_lock(session_id);
        let _command = lock.stop_lock().await;
        let node = self.node()?;
        // A start already probing the sandbox must finish before its files
        // can be removed.
        let starting = self.lock().starting.get(session_id).cloned();
        if let Some(mut starting) = starting {
            let _ = starting.wait_for(Option::is_some).await;
        }
        check()?;
        let _host_stop = node.host_commands.stop(session_id);
        if let Some(runner) = self.get(session_id) {
            runner
                .stop(Duration::from_millis(node.config.shutdown_grace_ms))
                .await;
            if runner.alive() {
                return Err(ApiError::runner_unavailable(
                    "The chat process has not stopped yet; retry deletion",
                ));
            }
        }
        node.host_commands.wait_session(&node, session_id).await?;
        node.writes.release(session_id);
        Ok(())
    }

    /// Stop every runner, in parallel (node shutdown). Called once the
    /// node is `closing`, so no start begins after the starts in flight,
    /// which are waited for and their runners stopped too.
    pub async fn shutdown(&self) {
        let Ok(node) = self.node() else {
            return;
        };
        let grace = Duration::from_millis(node.config.shutdown_grace_ms);
        let starting: Vec<Starting> = self.lock().starting.values().cloned().collect();
        for mut starting in starting {
            let _ = starting.wait_for(Option::is_some).await;
        }
        let runners: Vec<Arc<Runner>> = self.lock().runners.values().cloned().collect();
        futures_util::future::join_all(runners.iter().map(|runner| runner.stop(grace))).await;
    }
}

/// What the runner of an installed program's conversation is started with.
enum Launch {
    Claude(crate::claude_code::Launch),
    Antigravity(crate::antigravity::Launch),
}

/// Record a command that ends before anything is sent to the agent. A branch
/// change that already rewrote the history was not refused.
fn not_sent(
    node: &Node,
    command_id: &str,
    changed: bool,
    error: ApiError,
) -> ApiResult<Map<String, Value>> {
    let (status, message) = if changed {
        (
            CommandStatus::OutcomeUnknown,
            format!(
                "The history was changed, but the agent did not continue: {}",
                error.message
            ),
        )
    } else {
        (CommandStatus::Rejected, error.message.clone())
    };
    node.db
        .lock()
        .update_command(command_id, status, None, Some(&message))?;
    if changed { Ok(Map::new()) } else { Err(error) }
}

/// Why an agent would be ended.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Use {
    /// It did nothing for long: what the user may come back to keeps it.
    Kept,
    /// Its message starts the next one at once: only what runs keeps it.
    Running,
}

fn branch_state_busy(data: &Value) -> bool {
    // Fail closed if an old agent does not provide the idle-state fields.
    data.get("isStreaming").and_then(Value::as_bool) != Some(false)
        || data.get("isCompacting").and_then(Value::as_bool) != Some(false)
        || data.get("pendingMessageCount").and_then(Value::as_u64) != Some(0)
        || data
            .get("completionWaiting")
            .is_some_and(|value| match value {
                Value::Null | Value::Bool(false) => false,
                Value::Array(items) => !items.is_empty(),
                _ => true,
            })
}

fn branch_background_busy(data: &Value) -> bool {
    data.get("backgroundTasks")
        .and_then(Value::as_array)
        .is_some_and(|tasks| {
            tasks.iter().any(|task| {
                matches!(
                    task.get("status").and_then(Value::as_str),
                    Some("running" | "stopping")
                )
            })
        })
}

/// `start`: prepare the sandbox and spawn the agent; on failure the
/// sandbox is cleaned up, leases released and the runner state `failed`.
async fn start(node: &Node, session_id: &str) -> ApiResult<Arc<Runner>> {
    let session = {
        let db = node.db.lock();
        let session = db.get_session(session_id)?;
        crate::transcript::require(&*db, &session)?;
        db.set_runner_state(session_id, RunnerState::Starting)?;
        session
    };
    let started = async {
        let workspace = node.db.lock().session_workspace(&session)?;
        let mode = node.workspace_mode(&workspace)?;
        let root = crate::chat::session_root(&workspace, session_id, &mode)?;
        let recovery = crate::checkpoints::continuation::runner_ticket(
            node,
            &workspace,
            session.owner_user.as_deref().unwrap_or_default(),
        )
        .await?;
        // A conversation that runs an installed program gets the adapter in
        // place of the agent, and none of what only the agent reads.
        let external = External::of_session(&session.private_session_path);
        if let Some(program) = external {
            program.require_work(node, session_id, &mode)?;
            if recovery.is_some() {
                return Err(program.unavailable(format!(
                    "A recovery continuation cannot run {}",
                    program.name()
                )));
            }
        }
        // No check of Antigravity's sign-in runs beside its start.
        let _check = match external {
            Some(External::Antigravity) => Some(crate::antigravity::starting().await),
            _ => None,
        };
        crate::private_dir::make_project_dir(&root);
        let language = node
            .models
            .for_user(session.owner_user.as_deref())
            .reply_language
            .unwrap_or_default();
        let launch = match external {
            Some(External::ClaudeCode) => Some(Launch::Claude(crate::claude_code::launch(
                node,
                Path::new(&session.private_session_path),
                &root,
                language,
            )?)),
            Some(External::Antigravity) => Some(Launch::Antigravity(crate::antigravity::launch(
                node,
                Path::new(&session.private_session_path),
                &root,
                language,
            )?)),
            None => None,
        };
        let ledger = if recovery.is_none() && external.is_none() {
            workspace_ledger(node, &workspace, &root).await
        } else {
            None
        };
        // A pot's own session and a pot's work start with a narrower
        // network; one that becomes a pot's work later is narrowed then
        // (`Runner::confine_network`).
        let network_scope = {
            let db = node.db.lock();
            // A continuation of a pot's work is one too, gated and confined.
            if let Some(ticket) = &recovery {
                crate::pot_gate::inherit(&db, ticket.source_session(), session_id)?;
            }
            crate::pot_gate::network_scope(&db, session_id, &mode)
        };
        // The owner's command domains as this node holds them now.
        let command_domains = node.command_domains.of(session.owner_user.as_deref());
        // A recovery continuation has the folders of its ticket.
        let grants = match &recovery {
            Some(_) => None,
            None => Some(crate::grants::active(&node.db.lock(), session_id)?),
        };
        let folders = grants.as_deref().map(crate::grants::folders);
        let input = if let Some(ticket) = recovery {
            crate::sandbox::PrepareInput {
                network_scope,
                command_domains,
                ..ticket.prepare_input(
                    session_id.to_owned(),
                    session.private_session_path.clone().into(),
                    node.models.inference().map(|i| i.socket_path.into()),
                )
            }
        } else {
            crate::sandbox::PrepareInput {
                // C6a: the conversation's explicit folder grants and denies.
                grants: grants.unwrap_or_default(),
                session_id: session_id.to_owned(),
                workspace_root: root,
                session_dir: session.private_session_path.clone().into(),
                inference_socket: node
                    .models
                    .inference()
                    .map(|inference| inference.socket_path.into()),
                protected_paths: Vec::new(),
                workspace_memory_file: ledger.as_ref().map(|ledger| ledger.file.clone()),
                recovery: None,
                network_scope,
                command_domains,
                own_folder_only: crate::standalone::is(&workspace.id),
            }
        };
        let prepared = match launch {
            Some(Launch::Claude(launch)) => {
                let mut prepared = node
                    .sandbox
                    .prepare_claude(input, launch.access, Vec::new())
                    .await?;
                prepared.env.extend(launch.env);
                prepared
            }
            Some(Launch::Antigravity(launch)) => {
                // Its requests go to Google, not to pirc's inference.
                let input = crate::sandbox::PrepareInput {
                    inference_socket: None,
                    ..input
                };
                let mut prepared = node
                    .sandbox
                    .prepare_antigravity(input, launch.access, Vec::new())
                    .await?;
                prepared.env.extend(launch.env);
                prepared
            }
            None => node.sandbox.prepare(input).await?,
        }
        .with_folders(folders);
        if node.workspace_mode(&workspace)? != mode {
            prepared.cleanup();
            return Err(ApiError::runner_unavailable(
                "Mode changed while starting runner",
            ));
        }
        process::spawn(
            node,
            process::Spawn {
                session: session.clone(),
                mode,
                workspace,
                prepared,
                ledger,
            },
        )
        .await
    }
    .await;
    if started.is_err() {
        node.writes.release(session_id);
        let _ = node
            .db
            .lock()
            .set_runner_state(session_id, RunnerState::Failed);
    }
    started
}

/// The workspace-memory ledger of a directory workspace's session in
/// `root`, keyed from the repository's files (never by running git on the
/// host), off the async runtime. Chats keep no workspace memory.
async fn workspace_ledger(
    node: &Node,
    workspace: &crate::store::Workspace,
    root: &std::path::Path,
) -> Option<pirc_agent::features::memory::workspace::WorkspaceLedger> {
    if !node
        .workspace_mode(workspace)
        .ok()
        .is_some_and(|mode| mode.workspace_memory)
    {
        return None;
    }
    let dir = node
        .config
        .workspace_memory_dir
        .to_string_lossy()
        .into_owned();
    let root = root.to_string_lossy().into_owned();
    tokio::task::spawn_blocking(move || {
        pirc_agent::features::memory::workspace::WorkspaceLedger::for_node(dir, &root)
    })
    .await
    .ok()
}

fn dispatch_failed(session_id: &str, command_id: &str) {
    crate::log::error_event("command_dispatch_failed", "command dispatch failed")
        .id("nodeSession", session_id)
        .id("command", command_id)
        .emit();
}

/// A prompt that may name a feature slash command (`/name ...`), the same
/// shape the agent parses (`parse_command`).
fn slash_command_message(message: &str) -> bool {
    let mut chars = pirc_agent::tools::js::trim(message).chars();
    chars.next() == Some('/') && chars.next().is_some_and(|c| c.is_ascii_alphabetic())
}

/// The `queue` of a `remove_queued` command that names a message no runner
/// holds any more.
const NOT_SENT: &str = "notSent";

/// The row of a message that may wait in the agent's queue.
fn keep_waiting(
    node: &Node,
    runner: &Runner,
    session_id: &str,
    command_id: &str,
    payload: &CommandPayload,
    rpc: &Map<String, Value>,
) -> ApiResult<bool> {
    let (kind, message, upload_ids) = match payload {
        CommandPayload::Steer {
            message,
            upload_ids,
        } => ("steer", message, upload_ids),
        CommandPayload::FollowUp {
            message,
            upload_ids,
        } => ("follow_up", message, upload_ids),
        _ => return Ok(false),
    };
    crate::queued_messages::store(
        &node.db.lock(),
        &crate::queued_messages::Waiting {
            command_id,
            session_id,
            epoch: runner.epoch(),
            kind,
            sent: rpc
                .get("message")
                .and_then(Value::as_str)
                .unwrap_or(message),
            message,
            upload_ids: upload_ids.as_deref().unwrap_or_default(),
        },
    )?;
    Ok(true)
}

/// The messages an accepted command took out of the agent's queue without
/// sending them.
fn taken_from_queue(
    node: &Node,
    runner: &Runner,
    session_id: &str,
    payload: &CommandPayload,
    response: &Map<String, Value>,
) -> ApiResult<()> {
    let data = response.get("data");
    let db = node.db.lock();
    match payload {
        CommandPayload::Stop => {
            if let Some(cleared) = data.and_then(|data| data.get("cleared")) {
                crate::queued_messages::cleared(&db, session_id, runner.epoch(), cleared)?;
            }
        }
        CommandPayload::ClearQueue => {
            if let Some(cleared) = data {
                crate::queued_messages::cleared(&db, session_id, runner.epoch(), cleared)?;
            }
        }
        CommandPayload::RemoveQueued { queue, message, .. } if queue != NOT_SENT => {
            crate::queued_messages::left_queue(&db, session_id, runner.epoch(), message)?;
        }
        _ => {}
    }
    Ok(())
}

/// [`file_attachments`] of the message of `payload`, off the async threads: a
/// file can be large.
async fn saved_files(
    node: &Node,
    session_id: &str,
    payload: &CommandPayload,
    user: &str,
) -> Result<Vec<String>, Failure> {
    let (CommandPayload::Prompt { upload_ids, .. }
    | CommandPayload::Steer { upload_ids, .. }
    | CommandPayload::FollowUp { upload_ids, .. }) = payload
    else {
        return Ok(Vec::new());
    };
    let Some(ids) = upload_ids.clone().filter(|ids| !ids.is_empty()) else {
        return Ok(Vec::new());
    };
    let (node, user, session) = (node.clone(), user.to_owned(), session_id.to_owned());
    tokio::task::spawn_blocking(move || file_attachments(&node, &ids, &user, &session))
        .await
        .map_err(|_| Failure::Api(ApiError::internal()))?
}

/// The RPC command of a payload, and the run a prompt opens.
fn build_rpc(
    node: &Node,
    runner: &Runner,
    session_id: &str,
    payload: &CommandPayload,
    user: &str,
    files: &[String],
) -> Result<(Map<String, Value>, Option<String>), Failure> {
    let mut rpc = Map::new();
    let mut run_id = None;
    let kind = serde_json::to_value(payload)
        .ok()
        .and_then(|value| value["type"].as_str().map(str::to_owned))
        .unwrap_or_default();
    match payload {
        CommandPayload::Prompt {
            message,
            upload_ids,
        }
        | CommandPayload::Steer {
            message,
            upload_ids,
        }
        | CommandPayload::FollowUp {
            message,
            upload_ids,
        } => {
            let ids = upload_ids.as_deref().unwrap_or_default();
            let message = with_files(message, files);
            rpc.insert("type".into(), json!(kind));
            rpc.insert("message".into(), json!(message));
            if let Some(images) = image_contents(node, ids, user, session_id)? {
                rpc.insert("images".into(), Value::Array(images));
            }
            if matches!(payload, CommandPayload::Prompt { .. }) {
                let run = node.db.lock().create_run(session_id)?;
                if let CommandPayload::Prompt { message, .. } = payload
                    && slash_command_message(message)
                {
                    node.runners.hide_command_run(session_id, &run);
                }
                node.activity.notify_one();
                runner.set_run(&run);
                run_id = Some(run);
            }
        }
        CommandPayload::EditMessage { .. } => {
            rpc.insert("type".into(), json!("resume_branch"));
            let run = node.db.lock().create_run(session_id)?;
            node.activity.notify_one();
            runner.set_run(&run);
            run_id = Some(run);
        }
        CommandPayload::SwitchBranch { .. } => {
            // The new runner has already reloaded the selected branch.
            rpc.insert("type".into(), json!("get_state"));
        }
        CommandPayload::SetModel { provider, model_id } => {
            rpc.insert("type".into(), json!("set_model"));
            rpc.insert("provider".into(), json!(provider));
            rpc.insert("modelId".into(), json!(model_id));
        }
        CommandPayload::SetThinking { level } => {
            rpc.insert("type".into(), json!("set_thinking_level"));
            rpc.insert("level".into(), json!(level));
        }
        CommandPayload::SetApprovalMode { mode } => {
            rpc.insert("type".into(), json!("set_approval_mode"));
            rpc.insert("mode".into(), json!(mode));
        }
        CommandPayload::SendNow {
            queue,
            index,
            message,
        } => {
            rpc.insert("type".into(), json!("send_now"));
            rpc.insert("queue".into(), json!(queue));
            rpc.insert("index".into(), json!(index));
            rpc.insert("message".into(), json!(message));
        }
        CommandPayload::RemoveQueued {
            queue,
            index,
            message,
        } => {
            rpc.insert("type".into(), json!("remove_queued"));
            rpc.insert("queue".into(), json!(queue));
            rpc.insert("index".into(), json!(index));
            rpc.insert("message".into(), json!(message));
        }
        CommandPayload::StopTransition { .. } => {
            return Err(Failure::Api(ApiError::invalid_input()));
        }
        CommandPayload::Stop | CommandPayload::ClearQueue => {
            rpc.insert("type".into(), json!(kind));
        }
    }
    Ok((rpc, run_id))
}

/// The uploads, each the user's and made in the session's workspace (an
/// upload from before schema 2001 records no workspace and is accepted).
fn uploads(
    node: &Node,
    ids: &[String],
    user: &str,
    session_id: &str,
) -> ApiResult<Vec<crate::store::UploadRow>> {
    let db = node.db.lock();
    ids.iter()
        .map(|id| crate::upload_origins::authorize(&db, session_id, user, id))
        .collect()
}

/// The message with the paths of its files.
fn with_files(message: &str, files: &[String]) -> String {
    if files.is_empty() {
        return message.to_owned();
    }
    let list: Vec<String> = files.iter().map(|path| format!("- {path}")).collect();
    format!(
        "{message}\n\nAttached file(s) available to read from the workspace:\n{}",
        list.join("\n")
    )
}

/// What one delivered message may carry of pictures themselves: its record
/// has to fit what an agent saves at once (6 MiB, `remote_record_fits` in
/// pirc-agent), with the text.
const PICTURES_MAX_BYTES: i64 = 4 * 1024 * 1024;

struct Brought {
    pictures: Vec<Value>,
    /// The other files, and the pictures there was no room for.
    paths: Vec<String>,
}

/// The files of a delivered message, as [`image_contents`] and
/// [`file_attachments`] give those of a prompt.
fn delivered_files(
    node: &Node,
    ids: &[String],
    user: &str,
    session_id: &str,
) -> Result<Brought, Failure> {
    let mut room = PICTURES_MAX_BYTES;
    let (pictures, files): (Vec<_>, Vec<_>) = uploads(node, ids, user, session_id)?
        .into_iter()
        .partition(|upload| {
            let fits = upload.kind == UploadKind::Image && upload.byte_size <= room;
            if fits {
                room -= upload.byte_size;
            }
            fits
        });
    Ok(Brought {
        pictures: pictures
            .iter()
            .map(|upload| image_block(node, upload))
            .collect::<Result<_, _>>()?,
        paths: into_folder(node, files, session_id)?,
    })
}

fn image_block(node: &Node, upload: &crate::store::UploadRow) -> Result<Value, Failure> {
    use base64::Engine;
    let bytes = crate::upload_origins::read_verified(&node.config.uploads_dir, upload)?;
    let data = base64::engine::general_purpose::STANDARD.encode(bytes);
    Ok(json!({ "type": "image", "data": data, "mimeType": upload.mime_type }))
}

/// `imageContents`: image uploads as the agent's image blocks.
fn image_contents(
    node: &Node,
    ids: &[String],
    user: &str,
    session_id: &str,
) -> Result<Option<Vec<Value>>, Failure> {
    if ids.is_empty() {
        return Ok(None);
    }
    let mut images = Vec::new();
    for upload in uploads(node, ids, user, session_id)? {
        if upload.kind != UploadKind::Image {
            continue;
        }
        images.push(image_block(node, &upload)?);
    }
    Ok((!images.is_empty()).then_some(images))
}

/// `fileAttachments`: non-image uploads are not sent to the model: each is
/// copied into the session's workspace (under `.pirc/uploads`, already an
/// allowed root for the agent's file tools), and the prompt points at it.
fn file_attachments(
    node: &Node,
    ids: &[String],
    user: &str,
    session_id: &str,
) -> Result<Vec<String>, Failure> {
    if ids.is_empty() {
        return Ok(Vec::new());
    }
    let files: Vec<_> = uploads(node, ids, user, session_id)?
        .into_iter()
        .filter(|upload| upload.kind == UploadKind::File)
        .collect();
    into_folder(node, files, session_id)
}

/// Copy the uploads into the session's folder: their paths.
fn into_folder(
    node: &Node,
    files: Vec<crate::store::UploadRow>,
    session_id: &str,
) -> Result<Vec<String>, Failure> {
    if files.is_empty() {
        return Ok(Vec::new());
    }
    let (workspace, private) = {
        let db = node.db.lock();
        let session = db.get_session(session_id)?;
        (
            db.session_workspace(&session)?,
            PathBuf::from(&session.private_session_path),
        )
    };
    // Written from outside the sandbox: no symlink below the session root
    // is followed (a cloned repository may track one).
    let mode = node.workspace_mode(&workspace)?;
    let root = crate::chat::session_root(&workspace, session_id, &mode)?;
    // A folder of the conversation's own holds only what the work made.
    let standalone = crate::standalone::is(&workspace.id);
    let (root, parts): (PathBuf, &[&str]) = if standalone {
        (private, &["uploads"])
    } else {
        (root, &[".pirc", "uploads"])
    };
    let dest = root.join(parts.join("/"));
    let dest_dir = crate::private_dir::open_dir(&root, parts)
        .map_err(|error| Failure::Other(format!("{}: {error}", dest.display())))?;
    let mut notes = Vec::new();
    for upload in files {
        let name = crate::upload_origins::shown_name(&upload);
        let dest_name = format!("{}-{}", upload.id, basename(&name));
        let uploads = &node.config.uploads_dir;
        // An existing entry (copied for an earlier prompt) is kept.
        match crate::private_dir::create_new(&dest_dir, &dest_name) {
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {
                crate::upload_origins::copy_verified(uploads, &upload, &mut std::io::sink())?;
            }
            Err(error) => {
                return Err(Failure::Other(format!(
                    "{}: {error}",
                    dest.join(&dest_name).display()
                )));
            }
            Ok(mut dest) => {
                if let Err(error) =
                    crate::upload_origins::copy_verified(uploads, &upload, &mut dest)
                {
                    crate::private_dir::remove(&dest_dir, &dest_name);
                    return Err(error.into());
                }
            }
        }
        notes.push(if standalone {
            dest.join(&dest_name).display().to_string()
        } else {
            format!(".pirc/uploads/{dest_name}")
        });
    }
    Ok(notes)
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[tokio::test]
    async fn first_send_uploads_are_session_bound_while_legacy_scope_is_preserved() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        let other = f
            .node
            .db
            .lock()
            .create_session("repo", "/other-session", "alice")
            .unwrap();
        let make = |id: &str| crate::store::UploadRow {
            id: id.into(),
            owner_user: "alice".into(),
            mime_type: "text/plain".into(),
            byte_size: 4,
            storage_name: format!("{}.bin", &crate::util::sha256_hex(id)[..48]),
            sha256: crate::util::sha256_hex(b"test"),
            kind: UploadKind::File,
            filename: Some("file.txt".into()),
            workspace_id: Some("repo".into()),
            session_id: Some(f.current.clone()),
        };
        let legacy = make("legacy");
        let durable = make("durable");
        {
            let db = f.node.db.lock();
            db.create_upload(&legacy).unwrap();
            db.create_upload(&durable).unwrap();
            db.execute("INSERT INTO creation_uploads(owner_user,operation_id,attachment_id,session_id,upload_id,request_hash,upload_json,state,created_at) VALUES('alice','op','attachment',?1,'durable',?2,?3,'ready',1)",rusqlite::params![f.current,"a".repeat(64),serde_json::to_string(&durable).unwrap()]).unwrap();
        }
        assert_eq!(
            uploads(&f.node, &["durable".into()], "alice", &f.current).unwrap(),
            [durable]
        );
        assert_eq!(
            uploads(&f.node, &["durable".into()], "alice", &other.id)
                .unwrap_err()
                .status,
            403
        );
        assert_eq!(
            uploads(&f.node, &["legacy".into()], "alice", &other.id).unwrap(),
            [legacy]
        );
        f.node.close().await;
    }

    #[tokio::test]
    async fn saved_file_replay_preserves_later_edits_and_rejects_corrupted_sources() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        let upload = crate::store::UploadRow {
            id: "file".into(),
            owner_user: "alice".into(),
            mime_type: "text/plain".into(),
            byte_size: 4,
            storage_name: "saved.bin".into(),
            sha256: crate::util::sha256_hex(b"test"),
            kind: UploadKind::File,
            filename: Some("notes.txt".into()),
            workspace_id: Some("repo".into()),
            session_id: Some(f.current.clone()),
        };
        f.node.db.lock().create_upload(&upload).unwrap();
        let source = f.node.config.uploads_dir.join("saved.bin");
        std::fs::write(&source, b"test").unwrap();
        let first = file_attachments(&f.node, &["file".into()], "alice", &f.current)
            .unwrap_or_else(|_| panic!("valid saved attachment must materialize"));
        let workspace = f.node.db.lock().get_workspace("repo").unwrap();
        let root = crate::chat::session_root(&workspace, &f.current, &f.mode).unwrap();
        let copy = root.join(&first[0]);
        std::fs::write(&copy, b"later user edit").unwrap();
        assert_eq!(
            file_attachments(&f.node, &["file".into()], "alice", &f.current)
                .unwrap_or_else(|_| panic!("valid saved attachment must materialize")),
            first
        );
        assert_eq!(std::fs::read(&copy).unwrap(), b"later user edit");
        std::fs::write(&source, b"evil").unwrap();
        assert!(file_attachments(&f.node, &["file".into()], "alice", &f.current).is_err());
        assert_eq!(std::fs::read(&copy).unwrap(), b"later user edit");
        f.node.close().await;
    }

    #[test]
    fn js_helpers() {
        assert!(!truthy(None));
        assert!(!truthy(Some(&json!(0))));
        assert!(!truthy(Some(&json!(""))));
        assert!(truthy(Some(&json!(true))));
        assert!(truthy(Some(&json!({}))));
        let response = |error: Value| {
            let mut map = Map::new();
            map.insert("error".into(), error);
            map
        };
        assert_eq!(error_text(&Map::new(), "fallback"), "fallback");
        assert_eq!(error_text(&response(Value::Null), "fallback"), "fallback");
        assert_eq!(error_text(&response(json!("no")), "fallback"), "no");
        assert_eq!(basename("dir/notes.txt"), "notes.txt");
        assert_eq!(basename("a/b/"), "b");
        assert_eq!(basename("../.."), "..");
    }

    #[test]
    fn branch_changes_require_idle_state() {
        let idle = json!({ "isStreaming": false, "isCompacting": false, "pendingMessageCount": 0, "completionWaiting": [] });
        assert!(!branch_state_busy(&idle));
        assert!(branch_state_busy(&Value::Null));
        for (key, value) in [
            ("isStreaming", json!(true)),
            ("isCompacting", json!(true)),
            ("pendingMessageCount", json!(1)),
            ("completionWaiting", json!({ "reason": "waiting" })),
        ] {
            let mut state = idle.clone();
            state[key] = value;
            assert!(branch_state_busy(&state), "{key}");
        }
        assert!(!branch_background_busy(
            &json!({ "backgroundTasks": [{ "status": "completed" }] })
        ));
        for status in ["running", "stopping"] {
            assert!(branch_background_busy(
                &json!({ "backgroundTasks": [{ "status": status }] })
            ));
        }
    }

    #[tokio::test]
    async fn commands_and_deliveries_share_one_session_lock() {
        let manager = RunnerManager::new(WeakNode::new());
        let first = manager.command_lock("s");
        let second = manager.command_lock("s");
        let other = manager.command_lock("other");
        let held = first.lock().await;
        assert!(second.try_lock().is_err());
        assert!(other.try_lock().is_ok());
        drop(held);
        assert!(second.try_lock().is_ok());
    }

    #[test]
    fn ambiguous_admission_is_not_a_retryable_rejection() {
        let classify = |value: Value| response_status(value.as_object().unwrap());
        assert_eq!(classify(json!({"success":true})), CommandStatus::Accepted);
        assert_eq!(
            classify(json!({"success":false,"error":"already running"})),
            CommandStatus::Rejected
        );
        assert_eq!(
            classify(json!({"success":false,"errorCode":"admission_outcome_unknown"})),
            CommandStatus::OutcomeUnknown
        );
        // An inconsistent success must not erase a failure fence.
        assert_eq!(
            classify(json!({"success":true,"errorCode":"admission_outcome_unknown"})),
            CommandStatus::OutcomeUnknown
        );
    }

    #[test]
    fn command_payloads() {
        let parse = |value: Value| serde_json::from_value::<CommandPayload>(value).unwrap();
        assert_eq!(
            parse(json!({ "type": "follow_up", "message": "m", "uploadIds": ["u"] })),
            CommandPayload::FollowUp {
                message: "m".into(),
                upload_ids: Some(vec!["u".into()])
            }
        );
        assert_eq!(
            parse(json!({ "type": "set_model", "provider": "p", "modelId": "m" })),
            CommandPayload::SetModel {
                provider: "p".into(),
                model_id: "m".into()
            }
        );
        assert_eq!(
            serde_json::to_value(CommandPayload::SendNow {
                queue: "followUp".into(),
                index: 1,
                message: "m".into()
            })
            .unwrap(),
            json!({ "type": "send_now", "queue": "followUp", "index": 1, "message": "m" })
        );
        assert_eq!(
            parse(json!({ "type": "clear_queue" })),
            CommandPayload::ClearQueue
        );
        assert!(
            serde_json::from_value::<Delivery>(json!({ "customType": "scheduled-run",
            "content": "c", "extra": 1 }))
            .is_err()
        );
    }
}
