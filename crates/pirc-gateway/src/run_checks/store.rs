//! The rows of verification checks: a project's declared checks and the rounds
//! that ran them (`schema.sql`).

use pirc_protocol::run_checks::{CheckResult, CheckSpec, DEFAULT_TIMEOUT_SECONDS};
use rusqlite::{Connection, OptionalExtension, Row, params};
use serde_json::{Value, json};

use super::verdict::{self, Outcome};
use crate::db::atomic;
use crate::error::{ApiError, ApiResult};

/// The rounds kept for a session; the oldest are dropped when one is added.
pub const ROUNDS_KEPT: i64 = 30;
/// The time a round may take beyond its checks' own timeouts (starting the
/// session's agent, the report on its way back).
pub const DEADLINE_SLACK_MS: i64 = 120_000;

/// A project's declared checks.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Settings {
    /// 0 until the owner declares anything; then it only goes up.
    pub revision: i64,
    pub timeout_seconds: u32,
    pub checks: Vec<CheckSpec>,
    pub updated_at: Option<i64>,
}

impl Settings {
    pub fn to_json(&self) -> Value {
        let mut body = json!({
            "revision": self.revision,
            "timeoutSeconds": self.timeout_seconds,
            "checks": self.checks,
            "limits": {
                "maxChecks": pirc_protocol::run_checks::MAX_CHECKS,
                "nameMaxChars": pirc_protocol::run_checks::NAME_MAX_CHARS,
                "commandMaxChars": pirc_protocol::run_checks::COMMAND_MAX_CHARS,
                "defaultTimeoutSeconds": DEFAULT_TIMEOUT_SECONDS,
                "minTimeoutSeconds": pirc_protocol::run_checks::MIN_TIMEOUT_SECONDS,
                "maxTimeoutSeconds": pirc_protocol::run_checks::MAX_TIMEOUT_SECONDS,
                "outputTailBytes": pirc_protocol::run_checks::OUTPUT_TAIL_BYTES,
            },
        });
        if let Some(at) = self.updated_at {
            body["updatedAt"] = json!(at);
        }
        body
    }
}

/// The checks `owner` declared for a workspace (none, until they declare
/// some). Each account has its own.
pub fn settings(conn: &Connection, workspace_id: &str, owner: &str) -> ApiResult<Settings> {
    let row = conn
        .query_row(
            "SELECT revision, timeout_seconds, checks_json, updated_at FROM workspace_checks WHERE workspace_id=?1 AND owner_user=?2",
            params![workspace_id, owner],
            |row| {
                Ok((
                    row.get::<_, i64>(0)?,
                    row.get::<_, u32>(1)?,
                    row.get::<_, String>(2)?,
                    row.get::<_, i64>(3)?,
                ))
            },
        )
        .optional()?;
    Ok(match row {
        Some((revision, timeout_seconds, checks, updated_at)) => Settings {
            revision,
            timeout_seconds,
            checks: serde_json::from_str(&checks).map_err(|_| ApiError::internal())?,
            updated_at: Some(updated_at),
        },
        None => Settings {
            revision: 0,
            timeout_seconds: DEFAULT_TIMEOUT_SECONDS,
            checks: Vec::new(),
            updated_at: None,
        },
    })
}

