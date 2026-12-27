//! A snapshot plus the events after its watermark must add up to what a
//! client that was connected all along shows (docs/architecture/contracts.md,
//! 17: "Subscribing from the watermark leaves no gap").
//!
//! The Gateway is the real binary and the test plays the node, so the order
//! of the frames is fixed. A real node has this order too: it answers a
//! snapshot in a task of its own and reads the session file after its state
//! (crates/pirc-node/src/app.rs, `snapshot`), while events go out at once.
//! In each pair only the place of the same events differs: just before the
//! node's answer, or just after it (the control).

use pirc_conformance::{
    Cluster, FirstSend, GatewayOptions, NODE_ID, NODE_TOKEN, WebSocket, assert_node_frame,
    browser_headers, kept_browser_logins_answer, serve_first_send_idle,
};
use serde_json::{Value, json};

async fn send(socket: &mut WebSocket, frame: Value) {
    assert_node_frame(&frame);
    socket.send_json(&frame).await;
}

async fn register(cluster: &Cluster) -> WebSocket {
    let headers = [
        ("x-pirc-node-id", NODE_ID.to_owned()),
        ("authorization", format!("Bearer {NODE_TOKEN}")),
    ];
    let mut node = cluster
        .api()
        .connect("/node/connect", &headers)
        .await
        .open();
    send(
        &mut node,
        json!({
            "type": "register", "role": "node",
            "protocol": pirc_protocol::NODE_PROTOCOL_VERSION, "modes": ["directory"],
            "workspaces": [{ "id": "ws", "displayName": "Fake workspace", "mode": "directory" }],
        }),
    )
    .await;
    assert_eq!(node.next_json().await.unwrap()["type"], "registered");
    assert_eq!(node.next_json().await.unwrap()["type"], "modes");
    node
}

/// An event as a node sends it, at `sequence` in the node's own stream.
fn event(sequence: u64, kind: &str, data: Value) -> Value {
    json!({ "type": "event", "sessionId": "remote-1", "event": {
        "sessionId": "remote-1", "epoch": 1, "sequence": sequence, "timestamp": 1000 + sequence,
        "type": kind, "data": data } })
}

fn delta(sequence: u64, text: &str) -> Value {
    let delta = json!({ "type": "text_delta", "contentIndex": 0, "delta": text });
    let data = json!({ "type": "message_update", "assistantMessageEvent": delta });
    event(sequence, "pi_event", data)
}

/// The node's answer to the relayed snapshot request `id`: its state after
/// the first event, when the reply so far was "one " and the run went on.
fn snapshot_answer(id: &Value) -> Value {
    json!({ "type": "response", "requestId": id, "data": { "status": 200, "body": {
        "session": { "id": "remote-1", "runnerState": "ready" },
        "history": [], "interactions": [], "operations": [],
        "partialMessage": { "base": { "role": "assistant", "timestamp": 1000 },
            "content": { "0": { "type": "text", "text": "one " } } },
        "run": { "id": "run-1", "sessionId": "remote-1", "status": "running", "startedAt": 1000,
            "endedAt": null, "failureReason": null },
        "watermark": { "epoch": 1, "sequence": 1 },
    } } })
}

/// The next relayed snapshot request's id; other requests are answered.
async fn snapshot_request(node: &mut WebSocket) -> Value {
    loop {
        let frame = node.next_json().await.expect("node frame");
        if frame["type"] != "request" {
            continue;
        }
        if frame["data"]["url"]
            .as_str()
            .is_some_and(|url| url.split('?').next() == Some("/api/sessions/remote-1/snapshot"))
        {
            return frame["requestId"].clone();
        }
        let data = kept_browser_logins_answer(&frame["data"])
            .unwrap_or_else(|| json!({ "status": 200, "body": {} }));
        let answer = json!({ "type": "response", "requestId": frame["requestId"], "data": data });
        send(node, answer).await;
    }
}

/// A client opens the conversation while the reply is at "one ": it reads the
/// snapshot, then the events after the snapshot's watermark. The node reads
/// its state, and `events` leave either just before its answer (`ahead`) or
/// just after it; `later` always follows it.
async fn open(ahead: bool, events: Vec<Value>, later: Vec<Value>) -> Option<(Value, Vec<Value>)> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let options = GatewayOptions {
        without_node: true,
        ..Default::default()
    };
    let cluster = Cluster::start_with(options).await?;
    let api = cluster.api();
    let browser = browser_headers();
    let mut node = register(&cluster).await;
    let (started, ()) = tokio::join!(
        FirstSend::new(&api, &browser)
            .workspace("test:ws")
            .start_idle(),
        serve_first_send_idle(&mut node, "remote-1"),
    );
    send(&mut node, delta(1, "one ")).await;
    let request = {
        let (api, url) = (api.clone(), format!("{}/snapshot", started.base));
        tokio::spawn(async move { api.send("GET", &url, &browser_headers(), None).await })
    };
    let id = snapshot_request(&mut node).await;
    // The node reads its state here.
    let (before, after) = if ahead {
        (events, Vec::new())
    } else {
        (Vec::new(), events)
    };
    for event in before {
        send(&mut node, event).await;
    }
    send(&mut node, snapshot_answer(&id)).await;
    let snapshot = request.await.unwrap();
    assert_eq!(snapshot.status, 200, "{}", snapshot.body);
    for event in after.into_iter().chain(later) {
        send(&mut node, event).await;
    }
    send(&mut node, event(9, "last", json!({}))).await;
    let watermark = &snapshot.body["watermark"];
    let cursor = format!("{}:{}", watermark["epoch"], watermark["sequence"]);
    let path = format!("/api/events?sessionId={}&cursor={cursor}", started.id);
    let mut client = api.connect(&path, &browser).await.open();
    let mut frames = client.until(|frame| frame["type"] == "last").await;
    frames.pop();
    println!("snapshot at {cursor}, then {} events", frames.len());
    Some((snapshot.body, frames))
}

