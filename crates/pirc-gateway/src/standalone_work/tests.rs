use std::sync::{Arc, Mutex};

use pirc_protocol::{ModeId, NodeHttpRequest, NodeHttpResponse, NodeRole};
use serde_json::{Value, json};

use crate::app::AppState;
use crate::db::Store as _;
use crate::request_shape::tests::{USER, fixture};
use crate::test_support::call;

const ID: &str = "work:standalone-work";

/// A node with a project and the workspace of Work without one.
fn with_node(
    answer: impl Fn() -> NodeHttpResponse + Send + Sync + 'static,
) -> (
    AppState,
    tempfile::TempDir,
    Arc<Mutex<Vec<NodeHttpRequest>>>,
) {
    let (app, dir) = fixture();
    let directory = ModeId::new("directory").unwrap();
    app.db
        .lock()
        .sync_remote_workspaces(
            "work",
            &[
                ("repo".into(), "Repo".into(), directory.clone()),
                (
                    "standalone-work".into(),
                    "Standalone".into(),
                    directory.clone(),
                ),
            ],
        )
        .unwrap();
    let seen = Arc::new(Mutex::new(Vec::new()));
    let requests = seen.clone();
    app.nodes.set_test_node(
        crate::nodes::ConnectedNode {
            updater: None,
            host: None,
            id: "work".into(),
            role: NodeRole::Node,
            modes: vec![directory],
            workspaces: Vec::new(),
            added: Default::default(),
            connected_at: 0,
            last_seen_at: 0,
        },
        move |request| {
            requests.lock().unwrap().push(request);
            Ok(answer())
        },
    );
    (app, dir, seen)
}

fn ok(body: Value) -> NodeHttpResponse {
    NodeHttpResponse {
        status: 200,
        body: Some(body),
    }
}

#[tokio::test]
async fn the_node_answers_for_the_place_of_new_folders() {
    let (app, _dir, seen) = with_node(|| ok(json!({ "display": "~/pirc/work" })));
    let path = "/api/nodes/work/standalone-work";
    let (status, body) = call(&app, "GET", path, Some(USER), None, None).await;
    assert_eq!((status, &body["display"]), (200, &json!("~/pirc/work")));
    let change = json!({ "path": "~/other" });
    call(&app, "PUT", path, Some(USER), None, Some(change.clone())).await;
    let seen = seen.lock().unwrap();
    assert!(seen.iter().all(|request| request.url == super::ROUTE));
    assert_eq!(seen[1].payload, Some(change));
    assert_eq!(seen[1].user, USER);
}

#[tokio::test]
async fn an_older_node_says_it_has_no_such_work() {
    let (app, _dir, _) = with_node(|| NodeHttpResponse {
        status: 404,
        body: Some(json!({ "message": "Not found" })),
    });
    let (status, body) = call(
        &app,
        "GET",
        "/api/nodes/work/standalone-work",
        Some(USER),
        None,
        None,
    )
    .await;
    assert_eq!(status, 409);
    assert_eq!(body["error"]["code"], "standalone_work_unsupported");
}

#[tokio::test]
async fn it_is_listed_apart_and_is_no_project_to_remove() {
    let (app, _dir, seen) = with_node(|| ok(json!({})));
    let (_, body) = call(&app, "GET", "/api/workspaces", Some(USER), None, None).await;
    let listed = body["workspaces"].as_array().unwrap();
    let marked = |id: &str| {
        listed
            .iter()
            .find(|workspace| workspace["id"] == id)
            .unwrap()
            .get("standalone")
            .cloned()
    };
    assert_eq!(marked(ID), Some(json!(true)));
    assert_eq!(marked("work:repo"), None);

    let (status, body) = call(
        &app,
        "DELETE",
        &format!("/api/workspaces/{ID}"),
        Some(USER),
        None,
        None,
    )
    .await;
    assert_eq!(status, 409, "{body}");
    assert_eq!(body["error"]["code"], "standalone_work_stays");
    assert!(seen.lock().unwrap().is_empty());
}

#[tokio::test]
async fn pots_are_not_offered_it() {
    let (app, _dir, _) = with_node(|| ok(json!({})));
    for reference in [ID, "Standalone"] {
        let error = crate::dispatch::resolve_directory_workspace(&app, reference).unwrap_err();
        assert!(
            !error.message.contains("work:standalone-work)"),
            "{}",
            error.message
        );
    }
    assert!(crate::dispatch::resolve_directory_workspace(&app, "Repo").is_ok());
}

#[tokio::test]
async fn a_folder_removed_by_hand_is_asked_for_again_on_its_node() {
    let (app, _dir, seen) = with_node(|| NodeHttpResponse {
        status: 201,
        body: Some(json!({ "path": "~/pirc/work/a" })),
    });
    let session = app
        .db
        .lock()
        .create_session(ID, "node://work/one", "work", "One", USER)
        .unwrap();
    app.db
        .lock()
        .execute(
            "UPDATE sessions SET pi_session_id='session_one' WHERE id=?1",
            [&session.id],
        )
        .unwrap();
    let (status, _) = call(
        &app,
        "POST",
        &format!("/api/sessions/{}/work-folder", session.id),
        Some(USER),
        None,
        Some(json!({})),
    )
    .await;
    assert_eq!(status, 201);
    assert_eq!(
        seen.lock().unwrap()[0].url,
        "/api/sessions/session_one/work-folder"
    );
}
