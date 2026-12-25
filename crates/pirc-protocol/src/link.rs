//! Frames on the node link (`/node/connect`), ported from
//! `apps/gateway/src/protocol-schema.ts`.

use indexmap::IndexMap;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

use crate::host::ChromiumReport;
use crate::inference::{AssistantDelta, InferenceErrorCode, InferenceRequest, Message};
use crate::mode::{Mode, ModeId};
use crate::models::Models;
use crate::reader::{ReaderDigest, ReaderError};
use crate::updater::{UpdaterEnvelope, UpdaterSupport};

/// Node → gateway. `Register` must be the first frame and only the first:
/// the receiver rejects a later one (TS parses registration separately).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(
    tag = "type",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum NodeMessage {
    Register(Registration),
    ModelStart {
        request_id: String,
        request: InferenceRequest,
        /// The Node session whose runner capability admitted the request. The
        /// Gateway attributes usage by this, never by `request.session_id`,
        /// which the agent chooses.
        session: String,
    },
    ModelCancel {
        request_id: String,
    },
    /// The keepalive. It may also carry a [`HostReport`] when the node's
    /// Chromium status changed while connected, so the Gateway's view follows
    /// it without a new registration (P53). An older Gateway of the same
    /// protocol ignores the extra field and answers as usual, and the field
    /// is left out of every ordinary heartbeat, so it needs no protocol
    /// bump. A value that is not a valid [`HostReport`] reads as absent and
    /// never closes the link.
    Heartbeat {
        #[serde(
            default,
            skip_serializing_if = "Option::is_none",
            deserialize_with = "lenient_host"
        )]
        host: Option<HostReport>,
    },
    /// The answer to a gateway `request`.
    Response {
        request_id: String,
        data: NodeHttpResponse,
    },
    /// A session event, by the node's own session id.
    Event {
        session_id: String,
        event: Map<String, Value>,
    },
    /// Every open run and write lease, sent whole on each change.
    Activity {
        sessions: Vec<SessionActivity>,
    },
    MemoryMirror {
        ledger_key: String,
        offset: u64,
        end: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        reset: Option<bool>,
        /// Ledger lines; malformed ones are skipped by the gateway, never fatal.
        lines: Vec<Value>,
    },
    /// An agent's allowlisted gateway operation (`area.action`).
    AgentRequest {
        request_id: String,
        session_id: String,
        op: String,
        #[serde(
            default,
            deserialize_with = "crate::opaque::present",
            skip_serializing_if = "Option::is_none"
        )]
        args: Option<Value>,
    },
    TerminalFrame {
        stream_id: String,
        #[serde(
            default,
            deserialize_with = "crate::opaque::present",
            skip_serializing_if = "Option::is_none"
        )]
        frame: Option<Value>,
    },
    TerminalClosed {
        stream_id: String,
        code: i64,
        reason: String,
    },
    /// A page the Node read for a pot's `web_read` (plans/security.md, Step
    /// 3b), for the Gateway's reader model. The Node sends it itself: the
    /// page's text and links never reach the agent. The Gateway answers
    /// with [`GatewayMessage::ReaderEnd`]. Limits: [`crate::reader`].
    ReaderStart {
        request_id: String,
        /// The Node session whose `web_read` this is; the Gateway finds
        /// the pot and its causal root from it, never from the page.
        session: String,
        /// The address the pot asked for.
        url: String,
        /// The address the page ended at, after redirects.
        final_url: String,
        title: String,
        /// The text of the page's accessibility tree, already cut.
        text: String,
        /// Absolute `http(s)` links found in the page; a digest keeps only
        /// these.
        links: Vec<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        question: Option<String>,
    },
    /// The read of [`NodeMessage::ReaderStart`] `request_id` is no longer
    /// wanted (its asker went away or stopped waiting). The Gateway stops
    /// the reader run, keeps nothing from it and sends no
    /// [`GatewayMessage::ReaderEnd`]. An unknown id is ignored.
    ReaderCancel {
        request_id: String,
    },
    /// An update participant's message for the update coordinator, relayed
    /// by the Gateway without reading its `body` (P69, [`crate::updater`]).
    /// Also valid on an update-only link.
    Updater(UpdaterEnvelope),
}

