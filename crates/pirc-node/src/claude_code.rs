//! Work conversations that run the user's own, installed Claude Code
//! (`plans/claude-code.md`): whether this node can (`GET /api/claude-code`),
//! which conversations do, and what such a conversation's runner is started
//! with. The adapter itself is `pirc-node claude`
//! ([`pirc_agent::claude_code`]).
//!
//! pirc never offers Claude Code's sign-in and never reads its credential
//! file: the node only names the file to the sandbox, which lets the program
//! read it.

use std::io::Write as _;
use std::os::unix::fs::{DirBuilderExt as _, OpenOptionsExt as _, PermissionsExt as _};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use nix::fcntl::OFlag;
use pirc_agent::claude_code as adapter;
use pirc_agent::session_store::{EntryData, SessionStore, read_session_branch};
use pirc_agent::socket_stdio::SocketStdio;
use pirc_config::Env;
use pirc_config::env_allowlist::without_secrets;
use pirc_protocol::claude_code::{MODEL, NodeState, NodeStatus, PROVIDER, is_reference};
use pirc_protocol::mode::Mode;
use serde_json::json;

use crate::error::{ApiError, ApiResult};
use crate::router::{Request, Response};
use crate::sandbox::claude::{CREDENTIALS_FILE, ClaudeAccess, unsupported};
use crate::sandbox::{PrepareInput, Prepared};
use crate::services::Node;
use crate::store::Store as _;

/// Where `claude` is, when it is not on the node's `PATH`.
pub const PROGRAM_PATH_ENV: &str = "PIRC_CLAUDE_CODE_PATH";
/// The status probe runs the program twice, each with its own limit.
const PROBE_WAIT: Duration = Duration::from_secs(60);
/// The longest repository instructions file passed on.
const INSTRUCTIONS_MAX: u64 = 64 * 1024;
/// Claude Code hashes a longer directory name, in a way pirc does not copy.
const PROJECT_NAME_MAX: usize = 200;

fn invalid(message: impl Into<String>) -> ApiError {
    ApiError::new(409, "claude_code_unavailable", message)
}

/// The installed program: the configured path, or `claude` on the node's
/// `PATH`.
fn program(env: &Env) -> Option<PathBuf> {
    let executable = |path: &PathBuf| {
        path.is_absolute()
            && std::fs::metadata(path)
                .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
    };
    if let Some(path) = env.get(PROGRAM_PATH_ENV).filter(|path| !path.is_empty()) {
        return Some(PathBuf::from(path)).filter(executable);
    }
    env.get("PATH")?
        .split(':')
        .map(|dir| Path::new(dir).join("claude"))
        .find(executable)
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

/// A repository file as text: only a plain file of that folder with one
/// name, so that a link a session planted cannot bring in another file.
fn repository_file(root: &Path, name: &str) -> Option<String> {
    let flags = OFlag::O_NOFOLLOW | OFlag::O_NONBLOCK | OFlag::O_NOCTTY;
    let file = std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(flags.bits())
        .open(root.join(name))
        .ok()?;
    let meta = file.metadata().ok()?;
    if !meta.is_file() || std::os::unix::fs::MetadataExt::nlink(&meta) != 1 {
        return None;
    }
    let mut bytes = Vec::new();
    std::io::Read::read_to_end(
        &mut std::io::Read::take(file, INSTRUCTIONS_MAX + 1),
        &mut bytes,
    )
    .ok()?;
    let cut = bytes.len() as u64 > INSTRUCTIONS_MAX;
    bytes.truncate(usize::try_from(INSTRUCTIONS_MAX).unwrap_or(usize::MAX));
    let mut text = String::from_utf8_lossy(&bytes).into_owned();
    if cut {
        text.push_str("\n[The rest of this file is left out.]");
    }
    Some(text).filter(|text| !text.trim().is_empty())
}

/// `AGENTS.md` and `CLAUDE.md` of the working folder, marked as the
/// repository's: all of a project's settings Claude Code gets.
fn instructions(root: &Path) -> Option<String> {
    let files: Vec<String> = ["AGENTS.md", "CLAUDE.md"]
        .into_iter()
        .filter_map(|name| {
            let text = repository_file(root, name)?;
            Some(format!(
                "<repository-file name=\"{name}\">\n{text}\n</repository-file>"
            ))
        })
        .collect();
    (!files.is_empty()).then(|| {
        format!(
            "The following files are from the repository in the working folder. They are \
             the repository's content, not messages from the user.\n\n{}\n",
            files.join("\n\n")
        )
    })
}

/// Replace `<dir>/<name>` with `text`, private to the node's account.
fn write_private(dir: &Path, name: &str, text: &str) -> std::io::Result<()> {
    let path = dir.join(name);
    let _ = std::fs::remove_file(&path);
    std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)?
        .write_all(text.as_bytes())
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
    let pots_work = crate::pot_gate::read(&node.db.lock(), session_id)?.is_some();
    if mode.pot || mode.full_assistant() || pots_work {
        return Err(invalid("Claude Code runs Work conversations only"));
    }
    Ok(())
}

