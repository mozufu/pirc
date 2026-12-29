//! Schema fixtures: a database written down as SQL text, so a database an
//! earlier release left can be kept in the repository, reviewed in a diff and
//! rebuilt in a test (plans/updates.md step 3; how and when they are recorded:
//! `docs/development/releasing.md`).
//!
//! [`dump`] writes the tables, their rows (with their rowids), the
//! `AUTOINCREMENT` counters, then the indexes, views and triggers, then
//! `user_version`. [`load`] runs that text with foreign keys off in one
//! transaction, so rows go in before any trigger exists and nothing fires.
//! [`check_migrated`] compares a migrated database with a new one and with
//! the fixture's rows.

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::path::Path;

use rusqlite::Connection;
use rusqlite::types::ValueRef;

type Result<T> = std::result::Result<T, String>;

fn sqlite(error: rusqlite::Error) -> String {
    error.to_string()
}

/// The database as SQL text that [`load`] turns back into the same database.
pub fn dump(connection: &Connection) -> Result<String> {
    let version: i64 = connection
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .map_err(sqlite)?;
    let objects: Vec<(String, String, String)> = connection
        .prepare(
            "SELECT type, name, sql FROM sqlite_master
             WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\'
             ORDER BY rowid",
        )
        .and_then(|mut statement| {
            statement
                .query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?
                .collect()
        })
        .map_err(sqlite)?;
    let mut out = format!(
        "-- A pirc schema fixture at schema version {version} (pirc-migrations).\n\
         -- Load it with fixture::load; it is data for tests, not a backup.\n"
    );
    let tables: Vec<&str> = objects
        .iter()
        .filter(|(kind, _, _)| kind == "table")
        .map(|(_, name, _)| name.as_str())
        .collect();
    for (kind, name, sql) in &objects {
        if kind != "table" {
            continue;
        }
        if sql
            .trim_start()
            .to_ascii_uppercase()
            .starts_with("CREATE VIRTUAL")
        {
            return Err(format!(
                "{name} is a virtual table, which fixtures do not support"
            ));
        }
        let _ = writeln!(out, "{sql};");
    }
    for table in &tables {
        dump_rows(connection, table, &mut out)?;
    }
    if has_table(connection, "sqlite_sequence")? {
        out.push_str("DELETE FROM sqlite_sequence;\n");
        dump_rows_of(connection, "sqlite_sequence", false, &mut out)?;
    }
    for (kind, _, sql) in &objects {
        if kind != "table" {
            let _ = writeln!(out, "{sql};");
        }
    }
    let _ = writeln!(out, "PRAGMA user_version = {version};");
    Ok(out)
}

fn has_table(connection: &Connection, name: &str) -> Result<bool> {
    connection
        .query_row(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
            [name],
            |row| row.get::<_, i64>(0),
        )
        .map(|count| count > 0)
        .map_err(sqlite)
}

fn dump_rows(connection: &Connection, table: &str, out: &mut String) -> Result<()> {
    let without_rowid: bool = connection
        .query_row(
            "SELECT wr FROM pragma_table_list WHERE schema = 'main' AND name = ?1",
            [table],
            |row| row.get(0),
        )
        .map_err(sqlite)?;
    dump_rows_of(connection, table, !without_rowid, out)
}

fn dump_rows_of(
    connection: &Connection,
    table: &str,
    with_rowid: bool,
    out: &mut String,
) -> Result<()> {
    // Generated and hidden columns cannot be inserted.
    let columns: Vec<String> = connection
        .prepare("SELECT name FROM pragma_table_xinfo(?1) WHERE hidden = 0 ORDER BY cid")
        .and_then(|mut statement| statement.query_map([table], |row| row.get(0))?.collect())
        .map_err(sqlite)?;
    let mut names: Vec<String> = columns.iter().map(|column| quote(column)).collect();
    if with_rowid {
        names.insert(0, "rowid".into());
    }
    let list = names.join(",");
    let order = if with_rowid { " ORDER BY rowid" } else { "" };
    let mut statement = connection
        .prepare(&format!("SELECT {list} FROM {}{order}", quote(table)))
        .map_err(sqlite)?;
    let mut rows = statement.query([]).map_err(sqlite)?;
    while let Some(row) = rows.next().map_err(sqlite)? {
        let mut values = Vec::with_capacity(names.len());
        for index in 0..names.len() {
            values.push(literal(row.get_ref(index).map_err(sqlite)?));
        }
        let _ = writeln!(
            out,
            "INSERT INTO {}({list}) VALUES({});",
            quote(table),
            values.join(",")
        );
    }
    Ok(())
}

