//! Trust levels of a pot's runs and context (plans/security.md, Step 3; P29,
//! P42).
//!
//! - Every wake (a run) has a typed origin and an input trust, set by the
//!   Gateway when the wake is queued ([`super::runtime::NewWake`]).
//! - The pot's long-lived session context has a trust level. It becomes
//!   external when external input is admitted into it: a wake with external
//!   input when it is delivered, an operation result with external content
//!   ([`admit`]), or a tool of the pot's session that returns external content
//!   ([`Observed`]). It stays external, through compaction, until the user
//!   resets it ([`reset`]); a clean input never resets it.
//! - The effective trust of an effect is external if the context or the input
//!   of the run being handled is external ([`effective`]).
//! - Work a pot opened or instructed keeps its own level: the lowest of what
//!   went into it ([`work_effective`]).
//! - Every shell call (`bash`, `unsandboxed_bash`, `background_task`) brings
//!   outside content in: a command's output can carry whatever it fetched.
//!   So a pot that runs a command has an external context, and so does its
//!   work. This is a pot's normal state (P42), not a fault.
//! - Where the Gateway could not hear a run (a node's link dropped, or the
//!   Gateway itself restarted), the sessions with a run in flight fail closed
//!   and become external: those running when the link dropped, pot sessions
//!   with a wake in flight, and pot work its node reports as running when it
//!   registers again ([`events_lost`], [`gateway_started`],
//!   [`running_at_register`]). Idle work keeps its level: the Gateway itself
//!   records every tool that brings outside content in, when it lets the call
//!   through or answers it, so a lost event loses no level.
//!
//! Provenance is data the Gateway sets; it is never read from text. It is
//! separate from authorization: clean content grants no permission.

use std::collections::{HashMap, HashSet};
use std::sync::Mutex;

pub use pirc_protocol::InputOrigin;
pub use pirc_protocol::effect::{Trust, TrustPreset};
use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use serde::Serialize;
use serde_json::Value;

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::store::{self, Pot, PotState};
use crate::error::{ApiError, ApiResult};
use crate::util::now_ms;

/// The stored name of an origin (`InputOrigin`'s wire name).
pub fn origin_str(origin: InputOrigin) -> &'static str {
    match origin {
        InputOrigin::User => "user",
        InputOrigin::Pot => "pot",
        InputOrigin::Event => "event",
        InputOrigin::SelfInitiated => "self",
        InputOrigin::System => "system",
        InputOrigin::Unknown => "unknown",
    }
}

pub fn parse_origin(value: &str) -> InputOrigin {
    match value {
        "user" => InputOrigin::User,
        "pot" => InputOrigin::Pot,
        "event" => InputOrigin::Event,
        "self" => InputOrigin::SelfInitiated,
        "system" => InputOrigin::System,
        _ => InputOrigin::Unknown,
    }
}

/// A stored level column; anything else is not clean.
pub fn stored(value: Option<String>) -> Trust {
    Trust::parse_or_external(value.as_deref())
}

/// The trust of the pot's session context.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Context {
    pub trust: Trust,
    /// Since when it is external.
    pub external_since: Option<i64>,
    /// When this context started: the pot's creation or the last reset.
    pub started_at: Option<i64>,
}