/// The registration a node sends first.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Registration {
    pub role: NodeRole,
    /// Absent from nodes before versioning (the gateway reads it as 1). Any
    /// integer parses, so another version is a mismatch, not a parse error.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub protocol: Option<i64>,
    pub workspaces: Vec<RegisteredWorkspace>,
    /// Mode ids this node is configured to accept; definitions come only
    /// from the gateway, never from this advertisement.
    pub modes: Vec<ModeId>,
    /// What this node runs, for update checks (M10 step 1). A node that
    /// leaves it out, or sends something that is not a [`HostReport`] (a
    /// field missing, of another type, or the whole value of another type),
    /// is shown as "version unknown"; the registration itself still parses.
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        deserialize_with = "lenient_host"
    )]
    pub host: Option<HostReport>,
    /// The updater envelope versions this node speaks (P69). A field that
    /// never changes from 0.11.0 on: the Gateway reads it from the raw frame
    /// before it checks `protocol` ([`UpdaterSupport::in_register`]). Absent
    /// from earlier nodes; a value that is not valid reads as absent.
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        deserialize_with = "crate::updater::lenient_support"
    )]
    pub updater: Option<UpdaterSupport>,
}

/// A host report that is a valid [`HostReport`], else `None`: a report must
/// never make the registration fail, so a node built with more, fewer or
/// differently typed fields still registers.
fn lenient_host<'de, D>(deserializer: D) -> Result<Option<HostReport>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let value = Value::deserialize(deserializer)?;
    Ok(serde_json::from_value(value).ok())
}

/// The product version, platform, schema and install kind a binary reports
/// about itself ([`HostReport::this_binary`]).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HostReport {
    pub version: String,
    pub platform: String,
    pub schema: i64,
    pub install_kind: String,
    /// The host Chromium against this release's minimum (P53). Absent from
    /// nodes before it; a value that is not a [`ChromiumReport`] reads as
    /// absent and never costs the rest of the report.
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        deserialize_with = "lenient_chromium"
    )]
    pub chromium: Option<ChromiumReport>,
    /// Which machine the node runs on (P77): the lowercase hex SHA-256 of a
    /// pirc-specific prefix and the OS machine ID, never the ID itself. The
    /// Gateway uses it only to tell that two nodes share a machine. Absent
    /// from nodes before it, and from a node that cannot read an ID; a value
    /// that is not a string reads as absent and never costs the rest of the
    /// report.
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        deserialize_with = "lenient_machine"
    )]
    pub machine: Option<String>,
}

/// A machine hash that is a string, else `None`. Whether it has the shape of
/// a hash is for the Gateway to check.
fn lenient_machine<'de, D>(deserializer: D) -> Result<Option<String>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let value = Value::deserialize(deserializer)?;
    Ok(serde_json::from_value(value).ok())
}

/// A Chromium report that is a valid [`ChromiumReport`], else `None`.
fn lenient_chromium<'de, D>(deserializer: D) -> Result<Option<ChromiumReport>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let value = Value::deserialize(deserializer)?;
    Ok(serde_json::from_value(value).ok())
}

impl HostReport {
    /// This binary's report, with the schema number of its own database. It
    /// says nothing about Chromium; a node adds that with
    /// [`HostReport::with_chromium`].
    pub fn this_binary(schema: i64) -> Self {
        Self {
            version: crate::host::PRODUCT_VERSION.to_owned(),
            platform: crate::host::platform(),
            schema,
            install_kind: crate::host::install_kind().to_owned(),
            chromium: None,
            machine: None,
        }
    }

    pub fn with_chromium(mut self, chromium: ChromiumReport) -> Self {
        self.chromium = Some(chromium);
        self
    }

