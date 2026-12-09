use super::*;

/// Schema 1: parents and their children, deleted with them.
const BASE: &str = "
CREATE TABLE parents (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE children (
 id INTEGER PRIMARY KEY,
 parent INTEGER NOT NULL REFERENCES parents(id) ON DELETE CASCADE,
 note TEXT
);";
/// 1 → 2 rebuilds the parent table. With foreign keys on, its DROP TABLE
/// would delete every child.
const REBUILD: &str = "
CREATE TABLE parents_next (id INTEGER PRIMARY KEY, name TEXT NOT NULL CHECK (name <> ''));
INSERT INTO parents_next (id, name) SELECT id, name FROM parents;
DROP TABLE parents;
ALTER TABLE parents_next RENAME TO parents;";
/// 2 → 3 adds a column and records that it ran.
const KIND: &str = "
ALTER TABLE children ADD COLUMN kind TEXT NOT NULL DEFAULT 'plain';
CREATE TABLE steps_run (step INTEGER NOT NULL);
INSERT INTO steps_run (step) VALUES (2);";

static SCHEMA: Schema = Schema {
    version: 3,
    fresh: &[BASE, REBUILD, KIND],
    steps: &[
        Step {
            from: 1,
            sql: REBUILD,
        },
        Step { from: 2, sql: KIND },
    ],
};

fn connection() -> Connection {
    let connection = Connection::open_in_memory().unwrap();
    connection
        .pragma_update(None, "foreign_keys", true)
        .unwrap();
    connection
}

/// A database at schema 1 with two parents and three children.
fn version_1() -> Connection {
    let connection = connection();
    connection
        .execute_batch(&format!(
            "{BASE}
             INSERT INTO parents VALUES (1, 'a'), (2, 'b');
             INSERT INTO children VALUES (1, 1, 'x'), (2, 1, 'y'), (3, 2, NULL);
             PRAGMA user_version = 1;"
        ))
        .unwrap();
    connection
}

fn version(connection: &Connection) -> i64 {
    user_version(connection).unwrap()
}

fn count(connection: &Connection, table: &str) -> i64 {
    connection
        .query_row(&format!("SELECT count(*) FROM {table}"), [], |row| {
            row.get(0)
        })
        .unwrap()
}

#[test]
fn a_new_database_gets_the_fresh_schema() {
    let connection = connection();
    migrate(&connection, &SCHEMA).unwrap();
    assert_eq!(version(&connection), 3);
    assert_eq!(count(&connection, "steps_run"), 1);
    assert!(foreign_keys(&connection).unwrap());
    // Opening it again changes nothing.
    migrate(&connection, &SCHEMA).unwrap();
    assert_eq!(count(&connection, "steps_run"), 1);
}

#[test]
fn an_older_database_steps_up_to_the_fresh_schema_and_keeps_its_rows() {
    let connection = version_1();
    migrate(&connection, &SCHEMA).unwrap();
    assert_eq!(version(&connection), 3);
    assert_eq!(count(&connection, "parents"), 2);
    assert_eq!(count(&connection, "children"), 3);
    let fresh = connection_with_fresh_schema();
    assert_eq!(
        fixture::schema_objects(&connection).unwrap(),
        fixture::schema_objects(&fresh).unwrap()
    );
    // The connection's own setting is back.
    assert!(foreign_keys(&connection).unwrap());
}

fn connection_with_fresh_schema() -> Connection {
    let fresh = connection();
    migrate(&fresh, &SCHEMA).unwrap();
    fresh
}

#[test]
fn foreign_keys_stay_off_when_they_were_off() {
    // The bundled SQLite turns them on by default.
    let connection = Connection::open_in_memory().unwrap();
    connection
        .pragma_update(None, "foreign_keys", false)
        .unwrap();
    migrate(&connection, &SCHEMA).unwrap();
    assert!(!foreign_keys(&connection).unwrap());
}

#[test]
fn a_newer_database_is_refused_and_left_as_it_was() {
    let connection = connection_with_fresh_schema();
    set_user_version(&connection, 4).unwrap();
    let error = migrate(&connection, &SCHEMA).unwrap_err();
    assert!(matches!(error, Error::Newer { version: 4 }), "{error}");
    assert_eq!(version(&connection), 4);
    assert!(foreign_keys(&connection).unwrap());
}

#[test]
fn a_database_older_than_the_oldest_step_is_refused() {
    static FROM_2: Schema = Schema {
        version: 3,
        fresh: &[BASE, REBUILD, KIND],
        steps: &[Step { from: 2, sql: KIND }],
    };
    let connection = version_1();
    let error = migrate(&connection, &FROM_2).unwrap_err();
    assert!(matches!(error, Error::Older { version: 1 }), "{error}");
    assert_eq!(version(&connection), 1);
    let negative = connection_with_fresh_schema();
    set_user_version(&negative, -1).unwrap();
    assert!(matches!(
        migrate(&negative, &SCHEMA),
        Err(Error::Older { version: -1 })
    ));
}

#[test]
fn a_database_with_tables_but_no_version_is_refused() {
    let connection = connection();
    connection.execute_batch("CREATE TABLE t (x);").unwrap();
    let error = migrate(&connection, &SCHEMA).unwrap_err();
    assert!(matches!(error, Error::Unversioned), "{error}");
    assert_eq!(version(&connection), 0);
}

#[test]
fn a_failed_step_leaves_the_database_at_the_step_before_it() {
    let connection = version_1();
    // The second step cannot add its column: it exists.
    connection
        .execute_batch("ALTER TABLE children ADD COLUMN kind TEXT;")
        .unwrap();
    let error = migrate(&connection, &SCHEMA).unwrap_err();
    assert!(matches!(error, Error::Step { from: 2, .. }), "{error}");
    assert_eq!(version(&connection), 2);
    assert_eq!(count(&connection, "children"), 3);
    let steps_run: i64 = connection
        .query_row(
            "SELECT count(*) FROM sqlite_master WHERE name = 'steps_run'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(steps_run, 0);
    assert!(connection.is_autocommit());
    assert!(foreign_keys(&connection).unwrap());
}

#[test]
fn a_step_that_leaves_rows_without_their_parent_fails() {
    static ORPHAN: Schema = Schema {
        version: 2,
        fresh: &[BASE],
        steps: &[Step {
            from: 1,
            sql: "INSERT INTO children (id, parent, note) VALUES (9, 99, 'lost');",
        }],
    };
    let connection = version_1();
    let error = migrate(&connection, &ORPHAN).unwrap_err();
    assert!(
        matches!(
            error,
            Error::ForeignKeys {
                from: 1,
                violations: 1
            }
        ),
        "{error}"
    );
    assert_eq!(version(&connection), 1);
    assert_eq!(count(&connection, "children"), 3);
}

#[test]
fn rows_without_a_parent_from_before_do_not_stop_a_step() {
    let connection = version_1();
    connection
        .execute_batch(
            "PRAGMA foreign_keys = OFF;
             INSERT INTO children VALUES (9, 99, 'old');
             INSERT INTO children VALUES (10, 98, 'old too');
             PRAGMA foreign_keys = ON;",
        )
        .unwrap();
    migrate(&connection, &SCHEMA).unwrap();
    assert_eq!(version(&connection), 3);
    assert_eq!(count(&connection, "children"), 5);
}

/// Schema 1 with `TEXT PRIMARY KEY` children: their rowids are not their keys.
const TEXT_BASE: &str = "
CREATE TABLE parents (id INTEGER PRIMARY KEY);
CREATE TABLE items (
 id TEXT PRIMARY KEY,
 parent INTEGER NOT NULL REFERENCES parents(id)
);";
/// Rebuilds `items` the way the real table rebuilds do, copying in reverse
/// key order so that rows get other rowids.
const TEXT_REBUILD: &str = "
CREATE TABLE items_next (
 id TEXT PRIMARY KEY,
 parent INTEGER NOT NULL REFERENCES parents(id),
 note TEXT
);
INSERT INTO items_next (id, parent) SELECT id, parent FROM items ORDER BY id DESC;
DROP TABLE items;
ALTER TABLE items_next RENAME TO items;";

/// A database at schema 1 with an orphan (`a-orphan`, rowid 1) before a valid row.
fn text_keyed() -> Connection {
    let connection = connection();
    connection
        .execute_batch(&format!(
            "{TEXT_BASE}
             INSERT INTO parents VALUES (1);
             PRAGMA foreign_keys = OFF;
             INSERT INTO items VALUES ('a-orphan', 99);
             PRAGMA foreign_keys = ON;
             INSERT INTO items VALUES ('b-fine', 1);
             PRAGMA user_version = 1;"
        ))
        .unwrap();
    connection
}

fn orphan_rowids(connection: &Connection) -> Vec<Option<i64>> {
    let mut statement = connection
        .prepare("SELECT rowid FROM pragma_foreign_key_check")
        .unwrap();
    statement
        .query_map([], |row| row.get(0))
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap()
}

#[test]
fn a_step_that_renumbers_the_rowids_of_old_orphans_still_passes() {
    static REBUILD_ITEMS: Schema = Schema {
        version: 2,
        fresh: &[TEXT_BASE],
        steps: &[Step {
            from: 1,
            sql: TEXT_REBUILD,
        }],
    };
    let connection = text_keyed();
    let before = orphan_rowids(&connection);
    migrate(&connection, &REBUILD_ITEMS).unwrap();
    assert_eq!(version(&connection), 2);
    assert_eq!(count(&connection, "items"), 2);
    let after = orphan_rowids(&connection);
    assert_eq!(after.len(), 1);
    assert_ne!(before, after, "the rebuild is meant to change the rowid");
}

#[test]
fn a_step_that_rebuilds_a_table_and_adds_an_orphan_fails() {
    static REBUILD_AND_BREAK: Schema = Schema {
        version: 2,
        fresh: &[TEXT_BASE],
        steps: &[Step {
            from: 1,
            sql: "CREATE TABLE items_next (
                   id TEXT PRIMARY KEY,
                   parent INTEGER NOT NULL REFERENCES parents(id)
                  );
                  INSERT INTO items_next (id, parent) SELECT id, parent FROM items ORDER BY id DESC;
                  INSERT INTO items_next (id, parent) VALUES ('c-new', 77);
                  DROP TABLE items;
                  ALTER TABLE items_next RENAME TO items;",
        }],
    };
    let connection = text_keyed();
    let error = migrate(&connection, &REBUILD_AND_BREAK).unwrap_err();
    assert!(
        matches!(
            error,
            Error::ForeignKeys {
                from: 1,
                violations: 1
            }
        ),
        "{error}"
    );
    assert_eq!(version(&connection), 1);
    assert_eq!(count(&connection, "items"), 2);
}

#[test]
fn sql_for_a_new_database_that_leaves_rows_without_a_parent_is_refused() {
    static ORPHANS: Schema = Schema {
        version: 1,
        fresh: &[BASE, "INSERT INTO children (id, parent) VALUES (1, 5);"],
        steps: &[],
    };
    let connection = connection();
    assert!(matches!(
        migrate(&connection, &ORPHANS),
        Err(Error::Invalid(_))
    ));
    assert_eq!(version(&connection), 0);
}

#[test]
fn a_step_may_not_end_the_transaction_or_set_the_version() {
    static SETS_VERSION: Schema = Schema {
        version: 2,
        fresh: &[BASE],
        steps: &[Step {
            from: 1,
            sql: "PRAGMA user_version = 2;",
        }],
    };
    let connection = version_1();
    assert!(matches!(
        migrate(&connection, &SETS_VERSION),
        Err(Error::Invalid(_))
    ));
    assert_eq!(version(&connection), 1);
    static ENDS: Schema = Schema {
        version: 2,
        fresh: &[BASE],
        steps: &[Step {
            from: 1,
            sql: "COMMIT;",
        }],
    };
    let connection = version_1();
    assert!(matches!(
        migrate(&connection, &ENDS),
        Err(Error::Invalid(_))
    ));
}

#[test]
fn it_is_not_run_inside_a_transaction() {
    let connection = version_1();
    connection.execute_batch("BEGIN").unwrap();
    assert!(matches!(
        migrate(&connection, &SCHEMA),
        Err(Error::Invalid(_))
    ));
}

#[test]
fn a_description_with_a_gap_or_the_wrong_end_is_refused() {
    let step = |from| Step { from, sql: KIND };
    let cases: [(i64, &[&str], &[Step]); 5] = [
        (0, &[BASE], &[]),
        (3, &[], &[]),
        (3, &[BASE], &[step(0), step(1), step(2)]),
        (3, &[BASE], &[step(1), step(3)]),
        (4, &[BASE], &[step(1), step(2)]),
    ];
    for (version, fresh, steps) in cases {
        let fresh: &'static [&'static str] = Box::leak(fresh.to_vec().into_boxed_slice());
        let steps: &'static [Step] = Box::leak(steps.to_vec().into_boxed_slice());
        let schema = Schema {
            version,
            fresh,
            steps,
        };
        assert!(
            matches!(schema.check(), Err(Error::Invalid(_))),
            "{version} {steps:?}"
        );
        assert!(matches!(
            migrate(&connection(), &schema),
            Err(Error::Invalid(_))
        ));
    }
    SCHEMA.check().unwrap();
    assert_eq!(SCHEMA.oldest(), 1);
}

