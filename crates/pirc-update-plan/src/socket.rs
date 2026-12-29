//! The updater's control socket (M10 step 6a): what the Gateway and the
//! coordinator say to each other. One JSON request per connection, one JSON
//! line back. The socket is a file in a volume that only the Gateway and the
//! updater mount, never an abstract socket (those are scoped to the network
//! namespace, which the chat node shares with the Gateway on Compose).
//!
//! The updater reads requests strictly (unknown fields are refused); the
//! Gateway reads answers leniently, since the Gateway is replaced in the
//! middle of a plan and the updater is not, so either side may be a release
//! ahead of the other.

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::State;

/// The protocol this crate speaks. An updater refuses a request of another
/// protocol and says which one it speaks.
pub const PROTOCOL: u32 = 1;
/// The longest request or answer line, in bytes.
pub const MAX_LINE_BYTES: usize = 256 * 1024;
/// Where the socket lives unless configured otherwise.
pub const DEFAULT_SOCKET: &str = "/run/pirc-updater/updater.sock";

/// A **ready** plan the owner has not approved ends this long after it became
/// ready: a management request and its grant live 5 and 15 minutes.
pub const READY_LIFETIME_SECONDS: i64 = 20 * 60;
/// **Update now** must start draining within this long after consent (P44).
pub const UPDATE_NOW_SECONDS: i64 = 15 * 60;
/// **Update when idle** waits this long unless the owner chose a deadline.
pub const WHEN_IDLE_DEFAULT_SECONDS: i64 = 24 * 3600;
/// The latest deadline an owner may choose for **Update when idle**.
pub const WHEN_IDLE_MAX_SECONDS: i64 = 7 * 24 * 3600;
/// The longest extra wait an owner may choose for a drain that overruns.
pub const MAX_EXTRA_MINUTES: u32 = 120;
/// How long the Gateway may take to drain before the owner's overrun choice
/// applies (step 6 item 4).
pub const DRAIN_LIMIT_SECONDS: i64 = 10 * 60;
/// How long past the drain limit runs have to reach their next tool
/// boundary, when the owner chose that, before the update is cancelled.
pub const TOOL_BOUNDARY_GRACE_SECONDS: i64 = 5 * 60;

/// One request.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Request {
    pub protocol: u32,
    pub request: Op,
}

impl Request {
    pub fn new(request: Op) -> Self {
        Self {
            protocol: PROTOCOL,
            request,
        }
    }
}

/// What the Gateway asks.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub enum Op {
    /// The active plan and the last one. (A struct variant, so that
    /// unknown fields are refused here too.)
    Status {},
    /// Prepare a plan to `version` (P44): the updater checks the release on
    /// GitHub itself and downloads it before the owner is asked. Nothing
    /// else comes from the Gateway.
    Prepare {
        version: String,
        #[serde(default)]
        prereleases: bool,
    },
    /// The owner approved this plan's digest through a bound grant that the
    /// Gateway has spent (P37).
    Consent(ConsentRequest),
    /// The owner said **Not now**, or cancelled before backing up.
    Cancel { plan: String },
    /// Makes the last plan `ready` again when it expired before it started
    /// (P37): the release is checked again and the pulled images must still
    /// be there; nothing is downloaded. The owner approves it as before.
    Renew { plan: String, digest: String },
    /// The Gateway has had no run in progress for a while: a plan waiting
    /// for **Update when idle** may start draining.
    Idle { plan: String },
    /// The Gateway holds its drain fence for this `draining` plan and no run
    /// is in progress.
    Drained { plan: String },
    /// The nodes that have a run in progress, so that a node that was away
    /// is not restarted in the middle of an answer. Sent only to an updater
    /// whose status lists `activity` under `accepts`.
    Activity { busy: Vec<String> },
    /// A participant's message (P48, P69), passed on by the Gateway from the
    /// link of node `node` without reading its body: `envelope` is the whole
    /// `updater` frame, at most `pirc_protocol::updater::ENVELOPE_MAX_BYTES`.
    /// The answer carries the coordinator's reply for that node, if it has
    /// one ([`Response::envelope`]). The coordinator speaks only when asked,
    /// so a participant that expects a message asks (polls) with its own.
    /// `registered` is whether the node's link is an ordinary one (work is
    /// dispatched to the node) rather than an update-only one; it is how
    /// the coordinator learns that a swapped node is healthy.
    Relay {
        node: String,
        envelope: Value,
        #[serde(default)]
        registered: bool,
    },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ConsentRequest {
    pub plan: String,
    pub digest: String,
    pub choice: Choice,
    /// For **Update when idle** only (RFC 3339); without it, 24 hours.
    #[serde(default)]
    pub deadline: Option<String>,
    pub overrun: Overrun,
}

