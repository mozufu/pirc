//! A pot's own settings (plans/security.md, Steps 2–4): the pot changing its
//! review interval or its thinking level is a setting of its runtime, not a
//! change of its permissions. The pot's revision stays, so the user's pending
//! cards, time-limited grants and admitted instructions stay valid, and the
//! activity row of each change carries the origin and trust of the run that
//! made it. A change the user saves raises the revision.

use super::super::gate::{self, ApprovalState, Call};
use super::super::trust::{Trust, TrustPreset};
use super::super::{combination, ops};
use super::gate::{
    allow_for, attempt, card, decide, make_external, open_call, pots, settle, user_run,
};
use super::provenance::{misled_run, op, reset};
use super::*;
use pirc_protocol::effect::EffectClass;
use rusqlite::params;
use serde_json::json;

fn revision(conn: &rusqlite::Connection, pot: &str) -> i64 {
    read(conn, "alice", pot).unwrap().revision
}

/// The `(origin, trust)` of the pot's activity rows of `kind`, oldest first.
fn provenance_of(
    conn: &rusqlite::Connection,
    pot: &str,
    kind: &str,
) -> Vec<(Option<String>, Option<String>)> {
    conn.prepare(
        "SELECT origin,trust FROM pot_activity WHERE pot_id=?1 AND kind=?2 ORDER BY at,rowid",
    )
    .unwrap()
    .query_map(params![pot, kind], |r| Ok((r.get(0)?, r.get(1)?)))
    .unwrap()
    .collect::<Result<_, _>>()
    .unwrap()
}

fn some(origin: &str, trust: &str) -> (Option<String>, Option<String>) {
    (Some(origin.to_owned()), Some(trust.to_owned()))
}

/// The user's settings update, at the revision the pot has now.
fn user_saves(conn: &mut rusqlite::Connection, pot: &str) {
    let current = read(conn, "alice", pot).unwrap();
    let mut profile = current.input.profile;
    profile.personality = "Calm, exact and brief.".into();
    update(
        conn,
        "alice",
        pot,
        PotPatch {
            revision: current.revision,
            profile: Some(profile),
            ..Default::default()
        },
    )
    .unwrap();
}

