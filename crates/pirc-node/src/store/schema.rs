//! The node schema (plans/updates.md step 3): the SQL of a new store, the
//! numbered steps from the oldest schema this build still opens, and the
//! refusals. [`pirc_migrations::migrate`] runs them, one transaction per step;
//! `docs/development/releasing.md` says how a schema change adds a step.

use std::path::Path;

use pirc_migrations::{Error, Schema, Step};
use rusqlite::Connection;

/// `PRAGMA user_version` of the node schema. Databases from releases through
/// 0.10.x are refused; the 0.11.0 baseline starts fresh.
pub const SCHEMA_VERSION: i64 = 2106;
/// The development schema before pot work sessions were kept
/// (`pot_gate.sql`); stepped up in place.
pub(super) const POT_GATE_STEP_FROM: i64 = 2102;
pub(super) const POT_GATE: &str = include_str!("../pot_gate.sql");
/// The development schema before pots' browser profiles
/// (`pot_browser.sql`); stepped up in place.
pub(super) const POT_BROWSER_STEP_FROM: i64 = 2103;
pub(super) const POT_BROWSER: &str = include_str!("../pot_browser.sql");
/// The development schema before queued messages were kept
/// (`queued_messages.sql`); stepped up in place.
pub(super) const QUEUED_MESSAGES_STEP_FROM: i64 = 2104;
pub(super) const QUEUED_MESSAGES: &str = include_str!("../queued_messages.sql");
/// The development schema before Work without a project (`standalone.sql`);
/// stepped up in place.
pub(super) const STANDALONE_STEP_FROM: i64 = 2105;
pub(super) const STANDALONE: &str = include_str!("../standalone.sql");
/// The pirc 2 gateway's `user_version`, recognized to give a clear error.
pub(super) const GATEWAY_SCHEMA_VERSION: i64 = 1100;
pub(super) const SCHEMA: &str = concat!(
    include_str!("schema.sql"),
    include_str!("session_creations.sql"),
    include_str!("creation_uploads.sql"),
    include_str!("creation_admissions.sql"),
    include_str!("creation_cancellations.sql"),
    include_str!("creation_pre_stops.sql"),
    include_str!("creation_admission_attempts.sql"),
    include_str!("../command_environment.sql"),
    include_str!("../upload_origins.sql"),
    include_str!("../host_commands/schema.sql"),
    include_str!("../host_commands/resources.sql"),
    include_str!("../terminals/journal.sql"),
    include_str!("../browser/journal.sql"),
    include_str!("../host_commands/approval.sql"),
    include_str!("../process_journal/resource_kinds.sql"),
    include_str!("../terminals/io_owners.sql"),
    include_str!("../terminals/host.sql"),
    include_str!("../terminals/requests.sql"),
    include_str!("../terminals/request_results.sql"),
    include_str!("../terminals/request_acknowledgements.sql"),
    include_str!("../execution_fences/binding_generations.sql"),
    include_str!("../execution_fences/installation.sql"),
    include_str!("../execution_fences/authority.sql"),
    include_str!("../execution_fences/generation_attribution.sql"),
    include_str!("../execution_fences/evaluations.sql"),
    include_str!("../execution_fences/cancellation.sql"),
    include_str!("../execution_fences/notice_protocol.sql"),
    include_str!("../grants.sql"),
    include_str!("creation_admission_voids.sql"),
    include_str!("../execution_fences/voids.sql"),
    include_str!("../pot_gate.sql"),
    include_str!("../pot_browser.sql"),
    include_str!("../queued_messages.sql"),
    include_str!("../standalone.sql")
);

/// The node store: unreleased development schemas from 2102 step up one
/// number at a time. pirc 0.11.0 starts from fresh state (P5), and at that
/// release these steps collapse into one baseline (P50).
pub(super) static NODE_SCHEMA: Schema = Schema {
    version: SCHEMA_VERSION,
    fresh: &[SCHEMA],
    steps: &[
        Step {
            from: POT_GATE_STEP_FROM,
            sql: POT_GATE,
        },
        Step {
            from: POT_BROWSER_STEP_FROM,
            sql: POT_BROWSER,
        },
        Step {
            from: QUEUED_MESSAGES_STEP_FROM,
            sql: QUEUED_MESSAGES,
        },
        Step {
            from: STANDALONE_STEP_FROM,
            sql: STANDALONE,
        },
    ],
};

/// Create the schema in a new store or step an older one up; refuse a
/// TS-era one, a gateway's, or one of a version this node does not know.
/// Each step reads the version under its own `BEGIN IMMEDIATE` write lock,
/// so two processes opening the same store never both apply it.
pub(super) fn create_schema(connection: &Connection, path: &Path) -> Result<(), String> {
    pirc_migrations::migrate(connection, &NODE_SCHEMA).map_err(|error| match error {
        Error::Older { version } if of_a_gateway(version) => gateway_database(path),
        Error::Older { .. } => earlier_release(path),
        Error::Newer { version } => format!(
            "{} has schema version {version}, which this node ({SCHEMA_VERSION}) does not know",
            path.display()
        ),
        Error::Unversioned => format!(
            "{} is not empty but has no pirc schema version; refusing to use it",
            path.display()
        ),
        error => format!("{}: {error}", path.display()),
    })
}

/// A `gateway.sqlite` from an earlier release left in the state directory
/// while `PIRC_DATABASE_PATH` points elsewhere is refused too.
pub fn refuse_earlier_database(path: &Path) -> Result<(), String> {
    if !path.exists() {
        return Ok(());
    }
    let connection = Connection::open_with_flags(path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
        .map_err(|error| format!("{}: {error}", path.display()))?;
    let version: i64 = connection
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .map_err(|error| format!("{}: {error}", path.display()))?;
    if of_a_gateway(version) {
        return Err(gateway_database(path));
    }
    if version != 0 && version < NODE_SCHEMA.oldest() {
        return Err(earlier_release(path));
    }
    Ok(())
}

/// The gateway numbers its schemas from [`GATEWAY_SCHEMA_VERSION`] to
/// below the node's 2000s.
fn of_a_gateway(version: i64) -> bool {
    (GATEWAY_SCHEMA_VERSION..2000).contains(&version)
}

fn gateway_database(path: &Path) -> String {
    format!(
        "{} is a pirc-gateway database, not a node's: this is the Gateway's state folder. \
         Keep it, and give the node its own state directory (PIRC_STATE_DIR).",
        path.display()
    )
}

fn earlier_release(path: &Path) -> String {
    format!(
        "{} was created by an earlier pirc. This version of pirc cannot read it; \
         move or delete the state directory and start fresh (docs/deploy/upgrades.md).",
        path.display()
    )
}
