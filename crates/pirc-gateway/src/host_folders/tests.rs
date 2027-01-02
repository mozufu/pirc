use std::sync::{Arc, Mutex};

use pirc_protocol::{ModeId, NodeHttpRequest, NodeHttpResponse, NodeRole};
use serde_json::{Value, json};

use crate::request_shape::tests::{USER, fixture};
use crate::test_support::call;

type Seen = Arc<Mutex<Vec<NodeHttpRequest>>>;

fn with_node(answer: impl Fn() -> NodeHttpResponse + Send + Sync + 'static) -> (Fixture, Seen) {
    let fixture = fixture();
    let seen = Seen::default();
    let requests = seen.clone();
    fixture.0.nodes.set_test_node(
        crate::nodes::ConnectedNode {
            updater: None,
            host: None,
            id: "work".into(),
            role: NodeRole::Node,
            modes: vec![ModeId::new("directory").unwrap()],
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
    (fixture, seen)
}

type Fixture = (crate::app::AppState, tempfile::TempDir);

#[tokio::test]
async fn the_node_answers_for_its_folders() {
    let ((app, _dir), seen) = with_node(|| NodeHttpResponse {
        status: 200,
        body: Some(json!({ "path": "/home/u", "folders": [{ "name": "a b" }] })),
    });
    let (status, body) = call(
        &app,
        "GET",
        "/api/nodes/work/folders?path=~%2Fa%20b&hidden=1",
        Some(USER),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200);
    assert_eq!(body["folders"][0]["name"], "a b");
    let made = json!({ "parent": "~", "name": "new" });
    call(
        &app,
        "POST",
        "/api/nodes/work/folders",
        Some(USER),
        None,
        Some(made.clone()),
    )
    .await;
    let seen = seen.lock().unwrap();
    assert_eq!(seen[0].url, "/api/host-folders?path=~%2Fa%20b&hidden=1");
    assert_eq!(seen[0].user, USER);
    assert_eq!(seen[1].url, "/api/host-folders");
    assert_eq!(seen[1].payload, Some(made));
}

#[tokio::test]
async fn an_older_node_says_it_cannot_and_a_missing_folder_stays_missing() {
    let code = async |body: Value| {
        let ((app, _dir), _) = with_node(move || NodeHttpResponse {
            status: 404,
            body: Some(body.clone()),
        });
        let (status, body) = call(
            &app,
            "GET",
            "/api/nodes/work/folders",
            Some(USER),
            None,
            None,
        )
        .await;
        (status, body["error"]["code"].clone())
    };
    assert_eq!(
        code(json!({ "message": "Route GET:/api/host-folders not found",
            "error": "Not Found", "statusCode": 404 }))
        .await,
        (409, json!("folders_unsupported"))
    );
    assert_eq!(
        code(json!({ "error": { "code": "folder_not_found", "message": "x" } })).await,
        (404, json!("folder_not_found"))
    );
}

#[tokio::test]
async fn a_node_that_is_away_is_named_as_such() {
    let (app, _dir) = fixture();
    let (status, body) = call(
        &app,
        "GET",
        "/api/nodes/work/folders",
        Some(USER),
        None,
        None,
    )
    .await;
    assert_eq!(status, 503);
    assert_eq!(body["error"]["code"], "node_offline");
}

/// "Let pirc create it": the node is asked for a folder of its own, and a
/// path beside it is refused here.
#[tokio::test]
async fn a_project_can_ask_for_a_new_folder() {
    let ((app, _dir), seen) = with_node(|| NodeHttpResponse {
        status: 201,
        body: Some(json!({ "workspace": {
            "id": "w1", "displayName": "My app", "mode": "directory" } })),
    });
    let add = async |body: Value| {
        call(
            &app,
            "POST",
            "/api/workspaces",
            Some(USER),
            None,
            Some(body),
        )
        .await
        .0
    };
    assert_eq!(
        add(json!({ "nodeId": "work", "displayName": "My app", "createFolder": true })).await,
        201
    );
    assert_eq!(
        add(
            json!({ "nodeId": "work", "displayName": "My app", "createFolder": true,
            "path": "~/x" })
        )
        .await,
        400
    );
    assert_eq!(
        add(json!({ "nodeId": "work", "displayName": "My app" })).await,
        400
    );
    let seen = seen.lock().unwrap();
    assert_eq!(seen.len(), 1);
    assert_eq!(
        seen[0].payload,
        Some(json!({ "mode": "directory", "displayName": "My app", "createFolder": true }))
    );
}

#[tokio::test]
async fn a_host_lists_its_files_under_the_names_of_their_conversations() {
    let ((app, _dir), seen) = with_node(|| NodeHttpResponse {
        status: 200,
        body: Some(json!({ "next": "1.upload_2", "files": [
            { "id": "upload_1", "sessionId": "remote-known" },
            { "id": "upload_2", "sessionId": "remote-unknown" },
        ] })),
    });
    {
        let conn = app.db.lock();
        conn.execute_batch(
            "PRAGMA foreign_keys=OFF;
             INSERT INTO sessions(id,workspace_id,pi_session_id,private_session_path,name,node_id,
               owner_user,created_at,updated_at)
             VALUES('session_known','project','remote-known','/p/known','Fix the login','work','alice',1,1);",
        )
        .unwrap();
        conn.execute(
            "UPDATE sessions SET owner_user=?1 WHERE id='session_known'",
            [USER],
        )
        .unwrap();
    }
    let path = "/api/nodes/work/files?search=a%20b&kind=image";
    let (status, body) = call(&app, "GET", path, Some(USER), None, None).await;
    assert_eq!(status, 200);
    assert_eq!(
        body,
        json!({ "next": "1.upload_2", "files": [{ "id": "upload_1",
            "sessionId": "session_known", "sessionName": "Fix the login" }] })
    );
    assert_eq!(
        seen.lock().unwrap()[0].url,
        "/api/uploads?search=a%20b&kind=image"
    );

    let ((old, _dir), _) = with_node(|| NodeHttpResponse {
        status: 404,
        body: Some(json!({ "error": { "message": "Route not found" } })),
    });
    let (status, body) = call(&old, "GET", path, Some(USER), None, None).await;
    assert_eq!(
        (status, &body["error"]["code"]),
        (409, &json!("files_unsupported"))
    );
}
