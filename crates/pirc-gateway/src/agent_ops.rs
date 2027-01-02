//! Operations an agent may ask the gateway for through its node
//! (`agent_request`; `apps/gateway/src/daemon/agent-ops.ts`). The node names
//! the session. An operation runs only if it is allowlisted, the session
//! belongs to that node and to a user who is still allowed, and the chat
//! workspace's capability policy permits it; an agent can never act as
//! another session.
//!
//! Each area parses and runs its own operations (`memory`, `schedules`,
//! `calendar`, `web_search`, `pots`, and the gate on the Node's tool path,
//! `gate.tool`, and the claim of a pot's instruction, `gate.instruction`); this module does the common checks in the TS order: unknown
//! session, foreign session, unknown op, invalid arguments, capability, then
//! the op.

use serde_json::{Value, json};

use crate::app::AppState;
use crate::db::{Capability, Session, Store, Workspace};
use crate::error::ApiError;
use crate::pots::gate::Call;
use crate::{calendar, memory, schedules, web_search};

/// Who is asking.
pub struct OpContext {
    pub session: Session,
    pub workspace: Workspace,
    pub mode: pirc_protocol::Mode,
    pub user: String,
}

/// A session asked about a workspace that is not its own.
fn other_workspace() -> ApiError {
    ApiError::new(
        403,
        "forbidden",
        "A session may ask only about its own workspace",
    )
}

/// The memory ledger key the connected node registered for a workspace.
fn registered_ledger_key(
    app: &AppState,
    node_id: &str,
    workspace: &crate::db::Workspace,
) -> Option<String> {
    if workspace.host_id != node_id {
        return None;
    }
    let local = workspace.local_id()?;
    app.nodes
        .get(node_id)?
        .workspaces
        .into_iter()
        .find(|registered| registered.id == local)?
        .ledger_key
}

fn agent_error(status: u16, code: &str, message: &str) -> (u16, Value) {
    (
        status,
        json!({ "error": { "code": code, "message": message } }),
    )
}

