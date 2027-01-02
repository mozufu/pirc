//! C6a per-conversation folder grants and deny. Grants feed the existing
//! session sandbox policy, so every backend that enforces that policy enforces
//! them.
//!
//! A folder that is added or removed applies from the next message (P90):
//! what runs, and a terminal that is open, keeps what it had, and
//! [`waiting`] says so until then. A deny, and the end of one, fences
//! immediately: the runner and isolated terminals stop and the next start
//! uses the new policy. Host execution ignores the sandbox, so it is refused
//! while any deny is active.
//!
//! Folders come from `PIRC_GRANT_ROOTS`, or, without it, from the home
//! folder of the node's user, except what the folder chooser never shows
//! ([`crate::host_folders`]).
use crate::{
    error::{ApiError, ApiResult},
    router::{Request, Response},
    runner::Runner,
    services::Node,
    store::Store,
    util::{now_ms, prefix_uuid},
};
use rusqlite::{Connection, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Access {
    Read,
    Write,
    Deny,
}
impl Access {
    fn text(self) -> &'static str {
        match self {
            Access::Read => "read",
            Access::Write => "write",
            Access::Deny => "deny",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FolderGrant {
    pub grant_id: String,
    pub path: PathBuf,
    pub access: Access,
    pub created_at: i64,
}

/// The conversation's active grants, oldest first.
pub(crate) fn active(db: &Connection, session: &str) -> ApiResult<Vec<FolderGrant>> {
    Ok(db
        .prepare("SELECT grant_id,path,access,created_at FROM folder_grants WHERE session_id=?1 AND revoked_at IS NULL ORDER BY created_at,grant_id")?
        .query_map([session], |r| {
            let access: String = r.get(2)?;
            Ok(FolderGrant {
                grant_id: r.get(0)?,
                path: PathBuf::from(r.get::<_, String>(1)?),
                access: match access.as_str() {
                    "write" => Access::Write,
                    "deny" => Access::Deny,
                    _ => Access::Read,
                },
                created_at: r.get(3)?,
            })
        })?
        .collect::<Result<_, _>>()?)
}
/// What a set of grants means to a sandbox, comparable: a folder that was
/// removed and added again changes nothing.
pub(crate) type Folders = std::collections::BTreeSet<(PathBuf, Access)>;

pub(crate) fn folders(grants: &[FolderGrant]) -> Folders {
    grants
        .iter()
        .map(|grant| (grant.path.clone(), grant.access))
        .collect()
}

/// Whether the conversation's agent still runs with other folders than it
/// has now. The agent is looked up before the store is locked, never after.
pub(crate) fn waiting(runner: Option<&Runner>, db: &Connection) -> ApiResult<bool> {
    let Some(runner) = runner.filter(|runner| runner.alive()) else {
        return Ok(false);
    };
    let now = folders(&active(db, runner.session_id())?);
    Ok(runner.folders().is_some_and(|had| *had != now))
}

/// The grant set a transition freezes with its reviewed target; None without
/// grants, so reviews frozen before grants existed still match.
pub(crate) fn frozen(db: &Connection, session: &str) -> ApiResult<Option<Value>> {
    let grants = active(db, session)?;
    Ok((!grants.is_empty()).then(|| {
        json!(
            grants
                .iter()
                .map(|g| json!({"grantId":g.grant_id,"path":g.path,"access":g.access.text()}))
                .collect::<Vec<_>>()
        )
    }))
}
/// Whether host execution must be refused: the host ignores sandbox denies.
pub(crate) fn has_deny(db: &Connection, session: &str) -> ApiResult<bool> {
    Ok(db.query_row(
        "SELECT EXISTS(SELECT 1 FROM folder_grants WHERE session_id=?1 AND access='deny' AND revoked_at IS NULL)",
        [session],
        |r| r.get(0),
    )?)
}
pub(crate) fn require_no_deny(db: &Connection, session: &str) -> ApiResult<()> {
    if has_deny(db, session)? {
        return Err(ApiError::new(
            409,
            "folder_deny_unenforceable_on_host",
            "Host execution cannot enforce this conversation's folder deny",
        ));
    }
    Ok(())
}
impl FolderGrant {
    /// Whether the workspace at `root` (resolved) lies strictly inside this
    /// folder.
    pub(crate) fn contains_workspace(&self, root: &Path) -> bool {
        root != self.path && root.starts_with(&self.path)
    }
}
/// What each grant actually allows, with honest disclosures (C6).
pub(crate) fn effective(grants: &[FolderGrant], own_folder_only: bool) -> Value {
    let denied_by = |path: &Path| {
        grants
            .iter()
            .find(|g| g.access == Access::Deny && path.starts_with(&g.path))
            .map(|g| g.grant_id.clone())
    };
    let entries: Vec<Value> = grants
        .iter()
        .map(|g| {
            let deny = if g.access == Access::Deny {
                None
            } else {
                denied_by(&g.path)
            };
            let writable_via = (g.access == Access::Read)
                .then(|| {
                    grants
                        .iter()
                        .find(|w| w.access == Access::Write && g.path.starts_with(&w.path))
                        .map(|w| w.grant_id.clone())
                })
                .flatten();
            json!({"grantId":g.grant_id,"path":g.path,"access":g.access.text(),
                "effective":if deny.is_some() {"deny"} else if writable_via.is_some() {"write"} else {g.access.text()},
                "deniedBy":deny,"writableVia":writable_via})
        })
        .collect();
    json!({"version":1,"grants":entries,
        "disclosures":if own_folder_only {json!([])} else {json!(["reads_outside_private_dirs_are_not_restricted"])},
        "hostExecutionRefused":grants.iter().any(|g| g.access == Access::Deny)})
}

fn refused(status: u16, code: &'static str, message: &str) -> ApiError {
    ApiError::new(status, code, message)
}
fn canonical(path: &str) -> ApiResult<PathBuf> {
    let path = Path::new(path);
    if !path.is_absolute() {
        return Err(ApiError::invalid_input());
    }
    let real = std::fs::canonicalize(path)
        .map_err(|_| refused(404, "folder_not_found", "The folder does not exist"))?;
    if !real.is_dir() {
        return Err(refused(
            400,
            "folder_not_a_directory",
            "Only folders can be granted",
        ));
    }
    Ok(real)
}
/// `narrowing` changes (deny, revoke) stay possible while a transition is
/// pending: removing access must never wait. They make its frozen target stale,
/// so it cannot install without a new review (C1 O5). Widening waits.
fn session_and_lease(
    db: &Connection,
    request: &Request,
    body: &Value,
    narrowing: bool,
) -> ApiResult<crate::store::SessionRow> {
    let session = db.claim_session(
        request.param("id").unwrap_or_default(),
        &request.user,
        false,
    )?;
    let client = body["clientId"]
        .as_str()
        .ok_or_else(ApiError::invalid_input)?;
    let generation = body["generation"]
        .as_i64()
        .ok_or_else(ApiError::invalid_input)?;
    db.validate_lease(&session.id, client, generation)?;
    match crate::execution_fences::require_open(db, &session.id) {
        Err(error) if !(narrowing && error.code == "environment_transition_pending") => {
            return Err(error);
        }
        _ => {}
    }
    Ok(session)
}
/// New epoch: approvals and requests of the old policy stop being valid.
fn advance_epoch(db: &Connection, session: &str) -> ApiResult<()> {
    db.execute(
        "UPDATE sessions SET runner_epoch=runner_epoch+1,updated_at=?2 WHERE id=?1",
        params![session, now_ms()],
    )?;
    let epoch = db.get_session(session)?.runner_epoch;
    db.stale_epoch_interactions(session, epoch)?;
    Ok(())
}
/// Immediate fence of a deny (decision 3): stop the runner and live terminals so the
/// next start uses the new policy. Stopped work is not restarted.
async fn fence(node: &Node, session: &str) -> Value {
    let runner = node
        .runners
        .get(session)
        .is_some_and(|runner| runner.alive());
    let runner_stopped = if runner {
        node.runners.stop_session(session).await.is_ok()
    } else {
        false
    };
    let terminals = !node.terminals.list(session).is_empty();
    let terminals_stopped = if terminals {
        node.terminals.stop_live(session).await.is_ok()
    } else {
        false
    };
    json!({"runnerWasLive":runner,"runnerStopped":runner_stopped,
        "terminalsWereLive":terminals,"terminalsStopped":terminals_stopped,
        "confirmsContainment":node.sandbox.contains_descendants()})
}
/// Effective access plus whether active denies are provably enforced (C2 R5).
/// Retained unprovable risks (host effects, uncontained descendants) may still
/// reach a denied folder; an acknowledged switch does not change that.
fn access_view(node: &Node, session: &str) -> ApiResult<Value> {
    let runner = node.runners.get(session);
    let db = &*node.db.lock();
    let grants = active(db, session)?;
    // A read-only folder around the workspace does not take the workspace's
    // own write access away; say so beside it.
    let workspace = db.session_workspace(&db.get_session(session)?)?;
    let mut view = effective(&grants, crate::standalone::is(&workspace.id));
    view["appliesNextMessage"] = json!(waiting(runner.as_deref(), db)?);
    let root = std::fs::canonicalize(&workspace.canonical_path).ok();
    for (entry, grant) in view["grants"]
        .as_array_mut()
        .into_iter()
        .flatten()
        .zip(&grants)
    {
        if grant.access == Access::Read
            && root
                .as_deref()
                .is_some_and(|root| grant.contains_workspace(root))
        {
            entry["workspaceStaysWritable"] = json!(true);
        }
    }
    if grants.iter().any(|g| g.access == Access::Deny) {
        let evaluation =
            crate::execution_fences::revocation::evaluate(node, db, session, "released")?;
        view["denyEnforcement"] = json!({
            "status":if evaluation.items_total == 0 {"confirmed"} else {"unproven"},
            "risksTotal":evaluation.items_total,"digest":evaluation.digest});
    }
    Ok(view)
}
fn reply(
    node: &Node,
    session: &str,
    grant: Option<Value>,
    fence: Option<Value>,
) -> ApiResult<Response> {
    let view = access_view(node, session)?;
    Ok(Response::json(
        json!({"grant":grant,"effectiveAccess":view,"fence":fence}),
    ))
}

pub async fn list(node: Node, request: Request) -> ApiResult<Response> {
    let session = node
        .db
        .lock()
        .claim_session(
            request.param("id").unwrap_or_default(),
            &request.user,
            false,
        )?
        .id;
    let view = access_view(&node, &session)?;
    Ok(Response::json(json!({"grantsEnabled":true,
        "grantsFrom":if node.config.grant_roots.is_empty() {"home"} else {"roots"},
        "effectiveAccess":view})))
}

/// A folder that may be given to a conversation, looked up before anything is
/// locked.
pub(crate) struct Wanted {
    pub(crate) path: PathBuf,
    /// As the user reads it.
    pub(crate) display: String,
    access: Access,
    /// It lies where this node gives folders from.
    offered: bool,
}

impl Wanted {
    pub(crate) fn find(node: &Node, path: &str, access: Access) -> ApiResult<Self> {
        let scope = crate::host_folders::Scope::of(node)?;
        if node.config.grant_roots.is_empty() {
            return match scope.takes_grant(path) {
                Ok(path) => Ok(Self {
                    display: scope.display(&path),
                    path,
                    access,
                    offered: true,
                }),
                // What a deny may close beyond that: a folder of the
                // workspace, wherever it lies.
                Err(error) if access == Access::Deny => {
                    let path = canonical(path).map_err(|_| error)?;
                    not_private(node, &path)?;
                    Ok(Self {
                        display: scope.display(&path),
                        path,
                        access,
                        offered: false,
                    })
                }
                Err(error) => Err(error),
            };
        }
        let path = canonical(&scope.expand(path)?.to_string_lossy())?;
        not_private(node, &path)?;
        let offered = node
            .config
            .grant_roots
            .iter()
            .filter_map(|root| std::fs::canonicalize(root).ok())
            .any(|root| path.starts_with(root));
        Ok(Self {
            display: scope.display(&path),
            path,
            access,
            offered,
        })
    }

    /// Record it for `session`: the grant, and whether it is a new one. A
    /// deny makes a new epoch.
    pub(crate) fn add(
        &self,
        node: &Node,
        db: &Connection,
        session: &crate::store::SessionRow,
        client: &str,
    ) -> ApiResult<(FolderGrant, bool)> {
        let (path, access) = (&self.path, self.access);
        let grants = active(db, &session.id)?;
        let allowed = self.offered
            || access == Access::Deny && {
                let workspace = db.session_workspace(session)?;
                let mode = node.workspace_mode(&workspace)?;
                let cwd = crate::chat::session_root(&workspace, &session.id, &mode)?;
                std::fs::canonicalize(&cwd).is_ok_and(|cwd| path.starts_with(cwd))
                    || grants
                        .iter()
                        .any(|g| g.access != Access::Deny && path.starts_with(&g.path))
            };
        if !allowed {
            return Err(refused(
                403,
                "folder_outside_grant_roots",
                "This folder is outside the Node's grant roots",
            ));
        }
        if let Some(existing) = grants
            .iter()
            .find(|g| g.path == *path && g.access == access)
        {
            return Ok((existing.clone(), false));
        }
        let grant = FolderGrant {
            grant_id: prefix_uuid("grant"),
            path: path.clone(),
            access,
            created_at: now_ms(),
        };
        crate::store::atomic(db, |tx| {
            // One right for one folder: "May write" takes the place of
            // "read only", and the other way round.
            if access != Access::Deny {
                tx.execute(
                    "UPDATE folder_grants SET revoked_at=?3 WHERE session_id=?1 AND path=?2 AND access<>'deny' AND revoked_at IS NULL",
                    params![session.id, path.to_string_lossy(), grant.created_at],
                )?;
            }
            tx.execute(
                "INSERT INTO folder_grants(grant_id,session_id,path,access,client_id,created_at) VALUES(?1,?2,?3,?4,?5,?6)",
                params![
                    grant.grant_id,
                    session.id,
                    path.to_string_lossy(),
                    access.text(),
                    client,
                    grant.created_at
                ],
            )?;
            if access == Access::Deny {
                advance_epoch(tx, &session.id)?;
            }
            Ok(())
        })?;
        Ok((grant, true))
    }
}

/// pirc's own state is never given, nor a folder around it.
fn not_private(node: &Node, path: &Path) -> ApiResult<()> {
    let private = [&node.config.state_dir, &node.config.sessions_dir]
        .into_iter()
        .filter_map(|dir| std::fs::canonicalize(dir).ok())
        .any(|dir| path.starts_with(&dir) || dir.starts_with(path));
    if private {
        return Err(refused(
            403,
            "folder_private",
            "Node state cannot be granted",
        ));
    }
    Ok(())
}

pub async fn create(node: Node, request: Request) -> ApiResult<Response> {
    let body = request.json().clone();
    let access = match body["access"].as_str() {
        Some("read") => Access::Read,
        Some("write") => Access::Write,
        Some("deny") => Access::Deny,
        _ => return Err(ApiError::invalid_input()),
    };
    let wanted = Wanted::find(
        &node,
        body["path"].as_str().ok_or_else(ApiError::invalid_input)?,
        access,
    )?;
    let client = body["clientId"].as_str().unwrap_or_default();
    let (session, grant, added) = {
        let db = node.db.lock();
        let session = session_and_lease(&db, &request, &body, access == Access::Deny)?;
        let (grant, added) = wanted.add(&node, &db, &session, client)?;
        (session.id, grant, added)
    };
    let fence = match access {
        Access::Deny if added => Some(fence(&node, &session).await),
        _ => None,
    };
    reply(&node, &session, Some(json!(grant)), fence)
}

pub async fn revoke(node: Node, request: Request) -> ApiResult<Response> {
    let body = request.json().clone();
    let id = request.param("grant").unwrap_or_default().to_owned();
    let (session, fenced) = {
        let db = node.db.lock();
        let session = session_and_lease(&db, &request, &body, true)?;
        // While the conversation is moved to another place, a change of its
        // folders has to be noticed there too: the new epoch tells.
        let fenced = crate::execution_fences::require_open(&db, &session.id).is_err()
            || active(&db, &session.id)?
                .iter()
                .any(|grant| grant.grant_id == id && grant.access == Access::Deny);
        let changed = crate::store::atomic(&db, |tx| {
            let n = tx.execute(
                "UPDATE folder_grants SET revoked_at=?3 WHERE grant_id=?1 AND session_id=?2 AND revoked_at IS NULL",
                params![id, session.id, now_ms()],
            )?;
            if n == 1 && fenced {
                advance_epoch(tx, &session.id)?;
            }
            Ok(n == 1)
        })?;
        if !changed {
            let known: bool = db.query_row(
                "SELECT EXISTS(SELECT 1 FROM folder_grants WHERE grant_id=?1 AND session_id=?2)",
                params![id, session.id],
                |r| r.get(0),
            )?;
            if !known {
                return Err(refused(404, "grant_not_found", "Grant not found"));
            }
            drop(db);
            return reply(&node, &session.id, None, None);
        }
        (session.id, fenced)
    };
    let fence = if fenced {
        Some(fence(&node, &session).await)
    } else {
        None
    };
    reply(
        &node,
        &session,
        Some(json!({"grantId":id,"revoked":true})),
        fence,
    )
}

#[cfg(test)]
mod tests;
