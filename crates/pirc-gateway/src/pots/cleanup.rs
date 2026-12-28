//! Removing a deleted pot's sessions from their Nodes, however late: the need
//! is recorded with the deletion and asked again until the Node confirms it.

use rusqlite::{Connection, params};

use crate::{app::AppState, db::Store, error::ApiResult};

/// Record that `session_id` is to be removed, and fence it at once. Call it in
/// the deleting transaction. `thread_id` is where the user sees it pending.
pub fn queue(
    conn: &Connection,
    owner: &str,
    session_id: &str,
    thread_id: Option<&str>,
) -> ApiResult<()> {
    conn.execute(
        "INSERT OR IGNORE INTO pot_session_cleanups(session_id,owner_user,thread_id)
         VALUES(?1,?2,?3)",
        params![session_id, owner, thread_id],
    )?;
    // A session that is gone already, or that another deletion fenced, needs
    // no fence of its own.
    if let Err(error) = conn.begin_session_deletion(session_id, owner) {
        crate::log::warn_event(
            "pot_session_delete_failed",
            format!("pot session {session_id} was not fenced for deletion"),
        )
        .id("session", session_id)
        .code(error.code)
        .emit();
    }
    Ok(())
}

/// Forget a recorded removal: its Node confirmed it, or can never be asked.
pub fn forget(conn: &Connection, session_id: &str) -> ApiResult<()> {
    conn.execute(
        "DELETE FROM pot_session_cleanups WHERE session_id=?1",
        [session_id],
    )?;
    Ok(())
}

/// The recorded removals that are not confirmed yet, forgetting those
/// confirmed by another deletion of the same session.
fn waiting(conn: &Connection) -> ApiResult<Vec<(String, String)>> {
    conn.execute(
        "DELETE FROM pot_session_cleanups WHERE EXISTS(
             SELECT 1 FROM session_deletions d
             WHERE d.session_id=pot_session_cleanups.session_id AND d.status='deleted')",
        [],
    )?;
    Ok(conn
        .prepare("SELECT session_id, owner_user FROM pot_session_cleanups")?
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
        .collect::<Result<_, _>>()?)
}

/// Ask every connected Node again for what it has not confirmed. A Node that
/// is no longer in `PIRC_NODE_TOKENS` can never connect again: what was waiting
/// for it is given up, and its sessions stay marked as not removed.
pub async fn retry(app: &AppState) {
    let waiting = match waiting(&app.db.lock()) {
        Ok(waiting) => waiting,
        Err(error) => {
            crate::log::warn_event("pot_session_delete_failed", "pot session cleanup failed")
                .code(error.code)
                .emit();
            return;
        }
    };
    for (session_id, owner) in waiting {
        let node = app
            .db
            .lock()
            .get_session(&session_id)
            .ok()
            .and_then(|session| session.node_id);
        match node {
            Some(node) if app.nodes.get(&node).is_none() => {
                if app.config.node_tokens.contains_key(&node) {
                    continue;
                }
                crate::log::warn_event(
                    "pot_session_cleanup_abandoned",
                    format!("pot session {session_id} may still have files on a removed node"),
                )
                .id("session", &session_id)
                .id("node", &node)
                .emit();
                if forget(&app.db.lock(), &session_id).is_ok() {
                    app.threads_changed(&owner);
                }
            }
            _ => super::api::delete_pot_session(app, &owner, &session_id).await,
        }
    }
}
