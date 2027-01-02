//! Pausing, archiving, handing over and deleting leave nothing behind.

use rusqlite::{Connection, params};
use serde_json::{Value, json};

use super::super::handover;
use super::super::observe::{self, SessionCondition};
use super::super::retire::{self, Mode, Plan, Retire, Retired};
use super::super::runtime;
use super::super::store::{self, PotState};
use super::super::threads;
use super::handover::{World, world};
use super::*;

/// A pot that observes `node:repo`, and `count` sessions there.
fn observing(count: usize) -> (Db, String, Vec<String>) {
    let db = db();
    let (pot, sessions) = {
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap().id;
        let sessions = (0..count)
            .map(|at| {
                conn.create_session(
                    "node:repo",
                    &format!("node://node/r{at}"),
                    "node",
                    &format!("r{at}"),
                    "alice",
                )
                .unwrap()
                .id
            })
            .collect();
        (pot, sessions)
    };
    (db, pot, sessions)
}

fn set_state(conn: &mut Connection, pot: &str, state: PotState) {
    let revision = store::read(conn, "alice", pot).unwrap().revision;
    store::set_state(conn, "alice", pot, revision, state).unwrap();
}

fn queued(conn: &Connection, pot: &str) -> Vec<(String, Value)> {
    conn.prepare(
        "SELECT content,details_json FROM pot_wakes WHERE pot_id=?1 AND state='queued'
         ORDER BY created_at, rowid",
    )
    .unwrap()
    .query_map([pot], |r| {
        let details: String = r.get(1)?;
        Ok((r.get(0)?, serde_json::from_str(&details).unwrap()))
    })
    .unwrap()
    .collect::<Result<_, _>>()
    .unwrap()
}

fn finish_runs(conn: &Connection, sessions: &[String]) {
    for session in sessions {
        observe::emit_session(conn, session, SessionCondition::RunFinished, "1", "UTC").unwrap();
    }
}

#[test]
fn events_of_a_pause_reach_the_pot_as_one_summary() {
    let (db, pot, sessions) = observing(5);
    let mut conn = db.lock();
    set_state(&mut conn, &pot, PotState::Paused);
    finish_runs(&conn, &sessions);
    assert_eq!(
        runtime::claim_next(&conn, "alice", &pot, "UTC").unwrap(),
        None
    );
    set_state(&mut conn, &pot, PotState::Active);
    let wakes = queued(&conn, &pot);
    assert_eq!(wakes.len(), 1, "one wake, not one for each: {wakes:?}");
    let (content, details) = &wakes[0];
    assert_eq!(details["events"].as_array().unwrap().len(), 5, "{content}");
    for at in 1..=5 {
        assert!(
            content.contains(&format!("\n{at}. Observed (eventId ")),
            "{content}"
        );
    }
    assert_eq!(
        content.matches("This is not a request").count(),
        1,
        "{content}"
    );
    let claimed = runtime::claim_next(&conn, "alice", &pot, "UTC").unwrap();
    assert!(claimed.is_some());
}

#[test]
fn a_summary_leaves_out_what_the_pot_may_not_observe_any_more() {
    let (db, pot, sessions) = observing(3);
    let mut conn = db.lock();
    set_state(&mut conn, &pot, PotState::Paused);
    finish_runs(&conn, &sessions);
    set_state(&mut conn, &pot, PotState::Active);
    conn.execute("DELETE FROM sessions WHERE id=?1", params![sessions[0]])
        .unwrap();
    assert!(
        runtime::claim_next(&conn, "alice", &pot, "UTC")
            .unwrap()
            .is_some()
    );
    let details: String = conn
        .query_row(
            "SELECT details_json FROM pot_wakes WHERE pot_id=?1 AND state='delivering'",
            [&pot],
            |r| r.get(0),
        )
        .unwrap();
    let details: Value = serde_json::from_str(&details).unwrap();
    assert_eq!(details["events"].as_array().unwrap().len(), 2, "{details}");
}

