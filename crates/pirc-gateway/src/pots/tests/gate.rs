//! The gate (plans/security.md, Step 3): the preset table decided at the
//! point of effect, and the approvals and grants its cards make.

use super::super::effects::{self, Decision, Effect};
use super::super::gate::{self, Answer, ApprovalState, Attempt, Call, Scope};
use super::super::threads;
use super::super::trust::{self, Trust, TrustPreset};
use super::super::{ops, runtime};
use super::*;
use crate::agent_ops::OpContext;
use crate::app::AppState;
use pirc_protocol::effect::EffectClass;
use rusqlite::{Connection, params};
use serde_json::{Value, json};

/// Two pots of alice that may message each other; `pot` has `preset` and
/// a session in the `pot` mode.
pub(super) struct Pots {
    pub app: AppState,
    _dir: tempfile::TempDir,
    pub fake: std::sync::Arc<super::work::Fake>,
    pub pot: String,
    pub other: String,
    pub context: OpContext,
}

pub(super) fn pots(preset: TrustPreset) -> Pots {
    let (app, dir, fake) = super::work::setup_for_dispatch();
    let mut conn = app.db.lock();
    let mut other = input("Other");
    other.permissions.dm.send = DmRule::All;
    other.permissions.dm.receive = DmRule::All;
    let other = create(&mut conn, "alice", other).unwrap().id;
    let mut tester = input("Tester");
    tester.permissions.dm.send = DmRule::All;
    tester.permissions.dm.receive = DmRule::All;
    tester.trust.preset = preset;
    let pot = create(&mut conn, "alice", tester).unwrap().id;
    let session = conn
        .create_session("node:repo", "node://node/pot", "node", "pot", "alice")
        .unwrap();
    conn.execute(
        "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
        params![session.id, pot],
    )
    .unwrap();
    let mut mode = pirc_protocol::mode::default_work();
    mode.pot = true;
    let context = OpContext {
        session,
        workspace: conn.get_workspace("node:repo").unwrap(),
        mode,
        user: "alice".to_owned(),
    };
    drop(conn);
    Pots {
        app,
        _dir: dir,
        fake,
        pot,
        other,
        context,
    }
}

/// The user writes to the pot and the wake is delivered: a clean run.
pub(super) fn user_run(conn: &Connection, pot: &str) -> String {
    let direct = threads::direct(conn, "alice", pot).unwrap();
    threads::post_user(
        conn,
        "alice",
        &direct.id,
        "Please handle it.",
        vec![],
        false,
        "UTC",
    )
    .unwrap();
    runtime::claim_next(conn, "alice", pot, "UTC")
        .unwrap()
        .expect("the user's wake is delivered")
}

/// The run in flight ends.
pub(super) fn settle(conn: &Connection, pot: &str) {
    conn.execute(
        "UPDATE pot_wakes SET state='settled' WHERE pot_id=?1 AND state IN ('delivering','delivered')",
        [pot],
    )
    .unwrap();
}

pub(super) fn make_external(conn: &Connection, pot: &str) {
    trust::admit(
        conn,
        "alice",
        pot,
        Trust::External,
        &crate::pots::activity_text::Text::OutsideEvent {},
    )
    .unwrap();
}

/// Work of `pot` in `session`, at `trust`; its id is `w-<session>`.
pub(super) fn pot_work(conn: &Connection, pot: &str, session: &str, trust: Trust) {
    conn.execute(
        "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,
           created_at,updated_at,trust)
         VALUES('w-'||?2,'alice',?1,?2,'node:repo','Fix','p','m',0,0,?3)",
        params![pot, session, trust.as_str()],
    )
    .unwrap();
}

pub(super) fn attempt<'a>(call: &'a Call, class: EffectClass, target: &str) -> Attempt<'a> {
    Attempt {
        call,
        class,
        target: target.to_owned(),
        scope: Scope::Pot,
        own_card: false,
        reason: None,
    }
}

const INTERNAL: Effect<'static> = Effect::Internal { what: "test" };

pub(super) fn decide(conn: &Connection, pot: &str, attempt: &Attempt) -> Decision {
    effects::decide_attempt(conn, "alice", pot, &INTERNAL, attempt).unwrap()
}

pub(super) fn card(decision: Decision) -> gate::EffectApproval {
    match decision {
        Decision::AwaitingApproval(approval) => *approval,
        other => panic!("expected a card, got {other:?}"),
    }
}

pub(super) fn refused(decision: Decision) -> &'static str {
    match decision {
        Decision::Refused(error) => error.code,
        other => panic!("expected a refusal, got {other:?}"),
    }
}

