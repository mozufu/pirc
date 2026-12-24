//! `GET /api/pending-proposals`: the confirmations the Gateway itself asks for
//! (a schedule, a calendar change, a memory) that wait in any of the user's
//! chats. They put no session into `waiting_input`, so a client that notifies
//! reads them here and reads again on `proposals_changed`
//! (`/api/hints?proposals=1`).
//!
//! An entry names the question and carries its title, the line a push shows;
//! the card itself stays in the chat's snapshot.

use axum::extract::{Extension, State};
use axum::routing::get;
use axum::{Json, Router};
use serde_json::{Value, json};

use crate::app::AppState;
use crate::auth::Identity;
use crate::db::Store as _;
use crate::error::ApiResult;
use crate::util::now_ms;

/// The newest entries listed; more than the three kinds let one user have
/// waiting at once.
const LISTED_MAX: usize = 50;
/// A title or session name longer than this (UTF-16 units) is cut.
const TEXT_MAX: usize = 200;

pub fn routes() -> Router<AppState> {
    Router::new().route("/api/pending-proposals", get(list))
}

async fn list(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<Json<Value>> {
    let user = identity.user.as_str();
    let mut cards: Vec<(&str, Value)> = crate::schedules::pending_interactions_of(&app, user)?
        .into_iter()
        .map(|card| ("schedule", card))
        .collect();
    let conn = app.db.lock();
    cards.extend(
        crate::calendar::agent::pending_interactions_of(&conn, user, now_ms())?
            .into_iter()
            .map(|card| ("calendar", card)),
    );
    cards.extend(
        crate::memory::pending_interactions_of(&app, &conn, user)?
            .into_iter()
            .map(|card| ("memory", card)),
    );
    cards.sort_by_key(|(_, card)| std::cmp::Reverse(card["createdAt"].as_i64()));
    let proposals: Vec<Value> = cards
        .iter()
        .filter_map(|(kind, card)| {
            // The rules of answering it: the user's own chat, on a node, in a
            // project that is not removed, and not being deleted.
            let session = conn
                .claim_session(card["sessionId"].as_str()?, user, false)
                .ok()?;
            session.node_id.as_ref()?;
            session.pi_session_id.as_ref()?;
            let text = |text: &str| crate::dispatch::clip(text, TEXT_MAX);
            Some(json!({
                "sessionId": session.id,
                "sessionName": text(&session.name),
                "interactionId": card["id"],
                "epoch": card["runnerEpoch"].to_string(),
                "kind": kind,
                "title": text(card["request"]["title"].as_str()?),
                "createdAt": card["createdAt"],
                "expiresAt": card["expiresAt"],
            }))
        })
        .take(LISTED_MAX)
        .collect();
    Ok(Json(json!({ "proposals": proposals })))
}

#[cfg(test)]
mod tests;