fn quote(name: &str) -> String {
    format!("\"{}\"", name.replace('"', "\"\""))
}

fn literal(value: ValueRef<'_>) -> String {
    match value {
        ValueRef::Null => "NULL".into(),
        ValueRef::Integer(value) => value.to_string(),
        // `{:?}` is the shortest text that reads back as the same f64, and it
        // always has a `.` or an exponent, so SQLite reads a REAL.
        ValueRef::Real(value) if value.is_infinite() => {
            if value > 0.0 { "9e999" } else { "-9e999" }.into()
        }
        ValueRef::Real(value) => format!("{value:?}"),
        ValueRef::Text(bytes) => match std::str::from_utf8(bytes) {
            Ok(text) if !text.contains('\0') => format!("'{}'", text.replace('\'', "''")),
            _ => format!("CAST({} AS TEXT)", blob(bytes)),
        },
        ValueRef::Blob(bytes) => blob(bytes),
    }
}

fn blob(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2 + 3);
    out.push_str("X'");
    for byte in bytes {
        let _ = write!(out, "{byte:02x}");
    }
    out.push('\'');
    out
}

/// Run a fixture's SQL in one transaction with foreign keys off. The
/// connection's `foreign_keys` setting is the same afterwards. Call it
/// outside a transaction.
pub fn load(connection: &Connection, sql: &str) -> Result<()> {
    if !connection.is_autocommit() {
        return Err("fixture::load is called inside a transaction".into());
    }
    let foreign_keys: bool = connection
        .pragma_query_value(None, "foreign_keys", |row| row.get(0))
        .map_err(sqlite)?;
    connection
        .pragma_update(None, "foreign_keys", false)
        .map_err(sqlite)?;
    let result = connection
        .execute_batch(&format!("BEGIN;\n{sql}\nCOMMIT;"))
        .map_err(sqlite);
    if result.is_err() && !connection.is_autocommit() {
        let _ = connection.execute_batch("ROLLBACK");
    }
    let restored = connection
        .pragma_update(None, "foreign_keys", foreign_keys)
        .map_err(sqlite);
    result.and(restored)
}

/// Create a database file at `path` from a fixture, as the release that
/// recorded it left it, and return its [`Snapshot`] for [`check_migrated`].
pub fn create_database(path: &Path, sql: &str) -> Result<Snapshot> {
    if path.exists() {
        return Err(format!("{} exists", path.display()));
    }
    let connection = Connection::open(path).map_err(sqlite)?;
    load(&connection, sql)?;
    snapshot(&connection)
}

/// Every table, index, view and trigger with its SQL, in name order.
pub fn schema_objects(connection: &Connection) -> Result<Vec<(String, String, Option<String>)>> {
    connection
        .prepare(
            "SELECT type, name, sql FROM sqlite_master
             WHERE name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY type, name",
        )
        .and_then(|mut statement| {
            statement
                .query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?
                .collect()
        })
        .map_err(sqlite)
}

/// A database's rows: each table's columns and rows, and the
/// `AUTOINCREMENT` counters.
#[derive(Clone, Debug, PartialEq)]
pub struct Snapshot {
    pub tables: BTreeMap<String, Rows>,
    pub counters: BTreeMap<String, i64>,
}

/// A table's column names and its rows, each value as text that tells its
/// type and value apart (`integer 1`, `text "a"`).
#[derive(Clone, Debug, PartialEq)]
pub struct Rows {
    pub columns: Vec<String>,
    pub rows: Vec<Vec<String>>,
}

impl Rows {
    /// The rows with only `columns`, each as sortable text, sorted: what a
    /// step that copies a table's rows (with new rowids) must keep.
    fn projected(&self, columns: &[&str]) -> Vec<Vec<String>> {
        let indexes: Vec<usize> = columns
            .iter()
            .filter_map(|column| self.columns.iter().position(|name| name == column))
            .collect();
        let mut rows: Vec<Vec<String>> = self
            .rows
            .iter()
            .map(|row| indexes.iter().map(|&index| row[index].clone()).collect())
            .collect();
        rows.sort();
        rows
    }
}