    /// Adds the machine hash (P77), if one could be made.
    pub fn with_machine(mut self, machine: Option<String>) -> Self {
        self.machine = machine;
        self
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum NodeRole {
    Chat,
    Node,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RegisteredWorkspace {
    /// Private recovery root: newer gateway must fence unknown ownership.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub checkpoint_private: bool,
    pub id: String,
    pub display_name: String,
    pub mode: ModeId,
    /// The roles its agents can start in; absent when unknown.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub roles: Option<Vec<WorkspaceRole>>,
    /// Its repository's normalized `origin` ([`crate::normalize_origin`]);
    /// absent without one and from older nodes.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub repo: Option<String>,
    /// The key of its repository memory ledger, 16 lowercase hex digits:
    /// what the node's agents use for this workspace. Worktrees of one
    /// repository share it. The Gateway answers a session's mirror question
    /// only for its own workspace's key; it never shows the key to clients.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ledger_key: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceRole {
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub models: Option<Vec<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub thinking: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tools: Option<Vec<String>>,
    /// `workspace`: from the workspace's `.pirc/roles`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
    /// `node` or `builtin`: the role it replaces.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub overrides: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionActivity {
    pub id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub run: Option<SessionRun>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub write_lease: Option<bool>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SessionRun {
    Queued,
    Running,
    WaitingInput,
    Stopping,
}

/// Gateway → node.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(
    tag = "type",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum GatewayMessage {
    ModelDelta {
        request_id: String,
        delta: AssistantDelta,
    },
    /// `message` is always [`Message::Assistant`] (it carries `role`).
    ModelEnd {
        request_id: String,
        message: Message,
    },
    ModelError {
        request_id: String,
        code: InferenceErrorCode,
    },
    RegistrationError {
        status: u16,
        code: String,
        message: String,
    },
    Registered {
        node_id: String,
        models: Models,
        /// Acknowledged workspace-memory ledger offsets, by ledger key.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        mirrors: Option<IndexMap<String, u64>>,
    },
    /// The gateway-owned, validated catalog, after registration and on reload.
    Modes {
        modes: Vec<Mode>,
    },
    MemoryMirrorAck {
        ledger_key: String,
        watermark: u64,
        /// Quota rejection of this exact endpoint; older gateways omit this hint.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        rejected_end: Option<u64>,
    },
    Models {
        models: Models,
    },
    HeartbeatAck,
    /// A browser request to replay on the node's router.
    Request {
        request_id: String,
        data: NodeHttpRequest,
        /// The client's request id, for the node's log lines only. Absent
        /// when the Gateway asks on its own; a Node that does not know it
        /// ignores it.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        client_request: Option<String>,
    },
    TerminalOpen {
        stream_id: String,
        user: String,
        session_id: String,
        terminal_id: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        kind: Option<TerminalKind>,
    },
    TerminalInput {
        stream_id: String,
        #[serde(
            default,
            deserialize_with = "crate::opaque::present",
            skip_serializing_if = "Option::is_none"
        )]
        message: Option<Value>,
    },
    TerminalClose {
        stream_id: String,
    },
    AgentResponse {
        request_id: String,
        status: u16,
        #[serde(
            default,
            deserialize_with = "crate::opaque::present",
            skip_serializing_if = "Option::is_none"
        )]
        body: Option<Value>,
    },
    /// The answer to [`NodeMessage::ReaderStart`]: the validated digest,
    /// or why there is none.
    ReaderEnd {
        request_id: String,
        #[serde(with = "crate::reader::result")]
        result: Result<ReaderDigest, ReaderError>,
    },
    /// The update coordinator's message for an update participant, relayed
    /// without reading its `body` (P69, [`crate::updater`]).
    Updater(UpdaterEnvelope),
    /// The Gateway could not pass an `updater` message on, so its sender does
    /// not wait for an answer ([`crate::updater::RefusalCode`]). `id` is the
    /// message's, when it had a readable one.
    UpdaterRefused {
        #[serde(default)]
        id: Option<String>,
        code: String,
    },
    /// The node protocols differ and the Gateway keeps the link open for the
    /// updater envelope alone (instead of closing it with
    /// [`crate::PROTOCOL_MISMATCH_CLOSE`]), at envelope version `envelope`.
    /// It comes first and replaces `registered`: nothing but `updater`
    /// messages and heartbeats is carried, and no work is dispatched.
    /// `node_protocol` is the Gateway's, for the node's log.
    UpdateOnly {
        envelope: u64,
        node_protocol: u32,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum TerminalKind {
    Terminal,
    Browser,
}

/// An HTTP request the gateway replays on a node.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NodeHttpRequest {
    pub method: HttpMethod,
    /// Path and query, already rewritten to node-local ids.
    pub url: String,
    /// The authenticated user the gateway acts for.
    pub user: String,
    #[serde(
        default,
        deserialize_with = "crate::opaque::present",
        skip_serializing_if = "Option::is_none"
    )]
    pub payload: Option<Value>,
    /// A raw upload body, base64-encoded, with `content_type`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub body_base64: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub content_type: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum HttpMethod {
    Get,
    Post,
    Patch,
    Put,
    Delete,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct NodeHttpResponse {
    pub status: u16,
    /// Absent for an empty (204) response.
    #[serde(
        default,
        deserialize_with = "crate::opaque::present",
        skip_serializing_if = "Option::is_none"
    )]
    pub body: Option<Value>,
}

