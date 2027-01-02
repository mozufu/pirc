//! Immutable, bounded private files with durable receipts and cleanup jobs.
//! Filesystem work runs on blocking workers. A shared directory lock lets
//! uploads run together but excludes cleanup across Gateway processes.
//! Cancellation always proceeds; publishing a receipt rechecks it in SQLite.
use std::{
    collections::HashSet,
    fs::{self, DirBuilder, File, OpenOptions},
    io::{Read, Write},
    os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt},
    path::{Path as FsPath, PathBuf},
    sync::Arc,
    time::Duration,
};

use axum::http::Uri;
use axum::routing::put;
use rusqlite::TransactionBehavior;

use super::*;
use crate::{http::Body, util::sha256_hex};

pub(super) const RETENTION_MS: i64 = 7 * 24 * 60 * 60 * 1000;

pub(super) fn routes() -> Router<AppState> {
    Router::new().route(
        "/api/conversation-submissions/{id}/attachments/{attachment}",
        put(upload),
    )
}
fn unavailable() -> ApiError {
    ApiError::new(
        503,
        "attachment_storage_unavailable",
        "Attachment staging storage is unavailable; retain the local file and retry the same operation",
    )
}
fn conflict() -> ApiError {
    ApiError::new(
        409,
        "attachment_conflict",
        "Attachment bytes do not match the immutable manifest",
    )
}
fn root(app: &AppState) -> PathBuf {
    app.config.state_dir.join("submission-staging")
}
pub(crate) fn private_directory(path: &FsPath, create: bool) -> ApiResult<bool> {
    if create {
        match DirBuilder::new().mode(0o700).create(path) {
            Ok(()) => {
                File::open(path.parent().ok_or_else(unavailable)?)
                    .and_then(|f| f.sync_all())
                    .map_err(|_| unavailable())?;
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
            Err(_) => return Err(unavailable()),
        }
    }
    let metadata = match fs::symlink_metadata(path) {
        Ok(m) => m,
        Err(e) if !create && e.kind() == std::io::ErrorKind::NotFound => return Ok(false),
        Err(_) => return Err(unavailable()),
    };
    if !metadata.is_dir()
        || metadata.file_type().is_symlink()
        || metadata.permissions().mode() & 0o077 != 0
    {
        return Err(unavailable());
    }
    Ok(true)
}
pub(super) fn directory(app: &AppState, session: &str, create: bool) -> ApiResult<Option<PathBuf>> {
    // The server-reserved public ID is the only directory key, never a user filename.
    if !valid_id(session) {
        return Err(unavailable());
    }
    let base = root(app);
    if !private_directory(&base, create)? {
        return Ok(None);
    }
    let dir = base.join(session);
    Ok(private_directory(&dir, create)?.then_some(dir))
}
/// The stored file, private and of the announced length.
pub(super) fn open(path: &FsPath, attachment: &Attachment) -> ApiResult<File> {
    let file = pirc_config::private_files::open_private_regular(path).map_err(|_| unavailable())?;
    let metadata = file.metadata().map_err(|_| unavailable())?;
    if !metadata.is_file()
        || metadata.file_type().is_symlink()
        || metadata.len() != attachment.byte_size
        || metadata.permissions().mode() & 0o077 != 0
    {
        return Err(unavailable());
    }
    Ok(file)
}
/// The bytes, for a request that carries the whole file.
pub(super) fn read_verified(path: &FsPath, attachment: &Attachment) -> ApiResult<Vec<u8>> {
    #[cfg(test)]
    slow_disk::pass(path);
    let file = open(path, attachment)?;
    let mut bytes = Vec::new();
    file.take(attachment.byte_size + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| unavailable())?;
    if bytes.len() as u64 != attachment.byte_size || sha256_hex(&bytes) != attachment.sha256 {
        return Err(unavailable());
    }
    Ok(bytes)
}
/// Whether the file is the announced one, without holding it whole; its first
/// bytes.
pub(super) fn verify(path: &FsPath, attachment: &Attachment) -> ApiResult<Vec<u8>> {
    #[cfg(test)]
    slow_disk::pass(path);
    let (length, digest, head) = digest_of(open(path, attachment)?).map_err(|_| unavailable())?;
    if length != attachment.byte_size || digest != attachment.sha256 {
        return Err(unavailable());
    }
    Ok(head)
}
/// The length, SHA-256 and first bytes of `file`.
pub(crate) fn digest_of(mut file: File) -> std::io::Result<(u64, String, Vec<u8>)> {
    use sha2::{Digest as _, Sha256};
    let mut hasher = Sha256::new();
    let mut length = 0;
    let mut head = Vec::new();
    let mut buffer = vec![0; 256 * 1024];
    loop {
        match file.read(&mut buffer) {
            Ok(0) => break,
            Ok(read) => {
                if length == 0 {
                    head = buffer[..read.min(16)].to_vec();
                }
                hasher.update(&buffer[..read]);
                length += read as u64;
            }
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => {}
            Err(error) => return Err(error),
        }
    }
    let digest = hasher
        .finalize()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    Ok((length, digest, head))
}
struct PartialFile(PathBuf);
impl Drop for PartialFile {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}
/// Test seam: holds the next file operation under a registered directory, as a slow
/// disk would.
#[cfg(test)]
pub(super) mod slow_disk {
    use std::path::{Path, PathBuf};
    use std::sync::Mutex;
    use std::sync::mpsc::{Receiver, Sender};

    /// The directory, what says its write started, and what lets it go on.
    type Held = (PathBuf, Sender<()>, Receiver<()>);
    pub(crate) static HOLD: Mutex<Vec<Held>> = Mutex::new(Vec::new());

    pub(super) fn pass(dir: &Path) {
        let held = {
            let mut holds = HOLD.lock().unwrap();
            let found = holds.iter().position(|(under, ..)| dir.starts_with(under));
            found.map(|index| holds.remove(index))
        };
        if let Some((_, started, release)) = held {
            started.send(()).unwrap();
            release.recv().unwrap();
        }
    }
}

/// The slow part of staging, done without the database lock: the bytes are on
/// disk under a temporary name, or a complete file is there already (`None`).
fn write_part(
    dir: &FsPath,
    attachment: &Attachment,
    bytes: &[u8],
) -> ApiResult<Option<PartialFile>> {
    #[cfg(test)]
    slow_disk::pass(dir);
    let final_path = dir.join(format!("{}.bin", attachment.id));
    match fs::symlink_metadata(&final_path) {
        Ok(_) => {
            verify(&final_path, attachment)?;
            File::open(&final_path)
                .and_then(|f| f.sync_all())
                .map_err(|_| unavailable())?;
            File::open(dir)
                .and_then(|f| f.sync_all())
                .map_err(|_| unavailable())?;
            return Ok(None);
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
        Err(_) => return Err(unavailable()),
    }
    let temporary_path = dir.join(format!(".{}.{}.part", attachment.id, crate::util::uuid()));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&temporary_path)
        .map_err(|_| unavailable())?;
    // Only a successful create_new makes this path ours to remove.
    let temporary = PartialFile(temporary_path);
    file.write_all(bytes)
        .and_then(|()| file.sync_all())
        .map_err(|_| unavailable())?;
    Ok(Some(temporary))
}

/// Give the written bytes their name.
fn publish(dir: &FsPath, attachment: &Attachment, temporary: PartialFile) -> ApiResult<()> {
    let final_path = dir.join(format!("{}.bin", attachment.id));
    // Atomic no-clobber publication. A crash before the receipt can safely
    // adopt this complete file; unexpected existing content is never replaced.
    match fs::hard_link(&temporary.0, &final_path) {
        Ok(()) => {}
        Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
            verify(&final_path, attachment)?;
        }
        Err(_) => return Err(unavailable()),
    }
    File::open(dir)
        .and_then(|f| f.sync_all())
        .map_err(|_| unavailable())?;
    Ok(())
}

