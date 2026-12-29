//! The scheduler's background work: one timer for the earliest due
//! schedule (re-armed whenever schedules change), the proposal expiry
//! sweep, dispatching runs to their nodes, and following run sessions
//! through the event hub.
//!
//! The TS class kept its timer and pending checks in fields; the gateway's
//! `App` has none for them, so they live in a registry keyed by the app.

use pirc_protocol::REMOVED_SIGN_IN_MESSAGE;
use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use pirc_protocol::InputOrigin;
use serde_json::{Value, json};
use tokio::sync::{Notify, mpsc};

use super::{DEFAULT_GRACE_MS, OPEN_RUNS, Run, RunStatus, Schedule, read, run_message, with};
use crate::app::{App, AppState};
use crate::db::{Store, Workspace};
use crate::dispatch::{Progress, deliver, is_watched_event, read_progress, start_session};
use crate::error::ApiResult;
use crate::events::Subscription;
use crate::util::now_ms;

/// The wall clock is read at least this often. A sleep does not count the
/// time the host was suspended, so this is how late a fire time can be
/// reached after the host woke: well inside the grace of a run.
const MAX_SLEEP_MS: i64 = 30_000;
/// The longest pause between tries while the schedules cannot be read or written.
const MAX_BACKOFF_SECS: u64 = 60;
/// Events of a run session are read after this quiet time, once.
const CHECK_DELAY: Duration = Duration::from_millis(150);
/// How long an interrupted run's task may still arrive after its node
/// is back: an agent takes this long to start at the very most.
const DELIVERY_WAIT: Duration = Duration::from_secs(30);

/// What is known of an interrupted run's task that is not in its session.
#[derive(Clone, Copy, PartialEq)]
enum Delivery {
    /// The session was not read since the Gateway started.
    Unread,
    /// It may still be on its way.
    Awaited,
    /// The wait is over: it is lost.
    Lost,
}

struct Runtime {
    /// Wakes the timer to look at the schedules again (`arm`).
    arm: Notify,
    /// Runs with a check pending.
    checks: Mutex<HashSet<String>>,
    /// Runs an earlier Gateway left open: their task may never have arrived.
    interrupted: Mutex<HashMap<String, Delivery>>,
    _events: Mutex<Option<Subscription>>,
}

fn runtime(app: &App) -> Option<Arc<Runtime>> {
    app.slots.get::<Runtime>()
}

/// Look at the schedules again (the TS `arm()`); nothing before [`start`].
pub(crate) fn arm(app: &App) {
    if let Some(runtime) = runtime(app) {
        runtime.arm.notify_one();
    }
}

/// Start the scheduler (ticks, event subscription, proposal expiry).
pub fn start(app: &AppState) {
    let runtime = Arc::new(Runtime {
        arm: Notify::new(),
        checks: Mutex::new(HashSet::new()),
        interrupted: Mutex::new(HashMap::new()),
        _events: Mutex::new(None),
    });
    app.slots.set(runtime.clone());
    // Listeners run under the hub's lock: only hand the session on.
    let (sender, mut sessions) = mpsc::unbounded_channel::<String>();
    let subscription = app.events.subscribe_all(Arc::new(move |event| {
        if is_watched_event(event) {
            let _ = sender.send(event.session_id.clone());
        }
    }));
    *runtime
        ._events
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(subscription);

    settle_interrupted(app, &runtime);
    sweep(app);
    // The timer tries again, and says so, if this fails.
    let _ = tick(app);

    let timer = (app.clone(), runtime.clone());
    crate::sweeps::spawn("schedule timer", move || run_timer(timer.0, timer.1));
    let period = Duration::from_millis(app.config.proposal_ttl_ms.clamp(50, 30_000));
    let sweeper = app.clone();
    crate::sweeps::spawn("schedule cleanup", move || async move {
        let mut interval = tokio::time::interval_at(tokio::time::Instant::now() + period, period);
        loop {
            interval.tick().await;
            sweep(&sweeper);
        }
    });
    let follower = app.clone();
    tokio::spawn(async move {
        while let Some(session_id) = sessions.recv().await {
            let open = read(&follower, |ctx| {
                let mut statement = ctx.conn.prepare(&format!(
                    "SELECT id FROM schedule_runs WHERE session_id=? AND status IN {OPEN_RUNS}"
                ))?;
                let ids = statement.query_map([&session_id], |row| row.get::<_, String>(0))?;
                Ok(ids.collect::<rusqlite::Result<Vec<_>>>()?)
            });
            for id in open.unwrap_or_default() {
                schedule_check(&follower, &runtime, id);
            }
        }
    });
}

