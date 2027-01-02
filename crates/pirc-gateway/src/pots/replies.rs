//! Replies: the rounds a pot takes for the messages written in a thread
//! (P76, plans/app-ui-f.md 5). A reply is a `pot_wakes` row caused by a user,
//! group or pot-DM message; the app reads them with
//! `GET /api/threads/{id}/replies` and learns of changes from the
//! `thread_replies_changed` hint, which names only the thread.
//!
//! - **Phase** (derived by the schema, `pots/replies.sql`): `received`,
//!   `thinking`, `replying`, `stopping`, `done`, `failed`, `refused`,
//!   `stopped`. Each phase change raises the reply's `version` by one.
//! - **Replying** starts at the first assistant text of the pot's session
//!   after it took the wake, seen in the session's event stream. Thinking
//!   deltas do not count. The reply is posted when the run ends: the pot's
//!   messages carry the reply's ID (`wakeId`), and `done` lists them.
//! - **Expiry.** An open reply carries `expiresAt`, [`EXPIRY_MS`] after the
//!   last time the Gateway saw the pot's session alive: any event of the
//!   session (at most one renewal in [`RENEW_STEP_MS`]) and every look at the
//!   pot's run (events that end or wait on it, and the 30 second sweep). An
//!   app that reads a reply past its expiry stops showing it as in progress
//!   and reads again; the phase itself is never changed by a clock.
//! - **Recently settled** means settled within [`SETTLED_WINDOW_MS`]; at most
//!   [`LIST_MAX`] replies, newest last.
//! - **Stop** (a direct thread only): see [`stop`].

use std::collections::HashMap;
use std::sync::Mutex;

use rusqlite::{Connection, OptionalExtension, params};
use serde::Serialize;
use serde_json::{Value, json};

use super::threads;
use crate::app::AppState;
use crate::error::{ApiError, ApiResult};
use crate::events::GatewayEvent;
use crate::util::now_ms;

/// How long an open reply stays live without a sign of life.
pub const EXPIRY_MS: i64 = 90_000;
/// A session's events renew the replies it works on at most this often.
pub const RENEW_STEP_MS: i64 = 10_000;
/// A settled reply is listed for this long.
pub const SETTLED_WINDOW_MS: i64 = 10 * 60_000;
/// The most replies one read returns.
pub const LIST_MAX: i64 = 50;
/// The longest reason a failed or refused reply carries, in characters.
const REASON_MAX: usize = 400;

/// What starts a reply: a message written in a thread.
const MESSAGE_SOURCES: &str = "('user','group','dm')";
const OPEN_STATES: &str = "('queued','delivering','delivered')";

/// One reply round as the API shows it.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Reply {
    pub id: String,
    pub thread_id: String,
    pub pot_id: String,
    /// The message that caused the round.
    pub trigger_message_id: Option<String>,
    /// `received`, `thinking`, `replying`, `stopping`, `done`, `failed`,
    /// `refused` or `stopped`.
    pub phase: String,
    /// Raised by one at every phase change.
    pub version: i64,
    pub created_at: i64,
    /// When the session took the message; absent before.
    pub started_at: Option<i64>,
    /// While open: when the reply lapses unless the session shows signs of
    /// life. Absent once settled.
    pub expires_at: Option<i64>,
    pub settled_at: Option<i64>,
    /// The pot's messages this round produced, oldest first (a round can
    /// produce several, or none).
    pub message_ids: Vec<String>,
    /// Why a failed or refused reply did not answer.
    pub reason: Option<String>,
    /// Why a reply still queued waits: `paused`, `host_away` or `budget`. Its message
    /// can be taken back meanwhile.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub waiting: Option<&'static str>,
    /// It is not known yet whether the pot got the message; the Gateway asks
    /// the chat node as soon as it can.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub checking: bool,
    /// Its message went into the reply that was under way.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub joined: bool,
    /// Still queued while the pot works on something outside this thread. Its
    /// message can be taken back meanwhile.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub busy_elsewhere: bool,
    /// The pot asked the user something and waits for the answer.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub asking: bool,
    /// A stop met its message before the pot had it (P82). It is not sent by
    /// itself and can be taken back.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub not_sent: bool,
    /// Still queued (not being sent).
    #[serde(skip)]
    queued: bool,
}

