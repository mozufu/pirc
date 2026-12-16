//! The updater envelope (P48, P69): what an update participant on a node host
//! and the update coordinator on the Gateway host say to each other through
//! the node link, without the node or the Gateway understanding it.
//!
//! Only the **outer layer** is fixed, from 0.11.0 on:
//!
//! - a node announces the envelope versions it speaks in its `register`
//!   frame as `updater: { "envelope": [1] }`. That field never changes, so a
//!   Gateway of any later release recognises a 0.11.0 node whatever the node
//!   protocols are ([`UpdaterSupport::in_register`] reads it from the raw
//!   frame, before the node protocol is checked);
//! - a message is `{ "type": "updater", "envelope": 1, "id": …, "plan": …,
//!   "body": … }` ([`UpdaterEnvelope`]), at most [`ENVELOPE_MAX_BYTES`] as a
//!   frame, in both directions. `body` is any JSON value, opaque to the node
//!   and to the Gateway, which only carry it between the participant and the
//!   coordinator;
//! - the Gateway tells a node that cannot use the ordinary link, because the
//!   node protocols differ, that the link is **update-only** (`update_only`):
//!   it carries nothing but envelope messages (and heartbeats), and no work;
//! - a relay that cannot pass a message on says so with `updater_refused`
//!   ([`RefusalCode`]), so the participant does not wait for an answer.
//!
//! Every release before 1.0 accepts envelope version 1
//! ([`ACCEPTED_ENVELOPE_VERSIONS`]); a later release may drop a version only
//! after a release that warns about it on the updates page.
//!
//! These frames are additions to the node link: a peer that does not know
//! them ignores or refuses them as it does any unknown frame, and nothing
//! about the ordinary frames changes, so [`crate::NODE_PROTOCOL_VERSION`]
//! does not change with them.

use serde::{Deserialize, Serialize};
use serde_json::Value;

/// The envelope versions this build speaks (what a node announces).
pub const SPOKEN_ENVELOPE_VERSIONS: [u64; 1] = [1];
/// The envelope versions a Gateway of this build accepts: every release
/// before 1.0 accepts version 1 (P69).
pub const ACCEPTED_ENVELOPE_VERSIONS: [u64; 1] = [1];
/// The largest envelope frame, in bytes of its JSON text, on every hop
/// (participant to node, node to Gateway, Gateway to coordinator and back).
/// Plan steps are small (a step, a digest, a result, a log excerpt); 64 KiB
/// holds them with room, as an agent request and a browser input do, and is
/// far below the node link's 16 MiB frames and the control socket's 256 KiB
/// line, so a relay never fills a link or a line with one message.
pub const ENVELOPE_MAX_BYTES: usize = 64 * 1024;
/// The longest `id` and `plan`, in characters.
pub const ENVELOPE_ID_MAX_CHARS: usize = 64;
/// At most this many versions in `updater.envelope`; more are cut.
const ANNOUNCED_VERSIONS_MAX: usize = 16;

/// What a node says in `register` about the updater envelope.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpdaterSupport {
    /// The envelope versions the node speaks.
    pub envelope: Vec<u64>,
}

impl UpdaterSupport {
    /// What this build announces.
    pub fn this_binary() -> Self {
        Self {
            envelope: SPOKEN_ENVELOPE_VERSIONS.to_vec(),
        }
    }

    /// The highest version both the node speaks and `accepted` lists.
    pub fn common(&self, accepted: &[u64]) -> Option<u64> {
        self.envelope
            .iter()
            .copied()
            .filter(|version| accepted.contains(version))
            .max()
    }

    /// The `updater` field of a raw `register` frame, read leniently: a
    /// frame without it, or with it malformed, announces nothing, and
    /// entries that are not whole numbers are skipped. The Gateway reads
    /// this before it checks the node protocol, so a node whose other
    /// fields it cannot read still gets the update-only link.
    pub fn in_register(frame: &Value) -> Option<Self> {
        let versions = frame.get("updater")?.get("envelope")?.as_array()?;
        let envelope: Vec<u64> = versions
            .iter()
            .filter_map(Value::as_u64)
            .take(ANNOUNCED_VERSIONS_MAX)
            .collect();
        Some(Self { envelope })
    }
}

