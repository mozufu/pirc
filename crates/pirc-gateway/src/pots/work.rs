//! Work a pot opens and coordinates (plans/pots.md, Work dispatch).
//!
//! - `pot.work.open` creates a work session in one of the pot's `write` work
//!   locations through the internal creation entry and delivers the first
//!   instruction as a `pot-instruction` message ("From <pot>"), a custom type
//!   only the Gateway can issue. The model must be one of the pot's work
//!   models; an `ask` model first needs the user's "allow once" (approvals).
//! - `pot.work.send` delivers another instruction into work the pot coordinates,
//!   while it still has write access to that workspace.
//! - `pot.work.status` reads where the work stands.
//!
//! The gate (plans/security.md, Step 3) decides an open and every further
//! instruction as the pot's attempt of a reversible effect. A work keeps the
//! lowest trust of what went into it: the pot's effective trust when it
//! opened it and when it instructed it, and the external content its own
//! tools read. Each instruction tells the work session that trust and the
//! pot's preset (`details.trust`, `details.trustPreset`), for the Node's tool
//! gate (step 3, part 2); a result read with `pot.work.status` brings the
//! work's trust into the pot's context.
//!
//! Instructions go out at most once: one whose delivery outcome is unknown is
//! `uncertain` and never re-sent. The user can take any such work over; the pot
//! is told and can no longer send into it.
//!
//! Admission is not the point of effect: each instruction is recorded with the
//! pot's revision, and the work's agent claims it ([`super::instruction_claim`])
//! before it runs, so a revocation after admission refuses an instruction that
//! still waits in the Node's queue.

use super::activity_text::Text;
use pirc_protocol::InputOrigin;
use pirc_protocol::REMOVED_SIGN_IN_MESSAGE;
use rusqlite::{Connection, OptionalExtension, Row, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::approvals::{self, NewApproval, WorkStart};
use super::delivery::{self, Sent};
use super::effects::{self, Decision, Effect};
use super::gate::{self, Attempt, Call, Scope};
use super::quote::quoted;
use super::runtime::{self, NewWake, Source};
use super::store::{self, ModelMode, THINKING};
use super::trust::Trust;
use crate::app::App;
use crate::db::Store;
use crate::dispatch::{Progress, read_progress, start_session};
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};
use pirc_protocol::effect::EffectClass;

pub const MAX_INSTRUCTION: usize = 32 * 1024;
/// A work opened this recently counts as running while its run is reported.
const STARTING_MS: i64 = 2 * 60_000;

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Work {
    pub id: String,
    pub pot_id: String,
    pub session_id: String,
    pub workspace_id: String,
    pub title: String,
    pub provider: String,
    pub model: String,
    pub thinking: Option<String>,
    /// The causal root that started it; its session's requests charge it.
    pub causal_root: Option<String>,
    pub state: String,
    pub created_at: i64,
    /// The lowest trust of what went into the work.
    pub trust: Trust,
}

const SELECT: &str = "SELECT id,pot_id,session_id,workspace_id,title,provider,model,thinking,causal_root,state,created_at,trust FROM pot_works";

fn work_row(r: &Row) -> rusqlite::Result<Work> {
    Ok(Work {
        id: r.get(0)?,
        pot_id: r.get(1)?,
        session_id: r.get(2)?,
        workspace_id: r.get(3)?,
        title: r.get(4)?,
        provider: r.get(5)?,
        model: r.get(6)?,
        thinking: r.get(7)?,
        causal_root: r.get(8)?,
        state: r.get(9)?,
        created_at: r.get(10)?,
        trust: super::trust::stored(r.get(11)?),
    })
}

/// The owner's pot-coordinated work, newest first, optionally one pot's.
pub fn list(conn: &Connection, owner: &str, pot_id: Option<&str>) -> ApiResult<Vec<Work>> {
    Ok(conn
        .prepare(&format!(
            "{SELECT} WHERE owner_user=?1 AND (?2 IS NULL OR pot_id=?2) AND {} ORDER BY created_at DESC, rowid DESC LIMIT 200",
            crate::trash::not_from("session_id")
        ))?
        .query_map(params![owner, pot_id], work_row)?
        .collect::<Result<_, _>>()?)
}