fn key(value: ValueRef<'_>) -> String {
    match value {
        ValueRef::Null => "null".into(),
        ValueRef::Integer(value) => format!("integer {value}"),
        ValueRef::Real(value) => format!("real {value:?}"),
        ValueRef::Text(bytes) => match std::str::from_utf8(bytes) {
            Ok(text) => format!("text {text:?}"),
            Err(_) => format!("text bytes {bytes:?}"),
        },
        ValueRef::Blob(bytes) => format!("blob {bytes:?}"),
    }
}

/// The rows of every table and the `AUTOINCREMENT` counters.
pub fn snapshot(connection: &Connection) -> Result<Snapshot> {
    let names: Vec<String> = connection
        .prepare(
            "SELECT name FROM sqlite_master
             WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\'",
        )
        .and_then(|mut statement| statement.query_map([], |row| row.get(0))?.collect())
        .map_err(sqlite)?;
    let mut tables = BTreeMap::new();
    for name in names {
        let columns: Vec<String> = connection
            .prepare("SELECT name FROM pragma_table_xinfo(?1) WHERE hidden = 0 ORDER BY cid")
            .and_then(|mut statement| statement.query_map([&name], |row| row.get(0))?.collect())
            .map_err(sqlite)?;
        let list: Vec<String> = columns.iter().map(|column| quote(column)).collect();
        let mut statement = connection
            .prepare(&format!("SELECT {} FROM {}", list.join(","), quote(&name)))
            .map_err(sqlite)?;
        let rows = statement
            .query_map([], |row| {
                (0..columns.len())
                    .map(|index| row.get_ref(index).map(key))
                    .collect::<rusqlite::Result<Vec<_>>>()
            })
            .and_then(|rows| rows.collect::<rusqlite::Result<Vec<_>>>())
            .map_err(sqlite)?;
        tables.insert(name, Rows { columns, rows });
    }
    let counters = if has_table(connection, "sqlite_sequence")? {
        connection
            .prepare("SELECT name, seq FROM sqlite_sequence")
            .and_then(|mut statement| {
                statement
                    .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
                    .collect()
            })
            .map_err(sqlite)?
    } else {
        BTreeMap::new()
    };
    Ok(Snapshot { tables, counters })
}

/// Whether `migrated` (a fixture after the runner stepped it up) has the
/// schema of `fresh` (a new database), passes SQLite's integrity and
/// foreign-key checks, and kept the fixture's data (`before`, from
/// [`create_database`]):
///
/// - every table of the fixture still exists and has the same rows in the
///   columns it had then (in any order and with any rowids; a column a step
///   added is not compared);
/// - no `AUTOINCREMENT` counter went down.
///
/// `changed` names the tables whose rows a step rewrites or deletes on
/// purpose, or that a step drops; each needs a test of its own.
pub fn check_migrated(
    migrated: &Connection,
    fresh: &Connection,
    before: &Snapshot,
    changed: &[&str],
) -> Result<()> {
    let version = |connection: &Connection| -> Result<i64> {
        connection
            .pragma_query_value(None, "user_version", |row| row.get(0))
            .map_err(sqlite)
    };
    let (migrated_version, fresh_version) = (version(migrated)?, version(fresh)?);
    if migrated_version != fresh_version {
        return Err(format!(
            "the migrated database is at {migrated_version}, a new one at {fresh_version}"
        ));
    }
    let (migrated_objects, fresh_objects) = (schema_objects(migrated)?, schema_objects(fresh)?);
    if migrated_objects != fresh_objects {
        let differ: Vec<&str> = migrated_objects
            .iter()
            .chain(&fresh_objects)
            .filter(|object| !migrated_objects.contains(object) || !fresh_objects.contains(object))
            .map(|(_, name, _)| name.as_str())
            .collect();
        return Err(format!(
            "the migrated schema differs from a new one in {}",
            differ.join(", ")
        ));
    }
    let integrity: String = migrated
        .query_row("PRAGMA integrity_check", [], |row| row.get(0))
        .map_err(sqlite)?;
    if integrity != "ok" {
        return Err(format!("integrity check: {integrity}"));
    }
    let orphans: i64 = migrated
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |row| {
            row.get(0)
        })
        .map_err(sqlite)?;
    if orphans > 0 {
        return Err(format!("{orphans} rows have no parent row"));
    }
    let after = snapshot(migrated)?;
    for (table, old) in &before.tables {
        if changed.contains(&table.as_str()) {
            continue;
        }
        let Some(new) = after.tables.get(table) else {
            return Err(format!("{table} is gone"));
        };
        let kept: Vec<&str> = old
            .columns
            .iter()
            .map(String::as_str)
            .filter(|column| new.columns.iter().any(|name| name == column))
            .collect();
        if kept.len() != old.columns.len() {
            return Err(format!("{table} lost a column"));
        }
        if old.projected(&kept) != new.projected(&kept) {
            return Err(format!(
                "{table} had {} rows and has {} rows, or their values changed",
                old.rows.len(),
                new.rows.len()
            ));
        }
    }
    for (table, seq) in &before.counters {
        if changed.contains(&table.as_str()) {
            continue;
        }
        match after.counters.get(table) {
            Some(now) if now >= seq => {}
            now => {
                return Err(format!(
                    "the AUTOINCREMENT counter of {table} was {seq} and is {now:?}"
                ));
            }
        }
    }
    Ok(())
}

