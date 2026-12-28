//! Which notes a conversation is given when they do not all fit.

use super::View;
use crate::error::ApiResult;
use pirc_agent::features::memory::text::fold;
use serde_json::{Value, json};
use std::collections::HashSet;

/// Most notes in one answer.
pub(super) const NOTES: usize = 50;
/// The newest notes are given whatever the message is about, so a correction
/// always reaches the next conversation.
const NEWEST: usize = 10;
/// The most characters one note takes of the budget.
const NOTE_CHARS: usize = 2000;

fn ideograph(c: char) -> bool {
    matches!(c, '\u{2e80}'..='\u{9fff}' | '\u{ac00}'..='\u{d7af}' | '\u{f900}'..='\u{faff}' | '\u{20000}'..='\u{3ffff}')
}
/// The words of `text`: runs of at least three letters or digits, and each
/// pair of neighbouring characters where words are written without spaces.
fn words(text: &str) -> HashSet<String> {
    let mut words = HashSet::new();
    for run in fold(text).split(|c: char| !c.is_alphanumeric()) {
        let chars: Vec<char> = run.chars().collect();
        for part in chars.chunk_by(|a, b| ideograph(*a) == ideograph(*b)) {
            if ideograph(part[0]) {
                words.extend(part.windows(2).map(|pair| pair.iter().collect::<String>()));
            } else if part.len() >= 3 {
                words.insert(part.iter().collect());
            }
        }
    }
    words
}
/// The note as given within `cap` characters.
fn shortened(item: &Value, cap: usize) -> (Value, usize) {
    let content = item["content"].as_str().unwrap_or("");
    let length = content.chars().count();
    if length <= cap {
        return (item.clone(), length);
    }
    let mut item = item.clone();
    item["content"] = json!(
        content
            .chars()
            .take(cap - 1)
            .chain(['…'])
            .collect::<String>()
    );
    item["shortened"] = json!(true);
    (item, cap)
}
/// The newest notes, then those sharing most words with `query`, then those
/// learned in the caller's folder, newest first; returned in the order they
/// were recorded, so the block changes only when the selection does.
/// `notes` are oldest first.
pub(super) fn choose(
    view: &View,
    notes: &[&Value],
    query: &str,
    max_chars: usize,
) -> ApiResult<Vec<Value>> {
    let words_asked = words(query);
    let folder: HashSet<&str> = view
        .rows
        .iter()
        .filter(|row| row.workspace_id == view.scope.workspace)
        .map(|row| row.private_session_path.as_str())
        .collect();
    let mut order: Vec<usize> = (0..notes.len()).rev().collect();
    let older = order.split_off(NEWEST.min(order.len()));
    let mut older: Vec<_> = older
        .into_iter()
        .map(|at| {
            let content = notes[at]["content"].as_str().unwrap_or("");
            let shared = if words_asked.is_empty() {
                0
            } else {
                words(content).intersection(&words_asked).count()
            };
            let here = notes[at]["sessionDir"]
                .as_str()
                .is_some_and(|dir| folder.contains(dir));
            (shared, here, at)
        })
        .collect();
    older.sort_unstable_by(|a, b| b.cmp(a));
    order.extend(older.into_iter().map(|(_, _, at)| at));
    let cap = NOTE_CHARS.min(max_chars / 2).max(1);
    let mut left = max_chars;
    let mut chosen = Vec::new();
    for at in order {
        if chosen.len() >= NOTES {
            break;
        }
        let (note, length) = shortened(notes[at], cap);
        if length <= left {
            left -= length;
            chosen.push((at, note));
        }
    }
    chosen.sort_unstable_by_key(|(at, _)| *at);
    Ok(chosen.into_iter().map(|(_, note)| note).collect())
}