/// One of the owner's pot-coordinated works.
pub fn read(conn: &Connection, owner: &str, id: &str) -> ApiResult<Work> {
    conn.query_row(
        &format!("{SELECT} WHERE id=?1 AND owner_user=?2"),
        params![id, owner],
        work_row,
    )
    .optional()?
    .ok_or_else(|| ApiError::not_found("Work not found"))
}

/// The pot's work in `session_id`; another pot's work is not found.
fn pot_work(conn: &Connection, owner: &str, pot_id: &str, session_id: &str) -> ApiResult<Work> {
    conn.query_row(
        &format!(
            "{SELECT} WHERE owner_user=?1 AND pot_id=?2 AND session_id=?3 AND {}",
            crate::trash::not_from("session_id")
        ),
        params![owner, pot_id, session_id],
        work_row,
    )
    .optional()?
    .ok_or_else(|| ApiError::not_found("You do not coordinate that work"))
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Open {
    pub workspace_id: String,
    pub title: String,
    pub instruction: String,
    #[serde(default)]
    pub provider: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub thinking: Option<String>,
    /// An "allow once" the user gave for this start.
    #[serde(default)]
    pub approval_id: Option<String>,
    /// Why this model, for the approval sheet.
    #[serde(default)]
    pub reason: Option<String>,
    #[serde(default)]
    pub estimate_micros: Option<u64>,
    /// The observed event this work answers: one pot per purpose (L3).
    #[serde(default)]
    pub event_id: Option<String>,
}

pub(super) fn check_instruction(text: &str) -> ApiResult<&str> {
    let text = text.trim();
    if text.is_empty() || text.len() > MAX_INSTRUCTION {
        return Err(invalid("An instruction is 1 byte to 32 KiB"));
    }
    Ok(text)
}

/// Works of the pot that are running or just started.
fn running(app: &App, conn: &Connection, pot_id: &str) -> ApiResult<u32> {
    let works: Vec<(String, i64, bool)> = conn
        // A run marks its conversation when it ends.
        .prepare(
            "SELECT w.session_id, w.created_at, COALESCE(s.activity_at,0) > w.created_at
             FROM pot_works w LEFT JOIN sessions s ON s.id=w.session_id
             WHERE w.pot_id=?1 AND w.state='open'
               AND w.session_id NOT IN (SELECT session_id FROM unavailable_sessions)",
        )?
        .query_map([pot_id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
        .collect::<Result<_, _>>()?;
    let now = now_ms();
    let mut count = 0;
    for (session_id, created_at, ended) in works {
        let node = conn.get_session(&session_id).ok().and_then(|s| s.node_id);
        let live = app
            .activity_of(node.as_deref(), &session_id)
            .is_some_and(|activity| activity.run.is_some());
        if live || (!ended && now - created_at < STARTING_MS) {
            count += 1;
        }
    }
    Ok(count)
}

/// What an open needs, checked before anything is created.
struct Plan {
    workspace: crate::db::Workspace,
    provider: String,
    model: String,
    mode: ModelMode,
    thinking: Option<String>,
}

fn thinking(input: &Open) -> Option<&str> {
    input
        .thinking
        .as_deref()
        .map(str::trim)
        .filter(|level| !level.is_empty())
}

/// The rest of an open, once `pot` was allowed to open work in the workspace.
fn plan(app: &App, conn: &Connection, pot: &store::Pot, input: &Open) -> ApiResult<Plan> {
    let title = input.title.trim();
    if title.is_empty() || title.chars().count() > 200 {
        return Err(invalid("A work title is 1 to 200 characters"));
    }
    check_instruction(&input.instruction)?;
    let models = &pot.input.models.work_models;
    let chosen = match (&input.provider, &input.model) {
        (Some(provider), Some(model)) => models
            .iter()
            .find(|m| &m.provider == provider && &m.model == model)
            .ok_or_else(|| invalid("That model is not one of your work models"))?,
        (None, None) => models
            .iter()
            .find(|m| m.mode == ModelMode::Direct)
            .ok_or_else(|| invalid("Name a work model: none of yours starts without approval"))?,
        _ => return Err(invalid("Give both provider and model, or neither")),
    };
    // Refused rather than replaced by another of the work models.
    if app.models().removed_sign_in(&chosen.provider) {
        return Err(invalid(REMOVED_SIGN_IN_MESSAGE));
    }
    let thinking = match thinking(input) {
        None => None,
        Some(level) if THINKING.contains(&level) => Some(level.to_owned()),
        Some(_) => return Err(invalid("Unknown thinking level")),
    };
    let max = pot.input.permissions.max_concurrent_works;
    if running(app, conn, &pot.id)? >= max {
        return Err(ApiError::new(
            409,
            "limit_reached",
            format!("You already run {max} works at once"),
        ));
    }
    let workspace = conn.get_workspace(&input.workspace_id)?;
    Ok(Plan {
        workspace,
        provider: chosen.provider.clone(),
        model: chosen.model.clone(),
        mode: chosen.mode,
        thinking,
    })
}

struct Instruction<'a> {
    pot_id: &'a str,
    pot_name: &'a str,
    work_id: &'a str,
    instruction_id: &'a str,
    text: &'a str,
    /// The work's trust once this instruction is in it.
    trust: Trust,
    preset: pirc_protocol::effect::TrustPreset,
}

fn instruction_message(instruction: Instruction) -> Value {
    let Instruction {
        pot_id,
        pot_name,
        work_id,
        instruction_id,
        text,
        trust,
        preset,
    } = instruction;
    json!({
        "customType": "pot-instruction",
        "content": format!(
            "Instruction from {pot_name}, a pot coordinating this work for the user:\n\n{text}"
        ),
        "details": {
            "origin": InputOrigin::Pot,
            "potId": pot_id,
            "potName": pot_name,
            "workId": work_id,
            "instructionId": instruction_id,
            // The work session's input trust and the coordinating pot's
            // preset: the Node's tool gate decides the session's own tools
            // with them (step 3, part 2). The level only ever goes down.
            "trust": trust,
            "trustPreset": preset,
        },
    })
}

struct InitialInstruction<'a> {
    plan: &'a Plan,
    approval_revision: Option<i64>,
}

/// Deliver one instruction into the work, recording its outcome. A further
/// instruction is the pot's attempt `call`; the first instruction of a start
/// is part of the open the gate already decided.
async fn instruct(
    app: &App,
    owner: &str,
    pot_id: &str,
    session_id: &str,
    text: &str,
    initial: Option<InitialInstruction<'_>>,
    call: Option<&Call>,
) -> ApiResult<Value> {
    let instruction_id = new_id("instr");
    let (work, pot, root, session, trust) = {
        // Authorize against current state under the same Gateway lock that
        // records the instruction for delivery. Earlier planning is not authority.
        let conn = app.db.lock();
        let work = pot_work(&conn, owner, pot_id, session_id)?;
        let effect = Effect::Instruct {
            work: &work,
            approval_revision: initial
                .as_ref()
                .and_then(|initial| initial.approval_revision),
        };
        let session = conn.get_session(&work.session_id)?;
        // The instruction is recorded for delivery in the step that admits
        // it, so the approval or grant its decision uses is spent with it.
        let record = |conn: &Connection, pot: store::Pot| -> ApiResult<_> {
            let handling = super::roots::handling(conn, owner, pot_id)?;
            let root = handling.root.or_else(|| work.causal_root.clone());
            // The instruction carries the pot's effective trust; the work
            // keeps the lowest of what went into it.
            let (sent, _) = super::trust::effective(conn, owner, pot_id)?;
            // The pot's revision and the first instruction's model are
            // bound here; the work session claims them before it runs it.
            let first = initial.as_ref().map(|initial| {
                (
                    initial.plan.provider.as_str(),
                    initial.plan.model.as_str(),
                    work.thinking.as_deref(),
                )
            });
            conn.execute(
                "INSERT INTO pot_work_instructions(id,work_id,causal_root,body,state,created_at,trust,pot_revision,provider,model,thinking,sender_pot_id)
                 VALUES(?1,?2,?3,?4,'sending',?5,?6,?7,?8,?9,?10,?11)",
                params![
                    instruction_id,
                    work.id,
                    root,
                    text,
                    now_ms(),
                    sent.as_str(),
                    pot.revision,
                    first.map(|f| f.0),
                    first.map(|f| f.1),
                    first.and_then(|f| f.2),
                    pot_id,
                ],
            )?;
            let trust = work.trust.and(sent);
            if trust != work.trust {
                conn.execute(
                    "UPDATE pot_works SET trust=?2,updated_at=?3 WHERE id=?1",
                    params![work.id, trust.as_str(), now_ms()],
                )?;
            }
            Ok((pot, root, trust))
        };
        let admitted = match call {
            Some(call) => effects::admit_attempt(
                &conn,
                owner,
                pot_id,
                &effect,
                &Attempt {
                    call,
                    class: EffectClass::ReversibleEffect,
                    target: format!("work:{}", work.session_id),
                    scope: Scope::Pot,
                    own_card: false,
                    reason: None,
                },
                record,
            )?,
            None => crate::db::atomic(&conn, |conn| {
                Ok(match effects::decide(conn, owner, pot_id, &effect)? {
                    Decision::Allowed(pot) => effects::Admitted::Done(record(conn, *pot)?),
                    Decision::Refused(error) => effects::Admitted::Refused(error),
                    Decision::AwaitingApproval(approval) => effects::Admitted::Awaiting(approval),
                })
            })?,
        };
        let (pot, root, trust) = match admitted {
            effects::Admitted::Done(admitted) => admitted,
            effects::Admitted::Refused(error) => {
                // A refusal is recorded in the pot's activity.
                app.activity_changed(owner);
                return Err(error);
            }
            effects::Admitted::Awaiting(approval) => {
                return Ok(gate::announce(app, &conn, owner, &approval));
            }
        };
        (work, pot, root, session, trust)
    };
    // The model and thinking level of a first instruction are not sent with
    // it: the work's agent gets them from the claim it makes before it runs
    // the instruction (`instruction_claim`).
    let message = instruction_message(Instruction {
        pot_id,
        pot_name: &pot.input.profile.name,
        work_id: &work.id,
        instruction_id: &instruction_id,
        text,
        trust,
        preset: pot.input.trust.preset,
    });
    let sent = delivery::send(app, &session, owner, message).await;
    let (state, error) = match &sent {
        Sent::Delivered => ("delivered", None),
        Sent::Refused(reason) | Sent::Offline(reason) | Sent::Gone(reason) => {
            ("refused", Some(reason.clone()))
        }
        Sent::Uncertain(reason) => ("uncertain", Some(reason.clone())),
    };
    let conn = app.db.lock();
    conn.execute(
        "UPDATE pot_work_instructions SET state=?2,error=?3 WHERE id=?1",
        params![instruction_id, state, error],
    )?;
    if let Sent::Refused(reason) | Sent::Offline(reason) | Sent::Gone(reason) = &sent {
        return Err(ApiError::new(
            503,
            "not_delivered",
            format!("The instruction was not delivered: {reason}"),
        ));
    }
    let preview: String = text
        .lines()
        .next()
        .unwrap_or_default()
        .chars()
        .take(160)
        .collect();
    activity::log(
        &conn,
        owner,
        &work.pot_id,
        Entry::new(
            Kind::WorkInstruction,
            Text::WorkInstruction {
                title: work.title.clone(),
                preview,
            },
        )
        .toward(Counterpart::WorkSession(work.session_id.clone()))
        .refs(Refs {
            session: Some(work.session_id.clone()),
            root: root.clone(),
            ..Refs::default()
        })
        .root(root.as_deref()),
    )?;
    app.activity_changed(owner);
    Ok(json!({ "instructionId": instruction_id, "delivery": state, "error": error }))
}

/// [`open_call`] for the call these arguments make.
#[cfg(test)]
pub async fn open(app: &App, owner: &str, pot_id: &str, input: Open) -> ApiResult<Value> {
    let call = Call::new(
        "pot.work.open",
        &serde_json::to_value(&input).expect("an open serializes"),
    );
    open_call(app, owner, pot_id, input, &call).await
}

/// The pot's attempt `call` to open work.
pub async fn open_call(
    app: &App,
    owner: &str,
    pot_id: &str,
    input: Open,
    call: &Call,
) -> ApiResult<Value> {
    // While an update drains, no work starts; the pot hears why.
    crate::updates::drain::require_unfenced(&app.db.lock())?;
    let (admitted, event) = {
        let conn = app.db.lock();
        let event = match &input.event_id {
            Some(event) => Some(event.clone()),
            None => super::observe::handled_event(&conn, owner, pot_id)?,
        };
        let effect = Effect::OpenWork {
            workspace_id: &input.workspace_id,
            event_id: input.event_id.as_deref(),
        };
        // The call is validated first, so a start that would fail is refused
        // and never becomes a card. A permission refusal is left to the
        // decision below, which records it.
        let planned = match effects::check(&conn, owner, pot_id, &effect) {
            Ok(pot) => {
                let plan = plan(app, &conn, &pot, &input)?;
                if input.approval_id.is_some() && plan.mode == ModelMode::Direct {
                    return Err(approvals::mismatch());
                }
                Some(plan)
            }
            Err(_) => None,
        };
        // A start with a model approval, or one that asks for it, has its own
        // card: the model approval is the gate's approval for it (P42).
        let own_card = input.approval_id.is_some()
            || planned
                .as_ref()
                .is_some_and(|plan| plan.mode == ModelMode::Ask);
        let attempt = Attempt {
            call,
            class: EffectClass::ReversibleEffect,
            target: format!("workspace:{}", input.workspace_id),
            scope: Scope::Pot,
            own_card,
            reason: None,
        };
        // Admission: the decision, the approvals it uses and the event
        // purpose it claims commit together under the Gateway lock, before
        // the Node is asked; when a later step fails, none of them is spent.
        let admitted =
            effects::admit_attempt(&conn, owner, pot_id, &effect, &attempt, |tx, pot| {
                let plan = match planned {
                    Some(plan) => plan,
                    None => plan(app, tx, &pot, &input)?,
                };
                let approval_revision = match &input.approval_id {
                    Some(id) => Some(approvals::consume(
                        tx,
                        owner,
                        id,
                        pot_id,
                        WorkStart {
                            workspace_id: &input.workspace_id,
                            title: input.title.trim(),
                            instruction: input.instruction.trim(),
                            provider: input.provider.as_deref().unwrap_or_default(),
                            model: input.model.as_deref().unwrap_or_default(),
                            thinking: thinking(&input),
                        },
                    )?),
                    None => None,
                };
                match (approval_revision, plan.mode) {
                    (Some(_), ModelMode::Direct) => Err(approvals::mismatch()),
                    // An `ask` model without an approval asks the user first.
                    (None, ModelMode::Ask) => Ok(Err(plan)),
                    _ => {
                        let dispatch = match &event {
                            Some(event) => Some(super::observe::claim_dispatch(
                                tx,
                                owner,
                                pot_id,
                                event,
                                &plan.workspace.id,
                            )?),
                            None => None,
                        };
                        Ok(Ok((plan, approval_revision, dispatch)))
                    }
                }
            })?;
        let admitted = match admitted {
            effects::Admitted::Done(admitted) => admitted,
            effects::Admitted::Refused(error) => {
                // A refusal is recorded in the pot's activity.
                app.activity_changed(owner);
                return Err(error);
            }
            effects::Admitted::Awaiting(approval) => {
                return Ok(gate::announce(app, &conn, owner, &approval));
            }
        };
        (admitted, event)
    };
    let (plan, approval_revision, dispatch) =
        match admitted {
            Ok(admitted) => admitted,
            Err(plan) => {
                if let Some(event) = &event {
                    super::observe::check_dispatch(
                        &app.db.lock(),
                        owner,
                        pot_id,
                        event,
                        &plan.workspace.id,
                    )?;
                }
                // What the pot has left of its money limit, for the card; absent
                // without one.
                let remaining_micros =
                    super::budget::status_for(&app.db.lock(), owner, pot_id, &app.config.timezone)?
                        ["money"]["remainingMicros"]
                        .as_u64();
                let approval = app.request_approval(
                    owner,
                    pot_id,
                    NewApproval {
                        work_title: input.title.clone(),
                        workspace_id: input.workspace_id.clone(),
                        instruction: input.instruction.clone(),
                        provider: plan.provider.clone(),
                        model: plan.model.clone(),
                        thinking: plan.thinking.clone(),
                        reason: input.reason.clone().unwrap_or_default(),
                        estimate_micros: input.estimate_micros.unwrap_or(0),
                        remaining_micros,
                    },
                )?;
                return Ok(json!({ "state": "awaiting_approval", "approvalId": approval.id }));
            }
        };
    let consumed = input.approval_id.as_deref();
    let title = input.title.trim();
    let session = match start_session(app, &plan.workspace, owner, title, Some(pot_id), None).await
    {
        Ok(session) => session,
        Err(failure) => {
            // A failed Node call can still have created a session. Never
            // recycle a one-time approval once creation was attempted.
            if let Some(id) = &dispatch {
                super::observe::release_dispatch(&app.db.lock(), id)?;
            }
            return Err(ApiError::new(
                503,
                "node_unavailable",
                format!("The work could not be started: {}", failure.0),
            ));
        }
    };
    let work = {
        let conn = app.db.lock();
        let id = new_id("work");
        let stamp = now_ms();
        // Work inherits the root and one more depth of the wake being handled;
        // its session's requests charge that root from now on.
        let handling = super::roots::handling(&conn, owner, pot_id)?;
        let causal_root = handling.root;
        // The work starts with the pot's effective trust when it opens it.
        let (trust, _) = super::trust::effective(&conn, owner, pot_id)?;
        conn.execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,thinking,causal_root,created_at,updated_at,trust)
             VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?11,?12)",
            params![
                id,
                owner,
                pot_id,
                session.id,
                plan.workspace.id,
                title,
                plan.provider,
                plan.model,
                plan.thinking,
                causal_root,
                stamp,
                trust.as_str()
            ],
        )?;
        activity::log(
            &conn,
            owner,
            pot_id,
            Entry::new(
                Kind::WorkOpened,
                Text::WorkOpened {
                    title: title.to_string(),
                    model: format!("{}/{}", plan.provider, plan.model),
                },
            )
            .toward(Counterpart::Workspace(plan.workspace.id.clone()))
            .refs(Refs {
                session: Some(session.id.clone()),
                approval: consumed.map(str::to_owned),
                root: causal_root.clone(),
                ..Refs::default()
            })
            .root(causal_root.as_deref()),
        )?;
        if let Some(dispatch) = &dispatch {
            super::observe::dispatch_started(&conn, dispatch, &id)?;
        }
        let card = super::threads::post_card(
            &conn,
            owner,
            pot_id,
            &format!("Opened \"{title}\" in {}.", plan.workspace.id),
            super::threads::Card::Work {
                work_id: id.clone(),
                session_id: session.id.clone(),
            },
        )?;
        crate::push::notify(app, owner, super::notify::work_opened(&conn, pot_id, &card));
        conn.query_row(&format!("{SELECT} WHERE id=?1"), [&id], work_row)?
    };
    app.pots_changed(owner);
    let delivered = instruct(
        app,
        owner,
        pot_id,
        &work.session_id,
        input.instruction.trim(),
        Some(InitialInstruction {
            plan: &plan,
            approval_revision,
        }),
        None,
    )
    .await;
    let delivery = match delivered {
        Ok(result) => result,
        Err(error) => json!({ "delivery": "refused", "error": error.message }),
    };
    Ok(json!({ "state": "started", "work": work, "instruction": delivery }))
}