const SELECT: &str = "SELECT id,thread_id,pot_id,details_json,phase,reply_version,created_at,
  delivered_at,expires_at,settled_at,error,state,stop_state FROM pot_wakes";

fn row(conn: &Connection, r: &rusqlite::Row) -> rusqlite::Result<Reply> {
    let id: String = r.get(0)?;
    let details: String = r.get(3)?;
    let phase: String = r.get(4)?;
    let state: String = r.get(11)?;
    let open = matches!(state.as_str(), "queued" | "delivering" | "delivered");
    let error: Option<String> = r.get(10)?;
    let checking = state == "delivered"
        && error.is_some()
        && r.get_ref(12)?.data_type() == rusqlite::types::Type::Null;
    let details = serde_json::from_str::<Value>(&details).unwrap_or_default();
    let joining = state == "queued" && !details["joined"].is_null();
    let phase_not_sent = phase == "stopped" && details["notSent"] == true;
    let reason = match phase.as_str() {
        "failed" | "refused" => error
            .map(|text| text.trim().chars().take(REASON_MAX).collect::<String>())
            .filter(|text| !text.is_empty()),
        _ => None,
    };
    let message_ids = conn
        .prepare_cached("SELECT id FROM messages WHERE wake_id=?1 ORDER BY seq")?
        .query_map([&id], |m| m.get(0))?
        .collect::<Result<Vec<String>, _>>()?;
    Ok(Reply {
        thread_id: r.get(1)?,
        pot_id: r.get(2)?,
        trigger_message_id: details["messageId"].as_str().map(str::to_owned),
        phase,
        version: r.get(5)?,
        created_at: r.get(6)?,
        started_at: r.get(7)?,
        expires_at: if open { r.get(8)? } else { None },
        settled_at: r.get(9)?,
        message_ids,
        reason,
        waiting: None,
        checking,
        joined: joining || (open && !details["joinedTo"].is_null()),
        busy_elsewhere: false,
        asking: false,
        not_sent: phase_not_sent,
        queued: state == "queued" && !joining,
        id,
    })
}

/// The thread's open and recently settled replies and those whose message was
/// not sent, oldest first, within the owner's read scope: a thread of another
/// account is not found.
pub fn list(conn: &Connection, owner: &str, thread_id: &str, now: i64) -> ApiResult<Vec<Reply>> {
    threads::get(conn, owner, thread_id)?;
    let mut replies: Vec<Reply> = conn
        .prepare(&format!(
            "{SELECT} WHERE thread_id=?1 AND owner_user=?2 AND source IN {MESSAGE_SOURCES}
               AND (state IN {OPEN_STATES} OR settled_at>=?3
                 OR (stop_state='stopped' AND json_extract(details_json,'$.notSent')))
             ORDER BY created_at DESC, rowid DESC LIMIT ?4"
        ))?
        .query_map(
            params![thread_id, owner, now - SETTLED_WINDOW_MS, LIST_MAX],
            |r| row(conn, r),
        )?
        .collect::<Result<_, _>>()?;
    replies.reverse();
    Ok(replies)
}

