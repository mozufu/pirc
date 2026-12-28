//! A pot's own memory (plans/pots.md, Runtime: Memory; P8): notes keyed by the
//! pot, never shared with another pot and deleted with it. The pot writes them
//! with `memory_note` and reads them explicitly with `memory_search`. Pots
//! read the user's approved USER entries but never write those entries.
//!
//! Each note keeps its provenance (plans/security.md, Step 4; P26): the run
//! that last wrote it, that run's origin, the lowest trust of the runs that
//! wrote it, and the time. Only notes the user promoted are prompt material
//! ([`promoted`]); a promotion covers the revision the user saw (and the
//! user's own edit of it), so the pot's later change ends it. Nothing
//! promotes a note but the user's route ([`promote`]), and no note is ever
//! read as the user's consent to an effect.
//! The user can read, edit, promote and forget any note.

use crate::memory::text::fold;
use rusqlite::{Connection, OptionalExtension, Row, params};
use serde::{Deserialize, Serialize};

use super::store;
use super::trust::{self, InputOrigin, Trust};
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};

/// The longest note, in characters.
pub const MAX_NOTE: usize = 2000;
/// The storage budget for all of a pot's notes, in characters.
pub const BUDGET: usize = 20_000;
pub const MAX_NOTES: i64 = 200;
const MAX_HITS: usize = 20;

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Note {
    pub id: String,
    pub content: String,
    pub revision: i64,
    pub created_at: i64,
    pub updated_at: i64,
    /// The lowest effective trust of the runs that wrote it. A search
    /// that returns it, or its promotion into the prompt, brings that trust
    /// into the pot's context.
    pub trust: Trust,
    /// The typed origin of the run that last wrote it; `unknown` for a note
    /// written before provenance was kept. Presentation only: it grants
    /// nothing.
    pub origin: InputOrigin,
    /// The wake of the run that last wrote it, when one was in flight.
    pub wake_id: Option<String>,
    /// When the pot last wrote it, in epoch ms; the user's edit or
    /// promotion does not change it.
    pub written_at: Option<i64>,
    /// Whether the user promoted this revision into the pot's prompt.
    pub promoted: bool,
}

/// The columns [`note_row`] reads, in its order.
const COLUMNS: &str = "id,content,revision,created_at,updated_at,trust,origin,wake_id,
    coalesce(promoted_revision=revision,0),written_at";

fn note_row(r: &Row) -> rusqlite::Result<Note> {
    Ok(Note {
        id: r.get(0)?,
        content: r.get(1)?,
        revision: r.get(2)?,
        created_at: r.get(3)?,
        updated_at: r.get(4)?,
        trust: trust::stored(r.get(5)?),
        origin: trust::parse_origin(&r.get::<_, String>(6)?),
        wake_id: r.get(7)?,
        promoted: r.get(8)?,
        written_at: r.get(9)?,
    })
}