/// [`send_call`] for the call these arguments make.
#[cfg(test)]
pub async fn send(
    app: &App,
    owner: &str,
    pot_id: &str,
    session_id: &str,
    text: &str,
) -> ApiResult<Value> {
    let call = Call::new(
        "pot.work.send",
        &json!({ "sessionId": session_id, "instruction": text }),
    );
    send_call(app, owner, pot_id, session_id, text, &call).await
}

/// The pot's attempt `call` to instruct work it coordinates.
pub async fn send_call(
    app: &App,
    owner: &str,
    pot_id: &str,
    session_id: &str,
    text: &str,
    call: &Call,
) -> ApiResult<Value> {
    crate::updates::drain::require_unfenced(&app.db.lock())?;
    instruct(
        app,
        owner,
        pot_id,
        session_id,
        check_instruction(text)?,
        None,
        Some(call),
    )
    .await
}

/// Whether the pot may read what the work produced now: the pot is active,
/// the work is not taken over, and its location is still one the pot directs
/// work in.
fn may_read(conn: &Connection, owner: &str, pot_id: &str, session_id: &str) -> ApiResult<bool> {
    let pot = store::read(conn, owner, pot_id)?;
    let Ok(work) = pot_work(conn, owner, pot_id, session_id) else {
        return Ok(false);
    };
    Ok(effects::may_read_work(&pot, &work))
}

