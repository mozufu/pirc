//! The update drain fence (M10 step 6a, step 6 item 4). The coordinator
//! (the updater) owns the plan; the Gateway obeys it. It polls the updater's
//! `status` and, while the plan approved through the Gateway is `draining`
//! or later, holds a fence row in its database: it starts no run (no
//! message, first message, pot wake, schedule or pot work) until the plan
//! ends. A message or first message is refused with a retryable `409
//! update_draining`; wakes and schedules stay queued and run once the fence
//! is lifted, a schedule that fell due meanwhile included.
//!
//! The Gateway reports to the updater: `idle` when a plan waits for **Update
//! when idle** and nothing runs, `drained` when it is fenced and nothing
//! runs. A run waiting for the owner's input has ended its reply and does not
//! hold the drain; the restart ends the question. A round of verification
//! checks under way holds it until it ends.
//!
//! Runs are known from what the nodes report, held in memory. So the
//! Gateway reports nothing for a while after it starts (the nodes reconnect
//! and report their runs) and after a node's link dropped while it had a run
//! (the run may go on there and show again when the link returns).
//!
//! When the owner chose **Stop at the next tool boundary** and the drain
//! runs past its limit, the Gateway asks each node with a run in progress
//! to stop that session's run once its running tool call ends, and asks
//! again every 30 seconds while runs remain. A node too old to know the
//! request answers 404; the updater then cancels when its grace ends.
//!
//! The fence is in the database, not in memory, so a Gateway started during
//! an update starts fenced. While the updater cannot be reached, or sends a
//! plan this Gateway cannot read, the fence stays. Without an updater
//! configured, nothing can end a plan, so a fence left over is lifted at
//! start.

use std::sync::{Mutex, Weak};
use std::time::{Duration, Instant};

use pirc_protocol::{HttpMethod, NodeHttpRequest, SessionRun};
use pirc_release_info::Timestamp;
use pirc_update_plan::socket::{Choice, Drain, Op, Overrun, Response};
use pirc_update_plan::{Consent, Plan, State as PlanState};
use rusqlite::{Connection, OptionalExtension, params};

use super::{holding, nodes_left};
use crate::app::{App, AppState};
use crate::error::{ApiError, ApiResult};
use crate::util::now_ms;

/// How often the updater is asked while a plan waits to drain or drains.
const FAST: Duration = Duration::from_secs(2);
/// How often otherwise.
const SLOW: Duration = Duration::from_secs(15);
/// Polls in a row with nothing in progress before the Gateway reports idle
/// or drained: a run handed to a node a moment ago may not show yet.
const IDLE_POLLS: u32 = 2;
/// A send that started this recently and has no outcome counts as a run in
/// progress, as do a pot wake delivered and a schedule run started this
/// recently: the node may not have reported the run yet.
const RECENT_MS: i64 = 60_000;
/// The same report is sent again after this long if the plan did not move.
const REPORT_AGAIN: Duration = Duration::from_secs(30);
/// Nothing is reported this long after the Gateway starts: the nodes
/// reconnect and report their runs.
const STARTUP_SETTLE: Duration = Duration::from_secs(30);
/// A node link that dropped while the node had a run counts as a run in
/// progress this long: the run may go on there.
const LINK_LOSS_MS: i64 = 5 * 60_000;

/// How often runs are asked again to stop at their next tool boundary
/// while a drain overruns its limit.
const BOUNDARY_AGAIN: Duration = Duration::from_secs(30);

/// When a node's link last dropped while it had a run in progress (ms);
/// `App::slots`.
#[derive(Default)]
pub struct LostRuns(Mutex<Option<i64>>);

/// A node's link dropped while it reported a run in progress.
pub fn note_lost_runs(app: &App) {
    let lost = app.slots.get_or_init(LostRuns::default);
    *lost
        .0
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(now_ms());
}

/// A run that keeps a node busy.
pub fn running(run: Option<SessionRun>) -> bool {
    matches!(
        run,
        Some(SessionRun::Queued | SessionRun::Running | SessionRun::Stopping)
    )
}

