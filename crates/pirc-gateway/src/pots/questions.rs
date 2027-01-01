//! A pot's questions in the chat (P85). Whatever a pot's own session asks the
//! user (a question, a confirmation, a schedule or calendar change) becomes a
//! `question` card in the thread of the wake it is handling, else in the pot's
//! direct thread. The card holds the question as the session's snapshot lists
//! it, so it is answered where it is shown and says afterwards how it ended.
//! It is answered with the session's own interaction route.
//!
//! The pending ones are also kept in memory, for the pot's `needsYou`.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use rusqlite::{Connection, OptionalExtension as _, params};
use serde_json::{Value, json};
use tokio::sync::mpsc;

use super::threads::{self, Card};
use crate::app::AppState;
use crate::events::GatewayEvent;
use crate::util::now_ms;

/// The most of a question's title kept as the card message's text.
const BODY_MAX_BYTES: usize = 4_000;
const BODY_FALLBACK: &str = "The pot has a question";

struct Open {
    expires_at: Option<i64>,
    /// Asked by the node's session, so the node's snapshot lists it.
    from_node: bool,
    seen_at: i64,
}

/// Pending questions by Gateway session, then interaction.
#[derive(Default)]
struct Registry {
    pending: Mutex<HashMap<String, HashMap<String, Open>>>,
}

impl Registry {
    fn pending(&self) -> std::sync::MutexGuard<'_, HashMap<String, HashMap<String, Open>>> {
        self.pending
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn add(&self, session_id: &str, interaction: &Value) {
        let Some(id) = interaction["id"].as_str() else {
            return;
        };
        self.pending()
            .entry(session_id.to_owned())
            .or_default()
            .entry(id.to_owned())
            .or_insert_with(|| Open {
                expires_at: interaction["expiresAt"].as_i64(),
                from_node: interaction["runnerEpoch"].as_i64() != Some(0),
                seen_at: now_ms(),
            });
    }

    fn remove(&self, session_id: &str, id: &str) {
        if let Some(open) = self.pending().get_mut(session_id) {
            open.remove(id);
        }
    }
}

fn registry(app: &AppState) -> Arc<Registry> {
    app.slots.get_or_init(Registry::default)
}

/// How many questions of the pot's session still wait for the user.
pub fn waiting(app: &AppState, session_id: &str) -> usize {
    let now = now_ms();
    registry(app).pending().get(session_id).map_or(0, |open| {
        open.values()
            .filter(|open| open.expires_at.is_none_or(|at| at > now))
            .count()
    })
}

