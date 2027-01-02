//! Files of a conversation that arrive in pieces (P91), so that neither the
//! link nor a process holds a large one whole.
//!
//! - `POST /api/sessions/:id/transfers` `{transferId, name, mimeType,
//!   byteSize, sha256}`: says what is coming. Too large (413
//!   `file_too_large`) and no room on the disk (507 `no_space`) are answered
//!   here, before any byte is sent. The same transfer again answers how much
//!   of it is here, so a client goes on from there.
//! - `PUT /api/sessions/:id/transfers/:transfer?offset=` with the next piece.
//!   Any other offset is 409 `transfer_offset` with `details.received`. The
//!   last piece completes the file, and the answer has its `upload`.
//! - `DELETE /api/sessions/:id/transfers/:transfer`: forget it.
//!
//! What has arrived lies in `<uploads>/incoming` as `<session>-<transfer>`
//! (both hashed), with what was announced beside it. It is removed with the
//! conversation, and a day after its last piece.

use std::fs::{self, File, OpenOptions};
use std::io::{Read as _, Seek as _, SeekFrom, Write as _};
use std::os::unix::fs::{OpenOptionsExt as _, PermissionsExt as _};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

use pirc_protocol::FILE_PIECE_BYTES;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::app::{claim_mutable, classify_upload, object, strict};
use crate::error::{ApiError, ApiResult};
use crate::router::{Body, Request, Response};
use crate::services::Node;
use crate::store::{Store as _, UploadRow};
use crate::util::{hex, prefix_uuid, random_bytes, sha256_hex, sha256_of};

const KEPT: Duration = Duration::from_secs(24 * 60 * 60);
/// Left free beside what is counted.
const MARGIN: u64 = 64 * 1024 * 1024;
/// What tells a picture: its first bytes.
const HEAD: usize = 16;

pub(crate) fn unavailable() -> ApiError {
    ApiError::new(
        503,
        "attachment_storage_unavailable",
        "The file could not be stored on this node",
    )
}

pub(crate) fn no_space() -> ApiError {
    ApiError::new(
        507,
        "no_space",
        "The disk of this node has no room for the file",
    )
}

pub(crate) fn written(error: &std::io::Error) -> ApiError {
    match error.kind() {
        std::io::ErrorKind::StorageFull | std::io::ErrorKind::QuotaExceeded => no_space(),
        _ => unavailable(),
    }
}

/// The free bytes of the disk `path` is on, where the system says.
pub(crate) fn free(path: &Path) -> Option<u64> {
    #[cfg(test)]
    if let Some(free) = disk::free(path) {
        return Some(free);
    }
    let space = rustix::fs::statvfs(path).ok()?;
    space.f_bavail.checked_mul(space.f_frsize)
}

/// Whether the disk of `path` has room for `bytes` more.
pub(crate) fn require_room(path: &Path, bytes: u64) -> ApiResult<()> {
    if free(path).is_some_and(|free| free < bytes.saturating_add(MARGIN)) {
        return Err(no_space());
    }
    Ok(())
}

/// Whether a file of `bytes` is taken, `received` of which are here already.
/// It is stored once and copied into the project that reads it.
pub(crate) fn require_file(node: &Node, bytes: u64, received: u64) -> ApiResult<()> {
    if bytes > node.config.file_max_bytes {
        return Err(ApiError::new(
            413,
            "file_too_large",
            "The file is larger than this node takes",
        )
        .with_details(json!({ "maxBytes": node.config.file_max_bytes })));
    }
    require_room(
        &node.config.uploads_dir,
        bytes.saturating_mul(2).saturating_sub(received),
    )
}

/// One file that is arriving.
pub(crate) struct Incoming {
    dir: PathBuf,
    stem: String,
}

fn directory(uploads: &Path) -> PathBuf {
    uploads.join("incoming")
}

fn session_prefix(session: &str) -> String {
    format!("{}-", &sha256_hex(session)[..32])
}

impl Incoming {
    pub(crate) fn of(uploads: &Path, session: &str, transfer: &str) -> ApiResult<Self> {
        let dir = directory(uploads);
        crate::private_dir::create_private_dirs(&dir).map_err(|error| written(&error))?;
        Ok(Self {
            dir,
            stem: format!("{}{}", session_prefix(session), &sha256_hex(transfer)[..32]),
        })
    }