/// Settle what an earlier Gateway was doing when it stopped. A run without a
/// session never reached a node and fails now. The others are followed: their
/// node says how they stand once it is connected.
fn settle_interrupted(app: &AppState, runtime: &Runtime) {
    let settled = with(app, |ctx| {
        let open: Vec<(String, bool)> = {
            let mut statement = ctx.conn.prepare(&format!(
                "SELECT id, session_id IS NULL FROM schedule_runs WHERE status IN {OPEN_RUNS}"
            ))?;
            let rows = statement.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
            rows.collect::<rusqlite::Result<_>>()?
        };
        for (id, without_session) in open {
            if without_session {
                ctx.finish(
                    &id,
                    RunStatus::Failed,
                    "The Gateway stopped while it was starting the run",
                )?;
            } else {
                lock(&runtime.interrupted).insert(id, Delivery::Unread);
            }
        }
        Ok(())
    });
    if let Err(error) = settled {
        crate::log::warn_event(
            "schedule_failed",
            "schedules: could not settle interrupted runs",
        )
        .code(error.code)
        .emit();
    }
}

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn sweep(app: &AppState) {
    if let Err(error) = with(app, |ctx| ctx.sweep()) {
        crate::log::warn_event("schedule_failed", "schedule proposals: sweep failed")
            .code(error.code)
            .emit();
    }
}

/// Handle every schedule that is due now.
pub(super) fn tick(app: &AppState) -> ApiResult<()> {
    with(app, |ctx| ctx.tick(DEFAULT_GRACE_MS))
}

/// The update drain fence fenced since `since` (ms) was lifted: schedules
/// that fell due meanwhile run now, as if on time, then the timer looks again.
pub fn release_held(app: &AppState, since: i64) {
    let held = (now_ms() - since).max(0);
    if let Err(error) = with(app, |ctx| ctx.tick(DEFAULT_GRACE_MS.saturating_add(held))) {
        crate::log::warn_event(
            "schedule_failed",
            "schedules: after the update drain failed",
        )
        .code(error.code)
        .emit();
    }
    arm(app);
}

/// The earliest due schedule; none while the update drain fence is up
/// ([`release_held`] looks again).
pub(super) fn next_due(app: &AppState) -> ApiResult<Option<i64>> {
    read(app, |ctx| {
        if crate::updates::drain::fenced(ctx.conn)? {
            return Ok(None);
        }
        Ok(ctx.conn.query_row(
            "SELECT MIN(next_run_at) AS due FROM schedules WHERE status='active' AND next_run_at IS NOT NULL AND workspace_id NOT IN (SELECT workspace_id FROM workspace_removals WHERE status='checking')",
            [],
            |row| row.get::<_, Option<i64>>(0),
        )?)
    })
}

async fn run_timer(app: AppState, runtime: Arc<Runtime>) {
    timer_loop(&runtime.arm, now_ms, || next_due(&app), || tick(&app)).await;
}

/// Sleep until the earliest due schedule or until the schedules change, then
/// handle what is due. While that fails, try again after a pause that grows
/// to [`MAX_BACKOFF_SECS`], and log only that it began and ended.
pub(super) async fn timer_loop(
    arm: &Notify,
    now: impl Fn() -> i64,
    mut next_due: impl FnMut() -> ApiResult<Option<i64>>,
    mut tick: impl FnMut() -> ApiResult<()>,
) {
    let mut failures = 0u32;
    loop {
        let result = match next_due() {
            Ok(None) => {
                arm.notified().await;
                continue;
            }
            Ok(Some(due)) => {
                tokio::select! {
                    () = arm.notified() => continue,
                    () = sleep_until_wall(due, &now) => {}
                }
                tick()
            }
            Err(error) => Err(error),
        };
        match result {
            Ok(()) => {
                if failures > 0 {
                    crate::log::warn_event("schedule_recovered", "schedules: working again").emit();
                }
                failures = 0;
            }
            Err(error) => {
                if failures == 0 {
                    crate::log::warn_event(
                        "schedule_failed",
                        "schedules: cannot handle due times; trying again",
                    )
                    .code(error.code)
                    .emit();
                }
                // A change of the schedules does not cut this pause short:
                // the failed tick itself asks for one.
                let pause = (1u64 << failures.min(6)).min(MAX_BACKOFF_SECS);
                failures = failures.saturating_add(1);
                tokio::time::sleep(Duration::from_secs(pause)).await;
            }
        }
    }
}

