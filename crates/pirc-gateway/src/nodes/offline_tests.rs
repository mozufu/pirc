//! Nodes that went offline since the Gateway started stay in `/api/nodes`
//! (P77).

use std::sync::atomic::AtomicUsize;

use axum::body::to_bytes;
use tower::ServiceExt;

use super::*;

const TOKEN: &str = "0123456789abcdef0123456789abcdef";

fn app() -> (AppState, tempfile::TempDir) {
    crate::test_support::app_with_node_tokens(
        json!({ "providers": {} }),
        &format!(
            r#"{{"kept":"{TOKEN}","dropped":"{}","chat":"{}"}}"#,
            "1".repeat(32),
            "2".repeat(32)
        ),
    )
}

/// A registered session of `node_id`, with `machine` when given.
fn connect(app: &AppState, node_id: &str, role: &str, machine: Option<&str>) -> LinkSession {
    static LINKS: AtomicU64 = AtomicU64::new(1000);
    let (link, receiver) = Link::detached(LINKS.fetch_add(1, Ordering::Relaxed));
    std::mem::forget(receiver);
    let mut session = LinkSession {
        app: app.clone(),
        node_id: node_id.to_owned(),
        link,
        registered: false,
        update_only: None,
        ignored: false,
        seen: Arc::new(Mutex::new((Instant::now(), false))),
    };
    let mut host = serde_json::to_value(pirc_protocol::HostReport::this_binary(7)).unwrap();
    if let Some(machine) = machine {
        host["machine"] = json!(machine);
    }
    session.handle(Received::Text(
        json!({ "type": "register", "role": role, "protocol": NODE_PROTOCOL_VERSION,
            "modes": ["directory"], "workspaces": [], "host": host })
        .to_string(),
    ));
    assert!(session.registered, "{node_id} registered");
    session
}

/// `GET /api/nodes?includeOffline=1` as `user`.
async fn listing(app: &AppState, user: &str) -> Vec<Value> {
    listing_at(app, user, "/api/nodes?includeOffline=1").await
}

/// `GET /api/nodes` as `user`, the way an older app asks.
async fn plain_listing(app: &AppState, user: &str) -> Vec<Value> {
    listing_at(app, user, "/api/nodes").await
}

async fn status_at(app: &AppState, uri: &str) -> u16 {
    let request = request_at(uri, "alice");
    crate::app::router(app.clone())
        .oneshot(request)
        .await
        .unwrap()
        .status()
        .as_u16()
}

fn request_at(uri: &str, user: &str) -> axum::http::Request<axum::body::Body> {
    axum::http::Request::builder()
        .header(crate::capabilities::HEADER, "test/2")
        .uri(uri)
        .header("host", "a.example")
        .header("origin", "https://a.example")
        .header("x-pirc-user", user)
        .extension(axum::extract::ConnectInfo(
            "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
        ))
        .body(axum::body::Body::empty())
        .unwrap()
}

async fn listing_at(app: &AppState, user: &str, uri: &str) -> Vec<Value> {
    let request = request_at(uri, user);
    let response = crate::app::router(app.clone())
        .oneshot(request)
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    let bytes = to_bytes(response.into_body(), 1024 * 1024).await.unwrap();
    let body: Value = serde_json::from_slice(&bytes).unwrap();
    body["nodes"].as_array().unwrap().clone()
}

