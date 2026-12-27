//! Verification checks after a run (P79): the Gateway sends a round of the
//! owner's declared commands for a run that ended `succeeded`, the node has
//! the session's agent run them and reports the round when it ends.
//!
//! - `GET /api/run-checks/capabilities`: `{ version, maxChecks }`. A node
//!   before this feature has no such route, which is how the Gateway tells
//!   that checks are not available on a host.
//! - `GET /api/sessions/:id/run-checks`: `{ run }`, the session's latest run
//!   (`id`, `status`, `endedAt`) or `null`: what the Gateway reads when a run
//!   has ended, to name the run a round belongs to.
//! - `POST /api/sessions/:id/run-checks` `{ roundId, runId, timeoutSeconds,
//!   checks }`: answers `202` at once. The node runs the round only when `runId`
//!   is the session's latest run and it ended `succeeded` (`409 conflict`
//!   otherwise), and one round at a time for a session (`409 conflict`).
//!
//! The commands never run in the node itself. They go to the session's agent
//! (started if it is not running), which is inside the session's OS sandbox, so
//! they get that sandbox's workspace, paths, network scope and environment and
//! no way around them. The agent redacts secrets from the output tail before
//! it leaves the sandbox ([`pirc_agent::features::run_checks`]).
//!
//! The round's end is a session event of kind
//! [`pirc_protocol::run_checks::EVENT`] with a
//! [`pirc_protocol::run_checks::Report`]: an ordinary `event` frame, so the link
//! protocol is unchanged. Events are not replayed after a reconnect, so the
//! node sends each session's last report again when it registers; the Gateway
//! takes it for a round it gave up on and ignores it otherwise.

use pirc_protocol::run_checks::{
    Cancelled, CheckResult, CheckSpec, EVENT, MAX_CHECKS, Report, VERSION, valid_timeout, validate,
};
use serde::Deserialize;
use serde_json::{Map, Value, json};

use crate::error::{ApiError, ApiResult};
use crate::router::{Request, Response};
use crate::services::Node;
use crate::store::{RunStatus, Store};

/// The most characters of an agent's or the node's error a report carries.
const ERROR_MAX_CHARS: usize = 300;

pub async fn capabilities(_node: Node, _request: Request) -> ApiResult<Response> {
    Ok(Response::json(
        json!({ "version": VERSION, "maxChecks": MAX_CHECKS }),
    ))
}

pub async fn latest(node: Node, request: Request) -> ApiResult<Response> {
    let session = crate::app::claim(&node, &request)?;
    let run = node.db.lock().latest_run(&session.id)?;
    let run = run.map(|run| json!({ "id": run.id, "status": run.status, "endedAt": run.ended_at }));
    Ok(Response::json(json!({ "run": run })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Start {
    round_id: String,
    run_id: String,
    timeout_seconds: u32,
    checks: Vec<CheckSpec>,
}

fn id(text: &str) -> bool {
    (1..=100).contains(&text.chars().count()) && !text.chars().any(char::is_control)
}

pub async fn start(node: Node, request: Request) -> ApiResult<Response> {
    let session = crate::app::claim_mutable(&node, &request)?;
    let start: Start = request.parse_body()?;
    let checks = validate(&start.checks).map_err(|error| ApiError::bad_request(error.message()))?;
    if checks.is_empty() || !valid_timeout(start.timeout_seconds) || !id(&start.round_id) {
        return Err(ApiError::invalid_input());
    }
    // The node's own record decides whether the run succeeded.
    let latest = node.db.lock().latest_run(&session.id)?;
    match latest {
        Some(run) if run.id == start.run_id && run.status == RunStatus::Succeeded => {}
        _ => {
            return Err(ApiError::conflict(
                "Checks run only for the latest run, and only when it succeeded",
            ));
        }
    }
    let Some(guard) = node.runners.begin_checks(&session.id) else {
        return Err(ApiError::conflict(
            "A round of checks is already running for this session",
        ));
    };
    let round_id = start.round_id.clone();
    let session_id = session.id.clone();
    tokio::spawn(async move {
        let _guard = guard;
        let report = run(&node, &session_id, start, checks).await;
        let epoch = node
            .db
            .lock()
            .get_session(&session_id)
            .map_or(session.runner_epoch, |row| row.runner_epoch);
        let report = serde_json::to_value(&report).unwrap_or(Value::Null);
        node.runners.keep_report(&session_id, report.clone());
        node.events.publish(&session_id, epoch, EVENT, report);
    });
    Ok(Response::status(
        202,
        json!({ "accepted": true, "roundId": round_id }),
    ))
}

/// The round, from the agent's answer.
async fn run(node: &Node, session_id: &str, start: Start, checks: Vec<CheckSpec>) -> Report {
    let mut command = Map::new();
    command.insert("type".into(), json!("run_checks"));
    command.insert("checks".into(), json!(checks));
    command.insert("timeoutSeconds".into(), json!(start.timeout_seconds));
    let answer = node.runners.run_checks(session_id, command).await;
    let cancelled = node.runners.checks_cancelled(session_id);
    Report {
        workspace_changed: node.runners.checks_saw_changes(session_id),
        ..report_of(&start, &checks, answer, cancelled)
    }
}

/// The report for what came back. A round that was stopped has no result,
/// whatever the agent got to (or if it was lost with the stop).
fn report_of(
    start: &Start,
    checks: &[CheckSpec],
    answer: ApiResult<Map<String, Value>>,
    cancelled: Option<Cancelled>,
) -> Report {
    let report = |results, error: Option<String>| Report {
        round_id: start.round_id.clone(),
        run_id: start.run_id.clone(),
        results,
        error: error.map(|text| text.chars().take(ERROR_MAX_CHARS).collect()),
        cancelled: None,
        workspace_changed: false,
    };
    let stopped_agent = |response: &Map<String, Value>| {
        response.get("data").and_then(|data| data.get("cancelled")) == Some(&Value::Bool(true))
    };
    let response = match (&answer, cancelled) {
        (_, Some(why)) => {
            return Report {
                cancelled: Some(why),
                ..report(Vec::new(), None)
            };
        }
        (Ok(response), None) if stopped_agent(response) => {
            // The agent stopped it without the node having asked.
            return Report {
                cancelled: Some(Cancelled::Stopped),
                ..report(Vec::new(), None)
            };
        }
        (Ok(response), None) => response,
        (Err(error), None) => return report(Vec::new(), Some(error.message.clone())),
    };
    if response.get("success") != Some(&Value::Bool(true)) {
        let text = response
            .get("error")
            .and_then(Value::as_str)
            .unwrap_or("The agent refused the checks");
        return report(Vec::new(), Some(text.to_owned()));
    }
    match results(response, checks) {
        Some(results) => report(results, None),
        None => report(
            Vec::new(),
            Some("The agent's answer was not a result of every check".to_owned()),
        ),
    }
}

/// The agent's results when they answer exactly the declared checks, in
/// order; anything else is no result.
fn results(response: &Map<String, Value>, checks: &[CheckSpec]) -> Option<Vec<CheckResult>> {
    let results: Vec<CheckResult> =
        serde_json::from_value(response.get("data")?.get("results")?.clone()).ok()?;
    let same = results.len() == checks.len()
        && results
            .iter()
            .zip(checks)
            .all(|(result, check)| result.name == check.name && result.command == check.command);
    same.then_some(results)
}

#[cfg(test)]
mod tests;
