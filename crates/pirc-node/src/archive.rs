//! Reversible archive of node directory workspaces: offline with the command
//! below, and on the running node when a workspace is removed in the app
//! ([`live`]).
//!
//! The archive list is a private JSON file under the node's state directory;
//! no database row, session file or workspace file is deleted. The admin
//! stops the node, runs this tool with the node's environment, and starts the
//! node again. Archived workspaces stay out of registration and every
//! operation on their workspace or session IDs is refused until restored.
//! Restoring is allowed only when the workspace and role limits permit it.

use std::collections::HashSet;
use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::Duration;

use pirc_config::{ConfigWorkspace, Env, NodeConfig};
use pirc_protocol::HttpMethod;
use rusqlite::{Connection, OpenFlags, OptionalExtension, params};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::error::{ApiError, ApiResult};

pub(crate) mod live;

pub const ARCHIVE_VERSION: u32 = 1;
pub const ARCHIVE_FILE: &str = "archived-workspaces.json";
pub const PREVIOUS_FILE: &str = "archived-workspaces.previous.json";
pub const LOCK_FILE: &str = "node.lock";
const MAX_ARCHIVE_BYTES: u64 = 4 * 1024 * 1024;

pub const USAGE: &str = "Usage: pirc-node archive [list]
       pirc-node archive --archive <workspace-id>... [--apply]
       pirc-node archive --restore <workspace-id>... [--apply]

Lists archived and active workspaces by default; changing the archive list
requires --apply. Run with the node's environment (PIRC_STATE_DIR,
PIRC_DATABASE_PATH, PIRC_CONFIG_DIR) while the node is stopped.

  --archive <id>   archive a workspace by ID (may be repeated)
  --restore <id>   restore an archived workspace by ID (may be repeated)
  --apply          write the new archive list atomically; without it only
                   preview and validate the requested change
  --help           show this help
";

/// The node's state paths, resolved the same way as `NodeConfig::load`.
#[derive(Clone, Debug)]
pub struct ArchivePaths {
    pub state_dir: PathBuf,
    pub database_path: PathBuf,
    pub sessions_dir: PathBuf,
    pub uploads_dir: PathBuf,
    pub config_dir: PathBuf,
    pub workspace_memory_dir: PathBuf,
    pub browser_profiles_dir: PathBuf,
}

impl ArchivePaths {
    pub fn from_env(env: &Env) -> Self {
        let state_dir = env.resolve(env.get("PIRC_STATE_DIR").unwrap_or(".state"));
        let database_path = env.get("PIRC_DATABASE_PATH").map_or_else(
            || state_dir.join("gateway.sqlite"),
            |file| env.resolve(file),
        );
        let sessions_dir = env
            .get("PIRC_SESSIONS_DIR")
            .map_or_else(|| state_dir.join("sessions"), |dir| env.resolve(dir));
        let uploads_dir = env
            .get("PIRC_UPLOADS_DIR")
            .map_or_else(|| state_dir.join("uploads"), |dir| env.resolve(dir));
        let workspace_memory_dir = env.get("PIRC_WORKSPACE_MEMORY_DIR").map_or_else(
            || state_dir.join("workspace-memory"),
            |dir| env.resolve(dir),
        );
        let browser_profiles_dir = env
            .get("PIRC_BROWSER_PROFILES_DIR")
            .map_or_else(|| state_dir.join("browser"), |dir| env.resolve(dir));
        Self {
            state_dir,
            database_path,
            sessions_dir,
            uploads_dir,
            config_dir: pirc_config::default_config_dir(env),
            workspace_memory_dir,
            browser_profiles_dir,
        }
    }

    pub fn from_config(config: &NodeConfig) -> Self {
        Self {
            state_dir: config.state_dir.clone(),
            database_path: config.database_path.clone(),
            sessions_dir: config.sessions_dir.clone(),
            uploads_dir: config.uploads_dir.clone(),
            config_dir: config.config_dir.clone(),
            workspace_memory_dir: config.workspace_memory_dir.clone(),
            browser_profiles_dir: config.browser.profiles_dir.clone(),
        }
    }

    pub fn archive_file(&self) -> PathBuf {
        self.state_dir.join(ARCHIVE_FILE)
    }

    pub fn previous_file(&self) -> PathBuf {
        self.state_dir.join(PREVIOUS_FILE)
    }

    pub fn lock_file(&self) -> PathBuf {
        self.state_dir.join(LOCK_FILE)
    }

    fn protected_paths(&self) -> Vec<(&'static str, PathBuf)> {
        vec![
            ("state directory", self.state_dir.clone()),
            ("node database", self.database_path.clone()),
            ("sessions directory", self.sessions_dir.clone()),
            ("uploads directory", self.uploads_dir.clone()),
            ("agent config directory", self.config_dir.clone()),
            (
                "workspace memory directory",
                self.workspace_memory_dir.clone(),
            ),
            (
                "browser profiles directory",
                self.browser_profiles_dir.clone(),
            ),
            ("checkpoint directory", self.state_dir.join("checkpoints")),
        ]
    }
}

/// The node-lifetime exclusive state lock, held by a running node and by an
/// archive command. The file is private and unlocked automatically if the
/// process exits; `Services::close` releases it explicitly for tests and
/// clean restarts.
pub struct StateLock {
    file: File,
}

impl StateLock {
    pub fn acquire(paths: &ArchivePaths) -> Result<Self, String> {
        let path = paths.lock_file();
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .mode(0o600)
            .custom_flags(nix::libc::O_NOFOLLOW | nix::libc::O_CLOEXEC)
            .open(&path)
            .map_err(|error| {
                format!(
                    "cannot open state lock {}: {error}; run with the node's environment \
                     (PIRC_STATE_DIR, PIRC_DATABASE_PATH) and check the state directory",
                    path.display()
                )
            })?;
        let metadata = file
            .metadata()
            .map_err(|error| format!("cannot inspect state lock {}: {error}", path.display()))?;
        if !metadata.is_file()
            || metadata.nlink() != 1
            || metadata.uid() != nix::unistd::getuid().as_raw()
            || metadata.mode() & 0o077 != 0
        {
            return Err(format!(
                "state lock {} is not a private regular file owned by this user",
                path.display()
            ));
        }
        match rustix::fs::flock(&file, rustix::fs::FlockOperation::NonBlockingLockExclusive) {
            Ok(()) => Ok(Self { file }),
            Err(error)
                if error == rustix::io::Errno::WOULDBLOCK || error == rustix::io::Errno::AGAIN =>
            {
                Err(format!(
                    "the node is running or another archive command holds {}; stop the node \
                     before using `pirc-node archive`",
                    path.display()
                ))
            }
            Err(error) => Err(format!("cannot lock {}: {error}", path.display())),
        }
    }
}

impl Drop for StateLock {
    fn drop(&mut self) {
        let _ = rustix::fs::flock(&self.file, rustix::fs::FlockOperation::Unlock);
    }
}

/// One archived workspace as stored in the private archive list.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ArchivedWorkspace {
    pub id: String,
    pub canonical_path: String,
    pub display_name: String,
    pub mode: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct ArchiveFile {
    version: u32,
    workspaces: Vec<ArchivedWorkspace>,
}

/// The validated archive list held by a running node or loaded by the tool.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ArchiveList {
    entries: Vec<ArchivedWorkspace>,
}

impl ArchiveList {
    fn sorted(mut entries: Vec<ArchivedWorkspace>) -> Self {
        entries.sort_by(|left, right| left.id.cmp(&right.id));
        Self { entries }
    }

    pub fn entries(&self) -> &[ArchivedWorkspace] {
        &self.entries
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn get_by_id(&self, id: &str) -> Option<&ArchivedWorkspace> {
        self.entries.iter().find(|entry| entry.id == id)
    }

    pub fn get_by_path(&self, canonical_path: &str) -> Option<&ArchivedWorkspace> {
        self.entries
            .iter()
            .find(|entry| entry.canonical_path == canonical_path)
    }

    pub fn contains_id(&self, id: &str) -> bool {
        self.get_by_id(id).is_some()
    }

    pub fn contains_path(&self, canonical_path: &str) -> bool {
        self.get_by_path(canonical_path).is_some()
    }
}

/// The error returned by a running node for an operation naming an archived
/// workspace or session.
pub fn archived_error(entry: &ArchivedWorkspace) -> ApiError {
    ApiError::new(
        409,
        "workspace_archived",
        format!(
            "Workspace {} at {} is archived and unavailable. Add its folder again in the app, \
             or stop the node and run \
             `pirc-node archive --restore {} --apply` with the node's environment to restore it.",
            entry.id, entry.canonical_path, entry.id
        ),
    )
}

pub fn archived_id_error(archive: &ArchiveList, workspace_id: &str) -> Option<ApiError> {
    archive.get_by_id(workspace_id).map(archived_error)
}

/// Serialize the empty list, used when preserving the previous version on the
/// first apply.
fn empty_archive_bytes() -> Result<Vec<u8>, String> {
    archive_bytes(&ArchiveList::default())
}

fn archive_bytes(list: &ArchiveList) -> Result<Vec<u8>, String> {
    let file = ArchiveFile {
        version: ARCHIVE_VERSION,
        workspaces: list.entries.clone(),
    };
    let mut bytes = serde_json::to_vec_pretty(&file)
        .map_err(|error| format!("cannot serialize archive list: {error}"))?;
    bytes.push(b'\n');
    Ok(bytes)
}

fn open_private_read(path: &Path) -> Result<File, String> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(nix::libc::O_NOFOLLOW | nix::libc::O_CLOEXEC)
        .open(path)
        .map_err(|error| format!("cannot read {}: {error}", path.display()))?;
    let metadata = file
        .metadata()
        .map_err(|error| format!("cannot inspect {}: {error}", path.display()))?;
    if !metadata.is_file()
        || metadata.nlink() != 1
        || metadata.uid() != nix::unistd::getuid().as_raw()
        || metadata.mode() & 0o077 != 0
    {
        return Err(format!(
            "{} is not a private regular file owned by this user (mode must be 0600)",
            path.display()
        ));
    }
    Ok(file)
}