fn pending(
    db: &Connection,
    owner: &str,
    operation: &str,
    attachment: &str,
) -> ApiResult<(Preparation, Attachment)> {
    let row = lookup(db, owner, operation)?;
    if row.state != Phase::Preparing {
        return Err(ApiError::new(
            409,
            "submission_cancelled",
            "This submission was cancelled",
        ));
    }
    let workspace = db.get_workspace(&row.workspace_id)?;
    if !db.checkpoint_workspace_visible_to_user(&workspace.id, owner)? {
        return Err(ApiError::not_found("Workspace not found"));
    }
    if row.cleanup_pending {
        return Err(ApiError::new(
            409,
            "attachment_cleanup_pending",
            "Expired attachment staging is being cleaned; retry the same operation after cleanup",
        ));
    }
    let item = row
        .submission
        .as_ref()
        .and_then(|s| s.attachments.iter().find(|a| a.id == attachment))
        .cloned()
        .ok_or_else(|| ApiError::not_found("Attachment not found"))?;
    Ok((row, item))
}
pub(super) fn stage(
    app: &AppState,
    owner: &str,
    operation: &str,
    attachment: &str,
    bytes: &[u8],
) -> ApiResult<Preparation> {
    let digest = sha256_hex(bytes);
    let staging = File::open(&app.config.state_dir).map_err(|_| unavailable())?;
    staging.lock_shared().map_err(|_| unavailable())?;
    let (session, item) = {
        let mut db = app.db.lock();
        let tx = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (row, item) = pending(&tx, owner, operation, attachment)?;
        if bytes.is_empty()
            || bytes.len() > app.config.upload_max_bytes
            || bytes.len() as u64 != item.byte_size
            || digest != item.sha256
        {
            return Err(conflict());
        }
        // Commit before any bytes are written, so crash orphans also expire.
        let stamp = now_ms();
        tx.execute("UPDATE conversation_submissions SET attachments_expires_at=?3,attachments_expired_at=NULL,updated_at=?4 WHERE owner_user=?1 AND operation_id=?2",params![owner,operation,stamp.saturating_add(RETENTION_MS),stamp])?;
        tx.commit()?;
        (row.session_id, item)
    };
    let written = (|| {
        let dir = directory(app, &session, true)?.ok_or_else(unavailable)?;
        let part = write_part(&dir, &item, bytes)?;
        Ok::<_, ApiError>((dir, part))
    })();
    receipt(app, owner, operation, attachment, &item, written)
}
/// Gives the written file its name and records that it is here, unless the
/// message was cancelled meanwhile.
fn receipt(
    app: &AppState,
    owner: &str,
    operation: &str,
    attachment: &str,
    item: &Attachment,
    written: ApiResult<(PathBuf, Option<PartialFile>)>,
) -> ApiResult<Preparation> {
    // Cancellation/deletion can win while the bytes are written.
    let checked = pending(&app.db.lock(), owner, operation, attachment);
    if let Err(error) = checked {
        // Take back what this upload made; a directory with anything else in
        // it stays for the cleanup job.
        if let Ok((dir, part)) = written {
            drop(part);
            let _ = fs::remove_dir(dir);
        }
        return Err(error);
    }
    let published = written.and_then(|(dir, part)| match part {
        Some(part) => publish(&dir, item, part),
        None => Ok(()),
    });
    let mut db = app.db.lock();
    let tx = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
    // If cancelled during publication, its durable cleanup job owns the
    // complete file. Cleanup cannot have run past this upload.
    pending(&tx, owner, operation, attachment)?;
    if let Err(error) = published {
        // A known failed validation must not leave an old ready receipt.
        tx.execute("DELETE FROM conversation_submission_attachments WHERE owner_user=?1 AND operation_id=?2 AND attachment_id=?3",params![owner,operation,attachment])?;
        tx.commit()?;
        return Err(error);
    }
    tx.execute("INSERT INTO conversation_submission_attachments(owner_user,operation_id,attachment_id,byte_size,sha256,created_at) VALUES(?1,?2,?3,?4,?5,?6) ON CONFLICT(owner_user,operation_id,attachment_id) DO NOTHING",params![owner,operation,attachment,item.byte_size,item.sha256,now_ms()])?;
    let row = lookup(&tx, owner, operation)?;
    tx.commit()?;
    Ok(row)
}
/// The name of a file that comes in pieces, until it is whole. Cleanup knows
/// it like any other unfinished one ([`owned_filename`]).
fn pieces(dir: &FsPath, attachment: &Attachment) -> PathBuf {
    dir.join(format!(
        ".{}.00000000-0000-0000-0000-000000000000.part",
        attachment.id
    ))
}
/// What a piece led to.
pub(super) enum Staged {
    /// So much of the file is here.
    Part(u64),
    Whole(Box<Preparation>),
}
/// Takes the piece of an attachment that starts at `offset`.
pub(super) fn stage_piece(
    app: &AppState,
    owner: &str,
    operation: &str,
    attachment: &str,
    offset: u64,
    bytes: &[u8],
) -> ApiResult<Staged> {
    let staging = File::open(&app.config.state_dir).map_err(|_| unavailable())?;
    staging.lock_shared().map_err(|_| unavailable())?;
    let (session, item) = {
        let mut db = app.db.lock();
        let tx = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let (row, item) = pending(&tx, owner, operation, attachment)?;
        if row.staged_attachment_ids.iter().any(|id| id == attachment) {
            return Ok(Staged::Whole(Box::new(row)));
        }
        // As for a whole file: what is written has an end before it is.
        let stamp = now_ms();
        tx.execute("UPDATE conversation_submissions SET attachments_expires_at=?3,attachments_expired_at=NULL,updated_at=?4 WHERE owner_user=?1 AND operation_id=?2",params![owner,operation,stamp.saturating_add(RETENTION_MS),stamp])?;
        tx.commit()?;
        (row.session_id, item)
    };
    let dir = directory(app, &session, true)?.ok_or_else(unavailable)?;
    let path = pieces(&dir, &item);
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
    if after > item.byte_size || (bytes.is_empty() && here < item.byte_size) {
        return Err(ApiError::invalid_input());
    }
    if let Err(error) = file.write_all(bytes) {
        let _ = file.set_len(here);
        return Err(written_error(&error));
    }
    if after < item.byte_size {
        // Cancelled meanwhile: its cleanup waits for this.
        pending(&app.db.lock(), owner, operation, attachment)?;
        return Ok(Staged::Part(after));
    }
    file.sync_all().map_err(|error| written_error(&error))?;
    let (length, digest, _) =
        digest_of(File::open(&path).map_err(|_| unavailable())?).map_err(|_| unavailable())?;
    if length != item.byte_size || digest != item.sha256 {
        let _ = fs::remove_file(&path);
        return Err(ApiError::new(
            409,
            "transfer_damaged",
            "The file did not arrive as it was sent; send it again",
        ));
    }
    let written = Ok((dir, Some(PartialFile(path))));
    receipt(app, owner, operation, attachment, &item, written)
        .map(|row| Staged::Whole(Box::new(row)))
}
pub(crate) fn written_error(error: &std::io::Error) -> ApiError {
    match error.kind() {
        std::io::ErrorKind::StorageFull | std::io::ErrorKind::QuotaExceeded => ApiError::new(
            507,
            "gateway_no_space",
            "The disk of the Gateway has no room for the file",
        ),
        _ => unavailable(),
    }
}
async fn upload(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((operation, attachment)): Path<(String, String)>,
    uri: Uri,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    if !valid_id(&operation) || !valid_id(&attachment) {
        return Err(ApiError::invalid_input());
    }
    if crate::app::query_map(&uri).contains_key("offset") {
        let (offset, bytes) = crate::files::piece_of(&uri, body)?;
        let staged = tokio::task::spawn_blocking(move || {
            stage_piece(
                &app,
                &identity.user,
                &operation,
                &attachment,
                offset,
                &bytes,
            )
        })
        .await
        .map_err(|_| ApiError::internal())??;
        return Ok(axum::Json(match staged {
            Staged::Part(received) => json!({ "received": received }),
            Staged::Whole(row) => json!({ "preparation": row }),
        }));
    }
    // Always transport as bytes, including JSON/HTML files; the manifest owns MIME.
    let Body::Raw {
        bytes,
        content_type,
    } = body
    else {
        return Err(ApiError::invalid_input());
    };
    if content_type
        .as_deref()
        .map(crate::http::media_type)
        .as_deref()
        != Some("application/octet-stream")
    {
        return Err(ApiError::invalid_input());
    }
    let row = tokio::task::spawn_blocking(move || {
        stage(&app, &identity.user, &operation, &attachment, &bytes)
    })
    .await
    .map_err(|_| ApiError::internal())??;
    Ok(axum::Json(json!({"preparation":row})))
}

