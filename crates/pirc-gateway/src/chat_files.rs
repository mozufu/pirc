//! Files of Chat (P91). The Gateway keeps them, so that they open on every
//! device and outlive the host a pot runs on; files of Work stay on their
//! host (files.rs).
//!
//! - `POST /api/threads/{id}/files` `{fileId, name, mimeType, byteSize,
//!   sha256}` announces a file: too large (413) and no room (507) are answered
//!   here, before a byte is sent. The same again answers how much is here.
//! - `PUT /api/threads/{id}/files/{file}?offset=` with the next piece, at most
//!   1 MiB. Any other offset is 409 `transfer_offset` with
//!   `details.received`.
//! - `DELETE` of the same path forgets one that was not sent.
//! - `GET /api/threads/{id}/files/{file}/content` is a download, as in
//!   files.rs.
//! - `POST /api/threads/{id}/messages` takes `fileIds`, at most 16.
//!
//! A pot gets the files of the messages it is woken by, in its own folder and
//! pictures also as pictures ([`hand_over`]); no other pot ever sees them.
//! What a pot hands over itself is fetched from its host ([`fetch`]).
//!
//! All of them together have a limit ([`space`]); past it a new file is refused
//! with 507 `files_full`. They are listed and deleted one by one in
//! [`list`]; nothing else removes a file that was sent, but the removal of its
//! conversation.
//!
//! Announced as `features.chatFiles`.

pub mod list;
pub mod space;

use std::collections::HashMap;
use std::fs::{self, File, OpenOptions};
use std::io::Write as _;
use std::os::unix::fs::{OpenOptionsExt as _, PermissionsExt as _};
use std::path::PathBuf;
use std::sync::Weak;
use std::time::Duration;

use axum::extract::{Extension, Path, State};
use axum::http::{HeaderMap, Uri};
use axum::routing::{delete, get, post, put};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use pirc_protocol::effect::Trust;
use pirc_protocol::{FILE_PIECE_BYTES, HttpMethod, NodeHttpRequest, NodeHttpResponse};
use rusqlite::{Connection, OptionalExtension as _, Row, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::app::{App, AppState, ReqBody};
use crate::auth::Identity;
use crate::conversation_submissions::attachments::{digest_of, private_directory, written_error};
use crate::db::Session;
use crate::error::{ApiError, ApiResult};
use crate::files::{Kept, Source};
use crate::pots::threads;
use crate::routes::{Handled, urlencoding_component};
use crate::util::now_ms;

/// Files of one message.
pub const MAX_FILES: usize = 16;
/// How long a file waits to be sent.
const WAITS_MS: i64 = 24 * 60 * 60 * 1000;
const SWEEP: Duration = Duration::from_secs(60 * 60);

/// A file of a message, as the app gets it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatFile {
    pub id: String,
    pub name: String,
    pub mime_type: String,
    pub byte_size: i64,
    /// Of a picture that can be shown, so that it has its place before it
    /// arrives.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub width: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub height: Option<u32>,
    /// Its content was deleted; the name stays.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub deleted: bool,
}

const COLUMNS: &str = "id,name,mime_type,byte_size,width,height,state='deleted'";

fn chat_file(r: &Row<'_>) -> rusqlite::Result<ChatFile> {
    Ok(ChatFile {
        id: r.get(0)?,
        name: r.get(1)?,
        mime_type: r.get(2)?,
        byte_size: r.get(3)?,
        width: r.get(4)?,
        height: r.get(5)?,
        deleted: r.get(6)?,
    })
}

/// What says what is coming.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct NewFile {
    pub file_id: String,
    pub name: String,
    pub mime_type: String,
    pub byte_size: u64,
    pub sha256: String,
}

impl NewFile {
    fn validate(&self, most: u64) -> ApiResult<()> {
        let text = |text: &str| {
            !text.trim().is_empty() && text.len() <= 255 && !text.chars().any(char::is_control)
        };
        if !valid(&self.file_id)
            || !text(&self.name)
            || self.name.contains('/')
            || !text(&self.mime_type)
            || self.sha256.len() != 64
            || !self
                .sha256
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        {
            return Err(ApiError::invalid_input());
        }
        if self.byte_size > most {
            return Err(crate::files::too_large(most));
        }
        Ok(())
    }
}

