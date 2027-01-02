//! Work the gateway starts in a node session on its own: a scheduled run or
//! a pot wake (`apps/gateway/src/daemon/session-dispatch.ts`). Both
//! create and name a session on the node, deliver a custom message into it,
//! and read the session back to learn whether it finished or waits for the
//! user. Also the helpers both share: secret redaction
//! (`agent/features/memory/redact.ts`) and workspace lookup by name
//! (`resolveDirectoryWorkspace` in the former chat delegation code).

use std::sync::LazyLock;

use pirc_protocol::{HttpMethod, NodeHttpRequest, NodeHttpResponse, SNAPSHOT_CHUNK_QUERY};
use regex_lite::Regex;
use rusqlite::OptionalExtension;
use serde_json::{Map, Value, json};

use crate::app::App;
use crate::db::{Session, Store, Workspace};
use crate::error::{ApiError, ApiResult};
use crate::events::GatewayEvent;
use crate::routes::urlencoding_component;

/// Run statuses after which a run is over.
pub const TERMINAL_RUNS: &[&str] = &["succeeded", "failed", "cancelled", "interrupted"];
/// Events of a followed session after which it may have finished or started waiting.
const WATCHED_EVENTS: &[&str] = &[
    "interaction_created",
    "interaction_answered",
    "runner_exit",
    "runner_error",
    "node_reconnected",
];

/// An event after which a followed session should be read again.
pub fn is_watched_event(event: &GatewayEvent) -> bool {
    (event.kind == "pi_event"
        && event
            .data
            .as_ref()
            .and_then(|data| data.get("type"))
            .and_then(Value::as_str)
            == Some("agent_settled"))
        || WATCHED_EVENTS.contains(&event.kind.as_str())
}