#[test]
fn a_paused_pot_never_leads_an_event() {
    let (db, pot, sessions) = observing(1);
    let mut conn = db.lock();
    let mut helper = input("Helper");
    helper.permissions.observe[0].lead = false;
    let helper = create(&mut conn, "alice", helper).unwrap().id;
    set_state(&mut conn, &pot, PotState::Paused);
    finish_runs(&conn, &sessions);
    let targets: Vec<(String, bool)> = conn
        .prepare("SELECT pot_id, lead FROM obs_targets")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert!(targets.contains(&(pot.clone(), false)), "{targets:?}");
    assert!(targets.contains(&(helper, false)), "{targets:?}");
}

/// Retire `pot` with the named targets and no target for the rest.
fn retired(
    conn: &mut Connection,
    pot: &str,
    mode: Mode,
    targets: Value,
) -> crate::error::ApiResult<Retired> {
    let revision = store::read(conn, "alice", pot).unwrap().revision;
    let mut chosen: Vec<retire::ItemTarget> = serde_json::from_value(targets).unwrap();
    for item in retire::to_nobody(conn, "alice", pot) {
        if !chosen.iter().any(|t| t.r#ref == item.r#ref) {
            chosen.push(item);
        }
    }
    retire::retire_for_good(
        conn,
        "alice",
        pot,
        Retire {
            mode,
            revision,
            targets: chosen,
        },
    )
    .map(|(retired, _)| retired)
}

fn one(conn: &Connection, sql: &str) -> i64 {
    conn.query_row(sql, [], |r| r.get(0)).unwrap()
}

fn host_of(conn: &Connection, w: &World) -> Option<String> {
    threads::get(conn, "alice", &w.group).unwrap().host_pot_id
}

