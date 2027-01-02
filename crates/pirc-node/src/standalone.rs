//! Work without a project (P90).
//!
//! All of it belongs to one workspace of the node
//! ([`STANDALONE_WORKSPACE_ID`]), so it takes one of the node's places for
//! projects however many conversations there are. Each conversation has a
//! folder of its own, `<place>/<date>-<short id>`, made with its first
//! message and recorded; the place is `~/pirc/work` until the user sets
//! another one for this host.
//!
//! The workspace's own path names nothing: [`sentinel`] lies in the node's
//! private state and is never made. What a conversation works in is only
//! known through [`crate::store::Store::session_workspace`], so code that
//! would forget the difference gets a folder no agent can open, never the
//! folder that holds everyone's.

use std::fs::DirBuilder;
use std::io::ErrorKind;
use std::os::unix::fs::DirBuilderExt as _;
use std::path::{Path, PathBuf};

use pirc_config::{NodeConfig, STANDALONE_WORKSPACE_ID};
use pirc_protocol::{Mode, NodeRole};
use rusqlite::{Connection, OptionalExtension as _, params};
use serde_json::{Value, json};

use crate::app::{object, strict};
use crate::error::{ApiError, ApiResult};
use crate::host_folders::Scope;
use crate::router::{Request, Response};
use crate::services::Node;
use crate::store::{Store as _, Workspace};

/// The mode of Work, whose rules this work has too.
const WORK_MODE: &str = "directory";
const NAME: &str = "Standalone";
/// Where the folders go below the home folder.
const PLACE: [&str; 2] = ["pirc", "work"];
const MAX_PATH: usize = 4096;

pub fn is(workspace_id: &str) -> bool {
    workspace_id == STANDALONE_WORKSPACE_ID
}

/// The path of the workspace itself, which is never made.
fn sentinel(config: &NodeConfig) -> PathBuf {
    config.state_dir.join(STANDALONE_WORKSPACE_ID)
}

/// What `mode` is for such a conversation: nothing in its folder configures
/// pirc, and it shares neither memory nor a recap with the others.
pub fn restrict(mode: &mut Mode) {
    mode.project_config = false;
    mode.workspace_memory = false;
    mode.recap = false;
}

/// Offer it on a node that takes projects. It counts as none of them.
pub fn ensure(config: &NodeConfig, db: &Connection) -> ApiResult<()> {
    if config.role != NodeRole::Node || !config.modes.iter().any(|mode| mode.as_str() == WORK_MODE)
    {
        return Ok(());
    }
    db.ensure_chat_workspace(
        STANDALONE_WORKSPACE_ID,
        &config.node_id,
        NAME,
        &sentinel(config).to_string_lossy(),
        WORK_MODE,
    )
    .map(drop)
}

/// The folder a conversation has, whether or not it is still there.
pub fn folder_of(db: &Connection, session_id: &str) -> ApiResult<String> {
    db.query_row(
        "SELECT path FROM standalone_folders WHERE session_id=?1",
        [session_id],
        |row| row.get(0),
    )
    .optional()?
    .ok_or_else(missing)
}

fn missing() -> ApiError {
    ApiError::new(
        409,
        "work_folder_missing",
        "The folder of this conversation is no longer there",
    )
}

/// The folder `workspace` names, which has to be there: one that the user
/// removed is not made again without being asked for.
pub fn root(workspace: &Workspace) -> ApiResult<PathBuf> {
    let path = PathBuf::from(&workspace.canonical_path);
    match std::fs::symlink_metadata(&path) {
        Ok(meta) if meta.is_dir() => Ok(path),
        _ => Err(missing()),
    }
}

fn unavailable(error: &std::io::Error) -> ApiError {
    // The path can name the user: only the kind of failure is logged.
    crate::log::error_event("file_operation_failed", "creating a work folder failed")
        .code(crate::log::io_code(error))
        .emit();
    if error.kind() == ErrorKind::StorageFull || error.kind() == ErrorKind::QuotaExceeded {
        return ApiError::new(
            507,
            "host_disk_full",
            "The disk of this host is full: the folder could not be made",
        );
    }
    ApiError::new(
        503,
        "work_folder_unavailable",
        "The folder for this conversation could not be made on this host",
    )
}

