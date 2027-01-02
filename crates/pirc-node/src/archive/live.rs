//! Archiving on the running node: removing a workspace in the app gives its
//! place back, and adding the same folder again brings it back. The
//! rules are those of `pirc-node archive`, and so is the list.

use std::time::Duration;

use serde_json::json;

use super::{
    ArchiveList, ArchivePaths, ArchivedWorkspace, InProgress, Work, managed_blocker, workspace_row,
};
use crate::error::{ApiError, ApiResult};
use crate::router::{Request, Response};
use crate::services::Node;
use crate::store::{Store, Workspace};

/// How long an agent that was ended may take to leave the journal.
const LEAVING: Duration = Duration::from_secs(5);

fn storage(error: String) -> ApiError {
    crate::log::error(&format!("workspace archive: {error}"));
    ApiError::new(
        500,
        "archive_failed",
        "The node could not change its list of archived workspaces",
    )
}

/// What still runs there, as a code the app has words for.
fn busy(work: Work) -> ApiError {
    let (code, message) = match work {
        Work::Conversation => (
            "workspace_conversation_running",
            "A conversation in this project is still running. Stop it first.",
        ),
        Work::Terminal => (
            "workspace_terminal_running",
            "A terminal in this project is still open. Close it first.",
        ),
        Work::Command | Work::Agent => (
            "workspace_command_running",
            "A command in this project is still running. Wait for it or stop it first.",
        ),
        Work::Changing => (
            "workspace_changing",
            "A conversation in this project is being created, moved or deleted. Try again shortly.",
        ),
    };
    ApiError::new(409, code, message)
}

/// The workspace, when nothing that `known` does not already account for
/// runs in it.
fn idle(
    node: &Node,
    db: &rusqlite::Connection,
    id: &str,
    user: &str,
    known: Option<Work>,
) -> ApiResult<Workspace> {
    let workspace = crate::app::removable_workspace(node, db, id, user)?;
    if node.config.workspaces.iter().any(|configured| {
        configured.id == workspace.id
            || configured.path.to_string_lossy() == workspace.canonical_path.as_str()
    }) {
        return Err(ApiError::new(
            409,
            "workspace_configured",
            "This project is named in PIRC_WORKSPACES on its host. Take it out of that setting, \
             restart the host, then remove it here.",
        ));
    }
    let row = workspace_row(db, id)
        .map_err(storage)?
        .ok_or_else(|| ApiError::not_found("Workspace not found"))?;
    if let Some(InProgress { work, .. }) = super::in_progress(db, &row, known).map_err(storage)? {
        return Err(busy(work));
    }
    if db.workspace_sessions(id)?.iter().any(|session| {
        node.runners.is_starting(&session.id) || !node.writes.leases(&session.id).is_empty()
    }) {
        return Err(busy(Work::Conversation));
    }
    crate::host_commands::resources::require_available(
        db,
        std::path::Path::new(&workspace.canonical_path),
        None,
    )
    .map_err(|_| busy(Work::Command))?;
    Ok(workspace)
}

fn replace(node: &Node, paths: &ArchivePaths, list: ArchiveList) -> ApiResult<()> {
    super::write_archive(paths, &list).map_err(storage)?;
    node.set_archive(list);
    Ok(())
}

/// `POST /api/workspaces/:id/archive`: the workspace no longer counts and is
/// not announced; its folder, conversations and settings stay. Asking again
/// answers the same. `archived: false` says that it is not one to archive (a
/// recovery or managed workspace) and nothing runs in it.
pub(crate) async fn archive(node: Node, request: Request) -> ApiResult<Response> {
    crate::app::strict(crate::app::object(request.json())?, &[])?;
    let id = request
        .param("id")
        .ok_or_else(ApiError::invalid_input)?
        .to_owned();
    let answer = |archived: bool| Ok(Response::json(json!({ "archived": archived })));
    if node.archive().contains_id(&id) {
        return answer(true);
    }
    let paths = ArchivePaths::from_config(&node.config);
    let (sessions, managed) = {
        let db = node.db.lock();
        // An agent that waits for a message is a process too; whether it
        // does anything is asked below.
        idle(&node, &db, &id, &request.user, Some(Work::Agent))?;
        let row = workspace_row(&db, &id)
            .map_err(storage)?
            .ok_or_else(|| ApiError::not_found("Workspace not found"))?;
        (
            db.workspace_sessions(&id)?,
            managed_blocker(&paths, &db, &row).map_err(storage)?,
        )
    };
    let agents = sessions
        .iter()
        .filter(|session| node.runners.get(&session.id).is_some())
        .collect::<Vec<_>>();
    let at_work = futures_util::future::join_all(
        agents
            .iter()
            .map(|session| node.runners.at_work(&session.id)),
    )
    .await;
    if at_work.contains(&true) {
        return Err(busy(Work::Conversation));
    }
    if managed.is_some() {
        return answer(false);
    }
    for session in &agents {
        node.runners.stop_session(&session.id).await?;
    }
    for session in &sessions {
        if node.browser.holds_session(&session.id) {
            node.browser.close_session(&session.id).await?;
        }
    }
    let until = tokio::time::Instant::now() + LEAVING;
    loop {
        // Looked at and written under one lock: nothing starts in between.
        let left = {
            let db = node.db.lock();
            let list = node.archive();
            if list.contains_id(&id) {
                return answer(true);
            }
            let workspace = idle(&node, &db, &id, &request.user, Some(Work::Agent))?;
            let row = workspace_row(&db, &id)
                .map_err(storage)?
                .ok_or_else(|| ApiError::not_found("Workspace not found"))?;
            let left = super::in_progress(&db, &row, None).map_err(storage)?;
            if left.is_none() {
                let mut entries = list.entries().to_vec();
                entries.push(ArchivedWorkspace {
                    id: workspace.id,
                    canonical_path: workspace.canonical_path,
                    display_name: workspace.display_name,
                    mode: row.kind,
                });
                replace(&node, &paths, ArchiveList::sorted(entries))?;
                None
            } else {
                left
            }
        };
        let Some(left) = left else {
            crate::log::info(&format!("workspace {id} archived"));
            return answer(true);
        };
        if tokio::time::Instant::now() >= until {
            return Err(busy(left.work));
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

/// The archived workspace `id` counts again. The caller holds the store and
/// has looked for a free place.
pub(crate) fn bring_back(node: &Node, id: &str) -> ApiResult<()> {
    let entries = node
        .archive()
        .entries()
        .iter()
        .filter(|entry| entry.id != id)
        .cloned()
        .collect();
    replace(
        node,
        &ArchivePaths::from_config(&node.config),
        ArchiveList::sorted(entries),
    )?;
    crate::log::info(&format!("workspace {id} brought back"));
    Ok(())
}

#[cfg(test)]
mod tests;
