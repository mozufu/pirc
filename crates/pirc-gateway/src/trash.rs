//! The trash (P86). Deleting a Work conversation, a pot or a group puts it
//! here: everything in it stops at once, no list or agent sees it, and for
//! [`KEEP_DAYS`] it can be brought back as it was. Then, or when the user
//! asks for it, it is removed for good, which waits for a host that is away.
//!
//! The rows of what was deleted stay where they are; `trash/schema.sql` names
//! them. Each step leaves a record with who, what kind, which id and when,
//! that Activity lists and no request removes.
//!
//! `GET /api/trash`, `DELETE /api/trash` (empty it), `DELETE
//! /api/trash/{kind}/{id}` and `POST /api/trash/{kind}/{id}/restore`,
//! announced as `features.trash`.

use std::sync::Weak;
use std::time::Duration;

use axum::Json;
use axum::extract::{Extension, Path, Query, State};
use axum::routing::{delete, get, post};
use pirc_protocol::HttpMethod;
use rusqlite::{Connection, OptionalExtension as _, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::app::{App, AppState};
use crate::auth::Identity;
use crate::db::{Store as _, atomic};
use crate::error::{ApiError, ApiResult};
use crate::pots::store::text_enum;
use crate::pots::{retire, store, threads};
use crate::util::{new_id, now_ms};

/// How long something can be brought back.
pub const KEEP_DAYS: i64 = 30;
const DAY_MS: i64 = 86_400_000;
/// How long a record stays at least, whatever the user's retention is: a
/// shorter one must not hide that something was deleted.
const RECORD_DAYS: i64 = 90;
/// A host is told to stop twice: what was on its way to it when something was
/// deleted can arrive after the first time.
const HALTS: i64 = 2;
const SWEEP: Duration = Duration::from_secs(30);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Work,
    Pot,
    Group,
}
text_enum!(Kind { Work = "work", Pot = "pot", Group = "group" });

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    Trashed,
    Restored,
    Removed,
}
text_enum!(Action { Trashed = "trashed", Restored = "restored", Removed = "removed" });

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Actor {
    User,
    Time,
}
text_enum!(Actor { User = "user", Time = "time" });

/// Who asks: the user, from a paired device or a browser.
#[derive(Clone, Copy, Debug)]
pub struct By<'a> {
    pub owner: &'a str,
    pub device: Option<&'a str>,
}

impl<'a> From<&'a Identity> for By<'a> {
    fn from(identity: &'a Identity) -> Self {
        Self {
            owner: &identity.user,
            device: identity.device_id.as_deref(),
        }
    }
}

#[derive(Clone, Debug)]
struct Row {
    kind: Kind,
    id: String,
    owner: String,
    deleted_at: i64,
    purge_at: i64,
    removing: bool,
    remove_folder: bool,
    problem: Option<String>,
}

const ROW: &str = "SELECT kind,ref,owner_user,deleted_at,purge_at,state='removing',remove_folder,problem FROM trash";

fn row(r: &rusqlite::Row<'_>) -> rusqlite::Result<Row> {
    Ok(Row {
        kind: r.get(0)?,
        id: r.get(1)?,
        owner: r.get(2)?,
        deleted_at: r.get(3)?,
        purge_at: r.get(4)?,
        removing: r.get(5)?,
        remove_folder: r.get(6)?,
        problem: r.get(7)?,
    })
}

fn find(conn: &Connection, owner: &str, kind: Kind, id: &str) -> ApiResult<Row> {
    conn.query_row(
        &format!("{ROW} WHERE kind=?1 AND ref=?2 AND owner_user=?3"),
        params![kind, id, owner],
        row,
    )
    .optional()?
    .ok_or_else(|| ApiError::not_found("That is not in the trash"))
}

pub fn contains(conn: &Connection, kind: Kind, id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM trash WHERE kind=?1 AND ref=?2)",
        params![kind, id],
        |r| r.get(0),
    )?)
}

