//! The node's own routes (`node/app.ts`, all but the panels'). Owner:
//! **core**.
//!
//! - Workspaces: `POST /api/workspaces` (per-session workspaces on the chat
//!   node, directories under `$HOME` elsewhere, never around the node's
//!   state or a credential store),
//!   `GET /api/workspaces/:id/removal-check`,
//!   `GET /api/workspaces/:id/project-config`,
//!   `POST /api/workspaces/:id/project-trust`.
//! - Folders to choose from: `GET`/`POST /api/host-folders`
//!   ([`crate::host_folders`]).
//! - Sessions: `POST /api/sessions`, `DELETE /api/sessions/:id` (chat
//!   only, fenced, idempotent), `PATCH /api/sessions/:id` (rename),
//!   `GET /api/sessions/:id/snapshot`, `POST /api/sessions/:id/deliver`,
//!   `GET /api/sessions/:id/deliveries/:wake`,
//!   `POST /api/sessions/:id/pot-work`,
//!   `POST /api/sessions/:id/commands`,
//!   `POST /api/sessions/:id/stop-at-tool-boundary`,
//!   `GET`/`POST /api/sessions/:id/run-checks` and `GET /api/run-checks/capabilities`
//!   ([`crate::run_checks`]), control (`GET .../control`,
//!   `POST .../control/acquire|heartbeat|release`),
//!   `GET .../interactions/:interactionId`,
//!   `POST .../interactions/:interactionId/answer`, `POST .../uploads`.
//! - `POST /api/workspace-memory/recall` and `/project`.
//!
//! Request bodies are checked as the TS zod schemas did: unknown keys are
//! dropped unless the schema was strict, `.trim()` applies before the
//! length checks, lengths count UTF-16 units, and a failure is 400
//! `invalid_input` "Invalid request".
//!
//! Golden cases: `app.integration.test.ts`, `chat-workspaces`,
//! `project-instructions`, `project-trust`, `assistant-prompts` and the
//! node halves of `relay.integration.test.ts`.

use std::collections::HashMap;
use std::fs::OpenOptions;
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use futures_util::FutureExt;
use futures_util::future::{BoxFuture, Shared};
use pirc_config::NodeConfig;
use pirc_protocol::mode::{ModeId, Workdir};
use rusqlite::OptionalExtension as _;
use serde_json::{Map, Value, json};

use crate::chat;
use crate::error::{ApiError, ApiResult};
use crate::router::{Body, Request, Response, Route, delete, get, parse, patch, post, put};
use crate::runner::{CommandPayload, Delivery};
use crate::services::Node;
use crate::store::{
    DeletionStatus, NameSource, SessionRow, Store, UploadKind, UploadRow, Workspace,
};
use crate::util::{head16, hex, payload_hash, prefix_uuid, random_bytes, sha256_hex};

/// Core's routes for this node's role.
pub fn routes(_config: &NodeConfig) -> Vec<Route> {
    let deletions = Arc::new(Deletions::default());
    let routes = vec![
        post("/api/workspaces", create_workspace),
        get("/api/host-folders", crate::host_folders::get),
        post("/api/host-folders", crate::host_folders::create),
        get("/api/standalone-work", crate::standalone::place),
        put("/api/standalone-work", crate::standalone::set_place),
        post("/api/sessions/:id/work-folder", crate::standalone::restore),
        get("/api/workspaces/:id/removal-check", workspace_removal_check),
        post("/api/workspaces/:id/archive", crate::archive::live::archive),
        get("/api/workspaces/:id/project-config", project_config),
        post("/api/workspaces/:id/project-trust", project_trust),
        get(
            "/api/execution-fences/capabilities",
            crate::execution_fences::capabilities,
        ),
        post(
            "/api/sessions/:id/execution-fences/preflight",
            crate::execution_fences::preflight,
        ),
        post(
            "/api/sessions/:id/execution-fences",
            crate::execution_fences::create,
        ),
        post(
            "/api/sessions/:id/execution-fences/:operation/void",
            crate::execution_fences::void,
        ),
        get(
            "/api/sessions/:id/execution-fences/:operation",
            crate::execution_fences::status,
        ),
        post(
            "/api/sessions/:id/execution-fences/:operation/drain",
            crate::execution_fences::resume,
        ),
        post(
            "/api/sessions/:id/execution-fences/:operation/acknowledge",
            crate::execution_fences::install::acknowledge,
        ),
        post(
            "/api/sessions/:id/execution-fences/:operation/install",
            crate::execution_fences::install::install,
        ),
        post(
            "/api/sessions/:id/execution-fences/:operation/release",
            crate::execution_fences::install::release,
        ),
        post(
            "/api/sessions/:id/execution-fences/:operation/authority",
            crate::execution_fences::authority::renew,
        ),
        get(
            "/api/sessions/:id/execution-fences/:operation/evaluations/:evaluation",
            crate::execution_fences::evaluation_page,
        ),
        post("/api/sessions/:id/transfers", crate::incoming::begin),
        put(
            "/api/sessions/:id/transfers/:transfer",
            crate::incoming::piece,
        ),
        delete(
            "/api/sessions/:id/transfers/:transfer",
            crate::incoming::cancel,
        ),
        get("/api/sessions/:id/grants", crate::grants::list),
        post("/api/sessions/:id/grants", crate::grants::create),
        post(
            "/api/sessions/:id/grants/:grant/revoke",
            crate::grants::revoke,
        ),
        post("/api/session-creations", crate::session_creation::prepare),
        post(
            "/api/session-creations/internal",
            crate::session_creation::internal,
        ),
        get("/api/claude-code", crate::claude_code::status_route),
        get("/api/antigravity", crate::antigravity::status_route),
        get(
            "/api/session-creations/capabilities",
            crate::session_creation::capabilities,
        ),
        get(
            "/api/session-creations/:id",
            crate::session_creation::status,
        ),
        put(
            "/api/session-creations/:id/attachments/:attachment",
            crate::session_creation::uploads::transfer,
        ),
        get(
            "/api/session-creations/:id/attachments/:attachment",
            crate::session_creation::uploads::status,
        ),
        post("/api/session-creations/:id/cancel", {
            let deletions = deletions.clone();
            move |node, request| {
                crate::session_creation::cancellation::cancel(node, request, deletions.clone())
            }
        }),
        get(
            "/api/session-creations/:id/cancel",
            crate::session_creation::cancellation::status,
        ),
        post(
            "/api/session-creations/:id/stop",
            crate::session_creation::pre_stop::stop,
        ),
        get(
            "/api/session-creations/:id/stop",
            crate::session_creation::pre_stop::status,
        ),
        delete("/api/sessions/:id", move |node, request| {
            delete_session(node, request, deletions.clone())
        }),
        post("/api/sessions/:id/halt", halt_session),
        patch("/api/sessions/:id", rename_session),
        get("/api/sessions/:id/snapshot", snapshot),
        post("/api/sessions/:id/transcript", new_transcript),
        post("/api/sessions/:id/deliver", deliver),
        get("/api/sessions/:id/deliveries/:wake", delivery_held),
        post("/api/sessions/:id/pot-work", crate::pot_gate::record_route),
        post("/api/sessions/:id/pot", crate::pot_browser::record_route),
        post("/api/pot-browser-profiles", crate::pot_browser::sync_route),
        put(
            "/api/pot-browser-profiles/:id",
            crate::pot_browser::keep_route,
        ),
        put(
            "/api/pot-command-domains",
            crate::command_domains::keep_route,
        ),
        post("/api/workspace-memory/recall", recall_workspace_memory),
        post("/api/workspace-memory/project", project_memory),
        post(
            "/api/session-creations/:id/admission",
            crate::session_creation::admission::submit,
        ),
        get(
            "/api/session-creations/:id/admission",
            crate::session_creation::admission::status,
        ),
        post(
            "/api/session-creations/:id/admission/retry",
            crate::session_creation::admission::retry,
        ),
        post(
            "/api/session-creations/:id/admission/void",
            crate::session_creation::admission::void,
        ),
        get(
            "/api/session-creations/:id/admission/attempts/:commandId",
            crate::session_creation::admission::attempt_status,
        ),
        get(
            "/api/sessions/:id/commands/:commandId",
            crate::session_creation::admission::command_status,
        ),
        get(
            "/api/command-environments/capabilities",
            crate::command_environment::capabilities,
        ),
        post("/api/sessions/:id/commands", command),
        get(
            "/api/run-checks/capabilities",
            crate::run_checks::capabilities,
        ),
        get("/api/sessions/:id/run-checks", crate::run_checks::latest),
        post("/api/sessions/:id/run-checks", crate::run_checks::start),
        post(
            "/api/sessions/:id/stop-at-tool-boundary",
            stop_at_tool_boundary,
        ),
        get("/api/sessions/:id/control", control),
        post("/api/sessions/:id/control/acquire", acquire),
        post("/api/sessions/:id/control/heartbeat", heartbeat),
        post("/api/sessions/:id/control/release", release),
        post("/api/devices/revoke", revoke_device),
        get(
            "/api/sessions/:id/interactions/:interactionId",
            interaction_route,
        ),
        post(
            "/api/sessions/:id/interactions/:interactionId/answer",
            answer,
        ),
        post("/api/sessions/:id/uploads", upload),
        get(
            "/api/sessions/:id/uploads/:uploadId/reference",
            crate::upload_origins::get_reference,
        ),
    ];
    routes
}

