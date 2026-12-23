//! Where the gate sits on every path a pot's session takes: validation comes
//! first, an approval is spent only with the effect it admits, the user's
//! schedules and calendar are decided like the pot's own operations, and
//! what the Gateway cannot see happen fails closed.

use super::super::effects::{self, Admitted, Effect};
use super::super::gate::{self, ApprovalState, Call};
use super::super::trust::{self, Observed, Trust, TrustPreset};
use super::super::{ops, store};
use super::gate::{allow_once, attempt, card, count, decide, make_external, open_call, pots};
use super::gate::{settle, user_run};
use crate::error::ApiError;
use crate::util::now_ms;
use pirc_protocol::effect::EffectClass;
use rusqlite::{Connection, params};
use serde_json::{Value, json};

const CARDS: &str = "SELECT count(*) FROM effect_approvals WHERE pot_id=?1";

fn context(conn: &Connection, pot: &str) -> Trust {
    trust::context(conn, pot).unwrap().trust
}

fn state(conn: &Connection, id: &str) -> ApprovalState {
    gate::read(conn, "alice", id).unwrap().state
}

async fn pot_op(w: &super::gate::Pots, op: &str, args: Value) -> Result<Value, ApiError> {
    let parsed = ops::parse_op(op, &args).unwrap().unwrap();
    ops::run_op(&w.app, &w.context, parsed).await
}

/// A message or a start that the operation itself would refuse is refused
/// before the gate: no card is made and no approval is spent.
#[tokio::test]
async fn a_call_that_would_fail_is_refused_before_it_becomes_a_card() {
    let w = pots(TrustPreset::Strict);
    make_external(&w.app.db.lock(), &w.pot);
    let refusals = [
        (
            "pot.message.send",
            json!({ "toPot": w.other, "body": "   " }),
        ),
        (
            "pot.message.send",
            json!({ "toPot": w.other, "body": "Hello", "mentions": [w.other] }),
        ),
        (
            "pot.message.send",
            json!({ "toPot": w.other, "body": "x".repeat(threads_max_body() + 1) }),
        ),
        (
            "pot.work.open",
            json!({ "workspaceId": "node:repo", "title": " ", "instruction": "Go." }),
        ),
        (
            "pot.work.open",
            json!({ "workspaceId": "node:repo", "title": "Fix", "instruction": "Go.",
                    "provider": "oauth:openai-codex", "model": "not-a-work-model" }),
        ),
    ];
    for (op, args) in refusals {
        let error = pot_op(&w, op, args.clone()).await.unwrap_err();
        assert_eq!(error.code, "invalid_input", "{op} {args}");
    }
    assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 0);

    // An allowed start that fails a check of the current state (the pot runs
    // as many works as it may) is refused and keeps its approval.
    let args = open_call("Fix CI");
    let waiting = pot_op(&w, "pot.work.open", args.clone()).await.unwrap();
    assert_eq!(waiting["state"], "awaiting_approval");
    let id = waiting["effectApprovalId"].as_str().unwrap().to_owned();
    let approval = gate::read(&w.app.db.lock(), "alice", &id).unwrap();
    allow_once(&mut w.app.db.lock(), &approval);
    let max = store::read(&w.app.db.lock(), "alice", &w.pot)
        .unwrap()
        .input
        .permissions
        .max_concurrent_works;
    {
        let conn = w.app.db.lock();
        for n in 0..max {
            conn.execute(
                "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at)
                 VALUES(?1,'alice',?2,?3,'node:repo','Busy','p','m',?4,?4)",
                params![format!("busy{n}"), w.pot, format!("busy-session{n}"), now_ms()],
            )
            .unwrap();
        }
    }
    let mut named = args.clone();
    named[gate::APPROVAL_ARG] = json!(id);
    let error = pot_op(&w, "pot.work.open", named.clone())
        .await
        .unwrap_err();
    assert_eq!(error.code, "limit_reached");
    assert_eq!(state(&w.app.db.lock(), &id), ApprovalState::AllowedOnce);
    assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 1);
    // Once the pot may start it, the same call uses the approval.
    w.app
        .db
        .lock()
        .execute("DELETE FROM pot_works WHERE title='Busy'", [])
        .unwrap();
    let started = pot_op(&w, "pot.work.open", named).await.unwrap();
    assert_eq!(started["state"], "started", "{started}");
    assert_eq!(state(&w.app.db.lock(), &id), ApprovalState::Used);
}

