//! Work that outlives the pot that opened it (plans/pots.md P25;
//! plans/security.md, Steps 2 and 3).
//!
//! When the user deletes a pot, each work session of it that still exists
//! stays open for the user. It keeps a record without a pot, a tombstone:
//! its trust as it was recorded (it only goes down) and the Strict preset.
//! The gate decides that session's calls as the work of a pot under Strict
//! at that trust ([`decide_attempt`]):
//!
//! - an irreversible, outbound or reversible call at external trust waits for
//!   the user's approval card; a read, and any call at clean trust, runs;
//! - a call that reads outside content lowers the tombstone's trust, as it
//!   lowers a pot's work ([`admit`]);
//! - the card has no pot: it names the deleted pot ([`super::gate::EffectApproval::pot_name`])
//!   and belongs to the user's view of the work. Its answer goes to the work
//!   session alone.
//!
//! A tombstone ends when its session is deleted ([`forget`]), and with it the
//! cards and grants of that work. Archiving a pot keeps the pot, so it keeps
//! its works and no tombstone is made.

use pirc_protocol::effect::{Caller, Gate, TrustPreset};
use rusqlite::{Connection, OptionalExtension, params};

use super::gate::{self, Attempt, EffectApproval, Holder, Scope};
use super::trust::{self, InputOrigin, Run, Trust};
use crate::error::{ApiError, ApiResult};
use crate::util::now_ms;

/// The preset every tombstoned work is decided under.
pub const PRESET: TrustPreset = TrustPreset::Strict;

/// A tombstoned work, as the gate reads it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tombstone {
    pub session_id: String,
    pub trust: Trust,
}

/// A deleted pot's works that still have a session: each keeps a tombstone.
/// Call it in the transaction that deletes the pot, after its works were
/// handed over or taken over and before the pot's rows are deleted. Returns
/// how many were kept.
pub fn keep_works_of(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    pot_name: &str,
) -> ApiResult<usize> {
    let name: String = pot_name.chars().take(400).collect();
    Ok(conn.execute(
        "INSERT OR IGNORE INTO pot_work_tombstones(session_id,owner_user,trust,title,
           deleted_pot_name,created_at)
         SELECT w.session_id,w.owner_user,w.trust,w.title,?3,?4 FROM pot_works w
         WHERE w.pot_id=?1 AND w.owner_user=?2
           AND EXISTS(SELECT 1 FROM sessions s WHERE s.id=w.session_id)",
        params![pot_id, owner, name, now_ms()],
    )?)
}

/// The tombstone of `session_id`, if it is a deleted pot's work.
pub fn find(conn: &Connection, owner: &str, session_id: &str) -> ApiResult<Option<Tombstone>> {
    Ok(conn
        .query_row(
            "SELECT trust FROM pot_work_tombstones WHERE session_id=?1 AND owner_user=?2",
            params![session_id, owner],
            |r| r.get::<_, String>(0),
        )
        .optional()?
        .map(|trust| Tombstone {
            session_id: session_id.to_owned(),
            trust: Trust::parse_or_external(Some(&trust)),
        }))
}

/// The tombstone's trust, and the run its call counts as: the user's, who
/// has the work now.
pub fn effective(conn: &Connection, owner: &str, session_id: &str) -> ApiResult<(Trust, Run)> {
    let Some(tombstone) = find(conn, owner, session_id)? else {
        return Err(ApiError::new(
            403,
            "not_pot_work",
            "This session is not work of a deleted pot",
        ));
    };
    Ok((
        tombstone.trust,
        Run {
            wake_id: None,
            origin: InputOrigin::User,
            input: tombstone.trust,
            causal_root: None,
            depth: 0,
        },
    ))
}