fn allowed(decision: &Decision) -> bool {
    matches!(decision, Decision::Allowed(_))
}

pub(super) fn allow_once(
    conn: &mut Connection,
    approval: &gate::EffectApproval,
) -> gate::EffectApproval {
    gate::answer(
        conn,
        "alice",
        &approval.id,
        Answer {
            answer: gate::Decision::AllowOnce,
            reason: None,
            duration_s: None,
            args_digest: Some(approval.args_digest.clone()),
        },
    )
    .unwrap()
}

pub(super) fn allow_for(conn: &mut Connection, approval: &gate::EffectApproval, seconds: i64) {
    gate::answer(
        conn,
        "alice",
        &approval.id,
        Answer {
            answer: gate::Decision::AllowFor,
            reason: None,
            duration_s: Some(seconds),
            args_digest: Some(approval.args_digest.clone()),
        },
    )
    .unwrap();
}

pub(super) fn count(conn: &Connection, sql: &str, pot: &str) -> i64 {
    conn.query_row(sql, [pot], |r| r.get(0)).unwrap()
}

pub(super) fn open_call(title: &str) -> Value {
    json!({ "workspaceId": "node:repo", "title": title, "instruction": "Make it green." })
}

/// Every preset, trust level and effect class, decided through
/// `decide_attempt`: `true` runs, `false` makes a card.
#[test]
fn the_preset_table_is_applied_at_the_point_of_effect() {
    use EffectClass::*;
    // (class, runs when clean, runs when external), per preset.
    type Row = (EffectClass, bool, bool);
    let table: [(TrustPreset, [Row; 5]); 3] = [
        (
            TrustPreset::Strict,
            [
                (Read, true, true),
                (Internal, true, true),
                (ReversibleEffect, true, false),
                (IrreversibleOrOutbound, true, false),
                (RawPageAccess, false, false),
            ],
        ),
        (
            TrustPreset::Standard,
            [
                (Read, true, true),
                (Internal, true, true),
                (ReversibleEffect, true, true),
                (IrreversibleOrOutbound, true, false),
                (RawPageAccess, false, false),
            ],
        ),
        (
            TrustPreset::Trusted,
            [
                (Read, true, true),
                (Internal, true, true),
                (ReversibleEffect, true, true),
                (IrreversibleOrOutbound, true, true),
                (RawPageAccess, false, false),
            ],
        ),
    ];
    for (preset, rows) in table {
        let w = pots(preset);
        let conn = w.app.db.lock();
        user_run(&conn, &w.pot);
        for (trust, column) in [(Trust::Clean, 1), (Trust::External, 2)] {
            if trust == Trust::External {
                make_external(&conn, &w.pot);
            }
            for row in rows {
                let (class, clean, external) = row;
                let runs = if column == 1 { clean } else { external };
                let call = Call::new(
                    "test.op",
                    &json!({ "class": class.as_str(), "trust": trust }),
                );
                let decision = decide(&conn, &w.pot, &attempt(&call, class, "pot:test"));
                let cell = format!("{preset:?} {trust:?} {class:?}");
                assert_eq!(allowed(&decision), runs, "{cell}");
                if !runs {
                    let approval = card(decision);
                    assert_eq!(approval.state, ApprovalState::Pending, "{cell}");
                    assert_eq!(approval.effect_class, class.as_str(), "{cell}");
                    assert_eq!(approval.trust, trust.as_str(), "{cell}");
                    assert_eq!(approval.origin, "user", "{cell}");
                }
            }
        }
    }
}

#[test]
fn a_missing_permission_is_a_refusal_never_a_card() {
    let w = pots(TrustPreset::Strict);
    let conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let call = Call::new("pot.work.open", &json!({ "workspaceId": "node:elsewhere" }));
    let decision = effects::decide_attempt(
        &conn,
        "alice",
        &w.pot,
        &Effect::OpenWork {
            workspace_id: "node:elsewhere",
            event_id: None,
        },
        &attempt(
            &call,
            EffectClass::IrreversibleOrOutbound,
            "workspace:node:elsewhere",
        ),
    )
    .unwrap();
    assert!(matches!(decision, Decision::Refused(_)));
    assert_eq!(
        count(
            &conn,
            "SELECT count(*) FROM effect_approvals WHERE pot_id=?1",
            &w.pot
        ),
        0
    );
    assert_eq!(
        count(
            &conn,
            "SELECT count(*) FROM pot_activity WHERE pot_id=?1 AND kind='refused'",
            &w.pot
        ),
        1
    );
}

