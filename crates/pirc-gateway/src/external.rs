//! What the Gateway does the same for the installed programs a Work
//! conversation can run (Claude Code, Antigravity): the file of the owner's
//! switch, a node's state and who may start such a conversation.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use pirc_protocol::external::NodeState;
use pirc_protocol::{HttpMethod, Mode, NodeHttpRequest};
use serde::Serialize;
use serde::de::DeserializeOwned;

use crate::app::AppState;
use crate::error::{ApiError, ApiResult};

/// An installed program a model reference chooses. Such a reference is never
/// part of the model catalog, so pots, schedules and delegated work, which
/// take only catalog models, cannot name it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum External {
    ClaudeCode,
    Antigravity,
}

impl External {
    pub fn of_reference(provider: &str, model: &str) -> Option<Self> {
        if pirc_protocol::claude_code::is_reference(provider, model) {
            Some(Self::ClaudeCode)
        } else if pirc_protocol::antigravity::is_reference(provider, model) {
            Some(Self::Antigravity)
        } else {
            None
        }
    }

    /// Whether a conversation of `mode` may run the program now.
    pub fn require_admissible(self, app: &AppState, mode: &Mode) -> ApiResult<()> {
        match self {
            Self::ClaudeCode => crate::claude_code::require_admissible(app, mode),
            Self::Antigravity => crate::antigravity::require_admissible(app, mode),
        }
    }

    /// The node of a new conversation must be ready for the program.
    pub async fn require_node(self, app: &AppState, node_id: &str, user: &str) -> ApiResult<()> {
        match self {
            Self::ClaudeCode => crate::claude_code::require_node(app, node_id, user).await,
            Self::Antigravity => crate::antigravity::require_node(app, node_id, user).await,
        }
    }
}

/// `<stateDir>/backends/<name>`, apart from `settings.json`, which an older
/// Gateway reads strictly.
pub fn switch_file(state_dir: &Path, name: &str) -> PathBuf {
    state_dir.join("backends").join(name)
}

/// The switch in `name`; `None` when there is none or it is not one this
/// version reads.
pub fn read_switch<T: DeserializeOwned>(state_dir: &Path, name: &str) -> Option<T> {
    let bytes = fs::read(switch_file(state_dir, name)).ok()?;
    serde_json::from_slice(&bytes).ok()
}

/// Serializes changes of the switches.
static WRITES: Mutex<()> = Mutex::new(());

/// Save through a fresh 0600 temporary file and a rename.
pub fn write_switch(state_dir: &Path, name: &str, switch: &impl Serialize) -> ApiResult<()> {
    let _writes = WRITES.lock().unwrap_or_else(PoisonError::into_inner);
    let file = switch_file(state_dir, name);
    let temporary = file.with_extension("json.tmp");
    let _ = fs::remove_file(&temporary);
    let result = (|| {
        let mut handle = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&temporary)?;
        handle.write_all(&serde_json::to_vec(switch)?)?;
        handle.sync_all()?;
        fs::rename(&temporary, &file)
    })();
    let _ = fs::remove_file(&temporary);
    result.map_err(|error: std::io::Error| {
        crate::log::error_event("preferences_save_failed", format!("cannot save {name}"))
            .code(crate::log::io_code(&error))
            .emit();
        ApiError::new(500, "node_error", "Unable to save the setting")
    })
}

/// Ask a node's `url` whether it can run a program. A node without the route
/// is too old; `code` and `name` are for the error when it cannot say.
pub async fn node_status<T: DeserializeOwned + From<NodeState>>(
    app: &AppState,
    node_id: &str,
    user: &str,
    url: &str,
    code: &'static str,
    name: &str,
) -> ApiResult<T> {
    let remote = app
        .nodes
        .request(
            node_id,
            NodeHttpRequest {
                method: HttpMethod::Get,
                url: url.into(),
                user: user.to_owned(),
                payload: None,
                body_base64: None,
                content_type: None,
            },
        )
        .await?;
    if remote.status == 404 {
        return Ok(NodeState::NodeTooOld.into());
    }
    let unreadable = || {
        ApiError::new(
            502,
            code,
            format!("The node could not say whether it can run {name}"),
        )
    };
    if remote.status != 200 {
        return Err(unreadable());
    }
    remote
        .body
        .and_then(|body| serde_json::from_value(body).ok())
        .ok_or_else(unreadable)
}
