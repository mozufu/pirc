//! Files of a conversation that are saved on another device (P91), a piece
//! at a time.
//!
//! - `GET /api/sessions/:id/files/download?path=&offset=`: a file of the
//!   workspace.
//! - `GET /api/sessions/:id/uploads/:upload/content?offset=`: a file that was
//!   sent in the conversation.
//! - `GET /api/uploads?search=&kind=&order=&in=&after=`: every file that was
//!   sent in a conversation of this node, a page at a time.
//! - `POST /api/sessions/:id/archives` `{path}`: a folder as one zip, made on
//!   this node. Too much for one (413 `folder_too_large`) and no room on the
//!   disk are answered at once. `GET …/archives/:archive` says how far it is,
//!   `GET …/archives/:archive/content?offset=` reads it, `DELETE` ends it.
//!
//! A piece names the `version` of its file. Asked with `version`, a file that
//! has changed since answers 409 `file_changed`, so that a save never joins
//! two states of it.
//!
//! A zip leaves out what the Files panel does (`.git`), links, and what the
//! node may not read, and says how many of the last two there were. It lies
//! in `<state>/saved-folders`, for an hour after its last piece.

use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufWriter, Read, Seek as _, SeekFrom};
use std::os::fd::OwnedFd;
use std::os::unix::fs::{MetadataExt as _, OpenOptionsExt as _};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use base64::Engine as _;
use pirc_protocol::file_list::{FILE_LIST_PAGE, FileListQuery};
use pirc_protocol::{FILE_PIECE_BYTES, FOLDER_MAX_BYTES};
use rustix::fs::{CWD, FileType, Mode, OFlags, openat};
use serde_json::{Value, json};

use super::{Local, inspect, local, zip};
use crate::app::{object, strict};
use crate::error::{ApiError, ApiResult};
use crate::incoming::{require_room, written};
use crate::router::{Request, Response};
use crate::services::Node;
use crate::store::Store as _;
use crate::util::{prefix_uuid, sha256_hex};

const KEPT: Duration = Duration::from_secs(60 * 60);
/// What one zip may hold: the 16-bit count of its format, and time.
const MAX_ENTRIES: usize = 60_000;
/// Folders in folders; deeper ones hold a file open each.
const MAX_DEPTH: usize = 100;

fn unreadable() -> ApiError {
    ApiError::new(
        403,
        "file_unreadable",
        "The node has no permission to read this",
    )
}

fn gone() -> ApiError {
    ApiError::not_found("Path not found")
}

fn failed(error: &std::io::Error) -> ApiError {
    match error.kind() {
        std::io::ErrorKind::PermissionDenied => unreadable(),
        std::io::ErrorKind::NotFound => gone(),
        _ => ApiError::internal(),
    }
}

/// Opens `real`, a resolved path in `root`, without following a link that took
/// the place of one of its folders since.
fn open_resolved(root: &Path, real: &Path) -> ApiResult<OwnedFd> {
    let root = root.canonicalize().map_err(|_| gone())?;
    let below = real.strip_prefix(&root).map_err(|_| gone())?;
    let folder = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC;
    let any = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
    let mut fd = openat(CWD, &root, folder, Mode::empty()).map_err(|e| failed(&e.into()))?;
    let mut parts = below.components().peekable();
    while let Some(part) = parts.next() {
        let flags = if parts.peek().is_some() { folder } else { any };
        fd = openat(&fd, part.as_os_str(), flags, Mode::empty()).map_err(|e| failed(&e.into()))?;
    }
    Ok(fd)
}

/// What tells one state of a file from another.
fn version(meta: &fs::Metadata) -> String {
    let state = format!(
        "{} {} {} {} {}",
        meta.dev(),
        meta.ino(),
        meta.size(),
        meta.mtime(),
        meta.mtime_nsec()
    );
    sha256_hex(state)[..32].to_owned()
}

/// Where a piece starts, and the state of the file it belongs to.
struct Wanted {
    offset: u64,
    version: Option<String>,
}

fn wanted(request: &Request) -> ApiResult<Wanted> {
    let offset = match request.single_query("offset")? {
        None => 0,
        Some(text) => text.parse().map_err(|_| ApiError::invalid_input())?,
    };
    let version = request.single_query("version")?.map(str::to_owned);
    Ok(Wanted { offset, version })
}

