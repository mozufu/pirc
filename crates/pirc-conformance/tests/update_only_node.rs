//! The node's side of the update-only link and the participant socket
//! (plans/updates.md step 6, P48, P69), with the test playing the Gateway.
//!
//! A node announces the updater envelope versions it speaks in `register`.
//! When the Gateway answers `update_only` instead of `registered`, the node
//! keeps the link for the envelope alone: it does no work, and the update
//! participant on its host, through the node's owner-only Unix socket, can
//! still exchange envelope messages with the Gateway. Not recorded in
//! snapshots.

use std::os::unix::fs::PermissionsExt;
use std::time::Duration;

use pirc_conformance::{FakeGateway, LoneNode, USER};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixStream;

struct Participant {
    reader: BufReader<tokio::net::unix::OwnedReadHalf>,
    writer: tokio::net::unix::OwnedWriteHalf,
}

impl Participant {
    async fn connect(node: &LoneNode) -> Self {
        let path = node.participant_socket();
        // On Linux a long path is reached through the directory's descriptor.
        let bound = pirc_protocol::SocketPath::new(&path).expect("a socket path");
        let mut stream = UnixStream::connect(&bound.path).await;
        for _ in 0..50 {
            if stream.is_ok() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
            stream = UnixStream::connect(&bound.path).await;
        }
        let (read, writer) = stream.expect("the participant socket").into_split();
        Self {
            reader: BufReader::new(read),
            writer,
        }
    }

    async fn send(&mut self, frame: &Value) {
        let mut text = frame.to_string();
        text.push('\n');
        self.writer.write_all(text.as_bytes()).await.unwrap();
    }

    async fn line(&mut self) -> Value {
        let mut line = String::new();
        tokio::time::timeout(Duration::from_secs(30), self.reader.read_line(&mut line))
            .await
            .expect("a line in time")
            .unwrap();
        serde_json::from_str(&line).unwrap()
    }
}

fn envelope(id: &str, body: Value) -> Value {
    json!({ "type": "updater", "envelope": 1, "id": id, "plan": null, "body": body })
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_node_on_an_update_only_link_does_no_work_and_relays_for_its_participant() {
    let server = FakeGateway::bind().await;
    let Some(node) = LoneNode::start(server.port()) else {
        return;
    };
    let mut gateway = server.accept().await;
    let register = gateway.recv().await;
    // The field that never changes from 0.11.0 on.
    assert_eq!(register["type"], "register");
    assert_eq!(register["updater"], json!({ "envelope": [1] }));
    // The socket is in the node's state directory, owner-only.
    let socket = node.participant_socket();
    let mode = std::fs::metadata(&socket).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o600);

    // The Gateway runs another node protocol and keeps the link for updates.
    gateway
        .send(&json!({ "type": "update_only", "envelope": 1,
            "nodeProtocol": pirc_protocol::NODE_PROTOCOL_VERSION + 1 }))
        .await;
    let mut participant = Participant::connect(&node).await;

    // No work: a relayed request is not answered, and nothing but heartbeats
    // comes from the node.
    gateway
        .send(&json!({ "type": "request", "requestId": "r-1",
            "data": { "method": "GET", "url": "/api/workspaces", "user": USER } }))
        .await;
    gateway.drain(Duration::from_secs(2)).await;
    for frame in &gateway.skipped {
        assert!(
            frame["type"] == "heartbeat",
            "an update-only link carries nothing else, got {frame}"
        );
    }

    // The participant's message reaches the Gateway as an envelope frame.
    let message = envelope("p-1", json!({ "hello": ["from", "the", "participant"] }));
    participant.send(&message).await;
    let received = gateway.recv_where(|frame| frame["type"] == "updater").await;
    assert_eq!(received, message);
    // The Gateway's answer, and its refusal of the next one, reach the participant.
    let answer = envelope("c-1", json!({ "do": "preflight" }));
    gateway.send(&answer).await;
    assert_eq!(participant.line().await, answer);
    participant.send(&envelope("p-2", json!(1))).await;
    gateway.recv_where(|frame| frame["id"] == "p-2").await;
    gateway
        .send(&json!({ "type": "updater_refused", "id": "p-2", "code": "unavailable" }))
        .await;
    assert_eq!(
        participant.line().await,
        json!({ "type": "updater_refused", "id": "p-2", "code": "unavailable" })
    );
    // What is not an envelope is refused by the node itself, by its id.
    participant
        .send(&json!({ "type": "heartbeat", "id": "p-3" }))
        .await;
    assert_eq!(
        participant.line().await,
        json!({ "type": "updater_refused", "id": "p-3", "code": "invalid" })
    );
    participant
        .send(&envelope(
            "p-4",
            json!("x".repeat(pirc_protocol::updater::ENVELOPE_MAX_BYTES)),
        ))
        .await;
    assert_eq!(participant.line().await["code"], "too_large");

    let log = node.log();
    assert!(
        log.contains("update-only"),
        "the node says so in its log: {log}"
    );
    assert!(
        !log.contains("registered with daemon"),
        "it never registered: {log}"
    );
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_participant_reaches_the_gateway_on_the_ordinary_link_too() {
    let server = FakeGateway::bind().await;
    let Some(node) = LoneNode::start(server.port()) else {
        return;
    };
    let mut gateway = server.accept().await;
    gateway.recv().await;
    let mut participant = Participant::connect(&node).await;
    // Before the Gateway answers there is no link to relay over.
    participant.send(&envelope("p-0", json!({}))).await;
    assert_eq!(
        participant.line().await,
        json!({ "type": "updater_refused", "id": "p-0", "code": "unavailable" })
    );
    gateway
        .send(
            &json!({ "type": "registered", "nodeId": pirc_conformance::NODE_ID,
            "models": { "providers": {} }, "mirrors": {} }),
        )
        .await;
    // `registered` is acted on once the node answers with its activity.
    gateway
        .recv_where(|frame| frame["type"] == "activity")
        .await;
    let message = envelope("p-1", json!({ "ask": "next" }));
    participant.send(&message).await;
    assert_eq!(
        gateway.recv_where(|frame| frame["type"] == "updater").await,
        message
    );
    let answer = envelope("c-1", json!([1, 2, 3]));
    gateway.send(&answer).await;
    assert_eq!(participant.line().await, answer);
}