#[tokio::test]
async fn without_the_parameter_only_connected_nodes_are_listed_as_before() {
    let (app, _dir) = app();
    let hash = "ab".repeat(32);
    let node = connect(&app, "kept", "node", Some(&hash));
    let _other = connect(&app, "dropped", "node", None);
    let before = plain_listing(&app, "alice").await;
    assert_eq!(before.len(), 2);
    assert!(before.iter().all(|node| node["online"] == true));

    node.closed();
    let after = plain_listing(&app, "alice").await;
    let ids: Vec<_> = after
        .iter()
        .map(|node| node["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["dropped"], "an offline node is not listed: {after:?}");
    // Every entry keeps the whole shape older apps read.
    for key in ["modes", "workspaces", "connectedAt", "lastSeenAt"] {
        assert!(after[0].get(key).is_some(), "{key}");
    }
    // The opt-in listing adds the offline one after it.
    let opted = listing(&app, "alice").await;
    let ids: Vec<_> = opted
        .iter()
        .map(|node| node["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["dropped", "kept"]);
    assert_eq!(opted[1]["online"], false);
}

#[tokio::test]
async fn only_include_offline_one_opts_in_and_other_values_are_refused() {
    let (app, _dir) = app();
    for (uri, status) in [
        ("/api/nodes?includeOffline=1", 200),
        ("/api/nodes?other=1", 200),
        ("/api/nodes?includeOffline=0", 400),
        ("/api/nodes?includeOffline=true", 400),
        ("/api/nodes?includeOffline=", 400),
        ("/api/nodes?includeOffline=1&includeOffline=1", 400),
    ] {
        assert_eq!(status_at(&app, uri).await, status, "{uri}");
    }
}

#[tokio::test]
async fn a_node_that_disconnects_is_listed_offline_and_online_again_when_it_returns() {
    let (app, _dir) = app();
    let hash = "ab".repeat(32);
    let node = connect(&app, "kept", "node", Some(&hash));

    let nodes = listing(&app, "alice").await;
    assert_eq!(nodes.len(), 1);
    let online = &nodes[0];
    assert_eq!(online["online"], true);
    // A connected node is listed as it was, plus `online`.
    for key in [
        "id",
        "role",
        "modes",
        "workspaces",
        "connectedAt",
        "lastSeenAt",
        "machine",
    ] {
        assert!(online.get(key).is_some(), "{key}: {online}");
    }

    node.closed();
    let nodes = listing(&app, "alice").await;
    assert_eq!(nodes.len(), 1, "{nodes:?}");
    let offline = &nodes[0];
    assert_eq!(offline["id"], "kept");
    assert_eq!(offline["role"], "node");
    assert_eq!(offline["online"], false);
    assert_eq!(offline["machine"], json!(hash));
    assert!(offline["lastSeenAt"].as_i64().is_some_and(|at| at > 0));
    // Nothing that could be routed to or shown as current.
    let mut keys: Vec<_> = offline.as_object().unwrap().keys().cloned().collect();
    keys.sort();
    assert_eq!(keys, ["id", "lastSeenAt", "machine", "online", "role"]);
    // It is not a connected node for the Gateway's own purposes.
    assert_eq!(app.nodes.count(), 0);
    assert!(app.nodes.list().is_empty());
    assert!(app.nodes.get("kept").is_none());

    let _node = connect(&app, "kept", "node", Some(&hash));
    let nodes = listing(&app, "alice").await;
    assert_eq!(nodes.len(), 1, "listed once: {nodes:?}");
    assert_eq!(nodes[0]["online"], true);
    assert_eq!(nodes[0]["modes"], json!(["directory"]));
    assert!(nodes[0].get("connectedAt").is_some());
}

#[tokio::test]
async fn online_nodes_come_first_and_an_offline_node_lists_no_machine_it_never_sent() {
    let (app, _dir) = app();
    let first = connect(&app, "kept", "node", None);
    let chat = connect(&app, "chat", "chat", Some(&"cd".repeat(32)));
    let _third = connect(&app, "dropped", "node", None);
    first.closed();
    chat.closed();

    let nodes = listing(&app, "alice").await;
    let ids: Vec<_> = nodes
        .iter()
        .map(|node| node["id"].as_str().unwrap())
        .collect();
    // Online first, then the offline ones by id.
    assert_eq!(ids, ["dropped", "chat", "kept"]);
    assert_eq!(nodes[0]["online"], true);
    assert_eq!(nodes[1]["online"], false);
    assert_eq!(nodes[1]["role"], "chat");
    assert!(nodes[1].get("machine").is_some());
    assert!(nodes[2].get("machine").is_none());
}

#[tokio::test]
async fn a_node_whose_token_is_gone_from_the_configuration_is_not_listed() {
    // The configuration holds `kept` only; `gone` registered earlier under a
    // token that has been removed since.
    let (app, _dir) = crate::test_support::app_with_node_tokens(
        json!({ "providers": {} }),
        &format!(r#"{{"kept":"{TOKEN}"}}"#),
    );
    let kept = connect(&app, "kept", "node", None);
    let gone = connect(&app, "gone", "node", None);
    kept.closed();
    gone.closed();
    let nodes = listing(&app, "alice").await;
    assert_eq!(nodes.len(), 1, "{nodes:?}");
    assert_eq!(nodes[0]["id"], "kept");
    assert_eq!(nodes[0]["online"], false);
}

#[tokio::test]
async fn every_user_sees_the_same_offline_nodes() {
    let (app, _dir) = app();
    let node = connect(&app, "kept", "node", Some(&"ef".repeat(32)));
    node.closed();
    let alice = listing(&app, "alice").await;
    let bob = listing(&app, "bob").await;
    assert_eq!(alice, bob);
    assert_eq!(alice.len(), 1);
}

#[tokio::test]
async fn a_lost_and_a_restored_link_are_logged_with_the_node() {
    let (app, _dir) = app();
    let capture = crate::log::capture();
    connect(&app, "dropped", "node", None).closed();
    let _again = connect(&app, "dropped", "node", None);
    let lines: Vec<Value> = capture
        .lines()
        .iter()
        .map(|line| serde_json::from_str::<Value>(line).unwrap())
        .filter(|line| line["node"] == "dropped")
        .collect();
    for event in [
        "node_link_connected",
        "node_link_lost",
        "node_link_restored",
    ] {
        let line = lines.iter().find(|line| line["event"] == event);
        let line = line.unwrap_or_else(|| panic!("no {event}: {lines:?}"));
        assert!(event == "node_link_connected" || line["durationMs"].is_u64());
    }
}

#[tokio::test]
async fn a_node_replaced_by_a_new_link_is_never_listed_offline() {
    let (app, _dir) = app();
    let old = connect(&app, "kept", "node", None);
    let _new = connect(&app, "kept", "node", None);
    // The old socket ending after it was replaced changes nothing.
    old.closed();
    let nodes = listing(&app, "alice").await;
    assert_eq!(nodes.len(), 1);
    assert_eq!(nodes[0]["online"], true);
}

#[tokio::test]
async fn a_node_going_offline_or_returning_hints_that_the_directory_changed() {
    let (app, _dir) = app();
    let hints = Arc::new(AtomicUsize::new(0));
    let counter = hints.clone();
    let _guard = app.hints.directory.add(
        (),
        Arc::new(move || {
            counter.fetch_add(1, Ordering::SeqCst);
        }),
    );
    let node = connect(&app, "kept", "node", None);
    let after_register = hints.load(Ordering::SeqCst);
    assert!(after_register > 0, "registering hints");
    node.closed();
    let after_close = hints.load(Ordering::SeqCst);
    assert!(after_close > after_register, "going offline hints");
}

#[tokio::test]
async fn the_chat_node_is_listed_offline_by_its_role() {
    let (app, _dir) = app();
    let chat = connect(&app, "chat", "chat", None);
    chat.closed();
    let nodes = listing(&app, "alice").await;
    assert_eq!(nodes[0]["role"], "chat");
    assert_eq!(nodes[0]["online"], false);
    // `/api/health` counts connected nodes only.
    assert_eq!(app.nodes.count(), 0);
}

#[tokio::test]
async fn the_gateway_announces_that_it_lists_offline_nodes() {
    let (app, _dir) = app();
    let request = axum::http::Request::builder()
        .uri("/api/capabilities")
        .header("host", "a.example")
        .header("origin", "https://a.example")
        .header("x-pirc-user", "alice")
        .extension(axum::extract::ConnectInfo(
            "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
        ))
        .body(axum::body::Body::empty())
        .unwrap();
    let response = crate::app::router(app).oneshot(request).await.unwrap();
    assert_eq!(response.status(), 200);
    let bytes = to_bytes(response.into_body(), 1024 * 1024).await.unwrap();
    let capabilities: Value = serde_json::from_slice(&bytes).unwrap();
    assert_eq!(
        capabilities["features"]["offlineNodes"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
}