/// `deserialize_with` for the registration's `updater` field: a value that
/// is not a valid [`UpdaterSupport`] reads as absent, never as a failed
/// registration.
pub(crate) fn lenient_support<'de, D>(deserializer: D) -> Result<Option<UpdaterSupport>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let value = Value::deserialize(deserializer)?;
    Ok(serde_json::from_value(value).ok())
}

/// One updater message in either direction: the frame is the envelope with
/// `"type": "updater"` (see [`crate::NodeMessage::Updater`] and
/// [`crate::GatewayMessage::Updater`]).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct UpdaterEnvelope {
    /// The envelope version of this message.
    pub envelope: u64,
    /// Names the message; an answer repeats the id of what it answers.
    pub id: String,
    /// The update plan this is about (`upd_…`); `null` for a message that is
    /// not about a plan.
    #[serde(default)]
    pub plan: Option<String>,
    /// Opaque to the node and the Gateway.
    pub body: Value,
}

/// Why a message is not a valid envelope or may not be relayed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EnvelopeFault {
    /// The frame is larger than [`ENVELOPE_MAX_BYTES`].
    TooLarge,
    /// The version is not one the receiver accepts.
    Version,
    /// `id` or `plan` is not a short name.
    Name,
}

/// A name the envelope carries: 1 to [`ENVELOPE_ID_MAX_CHARS`] of ASCII
/// letters, digits and `_ - . :`.
fn short_name(text: &str) -> bool {
    (1..=ENVELOPE_ID_MAX_CHARS).contains(&text.len())
        && text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'.' | b':'))
}

impl UpdaterEnvelope {
    /// The frame as JSON text, with its `type`.
    pub fn frame(&self) -> Value {
        serde_json::json!({
            "type": "updater",
            "envelope": self.envelope,
            "id": self.id,
            "plan": self.plan,
            "body": self.body,
        })
    }

    /// The frame's size in bytes ([`ENVELOPE_MAX_BYTES`] bounds it).
    pub fn frame_bytes(&self) -> usize {
        self.frame().to_string().len()
    }

    /// Checks what a relay checks on every hop: the size of the frame, a
    /// version among `accepted`, and short names. The body is not read.
    pub fn check(&self, accepted: &[u64]) -> Result<(), EnvelopeFault> {
        if !accepted.contains(&self.envelope) {
            return Err(EnvelopeFault::Version);
        }
        if !short_name(&self.id) || self.plan.as_deref().is_some_and(|plan| !short_name(plan)) {
            return Err(EnvelopeFault::Name);
        }
        if self.frame_bytes() > ENVELOPE_MAX_BYTES {
            return Err(EnvelopeFault::TooLarge);
        }
        Ok(())
    }
}

/// Why a relay did not pass a message on (`updater_refused`). Read as text
/// by the receiver: a later release may add codes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RefusalCode {
    /// Not a valid envelope.
    Invalid,
    /// The frame is larger than [`ENVELOPE_MAX_BYTES`].
    TooLarge,
    /// The envelope version is not accepted.
    Version,
    /// There is no link to the Gateway (node side) or no coordinator to
    /// reach (Gateway side).
    Unavailable,
    /// The relay holds its bounded allowance of messages; try again.
    Busy,
    /// The coordinator does not take part messages (an older updater).
    Unsupported,
}

impl RefusalCode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Invalid => "invalid",
            Self::TooLarge => "too_large",
            Self::Version => "version",
            Self::Unavailable => "unavailable",
            Self::Busy => "busy",
            Self::Unsupported => "unsupported",
        }
    }
}

impl From<EnvelopeFault> for RefusalCode {
    fn from(fault: EnvelopeFault) -> Self {
        match fault {
            EnvelopeFault::TooLarge => Self::TooLarge,
            EnvelopeFault::Version => Self::Version,
            EnvelopeFault::Name => Self::Invalid,
        }
    }
}