fn piece(mut file: File, name: &str, wanted: &Wanted) -> ApiResult<Response> {
    let meta = file.metadata().map_err(|error| failed(&error))?;
    if !meta.is_file() {
        return Err(ApiError::bad_request("Not a file"));
    }
    let version = version(&meta);
    if wanted
        .version
        .as_ref()
        .is_some_and(|known| *known != version)
    {
        return Err(ApiError::new(
            409,
            "file_changed",
            "The file changed while it was saved; save it again",
        ));
    }
    let size = meta.len();
    let offset = wanted.offset.min(size);
    file.seek(SeekFrom::Start(offset))
        .map_err(|error| failed(&error))?;
    let mut bytes = Vec::new();
    file.take((FILE_PIECE_BYTES as u64).min(size - offset))
        .read_to_end(&mut bytes)
        .map_err(|error| failed(&error))?;
    Ok(Response::json(json!({
        "name": name,
        "size": size,
        "version": version,
        "offset": offset,
        "dataBase64": base64::engine::general_purpose::STANDARD.encode(&bytes),
    })))
}

fn file_name(path: &Path) -> String {
    path.file_name()
        .map_or_else(|| "file".into(), |name| name.to_string_lossy().into_owned())
}

pub(super) async fn file(node: Node, request: Request) -> ApiResult<Response> {
    let local = local(&node, &request)?;
    let path =
        super::optional_string(&request, "path", 1, 4096)?.ok_or_else(ApiError::invalid_input)?;
    let wanted = wanted(&request)?;
    local.access.run(|| {
        let real = inspect::resolve_inside(&local.root, &path)?;
        let file = File::from(open_resolved(&local.root, &real)?);
        piece(file, &file_name(&real), &wanted)
    })
}

/// The file `path` of the session's folder, and its name.
pub(crate) fn open_for(
    node: &Node,
    session: &str,
    user: &str,
    path: &str,
) -> ApiResult<(File, String)> {
    let local = super::local_of(node, session, user)?;
    local.access.run(|| {
        let real = inspect::resolve_inside(&local.root, path)?;
        let file = File::from(open_resolved(&local.root, &real)?);
        Ok((file, file_name(&real)))
    })
}

pub(super) async fn upload(node: Node, request: Request) -> ApiResult<Response> {
    let wanted = wanted(&request)?;
    let upload = crate::upload_origins::authorize(
        &node.db.lock(),
        request.param("id").unwrap_or_default(),
        &request.user,
        request.param("upload").unwrap_or_default(),
    )?;
    let file = crate::upload_origins::open(&node.config.uploads_dir, &upload)?;
    piece(file, &crate::upload_origins::shown_name(&upload), &wanted)
}

/// Files without a conversation, from before schema 2001, are not listed: the
/// Gateway could not say where they belong.
pub(super) async fn list(node: Node, request: Request) -> ApiResult<Response> {
    let query: FileListQuery =
        serde_json::from_value(request.query_object()).map_err(|_| ApiError::invalid_input())?;
    let sql = query
        .sql("COALESCE(filename,'file')")
        .ok_or_else(ApiError::invalid_input)?;
    let db = node.db.lock();
    let mut found = db
        .prepare(&format!(
            "SELECT id,created_at FROM uploads
             WHERE owner_user=:owner AND session_id IS NOT NULL
               AND (:within IS NULL OR session_id=:within)
               AND session_id NOT IN (SELECT session_id FROM session_deletions)
               AND {} ORDER BY {} LIMIT :most",
            sql.conditions, sql.order
        ))?
        .query_map(
            rusqlite::named_params! {
                ":owner": request.user, ":within": query.within, ":search": sql.search,
                ":value": sql.after.0, ":id": sql.after.1,
                ":most": i64::try_from(FILE_LIST_PAGE + 1).unwrap_or(i64::MAX),
            },
            |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)),
        )?
        .collect::<Result<Vec<_>, _>>()?;
    let more = found.len() > FILE_LIST_PAGE;
    found.truncate(FILE_LIST_PAGE);
    let mut next = None;
    let mut files = Vec::with_capacity(found.len());
    for (id, at) in found {
        let upload = db.get_upload(&id)?;
        next = Some(query.next(at, upload.byte_size, &id));
        files.push(json!({
            "id": id,
            "name": crate::upload_origins::shown_name(&upload),
            "mimeType": upload.mime_type,
            "byteSize": upload.byte_size,
            "createdAt": at,
            "sessionId": upload.session_id,
        }));
    }
    let mut answer = json!({ "files": files });
    if more {
        answer["next"] = json!(next);
    }
    Ok(Response::json(answer))
}