/// One area's parsed operation.
enum Parsed {
    Memory(memory::Op),
    /// With the call as the gate binds it: a pot's own session's schedule
    /// and calendar changes go through the gate.
    Schedule(schedules::Op, Call),
    Calendar(calendar::agent::Op, Call),
    Web(web_search::Op),
    Pot(crate::pots::ops::PotOp),
    /// The Node asks the gate before a pot or pot work session's tool call.
    Gate(crate::pots::tool_gate::ToolRequest),
    /// The work's agent claims a pot's instruction before it runs it.
    ClaimInstruction(crate::pots::instruction_claim::ClaimRequest),
    WorkspaceMirror(String),
    /// The workspace the node's history scope names.
    HistoryAuthority(String),
    CommandAuthority(CommandAuthority),
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct CommandAuthority {
    command_id: String,
    binding: crate::conversation_bindings::Binding,
    client_id: String,
    generation: i64,
}

/// `None`: no such operation; `Some(Err)`: invalid arguments.
fn parse(op: &str, args: &Value) -> Option<Result<Parsed, ()>> {
    if let Some(parsed) = crate::pots::tool_gate::parse_op(op, args) {
        return Some(parsed.map(Parsed::Gate));
    }
    if let Some(parsed) = crate::pots::instruction_claim::parse_op(op, args) {
        return Some(parsed.map(Parsed::ClaimInstruction));
    }
    if op == "command.authority" {
        return Some(
            serde_json::from_value::<CommandAuthority>(args.clone())
                .map_err(|_| ())
                .and_then(|value| {
                    if value.command_id.is_empty()
                        || value.command_id.len() > 200
                        || value.client_id.is_empty()
                        || value.client_id.len() > 200
                        || value.generation < 1
                    {
                        Err(())
                    } else {
                        Ok(Parsed::CommandAuthority(value))
                    }
                }),
        );
    }
    if op == "history.authority" {
        return Some(
            args.as_object()
                .filter(|a| a.len() == 1)
                .and_then(|_| args["workspace"].as_str())
                .filter(|id| pirc_config::valid_node_id(id))
                .map(|id| Parsed::HistoryAuthority(id.into()))
                .ok_or(()),
        );
    }
    if op == "workspace.mirrorState" {
        return Some(
            args.as_object()
                .filter(|m| m.len() == 1)
                .and_then(|_| args["ledgerKey"].as_str())
                .filter(|k| crate::nodes::valid_ledger_key(k))
                .map(|k| Parsed::WorkspaceMirror(k.into()))
                .ok_or(()),
        );
    }
    if let Some(parsed) = memory::parse_op(op, args) {
        return Some(parsed.map(Parsed::Memory));
    }
    // The approval a call presents is taken out before its arguments are
    // read; only a pot's own session may present one.
    let call = Call::new(op, args);
    if let Some(parsed) = schedules::parse_op(op, &call.args) {
        return Some(parsed.map(|parsed| Parsed::Schedule(parsed, call)));
    }
    if let Some(parsed) = crate::pots::ops::parse_op(op, args) {
        return Some(parsed.map(Parsed::Pot));
    }
    if let Some(parsed) = calendar::agent::parse_op(op, &call.args) {
        return Some(parsed.map(|parsed| Parsed::Calendar(parsed, call)));
    }
    web_search::parse_op(op, args).map(|parsed| parsed.map(Parsed::Web))
}

fn capability(op: &str) -> Option<Capability> {
    if op.starts_with("schedule.") {
        Some(Capability::Schedules)
    } else {
        match op {
            "memory.search" => Some(Capability::MemorySearch),
            "recall.remote" => Some(Capability::RemoteRecall),
            "web.search" => Some(Capability::WebSearch),
            _ => None,
        }
    }
}

fn mode_allows_operation(mode: &pirc_protocol::Mode, op: &str) -> bool {
    let required_tool = op.starts_with("calendar.").then_some("calendar");
    required_tool.is_none_or(|tool| !mode.feature_off(tool) && mode.allows_tool(tool))
}

/// The session read outside content with `tool`: a pot's session, or a
/// pot's work session, is no longer clean (plans/security.md, Step 3). The
/// Gateway records it when it answers, so the level does not depend on the
/// Node's events.
fn admit_external(app: &AppState, context: &OpContext, tool: &str) -> Result<(), ApiError> {
    let changed =
        crate::pots::trust::admit_session_tool(&app.db.lock(), &context.session.id, tool)?;
    if let Some(owner) = changed {
        app.pots_changed(&owner);
        app.activity_changed(&owner);
    }
    Ok(())
}

/// A pot's own `web_search` gave it its result addresses (P41): reading
/// their digest is not an exit.
pub(crate) fn remember_search_results(
    app: &AppState,
    context: &OpContext,
    result: &Value,
) -> Result<(), ApiError> {
    let conn = app.db.lock();
    let Some((_, pot_id)) = crate::pots::runtime::pot_of(&conn, &context.session.id) else {
        return Ok(());
    };
    let urls = result["results"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|item| item["url"].as_str());
    crate::pots::store::remember_urls(&conn, &pot_id, urls, crate::pots::store::UrlSource::Search)
}

/// Answer an agent's operation: `(status, body)`, `{result}` on success.
pub async fn run(
    app: &AppState,
    node_id: &str,
    remote_session_id: &str,
    op: &str,
    args: Value,
) -> (u16, Value) {
    let session = {
        let conn = app.db.lock();
        let Ok(Some(session_id)) = conn.resolve_remote_session(node_id, remote_session_id) else {
            return agent_error(404, "not_found", "The gateway does not know this session");
        };
        // Its run is being stopped; nothing it still asks for happens.
        if let Err(error) = crate::trash::require_not_here(&conn, &session_id) {
            return agent_error(error.status, error.code, &error.message);
        }
        match conn.get_session(&session_id) {
            Ok(session) => session,
            Err(_) => {
                return agent_error(404, "not_found", "The gateway does not know this session");
            }
        }
    };
    let user = match &session.owner_user {
        Some(user)
            if session.node_id.as_deref() == Some(node_id)
                && app.config.auth.allowed_users.contains(user) =>
        {
            user.clone()
        }
        _ => return agent_error(403, "forbidden", "This session may not use the gateway"),
    };
    let Some(parsed) = parse(op, &args) else {
        return agent_error(
            404,
            "unknown_operation",
            &format!("Unknown gateway operation: {op}"),
        );
    };
    let Ok(parsed) = parsed else {
        return agent_error(400, "invalid_input", &format!("Invalid arguments for {op}"));
    };
    let outcome = async {
        let workspace = app.db.lock().get_workspace(&session.workspace_id)?;
        if let Some(capability) = capability(op) {
            app.db
                .lock()
                .require_workspace_capability(&workspace.id, capability)?;
        }
        let mode = app.require_mode(&workspace)?;
        if !mode_allows_operation(&mode, op) {
            return Err(ApiError::new(
                403,
                "tool_disabled",
                "The calendar tool is disabled for this workspace.",
            ));
        }
        let context = OpContext {
            mode,
            session,
            workspace,
            user,
        };
        match parsed {
            Parsed::CommandAuthority(input) => crate::conversation_bindings::commands::authorize(
                &app.db.lock(),
                &context.session,
                &context.user,
                &input.command_id,
                &input.binding,
                &input.client_id,
                input.generation,
            ),
            Parsed::HistoryAuthority(workspace) => {
                // Only for the asking session's own workspace.
                if context.workspace.local_id() != Some(workspace.as_str()) {
                    return Err(other_workspace());
                }
                Ok(json!({"owner":context.user}))
            }
            Parsed::WorkspaceMirror(key) => {
                if !context.mode.workspace_memory || !context.mode.repository {
                    return Err(ApiError::new(
                        403,
                        "forbidden",
                        "Repository memory is not available in this mode",
                    ));
                }
                // Only the ledger of the asking session's own workspace, as
                // its node registered it. Worktrees of one repository share
                // a ledger, so each one's sessions reach it.
                if registered_ledger_key(app, node_id, &context.workspace).as_deref()
                    != Some(key.as_str())
                {
                    return Err(other_workspace());
                }
                crate::memory_records::mirror_state(app, node_id, &key, &context.user)
            }
            Parsed::Memory(op) => memory::run_op(app, &context, op).await,
            Parsed::Schedule(op, call) => {
                // A run's result is an agent's answer to whatever it read.
                let external = matches!(op, schedules::Op::Result { .. });
                let result = schedules::run_op(app, &context, op, &call).await?;
                if external {
                    admit_external(app, &context, "schedule")?;
                }
                Ok(result)
            }
            Parsed::Calendar(op, call) => {
                // Events hold text other people and agents wrote.
                let external = matches!(
                    op,
                    calendar::agent::Op::Query { .. } | calendar::agent::Op::Get { .. }
                );
                let result = calendar::agent::run_op(app, &context, op, &call).await?;
                if external {
                    admit_external(app, &context, "calendar")?;
                }
                Ok(result)
            }
            Parsed::Web(op) => {
                let result = web_search::run_op(app, &context, op).await?;
                remember_search_results(app, &context, &result)?;
                admit_external(app, &context, "web_search")?;
                Ok(result)
            }
            Parsed::Pot(op) => crate::pots::ops::run_op(app, &context, op).await,
            Parsed::Gate(request) => crate::pots::tool_gate::run_op(app, &context, request).await,
            Parsed::ClaimInstruction(request) => {
                crate::pots::instruction_claim::run_op(app, &context, request).await
            }
        }
    }
    .await;
    match outcome {
        Ok(result) => (200, json!({ "result": result })),
        Err(ApiError {
            status,
            code,
            message,
            details,
            ..
        }) => {
            let mut error = json!({ "code": code, "message": message });
            if let Some(details) = details {
                error["details"] = details;
            }
            (status, json!({ "error": error }))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn calendar_operations_follow_the_mode_tool_allowlist() {
        let mut mode = pirc_protocol::mode::default_work();
        mode.tools = Some(vec!["read".into(), "calendar".into()]);
        assert!(mode_allows_operation(&mode, "calendar.query"));
        assert!(mode_allows_operation(&mode, "schedule.list"));
        mode.tools = Some(vec!["read".into()]);
        assert!(!mode_allows_operation(&mode, "calendar.query"));
        assert!(mode_allows_operation(&mode, "schedule.list"));
        mode.tools = None;
        assert!(mode_allows_operation(&mode, "calendar.proposeCreate"));
        mode.features_off.push("calendar".into());
        assert!(!mode_allows_operation(&mode, "calendar.proposeCreate"));
    }
}