fn threads_max_body() -> usize {
    super::super::threads::MAX_BODY
}

/// The approval or grant a decision uses is spent in the same step as the
/// write that admits the effect: when that write fails, it is not spent.
#[test]
fn a_failed_admission_does_not_spend_the_approval() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let call = Call::new("pot.work.open", &open_call("Fix CI"));
    let class = EffectClass::ReversibleEffect;
    let target = "workspace:node:repo";
    let approval = card(decide(&conn, &w.pot, &attempt(&call, class, target)));
    allow_once(&mut conn, &approval);
    let effect = Effect::Internal { what: "test" };
    let failed = effects::admit_attempt(
        &conn,
        "alice",
        &w.pot,
        &effect,
        &attempt(&call, class, target),
        |_, _| -> Result<(), ApiError> { Err(ApiError::new(503, "node_unavailable", "down")) },
    )
    .unwrap_err();
    assert_eq!(failed.code, "node_unavailable");
    assert_eq!(state(&conn, &approval.id), ApprovalState::AllowedOnce);
    let admitted = effects::admit_attempt(
        &conn,
        "alice",
        &w.pot,
        &effect,
        &attempt(&call, class, target),
        |_, _| Ok("written"),
    )
    .unwrap();
    assert!(matches!(admitted, Admitted::Done("written")));
    assert_eq!(state(&conn, &approval.id), ApprovalState::Used);
}

/// The card shows exactly the arguments its digest covers, however long;
/// arguments too long to show are refused, never cut.
#[test]
fn a_card_holds_the_whole_call_it_approves() {
    let w = pots(TrustPreset::Strict);
    let conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let long = "y".repeat(10_000);
    let call = Call::new(
        "pot.message.send",
        &json!({ "toPot": w.other, "body": long }),
    );
    let approval = card(decide(
        &conn,
        &w.pot,
        &attempt(&call, EffectClass::IrreversibleOrOutbound, "pot:x"),
    ));
    assert!(approval.args_preview.len() < call.canonical_args().len());
    let detail = gate::detail(&conn, "alice", &approval.id).unwrap();
    assert_eq!(detail["args"], json!(call.canonical_args()));
    let shown: Value = serde_json::from_str(detail["args"].as_str().unwrap()).unwrap();
    assert_eq!(shown["body"], json!(long));

    let huge = Call::new(
        "pot.message.send",
        &json!({ "body": "z".repeat(gate::MAX_ARGS) }),
    );
    let refused = effects::decide_attempt(
        &conn,
        "alice",
        &w.pot,
        &Effect::Internal { what: "test" },
        &attempt(&huge, EffectClass::IrreversibleOrOutbound, "pot:x"),
    )
    .unwrap_err();
    assert_eq!(refused.code, "arguments_too_large");
}