/// Wait until the wall clock reaches `due`.
async fn sleep_until_wall(due: i64, now: &impl Fn() -> i64) {
    loop {
        let left = due - now();
        if left <= 0 {
            return;
        }
        tokio::time::sleep(Duration::from_millis(left.min(MAX_SLEEP_MS) as u64)).await;
    }
}

/// What a run's message records of who proposed its schedule, and the trust
/// its context starts at (the trust level the model's request shows): a
/// schedule of the user's is the user's clean context, relayed by the
/// Gateway; one a pot proposed is the pot's, at the trust of that context
/// when it proposed.
pub(super) fn run_details(schedule: &Schedule, run_id: &str) -> serde_json::Value {
    let mut details = json!({
        "scheduleId": schedule.id,
        "runId": run_id,
        "title": schedule.spec.title,
        "trust": schedule.run_trust(),
    });
    match &schedule.proposer {
        None => {
            details["origin"] = json!(InputOrigin::System);
            details["proposedBy"] = json!("user");
        }
        Some(proposer) => {
            details["origin"] = json!(InputOrigin::Pot);
            details["proposedBy"] = json!("pot");
            if let Some(pot) = &proposer.pot {
                details["potId"] = json!(pot);
            }
        }
    }
    details
}

/// Start a run's session on its node and deliver the prompt.
pub(super) async fn dispatch(app: AppState, schedule: Schedule, run: Run, workspace: Workspace) {
    let owner = schedule.owner_user.clone();
    let outcome: Result<(), String> = async {
        with(&app, |ctx| ctx.require_capability(&schedule)).map_err(|error| error.message)?;
        // Failed before a session exists, so each due run costs nothing.
        if let Some(model) = &schedule.spec.model
            && app.models().removed_sign_in(&model.provider)
        {
            return Err(REMOVED_SIGN_IN_MESSAGE.to_owned());
        }
        let session = start_session(&app, &workspace, &owner, &schedule.spec.title, None, None)
            .await
            .map_err(|failure| failure.0)?;
        with(&app, |ctx| {
            ctx.conn.execute(
                "UPDATE schedule_runs SET session_id=? WHERE id=?",
                rusqlite::params![session.id, run.id],
            )?;
            ctx.require_capability(&schedule)
        })
        .map_err(|error| error.message)?;
        let mut message = json!({
            "customType": "scheduled-run",
            "content": run_message(&schedule, &run),
            "details": run_details(&schedule, &run.id),
        });
        if let Some(model) = &schedule.spec.model {
            message["model"] = json!(model);
        }
        if let Some(thinking) = schedule.spec.thinking.as_ref().filter(|t| !t.is_empty()) {
            message["thinking"] = json!(thinking);
        }
        deliver(&app, &session, &owner, message)
            .await
            .map_err(|failure| failure.0)?;
        app.schedules_changed(&owner);
        Ok(())
    }
    .await;
    if let Err(message) = outcome {
        let failed = with(&app, |ctx| {
            ctx.finish(
                &run.id,
                RunStatus::Failed,
                &format!("Could not start the run: {message}"),
            )
        });
        if let Err(error) = failed {
            crate::log::warn_event(
                "schedule_failed",
                format!("scheduled run {}: could not record its failure", run.id),
            )
            .id("run", &run.id)
            .code(error.code)
            .emit();
        }
    }
}

