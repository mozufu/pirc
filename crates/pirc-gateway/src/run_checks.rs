//! Verification checks (P79): the commands an owner declares for a project,
//! run by the node after a run ended `succeeded`.
//!
//! The Gateway keeps the declaration (`workspace_checks`, per project, so every
//! session of it uses the same checks) and the rounds (`run_check_rounds`).
//! Nothing here is derived from what a model said or from commands an agent
//! ran by itself: a run is `verified` only when the node ran the declared
//! commands and every one exited 0.
//!
//! - `GET`/`PUT /api/workspaces/{id}/checks`: the declaration.
//! - `GET /api/sessions/{id}/checks[?runId=]`: the rounds of a run, newest
//!   first, with each check's output tail.
//! - `POST /api/sessions/{id}/checks` `{ runId? }`: check again, for the latest
//!   run of the session when it succeeded. No new agent run.
//! - `run.verification` in `GET /api/sessions/{id}/snapshot`, for a run that
//!   `succeeded` and has a round, in a compact form without output tails.
//!   With checks declared and no round it says why (`not_checked`, or
//!   `host_unsupported`). Absent means `unverified` (nothing declared) for a
//!   succeeded run, and "not applicable" for any other.
//!
//! A change reaches the app as a `run_checks_round` session event and the
//! `runChecks` hint (`{ type: "run_checks_changed", sessionId }`); the app reads
//! the snapshot or the rounds again. The node's end of a round is an ordinary
//! `run_checks` event ([`pirc_protocol::run_checks`]); the link protocol is
//! unchanged.

use std::collections::HashMap;
use std::sync::Mutex;
use std::time::Duration;

use axum::Router;
use axum::extract::{Extension, Path, State};
use axum::routing::get;
use pirc_protocol::run_checks::{CheckSpec, Report, VERSION, valid_timeout, validate};
use pirc_protocol::{HttpMethod, NodeHttpRequest};
use serde::Deserialize;
use serde_json::{Map, Value, json};

use crate::app::{App, AppState, ReqBody};
use crate::auth::Identity;
use crate::db::{Session, Store};
use crate::error::{ApiError, ApiResult};
use crate::http::ok;
use crate::routes::{self, Handled};
use crate::util::now_ms;

mod store;
mod verdict;

use store::{Ending, Round, Trigger};
use verdict::{Outcome, reason};

/// The kind of the session event that tells an open session a round changed.
pub const CHANGED_EVENT: &str = "run_checks_round";
/// How often rounds past their deadline are given up on.
const SWEEP: Duration = Duration::from_secs(30);
/// How long the Gateway waits for the node to record that a run succeeded
/// (the activity report can come a moment before the run's last write).
#[cfg(not(test))]
const RUN_SETTLE: [Duration; 5] = [
    Duration::from_millis(250),
    Duration::from_millis(500),
    Duration::from_secs(1),
    Duration::from_secs(2),
    Duration::from_secs(4),
];
#[cfg(test)]
const RUN_SETTLE: [Duration; 5] = [Duration::from_millis(1); 5];

pub fn routes() -> Router<AppState> {
    Router::new()
        .route(
            "/api/workspaces/{workspace_id}/checks",
            get(get_settings).put(put_settings),
        )
        .route(
            "/api/sessions/{id}/checks",
            get(list_rounds).post(check_again),
        )
}

// ---- the declaration -------------------------------------------------------