fn valid(id: &str) -> bool {
    (8..=100).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn gone() -> ApiError {
    ApiError::not_found("File not found")
}

fn directory(app: &App) -> ApiResult<PathBuf> {
    let dir = app.config.state_dir.join("chat-files");
    private_directory(&dir, true)?;
    Ok(dir)
}

fn whole(app: &App, id: &str) -> PathBuf {
    app.config.state_dir.join("chat-files").join(id)
}

fn part(app: &App, id: &str) -> PathBuf {
    app.config
        .state_dir
        .join("chat-files")
        .join(format!("{id}.part"))
}

/// A row before it is sent.
struct Waiting {
    name: String,
    mime_type: String,
    byte_size: u64,
    sha256: String,
    ready: bool,
}

/// The user's file `id` that no message has yet.
fn waiting(conn: &Connection, owner: &str, thread: &str, id: &str) -> ApiResult<Waiting> {
    conn.query_row(
        "SELECT name,mime_type,byte_size,sha256,state='ready' FROM chat_files
         WHERE id=?1 AND owner_user=?2 AND thread_id=?3 AND message_id IS NULL
           AND pot_id IS NULL AND state!='deleted'",
        [id, owner, thread],
        |r| {
            Ok(Waiting {
                name: r.get(0)?,
                mime_type: r.get(1)?,
                byte_size: r.get(2)?,
                sha256: r.get(3)?,
                ready: r.get(4)?,
            })
        },
    )
    .optional()?
    .ok_or_else(gone)
}

fn here(app: &App, id: &str, file: &Waiting) -> u64 {
    if file.ready {
        return file.byte_size;
    }
    fs::metadata(part(app, id)).map_or(0, |meta| meta.len())
}

fn progress(id: &str, byte_size: u64, received: u64, ready: bool) -> Value {
    json!({ "file": {
        "id": id,
        "byteSize": byte_size,
        "received": received,
        "pieceBytes": FILE_PIECE_BYTES,
        "ready": ready,
    } })
}

/// Say what is coming into the thread.
fn announce(app: &App, owner: &str, thread: &str, new: &NewFile) -> ApiResult<Value> {
    new.validate(app.config.file_max_bytes)?;
    {
        let conn = app.db.lock();
        threads::require_post(&threads::get(&conn, owner, thread)?)?;
        if let Ok(known) = waiting(&conn, owner, thread, &new.file_id) {
            if known.name != new.name
                || known.mime_type != new.mime_type
                || known.byte_size != new.byte_size
                || known.sha256 != new.sha256
            {
                return Err(taken());
            }
            let received = here(app, &new.file_id, &known);
            return Ok(progress(
                &new.file_id,
                known.byte_size,
                received,
                known.ready,
            ));
        }
    }
    let dir = directory(app)?;
    crate::files::require_room(&dir, new.byte_size)?;
    add(app, owner, Some(thread), None, new)?;
    Ok(progress(&new.file_id, new.byte_size, 0, false))
}

fn taken() -> ApiError {
    ApiError::new(409, "file_exists", "Another file has this ID")
}

/// A new row, if its owner's files have room for it. What was ever known as
/// external content stays that (P29).
fn add(
    app: &App,
    owner: &str,
    thread: Option<&str>,
    pot: Option<(&str, Trust)>,
    new: &NewFile,
) -> ApiResult<()> {
    let now = now_ms();
    let conn = app.db.lock();
    app.file_space.require(app, &conn, owner, new.byte_size)?;
    let added = conn.execute(
        "INSERT INTO chat_files(id,owner_user,thread_id,pot_id,name,mime_type,byte_size,sha256,trust,created_at,touched_at)
         SELECT ?1,?2,?3,?4,?5,?6,?7,?8,
           CASE WHEN ?9='external' OR EXISTS(SELECT 1 FROM chat_files
             WHERE owner_user=?2 AND sha256=?8 AND trust='external')
             THEN 'external' ELSE 'clean' END,
           ?10,?10
         WHERE NOT EXISTS(SELECT 1 FROM chat_files WHERE id=?1)",
        params![
            new.file_id,
            owner,
            thread,
            pot.map(|(pot, _)| pot),
            new.name,
            new.mime_type,
            i64::try_from(new.byte_size).map_err(|_| ApiError::invalid_input())?,
            new.sha256,
            pot.map_or(Trust::Clean, |(_, trust)| trust).as_str(),
            now,
        ],
    )?;
    if added == 0 { Err(taken()) } else { Ok(()) }
}

/// Take the piece that starts at `offset`; `check` answers whether the file
/// is still wanted. Returns how much is here now.
fn take(
    app: &App,
    id: &str,
    (byte_size, sha256): (u64, &str),
    offset: u64,
    bytes: &[u8],
    check: impl Fn(&Connection) -> ApiResult<()>,
) -> ApiResult<u64> {
    let unavailable = || {
        ApiError::new(
            503,
            "attachment_storage_unavailable",
            "The file could not be stored",
        )
    };
    directory(app)?;
    let path = part(app, id);
    let mut file = OpenOptions::new()
        .read(true)
        .append(true)
        .create(true)
        .mode(0o600)
        .open(&path)
        .map_err(|error| written_error(&error))?;
    // A piece whose connection broke may still be written.
    file.lock().map_err(|_| unavailable())?;
    let meta = fs::symlink_metadata(&path).map_err(|_| unavailable())?;
    if !meta.is_file() || meta.permissions().mode() & 0o077 != 0 {
        return Err(unavailable());
    }
    let here = meta.len();
    if offset != here {
        return Err(
            ApiError::new(409, "transfer_offset", "Another part of the file is next")
                .with_details(json!({ "received": here })),
        );
    }
    let after = here + bytes.len() as u64;
    if after > byte_size || (bytes.is_empty() && here < byte_size) {
        return Err(ApiError::invalid_input());
    }
    if let Err(error) = file.write_all(bytes) {
        let _ = file.set_len(here);
        return Err(written_error(&error));
    }
    let complete = after == byte_size;
    if complete {
        file.sync_all().map_err(|error| written_error(&error))?;
        let (length, digest, _) =
            digest_of(File::open(&path).map_err(|_| unavailable())?).map_err(|_| unavailable())?;
        if length != byte_size || digest != sha256 {
            let _ = fs::remove_file(&path);
            return Err(ApiError::new(
                409,
                "transfer_damaged",
                "The file did not arrive as it was sent; send it again",
            ));
        }
    }
    let (width, height) = complete
        .then(|| picture_size(&path, byte_size))
        .flatten()
        .unzip();
    let conn = app.db.lock();
    if let Err(error) = check(&conn) {
        let _ = fs::remove_file(&path);
        return Err(error);
    }
    if complete {
        fs::rename(&path, whole(app, id)).map_err(|error| written_error(&error))?;
    }
    conn.execute(
        "UPDATE chat_files SET touched_at=?2,state=CASE WHEN ?3 THEN 'ready' ELSE state END,
           width=?4,height=?5 WHERE id=?1",
        params![id, now_ms(), complete, width, height],
    )?;
    let owner = complete
        .then(|| {
            conn.query_row("SELECT owner_user FROM chat_files WHERE id=?1", [id], |r| {
                r.get::<_, String>(0)
            })
            .optional()
        })
        .transpose()?
        .flatten();
    drop(conn);
    if let Some(owner) = owner {
        space::tell(app, &owner);
    }
    Ok(after)
}

/// The size of the picture in `path`, if it is one a chat shows.
fn picture_size(path: &std::path::Path, byte_size: u64) -> Option<(u32, u32)> {
    if byte_size > pirc_protocol::picture::SHOWN_MAX_BYTES as u64 {
        return None;
    }
    pirc_protocol::picture::shown_size(&fs::read(path).ok()?)
}

fn forget(app: &App, owner: &str, thread: &str, id: &str) -> ApiResult<()> {
    let conn = app.db.lock();
    waiting(&conn, owner, thread, id)?;
    conn.execute("DELETE FROM chat_files WHERE id=?1", [id])?;
    drop(conn);
    for path in [part(app, id), whole(app, id)] {
        let _ = fs::remove_file(path);
    }
    Ok(())
}

/// The files `ids` of a message the user sends, in order, and whether one of
/// them is external content.
pub fn attach(
    conn: &Connection,
    owner: &str,
    thread: &str,
    message: &str,
    ids: &[String],
) -> ApiResult<Trust> {
    put_on(
        conn,
        owner,
        thread,
        message,
        ids,
        "pot_id IS NULL AND thread_id=?5",
    )
}

/// The file a pot fetched from its host, on the pot's message.
pub fn attach_of_pot(
    conn: &Connection,
    owner: &str,
    thread: &str,
    message: &str,
    id: &str,
) -> ApiResult<Trust> {
    put_on(
        conn,
        owner,
        thread,
        message,
        &[id.to_owned()],
        "pot_id IS NOT NULL AND (thread_id IS NULL OR thread_id=?5)",
    )
}

fn put_on(
    conn: &Connection,
    owner: &str,
    thread: &str,
    message: &str,
    ids: &[String],
    which: &str,
) -> ApiResult<Trust> {
    let mut trust = Trust::Clean;
    for (position, id) in ids.iter().enumerate() {
        let of: Option<String> = conn
            .query_row(
                &format!(
                    "UPDATE chat_files SET message_id=?3,position=?4,thread_id=?5
                     WHERE id=?1 AND owner_user=?2 AND message_id IS NULL AND state='ready'
                       AND {which} RETURNING trust"
                ),
                params![
                    id,
                    owner,
                    message,
                    i64::try_from(position).unwrap_or(0),
                    thread
                ],
                |r| r.get(0),
            )
            .optional()?;
        let Some(of) = of else {
            return Err(ApiError::new(
                409,
                "file_not_ready",
                "A file of the message is not here; add it again",
            ));
        };
        trust = trust.and(Trust::parse_or_external(Some(&of)));
    }
    Ok(trust)
}

/// The names of the user's files `ids`, in their order.
pub fn names(conn: &Connection, owner: &str, ids: &[String]) -> ApiResult<Vec<String>> {
    ids.iter()
        .map(|id| {
            conn.query_row(
                "SELECT name FROM chat_files WHERE id=?1 AND owner_user=?2",
                [id, owner],
                |r| r.get(0),
            )
            .optional()?
            .ok_or_else(gone)
        })
        .collect()
}

/// The message may be taken back: from now on its files wait their whole time.
pub fn touch(conn: &Connection, message: &str) -> rusqlite::Result<()> {
    conn.execute(
        "UPDATE chat_files SET touched_at=?2 WHERE message_id=?1",
        params![message, now_ms()],
    )?;
    Ok(())
}

/// The files of each of `messages`, in one query.
pub fn of_messages(
    conn: &Connection,
    messages: &[&str],
) -> rusqlite::Result<HashMap<String, Vec<ChatFile>>> {
    let mut found: HashMap<String, Vec<ChatFile>> = HashMap::new();
    let ids = serde_json::to_string(messages).unwrap_or_default();
    let mut statement = conn.prepare_cached(&format!(
        "SELECT {COLUMNS},message_id FROM chat_files
         WHERE message_id IN (SELECT value FROM json_each(?1)) ORDER BY message_id,position"
    ))?;
    let mut rows = statement.query([ids])?;
    while let Some(r) = rows.next()? {
        found
            .entry(r.get("message_id")?)
            .or_default()
            .push(chat_file(r)?);
    }
    Ok(found)
}

/// What the text of a wake says about the files that come with it.
pub fn described(files: &[ChatFile]) -> String {
    if files.is_empty() {
        return String::new();
    }
    let list: Vec<String> = files
        .iter()
        .map(|file| {
            format!(
                "- {} ({}, {} bytes)",
                file.name, file.mime_type, file.byte_size
            )
        })
        .collect();
    format!("\n\nFiles of this message:\n{}", list.join("\n"))
}

/// How the files of a wake reached the host.
#[derive(Debug, PartialEq, Eq)]
pub enum Handed {
    /// The uploads to name in the delivery.
    Uploads(Vec<String>),
    /// They cannot go there, and why: the message goes without them.
    Without(String),
    /// The host is away: the message waits.
    Offline(String),
    /// Something went wrong on the way; another attempt may work.
    Failed(String),
}

fn request(
    app: &App,
    session: &Session,
    owner: &str,
    method: HttpMethod,
    rest: &str,
    payload: Option<Value>,
    bytes: Option<&[u8]>,
) -> Option<(String, NodeHttpRequest)> {
    let (node, remote) = (session.node_id.as_ref()?, session.pi_session_id.as_ref()?);
    let _ = app;
    Some((
        node.clone(),
        NodeHttpRequest {
            method,
            url: format!("/api/sessions/{}{rest}", urlencoding_component(remote)),
            user: owner.to_owned(),
            payload,
            body_base64: bytes.map(|bytes| STANDARD.encode(bytes)),
            content_type: bytes.map(|_| "application/octet-stream".to_owned()),
        },
    ))
}

fn code(response: &NodeHttpResponse) -> &str {
    response
        .body
        .as_ref()
        .and_then(|body| body["error"]["code"].as_str())
        .unwrap_or("")
}

/// Bring the files of `message` into the folder of the pot's session, before
/// the message itself is delivered. The same file again is answered by the
/// host at once, so that a second attempt costs nothing.
pub async fn hand_over(app: &App, session: &Session, owner: &str, message: &str) -> Handed {
    let files: Vec<(ChatFile, String)> = {
        let conn = app.db.lock();
        let read = || -> rusqlite::Result<Vec<(ChatFile, String)>> {
            conn.prepare(&format!(
                "SELECT {COLUMNS},sha256 FROM chat_files
                 WHERE message_id=?1 AND owner_user=?2 AND state='ready' ORDER BY position"
            ))?
            .query_map([message, owner], |r| Ok((chat_file(r)?, r.get("sha256")?)))?
            .collect()
        };
        match read() {
            Ok(files) => files,
            Err(error) => return Handed::Failed(error.to_string()),
        }
    };
    let mut uploads = Vec::with_capacity(files.len());
    for (file, sha256) in &files {
        match send_one(app, session, owner, file, sha256).await {
            Ok(upload) => uploads.push(upload),
            Err(handed) => return handed,
        }
    }
    Handed::Uploads(uploads)
}

async fn send_one(
    app: &App,
    session: &Session,
    owner: &str,
    file: &ChatFile,
    sha256: &str,
) -> Result<String, Handed> {
    let send = |method, rest: String, payload, bytes: Option<Vec<u8>>| async move {
        let Some((node, request)) = request(
            app,
            session,
            owner,
            method,
            &rest,
            payload,
            bytes.as_deref(),
        ) else {
            return Err(Handed::Failed("The session has no node".into()));
        };
        app.nodes.request(&node, request).await.map_err(|error| {
            if error.code == "node_offline" {
                Handed::Offline(error.message)
            } else {
                Handed::Failed(error.message)
            }
        })
    };
    let refused = |response: &NodeHttpResponse| {
        let reason = response
            .body
            .as_ref()
            .and_then(|body| body["error"]["message"].as_str())
            .unwrap_or("The host did not take the file")
            .to_owned();
        match response.status {
            // The host has no room, or takes no file that large.
            413 | 507 => Handed::Without(reason),
            _ => Handed::Failed(reason),
        }
    };
    let begun = send(
        HttpMethod::Post,
        "/transfers".into(),
        Some(json!({
            "transferId": file.id,
            "name": file.name,
            "mimeType": file.mime_type,
            "byteSize": file.byte_size,
            "sha256": sha256,
        })),
        None,
    )
    .await?;
    if crate::standalone_work::unknown_route(&begun) {
        return Err(Handed::Without(
            "this host runs an older version of pirc that takes no files in Chat".into(),
        ));
    }
    let mut answer = begun;
    let mut moved = false;
    loop {
        let offset = if answer.status == 409 && code(&answer) == "transfer_offset" && !moved {
            moved = true;
            answer
                .body
                .as_ref()
                .and_then(|body| body["error"]["details"]["received"].as_u64())
        } else if answer.status >= 400 {
            return Err(refused(&answer));
        } else {
            let transfer = answer.body.as_ref().map(|body| &body["transfer"]);
            if let Some(upload) = transfer.and_then(|transfer| transfer["upload"]["id"].as_str()) {
                return Ok(upload.to_owned());
            }
            transfer.and_then(|transfer| transfer["received"].as_u64())
        };
        let Some(offset) = offset else {
            return Err(Handed::Failed(
                "The host answered with something else".into(),
            ));
        };
        let path = whole(app, &file.id);
        let bytes = tokio::task::spawn_blocking(move || crate::files::piece_at(&path, offset))
            .await
            .ok()
            .and_then(Result::ok);
        let Some(bytes) = bytes else {
            return Err(Handed::Without(format!("{} is no longer there", file.name)));
        };
        answer = send(
            HttpMethod::Put,
            format!(
                "/transfers/{}?offset={offset}",
                urlencoding_component(&file.id)
            ),
            None,
            Some(bytes),
        )
        .await?;
    }
}

/// What a host says about a file one of its agents hands over.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Offered {
    pub upload_id: String,
    pub name: String,
    pub mime_type: String,
    pub byte_size: u64,
    pub sha256: String,
}

