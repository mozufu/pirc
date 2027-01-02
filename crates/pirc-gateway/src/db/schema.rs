//! The Gateway schema (plans/updates.md step 3): the SQL of a new database,
//! the numbered steps from the oldest schema this build still opens, and the
//! refusals. [`pirc_migrations::migrate`] runs them, one transaction per step;
//! `docs/development/releasing.md` says how a schema change adds a step.

use std::path::Path;

use pirc_migrations::{Error, Schema, Step};
use rusqlite::Connection;

/// `PRAGMA user_version` of the Gateway schema. Databases from releases
/// through 0.10.x are refused; the 0.11.0 baseline starts fresh.
pub const SCHEMA_VERSION: i64 = 1155;
/// Unreleased M8 builds already used the new state layout.
pub(super) const M8_DEV_SCHEMA_VERSION: i64 = 1121;
/// Unreleased M9 step 2 builds: model approvals bound their scope.
pub(super) const M9_STEP2_SCHEMA_VERSION: i64 = 1122;
pub(super) const MODEL_APPROVAL_SCOPE: &str = include_str!("../pots/model_approval_scope.sql");
/// Trust levels and the gate (M9 step 3), on top of 1122.
pub(super) const POT_TRUST: &str = include_str!("../pots/trust.sql");
/// Unreleased M9 step 3 builds before the Node's tool path was gated.
pub(super) const M9_STEP3_SCHEMA_VERSION: i64 = 1123;
/// The gate on the Node's tool path (M9 step 3, part 2), on top of 1123.
pub(super) const TOOL_GATE: &str = include_str!("../pots/tool_gate.sql");
/// Unreleased M9 step 3 builds before the external content reader.
pub(super) const M9_STEP3_GATE_SCHEMA_VERSION: i64 = 1124;
/// The external content reader (M9 step 3b), on top of 1124.
pub(super) const READER: &str = include_str!("../pots/reader.sql");
/// Unreleased M9 step 3b builds before memory provenance.
pub(super) const M9_STEP3B_SCHEMA_VERSION: i64 = 1125;
/// Memory provenance (M9 step 4), on top of 1125.
pub(super) const PROVENANCE: &str = include_str!("../pots/provenance.sql");
/// Unreleased M9 step 4 builds before capability combinations.
pub(super) const M9_STEP4_SCHEMA_VERSION: i64 = 1126;
/// Capability combinations (M9 step 5), on top of 1126.
pub(super) const COMBINATION: &str = include_str!("../pots/combination.sql");
/// Unreleased M9 step 5 builds before Keep browser logins.
pub(super) const M9_STEP5_SCHEMA_VERSION: i64 = 1127;
/// Keep browser logins (M9 step 6), on top of 1127.
pub(super) const BROWSER_LOGINS: &str = include_str!("../pots/browser_logins.sql");
/// Unreleased M9 step 6 builds before instruction claims.
pub(super) const M9_STEP6_SCHEMA_VERSION: i64 = 1128;
/// Claiming a pot's instruction (M9 step 2), on top of 1128.
pub(super) const INSTRUCTION_CLAIMS: &str = include_str!("../pots/instruction_claims.sql");
/// Unreleased builds before approval cards recorded the kept profile.
pub(super) const M9_CLAIMS_SCHEMA_VERSION: i64 = 1129;
/// Approval cards record whether the pot kept its browser logins, on top of
/// 1129.
pub(super) const APPROVAL_BROWSER_LOGINS: &str =
    include_str!("../pots/approval_browser_logins.sql");