// ---------- request checks (the zod schemas of node/app.ts) ----------

/// JS string length.
fn length(text: &str) -> usize {
    text.encode_utf16().count()
}

pub(crate) fn object(value: &Value) -> ApiResult<&Map<String, Value>> {
    value.as_object().ok_or_else(ApiError::invalid_input)
}

/// A `.strict()` object: no key but `allowed`.
pub(crate) fn strict(map: &Map<String, Value>, allowed: &[&str]) -> ApiResult<()> {
    if map.keys().all(|key| allowed.contains(&key.as_str())) {
        Ok(())
    } else {
        Err(ApiError::invalid_input())
    }
}

/// `z.string()` (`.trim()` first when `trim`) with `min..=max` UTF-16 units.
fn string(
    map: &Map<String, Value>,
    key: &str,
    trim: bool,
    min: usize,
    max: usize,
) -> ApiResult<String> {
    let text = map
        .get(key)
        .and_then(Value::as_str)
        .ok_or_else(ApiError::invalid_input)?;
    let text = if trim { chat::js_trim(text) } else { text };
    let units = length(text);
    if units < min || units > max {
        return Err(ApiError::invalid_input());
    }
    Ok(text.to_owned())
}

/// The same, optional (`undefined` only: `null` is not a string).
fn optional_string(
    map: &Map<String, Value>,
    key: &str,
    trim: bool,
    min: usize,
    max: usize,
) -> ApiResult<Option<String>> {
    match map.get(key) {
        None => Ok(None),
        Some(_) => string(map, key, trim, min, max).map(Some),
    }
}

/// `z.number().int()`: an integral JS number.
fn js_int(value: &Value) -> Option<i64> {
    let number = value.as_number()?;
    if let Some(int) = number.as_i64() {
        return Some(int);
    }
    let float = number.as_f64()?;
    (float.is_finite() && float.fract() == 0.0 && float.abs() < 9.007_199_254_740_992e15)
        .then_some(float as i64)
}

/// `z.number().int().positive()` / `.nonnegative()`.
fn integer(map: &Map<String, Value>, key: &str, min: i64) -> ApiResult<i64> {
    map.get(key)
        .and_then(js_int)
        .filter(|value| *value >= min)
        .ok_or_else(ApiError::invalid_input)
}

fn optional_bool(map: &Map<String, Value>, key: &str) -> ApiResult<Option<bool>> {
    match map.get(key) {
        None => Ok(None),
        Some(Value::Bool(value)) => Ok(Some(*value)),
        Some(_) => Err(ApiError::invalid_input()),
    }
}

fn enumerated(map: &Map<String, Value>, key: &str, values: &[&str]) -> ApiResult<String> {
    map.get(key)
        .and_then(Value::as_str)
        .filter(|value| values.contains(value))
        .map(str::to_owned)
        .ok_or_else(ApiError::invalid_input)
}

const THINKING_LEVELS: [&str; 7] = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];

fn param<'a>(request: &'a Request, name: &str) -> &'a str {
    request.param(name).unwrap_or_default()
}

/// `claim(request)`: the session, if the user owns it and it is not being
/// deleted.
pub(crate) fn claim(node: &Node, request: &Request) -> ApiResult<SessionRow> {
    node.db
        .lock()
        .claim_session(param(request, "id"), &request.user, false)
}

/// Mutations require the workspace's current, accepted catalog definition.
/// Plain `claim` remains available to history and control-state reads.
pub(crate) fn claim_mutable(node: &Node, request: &Request) -> ApiResult<SessionRow> {
    let session = claim(node, request)?;
    node.session_mode(&session.id)?;
    Ok(session)
}

fn history_unreadable(session_id: &str) {
    crate::log::error_event(
        "session_history_unreadable",
        format!("reading session {session_id} failed"),
    )
    .id("nodeSession", session_id)
    .emit();
}

fn memory_unreadable(ledger_key: &str) {
    crate::log::error_event(
        "workspace_memory_unreadable",
        format!("workspace memory {ledger_key} could not be read"),
    )
    .emit();
}

/// A file-system failure: logged, answered 500 (TS threw a plain error).
fn io_failure(what: &str, _path: &Path, error: std::io::Error) -> ApiError {
    // The path can name the user or a workspace's files: not written.
    crate::log::error_event("file_operation_failed", format!("{what} a file failed"))
        .code(crate::log::io_code(&error))
        .emit();
    ApiError::internal()
}

fn created(body: Value) -> ApiResult<Response> {
    Ok(Response::status(201, body))
}

// ---------- workspaces ----------

/// A requested catalog mode.
struct NewWorkspace {
    mode: ModeId,
    path: Option<String>,
    /// Without a path: the node makes a folder for the project itself.
    create_folder: bool,
    display_name: String,
    restore_existing: bool,
}

fn new_workspace(body: &Value, _chat_node: bool) -> ApiResult<NewWorkspace> {
    let map = object(body)?;
    if map.contains_key("kind") {
        return Err(ApiError::invalid_input());
    }
    let mode = optional_string(map, "mode", false, 1, 40)?;
    let create_folder = optional_bool(map, "createFolder")?.unwrap_or(false);
    if (mode.is_none() && !create_folder && !map.contains_key("path"))
        || (create_folder && map.contains_key("path"))
    {
        return Err(ApiError::invalid_input());
    }
    // A path without a mode is a directory workspace, regardless of node role.
    let mode = ModeId::new(mode.unwrap_or_else(|| "directory".to_owned()))
        .map_err(|_| ApiError::invalid_input())?;
    Ok(NewWorkspace {
        mode,
        path: optional_string(map, "path", true, 1, 4096)?,
        create_folder,
        display_name: string(map, "displayName", true, 1, 200)?,
        restore_existing: optional_bool(map, "restoreExisting")?.unwrap_or(false),
    })
}

/// The requested directory: `~/rest` is `path.join(home, rest)`, where
/// (unlike `path.resolve`) an absolute `rest` (`~//etc`) stays under home.
fn requested_path(home: &Path, path: &str) -> PathBuf {
    match path.strip_prefix("~/") {
        Some(rest) => PathBuf::from(pirc_policy::resolve_path(
            &home.to_string_lossy(),
            rest.trim_start_matches('/'),
        )),
        None => PathBuf::from(path),
    }
}

/// A workspace id: `workspace_<uuid>` with underscores (ids stay one word).
fn workspace_id() -> String {
    prefix_uuid("workspace").replace('-', "_")
}

/// Refuse a new workspace at the per-node limit. Called with the store lock
/// held so concurrent creations cannot both pass and overflow the limit.
pub(crate) fn ensure_workspace_capacity(
    store: &impl Store,
    host_id: &str,
    archive: &crate::archive::ArchiveList,
) -> ApiResult<()> {
    let count = store
        .list_workspaces()?
        .into_iter()
        .filter(|workspace| {
            workspace.host_id == host_id
                && !archive.contains_id(&workspace.id)
                && !crate::standalone::is(&workspace.id)
        })
        .count();
    if count >= crate::link::MAX_WORKSPACES {
        return Err(ApiError::new(
            409,
            "limit_reached",
            crate::link::workspace_limit_message(count),
        ));
    }
    Ok(())
}

async fn create_workspace(node: Node, request: Request) -> ApiResult<Response> {
    let config = &node.config;
    let NewWorkspace {
        mode: mode_id,
        path,
        create_folder,
        display_name,
        restore_existing,
    } = new_workspace(request.json(), config.chat())?;
    let mode = node.mode(&mode_id)?;
    if mode.workdir == Workdir::PerSession {
        if create_folder {
            return Err(ApiError::invalid_input());
        }
        let id = workspace_id();
        if let Some(entry) = node.archive().get_by_id(&id) {
            return Err(crate::archive::archived_error(entry));
        }
        let pending_dir = config.state_dir.join("chat").join(&id);
        if let Some(message) =
            crate::link::workspace_role_limit_error(config, &pending_dir.to_string_lossy())
        {
            return Err(ApiError::new(409, "limit_reached", message));
        }
        let workspace = {
            let db = node.db.lock();
            ensure_workspace_capacity(&*db, &config.node_id, &node.archive())?;
            let dir = chat::chat_workspace_dir(config, &id)?;
            db.add_workspace(
                &id,
                &config.node_id,
                &display_name,
                &dir.to_string_lossy(),
                mode_id,
            )?
        };
        return created(json!({ "workspace": workspace }));
    }
    if create_folder {
        let folder = crate::host_folders::create_for_project(&node, &display_name, |path| {
            // A project that is being removed counts too.
            let registered = !matches!(node.db.lock().find_workspace_by_path(path), Ok(None));
            Ok(registered || node.archive().contains_path(path))
        })?;
        let path = folder.to_string_lossy().into_owned();
        let added = add_directory(&node, mode_id, path, display_name, false).await;
        if added.is_err() {
            // Only an empty folder goes.
            let _ = std::fs::remove_dir(&folder);
        }
        return added;
    }
    let path = path.ok_or_else(ApiError::invalid_input)?;
    add_directory(&node, mode_id, path, display_name, restore_existing).await
}