impl Offered {
    /// The same upload is the same file here, so that a long way can be gone
    /// in several requests.
    fn file_id(&self) -> String {
        format!(
            "file_{}",
            self.upload_id
                .strip_prefix("upload_")
                .unwrap_or(&self.upload_id)
        )
    }
}

/// How long one request of a pot fetches: its host asks again before it stops
/// waiting for an answer (`AGENT_REQUEST_TIMEOUT_MS`).
const FETCHES_FOR: Duration = Duration::from_secs(15);

/// Fetch what a pot hands over from its host, to be attached to its message:
/// its ID once all of it is here, `None` when the host is to ask again. A
/// later change of the file does not reach the copy.
pub async fn fetch(
    app: &App,
    session: &Session,
    owner: &str,
    (pot, trust): (&str, Trust),
    offered: &Offered,
) -> ApiResult<Option<String>> {
    let new = NewFile {
        file_id: offered.file_id(),
        name: offered.name.clone(),
        mime_type: offered.mime_type.clone(),
        byte_size: offered.byte_size,
        sha256: offered.sha256.clone(),
    };
    new.validate(app.config.file_max_bytes)?;
    if !valid(&offered.upload_id) {
        return Err(ApiError::invalid_input());
    }
    let known = app
        .db
        .lock()
        .query_row(
            "SELECT owner_user=?2 AND pot_id=?3 AND sha256=?4 AND byte_size=?5
               AND message_id IS NULL,state='ready'
             FROM chat_files WHERE id=?1",
            params![
                new.file_id,
                owner,
                pot,
                new.sha256,
                i64::try_from(new.byte_size).map_err(|_| ApiError::invalid_input())?
            ],
            |r| Ok((r.get::<_, bool>(0)?, r.get::<_, bool>(1)?)),
        )
        .optional()?;
    match known {
        Some((false, _)) => return Err(taken()),
        Some((true, true)) => return Ok(Some(new.file_id)),
        Some((true, false)) => {}
        None => {
            crate::files::require_room(&directory(app)?, new.byte_size)?;
            add(app, owner, None, Some((pot, trust)), &new)?;
        }
    }
    let fetched = fetch_pieces(app, session, owner, &offered.upload_id, &new).await;
    if fetched.is_err() {
        discard(app, &new.file_id);
    }
    Ok(fetched?.then_some(new.file_id))
}

