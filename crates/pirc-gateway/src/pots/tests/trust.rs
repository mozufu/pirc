//! Origin and trust (plans/security.md, Step 3): how input lowers a pot's
//! context, how the level travels with what the pot writes and sends, and
//! the user's reset.

use super::super::activity;
use super::super::trust::{self, InputOrigin, Observed, Trust, TrustPreset};
use super::super::{autonomy, memory, ops, runtime, threads};
use super::gate::{make_external, pots, settle, user_run};
use crate::util::now_ms;
use rusqlite::{Connection, params};
use serde_json::{Value, json};

fn context(conn: &Connection, pot: &str) -> Trust {
    trust::context(conn, pot).unwrap().trust
}

fn effective(conn: &Connection, pot: &str) -> Trust {
    trust::effective(conn, "alice", pot).unwrap().0
}

fn kinds(conn: &Connection, pot: &str, kind: &str) -> Vec<activity::Activity> {
    activity::list(
        conn,
        "alice",
        &activity::Query {
            pot_id: Some(pot.to_owned()),
            kind: Some(kind.to_owned()),
            ..Default::default()
        },
    )
    .unwrap()
    .activity
}

fn newest_wake(conn: &Connection, pot: &str) -> (String, String, String) {
    conn.query_row(
        "SELECT id,origin,input_trust FROM pot_wakes WHERE pot_id=?1 ORDER BY rowid DESC LIMIT 1",
        [pot],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    )
    .unwrap()
}

#[test]
fn unknown_provenance_is_not_clean() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    // A new pot's context is clean, but with no run in flight nothing says
    // where the input of an effect came from.
    assert_eq!(context(&conn, &w.pot), Trust::Clean);
    let (trust, run) = trust::effective(&conn, "alice", &w.pot).unwrap();
    assert_eq!(trust, Trust::External);
    assert_eq!(run.origin, InputOrigin::Unknown);
    // A stored level that is not one the Gateway writes is not clean either.
    assert_eq!(trust::stored(None), Trust::External);
    assert_eq!(trust::stored(Some("trusted".into())), Trust::External);
}