/// Register the directory `path` as a workspace.
async fn add_directory(
    node: &Node,
    mode_id: ModeId,
    path: String,
    display_name: String,
    restore_existing: bool,
) -> ApiResult<Response> {
    let config = &node.config;
    let home = crate::host_folders::home(node)?;
    let requested = requested_path(&home, &path);
    if !requested.is_absolute() {
        return Err(ApiError::bad_request(
            "Workspace must use an absolute path or ~/path",
        ));
    }
    let canonical = match requested.canonicalize() {
        Ok(canonical) => canonical,
        Err(error) if error.kind() == std::io::ErrorKind::InvalidFilename => {
            return Err(ApiError::bad_request("The path is too long"));
        }
        Err(_) => {
            return Err(ApiError::bad_request(
                "Workspace directory must already exist",
            ));
        }
    };
    match std::fs::metadata(&canonical) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => {
            return Err(ApiError::bad_request("Workspace path must be a directory"));
        }
        Err(_) => {
            return Err(ApiError::bad_request(
                "Workspace directory must already exist",
            ));
        }
    }
    let canonical = canonical.to_string_lossy().into_owned();
    let home = home.to_string_lossy().into_owned();
    // A folder that already is a project (configured on the host, then
    // removed) may be added again wherever it lies.
    let known = restore_existing && node.db.lock().find_workspace_by_path(&canonical)?.is_some();
    if !known && !canonical.starts_with(&format!("{home}/")) {
        return Err(ApiError::forbidden(
            "Workspace must stay within the node home directory",
        ));
    }
    // A workspace is writable from its sessions' sandboxes: it must not
    // hold (or sit inside) the node's own state or a credential store.
    let clash = crate::host_folders::private_paths(node, Path::new(&home))
        .into_iter()
        .find(|item| {
            pirc_policy::is_inside(item, &canonical) || pirc_policy::is_inside(&canonical, item)
        });
    if let Some(clash) = clash {
        return Err(ApiError::forbidden(format!(
            "Workspace must not contain or sit inside {clash} (pirc's state or a credential store)"
        )));
    }
    if !restore_existing && let Some(entry) = node.archive().get_by_path(&canonical) {
        return Err(crate::archive::archived_error(entry));
    }
    if let Some(message) = crate::link::workspace_role_limit_error(config, &canonical) {
        return Err(ApiError::new(409, "limit_reached", message));
    }
    let workspace = {
        let db = node.db.lock();
        // The gateway may restore a removed directory registration, but only
        // after the same path checks as creation. Never reinterpret or update
        // an existing workspace (its identity and history must stay intact).
        let existing = if restore_existing {
            db.find_workspace_by_path(&canonical)?
        } else {
            None
        };
        if let Some(workspace) = existing {
            if workspace.mode != mode_id {
                return Err(ApiError::conflict(
                    "Workspace ID or path is already registered",
                ));
            }
            if node.archive().contains_id(&workspace.id) {
                ensure_workspace_capacity(&*db, &config.node_id, &node.archive())?;
                crate::archive::live::bring_back(node, &workspace.id)?;
            }
            workspace
        } else {
            ensure_workspace_capacity(&*db, &config.node_id, &node.archive())?;
            db.add_workspace(
                &workspace_id(),
                &config.node_id,
                &display_name,
                &canonical,
                mode_id,
            )?
        }
    };
    // Its roles, as registration reports them.
    let mut body = serde_json::to_value(&workspace).unwrap_or_default();
    let details = crate::link::workspace_details(node, vec![Some(canonical)]).await;
    if let Some((roles, repo, ledger_key)) = details.into_iter().next() {
        if let Some(roles) = roles {
            body["roles"] = serde_json::to_value(roles).unwrap_or_default();
        }
        if let Some(repo) = repo {
            body["repo"] = json!(repo);
        }
        if let Some(ledger_key) = ledger_key {
            body["ledgerKey"] = json!(ledger_key);
        }
    }
    created(json!({ "workspace": body }))
}

/// A workspace that `user` may remove: a repository without conversations of
/// anyone else.
pub(crate) fn removable_workspace(
    node: &Node,
    db: &rusqlite::Connection,
    id: &str,
    user: &str,
) -> ApiResult<Workspace> {
    let workspace = db.get_workspace(id)?;
    if crate::standalone::is(&workspace.id)
        || node
            .mode(&workspace.mode)
            .is_ok_and(|mode| mode.workdir != Workdir::Workspace)
    {
        return Err(ApiError::bad_request(
            "Only repository workspaces can be removed",
        ));
    }
    let other: bool = db.query_row(
        "SELECT EXISTS(SELECT 1 FROM sessions WHERE workspace_id=?1 AND (owner_user IS NULL OR owner_user!=?2))",
        rusqlite::params![workspace.id, user],
        |row| row.get(0),
    )?;
    if other {
        return Err(ApiError::forbidden(
            "Workspace contains another user's sessions",
        ));
    }
    Ok(workspace)
}

/// Read-only authoritative preflight. The gateway fences its mutations before
/// calling this; delayed activity frames do not prove that the node is idle.
async fn workspace_removal_check(node: Node, request: Request) -> ApiResult<Response> {
    let db = node.db.lock();
    let workspace = removable_workspace(&node, &db, param(&request, "id"), &request.user)?;
    let busy: bool = db.query_row(
        "SELECT EXISTS(SELECT 1 FROM runs r JOIN sessions s ON s.id=r.session_id WHERE s.workspace_id=?1 AND r.status IN ('queued','running','waiting_input','stopping')) OR EXISTS(SELECT 1 FROM sessions WHERE workspace_id=?1 AND runner_state='starting') OR EXISTS(SELECT 1 FROM commands c JOIN sessions s ON s.id=c.session_id WHERE s.workspace_id=?1 AND c.status IN ('received','dispatched'))",
        [&workspace.id],
        |row| row.get(0),
    )?;
    let sessions = db.workspace_sessions(&workspace.id)?;
    if busy
        || sessions.iter().any(|session| {
            node.runners.is_starting(&session.id) || !node.writes.leases(&session.id).is_empty()
        })
    {
        return Err(ApiError::conflict(
            "Stop active sessions before removing this workspace",
        ));
    }
    crate::host_commands::resources::require_available(
        &db,
        std::path::Path::new(&workspace.canonical_path),
        None,
    )?;
    Ok(Response::json(json!({ "idle": true })))
}

type Deletion = Shared<BoxFuture<'static, ApiResult<()>>>;

/// Chat deletions in flight: a retried DELETE joins the running one.
#[derive(Default)]
pub(crate) struct Deletions(Mutex<HashMap<String, Deletion>>);

async fn delete_session(
    node: Node,
    request: Request,
    deletions: Arc<Deletions>,
) -> ApiResult<Response> {
    let session_id = param(&request, "id").to_owned();
    let user = request.user.clone();
    let folder = WorkFolder::asked(&request)?;
    delete_owned_session(node, session_id, user, deletions, true, folder).await?;
    Ok(Response::empty(204))
}

/// What a deletion does with the folder of Work without a project.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum WorkFolder {
    Keep,
    Remove,
}

impl WorkFolder {
    /// `?folder=remove`; it stays unless that is asked for.
    pub(crate) fn asked(request: &Request) -> ApiResult<Self> {
        match request.single_query("folder")? {
            None | Some("keep") => Ok(Self::Keep),
            Some("remove") => Ok(Self::Remove),
            Some(_) => Err(ApiError::invalid_input()),
        }
    }
}

/// `POST /api/sessions/:id/halt`: everything that runs for the conversation
/// ends, and nothing of it is removed. The Gateway asks for it when the
/// conversation goes to the trash, and again whenever this node comes back.
async fn halt_session(node: Node, request: Request) -> ApiResult<Response> {
    strict(object(request.json())?, &[])?;
    let session = node
        .db
        .lock()
        .claim_session(param(&request, "id"), &request.user, true)?
        .id;
    node.runners.stop_session(&session).await?;
    node.terminals.stop_live(&session).await?;
    node.browser.close_session(&session).await?;
    Ok(Response::json(json!({ "halted": true })))
}
/// Only creation cancellation calls this with `check_mode = false`: it can
/// discard the Node-allocated private session, never the user's workspace.
pub(crate) async fn delete_owned_session(
    node: Node,
    session_id: String,
    user: String,
    deletions: Arc<Deletions>,
    check_mode: bool,
    folder: WorkFolder,
) -> ApiResult<()> {
    let (session, workspace) = {
        let db = node.db.lock();
        let deletion = db.session_deletion(&session_id)?;
        if let Some(deletion) = &deletion {
            if deletion.owner_user != user {
                return Err(ApiError::forbidden("Chat belongs to another user"));
            }
            if deletion.status == DeletionStatus::Deleted {
                return Ok(());
            }
        }
        let session = db.claim_session(&session_id, &user, true)?;
        let workspace = db.session_workspace(&session)?;
        if check_mode && !node.mode_of(&workspace)?.delete_sessions {
            return Err(ApiError::bad_request(
                "Conversations in this workspace cannot be deleted",
            ));
        }
        db.begin_session_deletion(&session_id, &user)?;
        (session, workspace)
    };
    let task = {
        let mut running = deletions.0.lock().unwrap_or_else(|p| p.into_inner());
        running
            .entry(session_id.clone())
            .or_insert_with(|| {
                // Its own task: the cleanup finishes even if this request
                // goes away.
                let handle = tokio::spawn(finish_deletion(
                    node.clone(),
                    session,
                    workspace,
                    deletions.clone(),
                    folder,
                ));
                async move { handle.await.unwrap_or_else(|_| Err(ApiError::internal())) }
                    .boxed()
                    .shared()
            })
            .clone()
    };
    task.await
}