/// Say why each queued reply waits. A waiting reply does not lapse: each
/// read renews it.
pub fn explain_waiting(
    conn: &Connection,
    replies: &mut [Reply],
    host_away: bool,
    now: i64,
    short_of_budget: impl Fn(&str) -> ApiResult<bool>,
) -> ApiResult<()> {
    for reply in replies.iter_mut().filter(|reply| reply.queued) {
        let active: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM pots WHERE id=?1 AND state='active')",
            [&reply.pot_id],
            |r| r.get(0),
        )?;
        reply.waiting = if !active {
            Some("paused")
        } else if host_away {
            Some("host_away")
        } else if short_of_budget(&reply.pot_id)? {
            Some("budget")
        } else {
            None
        };
        reply.busy_elsewhere = reply.waiting.is_none()
            && conn.query_row(
                &format!(
                    "SELECT EXISTS(SELECT 1 FROM pot_wakes
                     WHERE pot_id=?1 AND state IN ('delivering','delivered')
                       AND (thread_id IS NOT ?2 OR source NOT IN {MESSAGE_SOURCES}))"
                ),
                [&reply.pot_id, &reply.thread_id],
                |r| r.get(0),
            )?;
        if reply.waiting.is_some() {
            reply.expires_at = Some(now + EXPIRY_MS);
        }
    }
    Ok(())
}

/// Say which replies wait for the user: those the pots' sessions work on
/// while `asks` counts an open question of that session.
pub fn explain_asking(
    conn: &Connection,
    replies: &mut [Reply],
    asks: impl Fn(&str) -> bool,
) -> ApiResult<()> {
    let working = |reply: &&mut Reply| matches!(reply.phase.as_str(), "thinking" | "replying");
    for reply in replies.iter_mut().filter(working) {
        let session: Option<String> = conn
            .query_row(
                "SELECT session_id FROM pot_runtime WHERE pot_id=?1",
                [&reply.pot_id],
                |r| r.get(0),
            )
            .optional()?
            .flatten();
        reply.asking = session.is_some_and(|session| asks(&session));
    }
    Ok(())
}

/// Tell the owners' apps that queued replies may now wait for another reason
/// (the chat node came or went).
pub fn waiting_changed(app: &crate::app::App) {
    let threads: Vec<(String, String)> = {
        let conn = app.db.lock();
        conn.prepare(&format!(
            "SELECT DISTINCT owner_user,thread_id FROM pot_wakes
             WHERE state='queued' AND thread_id IS NOT NULL AND source IN {MESSAGE_SOURCES}"
        ))
        .and_then(|mut stmt| {
            stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
                .and_then(|rows| rows.collect())
        })
        .unwrap_or_default()
    };
    for (owner, thread) in threads {
        app.thread_replies_changed(&owner, &thread);
    }
}

/// One reply of the thread.
pub fn get(conn: &Connection, owner: &str, thread_id: &str, id: &str) -> ApiResult<Reply> {
    threads::get(conn, owner, thread_id)?;
    conn.query_row(
        &format!(
            "{SELECT} WHERE id=?1 AND thread_id=?2 AND owner_user=?3 AND source IN {MESSAGE_SOURCES}"
        ),
        params![id, thread_id, owner],
        |r| row(conn, r),
    )
    .optional()?
    .ok_or_else(|| ApiError::not_found("Reply not found"))
}

