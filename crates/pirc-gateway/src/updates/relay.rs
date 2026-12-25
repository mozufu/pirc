//! The relay between update participants and the coordinator (P48, P69).
//!
//! A participant is the updater on a node host; it reaches the Gateway
//! through its node's link (an `updater` frame, on an ordinary link or an
//! update-only one). The coordinator is the updater on the Gateway host,
//! reached through the control socket the Gateway already uses
//! (`PIRC_UPDATER_SOCKET`), which answers one request per connection. So a
//! participant's message becomes one [`Op::Relay`] request and the
//! coordinator's answer, if it has a message for that node, goes back on the
//! same link. The coordinator never opens a connection of its own: a
//! participant that waits for a message asks with a message of its own.
//!
//! The Gateway does not read the `body` of either. It checks the outer layer
//! (version, names, size) on every hop, and holds nothing: one message of a
//! node is in flight at a time and only [`MAX_RELAYS`] nodes at once, which
//! is the whole buffer. Anything that finds the allowance used, the
//! coordinator unreachable, or a coordinator that does not take part
//! messages is answered with an `updater_refused` frame, so the participant
//! knows to ask again later or to stop waiting.
//!
//! [`MAX_RELAYS`]: crate::nodes::MAX_RELAYS

use std::sync::Arc;
use std::time::Duration;

use pirc_protocol::updater::{
    ACCEPTED_ENVELOPE_VERSIONS, RefusalCode, UpdaterEnvelope, refusal_frame,
};
use pirc_update_plan::socket::{Failure, Op};
use serde_json::Value;

use super::plan::{answer_of, exchange, socket_path};
use crate::app::AppState;
use crate::nodes::Link;

/// The coordinator answers a relayed message within this long, or the
/// participant is told it is unavailable (it asks again).
const RELAY_LIMIT: Duration = Duration::from_secs(10);
const LOG_INTERVAL: Duration = Duration::from_secs(60);

/// Relay `envelope`, which node `node_id` sent on `link`, to the coordinator.
/// `speaks` is what the node announced: the coordinator's answer must be in
/// one of those versions. Returns at once; the answer is sent on `link`
/// when it comes.
pub(crate) fn from_node(
    app: &AppState,
    node_id: &str,
    link: &Arc<Link>,
    envelope: UpdaterEnvelope,
    speaks: Vec<u64>,
    registered: bool,
) {
    let id = envelope.id.clone();
    let refuse = |code: RefusalCode| {
        link.send_relayed(&refusal_frame(Some(&id), code));
    };
    if let Err(fault) = envelope.check(&ACCEPTED_ENVELOPE_VERSIONS) {
        return refuse(fault.into());
    }
    let Some(path) = socket_path(app) else {
        return refuse(RefusalCode::Unavailable);
    };
    let Some(slot) = app.nodes.relay_slot(node_id) else {
        return refuse(RefusalCode::Busy);
    };
    let (link, node) = (link.clone(), node_id.to_owned());
    let app = app.clone();
    tokio::spawn(async move {
        let _slot = slot;
        let op = Op::Relay {
            node: node.clone(),
            envelope: envelope.frame(),
            registered,
        };
        let answer = exchange(&path, op, RELAY_LIMIT).await;
        let outcome = outcome(&node, answer, &speaks);
        if outcome.is_ok() {
            // The coordinator took the message: this node has a
            // participant that takes part in plans.
            app.nodes.participant_seen(&node, crate::util::now_ms());
        }
        match outcome {
            Ok(Some(reply)) => {
                link.send_relayed(&reply.frame());
            }
            Ok(None) => {}
            Err(code) => {
                link.send_relayed(&refusal_frame(Some(&envelope.id), code));
            }
        }
    });
}

/// What the coordinator's answer to a relayed message means for the node:
/// its reply, nothing, or why the message was not passed on.
fn outcome(
    node: &str,
    answer: Option<Vec<u8>>,
    speaks: &[u64],
) -> Result<Option<UpdaterEnvelope>, RefusalCode> {
    let warn = |problem: &str| {
        crate::log::warn_event(
            "updater_relay_failed",
            format!("updater relay for node {node:?}: {problem}"),
        )
        .id("node", node)
        .emit_limited("updater relay", node, LOG_INTERVAL);
    };
    let Some(answer) = answer else {
        warn("the coordinator cannot be reached");
        return Err(RefusalCode::Unavailable);
    };
    let response = answer_of(&answer).map_err(|problem| {
        warn(&format!("the coordinator's answer was refused: {problem}"));
        RefusalCode::Unavailable
    })?;
    if let Some(failure) = response.error {
        return Err(match failure.code.as_str() {
            // An updater that does not know the request (an older one) or
            // says so.
            Failure::UNSUPPORTED | Failure::INVALID => {
                warn("the coordinator does not take part messages");
                RefusalCode::Unsupported
            }
            Failure::BUSY => RefusalCode::Busy,
            _ => {
                warn(&format!(
                    "the coordinator refused ({}): {:?}",
                    failure.code, failure.message
                ));
                RefusalCode::Unavailable
            }
        });
    }
    let Some(frame) = response.envelope else {
        return Ok(None);
    };
    let reply = match &frame {
        Value::Object(fields) if fields.get("type").and_then(Value::as_str) == Some("updater") => {
            serde_json::from_value::<UpdaterEnvelope>(frame.clone()).ok()
        }
        _ => None,
    };
    match reply.map(|reply| (reply.check(speaks), reply)) {
        Some((Ok(()), reply)) => Ok(Some(reply)),
        _ => {
            warn("the coordinator's reply is not an updater message the node can take");
            Err(RefusalCode::Unavailable)
        }
    }
}

#[cfg(test)]
mod tests;
