//! The browser API's REST routes (`apps/gateway/src/daemon/app.ts`,
//! "browser API"): nodes, workspaces, sessions, control leases, commands,
//! interactions, uploads and the relayed side panel.
//!
//! Request bodies are checked like the TS zod schemas: unknown keys are
//! dropped unless the schema passed them through, and any mismatch is a 400
//! `invalid_input` before the route does anything else.

use axum::extract::{Extension, Path, Query, State};
use axum::http::{HeaderMap, StatusCode, Uri, header};
use axum::response::{IntoResponse, Response};
use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use pirc_protocol::{
    HttpMethod, NodeHttpRequest, NodeHttpResponse, RegisteredWorkspace, SNAPSHOT_CHUNK_QUERY,
};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};

use crate::app::{AppState, Claimed, ReqBody, forward, query_map};
use crate::auth::Identity;
use crate::db::{CapabilitiesPatch, DeletionStatus, Lease, Store, atomic};
use crate::error::{ApiError, ApiResult, json_response};
use crate::http::{Body, no_content, ok};
use crate::node_events::run_name;
use crate::util::{now_ms, present};

/// A route's failure: an error, or a node's reply passed through as it is.
pub enum Fail {
    Api(ApiError),
    Reply(Box<Response>),
}

impl From<ApiError> for Fail {
    fn from(error: ApiError) -> Self {
        Self::Api(error)
    }
}

impl IntoResponse for Fail {
    fn into_response(self) -> Response {
        match self {
            Self::Api(error) => error.into_response(),
            Self::Reply(response) => *response,
        }
    }
}

pub type Handled = Result<Response, Fail>;

pub(crate) fn status(response: Response, code: u16) -> Response {
    let mut response = response;
    *response.status_mut() = StatusCode::from_u16(code).unwrap_or(StatusCode::OK);
    response
}

fn created(body: Value) -> Response {
    json_response(201, &body)
}

/// The node's own URL of a session (`/api/sessions/<piSessionId><rest>`).
pub(crate) fn node_url(claimed: &Claimed, rest: &str) -> String {
    format!(
        "/api/sessions/{}{rest}",
        urlencoding_component(&claimed.pi_session_id)
    )
}

