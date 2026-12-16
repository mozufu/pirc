//! The update-only node link and the envelope relay on the Gateway's side
//! (plans/updates.md step 6, P48, P69), with the test acting as the node and
//! a stand-in coordinator on the updater's control socket.
//!
//! When a node's protocol differs from the Gateway's and both speak a common
//! updater envelope version, the Gateway keeps the link open for that
//! envelope alone: nothing else is carried and no work is dispatched. A node
//! with no version in common is refused as before and named on the updates
//! page as needing a manual update. Not recorded in snapshots: the frames are
//! checked against `pirc-protocol` and against the fixtures' shapes.

use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use pirc_conformance::{
    Api, Cluster, Connection, GatewayOptions, NODE_ID, NODE_TOKEN, WebSocket, assert_gateway_frame,
    assert_node_frame, browser_headers,
};
use pirc_update_plan::socket::{Failure, Op, Request, Response};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixListener;

fn node_headers() -> Vec<(&'static str, String)> {
    vec![
        ("x-pirc-node-id", NODE_ID.to_owned()),
        ("authorization", format!("Bearer {NODE_TOKEN}")),
    ]
}

fn register(protocol: u32, updater: Option<Value>) -> Value {
    let mut frame = json!({
        "type": "register", "role": "node", "protocol": protocol,
        "modes": ["directory"],
        "workspaces": [{ "id": "ws", "displayName": "Fake workspace", "mode": "directory" }],
        "host": { "version": "0.11.0", "platform": "linux-x86_64", "schema": 2104,
            "installKind": "native" },
    });
    if let Some(updater) = updater {
        frame["updater"] = updater;
    }
    frame
}

fn envelope(id: &str, body: Value) -> Value {
    json!({ "type": "updater", "envelope": 1, "id": id,
        "plan": "upd_00112233445566778899aabbccddeeff", "body": body })
}

/// What the stand-in coordinator was asked, and the reply it gives.
#[derive(Default)]
struct Coordinator {
    asked: Vec<(String, Value)>,
    reply: Option<Value>,
    refuse: Option<&'static str>,
}

type Shared = Arc<Mutex<Coordinator>>;

/// The coordinator's socket, in a short directory (a socket path must fit in
/// about 100 bytes). It reads requests as strictly as the updater does and
/// takes part messages only.
fn coordinator() -> (tempfile::TempDir, PathBuf, Shared) {
    let dir = tempfile::Builder::new()
        .prefix("uo-")
        .tempdir_in("/tmp")
        .unwrap();
    let socket = dir.path().join("u.sock");
    let listener = UnixListener::bind(&socket).unwrap();
    let shared: Shared = Arc::default();
    let state = shared.clone();
    tokio::spawn(async move {
        loop {
            let Ok((stream, _)) = listener.accept().await else {
                return;
            };
            let state = state.clone();
            tokio::spawn(async move {
                let mut reader = BufReader::new(stream);
                let mut line = String::new();
                reader.read_line(&mut line).await.unwrap();
                let request: Request = serde_json::from_str(&line).unwrap();
                let response = match request.request {
                    Op::Relay { node, envelope, .. } => {
                        let mut state = state.lock().unwrap();
                        state.asked.push((node, envelope));
                        match state.refuse {
                            Some(code) => Response::failure(Failure::new(code, "no")),
                            None => Response::relayed(state.reply.clone()),
                        }
                    }
                    _ => Response::failure(Failure::new(Failure::CONFLICT, "not in this test")),
                };
                let mut text = serde_json::to_string(&response).unwrap();
                text.push('\n');
                reader.get_mut().write_all(text.as_bytes()).await.unwrap();
            });
        }
    });
    (dir, socket, shared)
}

