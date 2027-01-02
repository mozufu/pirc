//! Work without a project (P90). Each node that takes projects offers one
//! workspace for it, whose conversations each have a folder of their own
//! (`crates/pirc-node/src/standalone.rs`). `GET`/`PUT
//! /api/nodes/{nodeId}/standalone-work` shows and changes where the node
//! makes those folders; `POST /api/sessions/{id}/work-folder` makes one
//! again that was removed by hand. Announced as `features.standaloneWork`.
//! A node before the feature answers 409 `standalone_work_unsupported`.

use axum::extract::{Extension, Path, State};
use pirc_config::STANDALONE_WORKSPACE_ID;
use pirc_protocol::{HttpMethod, NodeHttpResponse};
use serde_json::Value;

use crate::app::{AppState, ReqBody, forward};
use crate::auth::Identity;
use crate::db::Workspace;
use crate::error::ApiError;
use crate::routes::Handled;

const ROUTE: &str = "/api/standalone-work";

/// The node's refusals of a first message that the person can do something
/// about. Others stay general: they may hold what only the node may say.
const REFUSALS: &[(&str, &str)] = &[
    (
        "host_disk_full",
        "The disk of this host is full, so the folder for this Work could not be made",
    ),
    (
        "work_folder_unavailable",
        "The folder for this Work could not be made on the host",
    ),
    (
        "work_place_missing",
        "The folder chosen for new Work is not there; connect its disk or choose another one",
    ),
];

/// Whether `workspace` is the one of Work without a project.
pub fn is(workspace: &Workspace) -> bool {
    workspace.local_id() == Some(STANDALONE_WORKSPACE_ID)
}

/// It is part of its node, and its conversations' folders are their own.
pub fn stays() -> ApiError {
    ApiError::new(
        409,
        "standalone_work_stays",
        "Work without a project cannot be removed, or moved into or out of a project",
    )
}

/// The error for a refusal of [`REFUSALS`].
pub fn refusal(status: u16, code: &str) -> Option<ApiError> {
    REFUSALS
        .iter()
        .find(|(known, _)| *known == code)
        .map(|(code, message)| ApiError::new(status, code, *message))
}

/// Whether the node has no such route: its router gives no error code then.
pub fn unknown_route(response: &NodeHttpResponse) -> bool {
    response.status == 404
        && response
            .body
            .as_ref()
            .and_then(|body| body.pointer("/error/code"))
            .is_none()
}

fn answer(response: NodeHttpResponse) -> Handled {
    if unknown_route(&response) {
        return Err(ApiError::new(
            409,
            "standalone_work_unsupported",
            "This node is too old for Work without a project",
        )
        .into());
    }
    Ok(forward(response))
}

async fn relay(
    app: &AppState,
    identity: &Identity,
    node_id: &str,
    method: HttpMethod,
    body: Option<Value>,
) -> Handled {
    if !pirc_config::valid_node_id(node_id) {
        return Err(ApiError::invalid_input().into());
    }
    answer(
        app.relay(node_id, identity, method, ROUTE.into(), body)
            .await?,
    )
}

pub async fn place(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(node_id): Path<String>,
) -> Handled {
    relay(&app, &identity, &node_id, HttpMethod::Get, None).await
}

pub async fn set_place(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(node_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let body: Value = body.parse()?;
    relay(&app, &identity, &node_id, HttpMethod::Put, Some(body)).await
}

#[cfg(test)]
mod tests;
