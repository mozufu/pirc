use super::*;

/// Every kind of object and value a fixture keeps.
const SAMPLE: &str = r#"
CREATE TABLE plain (a, b);
CREATE TABLE keyed (id INTEGER PRIMARY KEY, "odd ""name""" TEXT, data BLOB, score REAL);
CREATE TABLE counted (seq INTEGER PRIMARY KEY AUTOINCREMENT, note TEXT NOT NULL);
CREATE TABLE named (code TEXT PRIMARY KEY, n INTEGER) WITHOUT ROWID;
CREATE TABLE log (what TEXT NOT NULL);
INSERT INTO plain (rowid, a, b) VALUES (7, NULL, 'it''s'), (3, -9223372036854775808, 'line
break');
INSERT INTO keyed VALUES
 (1, 'x', X'00ff10', 0.1),
 (2, CAST(X'ff' AS TEXT), X'', -1e300),
 (5, CAST(X'610062' AS TEXT), NULL, 9e999),
 (6, '中文', NULL, 100.0);
INSERT INTO counted (note) VALUES ('one'), ('two'), ('three');
DELETE FROM counted WHERE seq = 3;
INSERT INTO named VALUES ('b', 2), ('a', 1);
CREATE INDEX plain_b ON plain (b);
CREATE VIEW notes AS SELECT note FROM counted;
CREATE TRIGGER keyed_log AFTER INSERT ON keyed BEGIN INSERT INTO log VALUES ('keyed'); END;
PRAGMA user_version = 42;
"#;

fn sample() -> Connection {
    let connection = Connection::open_in_memory().unwrap();
    connection.execute_batch(SAMPLE).unwrap();
    connection
}

/// Every row of every table as SQLite quotes it, with its rowid.
fn contents(connection: &Connection) -> Vec<String> {
    let mut out = Vec::new();
    for table in ["plain", "keyed", "counted", "sqlite_sequence", "log"] {
        let mut statement = connection
            .prepare(&format!(
                "SELECT quote(rowid), * FROM {table} ORDER BY rowid"
            ))
            .unwrap();
        let width = statement.column_count();
        let mut rows = statement.query([]).unwrap();
        while let Some(row) = rows.next().unwrap() {
            let values: Vec<String> = (0..width)
                .map(|index| match row.get_ref(index).unwrap() {
                    ValueRef::Null => "NULL".into(),
                    ValueRef::Integer(value) => value.to_string(),
                    ValueRef::Real(value) => format!("real {value:?}"),
                    ValueRef::Text(bytes) => format!("text {bytes:?}"),
                    ValueRef::Blob(bytes) => format!("blob {bytes:?}"),
                })
                .collect();
            out.push(format!("{table}: {}", values.join(" ")));
        }
    }
    let mut statement = connection
        .prepare("SELECT code, n FROM named ORDER BY code")
        .unwrap();
    let named: Vec<String> = statement
        .query_map([], |row| {
            Ok(format!(
                "named: {} {}",
                row.get::<_, String>(0)?,
                row.get::<_, i64>(1)?
            ))
        })
        .unwrap()
        .collect::<std::result::Result<_, _>>()
        .unwrap();
    out.extend(named);
    out
}

#[test]
fn a_dump_loads_back_into_the_same_database() {
    let original = sample();
    let text = dump(&original).unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("fixture.sqlite");
    let before = create_database(&path, &text).unwrap();
    let loaded = Connection::open(&path).unwrap();
    assert_eq!(dump(&loaded).unwrap(), text);
    assert_eq!(contents(&loaded), contents(&original));
    assert_eq!(
        schema_objects(&loaded).unwrap(),
        schema_objects(&original).unwrap()
    );
    assert_eq!(before, snapshot(&original).unwrap());
    // The trigger did not fire while the rows went in.
    assert!(before.tables["log"].rows.is_empty());
    assert_eq!(before.counters["counted"], 3);
    let version: i64 = loaded
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, 42);
    // The AUTOINCREMENT counter is kept past the deleted row.
    let seq: i64 = loaded
        .query_row(
            "SELECT seq FROM sqlite_sequence WHERE name = 'counted'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(seq, 3);
}

#[test]
fn loading_keeps_the_connections_foreign_key_setting_and_rows_without_parents() {
    let connection = Connection::open_in_memory().unwrap();
    connection
        .pragma_update(None, "foreign_keys", true)
        .unwrap();
    // A child is written before its parent, as a dump may order them.
    load(
        &connection,
        "CREATE TABLE c (p INTEGER REFERENCES p(id));
         CREATE TABLE p (id INTEGER PRIMARY KEY);
         INSERT INTO c VALUES (1);
         INSERT INTO p VALUES (1);",
    )
    .unwrap();
    let on: bool = connection
        .pragma_query_value(None, "foreign_keys", |row| row.get(0))
        .unwrap();
    assert!(on);
    // A failed load leaves nothing behind.
    assert!(
        load(
            &connection,
            "CREATE TABLE z (x); INSERT INTO nowhere VALUES (1);"
        )
        .is_err()
    );
    assert!(connection.is_autocommit());
    assert!(
        !schema_objects(&connection)
            .unwrap()
            .iter()
            .any(|(_, name, _)| name == "z")
    );
}

#[test]
fn loading_inside_a_transaction_is_refused() {
    let connection = Connection::open_in_memory().unwrap();
    connection
        .execute_batch("BEGIN; CREATE TABLE mine (x);")
        .unwrap();
    assert!(load(&connection, "CREATE TABLE t (x);").is_err());
    // The caller's own transaction is still there.
    assert!(!connection.is_autocommit());
    connection.execute_batch("COMMIT").unwrap();
}

#[test]
fn create_database_refuses_an_existing_file() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("there.sqlite");
    std::fs::write(&path, b"").unwrap();
    assert!(create_database(&path, "PRAGMA user_version = 1;").is_err());
}

