//! Keep browser logins (plans/security.md, Step 6, P49): the setting, its
//! place in the capability combination, and what the Gateway tells Nodes.

use std::sync::{Arc, Mutex};

use pirc_protocol::{HttpMethod, ModeId, NodeHttpRequest, NodeHttpResponse};
use rusqlite::params;
use serde_json::{Value, json};

use super::super::browser_profiles;
use super::*;
use crate::nodes::ConnectedNode;
use crate::test_support::{app_with_models, call};
use crate::util::now_ms;

type Seen = Arc<Mutex<Vec<(HttpMethod, String, String, Option<Value>)>>>;

fn node() -> ConnectedNode {
    ConnectedNode {
        updater: None,
        host: None,
        id: "node".into(),
        role: pirc_protocol::NodeRole::Node,
        modes: vec![ModeId::new("directory").unwrap()],
        workspaces: Vec::new(),
        connected_at: now_ms(),
        last_seen_at: now_ms(),
        added: Default::default(),
    }
}

/// An app with one node that answers everything and records it:
/// `(method, url, user, body)`.
fn app() -> (crate::app::AppState, tempfile::TempDir, Seen) {
    let (app, dir) = app_with_models(json!({
        "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
            "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
        "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
            "apiKey": "k", "models": [{ "id": "gpt-5" }] }
    }));
    db_setup(&app.db.lock());
    let seen: Seen = Arc::default();
    let record = seen.clone();
    app.nodes
        .set_test_node(node(), move |request: NodeHttpRequest| {
            record.lock().unwrap().push((
                request.method,
                request.url.clone(),
                request.user.clone(),
                request.payload.clone(),
            ));
            Ok(NodeHttpResponse {
                status: 200,
                body: Some(json!({})),
            })
        });
    (app, dir, seen)
}

fn body() -> Value {
    let mut body = serde_json::to_value(input("Tester")).unwrap();
    body["confirmCombination"] = json!(true);
    body
}

#[tokio::test]
async fn the_setting_is_off_by_default_and_moves_the_revision() {
    let (app, _dir, seen) = app();
    let (status, created) =
        call(&app, "POST", "/api/pots", Some("alice"), None, Some(body())).await;
    assert_eq!(status, 201, "{created}");
    let pot = created["pot"]["id"].as_str().unwrap().to_owned();
    assert_eq!(created["pot"]["trust"]["keepBrowserLogins"], false);
    // Nothing to tell a Node about a pot that keeps nothing.
    assert!(seen.lock().unwrap().is_empty());

    let revision = created["pot"]["revision"].as_i64().unwrap();
    let keep = |keep: bool, revision: i64| {
        json!({
            "revision": revision,
            "trust": { "preset": "standard", "outboundAllowlist": [], "keepBrowserLogins": keep },
            "confirmCombination": true,
        })
    };
    let path = format!("/api/pots/{pot}");
    let (status, saved) = call(
        &app,
        "PATCH",
        &path,
        Some("alice"),
        None,
        Some(keep(true, revision)),
    )
    .await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["pot"]["trust"]["keepBrowserLogins"], true);
    // A permission change like the others: a new revision.
    let revision = saved["pot"]["revision"].as_i64().unwrap();
    assert_eq!(revision, 2);
    // It holds sensitive access, so it is part of the confirmation: the
    // pot already needed it, and the save stored it.
    assert_eq!(saved["pot"]["combination"]["confirmed"], true);
    let (_, read) = call(&app, "GET", &path, Some("alice"), None, None).await;
    assert_eq!(read["pot"]["trust"]["keepBrowserLogins"], true);
    assert_eq!(
        *seen.lock().unwrap(),
        [(
            HttpMethod::Put,
            format!("/api/pot-browser-profiles/{pot}"),
            "alice".to_owned(),
            Some(json!({ "keep": true }))
        )]
    );

    // Another save that leaves the setting alone tells no Node.
    seen.lock().unwrap().clear();
    let (status, same) = call(
        &app,
        "PATCH",
        &path,
        Some("alice"),
        None,
        Some(keep(true, revision)),
    )
    .await;
    assert_eq!(status, 200, "{same}");
    assert!(seen.lock().unwrap().is_empty());
    // Turning it off tells them, so the kept profile goes.
    let revision = same["pot"]["revision"].as_i64().unwrap();
    let (status, off) = call(
        &app,
        "PATCH",
        &path,
        Some("alice"),
        None,
        Some(keep(false, revision)),
    )
    .await;
    assert_eq!(status, 200, "{off}");
    assert_eq!(off["pot"]["trust"]["keepBrowserLogins"], false);
    assert_eq!(
        seen.lock().unwrap().pop().unwrap().3,
        Some(json!({ "keep": false }))
    );
    // Unknown fields and other types are refused.
    let (status, _) = call(
        &app,
        "PATCH",
        &path,
        Some("alice"),
        None,
        Some(json!({ "revision": 99, "trust": { "keepBrowserLogins": "yes" } })),
    )
    .await;
    assert_eq!(status, 400);
}