/// A schedule this pot's session pauses, resumes or runs is the pot's
/// attempt: decided by the gate, and run once the user allows it.
#[tokio::test]
async fn a_pot_session_changes_schedules_through_the_gate() {
    let w = pots(TrustPreset::Strict);
    {
        let conn = w.app.db.lock();
        make_external(&conn, &w.pot);
        conn.execute(
            "INSERT INTO schedules(id,owner_user,workspace_id,title,prompt,cron,timezone,status,next_run_at,created_at,updated_at)
             VALUES('s1','alice','node:repo','Daily','Check the build','0 9 * * *','UTC','active',?1,?1,?1)",
            [now_ms() + 3_600_000],
        )
        .unwrap();
    }
    let world = &w;
    let run = |op: &'static str, args: Value| {
        let call = Call::new(op, &args);
        let parsed = crate::schedules::parse_op(op, &call.args).unwrap().unwrap();
        async move { crate::schedules::run_op(&world.app, &world.context, parsed, &call).await }
    };
    let status = || -> String {
        w.app
            .db
            .lock()
            .query_row("SELECT status FROM schedules WHERE id='s1'", [], |r| {
                r.get(0)
            })
            .unwrap()
    };
    let waiting = run("schedule.pause", json!({ "id": "s1" })).await.unwrap();
    assert_eq!(waiting["state"], "awaiting_approval", "{waiting}");
    assert_eq!(status(), "active");
    let id = waiting["effectApprovalId"].as_str().unwrap().to_owned();
    let approval = gate::read(&w.app.db.lock(), "alice", &id).unwrap();
    assert_eq!(approval.op, "schedule.pause");
    assert_eq!(approval.target, "schedule:s1");
    assert_eq!(approval.effect_class, "reversible_effect");
    allow_once(&mut w.app.db.lock(), &approval);
    let paused = run(
        "schedule.pause",
        json!({ "id": "s1", "effectApprovalId": id }),
    )
    .await
    .unwrap();
    assert_eq!(status(), "paused", "{paused}");

    // A call that would fail is refused first, with no card.
    let cards = count(&w.app.db.lock(), CARDS, &w.pot);
    let missing = run("schedule.resume", json!({ "id": "nope" }))
        .await
        .unwrap_err();
    assert_eq!(missing.status, 404);
    assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), cards);

    // An archived pot's session changes nothing.
    w.app
        .db
        .lock()
        .execute("UPDATE pots SET state='archived' WHERE id=?1", [&w.pot])
        .unwrap();
    let refused = run("schedule.pause", json!({ "id": "s1" }))
        .await
        .unwrap_err();
    assert_eq!(refused.code, "pot_inactive");
}

/// A schedule or calendar proposal from a pot's session is the user's own
/// confirmation card: no second card, and it shows the pot's trust (P42).
#[tokio::test]
async fn schedule_and_calendar_proposals_show_the_pots_trust() {
    let w = pots(TrustPreset::Strict);
    make_external(&w.app.db.lock(), &w.pot);
    let args = json!({ "title": "Daily", "prompt": "Check the build", "cron": "0 9 * * *" });
    let call = Call::new("schedule.create", &args);
    let parsed = crate::schedules::parse_op("schedule.create", &call.args)
        .unwrap()
        .unwrap();
    let proposed = crate::schedules::run_op(&w.app, &w.context, parsed, &call)
        .await
        .unwrap();
    assert_eq!(proposed["status"], "pending_approval", "{proposed}");
    let trust: Option<String> = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT context_trust FROM schedule_proposals WHERE id=?1",
            [proposed["proposalId"].as_str().unwrap()],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(trust.as_deref(), Some("external"));
    let cards = crate::schedules::pending_interactions(&w.app, &w.context.session.id);
    assert_eq!(cards.len(), 1);
    assert_eq!(cards[0]["contextTrust"], "external");
    assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 0);

    crate::calendar::agent::set_permissions(
        &w.app.db.lock(),
        "alice",
        crate::calendar::agent::Permissions {
            allow_read: false,
            allow_propose: true,
        },
    )
    .unwrap();
    let args = json!({ "spec": {
        "title": "Review", "description": "", "location": "",
        "start": "2026-10-21T09:00", "end": "2026-10-21T10:00",
        "timezone": "UTC", "allDay": false, "recurrence": null, "reminderMinutes": [],
    } });
    let call = Call::new("calendar.proposeCreate", &args);
    let parsed = crate::calendar::agent::parse_op("calendar.proposeCreate", &call.args)
        .unwrap()
        .unwrap();
    let proposed = crate::calendar::agent::run_op(&w.app, &w.context, parsed, &call)
        .await
        .unwrap();
    assert_eq!(proposed["status"], "pending_approval", "{proposed}");
    let cards = crate::calendar::agent::pending_interactions(&w.app, &w.context.session.id);
    assert_eq!(cards.len(), 1);
    assert_eq!(cards[0]["contextTrust"], "external");
    assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 0);

    // A session that is not a pot's records no trust and presents no
    // approval.
    let mut mode = w.context.mode.clone();
    mode.pot = false;
    let plain = crate::agent_ops::OpContext {
        session: w.context.session.clone(),
        workspace: w.context.workspace.clone(),
        mode,
        user: "alice".to_owned(),
    };
    let call = Call::new(
        "schedule.create",
        &json!({ "title": "Other", "prompt": "Check", "cron": "0 9 * * *",
                 "effectApprovalId": "ea_x" }),
    );
    let parsed = crate::schedules::parse_op("schedule.create", &call.args)
        .unwrap()
        .unwrap();
    let error = crate::schedules::run_op(&w.app, &plain, parsed, &call)
        .await
        .unwrap_err();
    assert_eq!(error.code, "invalid_input");
}

