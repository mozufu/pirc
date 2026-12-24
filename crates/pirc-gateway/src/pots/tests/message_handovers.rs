//! The handovers a thread page carries on its messages (P76, UI stage 7): a
//! confirmed handover shows on the message it was proposed from, found by the
//! recorded `message_id` and nothing else.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use rusqlite::{Connection, params};
use serde_json::json;

use super::super::handover::{self, ItemKind, ItemRef, NewHandover, Origin, ProposedBy, To};
use super::super::threads::{self, Message};
use super::super::view;
use super::*;
use crate::test_support::{app_with_models, call};

struct World {
    db: Db,
    a: String,
    b: String,
    thread: String,
    /// The user's messages in `thread`, oldest first.
    messages: Vec<Message>,
}

fn world(messages: usize) -> World {
    let db = db();
    let (a, b, thread, messages) = {
        let mut conn = db.lock();
        let a = create(&mut conn, "alice", input("Tester")).unwrap().id;
        let b = create(&mut conn, "alice", input("Helper")).unwrap().id;
        let thread = threads::direct(&conn, "alice", &a).unwrap().id;
        let messages = (1..=messages)
            .map(|n| {
                threads::post_user(
                    &conn,
                    "alice",
                    &thread,
                    &format!("Message {n}"),
                    vec![],
                    false,
                    "UTC",
                )
                .unwrap()
                .message
            })
            .collect();
        (a, b, thread, messages)
    };
    World {
        db,
        a,
        b,
        thread,
        messages,
    }
}

fn remind(conn: &Connection, pot: &str, id: &str) {
    conn.execute(
        "INSERT INTO pot_reminders(id,pot_id,owner_user,note,due_at,created_at)
         VALUES(?1,?2,'alice',?3,?4,0)",
        params![
            id,
            pot,
            format!("Note {id}"),
            crate::util::now_ms() + 3_600_000
        ],
    )
    .unwrap();
}

/// A handover of one reminder from `from` to `to`, proposed from `message`.
fn propose(
    conn: &Connection,
    from: &str,
    to: To,
    reminder: &str,
    source: Option<(&str, &str)>,
) -> handover::Handover {
    handover::propose_from(
        conn,
        "alice",
        NewHandover {
            from_pot_id: from.into(),
            to,
            items: Some(vec![ItemRef {
                kind: ItemKind::Reminder,
                r#ref: reminder.into(),
            }]),
            reason: String::new(),
        },
        ProposedBy::User,
        Origin {
            thread_id: source.map(|(thread, _)| thread.to_owned()),
            message_id: source.map(|(_, message)| message.to_owned()),
        },
    )
    .unwrap()
}

fn to_user() -> To {
    To::User
}

fn to_pot(id: &str) -> To {
    To::Pot { pot_id: id.into() }
}

fn confirm(conn: &mut Connection, handover: &handover::Handover) {
    handover::confirm(conn, "alice", &handover.id, handover.revision).unwrap();
}

fn handover_ids(
    conn: &Connection,
    thread: &str,
    before: Option<i64>,
    message: &str,
) -> Vec<String> {
    threads::messages(conn, "alice", thread, before)
        .unwrap()
        .into_iter()
        .find(|m| m.id == message)
        .map(|m| m.handovers.into_iter().map(|h| h.id).collect())
        .unwrap_or_default()
}