/// The fence: the draining plan and when it went up (ms).
pub fn fence(conn: &Connection) -> ApiResult<Option<(String, i64)>> {
    Ok(conn
        .query_row(
            "SELECT plan_id, since FROM update_drain_fence WHERE singleton=1",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .optional()?)
}

pub fn fenced(conn: &Connection) -> ApiResult<bool> {
    Ok(fence(conn)?.is_some())
}

/// Refuses to start a run while the fence is up: `409 update_draining`,
/// which the client sends again after the update.
pub fn require_unfenced(conn: &Connection) -> ApiResult<()> {
    if fenced(conn)? {
        return Err(ApiError::new(
            409,
            "update_draining",
            "pirc is updating; send this again when the update is over",
        ));
    }
    Ok(())
}

/// Puts the fence up for `plan`; a fence already up keeps its time, so the
/// schedules it held keep their grace.
fn put_up(conn: &Connection, plan: &str) -> ApiResult<()> {
    conn.execute(
        "INSERT INTO update_drain_fence(singleton,plan_id,since) VALUES(1,?1,?2)
         ON CONFLICT(singleton) DO UPDATE SET plan_id=excluded.plan_id",
        params![plan, now_ms()],
    )?;
    Ok(())
}

/// Lifts the fence and lets what it held go: the pots' queued wakes, and
/// schedules that fell due while it was up.
pub fn lift(app: &AppState, since: i64) -> ApiResult<()> {
    app.db
        .lock()
        .execute("DELETE FROM update_drain_fence", [])?;
    holding::seal(app, false);
    crate::log::info_event("update_drain_lifted", "update drain fence lifted").emit();
    crate::schedules::release_held(app, since);
    crate::pots::release_held(app);
    app.updates_changed();
    Ok(())
}

/// A state in which the Gateway holds the fence: from `draining` until the
/// plan is resumed, rolled back or ended.
fn fences(state: PlanState) -> bool {
    use PlanState::*;
    matches!(
        state,
        Draining
            | BackingUp
            | Swapping
            | Restarting
            | Migrating
            | AllHealthy
            | Committed
            | RollingBack
            | RecoveryRequired
    )
}

/// A run or a round of checks is in progress on a node, or a send that may
/// start a run has no outcome yet.
pub fn in_progress(app: &App) -> ApiResult<bool> {
    let running = app
        .activity
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .values()
        .flat_map(|sessions| sessions.values())
        .any(|activity| running(activity.run));
    let lost = app
        .slots
        .get::<LostRuns>()
        .and_then(|lost| {
            *lost
                .0
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner())
        })
        .is_some_and(|at| now_ms() - at < LINK_LOSS_MS);
    if running || lost {
        return Ok(true);
    }
    let recent = now_ms() - RECENT_MS;
    Ok(app.db.lock().query_row(
        "SELECT EXISTS(SELECT 1 FROM commands WHERE status='dispatched' AND updated_at>?1)
          OR EXISTS(SELECT 1 FROM pot_wakes WHERE state='delivering'
                    OR (state='delivered' AND COALESCE(delivered_at,created_at)>?1))
          OR EXISTS(SELECT 1 FROM schedule_runs WHERE status='running'
                    AND COALESCE(started_at,created_at)>?1)
          OR EXISTS(SELECT 1 FROM run_check_rounds WHERE outcome='checking')",
        [recent],
        |row| row.get(0),
    )?)
}

/// The nodes with a run in progress.
fn busy_nodes(app: &App) -> Vec<String> {
    let mut busy: Vec<String> = app
        .activity
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .iter()
        .filter(|(_, sessions)| sessions.values().any(|activity| running(activity.run)))
        .map(|(node, _)| node.clone())
        .collect();
    busy.sort();
    busy
}

