//! A pot's browser profile (plans/security.md, Step 6, P49). The Node
//! chooses a session's browser profile from what the Gateway tells it:
//!
//! - which pot a session belongs to: sent when the Gateway creates the
//!   session ([`crate::dispatch::start_session`]), with each pot instruction
//!   (`details.potId`), and, for sessions a Node may have no record of, when
//!   the Node registers ([`tell_node`]);
//! - which pots keep their browser logins (`trust.keepBrowserLogins`): sent
//!   to every connected Node when the setting changes or the pot is deleted
//!   ([`kept_changed`]), and as the owner's whole list when a Node registers,
//!   which also catches a change made while it was away.
//!
//! A failure is logged: the next registration tells the Node again. A Node
//! that does not know a pot keeps its logins gives its sessions a temporary
//! profile, never a workspace's.

use pirc_protocol::HttpMethod;
use rusqlite::Connection;
use serde_json::json;

use crate::app::App;
use crate::dispatch::node_request;
use crate::routes::urlencoding_component;

/// A pot's session on a Node, as [`sessions_on`] lists it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PotSession {
    pub remote: String,
    pub pot_id: String,
    pub owner: String,
}

/// Every session of a pot on `node_id`: pots' own sessions and the work
/// they opened.
pub fn sessions_on(conn: &Connection, node_id: &str) -> rusqlite::Result<Vec<PotSession>> {
    conn.prepare(
        "SELECT s.pi_session_id,r.pot_id,p.owner_user
         FROM pot_runtime r JOIN pots p ON p.id=r.pot_id JOIN sessions s ON s.id=r.session_id
         WHERE s.node_id=?1 AND s.pi_session_id IS NOT NULL
         UNION ALL
         SELECT s.pi_session_id,w.pot_id,w.owner_user
         FROM pot_works w JOIN sessions s ON s.id=w.session_id
         WHERE s.node_id=?1 AND s.pi_session_id IS NOT NULL",
    )?
    .query_map([node_id], |r| {
        Ok(PotSession {
            remote: r.get(0)?,
            pot_id: r.get(1)?,
            owner: r.get(2)?,
        })
    })?
    .collect()
}

/// The owners' pots that keep their browser logins: `(owner, pot ids)` for
/// every owner with a pot, pot ids sorted.
pub fn kept_by_owner(conn: &Connection) -> rusqlite::Result<Vec<(String, Vec<String>)>> {
    let mut owners: Vec<(String, Vec<String>)> = Vec::new();
    let rows = conn
        .prepare(
            "SELECT p.owner_user,p.id,m.keep_browser_logins
             FROM pots p JOIN pot_permissions m ON m.pot_id=p.id ORDER BY p.owner_user,p.id",
        )?
        .query_map([], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, bool>(2)?,
            ))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    for (owner, pot, keep) in rows {
        if owners.last().is_none_or(|(last, _)| *last != owner) {
            owners.push((owner, Vec::new()));
        }
        if keep && let Some((_, kept)) = owners.last_mut() {
            kept.push(pot);
        }
    }
    Ok(owners)
}

fn warn(what: &str, node_id: &str, reason: &str) {
    crate::log::warn(&format!("{what} not told to {node_id}: {reason}"));
}

/// Tell a Node that just registered which of its sessions belong to which
/// pot and which pots keep their browser logins.
pub async fn tell_node(app: &App, node_id: &str) {
    let (sessions, owners) = {
        let conn = app.db.lock();
        match (sessions_on(&conn, node_id), kept_by_owner(&conn)) {
            (Ok(sessions), Ok(owners)) => (sessions, owners),
            (Err(error), _) | (_, Err(error)) => {
                warn("pot browser profiles", node_id, &error.to_string());
                return;
            }
        }
    };
    for session in sessions {
        let told = node_request(
            app,
            node_id,
            &session.owner,
            HttpMethod::Post,
            format!(
                "/api/sessions/{}/pot",
                urlencoding_component(&session.remote)
            ),
            Some(json!({ "potId": session.pot_id })),
        )
        .await;
        if let Err(failure) = told {
            warn("a pot's session", node_id, &failure.0);
        }
    }
    for (owner, kept) in owners {
        let told = node_request(
            app,
            node_id,
            &owner,
            HttpMethod::Post,
            "/api/pot-browser-profiles".into(),
            Some(json!({ "potIds": kept })),
        )
        .await;
        if let Err(failure) = told {
            warn("the pots that keep browser logins", node_id, &failure.0);
        }
    }
}

/// A pot's Keep browser logins changed, or the pot that kept them was
/// deleted (`keep` false): tell every connected Node. A Node that turns it
/// off removes the pot's kept profile.
pub async fn kept_changed(app: &App, owner: &str, pot_id: &str, keep: bool) {
    for node in app.nodes.list() {
        let told = node_request(
            app,
            &node.id,
            owner,
            HttpMethod::Put,
            format!(
                "/api/pot-browser-profiles/{}",
                urlencoding_component(pot_id)
            ),
            Some(json!({ "keep": keep })),
        )
        .await;
        if let Err(failure) = told {
            warn("a pot's browser setting", &node.id, &failure.0);
        }
    }
}