/// The text the client shows for the reply.
async fn shown_text(ahead: bool) -> Option<String> {
    let (snapshot, frames) = open(ahead, vec![delta(2, "two ")], vec![delta(3, "three")]).await?;
    let mut shown = snapshot["partialMessage"]["content"]["0"]["text"]
        .as_str()?
        .to_owned();
    for frame in frames {
        let delta = &frame["data"]["assistantMessageEvent"]["delta"];
        shown += delta.as_str().unwrap_or_default();
    }
    Some(shown)
}

/// Whether the snapshot or an event tells the client that the run ended.
async fn learns_the_end(ahead: bool) -> Option<bool> {
    let end = |sequence, kind: &str| event(sequence, "pi_event", json!({ "type": kind }));
    let events = vec![end(2, "agent_end"), end(3, "agent_settled")];
    let (snapshot, frames) = open(ahead, events, Vec::new()).await?;
    let told = |frame: &Value| frame["data"]["type"] == "agent_settled";
    Some(snapshot["run"]["status"] != "running" || frames.iter().any(told))
}

/// Whether the snapshot or an event tells the client of an open question.
async fn learns_of_a_question(ahead: bool) -> Option<bool> {
    let question = json!({ "id": "q1", "kind": "confirm", "status": "pending",
        "request": { "title": "Go on?" } });
    let events = vec![event(2, "interaction_created", question)];
    let (snapshot, frames) = open(ahead, events, Vec::new()).await?;
    let told = |frame: &Value| frame["type"] == "interaction_created";
    Some(!snapshot["interactions"].as_array()?.is_empty() || frames.iter().any(told))
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn text_ahead_of_the_answer_is_not_lost() {
    if let Some(shown) = shown_text(true).await {
        assert_eq!(shown, "one two three");
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn control_text_behind_the_answer_is_not_lost() {
    if let Some(shown) = shown_text(false).await {
        assert_eq!(shown, "one two three");
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn the_end_of_a_run_ahead_of_the_answer_is_not_lost() {
    if let Some(learned) = learns_the_end(true).await {
        assert!(learned, "the client never learns that the run ended");
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn control_the_end_of_a_run_behind_the_answer_is_not_lost() {
    if let Some(learned) = learns_the_end(false).await {
        assert!(learned, "the client never learns that the run ended");
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_question_ahead_of_the_answer_is_not_lost() {
    if let Some(learned) = learns_of_a_question(true).await {
        assert!(learned, "the client never learns of the open question");
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn control_a_question_behind_the_answer_is_not_lost() {
    if let Some(learned) = learns_of_a_question(false).await {
        assert!(learned, "the client never learns of the open question");
    }
}

/// A position from before a Gateway restart is not one in the new stream,
/// also before the node has registered again.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_cursor_from_before_a_restart_is_reset() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let options = GatewayOptions {
        without_node: true,
        ..Default::default()
    };
    let Some(mut cluster) = Cluster::start_with(options).await else {
        return;
    };
    let browser = browser_headers();
    let mut node = register(&cluster).await;
    let api = cluster.api();
    let (started, ()) = tokio::join!(
        FirstSend::new(&api, &browser)
            .workspace("test:ws")
            .start_idle(),
        serve_first_send_idle(&mut node, "remote-1"),
    );
    let snapshot = {
        let (api, url) = (api.clone(), format!("{}/snapshot", started.base));
        tokio::spawn(async move { api.send("GET", &url, &browser_headers(), None).await })
    };
    let id = snapshot_request(&mut node).await;
    send(&mut node, snapshot_answer(&id)).await;
    let watermark = snapshot.await.unwrap().body["watermark"].clone();
    drop(node);
    cluster.restart_gateway(false).await;
    // Low enough to be a position of the new stream too.
    let path = format!(
        "/api/events?sessionId={}&cursor={}:0",
        started.id, watermark["epoch"]
    );
    let mut client = cluster.api().connect(&path, &browser).await.open();
    assert_eq!(client.next_json().await.unwrap()["type"], "reset");
}
