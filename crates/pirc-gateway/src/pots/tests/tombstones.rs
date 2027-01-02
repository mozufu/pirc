//! Work that outlives its pot (plans/pots.md P25; plans/security.md, Steps 2
//! and 3): when the user deletes a pot, each of its works that still has a
//! session stays open for the user, with a record that has no pot: its
//! trust as recorded and the Strict preset. The gate decides its calls from
//! that record.

use super::super::delivery::{self, KnownWork};
use super::super::gate::{self, ApprovalState, Call};
use super::super::tool_gate::{self, Answer, ToolRequest};
use super::super::trust::{self, Trust, TrustPreset};
use super::super::{ops, retire, store};
use super::gate::{allow_for, allow_once, pot_work, pots, user_run};
use super::tool_gate::{ask_work, card, is_allowed, request};
use crate::agent_ops::OpContext;
use crate::db::Store;
use rusqlite::Connection;
use serde_json::json;

/// A session of `pot` on node `node` that is its work at `trust`.
pub(super) fn open_work(conn: &Connection, pot: &str, remote: &str, trust: Trust) -> String {
    let session = conn
        .create_session(
            "node:repo",
            &format!("node://node/{remote}"),
            "node",
            remote,
            "alice",
        )
        .unwrap();
    pot_work(conn, pot, &session.id, trust);
    session.id
}

fn retire_pot(conn: &mut Connection, pot: &str, mode: retire::Mode) {
    let revision = store::read(conn, "alice", pot).unwrap().revision;
    let targets = retire::to_nobody(conn, "alice", pot);
    retire::retire_for_good(
        conn,
        "alice",
        pot,
        retire::Retire {
            mode,
            revision,
            targets,
        },
    )
    .unwrap();
}

pub(super) fn delete_pot(conn: &mut Connection, pot: &str) {
    retire_pot(conn, pot, retire::Mode::Delete);
}

fn count(conn: &Connection, sql: &str) -> i64 {
    conn.query_row(sql, [], |r| r.get(0)).unwrap()
}

fn tombstoned(conn: &Connection) -> i64 {
    count(conn, "SELECT count(*) FROM pot_work_tombstones")
}

fn shell() -> ToolRequest {
    request(
        "unsandboxed_bash",
        json!({ "command": "git push origin main" }),
    )
}

fn file_write() -> ToolRequest {
    request("write", json!({ "path": "a.txt", "content": "b" }))
}

const PRESETS: [TrustPreset; 3] = [
    TrustPreset::Strict,
    TrustPreset::Standard,
    TrustPreset::Trusted,
];

/// Work at external trust that is open when its pot is deleted still asks
/// the user, whatever preset the pot had: an irreversible or outbound call
/// and a reversible one are cards, none is `Allowed` with scope `none`.
#[test]
fn external_work_of_a_deleted_pot_asks_under_strict_whatever_the_former_preset() {
    for preset in PRESETS {
        let w = pots(preset);
        let mut conn = w.app.db.lock();
        let work = open_work(&conn, &w.pot, "work-a", Trust::External);
        // The pot's preset decided before the deletion.
        let before = ask_work(&conn, &work, &file_write());
        assert_eq!(
            is_allowed(&before),
            preset != TrustPreset::Strict,
            "{preset:?}"
        );
        delete_pot(&mut conn, &w.pot);
        assert_eq!(tombstoned(&conn), 1, "{preset:?}");
        for call in [shell(), file_write()] {
            let approval = card(ask_work(&conn, &work, &call));
            assert_eq!(approval.session_id.as_deref(), Some(work.as_str()));
            assert_eq!(approval.trust, "external", "{preset:?}");
            // The user has the work now, and the card has no pot.
            assert_eq!(approval.origin, "user", "{preset:?}");
            assert_eq!(approval.pot_id, None, "{preset:?}");
            assert_eq!(approval.pot_name.as_deref(), Some("Tester (deleted)"));
        }
    }
}

