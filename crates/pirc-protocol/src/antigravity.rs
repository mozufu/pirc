//! Work conversations that run the user's own, installed Antigravity CLI
//! (`agy`) on a node (`plans/antigravity.md`): the model reference that
//! chooses it, the notice it is switched on with and a node's state.

use serde::{Deserialize, Serialize};

pub use crate::external::NodeState;

/// The provider of the model reference `antigravity/default`. It is never in
/// the model catalog, so no inference request can name it.
pub const PROVIDER: &str = "antigravity";
/// The model of the reference: Antigravity's own default.
pub const MODEL: &str = "default";
/// The name clients show for the reference.
pub const MODEL_NAME: &str = "Antigravity";
/// The oldest `agy` pirc runs: the tested one.
pub const MINIMUM_VERSION: &str = "1.6.4";
/// The version of the notice the user accepts to switch this on. A changed
/// notice gets a new number, and the switch is off until it is accepted.
pub const NOTICE_VERSION: u32 = 1;

/// Whether a model reference chooses Antigravity.
pub fn is_reference(provider: &str, model: &str) -> bool {
    provider == PROVIDER && model == MODEL
}

/// `GET /api/antigravity` of a node.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NodeStatus {
    pub state: NodeState,
    /// The installed version, when the program answered with one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub version: Option<String>,
    /// The command that signs in on this node, for its own terminal.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sign_in_command: Option<String>,
    /// The account of the node, which runs that command.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub account: Option<String>,
}

impl From<NodeState> for NodeStatus {
    fn from(state: NodeState) -> Self {
        Self {
            state,
            version: None,
            sign_in_command: None,
            account: None,
        }
    }
}