fn read_archive_bytes(path: &Path) -> Result<Option<Vec<u8>>, String> {
    match std::fs::symlink_metadata(path) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(format!("cannot inspect {}: {error}", path.display())),
        Ok(_) => {
            let file = open_private_read(path)?;
            if file
                .metadata()
                .map_err(|error| format!("cannot inspect {}: {error}", path.display()))?
                .len()
                > MAX_ARCHIVE_BYTES
            {
                return Err(format!(
                    "{} is larger than the {} byte archive list limit",
                    path.display(),
                    MAX_ARCHIVE_BYTES
                ));
            }
            let mut bytes = Vec::new();
            file.take(MAX_ARCHIVE_BYTES + 1)
                .read_to_end(&mut bytes)
                .map_err(|error| format!("cannot read {}: {error}", path.display()))?;
            if bytes.len() as u64 > MAX_ARCHIVE_BYTES {
                return Err(format!(
                    "{} is larger than the {} byte archive list limit",
                    path.display(),
                    MAX_ARCHIVE_BYTES
                ));
            }
            Ok(Some(bytes))
        }
    }
}

pub fn load_archive(paths: &ArchivePaths) -> Result<ArchiveList, String> {
    let path = paths.archive_file();
    let Some(bytes) = read_archive_bytes(&path)? else {
        return Ok(ArchiveList::default());
    };
    let parsed: ArchiveFile = serde_json::from_slice(&bytes).map_err(|error| {
        format!(
            "invalid workspace archive list {}: {error}; repair it or restore {} from backup \
             while the node is stopped",
            path.display(),
            paths.previous_file().display()
        )
    })?;
    if parsed.version != ARCHIVE_VERSION {
        return Err(format!(
            "unsupported workspace archive list version {} in {}; this pirc-node supports \
             version {ARCHIVE_VERSION}",
            parsed.version,
            path.display()
        ));
    }
    let mut ids = HashSet::new();
    let mut canonical_paths = HashSet::new();
    for entry in &parsed.workspaces {
        if !pirc_config::valid_node_id(&entry.id)
            || entry.canonical_path.is_empty()
            || entry.display_name.is_empty()
            || entry.mode != "directory"
            || Path::new(&entry.canonical_path).is_relative()
        {
            return Err(format!(
                "malformed workspace archive list {}: entry {:?} has invalid id, path, display \
                 name or mode",
                path.display(),
                entry.id
            ));
        }
        if !ids.insert(entry.id.as_str()) {
            return Err(format!(
                "malformed workspace archive list {}: workspace {:?} appears more than once",
                path.display(),
                entry.id
            ));
        }
        if !canonical_paths.insert(entry.canonical_path.as_str()) {
            return Err(format!(
                "malformed workspace archive list {}: path {} appears more than once",
                path.display(),
                entry.canonical_path
            ));
        }
    }
    Ok(ArchiveList::sorted(parsed.workspaces))
}

fn atomic_write_private(state_dir: &Path, name: &str, bytes: &[u8]) -> Result<(), String> {
    let target = state_dir.join(name);
    let temp = state_dir.join(format!(
        ".{name}.tmp-{}",
        crate::util::hex(&crate::util::random_bytes::<8>())
    ));
    let result = (|| -> Result<(), String> {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(nix::libc::O_NOFOLLOW | nix::libc::O_CLOEXEC)
            .open(&temp)
            .map_err(|error| format!("cannot create {}: {error}", temp.display()))?;
        file.write_all(bytes)
            .map_err(|error| format!("cannot write {}: {error}", temp.display()))?;
        file.sync_all()
            .map_err(|error| format!("cannot sync {}: {error}", temp.display()))?;
        drop(file);
        std::fs::rename(&temp, &target)
            .map_err(|error| format!("cannot replace {}: {error}", target.display()))?;
        if let Ok(dir) = File::open(state_dir) {
            let _ = dir.sync_all();
        }
        Ok(())
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(&temp);
    }
    result
}

fn write_archive(paths: &ArchivePaths, list: &ArchiveList) -> Result<(), String> {
    let previous = read_archive_bytes(&paths.archive_file())?.unwrap_or(empty_archive_bytes()?);
    let bytes = archive_bytes(list)?;
    atomic_write_private(&paths.state_dir, PREVIOUS_FILE, &previous)?;
    atomic_write_private(&paths.state_dir, ARCHIVE_FILE, &bytes)
}

#[derive(Clone, Debug)]
struct WorkspaceRow {
    id: String,
    host_id: String,
    display_name: String,
    canonical_path: String,
    defaults_json: String,
    kind: String,
}

fn db_error(error: rusqlite::Error) -> String {
    format!("node database: {error}")
}

fn workspace_row(db: &Connection, id: &str) -> Result<Option<WorkspaceRow>, String> {
    db.query_row(
        "SELECT id,host_id,display_name,canonical_path,defaults_json,kind FROM workspaces \
         WHERE id=?1",
        [id],
        |row| {
            Ok(WorkspaceRow {
                id: row.get(0)?,
                host_id: row.get(1)?,
                display_name: row.get(2)?,
                canonical_path: row.get(3)?,
                defaults_json: row.get(4)?,
                kind: row.get(5)?,
            })
        },
    )
    .optional()
    .map_err(db_error)
}

fn all_workspace_rows(db: &Connection) -> Result<Vec<WorkspaceRow>, String> {
    let mut statement = db
        .prepare(
            // Work without a project is part of the node, not one to archive.
            "SELECT id,host_id,display_name,canonical_path,defaults_json,kind FROM workspaces \
             WHERE id<>?1 ORDER BY id",
        )
        .map_err(db_error)?;
    let rows = statement
        .query_map([pirc_config::STANDALONE_WORKSPACE_ID], |row| {
            Ok(WorkspaceRow {
                id: row.get(0)?,
                host_id: row.get(1)?,
                display_name: row.get(2)?,
                canonical_path: row.get(3)?,
                defaults_json: row.get(4)?,
                kind: row.get(5)?,
            })
        })
        .map_err(db_error)?;
    rows.collect::<rusqlite::Result<Vec<_>>>().map_err(db_error)
}

fn system_path_blocker(paths: &ArchivePaths, row: &WorkspaceRow) -> Option<String> {
    let workspace = Path::new(&row.canonical_path);
    if !workspace.is_absolute() {
        return Some(format!(
            "workspace path {} is not absolute",
            workspace.display()
        ));
    }
    let resolved = pirc_policy::real_resolve(&row.canonical_path);
    paths
        .protected_paths()
        .into_iter()
        .find_map(|(name, protected)| {
            let protected = pirc_policy::real_resolve(&protected.to_string_lossy());
            (pirc_policy::is_inside(&resolved, &protected)
                || pirc_policy::is_inside(&protected, &resolved))
            .then_some(format!(
                "workspace path {} overlaps the node's {name} ({protected})",
                workspace.display()
            ))
        })
}

fn is_recovery_workspace(
    paths: &ArchivePaths,
    db: &Connection,
    row: &WorkspaceRow,
) -> Result<bool, String> {
    let checkpoint: bool = db
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM checkpoint_workspaces WHERE workspace_id=?1)",
            [&row.id],
            |row| row.get(0),
        )
        .map_err(db_error)?;
    let origin = serde_json::from_str::<Value>(&row.defaults_json)
        .ok()
        .is_some_and(|value| value.get("checkpointOrigin").is_some());
    let checkpoint_dir = paths.state_dir.join("checkpoints");
    Ok(checkpoint
        || origin
        || row.id.starts_with("recovery_")
        || Path::new(&row.canonical_path).starts_with(checkpoint_dir))
}

/// What runs in a workspace that cannot be archived now.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Work {
    Conversation,
    Terminal,
    Command,
    /// A process of an agent, which may only be waiting for a message.
    Agent,
    /// A conversation is being created, moved or deleted.
    Changing,
}

struct InProgress {
    work: Work,
    /// For the command, which has no other words for it.
    reason: &'static str,
}