#[test]
fn an_approval_binds_the_exact_call_and_is_used_once() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let args = open_call("Fix CI");
    let call = Call::new("pot.work.open", &args);
    let target = "workspace:node:repo";
    let class = EffectClass::ReversibleEffect;
    let approval = card(decide(&conn, &w.pot, &attempt(&call, class, target)));
    assert_eq!(approval.args_digest, call.digest());
    assert_eq!(approval.trust, "external");
    // The same call while it is pending asks on the same card.
    let again = card(decide(&conn, &w.pot, &attempt(&call, class, target)));
    assert_eq!(again.id, approval.id);

    // An allow must echo the arguments the user reviewed.
    for digest in [None, Some("0".repeat(64))] {
        let error = gate::answer(
            &mut conn,
            "alice",
            &approval.id,
            Answer {
                answer: gate::Decision::AllowOnce,
                reason: None,
                duration_s: None,
                args_digest: digest,
            },
        )
        .unwrap_err();
        assert_eq!(error.code, "approval_review_required");
    }
    let answered = allow_once(&mut conn, &approval);
    assert_eq!(answered.state, ApprovalState::AllowedOnce);
    // The answer wakes the pot at the trust the call was made at.
    let (source, input): (String, String) = conn
        .query_row(
            "SELECT source,input_trust FROM pot_wakes WHERE pot_id=?1 ORDER BY rowid DESC LIMIT 1",
            [&w.pot],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((source.as_str(), input.as_str()), ("approval", "external"));

    let named = |mut args: Value| {
        args[gate::APPROVAL_ARG] = json!(approval.id);
        args
    };
    // Presenting the approval strips it before the arguments are bound.
    let exact = Call::new("pot.work.open", &named(args.clone()));
    assert_eq!(exact.digest(), call.digest());
    assert_eq!(exact.approval_id.as_deref(), Some(approval.id.as_str()));

    let mut other_args = args.clone();
    other_args["title"] = json!("Fix CI and push");
    let mutations = [
        (
            Call::new("pot.work.open", &named(other_args)),
            class,
            target,
        ),
        (
            Call::new("pot.work.send", &named(args.clone())),
            class,
            target,
        ),
        (exact.clone(), class, "workspace:node:other"),
        (exact.clone(), EffectClass::IrreversibleOrOutbound, target),
    ];
    for (mutated, class, target) in &mutations {
        let decision = decide(&conn, &w.pot, &attempt(mutated, *class, target));
        assert_eq!(
            refused(decision),
            "approval_mismatch",
            "{mutated:?} {class:?} {target}"
        );
    }
    assert_eq!(
        gate::read(&conn, "alice", &approval.id).unwrap().state,
        ApprovalState::AllowedOnce
    );
    assert!(allowed(&decide(
        &conn,
        &w.pot,
        &attempt(&exact, class, target)
    )));
    assert_eq!(
        gate::read(&conn, "alice", &approval.id).unwrap().state,
        ApprovalState::Used
    );
    // Used up: naming it again is refused, and the same call asks anew.
    assert_eq!(
        refused(decide(&conn, &w.pot, &attempt(&exact, class, target))),
        "approval_unavailable"
    );
    let next = card(decide(&conn, &w.pot, &attempt(&call, class, target)));
    assert_ne!(next.id, approval.id);
    // A refusal names what it was decided at.
    let refusals: Vec<(Option<String>, Option<String>)> = conn
        .prepare("SELECT origin,trust FROM pot_activity WHERE pot_id=?1 AND kind='refused'")
        .unwrap()
        .query_map([&w.pot], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(refusals.len(), 5);
    assert!(
        refusals
            .iter()
            .all(|(origin, trust)| origin.as_deref() == Some("unknown")
                && trust.as_deref() == Some("external"))
    );
}

#[test]
fn an_allowed_call_made_again_uses_its_approval_without_naming_it() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let call = Call::new("pot.work.open", &open_call("Fix CI"));
    let class = EffectClass::ReversibleEffect;
    let approval = card(decide(
        &conn,
        &w.pot,
        &attempt(&call, class, "workspace:node:repo"),
    ));
    allow_once(&mut conn, &approval);
    assert!(allowed(&decide(
        &conn,
        &w.pot,
        &attempt(&call, class, "workspace:node:repo")
    )));
    card(decide(
        &conn,
        &w.pot,
        &attempt(&call, class, "workspace:node:repo"),
    ));
}

