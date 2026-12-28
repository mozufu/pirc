//! The update-only node link (P69): what the Gateway does with a node whose
//! node protocol differs from its own.

use pirc_protocol::updater::ENVELOPE_MAX_BYTES;
use tokio::sync::mpsc::UnboundedReceiver;

use super::*;
use crate::ws::Outgoing;

fn register_frame(protocol: Value, updater: Option<Value>) -> Value {
    let mut frame = json!({
        "type": "register", "role": "node", "protocol": protocol,
        "modes": ["directory"], "workspaces": [],
        "host": pirc_protocol::HostReport::this_binary(2104),
    });
    if let Some(updater) = updater {
        frame["updater"] = updater;
    }
    frame
}

/// A node connects and sends `frame` first.
fn connect(
    app: &AppState,
    node_id: &str,
    frame: Value,
) -> (LinkSession, UnboundedReceiver<Outgoing>) {
    static LINKS: AtomicU64 = AtomicU64::new(1);
    let (link, receiver) = Link::detached(LINKS.fetch_add(1, Ordering::Relaxed));
    let mut session = LinkSession {
        app: app.clone(),
        node_id: node_id.to_owned(),
        link,
        registered: false,
        update_only: None,
        ignored: false,
        seen: Arc::new(Mutex::new((Instant::now(), false))),
    };
    session.handle(Received::Text(frame.to_string()));
    (session, receiver)
}

fn send(session: &mut LinkSession, frame: &Value) {
    session.handle(Received::Text(frame.to_string()));
}

/// Every frame queued for the node so far, and a close if there was one.
fn drain(receiver: &mut UnboundedReceiver<Outgoing>) -> (Vec<Value>, Option<(u16, String)>) {
    let (mut frames, mut closed) = (Vec::new(), None);
    while let Ok(outgoing) = receiver.try_recv() {
        match outgoing {
            Outgoing::Text(text) => frames.push(serde_json::from_str(&text).unwrap()),
            Outgoing::Close(code, reason) => closed = Some((code, reason)),
        }
    }
    (frames, closed)
}

fn envelope(id: &str) -> Value {
    json!({ "type": "updater", "envelope": 1, "id": id, "plan": null, "body": { "step": "hello" } })
}

fn newer_protocol() -> Value {
    json!(NODE_PROTOCOL_VERSION + 1)
}

#[tokio::test]
async fn a_node_of_another_protocol_with_an_accepted_envelope_gets_an_update_only_link() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    // Whatever else its registration holds: only the envelope is read.
    let mut frame = register_frame(newer_protocol(), Some(json!({ "envelope": [1] })));
    frame["workspaces"] = json!("a shape of a later protocol");
    let (session, mut receiver) = connect(&app, "gpu", frame);
    let (frames, closed) = drain(&mut receiver);
    assert_eq!(closed, None);
    assert_eq!(
        frames,
        [json!({ "type": "update_only", "envelope": 1, "nodeProtocol": NODE_PROTOCOL_VERSION })]
    );
    assert_eq!(session.update_only, Some(1));
    // It is not a registered node: nothing can be dispatched to it.
    assert!(app.nodes.list().is_empty());
    assert!(app.nodes.get("gpu").is_none());
    let listed = app.nodes.update_only_list();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].id, "gpu");
    assert_eq!(
        listed[0].protocol,
        Some(i64::from(NODE_PROTOCOL_VERSION) + 1)
    );
    assert_eq!(
        listed[0].host,
        Some(pirc_protocol::HostReport::this_binary(2104))
    );
    assert!(app.nodes.refused_list().is_empty());
    // The page names it, reachable by the updater.
    let document = json!({ "nodes": crate::updates::nodes_document(&app) });
    let node = &document["nodes"][0];
    assert_eq!(node["id"], "gpu");
    assert_eq!(node["link"], "update_only");
    assert_eq!(node["envelope"], json!([1]));
    assert_eq!(node["nodeProtocol"], NODE_PROTOCOL_VERSION + 1);
    // No updater on its host has taken part yet: it is updated by hand,
    // until the coordinator answers a message of its participant (P66).
    assert_eq!(node["participant"], false);
    assert_eq!(node["manualUpdate"], true);
    app.nodes.participant_seen("gpu", crate::util::now_ms());
    let document = json!({ "nodes": crate::updates::nodes_document(&app) });
    assert_eq!(document["nodes"][0]["participant"], true);
    assert_eq!(document["nodes"][0]["manualUpdate"], false);
}