/// The first thing that runs in the workspace, except what is only `known`.
fn in_progress(
    db: &Connection,
    row: &WorkspaceRow,
    known: Option<Work>,
) -> Result<Option<InProgress>, String> {
    let checks: [(Work, &str, &'static str); 11] = [
        (
            Work::Changing,
            "SELECT EXISTS(SELECT 1 FROM workspace_deletions WHERE workspace_id=?1)",
            "a workspace deletion is in progress or recorded",
        ),
        (
            Work::Conversation,
            "SELECT EXISTS(SELECT 1 FROM runs r JOIN sessions s ON s.id=r.session_id \
             WHERE s.workspace_id=?1 AND r.status IN ('queued','running','waiting_input','stopping'))",
            "an active or queued run remains",
        ),
        (
            Work::Conversation,
            "SELECT EXISTS(SELECT 1 FROM sessions WHERE workspace_id=?1 \
             AND runner_state='starting')",
            "a session runner is still starting",
        ),
        (
            Work::Conversation,
            "SELECT EXISTS(SELECT 1 FROM commands c JOIN sessions s ON s.id=c.session_id \
             WHERE s.workspace_id=?1 AND c.status IN ('received','dispatched'))",
            "an accepted or dispatched command remains",
        ),
        (
            Work::Conversation,
            "SELECT EXISTS(SELECT 1 FROM interactions i JOIN sessions s ON s.id=i.session_id \
             WHERE s.workspace_id=?1 AND i.status='pending')",
            "a pending interaction remains",
        ),
        (
            Work::Changing,
            "SELECT EXISTS(SELECT 1 FROM session_deletions d JOIN sessions s ON s.id=d.session_id \
             WHERE s.workspace_id=?1 AND d.status='deleting')",
            "a session deletion is in progress",
        ),
        (
            Work::Changing,
            "SELECT EXISTS(SELECT 1 FROM execution_fences f JOIN sessions s ON s.id=f.session_id \
             WHERE s.workspace_id=?1 AND f.state NOT IN ('deleted','installed','released'))",
            "a conversation environment transition is still in progress",
        ),
        (
            Work::Command,
            "SELECT EXISTS(SELECT 1 FROM host_command_runs WHERE workspace_id=?1 \
             AND state IN ('launching','running'))",
            "an approved host command is still launching or running",
        ),
        (
            Work::Terminal,
            "SELECT EXISTS(SELECT 1 FROM terminal_runs WHERE workspace_id=?1 \
             AND state IN ('launching','running'))",
            "a side-panel terminal is still launching or running",
        ),
        (
            Work::Agent,
            "SELECT EXISTS(SELECT 1 FROM sandbox_launches WHERE workspace_id=?1 \
             AND state IN ('launching','running'))",
            "a sandboxed process is still launching or running",
        ),
        (
            Work::Changing,
            "SELECT EXISTS(SELECT 1 FROM session_creations WHERE workspace_id=?1 \
             AND state='reserved') OR EXISTS(SELECT 1 FROM creation_cancellations \
             WHERE workspace_id=?1 AND complete=0)",
            "a conversation creation or cancellation is still in progress",
        ),
    ];
    for (work, sql, reason) in checks {
        if known == Some(work) {
            continue;
        }
        let found: bool = db
            .query_row(sql, [&row.id], |row| row.get(0))
            .map_err(db_error)?;
        if found {
            return Ok(Some(InProgress { work, reason }));
        }
    }
    Ok(None)
}

/// Why the workspace is never archived, whatever runs in it.
fn managed_blocker(
    paths: &ArchivePaths,
    db: &Connection,
    row: &WorkspaceRow,
) -> Result<Option<String>, String> {
    if row.kind != "directory" {
        return Ok(Some(format!(
            "workspace {} uses mode {}; only normal directory workspaces can be archived",
            row.id, row.kind
        )));
    }
    if let Some(reason) = system_path_blocker(paths, row) {
        return Ok(Some(format!(
            "workspace {} is a system or managed workspace: {reason}",
            row.id
        )));
    }
    if is_recovery_workspace(paths, db, row)? {
        return Ok(Some(format!(
            "workspace {} is a checkpoint recovery workspace; recovery workspaces cannot be archived",
            row.id
        )));
    }
    Ok(None)
}

fn archivable_blocker(
    paths: &ArchivePaths,
    db: &Connection,
    row: &WorkspaceRow,
) -> Result<(), String> {
    if let Some(reason) = managed_blocker(paths, db, row)? {
        return Err(reason);
    }
    if let Some(InProgress { reason, .. }) = in_progress(db, row, None)? {
        return Err(format!(
            "workspace {} has work in progress: {reason}; stop and finish work before archiving",
            row.id
        ));
    }
    Ok(())
}

fn validate_entries(
    paths: &ArchivePaths,
    db: &Connection,
    list: &ArchiveList,
) -> Result<(), String> {
    for entry in &list.entries {
        let Some(row) = workspace_row(db, &entry.id)? else {
            return Err(format!(
                "workspace archive list {} references workspace {} which is missing from the \
                 node database; restore {} from backup while the node is stopped",
                paths.archive_file().display(),
                entry.id,
                paths.previous_file().display()
            ));
        };
        if row.canonical_path != entry.canonical_path
            || row.display_name != entry.display_name
            || row.kind != entry.mode
            || row.kind != "directory"
        {
            return Err(format!(
                "workspace archive list {} does not match node state for workspace {}; restore \
                 {} from backup while the node is stopped",
                paths.archive_file().display(),
                entry.id,
                paths.previous_file().display()
            ));
        }
        // What a crash left open there is closed by the start that follows.
        if let Some(reason) = managed_blocker(paths, db, &row)? {
            return Err(format!(
                "workspace archive list {} entry {} is no longer valid: {reason}; restore {} \
                 from backup while the node is stopped",
                paths.archive_file().display(),
                entry.id,
                paths.previous_file().display()
            ));
        }
    }
    Ok(())
}

/// Validate an archive list loaded from the private file against the node
/// database.
pub fn validate_archive(
    paths: &ArchivePaths,
    db: &Connection,
    list: ArchiveList,
) -> Result<ArchiveList, String> {
    validate_entries(paths, db, &list)?;
    Ok(list)
}

/// Read the private archive list and validate it against the node database.
pub fn load_validated(paths: &ArchivePaths, db: &Connection) -> Result<ArchiveList, String> {
    let list = load_archive(paths)?;
    validate_archive(paths, db, list)
}

fn open_read_db(paths: &ArchivePaths) -> Result<Connection, String> {
    let metadata = std::fs::metadata(&paths.database_path).map_err(|error| {
        format!(
            "cannot read node database {}: {error}; run with the node's environment \
             (PIRC_STATE_DIR, PIRC_DATABASE_PATH)",
            paths.database_path.display()
        )
    })?;
    if !metadata.is_file() {
        return Err(format!(
            "node database {} is not a file",
            paths.database_path.display()
        ));
    }
    let db = Connection::open_with_flags(
        &paths.database_path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .map_err(|error| {
        format!(
            "cannot open node database {}: {error}",
            paths.database_path.display()
        )
    })?;
    db.busy_timeout(Duration::from_secs(5)).map_err(db_error)?;
    db.pragma_update(None, "query_only", true)
        .map_err(db_error)?;
    let version: i64 = db
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .map_err(db_error)?;
    if version != crate::store::SCHEMA_VERSION {
        return Err(format!(
            "node database {} has schema version {version}, expected {}; use the matching \
             pirc-node archive command",
            paths.database_path.display(),
            crate::store::SCHEMA_VERSION
        ));
    }
    Ok(db)
}

/// Refuse `PIRC_WORKSPACES` entries that collide with an archived workspace
/// by canonical path or explicit ID before `sync_workspaces` can modify rows.
pub fn check_config_conflicts(
    archive: &ArchiveList,
    configured: &[ConfigWorkspace],
) -> Result<(), String> {
    if archive.is_empty() {
        return Ok(());
    }
    let conflict = |entry: &ArchivedWorkspace, source: &str| {
        format!(
            "PIRC_WORKSPACES entry {source} conflicts with archived workspace {} ({}); restore \
             it with `pirc-node archive --restore {} --apply` or remove that entry from \
             PIRC_WORKSPACES before starting the node",
            entry.id, entry.canonical_path, entry.id
        )
    };
    for workspace in configured {
        let path = workspace.path.to_string_lossy();
        if let Some(entry) = archive.get_by_path(path.as_ref()) {
            return Err(conflict(
                entry,
                &format!("for {}", workspace.path.display()),
            ));
        }
        // An implicit entry's id is only a `workspace-<n>` placeholder: F-032's
        // sync resolves it by canonical path and generates an unused ID. Only
        // an explicitly configured archived ID is a startup conflict.
        if workspace.id_explicit
            && let Some(entry) = archive.get_by_id(&workspace.id)
        {
            return Err(conflict(
                entry,
                &format!("with id {:?} at {}", workspace.id, workspace.path.display()),
            ));
        }
    }
    Ok(())
}

/// True when an existing session belongs to an archived workspace.
pub fn session_archived(
    db: &Connection,
    archive: &ArchiveList,
    session_id: &str,
) -> ApiResult<Option<ArchivedWorkspace>> {
    if archive.is_empty() {
        return Ok(None);
    }
    if let Some(entry) = archive.get_by_id(session_id) {
        return Ok(Some(entry.clone()));
    }
    let workspace_id: Option<String> = db
        .query_row(
            "SELECT workspace_id FROM sessions WHERE id=?1",
            [session_id],
            |row| row.get(0),
        )
        .optional()
        .map_err(ApiError::database)?;
    Ok(workspace_id.and_then(|id| archive.get_by_id(&id).cloned()))
}

/// True when a conversation creation belongs to an archived workspace.
fn creation_archived(
    db: &Connection,
    archive: &ArchiveList,
    user: &str,
    operation: &str,
) -> ApiResult<Option<ArchivedWorkspace>> {
    if archive.is_empty() {
        return Ok(None);
    }
    let workspace_id: Option<String> = db
        .query_row(
            "SELECT workspace_id FROM session_creations WHERE owner_user=?1 AND operation_id=?2 \
             UNION ALL SELECT workspace_id FROM creation_cancellations WHERE owner_user=?1 \
             AND operation_id=?2 UNION ALL SELECT workspace_id FROM creation_pre_stops \
             WHERE owner_user=?1 AND operation_id=?2 LIMIT 1",
            params![user, operation],
            |row| row.get(0),
        )
        .optional()
        .map_err(ApiError::database)?;
    Ok(workspace_id.and_then(|id| archive.get_by_id(&id).cloned()))
}

/// The archived workspace a request body names, looked for only where a route
/// reads a workspace ID: at the top (creations, their cancellation and Stop,
/// switch preflight and install) and in the `intent` of a new fence. Anything
/// else in a body is content.
fn request_body_archived<'a>(
    body: &Value,
    archive: &'a ArchiveList,
) -> Option<&'a ArchivedWorkspace> {
    let intent = &body["intent"];
    [
        &body["workspaceId"],
        &body["expectedWorkspaceId"],
        &body["targetWorkspaceId"],
        &intent["expectedWorkspaceId"],
        &intent["preflight"]["targetWorkspaceId"],
    ]
    .into_iter()
    .filter_map(Value::as_str)
    .find_map(|id| archive.get_by_id(id))
}

