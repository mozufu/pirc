use std::path::PathBuf;
use std::sync::Mutex;

use pirc_protocol::updater::ENVELOPE_MAX_BYTES;
use pirc_update_plan::socket::{PROTOCOL, Request, Response};
use serde_json::json;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixListener;
use tokio::sync::mpsc::UnboundedReceiver;

use super::super::plan::UpdaterSocket;
use super::*;
use crate::ws::Outgoing;

fn line(response: &Response) -> Option<Vec<u8>> {
    let mut text = serde_json::to_vec(response).unwrap();
    text.push(b'\n');
    Some(text)
}

fn reply(version: u64) -> Value {
    json!({ "type": "updater", "envelope": version, "id": "r-1", "plan": null, "body": 7 })
}

#[test]
fn the_coordinators_answer_decides_what_the_node_gets() {
    let relayed = |response: &Response| outcome("gpu", line(response), &[1]);
    // A reply for the node, and none.
    let reply_frame = reply(1);
    let got = relayed(&Response::relayed(Some(reply_frame.clone())));
    assert_eq!(got.unwrap().unwrap().frame(), reply_frame);
    assert_eq!(relayed(&Response::relayed(None)), Ok(None));
    // A reply in a version the node does not speak, or not an envelope.
    for bad in [
        reply(2),
        json!({ "type": "updater", "envelope": 1 }),
        json!({ "type": "heartbeat" }),
        json!("text"),
        json!({ "type": "updater", "envelope": 1, "id": "", "plan": null, "body": 1 }),
    ] {
        assert_eq!(
            relayed(&Response::relayed(Some(bad.clone()))),
            Err(RefusalCode::Unavailable),
            "{bad}"
        );
    }
    // Its refusals.
    for (code, refusal) in [
        (Failure::UNSUPPORTED, RefusalCode::Unsupported),
        (Failure::INVALID, RefusalCode::Unsupported),
        (Failure::BUSY, RefusalCode::Busy),
        (Failure::INTERNAL, RefusalCode::Unavailable),
        (Failure::REFUSED, RefusalCode::Unavailable),
    ] {
        assert_eq!(
            relayed(&Response::failure(Failure::new(code, "no"))),
            Err(refusal),
            "{code}"
        );
    }
    // No answer, or one that is not an answer.
    assert_eq!(outcome("gpu", None, &[1]), Err(RefusalCode::Unavailable));
    assert_eq!(
        outcome("gpu", Some(b"not json\n".to_vec()), &[1]),
        Err(RefusalCode::Unavailable)
    );
}

/// What the stand-in coordinator was asked, and how it answers.
#[derive(Default)]
struct Coordinator {
    asked: Vec<(String, Value)>,
    /// Whether each message came over an ordinary link.
    registered: Vec<bool>,
    answer: Option<Response>,
    /// Hold the answer back until released (a message in flight).
    hold: Option<Arc<tokio::sync::Notify>>,
}

fn short_socket() -> PathBuf {
    let id = crate::util::uuid().replace('-', "");
    let dir = PathBuf::from("/tmp").join(format!("pr{}", &id[..10]));
    std::fs::create_dir_all(&dir).unwrap();
    dir.join("u.sock")
}

/// An app whose coordinator is a stand-in on a socket, read as strictly as
/// the updater reads.
fn fixture() -> (AppState, Arc<Mutex<Coordinator>>, tempfile::TempDir) {
    let (app, dir) = crate::test_support::app_with_models(json!({}));
    let socket = short_socket();
    app.slots.set(Arc::new(UpdaterSocket {
        path: Some(socket.clone()),
    }));
    let state = Arc::new(Mutex::new(Coordinator::default()));
    let listener = UnixListener::bind(&socket).unwrap();
    let shared = state.clone();
    tokio::spawn(async move {
        loop {
            let (stream, _) = listener.accept().await.unwrap();
            let shared = shared.clone();
            tokio::spawn(async move {
                let mut reader = BufReader::new(stream);
                let mut text = String::new();
                reader.read_line(&mut text).await.unwrap();
                let request: Request = serde_json::from_str(&text).unwrap();
                assert_eq!(request.protocol, PROTOCOL);
                let Op::Relay {
                    node,
                    envelope,
                    registered,
                } = request.request
                else {
                    panic!("not a relay");
                };
                let (answer, hold) = {
                    let mut state = shared.lock().unwrap();
                    state.asked.push((node, envelope));
                    state.registered.push(registered);
                    (state.answer.clone(), state.hold.clone())
                };
                if let Some(hold) = hold {
                    hold.notified().await;
                }
                let mut out =
                    serde_json::to_string(&answer.unwrap_or_else(|| Response::relayed(None)))
                        .unwrap();
                out.push('\n');
                reader.get_mut().write_all(out.as_bytes()).await.unwrap();
            });
        }
    });
    (app, state, dir)
}

async fn next(receiver: &mut UnboundedReceiver<Outgoing>) -> Value {
    let outgoing = tokio::time::timeout(Duration::from_secs(5), receiver.recv())
        .await
        .expect("a frame in time")
        .expect("an open link");
    match outgoing {
        Outgoing::Text(text) => serde_json::from_str(&text).unwrap(),
        Outgoing::Close(code, reason) => panic!("closed {code} {reason}"),
    }
}

