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

#[cfg(test)]
use std::fs;
use std::path::Path;

use axum::Router;
use axum::extract::{Extension, Path as UrlPath, State};
use axum::routing::get;
use pirc_protocol::claude_code::{NodeState, NodeStatus};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::app::{AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::external::{read_switch, write_switch};

const FILE: &str = "claude-code.json";

/// The file, and the body of both switch routes.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Switch {
    enabled: bool,
}

/// Off until the owner switches it on, and when the file is not one this
/// version reads.
pub fn enabled(state_dir: &Path) -> bool {
    read_switch::<Switch>(state_dir, FILE).is_some_and(|switch| switch.enabled)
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

/// Ask a node whether it can run Claude Code.
async fn node_status(app: &AppState, node_id: &str, user: &str) -> ApiResult<NodeStatus> {
    crate::external::node_status(
        app,
        node_id,
        user,
        "/api/claude-code",
        "claude_code_status_failed",
        "Claude Code",
    )
    .await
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
    write_switch(&app.config.state_dir, FILE, &switch)?;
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
