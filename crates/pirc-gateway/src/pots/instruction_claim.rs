//! Claiming a pot's instruction at the last point before it takes effect
//! (plans/security.md, Step 2).
//!
//! The Gateway admits an instruction (`work::instruct`), records it with the
//! pot's revision, and the Node queues it for the work's agent. An instruction
//! waiting in a queue has not crossed the point of effect: the agent asks
//! here, with [`CLAIM_INSTRUCTION_OP`], before the instruction enters the
//! session's history or a model request, and runs it only on `claimed`.
//!
//! One transaction decides a claim from the Gateway's records, never from the
//! request: the instruction exists, belongs to the owner and to the work of
//! the asking session, is not claimed or refused already, and its work is not
//! taken over; the work is still the pot's that sent the instruction (work
//! handed over to another pot is not, whatever the revisions are); the pot
//! still exists, is active, and is at the revision the instruction was
//! admitted at; the pot's reach, the work's location and its
//! write access are checked as [`effects::check`] does for an instruction,
//! and a first instruction's model must still be one the pot starts directly
//! (or one the user approved for this start). No new approval is asked: the
//! admission spent the one the start needed. A refusal is recorded on the
//! instruction and in the pot's activity, and is final; a second claim of
//! the same instruction is refused, so a lost answer is never retried as a
//! new effect. An instruction with no recorded revision, or no recorded pot
//! that sent it, can never be claimed.
//!
//! A claim that wins finishes the instruction; it gives the work nothing for
//! the next one, which is claimed on its own.

use super::activity_text::Text;
use rusqlite::{Connection, OptionalExtension, params};
use serde::Deserialize;
use serde_json::{Value, json};

use pirc_protocol::effect::{CLAIM_INSTRUCTION_OP, INSTRUCTION_REFUSED};

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::effects::{self, Effect};
use super::store::{self, ModelMode};
use super::work::{self, Work};
use crate::agent_ops::OpContext;
use crate::app::AppState;
use crate::error::{ApiError, ApiResult};
use crate::util::now_ms;

const MAX_ID: usize = 200;

/// A `gate.instruction` request from the Node's agent.
#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ClaimRequest {
    pub instruction_id: String,
}

/// `None`: not this operation; `Some(Err)`: invalid arguments.
pub fn parse_op(op: &str, args: &Value) -> Option<Result<ClaimRequest, ()>> {
    if op != CLAIM_INSTRUCTION_OP {
        return None;
    }
    Some(
        serde_json::from_value::<ClaimRequest>(args.clone())
            .map_err(|_| ())
            .and_then(|request| {
                let length = request.instruction_id.chars().count();
                if (1..=MAX_ID).contains(&length) {
                    Ok(request)
                } else {
                    Err(())
                }
            }),
    )
}

fn refusal(why: &str) -> ApiError {
    ApiError::new(
        403,
        INSTRUCTION_REFUSED,
        format!("The instruction was not run: {why}"),
    )
}

/// An instruction as recorded when it was admitted.
struct Recorded {
    work_id: String,
    /// The pot that sent it.
    sender_pot: Option<String>,
    pot_revision: Option<i64>,
    provider: Option<String>,
    model: Option<String>,
    thinking: Option<String>,
    claimed: bool,
    refused: bool,
}

fn recorded(conn: &Connection, id: &str) -> ApiResult<Option<Recorded>> {
    Ok(conn
        .query_row(
            "SELECT work_id,pot_revision,provider,model,thinking,claimed_at IS NOT NULL,
                    claim_refusal IS NOT NULL OR state='refused',sender_pot_id
             FROM pot_work_instructions WHERE id=?1",
            [id],
            |r| {
                Ok(Recorded {
                    work_id: r.get(0)?,
                    pot_revision: r.get(1)?,
                    provider: r.get(2)?,
                    model: r.get(3)?,
                    thinking: r.get(4)?,
                    claimed: r.get(5)?,
                    refused: r.get(6)?,
                    sender_pot: r.get(7)?,
                })
            },
        )
        .optional()?)
}

/// Whether the user's one-time approval of this work's start, at the pot
/// revision the instruction was admitted at, was used for the model the
/// instruction names.
fn approved_start(
    conn: &Connection,
    owner: &str,
    work: &Work,
    instruction: &Recorded,
    revision: i64,
) -> ApiResult<bool> {
    Ok(conn
        .query_row(
            "SELECT 1 FROM model_approvals
             WHERE owner_user=?1 AND pot_id=?2 AND state='used' AND pot_revision=?3
               AND workspace_id=?4 AND work_title=?5 AND provider=?6 AND model=?7",
            params![
                owner,
                work.pot_id,
                revision,
                work.workspace_id,
                work.title,
                instruction.provider,
                instruction.model
            ],
            |_| Ok(()),
        )
        .optional()?
        .is_some())
}

