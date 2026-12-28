//! What a thread stores of an answer, and who hears that a message was written.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use serde_json::{Value, json};

use super::*;
use crate::app::AppState;
use crate::pots::threads::{self, Card};
use crate::test_support::{app_with_models, call};

struct World {
    app: AppState,
    _dir: tempfile::TempDir,
    pot: String,
    thread: String,
}

fn world() -> World {
    let (app, dir) = app_with_models(json!({}));
    let (pot, thread) = {
        let mut conn = app.db.lock();
        db_setup(&conn);
        let pot = create(&mut conn, "alice", input("Tester")).unwrap().id;
        let thread = threads::direct(&conn, "alice", &pot).unwrap().id;
        (pot, thread)
    };
    World {
        app,
        _dir: dir,
        pot,
        thread,
    }
}

/// The user writes, the pot's run ends with `answer`, and the answer is posted.
fn answered(w: &World, answer: &str) -> threads::Message {
    let conn = w.app.db.lock();
    threads::post_user(&conn, "alice", &w.thread, "Go on", vec![], false, "UTC").unwrap();
    let wake: String = conn
        .query_row(
            "SELECT id FROM pot_wakes WHERE pot_id=?1 AND state='queued'",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    conn.execute(
        "UPDATE pot_wakes SET state='settled', reply=?2 WHERE id=?1",
        rusqlite::params![wake, answer],
    )
    .unwrap();
    threads::post_reply(&conn, &wake).unwrap().unwrap()
}

async fn full(w: &World, user: &str, message: &str) -> (u16, Value) {
    let path = format!("/api/threads/{}/messages/{message}/full", w.thread);
    call(&w.app, "GET", &path, Some(user), None, None).await
}

#[tokio::test]
async fn an_answer_up_to_32_kib_is_posted_whole() {
    let w = world();
    for answer in [
        "a".repeat(8_193),
        "\u{9322}".repeat(8_193),
        "a".repeat(32 * 1024),
    ] {
        let message = answered(&w, &answer);
        assert_eq!(message.body, answer);
        assert!(!message.cut);
        assert_eq!(full(&w, "alice", &message.id).await.0, 404);
    }
}

#[tokio::test]
async fn a_longer_answer_is_marked_as_cut_and_its_full_text_can_be_read() {
    let w = world();
    // ASCII, and Chinese whose characters do not end at the limit.
    for (answer, kept) in [
        ("a".repeat(40_000), 32 * 1024),
        ("\u{9322}".repeat(40_000), 32 * 1024 / 3 * 3),
    ] {
        let message = answered(&w, &answer);
        assert!(message.cut);
        assert_eq!(message.body.len(), kept);
        assert!(answer.starts_with(&message.body));
        let listed = threads::messages(&w.app.db.lock(), "alice", &w.thread, None).unwrap();
        assert!(listed.last().unwrap().cut);
        let (status, body) = full(&w, "alice", &message.id).await;
        assert_eq!((status, body["body"].as_str()), (200, Some(&*answer)));
        assert_eq!(full(&w, "bob", &message.id).await.0, 404);
    }
}

/// An older version kept the first 8,192 characters of an answer. Its
/// messages open in full too.
#[tokio::test]
async fn an_answer_an_older_version_cut_opens_in_full() {
    let w = world();
    for answer in ["a".repeat(10_000), "\u{9322}".repeat(8_193)] {
        let message = answered(&w, &answer);
        let kept: String = answer.chars().take(8_192).collect();
        {
            let conn = w.app.db.lock();
            conn.execute(
                "UPDATE messages SET body=?2 WHERE id=?1",
                [&message.id, &kept],
            )
            .unwrap();
            let listed = threads::messages(&conn, "alice", &w.thread, None).unwrap();
            assert!(listed.last().unwrap().cut);
        }
        let (status, body) = full(&w, "alice", &message.id).await;
        assert_eq!((status, body["body"].as_str()), (200, Some(&*answer)));
    }
}

#[tokio::test]
async fn other_messages_and_cards_of_the_same_wake_are_not_cut() {
    let w = world();
    let answer = answered(&w, &"a".repeat(40_000));
    let conn = w.app.db.lock();
    let others = [
        // What the pot wrote during the run, and a card of it.
        threads::post_system(&conn, "alice", &w.pot, "aaaa").unwrap(),
        threads::post_card(
            &conn,
            "alice",
            &w.pot,
            &"a".repeat(8_192),
            Card::Work {
                work_id: "w".into(),
                session_id: "s".into(),
            },
        )
        .unwrap(),
    ];
    for other in &others {
        conn.execute(
            "UPDATE messages SET wake_id=?2 WHERE id=?1",
            rusqlite::params![other.id, answer.wake_id],
        )
        .unwrap();
    }
    let listed = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    let cut: Vec<&str> = listed
        .iter()
        .filter(|message| message.cut)
        .map(|message| message.id.as_str())
        .collect();
    assert_eq!(cut, [answer.id.as_str()]);
}

/// The full text is the wake's reply, and a pot's wakes go with it.
#[tokio::test]
async fn a_deleted_pots_cut_answer_no_longer_says_cut() {
    let w = world();
    let message = answered(&w, &"a".repeat(40_000));
    w.app
        .db
        .lock()
        .execute("DELETE FROM pots WHERE id=?1", [&w.pot])
        .unwrap();
    let listed = threads::messages(&w.app.db.lock(), "alice", &w.thread, None).unwrap();
    assert!(!listed.iter().any(|m| m.id == message.id && m.cut));
    assert_eq!(full(&w, "alice", &message.id).await.0, 404);
}

/// A counter of the `threads_changed` hints of `alice`.
fn hints(w: &World) -> (Arc<AtomicUsize>, crate::hints::HintGuard) {
    let count = Arc::new(AtomicUsize::new(0));
    let seen = count.clone();
    let guard = w.app.hints.threads.add(
        "alice".to_owned(),
        Arc::new(move || {
            seen.fetch_add(1, Ordering::SeqCst);
        }),
    );
    (count, guard)
}

#[test]
fn every_card_and_notice_written_into_a_thread_sends_its_hint() {
    let w = world();
    let (count, _guard) = hints(&w);
    let conn = w.app.db.lock();
    let card = |card: Card| {
        threads::post_card(&conn, "alice", &w.pot, "Asks", card).unwrap();
    };
    card(Card::ModelApproval {
        approval_id: "a".into(),
    });
    card(Card::Work {
        work_id: "w".into(),
        session_id: "s".into(),
    });
    card(Card::EffectApproval {
        approval_id: "e".into(),
    });
    threads::post_card_in(
        &conn,
        "alice",
        &w.pot,
        Some(&w.thread),
        "Stopped",
        Card::LoopGuard {
            root_id: "r".into(),
        },
    )
    .unwrap();
    // A refusal, such as a denied approval.
    threads::post_system(&conn, "alice", &w.pot, "Denied").unwrap();
    assert_eq!(count.load(Ordering::SeqCst), 5);
}

#[tokio::test]
async fn reading_on_one_device_sends_the_hint_to_the_others() {
    let w = world();
    let message = answered(&w, "All green.");
    let (count, _guard) = hints(&w);
    let path = format!("/api/threads/{}/read", w.thread);
    let read = || {
        call(
            &w.app,
            "POST",
            &path,
            Some("alice"),
            None,
            Some(json!({ "seq": message.seq })),
        )
    };
    assert_eq!(read().await.0, 200);
    assert_eq!(count.load(Ordering::SeqCst), 1);
    // Nothing changed: no further hint, so clients do not read in a circle.
    assert_eq!(read().await.0, 200);
    assert_eq!(count.load(Ordering::SeqCst), 1);
}