#[test]
fn virtual_tables_are_not_dumped() {
    let connection = Connection::open_in_memory().unwrap();
    connection
        .execute_batch("CREATE VIRTUAL TABLE r USING rtree(id, x0, x1);")
        .unwrap();
    assert!(dump(&connection).unwrap_err().contains("virtual table"));
}

#[test]
fn check_migrated_compares_the_schema_the_checks_and_the_rows() {
    let fresh = sample();
    let before = snapshot(&fresh).unwrap();
    check_migrated(&sample(), &fresh, &before, &[]).unwrap();
    let error = |sql: &str, changed: &[&str]| {
        let migrated = sample();
        migrated.execute_batch(sql).unwrap();
        check_migrated(&migrated, &fresh, &before, changed).err()
    };

    // Rows lost, rows whose values changed, a column a rebuild swapped.
    let fewer = error("DELETE FROM plain WHERE rowid = 3;", &[]).unwrap();
    assert!(fewer.contains("plain had 2 rows and has 1"), "{fewer}");
    let changed = error("UPDATE keyed SET score = 2.0 WHERE id = 1;", &[]).unwrap();
    assert!(changed.contains("keyed had 4 rows and has 4"), "{changed}");
    let swapped = error("UPDATE plain SET a = b, b = a;", &[]).unwrap();
    assert!(swapped.contains("plain had 2 rows and has 2"), "{swapped}");
    let dropped = error("ALTER TABLE keyed DROP COLUMN score;", &[]);
    // Dropping a column also changes the schema, so compare with a new
    // database that lost it too.
    assert!(dropped.is_some());
    let without = sample();
    without
        .execute_batch("ALTER TABLE keyed DROP COLUMN score;")
        .unwrap();
    let lost = check_migrated(&without, &without, &before, &[]).unwrap_err();
    assert!(lost.contains("keyed lost a column"), "{lost}");
    // A step may change them on purpose when it says so.
    assert!(error("DELETE FROM plain WHERE rowid = 3;", &["plain"]).is_none());
    // New rowids and a new column's values do not count.
    assert!(error("UPDATE plain SET rowid = rowid + 100;", &[]).is_none());

    // The schema, the version, the checks.
    let other = error("CREATE INDEX extra ON keyed (score);", &[]).unwrap();
    assert!(other.contains("extra"), "{other}");
    assert!(error("PRAGMA user_version = 41;", &[]).is_some());
    let orphan = sample();
    orphan
        .execute_batch(
            "PRAGMA foreign_keys = OFF;
             CREATE TABLE child (p INTEGER REFERENCES keyed(id));
             INSERT INTO child VALUES (99);",
        )
        .unwrap();
    let with_child = sample();
    with_child
        .execute_batch("CREATE TABLE child (p INTEGER REFERENCES keyed(id));")
        .unwrap();
    let no_parent = check_migrated(&orphan, &with_child, &before, &[]).unwrap_err();
    assert!(no_parent.contains("no parent"), "{no_parent}");

    // A table that is gone, and a counter that went down.
    let mut gone = before.clone();
    gone.tables.insert(
        "removed".into(),
        Rows {
            columns: vec!["x".into()],
            rows: vec![vec!["integer 1".into()]],
        },
    );
    let missing = check_migrated(&sample(), &fresh, &gone, &[]).unwrap_err();
    assert!(missing.contains("removed is gone"), "{missing}");
    check_migrated(&sample(), &fresh, &gone, &["removed"]).unwrap();
    let counter = error(
        "UPDATE sqlite_sequence SET seq = 2 WHERE name = 'counted';",
        &[],
    )
    .unwrap();
    assert!(counter.contains("counter of counted"), "{counter}");
}

#[test]
fn files_lists_the_sql_fixtures_by_name() {
    let dir = tempfile::tempdir().unwrap();
    assert!(files(&dir.path().join("missing")).unwrap().is_empty());
    std::fs::write(dir.path().join("0.12.0.sql"), "b").unwrap();
    std::fs::write(dir.path().join("0.11.0.sql"), "a").unwrap();
    std::fs::write(dir.path().join("README.md"), "c").unwrap();
    assert_eq!(
        files(dir.path()).unwrap(),
        vec![
            ("0.11.0.sql".to_owned(), "a".to_owned()),
            ("0.12.0.sql".to_owned(), "b".to_owned()),
        ]
    );
}