/// Wait until the coordinator has been asked `count` times.
async fn asked(coordinator: &Shared, count: usize) {
    for _ in 0..100 {
        if coordinator.lock().unwrap().asked.len() >= count {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert_eq!(coordinator.lock().unwrap().asked.len(), count);
}

async fn gateway_frame(socket: &mut WebSocket, what: &str) -> Value {
    let frame = socket.next_json().await.expect(what);
    assert_gateway_frame(&frame);
    frame
}

async fn connect(api: &Api) -> WebSocket {
    match api.connect("/node/connect", &node_headers()).await {
        Connection::Open(socket) => *socket,
        Connection::Refused(response) => panic!("refused: {}", response.body),
    }
}

/// The node `NODE_ID` as `GET /api/updates` lists it.
async fn listed(api: &Api) -> Option<Value> {
    let updates = api
        .send("GET", "/api/updates", &browser_headers(), None)
        .await;
    assert_eq!(updates.status, 200, "{}", updates.body);
    updates.body["nodes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|node| node["id"] == NODE_ID)
        .cloned()
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_node_of_another_protocol_is_kept_for_the_envelope_alone() {
    let (_dir, socket, coordinator) = coordinator();
    let Some(cluster) = Cluster::start_with(GatewayOptions {
        without_node: true,
        env: vec![("PIRC_UPDATER_SOCKET", socket.display().to_string())],
        ..Default::default()
    })
    .await
    else {
        return;
    };
    let api = cluster.api();
    let newer = pirc_protocol::NODE_PROTOCOL_VERSION + 1;

    let mut node = connect(&api).await;
    // A registration of a later protocol: its other fields are not this
    // protocol's, only the envelope is read.
    let mut frame = register(newer, Some(json!({ "envelope": [1] })));
    frame["workspaces"] = json!("a shape of a later node protocol");
    node.send_json(&frame).await;
    let answer = gateway_frame(&mut node, "update_only").await;
    assert_eq!(
        answer,
        json!({ "type": "update_only", "envelope": 1,
            "nodeProtocol": pirc_protocol::NODE_PROTOCOL_VERSION })
    );
    let log = cluster.gateway_log();
    assert!(
        log.contains("update-only") && log.contains(&format!("\\\"{NODE_ID}\\\"")),
        "the Gateway says so in its log: {log}"
    );

    // No `registered`, no `modes`, no kept-logins request: nothing is
    // dispatched. Work frames of the ordinary link are ignored, and the link
    // stays open; a heartbeat is answered, as the only thing that comes back.
    for work in [
        json!({ "type": "activity", "sessions": [] }),
        json!({ "type": "event", "sessionId": "s", "event": { "type": "x" } }),
        json!({ "type": "agent_request", "requestId": "r", "sessionId": "s", "op": "memory.note" }),
        json!({ "type": "a_frame_of_a_later_node_protocol" }),
    ] {
        node.send_json(&work).await;
    }
    node.send_json(&json!({ "type": "heartbeat" })).await;
    let frames = node.until(|frame| frame["type"] == "heartbeat_ack").await;
    assert_eq!(frames, [json!({ "type": "heartbeat_ack" })], "{frames:?}");
    let nodes = api
        .send("GET", "/api/nodes", &browser_headers(), None)
        .await;
    assert_eq!(nodes.body["nodes"], json!([]), "not a registered node");

    // The updates page names it, reachable by the updater.
    let entry = listed(&api).await.expect("listed on the updates page");
    assert_eq!(entry["link"], "update_only");
    assert_eq!(entry["envelope"], json!([1]));
    assert_eq!(entry["nodeProtocol"], newer);
    assert_eq!(entry["version"], "0.11.0");
    // No participant has spoken yet.
    assert_eq!(entry["manualUpdate"], true);

    // A participant's message reaches the coordinator, which is told the
    // node; the coordinator's reply comes back on the same link.
    let reply = json!({ "type": "updater", "envelope": 1, "id": "c-1", "plan": null,
        "body": { "do": "preflight" } });
    coordinator.lock().unwrap().reply = Some(reply.clone());
    let message = envelope(
        "p-1",
        json!({ "hello": "from the participant", "n": [1, 2] }),
    );
    assert_node_frame(&message);
    node.send_json(&message).await;
    assert_eq!(
        gateway_frame(&mut node, "the coordinator's reply").await,
        reply
    );
    asked(&coordinator, 1).await;
    assert_eq!(
        coordinator.lock().unwrap().asked,
        [(NODE_ID.to_owned(), message)]
    );

    // A coordinator with nothing to say says nothing.
    coordinator.lock().unwrap().reply = None;
    node.send_json(&envelope("p-2", json!(null))).await;
    node.send_json(&json!({ "type": "heartbeat" })).await;
    let frames = node.until(|frame| frame["type"] == "heartbeat_ack").await;
    assert_eq!(frames.len(), 1, "{frames:?}");
    asked(&coordinator, 2).await;

    // What cannot be relayed is refused by name: an older updater that does
    // not take part messages, a version the Gateway does not accept, a
    // message larger than an envelope.
    coordinator.lock().unwrap().refuse = Some(Failure::INVALID);
    node.send_json(&envelope("p-3", json!({}))).await;
    assert_eq!(
        gateway_frame(&mut node, "unsupported").await,
        json!({ "type": "updater_refused", "id": "p-3", "code": "unsupported" })
    );
    let mut other_version = envelope("p-4", json!({}));
    other_version["envelope"] = json!(2);
    node.send_json(&other_version).await;
    assert_eq!(
        gateway_frame(&mut node, "version").await,
        json!({ "type": "updater_refused", "id": "p-4", "code": "version" })
    );
    let large = envelope(
        "p-5",
        json!("x".repeat(pirc_protocol::updater::ENVELOPE_MAX_BYTES)),
    );
    node.send_json(&large).await;
    assert_eq!(
        gateway_frame(&mut node, "too_large").await,
        json!({ "type": "updater_refused", "id": null, "code": "too_large" })
    );
    // Only the one the coordinator refused was asked.
    asked(&coordinator, 3).await;

    // The node is updated and registers with the Gateway's protocol: the
    // update-only link is replaced by an ordinary one.
    let mut updated = connect(&api).await;
    updated
        .send_json(&register(
            pirc_protocol::NODE_PROTOCOL_VERSION,
            Some(json!({ "envelope": [1] })),
        ))
        .await;
    assert_eq!(
        gateway_frame(&mut updated, "registered").await["type"],
        "registered"
    );
    let (code, reason) = node.closed().await;
    assert_eq!(
        (code, reason.as_str()),
        (4000, "replaced by new connection")
    );
    let entry = listed(&api).await.expect("listed");
    assert_eq!(entry["link"], "work");
    assert_eq!(entry["envelope"], json!([1]));
    // On the ordinary link envelope messages are relayed too.
    updated.send_json(&envelope("p-6", json!({}))).await;
    asked(&coordinator, 4).await;
    // The coordinator took them: the node has a participant.
    let entry = listed(&api).await.expect("listed");
    assert_eq!(entry["participant"], true);
    assert_eq!(entry["manualUpdate"], false);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_node_without_an_accepted_envelope_is_refused_and_named_for_a_manual_update() {
    let Some(cluster) = Cluster::start_with(GatewayOptions {
        without_node: true,
        ..Default::default()
    })
    .await
    else {
        return;
    };
    let api = cluster.api();
    let newer = pirc_protocol::NODE_PROTOCOL_VERSION + 1;
    for (updater, announced) in [
        (None, Value::Null),
        (Some(json!({ "envelope": [2, 3] })), json!([2, 3])),
    ] {
        let mut node = connect(&api).await;
        node.send_json(&register(newer, updater)).await;
        let (code, reason) = node.closed().await;
        assert_eq!(code, pirc_protocol::PROTOCOL_MISMATCH_CLOSE);
        assert_eq!(
            reason,
            format!(
                "node protocol {newer} != daemon {}",
                pirc_protocol::NODE_PROTOCOL_VERSION
            )
        );
        let entry = listed(&api).await.expect("named on the updates page");
        assert_eq!(entry["link"], "refused");
        assert_eq!(entry["envelope"], announced);
        assert_eq!(entry["nodeProtocol"], newer);
        assert_eq!(entry["version"], "0.11.0");
        assert_eq!(entry["manualUpdate"], true);
    }
    let log = cluster.gateway_log();
    assert!(log.contains("no update-only link"), "{log}");
    // Once it runs this Gateway's protocol it is no longer refused.
    let mut node = connect(&api).await;
    node.send_json(&register(pirc_protocol::NODE_PROTOCOL_VERSION, None))
        .await;
    assert_eq!(
        gateway_frame(&mut node, "registered").await["type"],
        "registered"
    );
    let entry = listed(&api).await.expect("listed");
    assert_eq!(entry["link"], "work");
    assert_eq!(entry["envelope"], Value::Null);
    assert_eq!(
        entry["manualUpdate"], true,
        "a node before 0.11.0 is updated by hand"
    );
}