#[test]
fn concurrent_opens_run_each_step_once() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("old.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(&format!(
                "PRAGMA journal_mode = WAL;
                 {BASE}
                 INSERT INTO parents VALUES (1, 'a');
                 INSERT INTO children VALUES (1, 1, 'x');
                 PRAGMA user_version = 1;"
            ))
            .unwrap();
    }
    let barrier = std::sync::Barrier::new(8);
    std::thread::scope(|scope| {
        let opens: Vec<_> = (0..8)
            .map(|_| {
                scope.spawn(|| {
                    let connection = Connection::open(&path).unwrap();
                    // A short busy timeout: the runner waits on its own.
                    connection
                        .busy_timeout(std::time::Duration::from_millis(1))
                        .unwrap();
                    connection
                        .pragma_update(None, "foreign_keys", true)
                        .unwrap();
                    barrier.wait();
                    migrate(&connection, &SCHEMA)
                })
            })
            .collect();
        for open in opens {
            open.join().unwrap().unwrap();
        }
    });
    let connection = Connection::open(&path).unwrap();
    assert_eq!(version(&connection), 3);
    assert_eq!(count(&connection, "steps_run"), 1);
    assert_eq!(count(&connection, "children"), 1);
}

fn timeout_of(connection: &Connection) -> i64 {
    connection
        .pragma_query_value(None, "busy_timeout", |row| row.get(0))
        .unwrap()
}