/// Whether nothing of `wake_id` is to be shown: its pot or its group is here.
pub fn hides_wake(conn: &Connection, wake_id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM pot_wakes w JOIN trash t
           ON (t.kind='group' AND t.ref=w.thread_id) OR (t.kind='pot' AND t.ref=w.pot_id)
         WHERE w.id=?1)",
        [wake_id],
        |r| r.get(0),
    )?)
}

/// For a query of what conversations left behind, such as memory: nothing of
/// one that is here. `column` holds the conversation's id or NULL.
pub fn not_from(column: &str) -> String {
    format!("({column} IS NULL OR {column} NOT IN (SELECT ref FROM trash WHERE kind='work'))")
}

/// What was being sent to this pot went out after it was put here: its host
/// is told to stop once more.
pub fn halt_again(conn: &Connection, pot_id: &str) -> ApiResult<()> {
    conn.execute(
        "UPDATE trash SET halts=max(halts,1) WHERE kind='pot' AND ref=?1",
        [pot_id],
    )?;
    Ok(())
}

/// A conversation in the trash takes nothing.
pub fn require_not_here(conn: &Connection, session_id: &str) -> ApiResult<()> {
    if contains(conn, Kind::Work, session_id)? {
        return Err(ApiError::new(
            409,
            "in_trash",
            "This conversation is in the trash. Restore it first",
        ));
    }
    Ok(())
}

/// Whether the folder of this conversation goes with its final removal.
pub fn removes_folder(conn: &Connection, session_id: &str) -> ApiResult<bool> {
    Ok(conn
        .query_row(
            "SELECT remove_folder FROM trash WHERE kind='work' AND ref=?1",
            [session_id],
            |r| r.get(0),
        )
        .optional()?
        .unwrap_or(false))
}

/// Whether this conversation has a folder of its own and no project.
fn without_project(conn: &Connection, session_id: &str) -> ApiResult<bool> {
    let workspace = conn.get_session(session_id)?.workspace_id;
    Ok(!crate::workspace_removal::removed(conn, &workspace)?
        && crate::standalone_work::is(&conn.get_workspace(&workspace)?))
}

/// What the node is asked beside a deletion; a node before it knows the
/// question keeps the folder.
pub fn folder_query(conn: &Connection, session_id: &str) -> ApiResult<&'static str> {
    Ok(if removes_folder(conn, session_id)? {
        "?folder=remove"
    } else {
        ""
    })
}

/// Why the node did not remove a conversation: its own code, such as
/// `work_folder_kept` for a folder that it could not remove.
pub fn refusal(answer: &pirc_protocol::NodeHttpResponse) -> &str {
    answer
        .body
        .as_ref()
        .and_then(|body| body.pointer("/error/code"))
        .and_then(Value::as_str)
        .filter(|code| code.len() <= 64)
        .filter(|code| code.bytes().all(|b| b.is_ascii_lowercase() || b == b'_'))
        .unwrap_or("node_cleanup_unavailable")
}

/// Why the final removal of this conversation did not go through yet.
pub fn note_problem(conn: &Connection, session_id: &str, code: &str) -> ApiResult<()> {
    conn.execute(
        "UPDATE trash SET problem=?2 WHERE kind='work' AND ref=?1",
        params![session_id, code],
    )?;
    Ok(())
}

fn record(
    conn: &Connection,
    by: By<'_>,
    actor: Actor,
    (action, kind, id): (Action, Kind, &str),
    at: i64,
) -> ApiResult<()> {
    conn.execute(
        "INSERT INTO deletion_records(id,owner_user,at,action,kind,ref,actor,device_id)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8)",
        params![
            new_id("del"),
            by.owner,
            at,
            action,
            kind,
            id,
            actor,
            by.device
        ],
    )?;
    Ok(())
}

/// The log names what happened to what by its id, never by its name.
fn log(event: &'static str, message: &str, kind: Kind, id: &str, device: Option<&str>) {
    crate::log::info_event(event, format!("a {} {message}", noun(kind)))
        .id(
            match kind {
                Kind::Work => "session",
                Kind::Pot => "pot",
                Kind::Group => "thread",
            },
            id,
        )
        .maybe_id("device", device)
        .emit();
}

