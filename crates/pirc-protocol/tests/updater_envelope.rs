//! The outer layer of the updater envelope is fixed from 0.11.0 on (P69):
//! the frames in `fixtures/updater-envelope` must keep parsing, and keep
//! serializing to the same JSON, in every release before 1.0.

use std::path::Path;

use pirc_protocol::updater::{ACCEPTED_ENVELOPE_VERSIONS, ENVELOPE_MAX_BYTES};
use pirc_protocol::{GatewayMessage, NodeMessage, UpdaterSupport};
use serde_json::Value;

fn fixture(name: &str) -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/updater-envelope")
        .join(name);
    let text = std::fs::read_to_string(&path).unwrap_or_else(|error| panic!("{path:?}: {error}"));
    serde_json::from_str(&text).unwrap()
}

#[test]
fn a_node_registers_with_its_envelope_versions() {
    let frame = fixture("register.json");
    let parsed = pirc_protocol::round_trip::<NodeMessage>(&frame).unwrap();
    let NodeMessage::Register(registration) = parsed else {
        panic!("not a registration");
    };
    assert_eq!(
        registration.updater,
        Some(UpdaterSupport { envelope: vec![1] })
    );
    // What a node of this build announces is the fixture's field.
    assert_eq!(
        serde_json::to_value(UpdaterSupport::this_binary()).unwrap(),
        frame["updater"]
    );
    // Without the field a registration still parses (nodes before 0.11.0).
    let mut older = frame.clone();
    older.as_object_mut().unwrap().remove("updater");
    let NodeMessage::Register(older) = serde_json::from_value(older).unwrap() else {
        panic!("not a registration");
    };
    assert_eq!(older.updater, None);
    // A malformed field is absent, not a failed registration.
    let mut broken = frame;
    broken["updater"] = serde_json::json!({ "envelope": "1" });
    let NodeMessage::Register(broken) = serde_json::from_value(broken).unwrap() else {
        panic!("not a registration");
    };
    assert_eq!(broken.updater, None);
}

#[test]
fn a_gateway_reads_the_versions_whatever_the_node_protocol() {
    for name in ["register.json", "register-later-protocol.json"] {
        let support = UpdaterSupport::in_register(&fixture(name)).expect(name);
        assert_eq!(
            support.common(&ACCEPTED_ENVELOPE_VERSIONS),
            Some(1),
            "{name}"
        );
    }
    // The later frame is not a registration of this protocol at all.
    assert!(
        serde_json::from_value::<NodeMessage>(fixture("register-later-protocol.json")).is_err()
    );
}

#[test]
fn messages_keep_their_shape_in_both_directions() {
    let node = fixture("node-message.json");
    let parsed = pirc_protocol::round_trip::<NodeMessage>(&node).unwrap();
    let NodeMessage::Updater(envelope) = parsed else {
        panic!("not an updater message");
    };
    assert_eq!(envelope.check(&ACCEPTED_ENVELOPE_VERSIONS), Ok(()));
    assert_eq!(envelope.frame(), node);
    assert!(envelope.frame_bytes() < ENVELOPE_MAX_BYTES);

    let gateway = fixture("gateway-message.json");
    let parsed = pirc_protocol::round_trip::<GatewayMessage>(&gateway).unwrap();
    let GatewayMessage::Updater(envelope) = parsed else {
        panic!("not an updater message");
    };
    assert_eq!(envelope.plan, None);
    assert_eq!(envelope.frame(), gateway);
}

#[test]
fn the_gateways_own_frames_keep_their_shape() {
    for name in ["update-only.json", "refused.json"] {
        pirc_protocol::round_trip::<GatewayMessage>(&fixture(name)).expect(name);
    }
    let GatewayMessage::UpdateOnly {
        envelope,
        node_protocol,
    } = serde_json::from_value(fixture("update-only.json")).unwrap()
    else {
        panic!("not update_only");
    };
    assert_eq!((envelope, node_protocol), (1, 23));
}