/// A read stays a read: the Node asks about it, and it runs at external
/// trust under Strict as for any work.
#[test]
fn a_read_of_external_work_of_a_deleted_pot_runs() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    let work = open_work(&conn, &w.pot, "work-a", Trust::External);
    delete_pot(&mut conn, &w.pot);
    for call in [
        request("grep", json!({ "pattern": "x" })),
        request("recall", json!({ "query": "x" })),
    ] {
        match ask_work(&conn, &work, &call) {
            Answer::Allowed { scope, trust, .. } => {
                assert_eq!(scope, "work");
                assert_eq!(trust, Some(Trust::External));
            }
            other => panic!("expected the read to run, got {other:?}"),
        }
    }
}

/// Clean work stays clean: every preset lets its calls run, as for any
/// clean work, and what it reads from outside lowers the record's trust.
#[test]
fn clean_work_of_a_deleted_pot_runs_until_it_reads_outside_content() {
    for preset in PRESETS {
        let w = pots(preset);
        let mut conn = w.app.db.lock();
        let work = open_work(&conn, &w.pot, "work-a", Trust::Clean);
        delete_pot(&mut conn, &w.pot);
        for call in [request("grep", json!({ "pattern": "x" })), file_write()] {
            match ask_work(&conn, &work, &call) {
                Answer::Allowed { scope, trust, .. } => {
                    assert_eq!((scope, trust), ("work", Some(Trust::Clean)), "{preset:?}");
                }
                other => panic!("{preset:?}: expected the call to run, got {other:?}"),
            }
        }
        // A shell command brings outside content in: it runs at the trust
        // the work had, then lowers it.
        let (answer, changed) = tool_gate::decide(
            &conn,
            "alice",
            &work,
            &pirc_protocol::mode::default_work(),
            &crate::app::empty_models(),
            &shell(),
        )
        .unwrap();
        assert!(is_allowed(&answer) && changed, "{preset:?}: {answer:?}");
        let level: String = conn
            .query_row(
                "SELECT trust FROM pot_work_tombstones WHERE session_id=?1",
                [&work],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(level, "external");
        // From now on it asks, as external work under Strict.
        card(ask_work(&conn, &work, &file_write()));
    }
}

/// A call that brings outside content in lowers the tombstone's trust, and
/// what the Node reports it ran before the call lowers it first.
#[test]
fn a_call_of_work_of_a_deleted_pot_lowers_the_record_not_another_work() {
    let w = pots(TrustPreset::Standard);
    let mut conn = w.app.db.lock();
    let first = open_work(&conn, &w.pot, "work-a", Trust::Clean);
    let second = open_work(&conn, &w.pot, "work-b", Trust::Clean);
    delete_pot(&mut conn, &w.pot);
    let level = |session: &str| -> String {
        conn.query_row(
            "SELECT trust FROM pot_work_tombstones WHERE session_id=?1",
            [session],
            |r| r.get(0),
        )
        .unwrap()
    };
    let mode = pirc_protocol::mode::default_work();
    let models = crate::app::empty_models();
    let (answer, changed) = tool_gate::decide(
        &conn,
        "alice",
        &first,
        &mode,
        &models,
        &request("browser_snapshot", json!({})),
    )
    .unwrap();
    assert!(is_allowed(&answer) && changed, "{answer:?}");
    assert_eq!(
        (level(&first).as_str(), level(&second).as_str()),
        ("external", "clean")
    );
    let reported = ToolRequest {
        observed: vec!["recall".into()],
        ..file_write()
    };
    let (answer, changed) =
        tool_gate::decide(&conn, "alice", &second, &mode, &models, &reported).unwrap();
    assert!(changed);
    card(answer);
    assert_eq!(level(&second), "external");
    // The record never goes back up.
    assert_eq!(
        trust::admit_session(
            &conn,
            &second,
            &crate::pots::activity_text::Text::OutsideEvent {}
        )
        .unwrap(),
        None
    );
}

/// The user's answer to the card of a tombstoned work is bound to that
/// work: it allows the one call once, or the kind of call for a while, in
/// that session only; no pot is told.
#[test]
fn the_answer_to_a_card_of_work_of_a_deleted_pot_covers_that_work_only() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    let first = open_work(&conn, &w.pot, "work-a", Trust::External);
    let second = open_work(&conn, &w.pot, "work-b", Trust::External);
    delete_pot(&mut conn, &w.pot);
    // Once: the same call runs once.
    let approval = card(ask_work(&conn, &first, &shell()));
    assert_eq!(approval.state, ApprovalState::Pending);
    let listed = gate::list(&conn, "alice", Some(ApprovalState::Pending)).unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].pot_name.as_deref(), Some("Tester (deleted)"));
    let json = serde_json::to_value(&listed[0]).unwrap();
    assert_eq!(json["potId"], serde_json::Value::Null);
    assert_eq!(json["potName"], "Tester (deleted)");
    let answered = allow_once(&mut conn, &approval);
    assert_eq!(answered.state, ApprovalState::AllowedOnce);
    assert!(is_allowed(&ask_work(&conn, &first, &shell())));
    card(ask_work(&conn, &first, &shell()));
    // For a while: the kind of call toward the same target, in that session.
    let write = card(ask_work(&conn, &first, &file_write()));
    allow_for(&mut conn, &write, gate::GRANT_DURATIONS_S[0]);
    let other_file = request("write", json!({ "path": "c.txt", "content": "d" }));
    assert!(is_allowed(&ask_work(&conn, &first, &other_file)));
    card(ask_work(&conn, &second, &other_file));
    // Deleting the pot did not wake a pot: there is none, and the answer
    // left no activity of its own.
    assert_eq!(
        count(
            &conn,
            "SELECT count(*) FROM pot_wakes WHERE source='approval'"
        ),
        0
    );
}