fn chosen_place(db: &Connection) -> ApiResult<Option<PathBuf>> {
    Ok(db
        .query_row("SELECT path FROM standalone_place WHERE id=1", [], |row| {
            row.get::<_, String>(0)
        })
        .optional()?
        .map(PathBuf::from))
}

/// The place, made when it is the usual one. One the user chose has to be
/// there: on a disk that is not connected, nothing is made in its stead.
fn open_place(db: &Connection, scope: &Scope) -> ApiResult<PathBuf> {
    if let Some(place) = chosen_place(db)? {
        return scope.takes_work(&place).map_err(|_| {
            ApiError::new(
                409,
                "work_place_missing",
                "The place for Work without a project is not there on this host",
            )
        });
    }
    let mut place = scope.home.clone();
    for part in PLACE {
        place.push(part);
        match std::fs::create_dir(&place) {
            Err(error) if error.kind() != ErrorKind::AlreadyExists => {
                return Err(unavailable(&error));
            }
            _ => {}
        }
        // It may be a link of the user's: followed only to where work can be.
        place = scope.takes_work(&place)?;
    }
    Ok(place)
}

/// `2027-01-02-1a2b3c4d`.
fn folder_name(session_id: &str, created_at: i64) -> String {
    let date = pirc_agent::features::memory::time::date_in(None, created_at.max(0) as u64);
    let id: String = session_id
        .rsplit('_')
        .next()
        .unwrap_or_default()
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .take(8)
        .collect();
    format!("{date}-{id}")
}

/// Make and record the folder of a new conversation, in the transaction
/// that makes the conversation. An attempt that was cut after making it left
/// it empty: the same name is taken over then.
pub(crate) fn make_folder(
    db: &Connection,
    scope: &Scope,
    session_id: &str,
    created_at: i64,
) -> ApiResult<()> {
    let folder = open_place(db, scope)?.join(folder_name(session_id, created_at));
    make(&folder)?;
    db.execute(
        "INSERT INTO standalone_folders(session_id,path) VALUES(?1,?2)",
        params![session_id, folder.to_string_lossy()],
    )?;
    Ok(())
}

fn make(folder: &Path) -> ApiResult<()> {
    match DirBuilder::new().mode(0o700).create(folder) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == ErrorKind::AlreadyExists => {
            let empty = std::fs::symlink_metadata(folder).is_ok_and(|meta| meta.is_dir())
                && std::fs::read_dir(folder).is_ok_and(|mut entries| entries.next().is_none());
            if empty {
                Ok(())
            } else {
                Err(unavailable(&error))
            }
        }
        Err(error) => Err(unavailable(&error)),
    }
}

/// Remove the folder of a conversation that is being deleted, with all that
/// is in it. Only the folder that was made for it: where a link stands in
/// its place, or its place now leads elsewhere, nothing is touched.
pub(crate) async fn remove_folder(workspace: &Workspace) -> ApiResult<()> {
    if !is(&workspace.id) {
        return Ok(());
    }
    let folder = PathBuf::from(&workspace.canonical_path);
    if std::fs::canonicalize(&folder).ok().as_ref() != Some(&folder) {
        return Ok(());
    }
    let removed = tokio::task::spawn_blocking(move || std::fs::remove_dir_all(folder))
        .await
        .map_err(|_| ApiError::internal())?;
    match removed {
        Err(error) if error.kind() != ErrorKind::NotFound => {
            crate::log::error_event("file_operation_failed", "removing a work folder failed")
                .code(crate::log::io_code(&error))
                .emit();
            Err(ApiError::new(
                409,
                "work_folder_kept",
                "The folder of this conversation could not be removed",
            ))
        }
        _ => Ok(()),
    }
}