/// When the owner wants the update to run.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Choice {
    /// Within 15 minutes (P44); inside the waiting period too (P54).
    Now,
    /// Once the installation is idle, before a deadline; only after the
    /// waiting period (P54).
    WhenIdle,
}

/// What happens when draining takes longer than its limit (step 6 item 2).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Overrun {
    /// Wait up to this many more minutes, then cancel.
    Wait {
        #[serde(rename = "extraMinutes")]
        extra_minutes: u32,
    },
    /// Stop runs at their next tool boundary: past the limit the Gateway
    /// asks the nodes to, and the update is cancelled when runs still go on
    /// after [`TOOL_BOUNDARY_GRACE_SECONDS`].
    ToolBoundary,
    /// Cancel the update.
    Cancel,
}

/// The consent the updater recorded with a plan.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ConsentRecord {
    pub choice: Choice,
    /// Draining must start before this (RFC 3339), or the plan expires.
    pub deadline: String,
    pub overrun: Overrun,
    /// When the updater accepted it (RFC 3339).
    pub at: String,
}

/// A drain under way, recorded with the `draining` state.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Drain {
    /// When the updater asked for the drain (RFC 3339).
    pub since: String,
    /// When the owner's overrun choice applies (RFC 3339).
    pub limit: String,
    /// When the updater gives up and aborts the plan (RFC 3339): the limit,
    /// or later by the extra wait the owner chose.
    pub until: String,
}

/// One answer: `status` or `plan` on success, `error` otherwise.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Response {
    pub protocol: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub status: Option<Status>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub plan: Option<PlanView>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<Failure>,
    /// The answer to [`Op::Relay`]: an `updater` frame for the node, if the
    /// coordinator has one to give.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub envelope: Option<Value>,
}

impl Response {
    pub fn status(status: Status) -> Self {
        Self {
            protocol: PROTOCOL,
            status: Some(status),
            ..Self::default()
        }
    }

    pub fn plan(plan: PlanView) -> Self {
        Self {
            protocol: PROTOCOL,
            plan: Some(plan),
            ..Self::default()
        }
    }

    /// The answer to a relayed message: the coordinator's reply, if any.
    pub fn relayed(envelope: Option<Value>) -> Self {
        Self {
            protocol: PROTOCOL,
            envelope,
            ..Self::default()
        }
    }

    pub fn failure(failure: Failure) -> Self {
        Self {
            protocol: PROTOCOL,
            error: Some(failure),
            ..Self::default()
        }
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    /// The updater's own version.
    pub version: String,
    /// The plan that is not over, if any.
    #[serde(default)]
    pub active: Option<PlanView>,
    /// The plan recorded last, when none is active.
    #[serde(default)]
    pub last: Option<PlanView>,
    /// The node hosts of the plan under way or rolled back, and how each is.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub hosts: Vec<HostState>,
    /// The roles of the services a native plan restarts on this host.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub restarts: Vec<String>,
    /// The services a plan restarts on this host whose state its backup
    /// does not hold.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub unsaved: Vec<String>,
    /// The requests of a later release this updater takes (`activity`).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub accepts: Vec<String>,
    /// The root of a native install.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub root: Option<String>,
}

/// One node host of a plan.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HostState {
    pub node: String,
    /// `updating`, `updated`, `restoring`, `failed`, `away`, `waiting` or
    /// `rolled_back`; a later updater may add more.
    pub state: String,
    /// The plan was rolled back and this host has not confirmed it: it takes
    /// no work until it does.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub held: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// A plan as the journal holds it. `plan` is the plan's JSON as written, so
/// the Gateway parses it and computes the digest itself.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanView {
    pub plan: Value,
    pub digest: String,
    pub state: State,
    /// When the state was recorded (RFC 3339).
    pub updated_at: String,
    #[serde(default)]
    pub note: String,
    /// When the release's waiting period ends (RFC 3339); before it, only
    /// **Update now** is accepted.
    #[serde(default)]
    pub waiting_until: Option<String>,
    /// When a `ready` or consented plan expires, or a `draining` one is
    /// aborted (RFC 3339).
    #[serde(default)]
    pub expires_at: Option<String>,
    #[serde(default)]
    pub consent: Option<ConsentRecord>,
    #[serde(default)]
    pub drain: Option<Drain>,
}

/// Why a request was refused.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Failure {
    /// One of the `code` constants below; read as text, so a newer updater
    /// may add codes.
    pub code: String,
    pub message: String,
}

