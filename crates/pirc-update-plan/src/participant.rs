//! What a participant (the updater on a node host) and the coordinator (the
//! updater on the Gateway host) say to each other inside an updater
//! envelope (P48, P69; docs/architecture/contracts.md section 20). The
//! node and the Gateway never read these bodies.
//!
//! Two kinds go from the participant ([`Message`]), one comes back
//! ([`Step`]). The coordinator never opens a connection: it answers each
//! message with the step the plan's journal says that participant is at, so
//! a message that is lost, repeated or late changes nothing.
//!
//! Either side may be a release ahead of the other, so both read leniently:
//! unknown fields are ignored and an unknown phase or step reads as
//! `Other`, which each side treats as "do nothing and ask again".

use serde::{Deserialize, Serialize};

use crate::Plan;

/// The longest `error` a report carries, in characters.
pub const ERROR_MAX_CHARS: usize = 512;
/// A node that was away is caught up for this long after the plan that
/// updated the Gateway was committed on the Gateway host (P38, P44, P66).
pub const CATCH_UP_SECONDS: i64 = 14 * 24 * 3600;

/// How far a participant is with a plan.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    /// The release is checked and the archive for this host is unpacked.
    Prepared,
    BackedUp,
    /// Switching the release and restarting the service.
    Swapping,
    /// The new release runs and its service stayed up.
    Swapped,
    /// Swapped, and the node is registered with the Gateway.
    Healthy,
    Done,
    RolledBack,
    /// Putting the previous release and the backup back; `error` says why
    /// it did not work the last time. A coordinator that does not know this
    /// phase reads it as `Other` and keeps asking for the rollback.
    Restoring,
    /// What was prepared is dropped, or this host takes no part.
    Discarded,
    /// This host cannot go on; `error` says why.
    Failed,
    #[serde(other)]
    Other,
}

impl Phase {
    /// The phase counts as swapped: the node runs the new release.
    pub fn is_swapped(self) -> bool {
        matches!(self, Self::Swapped | Self::Healthy | Self::Swapping)
    }
}

/// A message of the participant (the envelope's `body`).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Message {
    /// The participant holds no plan: it is here, and this is what it runs.
    Hello {
        updater: String,
        installed: String,
        platform: String,
        #[serde(default)]
        role: Option<String>,
    },
    /// The participant holds the plan named by the envelope.
    Report {
        phase: Phase,
        #[serde(default)]
        installed: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        error: Option<String>,
    },
}

impl Message {
    /// A `failed` or `discarded` report's text, cut to [`ERROR_MAX_CHARS`].
    pub fn error_text(text: &str) -> String {
        text.chars().take(ERROR_MAX_CHARS).collect()
    }
}

/// What the participant is asked to do.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StepKind {
    Idle,
    Prepare,
    Backup,
    Swap,
    Wait,
    Commit,
    Rollback,
    Discard,
    CatchUp,
    Lapsed,
    #[serde(other)]
    Other,
}

/// How the node's link to the Gateway is, as the Gateway told the
/// coordinator with the message.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Link {
    /// Registered: work is dispatched to it.
    Work,
    /// The node protocols differ: only updater messages are carried.
    UpdateOnly,
    #[serde(other)]
    Other,
}

/// The coordinator's answer (the envelope's `body`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Step {
    pub kind: StepKindTag,
    pub step: StepKind,
    pub link: Link,
    /// The plan as the coordinator's journal holds it, when the step names
    /// one. The participant recomputes `digest` and checks the release on
    /// GitHub itself.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub plan: Option<Plan>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub digest: Option<String>,
    /// For `catch_up` and `lapsed`: when the owner approved the plan, or for
    /// a plan run by hand when it was started (RFC 3339). It is shown for
    /// information; the catch-up window does not start here.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub approved_at: Option<String>,
    /// For `catch_up` and `lapsed`: the last moment a catch-up may start,
    /// 14 days after the plan was committed on the Gateway host (RFC 3339).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub until: Option<String>,
}

/// The constant `"step"` of a [`Step`]'s `kind` field.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StepKindTag {
    Step,
}

impl Step {
    pub fn new(step: StepKind, link: Link) -> Self {
        Self {
            kind: StepKindTag::Step,
            step,
            link,
            plan: None,
            digest: None,
            approved_at: None,
            until: None,
        }
    }

    /// The step about `plan`, with its digest.
    pub fn about(step: StepKind, link: Link, plan: &Plan) -> Self {
        Self {
            plan: Some(plan.clone()),
            digest: Some(plan.digest().0),
            ..Self::new(step, link)
        }
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn the_messages_are_what_the_contract_says() {
        let hello = Message::Hello {
            updater: "0.11.0".to_owned(),
            installed: "0.11.0".to_owned(),
            platform: "linux-x86_64".to_owned(),
            role: Some("node".to_owned()),
        };
        assert_eq!(
            serde_json::to_value(&hello).unwrap(),
            json!({"kind": "hello", "updater": "0.11.0", "installed": "0.11.0",
                   "platform": "linux-x86_64", "role": "node"})
        );
        let report: Message = serde_json::from_value(
            json!({"kind": "report", "phase": "healthy", "installed": "0.11.1", "later": 1}),
        )
        .unwrap();
        assert_eq!(
            report,
            Message::Report {
                phase: Phase::Healthy,
                installed: Some("0.11.1".to_owned()),
                error: None
            }
        );
        // A phase a later release adds is read, not refused.
        let report: Message =
            serde_json::from_value(json!({"kind": "report", "phase": "paused"})).unwrap();
        assert!(matches!(
            report,
            Message::Report {
                phase: Phase::Other,
                ..
            }
        ));
    }

    #[test]
    fn a_step_reads_leniently() {
        let step: Step = serde_json::from_value(json!({
            "kind": "step", "step": "swap", "link": "update_only", "extra": true
        }))
        .unwrap();
        assert_eq!(step.step, StepKind::Swap);
        assert_eq!(step.link, Link::UpdateOnly);
        let step: Step = serde_json::from_value(json!({
            "kind": "step", "step": "teleport", "link": "mesh"
        }))
        .unwrap();
        assert_eq!((step.step, step.link), (StepKind::Other, Link::Other));
        assert!(serde_json::from_value::<Step>(json!({"kind": "hello"})).is_err());
    }
}
