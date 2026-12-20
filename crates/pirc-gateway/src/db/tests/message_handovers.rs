//! The step to 1139 (P76, `pots/message_handovers.sql`): an index on the message
//! a handover came from. No column is added and no row is rewritten.

use super::*;

/// The schema as 1138 left it.
fn schema_1138() -> String {
    format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}\nPRAGMA user_version = {POT_REPLIES_SCHEMA_VERSION};"
    )
}

const ROWS: &str = "
INSERT INTO pots (id,owner_user,name,created_at,updated_at) VALUES ('p','alice','Pot',1,1);
INSERT INTO pot_permissions (pot_id) VALUES ('p');
INSERT INTO pot_runtime (pot_id) VALUES ('p');
INSERT INTO threads (id,owner_user,kind,name,pot_a,created_at,updated_at)
 VALUES ('t','alice','direct','','p',1,1);
INSERT INTO messages (id,thread_id,seq,author_kind,author_id,body,created_at)
 VALUES ('m1','t',1,'user',NULL,'Hello',1);
INSERT INTO pot_handovers (id,owner_user,from_pot_id,to_kind,proposed_by,created_at,thread_id,message_id)
 VALUES ('h1','alice','p','user','pot',1,'t','m1'),('h2','alice','p','user','pot',2,NULL,NULL);
";

fn open_1138() -> (tempfile::TempDir, Db) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!("{}\n{ROWS}", schema_1138()))
        .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    (dir, db)
}

#[test]
fn keeps_every_row_and_adds_only_the_message_index() {
    let (_dir, db) = open_1138();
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
    let handovers: Vec<(String, Option<String>)> = conn
        .prepare("SELECT id,message_id FROM pot_handovers ORDER BY id")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(
        handovers,
        [
            ("h1".to_owned(), Some("m1".to_owned())),
            ("h2".to_owned(), None)
        ]
    );
}

#[test]
fn the_index_serves_a_lookup_by_message() {
    let (_dir, db) = open_1138();
    let conn = db.lock();
    let plan: String = conn
        .prepare("EXPLAIN QUERY PLAN SELECT id FROM pot_handovers WHERE message_id IN ('m1','m2')")
        .unwrap()
        .query_map([], |r| r.get::<_, String>(3))
        .unwrap()
        .collect::<Result<Vec<_>, _>>()
        .unwrap()
        .join("\n");
    assert!(plan.contains("pot_handovers_message"), "{plan}");
}