    pub(crate) fn part(&self) -> PathBuf {
        self.dir.join(format!("{}.part", self.stem))
    }

    fn note(&self) -> PathBuf {
        self.dir.join(format!("{}.json", self.stem))
    }

    /// The part, locked: a piece whose connection broke may still be written.
    fn open(&self) -> ApiResult<File> {
        let file = OpenOptions::new()
            .read(true)
            .append(true)
            .create(true)
            .mode(0o600)
            .custom_flags(nix::libc::O_NOFOLLOW | nix::libc::O_NONBLOCK)
            .open(self.part())
            .map_err(|error| written(&error))?;
        file.lock().map_err(|_| unavailable())?;
        let meta = file.metadata().map_err(|_| unavailable())?;
        if !meta.is_file() || meta.permissions().mode() & 0o077 != 0 {
            return Err(unavailable());
        }
        Ok(file)
    }

    pub(crate) fn received(&self) -> ApiResult<u64> {
        match fs::symlink_metadata(self.part()) {
            Ok(meta) => Ok(meta.len()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(0),
            Err(_) => Err(unavailable()),
        }
    }

    /// Adds the piece that starts at `offset`; how much is here then.
    pub(crate) fn append(&self, offset: u64, piece: &[u8], size: u64) -> ApiResult<u64> {
        let mut file = self.open()?;
        let here = file.metadata().map_err(|_| unavailable())?.len();
        if offset != here {
            return Err(
                ApiError::new(409, "transfer_offset", "Another part of the file is next")
                    .with_details(json!({ "received": here })),
            );
        }
        // All of it is here, and only its end was not heard.
        if here == size && piece.is_empty() {
            return Ok(here);
        }
        let after = here + piece.len() as u64;
        if piece.is_empty() || piece.len() > FILE_PIECE_BYTES || after > size {
            return Err(ApiError::invalid_input());
        }
        #[cfg(test)]
        let result = disk::write(&mut file, piece, &self.dir);
        #[cfg(not(test))]
        let result = file.write_all(piece);
        if let Err(error) = result {
            // What did arrive before stays, to go on from.
            let _ = file.set_len(here);
            return Err(written(&error));
        }
        Ok(after)
    }

    /// The first bytes of the whole file, whose content is as announced. One
    /// that is not is removed: it is sent again from its start.
    pub(crate) fn verified(&self, size: u64, sha256: &str) -> ApiResult<Vec<u8>> {
        let mut file = self.open()?;
        file.seek(SeekFrom::Start(0)).map_err(|_| unavailable())?;
        let (length, digest) = sha256_of(&mut file).map_err(|_| unavailable())?;
        if length != size || digest != sha256 {
            let _ = fs::remove_file(self.part());
            return Err(ApiError::new(
                409,
                "transfer_damaged",
                "The file did not arrive as it was sent; send it again",
            ));
        }
        file.seek(SeekFrom::Start(0)).map_err(|_| unavailable())?;
        let mut head = Vec::new();
        (&mut file)
            .take(HEAD as u64)
            .read_to_end(&mut head)
            .map_err(|_| unavailable())?;
        file.sync_all().map_err(|error| written(&error))?;
        Ok(head)
    }

    fn announced(&self) -> ApiResult<Option<Note>> {
        match fs::read(self.note()) {
            Ok(bytes) => Ok(serde_json::from_slice(&bytes).ok()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(_) => Err(unavailable()),
        }
    }

    fn announce(&self, note: &Note) -> ApiResult<()> {
        let bytes = serde_json::to_vec(note).map_err(|_| ApiError::internal())?;
        let next = self.dir.join(format!("{}.next", self.stem));
        OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .custom_flags(nix::libc::O_NOFOLLOW)
            .open(&next)
            .and_then(|mut file| file.write_all(&bytes))
            .and_then(|()| fs::rename(&next, self.note()))
            .map_err(|error| written(&error))
    }

    pub(crate) fn forget(&self) {
        for path in [self.part(), self.note()] {
            let _ = fs::remove_file(path);
        }
    }
}

fn remove_matching(uploads: &Path, matches: impl Fn(&fs::DirEntry) -> bool) {
    let Ok(entries) = fs::read_dir(directory(uploads)) else {
        return;
    };
    for entry in entries.flatten() {
        if matches(&entry) {
            let _ = fs::remove_file(entry.path());
        }
    }
}

/// What arrived of files nobody went on sending.
pub(crate) fn sweep(uploads: &Path, now: SystemTime) {
    remove_matching(uploads, |entry| {
        entry
            .metadata()
            .and_then(|meta| meta.modified())
            .is_ok_and(|at| now.duration_since(at).is_ok_and(|age| age > KEPT))
    });
}

/// What arrived for a conversation that is removed.
pub(crate) fn forget_session(uploads: &Path, session: &str) {
    let prefix = session_prefix(session);
    remove_matching(uploads, |entry| {
        entry.file_name().to_string_lossy().starts_with(&prefix)
    });
}

/// What was announced of a file.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
struct Note {
    name: String,
    mime_type: String,
    byte_size: u64,
    sha256: String,
    /// The stored file, once all of it is here.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    upload_id: Option<String>,
}

impl Note {
    fn parse(body: &Value) -> ApiResult<(String, Self)> {
        let map = object(body)?;
        strict(
            map,
            &["transferId", "name", "mimeType", "byteSize", "sha256"],
        )?;
        let text = |key: &str, max: usize| {
            map.get(key)
                .and_then(Value::as_str)
                .filter(|text| {
                    !crate::chat::js_trim(text).is_empty() && text.encode_utf16().count() <= max
                })
                .ok_or_else(ApiError::invalid_input)
        };
        let id = text("transferId", 100)?;
        let name = text("name", 255)?;
        let mime = text("mimeType", 127)?;
        let sha256 = text("sha256", 64)?;
        let byte_size = map
            .get("byteSize")
            .and_then(Value::as_u64)
            .filter(|size| *size > 0)
            .ok_or_else(ApiError::invalid_input)?;
        if !valid_id(id)
            || name.contains(['/', '\\', '\0'])
            || !mime.contains('/')
            || !mime.bytes().all(|b| b.is_ascii_graphic())
            || sha256.len() != 64
            || !sha256
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        {
            return Err(ApiError::invalid_input());
        }
        Ok((
            id.to_owned(),
            Self {
                name: name.to_owned(),
                mime_type: mime.to_owned(),
                byte_size,
                sha256: sha256.to_owned(),
                upload_id: None,
            },
        ))
    }
}

fn valid_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 100
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

fn upload_json(upload: &UploadRow) -> Value {
    json!({
        "id": upload.id,
        "mimeType": upload.mime_type,
        "byteSize": upload.byte_size,
        "kind": upload.kind,
        "filename": upload.filename,
    })
}

fn answer(id: &str, size: u64, received: u64, upload: Option<&UploadRow>) -> Response {
    let mut transfer = json!({
        "id": id,
        "byteSize": size,
        "received": received,
        "pieceBytes": FILE_PIECE_BYTES,
    });
    if let Some(upload) = upload {
        transfer["upload"] = upload_json(upload);
    }
    Response::json(json!({ "transfer": transfer }))
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> ApiResult<T> + Send + 'static,
) -> ApiResult<T> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|_| ApiError::internal())?
}