fn noun(kind: Kind) -> &'static str {
    match kind {
        Kind::Work => "conversation",
        Kind::Pot => "pot",
        Kind::Group => "group",
    }
}

/// Put something here, in the transaction that stops what the Gateway itself
/// runs of it.
pub fn put(conn: &Connection, by: By<'_>, kind: Kind, id: &str, folder: bool) -> ApiResult<()> {
    let now = now_ms();
    conn.execute(
        "INSERT INTO trash(kind,ref,owner_user,deleted_at,purge_at,halts,remove_folder)
         VALUES(?1,?2,?3,?4,?5,?6,?7)",
        params![
            kind,
            id,
            by.owner,
            now,
            now + KEEP_DAYS * DAY_MS,
            if kind == Kind::Group { 0 } else { HALTS },
            folder
        ],
    )?;
    record(conn, by, Actor::User, (Action::Trashed, kind, id), now)?;
    log(
        "moved_to_trash",
        "was moved to the trash",
        kind,
        id,
        by.device,
    );
    Ok(())
}

/// Delete a Work conversation: it goes to the trash, and its runs end.
pub fn put_work(app: &App, identity: &Identity, session_id: &str, folder: bool) -> ApiResult<()> {
    let conn = app.db.lock();
    let session = conn.claim_session(session_id, &identity.user, true)?;
    let workspace = conn.get_workspace(&session.workspace_id)?;
    if !app.require_mode(&workspace)?.delete_sessions {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "Conversations in this workspace cannot be deleted",
        ));
    }
    if contains(&conn, Kind::Work, session_id)? {
        return Ok(());
    }
    atomic(&conn, |conn| {
        put(
            conn,
            identity.into(),
            Kind::Work,
            session_id,
            folder && crate::standalone_work::is(&workspace),
        )?;
        // A schedule's run in it ends with it; the schedule goes on.
        crate::db::end_schedule_runs(conn, session_id)?;
        conn.execute("DELETE FROM leases WHERE session_id=?1", [session_id])?;
        Ok(())
    })?;
    drop(conn);
    app.events.publish(
        session_id,
        session.runner_epoch,
        "session_deleted",
        json!({ "sessionId": session_id }),
    );
    app.sessions_changed(Some(&identity.user));
    app.schedules_changed(&identity.user);
    app.memory_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok(())
}

/// Tell the hosts that are connected to stop what runs in the trash.
pub async fn halt_waiting(app: &AppState) {
    type Halt = (Kind, String, String, String, String);
    let waiting: rusqlite::Result<Vec<Halt>> = {
        let conn = app.db.lock();
        conn.prepare(
            "SELECT t.kind,t.ref,t.owner_user,s.node_id,s.pi_session_id
             FROM trash t JOIN sessions s ON s.id=CASE t.kind WHEN 'work' THEN t.ref
               ELSE (SELECT session_id FROM pot_runtime WHERE pot_id=t.ref) END
             WHERE t.halts>0 AND t.kind IN ('work','pot')
               AND s.node_id IS NOT NULL AND s.pi_session_id IS NOT NULL",
        )
        .and_then(|mut statement| {
            statement
                .query_map([], |r| {
                    Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
                })
                .and_then(Iterator::collect)
        })
    };
    let Ok(waiting) = waiting else {
        crate::log::warn_event("trash_failed", "the trash could not be read").emit();
        return;
    };
    let halts = waiting
        .into_iter()
        .filter(|(_, _, _, node, _)| app.nodes.get(node).is_some())
        .map(|(kind, id, owner, node, remote)| async move {
            if halt(app, &owner, &node, &remote).await {
                let _ = app.db.lock().execute(
                    "UPDATE trash SET halts=halts-1 WHERE kind=?1 AND ref=?2 AND halts>0",
                    params![kind, id],
                );
            }
        });
    futures_util::future::join_all(halts).await;
}