fn message(id: &str) -> UpdaterEnvelope {
    UpdaterEnvelope {
        envelope: 1,
        id: id.into(),
        plan: Some("upd_00112233445566778899aabbccddeeff".into()),
        body: json!({ "ask": "next" }),
    }
}

#[tokio::test]
async fn a_participants_message_reaches_the_coordinator_and_its_reply_the_node() {
    let (app, coordinator, _dir) = fixture();
    coordinator.lock().unwrap().answer = Some(Response::relayed(Some(reply(1))));
    let (link, mut receiver) = Link::detached(1);
    from_node(&app, "gpu", &link, message("m-1"), vec![1], true);
    assert_eq!(next(&mut receiver).await, reply(1));
    let asked = coordinator.lock().unwrap().asked.clone();
    // The coordinator is told which node the message came from, and gets
    // the message as sent, body and all.
    assert_eq!(asked.len(), 1);
    assert_eq!(asked[0].0, "gpu");
    assert_eq!(asked[0].1, message("m-1").frame());
    // It is told the link was an ordinary one, and the node now counts as
    // having a participant, for a while.
    assert_eq!(coordinator.lock().unwrap().registered, [true]);
    let now = crate::util::now_ms();
    assert!(app.nodes.participants_present(now).contains("gpu"));
    assert!(
        !app.nodes
            .participants_present(now + crate::nodes::PARTICIPANT_PRESENT_MS + 1_000)
            .contains("gpu")
    );
    assert!(app.nodes.participants_present(now).len() == 1);
    // The slot is free again, and a coordinator with nothing to say says
    // nothing.
    coordinator.lock().unwrap().answer = None;
    from_node(&app, "gpu", &link, message("m-2"), vec![1], true);
    for _ in 0..100 {
        if coordinator.lock().unwrap().asked.len() == 2 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(coordinator.lock().unwrap().asked.len(), 2);
    tokio::time::sleep(Duration::from_millis(100)).await;
    assert!(receiver.try_recv().is_err());
}

#[tokio::test]
async fn one_message_of_a_node_is_in_flight_at_a_time() {
    let (app, coordinator, _dir) = fixture();
    let hold = Arc::new(tokio::sync::Notify::new());
    coordinator.lock().unwrap().hold = Some(hold.clone());
    coordinator.lock().unwrap().answer = Some(Response::relayed(Some(reply(1))));
    let (link, mut receiver) = Link::detached(1);
    from_node(&app, "gpu", &link, message("m-1"), vec![1], true);
    // The second message of the same node finds the allowance used.
    from_node(&app, "gpu", &link, message("m-2"), vec![1], true);
    assert_eq!(
        next(&mut receiver).await,
        json!({ "type": "updater_refused", "id": "m-2", "code": "busy" })
    );
    // Another node's message is not held up by it.
    let (other, mut other_frames) = Link::detached(2);
    from_node(&app, "laptop", &other, message("m-3"), vec![1], true);
    for _ in 0..100 {
        if coordinator.lock().unwrap().asked.len() == 2 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(coordinator.lock().unwrap().asked.len(), 2);
    // Release both held answers.
    for _ in 0..2 {
        hold.notify_one();
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(next(&mut receiver).await, reply(1));
    assert_eq!(next(&mut other_frames).await, reply(1));
}

#[tokio::test]
async fn a_message_that_cannot_be_relayed_is_refused_to_its_sender() {
    let (app, coordinator, _dir) = fixture();
    let (link, mut receiver) = Link::detached(1);
    // Checked here before the coordinator is asked.
    let mut version = message("m-1");
    version.envelope = 2;
    from_node(&app, "gpu", &link, version, vec![1, 2], true);
    assert_eq!(next(&mut receiver).await["code"], "version");
    let mut name = message("m-1");
    name.id = "no good".into();
    from_node(&app, "gpu", &link, name, vec![1], true);
    assert_eq!(
        next(&mut receiver).await,
        json!({ "type": "updater_refused", "id": "no good", "code": "invalid" })
    );
    let mut large = message("m-2");
    large.body = json!("x".repeat(ENVELOPE_MAX_BYTES));
    from_node(&app, "gpu", &link, large, vec![1], true);
    assert_eq!(next(&mut receiver).await["code"], "too_large");
    assert!(coordinator.lock().unwrap().asked.is_empty());
    // An updater that does not take part messages (an older one).
    coordinator.lock().unwrap().answer = Some(Response::failure(Failure::new(
        Failure::INVALID,
        "unknown op",
    )));
    from_node(&app, "gpu", &link, message("m-3"), vec![1], true);
    assert_eq!(
        next(&mut receiver).await,
        json!({ "type": "updater_refused", "id": "m-3", "code": "unsupported" })
    );
    // A reply the node cannot take.
    coordinator.lock().unwrap().answer = Some(Response::relayed(Some(reply(2))));
    from_node(&app, "gpu", &link, message("m-4"), vec![1], true);
    assert_eq!(next(&mut receiver).await["code"], "unavailable");
    // No coordinator listening.
    app.slots.set(Arc::new(UpdaterSocket {
        path: Some(PathBuf::from("/tmp/pirc-no-such-updater.sock")),
    }));
    from_node(&app, "gpu", &link, message("m-5"), vec![1], true);
    assert_eq!(
        next(&mut receiver).await,
        json!({ "type": "updater_refused", "id": "m-5", "code": "unavailable" })
    );
}
