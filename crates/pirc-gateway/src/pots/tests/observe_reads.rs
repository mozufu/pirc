//! What a pot reads of an observed event and the notes it writes on one
//! (`pot.observe.read`, `pot.observe.note`): decided on the pot's state,
//! reach and observe scopes at the moment of the call, through the
//! operations a pot's own session runs.

use super::super::observe::{self, SessionCondition};
use super::super::trust::{self, Trust, TrustPreset};
use super::super::{ops, store};
use super::gate::{Pots, pots};
use crate::db::Store;
use crate::error::ApiResult;
use rusqlite::params;
use serde_json::{Value, json};

/// A pot that observes the workspace its watched session lives in, and an
/// event that session's finished run sent it.
struct World {
    w: Pots,
    event: String,
    watched: String,
}

fn world() -> World {
    let w = pots(TrustPreset::Strict);
    let (event, watched) = {
        let conn = w.app.db.lock();
        let watched = conn
            .create_session(
                "node:repo",
                "node://node/watched",
                "node",
                "watched",
                "alice",
            )
            .unwrap()
            .id;
        observe::emit_session(&conn, &watched, SessionCondition::RunFinished, "1", "UTC").unwrap();
        let event = conn
            .query_row(
                "SELECT event_id FROM obs_targets WHERE pot_id=?1",
                [&w.pot],
                |r| r.get::<_, String>(0),
            )
            .unwrap();
        (event, watched)
    };
    World { w, event, watched }
}

/// The pot's session runs a `pot.*` operation; its error is the answer.
async fn try_op(w: &Pots, name: &str, args: Value) -> ApiResult<Value> {
    let parsed = ops::parse_op(name, &args).unwrap().unwrap();
    ops::run_op(&w.app, &w.context, parsed).await
}

/// What the user changes between the two calls.
#[derive(Clone, Copy, Debug)]
enum Revoke {
    /// The observe scopes are removed; the pot keeps its reach.
    Scopes,
    /// Reach lowered to answering: nothing is observed.
    Reach,
    Paused,
    Archived,
}

const REVOCATIONS: [Revoke; 4] = [
    Revoke::Scopes,
    Revoke::Reach,
    Revoke::Paused,
    Revoke::Archived,
];

fn revoke(w: &Pots, revoke: Revoke) {
    let mut conn = w.app.db.lock();
    let pot = store::read(&conn, "alice", &w.pot).unwrap();
    let state = match revoke {
        Revoke::Paused => Some(store::PotState::Paused),
        Revoke::Archived => Some(store::PotState::Archived),
        Revoke::Scopes | Revoke::Reach => None,
    };
    if let Some(state) = state {
        store::set_state(&mut conn, "alice", &w.pot, pot.revision, state).unwrap();
        return;
    }
    let mut permissions = pot.input.permissions;
    let mut models = None;
    match revoke {
        Revoke::Scopes => permissions.observe.clear(),
        Revoke::Reach => {
            // Answering has no scopes or work locations, as the user's edit leaves it.
            permissions.reach = store::Reach::Answer;
            permissions.observe.clear();
            permissions.work_locations.clear();
            let mut narrowed = pot.input.models;
            narrowed.work_models.clear();
            models = Some(narrowed);
        }
        Revoke::Paused | Revoke::Archived => unreachable!(),
    }
    store::update(
        &mut conn,
        "alice",
        &w.pot,
        store::PotPatch {
            revision: pot.revision,
            permissions: Some(permissions),
            models,
            ..Default::default()
        },
    )
    .unwrap();
}

fn count(w: &Pots, sql: &str) -> i64 {
    w.app
        .db
        .lock()
        .query_row(sql, params![w.pot], |r| r.get(0))
        .unwrap()
}

fn refusals(w: &Pots) -> i64 {
    count(
        w,
        "SELECT count(*) FROM pot_activity WHERE pot_id=?1 AND kind='refused'",
    )
}

fn notes(w: &Pots) -> i64 {
    count(w, "SELECT count(*) FROM obs_observations WHERE pot_id=?1")
}

fn notifications(w: &Pots) -> i64 {
    count(
        w,
        "SELECT count(*) FROM obs_notifications WHERE owner_user='alice' AND ?1 IS NOT NULL",
    )
}

fn context_trust(w: &Pots) -> Trust {
    trust::context(&w.app.db.lock(), &w.pot).unwrap().trust
}

fn note_args(event: &str) -> Value {
    json!({ "eventId": event, "note": "The deploy log shows a failed migration.", "notify": true })
}

