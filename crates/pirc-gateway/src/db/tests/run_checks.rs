//! The step to 1140 (P79, `run_checks/schema.sql`): declared checks per project
//! and the rounds that ran them. Two tables are added and no row is rewritten.

use super::*;

/// The schema as 1139 left it.
fn schema_1139() -> String {
    format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}\n{POT_MESSAGE_HANDOVERS}\nPRAGMA user_version = {POT_MESSAGE_HANDOVERS_SCHEMA_VERSION};"
    )
}

const ROWS: &str = "
INSERT INTO workspaces (id,host_id,display_name,canonical_path,defaults_json,created_at)
 VALUES ('n:w','n','Project','/p','{}',1);
INSERT INTO sessions (id,workspace_id,private_session_path,name,created_at,updated_at)
 VALUES ('s','n:w','/s','Session',1,1);
";

fn open_1139() -> (tempfile::TempDir, Db) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!("{}\n{ROWS}", schema_1139()))
        .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    (dir, db)
}

#[test]
fn keeps_every_row_and_adds_only_the_two_tables() {
    let (_dir, db) = open_1139();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    assert_eq!(schema_objects(&conn), schema_objects(&Db::memory().lock()));
    let broken: i64 = conn
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(broken, 0);
    let sessions: i64 = conn
        .query_row("SELECT count(*) FROM sessions", [], |r| r.get(0))
        .unwrap();
    assert_eq!(sessions, 1);
    for table in ["workspace_checks", "run_check_rounds"] {
        let rows: i64 = conn
            .query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))
            .unwrap();
        assert_eq!(rows, 0, "{table}");
    }
}

#[test]
fn a_projects_checks_are_bounded_and_go_with_the_project() {
    let (_dir, db) = open_1139();
    let conn = db.lock();
    conn.execute(
        "INSERT INTO workspace_checks (workspace_id,owner_user,updated_at) VALUES ('n:w','alice',1)",
        [],
    )
    .unwrap();
    let (revision, timeout, checks): (i64, i64, String) = conn
        .query_row(
            "SELECT revision,timeout_seconds,checks_json FROM workspace_checks",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!((revision, timeout, checks.as_str()), (1, 600, "[]"));
    for bad in [
        "UPDATE workspace_checks SET timeout_seconds=9",
        "UPDATE workspace_checks SET timeout_seconds=3601",
        "UPDATE workspace_checks SET revision=0",
        "UPDATE workspace_checks SET checks_json='{}'",
        "UPDATE workspace_checks SET checks_json='[1,2,3,4,5,6,7,8,9,10,11]'",
    ] {
        assert!(conn.execute(bad, []).is_err(), "{bad}");
    }
    conn.execute(
        "UPDATE workspace_checks SET timeout_seconds=10, checks_json='[1,2,3,4,5,6,7,8,9,10]'",
        [],
    )
    .unwrap();
    // Each account has its own row for a project, once.
    assert!(
        conn.execute(
            "INSERT INTO workspace_checks (workspace_id,owner_user,updated_at) VALUES ('n:w','alice',2)",
            [],
        )
        .is_err()
    );
    assert!(
        conn.execute(
            "INSERT INTO workspace_checks (workspace_id,owner_user,updated_at) VALUES ('n:w','',2)",
            [],
        )
        .is_err()
    );
    conn.execute(
        "INSERT INTO workspace_checks (workspace_id,owner_user,updated_at) VALUES ('n:w','bob',2)",
        [],
    )
    .unwrap();
    conn.execute("DELETE FROM sessions", []).unwrap();
    conn.execute("DELETE FROM workspaces", []).unwrap();
    let left: i64 = conn
        .query_row("SELECT count(*) FROM workspace_checks", [], |r| r.get(0))
        .unwrap();
    assert_eq!(left, 0);
}

fn round(
    conn: &Connection,
    id: &str,
    run: &str,
    seq: i64,
    trigger: &str,
) -> rusqlite::Result<usize> {
    conn.execute(
        "INSERT INTO run_check_rounds (id,session_id,run_id,seq,trigger,outcome,settings_revision,
          timeout_seconds,checks_json,started_at,deadline_at)
         VALUES (?1,'s',?2,?3,?4,'checking',1,600,'[]',1,2)",
        rusqlite::params![id, run, seq, trigger],
    )
}

#[test]
fn a_run_has_one_automatic_round_and_numbered_reruns() {
    let (_dir, db) = open_1139();
    let conn = db.lock();
    round(&conn, "r1", "run_1", 1, "run_ended").unwrap();
    // The automatic round is made once, and a number is used once.
    assert!(round(&conn, "r2", "run_1", 2, "run_ended").is_err());
    assert!(round(&conn, "r3", "run_1", 1, "again").is_err());
    round(&conn, "r4", "run_1", 2, "again").unwrap();
    round(&conn, "r5", "run_1", 3, "again").unwrap();
    // Another run starts its own numbering.
    round(&conn, "r6", "run_2", 1, "run_ended").unwrap();
    assert!(round(&conn, "r7", "run_2", 0, "again").is_err());
    assert!(
        conn.execute(
            "UPDATE run_check_rounds SET outcome='passed' WHERE id='r1'",
            []
        )
        .is_err()
    );
    assert!(
        conn.execute(
            "UPDATE run_check_rounds SET results_json='{}' WHERE id='r1'",
            []
        )
        .is_err()
    );
    conn.execute(
        "UPDATE run_check_rounds SET outcome='verified',results_json='[]',finished_at=3 WHERE id='r1'",
        [],
    )
    .unwrap();
    // Rounds go with their session.
    conn.execute("DELETE FROM sessions", []).unwrap();
    let left: i64 = conn
        .query_row("SELECT count(*) FROM run_check_rounds", [], |r| r.get(0))
        .unwrap();
    assert_eq!(left, 0);
}

#[test]
fn open_rounds_are_found_by_their_deadline() {
    let (_dir, db) = open_1139();
    let conn = db.lock();
    let plan: String = conn
        .prepare(
            "EXPLAIN QUERY PLAN SELECT id FROM run_check_rounds WHERE outcome='checking' AND deadline_at<5",
        )
        .unwrap()
        .query_map([], |r| r.get::<_, String>(3))
        .unwrap()
        .collect::<Result<Vec<_>, _>>()
        .unwrap()
        .join("\n");
    assert!(plan.contains("run_check_rounds_open"), "{plan}");
}