#[test]
fn a_confirmed_handover_shows_on_the_message_it_was_proposed_from() {
    let w = world(2);
    let mut conn = w.db.lock();
    remind(&conn, &w.a, "r1");
    let (first, second) = (&w.messages[0], &w.messages[1]);
    let h = propose(
        &conn,
        &w.a,
        to_pot(&w.b),
        "r1",
        Some((&w.thread, &first.id)),
    );
    // Proposed only: nothing on the page yet.
    assert!(handover_ids(&conn, &w.thread, None, &first.id).is_empty());
    confirm(&mut conn, &h);
    let page = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    assert!(
        page.iter()
            .find(|m| m.id == second.id)
            .unwrap()
            .handovers
            .is_empty()
    );
    let shown = &page.iter().find(|m| m.id == first.id).unwrap().handovers;
    assert_eq!(shown.len(), 1);
    let summary = &shown[0];
    assert_eq!(summary.id, h.id);
    assert_eq!(summary.from_pot_id.as_deref(), Some(w.a.as_str()));
    assert_eq!(summary.to_kind, "pot");
    assert_eq!(summary.to_pot_id.as_deref(), Some(w.b.as_str()));
    assert_eq!(summary.state, "applied");
    assert!(summary.applied_at > 0);
    assert_eq!(summary.items.len(), 1);
    assert_eq!(summary.items[0].kind, ItemKind::Reminder);
    assert_eq!(summary.items[0].r#ref, "r1");
    assert_eq!(summary.items[0].label, "Note r1");
}

#[test]
fn a_rejected_proposed_or_sourceless_handover_attaches_to_nothing() {
    let w = world(2);
    let mut conn = w.db.lock();
    for id in ["r1", "r2", "r3", "r4"] {
        remind(&conn, &w.a, id);
    }
    let message = &w.messages[1];
    let source = Some((w.thread.as_str(), message.id.as_str()));
    let rejected = propose(&conn, &w.a, to_pot(&w.b), "r1", source);
    handover::reject(&conn, "alice", &rejected.id).unwrap();
    let _proposed = propose(&conn, &w.a, to_pot(&w.b), "r2", source);
    // Confirmed, but with no recorded source: not even the latest message.
    let sourceless = propose(&conn, &w.a, to_pot(&w.b), "r3", None);
    confirm(&mut conn, &sourceless);
    let page = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    assert!(page.iter().all(|m| m.handovers.is_empty()));
    // The same message once one is confirmed.
    let applied = propose(&conn, &w.a, to_user(), "r4", source);
    confirm(&mut conn, &applied);
    assert_eq!(
        handover_ids(&conn, &w.thread, None, &message.id),
        [applied.id]
    );
}

#[test]
fn a_message_lists_every_confirmed_handover_made_from_it_in_the_order_applied() {
    let w = world(1);
    let mut conn = w.db.lock();
    for id in ["r1", "r2"] {
        remind(&conn, &w.a, id);
    }
    let message = &w.messages[0];
    let source = Some((w.thread.as_str(), message.id.as_str()));
    let first = propose(&conn, &w.a, to_pot(&w.b), "r1", source);
    let second = propose(&conn, &w.a, to_user(), "r2", source);
    // Confirmed in the opposite order to the proposals.
    confirm(&mut conn, &second);
    std::thread::sleep(std::time::Duration::from_millis(2));
    confirm(&mut conn, &first);
    let page = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    let shown = &page[0].handovers;
    assert_eq!(
        shown.iter().map(|h| h.id.as_str()).collect::<Vec<_>>(),
        [second.id.as_str(), first.id.as_str()]
    );
    assert_eq!(shown[0].to_kind, "user");
    assert_eq!(shown[0].to_pot_id, None);
}

#[test]
fn another_owners_handover_never_shows() {
    let w = world(1);
    let conn = w.db.lock();
    let message = &w.messages[0];
    // Bob's applied handover names Alice's message (it cannot be made through
    // the API; the page still reads only its owner's).
    conn.execute(
        "INSERT INTO pot_handovers(id,owner_user,from_pot_id,to_kind,proposed_by,state,created_at,applied_at,thread_id,message_id)
         VALUES('h-bob','bob',NULL,'user','user','applied',1,2,?1,?2)",
        params![w.thread, message.id],
    )
    .unwrap();
    assert!(handover_ids(&conn, &w.thread, None, &message.id).is_empty());
    // And Bob cannot read Alice's thread to look.
    assert_eq!(
        threads::messages(&conn, "bob", &w.thread, None)
            .unwrap_err()
            .status,
        404
    );
    // Alice's own, applied the same way, shows.
    conn.execute(
        "INSERT INTO pot_handovers(id,owner_user,from_pot_id,to_kind,proposed_by,state,created_at,applied_at,thread_id,message_id)
         VALUES('h-alice','alice',?3,'user','user','applied',1,2,?1,?2)",
        params![w.thread, message.id, w.a],
    )
    .unwrap();
    assert_eq!(
        handover_ids(&conn, &w.thread, None, &message.id),
        ["h-alice"]
    );
}

#[test]
fn a_page_far_older_than_the_latest_two_hundred_handovers_still_has_its_labels() {
    let w = world(3);
    let mut conn = w.db.lock();
    remind(&conn, &w.a, "r1");
    let oldest = &w.messages[0];
    let h = propose(
        &conn,
        &w.a,
        to_pot(&w.b),
        "r1",
        Some((&w.thread, &oldest.id)),
    );
    confirm(&mut conn, &h);
    // More than the list endpoint's 200 applied handovers come after it, all
    // from the newest message.
    let newest = &w.messages[2];
    for n in 0..230 {
        conn.execute(
            "INSERT INTO pot_handovers(id,owner_user,from_pot_id,to_kind,proposed_by,state,created_at,applied_at,thread_id,message_id)
             VALUES(?1,'alice',?2,'user','user','applied',?3,?3,?4,?5)",
            params![format!("bulk-{n}"), w.a, crate::util::now_ms() + 1000 + n, w.thread, newest.id],
        )
        .unwrap();
    }
    let listed = handover::list(&conn, "alice", Some("applied")).unwrap();
    assert_eq!(listed.len(), 200);
    assert!(listed.iter().all(|listed| listed.id != h.id));
    assert_eq!(handover_ids(&conn, &w.thread, None, &oldest.id), [h.id]);
    let page = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    assert_eq!(
        page.iter()
            .find(|m| m.id == newest.id)
            .unwrap()
            .handovers
            .len(),
        230
    );
}

#[test]
fn paging_to_older_messages_returns_their_labels() {
    let w = world(60);
    let mut conn = w.db.lock();
    remind(&conn, &w.a, "r1");
    let old = &w.messages[4];
    let h = propose(&conn, &w.a, to_pot(&w.b), "r1", Some((&w.thread, &old.id)));
    confirm(&mut conn, &h);
    // The newest page (50 messages) does not reach it and carries none.
    let newest = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    assert_eq!(newest.len(), 50);
    assert!(newest.iter().all(|m| m.handovers.is_empty()));
    let before = newest[0].seq;
    assert_eq!(
        handover_ids(&conn, &w.thread, Some(before), &old.id),
        [h.id]
    );
}

#[test]
fn a_deleted_message_or_pot_leaves_no_label_and_no_error() {
    let w = world(2);
    let mut conn = w.db.lock();
    remind(&conn, &w.a, "r1");
    let message = &w.messages[0];
    let h = propose(
        &conn,
        &w.a,
        to_pot(&w.b),
        "r1",
        Some((&w.thread, &message.id)),
    );
    confirm(&mut conn, &h);
    // A deleted pot leaves the label without a taker, not a wrong one.
    conn.execute("DELETE FROM pots WHERE id=?1", [&w.b])
        .unwrap();
    let shown = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    let summary = &shown[0].handovers[0];
    assert_eq!(summary.to_kind, "pot");
    assert_eq!(summary.to_pot_id, None);
    conn.execute("DELETE FROM messages WHERE id=?1", [&message.id])
        .unwrap();
    let shown = threads::messages(&conn, "alice", &w.thread, None).unwrap();
    assert_eq!(shown.len(), 1);
    assert!(shown[0].handovers.is_empty());
}

#[test]
fn a_pots_sent_messages_carry_their_handovers_too() {
    let w = world(1);
    let mut conn = w.db.lock();
    remind(&conn, &w.a, "r1");
    let said = threads::post_system(&conn, "alice", &w.a, "System note").unwrap();
    conn.execute(
        "UPDATE messages SET author_kind='pot',author_id=?2 WHERE id=?1",
        params![said.id, w.a],
    )
    .unwrap();
    let h = propose(&conn, &w.a, to_user(), "r1", Some((&w.thread, &said.id)));
    confirm(&mut conn, &h);
    let seen = view::view(&conn, "alice", &w.a, None).unwrap();
    let sent = seen.sent.iter().find(|m| m.id == said.id).unwrap();
    assert_eq!(sent.handovers.len(), 1);
    assert_eq!(sent.handovers[0].id, h.id);
}

/// Counts the `threads_changed` hints a hint listener receives for [owner].
fn watch_threads(
    app: &crate::app::AppState,
    owner: &str,
) -> (Arc<AtomicUsize>, crate::hints::HintGuard) {
    let hits = Arc::new(AtomicUsize::new(0));
    let count = hits.clone();
    let guard = app.hints.threads.add(
        owner.to_owned(),
        Arc::new(move || {
            count.fetch_add(1, Ordering::Relaxed);
        }),
    );
    (hits, guard)
}

#[tokio::test]
async fn confirming_or_rejecting_a_sourced_handover_hints_the_source_thread() {
    let (app, _dir) = app_with_models(json!({}));
    db_setup(&app.db.lock());
    let (pot, helper, thread, message) = {
        let mut conn = app.db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap().id;
        let helper = create(&mut conn, "alice", input("Helper")).unwrap().id;
        let thread = threads::direct(&conn, "alice", &pot).unwrap().id;
        let message = threads::post_user(
            &conn,
            "alice",
            &thread,
            "Late handover",
            vec![],
            false,
            "UTC",
        )
        .unwrap()
        .message
        .id;
        for id in ["r1", "r2", "r3"] {
            remind(&conn, &pot, id);
        }
        (pot, helper, thread, message)
    };
    let (alice_threads, _alice_guard) = watch_threads(&app, "alice");
    let (bob_threads, _bob_guard) = watch_threads(&app, "bob");
    let hits = |count: &AtomicUsize| count.load(Ordering::Relaxed);

    // Confirm a sourced proposal: the page shows its label and the owner's
    // open thread is told to read it again.
    let applied = propose(
        &app.db.lock(),
        &pot,
        to_pot(&helper),
        "r1",
        Some((&thread, &message)),
    );
    let (status, reply) = call(
        &app,
        "POST",
        &format!("/api/handovers/{}/confirm", applied.id),
        Some("alice"),
        None,
        Some(json!({"revision": applied.revision})),
    )
    .await;
    assert_eq!(status, 200, "{reply}");
    assert_eq!(hits(&alice_threads), 1);
    assert_eq!(hits(&bob_threads), 0);
    let (_, page) = call(
        &app,
        "GET",
        &format!("/api/threads/{thread}/messages"),
        Some("alice"),
        None,
        None,
    )
    .await;
    let shown = page["messages"][0]["handovers"].as_array().unwrap();
    assert_eq!(shown.len(), 1);
    assert_eq!(shown[0]["id"], applied.id);

    // Rejecting a sourced proposal tells the owner's thread again; the page
    // keeps only the applied handover.
    let rejected = propose(
        &app.db.lock(),
        &pot,
        to_user(),
        "r2",
        Some((&thread, &message)),
    );
    let (status, reply) = call(
        &app,
        "POST",
        &format!("/api/handovers/{}/reject", rejected.id),
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200, "{reply}");
    assert_eq!(hits(&alice_threads), 2);
    assert_eq!(hits(&bob_threads), 0);
    let page = threads::messages(&app.db.lock(), "alice", &thread, None).unwrap();
    assert_eq!(
        page[0]
            .handovers
            .iter()
            .map(|h| h.id.as_str())
            .collect::<Vec<_>>(),
        [applied.id.as_str()]
    );

    // A handover without a recorded source thread has no message to refresh.
    let sourceless = propose(&app.db.lock(), &pot, to_user(), "r3", None);
    let (status, reply) = call(
        &app,
        "POST",
        &format!("/api/handovers/{}/confirm", sourceless.id),
        Some("alice"),
        None,
        Some(json!({"revision": sourceless.revision})),
    )
    .await;
    assert_eq!(status, 200, "{reply}");
    assert_eq!(hits(&alice_threads), 2);
    assert_eq!(hits(&bob_threads), 0);
}

#[tokio::test]
async fn the_messages_route_carries_a_handovers_list_only_where_there_is_one() {
    let (app, _dir) = app_with_models(json!({
        "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
            "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
        "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
            "apiKey": "k", "models": [{ "id": "gpt-5" }] }
    }));
    db_setup(&app.db.lock());
    let (a, b, thread, first, second) = {
        let mut conn = app.db.lock();
        let a = create(&mut conn, "alice", input("Tester")).unwrap().id;
        let b = create(&mut conn, "alice", input("Helper")).unwrap().id;
        let thread = threads::direct(&conn, "alice", &a).unwrap().id;
        let post = |body: &str| {
            threads::post_user(&conn, "alice", &thread, body, vec![], false, "UTC")
                .unwrap()
                .message
        };
        let (first, second) = (post("One"), post("Two"));
        remind(&conn, &a, "r1");
        let h = propose(&conn, &a, to_pot(&b), "r1", Some((&thread, &first.id)));
        confirm(&mut conn, &h);
        (a, b, thread.clone(), first.id, second.id)
    };
    let (status, page) = call(
        &app,
        "GET",
        &format!("/api/threads/{thread}/messages"),
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200, "{page}");
    let messages = page["messages"].as_array().unwrap();
    let by = |id: &str| messages.iter().find(|m| m["id"] == id).unwrap();
    assert!(by(&second).get("handovers").is_none(), "{page}");
    let shown = by(&first)["handovers"].as_array().unwrap();
    assert_eq!(shown.len(), 1);
    let summary = &shown[0];
    assert!(
        summary["id"].as_str().unwrap().starts_with("handover"),
        "{summary}"
    );
    assert_eq!(summary["fromPotId"], a);
    assert_eq!(summary["toKind"], "pot");
    assert_eq!(summary["toPotId"], b);
    assert_eq!(summary["state"], "applied");
    assert!(summary["appliedAt"].is_i64());
    assert_eq!(
        summary["items"],
        json!([{ "kind": "reminder", "ref": "r1", "label": "Note r1", "fit": "ok" }])
    );
    let (_, capabilities) = call(&app, "GET", "/api/capabilities", Some("alice"), None, None).await;
    assert_eq!(
        capabilities["features"]["messageHandovers"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
    assert_eq!(capabilities["apiVersion"], 2);
}