#[test]
fn approvals_end_after_a_day_or_when_the_pot_changes() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let class = EffectClass::ReversibleEffect;
    let target = "workspace:node:repo";
    let named = |approval: &gate::EffectApproval, title: &str| {
        let mut args = open_call(title);
        args[gate::APPROVAL_ARG] = json!(approval.id);
        Call::new("pot.work.open", &args)
    };

    // 24 hours after it was made, an allowed approval no longer covers.
    let old = card(decide(
        &conn,
        &w.pot,
        &attempt(
            &Call::new("pot.work.open", &open_call("Old")),
            class,
            target,
        ),
    ));
    allow_once(&mut conn, &old);
    conn.execute(
        "UPDATE effect_approvals SET created_at=created_at-86400001 WHERE id=?1",
        [&old.id],
    )
    .unwrap();
    assert_eq!(
        gate::read(&conn, "alice", &old.id).unwrap().state,
        ApprovalState::Expired
    );
    assert_eq!(
        refused(decide(
            &conn,
            &w.pot,
            &attempt(&named(&old, "Old"), class, target)
        )),
        "approval_expired"
    );
    // A pending one can no longer be answered.
    let stale = card(decide(
        &conn,
        &w.pot,
        &attempt(
            &Call::new("pot.work.open", &open_call("Stale")),
            class,
            target,
        ),
    ));
    conn.execute(
        "UPDATE effect_approvals SET created_at=created_at-86400001 WHERE id=?1",
        [&stale.id],
    )
    .unwrap();
    let error = gate::answer(
        &mut conn,
        "alice",
        &stale.id,
        Answer {
            answer: gate::Decision::Deny,
            reason: None,
            duration_s: None,
            args_digest: None,
        },
    )
    .unwrap_err();
    assert_eq!(error.code, "approval_expired");

    // Any change to the pot's settings ends it too.
    let current = card(decide(
        &conn,
        &w.pot,
        &attempt(
            &Call::new("pot.work.open", &open_call("Now")),
            class,
            target,
        ),
    ));
    allow_once(&mut conn, &current);
    let revision = super::super::store::read(&conn, "alice", &w.pot)
        .unwrap()
        .revision;
    let patch: PotPatch = serde_json::from_value(json!({
        "revision": revision,
        "trust": { "preset": "strict", "outboundAllowlist": ["https://docs.example.com/"] },
    }))
    .unwrap();
    let pot = update(&mut conn, "alice", &w.pot, patch).unwrap();
    assert_eq!(pot.revision, revision + 1);
    assert_eq!(
        pot.input.trust.outbound_allowlist,
        vec!["https://docs.example.com/".to_owned()]
    );
    assert_eq!(
        gate::read(&conn, "alice", &current.id).unwrap().state,
        ApprovalState::Expired
    );
    assert_eq!(
        refused(decide(
            &conn,
            &w.pot,
            &attempt(&named(&current, "Now"), class, target)
        )),
        "approval_expired"
    );
}

#[test]
fn a_grant_covers_the_same_kind_of_call_toward_the_same_target_until_it_ends() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let class = EffectClass::ReversibleEffect;
    let target = "workspace:node:repo";
    let first = Call::new("pot.work.open", &open_call("First"));
    let second = Call::new("pot.work.open", &open_call("Second"));
    let approval = card(decide(&conn, &w.pot, &attempt(&first, class, target)));
    // Only the listed durations.
    let error = gate::answer(
        &mut conn,
        "alice",
        &approval.id,
        Answer {
            answer: gate::Decision::AllowFor,
            reason: None,
            duration_s: Some(60),
            args_digest: Some(approval.args_digest.clone()),
        },
    )
    .unwrap_err();
    assert_eq!(error.code, "invalid_input");
    allow_for(&mut conn, &approval, gate::GRANT_DURATIONS_S[0]);
    let granted = gate::read(&conn, "alice", &approval.id).unwrap();
    assert_eq!(granted.state, ApprovalState::AllowedFor);
    let grant = granted.grant.expect("the answer made a grant");
    assert!(grant.active);
    assert_eq!(grant.scope_kind, "pot");

    assert!(allowed(&decide(
        &conn,
        &w.pot,
        &attempt(&first, class, target)
    )));
    assert!(allowed(&decide(
        &conn,
        &w.pot,
        &attempt(&second, class, target)
    )));
    assert!(allowed(&decide(
        &conn,
        &w.pot,
        &attempt(&second, class, target)
    )));
    // Another target, or another class, is not covered.
    card(decide(
        &conn,
        &w.pot,
        &attempt(&second, class, "workspace:node:other"),
    ));
    card(decide(
        &conn,
        &w.pot,
        &attempt(&second, EffectClass::IrreversibleOrOutbound, target),
    ));
    // Nor after it expires.
    conn.execute(
        // `created_at` moves back too: the table requires expires_at>created_at,
        // and a fast run creates the grant in the same millisecond.
        "UPDATE effect_grants SET created_at=?2-1, expires_at=?2 WHERE id=?1",
        params![grant.id, crate::util::now_ms() - 1],
    )
    .unwrap();
    card(decide(&conn, &w.pot, &attempt(&second, class, target)));

    // A grant ends with the pot's revision.
    let third = Call::new("pot.work.open", &open_call("Third"));
    let approval = card(decide(&conn, &w.pot, &attempt(&third, class, target)));
    allow_for(&mut conn, &approval, gate::GRANT_DURATIONS_S[2]);
    assert!(allowed(&decide(
        &conn,
        &w.pot,
        &attempt(&second, class, target)
    )));
    let revision = super::super::store::read(&conn, "alice", &w.pot)
        .unwrap()
        .revision;
    let patch: PotPatch = serde_json::from_value(json!({
        "revision": revision, "trust": { "preset": "strict" },
    }))
    .unwrap();
    update(&mut conn, "alice", &w.pot, patch).unwrap();
    card(decide(&conn, &w.pot, &attempt(&second, class, target)));
}

