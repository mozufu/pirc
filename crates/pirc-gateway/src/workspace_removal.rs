//! Non-destructive Work workspace removal. The node keeps the folder and its
//! history, archives the workspace so that it no longer takes a place there,
//! and brings the same one back when its folder is added again; only
//! that clears the durable gateway fence.
//!
//! A row of `workspace_removals` is `checking` while its host is asked, with
//! the attempt as its `token`. Once it is `removed`, the token is [`WAITING`]
//! for as long as the host has not archived it.

#[cfg(test)]
mod tests;

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::extract::{Extension, Path, State};
use pirc_protocol::{HttpMethod, NodeHttpRequest, NodeHttpResponse};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};

use crate::app::{App, AppState};
use crate::auth::Identity;
use crate::db::{Store, Workspace, atomic};
use crate::error::{ApiError, ApiResult};
use crate::http::no_content;
use crate::routes::Handled;
use crate::util::{new_id, now_ms};

const WAITING: &str = "waiting";
const SWEEP: Duration = Duration::from_secs(30);

/// Any pending or completed removal fences mutations immediately.
pub fn removed(conn: &Connection, id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM workspace_removals WHERE workspace_id=?)",
        [id],
        |row| row.get(0),
    )?)
}

/// Presentation changes only after the authoritative probe succeeds.
pub fn completed(conn: &Connection, id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM workspace_removals WHERE workspace_id=? AND status='removed')",
        [id],
        |row| row.get(0),
    )?)
}

pub fn restore(conn: &Connection, id: &str, user: &str) -> ApiResult<()> {
    let checking: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM workspace_removals WHERE workspace_id=? AND status='checking')", [id], |row| row.get(0))?;
    if checking {
        return Err(ApiError::new(
            409,
            "conflict",
            "Workspace removal is being checked; retry shortly",
        ));
    }
    let other: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM workspace_removals WHERE workspace_id=? AND owner_user!=?)",
        params![id, user],
        |row| row.get(0),
    )?;
    if other {
        return Err(ApiError::new(
            403,
            "forbidden",
            "Workspace was removed by another user",
        ));
    }
    conn.execute("DELETE FROM workspace_removals WHERE workspace_id=?", [id])?;
    Ok(())
}

fn removable(app: &App, workspace: &Workspace) -> ApiResult<()> {
    if crate::standalone_work::is(workspace) {
        return Err(crate::standalone_work::stays());
    }
    if workspace.local_id().is_none()
        || app
            .mode(&workspace.mode)
            .is_some_and(|mode| mode.workdir != pirc_protocol::mode::Workdir::Workspace)
    {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "Only repository workspaces can be removed",
        ));
    }
    Ok(())
}

/// Whether an unfinished environment switch leads to this workspace.
fn switch_target(conn: &Connection, id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM conversation_transition_acceptances WHERE state NOT IN ('deleted','installed','released') AND json_extract(frozen_json,'$.targetWorkspaceId')=?1) OR EXISTS(SELECT 1 FROM conversation_node_fences f JOIN conversation_transition_previews v ON v.owner_user=f.owner_user AND v.operation_id=f.operation_id WHERE f.state='fenced' AND v.target_workspace_id=?1 AND NOT EXISTS(SELECT 1 FROM conversation_transition_acceptances a WHERE a.owner_user=f.owner_user AND a.operation_id=f.operation_id))",
        [id],
        |row| row.get(0),
    )?)
}