// ---------------------------------------------------------------------------
// folders

enum State {
    Making,
    Ready { size: u64, left_out: u64 },
    Failed(ApiError),
}

/// A folder that is saved as a zip.
struct Archive {
    session: String,
    name: String,
    zip: PathBuf,
    /// Bytes of its files, and how many of them are in the zip.
    total: u64,
    done: AtomicU64,
    ended: AtomicBool,
    state: Mutex<State>,
    used: Mutex<Instant>,
}

fn held<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|error| error.into_inner())
}

impl Archive {
    fn json(&self, id: &str) -> ApiResult<Response> {
        *held(&self.used) = Instant::now();
        let mut archive = json!({
            "id": id,
            "name": self.name,
            "totalBytes": self.total,
            "doneBytes": self.done.load(Ordering::Relaxed),
            "ready": false,
        });
        match &*held(&self.state) {
            State::Making => {}
            State::Ready { size, left_out } => {
                archive["ready"] = json!(true);
                archive["size"] = json!(size);
                archive["leftOut"] = json!(left_out);
            }
            State::Failed(error) => return Err(error.clone()),
        }
        Ok(Response::json(json!({ "archive": archive })))
    }

    fn end(&self) {
        self.ended.store(true, Ordering::Relaxed);
        let _ = fs::remove_file(&self.zip);
    }
}

/// The zips of this node.
pub struct Archives {
    dir: PathBuf,
    made: Mutex<HashMap<String, Arc<Archive>>>,
    /// One is made after another.
    turn: Arc<tokio::sync::Semaphore>,
}

impl Archives {
    /// Those of an earlier run are gone: nothing knows them.
    pub fn new(state_dir: &Path) -> Self {
        let dir = state_dir.join("saved-folders");
        let _ = fs::remove_dir_all(&dir);
        Self {
            dir,
            made: Mutex::default(),
            turn: Arc::new(tokio::sync::Semaphore::new(1)),
        }
    }

    fn end_where(&self, which: impl Fn(&Archive) -> bool) {
        held(&self.made).retain(|_, archive| {
            let ends = which(archive);
            if ends {
                archive.end();
            }
            !ends
        });
    }

    pub(crate) fn end_session(&self, session: &str) {
        self.end_where(|archive| archive.session == session);
    }

    /// The node stops: what is being made ends.
    pub(crate) fn close(&self) {
        self.end_where(|_| true);
    }

    fn sweep(&self, kept: Duration) {
        self.end_where(|archive| held(&archive.used).elapsed() > kept);
    }

    fn of(&self, session: &str, id: &str) -> ApiResult<Arc<Archive>> {
        held(&self.made)
            .get(id)
            .filter(|archive| archive.session == session)
            .cloned()
            .ok_or_else(|| {
                ApiError::new(
                    404,
                    "archive_gone",
                    "This folder is no longer ready; save it again",
                )
            })
    }
}

/// Who walks a folder is told of each file, by its path in the zip.
trait Visitor {
    fn folder(&mut self, name: &str) -> ApiResult<()>;
    fn file(&mut self, name: &str, file: File, meta: &fs::Metadata) -> ApiResult<()>;
    fn left_out(&mut self);
}

fn walk(dir: &OwnedFd, prefix: &str, depth: usize, to: &mut dyn Visitor) -> ApiResult<()> {
    to.folder(prefix)?;
    let entries = match rustix::fs::Dir::read_from(dir) {
        Ok(entries) => entries,
        Err(_) => {
            to.left_out();
            return Ok(());
        }
    };
    let mut names = Vec::new();
    for entry in entries {
        let Ok(entry) = entry else {
            to.left_out();
            break;
        };
        let name = entry.file_name().to_owned();
        if !matches!(name.to_bytes(), b"." | b".." | b".git") {
            names.push(name);
        }
        if names.len() > MAX_ENTRIES {
            return Err(too_large());
        }
    }
    names.sort();
    for name in names {
        // A link is not followed, and a pipe or device is not read.
        let opened = openat(
            dir,
            &name,
            OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
            Mode::empty(),
        );
        let Ok(fd) = opened else {
            to.left_out();
            continue;
        };
        let kind = rustix::fs::fstat(&fd).map(|stat| FileType::from_raw_mode(stat.st_mode));
        let path = format!("{prefix}{}", name.to_string_lossy());
        match kind {
            Ok(FileType::Directory) if depth < MAX_DEPTH => {
                walk(&fd, &format!("{path}/"), depth + 1, to)?;
            }
            Ok(FileType::RegularFile) => {
                let file = File::from(fd);
                let meta = file.metadata().map_err(|error| failed(&error))?;
                to.file(&path, file, &meta)?;
            }
            _ => to.left_out(),
        }
    }
    Ok(())
}