/// A call whose arguments the Node could not send is not made into a card
/// the user could not review.
#[test]
fn a_call_without_its_arguments_is_not_made_into_a_card() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    let work = open_work(&conn, &w.pot, "work-a", Trust::External);
    delete_pot(&mut conn, &w.pot);
    let call = ToolRequest {
        tool: "write".into(),
        args: None,
        ..ToolRequest::default()
    };
    match ask_work(&conn, &work, &call) {
        Answer::Refused(error) => assert_eq!(error.code, "arguments_too_large"),
        other => panic!("expected a refusal, got {other:?}"),
    }
    assert_eq!(count(&conn, "SELECT count(*) FROM effect_approvals"), 0);
}

/// Taken over, and kept: the pot's rows go, the work's session and its
/// record stay. A pot with no work that still has a session leaves no
/// record.
#[test]
fn deleting_a_pot_keeps_a_record_only_for_work_that_still_has_a_session() {
    let w = pots(TrustPreset::Standard);
    let mut conn = w.app.db.lock();
    // A work whose session is gone, and a pot with no work at all.
    pot_work(&conn, &w.pot, "no-such-session", Trust::External);
    let kept = open_work(&conn, &w.pot, "work-a", Trust::External);
    delete_pot(&mut conn, &w.pot);
    assert_eq!(tombstoned(&conn), 1);
    assert_eq!(
        count(&conn, "SELECT count(*) FROM pots WHERE name='Tester'"),
        0
    );
    assert_eq!(count(&conn, "SELECT count(*) FROM pot_works"), 0);
    let (owner, title): (String, String) = conn
        .query_row(
            "SELECT owner_user,title FROM pot_work_tombstones WHERE session_id=?1",
            [&kept],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((owner.as_str(), title.as_str()), ("alice", "Fix"));
    // Another pot without work.
    let before = tombstoned(&conn);
    delete_pot(&mut conn, &w.other);
    assert_eq!(tombstoned(&conn), before);
}

/// Work handed to another pot stays that pot's, with no record.
#[test]
fn work_handed_to_another_pot_keeps_that_pots_gate() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    let work = open_work(&conn, &w.pot, "work-a", Trust::External);
    let work_id = format!("w-{work}");
    let revision = store::read(&conn, "alice", &w.pot).unwrap().revision;
    retire::retire_for_good(
        &mut conn,
        "alice",
        &w.pot,
        retire::Retire {
            mode: retire::Mode::Delete,
            revision,
            targets: vec![retire::ItemTarget {
                kind: super::super::handover::ItemKind::Work,
                r#ref: work_id,
                to: retire::Target::Pot {
                    pot_id: w.other.clone(),
                },
            }],
        },
    )
    .unwrap();
    assert_eq!(tombstoned(&conn), 0);
    let owner: String = conn
        .query_row(
            "SELECT pot_id FROM pot_works WHERE session_id=?1",
            [&work],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(owner, w.other);
}

/// Archiving keeps the pot and its works: no record, and its works are
/// decided on the pot's own preset as before.
#[test]
fn archiving_a_pot_keeps_its_works_under_its_own_preset() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    let work = open_work(&conn, &w.pot, "work-a", Trust::External);
    retire_pot(&mut conn, &w.pot, retire::Mode::Archive);
    assert_eq!(tombstoned(&conn), 0);
    assert_eq!(count(&conn, "SELECT count(*) FROM pot_works"), 1);
    // Trusted: the pot's preset still decides, nothing is a card.
    assert!(is_allowed(&ask_work(&conn, &work, &shell())));
}