/// What the watch remembers between polls.
struct Watch {
    /// When the watch started: nothing is reported for [`STARTUP_SETTLE`].
    started: Instant,
    /// Polls in a row that found nothing in progress.
    idle_polls: u32,
    /// The last report sent: plan, state and when.
    reported: Option<(String, PlanState, Instant)>,
    /// Why the last report was refused, kept until a report goes through or
    /// the plan moves, so a report refused every 30 seconds is logged once.
    refused: Option<String>,
    /// The last problem logged, so a lasting one is logged once.
    problem: Option<String>,
    /// When runs were last asked to stop at their next tool boundary, and
    /// for which plan.
    boundary_asked: Option<(String, Instant)>,
}

impl Default for Watch {
    fn default() -> Self {
        Self {
            started: Instant::now(),
            idle_polls: 0,
            reported: None,
            refused: None,
            problem: None,
            boundary_asked: None,
        }
    }
}

impl Watch {
    fn may_report(&self, plan: &str, state: PlanState) -> bool {
        match &self.reported {
            Some((id, reported, at)) if id == plan && *reported == state => {
                at.elapsed() >= REPORT_AGAIN
            }
            _ => true,
        }
    }

    fn may_ask_boundary(&self, plan: &str) -> bool {
        match &self.boundary_asked {
            Some((id, at)) if id == plan => at.elapsed() >= BOUNDARY_AGAIN,
            _ => true,
        }
    }

    /// Logs what went wrong in a poll (or that it went well again) only
    /// when that changed since the poll before.
    fn settle(&mut self, problem: Option<String>) {
        let problem = problem.or_else(|| self.refused.clone());
        if self.problem != problem {
            match &problem {
                Some(problem) => crate::log::warn_event(
                    "update_drain_problem",
                    format!("update drain: {problem}"),
                )
                .emit(),
                None => {
                    crate::log::info_event("update_drain_resumed", "update drain: working again")
                        .emit()
                }
            }
            self.problem = problem;
        }
    }
}

/// Wakes the watch at once: a plan was approved, so a drain may start.
#[derive(Default)]
pub struct Wake(tokio::sync::Notify);

pub fn wake(app: &App) {
    app.slots.get_or_init(Wake::default).0.notify_one();
}

/// Starts polling the updater, when one is configured.
pub fn start(app: &AppState) {
    holding::restore(app);
    if super::plan::socket_path(app).is_none() {
        // No updater can end the plan: a fence left over is lifted. (The
        // database lock is let go before `lift` takes it again.)
        let left = fence(&app.db.lock());
        match left {
            Ok(Some((plan, since))) => {
                crate::log::warn_event(
                    "update_drain_lifted",
                    format!("update drain fence of plan {plan} lifted: no updater is configured"),
                )
                .id("plan", plan)
                .emit();
                let _ = lift(app, since);
            }
            Ok(None) => {}
            Err(error) => crate::log::error_event("update_drain_problem", "update drain failed")
                .code(error.code)
                .emit(),
        }
        return;
    }
    // A Gateway started during an update takes no writes until the updater
    // says where the plan is.
    if !matches!(fence(&app.db.lock()), Ok(None)) {
        holding::seal(app, true);
    }
    let weak: Weak<App> = std::sync::Arc::downgrade(app);
    let woken = app.slots.get_or_init(Wake::default);
    crate::sweeps::spawn("update drain", move || async move {
        let mut watch = Watch::default();
        loop {
            let Some(app) = weak.upgrade() else { return };
            let busy = poll(&app, &mut watch).await;
            drop(app);
            tokio::select! {
                () = tokio::time::sleep(if busy { FAST } else { SLOW }) => {}
                () = woken.0.notified() => {}
            }
        }
    });
}

/// One look at the updater. True when a plan is on its way to draining or
/// the fence is up, so the next look comes soon.
async fn poll(app: &AppState, watch: &mut Watch) -> bool {
    let mut problem = None;
    let busy = look(app, watch, &mut problem).await;
    watch.settle(problem);
    busy
}