async fn get_settings(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(workspace_id): Path<String>,
) -> Handled {
    routes::require_workspace_visible(&app, &identity, &workspace_id)?;
    let conn = app.db.lock();
    conn.get_workspace(&workspace_id)?;
    Ok(ok(
        store::settings(&conn, &workspace_id, &identity.user)?.to_json()
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct PutBody {
    checks: Vec<CheckSpec>,
    #[serde(default)]
    timeout_seconds: Option<u32>,
    /// The revision the editor read (0 when nothing was declared).
    #[serde(default)]
    revision: Option<i64>,
}

async fn put_settings(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(workspace_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let body: PutBody = body.parse()?;
    routes::require_workspace_visible(&app, &identity, &workspace_id)?;
    let checks = validate(&body.checks)
        .map_err(|invalid| ApiError::new(400, "invalid_input", invalid.message()))?;
    let timeout = body
        .timeout_seconds
        .unwrap_or(pirc_protocol::run_checks::DEFAULT_TIMEOUT_SECONDS);
    if !valid_timeout(timeout) {
        return Err(ApiError::new(
            400,
            "invalid_input",
            pirc_protocol::run_checks::Invalid::Timeout.message(),
        )
        .into());
    }
    let settings = {
        let conn = app.db.lock();
        conn.get_workspace(&workspace_id)?;
        store::put_settings(
            &conn,
            &workspace_id,
            &identity.user,
            body.revision,
            &checks,
            timeout,
            now_ms(),
        )?
    };
    Ok(ok(settings.to_json()))
}

// ---- the rounds of a run ---------------------------------------------------

async fn list_rounds(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    uri: axum::http::Uri,
) -> Handled {
    let query = crate::app::query_map(&uri);
    if query.keys().any(|key| key != "runId") {
        return Err(ApiError::invalid_input().into());
    }
    let requested = match query.get("runId").map(Vec::as_slice) {
        None => None,
        Some([run]) if !run.is_empty() && run.chars().count() <= 100 => Some(run.clone()),
        Some(_) => return Err(ApiError::invalid_input().into()),
    };
    let claimed = app.claim(&identity, &session_id)?;
    let conn = app.db.lock();
    let run = match requested {
        Some(run) => Some(run),
        None => store::newest_run(&conn, &claimed.session.id)?,
    };
    let rounds = match &run {
        Some(run) => store::rounds_of(&conn, &claimed.session.id, run)?,
        None => Vec::new(),
    };
    let settings = store::settings(&conn, &claimed.session.workspace_id, &identity.user)?;
    let mut body = json!({
        "rounds": rounds.iter().map(|round| round.to_json(true)).collect::<Vec<_>>(),
        "settings": settings.to_json(),
    });
    if let Some(run) = run {
        body["runId"] = json!(run);
    }
    Ok(ok(body))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct AgainBody {
    #[serde(default)]
    run_id: Option<String>,
}

async fn check_again(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let again: AgainBody = match body.json() {
        None => AgainBody { run_id: None },
        Some(_) => body.parse()?,
    };
    let claimed = app.claim(&identity, &session_id)?;
    app.require_writable(&claimed.session)?;
    let round = begin(
        &app,
        &claimed.session.id,
        Trigger::Again,
        again.run_id.as_deref(),
    )
    .await?
    .ok_or_else(|| ApiError::new(409, "run_not_succeeded", NOT_SUCCEEDED))?;
    let status = if round.outcome == Outcome::Checking {
        202
    } else {
        200
    };
    Ok(crate::error::json_response(
        status,
        &json!({ "round": round.to_json(true) }),
    ))
}

const NOT_SUCCEEDED: &str = "Checks run only for the latest run, and only when it succeeded";

// ---- running a round -------------------------------------------------------

/// What the Gateway knows of a node's checks, by node and the time it
/// connected (a node that reconnects is asked again, so an update is seen).
#[derive(Default)]
struct Probes(Mutex<HashMap<String, (i64, bool)>>);

enum Probe {
    Supported,
    Unsupported,
    Unreachable,
}

/// Whether the node has checks: `GET /api/run-checks/capabilities`. A node
/// before the feature answers 404 (an unknown route), which is the whole
/// answer; an offline node or a refusal is not cached.
async fn probe(app: &AppState, node_id: &str, user: &str) -> Probe {
    let Some(node) = app.nodes.get(node_id) else {
        return Probe::Unreachable;
    };
    let probes = app.slots.get_or_init(Probes::default);
    if let Some((connected, supported)) = probes
        .0
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .get(node_id)
        .copied()
        && connected == node.connected_at
    {
        return if supported {
            Probe::Supported
        } else {
            Probe::Unsupported
        };
    }
    let answer = app
        .nodes
        .request(
            node_id,
            node_request(
                HttpMethod::Get,
                "/api/run-checks/capabilities".into(),
                user,
                None,
            ),
        )
        .await;
    let supported = match answer {
        Ok(response) if response.status == 200 => response
            .body
            .as_ref()
            .and_then(|body| body.get("version"))
            .and_then(Value::as_u64)
            .is_some_and(|version| version >= u64::from(VERSION)),
        Ok(response) if response.status == 404 => false,
        _ => return Probe::Unreachable,
    };
    probes
        .0
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .insert(node_id.to_owned(), (node.connected_at, supported));
    if supported {
        Probe::Supported
    } else {
        Probe::Unsupported
    }
}

fn node_request(
    method: HttpMethod,
    url: String,
    user: &str,
    payload: Option<Value>,
) -> NodeHttpRequest {
    NodeHttpRequest {
        method,
        url,
        user: user.to_owned(),
        payload,
        body_base64: None,
        content_type: None,
    }
}

fn session_url(remote: &str) -> String {
    format!(
        "/api/sessions/{}/run-checks",
        routes::urlencoding_component(remote)
    )
}

/// The session's latest run on its node: its id and whether it succeeded.
async fn latest_run(
    app: &AppState,
    node_id: &str,
    user: &str,
    remote: &str,
) -> ApiResult<Option<(String, String)>> {
    let response = app
        .nodes
        .request(
            node_id,
            node_request(HttpMethod::Get, session_url(remote), user, None),
        )
        .await?;
    if response.status != 200 {
        return Err(ApiError::new(
            502,
            "node_error",
            "The node could not tell the latest run",
        ));
    }
    let run = response.body.as_ref().and_then(|body| body.get("run"));
    Ok(run.and_then(|run| {
        Some((
            run.get("id")?.as_str()?.to_owned(),
            run.get("status")?.as_str()?.to_owned(),
        ))
    }))
}

fn is_open(status: &str) -> bool {
    matches!(status, "queued" | "running" | "waiting_input" | "stopping")
}

/// Start a round for the session's latest run. `Ok(None)` when there is
/// nothing to do: nothing is declared, the host has no checks, or the latest
/// run did not succeed (for a request to check again these are errors).
async fn begin(
    app: &AppState,
    session_id: &str,
    trigger: Trigger,
    expect_run: Option<&str>,
) -> ApiResult<Option<Round>> {
    let session = app.db.lock().get_session(session_id)?;
    let (Some(owner), Some(node_id), Some(remote)) = (
        session.owner_user.clone(),
        session.node_id.clone(),
        session.pi_session_id.clone(),
    ) else {
        return Err(ApiError::not_found("Session not found"));
    };
    let again = trigger == Trigger::Again;
    let settings = store::settings(&app.db.lock(), &session.workspace_id, &owner)?;
    if settings.checks.is_empty() {
        return if again {
            Err(ApiError::new(
                409,
                "no_checks_configured",
                "This project has no checks declared",
            ))
        } else {
            Ok(None)
        };
    }
    match probe(app, &node_id, &owner).await {
        Probe::Supported => {}
        Probe::Unsupported if again => {
            return Err(ApiError::new(
                409,
                "checks_unavailable",
                "Checks are not available on this host",
            ));
        }
        Probe::Unsupported => return Ok(None),
        Probe::Unreachable => return Err(crate::nodes::node_offline()),
    }
    let mut run = latest_run(app, &node_id, &owner, &remote).await?;
    if !again {
        // The node's activity report can come before the run's end is
        // recorded: look again for a moment.
        for wait in RUN_SETTLE {
            if !run.as_ref().is_some_and(|(_, status)| is_open(status)) {
                break;
            }
            tokio::time::sleep(wait).await;
            run = latest_run(app, &node_id, &owner, &remote).await?;
        }
    }
    let Some((run_id, status)) = run else {
        return Ok(None);
    };
    if status != "succeeded" || expect_run.is_some_and(|expected| expected != run_id) {
        return Ok(None);
    }
    let round = {
        let conn = app.db.lock();
        // An update that is draining waits for no new round.
        if again {
            crate::updates::drain::require_unfenced(&conn)?;
        }
        if again && store::has_open(&conn, &session.id)? {
            return Err(ApiError::new(
                409,
                "checks_running",
                "A round of checks is already running for this session",
            ));
        }
        store::open_round(&conn, &session.id, &run_id, trigger, &settings, now_ms())?
    };
    let Some(round) = round else {
        return Ok(None);
    };
    changed(app, &session, &round);
    let payload = json!({
        "roundId": round.id,
        "runId": round.run_id,
        "timeoutSeconds": round.timeout_seconds,
        "checks": round.checks,
    });
    let answer = app
        .nodes
        .request(
            &node_id,
            node_request(
                HttpMethod::Post,
                session_url(&remote),
                &owner,
                Some(payload),
            ),
        )
        .await;
    let refusal = match answer {
        Ok(response) if response.status == 202 => return Ok(Some(round)),
        Ok(response) if response.status == 409 => reason::REFUSED,
        Ok(_) => reason::NOT_RUN,
        // The node may have the request and only its answer was lost: these
        // two give way to a report of the round.
        Err(error) if error.status == 503 => reason::NODE_OFFLINE,
        Err(error) if !error.is_not_sent() => reason::NO_ANSWER,
        Err(_) => reason::NOT_RUN,
    };
    let ended = end(app, &round.id, &Ending::unknown(refusal));
    Ok(Some(ended.unwrap_or(round)))
}

/// End a round and tell the clients; the round as it is now, if it changed.
fn end(app: &App, round_id: &str, ending: &Ending) -> Option<Round> {
    let (round, session) = {
        let conn = app.db.lock();
        let round = store::finish_round(&conn, round_id, ending, now_ms()).ok()??;
        let session = conn.get_session(&round.session_id).ok()?;
        (round, session)
    };
    changed(app, &session, &round);
    Some(round)
}

/// Tell the owner's clients that a round of `session` changed.
fn changed(app: &App, session: &Session, round: &Round) {
    app.events.publish(
        &session.id,
        session.runner_epoch,
        CHANGED_EVENT,
        json!({
            "sessionId": session.id,
            "runId": round.run_id,
            "roundId": round.id,
            "outcome": round.outcome.as_str(),
        }),
    );
    if let Some(owner) = &session.owner_user {
        app.run_checks_changed(owner, &session.id);
    }
}

/// Hands the sessions whose run finished to the task that starts their round.
struct Runs(tokio::sync::mpsc::UnboundedSender<String>);

/// A run of `session_id` finished (the node's activity report): its round
/// starts when its checks are declared and it succeeded.
pub fn run_ended(app: &App, session_id: &str) {
    if let Some(runs) = app.slots.get::<Runs>() {
        let _ = runs.0.send(session_id.to_owned());
    }
}

/// The node reported the end of a round (a `run_checks` event of `session`).
pub fn on_report(app: &App, session: &Session, data: Option<Value>) {
    let Some(report) = data.and_then(|data| serde_json::from_value::<Report>(data).ok()) else {
        return;
    };
    let round = store::round(&app.db.lock(), &report.round_id);
    let Ok(Some(round)) = round else {
        return;
    };
    // Only the session's own round, for the run it was started for.
    if round.session_id != session.id || round.run_id != report.run_id {
        return;
    }
    // A round the node stopped has no result: it is `unknown` for the reason.
    if let Some(why) = report.cancelled {
        let why = match why {
            pirc_protocol::run_checks::Cancelled::Superseded => reason::SUPERSEDED,
            pirc_protocol::run_checks::Cancelled::Stopped => reason::STOPPED,
        };
        end(app, &round.id, &Ending::unknown(why));
        return;
    }
    let ending = match (report.error, verdict::accept(report.results, &round.checks)) {
        (None, Some(results)) => Ending {
            outcome: verdict::outcome(&results),
            reason: None,
            results,
        },
        _ => Ending::unknown(reason::NOT_RUN),
    };
    // What ran against another conversation's changes proves nothing of this
    // run, whichever way it came out.
    let ending = if report.workspace_changed && !ending.results.is_empty() {
        Ending {
            outcome: Outcome::Unverified,
            reason: Some(reason::WORKSPACE_CHANGED),
            ..ending
        }
    } else {
        ending
    };
    end(app, &round.id, &ending);
}

/// The link to `node_id` dropped: its rounds in flight end `unknown`.
pub fn node_lost(app: &App, node_id: &str) {
    let lost = store::lose_node(&app.db.lock(), node_id, now_ms());
    // The checks may go on at the node: an update's drain waits for them as
    // for a run.
    if lost.as_ref().is_ok_and(|rounds| !rounds.is_empty()) {
        crate::updates::drain::note_lost_runs(app);
    }
    notify_lost(app, lost);
}

fn notify_lost(app: &App, lost: ApiResult<Vec<(String, String)>>) {
    match lost {
        Ok(lost) => {
            for (round_id, session_id) in lost {
                let (round, session) = {
                    let conn = app.db.lock();
                    (
                        store::round(&conn, &round_id),
                        conn.get_session(&session_id),
                    )
                };
                if let (Ok(Some(round)), Ok(session)) = (round, session) {
                    changed(app, &session, &round);
                }
            }
        }
        Err(error) => crate::log::warn_event("run_checks_failed", "rounds of checks not closed")
            .code(error.code)
            .emit(),
    }
}

/// Give up on the rounds the last run of the Gateway left open, then start
/// the rounds of runs that end and give up on those past their deadline.
pub fn start(app: &AppState) {
    let lost = store::lose_all(&app.db.lock(), now_ms());
    notify_lost(app, lost);
    let (sender, mut ended) = tokio::sync::mpsc::unbounded_channel::<String>();
    app.slots.set(std::sync::Arc::new(Runs(sender)));
    let starter = app.clone();
    tokio::spawn(async move {
        while let Some(session_id) = ended.recv().await {
            let app = starter.clone();
            // Each run's round waits for its own run to settle on the node.
            tokio::spawn(async move {
                if let Err(error) = begin(&app, &session_id, Trigger::RunEnded, None).await {
                    // A node that went away is the ordinary reason: the run has
                    // no round, and the owner can check again.
                    crate::log::info_event(
                        "run_checks_skipped",
                        format!("checks for a run of {session_id} not started"),
                    )
                    .id("session", session_id)
                    .code(error.code)
                    .emit();
                }
            });
        }
    });
    let app = app.clone();
    crate::sweeps::spawn("run checks", move || async move {
        let mut interval = tokio::time::interval(SWEEP);
        loop {
            interval.tick().await;
            let expired = store::expire(&app.db.lock(), now_ms());
            notify_lost(&app, expired);
        }
    });
}

/// `run.verification` of a snapshot: the verification of the latest run
/// when it succeeded, and nothing for any other run.
pub async fn attach(app: &AppState, session: &Session, body: &mut Map<String, Value>) {
    let Some(Value::Object(run)) = body.get_mut("run") else {
        return;
    };
    run.remove("verification");
    if run.get("status").and_then(Value::as_str) != Some("succeeded") {
        return;
    }
    let Some(id) = run.get("id").and_then(Value::as_str).map(str::to_owned) else {
        return;
    };
    let (round, settings) = {
        let conn = app.db.lock();
        let round = store::newest(&conn, &session.id, &id);
        let settings = match &session.owner_user {
            Some(owner) => store::settings(&conn, &session.workspace_id, owner),
            None => Err(ApiError::not_found("Session not found")),
        };
        (round, settings)
    };
    let verification = match (round, settings) {
        (Ok(Some(round)), _) => round.to_json(false),
        // No round although checks are declared: say why, rather than leave a
        // run that was never checked to look the same as one with nothing
        // declared.
        (Ok(None), Ok(settings)) if !settings.checks.is_empty() => {
            let (Some(node_id), Some(owner)) = (&session.node_id, &session.owner_user) else {
                return;
            };
            let (outcome, why) = match probe(app, node_id, owner).await {
                Probe::Unsupported => (Outcome::Unknown, reason::HOST_UNSUPPORTED),
                Probe::Supported => (Outcome::Unverified, reason::NOT_CHECKED),
                Probe::Unreachable => return,
            };
            json!({
                "runId": id,
                "outcome": outcome.as_str(),
                "reason": why,
                "checks": settings.checks,
                "results": [],
            })
        }
        _ => return,
    };
    run.insert("verification".into(), verification);
}

#[cfg(test)]
mod tests;
