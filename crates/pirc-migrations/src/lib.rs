//! Forward-only SQLite schema migrations for the Gateway and Node databases
//! (plans/updates.md step 3).
//!
//! A [`Schema`] describes one database: the `PRAGMA user_version` this binary
//! writes, the SQL that creates a new database at that version, and numbered
//! steps, each moving the schema up by exactly one. [`migrate`] creates a new
//! database or steps an older one up, and refuses everything else:
//!
//! - a schema newer than the binary ([`Error::Newer`]): there is no downgrade;
//! - a schema older than the oldest step ([`Error::Older`]);
//! - a database with tables but no version ([`Error::Unversioned`]).
//!
//! Each step runs in its own `BEGIN IMMEDIATE` transaction, which reads the
//! version again under the write lock, so two processes opening the same
//! database never both apply a step, and a step that fails leaves the
//! database at the version before it. Foreign keys are off while a step runs
//! (SQLite's procedure for rebuilding a table), and the step fails if it
//! leaves a row without its parent row that the database did not have before.
//! A database that is already at the binary's version is not locked at all, so
//! a process starting beside a busy one never waits for its writes. One that
//! is not waits for another process that is creating or stepping it up for up
//! to [`MIGRATION_BUSY_TIMEOUT`], however short the connection's own busy
//! timeout is: a peer's table rebuild, or its CPU starved, holds the write lock
//! for longer than a request's few seconds, and giving up would fail a start
//! that only had to wait.
//!
//! A new database is created in one transaction. The step's SQL must not
//! begin or end a transaction itself: the runner refuses a step that ends
//! its transaction, but cannot tell `COMMIT; BEGIN;` from nothing.
//!
//! `docs/development/releasing.md` has the rules for adding a step, and the
//! `fixtures` feature has the harness that tests a step against a database
//! recorded at a release.

use std::collections::HashMap;
use std::fmt;
use std::time::Duration;

use rusqlite::Connection;

#[cfg(any(test, feature = "fixtures"))]
pub mod fixture;

/// One forward step, from schema `from` to `from + 1`. The SQL must not
/// begin or end a transaction or set `user_version`: the runner does both.
#[derive(Clone, Copy, Debug)]
pub struct Step {
    pub from: i64,
    pub sql: &'static str,
}

/// A database's schema: its version, how to create it, how to step up to it.
#[derive(Clone, Copy, Debug)]
pub struct Schema {
    /// The `PRAGMA user_version` this binary writes and reads.
    pub version: i64,
    /// SQL run in order to create a new database at `version`.
    pub fresh: &'static [&'static str],
    /// The steps from the oldest supported schema up to `version`, in order
    /// and without gaps. Empty when no older schema is supported.
    pub steps: &'static [Step],
}

impl Schema {
    /// The oldest schema version that steps up to [`Schema::version`].
    pub fn oldest(&self) -> i64 {
        self.steps.first().map_or(self.version, |step| step.from)
    }

    /// Whether the description is usable: a positive version, SQL for a new
    /// database, and steps that start above 0 and end at `version` with no gap.
    pub fn check(&self) -> Result<(), Error> {
        let invalid = |reason: String| Err(Error::Invalid(reason));
        if self.version <= 0 {
            return invalid(format!("version {} is not positive", self.version));
        }
        if self.fresh.is_empty() {
            return invalid("no SQL creates a new database".into());
        }
        let oldest = self.oldest();
        if oldest <= 0 {
            return invalid(format!("the oldest step starts at {oldest}"));
        }
        for (expected, step) in (oldest..).zip(self.steps) {
            if step.from != expected {
                return invalid(format!(
                    "the step after {} starts at {}",
                    expected - 1,
                    step.from
                ));
            }
        }
        if let Some(last) = self.steps.last()
            && last.from + 1 != self.version
        {
            return invalid(format!(
                "the last step ends at {}, not at {}",
                last.from + 1,
                self.version
            ));
        }
        Ok(())
    }
}

