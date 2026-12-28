//! Parsed conversation logs, kept by how far each was parsed. A log only
//! grows, so a later read parses what was appended since and nothing else.

use super::*;
use pirc_agent::journal::{Stamp, holds_at};
use pirc_agent::session_store::Validator;
use std::fs::File;
use std::os::unix::fs::FileExt as _;
use std::sync::{LazyLock, Mutex};

/// Log bytes whose parsed form is kept, over all conversations.
const KEPT_BYTES: u64 = 64 * 1024 * 1024;
/// The end of what was parsed, read again before anything is built on it.
const TAIL: usize = 4096;

struct Parsed {
    stamp: Stamp,
    validator: Validator,
    entries: Vec<SessionEntry>,
    tail: Vec<u8>,
    transcript: Arc<Transcript>,
}

static KEPT: LazyLock<Mutex<HashMap<PathBuf, Parsed>>> = LazyLock::new(Default::default);

#[cfg(test)]
thread_local! {static PARSED_BYTES: std::cell::Cell<usize> = const {std::cell::Cell::new(0)};}
/// Log bytes this thread has parsed.
#[cfg(test)]
pub(super) fn parsed_bytes() -> usize {
    PARSED_BYTES.get()
}

/// The log open at `file`, as `now` found it.
pub(super) fn read(path: &Path, file: &File, now: Stamp) -> ApiResult<Arc<Transcript>> {
    let kept = KEPT.lock().unwrap_or_else(|p| p.into_inner()).remove(path);
    // The same file, at least as long, ending where it was parsed to as it did.
    let kept = kept.filter(|kept| {
        kept.stamp == now
            || (kept.stamp.identity() == now.identity()
                && kept.stamp.length() < now.length()
                && holds_at(
                    file,
                    kept.stamp.length() - kept.tail.len() as u64,
                    &kept.tail,
                ))
    });
    let parsed = match kept {
        Some(kept) if kept.stamp == now => kept,
        kept => extend(file, now, kept)?,
    };
    let transcript = parsed.transcript.clone();
    let mut all = KEPT.lock().unwrap_or_else(|p| p.into_inner());
    let held: u64 = all.values().map(|p| p.stamp.length()).sum();
    if held + parsed.stamp.length() > KEPT_BYTES {
        all.clear();
    }
    all.insert(path.to_owned(), parsed);
    Ok(transcript)
}

/// Parse what follows `kept`, or the whole log.
fn extend(file: &File, now: Stamp, kept: Option<Parsed>) -> ApiResult<Parsed> {
    let (from, mut validator, mut entries, mut tail) = match kept {
        Some(kept) => (kept.stamp.length(), kept.validator, kept.entries, kept.tail),
        None => Default::default(),
    };
    let mut raw = vec![0; usize::try_from(now.length() - from).map_err(|_| ApiError::internal())?];
    file.read_exact_at(&mut raw, from)
        .map_err(|_| unavailable("source_changed"))?;
    #[cfg(test)]
    PARSED_BYTES.set(PARSED_BYTES.get() + raw.len());
    let new = pirc_agent::journal::parse(&raw).map_err(err)?;
    // A line not yet ended would be continued by the next append.
    if new.incomplete || new.needs_newline {
        return Err(unavailable("source_incomplete"));
    }
    for value in new.values {
        validator.add(&value).map_err(err)?;
        entries.push(SessionEntry::from_value(value).map_err(err)?);
    }
    tail.extend_from_slice(&raw[raw.len().saturating_sub(TAIL)..]);
    tail.drain(..tail.len().saturating_sub(TAIL));
    let transcript = Arc::new(branch(&entries)?);
    Ok(Parsed {
        stamp: now,
        validator,
        entries,
        tail,
        transcript,
    })
}

/// A branch edit changes ancestry; use the same branch as the session reader.
fn branch(entries: &[SessionEntry]) -> ApiResult<Transcript> {
    let by: HashMap<_, _> = entries.iter().map(|e| (e.id.as_str(), e)).collect();
    let mut branch = Vec::new();
    let mut current = entries.last();
    while let Some(e) = current {
        branch.push(e.clone());
        current = e.parent_id.as_deref().and_then(|id| by.get(id).copied());
        if branch.len() > entries.len() {
            return Err(unavailable("source_cycle"));
        }
    }
    branch.reverse();
    let on: HashSet<_> = branch.iter().map(|e| e.id.as_str()).collect();
    let aside = entries
        .iter()
        .filter(|e| !on.contains(e.id.as_str()))
        .map(|e| (e.id.clone(), e.parent_id.clone()))
        .collect();
    drop(on);
    Ok(Transcript { branch, aside })
}
