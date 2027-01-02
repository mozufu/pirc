//! Every file, for the page in Settings (P91).
//!
//! - `GET /api/chat-files?search=&kind=&order=&in=&after=`: the files of Chat
//!   that were sent, a page at a time, and on the first page the conversations
//!   that have files. Those of conversations in the trash are left out.
//! - `DELETE /api/chat-files/{id}` removes the content of one. Its message
//!   keeps the name and says that it was deleted.
//! - `GET /api/nodes/{nodeId}/files` with the same query: the files that were
//!   sent in Work on one host, which alone has them. They go with their
//!   conversation. A node before it answers 409 `files_unsupported`.

use std::fs;

use axum::extract::{Extension, Path, Query, State};
use axum::http::{StatusCode, Uri};
use pirc_protocol::HttpMethod;
use pirc_protocol::file_list::{FILE_LIST_PAGE, FileListQuery};
use rusqlite::{OptionalExtension as _, named_params, params};
use serde_json::{Value, json};

use super::{gone, space, whole};
use crate::app::{AppState, forward};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::pots::threads::LIVE;
use crate::routes::Handled;

/// The user's files that were sent and are not in the trash.
const SHOWN: &str = "chat_files.owner_user=:owner AND chat_files.state='ready'
  AND chat_files.message_id IS NOT NULL";

pub async fn of_chat(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Query(query): Query<FileListQuery>,
) -> ApiResult<axum::Json<Value>> {
    let owner = &identity.user;
    let sql = query
        .sql("chat_files.name")
        .ok_or_else(ApiError::invalid_input)?;
    let conn = app.db.lock();
    // The columns of a page have no table in their names.
    let mut found = conn
        .prepare(&format!(
            "SELECT * FROM (
               SELECT chat_files.id,chat_files.name,mime_type,byte_size,width,height,
                 chat_files.created_at,chat_files.thread_id,chat_files.message_id,
                 messages.seq,messages.author_kind,messages.author_id
               FROM chat_files JOIN threads ON threads.id=chat_files.thread_id
                 JOIN messages ON messages.id=chat_files.message_id
               WHERE {SHOWN} AND {LIVE} AND (:within IS NULL OR chat_files.thread_id=:within)
             ) AS chat_files WHERE {} ORDER BY {} LIMIT :most",
            sql.conditions, sql.order
        ))?
        .query_map(
            named_params! {
                ":owner": owner, ":within": query.within, ":search": sql.search,
                ":value": sql.after.0, ":id": sql.after.1,
                ":most": i64::try_from(FILE_LIST_PAGE + 1).unwrap_or(i64::MAX),
            },
            |r| {
                let (id, size, at): (String, i64, i64) = (r.get(0)?, r.get(3)?, r.get(6)?);
                let next = query.next(at, size, &id);
                let mut file = json!({
                    "id": id,
                    "name": r.get::<_, String>(1)?,
                    "mimeType": r.get::<_, String>(2)?,
                    "byteSize": size,
                    "createdAt": at,
                    "threadId": r.get::<_, String>(7)?,
                    "messageId": r.get::<_, String>(8)?,
                    "messageSeq": r.get::<_, i64>(9)?,
                    "authorKind": r.get::<_, String>(10)?,
                });
                for (name, value) in [
                    ("width", r.get::<_, Option<u32>>(4)?.map(Value::from)),
                    ("height", r.get::<_, Option<u32>>(5)?.map(Value::from)),
                    ("authorId", r.get::<_, Option<String>>(11)?.map(Value::from)),
                ] {
                    if let Some(value) = value {
                        file[name] = value;
                    }
                }
                Ok((next, file))
            },
        )?
        .collect::<Result<Vec<_>, _>>()?;
    let more = found.len() > FILE_LIST_PAGE;
    found.truncate(FILE_LIST_PAGE);
    let mut answer = json!({});
    if more {
        answer["next"] = json!(found.last().map(|(next, _)| next));
    }
    answer["files"] = found.into_iter().map(|(_, file)| file).collect();
    if query.after.is_none() {
        answer["chats"] = conn
            .prepare(&format!(
                "SELECT chat_files.thread_id,count(*),sum(byte_size)
                 FROM chat_files JOIN threads ON threads.id=chat_files.thread_id
                 WHERE {SHOWN} AND {LIVE} GROUP BY chat_files.thread_id
                 ORDER BY sum(byte_size) DESC,chat_files.thread_id"
            ))?
            .query_map(named_params! { ":owner": owner }, |r| {
                Ok(json!({
                    "threadId": r.get::<_, String>(0)?,
                    "files": r.get::<_, i64>(1)?,
                    "bytes": r.get::<_, i64>(2)?,
                }))
            })?
            .collect::<Result<Vec<_>, _>>()?
            .into();
    }
    Ok(axum::Json(answer))
}