fn begin(
    app: &App,
    conn: &Connection,
    id: &str,
    user: &str,
) -> ApiResult<Option<(Workspace, String)>> {
    atomic(conn, |conn| {
        if !conn.checkpoint_workspace_visible_to_user(id, user)? {
            return Err(ApiError::not_found("Workspace not found"));
        }
        let workspace = conn
            .find_workspace(id)?
            .ok_or_else(|| ApiError::not_found("Workspace not found"))?;
        removable(app, &workspace)?;
        let other: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM sessions WHERE workspace_id=?1 AND (owner_user IS NULL OR owner_user!=?2)) OR EXISTS(SELECT 1 FROM schedules WHERE workspace_id=?1 AND owner_user!=?2) OR EXISTS(SELECT 1 FROM workspace_removals WHERE workspace_id=?1 AND owner_user!=?2) OR EXISTS(SELECT 1 FROM conversation_submissions WHERE workspace_id=?1 AND owner_user!=?2 AND state='preparing')",
            params![id, user], |row| row.get(0))?;
        if other {
            return Err(ApiError::new(
                403,
                "forbidden",
                "Workspace contains another user's sessions, pending conversations or schedules",
            ));
        }
        let status: Option<String> = conn
            .query_row(
                "SELECT status FROM workspace_removals WHERE workspace_id=?",
                [id],
                |row| row.get(0),
            )
            .optional()?;
        match status.as_deref() {
            Some("removed") => return Ok(None),
            Some(_) => {
                return Err(ApiError::new(
                    409,
                    "conflict",
                    "Workspace removal is being checked; retry shortly",
                ));
            }
            None => {}
        }
        if switch_target(conn, id)? {
            return Err(ApiError::new(
                409,
                "workspace_switch_target",
                "A conversation is switching to this project; finish or cancel that switch first",
            ));
        }
        let busy: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM sessions WHERE workspace_id=?1 AND runner_state NOT IN ('stopped','failed','ready')) OR EXISTS(SELECT 1 FROM schedule_runs r JOIN schedules s ON s.id=r.schedule_id WHERE s.workspace_id=?1 AND r.status IN ('running','waiting_input')) OR EXISTS(SELECT 1 FROM commands c JOIN sessions s ON s.id=c.session_id WHERE s.workspace_id=?1 AND c.status IN ('received','dispatched'))",
            [id], |row| row.get(0))?;
        let live = conn.workspace_session_ids(id)?.iter().any(|session_id| {
            app.activity_of(Some(&workspace.host_id), session_id)
                .is_some_and(|activity| activity.run.is_some() || activity.write_lease)
        });
        if busy || live {
            return Err(ApiError::new(
                409,
                "workspace_conversation_running",
                "Stop active sessions before removing this workspace",
            ));
        }
        let token = new_id("removal");
        conn.execute(
            "INSERT INTO workspace_removals (workspace_id,owner_user,removed_at,status,token) VALUES (?,?,?,'checking',?)",
            params![id, user, now_ms(), token],
        )?;
        Ok(Some((workspace, token)))
    })
}

fn rollback(conn: &Connection, id: &str, token: &str) -> ApiResult<()> {
    conn.execute(
        "DELETE FROM workspace_removals WHERE workspace_id=? AND status='checking' AND token=?",
        params![id, token],
    )?;
    Ok(())
}

/// A panic must not strand a pending fence until the next gateway restart.
struct PendingRemoval {
    app: AppState,
    id: String,
    token: String,
    armed: bool,
}

impl Drop for PendingRemoval {
    fn drop(&mut self) {
        if self.armed
            && let Err(error) = rollback(&self.app.db.lock(), &self.id, &self.token)
        {
            crate::log::warn(&format!("Failed to roll back workspace removal: {error:?}"));
        }
        if self.armed {
            crate::schedules::arm(&self.app);
        }
    }
}

fn finish(conn: &Connection, id: &str, token: &str, waiting: bool) -> ApiResult<()> {
    atomic(conn, |conn| {
        let left = if waiting { WAITING } else { "" };
        if conn.execute("UPDATE workspace_removals SET status='removed', token=? WHERE workspace_id=? AND status='checking' AND token=?", params![left, id, token])? != 1 {
            return Err(ApiError::new(409, "conflict", "Workspace removal changed; retry"));
        }
        pause_schedules(conn, id)
    })
}