/// Whether the node stopped what runs in its session.
async fn halt(app: &AppState, owner: &str, node: &str, remote: &str) -> bool {
    let ask = async |rest: &str, payload: Value| {
        app.nodes
            .request(
                node,
                pirc_protocol::NodeHttpRequest {
                    method: HttpMethod::Post,
                    url: format!(
                        "/api/sessions/{}/{rest}",
                        crate::routes::urlencoding_component(remote)
                    ),
                    user: owner.to_owned(),
                    payload: Some(payload),
                    body_base64: None,
                    content_type: None,
                },
            )
            .await
    };
    let Ok(answer) = ask("halt", json!({})).await else {
        return false;
    };
    if crate::standalone_work::unknown_route(&answer) {
        // A node before this one only ends the run.
        let stop = json!({
            "commandId": new_id("cmd"),
            "clientId": "gateway",
            "generation": 0,
            "payload": { "type": "stop" },
        });
        // Refused when nothing runs.
        return ask("commands", stop)
            .await
            .is_ok_and(|answer| answer.status < 500);
    }
    // The node may have no such session (any more).
    answer.status < 400 || answer.status == 404
}

/// The hosts whose data the final removal needs. One that the Gateway no
/// longer knows can never return, and is not waited for.
fn hosts(app: &App, conn: &Connection, kind: Kind, id: &str) -> ApiResult<Vec<String>> {
    let sql = match kind {
        Kind::Work => "SELECT node_id FROM sessions WHERE id=?1 AND node_id IS NOT NULL",
        Kind::Pot => {
            "SELECT DISTINCT s.node_id FROM sessions s WHERE s.node_id IS NOT NULL AND s.id IN (
               SELECT session_id FROM pot_runtime WHERE pot_id=?1
               UNION SELECT session_id FROM pot_past_sessions WHERE pot_id=?1)"
        }
        Kind::Group => return Ok(Vec::new()),
    };
    let nodes: Vec<String> = conn
        .prepare(sql)?
        .query_map([id], |r| r.get(0))?
        .collect::<Result<_, _>>()?;
    Ok(nodes
        .into_iter()
        .filter(|node| app.config.node_tokens.contains_key(node) || app.nodes.get(node).is_some())
        .collect())
}

fn away(app: &App, conn: &Connection, kind: Kind, id: &str) -> ApiResult<bool> {
    Ok(hosts(app, conn, kind, id)?
        .iter()
        .any(|node| app.nodes.get(node).is_none()))
}

/// Decide the final removal; the first decision stands.
fn decide(conn: &Connection, row: &Row, actor: Actor, device: Option<&str>) -> ApiResult<()> {
    conn.execute(
        "UPDATE trash SET state='removing',removed_by=?3,removed_device=?4
         WHERE kind=?1 AND ref=?2 AND state='trashed'",
        params![row.kind, row.id, actor, device],
    )?;
    Ok(())
}

/// One final removal at a time: the sweep, a host that returns and the user
/// can ask for the same one.
#[derive(Default)]
struct Removing(tokio::sync::Mutex<()>);

/// Remove for good what was decided; whether it is gone.
async fn remove(app: &AppState, row: &Row) -> ApiResult<bool> {
    let lock = app.slots.get_or_init(Removing::default);
    let _one = lock.0.lock().await;
    {
        let conn = app.db.lock();
        if !contains(&conn, row.kind, &row.id)? {
            return Ok(true);
        }
        if away(app, &conn, row.kind, &row.id)? {
            return Ok(false);
        }
    }
    let gone = match row.kind {
        Kind::Group => {
            threads::delete_group(&app.db.lock(), &row.owner, &row.id)?;
            app.threads_changed(&row.owner);
            true
        }
        Kind::Pot => {
            let removed = retire::remove(&mut app.db.lock(), &row.owner, &row.id)?;
            crate::pots::api::pot_removed(app, &row.owner, &row.id, &removed).await;
            true
        }
        Kind::Work => {
            let host = hosts(app, &app.db.lock(), row.kind, &row.id)?;
            if host.is_empty() {
                crate::routes::forget_session(app, &row.owner, &row.id)?;
                true
            } else {
                crate::routes::remove_session(app, &row.owner, &row.id).await?
            }
        }
    };
    if gone {
        log(
            "removed_for_good",
            "was removed for good",
            row.kind,
            &row.id,
            None,
        );
        app.activity_changed(&row.owner);
    }
    Ok(gone)
}