/// Replace the checks `owner` declared for a workspace (already validated). With
/// `expected`, the revision the editor read: a different one is 409
/// `stale_checks`, so two editors never overwrite each other unseen.
pub fn put_settings(
    conn: &Connection,
    workspace_id: &str,
    owner: &str,
    expected: Option<i64>,
    checks: &[CheckSpec],
    timeout_seconds: u32,
    now: i64,
) -> ApiResult<Settings> {
    atomic(conn, |conn| {
        let current = settings(conn, workspace_id, owner)?;
        if expected.is_some_and(|revision| revision != current.revision) {
            return Err(ApiError::new(
                409,
                "stale_checks",
                "The checks changed since they were read",
            ));
        }
        let revision = current.revision + 1;
        conn.execute(
            "INSERT INTO workspace_checks(workspace_id, owner_user, revision, timeout_seconds, checks_json, updated_at)
             VALUES(?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(workspace_id, owner_user) DO UPDATE SET revision=excluded.revision,
               timeout_seconds=excluded.timeout_seconds, checks_json=excluded.checks_json,
               updated_at=excluded.updated_at",
            params![
                workspace_id,
                owner,
                revision,
                timeout_seconds,
                serde_json::to_string(checks).map_err(|_| ApiError::internal())?,
                now
            ],
        )?;
        settings(conn, workspace_id, owner)
    })
}

/// How a round was started.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Trigger {
    /// Automatically, when the run ended `succeeded`.
    RunEnded,
    /// The owner asked for the checks again.
    Again,
}

impl Trigger {
    fn column(self) -> &'static str {
        match self {
            Self::RunEnded => "run_ended",
            Self::Again => "again",
        }
    }

    fn name(self) -> &'static str {
        match self {
            Self::RunEnded => "runEnded",
            Self::Again => "again",
        }
    }
}

/// One round of checks for one run.
#[derive(Clone, Debug)]
pub struct Round {
    pub id: String,
    pub session_id: String,
    pub run_id: String,
    pub seq: i64,
    pub trigger: Trigger,
    pub outcome: Outcome,
    pub reason: Option<String>,
    pub settings_revision: i64,
    pub timeout_seconds: u32,
    pub checks: Vec<CheckSpec>,
    pub results: Vec<CheckResult>,
    pub started_at: i64,
    pub finished_at: Option<i64>,
}

const COLUMNS: &str = "id, session_id, run_id, seq, trigger, outcome, reason, settings_revision, timeout_seconds, checks_json, results_json, started_at, finished_at";

impl Round {
    fn from_row(row: &Row<'_>) -> rusqlite::Result<Self> {
        let bad = |column: usize| {
            rusqlite::Error::FromSqlConversionFailure(
                column,
                rusqlite::types::Type::Text,
                "not a round".into(),
            )
        };
        let checks: String = row.get(9)?;
        let results: Option<String> = row.get(10)?;
        let outcome: String = row.get(5)?;
        let trigger: String = row.get(4)?;
        Ok(Self {
            id: row.get(0)?,
            session_id: row.get(1)?,
            run_id: row.get(2)?,
            seq: row.get(3)?,
            trigger: match trigger.as_str() {
                "run_ended" => Trigger::RunEnded,
                "again" => Trigger::Again,
                _ => return Err(bad(4)),
            },
            outcome: Outcome::parse(&outcome).ok_or_else(|| bad(5))?,
            reason: row.get(6)?,
            settings_revision: row.get(7)?,
            timeout_seconds: row.get(8)?,
            checks: serde_json::from_str(&checks).map_err(|_| bad(9))?,
            results: match results {
                Some(text) => serde_json::from_str(&text).map_err(|_| bad(10))?,
                None => Vec::new(),
            },
            started_at: row.get(11)?,
            finished_at: row.get(12)?,
        })
    }

    /// The round as the API shows it. With `output` false each result leaves
    /// out its output tail (the snapshot's compact form).
    pub fn to_json(&self, output: bool) -> Value {
        let mut results = serde_json::to_value(&self.results).unwrap_or_else(|_| json!([]));
        if !output && let Some(items) = results.as_array_mut() {
            for item in items {
                if let Some(item) = item.as_object_mut() {
                    item.remove("output");
                }
            }
        }
        let mut body = json!({
            "roundId": self.id,
            "runId": self.run_id,
            "seq": self.seq,
            "trigger": self.trigger.name(),
            "outcome": self.outcome.as_str(),
            "settingsRevision": self.settings_revision,
            "timeoutSeconds": self.timeout_seconds,
            "startedAt": self.started_at,
            "checks": self.checks,
            "results": results,
        });
        if let Some(reason) = &self.reason {
            body["reason"] = json!(reason);
        }
        if let Some(at) = self.finished_at {
            body["finishedAt"] = json!(at);
        }
        if let Some(counts) = verdict::totals(&self.results) {
            body["counts"] = json!(counts);
        }
        body
    }
}

