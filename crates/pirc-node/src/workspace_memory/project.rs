//! The user's own look at a repository's notes, without a conversation: the
//! memory page's list, removal, and the way out of a ledger that is behind
//! what the Gateway holds (a Node restored from a backup).

use super::*;
use pirc_agent::workspace_journal::Commit;

/// Largest set of notes a restore may carry over the link either way.
const RESTORE_MAX_BYTES: usize = 8 * 1024 * 1024;
/// A conversation or folder a restored note cannot name here.
const RESTORED: &str = "restored";

/// The request of `POST /api/workspace-memory/project`.
#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Request {
    ledger_key: String,
    action: String,
    /// `workspace.mirrorState` of the Gateway, for the rollback check.
    mirror: Value,
    #[serde(default)]
    cursor: Value,
    #[serde(default)]
    id: Option<String>,
    /// `node` or `gateway`, for `restore`.
    #[serde(default)]
    from: Option<String>,
    /// Ids the Gateway holds as forgotten.
    #[serde(default)]
    forgotten: Vec<String>,
    /// The Gateway's current and replaced notes, for `restore` from it.
    #[serde(default)]
    records: Vec<Record>,
}
#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Record {
    id: String,
    content: String,
    relevance: String,
    timestamp: String,
    superseded: bool,
    #[serde(default)]
    session_id: Option<String>,
}

/// The scope of a user looking at a ledger of this Node. No conversation asks,
/// so there is no runner to hold it to.
fn scope_of(node: &Node, user: &str, key: &str) -> ApiResult<Scope> {
    let workspaces = node.db.lock().list_workspaces()?;
    for workspace in workspaces {
        if node.archive().contains_id(&workspace.id) {
            continue;
        }
        let Ok(mode) = node.workspace_mode(&workspace) else {
            continue;
        };
        if !mode.workspace_memory || !mode.repository {
            continue;
        }
        let (found, root) = pirc_agent::features::memory::workspace::resolve_workspace_from_files(
            &workspace.canonical_path,
        );
        if found == key {
            return Ok(Scope {
                caller: String::new(),
                owner: user.into(),
                workspace: workspace.id,
                path: String::new(),
                key: found,
                root,
                epoch: 0,
                mode,
            });
        }
    }
    Err(ApiError::new(
        404,
        "project_not_found",
        "No project with these notes",
    ))
}

/// `active`, `cutover_required` (memory not yet turned on) or `rolled_back`
/// (behind what the Gateway holds).
fn condition(node: &Node, s: &Scope, state: &Snapshot, mirror: &Value) -> ApiResult<&'static str> {
    let path = ledger(node, s);
    if state.control.is_none() && std::fs::symlink_metadata(path.with_extension("lock")).is_ok() {
        return Ok("rolled_back");
    }
    match mirror_check(state, mirror, &path) {
        Err(e) if e.code == "mirror_rollback" => Ok("rolled_back"),
        Err(e) => Err(e),
        Ok(()) if state.control.is_none() => Ok("cutover_required"),
        Ok(()) => Ok("active"),
    }
}

/// The arguments of one mutation from the ledger's present state.
fn mutation_args(state: &Snapshot) -> Value {
    let control = state.control.as_ref();
    json!({
        "jobId": format!("project-{}", crate::util::uuid()),
        "epoch": control.map(|c| &c.epoch),
        "generation": control.map(|c| &c.generation),
        "revision": control.map_or(0, |c| c.revision),
    })
}