/// The pot's notes, oldest first.
pub fn list(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<Vec<Note>> {
    store::read(conn, owner, pot_id)?;
    Ok(conn
        .prepare(&format!(
            "SELECT {COLUMNS} FROM pot_memory WHERE pot_id=?1 ORDER BY created_at, rowid"
        ))?
        .query_map([pot_id], note_row)?
        .collect::<Result<_, _>>()?)
}

/// The notes the user promoted at their current revision, oldest first: the
/// only notes placed in the pot's prompt. The caller has checked the pot.
pub fn promoted(conn: &Connection, pot_id: &str) -> ApiResult<Vec<Note>> {
    Ok(conn
        .prepare(&format!(
            "SELECT {COLUMNS} FROM pot_memory WHERE pot_id=?1 AND promoted_revision=revision
             ORDER BY created_at, rowid"
        ))?
        .query_map([pot_id], note_row)?
        .collect::<Result<_, _>>()?)
}

fn find(conn: &Connection, pot_id: &str, id: &str) -> ApiResult<Option<Note>> {
    Ok(conn
        .query_row(
            &format!("SELECT {COLUMNS} FROM pot_memory WHERE id=?1 AND pot_id=?2"),
            params![id, pot_id],
            note_row,
        )
        .optional()?)
}

fn stale(base: Option<i64>, note: &Note, message: &str) -> ApiResult<()> {
    if base.is_some_and(|seen| seen != note.revision) {
        return Err(ApiError::new(409, "revision_conflict", message));
    }
    Ok(())
}

fn used(conn: &Connection, pot_id: &str, except: Option<&str>) -> ApiResult<usize> {
    let lengths: Vec<String> = conn
        .prepare("SELECT content FROM pot_memory WHERE pot_id=?1 AND id IS NOT ?2")?
        .query_map(params![pot_id, except], |r| r.get(0))?
        .collect::<Result<_, _>>()?;
    Ok(lengths.iter().map(|text| text.chars().count()).sum())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Action {
    Add,
    Update,
    Remove,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct NoteInput {
    pub action: Action,
    #[serde(default)]
    pub id: Option<String>,
    #[serde(default)]
    pub content: Option<String>,
    /// The revision the pot last saw, for update and remove.
    #[serde(default)]
    pub base_revision: Option<i64>,
}

/// What a note write did, with what is left of the budget.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Written {
    pub note: Option<Note>,
    pub removed: bool,
    pub used: usize,
    pub budget: usize,
}

fn checked(text: Option<&str>) -> ApiResult<String> {
    let text = text.unwrap_or_default().trim();
    if text.is_empty() || text.chars().count() > MAX_NOTE {
        return Err(invalid("A note is 1 to 2000 characters"));
    }
    Ok(text.to_owned())
}

fn content(input: &NoteInput) -> ApiResult<String> {
    checked(input.content.as_deref())
}

fn current(conn: &Connection, pot_id: &str, input: &NoteInput) -> ApiResult<Note> {
    let id = input
        .id
        .as_deref()
        .ok_or_else(|| invalid("id is required"))?;
    let note = find(conn, pot_id, id)?
        .ok_or_else(|| ApiError::not_found("No such note in your memory"))?;
    // The user may have rewritten the note: a change names the revision it
    // was made from, and is shown the present text when that is not it.
    if input.base_revision != Some(note.revision) {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            format!(
                "Give baseRevision as the note's present revision, {}, after reading its present text: {}",
                note.revision, note.content
            ),
        ));
    }
    Ok(note)
}

/// The pot adds, updates or removes one of its own notes. A note records the
/// run that wrote it last, that run's origin and the time. An update makes a new
/// revision, so a promotion of the old text ends: the user confirmed that
/// text, not the new one.
pub fn write(conn: &Connection, owner: &str, pot_id: &str, input: NoteInput) -> ApiResult<Written> {
    store::read(conn, owner, pot_id)?;
    let stamp = now_ms();
    // A note keeps the lowest trust of the runs that wrote it.
    let (trust, run) = trust::effective(conn, owner, pot_id)?;
    let origin = trust::origin_str(run.origin);
    let (note, removed) = match input.action {
        Action::Add => {
            let text = content(&input)?;
            let count: i64 = conn.query_row(
                "SELECT count(*) FROM pot_memory WHERE pot_id=?1",
                [pot_id],
                |r| r.get(0),
            )?;
            if count >= MAX_NOTES {
                return Err(ApiError::new(
                    409,
                    "memory_full",
                    "Your memory has the most notes allowed; remove some",
                ));
            }
            if used(conn, pot_id, None)? + text.chars().count() > BUDGET {
                return Err(ApiError::new(
                    409,
                    "memory_full",
                    "Your memory is full; shorten or remove notes",
                ));
            }
            let id = new_id("mem");
            conn.execute(
                "INSERT INTO pot_memory(id,pot_id,content,revision,created_at,updated_at,trust,
                   wake_id,origin,written_at)
                 VALUES(?1,?2,?3,1,?4,?4,?5,?6,?7,?4)",
                params![id, pot_id, text, stamp, trust.as_str(), run.wake_id, origin],
            )?;
            (Some(id), false)
        }
        Action::Update => {
            let note = current(conn, pot_id, &input)?;
            let text = content(&input)?;
            if used(conn, pot_id, Some(&note.id))? + text.chars().count() > BUDGET {
                return Err(ApiError::new(
                    409,
                    "memory_full",
                    "Your memory is full; shorten or remove notes",
                ));
            }
            conn.execute(
                "UPDATE pot_memory SET content=?2, revision=revision+1, updated_at=?3, trust=?4,
                   wake_id=?5, origin=?6, written_at=?3
                 WHERE id=?1",
                params![
                    note.id,
                    text,
                    stamp,
                    note.trust.and(trust).as_str(),
                    run.wake_id,
                    origin
                ],
            )?;
            (Some(note.id), false)
        }
        Action::Remove => {
            let note = current(conn, pot_id, &input)?;
            conn.execute("DELETE FROM pot_memory WHERE id=?1", [&note.id])?;
            (None, true)
        }
    };
    let note = match note {
        Some(id) => find(conn, pot_id, &id)?,
        None => None,
    };
    Ok(Written {
        note,
        removed,
        used: used(conn, pot_id, None)?,
        budget: BUDGET,
    })
}

