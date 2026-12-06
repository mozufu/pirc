//! Which sessions a pot owns or opened, and which pots keep their browser
//! logins (plans/security.md, Step 6, P49), as the Gateway tells this node.
//!
//! The browser chooses a session's profile from this
//! ([`crate::browser::BrowserTarget::pot`]): a session a pot owns or opened
//! never gets its workspace's profile. Its profile is temporary, removed
//! once its browser has exited, unless the pot keeps its logins: then the
//! pot's sessions share one profile per pot, which stays until the pot is
//! deleted or turns the setting off.
//!
//! The Gateway says which pot a session belongs to when it creates the
//! session (`potId` of `POST /api/session-creations/internal`) and again with
//! a pot's instructions (`details.potId`, [`crate::pot_gate`]) and, after the
//! link registers, with `POST /api/sessions/:id/pot` (for sessions this node
//! has no record of). It says which pots keep their logins with
//! `PUT /api/pot-browser-profiles/:id` and, after the link registers, with
//! `POST /api/pot-browser-profiles` (the owner's whole list, which also
//! catches a pot deleted while the node was away).

use pirc_config::POTS_WORKSPACE_ID;
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};

use crate::browser::PotBrowser;
use crate::error::{ApiError, ApiResult};
use crate::router::{Request, Response};
use crate::services::Node;

/// The longest pot id the node keeps.
const MAX_POT_ID: usize = 200;

/// `pot_id` as the node keeps it, or `None` when it is not one.
pub fn valid_pot_id(pot_id: &str) -> Option<&str> {
    (1..=MAX_POT_ID).contains(&pot_id.len()).then_some(pot_id)
}

/// Record that `session_id` belongs to `pot_id` (a later record, such as a
/// handover's, replaces the earlier one).
pub fn record_session(conn: &Connection, session_id: &str, pot_id: &str) -> ApiResult<()> {
    conn.execute(
        "INSERT INTO pot_sessions(session_id,pot_id) VALUES(?1,?2)
         ON CONFLICT(session_id) DO UPDATE SET pot_id=excluded.pot_id",
        params![session_id, pot_id],
    )?;
    Ok(())
}

/// A recovery continuation `to` of `from` belongs to the same pot.
pub fn inherit(conn: &Connection, from: &str, to: &str) -> ApiResult<()> {
    conn.execute(
        "INSERT INTO pot_sessions(session_id,pot_id)
         SELECT ?2,pot_id FROM pot_sessions WHERE session_id=?1
         ON CONFLICT(session_id) DO UPDATE SET pot_id=excluded.pot_id",
        params![from, to],
    )?;
    Ok(())
}

/// What the browser needs to know of the session's pot: `None` for a session
/// no pot owns or opened. A session the node knows only as a pot's (a pot's
/// work it has no pot id for, a session in the pots workspace) is a pot's
/// without an id, and a record that cannot be read counts the same, so the
/// profile is never a workspace's by mistake.
pub fn browser_pot(conn: &Connection, session_id: &str, workspace_id: &str) -> Option<PotBrowser> {
    let unknown = || {
        Some(PotBrowser {
            pot_id: None,
            keep_logins: false,
        })
    };
    let row = conn
        .query_row(
            "SELECT s.pot_id, EXISTS(SELECT 1 FROM kept_browser_pots k WHERE k.pot_id=s.pot_id)
             FROM pot_sessions s WHERE s.session_id=?1",
            [session_id],
            |row| Ok((row.get::<_, String>(0)?, row.get::<_, bool>(1)?)),
        )
        .optional();
    match row {
        Ok(Some((pot_id, keep_logins))) => Some(PotBrowser {
            pot_id: Some(pot_id),
            keep_logins,
        }),
        Ok(None) if workspace_id == POTS_WORKSPACE_ID => unknown(),
        Ok(None) => match crate::pot_gate::read(conn, session_id) {
            Ok(None) => None,
            Ok(Some(_)) | Err(_) => unknown(),
        },
        Err(_) => unknown(),
    }
}

/// `POST /api/sessions/:id/pot` `{ potId }`: the session belongs to the pot.
pub async fn record_route(node: Node, request: Request) -> ApiResult<Response> {
    let session = crate::app::claim_mutable(&node, &request)?;
    let map = crate::app::object(request.json())?;
    crate::app::strict(map, &["potId"])?;
    let pot_id = map
        .get("potId")
        .and_then(Value::as_str)
        .and_then(valid_pot_id)
        .ok_or_else(ApiError::invalid_input)?;
    record_session(&node.db.lock(), &session.id, pot_id)?;
    Ok(Response::status(200, json!({ "recorded": true })))
}