pub fn handle(node: &Node, user: &str, own: HashSet<String>, request: Request) -> ApiResult<Value> {
    if request.ledger_key.len() != 16 || !request.ledger_key.bytes().all(|b| b.is_ascii_hexdigit())
    {
        return Err(ApiError::invalid_input());
    }
    let s = scope_of(node, user, &request.ledger_key)?;
    let view = || -> ApiResult<View> {
        let mut view = View::new(node, &s, true)?;
        view.own.clone_from(&own);
        Ok(view)
    };
    let state = snapshot(node, &s)?;
    let condition = condition(node, &s, &state, &request.mirror)?;
    match request.action.as_str() {
        "view" => {
            let mut page = if state.control.is_none() && condition == "rolled_back" {
                json!({"items":[],"cursor":null,"total":0})
            } else {
                settled(|| {
                    execute(
                        &view()?,
                        "workspace.context",
                        &json!({"view":true,"cursor":request.cursor}),
                    )
                })?
            };
            let notes: Vec<Value> = page["items"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|item| {
                    json!({
                        "id": item["id"],
                        "content": item["content"],
                        "timestamp": item["timestamp"],
                        "replaced": item["replaced"] == true,
                    })
                })
                .collect();
            Ok(json!({
                "state": condition,
                "notes": notes,
                "total": page["total"],
                "omitted": page["omitted"],
                "cursor": page["cursor"].take(),
                "skipped": learning::skipped(&ledger(node, &s)),
            }))
        }
        "forget" | "clear" => {
            match condition {
                "rolled_back" => return Err(unavailable("mirror_rollback")),
                "cutover_required" => {
                    return Err(unavailable("workspace_cold_cutover_required"));
                }
                _ => {}
            }
            let mut args = mutation_args(&state);
            open_writer(node, &s, &args, false)?;
            let view = view()?;
            if request.action == "forget" {
                args["id"] = json!(request.id);
            } else {
                args["boundaries"] = json!(boundaries(&view)?);
            }
            execute(&view, &format!("workspace.{}", request.action), &args)?;
            node.mirror.scan();
            Ok(json!({"done":true}))
        }
        "restore" => {
            if condition != "rolled_back" {
                return Err(unavailable("workspace_not_rolled_back"));
            }
            let from_gateway = match request.from.as_deref() {
                Some("gateway") => true,
                Some("node") => false,
                _ => return Err(ApiError::invalid_input()),
            };
            restore(node, &s, &view()?, &request, from_gateway)
        }
        _ => Err(ApiError::invalid_input()),
    }
}