fn pause_schedules(conn: &Connection, id: &str) -> ApiResult<()> {
    conn.execute("UPDATE schedules SET status='paused', next_run_at=NULL, updated_at=? WHERE workspace_id=? AND status='active'", params![now_ms(), id])?;
    Ok(())
}

/// A removal the Gateway stopped in: the host may have archived the
/// workspace already, so it goes on when the host is back.
pub fn recover_startup(conn: &Connection) -> ApiResult<()> {
    let ids: Vec<String> = conn
        .prepare("SELECT workspace_id FROM workspace_removals WHERE status='checking'")?
        .query_map([], |row| row.get(0))?
        .collect::<Result<_, _>>()?;
    for id in ids {
        conn.execute(
            "UPDATE workspace_removals SET status='removed', token=?2 WHERE workspace_id=?1",
            params![id, WAITING],
        )?;
        pause_schedules(conn, &id)?;
    }
    Ok(())
}

#[cfg(test)]
fn remove(app: &App, conn: &Connection, id: &str, user: &str) -> ApiResult<()> {
    if let Some((_, token)) = begin(app, conn, id, user)? {
        finish(conn, id, &token, false)?;
    }
    Ok(())
}

/// One at a time per host: what archives a workspace and what brings it back
/// must not cross.
#[derive(Default)]
pub struct Hosts(Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>);

impl Hosts {
    pub async fn hold(&self, node_id: &str) -> tokio::sync::OwnedMutexGuard<()> {
        let host = self
            .0
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .entry(node_id.to_owned())
            .or_default()
            .clone();
        host.lock_owned().await
    }
}

/// What a host says about a workspace that is to go.
enum Answer {
    /// Archived, or one the host keeps to itself: nothing runs in it.
    Gone,
    /// Something runs there now.
    Busy(ApiError),
    /// It can never be removed from here.
    Refused(ApiError),
    /// The host could not do it, or the answer was lost.
    Failed(ApiError),
    Away,
}

/// The reasons a host gives (`archive/live.rs`), which the app has words for.
const BUSY: [&str; 4] = [
    "workspace_conversation_running",
    "workspace_terminal_running",
    "workspace_command_running",
    "workspace_changing",
];

async fn ask(
    app: &App,
    workspace: &Workspace,
    user: &str,
    method: HttpMethod,
    rest: &str,
) -> ApiResult<NodeHttpResponse> {
    let local_id = workspace.local_id().ok_or_else(ApiError::internal)?;
    let payload = (method == HttpMethod::Post).then(|| json!({}));
    app.nodes
        .request(
            &workspace.host_id,
            NodeHttpRequest {
                method,
                url: format!(
                    "/api/workspaces/{}/{rest}",
                    crate::routes::urlencoding_component(local_id)
                ),
                user: user.to_owned(),
                payload,
                body_base64: None,
                content_type: None,
            },
        )
        .await
}

/// Ask the host to archive the workspace, by the rules of `pirc-node
/// archive`. A node before it only says whether the workspace is idle, and
/// goes on counting it.
async fn archive(app: &App, workspace: &Workspace, user: &str) -> Answer {
    let Ok(response) = ask(app, workspace, user, HttpMethod::Post, "archive").await else {
        return Answer::Away;
    };
    if crate::standalone_work::unknown_route(&response) {
        return idle(app, workspace, user).await;
    }
    let code = crate::trash::refusal(&response).to_owned();
    let message = response
        .body
        .as_ref()
        .and_then(|body| body.pointer("/error/message"))
        .and_then(Value::as_str)
        .unwrap_or("The device refused to remove this workspace")
        .to_owned();
    match response.status {
        200..300 => Answer::Gone,
        // The host has no such workspace (any more).
        404 => Answer::Gone,
        400 => Answer::Refused(ApiError::new(400, "invalid_input", message)),
        403 => Answer::Refused(ApiError::new(
            403,
            "forbidden",
            "Workspace contains another user's sessions on the device",
        )),
        409 if code == "workspace_configured" => {
            Answer::Refused(ApiError::new(409, "workspace_configured", message))
        }
        409 => Answer::Busy(ApiError::new(
            409,
            BUSY.into_iter()
                .find(|known| *known == code)
                .unwrap_or("conflict"),
            message,
        )),
        _ => Answer::Failed(ApiError::new(502, "node_error", message)),
    }
}

