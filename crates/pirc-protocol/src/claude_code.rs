//! Work conversations that run the user's own, installed Claude Code on a
//! node (`plans/claude-code.md`): the model reference that chooses it and a
//! node's state.

use serde::{Deserialize, Serialize};

/// The provider of the model reference `claude-code/default`. It is never in
/// the model catalog, so no inference request can name it.
pub const PROVIDER: &str = "claude-code";
/// The model of the reference: Claude Code's own default.
pub const MODEL: &str = "default";
/// The name clients show for the reference.
pub const MODEL_NAME: &str = "Claude Code";
/// The oldest Claude Code pirc runs: the tested one.
pub const MINIMUM_VERSION: &str = "2.1.354";

/// Whether a model reference chooses Claude Code.
pub fn is_reference(provider: &str, model: &str) -> bool {
    provider == PROVIDER && model == MODEL
}

/// Whether a node can run Claude Code.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NodeState {
    /// The node does not answer the status route: it predates this.
    NodeTooOld,
    /// Not on this platform or sandbox.
    Unsupported,
    NotInstalled,
    /// Older than [`MINIMUM_VERSION`].
    TooOld,
    NotSignedIn,
    Ready,
}

/// `GET /api/claude-code` of a node.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NodeStatus {
    pub state: NodeState,
    /// The installed version, when the program answered with one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub version: Option<String>,
}

impl From<NodeState> for NodeStatus {
    fn from(state: NodeState) -> Self {
        Self {
            state,
            version: None,
        }
    }
}