/// `encodeURIComponent`.
pub fn urlencoding_component(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"-_.!~*'()".contains(&byte) {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

fn expect_ok_body(response: NodeHttpResponse) -> Result<Value, Fail> {
    if response.status >= 400 {
        return Err(Fail::Reply(Box::new(forward(response))));
    }
    Ok(response
        .body
        .filter(|body| !body.is_null())
        .unwrap_or_else(|| json!({})))
}

/// Relay and require success; a failure is passed through unchanged.
async fn expect_ok(
    app: &AppState,
    node_id: &str,
    identity: &Identity,
    method: HttpMethod,
    url: String,
    payload: Option<Value>,
) -> Result<Value, Fail> {
    let response = app.relay(node_id, identity, method, url, payload).await?;
    expect_ok_body(response)
}

/// The same for the Gateway's opted-in session snapshot read, whose answer
/// may arrive as bounded chunks.
async fn expect_ok_snapshot(
    app: &AppState,
    node_id: &str,
    identity: &Identity,
    url: String,
) -> Result<Value, Fail> {
    let response = app.relay_snapshot(node_id, identity, url).await?;
    expect_ok_body(response)
}

/// `z.string().trim().min(1).max(n)`: the trimmed text.
fn trimmed(text: &str, max: usize) -> Result<String, ApiError> {
    let text = text.trim_matches(pirc_config::text::is_space);
    let length = text.encode_utf16().count();
    if length == 0 || length > max {
        return Err(ApiError::invalid_input());
    }
    Ok(text.to_owned())
}

fn length_within(text: &str, min: usize, max: usize) -> Result<(), ApiError> {
    let length = text.encode_utf16().count();
    if length < min || length > max {
        return Err(ApiError::invalid_input());
    }
    Ok(())
}

// ---- nodes and the assistant's node -----------------------------------------

pub async fn health(State(app): State<AppState>) -> Response {
    ok(json!({ "ok": true, "version": 2, "nodes": app.nodes.count() }))
}

/// `GET /api/nodes`: the connected nodes, each listed whole with
/// `online: true`. With `?includeOffline=1` (P77) it also lists, after them,
/// every node that registered since the Gateway started, is not connected now
/// and still has a configured token, with `online: false` and only what stays
/// true of it: `id`, `role`, `machine` (when it sent one) and `lastSeenAt`.
/// It has no `modes`, `workspaces`, `connectedAt` or other fields: nothing is
/// routed to it. A Gateway restart forgets the offline ones until they
/// reconnect. Without the parameter an older client sees what it always saw.
/// Any other value of `includeOffline`, or a repeated parameter, is refused
/// with `400 invalid_input`, as `sessionId` of `/api/models` is.
pub async fn list_nodes(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    uri: Uri,
) -> Handled {
    let include_offline = match query_map(&uri).get("includeOffline").map(Vec::as_slice) {
        None => false,
        Some([value]) if value == "1" => true,
        Some(_) => return Err(ApiError::invalid_input().into()),
    };
    let mut nodes = json!(app.nodes.list());
    if let Some(nodes) = nodes.as_array_mut() {
        for node in nodes.iter_mut() {
            let node_id = node["id"].as_str().unwrap_or_default().to_owned();
            node["online"] = json!(true);
            if app.nodes.duplicate_refused(&node_id) {
                node["duplicateRefused"] = json!(true);
            }
            if let Some(workspaces) = node["workspaces"].as_array_mut() {
                workspaces.retain(|workspace| {
                    let Some(local_id) = workspace["id"].as_str() else {
                        return false;
                    };
                    if crate::workspace_removal::completed(
                        &app.db.lock(),
                        &format!("{node_id}:{local_id}"),
                    )
                    .unwrap_or(true)
                    {
                        return false;
                    }
                    if workspace["checkpointPrivate"].as_bool() != Some(true) {
                        return true;
                    }
                    let Some(local_id) = workspace["id"].as_str() else {
                        return false;
                    };
                    app.db
                        .lock()
                        .checkpoint_workspace_visible_to_user(
                            &format!("{node_id}:{local_id}"),
                            &identity.user,
                        )
                        .unwrap_or(false)
                });
                for workspace in workspaces {
                    let mode = workspace["mode"]
                        .as_str()
                        .and_then(|id| pirc_protocol::ModeId::new(id).ok())
                        .and_then(|id| app.mode(&id));
                    workspace["available"] = json!(mode.is_some());
                }
            }
        }
        if include_offline {
            let offline = app
                .nodes
                .offline_list(|id| app.config.node_tokens.contains_key(id));
            nodes.extend(offline.iter().map(|node| json!(node)));
        }
        let waiting = crate::workspace_removal::waiting_by_host(&app.db.lock(), &identity.user)?;
        for node in nodes.iter_mut() {
            if let Some(count) = node["id"].as_str().and_then(|id| waiting.get(id)) {
                node["waitingRemovals"] = json!(count);
            }
        }
    }
    Ok(ok(json!({ "nodes": nodes })))
}

pub async fn assistant_node(State(app): State<AppState>) -> Handled {
    let node_id = app.db.lock().assistant_node()?;
    let online = node_id.as_deref().is_some_and(|id| {
        app.nodes
            .get(id)
            .is_some_and(|node| node.role == pirc_protocol::NodeRole::Chat)
    });
    Ok(ok(json!({ "nodeId": node_id, "online": online })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct NodeIdBody {
    node_id: String,
}

pub async fn release_assistant_node(
    State(app): State<AppState>,
    ReqBody(body): ReqBody,
) -> Handled {
    let NodeIdBody { node_id } = body.parse()?;
    length_within(&node_id, 1, usize::MAX)?;
    if !app.db.lock().release_assistant_node(&node_id)? {
        return Err(ApiError::new(
            409,
            "binding_changed",
            "Chat node binding changed; refresh before releasing",
        )
        .into());
    }
    app.nodes
        .disconnect(&app, &node_id, "chat node binding released");
    app.directory_changed();
    Ok(ok(json!({ "nodeId": null, "online": false })))
}

// ---- workspaces ---------------------------------------------------------------

pub async fn list_modes(State(app): State<AppState>) -> Response {
    json_response(200, &json!({"modes":app.public_modes()}))
}

fn public_workspace(app: &AppState, workspace: &crate::db::Workspace) -> Value {
    let mode = app.mode(&workspace.mode);
    let mut value = json!(workspace);
    value["available"] = json!(mode.is_some());
    if let Some(mode) = mode {
        value["kind"] = json!(match mode.workdir {
            pirc_protocol::mode::Workdir::PerSession => "chat",
            _ => "directory",
        });
    }
    if crate::standalone_work::is(workspace) {
        value["standalone"] = json!(true);
    }
    value
}

pub async fn list_workspaces(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> Handled {
    let conn = app.db.lock();
    let mut workspaces: Vec<Value> = conn
        .list_workspaces_for_user(&identity.user)?
        .into_iter()
        .filter(|workspace| workspace.id.contains(':'))
        // The pots' workspace holds the pots' own sessions, never the user's.
        .filter(|workspace| !app.mode(&workspace.mode).is_some_and(|mode| mode.pot))
        .map(|workspace| public_workspace(&app, &workspace))
        .collect();
    // A project whose deletion did not finish stays listed, for its owner to finish it.
    for workspace in conn.deleting_workspaces()? {
        if !conn.checkpoint_workspace_visible_to_user(&workspace.id, &identity.user)? {
            continue;
        }
        let owner = conn
            .workspace_deletion(&workspace.id)?
            .map(|d| d.owner_user);
        if owner.as_deref() == Some(identity.user.as_str()) {
            let mut item = public_workspace(&app, &workspace);
            item["deleting"] = json!(true);
            workspaces.push(item);
        }
    }
    Ok(ok(json!({ "workspaces": workspaces })))
}

/// Checkpoint workspaces are private, including before their owner has been
/// learned from an explicit continuation response.
pub fn require_workspace_visible(
    app: &AppState,
    identity: &Identity,
    workspace_id: &str,
) -> Result<(), ApiError> {
    if app
        .db
        .lock()
        .checkpoint_workspace_visible_to_user(workspace_id, &identity.user)?
    {
        Ok(())
    } else {
        Err(ApiError::not_found("Workspace not found"))
    }
}

pub async fn get_capabilities(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(workspace_id): Path<String>,
) -> Handled {
    require_workspace_visible(&app, &identity, &workspace_id)?;
    let capabilities = app.db.lock().get_workspace_capabilities(&workspace_id)?;
    Ok(ok(json!({ "capabilities": capabilities })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CapabilitiesBody {
    capabilities: CapabilitiesPatch,
}

pub async fn patch_capabilities(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(workspace_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let CapabilitiesBody { capabilities } = body.parse()?;
    require_workspace_visible(&app, &identity, &workspace_id)?;
    let capabilities = app
        .db
        .lock()
        .patch_workspace_capabilities(&workspace_id, &capabilities)?;
    app.directory_changed();
    Ok(ok(json!({ "capabilities": capabilities })))
}

/// A workspace resource the node keeps and the gateway relays.
#[derive(Clone, Copy)]
enum NodeResource {
    ProjectConfig,
}

impl NodeResource {
    fn refusal(self) -> &'static str {
        match self {
            Self::ProjectConfig => "Only directory workspaces have a project config",
        }
    }
}

/// The node and node-local URL of a workspace's `rest`.
fn workspace_on_node(
    app: &AppState,
    identity: &Identity,
    workspace_id: &str,
    resource: NodeResource,
    rest: &str,
) -> Result<(String, String), ApiError> {
    require_workspace_visible(app, identity, workspace_id)?;
    let workspace = app.db.lock().get_workspace(workspace_id)?;
    let local = match workspace.local_id() {
        Some(local)
            if app
                .mode(&workspace.mode)
                .is_some_and(|mode| match resource {
                    NodeResource::ProjectConfig => mode.project_config,
                }) =>
        {
            local.to_owned()
        }
        _ => {
            return Err(ApiError::new(400, "invalid_input", resource.refusal()));
        }
    };
    if app.nodes.get(&workspace.host_id).is_none() {
        return Err(ApiError::new(
            503,
            "node_offline",
            format!("{} is offline", workspace.host_id),
        ));
    }
    Ok((
        workspace.host_id,
        format!("/api/workspaces/{}{rest}", urlencoding_component(&local)),
    ))
}

pub async fn project_config(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(workspace_id): Path<String>,
) -> Handled {
    let (node_id, url) = workspace_on_node(
        &app,
        &identity,
        &workspace_id,
        NodeResource::ProjectConfig,
        "/project-config",
    )?;
    Ok(forward(
        app.relay(&node_id, &identity, HttpMethod::Get, url, None)
            .await?,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TrustBody {
    trusted: bool,
    #[serde(default, deserialize_with = "present")]
    hash: Option<String>,
}

pub async fn project_trust(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(workspace_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let (node_id, url) = workspace_on_node(
        &app,
        &identity,
        &workspace_id,
        NodeResource::ProjectConfig,
        "/project-trust",
    )?;
    let trust: TrustBody = body.parse()?;
    let payload = match (trust.trusted, trust.hash) {
        (true, Some(hash))
            if hash.len() == 64
                && hash
                    .bytes()
                    .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)) =>
        {
            json!({ "trusted": true, "hash": hash })
        }
        (false, None) => json!({ "trusted": false }),
        _ => return Err(ApiError::invalid_input().into()),
    };
    Ok(forward(
        app.relay(&node_id, &identity, HttpMethod::Post, url, Some(payload))
            .await?,
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CreateWorkspace {
    node_id: String,
    #[serde(default, deserialize_with = "present")]
    kind: Option<String>,
    #[serde(default)]
    mode: Option<pirc_protocol::mode::ModeId>,
    #[serde(default, deserialize_with = "present")]
    path: Option<String>,
    /// Instead of a path: the node makes a folder for the project (P90).
    #[serde(default)]
    create_folder: bool,
    display_name: String,
}

pub async fn create_workspace(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> Handled {
    let input: CreateWorkspace = body.parse()?;
    if !pirc_config::valid_node_id(&input.node_id) {
        return Err(ApiError::invalid_input().into());
    }
    let display_name = trimmed(&input.display_name, 200)?;
    let node = app
        .nodes
        .get(&input.node_id)
        .ok_or_else(|| ApiError::new(503, "node_offline", "Node is offline"))?;
    if let (Some(mode), Some(kind)) = (&input.mode, &input.kind)
        && mode.as_str() != kind
    {
        return Err(ApiError::invalid_input().into());
    }
    if (input.mode.is_none()
        && input.kind.is_none()
        && input.path.is_none()
        && !input.create_folder)
        || (input.create_folder && input.path.is_some())
    {
        return Err(ApiError::invalid_input().into());
    }
    // Legacy path-only creation remains a directory request on either role.
    let mode_id = input.mode.unwrap_or(
        pirc_protocol::mode::ModeId::new(input.kind.as_deref().unwrap_or("directory"))
            .map_err(|_| ApiError::invalid_input())?,
    );
    if !node.modes.contains(&mode_id) {
        return Err(ApiError::new(403, "forbidden", "Mode is not accepted by this node").into());
    }
    let mode = app.mode(&mode_id).ok_or_else(|| {
        ApiError::new(
            409,
            "mode_unavailable",
            "Requested workspace mode is unavailable",
        )
    })?;
    let payload = match mode.workdir {
        pirc_protocol::mode::Workdir::PerSession if input.create_folder => {
            return Err(ApiError::invalid_input().into());
        }
        pirc_protocol::mode::Workdir::PerSession => {
            json!({"mode":mode_id, "displayName":display_name})
        }
        _ if input.create_folder => {
            json!({"mode":mode_id, "displayName":display_name, "createFolder":true})
        }
        _ => {
            json!({"mode":mode_id, "path":trimmed(input.path.as_deref().ok_or_else(ApiError::invalid_input)?,4096)?, "displayName":display_name, "restoreExisting":true})
        }
    };
    let node_id = input.node_id;
    if app.nodes.get(&node_id).is_none() {
        return Err(ApiError::new(503, "node_offline", "Node is offline").into());
    }
    let _host = app.removals.hold(&node_id).await;
    // Before the answer: a host's own command may have archived one that is
    // still listed here, and adding its folder brings it back.
    let counted: Vec<String> = app
        .nodes
        .get(&node_id)
        .map(|node| node.workspaces.into_iter().map(|it| it.id).collect())
        .unwrap_or_default();
    let remote = expect_ok(
        &app,
        &node_id,
        &identity,
        HttpMethod::Post,
        "/api/workspaces".into(),
        Some(payload),
    )
    .await?;
    let mut workspace: RegisteredWorkspace = serde_json::from_value(remote["workspace"].clone())
        .map_err(|_| ApiError::new(502, "node_error", "Node answered an invalid workspace"))?;
    if !mode.repository {
        workspace.repo = None;
    }
    crate::nodes::sanitize_ledger_key(&mut workspace);
    let mut raw = remote["workspace"].clone();
    if !mode.repository
        && let Some(object) = raw.as_object_mut()
    {
        object.remove("repo");
    }
    if workspace.repo.is_some() {
        crate::nodes::sanitize_repo(&mut workspace);
        if workspace.repo.is_none()
            && let Some(object) = raw.as_object_mut()
        {
            object.remove("repo");
        }
    }
    // A lost acknowledgement is reconciled when the node registers again.
    if workspace.mode != mode_id {
        return Err(ApiError::new(
            502,
            "node_error",
            "Node answered a different workspace mode",
        )
        .into());
    }
    let mode = workspace.mode.clone();
    {
        let conn = app.db.lock();
        let id = format!("{node_id}:{}", workspace.id);
        if conn.find_workspace(&id)?.is_some()
            && counted.contains(&workspace.id)
            && !crate::workspace_removal::removed(&conn, &id)?
        {
            return Err(ApiError::new(
                409,
                "conflict",
                "Workspace ID or path is already registered",
            )
            .into());
        }
        atomic(&conn, |conn| {
            crate::workspace_removal::restore(conn, &id, &identity.user).inspect_err(|error| {
                if error.status == 403 {
                    crate::workspace_removal::put_away(&app, &id);
                }
            })?;
            conn.sync_remote_workspaces(
                &node_id,
                &[(workspace.id.clone(), workspace.display_name.clone(), mode)],
            )?;
            conn.set_workspace_repos(&node_id, &[(workspace.id.clone(), workspace.repo.clone())])
        })?;
    }
    let local_id = workspace.id.clone();
    app.nodes.add_workspace(&node_id, workspace, raw)?;
    app.directory_changed();
    app.sessions_changed(Some(&identity.user));
    app.schedules_changed(&identity.user);
    let stored = app
        .db
        .lock()
        .get_workspace(&format!("{node_id}:{local_id}"))?;
    Ok(created(
        json!({ "workspace": public_workspace(&app, &stored) }),
    ))
}

// ---- sessions -------------------------------------------------------------------

pub async fn list_sessions(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> Handled {
    let user = identity.user.as_str();
    let (sessions, origins, workspaces) = {
        let conn = app.db.lock();
        (
            conn.list_sessions()?,
            conn.session_origins(user)?,
            conn.list_workspaces()?,
        )
    };
    // A pot's own session is its business: the user reads pots through
    // their threads and points of view, not the session list.
    let pot_workspaces: std::collections::HashSet<String> = workspaces
        .into_iter()
        .filter(|workspace| app.mode(&workspace.mode).is_some_and(|mode| mode.pot))
        .map(|workspace| workspace.id)
        .collect();
    // The newest origin of a session wins, as in the TS map.
    let origins: std::collections::HashMap<_, _> = origins.into_iter().collect();
    let sessions: Vec<Value> = sessions
        .into_iter()
        .filter(|session| {
            session.node_id.is_some()
                && session.owner_user.as_deref() == Some(user)
                && !pot_workspaces.contains(&session.workspace_id)
        })
        .map(|session| {
            let live = app.activity_of(session.node_id.as_deref(), &session.id);
            let mut public = session.public();
            // The node reports open runs; the gateway's own table only has finished ones.
            if let Some(run) = live.and_then(|live| live.run) {
                public["runStatus"] = json!(run_name(run));
            }
            if live.is_some_and(|live| live.write_lease) {
                public["writeLease"] = json!(true);
            }
            if let Some(origin) = origins.get(&session.id) {
                public["origin"] = json!(origin);
            }
            public
        })
        .collect();
    Ok(ok(json!({ "sessions": sessions })))
}

/// Delete a conversation: it goes to the trash (`trash.rs`), from where it
/// can be brought back.
pub async fn delete_session(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    Query(query): Query<crate::trash::FolderQuery>,
) -> Handled {
    let user = identity.user.as_str();
    let deletion = app.db.lock().session_deletion(&session_id)?;
    if let Some(deletion) = deletion {
        if deletion.owner_user != user {
            return Err(ApiError::new(403, "forbidden", "Chat belongs to another user").into());
        }
        // One that was being removed already, by an older Gateway too.
        if deletion.status != DeletionStatus::Deleted
            && !remove_session(&app, user, &session_id).await?
        {
            return Ok(json_response(
                202,
                &json!({ "deletion": { "sessionId": session_id, "state": "deleting", "cleanupPending": true } }),
            ));
        }
        return Ok(no_content());
    }
    let folder = query.folder == Some(crate::trash::Folder::Remove);
    crate::trash::put_work(&app, &identity, &session_id, folder)?;
    tokio::spawn(async move { crate::trash::halt_waiting(&app).await });
    Ok(no_content())
}

/// Remove a conversation for good, which its owner decided before; whether
/// it is gone. Its node has to be connected.
pub(crate) async fn remove_session(
    app: &AppState,
    owner: &str,
    session_id: &str,
) -> ApiResult<bool> {
    if let Some(gone) = crate::conversation_submissions::try_delete(app, owner, session_id).await? {
        return Ok(gone);
    }
    let (session, folder) = {
        let conn = app.db.lock();
        // Persist intent before the remote call: delayed agent operations cannot add memory.
        conn.record_session_deletion(session_id, owner)?;
        (
            conn.get_session(session_id)?,
            crate::trash::folder_query(&conn, session_id)?,
        )
    };
    let (Some(node_id), Some(remote)) = (&session.node_id, &session.pi_session_id) else {
        forget_session(app, owner, session_id)?;
        return Ok(true);
    };
    let response = app
        .nodes
        .request(
            node_id,
            pirc_protocol::NodeHttpRequest {
                method: HttpMethod::Delete,
                url: format!("/api/sessions/{}{folder}", urlencoding_component(remote)),
                user: owner.to_owned(),
                payload: None,
                body_base64: None,
                content_type: None,
            },
        )
        .await?;
    // Removed now, or the node has no such session.
    if response.status >= 400 && response.status != 404 {
        let code = crate::trash::refusal(&response);
        crate::trash::note_problem(&app.db.lock(), session_id, code)?;
        return Err(ApiError::new(
            503,
            "node_cleanup_unavailable",
            "The node has not removed the conversation yet",
        ));
    }
    forget_session(app, owner, session_id)?;
    Ok(true)
}

/// The Gateway's own rows of a conversation that its node removed, or that is
/// on a node that can never be asked again.
pub(crate) fn forget_session(app: &AppState, owner: &str, session_id: &str) -> ApiResult<()> {
    let epoch = {
        let conn = app.db.lock();
        let epoch = conn.get_session(session_id)?.runner_epoch;
        atomic(&conn, |conn| {
            conn.record_session_deletion(session_id, owner)?;
            crate::conversation_submissions::give_up(conn, session_id)?;
            app.forget_session_memory(conn, owner, session_id)?;
            conn.finish_session_deletion(session_id)
        })?;
        epoch
    };
    app.memory_changed(owner);
    app.events.publish(
        session_id,
        epoch,
        "session_deleted",
        json!({ "sessionId": session_id }),
    );
    app.events.forget(session_id);
    app.sessions_changed(Some(owner));
    app.schedules_changed(owner);
    Ok(())
}

#[derive(Deserialize)]
struct UpdateSession {
    #[serde(default, deserialize_with = "present")]
    name: Option<String>,
    #[serde(default, deserialize_with = "present")]
    pinned: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    settled: Option<bool>,
}

/// Rename, pin and settle, in any combination. Only a rename reaches the node.
pub async fn update_session(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    app.require_writable(&claimed.session)?;
    let update: UpdateSession = body.parse()?;
    let name = update
        .name
        .as_deref()
        .map(|name| trimmed(name, 200))
        .transpose()?;
    if name.is_none() && update.pinned.is_none() && update.settled.is_none() {
        return Err(ApiError::invalid_input().into());
    }
    if let Some(name) = name {
        expect_ok(
            &app,
            &claimed.node_id,
            &identity,
            HttpMethod::Patch,
            node_url(&claimed, ""),
            Some(json!({ "name": name })),
        )
        .await?;
        let mut data = Map::new();
        data.insert("name".into(), json!(name));
        data.insert("source".into(), json!("user"));
        app.apply_session_name(
            &claimed.session.id,
            claimed.session.runner_epoch,
            &data,
            None,
        );
    }
    let conn = app.db.lock();
    if update.pinned.is_some() || update.settled.is_some() {
        conn.set_session_flags(&claimed.session.id, update.pinned, update.settled)?;
    }
    Ok(ok(
        json!({ "session": conn.get_session(&claimed.session.id)? }),
    ))
}

/// The user has read the session: its unread mark clears on every device.
pub async fn read_session(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    if app.db.lock().mark_session_read(&claimed.session.id)? {
        app.sessions_changed(claimed.session.owner_user.as_deref());
    }
    let session = app.db.lock().get_session(&claimed.session.id)?;
    Ok(ok(json!({ "session": session })))
}

/// Go on without a conversation's missing transcript (`transcriptMissing` of
/// its snapshot): the node starts an empty one.
pub async fn new_transcript(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    app.require_writable(&claimed.session)?;
    let answer = expect_ok(
        &app,
        &claimed.node_id,
        &identity,
        HttpMethod::Post,
        node_url(&claimed, "/transcript"),
        None,
    )
    .await?;
    Ok(ok(answer))
}

pub async fn snapshot(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    let since = app
        .events
        .watermark(&claimed.session.id, claimed.session.runner_epoch);
    let remote = expect_ok_snapshot(
        &app,
        &claimed.node_id,
        &identity,
        node_url(&claimed, &format!("/snapshot?{SNAPSHOT_CHUNK_QUERY}")),
    )
    .await?;
    let mut body = match remote {
        Value::Object(body) => body,
        _ => Map::new(),
    };
    // Node sequence numbers are not the gateway's: the browser resumes from
    // ours, at the place that matches the node's. Events may have arrived
    // while the node was answering.
    let taken_at = body.get("watermark").and_then(|watermark| {
        Some(crate::events::Cursor {
            epoch: watermark.get("epoch")?.as_i64()?,
            sequence: watermark.get("sequence")?.as_u64()?,
        })
    });
    let watermark = app
        .events
        .resume_point(&claimed.session.id, since, taken_at);
    // Read again: a name may have changed while the node was answering.
    let mut session = app.db.lock().get_session(&claimed.session.id)?.public();
    let runner_state = body
        .get("session")
        .and_then(|session| session.get("runnerState"))
        .cloned();
    match runner_state {
        Some(state) => session["runnerState"] = state,
        None => {
            if let Some(object) = session.as_object_mut() {
                object.shift_remove("runnerState");
            }
        }
    }
    body.insert("session".into(), session);
    crate::run_checks::attach(&app, &claimed.session, &mut body).await;
    // Confirmations the gateway itself asks for (schedules, memory).
    let mut interactions = match body.get("interactions") {
        Some(Value::Array(items)) => items.clone(),
        _ => Vec::new(),
    };
    interactions.extend(app.pending_gateway_interactions(&claimed.session.id, &identity.user));
    interactions.extend(crate::interaction_answers::recent(
        &app.db.lock(),
        &claimed.session.id,
    )?);
    interactions.iter_mut().for_each(crate::util::add_time_left);
    body.insert("interactions".into(), Value::Array(interactions));
    body.insert("watermark".into(), json!(watermark));
    Ok(ok(Value::Object(body)))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CommandBody {
    #[serde(default)]
    expected_binding: Option<crate::conversation_bindings::Binding>,
    command_id: String,
    client_id: String,
    /// The held lease's generation; a plain Stop needs none (M4 step 13).
    #[serde(default)]
    generation: u64,
    payload: Map<String, Value>,
}

/// Keys a command payload may have (the node's `commandPayload` union).
const COMMAND_KEYS: [&str; 12] = [
    "type",
    "message",
    "uploadIds",
    "entryId",
    "queue",
    "index",
    "provider",
    "modelId",
    "level",
    "mode",
    "operationId",
    "planHash",
];
/// `message` limit, in UTF-16 units, as the node's.
const COMMAND_MESSAGE_MAX: usize = 1_000_000;
/// Uploads per message, as the node's.
const COMMAND_UPLOADS_MAX: usize = 16;
/// Any other string in a payload (type, IDs, model names).
const COMMAND_STRING_MAX: usize = 1_000;

/// The payload as stored and forwarded: unknown keys dropped (the node's
/// schema drops them too) and every value bounded, so a command row is
/// never larger than a prompt (security audit L8). The node still checks
/// the payload's shape.
fn command_payload(mut payload: Map<String, Value>) -> Result<Map<String, Value>, ApiError> {
    let transition_stop = payload.get("type").and_then(Value::as_str) == Some("stop_transition");
    payload.retain(|key, _| {
        if transition_stop {
            matches!(key.as_str(), "type" | "operationId" | "planHash")
        } else {
            COMMAND_KEYS.contains(&key.as_str())
                && !matches!(key.as_str(), "operationId" | "planHash")
        }
    });
    for (key, value) in &payload {
        match (key.as_str(), value) {
            ("message", Value::String(text)) => length_within(text, 0, COMMAND_MESSAGE_MAX)?,
            ("uploadIds", Value::Array(ids)) => {
                if ids.len() > COMMAND_UPLOADS_MAX {
                    return Err(ApiError::invalid_input());
                }
                for id in ids {
                    let Value::String(id) = id else {
                        return Err(ApiError::invalid_input());
                    };
                    length_within(id, 0, COMMAND_STRING_MAX)?;
                }
            }
            (_, Value::String(text)) => length_within(text, 0, COMMAND_STRING_MAX)?,
            (_, Value::Number(_) | Value::Bool(_) | Value::Null) => {}
            _ => return Err(ApiError::invalid_input()),
        }
    }
    Ok(payload)
}

/// The command types a line may name (the node's `commandPayload` union):
/// any other `type` is a text the caller chose.
const COMMAND_TYPES: [&str; 13] = [
    "prompt",
    "steer",
    "follow_up",
    "edit_message",
    "switch_branch",
    "stop",
    "stop_transition",
    "clear_queue",
    "send_now",
    "remove_queued",
    "set_model",
    "set_thinking",
    "set_approval_mode",
];

/// `POST /api/sessions/{id}/commands`: handled, then one line that links the
/// request, the command and the session, however it ended.
pub async fn command(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let named = body.json().map(|body| {
        let id = body["commandId"].as_str().map(str::to_owned);
        let kind = COMMAND_TYPES
            .into_iter()
            .find(|kind| body["payload"]["type"] == *kind);
        (id, kind)
    });
    let (command_id, kind) = named.unwrap_or_default();
    let result = submit_command(
        State(app.clone()),
        Extension(identity.clone()),
        Path(session_id.clone()),
        ReqBody(body),
    )
    .await;
    report_command(
        &app,
        &identity,
        &session_id,
        command_id.as_deref(),
        kind,
        &result,
    );
    result
}

fn report_command(
    app: &AppState,
    identity: &Identity,
    session_id: &str,
    command_id: Option<&str>,
    kind: Option<&'static str>,
    result: &Handled,
) {
    let (status, code) = match result {
        Ok(response) => (response.status().as_u16(), error_code(response)),
        Err(Fail::Api(error)) => (error.status, Some(error.code.to_owned())),
        Err(Fail::Reply(response)) => (response.status().as_u16(), error_code(response)),
    };
    let (node, remote, stored) = {
        let db = app.db.lock();
        let session = db
            .get_session(session_id)
            .ok()
            .filter(|session| session.owner_user.as_deref() == Some(identity.user.as_str()));
        let stored = command_id
            .filter(|_| session.is_some())
            .and_then(|id| db.get_command(id).ok())
            .map(|command| command.status);
        match session {
            Some(session) => (session.node_id, session.pi_session_id, stored),
            None => (None, None, stored),
        }
    };
    // A reply without an error body says how the command stands.
    let code = code.or_else(|| (status != 202).then(|| stored.clone()).flatten());
    let line = match status {
        202 => crate::log::info_event("command_accepted", "a command was accepted"),
        200 => crate::log::info_event("command_repeated", "a command was sent again"),
        _ if stored.as_deref() == Some("outcome_unknown") => {
            crate::log::warn_event("command_unconfirmed", "a command's outcome is not known")
        }
        500.. => crate::log::warn_event("command_refused", "a command was refused"),
        _ => crate::log::info_event("command_refused", "a command was refused"),
    };
    let mut line = line
        .id("session", session_id)
        .maybe_id("command", command_id)
        .maybe_id("nodeSession", remote)
        .maybe_id("node", node)
        .field("status", status);
    if let Some(kind) = kind {
        line = line.field("type", kind);
    }
    if let Some(code) = code {
        line = line.code(&code);
    }
    line.emit();
}

fn error_code(response: &Response) -> Option<String> {
    response
        .extensions()
        .get::<crate::error::ErrorCode>()
        .map(|code| code.0.clone())
}

async fn submit_command(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    let input: CommandBody = body.parse()?;
    length_within(&input.command_id, 1, 200)?;
    length_within(&input.client_id, 1, usize::MAX)?;
    // Any of the owner's clients may Stop without control.
    let plain_stop = input.payload.get("type") == Some(&json!("stop"));
    if (input.generation == 0 && !plain_stop)
        || !input.payload.get("type").is_some_and(Value::is_string)
    {
        return Err(ApiError::invalid_input().into());
    }
    let session_id = claimed.session.id.as_str();
    let payload = Value::Object(command_payload(input.payload)?);
    if !crate::conversation_bindings::commands::is_stop(&payload) {
        app.require_writable(&claimed.session)?;
        crate::conversation_submissions::require_initial_submission_complete(
            &app.db.lock(),
            session_id,
        )?;
    }
    let (command, duplicate) = {
        let conn = app.db.lock();
        atomic(&conn, |tx| {
            if !plain_stop {
                tx.validate_lease(session_id, &input.client_id, input.generation as i64)?;
                tx.validate_lease_user(session_id, &identity.user)?;
            }
            let received = crate::conversation_bindings::commands::receive(
                tx,
                &claimed.session,
                &identity.user,
                &input.command_id,
                &payload,
                input.expected_binding.as_ref(),
            )?;
            if !received.1 && payload["type"] == "stop" {
                crate::conversation_submissions::note_stop(tx, session_id, &identity.user)?;
            }
            Ok(received)
        })?
    };
    if duplicate {
        return Ok(ok(json!({ "command": command, "duplicate": true })));
    }
    crate::clients::note_action(&app.db.lock(), session_id, &input.client_id)?;
    if app.nodes.get(&claimed.node_id).is_none() {
        app.db.lock().update_command(
            &input.command_id,
            "rejected",
            None,
            Some("Node is offline"),
        )?;
        return Err(ApiError::new(503, "node_offline", "Node is offline").into());
    }
    let versioned = !crate::conversation_bindings::commands::is_stop(&payload);
    let connection = if versioned || payload["type"] == "stop_transition" {
        let support = if payload["type"] == "stop_transition" {
            crate::conversation_bindings::commands::transition_stop_supported(
                &app,
                &claimed.node_id,
                &identity.user,
            )
            .await
        } else {
            crate::conversation_bindings::commands::supported(
                &app,
                &claimed.node_id,
                &identity.user,
            )
            .await
        };
        match support {
            Ok(connection) => Some(connection),
            Err(error) => {
                app.db.lock().update_command(
                    &input.command_id,
                    "rejected",
                    None,
                    Some(&error.message),
                )?;
                return Err(error.into());
            }
        }
    } else {
        None
    };
    let ready = atomic(&app.db.lock(), |tx| {
        crate::auth::require_current_device(&app, tx, &identity)?;
        let current = tx.claim_session(session_id, &identity.user, false)?;
        // A plain Stop needs no control, here as everywhere (M4 step 13).
        if !plain_stop {
            tx.validate_lease(session_id, &input.client_id, input.generation as i64)?;
            tx.validate_lease_user(session_id, &identity.user)?;
        }
        if current.binding != claimed.session.binding {
            return Err(ApiError::new(
                409,
                "stale_environment",
                "The conversation environment changed; refresh it before starting this action",
            ));
        }
        crate::conversation_bindings::commands::require_transition_stop(
            tx,
            &identity.user,
            session_id,
            &payload,
        )?;
        // A stop always goes through: it ends a run, which a drain waits for.
        if !crate::conversation_bindings::commands::is_stop(&payload) {
            crate::conversation_bindings::transitions::require_open(tx, session_id)?;
            crate::updates::drain::require_unfenced(tx)?;
        }
        tx.update_command(&input.command_id, "dispatched", None, None)
    });
    if let Err(error) = ready {
        app.db
            .lock()
            .update_command(&input.command_id, "rejected", None, Some(&error.message))?;
        return Err(error.into());
    }
    let mut forwarded = json!({
        "commandId": input.command_id,
        "clientId": input.client_id,
        "generation": input.generation,
        "payload": payload,
    });
    if versioned {
        forwarded["commandEnvironment"] =
            serde_json::to_value(&claimed.session.binding).map_err(|_| ApiError::internal())?;
    }
    let remote = if let Some(connection) = connection {
        app.nodes
            .request_on(
                &claimed.node_id,
                connection,
                pirc_protocol::NodeHttpRequest {
                    method: HttpMethod::Post,
                    url: node_url(&claimed, "/commands"),
                    user: identity.user.clone(),
                    payload: Some(forwarded),
                    body_base64: None,
                    content_type: None,
                },
            )
            .await
    } else {
        app.relay(
            &claimed.node_id,
            &identity,
            HttpMethod::Post,
            node_url(&claimed, "/commands"),
            Some(forwarded),
        )
        .await
    };
    match remote {
        Err(error) => {
            app.db.lock().update_command(
                &input.command_id,
                "outcome_unknown",
                None,
                Some(&error.message),
            )?;
            let command = app.db.lock().get_command(&input.command_id)?;
            return Ok(json_response(
                503,
                &json!({ "command": command, "duplicate": false }),
            ));
        }
        Ok(remote) => {
            if payload["type"] == "stop"
                && let Some(body) = &remote.body
            {
                crate::conversation_submissions::observe_stop(&app, &identity, session_id, body)?;
            }
            let remote_command = remote
                .body
                .as_ref()
                .and_then(|body| body.get("command"))
                .filter(|command| !command.is_null())
                .cloned();
            match remote_command {
                None if remote.status >= 400 => {
                    let message = remote
                        .body
                        .as_ref()
                        .and_then(|body| body["error"]["message"].as_str())
                        .unwrap_or("Node rejected the command")
                        .to_owned();
                    app.db.lock().update_command(
                        &input.command_id,
                        "rejected",
                        None,
                        Some(&message),
                    )?;
                    return Ok(forward(remote));
                }
                command => {
                    let command = command.unwrap_or(Value::Null);
                    let status = command["status"].as_str().unwrap_or("outcome_unknown");
                    let result = command.get("result").filter(|result| !result.is_null());
                    let error = command["error"].as_str();
                    app.db
                        .lock()
                        .update_command(&input.command_id, status, result, error)?;
                }
            }
        }
    }
    let command = app.db.lock().get_command(&input.command_id)?;
    let code = if command.status == "accepted" {
        202
    } else {
        503
    };
    Ok(json_response(
        code,
        &json!({ "command": command, "duplicate": false }),
    ))
}

pub async fn command_receipt(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session, id)): Path<(String, String)>,
) -> Handled {
    let (session, command) = {
        let db = app.db.lock();
        let session = db.get_session(&session)?;
        if session.owner_user.as_deref() != Some(identity.user.as_str()) {
            return Err(ApiError::not_found("Command not found").into());
        }
        if db.session_deletion(&session.id)?.is_some() {
            return Err(ApiError::not_found("Command not found").into());
        }
        let command = db.get_command(&id)?;
        if command.session_id != session.id {
            return Err(ApiError::not_found("Command not found").into());
        }
        (session, command)
    };
    refresh_command_receipt(&app, &identity, &session, &command).await?;
    let db = app.db.lock();
    crate::auth::require_current_device(&app, &db, &identity)?;
    if db.get_session(&session.id)?.owner_user.as_deref() != Some(identity.user.as_str()) {
        return Err(ApiError::not_found("Command not found").into());
    }
    if db.session_deletion(&session.id)?.is_some() {
        return Err(ApiError::not_found("Command not found").into());
    }
    let command = db.get_command(&id)?;
    Ok(ok(json!({"command":command})))
}

/// Read-only reconciliation: no runner start, command replay or lease mutation.
async fn refresh_command_receipt(
    app: &AppState,
    identity: &Identity,
    session: &crate::db::Session,
    command: &crate::db::Command,
) -> Result<(), ApiError> {
    if !matches!(
        command.status.as_str(),
        "received" | "dispatched" | "outcome_unknown"
    ) {
        return Ok(());
    }
    let (Some(node), Some(remote)) = (&session.node_id, &session.pi_session_id) else {
        return Ok(());
    };
    let Ok(connection) = app.nodes.connection(node) else {
        return Ok(());
    };
    {
        let db = app.db.lock();
        crate::auth::require_current_device(app, &db, identity)?;
    }
    let Ok(response) = app
        .nodes
        .request_on(
            node,
            connection,
            pirc_protocol::NodeHttpRequest {
                method: HttpMethod::Get,
                url: format!(
                    "/api/sessions/{}/commands/{}",
                    urlencoding_component(remote),
                    urlencoding_component(&command.id)
                ),
                user: identity.user.clone(),
                payload: None,
                body_base64: None,
                content_type: None,
            },
        )
        .await
    else {
        return Ok(());
    };
    app.nodes.require_connection(node, connection)?;
    if response.status >= 400 {
        return Ok(());
    }
    let Some(receipt) = response.body.as_ref().and_then(|v| v.get("command")) else {
        return Ok(());
    };
    if receipt["id"] != command.id
        || receipt["sessionId"] != *remote
        || receipt["payloadHash"] != command.payload_hash
    {
        return Ok(());
    }
    let Some(status @ ("received" | "dispatched" | "accepted" | "rejected" | "outcome_unknown")) =
        receipt["status"].as_str()
    else {
        return Ok(());
    };
    let db = app.db.lock();
    crate::auth::require_current_device(app, &db, identity)?;
    let current = db.claim_session(&session.id, &identity.user, false)?;
    if current.node_id != session.node_id
        || current.pi_session_id != session.pi_session_id
        || current.binding != session.binding
    {
        return Err(ApiError::new(
            409,
            "source_binding_changed",
            "The command source changed during receipt reconciliation",
        ));
    }
    app.nodes.require_connection(node, connection)?;
    if db.session_deletion(&session.id)?.is_none()
        && db.get_command(&command.id)?.status != "accepted"
    {
        db.update_command(
            &command.id,
            status,
            receipt.get("result"),
            receipt["error"].as_str(),
        )?;
    }
    Ok(())
}

pub async fn control(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    let conn = app.db.lock();
    let mut lease = conn.get_lease(&claimed.session.id)?;
    if lease.is_object() {
        lease["holder"] =
            crate::clients::holder(&conn, &identity.user, &claimed.session.id, &lease)?;
    }
    Ok(ok(json!({ "lease": lease })))
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct LeaseBody {
    client_id: String,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    generation: Option<u64>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    force: Option<bool>,
    /// What to call this client where it holds control; the Gateway keeps it,
    /// the Node never sees it.
    #[serde(default, deserialize_with = "present", skip_serializing)]
    client_name: Option<String>,
}

impl LeaseBody {
    fn parse(body: &Body, held: bool) -> Result<Self, ApiError> {
        let lease: Self = body.parse()?;
        length_within(&lease.client_id, 1, 200)?;
        if held && !lease.generation.is_some_and(|generation| generation > 0) {
            return Err(ApiError::invalid_input());
        }
        Ok(lease)
    }

    fn generation(&self) -> i64 {
        self.generation.unwrap_or(0) as i64
    }
}

/// The node's lease from its answer.
fn remote_lease(remote: &mut Value) -> Result<Lease, ApiError> {
    // The Gateway judges the lease by its own clock, and answers with it.
    if let Some(lease) = remote.get_mut("lease") {
        crate::util::adopt_time_left(lease);
    }
    serde_json::from_value(remote["lease"].clone())
        .map_err(|_| ApiError::new(502, "node_error", "Node answered an invalid lease"))
}

/// Refuses a Node's answer that arrives after a later one.
fn current_lease(
    conn: &rusqlite::Connection,
    session_id: &str,
    lease: &Lease,
    requested_at: i64,
) -> Result<(), ApiError> {
    if conn.lease_superseded(session_id, lease, requested_at)? {
        return Err(ApiError::new(
            409,
            "lost_control",
            "Control lease is missing, expired, or superseded",
        ));
    }
    Ok(())
}

pub async fn acquire(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    headers: HeaderMap,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    app.require_writable(&claimed.session)?;
    let lease = LeaseBody::parse(&body, false)?;
    let force = lease.force.unwrap_or(false);
    app.db
        .lock()
        .check_lease_user(&claimed.session.id, &identity.user, force)?;
    let requested_at = now_ms();
    let mut remote = expect_ok(
        &app,
        &claimed.node_id,
        &identity,
        HttpMethod::Post,
        node_url(&claimed, "/control/acquire"),
        Some(json!(lease)),
    )
    .await?;
    {
        let conn = app.db.lock();
        let taken = remote_lease(&mut remote)?;
        current_lease(&conn, &claimed.session.id, &taken, requested_at)?;
        conn.mirror_lease(&claimed.session.id, &taken, &identity.user, force)?;
        crate::device_revocations::set_lease_device(
            &conn,
            &claimed.session.id,
            identity.device_id.as_deref(),
        )?;
        crate::clients::record(
            &conn,
            &identity,
            &lease.client_id,
            lease.client_name.as_deref(),
            &headers,
        )?;
        let held = json!({ "clientId": lease.client_id });
        let holder = crate::clients::holder(&conn, &identity.user, &claimed.session.id, &held)?;
        // Every device of the session learns at once who controls it now.
        // Published under the lock, so that events come in the order the copy
        // changed.
        app.events.publish(
            &claimed.session.id,
            claimed.session.runner_epoch,
            "control_changed",
            json!({
                "clientId": lease.client_id,
                "generation": taken.generation,
                "holder": holder,
            }),
        );
    }
    Ok(ok(remote))
}

pub async fn heartbeat(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    headers: HeaderMap,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    let lease = LeaseBody::parse(&body, true)?;
    {
        let conn = app.db.lock();
        conn.validate_lease_user(&claimed.session.id, &identity.user)?;
        conn.validate_lease(&claimed.session.id, &lease.client_id, lease.generation())?;
    }
    let requested_at = now_ms();
    let mut remote = expect_ok(
        &app,
        &claimed.node_id,
        &identity,
        HttpMethod::Post,
        node_url(&claimed, "/control/heartbeat"),
        Some(json!(lease)),
    )
    .await?;
    {
        let conn = app.db.lock();
        let kept = remote_lease(&mut remote)?;
        current_lease(&conn, &claimed.session.id, &kept, requested_at)?;
        conn.mirror_lease(&claimed.session.id, &kept, &identity.user, false)?;
        crate::device_revocations::set_lease_device(
            &conn,
            &claimed.session.id,
            identity.device_id.as_deref(),
        )?;
        crate::clients::record(
            &conn,
            &identity,
            &lease.client_id,
            lease.client_name.as_deref(),
            &headers,
        )?;
    }
    Ok(ok(remote))
}

pub async fn release(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    let lease = LeaseBody::parse(&body, true)?;
    {
        let conn = app.db.lock();
        conn.validate_lease_user(&claimed.session.id, &identity.user)?;
        conn.validate_lease(&claimed.session.id, &lease.client_id, lease.generation())?;
    }
    expect_ok(
        &app,
        &claimed.node_id,
        &identity,
        HttpMethod::Post,
        node_url(&claimed, "/control/release"),
        Some(json!(lease)),
    )
    .await?;
    {
        let conn = app.db.lock();
        // Control may have been taken again while the Node released it.
        if conn.clear_released_lease(&claimed.session.id, &lease.client_id, lease.generation())? {
            app.events.publish(
                &claimed.session.id,
                claimed.session.runner_epoch,
                "control_changed",
                json!({ "clientId": null, "holder": null }),
            );
        }
    }
    Ok(no_content())
}

pub async fn answer(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session_id, interaction_id)): Path<(String, String)>,
    headers: HeaderMap,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    app.require_writable(&claimed.session)?;
    // `answerBody`: the answering client; the rest passes through. Any of the
    // owner's clients may answer without control: the node keeps the first
    // answer and names its client (M4 step 13).
    let client_id = match body.json() {
        Some(Value::Object(answer)) => match answer.get("clientId") {
            Some(Value::String(client)) if (1..=200).contains(&client.len()) => client.clone(),
            _ => return Err(ApiError::invalid_input().into()),
        },
        _ => return Err(ApiError::invalid_input().into()),
    };
    let session_id = claimed.session.id.as_str();
    {
        let conn = app.db.lock();
        crate::clients::record(&conn, &identity, &client_id, None, &headers)?;
        crate::clients::note_action(&conn, session_id, &client_id)?;
    }
    let given = body.json().and_then(|body| body.get("answer")).cloned();
    // The gateway's own confirmations are answered here; the node never saw them.
    if let Some(answer) = crate::features::answer_gateway_interaction(
        &app,
        session_id,
        &interaction_id,
        &identity.user,
        &client_id,
        given,
    )? {
        return Ok(ok(answer));
    }
    Ok(forward(
        app.relay(
            &claimed.node_id,
            &identity,
            HttpMethod::Post,
            node_url(
                &claimed,
                &format!(
                    "/interactions/{}/answer",
                    urlencoding_component(&interaction_id)
                ),
            ),
            body.json().cloned(),
        )
        .await?,
    ))
}

/// The compact state of one question for the background client (push
/// receipt, quick-reply overlay; plans/roadmap.md M8 step 0.5), without a
/// session snapshot: whether it still takes an answer, its epoch, question,
/// choices and expiry, who holds control and who answered.
pub async fn interaction_state(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session_id, interaction_id)): Path<(String, String)>,
) -> Handled {
    length_within(&interaction_id, 1, 200)?;
    let claimed = app.claim(&identity, &session_id)?;
    // The Gateway's own confirmations, waiting or answered.
    let mut gateway = app
        .pending_gateway_interactions(&claimed.session.id, &identity.user)
        .into_iter()
        .find(|row| row["id"] == interaction_id.as_str());
    if gateway.is_none() {
        gateway =
            crate::interaction_answers::find(&app.db.lock(), &claimed.session.id, &interaction_id)?;
    }
    let mut row = match gateway {
        Some(row) => row,
        None => {
            let remote = expect_ok(
                &app,
                &claimed.node_id,
                &identity,
                HttpMethod::Get,
                node_url(
                    &claimed,
                    &format!("/interactions/{}", urlencoding_component(&interaction_id)),
                ),
                None,
            )
            .await?;
            match remote.get("interaction") {
                Some(row) if row.is_object() => row.clone(),
                _ => {
                    return Err(ApiError::new(
                        502,
                        "node_error",
                        "Node answered an invalid interaction",
                    )
                    .into());
                }
            }
        }
    };
    crate::util::adopt_time_left(&mut row);
    let now = now_ms();
    let expires_at = row["expiresAt"].as_i64();
    let state = match row["status"].as_str() {
        Some("pending") if expires_at.is_none_or(|at| at > now) => "pending",
        Some("answered") => "answered",
        _ => "expired",
    };
    let epoch = match &row["runnerEpoch"] {
        Value::Number(number) => number.as_u64().map(|epoch| epoch.to_string()),
        Value::String(text) => Some(text.clone()),
        _ => None,
    };
    let request = &row["request"];
    let conn = app.db.lock();
    let lease = conn.get_lease(&claimed.session.id)?;
    // The holder as `GET …/control` names it, plus the lease's `clientId`, so a
    // background client can tell "this device" from another one. A live lease
    // whose client has no record still names its `clientId`.
    let control_holder = if lease.is_object() && lease["expired"] != true {
        let mut holder =
            crate::clients::holder(&conn, &identity.user, &claimed.session.id, &lease)?;
        if !holder.is_object() {
            holder = json!({});
        }
        holder["clientId"] = lease["clientId"].clone();
        holder
    } else {
        Value::Null
    };
    let answered_by = (state == "answered")
        .then(|| {
            crate::push::answered_by(
                &conn,
                &identity.user,
                row["answeredBy"].as_str(),
                row["resolvedAt"].as_i64(),
            )
        })
        .flatten();
    let mut read = json!({
        "id": row["id"],
        // The overlay's header names the session.
        "sessionName": claimed.session.name,
        "state": state,
        "epoch": epoch,
        "question": {
            "kind": row["kind"],
            "title": request["title"],
            "message": request["message"],
        },
        "choices": crate::push::single_choices(row["kind"].as_str().unwrap_or_default(), request),
        "expiresAt": expires_at,
        "controlHolder": control_holder,
        "answeredBy": answered_by,
    });
    if let Some(at) = expires_at.filter(|_| state == "pending") {
        read["expiresInMs"] = json!((at - now).max(0));
    }
    // A pot's question is answered in its chat (pots/questions.rs).
    if let Some((_, pot_id)) = crate::pots::runtime::pot_of(&conn, &claimed.session.id) {
        read["potId"] = json!(pot_id);
        if let Some((thread_id, _)) = crate::pots::questions::place(&conn, &interaction_id) {
            read["threadId"] = json!(thread_id);
        }
    }
    Ok(ok(read))
}

/// Images and other files are stored on the session's node, where its agent reads them.
pub async fn upload(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    uri: Uri,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    app.require_writable(&claimed.session)?;
    let Body::Raw {
        bytes,
        content_type,
    } = body
    else {
        return Err(ApiError::new(400, "invalid_input", "Upload body must be raw bytes").into());
    };
    if bytes.is_empty() || bytes.len() > app.config.upload_max_bytes {
        return Err(
            ApiError::new(413, "payload_too_large", "Upload exceeds configured limit").into(),
        );
    }
    let query = query_map(&uri);
    let suffix = match query.get("filename").and_then(|values| values.first()) {
        Some(filename) if !filename.is_empty() => {
            format!("?filename={}", urlencoding_component(filename))
        }
        _ => String::new(),
    };
    let content_type = content_type
        .as_deref()
        .map(|value| value.split(';').next().unwrap_or_default().to_owned())
        .unwrap_or_else(|| "application/octet-stream".to_owned());
    let response = app
        .nodes
        .request(
            &claimed.node_id,
            NodeHttpRequest {
                method: HttpMethod::Post,
                url: node_url(&claimed, &format!("/uploads{suffix}")),
                user: identity.user.clone(),
                payload: None,
                body_base64: Some(STANDARD.encode(&bytes)),
                content_type: Some(content_type),
            },
        )
        .await?;
    Ok(forward(response))
}

/// Every node's agents use the gateway's providers, so one list serves all sessions.
pub async fn list_models(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    uri: Uri,
) -> Handled {
    let query = query_map(&uri);
    match query.get("sessionId").map(Vec::as_slice) {
        None => {}
        Some([session_id]) => {
            if !session_id.is_empty() {
                app.claim(&identity, session_id)?;
            }
        }
        Some(_) => return Err(ApiError::invalid_input().into()),
    }
    let models = app.models();
    Ok(ok(json!({
        "models": pirc_providers::list_models(&models),
        "defaultModel": models.default_model.clone(),
    })))
}

// ---- side panel, terminals and recordings: relayed verbatim -----------------------

/// Session sub-paths relayed to the node (read-only side panel, terminal
/// REST); anything else under a session is refused.
fn relayed_get(rest: &str) -> bool {
    let segment = |text: &str| !text.is_empty() && !text.contains(['/', '?']);
    let hex =
        |text: &str| (4..=64).contains(&text.len()) && text.bytes().all(|b| b.is_ascii_hexdigit());
    matches!(
        rest,
        "git/status"
            | "git/diff"
            | "git/log"
            | "files"
            | "files/content"
            | "panel/state"
            | "panel/context"
            | "terminals"
            | "grants"
    ) || rest.strip_prefix("git/commits/").is_some_and(hex)
        || rest.strip_prefix("panel/background/").is_some_and(segment)
}

fn relayed_post(rest: &str) -> bool {
    let segment = |text: &str| !text.is_empty() && !text.contains(['/', '?']);
    rest == "terminals"
        || rest == "grants"
        || rest == "work-folder"
        || rest
            .strip_prefix("grants/")
            .and_then(|rest| rest.strip_suffix("/revoke"))
            .is_some_and(segment)
        || rest
            .strip_prefix("terminals/")
            .and_then(|rest| rest.strip_suffix("/close"))
            .is_some_and(segment)
        || rest
            .strip_prefix("panel/background/")
            .and_then(|rest| rest.strip_suffix("/stop"))
            .is_some_and(segment)
}

/// The raw path after `/api/sessions/<id>/`.
fn rest_of(uri: &Uri) -> String {
    uri.path().split('/').skip(4).collect::<Vec<_>>().join("/")
}

async fn relay_panel(
    app: AppState,
    identity: Identity,
    session_id: String,
    uri: Uri,
    method: HttpMethod,
    body: Option<Body>,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    if method != HttpMethod::Get {
        app.require_writable(&claimed.session)?;
    }
    let rest = rest_of(&uri);
    let allowed = if method == HttpMethod::Get {
        relayed_get(&rest)
    } else {
        relayed_post(&rest)
    };
    if !allowed {
        return Err(ApiError::not_found("Route not found").into());
    }
    let query = uri
        .query()
        .filter(|query| !query.is_empty())
        .map(|query| format!("?{query}"))
        .unwrap_or_default();
    let mut payload = body.map(|body| body.json().cloned().unwrap_or_else(|| json!({})));
    // The node records which paired device opened a terminal, so revoking
    // the device ends it. Only the Gateway says which: a client's own value
    // is dropped, and a browser has none.
    if rest == "terminals"
        && let Some(object) = payload.as_mut().and_then(Value::as_object_mut)
    {
        object.remove("openedBy");
        // An acknowledgement opens nothing.
        let opens = object.get("action").and_then(Value::as_str) != Some("acknowledge");
        if opens && let Some(device) = &identity.device_id {
            object.insert("openedBy".into(), json!(device));
        }
    }
    Ok(forward(
        app.relay(
            &claimed.node_id,
            &identity,
            method,
            node_url(&claimed, &format!("/{rest}{query}")),
            payload,
        )
        .await?,
    ))
}

pub async fn relay_get(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(params): Path<Vec<(String, String)>>,
    uri: Uri,
) -> Handled {
    let session_id = params
        .into_iter()
        .find(|(name, _)| name == "id")
        .map(|(_, id)| id)
        .unwrap_or_default();
    relay_panel(app, identity, session_id, uri, HttpMethod::Get, None).await
}

pub async fn relay_post(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(params): Path<Vec<(String, String)>>,
    uri: Uri,
    ReqBody(body): ReqBody,
) -> Handled {
    let session_id = params
        .into_iter()
        .find(|(name, _)| name == "id")
        .map(|(_, id)| id)
        .unwrap_or_default();
    relay_panel(app, identity, session_id, uri, HttpMethod::Post, Some(body)).await
}

/// Browser recordings cross the node link in base64 chunks of this many bytes.
const RECORDING_CHUNK_BYTES: u64 = 4 * 1024 * 1024;

/// One chunk of a recording from the node: the file's size and the bytes.
async fn recording_chunk(
    app: &AppState,
    identity: &Identity,
    claimed: &Claimed,
    file: &str,
    offset: u64,
) -> Result<(u64, Vec<u8>), Fail> {
    let query = form_urlencoded::Serializer::new(String::new())
        .append_pair("path", file)
        .append_pair("offset", &offset.to_string())
        .append_pair("length", &RECORDING_CHUNK_BYTES.to_string())
        .finish();
    let response = app
        .relay(
            &claimed.node_id,
            identity,
            HttpMethod::Get,
            node_url(claimed, &format!("/browser/recording?{query}")),
            None,
        )
        .await?;
    if response.status >= 400 {
        return Err(Fail::Reply(Box::new(forward(response))));
    }
    let body = response.body.unwrap_or_default();
    let size = body["size"].as_u64().unwrap_or(0);
    let data = STANDARD
        .decode(body["dataBase64"].as_str().unwrap_or_default())
        .unwrap_or_default();
    Ok((size, data))
}

/// A browser recording (`.pirc/recordings/*.webm` in the session's
/// workspace), fetched from the node in chunks. Supports Range so video
/// players can seek.
pub async fn recording(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session_id): Path<String>,
    headers: HeaderMap,
    uri: Uri,
) -> Handled {
    let claimed = app.claim(&identity, &session_id)?;
    let query = query_map(&uri);
    let file = match query.get("path").map(Vec::as_slice) {
        Some([file]) if (1..=300).contains(&file.encode_utf16().count()) => file.clone(),
        _ => return Err(ApiError::invalid_input().into()),
    };
    let range = headers
        .get(header::RANGE)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("bytes="))
        .and_then(|value| value.split_once('-'))
        .filter(|(a, b)| {
            a.bytes().all(|c| c.is_ascii_digit()) && b.bytes().all(|c| c.is_ascii_digit())
        })
        .map(|(a, b)| (a.to_owned(), b.to_owned()));
    // An offset past u64 is past any file: 416 below.
    let mut start: u64 = range
        .as_ref()
        .filter(|(a, _)| !a.is_empty())
        .map_or(0, |(a, _)| a.parse().unwrap_or(u64::MAX));
    let mut first = recording_chunk(&app, &identity, &claimed, &file, start).await?;
    let size = first.0;
    if let Some((a, b)) = &range
        && a.is_empty()
        && !b.is_empty()
    {
        // Suffix range: the last N bytes.
        start = size.saturating_sub(b.parse().unwrap_or(u64::MAX));
        // A failure here was not caught in TS: an internal error.
        first = recording_chunk(&app, &identity, &claimed, &file, start)
            .await
            .map_err(|_| Fail::Api(ApiError::internal()))?;
    }
    let end = match &range {
        Some((a, b)) if !a.is_empty() && !b.is_empty() => {
            b.parse::<u64>().unwrap_or(0).min(size.saturating_sub(1))
        }
        _ => size.saturating_sub(1),
    };
    if start >= size && size > 0 {
        let mut response = status(no_content(), 416);
        response.headers_mut().insert(
            header::CONTENT_RANGE,
            format!("bytes */{size}").parse().expect("header value"),
        );
        return Ok(response);
    }
    let length = if size == 0 {
        0
    } else {
        (end + 1).saturating_sub(start)
    };
    let stream = {
        let app = app.clone();
        futures_util::stream::unfold((start, first.1, false), move |(offset, next, done)| {
            let app = app.clone();
            let identity = identity.clone();
            let file = file.clone();
            let claimed = Claimed {
                session: claimed.session.clone(),
                node_id: claimed.node_id.clone(),
                pi_session_id: claimed.pi_session_id.clone(),
            };
            async move {
                if done || offset > end || next.is_empty() || size == 0 {
                    return None;
                }
                let take = ((end - offset + 1) as usize).min(next.len());
                let part = next[..take].to_vec();
                let offset = offset + take as u64;
                if offset > end {
                    return Some((Ok::<_, std::io::Error>(part), (offset, Vec::new(), true)));
                }
                match recording_chunk(&app, &identity, &claimed, &file, offset).await {
                    Ok((_, data)) => Some((Ok(part), (offset, data, false))),
                    Err(_) => Some((Ok(part), (offset, Vec::new(), true))),
                }
            }
        })
    };
    let mut response = axum::body::Body::from_stream(stream).into_response();
    let headers = response.headers_mut();
    headers.insert(header::CONTENT_TYPE, "video/webm".parse().expect("header"));
    headers.insert(header::ACCEPT_RANGES, "bytes".parse().expect("header"));
    headers.insert(
        header::CONTENT_LENGTH,
        length.to_string().parse().expect("header"),
    );
    if range.is_some() {
        headers.insert(
            header::CONTENT_RANGE,
            format!("bytes {start}-{end}/{size}")
                .parse()
                .expect("header"),
        );
        return Ok(status(response, 206));
    }
    Ok(response)
}

/// Routes of the gateway's features (devices, memory, schedules, push).
pub fn feature_routes() -> axum::Router<AppState> {
    crate::features::routes()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn a_question_from_a_node_an_hour_behind_still_waits() {
        use crate::db::Store;
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let directory = pirc_protocol::ModeId::new("directory").unwrap();
        let session = {
            let conn = app.db.lock();
            conn.sync_remote_workspaces("node", &[("repo".into(), "Repo".into(), directory)])
                .unwrap();
            conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap()
                .id
        };
        let node = crate::nodes::ConnectedNode {
            updater: None,
            host: None,
            id: "node".into(),
            role: pirc_protocol::NodeRole::Node,
            modes: Vec::new(),
            workspaces: Vec::new(),
            connected_at: now_ms(),
            last_seen_at: now_ms(),
            added: Default::default(),
        };
        let stamped = now_ms() - 3_540_000;
        app.nodes.set_test_node(node, move |_| {
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(json!({ "interaction": { "id": "ask", "kind": "confirm",
                    "status": "pending", "request": {}, "runnerEpoch": 1,
                    "expiresAt": stamped, "expiresInMs": 60_000 } })),
            })
        });
        let path = format!("/api/sessions/{session}/interactions/ask");
        let before = now_ms();
        let (status, ask) =
            crate::test_support::call(&app, "GET", &path, Some("alice"), None, None).await;
        assert_eq!(status, 200, "{ask}");
        assert_eq!(ask["state"], "pending", "{ask}");
        assert!(ask["expiresAt"].as_i64().unwrap() >= before + 60_000);
        assert!(ask["expiresInMs"].as_i64().unwrap() > 50_000);
    }

    #[tokio::test]
    async fn a_lease_from_a_node_an_hour_behind_is_still_held() {
        use crate::db::Store;
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let directory = pirc_protocol::ModeId::new("directory").unwrap();
        let session = {
            let conn = app.db.lock();
            conn.sync_remote_workspaces("node", &[("repo".into(), "Repo".into(), directory)])
                .unwrap();
            conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap()
                .id
        };
        let node = crate::nodes::ConnectedNode {
            updater: None,
            host: None,
            id: "node".into(),
            role: pirc_protocol::NodeRole::Node,
            modes: Vec::new(),
            workspaces: Vec::new(),
            connected_at: now_ms(),
            last_seen_at: now_ms(),
            added: Default::default(),
        };
        app.nodes.set_test_node(node, move |_| {
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(json!({ "lease": { "clientId": "web-1", "generation": 1,
                    "expiresAt": now_ms() - 3_570_000, "expiresInMs": 30_000 } })),
            })
        });
        for (action, body) in [
            ("acquire", json!({ "clientId": "web-1" })),
            ("heartbeat", json!({ "clientId": "web-1", "generation": 1 })),
        ] {
            let path = format!("/api/sessions/{session}/control/{action}");
            let before = now_ms();
            let (status, read) =
                crate::test_support::call(&app, "POST", &path, Some("alice"), None, Some(body))
                    .await;
            assert_eq!(status, 200, "{read}");
            assert!(
                read["lease"]["expiresAt"].as_i64().unwrap() >= before + 30_000,
                "{read}"
            );
            assert_eq!(read["lease"].get("expiresInMs"), None);
            assert_eq!(app.db.lock().get_lease(&session).unwrap()["expired"], false);
        }
    }

    #[tokio::test]
    async fn one_question_reads_compactly_with_its_holder_and_answerer() {
        use crate::db::Store;
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let directory = || pirc_protocol::ModeId::new("directory").unwrap();
        let session = {
            let conn = app.db.lock();
            conn.sync_remote_workspaces("node", &[("repo".into(), "Repo".into(), directory())])
                .unwrap();
            let session = conn
                .create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap()
                .id;
            conn.execute(
                "INSERT INTO leases(session_id,client_id,generation,expires_at,updated_at,owner_user)
                 VALUES(?1,'web-1',1,?2,0,'alice')",
                rusqlite::params![session, now_ms() + 60_000],
            )
            .unwrap();
            let me = Identity {
                user: "alice".into(),
                device_id: None,
                management_authorized: false,
            };
            crate::clients::record(&conn, &me, "web-1", Some("Office iMac"), &HeaderMap::new())
                .unwrap();
            session
        };
        let node = crate::nodes::ConnectedNode {
            updater: None,
            host: None,
            id: "node".into(),
            role: pirc_protocol::NodeRole::Node,
            modes: vec![directory()],
            workspaces: vec![pirc_protocol::RegisteredWorkspace {
                checkpoint_private: false,
                id: "repo".into(),
                display_name: "Repo".into(),
                mode: directory(),
                roles: None,
                repo: None,
                ledger_key: None,
            }],
            connected_at: now_ms(),
            last_seen_at: now_ms(),
            added: Default::default(),
        };
        let soon = now_ms() + 60_000;
        app.nodes.set_test_node(node, move |request| {
            let row = |id: &str, status: &str, kind: &str, request: Value, answered: Value| {
                json!({ "interaction": { "id": id, "rpcId": "rpc", "sessionId": "r1",
                    "runnerEpoch": 3, "kind": kind, "status": status, "request": request,
                    "expiresAt": soon, "answeredBy": answered, "resolvedAt": 77 } })
            };
            let (status, body) = match request.url.as_str() {
                "/api/sessions/r1/interactions/ask" => (
                    200,
                    row(
                        "ask",
                        "pending",
                        "select",
                        json!({ "title": "Which?", "options": ["A", "B"] }),
                        Value::Null,
                    ),
                ),
                "/api/sessions/r1/interactions/done" => (
                    200,
                    row(
                        "done",
                        "answered",
                        "confirm",
                        json!({ "title": "Go?" }),
                        json!("web-1"),
                    ),
                ),
                "/api/sessions/r1/interactions/gone" => (
                    200,
                    row(
                        "gone",
                        "stale",
                        "input",
                        json!({ "title": "Name?" }),
                        Value::Null,
                    ),
                ),
                _ => (
                    404,
                    json!({ "error": { "code": "not_found", "message": "Interaction not found" } }),
                ),
            };
            Ok(pirc_protocol::NodeHttpResponse {
                status,
                body: Some(body),
            })
        });
        let read = |id: &str, user: &str| {
            let (app, path, user) = (
                app.clone(),
                format!("/api/sessions/{session}/interactions/{id}"),
                user.to_owned(),
            );
            async move { crate::test_support::call(&app, "GET", &path, Some(&user), None, None).await }
        };
        let (status, ask) = read("ask", "alice").await;
        assert_eq!(status, 200, "{ask}");
        assert_eq!(ask["state"], "pending");
        assert_eq!(ask["sessionName"], "New session");
        assert_eq!(ask["epoch"], "3");
        assert_eq!(ask["question"]["title"], "Which?");
        assert_eq!(
            ask["choices"],
            json!([{ "id": "A", "label": "A" }, { "id": "B", "label": "B" }])
        );
        assert_eq!(ask["expiresAt"], soon);
        assert_eq!(ask["controlHolder"]["name"], "Office iMac");
        assert_eq!(ask["controlHolder"]["clientId"], "web-1");
        assert_eq!(ask["answeredBy"], Value::Null);
        assert_eq!(ask.get("history"), None, "no snapshot");

        let (_, done) = read("done", "alice").await;
        assert_eq!(done["state"], "answered");
        assert_eq!(done["choices"], json!([]));
        assert_eq!(
            done["answeredBy"],
            json!({ "deviceName": "Office iMac", "at": 77 })
        );
        assert_eq!(read("gone", "alice").await.1["state"], "expired");
        assert_eq!(read("nothing", "alice").await.0, 404);
        assert_eq!(read("ask", "bob").await.0, 403, "another user's session");

        // A live lease of a client the Gateway has no record of still names
        // its clientId, so the phone does not read it as free.
        app.db
            .lock()
            .execute(
                "UPDATE leases SET client_id='phone-2' WHERE session_id=?1",
                [&session],
            )
            .unwrap();
        let (_, unknown) = read("ask", "alice").await;
        assert_eq!(unknown["controlHolder"], json!({ "clientId": "phone-2" }));

        // An expired lease has no holder.
        app.db
            .lock()
            .execute(
                "UPDATE leases SET expires_at=1 WHERE session_id=?1",
                [&session],
            )
            .unwrap();
        assert_eq!(read("ask", "alice").await.1["controlHolder"], Value::Null);
    }

    fn payload(value: Value) -> Result<Value, ApiError> {
        let Value::Object(map) = value else {
            unreachable!()
        };
        command_payload(map).map(Value::Object)
    }

    #[tokio::test]
    async fn models_list_each_models_thinking_levels_and_the_default_model() {
        let (app, _dir) = crate::test_support::app_with_catalog(json!({
            "providers": { "p": {
                "api": "openai-completions", "baseUrl": "https://model.invalid",
                "models": [
                    { "id": "both", "reasoning": true,
                      "thinkingLevelMap": { "xhigh": "xhigh", "max": "max" } },
                    { "id": "plain" },
                ] } },
            "defaultModel": { "provider": "p", "id": "both", "thinking": "high" }
        }));
        let (code, body) =
            crate::test_support::call(&app, "GET", "/api/models", Some("alice"), None, None).await;
        assert_eq!(code, 200);
        assert_eq!(
            body["models"][0]["thinkingLevels"],
            json!(["minimal", "low", "medium", "high", "xhigh", "max"])
        );
        assert_eq!(body["models"][1]["thinkingLevels"], json!([]));
        assert_eq!(
            body["defaultModel"],
            json!({ "provider": "p", "id": "both", "thinking": "high" })
        );

        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let (code, body) =
            crate::test_support::call(&app, "GET", "/api/models", Some("alice"), None, None).await;
        assert_eq!(code, 200);
        assert_eq!(body["defaultModel"], Value::Null);
    }

    #[test]
    fn folder_grant_routes_are_relayed_and_nothing_else_under_them() {
        assert!(relayed_get("grants"));
        assert!(relayed_post("grants"));
        assert!(relayed_post("grants/grant-1/revoke"));
        for rest in [
            "grants/grant-1",
            "grants//revoke",
            "grants/a/b/revoke",
            "grants/x/delete",
        ] {
            assert!(!relayed_post(rest), "{rest}");
        }
        assert!(!relayed_get("grants/grant-1/revoke"));
    }

    #[test]
    fn command_payloads_are_bounded() {
        assert_eq!(
            payload(json!({ "type": "prompt", "message": "hi", "uploadIds": ["u"], "extra": [1] }))
                .unwrap(),
            json!({ "type": "prompt", "message": "hi", "uploadIds": ["u"] })
        );
        assert_eq!(
            payload(json!({ "type": "send_now", "queue": "steering", "index": 2, "message": "x" }))
                .unwrap(),
            json!({ "type": "send_now", "queue": "steering", "index": 2, "message": "x" })
        );
        for command in [
            json!({"type": "edit_message", "entryId": "1234abcd", "message": "revised"}),
            json!({"type": "switch_branch", "entryId": "1234abcd"}),
        ] {
            assert_eq!(payload(command.clone()).unwrap(), command);
        }
        assert!(
            payload(
                json!({"type": "switch_branch", "entryId": "x".repeat(COMMAND_STRING_MAX + 1)})
            )
            .is_err()
        );
        let long = "a".repeat(COMMAND_MESSAGE_MAX + 1);
        assert!(payload(json!({ "type": "prompt", "message": long })).is_err());
        let many: Vec<String> = (0..=COMMAND_UPLOADS_MAX).map(|i| i.to_string()).collect();
        assert!(payload(json!({ "type": "prompt", "message": "x", "uploadIds": many })).is_err());
        let model = "m".repeat(COMMAND_STRING_MAX + 1);
        assert!(
            payload(json!({ "type": "set_model", "provider": "p", "modelId": model })).is_err()
        );
        assert!(payload(json!({ "type": "prompt", "message": { "nested": true } })).is_err());
        assert_eq!(
            payload(json!({ "type": "set_approval_mode", "mode": "read-only" })).unwrap(),
            json!({ "type": "set_approval_mode", "mode": "read-only" })
        );
    }
}