/// Open a round for a run: `None` for an automatic round when the run has a
/// round already, so that one made (and perhaps refused by the busy node)
/// after the owner asked does not hide theirs. The rounds past
/// [`ROUNDS_KEPT`] of the session are dropped.
pub fn open_round(
    conn: &Connection,
    session_id: &str,
    run_id: &str,
    trigger: Trigger,
    settings: &Settings,
    now: i64,
) -> ApiResult<Option<Round>> {
    atomic(conn, |conn| {
        if trigger == Trigger::RunEnded {
            let made: bool = conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM run_check_rounds WHERE session_id=?1 AND run_id=?2)",
                params![session_id, run_id],
                |row| row.get(0),
            )?;
            if made {
                return Ok(None);
            }
        }
        let seq: i64 = conn.query_row(
            "SELECT COALESCE(MAX(seq), 0) + 1 FROM run_check_rounds WHERE session_id=?1 AND run_id=?2",
            params![session_id, run_id],
            |row| row.get(0),
        )?;
        let id = crate::util::new_id("chk");
        let deadline = now
            + i64::from(settings.timeout_seconds) * 1000 * settings.checks.len().max(1) as i64
            + DEADLINE_SLACK_MS;
        conn.execute(
            "INSERT INTO run_check_rounds(id, session_id, run_id, seq, trigger, outcome, settings_revision, timeout_seconds, checks_json, started_at, deadline_at)
             VALUES(?1, ?2, ?3, ?4, ?5, 'checking', ?6, ?7, ?8, ?9, ?10)",
            params![
                id,
                session_id,
                run_id,
                seq,
                trigger.column(),
                settings.revision,
                settings.timeout_seconds,
                serde_json::to_string(&settings.checks).map_err(|_| ApiError::internal())?,
                now,
                deadline
            ],
        )?;
        conn.execute(
            "DELETE FROM run_check_rounds WHERE session_id=?1 AND id NOT IN
             (SELECT id FROM run_check_rounds WHERE session_id=?1 ORDER BY started_at DESC, rowid DESC LIMIT ?2)",
            params![session_id, ROUNDS_KEPT],
        )?;
        Ok(Some(round(conn, &id)?.ok_or_else(ApiError::internal)?))
    })
}

/// A round by its id.
pub fn round(conn: &Connection, id: &str) -> ApiResult<Option<Round>> {
    Ok(conn
        .query_row(
            &format!("SELECT {COLUMNS} FROM run_check_rounds WHERE id=?1"),
            [id],
            Round::from_row,
        )
        .optional()?)
}

/// What a round ended with: its outcome, why (for `unknown`) and what the node
/// returned.
pub struct Ending {
    pub outcome: Outcome,
    pub reason: Option<&'static str>,
    pub results: Vec<CheckResult>,
}

impl Ending {
    pub fn unknown(reason: &'static str) -> Self {
        Self {
            outcome: Outcome::Unknown,
            reason: Some(reason),
            results: Vec::new(),
        }
    }
}

/// End a round that is `checking`, or `unknown` because its result was lost
/// (`node_offline`, `node_lost`, `no_answer` or `gateway_restarted`: a report that came after
/// the round was given up on is still what that round returned). A round that has
/// a real outcome, or that was stopped, is never changed. The new state of
/// the round, or `None`.
pub fn finish_round(
    conn: &Connection,
    id: &str,
    ending: &Ending,
    now: i64,
) -> ApiResult<Option<Round>> {
    let results = if ending.results.is_empty() {
        None
    } else {
        Some(serde_json::to_string(&ending.results).map_err(|_| ApiError::internal())?)
    };
    let changed = conn.execute(
        "UPDATE run_check_rounds SET outcome=?2, reason=?3, results_json=?4, finished_at=?5
         WHERE id=?1 AND (outcome='checking'
           OR (outcome='unknown' AND reason IN ('node_offline','node_lost','no_answer','gateway_restarted')))",
        params![id, ending.outcome.as_str(), ending.reason, results, now],
    )?;
    if changed == 0 {
        return Ok(None);
    }
    round(conn, id)
}

