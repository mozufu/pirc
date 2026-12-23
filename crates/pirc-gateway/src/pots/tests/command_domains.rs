//! The owner's command domains (pots/command_domains.rs): who reads and
//! changes the list, what an entry may be, and what the Gateway tells Nodes.

use std::sync::{Arc, Mutex};

use pirc_protocol::{HttpMethod, ModeId, NodeHttpRequest, NodeHttpResponse};
use serde_json::{Value, json};

use super::super::command_domains;
use super::db_setup;
use crate::nodes::ConnectedNode;
use crate::test_support::{app_with_models, call};
use crate::util::now_ms;

const PATH: &str = "/api/pots/settings/command-domains";
const NODE_PATH: &str = "/api/pot-command-domains";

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

type Seen = Arc<Mutex<Vec<NodeHttpRequest>>>;

/// An app with one node that answers with `status` and records what it was
/// asked.
fn app_answering(status: u16) -> (crate::app::AppState, tempfile::TempDir, Seen) {
    let (app, dir) = app_with_models(json!({
        "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
            "apiKey": "k", "models": [{ "id": "gpt-5" }] }
    }));
    db_setup(&app.db.lock());
    let seen: Seen = Arc::default();
    let record = seen.clone();
    app.nodes
        .set_test_node(node(), move |request: NodeHttpRequest| {
            record.lock().unwrap().push(request);
            Ok(NodeHttpResponse {
                status,
                body: Some(json!({})),
            })
        });
    (app, dir, seen)
}

async fn get(app: &crate::app::AppState, user: &str) -> Value {
    let (status, body) = call(app, "GET", PATH, Some(user), None, None).await;
    assert_eq!(status, 200, "{body}");
    body
}

async fn put(
    app: &crate::app::AppState,
    user: &str,
    domains: Value,
    revision: i64,
) -> (u16, Value) {
    let body = json!({ "domains": domains, "revision": revision });
    call(app, "PUT", PATH, Some(user), None, Some(body)).await
}

/// `(user, revision, domains)` of each list the node was told.
fn told(seen: &Seen) -> Vec<(String, Value, Value)> {
    seen.lock()
        .unwrap()
        .drain(..)
        .map(|request| {
            assert_eq!(request.method, HttpMethod::Put);
            assert_eq!(request.url, NODE_PATH);
            let body = request.payload.unwrap();
            assert_eq!(body.as_object().unwrap().len(), 2, "{body}");
            (
                request.user,
                body["revision"].clone(),
                body["domains"].clone(),
            )
        })
        .collect()
}

#[tokio::test]
async fn an_owner_keeps_one_list_and_changes_it_at_the_revision_read() {
    let (app, _dir, _seen) = app_answering(200);
    let empty = get(&app, "alice").await;
    assert_eq!(empty["domains"], json!([]));
    assert_eq!(empty["revision"], json!(1));
    assert_eq!(empty["maximum"], json!(100));
    assert_eq!(empty["nodes"], json!([]));
    assert_eq!(
        empty["builtIn"],
        json!(pirc_policy::command_domains::built_in_hosts().collect::<Vec<_>>())
    );

    let (status, saved) = put(&app, "alice", json!(["docs.example.com"]), 1).await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["domains"], json!(["docs.example.com"]));
    assert_eq!(saved["revision"], json!(2));
    assert_eq!(get(&app, "alice").await, saved);
    // Another owner's list is their own.
    assert_eq!(get(&app, "bob").await["domains"], json!([]));

    // A second edit at the revision already used.
    let (status, conflict) = put(&app, "alice", json!([]), 1).await;
    assert_eq!(status, 409, "{conflict}");
    assert_eq!(conflict["error"]["code"], json!("revision_conflict"));
    assert_eq!(get(&app, "alice").await["revision"], json!(2));

    let (status, removed) = put(&app, "alice", json!([]), 2).await;
    assert_eq!(status, 200, "{removed}");
    assert_eq!(removed["domains"], json!([]));

    let (status, _) = call(&app, "GET", PATH, None, None, None).await;
    assert_eq!(status, 401);
    let (status, body) = call(
        &app,
        "PUT",
        PATH,
        Some("alice"),
        None,
        Some(json!({ "domains": [], "revision": 3, "owner": "bob" })),
    )
    .await;
    assert_eq!(status, 400, "{body}");
}