/// Router guard: refuse every direct node request naming an archived
/// workspace or session, including session creation bodies.
pub fn guard_request(
    node: &crate::services::Node,
    pattern: &str,
    request: &crate::router::Request,
) -> ApiResult<()> {
    if node.archive().is_empty() {
        return Ok(());
    }
    let db = node.db.lock();
    let archive = node.archive();
    if let Some(id) = request.param("id") {
        if pattern.starts_with("/api/workspaces/:id")
            // Asked again, it answers that it is done.
            && pattern != "/api/workspaces/:id/archive"
            && let Some(entry) = archive.get_by_id(id)
        {
            return Err(archived_error(entry));
        }
        // What the user deleted is stopped and removed there too.
        let deleted = pattern == "/api/sessions/:id/halt"
            || (pattern == "/api/sessions/:id" && request.method == HttpMethod::Delete);
        if pattern.starts_with("/api/sessions/:id") && !deleted {
            if let Some(entry) = archive.get_by_id(id) {
                return Err(archived_error(entry));
            }
            let workspace_id: Option<String> = db
                .query_row(
                    "SELECT workspace_id FROM sessions WHERE id=?1",
                    [id],
                    |row| row.get(0),
                )
                .optional()
                .map_err(ApiError::database)?;
            if let Some(entry) = workspace_id
                .as_deref()
                .and_then(|workspace| archive.get_by_id(workspace))
            {
                return Err(archived_error(entry));
            }
        }
        if pattern.starts_with("/api/session-creations/:id")
            && let Some(entry) = creation_archived(&db, &archive, &request.user, id)?
        {
            return Err(archived_error(&entry));
        }
    }
    if let Some(entry) = request_body_archived(request.json(), &archive) {
        return Err(archived_error(entry));
    }
    Ok(())
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum Action {
    Archive(Vec<String>),
    Restore(Vec<String>),
}

#[derive(Clone, Debug, Default)]
struct Parsed {
    action: Option<Action>,
    apply: bool,
    help: bool,
}

fn parse_args(args: &[String]) -> Result<Parsed, String> {
    let mut parsed = Parsed::default();
    let mut archive_ids = Vec::new();
    let mut restore_ids = Vec::new();
    let mut positional = Vec::new();
    let mut index = 0;
    while index < args.len() {
        match args[index].as_str() {
            "--help" | "-h" => parsed.help = true,
            "--apply" => parsed.apply = true,
            option @ ("--archive" | "--restore") => {
                let restore = option == "--restore";
                let target = if restore {
                    &mut restore_ids
                } else {
                    &mut archive_ids
                };
                let mut consumed = 0;
                while index + 1 < args.len() && !args[index + 1].starts_with('-') {
                    index += 1;
                    target.push(args[index].clone());
                    consumed += 1;
                }
                if consumed == 0 {
                    return Err(format!("{option} needs a workspace ID"));
                }
            }
            option if option.starts_with("--archive=") || option.starts_with("--restore=") => {
                let (restore, id) = option
                    .split_once('=')
                    .map(|(flag, id)| (flag == "--restore", id))
                    .expect("checked prefix");
                if id.is_empty() {
                    return Err(format!(
                        "{} needs a workspace ID",
                        if restore { "--restore" } else { "--archive" }
                    ));
                }
                if restore {
                    restore_ids.push(id.to_owned());
                } else {
                    archive_ids.push(id.to_owned());
                }
            }
            option if option.starts_with('-') => {
                return Err(format!(
                    "unknown option {option:?}; try `pirc-node archive --help`"
                ));
            }
            value => positional.push(value.to_owned()),
        }
        index += 1;
    }
    if parsed.help {
        return Ok(parsed);
    }
    if !positional.is_empty() {
        if !archive_ids.is_empty() || !restore_ids.is_empty() {
            return Err(
                "use either --archive/--restore or the archive/restore subcommand, not both"
                    .to_owned(),
            );
        }
        match positional[0].as_str() {
            "list" if positional.len() == 1 => {}
            "list" => return Err("list takes no workspace IDs".to_owned()),
            "archive" if positional.len() > 1 => {
                archive_ids.extend(positional[1..].iter().cloned())
            }
            "restore" if positional.len() > 1 => {
                restore_ids.extend(positional[1..].iter().cloned())
            }
            "archive" => return Err("archive needs at least one workspace ID".to_owned()),
            "restore" => return Err("restore needs at least one workspace ID".to_owned()),
            other => {
                return Err(format!(
                    "unknown archive command {other:?}; try `pirc-node archive --help`"
                ));
            }
        }
    }
    if !archive_ids.is_empty() && !restore_ids.is_empty() {
        return Err("archive and restore cannot be mixed in one command".to_owned());
    }
    if !archive_ids.is_empty() {
        parsed.action = Some(Action::Archive(archive_ids));
    } else if !restore_ids.is_empty() {
        parsed.action = Some(Action::Restore(restore_ids));
    }
    if parsed.apply && parsed.action.is_none() {
        return Err(
            "--apply needs --archive <workspace-id> or --restore <workspace-id>".to_owned(),
        );
    }
    Ok(parsed)
}

fn resolve_workspace(db: &Connection, arg: &str) -> Result<WorkspaceRow, String> {
    if let Some(row) = workspace_row(db, arg)? {
        return Ok(row);
    }
    if let Some((host, local)) = arg.split_once(':')
        && let Some(row) = workspace_row(db, local)?
        && row.host_id == host
    {
        return Ok(row);
    }
    Err(format!(
        "workspace {arg:?} was not found in the node database; list workspaces with \
         `pirc-node archive`"
    ))
}

fn resolve_archived(
    db: &Connection,
    archive: &ArchiveList,
    arg: &str,
) -> Result<ArchivedWorkspace, String> {
    if let Some(entry) = archive.get_by_id(arg) {
        return Ok(entry.clone());
    }
    if let Some((host, local)) = arg.split_once(':')
        && let Some(row) = workspace_row(db, local)?
        && row.host_id == host
        && let Some(entry) = archive.get_by_id(&row.id)
    {
        return Ok(entry.clone());
    }
    Err(format!(
        "workspace {arg:?} is not in the archive list; list archived workspaces with \
         `pirc-node archive`"
    ))
}

fn role_count_error(paths: &ArchivePaths, entry: &ArchivedWorkspace) -> Result<(), String> {
    let dirs =
        pirc_agent::roles::role_dirs(&paths.config_dir.to_string_lossy(), &entry.canonical_path);
    let roles = pirc_agent::roles::read_roles(&dirs)
        .map_err(|error| format!("cannot check roles of workspace {}: {error}", entry.id))?;
    if roles.len() > crate::link::MAX_ROLES {
        return Err(format!(
            "cannot restore workspace {}: {}; fix the role files and retry",
            entry.id,
            crate::link::role_limit_error(&dirs, roles.len())
        ));
    }
    Ok(())
}

fn plan_apply(
    paths: &ArchivePaths,
    db: &Connection,
    current: &ArchiveList,
    action: &Action,
) -> Result<(ArchiveList, Vec<String>), String> {
    let (new_list, lines) = match action {
        Action::Archive(ids) => {
            let mut added = Vec::new();
            let mut seen = HashSet::new();
            for arg in ids {
                let row = resolve_workspace(db, arg)?;
                if !seen.insert(row.id.clone()) {
                    return Err(format!("workspace {} is listed more than once", row.id));
                }
                if let Some(entry) = current.get_by_id(&row.id) {
                    return Err(format!(
                        "workspace {} at {} is already archived",
                        entry.id, entry.canonical_path
                    ));
                }
                archivable_blocker(paths, db, &row)?;
                added.push(ArchivedWorkspace {
                    id: row.id,
                    canonical_path: row.canonical_path,
                    display_name: row.display_name,
                    mode: row.kind,
                });
            }
            let mut entries = current.entries.clone();
            entries.extend(added.iter().cloned());
            let lines = added
                .iter()
                .map(|entry| {
                    format!(
                        "archive {} ({}, {})",
                        entry.id, entry.canonical_path, entry.display_name
                    )
                })
                .collect();
            (ArchiveList::sorted(entries), lines)
        }
        Action::Restore(ids) => {
            let mut restored = Vec::new();
            let mut seen = HashSet::new();
            for arg in ids {
                let entry = resolve_archived(db, current, arg)?;
                if !seen.insert(entry.id.clone()) {
                    return Err(format!("workspace {} is listed more than once", entry.id));
                }
                restored.push(entry);
            }
            let rows = all_workspace_rows(db)?;
            let active = rows
                .iter()
                .filter(|row| !current.contains_id(&row.id))
                .count();
            if active + restored.len() > crate::link::MAX_WORKSPACES {
                return Err(format!(
                    "cannot restore {} workspace(s): the node would have {} workspaces, above \
                     the limit of {}; archive another workspace first with \
                     `pirc-node archive --archive <workspace-id> --apply` or restore fewer",
                    restored.len(),
                    active + restored.len(),
                    crate::link::MAX_WORKSPACES
                ));
            }
            for entry in &restored {
                role_count_error(paths, entry)?;
            }
            let keep: HashSet<&str> = restored.iter().map(|entry| entry.id.as_str()).collect();
            let entries: Vec<_> = current
                .entries
                .iter()
                .filter(|entry| !keep.contains(entry.id.as_str()))
                .cloned()
                .collect();
            let lines = restored
                .iter()
                .map(|entry| {
                    format!(
                        "restore {} ({}, {})",
                        entry.id, entry.canonical_path, entry.display_name
                    )
                })
                .collect();
            (ArchiveList::sorted(entries), lines)
        }
    };
    Ok((new_list, lines))
}

fn preview_list(
    paths: &ArchivePaths,
    db: &Connection,
    current: &ArchiveList,
) -> Result<String, String> {
    let mut out = String::new();
    out.push_str(&format!(
        "Archived workspaces ({}) in {}:\n",
        current.len(),
        paths.archive_file().display()
    ));
    if current.is_empty() {
        out.push_str("  (none)\n");
    } else {
        for entry in current.entries() {
            out.push_str(&format!(
                "  {}  {}  ({})\n",
                entry.id, entry.canonical_path, entry.display_name
            ));
        }
    }
    let rows = all_workspace_rows(db)?;
    let active: Vec<&WorkspaceRow> = rows
        .iter()
        .filter(|row| !current.contains_id(&row.id))
        .collect();
    out.push_str(&format!(
        "Active workspaces ({}/{}):\n",
        active.len(),
        crate::link::MAX_WORKSPACES
    ));
    if active.is_empty() {
        out.push_str("  (none)\n");
    } else {
        for row in active {
            let status = match archivable_blocker(paths, db, row) {
                Ok(()) => "archivable".to_owned(),
                Err(reason) => format!("not archivable: {reason}"),
            };
            out.push_str(&format!(
                "  {}  {}  ({}, {})  [{}]\n",
                row.id, row.canonical_path, row.display_name, row.kind, status
            ));
        }
    }
    Ok(out.trim_end().to_owned())
}

/// Run one archive command with the given environment; returns the text to
/// print on success. Preview/list never writes. `--apply` writes the private
/// archive list atomically and preserves the previous version.
pub fn execute(env: &Env, args: &[String]) -> Result<String, String> {
    let parsed = parse_args(args)?;
    if parsed.help {
        return Ok(USAGE.trim_end().to_owned());
    }
    let paths = ArchivePaths::from_env(env);
    let _lock = StateLock::acquire(&paths)?;
    let db = open_read_db(&paths)?;
    let current = load_validated(&paths, &db)?;
    let Some(action) = parsed.action else {
        return preview_list(&paths, &db, &current);
    };
    let (new_list, lines) = plan_apply(&paths, &db, &current, &action)?;
    let mut out = String::new();
    if parsed.apply {
        write_archive(&paths, &new_list)?;
        for line in &lines {
            out.push_str(&format!("Applied {line}\n"));
        }
        out.push_str(&format!(
            "Archive list: {} (previous version: {})\n",
            paths.archive_file().display(),
            paths.previous_file().display()
        ));
    } else {
        for line in &lines {
            out.push_str(&format!("Would {line}\n"));
        }
        out.push_str(&format!(
            "Preview only; pass --apply to update {} (previous version will be saved at {})",
            paths.archive_file().display(),
            paths.previous_file().display()
        ));
    }
    Ok(out.trim_end().to_owned())
}

/// `pirc-node archive ...`: map errors to a non-zero exit and stderr.
pub fn run_cli(args: Vec<String>) -> ExitCode {
    let env = Env::from_process();
    match execute(&env, &args) {
        Ok(text) => {
            if !text.is_empty() {
                println!("{text}");
            }
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("pirc-node archive: {error}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::{Db, RunnerState, Store};
    use pirc_protocol::{NodeHttpRequest, NodeRole, mode::ModeId, mode::default_work};
    use std::os::unix::fs::PermissionsExt;

    fn args(items: &[&str]) -> Vec<String> {
        items.iter().map(|item| (*item).to_owned()).collect()
    }

    pub(super) fn env_for(root: &Path, workspaces: &str) -> Env {
        let state = root.join("state");
        let db = root.join("db");
        let home = root.join("home");
        let config = root.join("config");
        for dir in [&state, &db, &home, &config] {
            std::fs::create_dir_all(dir).unwrap();
        }
        let state = state.display().to_string();
        let database = db.join("node.sqlite").display().to_string();
        let config = config.display().to_string();
        let home = home.display().to_string();
        Env::new(
            [
                ("PIRC_NODE_ID", "node-a"),
                ("PIRC_NODE_TOKEN", "0123456789abcdef0123456789abcdef"),
                ("PIRC_DAEMON_URL", "ws://127.0.0.1:8787"),
                ("PIRC_ALLOWED_USERS", "alice"),
                ("PIRC_STATE_DIR", state.as_str()),
                ("PIRC_DATABASE_PATH", database.as_str()),
                ("PIRC_CONFIG_DIR", config.as_str()),
                ("PIRC_BROWSER", "false"),
                ("HOME", home.as_str()),
                ("PIRC_WORKSPACES", workspaces),
            ],
            root,
        )
    }

    pub(super) fn add_workspace(db: &Db, id: &str, path: &Path, mode: &str) -> (String, String) {
        let workspace = db
            .lock()
            .add_workspace(
                id,
                "node-a",
                id,
                &path.display().to_string(),
                ModeId::new(mode).unwrap(),
            )
            .unwrap();
        (workspace.id, workspace.canonical_path)
    }

    pub(super) fn add_session(db: &Db, workspace_id: &str, path: &Path) -> String {
        std::fs::create_dir_all(path).unwrap();
        std::fs::write(path.join("session.jsonl"), b"retained history\n").unwrap();
        db.lock()
            .create_session(workspace_id, &path.display().to_string(), "alice")
            .unwrap()
            .id
    }

    pub(super) fn request(
        method: HttpMethod,
        url: &str,
        payload: Option<Value>,
    ) -> NodeHttpRequest {
        NodeHttpRequest {
            method,
            url: url.to_owned(),
            user: "alice".into(),
            payload,
            body_base64: None,
            content_type: None,
        }
    }

    #[test]
    fn cli_arguments_preview_and_apply_are_explicit() {
        assert!(parse_args(&args(&[])).unwrap().action.is_none());
        assert!(parse_args(&args(&["list"])).unwrap().action.is_none());
        let archive = parse_args(&args(&["--archive", "a"])).unwrap();
        assert_eq!(archive.action, Some(Action::Archive(vec!["a".into()])));
        assert!(!archive.apply);
        let apply = parse_args(&args(&["restore", "a", "--apply"])).unwrap();
        assert_eq!(apply.action, Some(Action::Restore(vec!["a".into()])));
        assert!(apply.apply);
        let many = parse_args(&args(&["--archive", "a", "b", "--apply"])).unwrap();
        assert_eq!(
            many.action,
            Some(Action::Archive(vec!["a".into(), "b".into()]))
        );
        assert_eq!(
            parse_args(&args(&["--restore=a", "--apply"]))
                .unwrap()
                .action,
            Some(Action::Restore(vec!["a".into()]))
        );
        for bad in [
            vec!["--apply"],
            vec!["--archive"],
            vec!["--archive", "--apply"],
            vec!["--archive=a", "--restore=b"],
            vec!["--archive", "a", "--restore", "b"],
            vec!["archive"],
            vec!["list", "--apply"],
            vec!["--wat"],
        ] {
            assert!(parse_args(&args(&bad)).is_err(), "{bad:?}");
        }
        assert!(parse_args(&args(&["--help"])).unwrap().help);
    }

    #[tokio::test]
    async fn archive_and_restore_round_trip_preserves_state_and_blocks_operations() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let env = env_for(&root, "[]");
        let config = NodeConfig::load(&env, NodeRole::Node).unwrap();
        let project = root.join("home/project");
        std::fs::create_dir_all(&project).unwrap();
        let db = Db::open(&config.database_path).unwrap();
        let (workspace_id, canonical) = add_workspace(&db, "repo1", &project, "directory");
        let session_path = config.sessions_dir.join("sess1");
        let session_id = add_session(&db, &workspace_id, &session_path);
        let history_before = std::fs::read(session_path.join("session.jsonl")).unwrap();
        drop(db);

        let preview = execute(&env, &args(&["--archive", "repo1"])).unwrap();
        assert!(preview.contains("Would archive repo1"));
        assert!(!config.state_dir.join(ARCHIVE_FILE).exists());

        let applied = execute(&env, &args(&["--archive", "repo1", "--apply"])).unwrap();
        assert!(applied.contains("Applied archive repo1"));
        let archive_path = config.state_dir.join(ARCHIVE_FILE);
        let previous_path = config.state_dir.join(PREVIOUS_FILE);
        assert_eq!(
            std::fs::metadata(&archive_path)
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o600
        );
        assert_eq!(
            std::fs::metadata(&previous_path)
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o600
        );
        let list = std::fs::read_to_string(&archive_path).unwrap();
        assert!(list.contains("\"id\": \"repo1\""));
        assert!(list.contains(&canonical));
        assert!(
            std::fs::read_to_string(&previous_path)
                .unwrap()
                .contains("\"workspaces\": []")
        );
        let errors = execute(&env, &args(&["--archive", "repo1", "--apply"])).unwrap_err();
        assert!(errors.contains("already archived"), "{errors}");

        // The database rows and session history are untouched by archiving.
        let db = Db::open(&config.database_path).unwrap();
        assert!(db.lock().find_workspace(&workspace_id).unwrap().is_some());
        assert_eq!(
            db.lock().get_session(&session_id).unwrap().workspace_id,
            workspace_id
        );
        drop(db);
        assert_eq!(
            std::fs::read(session_path.join("session.jsonl")).unwrap(),
            history_before
        );

        let node = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .unwrap();
        node.replace_modes(vec![default_work()]).await;
        assert!(node.archive().contains_id(&workspace_id));
        let registered = crate::link::registration(&node).await;
        assert!(
            registered
                .workspaces
                .iter()
                .all(|workspace| crate::standalone::is(&workspace.id)),
            "archived workspace must not register"
        );
        for (method, url, payload) in [
            (
                HttpMethod::Get,
                format!("/api/workspaces/{workspace_id}/project-config"),
                None,
            ),
            (
                HttpMethod::Get,
                format!("/api/sessions/{session_id}/control"),
                None,
            ),
            (
                HttpMethod::Post,
                "/api/session-creations/internal".to_owned(),
                Some(serde_json::json!({ "workspaceId": workspace_id })),
            ),
            (
                HttpMethod::Post,
                "/api/workspaces".to_owned(),
                Some(serde_json::json!({
                    "path": project.display().to_string(),
                    "displayName": "Again",
                })),
            ),
        ] {
            let response = node
                .router
                .handle(&node, request(method, &url, payload))
                .await;
            assert_eq!(response.status, 409, "{url}: {:?}", response.body);
            assert_eq!(
                response.body.as_ref().unwrap()["error"]["code"],
                "workspace_archived",
                "{url}: {:?}",
                response.body
            );
        }
        node.close().await;

        let preview = execute(&env, &args(&["--restore", "repo1"])).unwrap();
        assert!(preview.contains("Would restore repo1"));
        assert!(
            std::fs::read_to_string(&archive_path)
                .unwrap()
                .contains("repo1")
        );
        let restored = execute(&env, &args(&["--restore", "repo1", "--apply"])).unwrap();
        assert!(restored.contains("Applied restore repo1"));
        let list = std::fs::read_to_string(&archive_path).unwrap();
        assert!(list.contains("\"workspaces\": []"));
        assert!(
            std::fs::read_to_string(&previous_path)
                .unwrap()
                .contains("repo1")
        );

        let node = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .unwrap();
        node.replace_modes(vec![default_work()]).await;
        let registered = crate::link::registration(&node).await;
        assert_eq!(
            registered
                .workspaces
                .iter()
                .map(|workspace| workspace.id.as_str())
                .filter(|id| !crate::standalone::is(id))
                .collect::<Vec<_>>(),
            [workspace_id.as_str()]
        );
        let response = node
            .router
            .handle(
                &node,
                request(
                    HttpMethod::Get,
                    &format!("/api/sessions/{session_id}/control"),
                    None,
                ),
            )
            .await;
        assert_eq!(response.status, 200, "{:?}", response.body);
        let response = node
            .router
            .handle(
                &node,
                request(
                    HttpMethod::Post,
                    "/api/workspaces",
                    Some(serde_json::json!({
                        "path": project.display().to_string(),
                        "displayName": "Again",
                        "restoreExisting": true,
                    })),
                ),
            )
            .await;
        assert_eq!(response.status, 201, "{:?}", response.body);
        assert_eq!(response.body.unwrap()["workspace"]["id"], workspace_id);
        node.close().await;
        assert_eq!(
            std::fs::read(session_path.join("session.jsonl")).unwrap(),
            history_before
        );
    }

    #[tokio::test]
    async fn node_startup_fails_closed_on_malformed_or_mismatched_archive() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let env = env_for(&root, "[]");
        let config = NodeConfig::load(&env, NodeRole::Node).unwrap();
        let project = root.join("home/project");
        std::fs::create_dir_all(&project).unwrap();
        let db = Db::open(&config.database_path).unwrap();
        let (_, canonical) = add_workspace(&db, "repo1", &project, "directory");
        drop(db);
        let archive_path = config.state_dir.join(ARCHIVE_FILE);
        let write = |text: &str| {
            std::fs::write(&archive_path, text).unwrap();
            std::fs::set_permissions(&archive_path, std::fs::Permissions::from_mode(0o600))
                .unwrap();
        };

        write("{ not json");
        let error = execute(&env, &args(&[])).unwrap_err();
        assert!(error.contains("invalid workspace archive list"), "{error}");
        let error = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .err()
        .expect("malformed archive must fail startup");
        assert!(error.contains("invalid workspace archive list"), "{error}");

        let valid_entry = serde_json::json!({
            "id": "repo1",
            "canonicalPath": canonical,
            "displayName": "repo1",
            "mode": "directory"
        });
        write(
            &serde_json::json!({
                "version": 2,
                "workspaces": [valid_entry.clone()]
            })
            .to_string(),
        );
        let error = execute(&env, &args(&[])).unwrap_err();
        assert!(
            error.contains("unsupported workspace archive list version 2"),
            "{error}"
        );
        write(
            &serde_json::json!({
                "version": 1,
                "workspaces": [valid_entry.clone(), valid_entry.clone()]
            })
            .to_string(),
        );
        let error = execute(&env, &args(&[])).unwrap_err();
        assert!(error.contains("appears more than once"), "{error}");
        write(
            &serde_json::json!({
                "version": 1,
                "workspaces": [valid_entry.clone()]
            })
            .to_string(),
        );
        std::fs::set_permissions(&archive_path, std::fs::Permissions::from_mode(0o644)).unwrap();
        let error = execute(&env, &args(&[])).unwrap_err();
        assert!(error.contains("not a private regular file"), "{error}");
        write(
            &serde_json::json!({
                "version": 1,
                "workspaces": [valid_entry]
            })
            .to_string(),
        );
        assert!(execute(&env, &args(&[])).is_ok());

        write(
            &serde_json::json!({
                "version": 1,
                "workspaces": [{
                    "id": "repo1",
                    "canonicalPath": canonical,
                    "displayName": "wrong",
                    "mode": "directory"
                }]
            })
            .to_string(),
        );
        let error = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .err()
        .expect("mismatched archive must fail startup");
        assert!(error.contains("does not match node state"), "{error}");
        write(
            &serde_json::json!({
                "version": 1,
                "workspaces": [{
                    "id": "missing",
                    "canonicalPath": canonical,
                    "displayName": "repo1",
                    "mode": "directory"
                }]
            })
            .to_string(),
        );
        let error = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .err()
        .expect("missing workspace must fail startup");
        assert!(error.contains("missing from the node database"), "{error}");
    }

    #[tokio::test]
    async fn node_running_lock_and_pirc_workspaces_conflicts() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let project = root.join("home/project");
        let other = root.join("home/other");
        std::fs::create_dir_all(&project).unwrap();
        std::fs::create_dir_all(&other).unwrap();
        let workspaces = serde_json::json!([{ "id": "workspace-1", "path": project }]).to_string();
        let env = env_for(&root, &workspaces);
        let node = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .unwrap();
        node.replace_modes(vec![default_work()]).await;
        let error = execute(&env, &args(&["--archive", "workspace-1", "--apply"])).unwrap_err();
        assert!(error.contains("node is running"), "{error}");
        node.close().await;

        // An archive command holding the state lock also refuses node startup.
        let held = StateLock::acquire(&ArchivePaths::from_env(&env)).unwrap();
        let error = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .err()
        .expect("locked state must fail node startup");
        assert!(
            error.contains("node is running or another archive command holds"),
            "{error}"
        );
        drop(held);

        execute(&env, &args(&["--archive", "workspace-1", "--apply"])).unwrap();

        // A configured entry with the archived path is refused before sync.
        let error = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .err()
        .expect("archived path conflict must fail startup");
        assert!(
            error.contains("conflicts with archived workspace workspace-1"),
            "{error}"
        );

        // A symlinked configured path resolves to the archived canonical path.
        let link = root.join("home/project-link");
        std::os::unix::fs::symlink(&project, &link).unwrap();
        let via_link = serde_json::json!([{ "id": "workspace-link", "path": link }]).to_string();
        let env_link = env_for(&root, &via_link);
        let error = crate::services::Services::start(
            NodeConfig::load(&env_link, NodeRole::Node).unwrap(),
            env_link,
        )
        .await
        .err()
        .expect("archived canonical path conflict must fail startup");
        assert!(
            error.contains("conflicts with archived workspace workspace-1"),
            "{error}"
        );

        // An explicit archived ID with another path is refused too.
        let explicit = serde_json::json!([{ "id": "workspace-1", "path": other }]).to_string();
        let env_id = env_for(&root, &explicit);
        let error = crate::services::Services::start(
            NodeConfig::load(&env_id, NodeRole::Node).unwrap(),
            env_id,
        )
        .await
        .err()
        .expect("archived explicit id conflict must fail startup");
        assert!(
            error.contains("conflicts with archived workspace workspace-1"),
            "{error}"
        );

        // An unnamed new path must not overwrite the archived row or reuse its
        // ID; the conflict check only refuses the archived path or explicit ID.
        let unnamed = serde_json::json!([{ "path": other }]).to_string();
        let env_new = env_for(&root, &unnamed);
        let node = crate::services::Services::start(
            NodeConfig::load(&env_new, NodeRole::Node).unwrap(),
            env_new,
        )
        .await
        .unwrap();
        let other = other.canonicalize().unwrap();
        assert_eq!(node.config.workspaces.len(), 1);
        let resolved = &node.config.workspaces[0];
        assert_eq!(resolved.path, other);
        assert!(!resolved.id_explicit);
        assert_ne!(resolved.id, "workspace-1");
        let active_id = resolved.id.clone();
        {
            let db = node.db.lock();
            let archived = db.find_workspace("workspace-1").unwrap().unwrap();
            assert_eq!(archived.canonical_path, project.display().to_string());
            let stored = db
                .find_workspace_by_path(&other.to_string_lossy())
                .unwrap()
                .unwrap();
            assert_eq!(stored.id, active_id);
            assert_eq!(all_workspace_rows(&db).unwrap().len(), 2);
        }
        let registered = crate::link::registration(&node).await;
        assert_eq!(
            registered
                .workspaces
                .iter()
                .map(|workspace| workspace.id.as_str())
                .filter(|id| !crate::standalone::is(id))
                .collect::<Vec<_>>(),
            [active_id.as_str()]
        );
        assert!(node.archive().contains_id("workspace-1"));
        node.close().await;
    }

    #[tokio::test]
    async fn configured_reorder_keeps_identity_with_archived_workspace() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let alpha = root.join("home/alpha");
        let beta = root.join("home/beta");
        let archived_path = root.join("home/archived");
        for path in [&alpha, &beta, &archived_path] {
            std::fs::create_dir_all(path).unwrap();
        }
        let initial = serde_json::json!([
            { "path": alpha },
            { "path": beta },
            { "path": archived_path }
        ])
        .to_string();
        let env = env_for(&root, &initial);
        let node = crate::services::Services::start(
            NodeConfig::load(&env, NodeRole::Node).unwrap(),
            env.clone(),
        )
        .await
        .unwrap();
        assert_eq!(
            node.config
                .workspaces
                .iter()
                .map(|workspace| workspace.id.as_str())
                .collect::<Vec<_>>(),
            ["workspace-1", "workspace-2", "workspace-3"]
        );
        node.close().await;

        execute(&env, &args(&["--archive", "workspace-3", "--apply"])).unwrap();

        // The archived entry is omitted and the active entries are reordered.
        // F-032 keeps each active workspace's stored identity by canonical path
        // while the archived row stays untouched and unregistered.
        let reordered = serde_json::json!([
            { "path": beta },
            { "path": alpha }
        ])
        .to_string();
        let env_reordered = env_for(&root, &reordered);
        let node = crate::services::Services::start(
            NodeConfig::load(&env_reordered, NodeRole::Node).unwrap(),
            env_reordered,
        )
        .await
        .unwrap();
        let runtime: std::collections::HashMap<_, _> = node
            .config
            .workspaces
            .iter()
            .map(|workspace| (workspace.path.clone(), workspace.id.clone()))
            .collect();
        assert_eq!(runtime[&alpha.canonicalize().unwrap()], "workspace-1");
        assert_eq!(runtime[&beta.canonicalize().unwrap()], "workspace-2");
        assert!(
            node.config
                .workspaces
                .iter()
                .all(|workspace| !workspace.id_explicit)
        );
        {
            let db = node.db.lock();
            assert_eq!(all_workspace_rows(&db).unwrap().len(), 3);
            assert!(
                db.find_workspace_by_path(&alpha.canonicalize().unwrap().to_string_lossy())
                    .unwrap()
                    .is_some_and(|workspace| workspace.id == "workspace-1")
            );
            assert!(
                db.find_workspace_by_path(&beta.canonicalize().unwrap().to_string_lossy())
                    .unwrap()
                    .is_some_and(|workspace| workspace.id == "workspace-2")
            );
            let archived = db.find_workspace("workspace-3").unwrap().unwrap();
            assert_eq!(
                archived.canonical_path,
                archived_path.canonicalize().unwrap().to_string_lossy()
            );
            assert_eq!(archived.display_name, "archived");
        }
        assert!(node.archive().contains_id("workspace-3"));
        let registered: std::collections::HashSet<_> = crate::link::registration(&node)
            .await
            .workspaces
            .into_iter()
            .map(|workspace| workspace.id)
            .filter(|id| !crate::standalone::is(id))
            .collect();
        assert_eq!(
            registered,
            ["workspace-1".to_owned(), "workspace-2".to_owned()]
                .into_iter()
                .collect()
        );
        node.close().await;
    }

    #[test]
    fn archive_refuses_non_directory_system_recovery_and_in_progress_workspaces() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let env = env_for(&root, "[]");
        let config = NodeConfig::load(&env, NodeRole::Node).unwrap();
        let db = Db::open(&config.database_path).unwrap();
        let make_dir = |name: &str| {
            let path = root.join("home").join(name);
            std::fs::create_dir_all(&path).unwrap();
            path
        };

        let pot_path = root.join("state/chat/pots");
        std::fs::create_dir_all(&pot_path).unwrap();
        add_workspace(&db, "potws", &pot_path, "pot");
        let error = execute(&env, &args(&["--archive", "potws", "--apply"])).unwrap_err();
        assert!(
            error.contains("only normal directory workspaces"),
            "{error}"
        );

        let system_path = root.join("state/inside");
        std::fs::create_dir_all(&system_path).unwrap();
        add_workspace(&db, "system", &system_path, "directory");
        let error = execute(&env, &args(&["--archive", "system", "--apply"])).unwrap_err();
        assert!(error.contains("system or managed"), "{error}");

        let recovery_path = make_dir("recovery");
        add_workspace(&db, "recovery_1", &recovery_path, "directory");
        db.lock()
            .execute(
                "INSERT INTO checkpoint_intents(job,owner,source_session,capture,expected_revision,accept_unresolved,scope_json,created_at) \
                 VALUES('job','alice','s','c',0,0,'{}',0)",
                [],
            )
            .unwrap();
        db.lock()
            .execute(
                "INSERT INTO checkpoint_workspaces(workspace_id,job,owner,session_id,created_at) \
                 VALUES('recovery_1','job','alice','s',0)",
                [],
            )
            .unwrap();
        let error = execute(&env, &args(&["--archive", "recovery_1", "--apply"])).unwrap_err();
        assert!(error.contains("checkpoint recovery workspace"), "{error}");

        let deleting_path = make_dir("deleting");
        add_workspace(&db, "deleting", &deleting_path, "directory");
        db.lock()
            .execute(
                "INSERT INTO workspace_deletions VALUES('deleting','alice','deleting',0)",
                [],
            )
            .unwrap();
        let error = execute(&env, &args(&["--archive", "deleting", "--apply"])).unwrap_err();
        assert!(error.contains("deletion"), "{error}");

        let running_path = make_dir("running");
        add_workspace(&db, "running", &running_path, "directory");
        let running_session = add_session(&db, "running", &config.sessions_dir.join("running"));
        db.lock()
            .execute(
                "INSERT INTO runs(id,session_id,status,created_at) VALUES('run1',?1,'running',0)",
                [&running_session],
            )
            .unwrap();
        let error = execute(&env, &args(&["--archive", "running", "--apply"])).unwrap_err();
        assert!(error.contains("active or queued run"), "{error}");

        let command_path = make_dir("command");
        add_workspace(&db, "command", &command_path, "directory");
        let command_session = add_session(&db, "command", &config.sessions_dir.join("command"));
        db.lock()
            .execute(
                "INSERT INTO commands(id,session_id,payload_hash,payload_json,status,created_at,updated_at) \
                 VALUES('c1',?1,'h','{}','received',0,0)",
                [&command_session],
            )
            .unwrap();
        let error = execute(&env, &args(&["--archive", "command", "--apply"])).unwrap_err();
        assert!(error.contains("accepted or dispatched command"), "{error}");

        let pending_path = make_dir("pending");
        add_workspace(&db, "pending", &pending_path, "directory");
        let pending_session = add_session(&db, "pending", &config.sessions_dir.join("pending"));
        db.lock()
            .execute(
                "INSERT INTO interactions(id,rpc_id,session_id,runner_epoch,kind,status,request_json,expires_at,created_at) \
                 VALUES('i1','r1',?1,0,'ask','pending','{}',0,0)",
                [&pending_session],
            )
            .unwrap();
        let error = execute(&env, &args(&["--archive", "pending", "--apply"])).unwrap_err();
        assert!(error.contains("pending interaction"), "{error}");

        let starting_path = make_dir("starting");
        add_workspace(&db, "starting", &starting_path, "directory");
        let starting_session = add_session(&db, "starting", &config.sessions_dir.join("starting"));
        db.lock()
            .set_runner_state(&starting_session, RunnerState::Starting)
            .unwrap();
        let error = execute(&env, &args(&["--archive", "starting", "--apply"])).unwrap_err();
        assert!(error.contains("still starting"), "{error}");

        // An idle ready runner (no open run) is not in-progress work; the
        // node's own removal check treats ready the same way.
        let ready_path = make_dir("ready");
        add_workspace(&db, "ready", &ready_path, "directory");
        let ready_session = add_session(&db, "ready", &config.sessions_dir.join("ready"));
        db.lock()
            .set_runner_state(&ready_session, RunnerState::Ready)
            .unwrap();
        let ready = execute(&env, &args(&["--archive", "ready"])).unwrap();
        assert!(ready.contains("Would archive ready"), "{ready}");

        let creating_path = make_dir("creating");
        add_workspace(&db, "creating", &creating_path, "directory");
        db.lock()
            .execute(
                "INSERT INTO session_creations(owner_user,operation_id,workspace_id,submission_hash,session_id,state,created_at) \
                 VALUES('alice','op1','creating','h','s1','reserved',0)",
                [],
            )
            .unwrap();
        let error = execute(&env, &args(&["--archive", "creating", "--apply"])).unwrap_err();
        assert!(error.contains("creation or cancellation"), "{error}");
        assert!(!config.state_dir.join(ARCHIVE_FILE).exists());
    }

    #[test]
    fn restore_checks_workspace_capacity_and_roles_without_truncating() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let env = env_for(&root, "[]");
        let config = NodeConfig::load(&env, NodeRole::Node).unwrap();
        let db = Db::open(&config.database_path).unwrap();
        for index in 0..201 {
            let path = root.join(format!("home/workspace-{index}"));
            std::fs::create_dir_all(&path).unwrap();
            add_workspace(&db, &format!("w{index}"), &path, "directory");
        }
        drop(db);

        execute(&env, &args(&["--archive", "w0", "--apply"])).unwrap();
        let error = execute(&env, &args(&["--restore", "w0", "--apply"])).unwrap_err();
        assert!(error.contains("201") && error.contains("200"), "{error}");
        let listed = std::fs::read_to_string(config.state_dir.join(ARCHIVE_FILE)).unwrap();
        assert!(listed.contains("w0"));

        execute(&env, &args(&["--archive", "w1", "--apply"])).unwrap();
        let restored = execute(&env, &args(&["--restore", "w0", "--apply"])).unwrap();
        assert!(restored.contains("Applied restore w0"));
        let listed = std::fs::read_to_string(config.state_dir.join(ARCHIVE_FILE)).unwrap();
        assert!(!listed.contains("\"w0\""));
        assert!(listed.contains("w1"));

        // Capacity counts active workspaces only.
        let archive = {
            let db = Db::open(&config.database_path).unwrap();
            load_validated(&ArchivePaths::from_env(&env), &db.lock()).unwrap()
        };
        let db = Db::open(&config.database_path).unwrap();
        {
            let connection = db.lock();
            assert!(
                crate::app::ensure_workspace_capacity(&*connection, "node-a", &archive).is_err()
            );
        }

        // A fresh database is needed for the role-limit case; this test's DB
        // already has 201 workspaces, so make a separate node root.
        let roles_root = tempfile::tempdir().unwrap();
        let roles_root = roles_root.path().canonicalize().unwrap();
        let roles_env = env_for(&roles_root, "[]");
        let roles_config = NodeConfig::load(&roles_env, NodeRole::Node).unwrap();
        let roles_path = roles_root.join("home/roles");
        let role_files = roles_path.join(".pirc/roles");
        std::fs::create_dir_all(&role_files).unwrap();
        for index in 1..=100 {
            std::fs::write(
                role_files.join(format!("role-{index:02}.md")),
                format!("---\ndescription: Role {index}\n---\n"),
            )
            .unwrap();
        }
        let roles_db = Db::open(&roles_config.database_path).unwrap();
        add_workspace(&roles_db, "roles", &roles_path, "directory");
        drop(roles_db);
        execute(&roles_env, &args(&["--archive", "roles", "--apply"])).unwrap();
        let error = execute(&roles_env, &args(&["--restore", "roles", "--apply"])).unwrap_err();
        assert!(
            error.contains("101") && error.contains("100") && error.contains(".pirc/roles"),
            "{error}"
        );
        std::fs::remove_file(role_files.join("role-100.md")).unwrap();
        let restored = execute(&roles_env, &args(&["--restore", "roles", "--apply"])).unwrap();
        assert!(restored.contains("Applied restore roles"));
    }

    #[test]
    fn a_body_names_a_workspace_only_where_a_route_reads_one() {
        let archive = ArchiveList::sorted(vec![ArchivedWorkspace {
            id: "gone".into(),
            canonical_path: "/gone".into(),
            display_name: "gone".into(),
            mode: "directory".into(),
        }]);
        let named = |body: Value| request_body_archived(&body, &archive).is_some();
        for body in [
            // A creation, its internal form, cancellation and Stop.
            serde_json::json!({ "workspaceId": "gone" }),
            // Switch preflight and install.
            serde_json::json!({ "expectedWorkspaceId": "gone", "targetWorkspaceId": "here" }),
            serde_json::json!({ "expectedWorkspaceId": "here", "targetWorkspaceId": "gone" }),
            // A new fence.
            serde_json::json!({ "intent": { "expectedWorkspaceId": "gone" } }),
            serde_json::json!({ "intent": { "expectedWorkspaceId": "here",
                "preflight": { "targetWorkspaceId": "gone" } } }),
        ] {
            assert!(named(body.clone()), "{body}");
        }
        for body in [
            serde_json::json!({ "content": "x", "details": { "workspaceId": "gone" } }),
            serde_json::json!({ "records": [{ "targetWorkspaceId": "gone" }] }),
            serde_json::json!({ "mirror": { "workspaceId": "gone" } }),
            serde_json::json!([{ "workspaceId": "gone" }]),
            serde_json::json!({ "workspaceId": "here" }),
        ] {
            assert!(!named(body.clone()), "{body}");
        }
    }
}