/// Why [`migrate`] refused or failed. Nothing is changed by a refusal; a
/// failed step leaves the database at the version before it.
#[derive(Debug)]
pub enum Error {
    /// The schema is newer than this binary's.
    Newer { version: i64 },
    /// The schema is older than the oldest step.
    Older { version: i64 },
    /// The database has tables but `user_version` 0.
    Unversioned,
    /// The step from `from` failed.
    Step { from: i64, error: rusqlite::Error },
    /// The step from `from` left rows without their parent row that were not
    /// there before it.
    ForeignKeys { from: i64, violations: i64 },
    /// The [`Schema`] or the connection cannot be used (a program error).
    Invalid(String),
    /// SQLite failed outside a step.
    Sqlite(rusqlite::Error),
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Newer { version } => {
                write!(f, "schema version {version} is newer than this program's")
            }
            Self::Older { version } => {
                write!(
                    f,
                    "schema version {version} is older than this program can step up"
                )
            }
            Self::Unversioned => write!(f, "the database is not empty but has no schema version"),
            Self::Step { from, error } => write!(f, "the schema step from {from} failed: {error}"),
            Self::ForeignKeys { from, violations } => write!(
                f,
                "the schema step from {from} left {violations} new rows without their parent row"
            ),
            Self::Invalid(reason) => write!(f, "invalid schema description: {reason}"),
            Self::Sqlite(error) => write!(f, "{error}"),
        }
    }
}

impl std::error::Error for Error {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Step { error, .. } | Self::Sqlite(error) => Some(error),
            _ => None,
        }
    }
}

impl From<rusqlite::Error> for Error {
    fn from(error: rusqlite::Error) -> Self {
        Self::Sqlite(error)
    }
}

/// How long [`migrate`] waits for another process's write lock when the
/// connection's own busy timeout is shorter.
pub const MIGRATION_BUSY_TIMEOUT: Duration = Duration::from_secs(60);

/// Create the schema in a new database, step an older one up to
/// [`Schema::version`], or refuse it. Call it outside a transaction; the
/// connection's `foreign_keys` and busy timeout settings are the same
/// afterwards.
pub fn migrate(connection: &Connection, schema: &Schema) -> Result<(), Error> {
    schema.check()?;
    if !connection.is_autocommit() {
        return Err(Error::Invalid("called inside a transaction".into()));
    }
    // A database at this version needs no write lock; the check is a read.
    // Anything else, including a newer schema, is decided under the lock.
    if user_version(connection)? == schema.version {
        return Ok(());
    }
    let timeout: i64 = connection.pragma_query_value(None, "busy_timeout", |row| row.get(0))?;
    let timeout = Duration::from_millis(u64::try_from(timeout).unwrap_or(0));
    if timeout >= MIGRATION_BUSY_TIMEOUT {
        return migrate_with_foreign_keys_off(connection, schema);
    }
    connection.busy_timeout(MIGRATION_BUSY_TIMEOUT)?;
    let result = migrate_with_foreign_keys_off(connection, schema);
    let restored = connection.busy_timeout(timeout);
    result?;
    Ok(restored?)
}

fn migrate_with_foreign_keys_off(connection: &Connection, schema: &Schema) -> Result<(), Error> {
    let foreign_keys = foreign_keys(connection)?;
    if foreign_keys {
        connection.pragma_update(None, "foreign_keys", false)?;
    }
    let result = run(connection, schema);
    if foreign_keys {
        let restored = connection.pragma_update(None, "foreign_keys", true);
        result?;
        restored?;
        return Ok(());
    }
    result
}

fn foreign_keys(connection: &Connection) -> Result<bool, Error> {
    Ok(connection.pragma_query_value(None, "foreign_keys", |row| row.get(0))?)
}

fn run(connection: &Connection, schema: &Schema) -> Result<(), Error> {
    loop {
        connection.execute_batch("BEGIN IMMEDIATE")?;
        let result = advance(connection, schema).and_then(|more| {
            connection.execute_batch("COMMIT")?;
            Ok(more)
        });
        match result {
            Ok(true) => {}
            Ok(false) => return Ok(()),
            Err(error) => {
                if !connection.is_autocommit() {
                    let _ = connection.execute_batch("ROLLBACK");
                }
                return Err(error);
            }
        }
    }
}

