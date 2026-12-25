//! Work conversations that run the user's own, installed Claude Code
//! (`plans/claude-code.md`): the owner's switch
//! (`GET|PUT /api/claude-code`), each node's state
//! (`GET /api/claude-code/nodes/{nodeId}`) and who may start one.
//!
//! The switch is one flag, in `<stateDir>/backends/claude-code.json`, apart
//! from `settings.json`, which an older Gateway reads strictly. Nothing
//! about the user's account is stored: no path, account or credential. The
//! reference `claude-code/default` is never part of the model catalog, so
//! pots, schedules and delegated work, which take only catalog models,
//! cannot name it.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use axum::Router;
use axum::extract::{Extension, Path as UrlPath, State};
use axum::routing::get;
use pirc_protocol::claude_code::{NodeState, NodeStatus};
use pirc_protocol::{HttpMethod, NodeHttpRequest};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::app::{AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};

const FILE: &str = "claude-code.json";

/// The file, and the body of both switch routes.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Switch {
    enabled: bool,
}

/// Serializes changes of the switch.
static WRITES: Mutex<()> = Mutex::new(());

fn file(state_dir: &Path) -> PathBuf {
    state_dir.join("backends").join(FILE)
}

/// Off until the owner switches it on, and when the file is not one this
/// version reads.
pub fn enabled(state_dir: &Path) -> bool {
    let Ok(bytes) = fs::read(file(state_dir)) else {
        return false;
    };
    serde_json::from_slice::<Switch>(&bytes).is_ok_and(|switch| switch.enabled)
}

/// Save through a fresh 0600 temporary file and a rename.
fn write(state_dir: &Path, switch: Switch) -> std::io::Result<()> {
    let file = file(state_dir);
    let temporary = file.with_extension("json.tmp");
    let _ = fs::remove_file(&temporary);
    let result = (|| {
        let mut handle = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&temporary)?;
        handle.write_all(&serde_json::to_vec(&switch)?)?;
        handle.sync_all()?;
        fs::rename(&temporary, &file)
    })();
    let _ = fs::remove_file(&temporary);
    result
}

/// Whether a conversation of `mode` may run Claude Code now: the switch is
/// on, and it is a Work conversation.
pub fn require_admissible(app: &AppState, mode: &pirc_protocol::Mode) -> ApiResult<()> {
    if !enabled(&app.config.state_dir) {
        return Err(ApiError::new(
            409,
            "claude_code_disabled",
            "Run Claude Code is switched off",
        ));
    }
    if mode.pot || mode.full_assistant() {
        return Err(ApiError::new(
            409,
            "claude_code_work_only",
            "Claude Code runs Work conversations only",
        ));
    }
    Ok(())
}

/// Ask a node whether it can run Claude Code. A node without the route is
/// too old.
async fn node_status(app: &AppState, node_id: &str, user: &str) -> ApiResult<NodeStatus> {
    let remote = app
        .nodes
        .request(
            node_id,
            NodeHttpRequest {
                method: HttpMethod::Get,
                url: "/api/claude-code".into(),
                user: user.to_owned(),
                payload: None,
                body_base64: None,
                content_type: None,
            },
        )
        .await?;
    if remote.status == 404 {
        return Ok(NodeState::NodeTooOld.into());
    }
    let unreadable = || {
        ApiError::new(
            502,
            "claude_code_status_failed",
            "The node could not say whether it can run Claude Code",
        )
    };
    if remote.status != 200 {
        return Err(unreadable());
    }
    remote
        .body
        .and_then(|body| serde_json::from_value(body).ok())
        .ok_or_else(unreadable)
}

/// The node of a new Claude Code conversation must be ready for it.
pub async fn require_node(app: &AppState, node_id: &str, user: &str) -> ApiResult<()> {
    let message = match node_status(app, node_id, user).await?.state {
        NodeState::Ready => return Ok(()),
        NodeState::NodeTooOld => "Update this node to run Claude Code",
        NodeState::Unsupported => "Claude Code conversations are not supported on this node yet",
        NodeState::NotInstalled => "Install Claude Code on this node",
        NodeState::TooOld => "Update Claude Code on this node",
        NodeState::NotSignedIn => "Sign in to Claude Code on this node",
        NodeState::CouldNotCheck => "Claude Code could not be checked on this node",
    };
    Err(ApiError::new(409, "claude_code_node_unready", message))
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/claude-code", get(show).put(change))
        .route("/api/claude-code/nodes/{node_id}", get(node))
}

async fn show(State(app): State<AppState>) -> axum::Json<Value> {
    axum::Json(json!({ "enabled": enabled(&app.config.state_dir) }))
}

async fn change(
    State(app): State<AppState>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let switch: Switch = body.parse()?;
    let _writes = WRITES.lock().unwrap_or_else(PoisonError::into_inner);
    write(&app.config.state_dir, switch).map_err(|error| {
        crate::log::error_event("preferences_save_failed", format!("cannot save {FILE}"))
            .code(crate::log::io_code(&error))
            .emit();
        ApiError::new(500, "node_error", "Unable to save the setting")
    })?;
    Ok(axum::Json(json!(switch)))
}

async fn node(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    UrlPath(node_id): UrlPath<String>,
) -> ApiResult<axum::Json<Value>> {
    let status = node_status(&app, &node_id, &identity.user).await?;
    let mut body = json!(status);
    body["nodeId"] = json!(node_id);
    Ok(axum::Json(body))
}

#[cfg(test)]
mod tests;