/// A work call in the user's own schedule or calendar is decided the same
/// way (`admit_feature_op`).
#[test]
fn a_feature_call_of_work_of_a_deleted_pot_is_decided_under_strict() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    let external = open_work(&conn, &w.pot, "work-a", Trust::External);
    let clean = open_work(&conn, &w.pot, "work-b", Trust::Clean);
    delete_pot(&mut conn, &w.pot);
    let context = |session: &str| OpContext {
        session: conn.get_session(session).unwrap(),
        workspace: conn.get_workspace("node:repo").unwrap(),
        mode: pirc_protocol::mode::default_work(),
        user: "alice".to_owned(),
    };
    let call = Call::new("calendar.proposeDelete", &json!({ "eventId": "e1" }));
    let decide = |session: &str| {
        ops::admit_feature_op(
            &w.app,
            &conn,
            &context(session),
            &call,
            "propose a deletion",
            "event:e1".to_owned(),
            false,
            |_, trust| Ok(trust),
        )
        .unwrap()
    };
    assert_eq!(decide(&clean), Ok(Some(Trust::Clean)));
    let waiting = decide(&external).expect_err("an external work waits for the user");
    assert_eq!(waiting["state"], "awaiting_approval");
    assert_eq!(
        count(
            &conn,
            "SELECT count(*) FROM effect_approvals WHERE pot_id IS NULL AND session_id IS NOT NULL"
        ),
        1
    );
}

/// A registering Node is told the work of a deleted pot like any pot work:
/// at its recorded trust, with the Strict preset.
#[test]
fn a_registering_node_is_told_the_work_of_a_deleted_pot() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    let work = open_work(&conn, &w.pot, "work-a", Trust::Clean);
    let told = |conn: &Connection| delivery::works_on(conn, "node").unwrap();
    let known = |trust: &str, preset: &str| KnownWork {
        session_id: work.clone(),
        remote: "work-a".into(),
        owner: "alice".into(),
        trust: trust.into(),
        preset: preset.into(),
    };
    assert_eq!(told(&conn), vec![known("clean", "trusted")]);
    delete_pot(&mut conn, &w.pot);
    assert_eq!(told(&conn), vec![known("clean", "strict")]);
    // Its trust goes down with the record.
    trust::admit_session(
        &conn,
        &work,
        &crate::pots::activity_text::Text::OutsideEvent {},
    )
    .unwrap();
    assert_eq!(told(&conn), vec![known("external", "strict")]);
    assert!(delivery::works_on(&conn, "other").unwrap().is_empty());
}

