//! Messages waiting in a runner's queue, kept in the node store so that a
//! stop or a restart does not lose them (P82). A row is written before the
//! agent hears of the message and removed when the message is in the
//! conversation, handed back to the user or refused. A row whose runner is
//! gone is reported as not sent.
//!
//! The agent has no id for a queued message: a row is matched by the text
//! the agent was given, oldest first, among the rows of the same runner.

use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};

use crate::error::ApiResult;

/// A message about to be given to the runner of `epoch`.
pub(crate) struct Waiting<'a> {
    pub command_id: &'a str,
    pub session_id: &'a str,
    pub epoch: i64,
    /// `steer` or `follow_up`.
    pub kind: &'a str,
    /// The text the agent gets, with what the node added to it.
    pub sent: &'a str,
    /// The text the user wrote.
    pub message: &'a str,
    pub upload_ids: &'a [String],
}

/// A message that was not sent.
pub(crate) struct NotSent {
    pub command_id: String,
    pub kind: String,
    pub message: String,
    pub upload_ids: Vec<String>,
}

pub(crate) fn store(db: &Connection, waiting: &Waiting<'_>) -> ApiResult<()> {
    db.execute(
        "INSERT INTO queued_messages (command_id, session_id, runner_epoch, kind, sent, \
         message, upload_ids, created_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        params![
            waiting.command_id,
            waiting.session_id,
            waiting.epoch,
            waiting.kind,
            waiting.sent,
            waiting.message,
            json!(waiting.upload_ids).to_string(),
            crate::util::now_ms(),
        ],
    )?;
    Ok(())
}

pub(crate) fn forget(db: &Connection, command_id: &str) -> ApiResult<()> {
    db.execute(
        "DELETE FROM queued_messages WHERE command_id=?1",
        [command_id],
    )?;
    Ok(())
}

/// The oldest message of this runner with this text left its queue.
pub(crate) fn left_queue(
    db: &Connection,
    session_id: &str,
    epoch: i64,
    sent: &str,
) -> ApiResult<()> {
    db.execute(
        "DELETE FROM queued_messages WHERE rowid = (SELECT rowid FROM queued_messages \
         WHERE session_id=?1 AND runner_epoch=?2 AND sent=?3 ORDER BY rowid LIMIT 1)",
        params![session_id, epoch, sent],
    )?;
    Ok(())
}

/// What `clear_queue` handed back: `{steering, followUp}` texts.
pub(crate) fn cleared(
    db: &Connection,
    session_id: &str,
    epoch: i64,
    cleared: &Value,
) -> ApiResult<()> {
    for queue in ["steering", "followUp"] {
        for text in cleared
            .get(queue)
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
        {
            left_queue(db, session_id, epoch, text)?;
        }
    }
    Ok(())
}

/// The session's messages that no runner holds any more, in the order they
/// were sent. `live` is the epoch of the runner that is up, if one is.
pub(crate) fn not_sent(
    db: &Connection,
    session_id: &str,
    live: Option<i64>,
) -> ApiResult<Vec<NotSent>> {
    let mut statement = db.prepare(
        "SELECT command_id, kind, message, upload_ids FROM queued_messages \
         WHERE session_id=?1 AND runner_epoch IS NOT ?2 ORDER BY rowid",
    )?;
    let rows = statement
        .query_map(params![session_id, live], |row| {
            Ok(NotSent {
                command_id: row.get(0)?,
                kind: row.get(1)?,
                message: row.get(2)?,
                upload_ids: serde_json::from_str(&row.get::<_, String>(3)?).unwrap_or_default(),
            })
        })?
        .collect::<Result<Vec<_>, _>>()?;
    Ok(rows)
}

/// The user took back or discarded the `index`th not-sent message. Whether it
/// was still there with this text.
pub(crate) fn discard(
    db: &Connection,
    session_id: &str,
    live: Option<i64>,
    index: u64,
    message: &str,
) -> ApiResult<bool> {
    let found: Option<(String, String)> = db
        .query_row(
            "SELECT command_id, message FROM queued_messages WHERE session_id=?1 AND \
             runner_epoch IS NOT ?2 ORDER BY rowid LIMIT 1 OFFSET ?3",
            params![session_id, live, i64::try_from(index).unwrap_or(i64::MAX)],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .optional()?;
    match found {
        Some((command_id, text)) if text == message => {
            forget(db, &command_id)?;
            Ok(true)
        }
        _ => Ok(false),
    }
}

/// The snapshot's `notSent` list; `None` when there is nothing to report.
pub(crate) fn report(
    db: &Connection,
    session_id: &str,
    live: Option<i64>,
) -> ApiResult<Option<Value>> {
    use crate::store::Store as _;
    let rows = not_sent(db, session_id, live)?;
    if rows.is_empty() {
        return Ok(None);
    }
    let mut list = Vec::new();
    for row in rows {
        let mut attachments = Vec::new();
        for id in &row.upload_ids {
            // An upload that is gone is left out: the text is still the user's.
            if let Ok(upload) = db.get_upload(id) {
                attachments.push(json!({ "uploadId": upload.id, "name": upload.filename,
                    "mimeType": upload.mime_type }));
            }
        }
        list.push(
            json!({ "id": row.command_id, "kind": row.kind, "message": row.message,
            "attachments": attachments }),
        );
    }
    Ok(Some(Value::Array(list)))
}