/// The thread a wake answers, if it is a reply to a message.
fn reply_thread(conn: &Connection, wake_id: &str) -> Option<(String, String)> {
    conn.query_row(
        &format!(
            "SELECT owner_user,thread_id FROM pot_wakes
             WHERE id=?1 AND thread_id IS NOT NULL AND source IN {MESSAGE_SOURCES}"
        ),
        [wake_id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .optional()
    .ok()
    .flatten()
}

/// Tell the owner's apps that the reply `wake_id` changed (a no-op for a wake
/// that is not a reply to a message).
pub fn changed(app: &AppState, wake_id: &str) {
    let found = reply_thread(&app.db.lock(), wake_id);
    if let Some((owner, thread)) = found {
        app.thread_replies_changed(&owner, &thread);
    }
}

/// The threads with replies in flight or waiting for `column = value`
/// (`pot_id` or `causal_root`), read before an operation that fails or
/// removes them, so the apps can be told.
pub fn open_threads(conn: &Connection, column: &str, value: &str) -> Vec<String> {
    debug_assert!(matches!(column, "pot_id" | "causal_root"));
    let query = format!(
        "SELECT DISTINCT thread_id FROM pot_wakes
         WHERE {column}=?1 AND state IN {OPEN_STATES} AND thread_id IS NOT NULL
           AND source IN {MESSAGE_SOURCES}"
    );
    conn.prepare(&query)
        .and_then(|mut stmt| {
            stmt.query_map([value], |r| r.get(0))
                .and_then(|rows| rows.collect())
        })
        .unwrap_or_default()
}

/// Tell the owner's apps about `threads` (see [`open_threads`]).
pub fn changed_in(app: &AppState, owner: &str, threads: &[String]) {
    for thread in threads {
        app.thread_replies_changed(owner, thread);
    }
}

/// The Gateway still has the pot's open replies in hand: they live on.
pub fn renew(conn: &Connection, pot_id: &str, now: i64) -> rusqlite::Result<usize> {
    conn.execute(
        &format!(
            "UPDATE pot_wakes SET expires_at=?2 WHERE pot_id=?1 AND state IN {OPEN_STATES}
               AND (expires_at IS NULL OR expires_at<?2)"
        ),
        params![pot_id, now + EXPIRY_MS],
    )
}

// ---- output seen in the pot's session --------------------------------------------

/// What the event stream showed about a pot's session.
#[derive(Debug, PartialEq, Eq)]
pub enum Signal {
    /// The first assistant text of `wake_id`'s run.
    Text { session_id: String, wake_id: String },
    /// The session took `wake_id` into its run.
    Took { session_id: String, wake_id: String },
    /// The session is alive and working on its run.
    Alive { session_id: String },
}

struct Taken {
    wake_id: String,
    text: bool,
    renewed: i64,
}

/// The wake each pot session took last, as its events showed. In memory
/// only: after a restart a run already under way stays `thinking` until it
/// ends, and nothing is guessed.
#[derive(Default)]
pub struct Observed {
    taken: Mutex<HashMap<String, Taken>>,
}

impl Observed {
    fn taken(&self) -> std::sync::MutexGuard<'_, HashMap<String, Taken>> {
        self.taken
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// Read one event, in the order the hub publishes them. Cheap and free
    /// of any database work: callers run it under the hub's lock.
    pub fn note(&self, event: &GatewayEvent) -> Option<Signal> {
        if event.kind != "pi_event" {
            return None;
        }
        let data = event.data.as_ref()?;
        let session_id = &event.session_id;
        let mut taken = self.taken();
        // The session took a pot wake into its run: from here its output
        // belongs to that wake.
        if data["type"] == "message_start"
            && data["message"]["role"] == "custom"
            && data["message"]["customType"] == "pot-wake"
            && let Some(wake_id) = data["message"]["details"]["wakeId"].as_str()
        {
            taken.insert(
                session_id.clone(),
                Taken {
                    wake_id: wake_id.to_owned(),
                    text: false,
                    renewed: event.timestamp,
                },
            );
            return Some(Signal::Took {
                session_id: session_id.clone(),
                wake_id: wake_id.to_owned(),
            });
        }
        let entry = taken.get_mut(session_id)?;
        let assistant = &data["assistantMessageEvent"];
        if data["type"] == "message_update"
            && assistant["type"] == "text_delta"
            && !entry.text
            && assistant["delta"]
                .as_str()
                .is_some_and(|text| !text.trim().is_empty())
        {
            entry.text = true;
            entry.renewed = event.timestamp;
            return Some(Signal::Text {
                session_id: session_id.clone(),
                wake_id: entry.wake_id.clone(),
            });
        }
        if event.timestamp - entry.renewed >= RENEW_STEP_MS {
            entry.renewed = event.timestamp;
            return Some(Signal::Alive {
                session_id: session_id.clone(),
            });
        }
        None
    }
}

/// Whether the session has shown text for `wake_id`, the wake it took last.
pub(super) fn shows_text(app: &AppState, session_id: &str, wake_id: &str) -> bool {
    app.slots
        .get_or_init(Observed::default)
        .taken()
        .get(session_id)
        .is_some_and(|taken| taken.wake_id == wake_id && taken.text)
}

/// Record what a signal shows and tell the owner's apps.
pub fn apply(app: &AppState, signal: Signal) -> ApiResult<()> {
    let now = now_ms();
    let conn = app.db.lock();
    match signal {
        Signal::Text {
            session_id,
            wake_id,
        } => {
            let Some((_, pot_id)) = super::runtime::pot_of(&conn, &session_id) else {
                return Ok(());
            };
            // Only the round in flight of this pot: the output of an earlier
            // round that arrives late finds its wake settled and changes
            // nothing.
            let marked = conn.execute(
                &format!(
                    "UPDATE pot_wakes SET replying_at=?3,expires_at=?4
                     WHERE id=?1 AND pot_id=?2 AND state IN ('delivering','delivered')
                       AND replying_at IS NULL AND source IN {MESSAGE_SOURCES}"
                ),
                params![wake_id, pot_id, now, now + EXPIRY_MS],
            )?;
            if marked == 1 {
                drop(conn);
                changed(app, &wake_id);
            }
        }
        // The message that joined the round in flight is the round now.
        Signal::Took {
            session_id,
            wake_id,
        } => {
            let joined: bool = conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM pot_wakes WHERE id=?1 AND state='queued'
                   AND json_extract(details_json,'$.joined') IS NOT NULL)",
                [&wake_id],
                |r| r.get(0),
            )?;
            if joined && let Some((owner, pot_id)) = super::runtime::pot_of(&conn, &session_id) {
                drop(conn);
                super::runtime::kick(app, &owner, &pot_id);
            }
        }
        Signal::Alive { session_id } => {
            if let Some((_, pot_id)) = super::runtime::pot_of(&conn, &session_id) {
                renew(&conn, &pot_id, now)?;
            }
        }
    }
    Ok(())
}

