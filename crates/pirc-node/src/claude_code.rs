//! Work conversations that run the user's own, installed Claude Code
//! (`plans/claude-code.md`): whether this node can (`GET /api/claude-code`),
//! which conversations do, and what such a conversation's runner is started
//! with. The adapter itself is `pirc-node claude`
//! ([`pirc_agent::claude_code`]).
//!
//! pirc never offers Claude Code's sign-in and never reads its credential
//! file: the node only names the file to the sandbox, which lets the program
//! read it.

use std::os::unix::fs::DirBuilderExt as _;
// What the tests beside this module name.
#[cfg(test)]
use pirc_agent::session_store::{EntryData, SessionStore};
#[cfg(test)]
use pirc_protocol::claude_code::{MODEL, PROVIDER};
#[cfg(test)]
use std::os::unix::fs::PermissionsExt as _;
use std::path::{Path, PathBuf};
use std::time::Duration;

use pirc_agent::claude_code as adapter;
use pirc_config::Env;
use pirc_config::env_allowlist::without_secrets;
use pirc_protocol::ReplyLanguage;
use pirc_protocol::claude_code::{NodeState, NodeStatus};
use pirc_protocol::mode::Mode;
use serde_json::json;

use crate::error::{ApiError, ApiResult};
use crate::external::{self, External, write_private};
use crate::router::{Request, Response};
use crate::sandbox::PrepareInput;
use crate::sandbox::claude::{CREDENTIALS_FILE, ClaudeAccess, unsupported};
use crate::services::Node;

/// Where `claude` is, when it is not on the node's `PATH`.
pub const PROGRAM_PATH_ENV: &str = "PIRC_CLAUDE_CODE_PATH";
/// The status probe runs the program twice, each with its own limit.
const PROBE_WAIT: Duration = Duration::from_secs(60);
/// Claude Code hashes a longer directory name, in a way pirc does not copy.
const PROJECT_NAME_MAX: usize = 200;

fn invalid(message: impl Into<String>) -> ApiError {
    External::ClaudeCode.unavailable(message)
}

/// The installed program: the configured path, or `claude` on the node's
/// `PATH`.
fn program(env: &Env) -> Option<PathBuf> {
    external::program(env, PROGRAM_PATH_ENV, "claude")
}

/// The variables of the node's environment that choose Claude Code's
/// credential, provider and configuration: the operator's, passed unchanged.
fn operator_names(env: &Env) -> Vec<&str> {
    env.vars()
        .map(|(name, _)| name)
        .filter(|name| {
            matches!(*name, "CLAUDE_CONFIG_DIR" | "CLAUDE_CODE_OAUTH_TOKEN")
                || adapter::launch::OPERATOR_PREFIXES
                    .iter()
                    .any(|prefix| name.starts_with(prefix))
        })
        .collect()
}

/// Claude Code's configuration directory on this node, and whether the
/// operator moved it.
fn config_dir(node: &Node) -> ApiResult<(PathBuf, bool)> {
    let config = node.config.config_dir.display().to_string();
    let settings = pirc_agent::config::load_global(&|name| {
        if name == "PIRC_CONFIG_DIR" {
            Some(config.clone())
        } else {
            node.env.get(name).map(str::to_owned)
        }
    })
    .map_err(invalid)?;
    let moved = settings
        .env
        .into_iter()
        .find(|(name, _)| name == "CLAUDE_CONFIG_DIR")
        .map(|(_, value)| value)
        .or_else(|| node.env.get("CLAUDE_CONFIG_DIR").map(str::to_owned))
        .filter(|value| !value.is_empty());
    match moved {
        Some(dir) if Path::new(&dir).is_absolute() => Ok((PathBuf::from(dir), true)),
        Some(_) => Err(invalid("CLAUDE_CONFIG_DIR must be an absolute path")),
        None => Ok((node.env.home().join(".claude"), false)),
    }
}

/// Claude Code's directory name for the transcripts of a working folder:
/// every UTF-16 unit that is not an ASCII letter or digit becomes `-`.
fn project_name(cwd: &str) -> Option<String> {
    let name: String = cwd
        .encode_utf16()
        .map(|unit| {
            u8::try_from(unit)
                .ok()
                .map(char::from)
                .filter(char::is_ascii_alphanumeric)
                .unwrap_or('-')
        })
        .collect();
    (name.len() <= PROJECT_NAME_MAX).then_some(name)
}

/// This folder's transcript directory, made before the sandbox is: the one
/// place under the configuration directory the conversation writes. A
/// symlink in its place is refused.
fn transcripts(config_dir: &Path, root: &Path) -> ApiResult<PathBuf> {
    let cwd = root
        .canonicalize()
        .map_err(|_| invalid("The working folder is not available"))?;
    let name = project_name(&cwd.display().to_string())
        .ok_or_else(|| invalid("The working folder's path is too long for Claude Code"))?;
    let dir = config_dir.join("projects").join(name);
    let made = std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&dir);
    if made.is_err() || !std::fs::symlink_metadata(&dir).is_ok_and(|meta| meta.is_dir()) {
        return Err(invalid(format!(
            "Claude Code's transcript directory {} cannot be used",
            dir.display()
        )));
    }
    Ok(dir)
}

/// `AGENTS.md` and `CLAUDE.md` of the working folder, marked as the
/// repository's: all of a project's settings Claude Code gets.
fn instructions(root: &Path) -> Option<String> {
    external::instructions(root, &["AGENTS.md", "CLAUDE.md"])
}

/// What a Claude Code conversation's runner is started with, beyond an
/// agent's.
pub struct Launch {
    pub access: ClaudeAccess,
    /// Added to the runner's environment.
    pub env: Vec<(String, String)>,
}

