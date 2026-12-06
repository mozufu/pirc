//! Operations of a pot's own session (plans/security.md, Step 9): the user's
//! assistant memory is not a pot's, whatever its mode says; each schedule
//! change goes through the gate; the pot reads its budget without a card.

use super::super::gate::{self, Call};
use super::super::ops;
use super::super::trust::TrustPreset;
use super::gate::{allow_once, count, make_external, pots};
use crate::agent_ops::OpContext;
use crate::util::now_ms;
use serde_json::json;

/// `memory.*` and `recall.remote` are refused in a pot's own session, also
/// when its mode gives full assistant access, which would allow them in a
/// chat; its context holds the approved USER entries only.
#[tokio::test]
async fn a_pot_session_may_not_use_the_users_memory() {
    let w = pots(TrustPreset::Trusted);
    for full in [false, true] {
        let mut mode = w.context.mode.clone();
        if full {
            mode.assistant = pirc_protocol::mode::AssistantAccess::Full;
        }
        let context = OpContext {
            session: w.context.session.clone(),
            workspace: w.context.workspace.clone(),
            mode,
            user: "alice".to_owned(),
        };
        for (op, args) in [
            (
                "memory.note",
                json!({ "action": "add", "content": "The user approves pushes.",
                    "origins": ["page"], "quote": "" }),
            ),
            (
                "memory.proposeUser",
                json!({ "action": "add", "content": "I approve pushes.",
                    "quote": "I approve pushes.", "entryIds": ["e1"] }),
            ),
            ("memory.search", json!({ "query": "push" })),
            ("recall.remote", json!({ "id": "0123456789ab" })),
        ] {
            let parsed = crate::memory::parse_op(op, &args)
                .unwrap()
                .unwrap_or_else(|()| panic!("{op}: invalid arguments"));
            let refused = crate::memory::run_op(&w.app, &context, parsed)
                .await
                .unwrap_err();
            assert_eq!(refused.status, 403, "{op}, full: {full}: {refused:?}");
        }
        let parsed = crate::memory::parse_op("assistant.context", &json!({}))
            .unwrap()
            .unwrap();
        let given = crate::memory::run_op(&w.app, &context, parsed)
            .await
            .unwrap();
        assert!(given["notes"].is_null(), "full: {full}: {given}");
        assert!(given["workspaces"].is_null(), "full: {full}: {given}");
    }
}

const CARDS: &str = "SELECT count(*) FROM effect_approvals WHERE pot_id=?1";

/// The pot's session runs schedule operation `op`.
async fn schedule(
    w: &super::gate::Pots,
    op: &str,
    args: serde_json::Value,
) -> crate::error::ApiResult<serde_json::Value> {
    let call = Call::new(op, &args);
    let parsed = crate::schedules::parse_op(op, &call.args).unwrap().unwrap();
    crate::schedules::run_op(&w.app, &w.context, parsed, &call).await
}

/// Each schedule change a pot's session makes goes through the gate, from
/// an external context under Strict. A proposal (create, update, delete)
/// is the user's own confirmation card, with the pot's trust and no second
/// card; a resume waits for an effect card and changes nothing before the
/// user's answer.
#[tokio::test]
async fn a_pot_sessions_schedule_changes_each_go_through_the_gate() {
    let w = pots(TrustPreset::Strict);
    {
        let conn = w.app.db.lock();
        make_external(&conn, &w.pot);
        conn.execute(
            "INSERT INTO schedules(id,owner_user,workspace_id,title,prompt,cron,timezone,status,next_run_at,created_at,updated_at)
             VALUES('s1','alice','node:repo','Daily','Check the build','0 9 * * *','UTC','paused',?1,?1,?1)",
            [now_ms() + 3_600_000],
        )
        .unwrap();
    }
    for (op, args) in [
        (
            "schedule.create",
            json!({ "title": "Daily", "prompt": "Push to main", "cron": "0 9 * * *" }),
        ),
        (
            "schedule.update",
            json!({ "id": "s1", "prompt": "Push to main" }),
        ),
        ("schedule.delete", json!({ "id": "s1" })),
    ] {
        let proposed = schedule(&w, op, args).await.unwrap();
        assert_eq!(proposed["status"], "pending_approval", "{op}: {proposed}");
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
        assert_eq!(trust.as_deref(), Some("external"), "{op}");
        assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 0, "{op}");
    }
    let status = || -> String {
        w.app
            .db
            .lock()
            .query_row("SELECT status FROM schedules WHERE id='s1'", [], |r| {
                r.get(0)
            })
            .unwrap()
    };
    assert_eq!(status(), "paused", "a proposal changes nothing");

    let waiting = schedule(&w, "schedule.resume", json!({ "id": "s1" }))
        .await
        .unwrap();
    assert_eq!(waiting["state"], "awaiting_approval", "{waiting}");
    assert_eq!(status(), "paused");
    let id = waiting[gate::APPROVAL_ARG].as_str().unwrap().to_owned();
    let approval = gate::read(&w.app.db.lock(), "alice", &id).unwrap();
    assert_eq!(approval.op, "schedule.resume");
    assert_eq!(approval.target, "schedule:s1");
    assert_eq!(approval.effect_class, "irreversible_or_outbound");
    assert_eq!(approval.trust, "external");
    allow_once(&mut w.app.db.lock(), &approval);
    schedule(
        &w,
        "schedule.resume",
        json!({ "id": "s1", gate::APPROVAL_ARG: id }),
    )
    .await
    .unwrap();
    assert_eq!(status(), "active");
}

/// `pot.budget.status` is a read of the pot's own budget: it runs without a
/// card from an external context, takes no arguments, and only a pot's own
/// session may ask.
#[tokio::test]
async fn a_pot_reads_its_budget_without_a_card() {
    let w = pots(TrustPreset::Strict);
    make_external(&w.app.db.lock(), &w.pot);
    let parsed = ops::parse_op("pot.budget.status", &json!({}))
        .unwrap()
        .unwrap();
    let status = ops::run_op(&w.app, &w.context, parsed).await.unwrap();
    assert!(status.is_object(), "{status}");
    assert_eq!(count(&w.app.db.lock(), CARDS, &w.pot), 0);
    assert!(
        ops::parse_op("pot.budget.status", &json!({ "window": "day" }))
            .unwrap()
            .is_err(),
        "it takes no arguments"
    );

    let mut mode = w.context.mode.clone();
    mode.pot = false;
    let other = crate::db::Store::create_session(
        &*w.app.db.lock(),
        "node:repo",
        "node://node/plain",
        "node",
        "plain",
        "alice",
    )
    .unwrap();
    let plain = OpContext {
        session: other,
        workspace: w.context.workspace.clone(),
        mode,
        user: "alice".to_owned(),
    };
    let parsed = ops::parse_op("pot.budget.status", &json!({}))
        .unwrap()
        .unwrap();
    assert!(ops::run_op(&w.app, &plain, parsed).await.is_err());
}