/// The pot's notes holding the most of the query's words, best first; words
/// match anywhere, ignoring case.
pub fn search(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    query: &str,
    limit: Option<usize>,
) -> ApiResult<Vec<Note>> {
    let words: Vec<String> = query
        .split_whitespace()
        .map(fold)
        .filter(|word| !word.is_empty())
        .take(20)
        .collect();
    if words.is_empty() || query.chars().count() > 500 {
        return Err(invalid("A search is 1 to 500 characters"));
    }
    let limit = limit.unwrap_or(10).clamp(1, MAX_HITS);
    let mut scored: Vec<(usize, Note)> = list(conn, owner, pot_id)?
        .into_iter()
        .filter_map(|note| {
            let text = fold(&note.content);
            let hits = words
                .iter()
                .filter(|word| text.contains(word.as_str()))
                .count();
            (hits > 0).then_some((hits, note))
        })
        .collect();
    scored.sort_by(|a, b| b.0.cmp(&a.0).then(b.1.updated_at.cmp(&a.1.updated_at)));
    Ok(scored
        .into_iter()
        .take(limit)
        .map(|(_, note)| note)
        .collect())
}

/// The user's edit of a note.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Edit {
    pub content: String,
    /// The revision the user last saw.
    pub base_revision: i64,
}

/// The user's promotion of a note into the pot's prompt, or its end.
#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Promotion {
    pub promoted: bool,
    /// The revision the user last saw.
    pub base_revision: i64,
}

/// The note the user names, at the revision they saw.
fn users_note(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    id: &str,
    base: Option<i64>,
) -> ApiResult<Note> {
    store::read(conn, owner, pot_id)?;
    let note = find(conn, pot_id, id)?.ok_or_else(|| ApiError::not_found("Note not found"))?;
    stale(
        base,
        &note,
        "The note changed since you read it; read the pot's memory again",
    )?;
    Ok(note)
}

/// The user edits a note. Its trust, origin and run stay those of what wrote
/// it: the user's edit does not make text the pot wrote the user's own. A
/// promoted note stays promoted at its new revision.
pub fn edit(conn: &Connection, owner: &str, pot_id: &str, id: &str, edit: Edit) -> ApiResult<Note> {
    let note = users_note(conn, owner, pot_id, id, Some(edit.base_revision))?;
    let text = checked(Some(&edit.content))?;
    if used(conn, pot_id, Some(&note.id))? + text.chars().count() > BUDGET {
        return Err(ApiError::new(
            400,
            "invalid_input",
            format!("The pot's memory would be over its budget of {BUDGET} characters"),
        ));
    }
    conn.execute(
        "UPDATE pot_memory SET content=?2, revision=revision+1, updated_at=?3,
           promoted_revision=CASE WHEN promoted_revision=revision THEN revision+1
             ELSE promoted_revision END
         WHERE id=?1",
        params![note.id, text, now_ms()],
    )?;
    find(conn, pot_id, &note.id)?.ok_or_else(ApiError::internal)
}

/// The user promotes a note into the pot's prompt at its current revision,
/// or ends its promotion. This is the only way a note is promoted. The
/// note's provenance does not change.
pub fn promote(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    id: &str,
    promotion: Promotion,
) -> ApiResult<Note> {
    let note = users_note(conn, owner, pot_id, id, Some(promotion.base_revision))?;
    conn.execute(
        "UPDATE pot_memory SET promoted_revision=CASE WHEN ?2 THEN revision END WHERE id=?1",
        params![note.id, promotion.promoted],
    )?;
    find(conn, pot_id, &note.id)?.ok_or_else(ApiError::internal)
}

/// The user forgets one of the pot's notes, at the revision they saw when
/// they name one.
pub fn forget(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    id: &str,
    base_revision: Option<i64>,
) -> ApiResult<()> {
    let note = users_note(conn, owner, pot_id, id, base_revision)?;
    conn.execute("DELETE FROM pot_memory WHERE id=?1", [&note.id])?;
    Ok(())
}