pub fn context(conn: &Connection, pot_id: &str) -> ApiResult<Context> {
    let (trust, external_since, started_at): (Option<String>, Option<i64>, Option<i64>) = conn
        .query_row(
            "SELECT context_trust,context_external_since,context_started_at
             FROM pot_runtime WHERE pot_id=?1",
            [pot_id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()?
        .unwrap_or((None, None, None));
    Ok(Context {
        trust: stored(trust),
        external_since,
        started_at,
    })
}

/// Admit input of `trust` into the pot's context. External input makes a
/// clean context external, recorded once in the pot's activity with `why`;
/// clean input changes nothing. Returns whether the level changed.
pub fn admit(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    trust: Trust,
    why: &str,
) -> ApiResult<bool> {
    if trust == Trust::Clean {
        return Ok(false);
    }
    let changed = conn.execute(
        "UPDATE pot_runtime SET context_trust='external',context_external_since=?2
         WHERE pot_id=?1 AND context_trust!='external'",
        params![pot_id, now_ms()],
    )? == 1;
    if changed {
        activity::log(
            conn,
            owner,
            pot_id,
            Entry::new(
                Kind::ContextExternal,
                format!("Read outside content: {why}"),
            )
            .toward(Counterpart::System)
            .provenance(None, Some(Trust::External)),
        )?;
    }
    Ok(changed)
}

/// The run a pot is handling: the wake in flight, its origin and its input's
/// trust. With no wake in flight the origin is unknown and the input is not
/// clean.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Run {
    pub wake_id: Option<String>,
    pub origin: InputOrigin,
    pub input: Trust,
    pub causal_root: Option<String>,
    pub depth: i64,
}

pub fn current_run(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<Run> {
    let found: Option<(String, String, String, Option<String>, i64)> = conn
        .query_row(
            "SELECT id,origin,input_trust,causal_root,depth FROM pot_wakes
             WHERE pot_id=?1 AND owner_user=?2 AND state IN ('delivering','delivered')
             ORDER BY COALESCE(delivered_at,created_at) DESC, rowid DESC LIMIT 1",
            params![pot_id, owner],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
        )
        .optional()?;
    Ok(match found {
        Some((id, origin, input, causal_root, depth)) => Run {
            wake_id: Some(id),
            origin: parse_origin(&origin),
            input: Trust::parse_or_external(Some(&input)),
            causal_root,
            depth,
        },
        None => Run {
            wake_id: None,
            origin: InputOrigin::Unknown,
            input: Trust::External,
            causal_root: None,
            depth: 0,
        },
    })
}

/// The effective trust of the pot's next effect: external if its context or
/// the input of the run it handles is, with that run.
pub fn effective(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<(Trust, Run)> {
    let run = current_run(conn, owner, pot_id)?;
    Ok((context(conn, pot_id)?.trust.and(run.input), run))
}

/// The trust of a call made in work the pot opened or instructed: the work's
/// own level, the lowest of what went into it. The run it counts as has the
/// origin of what drives the work (the pot; the user once they took it
/// over) and the causal root of its latest instruction. Work that is not
/// the pot's is refused.
pub fn work_effective(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    session_id: &str,
) -> ApiResult<(Trust, Run)> {
    let found: Option<(String, Option<String>, String, Option<String>)> = conn
        .query_row(
            "SELECT w.trust,w.causal_root,w.state,
               (SELECT i.causal_root FROM pot_work_instructions i WHERE i.work_id=w.id
                ORDER BY i.created_at DESC, i.rowid DESC LIMIT 1)
             FROM pot_works w WHERE w.session_id=?1 AND w.pot_id=?2 AND w.owner_user=?3",
            params![session_id, pot_id, owner],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .optional()?;
    let Some((trust, opened_root, state, instructed_root)) = found else {
        return Err(ApiError::new(
            403,
            "not_pot_work",
            "This session is not work of this pot",
        ));
    };
    let trust = Trust::parse_or_external(Some(&trust));
    Ok((
        trust,
        Run {
            wake_id: None,
            origin: if state == "taken_over" {
                InputOrigin::User
            } else {
                InputOrigin::Pot
            },
            input: trust,
            causal_root: instructed_root.or(opened_root),
            depth: 0,
        },
    ))
}

/// A wake was claimed for delivery: its input enters the context, and the
/// run's trust is recorded on it.
pub(super) fn admit_wake(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    wake_id: &str,
) -> ApiResult<Trust> {
    let (source, input): (String, String) = conn.query_row(
        "SELECT source,input_trust FROM pot_wakes WHERE id=?1",
        [wake_id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    let input = Trust::parse_or_external(Some(&input));
    admit(conn, owner, pot_id, input, &format!("a {source} wake"))?;
    let run = context(conn, pot_id)?.trust.and(input);
    conn.execute(
        "UPDATE pot_wakes SET run_trust=?2 WHERE id=?1",
        params![wake_id, run.as_str()],
    )?;
    Ok(run)
}

/// Tools whose every operation the Gateway answers (`agent_request`): their
/// reads that return outside content are recorded as they are answered,
/// and their changes do not lower the context.
const GATEWAY_ANSWERED: &[&str] = &["schedule", "calendar"];

/// Whether the Node asks the gate before it runs `tool` in a session the
/// gate covers. The gate lowers the level when it lets such a call through
/// ([`super::effects::decide_attempt`]), so the event that starts the call
/// notes nothing: a call that is only proposed, or waits for the user's card,
/// has read nothing.
fn gate_decides(tool: &str) -> bool {
    use pirc_protocol::effect::{Caller, NodeGate, node_gate};
    [Caller::Pot, Caller::Work]
        .into_iter()
        .any(|caller| node_gate(tool, caller) != NodeGate::Run)
}

/// Tools of pot sessions and pot work sessions that returned external
/// content without asking the gate, noticed in the node's event stream and not
/// yet recorded.
///
/// The event listener runs under the event hub's lock, so it only notes the
/// session here; the follower task records it, and every decision for that
/// session records what is noted first ([`Observed::drain`]), so a call the
/// agent makes after the tool is decided on the lowered level. A note is
/// removed only once it is recorded. This is a second record: an event lost
/// while a node's link was down loses no level, since the Gateway records
/// what the gate lets through and what it answers itself.
#[derive(Default)]
pub struct Observed(Mutex<HashMap<String, HashSet<String>>>);

impl Observed {
    fn notes(&self) -> std::sync::MutexGuard<'_, HashMap<String, HashSet<String>>> {
        self.0
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// Note a `pi_event` if it starts a tool whose results may be external
    /// content for a pot or its work. Returns whether a note was added.
    pub fn note(&self, session_id: &str, data: Option<&Value>) -> bool {
        let Some(data) = data else {
            return false;
        };
        if data.get("type").and_then(Value::as_str) != Some("tool_execution_start") {
            return false;
        }
        let Some(tool) = data.get("toolName").and_then(Value::as_str) else {
            return false;
        };
        // The Gateway answers each of [`GATEWAY_ANSWERED`]'s operations
        // itself and records the ones that return outside content.
        if !pirc_protocol::effect::tool_admits_external_content(tool)
            || GATEWAY_ANSWERED.contains(&tool)
            || gate_decides(tool)
        {
            return false;
        }
        self.notes()
            .entry(session_id.to_owned())
            .or_default()
            .insert(tool.to_owned());
        true
    }

    /// Record what was noted for `session_id`. Returns the owner whose
    /// clients should hear of a change. A note that could not be recorded
    /// stays for the next decision.
    pub fn drain(&self, conn: &Connection, session_id: &str) -> ApiResult<Option<String>> {
        let tools: Vec<String> = self
            .notes()
            .get(session_id)
            .map(|tools| tools.iter().cloned().collect())
            .unwrap_or_default();
        let mut changed = None;
        for tool in tools {
            if let Some(owner) = admit_session_tool(conn, session_id, &tool)? {
                changed = Some(owner);
            }
            let mut notes = self.notes();
            if let Some(left) = notes.get_mut(session_id) {
                left.remove(&tool);
                if left.is_empty() {
                    notes.remove(session_id);
                }
            }
        }
        Ok(changed)
    }

    /// Whether anything is noted and not yet recorded for `session_id`.
    #[cfg(test)]
    pub fn pending(&self, session_id: &str) -> bool {
        self.notes().contains_key(session_id)
    }
}

/// Record what [`Observed`] noted for `session_id` before a decision or a
/// read of its trust.
pub fn drain_observed(app: &crate::app::App, conn: &Connection, session_id: &str) -> ApiResult<()> {
    if let Some(observed) = app.slots.get::<Observed>()
        && let Some(owner) = observed.drain(conn, session_id)?
    {
        app.pots_changed(&owner);
        app.activity_changed(&owner);
    }
    Ok(())
}

/// A session ran a tool: when its results are external content, a pot's
/// own session lowers the pot's context and a pot's work session lowers the
/// work's trust. Returns the owner when a level changed.
pub fn admit_session_tool(
    conn: &Connection,
    session_id: &str,
    tool: &str,
) -> ApiResult<Option<String>> {
    if !pirc_protocol::effect::tool_admits_external_content(tool) {
        return Ok(None);
    }
    admit_session(conn, session_id, &format!("used {tool}"))
}

/// Whether `session_id` is a pot's: its own session, also one a trust reset
/// left behind, or work it opened or instructed, also once the pot is
/// deleted.
pub fn of_a_pot(conn: &Connection, session_id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM pot_runtime WHERE session_id=?1)
             OR EXISTS(SELECT 1 FROM pot_past_sessions WHERE session_id=?1)
             OR EXISTS(SELECT 1 FROM pot_works WHERE session_id=?1)
             OR EXISTS(SELECT 1 FROM pot_work_tombstones WHERE session_id=?1)",
        [session_id],
        |r| r.get(0),
    )?)
}

/// External input reached `session_id`: a pot's own session lowers the
/// pot's context, a pot's work session (also one whose pot was deleted) the
/// work's trust. Other sessions
/// have no level here. Returns the owner when a level changed.
pub fn admit_session(conn: &Connection, session_id: &str, why: &str) -> ApiResult<Option<String>> {
    if let Some((owner, pot_id)) = super::runtime::pot_of(conn, session_id) {
        let changed = admit(conn, &owner, &pot_id, Trust::External, why)?;
        return Ok(changed.then_some(owner));
    }
    let work: Option<String> = conn
        .query_row(
            "SELECT owner_user FROM pot_works WHERE session_id=?1 AND trust!='external'",
            [session_id],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(owner) = &work {
        conn.execute(
            "UPDATE pot_works SET trust='external',updated_at=?2 WHERE session_id=?1",
            params![session_id, now_ms()],
        )?;
        return Ok(Some(owner.clone()));
    }
    // Work whose pot was deleted keeps its own level.
    super::tombstone::admit(conn, session_id)
}

/// Mark `sessions` external with `why`; the owners whose levels changed.
fn fail_closed(conn: &Connection, mut sessions: Vec<String>, why: &str) -> ApiResult<Vec<String>> {
    sessions.sort();
    sessions.dedup();
    let mut owners = Vec::new();
    for session in sessions {
        if let Some(owner) = admit_session(conn, &session, why)? {
            owners.push(owner);
        }
    }
    owners.sort();
    owners.dedup();
    Ok(owners)
}

/// Pot sessions with a wake in flight, on `node_id` or on any node.
fn pot_sessions_in_flight(conn: &Connection, node_id: Option<&str>) -> ApiResult<Vec<String>> {
    Ok(conn
        .prepare(
            "SELECT r.session_id FROM pot_runtime r
             JOIN sessions s ON s.id=r.session_id
             WHERE (?1 IS NULL OR s.node_id=?1) AND EXISTS (
               SELECT 1 FROM pot_wakes w WHERE w.pot_id=r.pot_id
                 AND w.state IN ('delivering','delivered'))",
        )?
        .query_map([node_id], |r| r.get(0))?
        .collect::<Result<_, _>>()?)
}

/// A node's link dropped: the tool events of the runs it had in flight may
/// be lost (the Node does not replay them), so those sessions fail closed.
/// `running` are its sessions with a run in flight when the link dropped;
/// pot sessions with a wake in flight on that node count too. Returns the
/// owners whose levels changed.
pub fn events_lost(conn: &Connection, node_id: &str, running: &[String]) -> ApiResult<Vec<String>> {
    let mut sessions = pot_sessions_in_flight(conn, Some(node_id))?;
    sessions.extend(running.iter().cloned());
    fail_closed(conn, sessions, "its node's link dropped during a run")
}

/// The Gateway started: the events of every run that was in flight while
/// it was down are lost. Every pot with a wake in flight fails closed. Runs
/// before any request is served. Pot work with a run is found when its node
/// registers ([`running_at_register`]).
pub fn gateway_started(conn: &Connection) -> ApiResult<Vec<String>> {
    let sessions = pot_sessions_in_flight(conn, None)?;
    fail_closed(
        conn,
        sessions,
        "the Gateway restarted while it may have been running",
    )
}

/// A node registered, after its link dropped or the Gateway restarted, and
/// sent its first report of open runs: `running` are its sessions with a run.
/// What those runs did while the Gateway could not hear them is unknown, so
/// the pot work among them, also of a deleted pot, fails closed. A run that
/// starts once the node has registered is not in that report. Pot sessions
/// are not decided here: their wakes cover them ([`events_lost`],
/// [`gateway_started`]).
pub fn running_at_register(conn: &Connection, running: &[String]) -> ApiResult<Vec<String>> {
    let work = running
        .iter()
        .filter(|session| super::runtime::pot_of(conn, session).is_none())
        .cloned()
        .collect();
    fail_closed(
        conn,
        work,
        "it was running while its node was not connected",
    )
}

/// The user resets the pot's trust: a fresh context. The old session stays
/// readable but is never in the model's context again, and no summary is
/// carried over; the next wake starts a new session. Notes and reminders
/// keep their own levels. The pot's revision goes up, as with a settings
/// change, so every approval and grant made in the old context ends.
/// Refused while a wake is in flight, so the run in progress ends in the
/// context it started in.
pub fn reset(conn: &mut Connection, owner: &str, pot_id: &str, revision: i64) -> ApiResult<Pot> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let pot = store::read(&tx, owner, pot_id)?;
    if pot.revision != revision {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            "The pot changed; reload it and try again",
        ));
    }
    if pot.state == PotState::Archived {
        return Err(ApiError::new(
            409,
            "pot_archived",
            "Restore the pot before resetting its trust",
        ));
    }
    let busy: bool = tx.query_row(
        "SELECT EXISTS(SELECT 1 FROM pot_wakes WHERE pot_id=?1 AND state IN ('delivering','delivered'))",
        [pot_id],
        |r| r.get(0),
    )?;
    if busy {
        return Err(ApiError::new(
            409,
            "pot_working",
            "The pot is answering; reset its trust when it is done",
        ));
    }
    let now = now_ms();
    if let Some(session) = &pot.session_id {
        tx.execute(
            "INSERT OR IGNORE INTO pot_past_sessions(session_id,pot_id,ended_at) VALUES(?1,?2,?3)",
            params![session, pot_id, now],
        )?;
    }
    tx.execute(
        "UPDATE pot_runtime SET session_id=NULL,context_trust='clean',context_external_since=NULL,
          context_started_at=?2 WHERE pot_id=?1",
        params![pot_id, now],
    )?;
    tx.execute(
        "UPDATE pots SET revision=revision+1,updated_at=?2 WHERE id=?1",
        params![pot_id, now],
    )?;
    super::autonomy::clear_applied(&tx, pot_id)?;
    // Addresses given in the old context are not given to the new one (P41).
    tx.execute("DELETE FROM pot_known_urls WHERE pot_id=?1", [pot_id])?;
    activity::log(
        &tx,
        owner,
        pot_id,
        Entry::new(
            Kind::TrustReset,
            "The user reset trust: a fresh context, the conversation is not remembered",
        )
        .toward(Counterpart::User)
        .refs(Refs {
            session: pot.session_id.clone(),
            ..Refs::default()
        })
        .provenance(Some(InputOrigin::User), Some(Trust::Clean)),
    )?;
    let pot = store::read(&tx, owner, pot_id)?;
    tx.commit()?;
    Ok(pot)
}

/// Sessions the pot left behind at a reset, for deleting the pot.
pub fn past_sessions(conn: &Connection, pot_id: &str) -> ApiResult<Vec<String>> {
    Ok(conn
        .prepare("SELECT session_id FROM pot_past_sessions WHERE pot_id=?1 ORDER BY ended_at")?
        .query_map([pot_id], |r| r.get(0))?
        .collect::<Result<_, _>>()?)
}