/// What a node before archiving answers.
async fn idle(app: &App, workspace: &Workspace, user: &str) -> Answer {
    let Ok(response) = ask(app, workspace, user, HttpMethod::Get, "removal-check").await else {
        return Answer::Away;
    };
    match response.status {
        200..300
            if response
                .body
                .as_ref()
                .is_some_and(|body| body["idle"] == true) =>
        {
            Answer::Gone
        }
        403 => Answer::Refused(ApiError::new(
            403,
            "forbidden",
            "Workspace contains another user's sessions on the device",
        )),
        404 => Answer::Failed(ApiError::new(
            502,
            "node_error",
            "Device does not support safe workspace removal; upgrade both gateway and node",
        )),
        409 => Answer::Busy(ApiError::new(
            409,
            "conflict",
            "Device could not confirm this workspace is idle; stop active work and retry",
        )),
        _ => Answer::Failed(ApiError::new(
            502,
            "node_error",
            "Device could not confirm this workspace is idle; stop active work and retry",
        )),
    }
}

fn changed(app: &App, user: &str) {
    app.directory_changed();
    app.sessions_changed(Some(user));
    app.schedules_changed(user);
}

/// Whether the host still has to do its part.
async fn carry_out(
    app: &AppState,
    workspace: &Workspace,
    token: String,
    user: &str,
) -> ApiResult<bool> {
    let _host = app.removals.hold(&workspace.host_id).await;
    let mut guard = PendingRemoval {
        app: app.clone(),
        id: workspace.id.clone(),
        token,
        armed: true,
    };
    let waiting = if app.nodes.get(&workspace.host_id).is_none() {
        true
    } else {
        match archive(app, workspace, user).await {
            Answer::Gone => false,
            Answer::Away => true,
            Answer::Busy(error) | Answer::Refused(error) | Answer::Failed(error) => {
                return Err(error);
            }
        }
    };
    finish(&app.db.lock(), &workspace.id, &guard.token, waiting)?;
    guard.armed = false;
    crate::schedules::arm(app);
    changed(app, user);
    Ok(waiting)
}

/// `DELETE /api/workspaces/{id}`: 204, or 202 `{ "waiting": true }` when its
/// host is away and archives it when it is back.
pub async fn delete(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> Handled {
    let pending = begin(&app, &app.db.lock(), &id, &identity.user)?;
    let Some((workspace, token)) = pending else {
        let waiting = waiting(&app.db.lock(), &id)?;
        return Ok(answer(waiting));
    };
    // A task of its own: once the host was asked, the removal is settled also
    // when this request goes away.
    let waiting =
        tokio::spawn(async move { carry_out(&app, &workspace, token, &identity.user).await })
            .await
            .unwrap_or_else(|_| Err(ApiError::internal()))?;
    Ok(answer(waiting))
}

fn answer(waiting: bool) -> axum::response::Response {
    if waiting {
        crate::error::json_response(202, &json!({ "waiting": true }))
    } else {
        no_content()
    }
}

fn waiting(conn: &Connection, id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM workspace_removals WHERE workspace_id=?1 AND status='removed' AND token=?2)",
        params![id, WAITING],
        |row| row.get(0),
    )?)
}

/// How many workspaces of `user` each host still has to archive.
pub fn waiting_by_host(conn: &Connection, user: &str) -> ApiResult<HashMap<String, i64>> {
    Ok(conn
        .prepare(
            "SELECT w.host_id,count(*) FROM workspace_removals r JOIN workspaces w ON w.id=r.workspace_id
             WHERE r.status='removed' AND r.token=?1 AND r.owner_user=?2 GROUP BY w.host_id",
        )?
        .query_map(params![WAITING, user], |row| Ok((row.get(0)?, row.get(1)?)))?
        .collect::<Result<_, _>>()?)
}