async fn finish_deletion(
    node: Node,
    session: SessionRow,
    workspace: Workspace,
    deletions: Arc<Deletions>,
    folder: WorkFolder,
) -> ApiResult<()> {
    // Removed on drop, so a panicking cleanup does not leave a finished
    // deletion that every retry would join (TS: `.finally(...)`).
    let _entry = DeletionEntry {
        deletions,
        session_id: session.id.clone(),
    };
    remove_session(&node, &session, &workspace, folder).await
}

/// Removes a session's [`Deletions`] entry when dropped. The entry is
/// inserted under the map's lock before the task can take it, so the
/// removal never precedes the insertion.
struct DeletionEntry {
    deletions: Arc<Deletions>,
    session_id: String,
}

impl Drop for DeletionEntry {
    fn drop(&mut self) {
        self.deletions
            .0
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .remove(&self.session_id);
    }
}

async fn remove_session(
    node: &Node,
    session: &SessionRow,
    workspace: &Workspace,
    folder: WorkFolder,
) -> ApiResult<()> {
    node.runners.stop_session(&session.id).await?;
    node.terminals.dispose_session(&session.id).await?;
    // A pot session's temporary browser profile goes with its browser.
    node.browser.close_session(&session.id).await?;
    let mode = node.mode_of(workspace)?;
    // Both paths are allocated by the node, never supplied by the caller.
    let sessions_dir = node.config.sessions_dir.to_string_lossy().into_owned();
    let private = pirc_policy::resolve_path("/", &session.private_session_path);
    if !pirc_policy::is_inside(&private, &sessions_dir)
        || private == pirc_policy::resolve_path("/", &sessions_dir)
    {
        crate::log::error_event(
            "session_delete_failed",
            format!(
                "deleting session {}: invalid private session path",
                session.id
            ),
        )
        .id("nodeSession", &session.id)
        .emit();
        return Err(ApiError::internal());
    }
    if let Some(capture) = &node.checkpoints {
        let owner = session.owner_user.clone().unwrap_or_default();
        capture
            .clone()
            .delete_session(owner, session.id.clone())
            .await
            .map_err(|error| ApiError::new(409, "checkpoint_retained", error))?;
    }
    // While the conversation is still recorded: a folder that could not be
    // removed is tried again with it.
    if folder == WorkFolder::Remove {
        crate::standalone::remove_folder(workspace).await?;
    }
    crate::session_creation::uploads::remove_session_files(node, &session.id)?;
    crate::incoming::forget_session(&node.config.uploads_dir, &session.id);
    node.archives.end_session(&session.id);
    remove_tree(Path::new(&session.private_session_path))?;
    let base = session
        .id
        .split('/')
        .rfind(|part| !part.is_empty())
        .unwrap_or_default();
    if mode.workdir == Workdir::PerSession {
        remove_tree(
            &Path::new(&workspace.canonical_path)
                .join("sessions")
                .join(base),
        )?;
    }
    node.branches
        .forget(Path::new(&session.private_session_path));
    node.db.lock().finish_session_deletion(&session.id)?;
    node.events.forget(&session.id);
    Ok(())
}

/// `rmSync(path, { recursive: true, force: true })`.
fn remove_tree(path: &Path) -> ApiResult<()> {
    let removed = match std::fs::symlink_metadata(path) {
        Err(_) => return Ok(()),
        Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(path),
        Ok(_) => std::fs::remove_file(path),
    };
    match removed {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
            Err(io_failure("removing", path, error))
        }
        _ => Ok(()),
    }
}

/// An upload's storage name as the node makes them: `<48 hex>.bin`.
pub(crate) fn storage_name(name: &str) -> bool {
    name.strip_suffix(".bin").is_some_and(|stem| {
        stem.len() == 48
            && stem
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    })
}

/// `directoryWorkspace`: the workspace, which must be a directory.
fn directory_workspace(node: &Node, request: &Request) -> ApiResult<Workspace> {
    let workspace = node.db.lock().get_workspace(param(request, "id"))?;
    if !node.workspace_mode(&workspace)?.project_config {
        return Err(ApiError::bad_request(
            "Only directory workspaces have a project config",
        ));
    }
    Ok(workspace)
}

/// `projectSummary`: the project config's trust-relevant fields, their
/// hash and whether the user trusted exactly them; or the config's error.
fn project_summary(node: &Node, workspace: &Workspace) -> ApiResult<Map<String, Value>> {
    use pirc_agent::config as agent;
    let trusted_hash = node.db.lock().get_workspace_trust(&workspace.id)?;
    let mut summary = Map::new();
    match agent::read_project_config_described(&workspace.canonical_path) {
        Ok(project) => {
            let fields = agent::project_trust_fields(&project);
            let hash = agent::project_trust_hash(&fields);
            summary.insert("hooks".into(), fields.hooks.to_value());
            summary.insert(
                "env".into(),
                Value::Object(
                    fields
                        .env
                        .iter()
                        .map(|(key, value)| (key.clone(), Value::from(value.as_str())))
                        .collect(),
                ),
            );
            summary.insert(
                "allowedPaths".into(),
                Value::from(fields.allowed_paths.clone()),
            );
            summary.insert(
                "defaultModel".into(),
                fields
                    .default_model
                    .as_ref()
                    .map_or(Value::Null, |model| json!(model)),
            );
            summary.insert("hash".into(), Value::from(hash.as_str()));
            summary.insert("trustedHash".into(), json!(trusted_hash));
            summary.insert(
                "trusted".into(),
                Value::Bool(trusted_hash.as_deref() == Some(hash.as_str())),
            );
            summary.insert(
                "empty".into(),
                Value::Bool(agent::project_trust_empty(&fields)),
            );
        }
        Err(error) => {
            summary.insert("error".into(), Value::from(head16(&error.message, 2000)));
            // Only beside the whole sentence: the app must not show less.
            if head16(&error.message, 2000) == error.message {
                summary.insert("problem".into(), error.problem);
            }
            summary.insert("hash".into(), Value::Null);
            summary.insert("trustedHash".into(), json!(trusted_hash));
            summary.insert("trusted".into(), Value::Bool(false));
            summary.insert("empty".into(), Value::Bool(true));
        }
    }
    Ok(summary)
}

async fn project_config(node: Node, request: Request) -> ApiResult<Response> {
    let workspace = directory_workspace(&node, &request)?;
    Ok(Response::json(
        json!({ "project": project_summary(&node, &workspace)? }),
    ))
}

async fn project_trust(node: Node, request: Request) -> ApiResult<Response> {
    let workspace = directory_workspace(&node, &request)?;
    // `{trusted: true, hash: string}` or `{trusted: false}`, both strict.
    let map = object(request.json())?;
    let hash = match map.get("trusted") {
        Some(Value::Bool(true)) => {
            strict(map, &["trusted", "hash"])?;
            Some(
                map.get("hash")
                    .and_then(Value::as_str)
                    .ok_or_else(ApiError::invalid_input)?
                    .to_owned(),
            )
        }
        Some(Value::Bool(false)) => {
            strict(map, &["trusted"])?;
            None
        }
        _ => return Err(ApiError::invalid_input()),
    };
    let Some(hash) = hash else {
        node.db
            .lock()
            .set_workspace_trust(&workspace.id, None, &request.user)?;
        return Ok(Response::json(
            json!({ "project": project_summary(&node, &workspace)? }),
        ));
    };
    let Some(hash) = pirc_agent::config::parse_trust_hash(Some(&hash)) else {
        return Err(ApiError::bad_request("hash must be a sha256 hex digest"));
    };
    let current = project_summary(&node, &workspace)?;
    if let Some(error) = current.get("error").and_then(Value::as_str) {
        return Err(ApiError::bad_request(format!(
            "The project config is invalid: {error}"
        )));
    }
    // Trust only what the user reviewed: the config may have changed since.
    if current.get("hash").and_then(Value::as_str) != Some(hash.as_str()) {
        return Err(ApiError::conflict(
            "The project config changed since it was shown; review it again before trusting it",
        ));
    }
    node.db
        .lock()
        .set_workspace_trust(&workspace.id, Some(&hash), &request.user)?;
    Ok(Response::json(
        json!({ "project": project_summary(&node, &workspace)? }),
    ))
}