/// The thread and pot that show the question `interaction_id`.
pub fn place(conn: &Connection, interaction_id: &str) -> Option<(String, String)> {
    conn.query_row(
        "SELECT m.thread_id, json_extract(m.card_json,'$.interaction.id') FROM messages m
         WHERE m.card_json IS NOT NULL AND json_extract(m.card_json,'$.kind')='question'
           AND json_extract(m.card_json,'$.interaction.id')=?1",
        [interaction_id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .optional()
    .ok()
    .flatten()
}

fn body(interaction: &Value) -> String {
    let title = interaction["request"]["title"]
        .as_str()
        .unwrap_or_default()
        .trim();
    if title.is_empty() {
        return BODY_FALLBACK.to_owned();
    }
    let mut end = title.len().min(BODY_MAX_BYTES);
    while !title.is_char_boundary(end) {
        end -= 1;
    }
    title[..end].trim().to_owned()
}

/// Show `interaction` of a pot's session in its chat, once.
fn opened(app: &AppState, session_id: &str, interaction: &Value) {
    let Some(id) = interaction["id"].as_str() else {
        return;
    };
    if interaction["status"]
        .as_str()
        .is_some_and(|status| status != "pending")
    {
        return;
    }
    let mut interaction = interaction.clone();
    crate::util::adopt_time_left(&mut interaction);
    let interaction = &interaction;
    let (owner, replies) = {
        let conn = app.db.lock();
        let Some((owner, pot_id)) = super::runtime::pot_of(&conn, session_id) else {
            return;
        };
        registry(app).add(session_id, interaction);
        if place(&conn, id).is_some() {
            return;
        }
        let card = Card::Question {
            session_id: session_id.to_owned(),
            interaction: interaction.clone(),
        };
        if let Err(error) = threads::post_card(&conn, &owner, &pot_id, &body(interaction), card) {
            crate::log::warn_event(
                "pot_question_failed",
                format!("pot {pot_id}: a question could not be shown"),
            )
            .id("pot", &pot_id)
            .code(error.code)
            .emit();
            return;
        }
        let replies = super::replies::open_threads(&conn, "pot_id", &pot_id);
        (owner, replies)
    };
    app.threads_changed(&owner);
    super::replies::changed_in(app, &owner, &replies);
    app.pots_changed(&owner);
}

/// Record on the card how the question ended. `end` is the data of an
/// `interaction_answered` event.
fn ended(app: &AppState, session_id: &str, id: &str, end: &Value) {
    registry(app).remove(session_id, id);
    let (owner, replies) = {
        let conn = app.db.lock();
        let Some((owner, pot_id)) = super::runtime::pot_of(&conn, session_id) else {
            return;
        };
        let found: Option<(String, String)> = conn
            .query_row(
                "SELECT id, card_json FROM messages
                 WHERE card_json IS NOT NULL AND json_extract(card_json,'$.kind')='question'
                   AND json_extract(card_json,'$.interaction.id')=?1",
                [id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()
            .ok()
            .flatten();
        let Some((message_id, card)) = found else {
            return;
        };
        let Ok(Card::Question {
            session_id,
            mut interaction,
        }) = serde_json::from_str(&card)
        else {
            return;
        };
        if interaction["status"] != "pending" {
            return;
        }
        let past = interaction["expiresAt"]
            .as_i64()
            .is_some_and(|at| at <= now_ms());
        let status = end["status"]
            .as_str()
            .unwrap_or(if past { "expired" } else { "ended" });
        interaction["status"] = json!(status);
        for key in ["answeredBy", "resolvedAt", "confirmed"] {
            if !end[key].is_null() {
                interaction[key] = end[key].clone();
            }
        }
        let card = Card::Question {
            session_id,
            interaction,
        };
        let card = serde_json::to_string(&card).expect("cards serialize");
        if conn
            .execute(
                "UPDATE messages SET card_json=?2 WHERE id=?1",
                params![message_id, card],
            )
            .is_err()
        {
            return;
        }
        let replies = super::replies::open_threads(&conn, "pot_id", &pot_id);
        (owner, replies)
    };
    app.threads_changed(&owner);
    super::replies::changed_in(app, &owner, &replies);
    app.pots_changed(&owner);
}

/// Bring the cards of a pot's session in line with what its node lists as
/// waiting, read at `read_at`: an event may have been missed while the link
/// or the Gateway was down.
pub fn reconcile(app: &AppState, session_id: &str, listed: &[Value], read_at: i64) {
    for interaction in listed {
        opened(app, session_id, interaction);
    }
    let gone: Vec<String> = registry(app)
        .pending()
        .get(session_id)
        .map(|open| {
            open.iter()
                .filter(|(id, open)| {
                    open.from_node
                        && open.seen_at < read_at
                        && !listed.iter().any(|item| item["id"] == id.as_str())
                })
                .map(|(id, _)| id.clone())
                .collect()
        })
        .unwrap_or_default();
    for id in gone {
        ended(app, session_id, &id, &Value::Null);
    }
}

fn note(app: &AppState, event: &GatewayEvent) {
    let Some(data) = event.data.as_ref() else {
        return;
    };
    if event.kind == "interaction_created" {
        opened(app, &event.session_id, data);
    } else if let Some(id) = data["interactionId"].as_str() {
        ended(app, &event.session_id, id, data);
    }
}

/// Keeps the event subscription alive for the Gateway's lifetime.
struct Subscribed {
    _events: crate::events::Subscription,
}

/// Follow pot sessions' questions.
pub fn start(app: &AppState) {
    // What still waited when the Gateway last ran.
    let waiting: Vec<(String, String)> = {
        let conn = app.db.lock();
        conn.prepare(
            "SELECT json_extract(card_json,'$.sessionId'), json_extract(card_json,'$.interaction')
             FROM messages WHERE card_json IS NOT NULL AND json_extract(card_json,'$.kind')='question'
               AND json_extract(card_json,'$.interaction.status')='pending'",
        )
        .and_then(|mut statement| {
            statement
                .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
                .and_then(|rows| rows.collect())
        })
        .unwrap_or_default()
    };
    for (session_id, interaction) in waiting {
        if let Ok(interaction) = serde_json::from_str(&interaction) {
            registry(app).add(&session_id, &interaction);
        }
    }
    // Listeners run under the hub's lock: only hand the event on.
    let (sender, mut events) = mpsc::unbounded_channel::<GatewayEvent>();
    let subscription = app
        .events
        .subscribe_all(Arc::new(move |event: &GatewayEvent| {
            if matches!(
                event.kind.as_str(),
                "interaction_created" | "interaction_answered"
            ) {
                let _ = sender.send(event.clone());
            }
        }));
    app.slots.set(Arc::new(Subscribed {
        _events: subscription,
    }));
    let app = app.clone();
    tokio::spawn(async move {
        while let Some(event) = events.recv().await {
            note(&app, &event);
        }
    });
}