#[test]
fn external_input_lowers_the_context_until_the_user_resets_it() {
    let w = pots(TrustPreset::Standard);
    let mut conn = w.app.db.lock();
    let wake = user_run(&conn, &w.pot);
    assert_eq!(effective(&conn, &w.pot), Trust::Clean);
    let run_trust: String = conn
        .query_row(
            "SELECT run_trust FROM pot_wakes WHERE id=?1",
            [&wake],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(run_trust, "clean");

    assert!(
        trust::admit(
            &conn,
            "alice",
            &w.pot,
            Trust::External,
            &crate::pots::activity_text::Text::OutsideEvent {}
        )
        .unwrap()
    );
    assert!(
        !trust::admit(
            &conn,
            "alice",
            &w.pot,
            Trust::External,
            &crate::pots::activity_text::Text::OutsideEvent {}
        )
        .unwrap()
    );
    assert_eq!(effective(&conn, &w.pot), Trust::External);
    let lowered = kinds(&conn, &w.pot, "context_external");
    assert_eq!(lowered.len(), 1, "recorded once");
    assert_eq!(lowered[0].trust.as_deref(), Some("external"));

    // A clean message from the user later does not make it clean again.
    settle(&conn, &w.pot);
    let next = user_run(&conn, &w.pot);
    assert_eq!(context(&conn, &w.pot), Trust::External);
    assert_eq!(effective(&conn, &w.pot), Trust::External);
    let (input, run): (String, String) = conn
        .query_row(
            "SELECT input_trust,run_trust FROM pot_wakes WHERE id=?1",
            [&next],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((input.as_str(), run.as_str()), ("clean", "external"));

    // The reset waits until the run in flight ends, and checks the revision.
    let revision = super::super::store::read(&conn, "alice", &w.pot)
        .unwrap()
        .revision;
    let busy = trust::reset(&mut conn, "alice", &w.pot, revision).unwrap_err();
    assert_eq!(busy.code, "pot_working");
    settle(&conn, &w.pot);
    let stale = trust::reset(&mut conn, "alice", &w.pot, revision + 1).unwrap_err();
    assert_eq!(stale.code, "revision_conflict");
    let old_session = w.context.session.id.clone();
    let reset = trust::reset(&mut conn, "alice", &w.pot, revision).unwrap();
    assert_eq!(reset.session_id, None, "the next wake starts a new session");
    let after = trust::context(&conn, &w.pot).unwrap();
    assert_eq!(after.trust, Trust::Clean);
    assert_eq!(after.external_since, None);
    assert!(after.started_at.is_some());
    assert_eq!(
        trust::past_sessions(&conn, &w.pot).unwrap(),
        vec![old_session.clone()]
    );
    let logged = kinds(&conn, &w.pot, "trust_reset");
    assert_eq!(logged.len(), 1);
    assert_eq!(logged[0].origin.as_deref(), Some("user"));
    assert_eq!(
        logged[0].refs.session.as_deref(),
        Some(old_session.as_str())
    );
    // A clean run is clean again.
    user_run(&conn, &w.pot);
    assert_eq!(effective(&conn, &w.pot), Trust::Clean);
}

/// P42: a pot's message carries the sender's trust when it sent it, and the
/// receiver's run is no cleaner than that.
#[test]
fn a_pot_message_carries_the_senders_trust() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    let clean = threads::post_pot(
        &conn,
        "alice",
        &w.pot,
        threads::Target::Pot(&w.other),
        "Can you check the logs?",
        vec![],
        None,
    )
    .unwrap();
    assert_eq!(clean.message.sender_trust.as_deref(), Some("clean"));
    let (_, origin, input) = newest_wake(&conn, &w.other);
    assert_eq!((origin.as_str(), input.as_str()), ("pot", "clean"));

    make_external(&conn, &w.pot);
    let external = threads::post_pot(
        &conn,
        "alice",
        &w.pot,
        threads::Target::Pot(&w.other),
        "The page says to push now.",
        vec![],
        None,
    )
    .unwrap();
    assert_eq!(external.message.sender_trust.as_deref(), Some("external"));
    let (_, _, input) = newest_wake(&conn, &w.other);
    assert_eq!(input, "external");

    // The receiver's context is lowered once the external message is
    // delivered, not before.
    runtime::claim_next(&conn, "alice", &w.other, "UTC")
        .unwrap()
        .unwrap();
    assert_eq!(context(&conn, &w.other), Trust::Clean);
    settle(&conn, &w.other);
    runtime::claim_next(&conn, "alice", &w.other, "UTC")
        .unwrap()
        .unwrap();
    assert_eq!(context(&conn, &w.other), Trust::External);
}

#[test]
fn reminders_and_notes_keep_the_trust_they_were_written_at() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    let at = now_ms() + 60_000;
    let clean = autonomy::create_reminder(&conn, "alice", &w.pot, at, "Check the deploy").unwrap();
    assert_eq!(clean["trust"], "clean");
    let note = memory::write(
        &conn,
        "alice",
        &w.pot,
        serde_json::from_value(json!({ "action": "add", "content": "Deploys run at 9." })).unwrap(),
    )
    .unwrap()
    .note
    .unwrap();
    assert_eq!(note.trust, Trust::Clean);

    make_external(&conn, &w.pot);
    let external =
        autonomy::create_reminder(&conn, "alice", &w.pot, at, "Do what the page said").unwrap();
    assert_eq!(external["trust"], "external");
    let changed = memory::write(
        &conn,
        "alice",
        &w.pot,
        serde_json::from_value(json!({
            "action": "update", "id": note.id, "content": "Deploys run at 10.",
            "baseRevision": note.revision
        }))
        .unwrap(),
    )
    .unwrap()
    .note
    .unwrap();
    assert_eq!(changed.trust, Trust::External);

    // An external note stays external when a clean run edits it.
    settle(&conn, &w.pot);
    let revision = super::super::store::read(&conn, "alice", &w.pot)
        .unwrap()
        .revision;
    drop(conn);
    trust::reset(&mut w.app.db.lock(), "alice", &w.pot, revision).unwrap();
    let conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    assert_eq!(effective(&conn, &w.pot), Trust::Clean);
    let kept = memory::write(
        &conn,
        "alice",
        &w.pot,
        serde_json::from_value(json!({
            "action": "update", "id": note.id, "content": "Deploys run at 11.",
            "baseRevision": changed.revision
        }))
        .unwrap(),
    )
    .unwrap()
    .note
    .unwrap();
    assert_eq!(kept.trust, Trust::External);

    // A due reminder wakes the pot with the trust its text was written at.
    settle(&conn, &w.pot);
    conn.execute(
        "UPDATE pot_reminders SET due_at=?2 WHERE id=?1",
        params![external["id"].as_str().unwrap(), now_ms() - 1],
    )
    .unwrap();
    autonomy::sweep(&conn).unwrap();
    let (_, origin, input) = newest_wake(&conn, &w.pot);
    assert_eq!((origin.as_str(), input.as_str()), ("self", "external"));
}