/// `text.replace(/\s+/g, ' ').trim()` with JavaScript's whitespace.
pub fn one_line(text: &str) -> String {
    text.split(pirc_config::text::is_space)
        .filter(|part| !part.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

/// At most `max` UTF-16 units, ending in `…` when cut.
pub fn clip(text: &str, max: usize) -> String {
    let units: Vec<u16> = text.encode_utf16().collect();
    if units.len() <= max {
        return text.to_owned();
    }
    let kept = String::from_utf16_lossy(&units[..max.saturating_sub(1)]);
    format!("{}…", kept.trim_end_matches(pirc_config::text::is_space))
}

/// The text of a history message (an agent's answer).
pub fn text_of(message: &Value) -> String {
    match message.get("content") {
        Some(Value::String(text)) => text.trim_matches(pirc_config::text::is_space).to_owned(),
        Some(Value::Array(blocks)) => blocks
            .iter()
            .filter(|block| block.get("type").and_then(Value::as_str) == Some("text"))
            .filter_map(|block| block.get("text").and_then(Value::as_str))
            .collect::<Vec<_>>()
            .join("\n")
            .trim_matches(pirc_config::text::is_space)
            .to_owned(),
        _ => String::new(),
    }
}

/// The workspace's node is connected and still serves it.
pub fn workspace_online(app: &App, workspace: &Workspace) -> bool {
    app.nodes.get(&workspace.host_id).is_some_and(|node| {
        node.workspaces
            .iter()
            .any(|item| format!("{}:{}", workspace.host_id, item.id) == workspace.id)
    })
}

/// Why a node request failed: the node's error message, or its status.
#[derive(Clone, Debug)]
pub struct NodeFailure(pub String);

/// A node request that must succeed; the node's error message otherwise.
pub async fn node_request(
    app: &App,
    node_id: &str,
    user: &str,
    method: HttpMethod,
    url: String,
    payload: Option<Value>,
) -> Result<Value, NodeFailure> {
    let request = NodeHttpRequest {
        method,
        url,
        user: user.to_owned(),
        payload,
        body_base64: None,
        content_type: None,
    };
    let response = app
        .nodes
        .request(node_id, request)
        .await
        .map_err(|error| NodeFailure(error.message))?;
    answer_of(node_id, response)
}

/// The body of a Node's answer, or what it refused with.
fn answer_of(node_id: &str, response: NodeHttpResponse) -> Result<Value, NodeFailure> {
    if response.status >= 400 {
        let message = response
            .body
            .as_ref()
            .and_then(|body| body["error"]["message"].as_str())
            .map(str::to_owned)
            .unwrap_or_else(|| format!("{node_id} answered {}", response.status));
        return Err(NodeFailure(message));
    }
    Ok(response
        .body
        .filter(|body| !body.is_null())
        .unwrap_or_else(|| json!({})))
}

/// The snapshot of the Node's session `remote`, for the Gateway's own reading.
/// One too large for a single frame is asked for again in parts. A Node takes
/// only a few such reads at once, so the rest stay plain; one that cannot send
/// parts refuses again.
pub async fn read_snapshot(
    app: &App,
    node_id: &str,
    user: &str,
    remote: &str,
) -> Result<Value, NodeFailure> {
    let url = format!("/api/sessions/{}/snapshot", urlencoding_component(remote));
    let request = |url| NodeHttpRequest {
        method: HttpMethod::Get,
        url,
        user: user.to_owned(),
        payload: None,
        body_base64: None,
        content_type: None,
    };
    let mut response = app
        .nodes
        .request(node_id, request(url.clone()))
        .await
        .map_err(|error| NodeFailure(error.message))?;
    if response.status == 413 {
        let url = format!("{url}?{SNAPSHOT_CHUNK_QUERY}");
        response = app
            .nodes
            .request_chunked(node_id, request(url))
            .await
            .map_err(|error| NodeFailure(error.message))?;
    }
    answer_of(node_id, response)
}

/// Create a session for `user` in `workspace` on its node, named `title`
/// (best effort). `pot` is the pot the session is for (its own session, or
/// work it opens): the Node marks the session when it creates it, so its
/// browser never uses the workspace's profile (plans/security.md, P49).
/// With a `key`, asking again (after a stop of the Gateway) finds the
/// session made the first time instead of making a second one.
pub async fn start_session(
    app: &App,
    workspace: &Workspace,
    user: &str,
    title: &str,
    pot: Option<&str>,
    key: Option<&str>,
) -> Result<Session, NodeFailure> {
    app.require_mode(workspace)
        .map_err(|e| NodeFailure(e.message))?;
    let node_id = workspace.host_id.clone();
    let local = workspace.local_id().unwrap_or_default().to_owned();
    let created = node_request(
        app,
        &node_id,
        user,
        HttpMethod::Post,
        match key {
            Some(key) => format!(
                "/api/session-creations/internal?key={}",
                urlencoding_component(key)
            ),
            None => "/api/session-creations/internal".into(),
        },
        Some(match pot {
            Some(pot) => json!({ "workspaceId": local, "potId": pot }),
            None => json!({ "workspaceId": local }),
        }),
    )
    .await?;
    let remote_id = match &created["session"]["id"] {
        Value::String(id) => id.clone(),
        Value::Number(id) => id.to_string(),
        _ => String::new(),
    };
    if remote_id.is_empty() {
        return Err(NodeFailure(format!("{node_id} did not create a session")));
    }
    let session = {
        let db = app.db.lock();
        // Already recorded, when the Gateway stopped after it did.
        let known: Option<String> = db
            .query_row(
                "SELECT id FROM sessions WHERE node_id=?1 AND pi_session_id=?2 AND owner_user=?3",
                rusqlite::params![node_id, remote_id, user],
                |r| r.get(0),
            )
            .optional()
            .map_err(|error| NodeFailure(error.to_string()))?;
        match known {
            Some(id) => db.get_session(&id),
            None => db.create_session(
                &workspace.id,
                &format!("node://{node_id}/{remote_id}"),
                &node_id,
                &remote_id,
                user,
            ),
        }
        .map_err(|error| NodeFailure(error.message))?
    };
    let renamed = node_request(
        app,
        &node_id,
        user,
        HttpMethod::Patch,
        format!("/api/sessions/{}", urlencoding_component(&remote_id)),
        Some(json!({ "name": title })),
    )
    .await;
    if renamed.is_ok() {
        let mut data = Map::new();
        data.insert("name".into(), json!(title));
        data.insert("source".into(), json!("user"));
        app.apply_session_name(&session.id, session.runner_epoch, &data, None);
    }
    app.directory_changed();
    Ok(session)
}

/// Push a custom message (`customType`, `content`, `details`, `role`,
/// `model`, `thinking`) into a node session; it wakes the agent.
pub async fn deliver(
    app: &App,
    session: &Session,
    user: &str,
    message: Value,
) -> Result<(), NodeFailure> {
    app.require_writable(session)
        .map_err(|e| NodeFailure(e.message))?;
    let (Some(node_id), Some(remote)) = (&session.node_id, &session.pi_session_id) else {
        return Err(NodeFailure("Session not found".into()));
    };
    node_request(
        app,
        node_id,
        user,
        HttpMethod::Post,
        format!("/api/sessions/{}/deliver", urlencoding_component(remote)),
        Some(message),
    )
    .await
    .map(|_| ())
}

/// Where a session stands with the custom message `is_ours` picks out.
#[derive(Clone, Debug, PartialEq)]
pub enum Progress {
    /// The node is away: read it again later.
    Unknown,
    /// The node is there and does not know the session.
    Gone,
    /// The message is still queued behind other work.
    Queued,
    /// The agent stopped before it took the message.
    Dropped,
    /// Waiting for the user: the dialogs it waits on, as the node lists them.
    Waiting(Vec<Value>),
    Working,
    Over {
        status: String,
        failure_reason: Option<String>,
        /// The last answer after the message.
        answer: String,
    },
}

/// How far a message's run had come when the session took the next one.
#[derive(Clone, Debug, PartialEq)]
pub enum Part {
    /// Still at work: one answer is owed to both.
    Open,
    /// It had given this answer.
    Answered(String),
    /// It had ended in an error, after this text.
    Failed { answer: String, reason: String },
    /// It had been stopped, after this text.
    Cut(String),
}

impl Part {
    /// Read from the messages between the two.
    fn of(messages: &[Value]) -> Self {
        let Some(last) = messages
            .iter()
            .rfind(|message| message["role"] != "custom")
            .filter(|message| message["role"] == "assistant")
        else {
            return Self::Open;
        };
        let answer = text_of(last);
        match last["stopReason"].as_str() {
            Some("toolUse") => Self::Open,
            Some("aborted") => Self::Cut(answer),
            Some("error") => Self::Failed {
                answer,
                reason: js_string(&last["errorMessage"]),
            },
            _ => Self::Answered(answer),
        }
    }
}

/// Read the session back (`readProgress`); the message was delivered at `delivered_at`.
pub async fn read_progress(
    app: &App,
    session: &Session,
    user: &str,
    delivered_at: i64,
    is_ours: impl Fn(&Value) -> bool,
) -> Result<Progress, NodeFailure> {
    read_round(app, session, user, delivered_at, is_ours, |_| false)
        .await
        .map(|(progress, _)| progress)
}

/// [`read_progress`], and how far the message's run had come when the session
/// took the one `is_next` picks out, if it has.
pub async fn read_round(
    app: &App,
    session: &Session,
    user: &str,
    delivered_at: i64,
    is_ours: impl Fn(&Value) -> bool,
    is_next: impl Fn(&Value) -> bool,
) -> Result<(Progress, Option<Part>), NodeFailure> {
    let (Some(node_id), Some(remote)) = (&session.node_id, &session.pi_session_id) else {
        return Ok((Progress::Unknown, None));
    };
    if app.nodes.get(node_id).is_none() {
        return Ok((Progress::Unknown, None));
    }
    let snapshot = match read_snapshot(app, node_id, user, remote).await {
        Ok(snapshot) => snapshot,
        Err(_) if crate::pots::delivery::unknown_session(app, node_id, user, remote).await => {
            return Ok((Progress::Gone, None));
        }
        Err(failure) => return Err(failure),
    };
    let empty = Vec::new();
    let history = snapshot["history"].as_array().unwrap_or(&empty);
    let custom = |message: &Value| message["role"] == "custom";
    let taken = history
        .iter()
        .rposition(|message| custom(message) && is_ours(message));
    let next = history
        .iter()
        .rposition(|message| custom(message) && is_next(message))
        .filter(|next| taken.is_none_or(|taken| taken < *next));
    if let Some(next) = next {
        let part = Part::of(&history[taken.map_or(next, |taken| taken + 1)..next]);
        return Ok((Progress::Working, Some(part)));
    }
    let run = snapshot.get("run").filter(|run| run.is_object());
    let run_status = run.map(|run| js_string(&run["status"]));
    let over = run_status
        .as_deref()
        .is_some_and(|status| TERMINAL_RUNS.contains(&status));
    let Some(taken) = taken else {
        let created = run.and_then(|run| run["createdAt"].as_f64()).unwrap_or(0.0);
        let progress = if over && created >= delivered_at as f64 {
            Progress::Dropped
        } else {
            Progress::Queued
        };
        return Ok((progress, None));
    };
    // The snapshot also lists questions that ended lately: only a pending one
    // (or one from a Node that says no status) still waits.
    let dialogs: Vec<Value> = snapshot["interactions"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|item| {
            item["status"]
                .as_str()
                .is_none_or(|status| status == "pending")
        })
        .cloned()
        .collect();
    if !dialogs.is_empty() {
        return Ok((Progress::Waiting(dialogs), None));
    }
    if !over {
        return Ok((Progress::Working, None));
    }
    let answer = history[taken + 1..]
        .iter()
        .rfind(|message| message.get("role").and_then(Value::as_str) == Some("assistant"))
        .map(text_of)
        .unwrap_or_default();
    let progress = Progress::Over {
        status: run_status.unwrap_or_default(),
        failure_reason: run
            .and_then(|run| run["failureReason"].as_str())
            .map(str::to_owned),
        answer,
    };
    Ok((progress, None))
}

use pirc_config::text::value_text as js_string;

/// A directory workspace by id, or by a name only one of them has.
pub fn resolve_directory_workspace(app: &App, reference: &str) -> ApiResult<Workspace> {
    let all: Vec<Workspace> = app
        .db
        .lock()
        .list_workspaces()?
        .into_iter()
        .filter(|workspace| {
            app.mode(&workspace.mode)
                .is_some_and(|mode| mode.repository)
                && workspace.id.contains(':')
                && !crate::standalone_work::is(workspace)
        })
        .collect();
    if let Some(exact) = all.iter().find(|workspace| workspace.id == reference) {
        return Ok(exact.clone());
    }
    let lower = reference.to_lowercase();
    let named: Vec<&Workspace> = all
        .iter()
        .filter(|workspace| workspace.display_name.to_lowercase() == lower)
        .collect();
    match named.as_slice() {
        [one] => Ok((*one).clone()),
        [] => {
            let listed: Vec<String> = all
                .iter()
                .map(|w| format!("{} ({})", w.display_name, w.id))
                .collect();
            Err(ApiError::new(
                404,
                "not_found",
                format!(
                    "No workspace {reference}. Workspaces: {}",
                    if listed.is_empty() {
                        "none".to_owned()
                    } else {
                        listed.join(", ")
                    }
                ),
            ))
        }
        several => Err(ApiError::new(
            409,
            "conflict",
            format!(
                "Several workspaces are called {reference}; use one of these ids: {}",
                several
                    .iter()
                    .map(|w| w.id.as_str())
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
        )),
    }
}

static PATTERNS: LazyLock<Vec<(Regex, &'static str)>> = LazyLock::new(|| {
    [
        (
            r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----",
            "[REDACTED PRIVATE KEY]",
        ),
        (r"\b(pirc_dev_)[A-Za-z0-9_-]{16,}", "${1}[REDACTED]"),
        (r"\b(sk-)[A-Za-z0-9_-]{20,}", "${1}[REDACTED]"),
        (r"\b(github_pat_)[A-Za-z0-9_]{20,}", "${1}[REDACTED]"),
        (r"\b(gh[pousr]_)[A-Za-z0-9]{30,}", "${1}[REDACTED]"),
        (r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b", "[REDACTED AWS KEY]"),
        (
            r"(?i)\b(Bearer\s+)[A-Za-z0-9._~+/-]{16,}=*",
            "${1}[REDACTED]",
        ),
    ]
    .into_iter()
    .map(|(pattern, replacement)| (Regex::new(pattern).expect("redaction pattern"), replacement))
    .collect()
});

/// Best-effort removal of credentials from text the gateway stores and
/// replays (memory, tasks, results): well-known token formats and the
/// values of this process's secret-looking environment variables.
pub fn redact_secrets(text: &str) -> String {
    redact_with(
        text,
        std::env::vars_os().map(|(name, value)| {
            (
                name.to_string_lossy().into_owned(),
                value.to_string_lossy().into_owned(),
            )
        }),
    )
}

fn redact_with(text: &str, env: impl Iterator<Item = (String, String)>) -> String {
    const SECRET_NAMES: &[&str] = &["TOKEN", "SECRET", "PASSWORD", "PASSWD", "CREDENTIAL"];
    let secret_name = |name: &str| {
        let upper = name.to_uppercase();
        SECRET_NAMES.iter().any(|part| upper.contains(part))
            || ["API", "PRIVATE"].iter().any(|prefix| {
                upper.match_indices(prefix).any(|(at, _)| {
                    let rest = &upper[at + prefix.len()..];
                    rest.strip_prefix('_').unwrap_or(rest).starts_with("KEY")
                })
            })
    };
    let mut values: Vec<(String, String)> = env
        .filter(|(name, value)| value.encode_utf16().count() >= 16 && secret_name(name))
        .collect();
    // Longest first, so a secret containing another is replaced whole.
    values.sort_by_key(|(_, value)| std::cmp::Reverse(value.encode_utf16().count()));
    let mut out = text.to_owned();
    for (name, value) in values {
        if out.contains(&value) {
            out = out.replace(&value, &format!("[REDACTED {name}]"));
        }
    }
    for (pattern, replacement) in PATTERNS.iter() {
        out = pattern.replace_all(&out, *replacement).into_owned();
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redaction() {
        let env = vec![
            ("MY_API_KEY".to_owned(), "0123456789abcdefXYZ".to_owned()),
            ("HOME".to_owned(), "/home/someone/abcdefgh".to_owned()),
        ];
        let text = "key 0123456789abcdefXYZ token sk-abcdefghijklmnopqrstuvwxyz \
                    Authorization: bearer abcdefghijklmnopqrst== AKIAABCDEFGHIJKLMNOP /home/someone/abcdefgh";
        let out = redact_with(text, env.into_iter());
        assert_eq!(
            out,
            "key [REDACTED MY_API_KEY] token sk-[REDACTED] Authorization: bearer [REDACTED] \
             [REDACTED AWS KEY] /home/someone/abcdefgh"
        );
        // JavaScript's `\b` (no `u` flag) treats non-ASCII letters as non-word.
        assert_eq!(
            redact_with(
                "密钥sk-abcdefghijklmnopqrstuvwxyz AKIAABCDEFGHIJKLMNOPé",
                std::iter::empty()
            ),
            "密钥sk-[REDACTED] [REDACTED AWS KEY]é"
        );
        let key = "-----BEGIN RSA PRIVATE KEY-----\nabc\n-----END RSA PRIVATE KEY-----";
        assert_eq!(
            redact_with(key, std::iter::empty()),
            "[REDACTED PRIVATE KEY]"
        );
    }

    #[test]
    fn text_helpers() {
        assert_eq!(one_line("  a \n\t b  "), "a b");
        assert_eq!(clip("abcdef", 4), "abc…");
        assert_eq!(clip("abc", 4), "abc");
        assert_eq!(
            text_of(
                &json!({ "content": [{ "type": "text", "text": " a " }, { "type": "image" }, { "type": "text", "text": "b" }] })
            ),
            "a \nb"
        );
    }
}