fn to(kind: &str, r#ref: &str, pot: &str) -> Value {
    json!({ "kind": kind, "ref": r#ref, "to": { "kind": "pot", "potId": pot } })
}

#[test]
fn a_group_gets_a_new_host_before_its_host_goes() {
    let w = world();
    let mut conn = w.db.lock();
    let plan = Plan {
        mode: Mode::Delete,
        targets: vec![],
    };
    let shown = retire::preview(&conn, "alice", &w.a, &plan).unwrap();
    let blocked = shown["blocked"].as_array().unwrap();
    assert_eq!(blocked.len(), 1, "{shown}");
    assert_eq!(blocked[0]["ref"], w.group.as_str());
    for targets in [
        json!([]),
        json!([{ "kind": "group_host", "ref": w.group, "to": { "kind": "user" } }]),
    ] {
        let error = retired(&mut conn, &w.a, Mode::Archive, targets).unwrap_err();
        assert_eq!(error.code, "cannot_hand_over", "{}", error.message);
    }
    assert_eq!(host_of(&conn, &w), Some(w.a.clone()));
    assert_eq!(one(&conn, "SELECT count(*) FROM pot_reminders"), 1);
    retired(
        &mut conn,
        &w.a,
        Mode::Archive,
        json!([to("group_host", &w.group, &w.b)]),
    )
    .unwrap();
    assert_eq!(host_of(&conn, &w), Some(w.b.clone()));
}

#[test]
fn what_the_receiver_cannot_take_refuses_the_retirement_until_it_is_ended() {
    let w = world();
    let mut conn = w.db.lock();
    let targets = json!([to("work", "w-else", &w.b), to("group_host", &w.group, &w.b)]);
    let plan = Plan {
        mode: Mode::Delete,
        targets: serde_json::from_value(targets.clone()).unwrap(),
    };
    let shown = retire::preview(&conn, "alice", &w.a, &plan).unwrap();
    assert_eq!(shown["blocked"][0]["ref"], "w-else", "{shown}");
    let error = retired(&mut conn, &w.a, Mode::Delete, targets).unwrap_err();
    assert_eq!(error.code, "cannot_hand_over", "{}", error.message);
    assert_eq!(one(&conn, "SELECT count(*) FROM pot_handovers"), 0);
    assert_eq!(host_of(&conn, &w), Some(w.a.clone()));
    retired(
        &mut conn,
        &w.a,
        Mode::Delete,
        json!([to("group_host", &w.group, &w.b)]),
    )
    .unwrap();
    assert_eq!(
        one(&conn, "SELECT count(*) FROM pot_works WHERE state='open'"),
        0
    );
}

#[test]
fn a_reminder_given_to_the_user_ends_and_does_not_ring_after_a_restore() {
    let w = world();
    let mut conn = w.db.lock();
    retired(
        &mut conn,
        &w.a,
        Mode::Archive,
        json!([{ "kind": "reminder", "ref": "r1", "to": { "kind": "user" } },
               to("group_host", &w.group, &w.b)]),
    )
    .unwrap();
    assert_eq!(one(&conn, "SELECT count(*) FROM pot_reminders"), 0);
}

#[test]
fn the_claim_on_an_event_goes_with_its_work() {
    let w = world();
    let mut conn = w.db.lock();
    conn.execute_batch(
        "INSERT INTO obs_events(id,owner_user,source_kind,source_ref,condition_key,occurrence_key,created_at)
         VALUES('e1','alice','session','s','run_finished','1',0);",
    )
    .unwrap();
    conn.execute(
        "INSERT INTO obs_dispatches(id,owner_user,event_id,purpose_key,pot_id,work_id,created_at)
         VALUES('d1','alice','e1','k',?1,'w-here',0)",
        [&w.a],
    )
    .unwrap();
    retired(
        &mut conn,
        &w.a,
        Mode::Delete,
        json!([to("work", "w-here", &w.b), to("group_host", &w.group, &w.b)]),
    )
    .unwrap();
    let holder: String = conn
        .query_row(
            "SELECT pot_id FROM obs_dispatches WHERE state='active'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(holder, w.b);
}

#[test]
fn an_archived_host_is_not_woken_or_counted() {
    let w = world();
    let mut conn = w.db.lock();
    set_state(&mut conn, &w.a, PotState::Archived);
    let post = |mentions: Vec<String>, all| {
        threads::post_user(&conn, "alice", &w.group, "Status?", mentions, all, "UTC").unwrap()
    };
    let posted = post(vec![], true);
    assert_eq!(posted.woken, vec![w.b.clone()]);
    assert_eq!(posted.refused[0].pot_id, w.a);
    let posted = post(vec![w.a.clone(), w.b.clone()], false);
    assert_eq!(posted.woken, vec![w.b.clone()]);
    assert_eq!(
        one(&conn, "SELECT count(*) FROM pot_wakes WHERE state='queued'"),
        2
    );
}

#[test]
fn a_reminder_added_since_the_list_was_read_is_shown_before_it_is_cancelled() {
    let w = world();
    let mut conn = w.db.lock();
    let mut seen = retire::to_nobody(&conn, "alice", &w.a);
    seen.retain(|t| t.r#ref != w.group);
    seen.push(serde_json::from_value(to("group_host", &w.group, &w.b)).unwrap());
    conn.execute(
        "INSERT INTO pot_reminders(id,pot_id,owner_user,note,due_at,created_at)
         VALUES('r2',?1,'alice','Added meanwhile',?2,0)",
        params![w.a, crate::util::now_ms() + 3_600_000],
    )
    .unwrap();
    let revision = store::read(&conn, "alice", &w.a).unwrap().revision;
    for mode in [Mode::Archive, Mode::Delete] {
        let stale = Retire {
            mode,
            revision,
            targets: seen.clone(),
        };
        let error = retire::retire(&mut conn, "alice", &w.a, stale, None).unwrap_err();
        assert_eq!(error.code, "held_changed", "{}", error.message);
    }
    assert_eq!(one(&conn, "SELECT count(*) FROM pot_reminders"), 2);
}

#[test]
fn a_handover_whose_receiver_was_deleted_is_refused_and_keeps_the_name() {
    let w = world();
    let mut conn = w.db.lock();
    // Proposed from a message, to `b`; and one already confirmed.
    let thread = threads::direct(&conn, "alice", &w.a).unwrap().id;
    let propose = |conn: &Connection, kind: &str, r: &str| {
        let item = serde_json::from_value(json!({ "kind": kind, "ref": r })).unwrap();
        handover::propose(
            conn,
            "alice",
            handover::NewHandover {
                from_pot_id: w.a.clone(),
                to: handover::To::Pot {
                    pot_id: w.b.clone(),
                },
                items: Some(vec![item]),
                reason: String::new(),
            },
            handover::ProposedBy::User,
        )
        .unwrap()
    };
    let done = propose(&conn, "reminder", "r1");
    handover::apply(&conn, "alice", &done.id, done.revision).unwrap();
    conn.execute(
        "INSERT INTO messages(id,thread_id,seq,author_kind,body,created_at)
         VALUES('m1',?1,1,'user','Hand it over',0)",
        [&thread],
    )
    .unwrap();
    conn.execute(
        "UPDATE pot_handovers SET message_id='m1', thread_id=?2 WHERE id=?1",
        params![done.id, thread],
    )
    .unwrap();
    let open = propose(&conn, "work", "w-here");
    retired(&mut conn, &w.b, Mode::Delete, json!([])).unwrap();

    let card = handover::get(&conn, "alice", &open.id).unwrap();
    let name = card.to_name.clone().expect("the receiver's name");
    let error = handover::apply(&conn, "alice", &open.id, card.revision).unwrap_err();
    assert_eq!(error.code, "receiver_gone");
    assert!(error.message.contains(&name), "{}", error.message);
    let holder: String = conn
        .query_row("SELECT pot_id FROM pot_works WHERE id='w-here'", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(holder, w.a);

    // The record and a message's label still say it went to that pot.
    let record = handover::get(&conn, "alice", &done.id).unwrap();
    assert_eq!(
        serde_json::to_value(&record.to).unwrap(),
        json!({ "kind": "pot" })
    );
    assert_eq!(record.to_name.as_deref(), Some(name.as_str()));
    let labels = handover::applied_from_messages(&conn, "alice", &["m1"]).unwrap();
    assert_eq!(labels["m1"][0].to_kind, "pot");
    assert_eq!(labels["m1"][0].to_name.as_deref(), Some(name.as_str()));
}

#[test]
fn the_sheet_names_the_consents_that_end() {
    let w = world();
    let conn = w.db.lock();
    let now = crate::util::now_ms();
    let session: String = conn
        .query_row(
            "SELECT session_id FROM pot_works WHERE id='w-here'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    for (id, kind, scope, target) in [
        ("g-pot", "pot", w.a.as_str(), "example.org"),
        ("g-work", "work_session", session.as_str(), "example.net"),
    ] {
        conn.execute(
            "INSERT INTO effect_grants(id,owner_user,pot_id,scope_kind,scope_id,effect_class,
                target,pot_revision,approval_id,created_at,expires_at)
             SELECT ?1,'alice',id,?2,?3,'reversible_effect',?4,revision,'ap',?5,?6
             FROM pots WHERE id=?7",
            params![id, kind, scope, target, now, now + 3_600_000, w.a],
        )
        .unwrap();
    }
    let named = |kind: &str, r: &str| -> Vec<String> {
        let item = serde_json::from_value(json!({ "kind": kind, "ref": r })).unwrap();
        handover::propose(
            &conn,
            "alice",
            handover::NewHandover {
                from_pot_id: w.a.clone(),
                to: handover::To::Pot {
                    pot_id: w.b.clone(),
                },
                items: Some(vec![item]),
                reason: String::new(),
            },
            handover::ProposedBy::User,
        )
        .unwrap()
        .consents
        .into_iter()
        .map(|c| c.target)
        .collect()
    };
    // A work takes only what was allowed for its own session.
    assert_eq!(named("work", "w-here"), ["example.net"]);
    assert!(named("reminder", "r1").is_empty());
    // Retiring ends them all.
    let plan = Plan {
        mode: Mode::Delete,
        targets: retire::to_nobody(&conn, "alice", &w.a),
    };
    let preview = retire::preview(&conn, "alice", &w.a, &plan).unwrap();
    let targets: Vec<&str> = preview["consents"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| c["target"].as_str().unwrap())
        .collect();
    assert_eq!(targets, ["example.net", "example.org"]);
}

#[test]
fn a_work_whose_conversation_was_deleted_is_not_handed_over() {
    let w = world();
    let conn = w.db.lock();
    let works = |conn: &Connection| -> Vec<String> {
        handover::held(conn, "alice", &w.a)
            .unwrap()
            .into_iter()
            .filter(|item| item.kind == handover::ItemKind::Work)
            .map(|item| item.r#ref)
            .collect()
    };
    let session: String = conn
        .query_row(
            "SELECT session_id FROM pot_works WHERE id='w-here'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(works(&conn), ["w-here", "w-else"]);
    for status in ["deleting", "deleted"] {
        conn.execute(
            "INSERT OR REPLACE INTO session_deletions(session_id,owner_user,status,created_at)
             VALUES(?1,'alice',?2,0)",
            params![session, status],
        )
        .unwrap();
        assert_eq!(works(&conn), ["w-else"], "{status}");
    }
    assert_eq!(works(&conn), ["w-else"]);
    let plan = Plan {
        mode: Mode::Delete,
        targets: retire::to_nobody(&conn, "alice", &w.a),
    };
    let preview = retire::preview(&conn, "alice", &w.a, &plan).unwrap();
    assert!(!preview.to_string().contains("w-here"), "{preview}");
}

/// Of a pot deleted before there was a trash, whose thread stays for a while.
#[test]
fn a_message_to_a_deleted_pot_is_refused() {
    let w = world();
    let mut conn = w.db.lock();
    let thread = threads::direct(&conn, "alice", &w.b).unwrap().id;
    conn.execute("UPDATE threads SET pot_a=NULL WHERE id=?1", [&thread])
        .unwrap();
    retired(&mut conn, &w.b, Mode::Delete, json!([])).unwrap();
    let error = threads::post_user(
        &conn,
        "alice",
        &thread,
        "Still there?",
        vec![],
        false,
        "UTC",
    )
    .unwrap_err();
    assert_eq!((error.status, error.code), (409, "pot_deleted"));
    assert!(error.message.contains("was deleted"), "{}", error.message);
    assert_eq!(
        one(
            &conn,
            "SELECT count(*) FROM messages WHERE body='Still there?'"
        ),
        0
    );
}

/// The names on the open notices, one list for each notice.
fn noted_names(conn: &Connection) -> Vec<Vec<String>> {
    observe::notifications(conn, "alice", Some("open"))
        .unwrap()
        .into_iter()
        .map(|n| n.observations.into_iter().map(|o| o.pot_name).collect())
        .collect()
}

#[test]
fn a_notice_keeps_the_names_of_deleted_pots_without_their_notes() {
    let (db, pot, sessions) = observing(1);
    let mut conn = db.lock();
    let helper = create(&mut conn, "alice", input("Helper")).unwrap().id;
    finish_runs(&conn, &sessions);
    let event: String = conn
        .query_row("SELECT id FROM obs_events", [], |r| r.get(0))
        .unwrap();
    for noter in [&pot, &helper] {
        observe::note(
            &conn,
            "alice",
            noter,
            observe::Note {
                event_id: event.clone(),
                note: "Build broke".into(),
                evidence: vec!["run 4".into()],
                notify: true,
            },
        )
        .unwrap();
    }
    assert_eq!(noted_names(&conn), [["Tester", "Helper"]]);

    retired(&mut conn, &pot, Mode::Delete, json!([])).unwrap();
    assert_eq!(noted_names(&conn), [["Tester", "Helper"]]);
    let notice = &observe::notifications(&conn, "alice", Some("open")).unwrap()[0];
    let (gone, kept) = (&notice.observations[0], &notice.observations[1]);
    assert_eq!(gone.pot_id, pot);
    assert!(gone.note.is_empty() && gone.evidence.is_empty(), "{gone:?}");
    assert_eq!(kept.note, "Build broke");

    // Still unread with no pot left, and no note text stays behind.
    retired(&mut conn, &helper, Mode::Delete, json!([])).unwrap();
    assert_eq!(noted_names(&conn), [["Tester", "Helper"]]);
    let stored: String = conn
        .query_row(
            "SELECT deleted_noters_json FROM obs_notifications",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert!(!stored.contains("Build broke") && !stored.contains("run 4"));
}