fn too_large() -> ApiError {
    ApiError::new(
        413,
        "folder_too_large",
        "The folder holds more than can be saved at once",
    )
    .with_details(json!({ "maxBytes": FOLDER_MAX_BYTES }))
}

/// How much there is, before any of it is read.
#[derive(Default)]
struct Measure {
    bytes: u64,
    entries: usize,
}

impl Measure {
    fn entry(&mut self, bytes: u64) -> ApiResult<()> {
        self.entries += 1;
        self.bytes += bytes;
        if self.entries > MAX_ENTRIES || self.bytes > FOLDER_MAX_BYTES {
            return Err(too_large());
        }
        Ok(())
    }
}

impl Visitor for Measure {
    fn folder(&mut self, _: &str) -> ApiResult<()> {
        self.entry(0)
    }
    fn file(&mut self, _: &str, _: File, meta: &fs::Metadata) -> ApiResult<()> {
        self.entry(meta.len())
    }
    fn left_out(&mut self) {}
}

struct Maker<'a> {
    zip: zip::Writer<BufWriter<File>>,
    archive: &'a Archive,
    /// Whether the conversation may still be read.
    allowed: &'a dyn Fn() -> ApiResult<()>,
    /// The folder can grow while it is read.
    measure: Measure,
    left_out: u64,
}

impl Maker<'_> {
    fn going_on(&self) -> ApiResult<()> {
        if self.archive.ended.load(Ordering::Relaxed) {
            return Err(gone());
        }
        (self.allowed)()
    }
}

impl Visitor for Maker<'_> {
    fn folder(&mut self, name: &str) -> ApiResult<()> {
        self.going_on()?;
        self.measure.entry(0)?;
        self.zip.folder(name).map_err(|error| written(&error))
    }

    fn file(&mut self, name: &str, file: File, meta: &fs::Metadata) -> ApiResult<()> {
        self.going_on()?;
        self.measure.entry(meta.len())?;
        self.zip
            .begin(name, meta.mode(), meta.mtime())
            .map_err(|error| written(&error))?;
        // What is added to the file meanwhile is not read.
        let mut file = file.take(meta.len());
        let mut buffer = vec![0; 256 * 1024];
        loop {
            if self.archive.ended.load(Ordering::Relaxed) {
                return Err(gone());
            }
            let read = match file.read(&mut buffer) {
                Ok(0) => break,
                Ok(read) => read,
                Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(error) => return Err(failed(&error)),
            };
            self.zip
                .write(&buffer[..read])
                .map_err(|error| written(&error))?;
            self.archive.done.fetch_add(read as u64, Ordering::Relaxed);
        }
        self.zip.end().map_err(|error| written(&error))
    }

    fn left_out(&mut self) {
        self.left_out += 1;
    }
}

fn make(archive: &Archive, dir: &OwnedFd, allowed: &dyn Fn() -> ApiResult<()>) -> ApiResult<State> {
    let file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&archive.zip)
        .map_err(|error| written(&error))?;
    let mut maker = Maker {
        zip: zip::Writer::new(BufWriter::new(file)),
        archive,
        allowed,
        measure: Measure::default(),
        left_out: 0,
    };
    let top = archive.name.strip_suffix(".zip").unwrap_or(&archive.name);
    walk(dir, &format!("{top}/"), 0, &mut maker)?;
    let left_out = maker.left_out;
    let size = maker.zip.finish().map_err(|error| written(&error))?;
    (allowed)()?;
    Ok(State::Ready { size, left_out })
}

