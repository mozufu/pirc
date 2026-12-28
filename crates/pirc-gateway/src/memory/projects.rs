//! `/api/memory/projects*`: the notes of the user's repositories. The ledger
//! is the Node's; the Gateway passes the request to it with what it holds of
//! that ledger, and shows its own copy while the Node is away.

use axum::Router;
use axum::extract::{Extension, Path, State};
use axum::http::Uri;
use axum::routing::{get, post};
use pirc_protocol::{HttpMethod, NodeHttpRequest};
use serde_json::{Value, json};

use crate::app::{AppState, ReqBody, query_map};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::http::{Body, ok};
use crate::memory_records as records;
use crate::routes::Handled;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/memory/projects", get(list))
        .route("/api/memory/projects/{node}/{key}", get(view))
        .route("/api/memory/projects/{node}/{key}/forget", post(forget))
        .route("/api/memory/projects/{node}/{key}/clear", post(clear))
        .route("/api/memory/projects/{node}/{key}/restore", post(restore))
}

async fn list(State(app): State<AppState>, Extension(identity): Extension<Identity>) -> Handled {
    Ok(ok(
        json!({ "projects": records::projects(&app, &identity.user)? }),
    ))
}

/// Ask the Node of a project the user has notes in.
async fn ask(
    app: &AppState,
    user: &str,
    node: &str,
    key: &str,
    mut payload: Value,
) -> ApiResult<Value> {
    if !records::has_project(app, user, node, key)? {
        return Err(ApiError::not_found("No project with these notes"));
    }
    if app.nodes.get(node).is_none() {
        return Err(ApiError::new(409, "node_offline", "The Node is offline"));
    }
    let mirror = records::mirror_state(app, node, key, user)?;
    let viewing = payload["action"] == "view";
    payload["ledgerKey"] = json!(key);
    payload["own"] = mirror["own"].clone();
    payload["mirror"] = mirror;
    let response = app
        .nodes
        .request(
            node,
            NodeHttpRequest {
                method: HttpMethod::Post,
                url: "/api/workspace-memory/project".into(),
                user: user.to_owned(),
                payload: Some(payload),
                body_base64: None,
                content_type: None,
            },
        )
        .await?;
    let body = response.body.unwrap_or(Value::Null);
    if response.status < 400 {
        return Ok(body);
    }
    let code = body["error"]["code"].as_str().unwrap_or("");
    // A Node from before the page has no such route.
    if viewing && response.status == 404 && code != "project_not_found" {
        return Err(ApiError::new(
            409,
            "node_update_required",
            "Update the Node to manage these notes",
        ));
    }
    let code = [
        "not_found",
        "forbidden",
        "mirror_rollback",
        "workspace_cold_cutover_required",
        "workspace_not_rolled_back",
        "workspace_restore_too_large",
        "workspace_stale",
        "host_write_pending",
    ]
    .into_iter()
    .find(|known| *known == code)
    .unwrap_or("node_error");
    Err(ApiError::new(
        response.status,
        code,
        body["error"]["message"]
            .as_str()
            .unwrap_or("The Node could not do that"),
    ))
}

/// The project's notes as the Node has them, or, while it cannot be asked,
/// the copy held here.
async fn view(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((node, key)): Path<(String, String)>,
    uri: Uri,
) -> Handled {
    let query = query_map(&uri);
    let first = |name: &str| query.get(name).and_then(|values| values.first());
    let cursor = match (
        first("fingerprint"),
        first("offset").and_then(|v| v.parse::<u64>().ok()),
    ) {
        (Some(fingerprint), Some(offset)) => {
            json!({ "fingerprint": fingerprint, "offset": offset })
        }
        _ => Value::Null,
    };
    let asked = ask(
        &app,
        &identity.user,
        &node,
        &key,
        json!({ "action": "view", "cursor": cursor }),
    )
    .await;
    // Says only that the ledger is shared, never with whom.
    let shared = records::shared(&app, &identity.user, &node, &key)?;
    match asked {
        Ok(mut page) => {
            page["shared"] = json!(shared);
            Ok(ok(page))
        }
        Err(error) if matches!(error.code, "node_offline" | "node_update_required") => {
            let notes = records::project_notes(&app, &identity.user, &node, &key)?;
            Ok(ok(json!({
                "state": error.code,
                "shared": shared,
                "total": notes.len(),
                "notes": notes,
                "cursor": null,
                "skipped": [],
            })))
        }
        Err(error) => Err(error.into()),
    }
}