/// A work session's tool calls reach the gate from the Node's tool path
/// (step 3, part 2); a grant answered for one session covers only it.
#[test]
fn a_grant_is_bound_to_the_session_the_call_came_from() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    for session in ["work-1", "work-2"] {
        pot_work(&conn, &w.pot, session, Trust::External);
    }
    let class = EffectClass::IrreversibleOrOutbound;
    let target = "git:origin";
    let from = |scope: Scope, call: &Call| {
        let attempt = Attempt {
            scope,
            ..attempt(call, class, target)
        };
        decide(&conn, &w.pot, &attempt)
    };
    let push = Call::new("git_push", &json!({ "remote": "origin", "ref": "main" }));
    let approval = card(from(Scope::WorkSession("work-1".into()), &push));
    assert_eq!(approval.session_id.as_deref(), Some("work-1"));
    allow_for(&mut conn, &approval, gate::GRANT_DURATIONS_S[1]);
    let grant = gate::read(&conn, "alice", &approval.id)
        .unwrap()
        .grant
        .unwrap();
    assert_eq!(
        (grant.scope_kind.as_str(), grant.scope_id.as_str()),
        ("work_session", "work-1")
    );
    let from = |scope: Scope, call: &Call| {
        let attempt = Attempt {
            scope,
            ..attempt(call, class, target)
        };
        decide(&conn, &w.pot, &attempt)
    };
    let other = Call::new("git_push", &json!({ "remote": "origin", "ref": "fix" }));
    assert!(allowed(&from(Scope::WorkSession("work-1".into()), &other)));
    card(from(Scope::WorkSession("work-2".into()), &other));
    card(from(Scope::Pot, &other));
}

#[test]
fn a_denial_with_a_reason_is_told_to_the_pot_and_ends_the_card() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    let call = Call::new("pot.work.open", &open_call("Fix CI"));
    let class = EffectClass::ReversibleEffect;
    let approval = card(decide(
        &conn,
        &w.pot,
        &attempt(&call, class, "workspace:node:repo"),
    ));
    let error = gate::answer(
        &mut conn,
        "alice",
        &approval.id,
        Answer {
            answer: gate::Decision::AllowOnce,
            reason: Some("ok".into()),
            duration_s: None,
            args_digest: Some(approval.args_digest.clone()),
        },
    )
    .unwrap_err();
    assert_eq!(error.code, "invalid_input");
    let denied = gate::answer(
        &mut conn,
        "alice",
        &approval.id,
        Answer {
            answer: gate::Decision::Deny,
            reason: Some("Not on a Friday".into()),
            duration_s: None,
            args_digest: None,
        },
    )
    .unwrap();
    assert_eq!(denied.state, ApprovalState::Denied);
    let direct = threads::direct(&conn, "alice", &w.pot).unwrap();
    let said = threads::messages(&conn, "alice", &direct.id, None).unwrap();
    assert!(
        said.iter()
            .any(|m| m.author_kind == "system" && m.body.contains("Not on a Friday"))
    );
    let mut named = open_call("Fix CI");
    named[gate::APPROVAL_ARG] = json!(approval.id);
    let named = Call::new("pot.work.open", &named);
    assert_eq!(
        refused(decide(
            &conn,
            &w.pot,
            &attempt(&named, class, "workspace:node:repo")
        )),
        "approval_unavailable"
    );
}