/// Unreleased builds before a deleted pot's work kept a record under the gate.
pub(super) const M9_APPROVAL_LOGINS_SCHEMA_VERSION: i64 = 1130;
/// A deleted pot's work stays under the gate, on top of 1130.
pub(super) const WORK_TOMBSTONES: &str = include_str!("../pots/work_tombstones.sql");
/// Unreleased builds before a pot's thinking level could be `max`.
pub(super) const M9_TOMBSTONES_SCHEMA_VERSION: i64 = 1131;
/// A pot's thinking level may be `max`, on top of 1131.
pub(super) const THINKING_MAX: &str = include_str!("../pots/thinking_max.sql");
/// Unreleased builds before instructions, schedules and a pot's own settings
/// recorded who they came from.
pub(super) const M9_THINKING_SCHEMA_VERSION: i64 = 1132;
/// Who an instruction, a schedule and a pot's own settings came from, on top
/// of 1132.
pub(super) const ORIGIN_RECORDS: &str = include_str!("../pots/origin_records.sql");
/// Unreleased builds before a revoked device's terminals and control ended
/// with it.
pub(super) const M9_ORIGIN_RECORDS_SCHEMA_VERSION: i64 = 1133;
/// A revoked device's terminals and control end with it, on top of 1133.
pub(super) const DEVICE_REVOCATIONS: &str = include_str!("../device_revocations.sql");
/// Unreleased builds before update checks.
pub(super) const M9_DEVICE_REVOCATIONS_SCHEMA_VERSION: i64 = 1134;
/// Update checks (M10 step 1), on top of 1134.
pub(super) const UPDATES: &str = include_str!("../updates/schema.sql");
/// Unreleased builds before the update drain fence.
pub(super) const M10_UPDATES_SCHEMA_VERSION: i64 = 1135;
/// The update drain fence (M10 step 6a), on top of 1135.
pub(super) const DRAIN_FENCE: &str = include_str!("../updates/drain.sql");
/// Unreleased builds before pot appearance had typed columns.
pub(super) const M10_DRAIN_FENCE_SCHEMA_VERSION: i64 = 1136;
/// Pot appearance in typed columns (P76, UI stage 4), on top of 1136.
pub(super) const POT_APPEARANCE: &str = include_str!("../pots/appearance.sql");
/// Unreleased builds before the reply contract.
pub(super) const POT_APPEARANCE_SCHEMA_VERSION: i64 = 1137;
/// Reply rounds, their phases and versions, and the sources of messages and
/// handovers (P76, UI stage 5), on top of 1137.
pub(super) const POT_REPLIES: &str = include_str!("../pots/replies.sql");
/// Unreleased builds before handovers could be read by message.
pub(super) const POT_REPLIES_SCHEMA_VERSION: i64 = 1138;
/// An index on the message a handover was proposed from (P76, UI stage 7), on
/// top of 1138.
pub(super) const POT_MESSAGE_HANDOVERS: &str = include_str!("../pots/message_handovers.sql");
/// Unreleased builds before verification checks.
pub(super) const POT_MESSAGE_HANDOVERS_SCHEMA_VERSION: i64 = 1139;
/// Declared checks per project and the rounds that ran them (P79, UI stage 7),
/// on top of 1139.
pub(super) const RUN_CHECKS: &str = include_str!("../run_checks/schema.sql");
/// Schema 1140, without the owner's command domains
/// (pots/command_domains.sql).
pub(super) const RUN_CHECKS_SCHEMA_VERSION: i64 = 1140;
pub(super) const COMMAND_DOMAINS: &str = include_str!("../pots/command_domains.sql");
/// Schema 1141, without the answered confirmations
/// (interaction_answers.sql).
pub(super) const COMMAND_DOMAINS_SCHEMA_VERSION: i64 = 1141;
pub(super) const INTERACTION_ANSWERS: &str = include_str!("../interaction_answers.sql");
/// Schema 1142, without the mark on estimated usage (usage/estimated.sql).
pub(super) const INTERACTION_ANSWERS_SCHEMA_VERSION: i64 = 1142;
pub(super) const USAGE_ESTIMATED: &str = include_str!("../usage/estimated.sql");
/// Schema 1143, without the name of a deleted receiver
/// (pots/handover_receiver_name.sql).
pub(super) const USAGE_ESTIMATED_SCHEMA_VERSION: i64 = 1143;
pub(super) const HANDOVER_RECEIVER_NAME: &str = include_str!("../pots/handover_receiver_name.sql");
/// Schema 1144, without the removals still to be confirmed
/// (pots/session_cleanups.sql).
pub(super) const HANDOVER_RECEIVER_NAME_SCHEMA_VERSION: i64 = 1144;
pub(super) const SESSION_CLEANUPS: &str = include_str!("../pots/session_cleanups.sql");
/// Schema 1145, without the names of deleted noting pots (pots/deleted_noters.sql).
pub(super) const SESSION_CLEANUPS_SCHEMA_VERSION: i64 = 1145;
pub(super) const DELETED_NOTERS: &str = include_str!("../pots/deleted_noters.sql");
/// Schema 1146, without the index of suspended causal roots
/// (pots/open_roots_index.sql).
pub(super) const DELETED_NOTERS_SCHEMA_VERSION: i64 = 1146;
pub(super) const OPEN_ROOTS_INDEX: &str = include_str!("../pots/open_roots_index.sql");
/// Schema 1147, without the index of open budget reservations
/// (usage/open_reservations_index.sql).
pub(super) const OPEN_ROOTS_INDEX_SCHEMA_VERSION: i64 = 1147;
pub(super) const OPEN_RESERVATIONS_INDEX: &str =
    include_str!("../usage/open_reservations_index.sql");