/// [`remove`] for the sweep and for emptying: a failure is tried again.
async fn try_remove(app: &AppState, row: &Row) -> bool {
    match remove(app, row).await {
        Ok(gone) => gone,
        Err(error) => {
            crate::log::warn_event(
                "trash_removal_failed",
                format!("a {} was not removed yet", noun(row.kind)),
            )
            .id("trash", &row.id)
            .code(error.code)
            .emit();
            false
        }
    }
}

/// Decide what has been here for its time, and try again what was decided.
pub async fn sweep(app: &AppState, now: i64) {
    let rows = {
        let conn = app.db.lock();
        conn.execute(
            "UPDATE trash SET state='removing',removed_by='time' WHERE state='trashed' AND purge_at<=?1",
            [now],
        )
        .and_then(|_| {
            conn.prepare(&format!("{ROW} WHERE state='removing' ORDER BY deleted_at"))?
                .query_map([], row)?
                .collect::<rusqlite::Result<Vec<_>>>()
        })
    };
    let Ok(rows) = rows else {
        crate::log::warn_event("trash_failed", "the trash could not be read").emit();
        return;
    };
    for row in &rows {
        try_remove(app, row).await;
    }
}

/// A host connected: what was deleted while it was away, or while the
/// Gateway could not reach it, stops now and goes where that was decided.
pub async fn host_back(app: &AppState, node_id: &str) {
    let marked = app.db.lock().execute(
        "UPDATE trash SET halts=max(halts,1) WHERE EXISTS(SELECT 1 FROM sessions s
           WHERE s.node_id=?1 AND s.id=CASE trash.kind WHEN 'work' THEN trash.ref
             ELSE (SELECT session_id FROM pot_runtime WHERE pot_id=trash.ref) END)",
        [node_id],
    );
    if marked.is_ok_and(|marked| marked > 0) {
        halt_waiting(app).await;
        sweep(app, now_ms()).await;
    }
}

pub fn start(app: &AppState) {
    let weak: Weak<App> = std::sync::Arc::downgrade(app);
    crate::sweeps::spawn("trash", move || async move {
        loop {
            tokio::time::sleep(SWEEP).await;
            let Some(app) = weak.upgrade() else { return };
            halt_waiting(&app).await;
            sweep(&app, now_ms()).await;
        }
    });
}

/// `name`, or with the first free number when another one has it.
pub fn free_name(taken: &[String], name: &str, max: usize) -> String {
    let used = |name: &str| {
        taken
            .iter()
            .any(|other| other.to_lowercase() == name.to_lowercase())
    };
    if !used(name) {
        return name.to_owned();
    }
    (2..)
        .map(|n| {
            let end = format!(" {n}");
            let kept: String = name.chars().take(max - end.chars().count()).collect();
            format!("{}{end}", kept.trim_end())
        })
        .find(|name| !used(name))
        .expect("there are fewer names than numbers")
}

