//! The folders of a host, for choosing one instead of typing its path (P90):
//! `GET`/`POST /api/nodes/{nodeId}/folders`, answered by the node
//! (`crates/pirc-node/src/host_folders.rs`), which alone decides what it
//! shows. Announced as `features.hostFolders`. A node before the feature
//! answers 409 `folders_unsupported`: a client then asks for the path.

use axum::extract::{Extension, Path, State};
use axum::http::Uri;
use pirc_protocol::{HttpMethod, NodeHttpResponse};
use serde_json::Value;

use crate::app::{AppState, ReqBody, forward};
use crate::auth::Identity;
use crate::error::ApiError;
use crate::routes::Handled;

const ROUTE: &str = "/api/host-folders";

fn answer(response: NodeHttpResponse) -> Handled {
    // The node's router has no error code for an unknown route.
    if response.status == 404
        && response
            .body
            .as_ref()
            .and_then(|body| body.pointer("/error/code"))
            .is_none()
    {
        return Err(ApiError::new(
            409,
            "folders_unsupported",
            "This node is too old to show its folders",
        )
        .into());
    }
    Ok(forward(response))
}

fn checked(node_id: &str) -> Result<(), ApiError> {
    if pirc_config::valid_node_id(node_id) {
        Ok(())
    } else {
        Err(ApiError::invalid_input())
    }
}

pub async fn list(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(node_id): Path<String>,
    uri: Uri,
) -> Handled {
    checked(&node_id)?;
    let url = match uri.query() {
        Some(query) => format!("{ROUTE}?{query}"),
        None => ROUTE.to_owned(),
    };
    answer(
        app.relay(&node_id, &identity, HttpMethod::Get, url, None)
            .await?,
    )
}

pub async fn create(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(node_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    checked(&node_id)?;
    let body: Value = body.parse()?;
    answer(
        app.relay(
            &node_id,
            &identity,
            HttpMethod::Post,
            ROUTE.into(),
            Some(body),
        )
        .await?,
    )
}

#[cfg(test)]
mod tests;