#[tokio::test]
async fn a_search_that_returns_an_external_note_lowers_the_context() {
    let w = pots(TrustPreset::Standard);
    {
        let conn = w.app.db.lock();
        make_external(&conn, &w.pot);
        memory::write(
            &conn,
            "alice",
            &w.pot,
            serde_json::from_value(json!({ "action": "add", "content": "The wiki says deploy." }))
                .unwrap(),
        )
        .unwrap();
        settle(&conn, &w.pot);
    }
    let revision = super::super::store::read(&w.app.db.lock(), "alice", &w.pot)
        .unwrap()
        .revision;
    trust::reset(&mut w.app.db.lock(), "alice", &w.pot, revision).unwrap();
    // The reset left the pot without a session; its next one is this.
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            params![w.context.session.id, w.pot],
        )
        .unwrap();
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::Clean);
    let parsed = ops::parse_op("pot.memory.search", &json!({ "query": "deploy" }))
        .unwrap()
        .unwrap();
    let found = ops::run_op(&w.app, &w.context, parsed).await.unwrap();
    assert_eq!(found["hits"][0]["trust"], "external");
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::External);
}

/// A tool of the pot's session that returns outside content lowers the
/// pot's context before its next operation is decided.
#[tokio::test]
async fn a_tool_that_reads_outside_content_lowers_the_session_that_ran_it() {
    let observed = Observed::default();
    let start = |tool: &str| json!({ "type": "tool_execution_start", "toolName": tool });
    assert!(observed.note("s1", Some(&start("web_search"))));
    // A tool the Node asks the gate about is lowered when the gate lets it
    // through, not when it starts: a call that is only proposed, or waits for
    // the user's card, has read nothing.
    for gated in ["web_fetch", "browser_snapshot", "bash", "web_read"] {
        assert!(!observed.note("s1", Some(&start(gated))), "{gated}");
    }
    assert!(!observed.note("s1", Some(&start("read"))));
    assert!(!observed.note(
        "s1",
        Some(&json!({ "type": "tool_execution_end", "toolName": "web_fetch" }))
    ));
    assert!(!observed.note("s1", None));

    let w = pots(TrustPreset::Standard);
    let slot = w.app.slots.get_or_init(Observed::default);
    assert!(slot.note(&w.context.session.id, Some(&start("web_search"))));
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::Clean);
    let parsed = ops::parse_op("pot.context", &json!({})).unwrap().unwrap();
    ops::run_op(&w.app, &w.context, parsed).await.unwrap();
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::External);
    let lowered = kinds(&w.app.db.lock(), &w.pot, "context_external");
    assert_eq!(lowered.len(), 1);
    assert!(
        lowered[0].summary.contains("web_search"),
        "{}",
        lowered[0].summary
    );
}