/// Ask the host for one that is removed here already.
async fn settle(app: &AppState, id: &str) -> ApiResult<()> {
    let Some(workspace) = app.db.lock().find_workspace(id)? else {
        return Ok(());
    };
    let _host = app.removals.hold(&workspace.host_id).await;
    let row: Option<(String, String)> = app
        .db
        .lock()
        .query_row(
            "SELECT owner_user,token FROM workspace_removals WHERE workspace_id=? AND status='removed'",
            [id],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .optional()?;
    // Added again while this one waited for its turn.
    let Some((owner, token)) = row else {
        return Ok(());
    };
    let wanted = token == WAITING;
    match archive(app, &workspace, &owner).await {
        Answer::Gone if wanted => {
            app.db.lock().execute(
                "UPDATE workspace_removals SET token='' WHERE workspace_id=?",
                [id],
            )?;
            changed(app, &owner);
        }
        // It was removed while the host could not say that it must stay.
        Answer::Refused(error) if wanted => {
            crate::log::warn_event(
                "workspace_removal_refused",
                format!("workspace {id} is listed again: {}", error.code),
            )
            .emit();
            app.db
                .lock()
                .execute("DELETE FROM workspace_removals WHERE workspace_id=?", [id])?;
            changed(app, &owner);
        }
        _ => {}
    }
    Ok(())
}

async fn settle_all(app: &AppState, ids: Vec<String>) {
    for id in ids {
        if let Err(error) = settle(app, &id).await {
            crate::log::warn(&format!("workspace removal: {}", error.code));
        }
    }
}

/// A host connected: it archives what was removed while it was away, and what
/// was removed before hosts could archive.
pub async fn host_back(app: &AppState, node_id: &str) {
    let Some(node) = app.nodes.get(node_id) else {
        return;
    };
    let ids = {
        let conn = app.db.lock();
        let mut ids = waiting_ids(&conn).unwrap_or_default();
        ids.retain(|(_, host)| host == node_id);
        let mut ids: Vec<String> = ids.into_iter().map(|(id, _)| id).collect();
        for workspace in &node.workspaces {
            let id = format!("{node_id}:{}", workspace.id);
            if !ids.contains(&id) && completed(&conn, &id).unwrap_or(false) {
                ids.push(id);
            }
        }
        ids
    };
    settle_all(app, ids).await;
}

/// The ids that wait, each with its host.
fn waiting_ids(conn: &Connection) -> ApiResult<Vec<(String, String)>> {
    Ok(conn
        .prepare(
            "SELECT r.workspace_id,w.host_id FROM workspace_removals r JOIN workspaces w ON w.id=r.workspace_id
             WHERE r.status='removed' AND r.token=?",
        )?
        .query_map([WAITING], |row| Ok((row.get(0)?, row.get(1)?)))?
        .collect::<Result<_, _>>()?)
}

/// Those whose host is connected but was busy, or whose answer was lost.
pub async fn sweep(app: &AppState) {
    let mut ids = waiting_ids(&app.db.lock()).unwrap_or_default();
    ids.retain(|(_, host)| app.nodes.get(host).is_some());
    settle_all(app, ids.into_iter().map(|(id, _)| id).collect()).await;
}

pub fn start(app: &AppState) {
    let weak = Arc::downgrade(app);
    crate::sweeps::spawn("workspace removals", move || async move {
        loop {
            tokio::time::sleep(SWEEP).await;
            let Some(app) = weak.upgrade() else { return };
            sweep(&app).await;
        }
    });
}

/// A workspace that `user` may not have was brought back on its host by
/// adding its folder: it goes again.
pub fn put_away(app: &AppState, id: &str) {
    let app = app.clone();
    let id = id.to_owned();
    tokio::spawn(async move { settle_all(&app, vec![id]).await });
}