fn restore(app: &App, by: By<'_>, kind: Kind, id: &str) -> ApiResult<Value> {
    let conn = app.db.lock();
    let found = find(&conn, by.owner, kind, id)?;
    if found.removing {
        return Err(ApiError::new(
            409,
            "being_removed",
            "It is being removed for good",
        ));
    }
    let name = atomic(&conn, |conn| {
        // First, so that what follows reads it as any other.
        conn.execute(
            "DELETE FROM trash WHERE kind=?1 AND ref=?2",
            params![kind, id],
        )?;
        record(
            conn,
            by,
            Actor::User,
            (Action::Restored, kind, id),
            now_ms(),
        )?;
        match kind {
            Kind::Work => {
                let session = conn.get_session(id)?;
                if crate::workspace_removal::removed(conn, &session.workspace_id)? {
                    return Err(ApiError::new(
                        409,
                        "project_removed",
                        "Its project was removed from pirc. Add the project again first",
                    ));
                }
                Ok(session.name)
            }
            Kind::Pot => store::bring_back(conn, by.owner, id),
            Kind::Group => threads::bring_back(conn, by.owner, id),
        }
    })?;
    log(
        "restored_from_trash",
        "was brought back",
        kind,
        id,
        by.device,
    );
    Ok(json!({ "kind": kind, "id": id, "name": name }))
}

/// What a list shows of a row.
fn public(app: &App, conn: &Connection, row: &Row) -> ApiResult<Value> {
    let mut item = json!({
        "kind": row.kind,
        "id": row.id,
        "deletedAt": row.deleted_at,
        "removeAt": row.purge_at,
        "removing": row.removing,
        "waitingForHost": row.removing && away(app, conn, row.kind, &row.id)?,
    });
    if let Some(problem) = row.problem.as_ref().filter(|_| row.removing) {
        item["problem"] = json!(problem);
    }
    match row.kind {
        Kind::Work => {
            let session = conn.get_session(&row.id)?;
            item["name"] = json!(session.name);
            item["nodeId"] = json!(session.node_id);
            if without_project(conn, &row.id)? {
                item["standalone"] = json!(true);
                item["removeFolder"] = json!(row.remove_folder);
            } else {
                // Also of a project that was removed meanwhile.
                item["project"] = json!(conn.query_row(
                    "SELECT display_name FROM workspaces WHERE id=?1",
                    [&session.workspace_id],
                    |r| r.get::<_, String>(0)
                )?);
            }
        }
        Kind::Pot => {
            let profile = store::read_any(conn, &row.owner, &row.id)?.input.profile;
            item["name"] = json!(profile.name);
            item["appearance"] = json!(profile.appearance);
        }
        Kind::Group => {
            item["name"] = json!(conn.query_row(
                "SELECT name FROM threads WHERE id=?1",
                [&row.id],
                |r| r.get::<_, String>(0)
            )?);
        }
    }
    Ok(item)
}

fn rows_of(conn: &Connection, owner: &str) -> ApiResult<Vec<Row>> {
    Ok(conn
        .prepare(&format!(
            "{ROW} WHERE owner_user=?1 ORDER BY deleted_at DESC, kind, ref"
        ))?
        .query_map([owner], row)?
        .collect::<Result<_, _>>()?)
}

