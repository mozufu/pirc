use std::os::unix::fs::PermissionsExt;
use std::time::Duration;

use pirc_protocol::NodeMessage;
use pirc_protocol::updater::ENVELOPE_MAX_BYTES;
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixStream;

use crate::services::Node;

fn envelope(id: &str) -> Value {
    json!({ "type": "updater", "envelope": 1, "id": id, "plan": null, "body": { "ask": 1 } })
}

struct Participant {
    reader: BufReader<tokio::net::unix::OwnedReadHalf>,
    writer: tokio::net::unix::OwnedWriteHalf,
}

impl Participant {
    async fn connect(node: &Node) -> Self {
        let path = node.config.participant_socket.clone().unwrap();
        let stream = UnixStream::connect(path).await.unwrap();
        let (read, writer) = stream.into_split();
        Self {
            reader: BufReader::new(read),
            writer,
        }
    }

    async fn send(&mut self, line: &str) {
        self.writer.write_all(line.as_bytes()).await.unwrap();
        self.writer.write_all(b"\n").await.unwrap();
    }

    async fn line(&mut self) -> Value {
        let mut line = String::new();
        tokio::time::timeout(Duration::from_secs(5), self.reader.read_line(&mut line))
            .await
            .expect("a line in time")
            .unwrap();
        serde_json::from_str(&line).unwrap()
    }

    async fn ended(&mut self) -> bool {
        let mut rest = Vec::new();
        tokio::time::timeout(Duration::from_secs(5), self.reader.read_to_end(&mut rest))
            .await
            .expect("the connection ends")
            .is_ok()
    }
}

#[tokio::test]
async fn the_socket_is_owner_only_and_in_the_private_state_directory() {
    let (_dir, node) = crate::app::tests::workspace_test_node().await;
    let path = node.config.participant_socket.clone().unwrap();
    assert_eq!(path, node.config.state_dir.join("participant.sock"));
    let mode = std::fs::metadata(&path).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o600);
    let state = std::fs::metadata(&node.config.state_dir)
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(state & 0o077, 0, "the state directory is private");
    node.close().await;
    assert!(!path.exists(), "the socket goes with the node");
}

