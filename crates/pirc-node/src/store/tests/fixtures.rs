//! Schema fixtures (plans/updates.md step 3; docs/development/releasing.md):
//! a store an older schema left, rebuilt from SQL text, stepped up by the
//! runner through [`Db::open`] and compared with a new one.

use std::path::{Path, PathBuf};

use pirc_migrations::fixture;

use super::*;

/// The fixtures recorded at each release, `<version>.sql`.
fn recorded() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/schema/node")
}

/// Representative rows at the current schema, recorded at a release.
const ROWS: &str = include_str!("fixture_rows.sql");

/// Tables whose rows a step since the oldest recorded fixture rewrites or
/// deletes on purpose, or that a step drops; each has a test of its own
/// (docs/development/releasing.md). No step does today.
const REWRITTEN: &[&str] = &[];

/// Rows at the oldest schema this build opens (2102).
const OLDEST_ROWS: &str = "
INSERT INTO workspaces (id,host_id,display_name,canonical_path,defaults_json,created_at,kind)
VALUES ('w1','n1','Project','/srv/project','{}',1,'directory');
INSERT INTO sessions (id,workspace_id,private_session_path,name,owner_user,node_id,created_at,updated_at)
VALUES ('s1','w1','/state/sessions/s1.jsonl','Fix the build','alice','n1',2,3);
INSERT INTO runs (id,session_id,status,started_at,ended_at,created_at)
VALUES ('r1','s1','succeeded',4,5,4);";

/// Load `sql` as the store file a release left, open it (which steps it up)
/// and compare it with a new store.
fn migrate_fixture(sql: &str) -> Result<(tempfile::TempDir, Db), String> {
    let dir = tempfile::tempdir().map_err(|error| error.to_string())?;
    let path = dir.path().join("node.sqlite");
    let before = fixture::create_database(&path, sql)?;
    let db = Db::open(&path)?;
    fixture::check_migrated(&db.lock(), &Db::memory().lock(), &before, REWRITTEN)?;
    Ok((dir, db))
}

#[test]
fn the_steps_run_from_the_oldest_schema_without_a_gap() {
    NODE_SCHEMA.check().unwrap();
    assert_eq!(NODE_SCHEMA.oldest(), POT_GATE_STEP_FROM);
    assert_eq!(NODE_SCHEMA.version, SCHEMA_VERSION);
}

#[test]
fn a_synthetic_older_store_steps_up_through_the_fixture_harness() {
    let old = Connection::open_in_memory().unwrap();
    old.execute_batch(&format!(
        "{}\n{OLDEST_ROWS}\nPRAGMA user_version = {POT_GATE_STEP_FROM};",
        SCHEMA
            .replace(POT_GATE, "")
            .replace(POT_BROWSER, "")
            .replace(QUEUED_MESSAGES, "")
            .replace(STANDALONE, "")
    ))
    .unwrap();
    let text = fixture::dump(&old).unwrap();
    let (_dir, db) = migrate_fixture(&text).unwrap();
    let status: String = db
        .lock()
        .query_row("SELECT status FROM runs WHERE id='r1'", [], |row| {
            row.get(0)
        })
        .unwrap();
    assert_eq!(status, "succeeded");
}

#[test]
fn recorded_release_fixtures_step_up_to_the_current_schema() {
    for (name, sql) in fixture::files(&recorded()).unwrap() {
        if let Err(error) = migrate_fixture(&sql) {
            panic!("fixtures/schema/node/{name}: {error}");
        }
    }
}

/// The fixture a release would record now: a new database with [`ROWS`].
fn current_fixture() -> String {
    let dir = tempfile::tempdir().unwrap();
    let db = Db::open(&dir.path().join("node.sqlite")).unwrap();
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
            fixture::check_migrated(&connection, &fresh.lock(), &before, REWRITTEN).is_ok()
        })
        .collect();
    assert!(unnoticed.is_empty(), "unnoticed: {}", unnoticed.join(", "));
}

/// With `PIRC_RECORD_NODE_FIXTURE` set to a new file's absolute path, this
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
    if let Some(out) = std::env::var_os("PIRC_RECORD_NODE_FIXTURE") {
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
