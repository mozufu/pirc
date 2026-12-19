//! The step to 1138 (P76, `pots/replies.sql`): wakes become reply rounds with a
//! derived phase and a version, messages can name the wake that produced them
//! and handovers the message they came from. No row is rewritten.

use super::*;

/// The schema as 1137 left it.
fn schema_1137() -> String {
    format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\nPRAGMA user_version = {POT_APPEARANCE_SCHEMA_VERSION};"
    )
}

const ROWS: &str = "
INSERT INTO pots (id,owner_user,name,created_at,updated_at) VALUES ('p','alice','Pot',1,1);
INSERT INTO pot_permissions (pot_id) VALUES ('p');
INSERT INTO pot_runtime (pot_id) VALUES ('p');
INSERT INTO threads (id,owner_user,kind,name,pot_a,created_at,updated_at)
 VALUES ('t','alice','direct','',  'p',1,1);
INSERT INTO messages (id,thread_id,seq,author_kind,author_id,body,created_at)
 VALUES ('m1','t',1,'user',NULL,'Hello',1),('m2','t',2,'pot','p','Hi',2);
INSERT INTO pot_wakes (id,pot_id,owner_user,source,thread_id,content,state,reply,error,created_at)
 VALUES ('w-queued','p','alice','user','t','a','queued',NULL,NULL,1),
        ('w-delivered','p','alice','user','t','b','delivered',NULL,NULL,2),
        ('w-answered','p','alice','user','t','c','settled','Hi',NULL,3),
        ('w-empty','p','alice','user','t','d','settled',NULL,NULL,4),
        ('w-failed-run','p','alice','user','t','e','settled',NULL,'The model refused',5),
        ('w-failed','p','alice','user','t','f','failed',NULL,'gone',6);
INSERT INTO pot_handovers (id,owner_user,from_pot_id,to_kind,proposed_by,created_at)
 VALUES ('h','alice','p','user','pot',1);
";

fn open_1137() -> (tempfile::TempDir, Db) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!("{}\n{ROWS}", schema_1137()))
        .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    (dir, db)
}

fn phase_and_version(conn: &Connection, id: &str) -> (String, i64) {
    conn.query_row(
        "SELECT phase,reply_version FROM pot_wakes WHERE id=?1",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .unwrap()
}

#[test]
fn keeps_every_row_and_reads_earlier_wakes_as_reply_rounds() {
    let (_dir, db) = open_1137();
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

    let phases: Vec<(String, String, i64)> = conn
        .prepare("SELECT id,phase,reply_version FROM pot_wakes ORDER BY id")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    let row = |id: &str, phase: &str| (id.to_owned(), phase.to_owned(), 1);
    assert_eq!(
        phases,
        [
            row("w-answered", "done"),
            row("w-delivered", "thinking"),
            row("w-empty", "done"),
            row("w-failed", "failed"),
            row("w-failed-run", "failed"),
            row("w-queued", "received"),
        ]
    );
    // Nothing earlier names a source.
    let sources: (Option<String>, Option<String>, i64) = conn
        .query_row(
            "SELECT (SELECT thread_id FROM pot_handovers),(SELECT message_id FROM pot_handovers),
              (SELECT count(*) FROM messages WHERE wake_id IS NOT NULL)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!(sources, (None, None, 0));
    let kept: (i64, i64, i64) = conn
        .query_row(
            "SELECT (SELECT count(*) FROM pot_wakes),(SELECT count(*) FROM messages),
              (SELECT count(*) FROM pot_handovers)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!(kept, (6, 2, 1));
}

#[test]
fn the_version_goes_up_once_for_each_phase_change_and_not_for_anything_else() {
    let (_dir, db) = open_1137();
    let conn = db.lock();
    let version = |id| phase_and_version(&conn, id);
    // Only one wake is in flight per pot: settle the other first.
    conn.execute(
        "UPDATE pot_wakes SET state='settled',reply='ok' WHERE id='w-delivered'",
        [],
    )
    .unwrap();
    assert_eq!(version("w-delivered"), ("done".into(), 2));
    // Delivering is still `received`; the session taking it is `thinking`.
    conn.execute(
        "UPDATE pot_wakes SET state='delivering' WHERE id='w-queued'",
        [],
    )
    .unwrap();
    assert_eq!(version("w-queued"), ("received".into(), 1));
    conn.execute(
        "UPDATE pot_wakes SET state='delivered',delivered_at=5 WHERE id='w-queued'",
        [],
    )
    .unwrap();
    assert_eq!(version("w-queued"), ("thinking".into(), 2));
    // Renewing, or any column that does not move the phase, keeps the version.
    conn.execute(
        "UPDATE pot_wakes SET expires_at=99,attempts=attempts+1,error='warn' WHERE id='w-queued'",
        [],
    )
    .unwrap();
    assert_eq!(version("w-queued"), ("thinking".into(), 2));
    conn.execute("UPDATE pot_wakes SET replying_at=6 WHERE id='w-queued'", [])
        .unwrap();
    assert_eq!(version("w-queued"), ("replying".into(), 3));
    conn.execute(
        "UPDATE pot_wakes SET stop_state='stopping',stop_requested_at=7 WHERE id='w-queued'",
        [],
    )
    .unwrap();
    assert_eq!(version("w-queued"), ("stopping".into(), 4));
    conn.execute(
        "UPDATE pot_wakes SET state='settled',stop_state='stopped' WHERE id='w-queued'",
        [],
    )
    .unwrap();
    assert_eq!(version("w-queued"), ("stopped".into(), 5));
    // A stop that never landed leaves the round's own result.
    conn.execute(
        "UPDATE pot_wakes SET state='settled',stop_state='stopping',reply='a' WHERE id='w-empty'",
        [],
    )
    .unwrap();
    assert_eq!(version("w-empty"), ("done".into(), 1));
}

#[test]
fn a_refused_wake_reads_as_refused_and_a_deleted_wake_releases_its_messages() {
    let (_dir, db) = open_1137();
    let conn = db.lock();
    conn.execute("UPDATE pot_wakes SET refused=1 WHERE id='w-failed'", [])
        .unwrap();
    assert_eq!(phase_and_version(&conn, "w-failed"), ("refused".into(), 2));
    conn.execute("UPDATE messages SET wake_id='w-answered' WHERE id='m2'", [])
        .unwrap();
    conn.execute("UPDATE pot_handovers SET thread_id='t',message_id='m1'", [])
        .unwrap();
    conn.execute("DELETE FROM pot_wakes WHERE id='w-answered'", [])
        .unwrap();
    let wake: Option<String> = conn
        .query_row("SELECT wake_id FROM messages WHERE id='m2'", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(wake, None);
    // A message or thread that goes leaves the handover without a source.
    conn.execute("DELETE FROM threads WHERE id='t'", [])
        .unwrap();
    let source: (Option<String>, Option<String>) = conn
        .query_row("SELECT thread_id,message_id FROM pot_handovers", [], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
        .unwrap();
    assert_eq!(source, (None, None));
}