/// The card says when the user's own message asked for the action, and
/// carries the causal root of the run, so one root's cards show together.
#[test]
fn a_card_marks_what_the_user_asked_for_and_its_root() {
    let w = pots(TrustPreset::Strict);
    let conn = w.app.db.lock();
    let wake = user_run(&conn, &w.pot);
    let root: String = conn
        .query_row(
            "SELECT causal_root FROM pot_wakes WHERE id=?1",
            [&wake],
            |r| r.get(0),
        )
        .unwrap();
    make_external(&conn, &w.pot);
    let outbound = Call::new("budget.request", &json!({ "n": 1 }));
    let asked = card(decide(
        &conn,
        &w.pot,
        &attempt(
            &outbound,
            EffectClass::IrreversibleOrOutbound,
            "budget:month",
        ),
    ));
    assert!(asked.user_asked);
    assert_eq!(asked.origin, "user");
    assert_eq!(asked.causal_root.as_deref(), Some(root.as_str()));
    let reversible = Call::new("pot.work.open", &open_call("Fix CI"));
    let plain = card(decide(
        &conn,
        &w.pot,
        &attempt(
            &reversible,
            EffectClass::ReversibleEffect,
            "workspace:node:repo",
        ),
    ));
    assert!(!plain.user_asked);
    assert_eq!(plain.causal_root.as_deref(), Some(root.as_str()));
    // The same action from a run another pot started is not the user's ask.
    settle(&conn, &w.pot);
    threads::post_pot(
        &conn,
        "alice",
        &w.other,
        threads::Target::Pot(&w.pot),
        "Push it",
        vec![],
        None,
    )
    .unwrap();
    runtime::claim_next(&conn, "alice", &w.pot, "UTC")
        .unwrap()
        .unwrap();
    let from_pot = Call::new("budget.request", &json!({ "n": 2 }));
    let card = card(decide(
        &conn,
        &w.pot,
        &attempt(
            &from_pot,
            EffectClass::IrreversibleOrOutbound,
            "budget:month",
        ),
    ));
    assert!(!card.user_asked);
    assert_eq!(card.origin, "pot");
}

/// The whole path a pot's operation takes: the call waits for a card, the
/// user allows it, and the pot's same call presenting the approval runs.
#[tokio::test]
async fn a_pot_operation_waits_for_its_card_and_runs_once_allowed() {
    let w = pots(TrustPreset::Strict);
    make_external(&w.app.db.lock(), &w.pot);
    let args = json!({ "toPot": w.other, "body": "Please look at the failing test." });
    let run = |args: Value| {
        let parsed = ops::parse_op("pot.message.send", &args).unwrap().unwrap();
        ops::run_op(&w.app, &w.context, parsed)
    };
    let waiting = run(args.clone()).await.unwrap();
    assert_eq!(waiting["state"], "awaiting_approval");
    let id = waiting["effectApprovalId"].as_str().unwrap().to_owned();
    let approval = gate::read(&w.app.db.lock(), "alice", &id).unwrap();
    assert_eq!(approval.op, "pot.message.send");
    assert_eq!(approval.target, format!("pot:{}", w.other));
    assert_eq!(approval.effect_class, "reversible_effect");
    let sent: i64 = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT count(*) FROM messages WHERE author_kind='pot' AND author_id=?1",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(sent, 0, "nothing was sent");
    // The card is in the pot's direct thread and counted as waiting.
    let direct = threads::direct(&w.app.db.lock(), "alice", &w.pot).unwrap();
    let cards = threads::messages(&w.app.db.lock(), "alice", &direct.id, None).unwrap();
    assert!(cards.iter().any(|m| matches!(
        &m.card,
        Some(threads::Card::EffectApproval { approval_id }) if *approval_id == id
    )));

    allow_once(&mut w.app.db.lock(), &approval);
    let mut named = args.clone();
    named[gate::APPROVAL_ARG] = json!(id);
    let sent = run(named.clone()).await.unwrap();
    assert_eq!(sent["message"]["senderTrust"], "external");
    assert_eq!(sent["woken"], json!([w.other]));
    let (input, origin): (String, String) = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT input_trust,origin FROM pot_wakes WHERE pot_id=?1 ORDER BY rowid DESC LIMIT 1",
            [&w.other],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((input.as_str(), origin.as_str()), ("external", "pot"));
    // Single use.
    let again = run(named).await.unwrap_err();
    assert_eq!(again.code, "approval_unavailable");
}