#[cfg(test)]
/// Read one event as the listener does, then apply what it shows (tests, and
/// anything that has the event in hand).
pub fn observe(app: &AppState, event: &GatewayEvent) -> ApiResult<()> {
    let observed = app.slots.get_or_init(Observed::default);
    match observed.note(event) {
        Some(signal) => apply(app, signal),
        None => Ok(()),
    }
}

// ---- stopping a reply -----------------------------------------------------------

/// What a stop request found.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum StopResult {
    /// The stop is recorded and the session is being stopped; the reply is
    /// `stopping` until the outcome is known.
    Stopping,
    /// The round ended because of the stop.
    Stopped,
    /// The reply had already ended on its own; nothing was stopped.
    TooLate,
}

/// End a wake the pot never had because of a stop: its message is not sent and
/// stays for the user, who can take it back. Says whether it did.
pub(super) fn not_sent(conn: &Connection, wake_id: &str) -> ApiResult<bool> {
    Ok(conn.execute(
        "UPDATE pot_wakes SET state='settled',settled_at=?2,stop_state='stopped',
           stop_requested_at=COALESCE(stop_requested_at,?2),reply=NULL,error=NULL,
           details_json=json_set(json_remove(details_json,'$.joined'),'$.notSent',json('true'))
         WHERE id=?1 AND (stop_state='stopping' OR (stop_state IS NULL AND state='queued'
             AND json_extract(details_json,'$.joined') IS NULL))
           AND state IN ('queued','delivering','delivered')",
        params![wake_id, now_ms()],
    )? == 1)
}

/// A stop of `stopped` also meets the user's messages that wait in its thread,
/// with `behind` only those written after it.
fn hold_waiting(conn: &Connection, stopped: &Reply, behind: bool, now: i64) -> ApiResult<()> {
    let waiting = "thread_id=?1 AND pot_id=?2 AND source='user' AND from_pot IS NULL
        AND state='queued' AND stop_state IS NULL AND id!=?3
        AND (NOT ?4 OR rowid>(SELECT rowid FROM pot_wakes WHERE id=?3))";
    let of = params![stopped.thread_id, stopped.pot_id, stopped.id, behind];
    let ids: Vec<String> = conn
        .prepare(&format!(
            "SELECT id FROM pot_wakes WHERE {waiting}
               AND json_extract(details_json,'$.joined') IS NULL"
        ))?
        .query_map(of, |r| r.get(0))?
        .collect::<Result<_, _>>()?;
    for id in &ids {
        not_sent(conn, id)?;
    }
    // Sent along already: whether the session took it shows when the round
    // ends.
    conn.execute(
        &format!("UPDATE pot_wakes SET stop_state='stopping',stop_requested_at=?5 WHERE {waiting}"),
        params![stopped.thread_id, stopped.pot_id, stopped.id, behind, now],
    )?;
    Ok(())
}

