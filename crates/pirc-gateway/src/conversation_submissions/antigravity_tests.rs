//! Admission of an `antigravity/default` conversation, and each node's state
//! read through it (`crate::antigravity`).

use pirc_protocol::NodeHttpResponse;

use super::acceptance::tests::{connected, fake, identity};
use super::tests::{app, call, input};
use super::*;

const PREPARE: &str = "/api/conversation-submissions/prepare";
const ACCEPT: &str = "/api/conversation-submissions/draft-1/accept";
const STATE: &str = "/api/antigravity/nodes/node";

/// A node that answers `/api/antigravity` with `status` and `body`.
fn answering(app: &AppState, status: u16, body: Value) {
    app.nodes.set_test_node(connected(), move |request| {
        Ok(if request.url == "/api/antigravity" {
            NodeHttpResponse {
                status,
                body: Some(body.clone()),
            }
        } else {
            fake(&request)
        })
    });
}

async fn switch(app: &AppState, enabled: bool) {
    let body = json!({ "enabled": enabled,
        "noticeVersion": pirc_protocol::antigravity::NOTICE_VERSION });
    let (code, _) = call(
        app,
        "PUT",
        "/api/antigravity",
        Some("alice"),
        None,
        Some(body),
    )
    .await;
    assert_eq!(code, 200);
}

fn draft() -> Value {
    let submission = input().submission;
    json!({"operationId": "draft-1", "submission": {
        "workspaceId": submission.workspace_id,
        "message": submission.message,
        "attachments": [],
        "model": { "provider": "antigravity", "id": "default" },
    }})
}

async fn post(app: &AppState, path: &str, body: Option<Value>) -> (u16, Value) {
    call(app, "POST", path, Some("alice"), None, body).await
}

fn refusal(body: &Value) -> (&str, &str) {
    let text = |key: &str| body["error"][key].as_str().unwrap_or_default();
    (text("code"), text("message"))
}

#[tokio::test]
async fn a_nodes_state_is_read_through_it_and_an_older_node_is_too_old() {
    let (app, _dir) = app();
    let get = || call(&app, "GET", STATE, Some("alice"), None, None);
    let (code, body) = get().await;
    assert_eq!((code, refusal(&body).0), (503, "node_offline"), "{body}");

    answering(&app, 404, json!({}));
    assert_eq!(
        get().await,
        (200, json!({ "nodeId": "node", "state": "node_too_old" }))
    );
    answering(&app, 200, json!({ "state": "ready", "version": "1.6.4" }));
    assert_eq!(
        get().await,
        (
            200,
            json!({ "nodeId": "node", "state": "ready", "version": "1.6.4" })
        )
    );
    answering(&app, 500, json!({}));
    assert_eq!(get().await.0, 502);
}

#[tokio::test]
async fn a_new_conversation_needs_the_switch_and_a_ready_node() {
    let (app, _dir) = app();
    answering(&app, 200, json!({ "state": "ready" }));
    // The switch is off.
    let (code, body) = post(&app, PREPARE, Some(draft())).await;
    assert_eq!(
        (code, refusal(&body).0),
        (409, "antigravity_disabled"),
        "{body}"
    );
    switch(&app, true).await;
    let (code, body) = post(&app, PREPARE, Some(draft())).await;
    assert_eq!(code, 200, "{body}");

    // Each state of the node that is not ready.
    for (status, answer, message) in [
        (404, json!({}), "Update this node to run Antigravity"),
        (
            200,
            json!({ "state": "unsupported" }),
            "Antigravity conversations are not supported on this node yet",
        ),
        (
            200,
            json!({ "state": "not_installed" }),
            "Install the Antigravity CLI on this node",
        ),
        (
            200,
            json!({ "state": "too_old", "version": "1.0.0" }),
            "Update the Antigravity CLI on this node",
        ),
        (
            200,
            json!({ "state": "not_signed_in" }),
            "Sign in to Antigravity on this node",
        ),
        (
            200,
            json!({ "state": "could_not_check" }),
            "Antigravity could not be checked on this node",
        ),
    ] {
        answering(&app, status, answer);
        let (code, body) = post(&app, ACCEPT, None).await;
        assert_eq!(
            (code, refusal(&body)),
            (409, ("antigravity_node_unready", message))
        );
    }
    // Switched off after it was prepared.
    answering(&app, 200, json!({ "state": "ready" }));
    switch(&app, false).await;
    let (code, body) = post(&app, ACCEPT, None).await;
    assert_eq!((code, refusal(&body).0), (409, "antigravity_disabled"));
    switch(&app, true).await;
    let (code, body) = post(&app, ACCEPT, None).await;
    assert_eq!(code, 202, "{body}");
    let model: String = app
        .db
        .lock()
        .query_row(
            "SELECT model_json FROM conversation_submission_acceptances",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(&model).unwrap(),
        json!({ "provider": "antigravity", "id": "default" })
    );
    // It is never a catalog model, so nothing else can name it.
    assert!(
        app.public_models()["providers"]
            .get("antigravity")
            .is_none()
    );
}

#[tokio::test]
async fn switching_off_before_the_send_leaves_the_message_pending() {
    let (app, _dir) = app();
    answering(&app, 200, json!({ "state": "ready" }));
    switch(&app, true).await;
    assert_eq!(post(&app, PREPARE, Some(draft())).await.0, 200);
    assert_eq!(post(&app, ACCEPT, None).await.0, 202);
    let row = super::acceptance::advance(&app, &identity(), "draft-1")
        .await
        .unwrap();
    let lease = crate::db::Lease {
        client_id: "phone".into(),
        generation: 1,
        expires_at: now_ms() + 60_000,
    };
    app.db
        .lock()
        .mirror_lease(&row.session_id, &lease, "alice", false)
        .unwrap();
    switch(&app, false).await;
    let (code, body) = post(
        &app,
        "/api/conversation-submissions/draft-1/dispatch",
        Some(json!({ "clientId": "phone", "generation": 1 })),
    )
    .await;
    assert_eq!(
        (code, refusal(&body).0),
        (409, "antigravity_disabled"),
        "{body}"
    );
    let sent: i64 = app
        .db
        .lock()
        .query_row("SELECT count(*) FROM commands", [], |row| row.get(0))
        .unwrap();
    assert_eq!(sent, 0);
}