/// A pot's session proposing to change or delete one of the user's events
/// makes the user's own confirmation card with the pot's trust and no
/// second card; reading a proposal's result makes no card, leaves the
/// context as it was and is the asking session's only.
#[tokio::test]
async fn calendar_update_and_delete_proposals_show_the_pots_trust_and_results_are_reads() {
    let w = pots(TrustPreset::Strict);
    let event = {
        let conn = w.app.db.lock();
        make_external(&conn, &w.pot);
        crate::calendar::agent::set_permissions(
            &conn,
            "alice",
            crate::calendar::agent::Permissions {
                allow_read: false,
                allow_propose: true,
            },
        )
        .unwrap();
        let spec: crate::calendar::Spec = serde_json::from_value(json!({
            "title": "Review", "description": "", "location": "",
            "start": "2026-10-21T09:00", "end": "2026-10-21T10:00",
            "timezone": "UTC", "allDay": false, "recurrence": null, "reminderMinutes": [],
        }))
        .unwrap();
        crate::calendar::create(&conn, "alice", "k1", &spec, now_ms()).unwrap()
    };
    let run = |op: &'static str, args: Value| {
        let w = &w;
        async move {
            let call = Call::new(op, &args);
            let parsed = crate::calendar::agent::parse_op(op, &call.args)
                .unwrap()
                .unwrap();
            crate::calendar::agent::run_op(&w.app, &w.context, parsed, &call).await
        }
    };
    let spec = json!({
        "title": "Review, moved", "description": "", "location": "",
        "start": "2026-10-22T09:00", "end": "2026-10-22T10:00",
        "timezone": "UTC", "allDay": false, "recurrence": null, "reminderMinutes": [],
    });
    let mut proposals = Vec::new();
    for (op, args) in [
        (
            "calendar.proposeUpdate",
            json!({ "id": event.id, "revision": event.revision, "spec": spec }),
        ),
        (
            "calendar.proposeDelete",
            json!({ "id": event.id, "revision": event.revision }),
        ),
    ] {
        let proposed = run(op, args).await.unwrap();
        assert_eq!(proposed["status"], "pending_approval", "{op}: {proposed}");
        let id = proposed["proposalId"].as_str().unwrap().to_owned();
        let trust: Option<String> = w
            .app
            .db
            .lock()
            .query_row(
                "SELECT context_trust FROM calendar_proposals WHERE id=?1",
                [&id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(trust.as_deref(), Some("external"), "{op}");
        assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 0, "{op}");
        proposals.push(id);
    }
    let cards = crate::calendar::agent::pending_interactions(&w.app, &w.context.session.id);
    assert_eq!(cards.len(), 2);
    assert!(cards.iter().all(|card| card["contextTrust"] == "external"));

    // The result of a proposal is a read, asked the way the Node asks: no
    // card, nothing lowered, and only the outcome, never the event.
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_runtime SET context_trust='clean', context_external_since=NULL WHERE pot_id=?1",
            [&w.pot],
        )
        .unwrap();
    let ask = |session: &'static str, op: &'static str, args: Value| {
        let app = w.app.clone();
        async move { crate::agent_ops::run(&app, "node", session, op, args).await }
    };
    for id in &proposals {
        let (status, answer) = ask("pot", "calendar.proposalResult", json!({ "id": id })).await;
        assert_eq!(status, 200, "{answer}");
        let result = &answer["result"];
        assert_eq!(result["status"], "pending", "{result}");
        assert_eq!(result["result"], Value::Null);
        assert!(!result.to_string().contains("Review"), "{result}");
    }
    assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 0);
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::Clean);
    // Another session of the same user learns nothing of these proposals.
    {
        use crate::db::Store as _;
        w.app
            .db
            .lock()
            .create_session("node:repo", "node://node/other", "node", "other", "alice")
            .unwrap();
    }
    for id in &proposals {
        let (status, answer) = ask("other", "calendar.proposalResult", json!({ "id": id })).await;
        assert_eq!(status, 404, "{answer}");
        assert_eq!(
            answer["error"]["message"],
            "No calendar proposal in this chat"
        );
    }
    // The same path lowers the pot when it reads the event itself.
    crate::calendar::agent::set_permissions(
        &w.app.db.lock(),
        "alice",
        crate::calendar::agent::Permissions {
            allow_read: true,
            allow_propose: true,
        },
    )
    .unwrap();
    let (status, read) = ask("pot", "calendar.get", json!({ "id": event.id })).await;
    assert_eq!(status, 200, "{read}");
    assert_eq!(context(&w.app.db.lock(), &w.pot), Trust::External);
}