/// Why `instruction` of `work` may not run now, if it may not.
fn refused_because(
    conn: &Connection,
    owner: &str,
    work: &Work,
    instruction: &Recorded,
) -> ApiResult<Option<(&'static str, String)>> {
    let because = |why: &str| Ok(Some((INSTRUCTION_REFUSED, why.to_owned())));
    if instruction.claimed {
        return because("it was claimed already");
    }
    if instruction.refused {
        return because("it was refused already");
    }
    let Some(revision) = instruction.pot_revision else {
        return because("it carries no revision of the pot");
    };
    // The pot that sent it must still be the work's pot: work handed over to
    // another pot is no longer the sender's to instruct, at any revision.
    match &instruction.sender_pot {
        None => {
            return because("it carries no record of the pot that sent it");
        }
        Some(sender) if sender != &work.pot_id => {
            return because("the work is no longer that pot's");
        }
        Some(_) => {}
    }
    let pot = match effects::check(
        conn,
        owner,
        &work.pot_id,
        &Effect::Instruct {
            work,
            approval_revision: None,
        },
    ) {
        Ok(pot) => pot,
        Err(error) if error.status == 404 => return because("the pot is gone"),
        Err(error) => return Ok(Some((error.code, error.message))),
    };
    if pot.revision != revision {
        return because("the pot's settings changed after it was admitted");
    }
    if let (Some(provider), Some(model)) = (&instruction.provider, &instruction.model) {
        let listed = pot
            .input
            .models
            .work_models
            .iter()
            .find(|m| &m.provider == provider && &m.model == model);
        // A first instruction starts a model: it still needs the pot to hold
        // that model as one it starts directly, or, for an `ask` model, the
        // user's approval of this very start.
        let runs = match listed.map(|m| m.mode) {
            Some(ModelMode::Direct) => true,
            Some(ModelMode::Ask) => approved_start(conn, owner, work, instruction, revision)?,
            None => false,
        };
        if !runs {
            return because("its model is no longer one the pot starts directly");
        }
    }
    Ok(None)
}

/// Decide the claim of `instruction_id` by the work session `session_id` of
/// the owner, in one transaction, and record the outcome. A refusal carries
/// the pot whose activity it was recorded in, when it was recorded: an
/// unknown instruction, or one already claimed or refused, records nothing.
fn decide(
    conn: &Connection,
    owner: &str,
    session_id: &str,
    instruction_id: &str,
) -> ApiResult<Result<Value, (ApiError, Option<String>)>> {
    crate::db::atomic(conn, |conn| {
        let unknown = || Ok(Err((refusal("it is not known"), None)));
        let Some(instruction) = recorded(conn, instruction_id)? else {
            return unknown();
        };
        let Ok(work) = work::read(conn, owner, &instruction.work_id) else {
            return unknown();
        };
        if work.session_id != session_id {
            return unknown();
        }
        let why = refused_because(conn, owner, &work, &instruction)?;
        if let Some((code, why)) = why {
            // A claim made twice or already refused changes nothing.
            if !instruction.claimed && !instruction.refused {
                conn.execute(
                    "UPDATE pot_work_instructions SET claim_refusal=?2 WHERE id=?1",
                    params![instruction_id, why],
                )?;
                // The pot that sent it is told, even when the work moved on.
                let told = match &instruction.sender_pot {
                    Some(sender) if store::read(conn, owner, sender).is_ok() => sender.clone(),
                    _ => work.pot_id.clone(),
                };
                activity::log(
                    conn,
                    owner,
                    &told,
                    Entry::new(
                        Kind::Refused,
                        Text::InstructionNotRun {
                            title: work.title.clone(),
                            code: code.to_owned(),
                            reason: why.clone(),
                        },
                    )
                    .toward(Counterpart::WorkSession(work.session_id.clone()))
                    .refs(Refs {
                        session: Some(work.session_id.clone()),
                        ..Refs::default()
                    }),
                )?;
                return Ok(Err((refusal(&why), Some(told))));
            }
            return Ok(Err((refusal(&why), None)));
        }
        conn.execute(
            "UPDATE pot_work_instructions SET claimed_at=?2 WHERE id=?1",
            params![instruction_id, now_ms()],
        )?;
        let mut answer = json!({ "claimed": true });
        if let (Some(provider), Some(model)) = (&instruction.provider, &instruction.model) {
            answer["model"] = json!({ "provider": provider, "id": model });
            if let Some(thinking) = &instruction.thinking {
                answer["thinking"] = json!(thinking);
            }
        }
        Ok(Ok(answer))
    })
}

/// Answer the work agent's `gate.instruction` for `context`'s session.
pub async fn run_op(
    app: &AppState,
    context: &OpContext,
    request: ClaimRequest,
) -> ApiResult<Value> {
    let owner = context.user.as_str();
    let outcome = decide(
        &app.db.lock(),
        owner,
        &context.session.id,
        &request.instruction_id,
    )?;
    match outcome {
        Ok(answer) => Ok(answer),
        Err((error, recorded)) => {
            if recorded.is_some() {
                app.activity_changed(owner);
            }
            Err(error)
        }
    }
}

#[cfg(test)]
pub(super) fn claim(
    conn: &Connection,
    owner: &str,
    session_id: &str,
    instruction_id: &str,
) -> ApiResult<Value> {
    decide(conn, owner, session_id, instruction_id)?.map_err(|(error, _)| error)
}