#[tokio::test]
async fn an_older_protocol_with_the_envelope_gets_one_too_and_ends_with_its_socket() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    let frame = register_frame(json!(9), Some(json!({ "envelope": [1, 7] })));
    let (session, mut receiver) = connect(&app, "gpu", frame);
    let (frames, _) = drain(&mut receiver);
    assert_eq!(frames[0]["type"], "update_only");
    assert_eq!(frames[0]["envelope"], 1, "the highest version both speak");
    session.closed();
    assert!(app.nodes.update_only_list().is_empty());
}

#[tokio::test]
async fn a_node_without_an_accepted_envelope_is_refused_as_before_and_named() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    for (id, updater) in [
        ("none", None),
        ("later", Some(json!({ "envelope": [2, 3] }))),
        ("empty", Some(json!({ "envelope": [] }))),
        ("broken", Some(json!({ "envelope": "1" }))),
    ] {
        let frame = register_frame(newer_protocol(), updater);
        let (_, mut receiver) = connect(&app, id, frame);
        let (frames, closed) = drain(&mut receiver);
        assert!(frames.is_empty(), "{id}: {frames:?}");
        let (code, reason) = closed.unwrap_or_else(|| panic!("{id} was not closed"));
        assert_eq!(code, PROTOCOL_MISMATCH_CLOSE, "{id}");
        assert!(reason.starts_with("node protocol "), "{reason}");
    }
    assert!(app.nodes.update_only_list().is_empty());
    assert_eq!(app.nodes.refused_list().len(), 4);
    // `PIRC_NODE_TOKENS` decides which of them the page names.
    let ids: Vec<_> = app.nodes.refused_list().into_iter().map(|n| n.id).collect();
    assert_eq!(ids, ["broken", "empty", "later", "none"]);
}

#[tokio::test]
async fn a_node_on_the_same_protocol_registers_as_always_and_keeps_its_versions() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    let frame = register_frame(
        json!(NODE_PROTOCOL_VERSION),
        Some(json!({ "envelope": [1] })),
    );
    let (session, mut receiver) = connect(&app, "gpu", frame);
    let (frames, _) = drain(&mut receiver);
    assert_eq!(frames[0]["type"], "registered");
    assert_eq!(session.update_only, None);
    let node = app.nodes.get("gpu").expect("registered");
    assert_eq!(node.updater, Some(UpdaterSupport { envelope: vec![1] }));
    assert!(app.nodes.update_only_list().is_empty());
    let document = json!({ "nodes": crate::updates::nodes_document(&app) });
    assert_eq!(document["nodes"][0]["link"], "work");
    assert_eq!(document["nodes"][0]["manualUpdate"], true);
    app.nodes.participant_seen("gpu", crate::util::now_ms());
    let document = json!({ "nodes": crate::updates::nodes_document(&app) });
    assert_eq!(document["nodes"][0]["manualUpdate"], false);
    // A node before 0.11.0 announces nothing and is updated by hand.
    let (_session, _receiver) = connect(
        &app,
        "old",
        register_frame(json!(NODE_PROTOCOL_VERSION), None),
    );
    let document = json!({ "nodes": crate::updates::nodes_document(&app) });
    let old = document["nodes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|node| node["id"] == "old")
        .unwrap();
    assert_eq!(old["envelope"], Value::Null);
    assert_eq!(old["manualUpdate"], true);
}