fn require_user(node: &Node, request: &Request) -> ApiResult<()> {
    if node.config.allowed_users.contains(&request.user) {
        Ok(())
    } else {
        Err(ApiError::forbidden("User is not allowed on this node"))
    }
}

/// Make `pot_id` keep its logins for `user`.
fn keep(conn: &Connection, user: &str, pot_id: &str) -> ApiResult<()> {
    let owner: Option<String> = conn
        .query_row(
            "SELECT user FROM kept_browser_pots WHERE pot_id=?1",
            [pot_id],
            |row| row.get(0),
        )
        .optional()?;
    if owner.is_some_and(|owner| owner != user) {
        return Err(ApiError::forbidden("Not your pot"));
    }
    conn.execute(
        "INSERT OR IGNORE INTO kept_browser_pots(pot_id,user) VALUES(?1,?2)",
        params![pot_id, user],
    )?;
    Ok(())
}

/// Stop `pot_id` keeping its logins for `user`: whether it did.
fn forget(conn: &Connection, user: &str, pot_id: &str) -> ApiResult<bool> {
    Ok(conn.execute(
        "DELETE FROM kept_browser_pots WHERE pot_id=?1 AND user=?2",
        params![pot_id, user],
    )? > 0)
}

/// Remove `pot_id`'s kept profile unless some user still has it recorded as
/// kept: a profile another user keeps stays.
async fn remove_unless_recorded(node: &Node, pot_id: &str) -> ApiResult<()> {
    let recorded = node.db.lock().query_row(
        "SELECT EXISTS(SELECT 1 FROM kept_browser_pots WHERE pot_id=?1)",
        [pot_id],
        |row| row.get::<_, bool>(0),
    )?;
    if !recorded {
        node.browser.remove_kept_profile(pot_id).await;
    }
    Ok(())
}

/// `PUT /api/pot-browser-profiles/:id` `{ keep }`: the pot keeps its browser
/// logins (or no longer does, or is deleted: the kept profile goes, unless
/// another user has it recorded as kept).
pub async fn keep_route(node: Node, request: Request) -> ApiResult<Response> {
    require_user(&node, &request)?;
    let pot_id = request
        .param("id")
        .and_then(valid_pot_id)
        .ok_or_else(ApiError::invalid_input)?
        .to_owned();
    let map = crate::app::object(request.json())?;
    crate::app::strict(map, &["keep"])?;
    let Some(Value::Bool(wanted)) = map.get("keep") else {
        return Err(ApiError::invalid_input());
    };
    if *wanted {
        keep(&node.db.lock(), &request.user, &pot_id)?;
    } else {
        forget(&node.db.lock(), &request.user, &pot_id)?;
        // Also when no record was left: the profile may be. Another user's
        // record of the same pot id keeps it.
        remove_unless_recorded(&node, &pot_id).await?;
    }
    Ok(Response::status(200, json!({ "keep": wanted })))
}

/// `POST /api/pot-browser-profiles` `{ potIds }`: the pots of the requesting
/// user that keep their logins, all of them. Each is recorded; one this node
/// had recorded for the user and is not listed no longer keeps its logins,
/// and its kept profile goes.
pub async fn sync_route(node: Node, request: Request) -> ApiResult<Response> {
    require_user(&node, &request)?;
    let map = crate::app::object(request.json())?;
    crate::app::strict(map, &["potIds"])?;
    let listed: Vec<String> = map
        .get("potIds")
        .and_then(Value::as_array)
        .and_then(|ids| {
            ids.iter()
                .map(|id| id.as_str().and_then(valid_pot_id).map(str::to_owned))
                .collect()
        })
        .ok_or_else(ApiError::invalid_input)?;
    let dropped: Vec<String> = {
        let db = node.db.lock();
        for pot_id in &listed {
            keep(&db, &request.user, pot_id)?;
        }
        let recorded: Vec<String> = db
            .prepare("SELECT pot_id FROM kept_browser_pots WHERE user=?1")?
            .query_map([&request.user], |row| row.get(0))?
            .collect::<Result<_, _>>()?;
        let mut dropped = Vec::new();
        for pot_id in recorded.into_iter().filter(|id| !listed.contains(id)) {
            forget(&db, &request.user, &pot_id)?;
            dropped.push(pot_id);
        }
        dropped
    };
    for pot_id in &dropped {
        remove_unless_recorded(&node, pot_id).await?;
    }
    Ok(Response::status(
        200,
        json!({ "kept": listed.len(), "removed": dropped.len() }),
    ))
}

#[cfg(test)]
mod tests;