/// Make the ledger one the Gateway can continue from: withdrawn notes stay
/// withdrawn, and from the Gateway's copy its notes replace the Node's.
fn restore(
    node: &Node,
    s: &Scope,
    view: &View,
    request: &Request,
    from_gateway: bool,
) -> ApiResult<Value> {
    let path = ledger(node, s);
    if snapshot(node, s)?.control.is_none() {
        // The backup is from before memory was turned on here.
        let mut args = mutation_args(&snapshot(node, s)?);
        args["writersStopped"] = json!(true);
        open_writer(node, s, &args, false)?;
        execute(view, "workspace.cold", &args)?;
    } else {
        open_writer(node, s, &json!({}), false)?;
    }
    let append = |state: &Snapshot, change: &dyn Fn(&mut Commit)| -> ApiResult<Snapshot> {
        let mut frame = journal::frame(state, &format!("restore-{}", crate::util::uuid()));
        change(&mut frame);
        journal::append_checked(&path, &frame, state, || Ok(())).map_err(err)
    };
    let mut state = snapshot(node, s)?;
    let wanted: HashMap<&str, &Record> = request
        .records
        .iter()
        .map(|record| (record.id.as_str(), record))
        .collect();
    let gone: HashSet<&str> = request.forgotten.iter().map(String::as_str).collect();
    let held = |items: &[Value]| -> Vec<(String, bool)> {
        items
            .iter()
            .filter_map(|item| Some((item["id"].as_str()?.to_owned(), external(item))))
            .collect()
    };
    // The Gateway never holds what pots taught, so its copy says nothing of it.
    let forget: Vec<String> = held(&state.items)
        .into_iter()
        .chain(held(&state.superseded))
        .filter(|(id, external)| {
            gone.contains(id.as_str())
                || (from_gateway && !external && !wanted.contains_key(id.as_str()))
        })
        .map(|(id, _)| id)
        .collect();
    for chunk in forget.chunks(FORGET_MAX) {
        state = append(&state, &|frame| frame.forget = chunk.to_vec())?;
    }
    if from_gateway {
        let retire: Vec<String> = held(&state.items)
            .into_iter()
            .filter(|(id, _)| wanted.get(id.as_str()).is_some_and(|r| r.superseded))
            .map(|(id, _)| id)
            .collect();
        for chunk in retire.chunks(FORGET_MAX) {
            state = append(&state, &|frame| frame.retire = chunk.to_vec())?;
        }
        let known: HashSet<String> = held(&state.items)
            .into_iter()
            .chain(held(&state.superseded))
            .map(|(id, _)| id)
            .collect();
        let missing: Vec<Value> = request
            .records
            .iter()
            .filter(|r| {
                !r.superseded && !known.contains(&r.id) && !state.legacy_forgotten.contains(&r.id)
            })
            .map(|r| restored_item(view, r))
            .collect::<ApiResult<_>>()?;
        for chunk in missing.chunks(100) {
            state = append(&state, &|frame| frame.add = chunk.to_vec())?;
        }
    }
    // What the Gateway needs to take this ledger as the one to continue.
    let mut notes = Vec::new();
    let mut missing_sessions = HashSet::new();
    for (item, superseded) in state
        .items
        .iter()
        .map(|item| (item, false))
        .chain(state.superseded.iter().map(|item| (item, true)))
    {
        let session = node_session(node, item["sessionDir"].as_str().unwrap_or(""))?;
        let mut note = json!({
            "id": item["id"],
            "content": item["content"],
            "relevance": item["relevance"],
            "timestamp": item["timestamp"],
            "sourceMemoryIds": item["sourceMemoryIds"],
            "superseded": superseded,
        });
        match session {
            Some(session) => note["sessionId"] = json!(session),
            None => {
                if let Some(id) = item["id"].as_str() {
                    missing_sessions.insert(id.to_owned());
                }
            }
        }
        if let Some(trust) = item.get("trust") {
            note["trust"] = trust.clone();
        }
        notes.push(note);
    }
    if serde_json::to_string(&notes).map_or(true, |text| text.len() > RESTORE_MAX_BYTES) {
        return Err(unavailable("workspace_restore_too_large"));
    }
    node.mirror.restart(&s.key, state.bytes as u64);
    Ok(json!({
        "bytes": state.bytes,
        "digest": state.hash,
        "notes": notes,
        // Their conversation is not on this Node: the Gateway has to name
        // them as their owner's from now on.
        "unplaced": missing_sessions,
    }))
}

fn node_session(node: &Node, dir: &str) -> ApiResult<Option<String>> {
    Ok(node
        .db
        .lock()
        .query_row(
            "SELECT id FROM sessions WHERE private_session_path=?1",
            [dir],
            |row| row.get(0),
        )
        .optional()?)
}

/// A note as the ledger names its conversation: by the folder of its log and
/// the id in it. The Gateway knows only the Node's session id.
fn restored_item(view: &View, record: &Record) -> ApiResult<Value> {
    let row = match &record.session_id {
        Some(session) => view.node.db.lock().get_session(session).ok(),
        None => None,
    };
    let here = row.and_then(|row| {
        let id = view.source_id(&row).ok()?;
        Some((id, row.private_session_path))
    });
    let (session, dir) = here.unwrap_or_else(|| (RESTORED.into(), RESTORED.into()));
    Ok(json!({
        "id": record.id,
        "content": record.content,
        "relevance": record.relevance,
        "timestamp": record.timestamp,
        "sessionId": session,
        "sessionDir": dir,
        "sourceMemoryIds": [],
        "tokenCount": record.content.len().div_ceil(4),
    }))
}