#[tokio::test]
async fn a_participants_message_goes_over_the_link_and_the_gateways_answer_comes_back() {
    let (_dir, node) = crate::app::tests::workspace_test_node().await;
    let mut participant = Participant::connect(&node).await;
    // No link: the participant is told at once, by the id it sent.
    participant.send(&envelope("m-0").to_string()).await;
    assert_eq!(
        participant.line().await,
        json!({ "type": "updater_refused", "id": "m-0", "code": "unavailable" })
    );
    // An ordinary link.
    let mut queue = node.link.open();
    node.link.set_registered(queue.id);
    participant.send(&envelope("m-1").to_string()).await;
    let sent = tokio::time::timeout(Duration::from_secs(5), queue.recv())
        .await
        .unwrap()
        .unwrap();
    let NodeMessage::Updater(sent) = serde_json::from_str(&sent).unwrap() else {
        panic!("not an updater frame: {sent}");
    };
    assert_eq!((sent.id.as_str(), sent.envelope), ("m-1", 1));
    assert_eq!(sent.body, json!({ "ask": 1 }));
    queue.written(&sent.frame().to_string());
    // The Gateway's answer, and its refusal, reach the participant.
    node.participant.deliver(
        &json!({ "type": "updater", "envelope": 1, "id": "a-1", "plan": null, "body": [1] }),
    );
    assert_eq!(participant.line().await["id"], "a-1");
    node.participant
        .deliver(&json!({ "type": "updater_refused", "id": "m-1", "code": "busy" }));
    assert_eq!(participant.line().await["code"], "busy");
    // An update-only link relays too, though nothing else is carried.
    let mut queue = node.link.open();
    node.link.set_update_only(queue.id, 1);
    assert!(node.link.is_update_only() && !node.link.is_registered());
    participant.send(&envelope("m-2").to_string()).await;
    let sent = tokio::time::timeout(Duration::from_secs(5), queue.recv())
        .await
        .unwrap()
        .unwrap();
    assert!(sent.contains(r#""id":"m-2""#), "{sent}");
    node.close().await;
}

#[tokio::test]
async fn what_is_not_an_envelope_is_refused_and_the_connection_stays() {
    let (_dir, node) = crate::app::tests::workspace_test_node().await;
    let mut queue = node.link.open();
    node.link.set_registered(queue.id);
    let mut participant = Participant::connect(&node).await;
    let mut other_version = envelope("m-v");
    other_version["envelope"] = json!(2);
    let mut bad_name = envelope("not a name");
    bad_name["plan"] = json!("x".repeat(65));
    for (line, id, code) in [
        ("not json".to_owned(), Value::Null, "invalid"),
        ("[1,2]".to_owned(), Value::Null, "invalid"),
        (
            json!({ "type": "heartbeat", "id": "h" }).to_string(),
            json!("h"),
            "invalid",
        ),
        (
            json!({ "type": "updater", "envelope": 1, "id": "m-x" }).to_string(),
            json!("m-x"),
            "invalid",
        ),
        (other_version.to_string(), json!("m-v"), "version"),
        (bad_name.to_string(), json!("not a name"), "invalid"),
    ] {
        participant.send(&line).await;
        let answer = participant.line().await;
        assert_eq!(
            answer,
            json!({ "type": "updater_refused", "id": id, "code": code }),
            "{line:.60}"
        );
    }
    // None of it reached the link.
    assert!(
        tokio::time::timeout(Duration::from_millis(100), queue.recv())
            .await
            .is_err()
    );
    // A good message still goes.
    participant.send(&envelope("m-ok").to_string()).await;
    assert!(queue.recv().await.unwrap().contains("m-ok"));
    node.close().await;
}

#[tokio::test]
async fn a_line_longer_than_an_envelope_ends_the_connection() {
    let (_dir, node) = crate::app::tests::workspace_test_node().await;
    let mut participant = Participant::connect(&node).await;
    // Larger than any envelope, without a newline in sight.
    participant
        .writer
        .write_all("x".repeat(ENVELOPE_MAX_BYTES + 10).as_bytes())
        .await
        .unwrap();
    assert_eq!(
        participant.line().await,
        json!({ "type": "updater_refused", "id": null, "code": "too_large" })
    );
    assert!(participant.ended().await);
    // The next participant is served.
    let mut next = Participant::connect(&node).await;
    next.send(&envelope("m-1").to_string()).await;
    assert_eq!(next.line().await["code"], "unavailable");
    node.close().await;
}

#[tokio::test]
async fn a_new_participant_replaces_the_old_one_and_a_busy_link_is_refused() {
    let (_dir, node) = crate::app::tests::workspace_test_node().await;
    let mut first = Participant::connect(&node).await;
    first.send(&envelope("a").to_string()).await;
    first.line().await;
    let mut second = Participant::connect(&node).await;
    second.send(&envelope("b").to_string()).await;
    second.line().await;
    assert!(first.ended().await, "the older connection is closed");
    // Only the newer one is delivered to.
    node.participant
        .deliver(&json!({ "type": "updater_refused", "id": "x", "code": "busy" }));
    assert_eq!(second.line().await["id"], "x");
    // A link with a backlog is refused as busy, not queued behind.
    let queue = node.link.open();
    node.link.set_registered(queue.id);
    let big = json!({ "type": "updater", "envelope": 1, "id": "fill", "plan": null,
        "body": "x".repeat(ENVELOPE_MAX_BYTES - 200) });
    for _ in 0..6 {
        second.send(&big.to_string()).await;
    }
    // Messages that are passed on get no answer; the one that finds the
    // backlog full is told so.
    assert_eq!(
        second.line().await,
        json!({ "type": "updater_refused", "id": "fill", "code": "busy" })
    );
    drop(queue);
    node.close().await;
}

#[tokio::test]
async fn the_socket_can_be_turned_off_and_a_stale_one_is_replaced() {
    let (dir, node) = crate::app::tests::workspace_test_node().await;
    let path = node.config.participant_socket.clone().unwrap();
    // The node went away without removing its socket (a crash).
    let state = path.parent().unwrap().to_owned();
    drop(node);
    let again = crate::app::tests::start_workspace_node(dir.path(), false).await;
    assert_eq!(again.config.state_dir, state);
    let mut participant = Participant::connect(&again).await;
    participant.send(&envelope("m").to_string()).await;
    assert_eq!(participant.line().await["code"], "unavailable");
    again.close().await;
}