pub(super) async fn begin(node: Node, request: Request) -> ApiResult<Response> {
    let Local {
        access,
        session,
        root,
    } = local(&node, &request)?;
    let map = object(request.json())?;
    strict(map, &["path"])?;
    let path = map
        .get("path")
        .and_then(Value::as_str)
        .filter(|path| path.len() <= 4096)
        .ok_or_else(ApiError::invalid_input)?
        .to_owned();
    let (dir, name) = access.run(|| {
        let real = inspect::resolve_inside(&root, if path.is_empty() { "." } else { &path })?;
        let dir = open_resolved(&root, &real)?;
        let stat = rustix::fs::fstat(&dir).map_err(|error| failed(&error.into()))?;
        if FileType::from_raw_mode(stat.st_mode) != FileType::Directory {
            return Err(ApiError::bad_request("Not a directory"));
        }
        Ok((dir, file_name(&real)))
    })?;
    let dir = Arc::new(dir);
    let measured = dir.clone();
    let total = tokio::task::spawn_blocking(move || {
        let mut measure = Measure::default();
        walk(&measured, "", 0, &mut measure)?;
        Ok::<_, ApiError>(measure.bytes)
    })
    .await
    .map_err(|_| ApiError::internal())??;
    let archives = &node.archives;
    crate::private_dir::create_private_dirs(&archives.dir).map_err(|error| written(&error))?;
    archives.sweep(KEPT);
    archives.end_session(&session.id);
    require_room(&archives.dir, total)?;
    let id = prefix_uuid("archive");
    let archive = Arc::new(Archive {
        session: session.id,
        name: format!("{name}.zip"),
        zip: archives.dir.join(format!("{id}.zip")),
        total,
        done: AtomicU64::new(0),
        ended: AtomicBool::new(false),
        state: Mutex::new(State::Making),
        used: Mutex::new(Instant::now()),
    });
    held(&archives.made).insert(id.clone(), archive.clone());
    let answer = archive.json(&id);
    let turn = archives.turn.clone();
    let weak = Arc::downgrade(&node);
    tokio::spawn(async move {
        let Ok(_turn) = turn.acquire_owned().await else {
            return;
        };
        let making = archive.clone();
        let made = tokio::task::spawn_blocking(move || {
            if making.ended.load(Ordering::Relaxed) {
                return Err(gone());
            }
            make(&making, &dir, &|| access.run(|| Ok(())))
        })
        .await
        .unwrap_or_else(|_| Err(ApiError::internal()));
        let state = made.unwrap_or_else(|error| {
            let _ = fs::remove_file(&archive.zip);
            State::Failed(error)
        });
        *held(&archive.state) = state;
        if archive.ended.load(Ordering::Relaxed) {
            archive.end();
        }
        drop((_turn, archive));
        tokio::time::sleep(KEPT + Duration::from_secs(60)).await;
        if let Some(node) = weak.upgrade() {
            node.archives.sweep(KEPT);
        }
    });
    answer
}

fn known(node: &Node, request: &Request) -> ApiResult<(String, Arc<Archive>)> {
    let local = local(node, request)?;
    local.access.run(|| Ok(()))?;
    let id = request.param("archive").unwrap_or_default();
    Ok((id.to_owned(), node.archives.of(&local.session.id, id)?))
}

pub(super) async fn status(node: Node, request: Request) -> ApiResult<Response> {
    let (id, archive) = known(&node, &request)?;
    archive.json(&id)
}

pub(super) async fn content(node: Node, request: Request) -> ApiResult<Response> {
    let (_, archive) = known(&node, &request)?;
    let wanted = wanted(&request)?;
    *held(&archive.used) = Instant::now();
    if !matches!(&*held(&archive.state), State::Ready { .. }) {
        return Err(ApiError::conflict("This folder is not ready yet"));
    }
    let file = File::open(&archive.zip).map_err(|error| failed(&error))?;
    piece(file, &archive.name, &wanted)
}

pub(super) async fn end(node: Node, request: Request) -> ApiResult<Response> {
    let session = super::claim(&node, &request)?;
    let id = request.param("archive").unwrap_or_default();
    if let Ok(archive) = node.archives.of(&session.id, id) {
        held(&node.archives.made).remove(id);
        archive.end();
    }
    Ok(Response::empty(204))
}

#[cfg(test)]
mod tests;