/// Go on without a missing transcript (crate::transcript): the next agent
/// starts with an empty one. Nothing changes when the file is there.
async fn new_transcript(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    // A live agent holds the old history; the next one reads the new file.
    node.runners.stop_session(&session.id).await?;
    let db = node.db.lock();
    let session = db.get_session(&session.id)?;
    if crate::transcript::missing(&*db, &session)?.is_some() {
        let workspace = db.session_workspace(&session)?;
        let mode = node.workspace_mode(&workspace)?;
        let root = chat::session_root(&workspace, &session.id, &mode)?;
        crate::transcript::start_anew(&session, &root.to_string_lossy())?;
    }
    Ok(Response::json(json!({ "ok": true })))
}

async fn rename_session(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    let name = string(object(request.json())?, "name", true, 1, 200)?;
    if let Some(active) = node.runners.get(&session.id) {
        let mut command = Map::new();
        command.insert("type".into(), json!("set_session_name"));
        command.insert("name".into(), json!(name));
        let response = active.request(command).await?;
        if response.get("success") != Some(&Value::Bool(true)) {
            let message = response
                .get("error")
                .and_then(Value::as_str)
                .unwrap_or("Agent rejected the name");
            return Err(ApiError::runner_unavailable(message));
        }
    }
    // Also tells connected clients; a no-op when the runner's echo already
    // applied it.
    apply_session_name(
        &node,
        &session.id,
        session.runner_epoch,
        &json!({ "name": name, "source": "user" }),
    )?;
    let session = node.db.lock().get_session(&session.id)?;
    Ok(Response::json(json!({ "session": session })))
}

/// The model and thinking level a live agent reports (`get_state`).
async fn live_agent(runner: &crate::runner::Runner) -> Option<Value> {
    let mut command = Map::new();
    command.insert("type".into(), json!("get_state"));
    let response = runner.request(command).await.ok()?;
    if response.get("success") != Some(&Value::Bool(true)) {
        return None;
    }
    let data = response.get("data").filter(|data| truthy(data))?;
    let model = data.get("model").filter(|model| truthy(model)).map_or(
        Value::Null,
        |model| json!({ "provider": model.get("provider"), "id": model.get("id") }),
    );
    let thinking = data.get("thinkingLevel").cloned().unwrap_or(Value::Null);
    let mut agent = json!({ "model": model, "thinkingLevel": thinking });
    for key in ["approvalMode", "defaultApprovalMode"] {
        if let Some(mode) = data.get(key).filter(|mode| mode.is_string()) {
            agent[key] = mode.clone();
        }
    }
    Some(agent)
}

fn truthy(value: &Value) -> bool {
    pirc_config::text::truthy(Some(value))
}

pub(crate) async fn snapshot(node: Node, request: Request) -> ApiResult<Response> {
    let claimed = claim(&node, &request)?;
    let session_id = claimed.id.clone();
    let active = node.runners.get(&session_id);
    let mut agent = match &active {
        Some(runner) => live_agent(runner).await,
        None => None,
    };
    // Read after the RPCs: the runner may have started and bumped the epoch.
    let session = node.db.lock().get_session(&session_id)?;
    let sandbox = match &active {
        Some(runner) if runner.alive() => runner.sandbox_status(),
        _ => Value::Null,
    };
    // The live state, the pending dialogs, the run and the watermark as of
    // one point between two agent lines, the watermark last (TS read them
    // in one tick after its awaits).
    let read = |state: crate::runner::ReducedState| -> ApiResult<_> {
        let db = node.db.lock();
        let interactions = db.recent_interactions(&session_id)?;
        let run = db.latest_run(&session_id)?;
        drop(db);
        let watermark = node.events.watermark(&session_id, session.runner_epoch);
        Ok((state, interactions, run, watermark))
    };
    let (state, interactions, run, watermark) = match &active {
        Some(runner) => runner.state_at(read)?,
        None => read(crate::runner::ReducedState::default())?,
    };
    // History comes from the session file, not the agent: it is there with
    // no runner at all, and a long transcript never has to fit one line.
    // Read after the watermark: the agent writes each message before
    // announcing it, so the file is never behind the watermark (it may be
    // ahead, as in TS).
    let (branch, history) = node
        .branches
        .read_with_history(Path::new(&claimed.private_session_path))
        .map_err(|_| {
            // The error can quote the session's file.
            history_unreadable(&session_id);
            ApiError::internal()
        })?;
    // No live runner: the settings the next agent starts with, so the
    // client does not fall back to another model.
    if agent.is_none() {
        agent = next_agent_settings(&node, &session, &branch);
    }
    let transcript_missing = crate::transcript::missing(&*node.db.lock(), &claimed)?;
    let live = active
        .as_ref()
        .filter(|runner| runner.alive())
        .map(|runner| runner.epoch());
    let not_sent = crate::queued_messages::report(&node.db.lock(), &session_id, live)?;
    let mut body = json!({
        "session": session,
        "history": history,
        "partialMessage": state.partial_message,
        "operations": state.operations,
        "queue": state.queue,
        "run": run,
        "interactions": interactions,
        "notifications": state.notifications,
        "widgets": state.widgets,
        "statuses": state.statuses,
        "agent": agent,
        "watermark": watermark,
        "partialOutputLost": session.partial_output_lost,
        "sandbox": sandbox,
    });
    if let Some(folder) = crate::standalone::gone(&node, &claimed) {
        body["workFolderMissing"] = json!(folder);
    }
    if let Some(file) = transcript_missing {
        body["transcriptMissing"] = json!(file.to_string_lossy());
    }
    // Only when there is something: an older client does not read it.
    if let Some(not_sent) = not_sent {
        body["notSent"] = not_sent;
    }
    Ok(Response::json(body))
}

/// `sessionSettings(branch, loadAgentConfig(root, models))`, or `None` for
/// an invalid config (advisory only).
fn next_agent_settings(
    node: &Node,
    session: &SessionRow,
    branch: &[pirc_agent::session_store::SessionEntry],
) -> Option<Value> {
    let workspace = node.db.lock().session_workspace(session).ok()?;
    let mode = node.workspace_mode(&workspace).ok()?;
    let root = chat::session_root(&workspace, &session.id, &mode).ok()?;
    let mode_json = serde_json::to_string(&mode).ok()?;
    let env = |name: &str| {
        if name == "PIRC_MODE" {
            Some(mode_json.clone())
        } else {
            node.env.get(name).map(str::to_owned)
        }
    };
    let config = pirc_agent::config::load_agent_config(
        &root.to_string_lossy(),
        node.models.for_user(session.owner_user.as_deref()),
        &env,
    )
    .ok()?;
    if let Some(program) = crate::external::External::of_branch(branch) {
        // "Ask" unless the user chose full access here.
        let chosen = pirc_agent::auto_mode::recorded_approval_mode(branch)
            .filter(|mode| *mode == pirc_agent::auto_mode::ApprovalMode::FullAccess)
            .unwrap_or(pirc_agent::auto_mode::ApprovalMode::ReadOnly);
        return Some(json!({
            "model": { "provider": program.provider(), "id": program.model() },
            "thinkingLevel": "off",
            "approvalMode": chosen.as_str(),
            "defaultApprovalMode": pirc_agent::auto_mode::ApprovalMode::ReadOnly.as_str(),
        }));
    }
    let (model, thinking) =
        pirc_agent::config::session_settings(branch, config.default_model.as_ref(), &config.models);
    let default_mode = pirc_agent::auto_mode::default_approval_mode(&config.features);
    let mode = pirc_agent::auto_mode::recorded_approval_mode(branch).unwrap_or(default_mode);
    Some(json!({
        "model": model.map(|(provider, id)| json!({ "provider": provider, "id": id })),
        "thinkingLevel": thinking,
        "approvalMode": mode.as_str(),
        "defaultApprovalMode": default_mode.as_str(),
    }))
}

/// `deliverBody`: strict, with the lengths and patterns serde cannot check.
fn delivery(body: &Value) -> ApiResult<Delivery> {
    // `.optional()` refuses `null`, which serde would read as `None`.
    if let Value::Object(map) = body
        && ["details", "role", "model", "thinking"]
            .iter()
            .any(|key| map.get(*key).is_some_and(Value::is_null))
    {
        return Err(ApiError::invalid_input());
    }
    let delivery: Delivery = parse(body)?;
    // Only the custom types the Gateway issues itself; provenance such as
    // scheduled runs cannot be minted through this route.
    let role_ok = delivery.role.as_deref().is_none_or(|role| {
        let mut chars = role.chars();
        chars.next().is_some_and(|c| c.is_ascii_lowercase())
            && role.len() <= 40
            && chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_' || c == '-')
    });
    let ok = [
        "scheduled-run",
        "pot-wake",
        "pot-instruction",
        "pot-approval",
    ]
    .contains(&delivery.custom_type.as_str())
        && (1..=100_000).contains(&length(&delivery.content))
        && delivery.upload_ids.len() <= 16
        && (delivery.upload_ids.is_empty() || delivery.custom_type == "pot-wake")
        && role_ok
        && delivery
            .model
            .as_ref()
            .is_none_or(|model| !model.provider.is_empty() && !model.id.is_empty())
        && delivery
            .thinking
            .as_deref()
            .is_none_or(|level| THINKING_LEVELS.contains(&level));
    if !ok {
        return Err(ApiError::invalid_input());
    }
    Ok(delivery)
}