/// The folder of `session` as the user reads it, when it was removed.
pub fn gone(node: &Node, session: &crate::store::SessionRow) -> Option<String> {
    if !is(&session.workspace_id) {
        return None;
    }
    let folder = PathBuf::from(folder_of(&node.db.lock(), &session.id).ok()?);
    if std::fs::symlink_metadata(&folder).is_ok_and(|meta| meta.is_dir()) {
        return None;
    }
    let scope = Scope::of(node).ok()?;
    Some(scope.display(&folder))
}

/// `POST /api/sessions/:id/work-folder`: the user asks for an empty folder
/// in place of one that is gone.
pub async fn restore(node: Node, request: Request) -> ApiResult<Response> {
    strict(object(request.json())?, &[])?;
    let scope = Scope::of(&node)?;
    let db = node.db.lock();
    let session = db.claim_session(
        request.param("id").unwrap_or_default(),
        &request.user,
        false,
    )?;
    if !is(&session.workspace_id) {
        return Err(ApiError::invalid_input());
    }
    let folder = PathBuf::from(folder_of(&db, &session.id)?);
    if std::fs::symlink_metadata(&folder).is_ok_and(|meta| meta.is_dir()) {
        return Ok(Response::json(json!({ "path": scope.display(&folder) })));
    }
    // Its place may be gone with it, or be a disk that is not connected.
    let parent = folder.parent().ok_or_else(missing)?;
    if parent == scope.home.join(PLACE[0]).join(PLACE[1]) {
        DirBuilder::new()
            .recursive(true)
            .create(parent)
            .map_err(|error| unavailable(&error))?;
    }
    if scope.takes_work(parent)? != parent {
        return Err(missing());
    }
    make(&folder)?;
    Ok(Response::status(
        201,
        json!({ "path": scope.display(&folder) }),
    ))
}

fn place_view(db: &Connection, scope: &Scope) -> ApiResult<Value> {
    let chosen = chosen_place(db)?;
    let usual = scope.home.join(PLACE[0]).join(PLACE[1]);
    let place = chosen.clone().unwrap_or_else(|| usual.clone());
    Ok(json!({
        "path": place,
        "display": scope.display(&place),
        "usual": chosen.is_none(),
        "usualDisplay": scope.display(&usual),
        "missing": chosen.is_some_and(|place| scope.takes_work(&place).is_err()),
    }))
}

/// `GET /api/standalone-work`: where new folders go.
pub async fn place(node: Node, _request: Request) -> ApiResult<Response> {
    let scope = Scope::of(&node)?;
    let db = node.db.lock();
    Ok(Response::json(place_view(&db, &scope)?))
}

/// `PUT /api/standalone-work` `{ path }`: another place for new ones, or the
/// usual one with `null`. Folders that exist stay where they are.
pub async fn set_place(node: Node, request: Request) -> ApiResult<Response> {
    let body = object(request.json())?;
    strict(body, &["path"])?;
    let scope = Scope::of(&node)?;
    let path = match body.get("path") {
        Some(Value::Null) => None,
        Some(Value::String(path)) if path.len() <= MAX_PATH && !path.contains('\0') => {
            let place = scope.takes_work(&scope.expand(path)?)?;
            // Where nothing can be made, every first message would fail.
            let probe = place.join(format!(".pirc-{}", crate::util::uuid()));
            std::fs::create_dir(&probe)
                .and_then(|()| std::fs::remove_dir(&probe))
                .map_err(|error| unavailable(&error))?;
            Some(place)
        }
        _ => return Err(ApiError::invalid_input()),
    };
    let db = node.db.lock();
    match path {
        None => db.execute("DELETE FROM standalone_place", [])?,
        Some(path) => db.execute(
            "INSERT INTO standalone_place(id,path) VALUES(1,?1) \
             ON CONFLICT(id) DO UPDATE SET path=excluded.path",
            [path.to_string_lossy()],
        )?,
    };
    Ok(Response::json(place_view(&db, &scope)?))
}

#[cfg(test)]
mod tests;
