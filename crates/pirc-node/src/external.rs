//! What Work conversations that run one of the user's own installed programs
//! have in common on a node (Claude Code, Antigravity): which conversations
//! do, choosing it, finding the program, the repository's instructions and
//! the status probe in a sandbox.

use std::io::Write as _;
use std::os::unix::fs::{DirBuilderExt as _, OpenOptionsExt as _, PermissionsExt as _};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use nix::fcntl::OFlag;
use pirc_agent::session_store::{EntryData, SessionEntry, SessionStore, read_session_branch};
use pirc_agent::socket_stdio::SocketStdio;
use pirc_config::Env;
use pirc_protocol::ReplyLanguage;
use pirc_protocol::mode::Mode;
use serde::de::DeserializeOwned;

use crate::error::{ApiError, ApiResult};
use crate::sandbox::Prepared;
use crate::services::Node;
use crate::store::Store as _;

/// The longest repository instructions file passed on.
const INSTRUCTIONS_MAX: u64 = 64 * 1024;

/// A program a conversation can run in place of pirc's agent.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum External {
    ClaudeCode,
    Antigravity,
}

impl External {
    /// The program a model reference chooses.
    pub fn of_reference(provider: &str, model: &str) -> Option<Self> {
        if pirc_protocol::claude_code::is_reference(provider, model) {
            Some(Self::ClaudeCode)
        } else if pirc_protocol::antigravity::is_reference(provider, model) {
            Some(Self::Antigravity)
        } else {
            None
        }
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::ClaudeCode => pirc_protocol::claude_code::MODEL_NAME,
            Self::Antigravity => pirc_protocol::antigravity::MODEL_NAME,
        }
    }

    pub fn provider(self) -> &'static str {
        match self {
            Self::ClaudeCode => pirc_protocol::claude_code::PROVIDER,
            Self::Antigravity => pirc_protocol::antigravity::PROVIDER,
        }
    }

    pub fn model(self) -> &'static str {
        match self {
            Self::ClaudeCode => pirc_protocol::claude_code::MODEL,
            Self::Antigravity => pirc_protocol::antigravity::MODEL,
        }
    }

    /// "A Claude Code conversation", "An Antigravity conversation".
    pub fn a_conversation(self) -> &'static str {
        match self {
            Self::ClaudeCode => "A Claude Code conversation",
            Self::Antigravity => "An Antigravity conversation",
        }
    }

    /// The error of a conversation that cannot be had.
    pub fn unavailable(self, message: impl Into<String>) -> ApiError {
        let code = match self {
            Self::ClaudeCode => "claude_code_unavailable",
            Self::Antigravity => "antigravity_unavailable",
        };
        ApiError::new(409, code, message)
    }

    /// The error of something such a conversation does not do.
    pub fn refuses(self, what: &str) -> ApiError {
        let code = match self {
            Self::ClaudeCode => "claude_code_unsupported",
            Self::Antigravity => "antigravity_unsupported",
        };
        ApiError::new(409, code, format!("{} {what}", self.a_conversation()))
    }

    /// The program the session's history records as its model. An unreadable
    /// history does not: the agent that reads it says why, and refuses a
    /// model it does not know.
    pub fn of_session(private_session_path: &str) -> Option<Self> {
        let branch = match read_session_branch(Path::new(private_session_path)) {
            Ok(branch) => branch,
            Err(_) => {
                // The error can quote the history.
                crate::log::error_event(
                    "session_history_unreadable",
                    "cannot read a session's history",
                )
                .emit();
                return None;
            }
        };
        Self::of_branch(&branch)
    }

    /// [`Self::of_session`] of a history already read.
    pub fn of_branch(branch: &[SessionEntry]) -> Option<Self> {
        branch.iter().rev().find_map(|entry| match &entry.data {
            EntryData::ModelChange { provider, model_id } => {
                Some(Self::of_reference(provider, model_id))
            }
            _ => None,
        })?
    }

    /// A conversation that runs one: Work only.
    pub fn require_work(self, node: &Node, session_id: &str, mode: &Mode) -> ApiResult<()> {
        let pots_work = crate::pot_gate::read(&node.db.lock(), session_id)?.is_some();
        if mode.pot || mode.full_assistant() || pots_work {
            return Err(self.unavailable(format!("{} runs Work conversations only", self.name())));
        }
        Ok(())
    }

    /// The choice of this program for a new conversation, recorded before its
    /// first runner starts so that runner is the adapter. A conversation that
    /// already has messages keeps its model.
    pub fn choose(self, node: &Node, session_id: &str) -> ApiResult<()> {
        let session = node.db.lock().get_session(session_id)?;
        let mode = node.session_mode(session_id)?;
        self.require_work(node, session_id, &mode)?;
        if Self::of_session(&session.private_session_path) == Some(self) {
            return Ok(());
        }
        let workspace = node.db.lock().session_workspace(&session)?;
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
            return Err(self.unavailable("This conversation already has a model"));
        }
        store
            .append(EntryData::ModelChange {
                provider: self.provider().to_owned(),
                model_id: self.model().to_owned(),
            })
            .map_err(failed)?;
        Ok(())
    }
}

