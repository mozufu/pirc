//! Events a pot could not take, while it was paused or the chat node was away,
//! reach it as one summary (P85): one wake that lists them, oldest first,
//! instead of one wake for each.

use rusqlite::{Connection, params};
use serde_json::{Value, json};

use super::effects::{self, Decision, Effect};
use crate::app::App;
use crate::db::Store;
use crate::error::ApiResult;
use crate::util::now_ms;

/// More entries than this are only counted.
const LISTED: usize = 100;

const HEADER: &str = "These were observed while you could not take them, oldest first:";
const FOOTER: &str = "Call observe_read with an eventId to look at it, and observe_note to record \
     what you notice. This is not a request from the user.";

/// Put the pot's waiting event wakes together into the oldest of them. The
/// others are settled: their events stay on record and can still be read.
pub fn summarize(conn: &Connection, pot_id: &str) -> ApiResult<()> {
    let waiting: Vec<(String, String, String)> = conn
        .prepare(
            "SELECT w.id,w.content,w.details_json FROM pot_wakes w
             WHERE w.pot_id=?1 AND w.state='queued' AND w.source='event'
               AND (w.causal_root IS NULL
                 OR EXISTS(SELECT 1 FROM causal_roots r
                           WHERE r.id=w.causal_root AND r.state='active'))
             ORDER BY w.created_at, w.rowid",
        )?
        .query_map([pot_id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
        .collect::<Result<_, _>>()?;
    let [(first, _, details), rest @ ..] = waiting.as_slice() else {
        return Ok(());
    };
    if rest.is_empty() {
        return Ok(());
    }
    let entries: Vec<Value> = waiting
        .iter()
        .flat_map(|(_, content, details)| entries(content, details))
        .collect();
    crate::db::atomic(conn, |conn| {
        write(conn, first, details, &entries)?;
        for (id, ..) in rest {
            conn.execute(
                "UPDATE pot_wakes SET state='settled',settled_at=?2 WHERE id=?1 AND state='queued'",
                params![id, now_ms()],
            )?;
        }
        Ok(())
    })
}

/// The events one wake stands for.
fn entries(content: &str, details: &str) -> Vec<Value> {
    let details: Value = serde_json::from_str(details).unwrap_or_default();
    if let Some(entries) = details["events"].as_array() {
        return entries.clone();
    }
    // The closing advice is said once, under the list.
    let text = content
        .split(" Call observe_read")
        .next()
        .unwrap_or(content);
    vec![json!({ "eventId": details["eventId"], "text": text })]
}

fn write(conn: &Connection, wake_id: &str, details: &str, entries: &[Value]) -> ApiResult<()> {
    let mut content = HEADER.to_owned();
    for (at, entry) in entries.iter().take(LISTED).enumerate() {
        let text = entry["text"].as_str().unwrap_or_default();
        content.push_str(&format!("\n{}. {text}", at + 1));
    }
    if let Some(more) = entries.len().checked_sub(LISTED).filter(|more| *more > 0) {
        content.push_str(&format!("\nand {more} more."));
    }
    content.push_str(&format!("\n{FOOTER}"));
    let mut details: Value = serde_json::from_str(details).unwrap_or_else(|_| json!({}));
    details["eventId"] = entries
        .first()
        .map_or(Value::Null, |e| e["eventId"].clone());
    details["events"] = json!(entries);
    conn.execute(
        "UPDATE pot_wakes SET content=?2,details_json=?3 WHERE id=?1",
        params![wake_id, content, details.to_string()],
    )?;
    Ok(())
}

/// Before a summary is delivered, drop the events the pot may no longer
/// observe. `true` when the wake changed and has to be read again. A summary
/// with nothing left is refused like any single event.
pub(super) fn prune(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    wake_id: &str,
    details: &str,
) -> ApiResult<bool> {
    let parsed: Value = serde_json::from_str(details).unwrap_or_default();
    let Some(listed) = parsed["events"].as_array() else {
        return Ok(false);
    };
    let mut kept = Vec::new();
    for entry in listed {
        let Some(event_id) = entry["eventId"].as_str() else {
            continue;
        };
        match effects::decide(conn, owner, pot_id, &Effect::ObserveEvent { event_id }) {
            Ok(Decision::Allowed(_)) => kept.push(entry.clone()),
            Ok(_) => {}
            Err(error) if error.status == 404 => {}
            Err(error) => return Err(error),
        }
    }
    if kept.is_empty() || kept.len() == listed.len() {
        return Ok(false);
    }
    write(conn, wake_id, details, &kept)?;
    Ok(true)
}

/// The chat node is back: what was observed meanwhile goes to each pot as one
/// summary.
pub fn host_back(app: &App, node_id: &str) {
    let conn = app.db.lock();
    if conn.assistant_node().ok().flatten().as_deref() != Some(node_id) {
        return;
    }
    let summarized = (|| -> ApiResult<()> {
        let pots: Vec<String> = conn
            .prepare(
                "SELECT DISTINCT w.pot_id FROM pot_wakes w JOIN pots p ON p.id=w.pot_id
                 WHERE w.state='queued' AND w.source='event' AND p.state='active'",
            )?
            .query_map([], |r| r.get(0))?
            .collect::<Result<_, _>>()?;
        for pot in pots {
            summarize(&conn, &pot)?;
        }
        Ok(())
    })();
    if let Err(error) = summarized {
        crate::log::warn_event("pot_summary_failed", "waiting events were not put together")
            .code(error.code)
            .emit();
    }
}