async fn look(app: &AppState, watch: &mut Watch, problem: &mut Option<String>) -> bool {
    let fence = match fence(&app.db.lock()) {
        Ok(fence) => fence,
        Err(error) => {
            *problem = Some(format!("the fence cannot be read: {}", error.message));
            return true;
        }
    };
    let status = match super::plan::ask_quietly(app, Op::Status {}).await {
        Ok(Response {
            status: Some(status),
            ..
        }) => status,
        Ok(_) => {
            *problem = Some("the updater sent no status".to_owned());
            return fence.is_some();
        }
        Err(refused) => {
            *problem = Some(refused);
            return fence.is_some();
        }
    };
    super::activity::record(app, status.last.as_ref(), crate::util::now_ms() / 1000);
    if let Some(version) =
        holding::rolled_back_news(app, status.last.as_ref(), crate::util::now_ms() / 1000)
    {
        holding::notify_rollback(app, &version);
    }
    // Before the fence may lift: a held host stays held without it.
    if let Err(failed) = holding::apply_hosts(app, &status.hosts) {
        *problem = Some(failed);
    }
    holding::note(app, |seen| {
        seen.restarts_node = status.restarts.iter().any(|role| role == "node");
        seen.root = status.root.clone();
    });
    if status.accepts.iter().any(|request| request == "activity")
        && let Err(refused) = super::plan::ask_quietly(
            app,
            Op::Activity {
                busy: busy_nodes(app),
            },
        )
        .await
    {
        *problem = Some(refused);
    }
    let active = match status.active {
        None => None,
        Some(view) => match Plan::from_value(view.plan) {
            Ok(plan) => Some((plan, view.state, view.consent, view.drain)),
            Err(unread) => {
                // A plan this Gateway cannot read: the fence stays as it is.
                *problem = Some(format!("the updater's active plan: {unread}"));
                return fence.is_some();
            }
        },
    }
    // Only a plan approved through the Gateway drains it; a plan run by
    // hand never does.
    .filter(|(plan, ..)| plan.consent == Consent::BoundGrant);
    // A plan run by hand is not waited out, and takes its backup while the
    // services run.
    holding::seal(
        app,
        active
            .as_ref()
            .is_some_and(|(_, state, ..)| holding::takes_no_writes(*state)),
    );
    let fenced = match (&active, &fence) {
        (Some((plan, state, ..)), _) if fences(*state) => {
            if fence.as_ref().is_none_or(|(id, _)| *id != plan.id) {
                if let Err(error) = put_up(&app.db.lock(), &plan.id) {
                    *problem = Some(format!("the fence cannot be put up: {}", error.message));
                    return true;
                }
                crate::log::info_event(
                    "update_drain_started",
                    format!("update drain fence up for plan {}", plan.id),
                )
                .id("plan", &plan.id)
                .emit();
                // Only polls with the fence up count towards `drained`.
                watch.idle_polls = 0;
                app.updates_changed();
                return true;
            }
            true
        }
        (_, Some((_, since))) => {
            if let Err(error) = lift(app, *since) {
                *problem = Some(format!("the fence cannot be lifted: {}", error.message));
                return true;
            }
            false
        }
        _ => false,
    };
    match in_progress(app) {
        Ok(false) => watch.idle_polls = watch.idle_polls.saturating_add(1),
        Ok(true) => watch.idle_polls = 0,
        Err(error) => {
            watch.idle_polls = 0;
            *problem = Some(format!(
                "runs in progress cannot be read: {}",
                error.message
            ));
        }
    }
    let Some((plan, state, consent, drain)) = active else {
        holding::note(app, |seen| seen.waiting_for.clear());
        watch.refused = None;
        return fenced;
    };
    if watch
        .reported
        .as_ref()
        .is_some_and(|(id, reported, _)| *id != plan.id || *reported != state)
    {
        // The plan moved: an earlier refusal no longer stands.
        watch.refused = None;
    }
    let waits_for_idle = state == PlanState::WaitingIdle
        || (state == PlanState::Consented
            && consent
                .as_ref()
                .is_some_and(|consent| consent.choice == Choice::WhenIdle));
    let report = if waits_for_idle {
        Some(Op::Idle {
            plan: plan.id.clone(),
        })
    } else if state == PlanState::Draining && fenced {
        Some(Op::Drained {
            plan: plan.id.clone(),
        })
    } else {
        None
    };
    // The hosts the update needs are looked for again where it starts: they
    // may have gone since the owner approved it.
    let missing = match report {
        Some(_) => match nodes_left::missing(app, &plan.to_version, Some(&plan.from_version)) {
            Ok(missing) => missing.nodes,
            Err(error) => {
                *problem = Some(format!("the nodes cannot be checked: {}", error.message));
                return true;
            }
        },
        None => Vec::new(),
    };
    if holding::seen(app).waiting_for != missing {
        holding::note(app, |seen| seen.waiting_for = missing.clone());
        app.updates_changed();
    }
    let report = report.filter(|_| missing.is_empty());
    if let Some(report) = report
        && watch.idle_polls >= IDLE_POLLS
        && watch.started.elapsed() >= STARTUP_SETTLE
        && watch.may_report(&plan.id, state)
    {
        watch.reported = Some((plan.id.clone(), state, Instant::now()));
        // The backup is taken as soon as the updater hears `drained`.
        let drained = matches!(report, Op::Drained { .. });
        if drained {
            holding::seal(app, true);
        }
        match super::plan::ask_quietly(app, report).await {
            Ok(_) => {
                watch.refused = None;
                app.updates_changed();
            }
            Err(refused) => {
                if drained {
                    holding::seal(app, false);
                }
                watch.refused = Some(refused);
            }
        }
    }
    if state == PlanState::Draining
        && fenced
        && consent
            .as_ref()
            .is_some_and(|consent| consent.overrun == Overrun::ToolBoundary)
        && drain.as_ref().is_some_and(past_limit)
        && watch.may_ask_boundary(&plan.id)
    {
        watch.boundary_asked = Some((plan.id.clone(), Instant::now()));
        stop_at_tool_boundary(app).await;
    }
    fenced || matches!(state, PlanState::Consented | PlanState::WaitingIdle)
}

