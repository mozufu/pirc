//! Exchanges that learning gave up on, beside the ledger in
//! `<key>.learning.json`. The ledger records a skipped exchange as processed
//! with nothing learned, which versions before this file also understand;
//! this file only says which and why. It can be lost without harm to the
//! notes.

use crate::error::{ApiError, ApiResult};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    io::Write as _,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    sync::Mutex,
};

/// Failures of one exchange before it is skipped.
pub(super) const ATTEMPTS: u32 = 3;
const KEPT: usize = 100;
static FILE: Mutex<()> = Mutex::new(());

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Skipped {
    pub session_id: String,
    pub from_entry_id: String,
    pub through_entry_id: String,
    /// `invalid_output`, `incomplete` or `too_large`.
    pub reason: String,
    pub at: u64,
}
#[derive(Default, Serialize, Deserialize)]
struct Learning {
    #[serde(default)]
    failures: BTreeMap<String, u32>,
    #[serde(default)]
    skipped: Vec<Skipped>,
}
fn file(ledger: &Path) -> PathBuf {
    ledger.with_extension("learning.json")
}
fn load(ledger: &Path) -> Learning {
    std::fs::read(file(ledger))
        .ok()
        .and_then(|raw| serde_json::from_slice(&raw).ok())
        .unwrap_or_default()
}
fn save(ledger: &Path, learning: &Learning) -> ApiResult<()> {
    let path = file(ledger);
    let next = path.with_extension("json.new");
    let _ = std::fs::remove_file(&next);
    std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&next)
        .and_then(|mut out| out.write_all(&serde_json::to_vec(learning)?))
        .and_then(|()| std::fs::rename(&next, &path))
        .map_err(|_| ApiError::internal())
}
fn key(session: &str, from: &str, through: &str) -> String {
    format!("{session}/{from}/{through}")
}
/// Count one failure of the exchange; how often it has failed now.
pub(super) fn failed(ledger: &Path, session: &str, from: &str, through: &str) -> ApiResult<u32> {
    let _file = FILE.lock().unwrap_or_else(|p| p.into_inner());
    let mut learning = load(ledger);
    let count = learning
        .failures
        .entry(key(session, from, through))
        .or_default();
    *count += 1;
    let count = *count;
    while learning.failures.len() > KEPT {
        learning.failures.pop_first();
    }
    save(ledger, &learning)?;
    Ok(count)
}
/// Note the exchange as skipped, once.
pub(super) fn skip(ledger: &Path, skipped: Skipped) -> ApiResult<()> {
    let _file = FILE.lock().unwrap_or_else(|p| p.into_inner());
    let mut learning = load(ledger);
    learning.failures.remove(&key(
        &skipped.session_id,
        &skipped.from_entry_id,
        &skipped.through_entry_id,
    ));
    if learning.skipped.iter().any(|old| {
        old.session_id == skipped.session_id
            && old.from_entry_id == skipped.from_entry_id
            && old.through_entry_id == skipped.through_entry_id
    }) {
        return Ok(());
    }
    learning.skipped.push(skipped);
    let extra = learning.skipped.len().saturating_sub(KEPT);
    learning.skipped.drain(..extra);
    save(ledger, &learning)
}
#[cfg(test)]
pub(super) fn skipped(ledger: &Path) -> Vec<Skipped> {
    load(ledger).skipped
}
