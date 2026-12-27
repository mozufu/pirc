//! How the Gateway's own confirmations were answered
//! (`interaction_answers.sql`). A card answered on one device says on the
//! others where and how, also in a snapshot read shortly afterwards.

use rusqlite::{Connection, OptionalExtension as _, Row, params};
use serde_json::{Value, json};

use crate::error::ApiResult;
use crate::util::now_ms;

/// How long a snapshot goes on showing an answered confirmation.
const SHOWN_MS: i64 = 10 * 60_000;
/// How long the record is kept, for a late second answer.
const KEPT_MS: i64 = 24 * 60 * 60_000;

/// One answered confirmation, in the shape of a snapshot's interaction.
fn interaction(row: &Row<'_>) -> rusqlite::Result<Value> {
    Ok(json!({
        "id": row.get::<_, String>("interaction_id")?,
        "sessionId": row.get::<_, String>("session_id")?,
        "runnerEpoch": 0,
        "kind": "confirm",
        "status": "answered",
        "answeredBy": row.get::<_, String>("client_id")?,
        "resolvedAt": row.get::<_, i64>("answered_at")?,
        "confirmed": row.get::<_, bool>("confirmed")?,
        "request": { "method": "confirm", "title": row.get::<_, String>("title")? },
    }))
}

pub fn record(
    conn: &Connection,
    session_id: &str,
    interaction_id: &str,
    title: &str,
    client_id: &str,
    confirmed: bool,
) -> ApiResult<()> {
    let now = now_ms();
    conn.execute(
        "DELETE FROM gateway_interaction_answers WHERE answered_at < ?",
        [now - KEPT_MS],
    )?;
    // The first answer stays.
    conn.execute(
        "INSERT OR IGNORE INTO gateway_interaction_answers
         (session_id,interaction_id,title,client_id,confirmed,answered_at)
         VALUES (?1,?2,?3,?4,?5,?6)",
        params![session_id, interaction_id, title, client_id, confirmed, now],
    )?;
    Ok(())
}

pub fn find(conn: &Connection, session_id: &str, interaction_id: &str) -> ApiResult<Option<Value>> {
    Ok(conn
        .query_row(
            "SELECT * FROM gateway_interaction_answers
             WHERE session_id=?1 AND interaction_id=?2",
            params![session_id, interaction_id],
            interaction,
        )
        .optional()?)
}

/// The session's confirmations answered lately.
pub fn recent(conn: &Connection, session_id: &str) -> ApiResult<Vec<Value>> {
    let mut statement = conn.prepare(
        "SELECT * FROM gateway_interaction_answers
         WHERE session_id=?1 AND answered_at >= ?2 ORDER BY answered_at",
    )?;
    let rows = statement.query_map(params![session_id, now_ms() - SHOWN_MS], interaction)?;
    Ok(rows.collect::<Result<_, _>>()?)
}