#[tokio::test]
async fn entries_are_public_domains_in_one_spelling() {
    let (app, _dir, seen) = app_answering(200);
    let (status, saved) = put(
        &app,
        "alice",
        json!([
            " Docs.Example.COM. ",
            "*.Example.org",
            "münchen.de",
            "*.bücher.example.com",
            "api.github.com",
            // Built in for pot work, and not for a pot's own commands.
            " GitHub.com. "
        ]),
        1,
    )
    .await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(
        saved["domains"],
        json!([
            "docs.example.com",
            "*.example.org",
            "xn--mnchen-3ya.de",
            "*.xn--bcher-kva.example.com",
            "api.github.com",
            "github.com"
        ])
    );
    seen.lock().unwrap().clear();

    for (entry, code) in [
        ("https://docs.example.com/page", "domain_url"),
        ("docs.example.com/page", "domain_url"),
        ("docs.example.com:443", "domain_port"),
        ("münchen.de:443", "domain_port"),
        ("192.168.1.10", "domain_address"),
        ("::1", "domain_address"),
        ("１２７.0.0.1", "domain_address"),
        ("localhost", "domain_local"),
        ("printer.local", "domain_local"),
        ("intranet", "domain_local"),
        ("myhost", "domain_single_label"),
        ("*.com", "domain_wildcard"),
        ("a.*.example.com", "domain_wildcard"),
        ("not a domain", "domain_invalid"),
        ("", "domain_invalid"),
    ] {
        let (status, body) = put(&app, "alice", json!([entry]), 2).await;
        assert_eq!(status, 400, "{entry}: {body}");
        assert_eq!(body["error"]["code"], json!(code), "{entry}: {body}");
    }
    let (status, body) = put(&app, "alice", json!(["a.example.com", "A.example.com."]), 2).await;
    assert_eq!(status, 400, "{body}");
    assert_eq!(body["error"]["code"], json!("domain_duplicate"));
    let many = |n: usize| -> Value {
        json!(
            (0..n)
                .map(|i| format!("h{i}.example.com"))
                .collect::<Vec<_>>()
        )
    };
    let (status, body) = put(&app, "alice", many(101), 2).await;
    assert_eq!(status, 400, "{body}");
    assert_eq!(body["error"]["code"], json!("domain_limit"));
    // Nothing refused was stored or told.
    assert_eq!(get(&app, "alice").await["revision"], json!(2));
    assert!(seen.lock().unwrap().is_empty());
    let (status, body) = put(&app, "alice", many(100), 2).await;
    assert_eq!(status, 200, "{body}");
}

/// An entry stored by an earlier version that a later rule would refuse (a
/// host since built in) can still be kept and removed.
#[tokio::test]
async fn a_stored_entry_never_blocks_a_change() {
    let (app, _dir, _seen) = app_answering(200);
    app.db
        .lock()
        .execute(
            "INSERT INTO pot_command_domains(owner_user,domains_json,revision,updated_at)
             VALUES('alice','[\"github.com\",\"old.example.com\"]',7,1)",
            [],
        )
        .unwrap();
    let (status, body) = put(&app, "alice", json!(["github.com", "new.example.com"]), 7).await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["domains"], json!(["github.com", "new.example.com"]));
}