/// One transaction's work. `Ok(true)` when a step ran and another may follow.
fn advance(connection: &Connection, schema: &Schema) -> Result<bool, Error> {
    let version = user_version(connection)?;
    if version == schema.version {
        return Ok(false);
    }
    if version == 0 {
        let objects: i64 =
            connection.query_row("SELECT count(*) FROM sqlite_master", [], |row| row.get(0))?;
        if objects > 0 {
            return Err(Error::Unversioned);
        }
        for sql in schema.fresh {
            connection.execute_batch(sql)?;
            still_in_transaction(connection, "SQL creating a new database")?;
        }
        let orphans = orphans(connection)?.len();
        if orphans > 0 {
            return Err(Error::Invalid(format!(
                "the SQL creating a new database leaves {orphans} rows without their parent row"
            )));
        }
        set_user_version(connection, schema.version)?;
        return Ok(false);
    }
    if version > schema.version {
        return Err(Error::Newer { version });
    }
    let oldest = schema.oldest();
    if version < oldest {
        return Err(Error::Older { version });
    }
    let step = &schema.steps[usize::try_from(version - oldest)
        .map_err(|_| Error::Invalid(format!("no step from {version}")))?];
    // Rows without a parent that the database already had (written before
    // foreign keys were on, say) are not the step's doing.
    let orphans_before = orphan_counts(connection)?;
    connection
        .execute_batch(step.sql)
        .map_err(|error| Error::Step {
            from: version,
            error,
        })?;
    still_in_transaction(connection, &format!("the step from {version}"))?;
    if user_version(connection)? != version {
        return Err(Error::Invalid(format!(
            "the step from {version} sets user_version itself"
        )));
    }
    set_user_version(connection, version + 1)?;
    let violations = new_orphans(&orphans_before, &orphan_counts(connection)?);
    if violations > 0 {
        return Err(Error::ForeignKeys {
            from: version,
            violations,
        });
    }
    Ok(true)
}

/// Where a row lacks its parent row: child table, parent table and foreign
/// key, as `PRAGMA foreign_key_check` lists them. The rowid is left out on
/// purpose: a step that rebuilds a table (`CREATE x_next`, `INSERT ... SELECT`,
/// `DROP x`, `RENAME`) can renumber the rowids of a table that is not keyed by
/// an integer, so a rowid does not identify a row across a step.
type Orphan = (String, String, i64);

/// Rows whose parent row is missing, in the whole database: one entry per
/// row of `PRAGMA foreign_key_check`.
fn orphans(connection: &Connection) -> Result<Vec<Orphan>, Error> {
    let mut statement = connection.prepare("SELECT * FROM pragma_foreign_key_check")?;
    let rows = statement
        .query_map([], |row| Ok((row.get(0)?, row.get(2)?, row.get(3)?)))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// How many rows lack their parent row, per [`Orphan`] group.
fn orphan_counts(connection: &Connection) -> Result<HashMap<Orphan, i64>, Error> {
    let mut counts = HashMap::new();
    for orphan in orphans(connection)? {
        *counts.entry(orphan).or_insert(0) += 1;
    }
    Ok(counts)
}

/// How many more rows lack their parent row after a step than before it,
/// summed over the groups that grew. Counts are compared, not rows, so a
/// step that repairs one row and breaks another of the same foreign key goes
/// unnoticed; a step that keeps the old orphans (renumbered or not) and adds
/// none passes.
fn new_orphans(before: &HashMap<Orphan, i64>, after: &HashMap<Orphan, i64>) -> i64 {
    after
        .iter()
        .map(|(group, count)| (count - before.get(group).copied().unwrap_or(0)).max(0))
        .sum()
}

fn still_in_transaction(connection: &Connection, what: &str) -> Result<(), Error> {
    if connection.is_autocommit() {
        return Err(Error::Invalid(format!("{what} ends the transaction")));
    }
    Ok(())
}

fn user_version(connection: &Connection) -> Result<i64, Error> {
    Ok(connection.pragma_query_value(None, "user_version", |row| row.get(0))?)
}

fn set_user_version(connection: &Connection, version: i64) -> Result<(), Error> {
    Ok(connection.pragma_update(None, "user_version", version)?)
}

#[cfg(test)]
mod tests;