#[test]
fn it_waits_for_a_process_that_holds_the_write_lock_longer_than_the_busy_timeout() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("new.sqlite");
    let peer = Connection::open(&path).unwrap();
    peer.pragma_update(None, "journal_mode", "WAL").unwrap();
    peer.execute_batch("BEGIN IMMEDIATE").unwrap();
    let connection = Connection::open(&path).unwrap();
    connection
        .busy_timeout(std::time::Duration::from_millis(10))
        .unwrap();

    // The peer is creating the schema, slowly: far longer than the 10 ms the
    // connection would wait for a lock on its own.
    let release = std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(500));
        peer.execute_batch(&format!(
            "{BASE} {REBUILD} {KIND} PRAGMA user_version = 3; COMMIT"
        ))
        .unwrap();
    });
    migrate(&connection, &SCHEMA).unwrap();
    release.join().unwrap();

    assert_eq!(version(&connection), 3);
    assert_eq!(timeout_of(&connection), 10);
}

#[test]
fn it_restores_the_busy_timeout_when_it_fails() {
    let connection = connection();
    connection
        .busy_timeout(std::time::Duration::from_millis(1234))
        .unwrap();
    connection
        .execute_batch("PRAGMA user_version = 99")
        .unwrap();
    assert!(matches!(
        migrate(&connection, &SCHEMA),
        Err(Error::Newer { version: 99 })
    ));
    assert_eq!(timeout_of(&connection), 1234);
}

#[test]
fn a_current_database_needs_no_write_lock() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("current.sqlite");
    let first = Connection::open(&path).unwrap();
    first.pragma_update(None, "journal_mode", "WAL").unwrap();
    migrate(&first, &SCHEMA).unwrap();
    // A running process in the middle of a long write.
    first.execute_batch("BEGIN IMMEDIATE").unwrap();

    let second = Connection::open(&path).unwrap();
    second
        .busy_timeout(std::time::Duration::from_millis(1))
        .unwrap();
    migrate(&second, &SCHEMA).unwrap();
    assert_eq!(timeout_of(&second), 1);
}