#[tokio::test]
async fn a_covered_event_is_read_and_lowers_the_context_to_its_trust() {
    let World { w, event, watched } = world();
    assert_eq!(context_trust(&w), Trust::Clean);
    let read = try_op(&w, "pot.observe.read", json!({ "eventId": event }))
        .await
        .unwrap();
    assert_eq!(read["eventId"], event.as_str(), "{read}");
    assert_eq!(read["session"]["id"], watched.as_str(), "{read}");
    assert_eq!(context_trust(&w), Trust::External);
    assert_eq!(refusals(&w), 0);
}

#[tokio::test]
async fn a_covered_event_is_noted_and_tells_the_user() {
    let World { w, event, .. } = world();
    let noted = try_op(&w, "pot.observe.note", note_args(&event))
        .await
        .unwrap();
    assert_eq!(noted["notified"], true, "{noted}");
    assert_eq!(notes(&w), 1);
    assert_eq!(notifications(&w), 1);
    assert_eq!(refusals(&w), 0);
}

#[tokio::test]
async fn an_event_no_longer_covered_is_not_read() {
    for revocation in REVOCATIONS {
        let World { w, event, .. } = world();
        let cell = format!("read after {revocation:?}");
        // The call succeeds before the change.
        try_op(&w, "pot.observe.read", json!({ "eventId": event }))
            .await
            .unwrap_or_else(|e| panic!("{cell}: before: {}", e.message));
        let before = refusals(&w);
        // A fresh context, so the refused call is the only thing that could
        // lower it.
        w.app
            .db
            .lock()
            .execute(
                "UPDATE pot_runtime SET context_trust='clean', context_external_since=NULL WHERE pot_id=?1",
                [&w.pot],
            )
            .unwrap();
        revoke(&w, revocation);
        let error = try_op(&w, "pot.observe.read", json!({ "eventId": event }))
            .await
            .unwrap_err();
        let want = match revocation {
            Revoke::Paused | Revoke::Archived => "pot_inactive",
            Revoke::Scopes | Revoke::Reach => "forbidden",
        };
        assert_eq!(error.code, want, "{cell}: {}", error.message);
        assert_eq!(refusals(&w) - before, 1, "{cell}: refusal recorded");
        assert_eq!(context_trust(&w), Trust::Clean, "{cell}: nothing read");
    }
}

#[tokio::test]
async fn an_event_no_longer_covered_is_not_noted_and_tells_no_one() {
    for revocation in REVOCATIONS {
        let World { w, event, .. } = world();
        let cell = format!("note after {revocation:?}");
        revoke(&w, revocation);
        let before = refusals(&w);
        let error = try_op(&w, "pot.observe.note", note_args(&event))
            .await
            .unwrap_err();
        let want = match revocation {
            Revoke::Paused | Revoke::Archived => "pot_inactive",
            Revoke::Scopes | Revoke::Reach => "forbidden",
        };
        assert_eq!(error.code, want, "{cell}: {}", error.message);
        assert_eq!(notes(&w), 0, "{cell}: no note");
        assert_eq!(notifications(&w), 0, "{cell}: no notification");
        assert_eq!(refusals(&w) - before, 1, "{cell}: refusal recorded");
    }
}

#[tokio::test]
async fn an_event_that_never_reached_the_pot_is_neither_read_nor_noted() {
    let World { w, .. } = world();
    let read = try_op(&w, "pot.observe.read", json!({ "eventId": "obse-none" }))
        .await
        .unwrap_err();
    assert_eq!(read.status, 404);
    let note = try_op(&w, "pot.observe.note", note_args("obse-none"))
        .await
        .unwrap_err();
    assert_eq!(note.status, 404);
    assert_eq!((notes(&w), notifications(&w)), (0, 0));
}

#[tokio::test]
async fn the_push_for_a_note_names_the_pot_and_carries_none_of_the_note() {
    let World { w, event, .. } = world();
    let noted = try_op(&w, "pot.observe.note", note_args(&event))
        .await
        .unwrap();
    let id = noted["notificationId"].as_str().unwrap();
    let push = observe::push_message(&w.app.db.lock(), id).unwrap();
    assert_eq!(push.title, "Tester noticed something");
    assert_eq!(push.body, crate::push::text::NOTICED_BODY);
    assert!(!push.body.contains("migration"), "{}", push.body);
    assert_eq!(push.target, json!({ "activityNotificationId": id }));
}