/// The `updater_refused` frame: what could not be relayed (`id` of the
/// message, when it had a readable one) and why.
pub fn refusal_frame(id: Option<&str>, code: RefusalCode) -> Value {
    serde_json::json!({ "type": "updater_refused", "id": id, "code": code.as_str() })
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    fn envelope(body: Value) -> UpdaterEnvelope {
        UpdaterEnvelope {
            envelope: 1,
            id: "m-1".into(),
            plan: Some("upd_00112233445566778899aabbccddeeff".into()),
            body,
        }
    }

    #[test]
    fn a_node_announces_what_it_speaks() {
        assert_eq!(
            serde_json::to_value(UpdaterSupport::this_binary()).unwrap(),
            json!({ "envelope": [1] })
        );
        let node = UpdaterSupport {
            envelope: vec![1, 2],
        };
        assert_eq!(node.common(&[1]), Some(1));
        assert_eq!(node.common(&[1, 2]), Some(2));
        assert_eq!(node.common(&[3]), None);
        assert_eq!(UpdaterSupport { envelope: vec![] }.common(&[1]), None);
    }

    #[test]
    fn the_register_field_is_read_leniently_from_any_frame() {
        let read = |frame: Value| UpdaterSupport::in_register(&frame);
        // Whatever else the frame holds, as a later node protocol may change it.
        assert_eq!(
            read(
                json!({ "type": "register", "protocol": 99, "workspaces": "later",
                "updater": { "envelope": [1], "later": true } })
            ),
            Some(UpdaterSupport { envelope: vec![1] })
        );
        assert_eq!(
            read(json!({ "updater": { "envelope": [1, "x", -2, 2.5, 3] } })),
            Some(UpdaterSupport {
                envelope: vec![1, 3]
            })
        );
        for none in [
            json!({}),
            json!({ "updater": null }),
            json!({ "updater": 1 }),
            json!({ "updater": {} }),
            json!({ "updater": { "envelope": 1 } }),
            json!({ "updater": { "envelope": "1" } }),
        ] {
            assert_eq!(read(none.clone()), None, "{none}");
        }
        let many: Vec<u64> = (1..=100).collect();
        let cut = read(json!({ "updater": { "envelope": many } })).unwrap();
        assert_eq!(cut.envelope.len(), ANNOUNCED_VERSIONS_MAX);
    }

    #[test]
    fn a_message_is_checked_for_version_names_and_size() {
        assert_eq!(envelope(json!({ "step": "preflight" })).check(&[1]), Ok(()));
        assert_eq!(
            envelope(json!(null)).check(&[1]),
            Ok(()),
            "the body is any JSON value"
        );
        let mut other = envelope(json!({}));
        other.envelope = 2;
        assert_eq!(other.check(&[1]), Err(EnvelopeFault::Version));
        assert_eq!(other.check(&[1, 2]), Ok(()));
        for id in ["", "has space", "ü", &"x".repeat(65)] {
            let mut bad = envelope(json!({}));
            bad.id = id.into();
            assert_eq!(bad.check(&[1]), Err(EnvelopeFault::Name), "{id:?}");
            let mut bad = envelope(json!({}));
            bad.plan = Some(id.into());
            assert_eq!(bad.check(&[1]), Err(EnvelopeFault::Name), "{id:?}");
        }
        let mut no_plan = envelope(json!({}));
        no_plan.plan = None;
        assert_eq!(no_plan.check(&[1]), Ok(()));
        // The limit is on the whole frame.
        let at_limit = envelope(json!(""));
        let overhead = at_limit.frame_bytes();
        let fits = envelope(json!("x".repeat(ENVELOPE_MAX_BYTES - overhead)));
        assert_eq!(fits.frame_bytes(), ENVELOPE_MAX_BYTES);
        assert_eq!(fits.check(&[1]), Ok(()));
        let over = envelope(json!("x".repeat(ENVELOPE_MAX_BYTES - overhead + 1)));
        assert_eq!(over.check(&[1]), Err(EnvelopeFault::TooLarge));
    }

    #[test]
    fn a_refusal_names_its_message_and_why() {
        assert_eq!(
            refusal_frame(Some("m-1"), RefusalCode::Busy),
            json!({ "type": "updater_refused", "id": "m-1", "code": "busy" })
        );
        assert_eq!(
            refusal_frame(None, RefusalCode::from(EnvelopeFault::TooLarge)),
            json!({ "type": "updater_refused", "id": null, "code": "too_large" })
        );
    }
}