pub(crate) async fn begin(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    let (id, note) = Note::parse(request.json())?;
    blocking(move || {
        let uploads = &node.config.uploads_dir;
        sweep(uploads, SystemTime::now());
        let incoming = Incoming::of(uploads, &session.id, &id)?;
        if let Some(known) = incoming.announced()? {
            let same = Note {
                upload_id: None,
                ..known.clone()
            };
            if same != note {
                return Err(ApiError::conflict("Another file is sent under this name"));
            }
            if let Some(upload) = &known.upload_id {
                let upload = crate::upload_origins::authorize(
                    &node.db.lock(),
                    &session.id,
                    &request.user,
                    upload,
                )?;
                return Ok(answer(&id, note.byte_size, note.byte_size, Some(&upload)));
            }
            let received = incoming.received()?;
            require_file(&node, note.byte_size, received)?;
            return Ok(answer(&id, note.byte_size, received, None));
        }
        require_file(&node, note.byte_size, 0)?;
        incoming.forget();
        incoming.announce(&note)?;
        Ok(answer(&id, note.byte_size, 0, None))
    })
    .await
}

fn transfer_id(request: &Request) -> ApiResult<String> {
    request
        .param("transfer")
        .filter(|id| valid_id(id))
        .map(str::to_owned)
        .ok_or_else(ApiError::invalid_input)
}