/// Schema 1148, without the number of requests a usage row stands for
/// (usage/daily.sql).
pub(super) const OPEN_RESERVATIONS_INDEX_SCHEMA_VERSION: i64 = 1148;
pub(super) const USAGE_DAILY: &str = include_str!("../usage/daily.sql");
/// Schema 1149, without the words of an activity summary
/// (pots/activity_text.sql).
pub(super) const USAGE_DAILY_SCHEMA_VERSION: i64 = 1149;
pub(super) const ACTIVITY_TEXT: &str = include_str!("../pots/activity_text.sql");
/// Schema 1150, without the Activity entries of updates
/// (updates/activity.sql).
pub(super) const ACTIVITY_TEXT_SCHEMA_VERSION: i64 = 1150;
pub(super) const UPDATE_ACTIVITY: &str = include_str!("../updates/activity.sql");
/// Schema 1151, without free colours (pots/custom_colors.sql).
pub(super) const UPDATE_ACTIVITY_SCHEMA_VERSION: i64 = 1151;
pub(super) const CUSTOM_COLORS: &str = include_str!("../pots/custom_colors.sql");
/// Schema 1152, without the trash (trash/schema.sql).
pub(super) const CUSTOM_COLORS_SCHEMA_VERSION: i64 = 1152;
pub(super) const TRASH: &str = include_str!("../trash/schema.sql");
/// Schema 1153, without the files of Chat (chat_files/schema.sql).
pub(super) const TRASH_SCHEMA_VERSION: i64 = 1153;
pub(super) const CHAT_FILES: &str = include_str!("../chat_files/schema.sql");
/// Schema 1154, without the length of a pot's answers and the language of
/// replies (pots/answers.sql).
pub(super) const CHAT_FILES_SCHEMA_VERSION: i64 = 1154;
pub(super) const ANSWERS: &str = include_str!("../pots/answers.sql");
pub(super) const SCHEMA: &str = concat!(
    include_str!("../schema.sql"),
    include_str!("../calendar/schema.sql"),
    include_str!("../conversation_submissions/schema.sql"),
    include_str!("../conversation_submissions/attachments.sql"),
    include_str!("../conversation_submissions/acceptance.sql"),
    include_str!("../conversation_submissions/dispatch.sql"),
    include_str!("../conversation_submissions/cancellation.sql"),
    include_str!("../conversation_submissions/pre_stop.sql"),
    include_str!("../conversation_submissions/retries.sql"),
    include_str!("../conversation_submissions/retry_retirements.sql"),
    include_str!("../conversation_bindings/schema.sql"),
    include_str!("../conversation_bindings/policies.sql"),
    include_str!("../memory/provenance.sql"),
    include_str!("../conversation_bindings/commands.sql"),
    include_str!("../conversation_bindings/transitions.sql"),
    include_str!("../conversation_bindings/transitions/receipts.sql"),
    include_str!("../conversation_bindings/transitions/acceptance.sql"),
    include_str!("../conversation_bindings/transitions/installation.sql"),
    include_str!("../conversation_bindings/transitions/authority.sql"),
    include_str!("../conversation_bindings/transitions/cancellation.sql"),
    include_str!("../conversation_submissions/recovery.sql"),
    include_str!("../conversation_bindings/transitions/void.sql"),
    include_str!("../usage/schema.sql"),
    include_str!("../pots/schema.sql")
);