/// The sessions with a round that is still `checking`, ended as `unknown`
/// for `reason`. `node_id` limits it to the sessions of one node; `before`
/// to the rounds whose deadline has passed.
fn give_up(
    conn: &Connection,
    node_id: Option<&str>,
    before: Option<i64>,
    reason: &'static str,
    now: i64,
) -> ApiResult<Vec<(String, String)>> {
    atomic(conn, |conn| {
        let mut statement = conn.prepare(
            "SELECT r.id, r.session_id FROM run_check_rounds r JOIN sessions s ON s.id=r.session_id
             WHERE r.outcome='checking' AND (?1 IS NULL OR s.node_id=?1) AND (?2 IS NULL OR r.deadline_at<?2)",
        )?;
        let open: Vec<(String, String)> = statement
            .query_map(params![node_id, before], |row| {
                Ok((row.get(0)?, row.get(1)?))
            })?
            .collect::<Result<_, _>>()?;
        for (id, _) in &open {
            conn.execute(
                "UPDATE run_check_rounds SET outcome='unknown', reason=?2, finished_at=?3 WHERE id=?1 AND outcome='checking'",
                params![id, reason, now],
            )?;
        }
        Ok(open)
    })
}

/// The rounds of a node's sessions that were running when its link dropped.
pub fn lose_node(conn: &Connection, node_id: &str, now: i64) -> ApiResult<Vec<(String, String)>> {
    give_up(conn, Some(node_id), None, verdict::reason::NODE_LOST, now)
}

/// The rounds that were running when the Gateway stopped.
pub fn lose_all(conn: &Connection, now: i64) -> ApiResult<Vec<(String, String)>> {
    give_up(conn, None, None, verdict::reason::GATEWAY_RESTARTED, now)
}

/// The rounds past their deadline.
pub fn expire(conn: &Connection, now: i64) -> ApiResult<Vec<(String, String)>> {
    give_up(conn, None, Some(now), verdict::reason::NO_ANSWER, now)
}

/// The newest round of a run.
pub fn newest(conn: &Connection, session_id: &str, run_id: &str) -> ApiResult<Option<Round>> {
    Ok(conn
        .query_row(
            &format!(
                "SELECT {COLUMNS} FROM run_check_rounds WHERE session_id=?1 AND run_id=?2 ORDER BY seq DESC LIMIT 1"
            ),
            params![session_id, run_id],
            Round::from_row,
        )
        .optional()?)
}

/// The run the session's newest round belongs to.
pub fn newest_run(conn: &Connection, session_id: &str) -> ApiResult<Option<String>> {
    Ok(conn
        .query_row(
            "SELECT run_id FROM run_check_rounds WHERE session_id=?1 ORDER BY started_at DESC, rowid DESC LIMIT 1",
            [session_id],
            |row| row.get(0),
        )
        .optional()?)
}

/// The rounds of a run, newest first.
pub fn rounds_of(conn: &Connection, session_id: &str, run_id: &str) -> ApiResult<Vec<Round>> {
    let mut statement = conn.prepare(&format!(
        "SELECT {COLUMNS} FROM run_check_rounds WHERE session_id=?1 AND run_id=?2 ORDER BY seq DESC"
    ))?;
    let rounds = statement
        .query_map(params![session_id, run_id], Round::from_row)?
        .collect::<Result<_, _>>()?;
    Ok(rounds)
}

/// Whether a round of the session is running.
pub fn has_open(conn: &Connection, session_id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM run_check_rounds WHERE session_id=?1 AND outcome='checking')",
        [session_id],
        |row| row.get(0),
    )?)
}