impl Failure {
    /// The request does not parse or breaks a rule of its own.
    pub const INVALID: &'static str = "invalid";
    /// Another protocol: `message` names the updater's.
    pub const PROTOCOL: &'static str = "protocol";
    /// Another plan is active, or the updater is working.
    pub const BUSY: &'static str = "busy";
    /// No active plan has that ID.
    pub const NOT_FOUND: &'static str = "not_found";
    /// The plan is in another state, has another digest or another consent
    /// kind.
    pub const CONFLICT: &'static str = "conflict";
    /// The release or the choice is refused by the updater's own checks.
    pub const REFUSED: &'static str = "refused";
    /// The updater does not take this request (a part of the plan it does not
    /// run yet, or a request of a later release).
    pub const UNSUPPORTED: &'static str = "unsupported";
    /// Something failed on the updater's side.
    pub const INTERNAL: &'static str = "internal";

    pub fn new(code: &str, message: impl Into<String>) -> Self {
        Self {
            code: code.to_owned(),
            message: message.into(),
        }
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn requests_are_read_strictly() {
        let consent = json!({
            "protocol": 1,
            "request": {
                "op": "consent",
                "plan": "upd_0123456789abcdef0123456789abcdef",
                "digest": "ab",
                "choice": "when_idle",
                "deadline": "2026-12-14T00:00:00Z",
                "overrun": {"kind": "wait", "extraMinutes": 30},
            },
        });
        let renew = json!({"protocol": 1, "request": {"op": "renew", "plan": "p", "digest": "d"}});
        assert_eq!(
            serde_json::from_value::<Request>(renew).unwrap().request,
            Op::Renew {
                plan: "p".into(),
                digest: "d".into()
            }
        );
        let request: Request = serde_json::from_value(consent.clone()).unwrap();
        assert_eq!(serde_json::to_value(&request).unwrap(), consent);
        let Op::Consent(consent_request) = &request.request else {
            panic!("not a consent");
        };
        assert_eq!(consent_request.overrun, Overrun::Wait { extra_minutes: 30 });
        assert_eq!(
            serde_json::to_value(Request::new(Op::Status {})).unwrap(),
            json!({"protocol": 1, "request": {"op": "status"}})
        );
        let relay = json!({"protocol": 1, "request": {"op": "relay", "node": "gpu",
            "envelope": {"type": "updater", "envelope": 1, "id": "m", "plan": null, "body": [1]},
            "registered": true}});
        let parsed: Request = serde_json::from_value(relay.clone()).unwrap();
        assert_eq!(serde_json::to_value(&parsed).unwrap(), relay);
        assert_eq!(
            serde_json::to_value(Response::relayed(Some(json!({"type": "updater"})))).unwrap(),
            json!({"protocol": 1, "envelope": {"type": "updater"}})
        );
        assert_eq!(
            serde_json::to_value(Response::relayed(None)).unwrap(),
            json!({"protocol": 1})
        );
        for (op, expected) in [
            ("idle", Op::Idle { plan: "p".into() }),
            ("drained", Op::Drained { plan: "p".into() }),
        ] {
            let request = json!({"protocol": 1, "request": {"op": op, "plan": "p"}});
            assert_eq!(
                serde_json::from_value::<Request>(request).unwrap().request,
                expected
            );
        }
        for refused in [
            json!({"protocol": 1, "request": {"op": "status", "extra": 1}}),
            json!({"protocol": 1, "request": {"op": "status"}, "extra": 1}),
            json!({"protocol": 1, "request": {"op": "apply", "plan": "x"}}),
            json!({"protocol": 1, "request": {"op": "cancel"}}),
            json!({"protocol": 1, "request": {"op": "drained"}}),
            json!({"protocol": 1, "request": {"op": "renew", "plan": "x"}}),
            json!({"protocol": 1, "request": {"op": "idle", "plan": "x", "since": 1}}),
            json!({"protocol": 1, "request": {"op": "prepare", "version": "1.0.0", "images": []}}),
            json!({"protocol": 1, "request": {"op": "relay", "node": "gpu"}}),
            json!({"protocol": 1, "request": {"op": "relay", "node": "gpu", "envelope": {}, "x": 1}}),
        ] {
            assert!(
                serde_json::from_value::<Request>(refused.clone()).is_err(),
                "{refused}"
            );
        }
    }

    #[test]
    fn answers_are_read_leniently() {
        let answer = json!({
            "protocol": 1,
            "status": {"version": "0.11.0", "active": null, "later": true},
            "added": "by a newer updater",
        });
        let response: Response = serde_json::from_value(answer).unwrap();
        assert_eq!(response.status.unwrap().version, "0.11.0");
        let failure = Response::failure(Failure::new(Failure::BUSY, "working"));
        assert_eq!(
            serde_json::to_value(failure).unwrap(),
            json!({"protocol": 1, "error": {"code": "busy", "message": "working"}})
        );
    }
}
