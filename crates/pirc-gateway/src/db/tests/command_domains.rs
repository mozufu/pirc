//! The step to 1141 (`pots/command_domains.sql`): the owner's command
//! domains. One table is added and no row is rewritten.

use super::*;

/// The schema as 1140 left it.
fn schema_1140() -> String {
    format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}\n{POT_MESSAGE_HANDOVERS}\n{RUN_CHECKS}\nPRAGMA user_version = {RUN_CHECKS_SCHEMA_VERSION};"
    )
}

const ROWS: &str = "
INSERT INTO workspaces (id,host_id,display_name,canonical_path,defaults_json,created_at)
 VALUES ('n:w','n','Project','/p','{}',1);
INSERT INTO sessions (id,workspace_id,private_session_path,name,created_at,updated_at)
 VALUES ('s','n:w','/s','Session',1,1);
INSERT INTO pots (id,owner_user,name,created_at,updated_at) VALUES ('p','alice','Pot',8,8);
INSERT INTO pot_reader_settings (owner_user,provider,model,revision,updated_at)
 VALUES ('alice','work','small',4,8);
";

fn open_1140() -> (tempfile::TempDir, Db) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!("{}\n{ROWS}", schema_1140()))
        .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    (dir, db)
}

#[test]
fn keeps_every_row_and_adds_only_the_new_tables() {
    let (_dir, db) = open_1140();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    assert_eq!(schema_objects(&conn), schema_objects(&Db::memory().lock()));
    let before = Connection::open_in_memory().unwrap();
    before.execute_batch(&schema_1140()).unwrap();
    let old = schema_objects(&before);
    let added: Vec<String> = schema_objects(&conn)
        .into_iter()
        .filter(|object| !old.contains(object))
        // SQLite's own index of the table's primary key.
        .filter(|(_, name, _)| !name.starts_with("sqlite_autoindex"))
        .map(|(_, name, _)| name)
        .collect();
    // The later steps add their own objects.
    assert_eq!(
        added,
        [
            "budget_reservations_open",
            "causal_roots_suspended",
            "chat_files_content",
            "chat_files_message",
            "chat_files_owner",
            "chat_files_thread",
            "deletion_records_owner",
            "pot_session_cleanups_thread",
            "trash_owner",
            "update_activity_owner",
            "chat_files",
            "deleted_pot_appearances",
            "deletion_records",
            "gateway_interaction_answers",
            "messages",
            "obs_notifications",
            "pot_activity",
            "pot_command_domains",
            "pot_handovers",
            "pot_session_cleanups",
            "pots",
            "reply_languages",
            "threads",
            "trash",
            "update_activity",
            "usage_events",
            "user_profiles",
            "trash_group_removed",
            "trash_pot_removed",
            "trash_work_removed",
            "unavailable_sessions",
        ]
    );
    let kept: (i64, i64, i64, i64) = conn
        .query_row(
            "SELECT (SELECT count(*) FROM workspaces),(SELECT count(*) FROM sessions),
              (SELECT count(*) FROM pots),(SELECT revision FROM pot_reader_settings)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .unwrap();
    assert_eq!(kept, (1, 1, 1, 4));
    let rows: i64 = conn
        .query_row("SELECT count(*) FROM pot_command_domains", [], |r| r.get(0))
        .unwrap();
    assert_eq!(rows, 0);
}

#[test]
fn an_owners_list_is_bounded_and_kept_once() {
    let (_dir, db) = open_1140();
    let conn = db.lock();
    let insert = |owner: &str, domains: &str, revision: i64| {
        conn.execute(
            "INSERT INTO pot_command_domains (owner_user,domains_json,revision,updated_at)
             VALUES (?1,?2,?3,1)",
            rusqlite::params![owner, domains, revision],
        )
    };
    let full = serde_json::to_string(&vec!["a.example.com"; 100]).unwrap();
    let over = serde_json::to_string(&vec!["a.example.com"; 101]).unwrap();
    for (owner, domains, revision) in [
        ("", "[]", 1),
        ("alice", "{}", 1),
        ("alice", "not json", 1),
        ("alice", over.as_str(), 1),
        ("alice", "[]", 0),
    ] {
        assert!(insert(owner, domains, revision).is_err(), "{domains}");
    }
    insert("alice", &full, 1).unwrap();
    assert!(insert("alice", "[]", 2).is_err());
    insert("bob", "[]", 2).unwrap();
}