fn expire(db: &mut Connection, stamp: i64) -> ApiResult<()> {
    let tx = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let due=tx.prepare("SELECT owner_user,operation_id,session_id,payload_json FROM conversation_submissions WHERE state='preparing' AND attachments_expires_at<=?1 AND NOT EXISTS(SELECT 1 FROM conversation_submission_acceptances a WHERE a.owner_user=conversation_submissions.owner_user AND a.operation_id=conversation_submissions.operation_id) LIMIT 32")?.query_map([stamp],|r|Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?,r.get::<_,String>(2)?,r.get::<_,String>(3)?)))?.collect::<Result<Vec<_>,_>>()?;
    for (owner, operation, session, payload) in due {
        let spec: Spec = serde_json::from_str(&payload).map_err(|_| ApiError::internal())?;
        let ids = spec.attachments.iter().map(|a| &a.id).collect::<Vec<_>>();
        tx.execute("INSERT INTO conversation_submission_cleanup(session_id,owner_user,operation_id,attachment_ids_json,created_at) VALUES(?1,?2,?3,?4,?5) ON CONFLICT(session_id) DO NOTHING",params![session,owner,operation,serde_json::to_string(&ids).map_err(|_|ApiError::internal())?,stamp])?;
        tx.execute("DELETE FROM conversation_submission_attachments WHERE owner_user=?1 AND operation_id=?2",params![owner,operation])?;
        // Expiry removes only attachment staging, preserving the draft text/key.
        tx.execute("UPDATE conversation_submissions SET attachments_expires_at=NULL,attachments_expired_at=?3,updated_at=?3 WHERE owner_user=?1 AND operation_id=?2",params![owner,operation,stamp])?;
    }
    tx.commit()?;
    Ok(())
}
fn owned_filename(name: &str, ids: &HashSet<String>) -> bool {
    if let Some(id) = name.strip_suffix(".bin") {
        return ids.contains(id);
    }
    let Some(body) = name.strip_prefix('.').and_then(|n| n.strip_suffix(".part")) else {
        return false;
    };
    let Some((id, nonce)) = body.rsplit_once('.') else {
        return false;
    };
    ids.contains(id)
        && nonce.len() == 36
        && nonce.bytes().enumerate().all(|(i, b)| {
            if [8, 13, 18, 23].contains(&i) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
}
fn clean_directory(app: &AppState, session: &str, ids: &HashSet<String>) -> ApiResult<()> {
    #[cfg(test)]
    slow_disk::pass(&root(app));
    let Some(dir) = directory(app, session, false)? else {
        // A prior unlink may have finished before its directory fsync failed.
        // Persist the absence before acknowledging this cleanup job as done.
        let base = root(app);
        let parent = if private_directory(&base, false)? {
            base.as_path()
        } else {
            app.config.state_dir.as_path()
        };
        File::open(parent)
            .and_then(|f| f.sync_all())
            .map_err(|_| unavailable())?;
        return Ok(());
    };
    let entries = fs::read_dir(&dir)
        .map_err(|_| unavailable())?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| unavailable())?;
    // Validate the complete directory before deleting any positively owned file.
    for entry in &entries {
        if !entry
            .file_name()
            .to_str()
            .is_some_and(|n| owned_filename(n, ids))
            || !entry.file_type().map_err(|_| unavailable())?.is_file()
        {
            return Err(unavailable());
        }
    }
    for entry in entries {
        fs::remove_file(entry.path()).map_err(|_| unavailable())?;
    }
    fs::remove_dir(&dir).map_err(|_| unavailable())?;
    File::open(root(app))
        .and_then(|f| f.sync_all())
        .map_err(|_| unavailable())?;
    Ok(())
}
pub(super) fn sweep(app: &AppState, stamp: i64) -> ApiResult<usize> {
    expire(&mut app.db.lock(), stamp)?;
    // Take the lock before selecting jobs so a second sweeper cannot use
    // a stale page after a draft has been restaged.
    let staging = File::open(&app.config.state_dir).map_err(|_| unavailable())?;
    staging.lock().map_err(|_| unavailable())?;
    let jobs = app
        .db
        .lock()
        .prepare(
            "SELECT session_id,attachment_ids_json FROM conversation_submission_cleanup
         ORDER BY last_attempt_at,created_at LIMIT 32",
        )?
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
        .collect::<Result<Vec<_>, _>>()?;
    let mut done = 0;
    for (session, raw) in jobs {
        let ids: HashSet<String> = serde_json::from_str(&raw).map_err(|_| ApiError::internal())?;
        if clean_directory(app, &session, &ids).is_ok() {
            app.db.lock().execute(
                "DELETE FROM conversation_submission_cleanup WHERE session_id=?1",
                [session],
            )?;
            done += 1;
        } else {
            // Failed paths must not starve later jobs behind one fixed page.
            app.db.lock().execute(
                "UPDATE conversation_submission_cleanup SET last_attempt_at=?2 WHERE session_id=?1",
                params![session, stamp],
            )?;
        }
    }
    Ok(done)
}
/// Startup and periodic retry cover deletion through other feature routes and
/// process death after a logical cancellation. Never scans unrelated directories.
pub(crate) fn start_cleanup(app: &AppState) {
    let weak = Arc::downgrade(app);
    crate::sweeps::spawn("attachment cleanup", move || async move {
        loop {
            let Some(app) = weak.upgrade() else {
                return;
            };
            let result = tokio::task::spawn_blocking(move || sweep(&app, now_ms())).await;
            if !matches!(result, Ok(Ok(_))) {
                crate::log::warn("Submission attachment cleanup could not finish; it will retry");
            }
            tokio::time::sleep(Duration::from_secs(60)).await;
        }
    });
}

#[cfg(test)]
mod tests;