/// The drain has run past the limit at which the owner's overrun choice
/// applies.
fn past_limit(drain: &Drain) -> bool {
    Timestamp::parse(&drain.limit).is_ok_and(|limit| limit.unix() <= now_ms().div_euclid(1000))
}

/// Asks the node of every session with a run in progress to stop that run
/// at its next tool boundary, in the name of the session's owner (the node
/// checks ownership as for every session request). Failures are logged
/// only: the next ask comes in 30 seconds, and the updater ends the drain
/// when its grace is over.
async fn stop_at_tool_boundary(app: &AppState) {
    let running: Vec<String> = app
        .activity
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .values()
        .flat_map(|sessions| sessions.iter())
        .filter(|(_, activity)| running(activity.run))
        .map(|(session, _)| session.clone())
        .collect();
    for session in running {
        let row = app.db.lock().query_row(
            "SELECT node_id, pi_session_id, owner_user FROM sessions WHERE id=?1",
            [&session],
            |row| {
                Ok((
                    row.get::<_, Option<String>>(0)?,
                    row.get::<_, Option<String>>(1)?,
                    row.get::<_, Option<String>>(2)?,
                ))
            },
        );
        let Ok((Some(node), Some(remote), Some(owner))) = row else {
            continue;
        };
        let request = NodeHttpRequest {
            method: HttpMethod::Post,
            url: format!(
                "/api/sessions/{}/stop-at-tool-boundary",
                crate::routes::urlencoding_component(&remote)
            ),
            user: owner,
            payload: None,
            body_base64: None,
            content_type: None,
        };
        match app.nodes.request(&node, request).await {
            Ok(response) if response.status < 400 || response.status == 404 => {}
            Ok(response) => crate::log::warn_event(
                "update_drain_problem",
                format!(
                    "update drain: session {session} was not asked to stop at a tool boundary ({})",
                    response.status
                ),
            )
            .id("session", session)
            .field("status", response.status)
            .emit(),
            Err(error) => crate::log::warn_event(
                "update_drain_problem",
                format!("update drain: session {session} was not asked to stop at a tool boundary"),
            )
            .id("session", session)
            .code(error.code)
            .emit(),
        }
    }
}

#[cfg(test)]
mod tests;