#[tokio::test]
async fn an_update_only_link_carries_nothing_but_updater_messages_and_heartbeats() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    let (mut session, mut receiver) = connect(
        &app,
        "gpu",
        register_frame(newer_protocol(), Some(json!({ "envelope": [1] }))),
    );
    drain(&mut receiver);
    // Work of the ordinary link, in this protocol's words or another's, is
    // ignored: no answer, no dispatch, and the link stays open.
    for frame in [
        json!({ "type": "model_start", "requestId": "r", "session": "s", "request": {} }),
        json!({ "type": "event", "sessionId": "s", "event": { "type": "x" } }),
        json!({ "type": "agent_request", "requestId": "r", "sessionId": "s", "op": "memory.note" }),
        json!({ "type": "activity", "sessions": [] }),
        json!({ "type": "response", "requestId": "r", "data": { "status": 200 } }),
        json!({ "type": "register", "role": "node", "protocol": NODE_PROTOCOL_VERSION }),
        json!({ "type": "a_frame_of_a_later_protocol", "anything": true }),
        json!([1, 2]),
        json!({}),
    ] {
        send(&mut session, &frame);
        let (frames, closed) = drain(&mut receiver);
        assert!(frames.is_empty() && closed.is_none(), "{frame}: {frames:?}");
    }
    assert!(session.ignored, "said so in the log once");
    assert!(app.nodes.list().is_empty());
    // A heartbeat is answered, and keeps the link alive.
    send(&mut session, &json!({ "type": "heartbeat" }));
    let (frames, _) = drain(&mut receiver);
    assert_eq!(frames, [json!({ "type": "heartbeat_ack" })]);
    // Anything but JSON closes it, as on any link.
    session.handle(Received::Text("not json".into()));
    assert_eq!(drain(&mut receiver).1.map(|(code, _)| code), Some(1007));
}

#[tokio::test]
async fn updater_messages_that_cannot_be_relayed_are_refused_by_name() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    let (mut session, mut receiver) = connect(
        &app,
        "gpu",
        register_frame(newer_protocol(), Some(json!({ "envelope": [1] }))),
    );
    drain(&mut receiver);
    let refused = |receiver: &mut UnboundedReceiver<Outgoing>| {
        let (frames, closed) = drain(receiver);
        assert!(closed.is_none());
        assert_eq!(frames.len(), 1, "{frames:?}");
        frames[0].clone()
    };
    // No coordinator on this installation.
    send(&mut session, &envelope("m-1"));
    assert_eq!(
        refused(&mut receiver),
        json!({ "type": "updater_refused", "id": "m-1", "code": "unavailable" })
    );
    // A version this Gateway does not accept, names that are not names.
    let mut other = envelope("m-2");
    other["envelope"] = json!(2);
    send(&mut session, &other);
    assert_eq!(refused(&mut receiver)["code"], "version");
    send(&mut session, &envelope("not a name"));
    assert_eq!(refused(&mut receiver)["code"], "invalid");
    // Missing fields.
    send(
        &mut session,
        &json!({ "type": "updater", "envelope": 1, "id": "m-3" }),
    );
    assert_eq!(
        refused(&mut receiver),
        json!({ "type": "updater_refused", "id": "m-3", "code": "invalid" })
    );
    // Larger than an envelope may be: refused before it is parsed.
    let mut large = envelope("m-4");
    large["body"] = json!("x".repeat(ENVELOPE_MAX_BYTES));
    send(&mut session, &large);
    assert_eq!(
        refused(&mut receiver),
        json!({ "type": "updater_refused", "id": null, "code": "too_large" })
    );
}

