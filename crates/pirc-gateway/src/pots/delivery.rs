//! At-most-once delivery into a Node session for pots: a request that never
//! left the Gateway, or that the Node answered with an error, did not run; one
//! lost after it left (timeout, link loss) may have run, so it is uncertain.
//! It is sent again only when the Node says it does not hold it ([`held`]) and
//! the session's transcript does not show it.

use pirc_protocol::{HttpMethod, NodeHttpRequest};
use serde_json::Value;

use crate::app::App;
use crate::db::Session;
use crate::routes::urlencoding_component;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Sent {
    Delivered,
    /// It did not run: the reason.
    Refused(String),
    /// It did not leave the Gateway: the Node is away.
    Offline(String),
    /// The Node does not know the session: the message did not run.
    Gone(String),
    /// It may have run: the reason it is unknown.
    Uncertain(String),
}

pub async fn send(app: &App, session: &Session, user: &str, message: Value) -> Sent {
    if let Err(error) = app.require_writable(session) {
        return Sent::Refused(error.message);
    }
    let (Some(node_id), Some(remote)) = (&session.node_id, &session.pi_session_id) else {
        return Sent::Refused("The session has no node".into());
    };
    if app.nodes.get(node_id).is_none() {
        return Sent::Offline("Node is offline".into());
    }
    let request = NodeHttpRequest {
        method: HttpMethod::Post,
        url: format!("/api/sessions/{}/deliver", urlencoding_component(remote)),
        user: user.to_owned(),
        payload: Some(message),
        body_base64: None,
        content_type: None,
    };
    match app.nodes.request(node_id, request).await {
        Ok(response) if response.status < 400 => Sent::Delivered,
        Ok(response) if response.status == 404 => Sent::Gone("The session is gone".into()),
        Ok(response) => Sent::Refused(
            response
                .body
                .as_ref()
                .and_then(|body| body["error"]["message"].as_str())
                .map(str::to_owned)
                .unwrap_or_else(|| format!("{node_id} answered {}", response.status)),
        ),
        Err(error) if error.is_not_sent() && error.code == "node_offline" => {
            Sent::Offline(error.message)
        }
        Err(error) if error.is_not_sent() => Sent::Refused(error.message),
        Err(error) => Sent::Uncertain(error.message),
    }
}

/// Whether the Node is connected and answers that it has no such session.
pub async fn unknown_session(app: &App, node_id: &str, user: &str, remote: &str) -> bool {
    let request = NodeHttpRequest {
        method: HttpMethod::Get,
        url: format!("/api/sessions/{}/snapshot", urlencoding_component(remote)),
        user: user.to_owned(),
        payload: None,
        body_base64: None,
        content_type: None,
    };
    matches!(app.nodes.request(node_id, request).await, Ok(response) if response.status == 404)
}

/// Whether the Node is still bringing the wake into the session's transcript:
/// `Some(false)` when it does not hold it, so a wake the transcript does not
/// show never ran. `None` when it cannot say.
pub async fn held(app: &App, session: &Session, user: &str, wake_id: &str) -> Option<bool> {
    let (node_id, remote) = (session.node_id.as_ref()?, session.pi_session_id.as_ref()?);
    let request = NodeHttpRequest {
        method: HttpMethod::Get,
        url: format!(
            "/api/sessions/{}/deliveries/{}",
            urlencoding_component(remote),
            urlencoding_component(wake_id)
        ),
        user: user.to_owned(),
        payload: None,
        body_base64: None,
        content_type: None,
    };
    let response = app.nodes.request(node_id, request).await.ok()?;
    if response.status >= 400 {
        return None;
    }
    response.body?["held"].as_bool()
}

/// A pot's work on a Node, as [`tell_pot_works`] tells it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KnownWork {
    pub session_id: String,
    pub remote: String,
    pub owner: String,
    pub trust: String,
    pub preset: String,
}

/// Every pot work whose session is on `node_id`, and every work of a deleted
/// pot ([`super::tombstone`]), which is told with the Strict preset.
pub fn works_on(conn: &rusqlite::Connection, node_id: &str) -> rusqlite::Result<Vec<KnownWork>> {
    conn.prepare(
        "SELECT session_id,pi_session_id,owner_user,trust,preset FROM (
           SELECT w.session_id,s.pi_session_id,w.owner_user,w.trust,
             COALESCE(p.trust_preset,'strict') AS preset,w.created_at
           FROM pot_works w JOIN sessions s ON s.id=w.session_id
           LEFT JOIN pot_permissions p ON p.pot_id=w.pot_id
           WHERE s.node_id=?1 AND s.pi_session_id IS NOT NULL
           UNION ALL
           SELECT t.session_id,s.pi_session_id,t.owner_user,t.trust,'strict',t.created_at
           FROM pot_work_tombstones t JOIN sessions s ON s.id=t.session_id
           WHERE s.node_id=?1 AND s.pi_session_id IS NOT NULL
         ) ORDER BY created_at",
    )?
    .query_map([node_id], |r| {
        Ok(KnownWork {
            session_id: r.get(0)?,
            remote: r.get(1)?,
            owner: r.get(2)?,
            trust: r.get(3)?,
            preset: r.get(4)?,
        })
    })?
    .collect()
}

/// Tell a Node that just registered which of its sessions are pot works,
/// with their trust and the pot's preset. A Node that kept no record of a
/// work (one opened before it kept them, or whose store was reset) then
/// gates its tools and confines its network before the next instruction.
/// A failure is logged; the next instruction records the work too.
pub async fn tell_pot_works(app: &App, node_id: &str) {
    let works = match works_on(&app.db.lock(), node_id) {
        Ok(works) => works,
        Err(error) => {
            crate::log::warn_event("node_not_told", format!("pot works on {node_id}: {error}"))
                .id("node", node_id)
                .emit();
            return;
        }
    };
    for work in works {
        let request = NodeHttpRequest {
            method: HttpMethod::Post,
            url: format!(
                "/api/sessions/{}/pot-work",
                urlencoding_component(&work.remote)
            ),
            user: work.owner.clone(),
            payload: Some(serde_json::json!({
                "trust": work.trust,
                "trustPreset": work.preset,
            })),
            body_base64: None,
            content_type: None,
        };
        let failure = match app.nodes.request(node_id, request).await {
            Ok(response) if response.status < 400 => None,
            Ok(response) => Some((Some(response.status), None)),
            Err(error) => Some((None, Some(error.code))),
        };
        if let Some((status, code)) = failure {
            let mut line = crate::log::warn_event(
                "node_not_told",
                format!("pot work session {} not told to {node_id}", work.session_id),
            )
            .id("session", &work.session_id)
            .id("node", node_id);
            if let Some(status) = status {
                line = line.field("status", status);
            }
            if let Some(code) = code {
                line = line.code(code);
            }
            line.emit();
        }
    }
}
