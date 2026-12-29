//! Schema fixtures (plans/updates.md step 3; docs/development/releasing.md):
//! a database an older schema left, rebuilt from SQL text, stepped up by the
//! runner through [`Db::open`] and compared with a new one.

use std::path::{Path, PathBuf};

use pirc_migrations::fixture;

use super::*;

/// The fixtures recorded at each release, `<version>.sql`.
fn recorded() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/schema/gateway")
}

/// Representative rows at the current schema, recorded at a release.
const ROWS: &str = include_str!("fixture_rows.sql");

/// Tables whose rows a step rewrites or deletes on purpose, or that a step
/// drops, for a fixture at `version`; each has a test of its own
/// (docs/development/releasing.md): the step to 1137 gives every pot a new
/// appearance in new columns (and drops the old ones, here and in
/// `pot_activity`) and releases the pictures the old pot columns named.
fn rewritten(version: i64) -> &'static [&'static str] {
    if version < POT_APPEARANCE_SCHEMA_VERSION {
        &["pots", "pot_activity", "images"]
    } else {
        &[]
    }
}

/// Rows at the oldest schema this build opens (1121).
const OLDEST_ROWS: &str = "
INSERT INTO workspaces (id,host_id,display_name,canonical_path,defaults_json,created_at,kind,repo)
VALUES ('w1','n1','Project','/srv/project','{}',1,'directory','github.com/example/project');
INSERT INTO sessions (id,workspace_id,private_session_path,name,node_id,owner_user,created_at,updated_at)
VALUES ('s1','w1','/state/sessions/s1.jsonl','Fix the build','n1','alice',3,4);
INSERT INTO memory_entries (id,owner_user,kind,content,status,revision,origins_json,sources_json,
 created_at,updated_at)
VALUES ('m1','alice','fact','Prefers short answers.','active',1,'[]','[]',7,7);
INSERT INTO memory_log (owner_user,entry_id,revision,op,content,origins_json,sources_json,actor,at)
VALUES ('alice','m1',1,'create','Prefers short answers.','[]','[]','user',7);
INSERT INTO pots (id,owner_user,name,created_at,updated_at) VALUES ('p','alice','Pot',8,8);
INSERT INTO pot_permissions (pot_id) VALUES ('p');
INSERT INTO pot_runtime (pot_id,thinking) VALUES ('p','high');
INSERT INTO pot_reminders (id,pot_id,owner_user,note,due_at,created_at)
VALUES ('r','p','alice','Check the build',9,8);
INSERT INTO pot_activity (id,owner_user,pot_id,pot_name,pot_avatar_color,at,kind,summary)
VALUES ('a1','alice','p','Pot',1,8,'created','Pot was created');";

/// Load `sql` as the database file a release left, open it (which steps it
/// up) and compare it with a new database.
fn migrate_fixture(sql: &str) -> Result<(tempfile::TempDir, Db), String> {
    let dir = tempfile::tempdir().map_err(|error| error.to_string())?;
    let path = dir.path().join("gateway.sqlite");
    let before = fixture::create_database(&path, sql)?;
    let version = Connection::open(&path)
        .and_then(|old| old.pragma_query_value(None, "user_version", |row| row.get(0)))
        .map_err(|error| error.to_string())?;
    refuse_earlier_database(&path)?;
    let db = Db::open(&path)?;
    fixture::check_migrated(
        &db.lock(),
        &Db::memory().lock(),
        &before,
        rewritten(version),
    )?;
    Ok((dir, db))
}

#[test]
fn the_steps_run_from_the_oldest_schema_without_a_gap() {
    GATEWAY_SCHEMA.check().unwrap();
    assert_eq!(GATEWAY_SCHEMA.oldest(), M8_DEV_SCHEMA_VERSION);
    assert_eq!(GATEWAY_SCHEMA.version, SCHEMA_VERSION);
}

#[test]
fn a_synthetic_older_database_steps_up_through_the_fixture_harness() {
    let old = Connection::open_in_memory().unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}\n{OLDEST_ROWS}\nPRAGMA user_version = {M8_DEV_SCHEMA_VERSION};"
    ))
    .unwrap();
    let text = fixture::dump(&old).unwrap();
    let (_dir, db) = migrate_fixture(&text).unwrap();
    let conn = db.lock();
    let (note, thinking): (String, String) = conn
        .query_row(
            "SELECT r.note, t.thinking FROM pot_reminders r JOIN pot_runtime t USING (pot_id)",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .unwrap();
    assert_eq!(
        (note.as_str(), thinking.as_str()),
        ("Check the build", "high")
    );
    let content: String = conn
        .query_row(
            "SELECT content FROM memory_entries WHERE id='m1'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(content, "Prefers short answers.");
}

#[test]
fn recorded_release_fixtures_step_up_to_the_current_schema() {
    for (name, sql) in fixture::files(&recorded()).unwrap() {
        if let Err(error) = migrate_fixture(&sql) {
            panic!("fixtures/schema/gateway/{name}: {error}");
        }
    }
}

/// The fixture a release would record now: a new database with [`ROWS`].
fn current_fixture() -> String {
    let dir = tempfile::tempdir().unwrap();
    let db = Db::open(&dir.path().join("gateway.sqlite")).unwrap();
    db.lock().execute_batch(ROWS).unwrap();
    fixture::dump(&db.lock()).unwrap()
}

/// Every new schema version needs a fixture here, so that the step after it
/// is checked against rows in every table.
#[test]
fn a_recorded_fixture_covers_every_table_of_the_current_schema() {
    let fixtures = fixture::files(&recorded()).unwrap();
    fixture::check_covered(&Db::memory().lock(), &fixtures).unwrap();
}

#[test]
fn losing_the_rows_of_any_table_fails_the_upgrade_check() {
    let text = current_fixture();
    let fresh = Db::memory();
    let tables = fixture::snapshot(&fresh.lock()).unwrap().tables;
    let unnoticed: Vec<String> = tables
        .into_keys()
        .filter(|table| {
            let connection = Connection::open_in_memory().unwrap();
            fixture::load(&connection, &text).unwrap();
            let before = fixture::snapshot(&connection).unwrap();
            fixture::empty_table(&connection, table).unwrap();
            fixture::check_migrated(
                &connection,
                &fresh.lock(),
                &before,
                rewritten(SCHEMA_VERSION),
            )
            .is_ok()
        })
        .collect();
    assert!(unnoticed.is_empty(), "unnoticed: {}", unnoticed.join(", "));
}

/// With `PIRC_RECORD_GATEWAY_FIXTURE` set to a new file's absolute path, this
/// writes the current schema's fixture there (docs/development/releasing.md).
/// Without it, it checks that the rows still fit and the fixture reads back.
#[test]
fn record_the_current_schema_fixture() {
    let text = current_fixture();
    fixture::check_covered(
        &Db::memory().lock(),
        &[("fixture_rows.sql".into(), text.clone())],
    )
    .unwrap();
    migrate_fixture(&text).unwrap();
    if let Some(out) = std::env::var_os("PIRC_RECORD_GATEWAY_FIXTURE") {
        let out = PathBuf::from(out);
        assert!(
            out.is_absolute() && !out.exists(),
            "{} must be a new file's absolute path: a recorded fixture is never rewritten",
            out.display()
        );
        if let Some(parent) = out.parent() {
            std::fs::create_dir_all(parent).unwrap();
        }
        std::fs::write(&out, text).unwrap();
    }
}