/// The Gateway database: unreleased development schemas from 1121 step up
/// one number at a time. pirc 0.11.0 starts from fresh state (P5), and at
/// that release these steps collapse into one baseline (P50).
pub(super) static GATEWAY_SCHEMA: Schema = Schema {
    version: SCHEMA_VERSION,
    fresh: &[
        SCHEMA,
        MODEL_APPROVAL_SCOPE,
        POT_TRUST,
        TOOL_GATE,
        READER,
        PROVENANCE,
        COMBINATION,
        BROWSER_LOGINS,
        INSTRUCTION_CLAIMS,
        APPROVAL_BROWSER_LOGINS,
        WORK_TOMBSTONES,
        THINKING_MAX,
        ORIGIN_RECORDS,
        DEVICE_REVOCATIONS,
        UPDATES,
        DRAIN_FENCE,
        POT_APPEARANCE,
        POT_REPLIES,
        POT_MESSAGE_HANDOVERS,
        RUN_CHECKS,
        COMMAND_DOMAINS,
        INTERACTION_ANSWERS,
        USAGE_ESTIMATED,
        HANDOVER_RECEIVER_NAME,
        SESSION_CLEANUPS,
        DELETED_NOTERS,
        OPEN_ROOTS_INDEX,
        OPEN_RESERVATIONS_INDEX,
        USAGE_DAILY,
        ACTIVITY_TEXT,
        UPDATE_ACTIVITY,
        CUSTOM_COLORS,
        TRASH,
        CHAT_FILES,
        ANSWERS,
    ],
    steps: &[
        Step {
            from: M8_DEV_SCHEMA_VERSION,
            sql: MODEL_APPROVAL_SCOPE,
        },
        Step {
            from: M9_STEP2_SCHEMA_VERSION,
            sql: POT_TRUST,
        },
        Step {
            from: M9_STEP3_SCHEMA_VERSION,
            sql: TOOL_GATE,
        },
        Step {
            from: M9_STEP3_GATE_SCHEMA_VERSION,
            sql: READER,
        },
        Step {
            from: M9_STEP3B_SCHEMA_VERSION,
            sql: PROVENANCE,
        },
        Step {
            from: M9_STEP4_SCHEMA_VERSION,
            sql: COMBINATION,
        },
        Step {
            from: M9_STEP5_SCHEMA_VERSION,
            sql: BROWSER_LOGINS,
        },
        Step {
            from: M9_STEP6_SCHEMA_VERSION,
            sql: INSTRUCTION_CLAIMS,
        },
        Step {
            from: M9_CLAIMS_SCHEMA_VERSION,
            sql: APPROVAL_BROWSER_LOGINS,
        },
        Step {
            from: M9_APPROVAL_LOGINS_SCHEMA_VERSION,
            sql: WORK_TOMBSTONES,
        },
        Step {
            from: M9_TOMBSTONES_SCHEMA_VERSION,
            sql: THINKING_MAX,
        },
        Step {
            from: M9_THINKING_SCHEMA_VERSION,
            sql: ORIGIN_RECORDS,
        },
        Step {
            from: M9_ORIGIN_RECORDS_SCHEMA_VERSION,
            sql: DEVICE_REVOCATIONS,
        },
        Step {
            from: M9_DEVICE_REVOCATIONS_SCHEMA_VERSION,
            sql: UPDATES,
        },
        Step {
            from: M10_UPDATES_SCHEMA_VERSION,
            sql: DRAIN_FENCE,
        },
        Step {
            from: M10_DRAIN_FENCE_SCHEMA_VERSION,
            sql: POT_APPEARANCE,
        },
        Step {
            from: POT_APPEARANCE_SCHEMA_VERSION,
            sql: POT_REPLIES,
        },
        Step {
            from: POT_REPLIES_SCHEMA_VERSION,
            sql: POT_MESSAGE_HANDOVERS,
        },
        Step {
            from: POT_MESSAGE_HANDOVERS_SCHEMA_VERSION,
            sql: RUN_CHECKS,
        },
        Step {
            from: RUN_CHECKS_SCHEMA_VERSION,
            sql: COMMAND_DOMAINS,
        },
        Step {
            from: COMMAND_DOMAINS_SCHEMA_VERSION,
            sql: INTERACTION_ANSWERS,
        },
        Step {
            from: INTERACTION_ANSWERS_SCHEMA_VERSION,
            sql: USAGE_ESTIMATED,
        },
        Step {
            from: USAGE_ESTIMATED_SCHEMA_VERSION,
            sql: HANDOVER_RECEIVER_NAME,
        },
        Step {
            from: HANDOVER_RECEIVER_NAME_SCHEMA_VERSION,
            sql: SESSION_CLEANUPS,
        },
        Step {
            from: SESSION_CLEANUPS_SCHEMA_VERSION,
            sql: DELETED_NOTERS,
        },
        Step {
            from: DELETED_NOTERS_SCHEMA_VERSION,
            sql: OPEN_ROOTS_INDEX,
        },
        Step {
            from: OPEN_ROOTS_INDEX_SCHEMA_VERSION,
            sql: OPEN_RESERVATIONS_INDEX,
        },
        Step {
            from: OPEN_RESERVATIONS_INDEX_SCHEMA_VERSION,
            sql: USAGE_DAILY,
        },
        Step {
            from: USAGE_DAILY_SCHEMA_VERSION,
            sql: ACTIVITY_TEXT,
        },
        Step {
            from: ACTIVITY_TEXT_SCHEMA_VERSION,
            sql: UPDATE_ACTIVITY,
        },
        Step {
            from: UPDATE_ACTIVITY_SCHEMA_VERSION,
            sql: CUSTOM_COLORS,
        },
        Step {
            from: CUSTOM_COLORS_SCHEMA_VERSION,
            sql: TRASH,
        },
        Step {
            from: TRASH_SCHEMA_VERSION,
            sql: CHAT_FILES,
        },
        Step {
            from: CHAT_FILES_SCHEMA_VERSION,
            sql: ANSWERS,
        },
    ],
};