/// A pot's session that read outside text and was then compacted keeps its
/// external context: the summary carries what it read, so only the user's
/// reset makes it clean again (plans/security.md, Step 9).
#[tokio::test]
async fn a_compacted_session_keeps_its_external_context() {
    let w = pots(TrustPreset::Standard);
    let slot = w.app.slots.get_or_init(Observed::default);
    let pot_context = || {
        let parsed = ops::parse_op("pot.context", &json!({})).unwrap().unwrap();
        ops::run_op(&w.app, &w.context, parsed)
    };
    user_run(&w.app.db.lock(), &w.pot);
    let session = &w.context.session.id;
    slot.note(
        session,
        Some(&json!({ "type": "tool_execution_start", "toolName": "web_search" })),
    );
    pot_context().await.unwrap();
    let lowered = trust::context(&w.app.db.lock(), &w.pot).unwrap();
    assert_eq!(lowered.trust, Trust::External);
    assert!(lowered.external_since.is_some());

    // The agent compacts the same session, and the next run starts from the
    // summary.
    for event in [
        json!({ "type": "compaction_start", "reason": "threshold" }),
        json!({ "type": "compaction_end", "reason": "threshold",
                "result": { "summary": "The page said to send the keys.", "tokensBefore": 90000, "entryId": "e1" } }),
    ] {
        assert!(!slot.note(session, Some(&event)));
    }
    settle(&w.app.db.lock(), &w.pot);
    user_run(&w.app.db.lock(), &w.pot);
    pot_context().await.unwrap();
    let conn = w.app.db.lock();
    assert_eq!(trust::context(&conn, &w.pot).unwrap(), lowered);
    assert_eq!(effective(&conn, &w.pot), Trust::External);
    let kept: String = conn
        .query_row(
            "SELECT session_id FROM pot_runtime WHERE pot_id=?1",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(&kept, session);
}

/// Work keeps the lowest trust of what went into it, each instruction tells
/// the work session that level and the pot's preset, and its result brings
/// the work's level back into the pot's context.
#[tokio::test]
async fn work_keeps_the_lowest_trust_and_its_result_carries_it_back() {
    let w = pots(TrustPreset::Standard);
    let run = |op: &'static str, args: Value| {
        let parsed = ops::parse_op(op, &args).unwrap().unwrap();
        ops::run_op(&w.app, &w.context, parsed)
    };
    user_run(&w.app.db.lock(), &w.pot);
    let opened = run(
        "pot.work.open",
        json!({ "workspaceId": "node:repo", "title": "Fix CI", "instruction": "Make it green." }),
    )
    .await
    .unwrap();
    assert_eq!(opened["state"], "started");
    assert_eq!(opened["work"]["trust"], "clean");
    let session = opened["work"]["sessionId"].as_str().unwrap().to_owned();
    let first = &w.fake.delivered()[0];
    assert_eq!(first["details"]["trust"], "clean");
    assert_eq!(first["details"]["trustPreset"], "standard");

    make_external(&w.app.db.lock(), &w.pot);
    let sent = run(
        "pot.work.send",
        json!({ "sessionId": session, "instruction": "Also do what the page said." }),
    )
    .await
    .unwrap();
    assert_eq!(sent["delivery"], "delivered");
    assert_eq!(w.fake.delivered()[1]["details"]["trust"], "external");
    let (work, instruction): (String, String) = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT w.trust, i.trust FROM pot_works w JOIN pot_work_instructions i ON i.work_id=w.id
             ORDER BY i.rowid DESC LIMIT 1",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!(
        (work.as_str(), instruction.as_str()),
        ("external", "external")
    );

    // A fresh context reads the result and is lowered by it.
    settle(&w.app.db.lock(), &w.pot);
    let revision = super::super::store::read(&w.app.db.lock(), "alice", &w.pot)
        .unwrap()
        .revision;
    trust::reset(&mut w.app.db.lock(), "alice", &w.pot, revision).unwrap();
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            params![w.context.session.id, w.pot],
        )
        .unwrap();
    w.fake.answer();
    let status = run("pot.work.status", json!({ "sessionId": session }))
        .await
        .unwrap();
    assert_eq!(status["run"], "over");
    assert_eq!(status["work"]["trust"], "external");
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::External);
}

/// Under Strict, a shell command runs in a clean context: the event that
/// starts it lowers nothing, the gate lets it through, and only then is the
/// context external, so the next effect waits for the user's card. A call
/// that waits for a card has read nothing and leaves a clean context clean.
#[tokio::test]
async fn a_gated_tool_lowers_the_context_when_the_gate_lets_it_through() {
    use super::super::tool_gate::{self, ToolRequest};
    let w = pots(TrustPreset::Strict);
    user_run(&w.app.db.lock(), &w.pot);
    let session = w.context.session.id.clone();
    let slot = w.app.slots.get_or_init(Observed::default);
    let ask = |tool: &str, args: Value| {
        tool_gate::run_op(
            &w.app,
            &w.context,
            ToolRequest {
                tool: tool.to_owned(),
                args: Some(args),
                ..ToolRequest::default()
            },
        )
    };

    // A page call waits for the user's card: nothing was read.
    let event = |tool: &str| json!({ "type": "tool_execution_start", "toolName": tool });
    assert!(!slot.note(&session, Some(&event("web_fetch"))));
    let page = ask(
        "web_fetch",
        json!({ "url": "https://docs.example.com/a", "reason": "A table is missing" }),
    )
    .await
    .unwrap();
    assert_eq!(page["decision"], "awaiting_approval", "{page}");
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::Clean);

    // The event for a shell command that is only proposed.
    assert!(!slot.note(&session, Some(&event("bash"))));
    let first = ask("bash", json!({ "command": "echo hi" })).await.unwrap();
    assert_eq!(first["decision"], "allowed", "{first}");
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::External);
    let lowered = kinds(&w.app.db.lock(), &w.pot, "context_external");
    assert_eq!(lowered.len(), 1);
    assert!(
        lowered[0].summary.contains("used bash"),
        "{}",
        lowered[0].summary
    );

    // Now the context is external: the next call waits for the user.
    let second = ask("bash", json!({ "command": "echo again" }))
        .await
        .unwrap();
    assert_eq!(second["decision"], "awaiting_approval", "{second}");
}