async fn forget(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((node, key)): Path<(String, String)>,
    ReqBody(body): ReqBody,
) -> Handled {
    let id = field(&body, "id")?;
    let done = ask(
        &app,
        &identity.user,
        &node,
        &key,
        json!({ "action": "forget", "id": id }),
    )
    .await?;
    app.memory_changed(&identity.user);
    Ok(ok(done))
}

async fn clear(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((node, key)): Path<(String, String)>,
    ReqBody(_): ReqBody,
) -> Handled {
    let done = ask(
        &app,
        &identity.user,
        &node,
        &key,
        json!({ "action": "clear" }),
    )
    .await?;
    app.memory_changed(&identity.user);
    Ok(ok(done))
}

/// Start a ledger that is behind the Gateway again, from the Node's copy or
/// from the one held here.
async fn restore(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((node, key)): Path<(String, String)>,
    ReqBody(body): ReqBody,
) -> Handled {
    let from = field(&body, "from")?;
    let from_node = match from.as_str() {
        "node" => true,
        "gateway" => false,
        _ => return Err(ApiError::invalid_input().into()),
    };
    // Refused before the Node changes anything: what its copy holds is not
    // known yet, so any note of another person counts.
    if from_node
        && records::has_project(&app, &identity.user, &node, &key)?
        && records::shared(&app, &identity.user, &node, &key)?
    {
        return Err(records::shared_ledger().into());
    }
    let (forgotten, held) = records::for_restore(&app, &node, &key)?;
    let mut payload = json!({ "action": "restore", "from": from, "forgotten": forgotten });
    if !from_node {
        payload["records"] = json!(held);
    }
    let answer = ask(&app, &identity.user, &node, &key, payload).await?;
    records::restored(&app, &identity.user, &node, &key, from_node, &answer)?;
    app.memory_changed(&identity.user);
    Ok(ok(json!({ "done": true })))
}

fn field(body: &Body, name: &str) -> ApiResult<String> {
    match body {
        Body::Json(value) => value[name]
            .as_str()
            .filter(|text| !text.is_empty() && text.len() <= 40)
            .map(str::to_owned),
        _ => None,
    }
    .ok_or_else(ApiError::invalid_input)
}

#[cfg(test)]
mod tests {
    use axum::response::IntoResponse;

    use super::*;

    /// The refusal does not wait for the Node, which would change its ledger.
    #[tokio::test]
    async fn a_shared_ledger_is_not_started_from_the_nodes_copy() {
        const KEY: &str = "0123456789abcdef";
        let (app, _dir) = crate::memory::tests::app();
        for (id, owner) in [("a", "me@example.com"), ("b", "other@example.com")] {
            app.db
                .lock()
                .execute(
                    "INSERT INTO memory_records (node_id,ledger_key,id,content,relevance,recorded_at,source_ids_json,owner_user,status) VALUES ('n1',?,?,'note','high','','[]',?,'active')",
                    [KEY, id, owner],
                )
                .unwrap();
        }
        for user in ["me@example.com", "other@example.com"] {
            let answer = async |from: &str| {
                restore(
                    State(app.clone()),
                    Extension(Identity {
                        user: user.into(),
                        device_id: None,
                        management_authorized: false,
                    }),
                    Path(("n1".into(), KEY.into())),
                    ReqBody(Body::Json(json!({ "from": from }))),
                )
                .await
                .map_err(IntoResponse::into_response)
                .unwrap_err()
            };
            let refused = answer("node").await;
            assert_eq!(refused.status(), 409);
            let body = axum::body::to_bytes(refused.into_body(), 4096)
                .await
                .unwrap();
            let body: Value = serde_json::from_slice(&body).unwrap();
            assert_eq!(body["error"]["code"], "workspace_shared", "{body}");
            // The Gateway's copy keeps everyone's, so only the Node is missed.
            let body = axum::body::to_bytes(answer("gateway").await.into_body(), 4096)
                .await
                .unwrap();
            let body: Value = serde_json::from_slice(&body).unwrap();
            assert_eq!(body["error"]["code"], "node_offline", "{body}");
        }
    }
}
