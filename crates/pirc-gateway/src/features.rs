//! The gateway's features around sessions: the paired devices here, and the
//! hooks the core calls into the assistant's memory, schedules and push
//! notifications (their own modules).

use axum::Router;
use axum::extract::{Extension, Path, State};
use axum::http::{HeaderValue, header};
use axum::middleware::Next;
use axum::response::Response;
use axum::routing::{delete, get};
use rusqlite::Connection;
use serde_json::{Value, json};

use crate::app::{App, AppState};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::http::{no_content, ok};
use crate::routes::Handled;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/devices", get(list_devices))
        .route("/api/devices/{id}", delete(revoke_device))
        .merge(crate::memory::routes())
        .merge(crate::schedules::routes())
        .merge(crate::calendar::routes())
        .merge(crate::pots::api::routes())
        .merge(crate::pots::command_domains::routes())
        .merge(crate::clients::routes())
        .merge(crate::images::routes())
        .merge(crate::me::routes())
        .merge(crate::push::routes())
        .merge(crate::updates::routes())
}

/// Adds `cache-control: no-store` to every answer of the API, refusals
/// included: they hold the account's private data, and a browser must not keep
/// them after the sign-in ends. What the app may keep it saves itself
/// (`plans/client.md`, "Cached first paint").
pub async fn no_store(request: axum::extract::Request, next: Next) -> Response {
    let api = request.uri().path().starts_with("/api/");
    let mut response = next.run(request).await;
    if api {
        response
            .headers_mut()
            .insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    }
    response
}

/// Device management needs forward auth: a device token can neither mint
/// nor revoke tokens (the auth middleware refuses it; checked again here).
fn owner(identity: &Identity) -> ApiResult<&str> {
    if identity.device_id.is_some() && !identity.management_authorized {
        return Err(ApiError::new(
            403,
            "forbidden",
            "Device tokens cannot manage devices",
        ));
    }
    Ok(&identity.user)
}