pub async fn status(
    app: &App,
    owner: &str,
    pot_id: &str,
    session_id: &str,
    answer_from: usize,
) -> ApiResult<Value> {
    let (work, last) = {
        let conn = app.db.lock();
        // Record what the work's own tools read before its trust is used.
        super::trust::drain_observed(app, &conn, session_id)?;
        let work = pot_work(&conn, owner, pot_id, session_id)?;
        let last: Option<(String, String, i64)> = conn
            .query_row(
                "SELECT id,state,created_at FROM pot_work_instructions WHERE work_id=?1 ORDER BY created_at DESC, rowid DESC LIMIT 1",
                [&work.id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?;
        (work, last)
    };
    let mut out = json!({ "work": work });
    let Some((instruction_id, delivery, sent_at)) = last else {
        out["run"] = json!("unknown");
        return Ok(out);
    };
    out["lastInstruction"] = json!({ "id": instruction_id, "delivery": delivery });
    let session = app.db.lock().get_session(session_id)?;
    let progress = read_progress(app, &session, owner, sent_at, |message| {
        message["details"]["instructionId"].as_str() == Some(instruction_id.as_str())
    })
    .await
    .map_err(|failure| ApiError::new(503, "node_unavailable", failure.0))?;
    match progress {
        Progress::Unknown | Progress::Gone => out["run"] = json!("unknown"),
        Progress::Queued => out["run"] = json!("queued"),
        Progress::Dropped => out["run"] = json!("dropped"),
        Progress::Working => out["run"] = json!("working"),
        Progress::Waiting(_) => out["run"] = json!("waiting_for_user"),
        Progress::Over {
            status,
            failure_reason,
            answer,
        } => {
            out["run"] = json!("over");
            out["status"] = json!(status);
            // The pot's access is decided now, after the Node's answer came
            // back, not when the request was made.
            let conn = app.db.lock();
            super::trust::drain_observed(app, &conn, session_id)?;
            if may_read(&conn, owner, pot_id, session_id)? {
                out["failureReason"] = json!(failure_reason);
                let (part, next) = super::observe::answer_part(&answer, answer_from);
                out["answer"] = json!(part);
                if let Some(next) = next {
                    out["answerNext"] = json!(next);
                }
                // The result inherits the work's trust and enters the pot's context.
                let trust = pot_work(&conn, owner, pot_id, session_id)?.trust;
                out["work"]["trust"] = json!(trust);
                let why = Text::OutsideWorkResult {
                    title: work.title.clone(),
                };
                if super::trust::admit(&conn, owner, pot_id, trust, &why)? {
                    drop(conn);
                    app.pots_changed(owner);
                    app.activity_changed(owner);
                }
            }
        }
    }
    // A pot that may no longer read the work gets where its run stands, and
    // nothing the work produced.
    let conn = app.db.lock();
    if !may_read(&conn, owner, pot_id, session_id)? {
        let state = pot_work(&conn, owner, pot_id, session_id)?.state;
        out["work"] = json!({ "id": work.id, "sessionId": work.session_id, "state": state });
        out["contentAvailable"] = json!(false);
        if let Some(object) = out.as_object_mut() {
            object.remove("answer");
            object.remove("failureReason");
        }
    }
    Ok(out)
}

/// The user takes a pot's work over: the pot is told and stops sending.
pub fn take_over(conn: &Connection, owner: &str, work_id: &str) -> ApiResult<Work> {
    let work = conn
        .query_row(
            &format!("{SELECT} WHERE id=?1 AND owner_user=?2"),
            params![work_id, owner],
            work_row,
        )
        .optional()?
        .ok_or_else(|| ApiError::not_found("Work not found"))?;
    if work.state == "taken_over" {
        return Err(ApiError::new(
            409,
            "taken_over",
            "This work was already taken over",
        ));
    }
    conn.execute(
        "UPDATE pot_works SET state='taken_over',updated_at=?2 WHERE id=?1",
        params![work.id, now_ms()],
    )?;
    super::observe::release_work(conn, &work.id)?;
    let thread = super::threads::direct(conn, owner, &work.pot_id)?;
    runtime::enqueue(
        conn,
        owner,
        &work.pot_id,
        NewWake {
            source: Source::Takeover,
            thread_id: Some(&thread.id),
            causal_root: None,
            depth: 0,
            from_pot: None,
            caused_by: None,
            purpose: super::guard::purpose(
                &format!("work:{}", work.id),
                "take_over",
                &format!("work:{}", work.id),
            ),
            content: &format!(
                "The user took over the work titled {}. Do not send into it any more; \
                 work_status reports only where its run stands.",
                quoted(&work.title)
            ),
            details: json!({ "workId": work.id, "sessionId": work.session_id }),
            // Gateway text quoting the title the pot gave the work.
            trust: work.trust,
        },
    )?;
    conn.query_row(&format!("{SELECT} WHERE id=?1"), [&work.id], work_row)
        .map_err(Into::into)
}
