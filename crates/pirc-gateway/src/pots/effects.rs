//! The one decision point for a pot's effects (plans/security.md, Step 2).
//!
//! Every effect a pot causes is allowed or refused here, from the pot's current
//! state when the effect is admitted: its state, reach, work locations and
//! their access, DM rules, observe scopes and the approval revision. A request
//! is not authority. Callers hold the Gateway database lock across [`decide`]
//! and the write that admits the effect (a queued instruction, a message and
//! its wakes, a claimed wake, a dispatch claim). A revocation that commits
//! first is seen; one that commits later applies from the pot's next effect on.
//! An effect already admitted finishes, and work a pot opened stays open for
//! the user (P25).
//!
//! [`decide`] records a refusal in the pot's activity as a `loop_guard` row.
//! An allowed effect is recorded by the row its own writer adds
//! (`work_opened`, `dm`, …). [`check`] is the same decision without the
//! record, for early feedback when a request is made.

use rusqlite::Connection;

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::store::{self, Access, DmRule, Pot, PotState, Reach};
use super::threads::pot_name;
use super::work::Work;
use crate::error::{ApiError, ApiResult};

/// One effect of a pot, with what deciding it needs. The pot named next to
/// it in [`decide`] is the one whose permissions authorize it.
#[derive(Clone, Copy, Debug)]
pub enum Effect<'a> {
    /// Open work in a workspace (`pot.work.open`), optionally for an observed
    /// event the pot was reached by.
    OpenWork {
        workspace_id: &'a str,
        event_id: Option<&'a str>,
    },
    /// Deliver an instruction into work the pot coordinates. The first
    /// instruction of an approved start carries the approval's pot revision.
    Instruct {
        work: &'a Work,
        approval_revision: Option<i64>,
    },
    /// Post into the pot's direct thread or a group it is a member of.
    Post { thread_id: &'a str, group: bool },
    /// Message another pot, in a new or an existing DM thread.
    Dm { to: &'a str, root: Option<&'a str> },
    /// Wake a group member by mentioning it.
    Mention {
        to: &'a str,
        thread_id: &'a str,
        root: Option<&'a str>,
    },
    /// Deliver a wake that this pot's DM or group mention queued for another
    /// pot.
    WakePot { to: &'a str, group: bool },
    /// Deliver an observed event's wake to this pot.
    ObserveEvent { event_id: &'a str },
    /// The pot proposes a handover to another pot or the user.
    ProposeHandover { to: Option<&'a str> },
    /// This pot receives a handover the user confirmed.
    TakeHandover,
    /// This pot takes over open work in a handover.
    TakeWork {
        workspace_id: &'a str,
        handover_id: Option<&'a str>,
    },
}

/// What [`decide`] found. A refusal is not an error: callers that go on with
/// other effects (the other mentions of a message, the next queued wake) skip
/// it; the others turn it into their error with [`Decision::into_result`].
#[derive(Debug)]
pub enum Decision {
    Allowed(Box<Pot>),
    Refused(ApiError),
}

impl Decision {
    pub fn into_result(self) -> ApiResult<Pot> {
        match self {
            Self::Allowed(pot) => Ok(*pot),
            Self::Refused(error) => Err(error),
        }
    }
}

pub(super) fn dm_refused() -> ApiError {
    ApiError::new(
        403,
        "dm_refused",
        "Your or their message rules do not allow this",
    )
}

fn inactive(what: &str) -> ApiError {
    ApiError::new(
        409,
        "pot_inactive",
        format!("A paused or archived pot cannot {what}"),
    )
}

/// The rules of a pot's work access, apart from its state.
fn work_access(pot: &Pot, workspace_id: &str) -> Option<ApiError> {
    let permissions = &pot.input.permissions;
    if permissions.reach != Reach::Work {
        return Some(ApiError::new(403, "forbidden", "You may not direct work"));
    }
    let Some(location) = permissions
        .work_locations
        .iter()
        .find(|l| l.workspace_id == workspace_id)
    else {
        return Some(ApiError::new(
            403,
            "forbidden",
            "That is not one of your work locations",
        ));
    };
    (location.access != Access::Write).then(|| {
        ApiError::new(
            403,
            "forbidden",
            "You may only read that location; work needs write access",
        )
    })
}

fn direct_work(pot: &Pot, workspace_id: &str) -> Option<ApiError> {
    if pot.state != PotState::Active {
        return Some(inactive("direct work"));
    }
    work_access(pot, workspace_id)
}

/// Why an active sender may not address a non-archived recipient under both
/// pots' current rules, if it may not. A paused recipient can still queue
/// messages.
fn dm_cause(
    conn: &Connection,
    owner: &str,
    sender: &Pot,
    to: &str,
) -> ApiResult<Option<&'static str>> {
    let receiver = store::read(conn, owner, to)?;
    let dm = &sender.input.permissions.dm;
    let send = match dm.send {
        DmRule::All => true,
        DmRule::Selected => dm.send_to.iter().any(|p| p == to),
        DmRule::Off => false,
    };
    let dm = &receiver.input.permissions.dm;
    let receive = match dm.receive {
        DmRule::All => true,
        DmRule::Selected => dm.receive_from.contains(&sender.id),
        DmRule::Off => false,
    };
    Ok(match (sender.state, receiver.state) {
        (PotState::Paused, _) => Some("the sender is paused"),
        (PotState::Archived, _) => Some("the sender is archived"),
        (_, PotState::Archived) => Some("the receiver is archived"),
        _ if !send => Some("the sender's message rules do not allow it"),
        _ if !receive => Some("the receiver's message rules do not allow it"),
        _ => None,
    })
}

/// A refused effect: the error the caller returns and, for the record, why.
struct Refusal {
    error: ApiError,
    why: String,
}

impl From<ApiError> for Refusal {
    fn from(error: ApiError) -> Self {
        Self {
            why: error.message.clone(),
            error,
        }
    }
}

/// The refusal of `effect` for `pot` as it is now, if any.
fn evaluate(
    conn: &Connection,
    owner: &str,
    pot: &Pot,
    effect: &Effect,
) -> ApiResult<Option<Refusal>> {
    let refusal = match *effect {
        Effect::OpenWork {
            workspace_id,
            event_id,
        } => match direct_work(pot, workspace_id) {
            Some(refusal) => Some(refusal),
            None => match event_id {
                Some(event) if !super::observe::observes(conn, owner, &pot.id, event)? => {
                    Some(ApiError::new(
                        403,
                        "forbidden",
                        "That event is no longer in your observe scopes",
                    ))
                }
                _ => None,
            },
        },
        Effect::Instruct {
            work,
            approval_revision,
        } => {
            if work.state == "taken_over" {
                Some(ApiError::new(
                    409,
                    "taken_over",
                    "The user took this work over",
                ))
            } else if let Some(refusal) = direct_work(pot, &work.workspace_id) {
                Some(refusal)
            } else if approval_revision.is_some_and(|revision| revision != pot.revision) {
                Some(super::approvals::expired())
            } else {
                None
            }
        }
        Effect::Post { .. } => (pot.state != PotState::Active).then(|| inactive("send messages")),
        // The record names the cause; the caller gets the one DM refusal.
        Effect::Dm { to, .. } | Effect::Mention { to, .. } | Effect::WakePot { to, .. } => {
            return Ok(dm_cause(conn, owner, pot, to)?.map(|why| Refusal {
                error: dm_refused(),
                why: why.to_owned(),
            }));
        }
        Effect::ObserveEvent { event_id } => {
            (!super::observe::observes(conn, owner, &pot.id, event_id)?).then(|| {
                ApiError::new(
                    403,
                    "forbidden",
                    "That event is no longer in your observe scopes",
                )
            })
        }
        Effect::ProposeHandover { .. } => {
            (pot.state != PotState::Active).then(|| inactive("propose a handover"))
        }
        Effect::TakeHandover => (pot.state == PotState::Archived)
            .then(|| ApiError::new(409, "pot_archived", "That pot is archived")),
        // Work handed over waits for a paused pot; it acts once resumed.
        Effect::TakeWork { workspace_id, .. } => work_access(pot, workspace_id),
    };
    Ok(refusal.map(Refusal::from))
}

/// How a refusal reads in the pot's activity, if it is kept there. Every
/// refusal is a `loop_guard` row, the kind for effects the Gateway stopped, so
/// no refusal is listed as the effect itself (an opened work, a message). A
/// refused event wake keeps its refusal on the wake itself.
fn record(conn: &Connection, effect: &Effect, why: &str) -> Option<Entry> {
    let entry = |summary: String| Entry::new(Kind::LoopGuard, summary);
    Some(match *effect {
        Effect::OpenWork { workspace_id, .. } => {
            entry(format!("Opening work in {workspace_id} refused: {why}"))
                .toward(Counterpart::Workspace(workspace_id.to_owned()))
        }
        Effect::Instruct { work, .. } => {
            entry(format!("Instruction to \"{}\" refused: {why}", work.title))
                .toward(Counterpart::WorkSession(work.session_id.clone()))
                .refs(Refs {
                    session: Some(work.session_id.clone()),
                    ..Refs::default()
                })
        }
        Effect::Post { thread_id, group } => entry(format!("Message refused: {why}"))
            .toward(if group {
                Counterpart::System
            } else {
                Counterpart::User
            })
            .refs(Refs {
                thread: Some(thread_id.to_owned()),
                ..Refs::default()
            }),
        Effect::Dm { to, root } => {
            entry(format!("Message to {} refused: {why}", pot_name(conn, to)))
                .toward(Counterpart::Pot(to.to_owned()))
                .root(root)
        }
        Effect::Mention {
            to,
            thread_id,
            root,
        } => entry(format!("Did not wake {}: {why}", pot_name(conn, to)))
            .toward(Counterpart::Pot(to.to_owned()))
            .refs(Refs {
                thread: Some(thread_id.to_owned()),
                root: root.map(str::to_owned),
                ..Refs::default()
            })
            .root(root),
        Effect::WakePot { to, group } => {
            let what = if group { "Mention of" } else { "Message to" };
            entry(format!(
                "{what} {} not delivered: {why}",
                pot_name(conn, to)
            ))
            .toward(Counterpart::Pot(to.to_owned()))
        }
        Effect::ObserveEvent { .. } | Effect::TakeHandover => return None,
        Effect::ProposeHandover { to } => {
            entry(format!("Handover refused: {why}")).toward(match to {
                Some(pot) => Counterpart::Pot(pot.to_owned()),
                None => Counterpart::User,
            })
        }
        Effect::TakeWork {
            workspace_id,
            handover_id,
        } => entry(format!("Could not take over work in {workspace_id}: {why}"))
            .toward(Counterpart::Workspace(workspace_id.to_owned()))
            .refs(Refs {
                handover: handover_id.map(str::to_owned),
                ..Refs::default()
            }),
    })
}

/// Decide `effect` of the owner's pot from its current state, and record a
/// refusal. Call it under the lock (and in the transaction) that admits the
/// effect. A refusal recorded inside a transaction the caller rolls back is
/// not kept, so callers decide before they begin one where they can.
pub fn decide(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    effect: &Effect,
) -> ApiResult<Decision> {
    let pot = store::read(conn, owner, pot_id)?;
    let Some(refusal) = evaluate(conn, owner, &pot, effect)? else {
        return Ok(Decision::Allowed(Box::new(pot)));
    };
    if let Some(entry) = record(conn, effect, &refusal.why) {
        activity::log(conn, owner, pot_id, entry)?;
    }
    Ok(Decision::Refused(refusal.error))
}

/// [`decide`], with a refusal as the caller's error.
pub fn require(conn: &Connection, owner: &str, pot_id: &str, effect: &Effect) -> ApiResult<Pot> {
    decide(conn, owner, pot_id, effect)?.into_result()
}

/// The same decision as [`decide`] for early feedback when a request is made;
/// nothing is recorded. It never stands in for [`decide`] at admission.
pub fn check(conn: &Connection, owner: &str, pot_id: &str, effect: &Effect) -> ApiResult<Pot> {
    let pot = store::read(conn, owner, pot_id)?;
    match evaluate(conn, owner, &pot, effect)? {
        Some(refusal) => Err(refusal.error),
        None => Ok(pot),
    }
}