/// The pot's existing confirmation cards (a handover, an `ask` model start,
/// a budget request) are the approval for their action: no second card, and
/// each records that it was asked from an external context.
#[tokio::test]
async fn existing_confirmations_count_and_show_an_external_context() {
    let w = pots(TrustPreset::Strict);
    make_external(&w.app.db.lock(), &w.pot);
    let run = |op: &'static str, args: Value| {
        let parsed = ops::parse_op(op, &args).unwrap().unwrap();
        ops::run_op(&w.app, &w.context, parsed)
    };
    let handover = run("pot.handover.propose", json!({})).await.unwrap();
    assert_eq!(handover["handover"]["contextTrust"], "external");
    let budget = run(
        "pot.budget.request",
        json!({ "window": "month", "amountMicros": 1_000_000, "reason": "More tests" }),
    )
    .await
    .unwrap();
    assert_eq!(budget["request"]["contextTrust"], "external");
    let ask = run(
        "pot.work.open",
        json!({ "workspaceId": "node:repo", "title": "Fix CI", "instruction": "Make it green.",
                "provider": "oauth:openai-codex", "model": "claude-opus-5" }),
    )
    .await
    .unwrap();
    assert_eq!(ask["state"], "awaiting_approval");
    let model_approval = ask["approvalId"].as_str().expect("a model approval");
    let approval =
        super::super::approvals::read(&w.app.db.lock(), "alice", model_approval).unwrap();
    assert_eq!(approval.context_trust, Trust::External);
    assert_eq!(
        count(
            &w.app.db.lock(),
            "SELECT count(*) FROM effect_approvals WHERE pot_id=?1",
            &w.pot
        ),
        0,
        "no second card"
    );
    // A handover the user proposes is clean.
    let conn = w.app.db.lock();
    let by_user = super::super::handover::propose(
        &conn,
        "alice",
        super::super::handover::NewHandover {
            from_pot_id: w.other.clone(),
            to: super::super::handover::To::User,
            items: None,
            reason: String::new(),
        },
        super::super::handover::ProposedBy::User,
    )
    .unwrap();
    assert_eq!(by_user.context_trust, Trust::Clean);
}

/// The operation names the `match` of `function` in `source` accepts: the
/// string patterns of its arms.
fn arms(source: &str, function: &str) -> std::collections::BTreeSet<String> {
    let body = &source[source.find(function).expect(function)..];
    let body = &body[..body.find("\n}\n").unwrap()];
    body.lines()
        .map(str::trim)
        .filter(|line| line.starts_with('"') && line.contains("=>"))
        .flat_map(|line| line[..line.find("=>").unwrap()].split('|'))
        .map(|pattern| pattern.trim().trim_matches('"').to_owned())
        .collect()
}

/// Every operation of a pot's session the Gateway parses is in the shared
/// table, and every one in the table is parsed, so none is decided as
/// harmless by omission. The parsed names are read from the parsers' own
/// arms, so a new arm fails here until the table names it.
#[test]
fn every_pot_operation_has_an_effect_class() {
    let mut parsed = arms(include_str!("../ops.rs"), "fn parse_args(");
    parsed.extend(arms(
        include_str!("../../schedules/ops.rs"),
        "pub fn parse_op(",
    ));
    parsed.extend(arms(
        include_str!("../../calendar/agent.rs"),
        "pub fn parse_op(",
    ));
    let table: std::collections::BTreeSet<String> = pirc_protocol::effect::POT_OPS
        .iter()
        .map(|(op, _, _)| (*op).to_owned())
        .collect();
    assert_eq!(parsed, table);
    for op in &table {
        let known = if op.starts_with("pot.") {
            ops::parse_op(op, &json!({})).is_some()
        } else {
            crate::schedules::parse_op(op, &json!({})).is_some()
                || crate::calendar::agent::parse_op(op, &json!({})).is_some()
        };
        assert!(known, "{op} is not an operation of a pot's session");
    }
}