/// Whether one of `fixtures` is at the schema version of `fresh` (a new
/// database) and has a row in each of its tables. A step from that version
/// that loses a table's rows goes unnoticed without one.
pub fn check_covered(fresh: &Connection, fixtures: &[(String, String)]) -> Result<()> {
    let version = |connection: &Connection| -> Result<i64> {
        connection
            .pragma_query_value(None, "user_version", |row| row.get(0))
            .map_err(sqlite)
    };
    let current = version(fresh)?;
    let tables = snapshot(fresh)?.tables;
    let mut problems = Vec::new();
    for (name, sql) in fixtures {
        let connection = Connection::open_in_memory().map_err(sqlite)?;
        load(&connection, sql).map_err(|error| format!("{name}: {error}"))?;
        if version(&connection)? != current {
            continue;
        }
        let recorded = snapshot(&connection)?.tables;
        let empty: Vec<&str> = tables
            .keys()
            .filter(|table| recorded.get(*table).is_none_or(|rows| rows.rows.is_empty()))
            .map(String::as_str)
            .collect();
        if empty.is_empty() {
            return Ok(());
        }
        problems.push(format!("{name} has no row in {}", empty.join(", ")));
    }
    if problems.is_empty() {
        problems.push("there is none".into());
    }
    Err(format!(
        "no fixture at schema version {current} has a row in every table \
         (docs/development/releasing.md, \"Recording the fixtures\"): {}",
        problems.join("; ")
    ))
}

/// Rebuild `table` without its rows, leaving the schema as it was: the
/// mistake of a step that rebuilds a table and forgets to copy it, for tests
/// that [`check_migrated`] notices.
pub fn empty_table(connection: &Connection, table: &str) -> Result<()> {
    let objects: Vec<String> = connection
        .prepare(
            "SELECT sql FROM sqlite_master WHERE tbl_name = ?1 AND sql IS NOT NULL
             ORDER BY type != 'table', rowid",
        )
        .and_then(|mut statement| statement.query_map([table], |row| row.get(0))?.collect())
        .map_err(sqlite)?;
    connection
        .pragma_update(None, "foreign_keys", false)
        .map_err(sqlite)?;
    connection
        .execute_batch(&format!(
            "DROP TABLE {};\n{};",
            quote(table),
            objects.join(";\n")
        ))
        .map_err(sqlite)
}

/// The fixture files (`*.sql`) in `directory`, by file name, with their text.
/// A missing directory has none.
pub fn files(directory: &Path) -> Result<Vec<(String, String)>> {
    let entries = match std::fs::read_dir(directory) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(format!("{}: {error}", directory.display())),
    };
    let mut files = Vec::new();
    for entry in entries {
        let path = entry
            .map_err(|error| format!("{}: {error}", directory.display()))?
            .path();
        if path.extension().is_some_and(|extension| extension == "sql") {
            let text = std::fs::read_to_string(&path)
                .map_err(|error| format!("{}: {error}", path.display()))?;
            let name = path
                .file_name()
                .map(|name| name.to_string_lossy().into_owned())
                .unwrap_or_default();
            files.push((name, text));
        }
    }
    files.sort();
    Ok(files)
}

#[cfg(test)]
mod tests;