/// External input reached the work: its trust goes down. Returns the owner
/// when it changed.
pub fn admit(conn: &Connection, session_id: &str) -> ApiResult<Option<String>> {
    let owner: Option<String> = conn
        .query_row(
            "SELECT owner_user FROM pot_work_tombstones WHERE session_id=?1 AND trust!='external'",
            [session_id],
            |r| r.get(0),
        )
        .optional()?;
    if owner.is_some() {
        conn.execute(
            "UPDATE pot_work_tombstones SET trust='external' WHERE session_id=?1",
            [session_id],
        )?;
    }
    Ok(owner)
}

/// The work's session was deleted: its tombstone, cards and grants end.
pub fn forget(conn: &Connection, session_id: &str) -> rusqlite::Result<()> {
    conn.execute(
        "DELETE FROM pot_work_tombstones WHERE session_id=?1",
        [session_id],
    )?;
    conn.execute(
        "DELETE FROM effect_approvals WHERE pot_id IS NULL AND session_id=?1",
        [session_id],
    )?;
    conn.execute(
        "DELETE FROM effect_grants WHERE pot_id IS NULL AND scope_id=?1",
        [session_id],
    )?;
    Ok(())
}

/// What the gate decided for a tombstoned work's call.
#[derive(Debug)]
#[must_use]
pub enum Verdict {
    Allowed,
    Refused(ApiError),
    /// The user is asked first; the card is recorded.
    Awaiting(Box<EffectApproval>),
}

/// Decide a call of a tombstoned work, `attempt`, under Strict at the work's
/// trust: the preset table, then a card the user answered, or a grant they
/// gave. No permission of a pot is read: there is none; the call is the
/// work's, and work stays open for the user (P25). Call it under the Gateway
/// lock, at the call's admission.
pub fn decide_attempt(conn: &Connection, owner: &str, attempt: &Attempt) -> ApiResult<Verdict> {
    let Scope::WorkSession(session) = &attempt.scope else {
        return Ok(Verdict::Refused(ApiError::new(
            403,
            "not_pot_work",
            "This session is not work of a deleted pot",
        )));
    };
    let (trust, run) = effective(conn, owner, session)?;
    let holder = Holder::TOMBSTONED;
    let verdict = match pirc_protocol::effect::gate(PRESET, trust, attempt.class, Caller::Work) {
        Gate::Run => Verdict::Allowed,
        Gate::Card if attempt.own_card => Verdict::Allowed,
        Gate::Card if attempt.call.args.is_null() => {
            // Arguments the Node could not send: a grant may cover the call,
            // but it is never a card the user could not review.
            if gate::covering_grant(conn, &holder, attempt)?.is_some() {
                Verdict::Allowed
            } else {
                Verdict::Refused(ApiError::new(
                    400,
                    "arguments_too_large",
                    "This call's arguments are too long for the user to review; make a \
                     smaller call",
                ))
            }
        }
        Gate::Card => {
            if gate::consume_matching(conn, &holder, attempt)?.is_some()
                || gate::covering_grant(conn, &holder, attempt)?.is_some()
            {
                Verdict::Allowed
            } else {
                let card = gate::request(conn, owner, &holder, attempt, trust, &run)?;
                return Ok(Verdict::Awaiting(Box::new(card)));
            }
        }
    };
    // Like a pot's work, a call that reads outside content lowers the work's
    // trust when it is let through.
    if matches!(verdict, Verdict::Allowed)
        && (attempt.class == pirc_protocol::effect::EffectClass::RawPageAccess
            || pirc_protocol::effect::tool_admits_external_content(&attempt.call.op))
    {
        admit(conn, session)?;
    }
    Ok(verdict)
}

/// A session's trust as the gate reads it, for the level a call changes.
pub fn level(conn: &Connection, session_id: &str) -> ApiResult<Trust> {
    Ok(trust::stored(
        conn.query_row(
            "SELECT trust FROM pot_work_tombstones WHERE session_id=?1",
            [session_id],
            |r| r.get(0),
        )
        .optional()?,
    ))
}