/// Forget a fetched file whose message was not posted.
pub fn discard(app: &App, id: &str) {
    let gone = app.db.lock().execute(
        "DELETE FROM chat_files WHERE id=?1 AND message_id IS NULL",
        [id],
    );
    if matches!(gone, Ok(1)) {
        for path in [part(app, id), whole(app, id)] {
            let _ = fs::remove_file(path);
        }
    }
}

async fn fetch_pieces(
    app: &App,
    session: &Session,
    owner: &str,
    upload: &str,
    new: &NewFile,
) -> ApiResult<bool> {
    let until = tokio::time::Instant::now() + FETCHES_FOR;
    let damaged = || {
        ApiError::new(
            502,
            "invalid_node_response",
            "The host answered with something else than the file",
        )
    };
    let mut offset = fs::metadata(part(app, &new.file_id)).map_or(0, |meta| meta.len());
    loop {
        if tokio::time::Instant::now() >= until {
            return Ok(false);
        }
        let rest = format!("/uploads/{upload}/content?offset={offset}");
        let (node, request) =
            request(app, session, owner, HttpMethod::Get, &rest, None, None).ok_or_else(damaged)?;
        let response = app.nodes.request(&node, request).await?;
        if response.status >= 400 {
            return Err(damaged());
        }
        let body = response.body.unwrap_or_default();
        let bytes = STANDARD
            .decode(body["dataBase64"].as_str().unwrap_or_default())
            .map_err(|_| damaged())?;
        if body["size"].as_u64() != Some(new.byte_size)
            || bytes.len() > FILE_PIECE_BYTES
            || (bytes.is_empty() && new.byte_size > 0)
        {
            return Err(damaged());
        }
        // Writing is quick beside the way of a piece over the link.
        offset = take(
            app,
            &new.file_id,
            (new.byte_size, &new.sha256),
            offset,
            &bytes,
            |_| Ok(()),
        )?;
        if offset == new.byte_size {
            return Ok(true);
        }
    }
}