/// The user asks to stop a reply in a direct thread.
///
/// - Groups (and pot DMs) have no stop action: refused with
///   `stop_unsupported`.
/// - A reply that is already `stopping`, `stopped`, `done`, `failed` or
///   `refused` answers as it stands, whatever `version` the caller holds, and
///   changes nothing: a repeated or late stop never reaches another round.
/// - Otherwise `version` must be the reply's current one (`stale_reply`).
/// - A round still waiting in the queue is settled `stopped` at once, as not
///   sent: the session never gets it. A round the session has is marked `stopping`; the
///   pot's next wake is held (the round stays in flight) until the stop's
///   outcome is known, and the session's `stop` goes to it only while this
///   round is the one in flight (`runtime::check`). One that joined the round
///   in flight is stopped once the session has taken it.
/// - Nothing starts by itself after a stop (P82): the user's messages in the
///   thread that wait behind the stopped round are not sent either, and one
///   that joined it is stopped with it.
///
/// Returns the reply and the result, and whether the session needs a stop.
pub fn stop(
    conn: &Connection,
    owner: &str,
    thread_id: &str,
    reply_id: &str,
    version: i64,
) -> ApiResult<(Reply, StopResult, bool)> {
    let thread = threads::get(conn, owner, thread_id)?;
    if thread.kind != "direct" {
        return Err(ApiError::new(
            409,
            "stop_unsupported",
            "A reply can be stopped only in a direct conversation with a pot",
        ));
    }
    let current = get(conn, owner, thread_id, reply_id)?;
    match current.phase.as_str() {
        "stopping" => return Ok((current, StopResult::Stopping, false)),
        "stopped" => return Ok((current, StopResult::Stopped, false)),
        "done" | "failed" | "refused" => return Ok((current, StopResult::TooLate, false)),
        _ if current.version != version => {
            return Err(
                ApiError::new(409, "stale_reply", "The reply changed; read it again")
                    .with_details(json!({ "reply": current })),
            );
        }
        _ => {}
    }
    let now = now_ms();
    // Not delivered: nothing runs it, so it ends here.
    let queued = crate::db::atomic(conn, |conn| {
        let queued = not_sent(conn, reply_id)?;
        if queued {
            hold_waiting(conn, &current, true, now)?;
        }
        Ok(queued)
    })?;
    if queued {
        return Ok((
            get(conn, owner, thread_id, reply_id)?,
            StopResult::Stopped,
            false,
        ));
    }
    // `queued` here: it joined the round in flight.
    let marked = crate::db::atomic(conn, |conn| {
        let in_flight: bool = conn.query_row(
            "SELECT state IN ('delivering','delivered') FROM pot_wakes WHERE id=?1",
            [reply_id],
            |r| r.get(0),
        )?;
        let marked = conn.execute(
            "UPDATE pot_wakes SET stop_state='stopping',stop_requested_at=?2
             WHERE id=?1 AND state IN ('queued','delivering','delivered') AND stop_state IS NULL",
            params![reply_id, now],
        )? == 1;
        if marked {
            hold_waiting(conn, &current, !in_flight, now)?;
        }
        Ok(marked)
    })?;
    let after = get(conn, owner, thread_id, reply_id)?;
    let result = match after.phase.as_str() {
        "stopping" => StopResult::Stopping,
        "stopped" => StopResult::Stopped,
        _ if marked => StopResult::Stopping,
        _ => StopResult::TooLate,
    };
    Ok((after, result, result == StopResult::Stopping))
}