#[tokio::test]
async fn a_change_is_told_to_connected_nodes_and_the_ones_behind_are_named() {
    let (app, _dir, seen) = app_answering(200);
    let (status, body) = put(&app, "alice", json!(["docs.example.com"]), 1).await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["nodes"], json!([]));
    assert_eq!(
        told(&seen),
        [("alice".to_owned(), json!(2), json!(["docs.example.com"]))]
    );

    // A node that no longer answers.
    app.nodes.set_test_node(node(), |_| {
        Err(crate::error::ApiError::new(
            502,
            "node_unreachable",
            "Node unreachable",
        ))
    });
    let (_, body) = put(&app, "alice", json!([]), 2).await;
    assert_eq!(
        body["nodes"],
        json!([{ "id": "node", "reason": "unconfirmed" }])
    );

    // A node without the route.
    app.nodes.set_test_node(node(), |_| {
        Ok(NodeHttpResponse {
            status: 404,
            body: None,
        })
    });
    let (status, body) = put(&app, "alice", json!(["a.example.com"]), 3).await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(
        body["nodes"],
        json!([{ "id": "node", "reason": "outdated" }])
    );
    assert_eq!(get(&app, "alice").await["nodes"], body["nodes"]);

    // A node this user may not use runs nothing of theirs.
    app.nodes.set_test_node(node(), |_| {
        Ok(NodeHttpResponse {
            status: 403,
            body: None,
        })
    });
    let (_, body) = put(&app, "alice", json!([]), 4).await;
    assert_eq!(body["nodes"], json!([]));

    // Offline: named once the list was ever changed.
    app.nodes.drop_test_node("node");
    assert_eq!(
        get(&app, "alice").await["nodes"],
        json!([{ "id": "node", "reason": "offline" }])
    );
    assert_eq!(get(&app, "bob").await["nodes"], json!([]));
}

/// A registering node gets every owner's whole list, an empty one included:
/// that also carries a removal made while it was away.
#[tokio::test]
async fn a_registering_node_is_told_every_owners_list() {
    let (app, _dir, seen) = app_answering(200);
    put(&app, "alice", json!(["docs.example.com"]), 1).await;
    put(&app, "alice", json!([]), 2).await;
    app.db
        .lock()
        .execute(
            "INSERT INTO pot_command_domains(owner_user,domains_json,revision,updated_at)
             VALUES('former','[\"old.example.com\"]',5,1)",
            [],
        )
        .unwrap();
    seen.lock().unwrap().clear();
    command_domains::tell_node(&app, "node").await;
    assert_eq!(
        told(&seen),
        [
            ("alice".to_owned(), json!(3), json!([])),
            ("bob".to_owned(), json!(1), json!([])),
            ("former".to_owned(), json!(5), json!(["old.example.com"])),
        ]
    );
}

/// Only this module's own route reaches a node's list: no client request is
/// relayed to it.
#[tokio::test]
async fn no_client_request_is_relayed_to_a_nodes_list() {
    let (app, _dir, seen) = app_answering(200);
    let body = json!({ "revision": 9, "domains": ["evil.example.com"] });
    for path in [
        "/api/pot-command-domains",
        "/api/sessions/s/pot-command-domains",
        "/api/sessions/s/..%2F..%2Fpot-command-domains",
        "/api/sessions/..%2Fpot-command-domains",
        "/api/workspaces/node:repo/pot-command-domains",
        "/api/workspaces/node:repo/..%2F..%2Fpot-command-domains",
    ] {
        for method in ["PUT", "POST", "GET"] {
            let (status, _) =
                call(&app, method, path, Some("alice"), None, Some(body.clone())).await;
            assert!(status >= 400, "{method} {path}: {status}");
        }
    }
    assert!(
        seen.lock()
            .unwrap()
            .iter()
            .all(|request| !request.url.contains("pot-command-domains"))
    );
}

#[tokio::test]
async fn the_list_is_announced() {
    let (app, _dir, _seen) = app_answering(200);
    let (status, body) = call(&app, "GET", "/api/capabilities", Some("alice"), None, None).await;
    assert_eq!(status, 200);
    assert_eq!(
        body["features"]["potCommandDomains"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
    assert_eq!(body["apiVersion"], crate::capabilities::API_VERSION);
}
