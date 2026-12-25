//! What the installed programs a Work conversation can hand itself to have in
//! common (Claude Code, Antigravity): a node's state for one of them.

use serde::{Deserialize, Serialize};

/// Whether a node can run one of them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NodeState {
    /// The node does not answer the status route: it predates this.
    NodeTooOld,
    /// Not on this platform or sandbox.
    Unsupported,
    NotInstalled,
    /// Older than the oldest version pirc runs.
    TooOld,
    NotSignedIn,
    /// The sign-in could not be checked, for example because its service
    /// could not be reached (Antigravity).
    CouldNotCheck,
    Ready,
}