/// The preset is edited through the pot's update route, the cards and the
/// reset are reachable over HTTP, and the pot shows its context's trust.
#[tokio::test]
async fn trust_settings_cards_and_the_reset_work_over_http() {
    use crate::test_support::{app_with_models, call};
    let (app, _dir) = app_with_models(json!({
        "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
            "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
        "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
            "apiKey": "k", "models": [{ "id": "gpt-5" }] }
    }));
    db_setup(&app.db.lock());
    let mut body = serde_json::to_value(input("Tester")).unwrap();
    body["confirmCombination"] = json!(true);
    let (status, created) = call(&app, "POST", "/api/pots", Some("alice"), None, Some(body)).await;
    assert_eq!(status, 201, "{created}");
    let pot = created["pot"]["id"].as_str().unwrap().to_owned();
    assert_eq!(created["pot"]["trust"]["preset"], "standard", "{created}");
    assert_eq!(created["pot"]["trust"]["outboundAllowlist"], json!([]));
    assert_eq!(created["pot"]["contextTrust"], "clean", "{created}");
    let revision = created["pot"]["revision"].as_i64().unwrap();
    let path = format!("/api/pots/{pot}");

    let (status, refused) = call(
        &app,
        "PATCH",
        &path,
        Some("alice"),
        None,
        Some(json!({ "revision": revision, "trust": { "outboundAllowlist": ["http://plain.example"] } })),
    )
    .await;
    assert_eq!(status, 400, "{refused}");
    let (status, updated) = call(
        &app,
        "PATCH",
        &path,
        Some("alice"),
        None,
        Some(json!({ "revision": revision, "confirmCombination": true, "trust": {
            "preset": "strict", "outboundAllowlist": ["https://Docs.Example.com/api", "https://docs.example.com/api"] } })),
    )
    .await;
    assert_eq!(status, 200, "{updated}");
    assert_eq!(updated["pot"]["revision"], revision + 1);
    assert_eq!(updated["pot"]["trust"]["preset"], "strict");
    assert_eq!(
        updated["pot"]["trust"]["outboundAllowlist"],
        json!(["https://docs.example.com/api"])
    );

    // A card waits for the user and counts as needing them.
    let approval = {
        let conn = app.db.lock();
        make_external(&conn, &pot);
        let call = Call::new("pot.work.open", &open_call("Fix CI"));
        card(decide(
            &conn,
            &pot,
            &attempt(&call, EffectClass::ReversibleEffect, "workspace:node:repo"),
        ))
    };
    let (_, read) = call(&app, "GET", &path, Some("alice"), None, None).await;
    assert_eq!(read["pot"]["contextTrust"], "external", "{read}");
    assert!(read["pot"]["contextExternalSince"].is_i64(), "{read}");
    assert_eq!(read["pot"]["needsYou"], 1, "{read}");
    let (status, listed) = call(
        &app,
        "GET",
        "/api/effect-approvals?state=pending",
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200, "{listed}");
    assert_eq!(listed["effectApprovals"][0]["id"], approval.id.as_str());
    assert_eq!(listed["effectApprovals"][0]["trust"], "external");
    let (status, _) = call(
        &app,
        "GET",
        "/api/effect-approvals?state=soon",
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 400);
    let one = format!("/api/effect-approvals/{}", approval.id);
    let (status, detail) = call(&app, "GET", &one, Some("alice"), None, None).await;
    assert_eq!(status, 200, "{detail}");
    assert_eq!(
        detail["effectApproval"]["grantDurationsS"],
        json!(gate::GRANT_DURATIONS_S)
    );
    assert_eq!(
        call(&app, "GET", &one, Some("bob"), None, None).await.0,
        404,
        "another owner's card"
    );
    let answer = format!("{one}/answer");
    let (status, unreviewed) = call(
        &app,
        "POST",
        &answer,
        Some("alice"),
        None,
        Some(json!({ "answer": "allow_once" })),
    )
    .await;
    assert_eq!(status, 400, "{unreviewed}");
    let (status, allowed) = call(
        &app,
        "POST",
        &answer,
        Some("alice"),
        None,
        Some(json!({ "answer": "allow_once", "argsDigest": approval.args_digest })),
    )
    .await;
    assert_eq!(status, 200, "{allowed}");
    assert_eq!(allowed["effectApproval"]["state"], "allowed_once");

    // The reset: the current revision, and then a clean context.
    let reset = format!("{path}/reset-trust");
    let (status, _) = call(
        &app,
        "POST",
        &reset,
        Some("alice"),
        None,
        Some(json!({ "revision": revision })),
    )
    .await;
    assert_eq!(status, 409);
    let (status, fresh) = call(
        &app,
        "POST",
        &reset,
        Some("alice"),
        None,
        Some(json!({ "revision": revision + 1 })),
    )
    .await;
    assert_eq!(status, 200, "{fresh}");
    assert_eq!(fresh["pot"]["contextTrust"], "clean");
    assert_eq!(fresh["pot"]["contextExternalSince"], Value::Null);
    let (_, activity) = call(
        &app,
        "GET",
        &format!("/api/activity?potId={pot}&kind=trust_reset"),
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(activity["activity"][0]["origin"], "user", "{activity}");
    assert_eq!(activity["activity"][0]["trust"], "clean", "{activity}");
}