/// A tool the Gateway lets through whose results are outside content lowers
/// the context when it is allowed, without waiting for the Node's events.
#[test]
fn an_allowed_page_or_web_tool_lowers_the_context_at_once() {
    let w = pots(TrustPreset::Trusted);
    let conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    assert_eq!(context(&conn, &w.pot), Trust::Clean);
    let call = Call::new("web_search", &json!({ "query": "rust" }));
    let decided = decide(&conn, &w.pot, &attempt(&call, EffectClass::Read, "search"));
    assert!(matches!(decided, effects::Decision::Allowed(_)));
    assert_eq!(context(&conn, &w.pot), Trust::External);
}

/// A tool event that could not be recorded stays noted for the next
/// decision, and a node whose link drops during a run leaves its pot
/// sessions external: their tool events may be lost.
#[test]
fn lost_tool_events_fail_closed() {
    let w = pots(TrustPreset::Standard);
    let observed = Observed::default();
    let start = |tool: &str| json!({ "type": "tool_execution_start", "toolName": tool });
    let session = w.context.session.id.clone();
    assert!(observed.note(&session, Some(&start("web_search"))));
    {
        let conn = w.app.db.lock();
        conn.execute_batch("PRAGMA query_only=1").unwrap();
        assert!(observed.drain(&conn, &session).is_err());
        conn.execute_batch("PRAGMA query_only=0").unwrap();
        assert!(observed.pending(&session), "the note is kept");
        assert_eq!(context(&conn, &w.pot), Trust::Clean);
        assert_eq!(
            observed.drain(&conn, &session).unwrap().as_deref(),
            Some("alice")
        );
        assert!(!observed.pending(&session));
        assert_eq!(context(&conn, &w.pot), Trust::External);
    }

    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    // No run in flight: nothing is lost.
    assert!(trust::events_lost(&conn, "node", &[]).unwrap().is_empty());
    assert_eq!(context(&conn, &w.pot), Trust::Clean);
    user_run(&conn, &w.pot);
    assert!(
        trust::events_lost(&conn, "other-node", &[])
            .unwrap()
            .is_empty()
    );
    assert_eq!(context(&conn, &w.pot), Trust::Clean);
    assert_eq!(trust::events_lost(&conn, "node", &[]).unwrap(), ["alice"]);
    assert_eq!(context(&conn, &w.pot), Trust::External);
    // A pot's work session with a run in flight on that node fails closed
    // too; idle work does not.
    for (id, session) in [("w1", "work-session"), ("w2", "idle-session")] {
        conn.execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at,trust)
             VALUES(?1,'alice',?2,?3,'node:repo','Fix','p','m',0,0,'clean')",
            [id, &w.pot, session],
        )
        .unwrap();
    }
    assert_eq!(
        trust::events_lost(&conn, "node", &["work-session".to_owned()]).unwrap(),
        ["alice"]
    );
    let level = |id: &str| -> String {
        conn.query_row("SELECT trust FROM pot_works WHERE id=?1", [id], |r| {
            r.get(0)
        })
        .unwrap()
    };
    assert_eq!(level("w1"), "external");
    assert_eq!(level("w2"), "clean");
}