async fn list_devices(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> Handled {
    let devices = app.devices.list(owner(&identity)?)?;
    // Revoked devices a node has not yet ended the terminals of: their rows
    // stay until the node answers (`device_revocations`).
    let pending = crate::device_revocations::pending(&app, &identity.user)?;
    Ok(ok(
        json!({ "devices": devices, "pendingRevocations": pending }),
    ))
}

async fn revoke_device(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> Handled {
    let user = owner(&identity)?;
    if id.encode_utf16().count() > 200 {
        return Err(ApiError::invalid_input().into());
    }
    app.devices.revoke(user, &id)?;
    app.hints.devices.notify(&user.to_owned());
    // Telling the nodes (to end the terminals it opened and release the
    // control it held) never delays the answer: a node that does not answer
    // is told by the retry (`start_retry`) or when it registers again.
    let app = app.clone();
    tokio::spawn(async move {
        crate::device_revocations::drain(&app, None, Some(&id)).await;
    });
    Ok(no_content())
}

impl App {
    /// Memory hints (`memory=1`) for `user`, after memory's own update.
    pub fn memory_changed(&self, user: &str) {
        crate::memory::changed(self, user);
        self.hints.memory.notify(&user.to_owned());
    }

    /// Forget what the assistant's memory learned from a deleted chat (in
    /// the deletion's transaction).
    pub fn forget_session_memory(
        &self,
        conn: &Connection,
        user: &str,
        session_id: &str,
    ) -> ApiResult<()> {
        crate::memory::forget_session(self, conn, user, session_id)
    }

    /// Confirmations the gateway asks for itself (schedule and calendar
    /// proposals, memory), shown with the node's interactions.
    pub fn pending_gateway_interactions(&self, session_id: &str, user: &str) -> Vec<Value> {
        let mut pending = crate::schedules::pending_interactions(self, session_id);
        pending.extend(crate::calendar::agent::pending_interactions(
            self, session_id,
        ));
        pending.extend(crate::memory::pending_interactions(self, session_id, user));
        pending
    }

    /// Byte offsets of a node's mirrored workspace-memory ledgers.
    pub fn mirror_watermarks(&self, node_id: &str) -> Value {
        crate::memory_records::watermarks(self, node_id)
    }

    /// Store a mirrored chunk; the ledger's new watermark.
    pub fn on_mirror(
        &self,
        node_id: &str,
        ledger_key: &str,
        offset: u64,
        end: u64,
        reset: bool,
        lines: &[Value],
    ) -> ApiResult<u64> {
        crate::memory_records::ingest(self, node_id, ledger_key, offset, end, reset, lines)
    }
}

/// Answer one of the gateway's own confirmations; `None` when the interaction
/// is the node's.
pub fn answer_gateway_interaction(
    app: &AppState,
    session_id: &str,
    interaction_id: &str,
    user: &str,
    client_id: &str,
    answer: Option<Value>,
) -> ApiResult<Option<Value>> {
    let confirmed =
        answer.as_ref().and_then(|answer| answer.get("confirmed")) == Some(&Value::Bool(true));
    // Answered already by another client, or the other way: the card says so.
    let answered_elsewhere = || -> ApiResult<()> {
        let earlier = crate::interaction_answers::find(&app.db.lock(), session_id, interaction_id)?;
        match earlier {
            Some(earlier)
                if earlier["answeredBy"] != client_id || earlier["confirmed"] != confirmed =>
            {
                Err(ApiError::new(
                    409,
                    "stale_interaction",
                    "The question was answered already",
                ))
            }
            _ => Ok(()),
        }
    };
    answered_elsewhere()?;
    let waiting = app
        .pending_gateway_interactions(session_id, user)
        .into_iter()
        .find(|row| row["id"] == interaction_id);
    let answered = answer_proposal(app, session_id, interaction_id, user, answer);
    let Ok(Some(_)) = &answered else {
        // Another answer may have got there while this one was on its way.
        answered_elsewhere()?;
        return answered;
    };
    if let Some(waiting) = waiting {
        use crate::db::Store as _;
        let conn = app.db.lock();
        let title = waiting["request"]["title"].as_str().unwrap_or_default();
        crate::interaction_answers::record(
            &conn,
            session_id,
            interaction_id,
            title,
            client_id,
            confirmed,
        )?;
        let session = conn.get_session(session_id)?;
        if let Some(row) = crate::interaction_answers::find(&conn, session_id, interaction_id)? {
            app.events.publish(
                session_id,
                session.runner_epoch,
                "interaction_answered",
                json!({
                    "interactionId": interaction_id,
                    "interactionEpoch": 0,
                    "status": "answered",
                    "answeredBy": row["answeredBy"],
                    "resolvedAt": row["resolvedAt"],
                    "confirmed": row["confirmed"],
                }),
            );
        }
    }
    answered
}

fn answer_proposal(
    app: &AppState,
    session_id: &str,
    interaction_id: &str,
    user: &str,
    answer: Option<Value>,
) -> ApiResult<Option<Value>> {
    if let Some(answered) =
        crate::memory::answer(app, session_id, interaction_id, user, answer.as_ref())?
    {
        app.memory_changed(user);
        return Ok(Some(answered));
    }
    if let Some(answered) =
        crate::schedules::answer(app, session_id, interaction_id, user, answer.as_ref())?
    {
        return Ok(Some(answered));
    }
    crate::calendar::agent::answer(app, session_id, interaction_id, user, answer.as_ref())
}

/// Start the features' background work; fails on unusable push keys.
pub fn start(app: &AppState) -> Result<(), String> {
    crate::push::start(app)?;
    crate::pots::questions::start(app);
    crate::schedules::start(app);
    crate::calendar::reminders::start(app);
    // Runs that were in flight while the Gateway was down lost their tool
    // events: pot contexts with a wake in flight fail closed before any
    // request is served, and pot work still running when its node registers
    // (plans/security.md, Step 3).
    let owners = crate::pots::trust::gateway_started(&app.db.lock())
        .map_err(|error| format!("pot trust after a restart: {}", error.message))?;
    for owner in owners {
        app.pots_changed(&owner);
    }
    crate::pots::runtime::start(app);
    crate::pots::activity::start(app);
    crate::trash::start(app);
    crate::workspace_removal::start(app);
    crate::chat_files::start(app);
    crate::pots::observe::start(app);
    crate::updates::start(app);
    Ok(())
}