/// Read a run's session again shortly, once however many events come.
fn schedule_check(app: &AppState, runtime: &Arc<Runtime>, id: String) {
    {
        let mut checks = runtime
            .checks
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if !checks.insert(id.clone()) {
            return;
        }
    }
    let app = app.clone();
    let runtime = runtime.clone();
    tokio::spawn(async move {
        tokio::time::sleep(CHECK_DELAY).await;
        runtime
            .checks
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .remove(&id);
        if let Err(code) = check(&app, &id).await {
            crate::log::warn_event(
                "scheduled_check_failed",
                format!("scheduled run {id}: check failed"),
            )
            .id("run", &id)
            .code(&code)
            .emit();
        }
    });
}

/// Whether an interrupted run's task, not in its new session, is known to
/// be lost: the first such read only starts the wait for a delivery that may
/// still be on its way.
fn lost_before_delivery(app: &AppState, id: &str) -> bool {
    let Some(runtime) = runtime(app) else {
        return false;
    };
    match lock(&runtime.interrupted).get_mut(id) {
        None | Some(Delivery::Awaited) => return false,
        Some(Delivery::Lost) => return true,
        Some(state) => *state = Delivery::Awaited,
    }
    let app = app.clone();
    let id = id.to_owned();
    tokio::spawn(async move {
        tokio::time::sleep(DELIVERY_WAIT).await;
        if let Some(runtime) = self::runtime(&app) {
            lock(&runtime.interrupted).insert(id.clone(), Delivery::Lost);
            schedule_check(&app, &runtime, id);
        }
    });
    false
}

/// Where a run's session stands: finished, failed or waiting for the user.
pub(super) async fn check(app: &AppState, id: &str) -> Result<(), String> {
    let found = read(app, |ctx| {
        let Some(run) = ctx.run_row(id)? else {
            return Ok(None);
        };
        if !run.status.is_open() {
            return Ok(None);
        }
        let Some(session_id) = run.session_id.clone() else {
            return Ok(None);
        };
        let session = ctx.conn.get_session(&session_id)?;
        Ok(Some((run, session)))
    })
    .map_err(|error| error.code)?;
    let Some((run, session)) = found else {
        return Ok(());
    };
    let progress = read_progress(
        app,
        &session,
        &run.owner_user,
        run.started_at.unwrap_or(run.created_at),
        |message| {
            message
                .get("details")
                .and_then(|details| details.get("runId"))
                .and_then(Value::as_str)
                == Some(run.id.as_str())
        },
    )
    .await
    .map_err(|_| "node_request_failed".to_owned())?;
    let lost = progress == Progress::Queued && lost_before_delivery(app, id);
    let outcome: ApiResult<()> = with(app, |ctx| match progress {
        Progress::Queued if lost => ctx.finish(
            id,
            RunStatus::Failed,
            "The Gateway stopped before the task reached the agent",
        ),
        Progress::Dropped => ctx.finish(
            id,
            RunStatus::Failed,
            "The agent stopped before it took the task",
        ),
        Progress::Waiting(_) => {
            if run.status != RunStatus::WaitingInput {
                ctx.set_run_status(&run, RunStatus::WaitingInput)?;
            }
            Ok(())
        }
        Progress::Working => {
            if run.status == RunStatus::WaitingInput {
                ctx.set_run_status(&run, RunStatus::Running)?;
            }
            Ok(())
        }
        Progress::Over {
            status,
            failure_reason,
            answer,
        } => {
            if status == "succeeded" && !answer.is_empty() {
                ctx.finish(id, RunStatus::Completed, &answer)
            } else if status == "succeeded" {
                ctx.finish(
                    id,
                    RunStatus::Failed,
                    "The run ended without a final answer",
                )
            } else {
                let reason = failure_reason
                    .filter(|reason| !reason.is_empty())
                    .map(|reason| format!(": {reason}"))
                    .unwrap_or_default();
                let last = if answer.is_empty() {
                    String::new()
                } else {
                    format!("\n\nLast answer: {answer}")
                };
                ctx.finish(
                    id,
                    RunStatus::Failed,
                    &format!("The run {status}{reason}{last}"),
                )
            }
        }
        Progress::Unknown | Progress::Queued => Ok(()),
        Progress::Gone => Err(crate::schedules::ApiError::not_found("Session not found")),
    });
    outcome.map_err(|error| error.message)
}