/// Internal query parameter pair appended by the Gateway to its node-side
/// `GET /api/sessions/:id/snapshot` request. A Node may return that one
/// answer in [`SnapshotChunkPart`]s on the same request id; the public API
/// and the node protocol version are unchanged and other requests never
/// opt in.
pub const SNAPSHOT_CHUNK_QUERY: &str = "pircChunked=1";
/// The single body key of a chunked snapshot response part: a
/// [`SnapshotChunkPart`] in a status 200 [`NodeHttpResponse`].
pub const SNAPSHOT_CHUNK_FIELD: &str = "pircChunkedSnapshot";
/// Maximum serialized response bytes in one part before base64.
pub const SNAPSHOT_CHUNK_BYTES: usize = 8 * 1024 * 1024;
/// Maximum cumulative serialized response bytes in one chunked snapshot:
/// the agent journal's 64 MiB cap plus 16 MiB for snapshot envelope and
/// live state.
pub const SNAPSHOT_CHUNK_MAX_BYTES: usize = 80 * 1024 * 1024;
/// Aggregate reassembly bytes allowed in chunked snapshots per node on the
/// Gateway (two maximum-size responses).
pub const SNAPSHOT_CHUNK_MAX_REASSEMBLY_BYTES: usize = 2 * SNAPSHOT_CHUNK_MAX_BYTES;
/// Maximum encoded chunk-frame bytes (base64 parts plus envelope) reserved
/// per node on the Node while outbound frames wait to be written (one
/// maximum-size snapshot plus envelope margin).
pub const SNAPSHOT_CHUNK_MAX_ENCODED_BYTES: usize = 112 * 1024 * 1024;
/// Maximum parts in one chunked snapshot.
pub const SNAPSHOT_CHUNK_MAX_PARTS: usize = 128;