/// A conversation that runs Claude Code: Work only.
pub fn require_work(node: &Node, session_id: &str, mode: &Mode) -> ApiResult<()> {
    External::ClaudeCode.require_work(node, session_id, mode)
}

/// Whether the session's history records Claude Code as its model.
pub fn runs(private_session_path: &str) -> bool {
    External::of_session(private_session_path) == Some(External::ClaudeCode)
}

/// The choice of Claude Code for a new conversation ([`External::choose`]).
pub fn choose(node: &Node, session_id: &str) -> ApiResult<()> {
    External::ClaudeCode.choose(node, session_id)
}

/// Prepare what the runner of a Claude Code conversation needs: the files
/// Claude Code reads, under the session's directory (which its sandbox
/// cannot write), and what the adapter is told.
pub fn launch(
    node: &Node,
    session_dir: &Path,
    root: &Path,
    language: ReplyLanguage,
) -> ApiResult<Launch> {
    let program =
        program(&node.env).ok_or_else(|| invalid("Claude Code is not installed on this node"))?;
    let (config, moved) = config_dir(node)?;
    let transcripts = transcripts(&config, root)?;
    let files = session_dir.join("claude");
    let random = crate::util::hex(&crate::util::random_bytes::<16>());
    let socket = format!("@pirc-claude-{random}");
    let write = || -> std::io::Result<()> {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&files)?;
        let mcp = adapter::mcp_config(&node.config.agent_command, &socket);
        write_private(&files, adapter::MCP_FILE, &mcp.to_string())?;
        let moved = moved.then(|| config.display().to_string());
        let settings = adapter::settings(moved.as_deref());
        write_private(&files, adapter::SETTINGS_FILE, &settings.to_string())?;
        let path = files.join(adapter::INSTRUCTIONS_FILE);
        match external::with_language(language, instructions(root)) {
            Some(text) => write_private(&files, adapter::INSTRUCTIONS_FILE, &text),
            None => match std::fs::remove_file(path) {
                Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
                _ => Ok(()),
            },
        }
    };
    write().map_err(|_| {
        // The error can name paths.
        crate::log::error_event("file_operation_failed", "cannot write Claude Code's files").emit();
        ApiError::internal()
    })?;
    let text = |path: &Path| path.display().to_string();
    let operator = operator_names(&node.env)
        .into_iter()
        .filter_map(|name| Some((name.to_owned(), node.env.get(name)?.to_owned())));
    let env = [
        (adapter::PROGRAM_ENV, text(&program)),
        (adapter::FILES_ENV, text(&files)),
        (adapter::SOCKET_ENV, socket),
        (adapter::TRANSCRIPTS_ENV, text(&transcripts)),
        (
            adapter::GRACE_ENV,
            node.config.shutdown_grace_ms.to_string(),
        ),
    ]
    .into_iter()
    .map(|(name, value)| (name.to_owned(), value))
    .chain(operator)
    .collect();
    Ok(Launch {
        access: ClaudeAccess {
            credentials: config.join(CREDENTIALS_FILE),
            transcripts: Some(transcripts),
        },
        env,
    })
}

/// The status probe's environment: an agent's, and the operator's settings
/// for Claude Code.
pub fn environment(env: &Env) -> std::collections::BTreeMap<String, String> {
    without_secrets(env, &operator_names(env))
}

/// Ask the program in the sandbox a conversation would get.
async fn probe(node: &Node, user: &str, program: &Path) -> ApiResult<NodeStatus> {
    // A conversation's folder and session directory, empty.
    let (root, session_dir) = external::probe_folders(node, "claude-code")?;
    let (config, _) = config_dir(node)?;
    let prepared = node
        .sandbox
        .prepare_claude(
            PrepareInput {
                own_folder_only: false,
                recovery: None,
                session_id: "claude-code-status".to_owned(),
                workspace_root: root.clone(),
                session_dir,
                inference_socket: None,
                protected_paths: Vec::new(),
                workspace_memory_file: None,
                grants: Vec::new(),
                network_scope: Default::default(),
                command_domains: node.command_domains.of(Some(user)),
            },
            ClaudeAccess {
                credentials: config.join(CREDENTIALS_FILE),
                transcripts: None,
            },
            vec!["--status".to_owned()],
        )
        .await?;
    let mut env = environment(&node.env);
    env.insert(
        adapter::PROGRAM_ENV.to_owned(),
        program.display().to_string(),
    );
    let answer = external::run_probe(
        &prepared,
        &root,
        env,
        PROBE_WAIT,
        "claude_code_status_failed",
        "Claude Code",
    )
    .await;
    prepared.terminate_processes();
    prepared.cleanup();
    answer
}

/// Whether this node can run Claude Code, for `user`.
pub async fn status(node: &Node, user: &str) -> ApiResult<NodeStatus> {
    let agent = node.config.agent_args.first().is_some_and(|a| a == "agent");
    if !cfg!(target_os = "linux") || !agent {
        return Ok(NodeState::Unsupported.into());
    }
    let Some(program) = program(&node.env) else {
        return Ok(NodeState::NotInstalled.into());
    };
    match probe(node, user, &program).await {
        // The sandbox of this node cannot add what a conversation needs.
        Err(error) if error.code == unsupported().code => Ok(NodeState::Unsupported.into()),
        answer => answer,
    }
}

/// `GET /api/claude-code`.
pub(crate) async fn status_route(node: Node, request: Request) -> ApiResult<Response> {
    Ok(Response::json(json!(status(&node, &request.user).await?)))
}

#[cfg(test)]
mod tests;