/// The gateway pushes a message into a session. No control lease is
/// needed or taken.
async fn deliver(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    let body = delivery(request.json())?;
    // From a pot's first instruction on, the session is gated and its
    // network confined, before the instruction reaches the agent.
    if body.custom_type == crate::pot_gate::POT_INSTRUCTION {
        crate::pot_gate::record_instruction(&node.db.lock(), &session.id, body.details.as_ref())?;
    }
    let wake = body
        .details
        .as_ref()
        .and_then(|details| details.get("wakeId"))
        .and_then(Value::as_str);
    let handing = wake.map(|wake| node.runners.handing(&session.id, wake));
    node.runners.deliver(&session.id, &body).await?;
    if let Some(handing) = handing {
        handing.accepted();
    }
    Ok(Response::status(202, json!({ "delivered": true })))
}

/// The Gateway asks about a wake whose delivery it has no answer for.
async fn delivery_held(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim(&node, &request)?;
    let held = node.runners.holds(&session.id, param(&request, "wake"));
    Ok(Response::json(json!({ "held": held })))
}

fn hex_id(text: &str, len: usize) -> bool {
    text.len() == len
        && text
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// The gateway recalls a workspace-memory note the assistant found. Only
/// the owner of the session that wrote it may read it; a forgotten note
/// answers without its content.
pub(crate) async fn project_memory(node: Node, request: Request) -> ApiResult<Response> {
    let mut body = object(request.json())?.clone();
    let own = match body.remove("own") {
        Some(own) => serde_json::from_value(own).map_err(|_| ApiError::invalid_input())?,
        None => Default::default(),
    };
    let body =
        serde_json::from_value(Value::Object(body)).map_err(|_| ApiError::invalid_input())?;
    let user = request.user.clone();
    let answer = tokio::task::spawn_blocking(move || {
        crate::workspace_memory::project::handle(&node, &user, own, body)
    })
    .await
    .map_err(|_| ApiError::internal())??;
    Ok(Response::json(answer))
}

pub(crate) async fn recall_workspace_memory(node: Node, request: Request) -> ApiResult<Response> {
    let map = object(request.json())?;
    strict(map, &["ledgerKey", "id"])?;
    let ledger_key = map.get("ledgerKey").and_then(Value::as_str).unwrap_or("");
    let id = map.get("id").and_then(Value::as_str).unwrap_or("");
    if !hex_id(ledger_key, 16) || !hex_id(id, 12) {
        return Err(ApiError::invalid_input());
    }
    use pirc_agent::features::memory::workspace;
    let ledger = workspace::WorkspaceLedger::new(
        node.config
            .workspace_memory_dir
            .to_string_lossy()
            .into_owned(),
        ledger_key.to_owned(),
        String::new(),
    );
    let fold = ledger.fold().map_err(|_| {
        memory_unreadable(ledger_key);
        ApiError::internal()
    })?;
    // A ledger of a repository with memory on records its notes in frames the
    // older reader skips.
    let versioned = pirc_agent::workspace_journal::read(
        &node
            .config
            .workspace_memory_dir
            .join(format!("{ledger_key}.jsonl")),
    )
    .ok()
    .filter(|state| state.control.is_some());
    if let Some(state) = versioned {
        return recall_versioned_note(&node, &state, id, &request.user);
    }
    let mut readable = true;
    if let Some(item) = fold.items.get(id) {
        // Not for an agent, as in the session's own recall.
        if crate::workspace_memory::external(&item.raw) {
            return Err(ApiError::not_found(format!(
                "No workspace memory note {id}"
            )));
        }
        let owner: Option<String> = node
            .db
            .lock()
            .query_row(
                "SELECT owner_user FROM sessions WHERE private_session_path=?1",
                [&item.session_dir],
                |row| row.get(0),
            )
            .ok()
            .flatten();
        readable = owner.as_deref() == Some(request.user.as_str());
    }
    let result = if readable {
        workspace::recall_from_workspace(&fold, id).map_err(|_| {
            memory_unreadable(ledger_key);
            ApiError::internal()
        })?
    } else {
        None
    };
    let Some((text, status)) = result else {
        return Err(ApiError::not_found(format!(
            "No workspace memory note {id}"
        )));
    };
    Ok(Response::json(json!({ "text": text, "status": status })))
}

fn recall_versioned_note(
    node: &Node,
    state: &pirc_agent::workspace_journal::Snapshot,
    id: &str,
    user: &str,
) -> ApiResult<Response> {
    use pirc_agent::features::memory::workspace::{WorkspaceItem, recall_workspace_item};
    let missing = || ApiError::not_found(format!("No workspace memory note {id}"));
    if state.legacy_forgotten.contains(id) {
        return Ok(Response::json(json!({
            "text": format!(
                "Workspace memory item {id} was forgotten at the user's request; its content and sources are no longer available."
            ),
            "status": "forgotten",
        })));
    }
    let item = state
        .items
        .iter()
        .chain(&state.superseded)
        .find(|item| item["id"] == id && !crate::workspace_memory::external(item))
        .and_then(WorkspaceItem::parse)
        .ok_or_else(missing)?;
    let owner: Option<Option<String>> = node
        .db
        .lock()
        .query_row(
            "SELECT owner_user FROM sessions WHERE private_session_path=?1",
            [&item.session_dir],
            |row| row.get(0),
        )
        .optional()?;
    // The Gateway asks only for notes it holds as this user's; a deleted
    // conversation leaves nothing here to check again.
    if owner.is_some_and(|owner| owner.as_deref() != Some(user)) {
        return Err(missing());
    }
    let (text, status) = recall_workspace_item(&item).map_err(|_| ApiError::internal())?;
    Ok(Response::json(json!({ "text": text, "status": status })))
}

/// `commandPayload`: the discriminated union, as zod outputs it (unknown
/// keys dropped), with its limits.
fn command_payload(value: &Value) -> ApiResult<CommandPayload> {
    let map = object(value)?;
    let kind = map
        .get("type")
        .and_then(Value::as_str)
        .ok_or_else(ApiError::invalid_input)?;
    let message = || string(map, "message", false, 1, 1_000_000);
    let upload_ids = || -> ApiResult<Option<Vec<String>>> {
        match map.get("uploadIds") {
            None => Ok(None),
            Some(Value::Array(items)) if items.len() <= 16 => items
                .iter()
                .map(|item| {
                    item.as_str()
                        .filter(|id| !id.is_empty())
                        .map(str::to_owned)
                        .ok_or_else(ApiError::invalid_input)
                })
                .collect::<ApiResult<Vec<_>>>()
                .map(Some),
            Some(_) => Err(ApiError::invalid_input()),
        }
    };
    Ok(match kind {
        "prompt" => CommandPayload::Prompt {
            message: message()?,
            upload_ids: upload_ids()?,
        },
        "steer" => CommandPayload::Steer {
            message: message()?,
            upload_ids: upload_ids()?,
        },
        "follow_up" => CommandPayload::FollowUp {
            message: message()?,
            upload_ids: upload_ids()?,
        },
        "edit_message" => CommandPayload::EditMessage {
            entry_id: string(map, "entryId", false, 1, 200)?,
            message: message()?,
        },
        "switch_branch" => CommandPayload::SwitchBranch {
            entry_id: string(map, "entryId", false, 1, 200)?,
        },
        "stop" => CommandPayload::Stop,
        "stop_transition" => {
            let operation_id = string(map, "operationId", false, 1, 200)?;
            let plan_hash = string(map, "planHash", false, 64, 64)?;
            if !hex_id(&plan_hash, 64) {
                return Err(ApiError::invalid_input());
            }
            CommandPayload::StopTransition {
                operation_id,
                plan_hash,
            }
        }
        "clear_queue" => CommandPayload::ClearQueue,
        "send_now" => CommandPayload::SendNow {
            queue: enumerated(map, "queue", &["steering", "followUp"])?,
            index: integer(map, "index", 0)? as u64,
            message: message()?,
        },
        "remove_queued" => CommandPayload::RemoveQueued {
            queue: enumerated(map, "queue", &["steering", "followUp", "notSent"])?,
            index: integer(map, "index", 0)? as u64,
            message: message()?,
        },
        "set_model" => CommandPayload::SetModel {
            provider: string(map, "provider", false, 1, usize::MAX)?,
            model_id: string(map, "modelId", false, 1, usize::MAX)?,
        },
        "set_thinking" => CommandPayload::SetThinking {
            level: enumerated(map, "level", &THINKING_LEVELS)?,
        },
        "set_approval_mode" => CommandPayload::SetApprovalMode {
            mode: enumerated(map, "mode", &["read-only", "auto", "full-access"])?,
        },
        _ => return Err(ApiError::invalid_input()),
    })
}

/// `{clientId, generation}` of a held control lease.
fn held_lease(map: &Map<String, Value>) -> ApiResult<(String, i64)> {
    Ok((
        string(map, "clientId", false, 1, usize::MAX)?,
        integer(map, "generation", 1)?,
    ))
}

/// An update's drain limit passed (M10 6a, "stop at the next tool
/// boundary"): the run ends once its running tool call does. Host
/// commands are left alone; the update waits for them as for any run.
async fn stop_at_tool_boundary(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim(&node, &request)?;
    let stopping = node.runners.stop_at_tool_boundary(&session.id).await?;
    Ok(Response::json(json!({ "stopping": stopping })))
}

async fn command(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim(&node, &request)?;
    let map = object(request.json())?;
    let command_id = string(map, "commandId", false, 1, 200)?;
    let payload = command_payload(map.get("payload").unwrap_or(&Value::Null))?;
    // Any of the owner's clients may Stop without control (M4 step 13).
    let plain_stop = matches!(payload, CommandPayload::Stop);
    let (client_id, generation) = if plain_stop {
        (string(map, "clientId", false, 1, usize::MAX)?, 0)
    } else {
        held_lease(map)?
    };
    // Stopping is the only action allowed after a mode is removed.
    if !matches!(
        payload,
        CommandPayload::Stop | CommandPayload::StopTransition { .. }
    ) {
        crate::session_creation::admission::require_generic(&node.db.lock(), &session.id)?;
        node.session_mode(&session.id)?;
    }
    let is_stop = matches!(
        payload,
        CommandPayload::Stop | CommandPayload::StopTransition { .. }
    );
    // Every command except Stop names the environment the Gateway admitted it in.
    if !is_stop && !map.get("commandEnvironment").is_some_and(Value::is_object) {
        return Err(ApiError::invalid_input());
    }
    let stored = serde_json::to_value(&payload).unwrap_or_default();
    let (row, duplicate, initial_stop) = {
        let mut db = node.db.lock();
        let tx = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        if !plain_stop {
            tx.validate_lease(&session.id, &client_id, generation)?;
        }
        let (row, duplicate) =
            tx.receive_command(&command_id, &session.id, &payload_hash(&stored), &stored)?;
        crate::command_environment::record(
            &tx,
            &command_id,
            if is_stop {
                None
            } else {
                map.get("commandEnvironment")
            },
            duplicate,
        )?;
        if !duplicate
            && let CommandPayload::StopTransition {
                operation_id,
                plan_hash,
            } = &payload
        {
            crate::execution_fences::stop_command::check(
                &tx,
                &request.user,
                &session.id,
                operation_id,
                plan_hash,
            )?;
        }
        let initial_stop = !duplicate
            && matches!(payload, CommandPayload::Stop)
            && crate::session_creation::admission::request_stop(&tx, &session.id, &request.user)?;
        tx.commit()?;
        (row, duplicate, initial_stop)
    };
    if duplicate {
        return Ok(Response::json(json!({ "command": row, "duplicate": true })));
    }
    if let CommandPayload::StopTransition {
        operation_id,
        plan_hash,
    } = payload
    {
        crate::execution_fences::stop_command::dispatch(
            &node,
            &request.user,
            &session.id,
            &command_id,
            &operation_id,
            &plan_hash,
            (&client_id, generation),
        )
        .await?;
        let command = node.db.lock().get_command(&command_id)?;
        let status = if command.status == crate::store::CommandStatus::Accepted {
            202
        } else {
            503
        };
        return Ok(Response::status(
            status,
            json!({"command":command,"duplicate":false}),
        ));
    }
    if initial_stop && node.runners.get(&session.id).is_none_or(|r| !r.alive()) {
        // A missing runner does not prove its approved host work settled. Join
        // the independent supervisor before confirming the initial Stop receipt.
        if let Err(error) = node.runners.stop_session(&session.id).await {
            node.db.lock().update_command(
                &command_id,
                crate::store::CommandStatus::OutcomeUnknown,
                None,
                Some(&error.message),
            )?;
            return Err(error);
        }
        let db = node.db.lock();
        db.update_command(
            &command_id,
            crate::store::CommandStatus::Accepted,
            Some(&json!({"success":true,"data":{"cleared":0}})),
            None,
        )?;
        crate::session_creation::admission::confirm_stop(&db, &session.id)?;
        return Ok(Response::status(
            202,
            json!({"command":db.get_command(&command_id)?,"duplicate":false,"initialAdmission":crate::session_creation::admission::stop_receipt(&db,&session.id,&request.user)?}),
        ));
    }
    node.runners
        .dispatch(
            &session.id,
            &command_id,
            &payload,
            &request.user,
            (&client_id, generation),
        )
        .await?;
    let command = node.db.lock().get_command(&command_id)?;
    if initial_stop && command.status == crate::store::CommandStatus::Accepted {
        crate::session_creation::admission::confirm_stop(&node.db.lock(), &session.id)?;
    }
    let status = if command.status == crate::store::CommandStatus::Accepted {
        202
    } else {
        503
    };
    let mut body = json!({ "command": command, "duplicate": false });
    if initial_stop {
        body["initialAdmission"] = crate::session_creation::admission::stop_receipt(
            &node.db.lock(),
            &session.id,
            &request.user,
        )?;
    }
    Ok(Response::status(status, body))
}

async fn control(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim(&node, &request)?;
    let lease = node.db.lock().get_lease(&session.id)?;
    Ok(Response::json(json!({ "lease": lease })))
}

async fn acquire(node: Node, request: Request) -> ApiResult<Response> {
    // Control is separate from execution: keep Stop/reconciliation reachable.
    let session = claim(&node, &request)?;
    node.session_mode_for_control(&session.id)?;
    let map = object(request.json())?;
    let client_id = string(map, "clientId", false, 1, 200)?;
    if map.contains_key("generation") {
        integer(map, "generation", 0)?;
    }
    let force = optional_bool(map, "force")?.unwrap_or(false);
    let lease =
        node.db
            .lock()
            .acquire_lease(&session.id, &client_id, force, node.config.lease_ttl_ms)?;
    Ok(leased(&node, &lease))
}

/// A lease just granted or renewed, with how long it lasts for a Gateway whose
/// clock differs from this Node's.
fn leased(node: &Node, lease: &crate::store::Lease) -> Response {
    let mut body = json!({ "lease": lease });
    body["lease"]["expiresInMs"] = json!(node.config.lease_ttl_ms);
    Response::json(body)
}

/// `heldLeaseBody`: `leaseBody` with a positive generation.
fn held_lease_body(body: &Value) -> ApiResult<(String, i64)> {
    let map = object(body)?;
    let client_id = string(map, "clientId", false, 1, 200)?;
    let generation = integer(map, "generation", 1)?;
    optional_bool(map, "force")?;
    Ok((client_id, generation))
}

async fn heartbeat(node: Node, request: Request) -> ApiResult<Response> {
    // Control is separate from execution: keep Stop/reconciliation reachable.
    let session = claim(&node, &request)?;
    node.session_mode_for_control(&session.id)?;
    let (client_id, generation) = held_lease_body(request.json())?;
    let lease = node.db.lock().heartbeat_lease(
        &session.id,
        &client_id,
        generation,
        node.config.lease_ttl_ms,
    )?;
    Ok(leased(&node, &lease))
}

async fn release(node: Node, request: Request) -> ApiResult<Response> {
    // Control is separate from execution: keep Stop/reconciliation reachable.
    let session = claim(&node, &request)?;
    node.session_mode_for_control(&session.id)?;
    let (client_id, generation) = held_lease_body(request.json())?;
    node.db
        .lock()
        .release_lease(&session.id, &client_id, generation)?;
    Ok(Response::empty(204))
}

/// The Gateway revoked one of the user's paired devices: end the terminals
/// it opened in the user's sessions (and refuse it new ones), and release
/// the leases its clients held. Leases that changed since are left alone;
/// repeating the call is harmless.
async fn revoke_device(node: Node, request: Request) -> ApiResult<Response> {
    let body = request.json();
    let device = body
        .get("deviceId")
        .and_then(Value::as_str)
        .filter(|device| (1..=200).contains(&device.len()))
        .ok_or_else(ApiError::invalid_input)?
        .to_owned();
    let mut leases = Vec::new();
    for lease in body
        .get("leases")
        .and_then(Value::as_array)
        .filter(|leases| leases.len() <= 1000)
        .ok_or_else(ApiError::invalid_input)?
    {
        let (Some(session), Some(client), Some(generation)) = (
            lease.get("sessionId").and_then(Value::as_str),
            lease.get("clientId").and_then(Value::as_str),
            lease.get("generation").and_then(Value::as_i64),
        ) else {
            return Err(ApiError::invalid_input());
        };
        leases.push((session.to_owned(), client.to_owned(), generation));
    }
    let user = request.user.clone();
    let owns = |session: &str| {
        node.db
            .lock()
            .get_session(session)
            .is_ok_and(|row| row.owner_user.as_deref() == Some(user.as_str()))
    };
    // The leases go even when a shell's end is not confirmed.
    let ended = node.terminals.end_device(&device, owns).await;
    for (session, client, generation) in leases {
        let db = node.db.lock();
        if db.claim_session(&session, &request.user, false).is_ok() {
            db.execute(
                "DELETE FROM leases WHERE session_id=?1 AND client_id=?2 AND generation=?3",
                rusqlite::params![session, client, generation],
            )?;
        }
    }
    ended?;
    Ok(Response::json(json!({ "ok": true })))
}

/// `answerBody.answer`: the first branch of the union that fits, as zod
/// outputs it.
fn interaction_answer(value: &Value) -> ApiResult<Map<String, Value>> {
    let map = object(value)?;
    let mut answer = Map::new();
    if map.get("cancelled") == Some(&Value::Bool(true)) {
        answer.insert("cancelled".into(), Value::Bool(true));
        return Ok(answer);
    }
    if let Some(Value::String(text)) = map.get("value") {
        let values = match map.get("values") {
            None => None,
            Some(Value::Array(items))
                if items.len() <= 64 && items.iter().all(Value::is_string) =>
            {
                Some(Value::Array(items.clone()))
            }
            Some(_) => None,
        };
        // A bad `values` fails this branch; the next may still fit.
        if values.is_some() || !map.contains_key("values") {
            answer.insert("value".into(), Value::String(text.clone()));
            if let Some(values) = values {
                answer.insert("values".into(), values);
            }
            return Ok(answer);
        }
    }
    if let Some(Value::Bool(confirmed)) = map.get("confirmed") {
        answer.insert("confirmed".into(), Value::Bool(*confirmed));
        return Ok(answer);
    }
    Err(ApiError::invalid_input())
}

/// One interaction of the session, as the Gateway's compact state reads it;
/// a pending one past its expiry reads as expired.
async fn interaction_route(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim(&node, &request)?;
    let mut row = node
        .db
        .lock()
        .get_interaction(param(&request, "interactionId"))?;
    if row.session_id != session.id {
        return Err(ApiError::not_found("Interaction not found"));
    }
    if row.status == crate::store::InteractionStatus::Pending
        && row.expires_at <= crate::util::now_ms()
    {
        row.status = crate::store::InteractionStatus::Expired;
        row.resolved_at = Some(row.expires_at);
        row.expires_in_ms = None;
    }
    Ok(Response::json(json!({ "interaction": row })))
}

/// Any of the owner's clients may answer, without control: the first answer
/// is kept and names its client; a later one is refused as no longer
/// answerable (plans/roadmap.md M4 step 13).
async fn answer(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    let interaction_id = param(&request, "interactionId").to_owned();
    let map = object(request.json())?;
    let client_id = string(map, "clientId", false, 1, 200)?;
    let answer = interaction_answer(map.get("answer").unwrap_or(&Value::Null))?;
    answer_interaction(&node, &session, &interaction_id, answer, Some(&client_id)).await
}

async fn answer_interaction(
    node: &Node,
    session: &SessionRow,
    interaction_id: &str,
    answer: Map<String, Value>,
    answered_by: Option<&str>,
) -> ApiResult<Response> {
    let active = node
        .runners
        .get(&session.id)
        .filter(|active| active.epoch() == session.runner_epoch)
        .ok_or_else(|| {
            ApiError::new(
                409,
                "stale_interaction",
                "Interaction belongs to an inactive runner",
            )
        })?;
    let epoch = active.epoch();
    let interaction = node.db.lock().claim_interaction(
        interaction_id,
        &session.id,
        epoch,
        &Value::Object(answer.clone()),
        answered_by,
    )?;
    // Publishes `interaction_answered` before the answer goes on.
    node.runners
        .answer(
            &session.id,
            epoch,
            &interaction.rpc_id,
            &interaction.id,
            &answer,
            &interaction,
        )
        .await?;
    Ok(Response::json(
        json!({ "interactionId": interaction.id, "status": "answered" }),
    ))
}

/// The image type of `bytes` by its signature (`sniffImage`).
pub(crate) fn sniff_image(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(&[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) {
        Some("image/png")
    } else if bytes.starts_with(&[0xff, 0xd8, 0xff]) {
        Some("image/jpeg")
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        Some("image/gif")
    } else if bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        Some("image/webp")
    } else {
        None
    }
}

/// Shared by uploads, first-send transfers and files that come in pieces.
/// `head` has the first bytes of a file of `size` bytes. A picture over
/// `picture_max` is larger than a model takes: the agent gets it as a file.
pub(crate) fn classify_upload(
    head: &[u8],
    size: u64,
    picture_max: usize,
    declared: &str,
    filename: Option<&str>,
) -> ApiResult<(String, UploadKind, Option<String>)> {
    let sniffed = sniff_image(head);
    Ok(match sniffed {
        Some(sniffed) if size <= picture_max as u64 || filename.is_none() => {
            if !declared.is_empty() && declared != "application/octet-stream" && declared != sniffed
            {
                return Err(ApiError::bad_request(
                    "Declared Content-Type does not match image content",
                ));
            }
            (sniffed.to_owned(), UploadKind::Image, None)
        }
        _ => {
            let Some(filename) = filename else {
                return Err(ApiError::bad_request(
                    "filename is required for non-image uploads",
                ));
            };
            let base = filename
                .split('/')
                .rfind(|part| !part.is_empty())
                .unwrap_or_default();
            let cleaned = chat::js_trim(base);
            if cleaned.is_empty() {
                return Err(ApiError::bad_request("filename is invalid"));
            }
            let mime = match (sniffed, declared) {
                (Some(sniffed), _) => sniffed.to_owned(),
                (None, "") => "application/octet-stream".to_owned(),
                (None, declared) => declared.to_owned(),
            };
            (mime, UploadKind::File, Some(cleaned.to_owned()))
        }
    })
}

/// Images and generic files are stored on the node that runs the
/// session's agent.
async fn upload(node: Node, request: Request) -> ApiResult<Response> {
    let session = claim_mutable(&node, &request)?;
    let Body::Raw {
        bytes,
        content_type,
    } = &request.body
    else {
        return Err(ApiError::bad_request("Upload body must be raw bytes"));
    };
    if bytes.is_empty() || bytes.len() > node.config.upload_max_bytes {
        return Err(ApiError::new(
            413,
            "payload_too_large",
            "Upload exceeds configured limit",
        ));
    }
    let query = request.query_object();
    let query = object(&query)?;
    let filename = optional_string(query, "filename", true, 1, 255)?;
    // `headers['content-type'].split(';', 1)[0]`, untrimmed.
    let declared = content_type.split(';').next().unwrap_or_default();
    let (mime_type, kind, filename) = classify_upload(
        bytes,
        bytes.len() as u64,
        node.config.upload_max_bytes,
        declared,
        filename.as_deref(),
    )?;
    let upload = UploadRow {
        id: prefix_uuid("upload"),
        owner_user: request.user.clone(),
        mime_type,
        byte_size: bytes.len() as i64,
        storage_name: format!("{}.bin", hex(&random_bytes::<24>())),
        sha256: sha256_hex(bytes),
        kind,
        filename,
        workspace_id: Some(session.workspace_id.clone()),
        session_id: Some(session.id.clone()),
    };
    let file = node.config.uploads_dir.join(&upload.storage_name);
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&file)
        .and_then(|mut out| out.write_all(bytes))
        .map_err(|error| io_failure("writing", &file, error))?;
    {
        // The chat (or its project) may have been fenced for deletion while
        // the bytes were written: keep nothing then.
        let db = node.db.lock();
        if let Err(error) = db
            .require_session_available(&session.id)
            .and_then(|()| db.session_workspace(&session).map(drop))
            .and_then(|()| db.create_upload(&upload))
        {
            let _ = std::fs::remove_file(&file);
            return Err(error);
        }
    }
    created(json!({ "upload": {
        "id": upload.id,
        "mimeType": upload.mime_type,
        "byteSize": upload.byte_size,
        "kind": upload.kind,
        "filename": upload.filename,
    } }))
}

/// `applySessionName` (`session-name.ts`): persist a name the agent
/// reported or the user chose and publish `session_renamed`; a generated
/// (`auto`) title never replaces a user's name. Used by the runner
/// (`session_name_changed`) and the rename route.
pub fn apply_session_name(
    node: &Node,
    session_id: &str,
    epoch: i64,
    data: &Value,
) -> ApiResult<()> {
    let name = data["name"]
        .as_str()
        .map(|name| head16(chat::js_trim(name), 200))
        .unwrap_or_default();
    if name.is_empty() {
        return Ok(());
    }
    let auto = data["source"] == "auto";
    {
        let db = node.db.lock();
        if auto {
            if !db.auto_rename_session(session_id, name)? {
                return Ok(());
            }
        } else {
            let session = db.get_session(session_id)?;
            if session.name == name && session.name_source == NameSource::User {
                return Ok(());
            }
            db.rename_session(session_id, name)?;
        }
    }
    node.events.publish(
        session_id,
        epoch,
        "session_renamed",
        json!({ "name": name, "source": if auto { "auto" } else { "user" } }),
    );
    Ok(())
}

#[cfg(test)]
pub(crate) mod tests;