/// `max` is a thinking level of a pot as it is of a session: the pot may
/// choose it while its thinking is automatic, the user may save it, and a
/// model approval may name it.
#[tokio::test]
async fn a_pot_stores_the_max_thinking_level() {
    let w = pots(TrustPreset::Strict);
    let stored = |conn: &rusqlite::Connection| -> String {
        conn.query_row(
            "SELECT thinking FROM pot_runtime WHERE pot_id=?1",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap()
    };
    // Every level is taken, whichever the main model offers: a later wake
    // may run on a fallback model, and a request uses its nearest level.
    for level in ["off", "minimal", "low", "medium", "high", "xhigh"] {
        let chosen = op(
            &w,
            "pot.thinking.set",
            json!({ "level": level, "reason": "a task" }),
        )
        .await;
        assert_eq!(chosen["level"], level);
        assert_eq!(stored(&w.app.db.lock()), level);
    }
    let chosen = op(
        &w,
        "pot.thinking.set",
        json!({ "level": "max", "reason": "the hardest task" }),
    )
    .await;
    assert_eq!(chosen["level"], "max");
    assert_eq!(stored(&w.app.db.lock()), "max");

    // The user saves the pot with another level, then with `max`.
    let mut conn = w.app.db.lock();
    for level in ["xhigh", "max"] {
        let current = read(&conn, "alice", &w.pot).unwrap();
        let mut models = current.input.models;
        models.thinking = level.into();
        update(
            &mut conn,
            "alice",
            &w.pot,
            PotPatch {
                revision: current.revision,
                models: Some(models),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(stored(&conn), level);
        assert_eq!(
            read(&conn, "alice", &w.pot).unwrap().input.models.thinking,
            level
        );
    }
    let mut ask = super::super::approvals::NewApproval {
        work_title: "Hard work".into(),
        workspace_id: "node:repo".into(),
        instruction: "Think hard.".into(),
        provider: "oauth:openai-codex".into(),
        model: "claude-opus-5".into(),
        thinking: Some("max".into()),
        reason: "It needs it".into(),
        estimate_micros: 1,
        remaining_micros: None,
    };
    let approval = super::super::approvals::request(&conn, "alice", &w.pot, ask.clone()).unwrap();
    assert_eq!(approval.thinking.as_deref(), Some("max"));
    ask.thinking = Some("beyond".into());
    assert!(super::super::approvals::request(&conn, "alice", &w.pot, ask).is_err());
}

/// A pending card and a time-limited grant of the user stay valid when the pot
/// changes its own autonomy review or thinking level, and end when the user
/// saves the pot's settings.
#[tokio::test]
async fn a_pots_own_settings_keep_the_users_cards_and_grants_until_the_user_saves() {
    let w = pots(TrustPreset::Strict);
    make_external(&w.app.db.lock(), &w.pot);
    let target = "workspace:node:repo";
    let (pending, covered) = {
        let mut conn = w.app.db.lock();
        // A grant for the same kind of call toward the workspace.
        let first = Call::new("pot.work.open", &open_call("First"));
        let approval = card(decide(
            &conn,
            &w.pot,
            &attempt(&first, EffectClass::ReversibleEffect, target),
        ));
        allow_for(&mut conn, &approval, gate::GRANT_DURATIONS_S[2]);
        // A card still waiting for the user's answer.
        let push = Call::new(
            "pot.message.send",
            &json!({ "toPot": w.other, "body": "Hi" }),
        );
        let pending = card(decide(
            &conn,
            &w.pot,
            &attempt(&push, EffectClass::IrreversibleOrOutbound, "pot:other"),
        ));
        (pending, first)
    };
    let covered_by_grant = |conn: &rusqlite::Connection| {
        matches!(
            decide(
                conn,
                &w.pot,
                &attempt(&covered, EffectClass::ReversibleEffect, target),
            ),
            super::super::effects::Decision::Allowed(_)
        )
    };
    let state = |conn: &rusqlite::Connection| gate::read(conn, "alice", &pending.id).unwrap().state;
    assert!(covered_by_grant(&w.app.db.lock()));
    assert_eq!(state(&w.app.db.lock()), ApprovalState::Pending);
    let before = revision(&w.app.db.lock(), &w.pot);
    // The user confirmed the pot's capability combination, so it may keep
    // its reviews on.
    combination::record(&w.app.db.lock(), &w.pot, before, true).unwrap();

    let on = op(
        &w,
        "pot.autonomy.set",
        json!({ "intervalS": 7200, "reason": "a deadline" }),
    )
    .await;
    assert_eq!(on["intervalS"], 7200);
    let thinking = op(
        &w,
        "pot.thinking.set",
        json!({ "level": "high", "reason": "hard work" }),
    )
    .await;
    assert_eq!(thinking["level"], "high");
    let off = op(
        &w,
        "pot.autonomy.set",
        json!({ "intervalS": null, "reason": "quiet" }),
    )
    .await;
    assert!(off["intervalS"].is_null());

    assert_eq!(revision(&w.app.db.lock(), &w.pot), before);
    assert_eq!(state(&w.app.db.lock()), ApprovalState::Pending);
    assert!(covered_by_grant(&w.app.db.lock()));
    let level: String = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT thinking FROM pot_runtime WHERE pot_id=?1",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(level, "high");

    // The user saves the pot's settings: the revision moves and both end.
    user_saves(&mut w.app.db.lock(), &w.pot);
    assert_eq!(revision(&w.app.db.lock(), &w.pot), before + 1);
    assert_eq!(state(&w.app.db.lock()), ApprovalState::Expired);
    assert!(!covered_by_grant(&w.app.db.lock()));
}

/// The pot's change of its own settings does not spend or ask for an approval,
/// from any context; its activity row shows the origin and trust of the run.
#[tokio::test]
async fn the_activity_of_a_pots_own_change_shows_the_origin_and_trust_of_its_run() {
    let w = pots(TrustPreset::Strict);
    let revision_now = revision(&w.app.db.lock(), &w.pot);
    combination::record(&w.app.db.lock(), &w.pot, revision_now, true).unwrap();
    let change = |interval: i64, level: &'static str, note: &'static str| {
        let w = &w;
        async move {
            op(
                w,
                "pot.autonomy.set",
                json!({ "intervalS": interval, "reason": note }),
            )
            .await;
            op(
                w,
                "pot.thinking.set",
                json!({ "level": level, "reason": note }),
            )
            .await;
            op(
                w,
                "pot.reminder.create",
                json!({ "at": crate::util::now_ms() + 60_000, "note": note }),
            )
            .await;
        }
    };

    // A run the user started: clean.
    user_run(&w.app.db.lock(), &w.pot);
    change(7200, "low", "user run").await;
    settle(&w.app.db.lock(), &w.pot);

    // A run woken by outside content: external, and the settings apply all
    // the same without a card.
    misled_run(&w.app.db.lock(), &w.pot);
    change(3600, "xhigh", "event run").await;

    let conn = w.app.db.lock();
    for kind in ["autonomy_changed", "thinking_adjust", "reminder_set"] {
        assert_eq!(
            provenance_of(&conn, &w.pot, kind),
            vec![some("user", "clean"), some("event", "external")],
            "{kind}"
        );
    }
    let (interval, level): (Option<i64>, String) = conn
        .query_row(
            "SELECT autonomy_interval_s,thinking FROM pot_runtime WHERE pot_id=?1",
            [&w.pot],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((interval, level.as_str()), (Some(3600), "xhigh"));
    let cards: i64 = conn
        .query_row(
            "SELECT count(*) FROM effect_approvals WHERE pot_id=?1",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(cards, 0, "a pot's own setting asks for no approval");
    assert_eq!(revision(&conn, &w.pot), revision_now);
    // The context stays as the run left it.
    assert_eq!(
        super::super::trust::effective(&conn, "alice", &w.pot)
            .unwrap()
            .0,
        Trust::External
    );
}

/// Turning reviews on needs the user's confirmed combination whatever the
/// pot's trust; the pot's revision stays whether the call goes through or is
/// refused.
#[tokio::test]
async fn a_pot_turns_its_reviews_on_only_with_the_confirmed_combination_at_any_trust() {
    let w = pots(TrustPreset::Strict);
    let mut permissions = read(&w.app.db.lock(), "alice", &w.pot)
        .unwrap()
        .input
        .permissions;
    permissions.observe.clear();
    let mut patch = PotPatch {
        revision: revision(&w.app.db.lock(), &w.pot),
        permissions: Some(permissions),
        autonomy: Some(Autonomy { interval_s: None }),
        ..Default::default()
    };
    patch.confirm_combination = false;
    update(&mut w.app.db.lock(), "alice", &w.pot, patch).unwrap();
    let before = revision(&w.app.db.lock(), &w.pot);

    for external in [false, true] {
        if external {
            settle(&w.app.db.lock(), &w.pot);
            misled_run(&w.app.db.lock(), &w.pot);
        } else {
            user_run(&w.app.db.lock(), &w.pot);
        }
        let parsed = ops::parse_op(
            "pot.autonomy.set",
            &json!({ "intervalS": 7200, "reason": "a deadline" }),
        )
        .unwrap()
        .unwrap();
        let refused = ops::run_op(&w.app, &w.context, parsed).await.unwrap_err();
        assert_eq!(
            refused.code, "combination_unconfirmed",
            "external: {external}"
        );
        assert_eq!(revision(&w.app.db.lock(), &w.pot), before);
    }
    let interval: Option<i64> = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT autonomy_interval_s FROM pot_runtime WHERE pot_id=?1",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(interval, None);
    assert!(provenance_of(&w.app.db.lock(), &w.pot, "autonomy_changed").is_empty());

    // Once the user confirms, the pot may turn them on, still without a new
    // revision.
    combination::record(&w.app.db.lock(), &w.pot, before, true).unwrap();
    let on = op(
        &w,
        "pot.autonomy.set",
        json!({ "intervalS": 7200, "reason": "a deadline" }),
    )
    .await;
    assert_eq!(on["intervalS"], 7200);
    assert_eq!(revision(&w.app.db.lock(), &w.pot), before);
    assert_eq!(
        provenance_of(&w.app.db.lock(), &w.pot, "autonomy_changed"),
        vec![some("event", "external")]
    );
}

/// The next review wake of the pot, made due: its input trust.
fn review_trust_now(conn: &rusqlite::Connection, pot: &str) -> String {
    conn.execute(
        "UPDATE pot_wakes SET state='settled' WHERE pot_id=?1 AND source='review'",
        [pot],
    )
    .unwrap();
    conn.execute(
        "UPDATE pot_runtime SET last_engaged_at=?2,next_review_at=?2 WHERE pot_id=?1",
        params![pot, crate::util::now_ms() - 10_000_000_000],
    )
    .unwrap();
    assert_eq!(
        super::super::autonomy::sweep(conn).unwrap(),
        vec![("alice".to_owned(), pot.to_owned())]
    );
    conn.query_row(
        "SELECT input_trust FROM pot_wakes WHERE pot_id=?1 AND source='review'
         ORDER BY rowid DESC LIMIT 1",
        [pot],
        |r| r.get(0),
    )
    .unwrap()
}

fn setting_trust(conn: &rusqlite::Connection, pot: &str) -> (String, String) {
    conn.query_row(
        "SELECT autonomy_trust,thinking_trust FROM pot_runtime WHERE pot_id=?1",
        [pot],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .unwrap()
}

/// The trust of the run that set the review interval stays with it: after
/// the user resets the context, a review is not clean while an interval an
/// external run set is in force, and it is again once the user saves it.
#[tokio::test]
async fn an_externally_set_interval_keeps_the_next_review_external_until_the_user_saves_it() {
    let w = pots(TrustPreset::Strict);
    let revision_now = revision(&w.app.db.lock(), &w.pot);
    combination::record(&w.app.db.lock(), &w.pot, revision_now, true).unwrap();
    assert_eq!(
        setting_trust(&w.app.db.lock(), &w.pot),
        ("clean".to_owned(), "clean".to_owned()),
        "a pot made by the user has its settings from the user"
    );

    // A clean run sets the interval: a review in a clean context is clean.
    user_run(&w.app.db.lock(), &w.pot);
    op(
        &w,
        "pot.autonomy.set",
        json!({ "intervalS": 7200, "reason": "steady" }),
    )
    .await;
    assert_eq!(setting_trust(&w.app.db.lock(), &w.pot).0, "clean");
    reset(&w);
    assert_eq!(review_trust_now(&w.app.db.lock(), &w.pot), "clean");
    w.app
        .db
        .lock()
        .execute("DELETE FROM pot_wakes WHERE source='review'", [])
        .unwrap();

    // A run that read outside content sets it.
    misled_run(&w.app.db.lock(), &w.pot);
    op(
        &w,
        "pot.autonomy.set",
        json!({ "intervalS": 3600, "reason": "urgent" }),
    )
    .await;
    assert_eq!(
        setting_trust(&w.app.db.lock(), &w.pot),
        ("external".to_owned(), "clean".to_owned())
    );
    // The user resets the pot's trust: the context is clean, the setting is
    // not, and the review says so.
    reset(&w);
    assert_eq!(
        super::super::trust::context(&w.app.db.lock(), &w.pot)
            .unwrap()
            .trust,
        Trust::Clean
    );
    assert_eq!(review_trust_now(&w.app.db.lock(), &w.pot), "external");
    assert_eq!(review_trust_now(&w.app.db.lock(), &w.pot), "external");

    // The user saves something else of the pot: the interval is not theirs.
    user_saves(&mut w.app.db.lock(), &w.pot);
    assert_eq!(setting_trust(&w.app.db.lock(), &w.pot).0, "external");
    // The user saves the autonomy section, the same interval again.
    {
        let mut conn = w.app.db.lock();
        let current = read(&conn, "alice", &w.pot).unwrap();
        update(
            &mut conn,
            "alice",
            &w.pot,
            PotPatch {
                revision: current.revision,
                autonomy: Some(current.input.autonomy),
                ..Default::default()
            },
        )
        .unwrap();
    }
    assert_eq!(setting_trust(&w.app.db.lock(), &w.pot).0, "clean");
    assert_eq!(review_trust_now(&w.app.db.lock(), &w.pot), "clean");
}

/// The thinking level a pot chose keeps the trust of its run the same way,
/// and the user saving the models section records it clean.
#[tokio::test]
async fn an_externally_chosen_thinking_level_keeps_reviews_external_until_the_user_saves_it() {
    let w = pots(TrustPreset::Strict);
    misled_run(&w.app.db.lock(), &w.pot);
    op(
        &w,
        "pot.thinking.set",
        json!({ "level": "xhigh", "reason": "a hard issue" }),
    )
    .await;
    assert_eq!(
        setting_trust(&w.app.db.lock(), &w.pot),
        ("clean".to_owned(), "external".to_owned())
    );
    reset(&w);
    assert_eq!(review_trust_now(&w.app.db.lock(), &w.pot), "external");
    {
        let mut conn = w.app.db.lock();
        let current = read(&conn, "alice", &w.pot).unwrap();
        update(
            &mut conn,
            "alice",
            &w.pot,
            PotPatch {
                revision: current.revision,
                models: Some(current.input.models),
                ..Default::default()
            },
        )
        .unwrap();
    }
    assert_eq!(setting_trust(&w.app.db.lock(), &w.pot).1, "clean");
    assert_eq!(review_trust_now(&w.app.db.lock(), &w.pot), "clean");
}
