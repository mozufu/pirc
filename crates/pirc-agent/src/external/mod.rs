//! What the adapters for the user's own installed programs share
//! (`pirc-node claude`, `pirc-node antigravity`): pirc's session file, the
//! queue of messages, approval cards with the write lease, and the program's
//! process with everything it starts.

pub mod conversation;
pub mod process;