/// The `offset` of a piece.
pub(crate) fn offset(request: &Request) -> ApiResult<u64> {
    request
        .single_query("offset")?
        .and_then(|offset| offset.parse().ok())
        .ok_or_else(ApiError::invalid_input)
}

pub(crate) async fn piece(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    let id = transfer_id(&request)?;
    let offset = offset(&request)?;
    let bytes = match request.body {
        Body::Raw { bytes, .. } => bytes,
        Body::None => Vec::new(),
        Body::Json(_) => return Err(ApiError::bad_request("Upload body must be raw bytes")),
    };
    let user = request.user;
    blocking(move || {
        let uploads = &node.config.uploads_dir;
        let incoming = Incoming::of(uploads, &session.id, &id)?;
        let mut note = incoming
            .announced()?
            .filter(|note| note.upload_id.is_none())
            .ok_or_else(|| ApiError::new(404, "transfer_unknown", "This file is not being sent"))?;
        let received = incoming.append(offset, &bytes, note.byte_size)?;
        if received < note.byte_size {
            return Ok(answer(&id, note.byte_size, received, None));
        }
        let head = incoming.verified(note.byte_size, &note.sha256)?;
        let (mime_type, kind, filename) = classify_upload(
            &head,
            note.byte_size,
            node.config.upload_max_bytes,
            &note.mime_type,
            Some(&note.name),
        )?;
        let upload = UploadRow {
            id: prefix_uuid("upload"),
            owner_user: user,
            mime_type,
            byte_size: note.byte_size as i64,
            storage_name: format!("{}.bin", hex(&random_bytes::<24>())),
            sha256: note.sha256.clone(),
            kind,
            filename,
            workspace_id: Some(session.workspace_id.clone()),
            session_id: Some(session.id.clone()),
        };
        let stored = uploads.join(&upload.storage_name);
        fs::rename(incoming.part(), &stored).map_err(|_| unavailable())?;
        {
            // The conversation may have been fenced for deletion meanwhile:
            // keep nothing then.
            let db = node.db.lock();
            if let Err(error) = db
                .require_session_available(&session.id)
                .and_then(|()| db.session_workspace(&session).map(drop))
                .and_then(|()| db.create_upload(&upload))
            {
                let _ = fs::remove_file(&stored);
                incoming.forget();
                return Err(error);
            }
        }
        // Only for a client that did not hear the answer.
        note.upload_id = Some(upload.id.clone());
        let _ = incoming.announce(&note);
        Ok(answer(&id, note.byte_size, received, Some(&upload)))
    })
    .await
}

pub(crate) async fn cancel(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    let id = transfer_id(&request)?;
    blocking(move || {
        Incoming::of(&node.config.uploads_dir, &session.id, &id)?.forget();
        Ok(Response::empty(204))
    })
    .await
}

/// A disk that is full, for tests.
#[cfg(test)]
pub(crate) mod disk {
    use std::io::Write as _;
    use std::path::{Path, PathBuf};
    use std::sync::Mutex;

    /// Free bytes of the disk below a folder.
    pub(crate) static FREE: Mutex<Vec<(PathBuf, u64)>> = Mutex::new(Vec::new());
    /// Folders in which the next write stops after so many bytes.
    pub(crate) static FULL: Mutex<Vec<(PathBuf, usize)>> = Mutex::new(Vec::new());

    pub(super) fn free(path: &Path) -> Option<u64> {
        let known = FREE.lock().unwrap();
        known
            .iter()
            .find(|(dir, _)| path.starts_with(dir))
            .map(|(_, free)| *free)
    }

    pub(super) fn write(file: &mut std::fs::File, bytes: &[u8], dir: &Path) -> std::io::Result<()> {
        let full = {
            let mut known = FULL.lock().unwrap();
            let at = known.iter().position(|(under, _)| dir.starts_with(under));
            at.map(|at| known.remove(at).1)
        };
        match full {
            Some(room) => {
                file.write_all(&bytes[..room.min(bytes.len())])?;
                Err(std::io::ErrorKind::StorageFull.into())
            }
            None => file.write_all(bytes),
        }
    }
}

#[cfg(test)]
mod tests;