/// Remove what was never sent, and the contents no row names any more.
pub fn sweep(app: &App, now: i64) -> ApiResult<usize> {
    let dir = directory(app)?;
    let keep: std::collections::HashSet<String> = {
        let conn = app.db.lock();
        conn.execute(
            "DELETE FROM chat_files WHERE message_id IS NULL AND touched_at<?1",
            [now - WAITS_MS],
        )?;
        conn.prepare("SELECT id FROM chat_files WHERE state!='deleted'")?
            .query_map([], |r| r.get(0))?
            .collect::<Result<_, _>>()?
    };
    let mut removed = 0;
    for entry in fs::read_dir(dir)
        .map_err(|_| ApiError::internal())?
        .flatten()
    {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        if !keep.contains(name.trim_end_matches(".part")) && fs::remove_file(entry.path()).is_ok() {
            removed += 1;
        }
    }
    Ok(removed)
}

pub fn start(app: &AppState) {
    let weak: Weak<App> = std::sync::Arc::downgrade(app);
    crate::sweeps::spawn("chat files", move || async move {
        loop {
            {
                let Some(app) = weak.upgrade() else { return };
                let swept = tokio::task::spawn_blocking(move || sweep(&app, now_ms())).await;
                if !matches!(swept, Ok(Ok(_))) {
                    crate::log::warn_event("chat_files_failed", "old chat files were not removed")
                        .emit();
                }
            }
            tokio::time::sleep(SWEEP).await;
        }
    });
}