/// After a Gateway restart or a Node link that dropped, the record fails
/// closed like any pot work: when a run of it may not have been heard, and
/// only then.
#[test]
fn the_work_of_a_deleted_pot_fails_closed_like_any_pot_work() {
    let w = pots(TrustPreset::Standard);
    let mut conn = w.app.db.lock();
    let running = open_work(&conn, &w.pot, "work-a", Trust::Clean);
    let returning = open_work(&conn, &w.pot, "work-b", Trust::Clean);
    let idle = open_work(&conn, &w.pot, "work-c", Trust::Clean);
    delete_pot(&mut conn, &w.pot);
    let level = |conn: &Connection, work: &str| {
        conn.query_row(
            "SELECT trust FROM pot_work_tombstones WHERE session_id=?1",
            [work],
            |r| r.get::<_, String>(0),
        )
        .unwrap()
    };
    assert!(trust::gateway_started(&conn).unwrap().is_empty());
    assert!(trust::events_lost(&conn, "node", &[]).unwrap().is_empty());
    assert_eq!(level(&conn, &idle), "clean");
    let owners = trust::events_lost(&conn, "node", std::slice::from_ref(&running)).unwrap();
    assert_eq!(owners, vec!["alice".to_owned()]);
    let owners = trust::running_at_register(&conn, std::slice::from_ref(&returning)).unwrap();
    assert_eq!(owners, vec!["alice".to_owned()]);
    assert_eq!(level(&conn, &running), "external");
    assert_eq!(level(&conn, &returning), "external");
    assert_eq!(level(&conn, &idle), "clean");
}

/// Deleting the work's session ends the record, with the cards and grants
/// of that work. Nothing else does.
#[test]
fn deleting_the_works_session_removes_its_record_and_cards() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    let first = open_work(&conn, &w.pot, "work-a", Trust::External);
    let second = open_work(&conn, &w.pot, "work-b", Trust::External);
    delete_pot(&mut conn, &w.pot);
    let approval = card(ask_work(&conn, &first, &file_write()));
    allow_for(&mut conn, &approval, gate::GRANT_DURATIONS_S[0]);
    card(ask_work(&conn, &second, &file_write()));
    // Time, an answer and a trust reset of another pot end nothing.
    trust::gateway_started(&conn).unwrap();
    assert_eq!(tombstoned(&conn), 2);
    conn.begin_session_deletion(&first, "alice").unwrap();
    conn.finish_session_deletion(&first).unwrap();
    assert_eq!(tombstoned(&conn), 1);
    assert_eq!(
        count(
            &conn,
            "SELECT count(*) FROM effect_grants WHERE pot_id IS NULL"
        ),
        0
    );
    assert_eq!(
        count(
            &conn,
            "SELECT count(*) FROM effect_approvals WHERE pot_id IS NULL"
        ),
        1
    );
    assert_eq!(
        count(
            &conn,
            &format!("SELECT count(*) FROM pot_work_tombstones WHERE session_id='{second}'")
        ),
        1
    );
}

/// A session that is no pot's work is not covered, deleted pot or not.
#[test]
fn a_session_that_is_nobodys_pot_work_is_not_covered() {
    let w = pots(TrustPreset::Strict);
    let mut conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    let plain = conn
        .create_session("node:repo", "node://node/plain", "node", "plain", "alice")
        .unwrap();
    delete_pot(&mut conn, &w.pot);
    match ask_work(&conn, &plain.id, &shell()) {
        Answer::Allowed { scope, .. } => assert_eq!(scope, "none"),
        other => panic!("expected the gate not to cover it, got {other:?}"),
    }
}