/// One part of a chunked snapshot response inside the body of a
/// [`NodeMessage::Response`] with status 200: `{"pircChunkedSnapshot": …}`.
/// Concatenating the standard base64 decoded `data_base64` of parts
/// `0..count` in order yields the serialized [`NodeHttpResponse`] whose
/// length is `total_bytes`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SnapshotChunkPart {
    /// Zero-based part number.
    pub index: u32,
    /// Total number of parts.
    pub count: u32,
    /// Total bytes of the serialized response before base64.
    pub total_bytes: u64,
    /// Standard base64 of this part's bytes.
    pub data_base64: String,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::round_trip;
    use serde_json::json;

    #[test]
    fn keeps_a_null_payload_distinct_from_none() {
        let with_null = json!({ "type": "request", "requestId": "r",
            "data": { "method": "POST", "url": "/api/x", "user": "u", "payload": null } });
        let parsed = round_trip::<GatewayMessage>(&with_null).unwrap();
        let GatewayMessage::Request { data, .. } = parsed else {
            panic!("request expected");
        };
        assert_eq!(data.payload, Some(Value::Null));
        let without = json!({ "type": "request", "requestId": "r",
            "data": { "method": "GET", "url": "/api/x", "user": "u" } });
        round_trip::<GatewayMessage>(&without).unwrap();
    }

    #[test]
    fn the_client_request_of_a_relayed_request_is_optional_and_ignorable() {
        let mut frame = json!({ "type": "request", "requestId": "r",
            "data": { "method": "GET", "url": "/api/x", "user": "u" } });
        round_trip::<GatewayMessage>(&frame).unwrap();
        frame["clientRequest"] = json!("abcdefgh1234");
        round_trip::<GatewayMessage>(&frame).unwrap();
        // As a Node without a field reads a newer Gateway's frame.
        frame["someLaterField"] = json!("x");
        serde_json::from_value::<GatewayMessage>(frame).unwrap();
    }

    #[test]
    fn round_trips_node_frames() {
        for frame in [
            json!({ "type": "register", "role": "node", "protocol": 13, "modes": ["directory"],
                "workspaces": [{ "id": "w", "displayName": "W", "mode": "directory",
                    "roles": [{ "name": "default", "source": "workspace" }] }] }),
            json!({ "type": "heartbeat" }),
            json!({ "type": "response", "requestId": "r", "data": { "status": 204 } }),
            json!({ "type": "activity", "sessions": [{ "id": "s", "run": "waiting_input" }] }),
            json!({ "type": "agent_request", "requestId": "r", "sessionId": "s",
                "op": "memory.note" }),
            json!({ "type": "terminal_closed", "streamId": "t", "code": 0, "reason": "exit" }),
            json!({ "type": "reader_start", "requestId": "r", "session": "s",
                "url": "https://example.com/a", "finalUrl": "https://example.com/b",
                "title": "B", "text": "Hello", "links": ["https://example.com/c"],
                "question": "What is the date?" }),
            json!({ "type": "reader_start", "requestId": "r", "session": "s",
                "url": "https://example.com/a", "finalUrl": "https://example.com/a",
                "title": "", "text": "", "links": [] }),
            json!({ "type": "reader_cancel", "requestId": "r" }),
        ] {
            round_trip::<NodeMessage>(&frame).unwrap_or_else(|error| panic!("{frame}: {error}"));
        }
    }

    fn register_with_host(host: Option<Value>) -> Value {
        let mut frame = json!({ "type": "register", "role": "node", "protocol": 22,
            "modes": ["directory"], "workspaces": [] });
        if let Some(host) = host {
            frame["host"] = host;
        }
        frame
    }

    fn registered_host(frame: Value) -> Option<HostReport> {
        match serde_json::from_value::<NodeMessage>(frame).expect("the register frame parses") {
            NodeMessage::Register(registration) => registration.host,
            other => panic!("register expected, got {other:?}"),
        }
    }

    #[test]
    fn a_valid_host_report_is_kept_and_round_trips() {
        let host = json!({ "version": "0.10.0", "platform": "linux-x86_64", "schema": 7,
            "installKind": "archive" });
        let frame = register_with_host(Some(host));
        round_trip::<NodeMessage>(&frame).unwrap();
        assert_eq!(
            registered_host(frame),
            Some(HostReport {
                version: "0.10.0".to_owned(),
                platform: "linux-x86_64".to_owned(),
                schema: 7,
                install_kind: "archive".to_owned(),
                chromium: None,
                machine: None,
            })
        );
        // A field a later version adds is ignored, not an error.
        let more = json!({ "version": "0.11.0", "platform": "macos-arm64", "schema": 8,
            "installKind": "nix", "channel": "beta" });
        assert!(registered_host(register_with_host(Some(more))).is_some());
        assert!(registered_host(register_with_host(None)).is_none());
    }

    #[test]
    fn a_chromium_report_round_trips_and_a_bad_one_costs_only_itself() {
        use crate::host::{ChromiumReport, ChromiumStatus};
        let host = |chromium: Value| {
            json!({ "version": "0.11.0", "platform": "linux-x86_64", "schema": 7,
                "installKind": "archive", "chromium": chromium })
        };
        let report = ChromiumReport {
            minimum: "131.0.6778.0".to_owned(),
            version: Some("120.0.6099.109".to_owned()),
            status: ChromiumStatus::TooOld,
        };
        let sent = HostReport::this_binary(7).with_chromium(report.clone());
        let wire = serde_json::to_value(&sent).unwrap();
        assert_eq!(
            wire["chromium"],
            json!({ "minimum": "131.0.6778.0", "version": "120.0.6099.109",
                "status": "too_old" })
        );
        assert_eq!(
            registered_host(register_with_host(Some(wire))).and_then(|host| host.chromium),
            Some(report)
        );
        // No version when none could be read.
        let none = json!({ "minimum": "131.0.6778.0", "status": "unavailable" });
        assert_eq!(
            registered_host(register_with_host(Some(host(none)))).and_then(|host| host.chromium),
            Some(ChromiumReport {
                minimum: "131.0.6778.0".to_owned(),
                version: None,
                status: ChromiumStatus::Unavailable,
            })
        );
        // Whatever else it is, the rest of the report is kept.
        for bad in [
            json!(null),
            json!("131"),
            json!({ "minimum": "131.0.6778.0", "status": "fresh" }),
            json!({ "status": "ok" }),
            json!({ "minimum": 131, "status": "ok" }),
        ] {
            let parsed = registered_host(register_with_host(Some(host(bad.clone()))));
            assert_eq!(parsed.map(|host| host.chromium), Some(None), "{bad}");
        }
    }

    /// The machine hash (P77) is optional, additive and read leniently like
    /// `chromium`: no protocol bump, and a bad value never costs the report.
    #[test]
    fn a_machine_hash_is_optional_and_a_bad_one_costs_only_itself() {
        let hash = "a".repeat(64);
        let host = |machine: Value| {
            json!({ "version": "0.11.0", "platform": "linux-x86_64", "schema": 7,
                "installKind": "archive", "machine": machine })
        };
        let sent = HostReport::this_binary(7).with_machine(Some(hash.clone()));
        let wire = serde_json::to_value(&sent).unwrap();
        assert_eq!(wire["machine"], json!(hash));
        let parsed = registered_host(register_with_host(Some(wire)));
        assert_eq!(parsed.and_then(|host| host.machine), Some(hash));
        // Without one nothing is sent, and the report reads as before.
        let plain = serde_json::to_value(HostReport::this_binary(7)).unwrap();
        assert!(plain.get("machine").is_none(), "{plain}");
        let parsed = registered_host(register_with_host(Some(plain))).expect("kept");
        assert_eq!(parsed.machine, None);
        // Whatever else it is, the rest of the report is kept.
        for bad in [json!(null), json!(7), json!(["a"]), json!({ "id": "a" })] {
            let parsed = registered_host(register_with_host(Some(host(bad.clone()))));
            assert_eq!(parsed.map(|host| host.machine), Some(None), "{bad}");
        }
    }

    fn heartbeat_host(frame: Value) -> Option<HostReport> {
        match serde_json::from_value::<NodeMessage>(frame).expect("the heartbeat parses") {
            NodeMessage::Heartbeat { host } => host,
            other => panic!("heartbeat expected, got {other:?}"),
        }
    }

    /// The Chromium status follows a change while the node is connected
    /// (P53) on the heartbeat, with no protocol bump: a heartbeat without a
    /// report is the frame of every earlier node, and a gateway that does
    /// not know the field reads the new frame as a plain heartbeat.
    #[test]
    fn a_heartbeat_may_carry_a_host_report_and_needs_no_protocol_bump() {
        use crate::host::{ChromiumReport, ChromiumStatus};
        let plain = json!({ "type": "heartbeat" });
        round_trip::<NodeMessage>(&plain).unwrap();
        assert_eq!(heartbeat_host(plain), None);
        assert_eq!(
            serde_json::to_value(NodeMessage::Heartbeat { host: None }).unwrap(),
            json!({ "type": "heartbeat" })
        );
        let report = ChromiumReport {
            minimum: "131.0.6778.0".to_owned(),
            version: Some("140.0.7339.80".to_owned()),
            status: ChromiumStatus::Ok,
        };
        let sent = NodeMessage::Heartbeat {
            host: Some(HostReport::this_binary(7).with_chromium(report.clone())),
        };
        let wire = serde_json::to_value(&sent).unwrap();
        round_trip::<NodeMessage>(&wire).unwrap();
        assert_eq!(
            heartbeat_host(wire.clone()).and_then(|host| host.chromium),
            Some(report)
        );
        // The frame as a gateway of this protocol without the field reads it:
        // a unit variant, extra fields ignored.
        #[derive(Debug, PartialEq, Deserialize)]
        #[serde(tag = "type", rename_all = "snake_case")]
        enum Earlier {
            Heartbeat,
        }
        assert_eq!(
            serde_json::from_value::<Earlier>(wire).unwrap(),
            Earlier::Heartbeat
        );
        // Whatever else the field holds, it is a heartbeat that says nothing.
        for bad in [
            json!(null),
            json!("host"),
            json!(7),
            json!({ "version": "x" }),
            json!({ "version": 1, "platform": "p", "schema": 1, "installKind": "k" }),
        ] {
            let frame = json!({ "type": "heartbeat", "host": bad });
            assert_eq!(heartbeat_host(frame), None, "{bad}");
        }
    }

    /// A host report only informs update checks: whatever is wrong with it,
    /// the registration still parses, with no report.
    #[test]
    fn a_host_report_that_is_not_valid_never_fails_the_registration() {
        for host in [
            json!({ "version": "x" }),
            json!({}),
            json!({ "version": "0.10.0", "platform": "linux-x86_64", "schema": 7 }),
            json!({ "version": 10, "platform": "linux-x86_64", "schema": 7,
                "installKind": "archive" }),
            json!({ "version": "0.10.0", "platform": "linux-x86_64", "schema": "7",
                "installKind": "archive" }),
            json!({ "version": "0.10.0", "platform": "linux-x86_64", "schema": 7.5,
                "installKind": "archive" }),
            json!({ "version": null, "platform": null, "schema": null, "installKind": null }),
            json!(null),
            json!("0.10.0"),
            json!(7),
            json!(["0.10.0"]),
            json!(true),
        ] {
            let frame = register_with_host(Some(host.clone()));
            assert_eq!(registered_host(frame), None, "{host}");
        }
    }

    #[test]
    fn round_trips_gateway_frames() {
        for frame in [
            json!({ "type": "heartbeat_ack" }),
            json!({ "type": "modes", "modes": [crate::mode::default_work()] }),
            json!({ "type": "model_delta", "requestId": "r",
                "delta": { "type": "toolcall_end", "contentIndex": 0,
                    "toolCall": { "type": "toolCall", "id": "c", "name": "n", "arguments": {} } } }),
            json!({ "type": "model_error", "requestId": "r", "code": "limit_exceeded" }),
            json!({ "type": "model_end", "requestId": "r", "message": { "role": "assistant",
                "content": [{ "type": "text", "text": "hi" }], "api": "a", "provider": "p",
                "model": "m", "usage": { "input": 1, "output": 1, "cacheRead": 0,
                    "cacheWrite": 0, "totalTokens": 2 }, "stopReason": "stop",
                "timestamp": 1 } }),
            json!({ "type": "terminal_open", "streamId": "s", "user": "u", "sessionId": "x",
                "terminalId": "browser", "kind": "browser" }),
            json!({ "type": "agent_response", "requestId": "r", "status": 200,
                "body": { "result": 1 } }),
            json!({ "type": "reader_end", "requestId": "r", "result": { "ok": {
                "title": "T", "facts": ["f"], "answer": "a", "links": ["https://example.com/"] } } }),
            json!({ "type": "reader_end", "requestId": "r", "result": { "ok": {
                "facts": [], "links": [] } } }),
            json!({ "type": "reader_end", "requestId": "r", "result": { "error": {
                "code": "reader_unavailable", "message": "No reader model" } } }),
        ] {
            round_trip::<GatewayMessage>(&frame).unwrap_or_else(|error| panic!("{frame}: {error}"));
        }
    }

    #[test]
    fn reader_frames_parse_to_their_fields() {
        let frame: GatewayMessage = serde_json::from_value(json!({ "type": "reader_end",
            "requestId": "r", "result": { "error": { "code": "c", "message": "m" } } }))
        .unwrap();
        assert_eq!(
            frame,
            GatewayMessage::ReaderEnd {
                request_id: "r".into(),
                result: Err(ReaderError {
                    code: "c".into(),
                    message: "m".into()
                }),
            }
        );
        for invalid in [
            json!({ "type": "reader_end", "requestId": "r", "result": {} }),
            json!({ "type": "reader_end", "requestId": "r",
                "result": { "ok": { "facts": [], "links": [] }, "error": { "code": "c", "message": "m" } } }),
            json!({ "type": "reader_end", "requestId": "r",
                "result": { "ok": { "facts": [], "links": [], "extra": 1 } } }),
            json!({ "type": "reader_end", "requestId": "r", "result": { "Ok": {} } }),
        ] {
            assert!(
                serde_json::from_value::<GatewayMessage>(invalid.clone()).is_err(),
                "{invalid}"
            );
        }
        let start: NodeMessage = serde_json::from_value(json!({ "type": "reader_start",
            "requestId": "r", "session": "s", "url": "u", "finalUrl": "f", "title": "t",
            "text": "x", "links": [] }))
        .unwrap();
        let NodeMessage::ReaderStart { question, .. } = start else {
            panic!("reader_start expected");
        };
        assert_eq!(question, None);
    }
}
