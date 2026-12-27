//! A conversation whose transcript (`session.jsonl`) is gone. It is not opened
//! as an empty one: nothing is written and no agent starts until the user
//! chooses to go on without the history.

use std::path::{Path, PathBuf};

use pirc_agent::session_store::{SESSION_FILE, SessionStore};

use crate::error::{ApiError, ApiResult};
use crate::store::{SessionRow, Store};

/// The missing or empty file of a conversation that had content: its agent
/// has recorded a transcript and a run happened.
pub(crate) fn missing(db: &impl Store, session: &SessionRow) -> ApiResult<Option<PathBuf>> {
    if session.pi_session_id.is_none() || db.latest_run(&session.id)?.is_none() {
        return Ok(None);
    }
    let file = Path::new(&session.private_session_path).join(SESSION_FILE);
    let gone = match std::fs::metadata(&file) {
        Ok(found) => found.len() == 0,
        // Any other failure is reported by whoever reads the file.
        Err(error) => error.kind() == std::io::ErrorKind::NotFound,
    };
    Ok(gone.then_some(file))
}

/// Refuse to start an agent over a missing transcript.
pub(crate) fn require(db: &impl Store, session: &SessionRow) -> ApiResult<()> {
    match missing(db, session)? {
        None => Ok(()),
        Some(file) => Err(ApiError::new(
            409,
            "transcript_missing",
            format!(
                "The transcript of this conversation is missing: {}",
                file.display()
            ),
        )),
    }
}

/// The user's choice to go on: a new transcript in the old one's place.
pub(crate) fn start_anew(session: &SessionRow, cwd: &str) -> ApiResult<()> {
    SessionStore::open(PathBuf::from(&session.private_session_path), cwd)
        .map(|_| ())
        .map_err(|_| ApiError::internal())
}
