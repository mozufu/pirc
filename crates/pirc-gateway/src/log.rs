//! The Gateway's lines, through the shared logger ([`pirc_log`]):
//! JSON on stderr and, with `PIRC_LOG_DIR`, in `gateway.jsonl`.

pub use pirc_log::*;

/// The file in `PIRC_LOG_DIR`.
pub const FILE: &str = "gateway.jsonl";