async fn begin(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(thread): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let new: NewFile = body.parse()?;
    Ok(axum::Json(announce(&app, &identity.user, &thread, &new)?))
}

async fn piece(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((thread, id)): Path<(String, String)>,
    uri: Uri,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let (offset, bytes) = crate::files::piece_of(&uri, body)?;
    let answer = tokio::task::spawn_blocking(move || {
        let owner = &identity.user;
        let file = waiting(&app.db.lock(), owner, &thread, &id)?;
        if file.ready {
            return Ok(progress(&id, file.byte_size, file.byte_size, true));
        }
        let received = take(
            &app,
            &id,
            (file.byte_size, &file.sha256),
            offset,
            &bytes,
            |conn| waiting(conn, owner, &thread, &id).map(|_| ()),
        )?;
        Ok::<_, ApiError>(progress(
            &id,
            file.byte_size,
            received,
            received == file.byte_size,
        ))
    })
    .await
    .map_err(|_| ApiError::internal())??;
    Ok(axum::Json(answer))
}

async fn cancel(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((thread, id)): Path<(String, String)>,
) -> ApiResult<axum::http::StatusCode> {
    forget(&app, &identity.user, &thread, &id)?;
    Ok(axum::http::StatusCode::NO_CONTENT)
}

async fn content(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((thread, id)): Path<(String, String)>,
    headers: HeaderMap,
) -> Handled {
    let kept = {
        let conn = app.db.lock();
        threads::get(&conn, &identity.user, &thread)?;
        conn.query_row(
            "SELECT name,byte_size,sha256,state FROM chat_files
             WHERE id=?1 AND owner_user=?2 AND thread_id=?3 AND state IN ('ready','deleted')",
            [&id, &identity.user, &thread],
            |r| {
                Ok((
                    Kept {
                        path: whole(&app, &id),
                        name: r.get(0)?,
                        size: r.get(1)?,
                        version: r.get(2)?,
                    },
                    r.get::<_, String>(3)?,
                ))
            },
        )
        .optional()
        .map_err(ApiError::from)?
    };
    match kept {
        None => Err(gone().into()),
        Some((_, state)) if state == "deleted" => {
            Err(ApiError::new(410, "file_deleted", "The file was deleted").into())
        }
        Some((kept, _)) => crate::files::download(Source::Kept(kept), &headers).await,
    }
}

pub fn routes() -> axum::Router<AppState> {
    axum::Router::new()
        .route("/api/threads/{id}/files", post(begin))
        .route("/api/threads/{id}/files/{file}", put(piece).delete(cancel))
        .route("/api/threads/{id}/files/{file}/content", get(content))
        .route("/api/chat-files", get(list::of_chat).put(space::change))
        .route("/api/chat-files/space", get(space::show))
        .route("/api/chat-files/{id}", delete(list::remove))
}

#[cfg(test)]
mod page_tests;
#[cfg(test)]
pub(crate) mod tests;