/// Deleted once more, as after a lost answer, it is as deleted as before.
pub async fn remove(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<StatusCode> {
    let owner = &identity.user;
    {
        let conn = app.db.lock();
        let of: Option<String> = conn
            .query_row(
                &format!(
                    "SELECT chat_files.state FROM chat_files
                       JOIN threads ON threads.id=chat_files.thread_id
                     WHERE chat_files.id=?1 AND chat_files.owner_user=?2
                       AND chat_files.message_id IS NOT NULL
                       AND chat_files.state!='arriving' AND {LIVE}"
                ),
                params![id, owner],
                |r| r.get(0),
            )
            .optional()?;
        match of.as_deref() {
            None => return Err(gone()),
            Some("deleted") => return Ok(StatusCode::NO_CONTENT),
            Some(_) => {}
        }
        // The row first: a content without one is swept away later.
        conn.execute("UPDATE chat_files SET state='deleted' WHERE id=?1", [&id])?;
        let _ = fs::remove_file(whole(&app, &id));
    }
    space::settle(&app, owner);
    Ok(StatusCode::NO_CONTENT)
}

pub async fn of_host(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(node_id): Path<String>,
    uri: Uri,
    Query(query): Query<FileListQuery>,
) -> Handled {
    if !pirc_config::valid_node_id(&node_id) || query.within.is_some() {
        return Err(ApiError::invalid_input().into());
    }
    let url = match uri.query() {
        Some(query) => format!("/api/uploads?{query}"),
        None => "/api/uploads".to_owned(),
    };
    let mut response = app
        .relay(&node_id, &identity, HttpMethod::Get, url, None)
        .await?;
    if crate::standalone_work::unknown_route(&response) {
        return Err(ApiError::new(
            409,
            "files_unsupported",
            "This node is too old to list its files",
        )
        .into());
    }
    if let Some(files) = response
        .body
        .as_mut()
        .and_then(|body| body["files"].as_array_mut())
    {
        let conn = app.db.lock();
        let mut of = conn
            .prepare(
                "SELECT id,name FROM sessions s WHERE node_id=?1 AND pi_session_id=?2
                   AND owner_user=?3
                   AND workspace_id NOT IN
                     (SELECT workspace_id FROM workspace_removals WHERE status='removed')
                   AND NOT EXISTS(SELECT 1 FROM trash t WHERE t.kind='work' AND t.ref=s.id)
                   AND NOT EXISTS(SELECT 1 FROM pot_runtime p WHERE p.session_id=s.id)
                   AND NOT EXISTS(SELECT 1 FROM pot_past_sessions p WHERE p.session_id=s.id)",
            )
            .map_err(ApiError::from)?;
        // The node names its own sessions. What is no conversation of the
        // user's Work, such as that of a pot, is not shown.
        files.retain_mut(|file| {
            let Some(remote) = file["sessionId"].as_str().map(str::to_owned) else {
                return false;
            };
            let known = of.query_row(params![node_id, remote, identity.user], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
            });
            let Ok((id, name)) = known else { return false };
            file["sessionId"] = json!(id);
            file["sessionName"] = json!(name);
            true
        });
    }
    Ok(forward(response))
}