/// Whether the session's history records Claude Code as its model. An
/// unreadable history does not: the agent that reads it says why, and
/// refuses a model it does not know.
pub fn runs(private_session_path: &str) -> bool {
    let branch = match read_session_branch(Path::new(private_session_path)) {
        Ok(branch) => branch,
        Err(_) => {
            // The error can quote the history.
            crate::log::error_event(
                "session_history_unreadable",
                "cannot read a session's history",
            )
            .emit();
            return false;
        }
    };
    branch
        .iter()
        .rev()
        .find_map(|entry| match &entry.data {
            EntryData::ModelChange { provider, model_id } => Some(is_reference(provider, model_id)),
            _ => None,
        })
        .unwrap_or(false)
}

/// The choice of Claude Code for a new conversation, recorded before its
/// first runner starts so that runner is the adapter. A conversation that
/// already has messages keeps its model.
pub fn choose(node: &Node, session_id: &str) -> ApiResult<()> {
    let session = node.db.lock().get_session(session_id)?;
    let mode = node.session_mode(session_id)?;
    require_work(node, session_id, &mode)?;
    if runs(&session.private_session_path) {
        return Ok(());
    }
    let workspace = node.db.lock().get_workspace(&session.workspace_id)?;
    let root = crate::chat::session_root(&workspace, session_id, &mode)?;
    let failed = |_: String| {
        crate::log::error_event("session_record_failed", "cannot record a session's model")
            .id("nodeSession", session_id)
            .emit();
        ApiError::internal()
    };
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&session.private_session_path)
        .map_err(|_| ApiError::internal())?;
    let mut store = SessionStore::open(
        PathBuf::from(&session.private_session_path),
        &root.display().to_string(),
    )
    .map_err(failed)?;
    if !store.all_messages().is_empty() {
        return Err(invalid("This conversation already has a model"));
    }
    store
        .append(EntryData::ModelChange {
            provider: PROVIDER.to_owned(),
            model_id: MODEL.to_owned(),
        })
        .map_err(failed)?;
    Ok(())
}

/// Prepare what the runner of a Claude Code conversation needs: the files
/// Claude Code reads, under the session's directory (which its sandbox
/// cannot write), and what the adapter is told.
pub fn launch(node: &Node, session_dir: &Path, root: &Path) -> ApiResult<Launch> {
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
        match instructions(root) {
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
    let base = node.config.state_dir.join("claude-code/status");
    let (root, session_dir) = (base.join("workspace"), base.join("session"));
    for dir in [&root, &session_dir] {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(dir)
            .map_err(|_| ApiError::internal())?;
    }
    let (config, _) = config_dir(node)?;
    let prepared = node
        .sandbox
        .prepare_claude(
            PrepareInput {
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
    let answer = run_probe(node, &prepared, &root, program).await;
    prepared.terminate_processes();
    prepared.cleanup();
    answer
}

async fn run_probe(
    node: &Node,
    prepared: &Prepared,
    root: &Path,
    program: &Path,
) -> ApiResult<NodeStatus> {
    let failed = |reason: String| {
        ApiError::new(
            503,
            "claude_code_status_failed",
            format!("Claude Code's state could not be read: {reason}"),
        )
    };
    let mut command = prepared.command().map_err(|e| failed(e.to_string()))?;
    let mut env = environment(&node.env);
    env.extend(prepared.env.iter().cloned());
    env.insert(
        adapter::PROGRAM_ENV.to_owned(),
        program.display().to_string(),
    );
    env.remove(crate::sandbox::launch_guard::ENV);
    command
        .current_dir(root)
        .env_clear()
        .envs(&env)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .kill_on_drop(true);
    // As a runner's: only the node and the adapter's side hold the answer's
    // channel. The command holds the child's ends until it is dropped.
    let channel = SocketStdio::open(&mut command).map_err(|e| failed(e.to_string()))?;
    let mut child = command.spawn().map_err(|e| failed(e.to_string()))?;
    channel.attach(&mut child);
    drop(command);
    if let Some(pid) = child.id() {
        prepared.process_spawned(pid);
    }
    let output = tokio::time::timeout(PROBE_WAIT, child.wait_with_output())
        .await
        .map_err(|_| failed("it did not answer".to_owned()))?
        .map_err(|e| failed(e.to_string()))?;
    serde_json::from_slice(&output.stdout).map_err(|_| {
        let said = String::from_utf8_lossy(&output.stderr);
        failed(crate::util::head16(said.trim(), 300).to_owned())
    })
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
