//! The gateway's features around sessions: device pairing here, and the
//! hooks the core calls into the assistant's memory, schedules and push
//! notifications (their own modules).

use axum::Router;
use axum::extract::{Extension, Path, State};
use axum::http::{HeaderValue, Method, header};
use axum::middleware::Next;
use axum::response::Response;
use axum::routing::{delete, get};
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{Value, json};

use crate::app::{App, AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult, json_response};
use crate::http::{no_content, ok};
use crate::routes::Handled;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/devices", get(list_devices).post(pair_device))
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

/// The routes of the TS gateway's device, memory and model-backend scopes, whose
/// replies (authentication failures included) are never cached.
fn no_store_route(method: &Method, path: &str) -> bool {
    let segments: Vec<&str> = path.trim_start_matches('/').split('/').collect();
    let one = |s: &str| !s.is_empty();
    match (method.as_str(), segments.as_slice()) {
        (
            _,
            [
                "api",
                "calendar"
                | "pots"
                | "threads"
                | "model-approvals"
                | "activity"
                | "pot-works"
                | "observation-notifications"
                | "handovers",
                ..,
            ],
        ) => true,
        // Checkpoint manifests and file previews contain private workspace data;
        // deny caching for authentication/stale/invalid responses as well.
        (_, ["api", "sessions", id, "checkpoints", ..]) => one(id),
        ("GET", ["api", "sessions", id, "environment"]) => one(id),
        ("GET" | "POST", ["api", "devices"]) => true,
        (_, ["api", "updates", ..]) => true,
        // A rotated device token is shown once.
        ("POST", ["api", "device", "rotate"]) => true,
        ("DELETE", ["api", "devices", id]) => one(id),
        ("GET" | "POST", ["api", "providers"]) => true,
        ("GET", ["api", "providers", "presets"]) => true,
        ("POST", ["api", "providers", "discover" | "test"]) => true,
        ("PUT" | "DELETE", ["api", "providers", id]) => one(id),
        ("POST", ["api", "provider-auth", "sessions"]) => true,
        ("GET" | "DELETE", ["api", "provider-auth", "sessions", id]) => one(id),
        ("POST", ["api", "provider-auth", "sessions", id, "input"]) => one(id),
        ("GET", ["api", "memory"]) => true,
        ("GET", ["api", "memory", "entries", id, "history"]) => one(id),
        ("POST", ["api", "memory", "proposals", id, "approve" | "reject"]) => one(id),
        ("POST", ["api", "memory", "entries", id, "forget" | "restore"]) => one(id),
        // A project deletion's preview lists memory entries.
        ("GET" | "POST", ["api", "workspaces", id, "deletion"]) => one(id),
        _ => false,
    }
}

/// Adds `cache-control: no-store` to the replies of [`no_store_route`]s.
pub async fn no_store(request: axum::extract::Request, next: Next) -> Response {
    let cached = !no_store_route(request.method(), request.uri().path());
    let mut response = next.run(request).await;
    if !cached {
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

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PairBody {
    name: String,
}

async fn pair_device(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> Handled {
    let user = owner(&identity)?;
    let PairBody { name } = body.parse()?;
    let name = name.trim_matches(pirc_config::text::is_space);
    if !(1..=100).contains(&name.encode_utf16().count()) {
        return Err(ApiError::invalid_input().into());
    }
    let (device, token) = app.devices.create(user, name)?;
    Ok(json_response(
        201,
        &json!({ "device": device, "token": token }),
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
    crate::pots::observe::start(app);
    crate::updates::start(app);
    Ok(())
}
