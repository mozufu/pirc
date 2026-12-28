//! Pausing, archiving, handing over and deleting leave nothing behind.

use rusqlite::{Connection, params};
use serde_json::Value;

use super::super::observe::{self, SessionCondition};
use super::super::runtime;
use super::super::store::{self, PotState};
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
    assert_eq!(runtime::claim_next(&conn, "alice", &pot, "UTC").unwrap(), None);
    set_state(&mut conn, &pot, PotState::Active);
    let wakes = queued(&conn, &pot);
    assert_eq!(wakes.len(), 1, "one wake, not one for each: {wakes:?}");
    let (content, details) = &wakes[0];
    assert_eq!(details["events"].as_array().unwrap().len(), 5, "{content}");
    for at in 1..=5 {
        assert!(content.contains(&format!("\n{at}. Observed (eventId ")), "{content}");
    }
    assert_eq!(content.matches("This is not a request").count(), 1, "{content}");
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
    assert!(runtime::claim_next(&conn, "alice", &pot, "UTC").unwrap().is_some());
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