#[tokio::test]
async fn a_new_link_of_a_node_replaces_its_update_only_link() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    let (mut first, mut first_frames) = connect(
        &app,
        "gpu",
        register_frame(newer_protocol(), Some(json!({ "envelope": [1] }))),
    );
    drain(&mut first_frames);
    // The node was updated and registers with the Gateway's protocol.
    let (_second, _second_frames) = connect(
        &app,
        "gpu",
        register_frame(
            json!(NODE_PROTOCOL_VERSION),
            Some(json!({ "envelope": [1] })),
        ),
    );
    assert_eq!(
        drain(&mut first_frames).1,
        Some((4000, "replaced by new connection".to_owned()))
    );
    assert!(app.nodes.update_only_list().is_empty());
    assert!(app.nodes.get("gpu").is_some());
    // The old link's frames and close change nothing.
    send(&mut first, &json!({ "type": "heartbeat" }));
    first.closed();
    assert!(app.nodes.get("gpu").is_some());
    // And back: an ordinary link is replaced by an update-only one.
    let (_third, _third_frames) = connect(
        &app,
        "gpu",
        register_frame(newer_protocol(), Some(json!({ "envelope": [1] }))),
    );
    assert!(app.nodes.get("gpu").is_none());
    assert_eq!(app.nodes.update_only_list().len(), 1);
}

#[test]
fn the_relay_buffer_is_one_message_a_node_and_a_few_nodes() {
    let registry = Arc::new(NodeRegistry::default());
    let first = registry.relay_slot("a").expect("the first message");
    assert!(registry.relay_slot("a").is_none(), "one a node at a time");
    drop(first);
    let slot = registry.relay_slot("a").expect("free again");
    let mut others: Vec<_> = (1..MAX_RELAYS)
        .map(|n| registry.relay_slot(&format!("n{n}")).expect("room"))
        .collect();
    assert!(
        registry.relay_slot("late").is_none(),
        "{MAX_RELAYS} at once"
    );
    others.pop();
    assert!(registry.relay_slot("late").is_some());
    drop(slot);
}

/// Two machines with one identity: the first stays, the second is refused
/// with the reason, until the first stops answering.
#[tokio::test(start_paused = true)]
async fn a_second_machine_with_the_same_identity_is_refused() {
    let (app, _dir) = crate::test_support::app_with_models(json!({}));
    let register = |machine: char| {
        let mut frame = register_frame(json!(NODE_PROTOCOL_VERSION), None);
        frame["role"] = json!("node");
        frame["host"]["machine"] = json!(machine.to_string().repeat(64));
        frame
    };
    let (first, mut first_frames) = connect(&app, "gpu", register('a'));
    drain(&mut first_frames);
    let (second, mut second_frames) = connect(&app, "gpu", register('b'));
    let (frames, closed) = drain(&mut second_frames);
    assert_eq!(frames[0]["code"], "node_identity_in_use");
    assert_eq!(closed, Some((4409, "node_identity_in_use".to_owned())));
    assert_eq!(drain(&mut first_frames).1, None);
    assert!(app.nodes.duplicate_refused("gpu"));
    assert!(app.nodes.get("gpu").is_some());
    second.closed();
    // The first answers: it keeps the identity.
    tokio::task::yield_now().await;
    first.link.outbox.note_heard();
    tokio::time::sleep(PROBE_WAIT * 2).await;
    assert_eq!(drain(&mut first_frames).1, None);
    // The same machine reconnecting replaces its link, as ever.
    let (_again, mut again_frames) = connect(&app, "gpu", register('a'));
    assert!(drain(&mut first_frames).1.is_some());
    drain(&mut again_frames);
    // A first machine that no longer answers makes way.
    let (_third, _third_frames) = connect(&app, "gpu", register('b'));
    tokio::time::sleep(PROBE_WAIT * 2).await;
    assert!(app.nodes.get("gpu").is_none());
    let (_fourth, mut fourth_frames) = connect(&app, "gpu", register('b'));
    assert_eq!(drain(&mut fourth_frames).1, None);
    assert!(app.nodes.get("gpu").is_some());
}