async fn list(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<Json<Value>> {
    let conn = app.db.lock();
    let items = rows_of(&conn, &identity.user)?
        .iter()
        .map(|row| public(&app, &conn, row))
        .collect::<ApiResult<Vec<_>>>()?;
    Ok(Json(json!({ "keepDays": KEEP_DAYS, "items": items })))
}

fn everything_changed(app: &App, owner: &str) {
    app.sessions_changed(Some(owner));
    app.pots_changed(owner);
    app.threads_changed(owner);
    app.activity_changed(owner);
}

async fn bring_back(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((kind, id)): Path<(Kind, String)>,
) -> ApiResult<Json<Value>> {
    let restored = restore(&app, (&identity).into(), kind, &id)?;
    if kind == Kind::Work {
        app.memory_changed(&identity.user);
    }
    everything_changed(&app, &identity.user);
    Ok(Json(json!({ "restored": restored })))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Folder {
    Keep,
    Remove,
}

/// `?folder=keep|remove`, for Work without a project.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FolderQuery {
    pub folder: Option<Folder>,
}

async fn remove_one(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((kind, id)): Path<(Kind, String)>,
    Query(query): Query<FolderQuery>,
) -> ApiResult<Json<Value>> {
    let found = {
        let conn = app.db.lock();
        let found = find(&conn, &identity.user, kind, &id)?;
        if let Some(folder) = query.folder
            && kind == Kind::Work
            && without_project(&conn, &id)?
        {
            conn.execute(
                "UPDATE trash SET remove_folder=?3,problem=NULL WHERE kind=?1 AND ref=?2",
                params![kind, id, folder == Folder::Remove],
            )?;
        }
        decide(&conn, &found, Actor::User, identity.device_id.as_deref())?;
        found
    };
    let gone = try_remove(&app, &found).await;
    everything_changed(&app, &identity.user);
    Ok(Json(json!({ "removed": gone })))
}

async fn empty(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<Json<Value>> {
    let rows = {
        let conn = app.db.lock();
        let rows = rows_of(&conn, &identity.user)?;
        for row in &rows {
            decide(&conn, row, Actor::User, identity.device_id.as_deref())?;
        }
        rows
    };
    let mut waiting = 0;
    for row in &rows {
        waiting += u32::from(!try_remove(&app, row).await);
    }
    everything_changed(&app, &identity.user);
    Ok(Json(json!({ "waiting": waiting })))
}

pub fn routes() -> axum::Router<AppState> {
    axum::Router::new()
        .route("/api/trash", get(list).delete(empty))
        .route("/api/trash/{kind}/{id}", delete(remove_one))
        .route("/api/trash/{kind}/{id}/restore", post(bring_back))
}

/// A record as Activity lists it, with its row for the page's order.
pub struct Record {
    pub id: String,
    pub at: i64,
    pub row: i64,
    pub pot_id: Option<String>,
    pub text: crate::pots::activity_text::Text,
}

/// The columns of `deletion_records` [`listed`] reads. The name is looked up
/// while what was deleted still exists: the record itself has none.
pub const RECORD_COLUMNS: &str = "r.id,r.at,r.rowid,r.action,r.kind,r.ref,r.actor,
  COALESCE(CASE r.kind WHEN 'work' THEN (SELECT name FROM sessions WHERE id=r.ref)
    WHEN 'pot' THEN (SELECT name FROM pots WHERE id=r.ref)
    ELSE (SELECT name FROM threads WHERE id=r.ref) END,''),
  COALESCE((SELECT name FROM device_tokens WHERE id=r.device_id),'')";

pub fn listed(r: &rusqlite::Row<'_>) -> rusqlite::Result<Record> {
    use crate::pots::activity_text::Text;
    let (action, kind, id): (Action, Kind, String) = (r.get(3)?, r.get(4)?, r.get(5)?);
    let (actor, name, device): (Actor, String, String) = (r.get(6)?, r.get(7)?, r.get(8)?);
    let what = kind.as_str().to_owned();
    Ok(Record {
        id: r.get(0)?,
        at: r.get(1)?,
        row: r.get(2)?,
        pot_id: (kind == Kind::Pot).then(|| id.clone()),
        text: match (action, actor) {
            (Action::Trashed, _) => Text::MovedToTrash {
                what,
                id,
                name,
                device,
            },
            (Action::Restored, _) => Text::BroughtBack {
                what,
                id,
                name,
                device,
            },
            (Action::Removed, Actor::User) => Text::RemovedForGood { what, id, device },
            (Action::Removed, Actor::Time) => Text::RemovedByTime { what, id },
        },
    })
}

/// Remove records older than the owner's retention, which is never shorter
/// than [`RECORD_DAYS`] for them.
pub fn sweep_records(conn: &Connection, now: i64) -> rusqlite::Result<usize> {
    conn.execute(
        "DELETE FROM deletion_records WHERE at < ?1 - 86400000 * max(?2, COALESCE(
           (SELECT activity_retention_days FROM pot_settings s
            WHERE s.owner_user=deletion_records.owner_user), 90))",
        params![now, RECORD_DAYS],
    )
}

#[cfg(test)]
mod tests;