/// Create the schema in a new database or step an older one up; refuse one
/// from an earlier release or a newer gateway. Each step reads the version
/// under its own `BEGIN IMMEDIATE` write lock, so two processes opening the
/// same database never both apply it.
pub(super) fn create_schema(connection: &Connection, path: &Path) -> Result<(), String> {
    // Only for the log line: the runner reads the version again under its lock.
    let before: i64 = connection
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap_or(0);
    migrate(connection, path)?;
    if before != 0 && before != SCHEMA_VERSION {
        crate::log::info(&format!(
            "database schema migrated from {before} to {SCHEMA_VERSION}: {}",
            path.display()
        ));
    }
    Ok(())
}

fn migrate(connection: &Connection, path: &Path) -> Result<(), String> {
    pirc_migrations::migrate(connection, &GATEWAY_SCHEMA).map_err(|error| match error {
        Error::Newer { version } => format!(
            "{} has schema version {version}, newer than this gateway's {SCHEMA_VERSION}",
            path.display()
        ),
        Error::Older { .. } => earlier_release(path),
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
    if version != 0 && version < GATEWAY_SCHEMA.oldest() {
        return Err(earlier_release(path));
    }
    Ok(())
}

fn earlier_release(path: &Path) -> String {
    format!(
        "{} was created by an earlier pirc. This version of pirc cannot read it; \
         move or delete the state directory and start fresh (docs/deploy/upgrades.md).",
        path.display()
    )
}