/// The Gateway answers every schedule and calendar operation itself: a
/// change or a proposal leaves a clean context clean, and a read of events
/// lowers it when it is answered.
#[tokio::test]
async fn schedule_and_calendar_calls_lower_the_context_only_when_they_read() {
    let w = pots(TrustPreset::Standard);
    let start = |tool: &str| json!({ "type": "tool_execution_start", "toolName": tool });
    let slot = w.app.slots.get_or_init(Observed::default);
    for tool in ["schedule", "calendar"] {
        assert!(
            !slot.note(&w.context.session.id, Some(&start(tool))),
            "{tool}"
        );
    }
    user_run(&w.app.db.lock(), &w.pot);
    let args = json!({ "title": "Daily", "prompt": "Check the build", "cron": "0 9 * * *" });
    let call = Call::new("schedule.create", &args);
    let parsed = crate::schedules::parse_op("schedule.create", &call.args)
        .unwrap()
        .unwrap();
    let proposed = crate::schedules::run_op(&w.app, &w.context, parsed, &call)
        .await
        .unwrap();
    let conn = w.app.db.lock();
    let trust: Option<String> = conn
        .query_row(
            "SELECT context_trust FROM schedule_proposals WHERE id=?1",
            [proposed["proposalId"].as_str().unwrap()],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(trust.as_deref(), Some("clean"));
    assert_eq!(context(&conn, &w.pot), Trust::Clean);
    assert_eq!(
        trust::admit_session_tool(&conn, &w.context.session.id, "calendar")
            .unwrap()
            .as_deref(),
        Some("alice")
    );
    assert_eq!(context(&conn, &w.pot), Trust::External);
}

/// A shell's output can carry what it fetched: it is outside content for a
/// pot's own session and for its work alike, so a clean pot cannot carry an
/// attacker's page back through clean work and `pot.work.status`.
#[test]
fn shell_output_is_outside_content_for_a_pot_and_its_work() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    for tool in ["bash", "unsandboxed_bash", "background_task"] {
        assert!(pirc_protocol::effect::tool_admits_external_content(tool));
    }
    assert_eq!(
        trust::admit_session_tool(&conn, &w.context.session.id, "bash")
            .unwrap()
            .as_deref(),
        Some("alice")
    );
    assert_eq!(context(&conn, &w.pot), Trust::External);
    conn.execute(
        "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at,trust)
         VALUES('w1','alice',?1,'work-session','node:repo','Fix','p','m',0,0,'clean')",
        [&w.pot],
    )
    .unwrap();
    assert_eq!(
        trust::admit_session_tool(&conn, "work-session", "bash")
            .unwrap()
            .as_deref(),
        Some("alice")
    );
    let work: String = conn
        .query_row("SELECT trust FROM pot_works WHERE id='w1'", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(work, "external");
    // Already external: nothing changes.
    assert_eq!(
        trust::admit_session_tool(&conn, "work-session", "calendar").unwrap(),
        None
    );
}

/// An operation that is not in the shared table is refused, never decided
/// as harmless or as anything else.
#[test]
fn an_unclassified_operation_is_refused() {
    let call = Call::new("pot.made_up", &json!({}));
    let error = ops::of(&call, "pot:x".to_owned(), false).unwrap_err();
    assert_eq!(error.code, "unclassified_operation");
}

/// The reset starts a fresh context: no approval or grant made in the old
/// one is used after it.
#[test]
fn the_reset_ends_every_approval_and_grant() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let call = Call::new("pot.work.open", &open_call("Fix CI"));
    let class = EffectClass::ReversibleEffect;
    let target = "workspace:node:repo";
    let once = card(decide(&conn, &w.pot, &attempt(&call, class, target)));
    allow_once(&mut conn, &once);
    let other = Call::new("pot.work.open", &open_call("Other"));
    let grant = card(decide(&conn, &w.pot, &attempt(&other, class, target)));
    super::gate::allow_for(&mut conn, &grant, 1_800);
    settle(&conn, &w.pot);
    let revision = store::read(&conn, "alice", &w.pot).unwrap().revision;
    trust::reset(&mut conn, "alice", &w.pot, revision).unwrap();
    assert_eq!(state(&conn, &once.id), ApprovalState::Expired);
    make_external(&conn, &w.pot);
    let third = Call::new("pot.work.open", &open_call("Third"));
    for call in [&call, &third] {
        let decided = decide(&conn, &w.pot, &attempt(call, class, target));
        assert!(
            matches!(decided, effects::Decision::AwaitingApproval(_)),
            "{decided:?}"
        );
    }
}
