//! A pot's browser profile (plans/security.md, Step 6, P49). The Node
//! chooses a session's browser profile from what the Gateway tells it:
//!
//! - which pot a session belongs to: sent when the Gateway creates the
//!   session ([`crate::dispatch::start_session`]), with each pot instruction
//!   (`details.potId`), and, for sessions a Node may have no record of, when
//!   the Node registers ([`tell_node`]);
//! - which pots keep their browser logins (`trust.keepBrowserLogins`): sent
//!   to every connected Node when the setting changes or the pot is deleted
//!   ([`kept_changed`]), and, when a Node registers, as the whole list of
//!   every allowed user (empty for one with no pot that keeps logins), which
//!   also catches a change or a deletion made while it was away.
//!
//! A failure is logged: the next registration tells the Node again. A Node
//! that does not know a pot keeps its logins gives its sessions a temporary
//! profile, never a workspace's.

use std::collections::BTreeMap;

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

/// The pots that keep their browser logins, for each of `users` and for every
/// owner of a pot: `(user, pot ids)`, users and pot ids sorted. A user with
/// no pot, or none that keeps logins, has an empty list.
pub fn kept_by_owner(
    conn: &Connection,
    users: impl IntoIterator<Item = String>,
) -> rusqlite::Result<Vec<(String, Vec<String>)>> {
    let mut kept: BTreeMap<String, Vec<String>> =
        users.into_iter().map(|user| (user, Vec::new())).collect();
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
        let pots = kept.entry(owner).or_default();
        if keep {
            pots.push(pot);
        }
    }
    Ok(kept.into_iter().collect())
}

fn warn(what: &str, node_id: &str, code: &str) {
    crate::log::warn_event("node_not_told", format!("{what} not told to {node_id}"))
        .id("node", node_id)
        .code(code)
        .emit();
}

/// Tell a Node that just registered which of its sessions belong to which
/// pot and which pots keep their browser logins.
pub async fn tell_node(app: &App, node_id: &str) {
    let (sessions, owners) = {
        let conn = app.db.lock();
        match (
            sessions_on(&conn, node_id),
            kept_by_owner(&conn, app.config.auth.allowed_users.iter().cloned()),
        ) {
            (Ok(sessions), Ok(owners)) => (sessions, owners),
            (Err(_), _) | (_, Err(_)) => {
                warn("pot browser profiles", node_id, "database_failed");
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
        if told.is_err() {
            warn("a pot's session", node_id, "node_request_failed");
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
        if told.is_err() {
            warn(
                "the pots that keep browser logins",
                node_id,
                "node_request_failed",
            );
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
        if told.is_err() {
            warn("a pot's browser setting", &node.id, "node_request_failed");
        }
    }
}
