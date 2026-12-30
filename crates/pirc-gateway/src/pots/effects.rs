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
//! [`decide`] records a refusal in the pot's activity as a `refused` row.
//! An allowed effect is recorded by the row its own writer adds
//! (`work_opened`, `dm`, …). [`check`] is the same decision without the
//! record, for early feedback when a request is made.
//!
//! The gate (plans/security.md, Step 3) is part of the same decision: a pot's
//! own attempt ([`decide_attempt`]: a call of one of its operations or
//! tools, or a tool call of work it opened or instructed) is first decided on
//! permissions like any effect, then on its effect class, its effective trust
//! and the pot's trust preset. A pot's own call has the pot's effective trust
//! and is classified for [`Caller::Pot`]; a work session's call has the
//! work's trust and is classified for [`Caller::Work`]. The preset table may let it
//! run, or turn it into an approval card ([`super::gate`]); it never widens a
//! permission, and a missing permission, an unsupported operation or a stale
//! revision is a refusal, never a card. Deliveries (a queued wake, a
//! confirmed handover) are decided on permissions only: the pot did not
//! attempt them in the run that admits them.

use super::activity_text::Text;
use rusqlite::Connection;

use pirc_protocol::effect::{Caller, EffectClass, Gate};

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::gate::{self, Attempt, EffectApproval, Scope};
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
    /// pot. For a group mention, `group` is the group's thread: the receiver
    /// must still be a member of it.
    WakePot { to: &'a str, group: Option<&'a str> },
    /// Deliver an observed event's wake to this pot.
    ObserveEvent { event_id: &'a str },
    /// The pot reads an observed event's content (`pot.observe.read`). Only
    /// an active pot whose reach and observe scopes cover the event now may.
    ObserveRead { event_id: &'a str },
    /// The pot writes a note on an observed event, and may tell the user
    /// (`pot.observe.note`). Decided like [`Effect::ObserveRead`].
    ObserveNote { event_id: &'a str },
    /// The pot proposes a handover to another pot or the user.
    ProposeHandover { to: Option<&'a str> },
    /// This pot receives a handover the user confirmed.
    TakeHandover,
    /// This pot takes over open work in a handover.
    TakeWork {
        workspace_id: &'a str,
        handover_id: Option<&'a str>,
    },
    /// The pot changes its own state (`what` it does: "write a note", "set a
    /// reminder", …).
    Internal { what: &'a str },
    /// The pot's own session uses one of the user's features: a schedule or
    /// a calendar proposal (`what` it does: "pause a schedule", …).
    Feature { what: &'a str },
    /// The agent runtime reports that the pot moved to a fallback model.
    Fallback,
    /// The pot's own session runs one of its tools: the Node asked before
    /// the call ([`super::tool_gate`]).
    UseTool { tool: &'a str },
    /// Work the pot opened or instructed runs a tool or uses a feature. Work
    /// stays open for the user when the pot is paused or its permissions
    /// narrow (P25): no permission of the pot refuses it, only the gate
    /// decides.
    WorkCall,
    /// The pot asks the user for more budget.
    BudgetRequest,
}

/// What [`decide`] found. A refusal is not an error: callers that go on with
/// other effects (the other mentions of a message, the next queued wake) skip
/// it; the others turn it into their error with [`Decision::into_result`].
/// Only [`decide_attempt`] answers [`Decision::AwaitingApproval`]; every other
/// caller treats it as not allowed.
#[derive(Debug)]
#[must_use]
pub enum Decision {
    Allowed(Box<Pot>),
    Refused(ApiError),
    /// The gate asked the user first; the call waits for the answer.
    AwaitingApproval(Box<EffectApproval>),
}

impl Decision {
    pub fn into_result(self) -> ApiResult<Pot> {
        match self {
            Self::Allowed(pot) => Ok(*pot),
            Self::Refused(error) => Err(error),
            Self::AwaitingApproval(_) => Err(ApiError::new(
                409,
                "awaiting_approval",
                "This waits for the user's approval",
            )),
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

fn out_of_scope() -> ApiError {
    ApiError::new(
        403,
        "forbidden",
        "That event is no longer in your observe scopes",
    )
}

/// Why the pot may not use an event that reached it (`what` it does with
/// it), if it may not: the pot is active, and its reach and observe scopes
/// cover the event now.
fn observed_now(
    conn: &Connection,
    owner: &str,
    pot: &Pot,
    event_id: &str,
    what: &str,
) -> ApiResult<Option<ApiError>> {
    if pot.state != PotState::Active {
        return Ok(Some(inactive(what)));
    }
    Ok((!super::observe::observes(conn, owner, &pot.id, event_id)?).then(out_of_scope))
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

/// Whether `pot` may read what `work` produced (`pot.work.status`): the pot
/// is active, the work is not taken over, and its location is still one the
/// pot directs work in under the same rules as an instruction.
pub fn may_read_work(pot: &Pot, work: &Work) -> bool {
    work.state != "taken_over" && direct_work(pot, &work.workspace_id).is_none()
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
                    Some(out_of_scope())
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
        Effect::WakePot {
            to,
            group: Some(thread_id),
        } if !super::threads::is_group_member(conn, thread_id, to)? => {
            return Ok(Some(Refusal {
                error: ApiError::new(
                    403,
                    "not_a_member",
                    "You are no longer a member of that group",
                ),
                why: "the receiver is no longer in the group".to_owned(),
            }));
        }
        Effect::Dm { to, .. } | Effect::Mention { to, .. } | Effect::WakePot { to, .. } => {
            return Ok(dm_cause(conn, owner, pot, to)?.map(|why| Refusal {
                error: dm_refused(),
                why: why.to_owned(),
            }));
        }
        Effect::ObserveEvent { event_id } => {
            (!super::observe::observes(conn, owner, &pot.id, event_id)?).then(out_of_scope)
        }
        Effect::ObserveRead { event_id } => {
            observed_now(conn, owner, pot, event_id, "read an observed event")?
        }
        Effect::ObserveNote { event_id } => {
            observed_now(conn, owner, pot, event_id, "note an observation")?
        }
        Effect::ProposeHandover { .. } => {
            (pot.state != PotState::Active).then(|| inactive("propose a handover"))
        }
        Effect::TakeHandover => (pot.state == PotState::Archived)
            .then(|| ApiError::new(409, "pot_archived", "That pot is archived")),
        // Work handed over waits for a paused pot; it acts once resumed.
        Effect::TakeWork { workspace_id, .. } => work_access(pot, workspace_id),
        Effect::Internal { what } | Effect::Feature { what } => {
            (pot.state != PotState::Active).then(|| inactive(what))
        }
        Effect::UseTool { tool } => {
            (pot.state != PotState::Active).then(|| inactive(&format!("use {tool}")))
        }
        Effect::WorkCall => None,
        // The run in progress finishes its reply (P25); its model fallback
        // is a record of what its runtime did.
        Effect::Fallback => (pot.state == PotState::Archived)
            .then(|| ApiError::new(409, "pot_archived", "That pot is archived")),
        Effect::BudgetRequest => (pot.state == PotState::Archived).then(|| {
            ApiError::new(
                409,
                "pot_archived",
                "Restore the pot before asking for budget",
            )
        }),
    };
    Ok(refusal.map(Refusal::from))
}

/// How a refusal reads in the pot's activity, if it is kept there. Every
/// refusal is a `refused` row, so no refusal is listed as the effect itself
/// (an opened work, a message). A refused event wake keeps its refusal on the
/// wake itself.
fn record(conn: &Connection, effect: &Effect, why: &Refusal) -> Option<Entry> {
    let entry = |text: Text| Entry::new(Kind::Refused, text);
    let code = why.error.code.to_owned();
    let reason = why.why.clone();
    Some(match *effect {
        Effect::OpenWork { workspace_id, .. } => entry(Text::OpenWorkRefused {
            workspace: workspace_id.to_owned(),
            code,
            reason,
        })
        .toward(Counterpart::Workspace(workspace_id.to_owned())),
        Effect::Instruct { work, .. } => entry(Text::InstructionRefused {
            title: work.title.clone(),
            code,
            reason,
        })
        .toward(Counterpart::WorkSession(work.session_id.clone()))
        .refs(Refs {
            session: Some(work.session_id.clone()),
            ..Refs::default()
        }),
        Effect::Post { thread_id, group } => entry(Text::MessageRefused { code, reason })
            .toward(if group {
                Counterpart::System
            } else {
                Counterpart::User
            })
            .refs(Refs {
                thread: Some(thread_id.to_owned()),
                ..Refs::default()
            }),
        Effect::Dm { to, root } => entry(Text::MessageToPotRefused {
            name: pot_name(conn, to),
            code,
            reason,
        })
        .toward(Counterpart::Pot(to.to_owned()))
        .root(root),
        Effect::Mention {
            to,
            thread_id,
            root,
        } => entry(Text::PotNotWoken {
            name: pot_name(conn, to),
            code,
            reason,
        })
        .toward(Counterpart::Pot(to.to_owned()))
        .refs(Refs {
            thread: Some(thread_id.to_owned()),
            root: root.map(str::to_owned),
            ..Refs::default()
        })
        .root(root),
        Effect::WakePot { to, group } => {
            let name = pot_name(conn, to);
            entry(if group.is_some() {
                Text::MentionNotDelivered { name, code, reason }
            } else {
                Text::MessageNotDelivered { name, code, reason }
            })
            .toward(Counterpart::Pot(to.to_owned()))
        }
        Effect::ObserveEvent { .. } | Effect::TakeHandover => return None,
        Effect::ProposeHandover { to } => {
            entry(Text::HandoverRefused { code, reason }).toward(match to {
                Some(pot) => Counterpart::Pot(pot.to_owned()),
                None => Counterpart::User,
            })
        }
        Effect::TakeWork {
            workspace_id,
            handover_id,
        } => entry(Text::TakeWorkRefused {
            workspace: workspace_id.to_owned(),
            code,
            reason,
        })
        .toward(Counterpart::Workspace(workspace_id.to_owned()))
        .refs(Refs {
            handover: handover_id.map(str::to_owned),
            ..Refs::default()
        }),
        Effect::Internal { what } | Effect::Feature { what } => entry(Text::ActionRefused {
            what: what.to_owned(),
            code,
            reason,
        })
        .toward(Counterpart::System),
        Effect::UseTool { tool } => entry(Text::ToolUseRefused {
            tool: tool.to_owned(),
            code,
            reason,
        })
        .toward(Counterpart::System),
        Effect::ObserveRead { .. } => {
            entry(Text::EventReadRefused { code, reason }).toward(Counterpart::System)
        }
        Effect::ObserveNote { .. } => {
            entry(Text::EventNoteRefused { code, reason }).toward(Counterpart::System)
        }
        Effect::Fallback | Effect::WorkCall => return None,
        Effect::BudgetRequest => {
            entry(Text::BudgetRequestRefused { code, reason }).toward(Counterpart::User)
        }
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
    if let Some(entry) = record(conn, effect, &refusal) {
        activity::log(conn, owner, pot_id, entry)?;
    }
    Ok(Decision::Refused(refusal.error))
}

/// Decide a pot's own attempt `effect`, made by `attempt.call`: its
/// permissions first, then the gate (see the module documentation). Call it
/// at the attempt's admission, under the Gateway lock. Records a refusal, an
/// approval card, and an approval or grant the call used.
pub fn decide_attempt(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    effect: &Effect,
    attempt: &Attempt,
) -> ApiResult<Decision> {
    let pot = match decide(conn, owner, pot_id, effect)? {
        Decision::Allowed(pot) => *pot,
        refused => return Ok(refused),
    };
    let (caller, (trust, run), session) = match &attempt.scope {
        Scope::Pot => (
            Caller::Pot,
            super::trust::effective(conn, owner, pot_id)?,
            None,
        ),
        Scope::WorkSession(session) => (
            Caller::Work,
            super::trust::work_effective(conn, owner, pot_id, session)?,
            Some(session.clone()),
        ),
    };
    let refuse = |error: ApiError| -> ApiResult<Decision> {
        activity::log(
            conn,
            owner,
            pot_id,
            Entry::new(
                Kind::Refused,
                Text::ToolRefused {
                    tool: attempt.call.op.clone(),
                    code: error.code.to_owned(),
                    reason: error.message.clone(),
                },
            )
            .toward(Counterpart::System)
            .refs(Refs {
                effect_approval: attempt.call.approval_id.clone(),
                session: session.clone(),
                ..Refs::default()
            })
            .provenance(Some(run.origin), Some(trust)),
        )?;
        Ok(Decision::Refused(error))
    };
    let allowed_by = |grant: bool, approval: Option<String>| -> ApiResult<Decision> {
        activity::log(
            conn,
            owner,
            pot_id,
            Entry::new(Kind::EffectApproval, {
                let (op, target) = (attempt.call.op.clone(), attempt.target.clone());
                if grant {
                    Text::AllowedByGrant { op, target }
                } else {
                    Text::AllowedByApproval { op, target }
                }
            })
            .toward(Counterpart::User)
            .refs(Refs {
                effect_approval: approval,
                session: session.clone(),
                ..Refs::default()
            })
            .root(run.causal_root.as_deref())
            .provenance(Some(run.origin), Some(trust)),
        )?;
        Ok(Decision::Allowed(Box::new(pot.clone())))
    };
    let holder = gate::Holder::from(&pot);
    let decision =
        match pirc_protocol::effect::gate(pot.input.trust.preset, trust, attempt.class, caller) {
            Gate::Run => Decision::Allowed(Box::new(pot.clone())),
            // Its own confirmation card is the approval; it shows the trust.
            Gate::Card if attempt.own_card => Decision::Allowed(Box::new(pot.clone())),
            Gate::Card => {
                if attempt.call.args.is_null() {
                    // Arguments the Node could not send: a grant may cover the
                    // call, but it is never a card the user could not review.
                    if gate::covering_grant(conn, &holder, attempt)?.is_some() {
                        allowed_by(true, None)?
                    } else {
                        return refuse(ApiError::new(
                            400,
                            "arguments_too_large",
                            "This call's arguments are too long for the user to review; make a \
                         smaller call",
                        ));
                    }
                } else if let Some(id) = &attempt.call.approval_id {
                    match gate::consume_named(conn, owner, &pot, id, attempt) {
                        Ok(id) => allowed_by(false, Some(id))?,
                        Err(error) => return refuse(error),
                    }
                } else if let Some(id) = gate::consume_matching(conn, &holder, attempt)? {
                    allowed_by(false, Some(id))?
                } else if gate::covering_grant(conn, &holder, attempt)?.is_some() {
                    allowed_by(true, None)?
                } else {
                    let approval = gate::request(conn, owner, &holder, attempt, trust, &run)?;
                    return Ok(Decision::AwaitingApproval(Box::new(approval)));
                }
            }
        };
    // A page read, or a tool whose results are outside content, lowers the
    // level of the session that makes the call when it is let through, not
    // when its result comes back, so the level does not depend on the
    // Node's events: the pot's context for its own call, the work's trust
    // for a work session's call.
    if attempt.class == EffectClass::RawPageAccess
        || pirc_protocol::effect::tool_admits_external_content(&attempt.call.op)
    {
        let why = Text::OutsideTool {
            tool: attempt.call.op.clone(),
        };
        match &attempt.scope {
            Scope::Pot => {
                super::trust::admit(conn, owner, pot_id, super::trust::Trust::External, &why)?;
            }
            Scope::WorkSession(session) => {
                super::trust::admit_session(conn, session, &why)?;
            }
        }
    }
    Ok(decision)
}

/// What [`admit_attempt`] did.
#[derive(Debug)]
#[must_use]
pub enum Admitted<T> {
    /// Allowed, and admitted by the caller's write.
    Done(T),
    /// Refused; the refusal is recorded.
    Refused(ApiError),
    /// The gate asked the user first; the card is recorded.
    Awaiting(Box<EffectApproval>),
}

/// [`decide_attempt`] and the write that admits the allowed effect, as one
/// atomic step (it nests in the caller's transaction). The caller validates
/// the call first, so a call that would fail is refused and makes no card.
/// When `admit` fails, the approval or grant the decision used is not spent:
/// its use rolls back with the write. A refusal and a card are kept.
pub fn admit_attempt<T>(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    effect: &Effect,
    attempt: &Attempt,
    admit: impl FnOnce(&Connection, Pot) -> ApiResult<T>,
) -> ApiResult<Admitted<T>> {
    crate::db::atomic(conn, |conn| {
        Ok(
            match decide_attempt(conn, owner, pot_id, effect, attempt)? {
                Decision::Allowed(pot) => Admitted::Done(admit(conn, *pot)?),
                Decision::Refused(error) => Admitted::Refused(error),
                Decision::AwaitingApproval(approval) => Admitted::Awaiting(approval),
            },
        )
    })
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