#[tokio::test]
async fn a_pot_created_with_the_setting_and_deleted_tells_the_nodes() {
    let (app, _dir, seen) = app();
    let mut create = body();
    create["trust"] = json!({ "keepBrowserLogins": true });
    let (status, created) =
        call(&app, "POST", "/api/pots", Some("alice"), None, Some(create)).await;
    assert_eq!(status, 201, "{created}");
    let pot = created["pot"]["id"].as_str().unwrap().to_owned();
    assert_eq!(created["pot"]["trust"]["keepBrowserLogins"], true);
    let put = |keep: bool| {
        (
            HttpMethod::Put,
            format!("/api/pot-browser-profiles/{pot}"),
            "alice".to_owned(),
            Some(json!({ "keep": keep })),
        )
    };
    assert_eq!(*seen.lock().unwrap(), [put(true)]);

    // Archiving keeps the pot, and so its profile; deleting removes it.
    let revision = created["pot"]["revision"].as_i64().unwrap();
    let (status, archived) = call(
        &app,
        "POST",
        &format!("/api/pots/{pot}/retire"),
        Some("alice"),
        None,
        Some(json!({ "mode": "archive", "revision": revision })),
    )
    .await;
    assert_eq!(status, 200, "{archived}");
    assert_eq!(seen.lock().unwrap().len(), 1);
    let revision = archived["pot"]["revision"].as_i64().unwrap();
    let (status, deleted) = call(
        &app,
        "POST",
        &format!("/api/pots/{pot}/retire"),
        Some("alice"),
        None,
        Some(json!({ "mode": "delete", "revision": revision })),
    )
    .await;
    assert_eq!(status, 200, "{deleted}");
    assert_eq!(seen.lock().unwrap().len(), 1, "it can be brought back");
    remove(&app, &pot).await;
    assert_eq!(*seen.lock().unwrap(), [put(true), put(false)]);
}

/// Remove a deleted pot from the trash for good.
async fn remove(app: &crate::app::AppState, pot: &str) {
    let path = format!("/api/trash/pot/{pot}");
    let (status, body) = call(app, "DELETE", &path, Some("alice"), None, None).await;
    assert_eq!((status, &body["removed"]), (200, &json!(true)));
}

/// A pot that does not keep its logins is deleted without telling a Node.
#[tokio::test]
async fn deleting_a_pot_that_keeps_nothing_tells_no_node() {
    let (app, _dir, seen) = app();
    let (_, created) = call(&app, "POST", "/api/pots", Some("alice"), None, Some(body())).await;
    let pot = created["pot"]["id"].as_str().unwrap();
    let revision = created["pot"]["revision"].as_i64().unwrap();
    let (status, _) = call(
        &app,
        "POST",
        &format!("/api/pots/{pot}/retire"),
        Some("alice"),
        None,
        Some(json!({ "mode": "delete", "revision": revision })),
    )
    .await;
    assert_eq!(status, 200);
    remove(&app, pot).await;
    assert!(seen.lock().unwrap().is_empty());
}