fn executable(path: &PathBuf) -> bool {
    path.is_absolute()
        && std::fs::metadata(path)
            .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
}

/// An installed program: the path `configured` in the environment, or `name`
/// on the node's `PATH`.
pub fn program(env: &Env, configured: &str, name: &str) -> Option<PathBuf> {
    if let Some(path) = env.get(configured).filter(|path| !path.is_empty()) {
        return Some(PathBuf::from(path)).filter(executable);
    }
    env.get("PATH")?
        .split(':')
        .map(|dir| Path::new(dir).join(name))
        .find(executable)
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

/// The files `names` of the working folder, marked as the repository's.
pub fn instructions(root: &Path, names: &[&str]) -> Option<String> {
    let files: Vec<String> = names
        .iter()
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

/// What the program is told beside the user's messages: the language to write
/// in, which is the user's word, before the files of the repository.
pub fn with_language(language: ReplyLanguage, files: Option<String>) -> Option<String> {
    let told = pirc_agent::tools::prompts::reply_language_prompt(language);
    match (told, files) {
        (Some(told), Some(files)) => Some(format!("{told}\n\n{files}")),
        (told, files) => told.or(files),
    }
}

/// Replace `<dir>/<name>` with `text`, private to the node's account.
pub fn write_private(dir: &Path, name: &str, text: &str) -> std::io::Result<()> {
    let path = dir.join(name);
    let _ = std::fs::remove_file(&path);
    std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)?
        .write_all(text.as_bytes())
}

/// The empty folder and session directory a status probe runs with, under
/// `<state>/<name>/status`.
pub fn probe_folders(node: &Node, name: &str) -> ApiResult<(PathBuf, PathBuf)> {
    let base = node.config.state_dir.join(name).join("status");
    let (root, session_dir) = (base.join("workspace"), base.join("session"));
    for dir in [&root, &session_dir] {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(dir)
            .map_err(|_| ApiError::internal())?;
    }
    Ok((root, session_dir))
}

/// Run `prepared`, an adapter asked for its `--status`, in `root` with `env`
/// for at most `wait`, and read its answer. `code` and `name` are for the
/// error when there is none.
pub async fn run_probe<T: DeserializeOwned>(
    prepared: &Prepared,
    root: &Path,
    mut env: std::collections::BTreeMap<String, String>,
    wait: Duration,
    code: &'static str,
    name: &str,
) -> ApiResult<T> {
    let failed = |reason: String| {
        ApiError::new(
            503,
            code,
            format!("{name}'s state could not be read: {reason}"),
        )
    };
    let mut command = prepared.command().map_err(|e| failed(e.to_string()))?;
    env.extend(prepared.env.iter().cloned());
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
    let output = tokio::time::timeout(wait, child.wait_with_output())
        .await
        .map_err(|_| failed("it did not answer".to_owned()))?
        .map_err(|e| failed(e.to_string()))?;
    serde_json::from_slice(&output.stdout).map_err(|_| {
        let said = String::from_utf8_lossy(&output.stderr);
        failed(crate::util::head16(said.trim(), 300).to_owned())
    })
}
