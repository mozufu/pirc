//! Work conversations that run the user's own, installed Antigravity CLI
//! (`plans/antigravity.md`): the owner's switch (`GET|PUT
//! /api/antigravity`), each node's state
//! (`GET /api/antigravity/nodes/{nodeId}`) and who may start one.
//!
//! The switch is in `<stateDir>/backends/antigravity.json` with the version
//! of the notice the owner accepted; a newer notice turns it off until it is
//! accepted. Nothing about the user's account is stored.

use std::path::Path;

use axum::Router;
use axum::extract::{Extension, Path as UrlPath, State};
use axum::routing::get;
use pirc_protocol::antigravity::{NOTICE_VERSION, NodeState, NodeStatus};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::app::{AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::external::{node_status, read_switch, write_switch};

const FILE: &str = "antigravity.json";

/// The file, and the body of `PUT`. Switching on names the notice that was
/// shown and accepted.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Switch {
    enabled: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    notice_version: Option<u32>,
}

impl Switch {
    /// On, with the current notice accepted.
    fn on(self) -> bool {
        self.enabled && self.notice_version == Some(NOTICE_VERSION)
    }
}

/// Off until the owner switches it on with the current notice, and when the
/// file is not one this version reads.
pub fn enabled(state_dir: &Path) -> bool {
    read_switch::<Switch>(state_dir, FILE).is_some_and(Switch::on)
}

/// Whether a conversation of `mode` may run Antigravity now: the switch is
/// on, and it is a Work conversation.
pub fn require_admissible(app: &AppState, mode: &pirc_protocol::Mode) -> ApiResult<()> {
    if !enabled(&app.config.state_dir) {
        return Err(ApiError::new(
            409,
            "antigravity_disabled",
            "Run Antigravity is switched off",
        ));
    }
    if mode.pot || mode.full_assistant() {
        return Err(ApiError::new(
            409,
            "antigravity_work_only",
            "Antigravity runs Work conversations only",
        ));
    }
    Ok(())
}

async fn status(app: &AppState, node_id: &str, user: &str) -> ApiResult<NodeStatus> {
    node_status(
        app,
        node_id,
        user,
        "/api/antigravity",
        "antigravity_status_failed",
        "Antigravity",
    )
    .await
}

/// The node of a new Antigravity conversation must be ready for it.
pub async fn require_node(app: &AppState, node_id: &str, user: &str) -> ApiResult<()> {
    let message = match status(app, node_id, user).await?.state {
        NodeState::Ready => return Ok(()),
        NodeState::NodeTooOld => "Update this node to run Antigravity",
        NodeState::Unsupported => "Antigravity conversations are not supported on this node yet",
        NodeState::NotInstalled => "Install the Antigravity CLI on this node",
        NodeState::TooOld => "Update the Antigravity CLI on this node",
        NodeState::NotSignedIn => "Sign in to Antigravity on this node",
        NodeState::CouldNotCheck => "Antigravity could not be checked on this node",
    };
    Err(ApiError::new(409, "antigravity_node_unready", message))
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/antigravity", get(show).put(change))
        .route("/api/antigravity/nodes/{node_id}", get(node))
}

/// Whether it is on, and the version of the notice to accept.
async fn show(State(app): State<AppState>) -> axum::Json<Value> {
    axum::Json(json!({
        "enabled": enabled(&app.config.state_dir),
        "noticeVersion": NOTICE_VERSION,
    }))
}

async fn change(
    State(app): State<AppState>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let mut switch: Switch = body.parse()?;
    if switch.enabled && !switch.on() {
        return Err(ApiError::new(
            409,
            "antigravity_notice_required",
            "Accept the current notice to switch this on. If the app does not show it, update \
             the app.",
        ));
    }
    if !switch.enabled {
        switch.notice_version = None;
    }
    write_switch(&app.config.state_dir, FILE, &switch)?;
    Ok(axum::Json(json!({
        "enabled": switch.on(),
        "noticeVersion": NOTICE_VERSION,
    })))
}

async fn node(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    UrlPath(node_id): UrlPath<String>,
) -> ApiResult<axum::Json<Value>> {
    let status = status(&app, &node_id, &identity.user).await?;
    let mut body = json!(status);
    body["nodeId"] = json!(node_id);
    Ok(axum::Json(body))
}

#[cfg(test)]
mod tests;