#[tokio::test]
async fn a_registering_node_is_told_its_pot_sessions_and_the_pots_that_keep_logins() {
    let (app, _dir, seen) = app();
    let mut keeper = body();
    keeper["trust"] = json!({ "keepBrowserLogins": true });
    let mut ids = Vec::new();
    for (user, body) in [("alice", keeper), ("alice", body()), ("bob", body())] {
        let (status, created) = call(&app, "POST", "/api/pots", Some(user), None, Some(body)).await;
        assert_eq!(status, 201, "{created}");
        ids.push(created["pot"]["id"].as_str().unwrap().to_owned());
    }
    seen.lock().unwrap().clear();
    {
        let conn = app.db.lock();
        // The first pot's own session, and a work the second pot opened.
        let own = conn
            .create_session("node:repo", "node://node/own-1", "node", "own-1", "alice")
            .unwrap();
        conn.execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            params![own.id, ids[0]],
        )
        .unwrap();
        let work = conn
            .create_session("node:repo", "node://node/work-1", "node", "work-1", "alice")
            .unwrap();
        conn.execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at)
             VALUES('w1','alice',?1,?2,'node:repo','t','p','m',1,1)",
            params![ids[1], work.id],
        )
        .unwrap();
        // A session on another node is that node's to hear about.
        let other = conn
            .create_session("node:repo", "node://other/x", "other", "x", "alice")
            .unwrap();
        conn.execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            params![other.id, ids[2]],
        )
        .unwrap();
        assert_eq!(
            browser_profiles::sessions_on(&conn, "node").unwrap(),
            [
                browser_profiles::PotSession {
                    remote: "own-1".into(),
                    pot_id: ids[0].clone(),
                    owner: "alice".into()
                },
                browser_profiles::PotSession {
                    remote: "work-1".into(),
                    pot_id: ids[1].clone(),
                    owner: "alice".into()
                },
            ]
        );
    }
    browser_profiles::tell_node(&app, "node").await;
    let told = seen.lock().unwrap().clone();
    let post = |url: &str, user: &str, body: Value| {
        (
            HttpMethod::Post,
            url.to_owned(),
            user.to_owned(),
            Some(body),
        )
    };
    assert_eq!(
        told,
        [
            post(
                "/api/sessions/own-1/pot",
                "alice",
                json!({ "potId": ids[0] })
            ),
            post(
                "/api/sessions/work-1/pot",
                "alice",
                json!({ "potId": ids[1] })
            ),
            // Every owner's whole list, also when it is empty: a pot that
            // stopped keeping its logins while the Node was away.
            post(
                "/api/pot-browser-profiles",
                "alice",
                json!({ "potIds": [ids[0]] })
            ),
            post("/api/pot-browser-profiles", "bob", json!({ "potIds": [] })),
        ]
    );
}

/// A user whose last pot was deleted while a Node was unreachable is still
/// told that Node's list, now empty, when it registers; so is a user who never
/// had a pot.
#[tokio::test]
async fn a_registering_node_is_told_an_empty_list_for_a_user_whose_pots_are_all_gone() {
    use std::sync::atomic::{AtomicBool, Ordering};

    let (app, _dir, seen) = app();
    let unreachable = Arc::new(AtomicBool::new(false));
    let (record, down) = (seen.clone(), unreachable.clone());
    app.nodes
        .set_test_node(node(), move |request: NodeHttpRequest| {
            record.lock().unwrap().push((
                request.method,
                request.url.clone(),
                request.user.clone(),
                request.payload.clone(),
            ));
            if down.load(Ordering::SeqCst) {
                return Err(crate::error::ApiError::new(
                    502,
                    "node_unreachable",
                    "Node unreachable",
                ));
            }
            Ok(NodeHttpResponse {
                status: 200,
                body: Some(json!({})),
            })
        });
    let mut keeper = body();
    keeper["trust"] = json!({ "keepBrowserLogins": true });
    let (status, created) =
        call(&app, "POST", "/api/pots", Some("alice"), None, Some(keeper)).await;
    assert_eq!(status, 201, "{created}");
    let pot = created["pot"]["id"].as_str().unwrap().to_owned();
    let revision = created["pot"]["revision"].as_i64().unwrap();

    // The pot is deleted while the Node cannot be told.
    unreachable.store(true, Ordering::SeqCst);
    seen.lock().unwrap().clear();
    let (status, deleted) = call(
        &app,
        "POST",
        &format!("/api/pots/{pot}/retire"),
        Some("alice"),
        None,
        Some(json!({ "mode": "delete", "revision": revision })),
    )
    .await;
    assert_eq!(status, 200, "{deleted}");
    remove(&app, &pot).await;
    assert_eq!(
        *seen.lock().unwrap(),
        [(
            HttpMethod::Put,
            format!("/api/pot-browser-profiles/{pot}"),
            "alice".to_owned(),
            Some(json!({ "keep": false }))
        )]
    );
    {
        let conn = app.db.lock();
        assert!(
            browser_profiles::kept_by_owner(&conn, Vec::new())
                .unwrap()
                .is_empty(),
            "no pot is left to name its owner"
        );
    }

    // The Node registers: every allowed user gets a list, alice's empty.
    unreachable.store(false, Ordering::SeqCst);
    seen.lock().unwrap().clear();
    browser_profiles::tell_node(&app, "node").await;
    let post = |user: &str| {
        (
            HttpMethod::Post,
            "/api/pot-browser-profiles".to_owned(),
            user.to_owned(),
            Some(json!({ "potIds": [] })),
        )
    };
    assert_eq!(*seen.lock().unwrap(), [post("alice"), post("bob")]);
}
