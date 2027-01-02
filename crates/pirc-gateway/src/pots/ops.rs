//! `pot.*` agent operations. The pot is the one whose session is asking (the
//! Gateway maps the session; the agent never names a pot), and only sessions
//! in the `pot` mode may ask.
//!
//! Every operation that changes something is the pot's attempt and goes
//! through the gate ([`super::effects::decide_attempt`]) with its class from
//! the shared table ([`pirc_protocol::effect::POT_OPS`]): it runs, is
//! refused, or answers `awaiting_approval` with the card the user is asked.
//! Reads run; one that returns outside content (an observed event, a work's
//! result, a note written in an external context) brings that trust into the
//! pot's context. So does `pot.context` when a note the user promoted into
//! the prompt was written in an external context.

use super::activity_text::Text;
use pirc_protocol::effect::EffectClass;
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};

use super::effects::{Decision, Effect};
use super::gate::{self, Attempt, Call, Scope};
use super::store::{self, Pot, Reach};
use super::trust::{self, Trust};
use crate::agent_ops::OpContext;
use crate::app::AppState;
use crate::error::{ApiError, ApiResult};

pub enum Op {
    Context,
    Send(Send),
    FileSend(Box<FileSend>),
    WorkOpen(super::work::Open),
    WorkSend(WorkSend),
    WorkStatus(WorkStatus),
    AutonomySet(AutonomySet),
    ReminderCreate(ReminderCreate),
    ThinkingSet(ThinkingSet),
    Fallback(Fallback),
    BudgetStatus,
    BudgetRequest(super::budget::RequestInput),
    ObserveNote(super::observe::Note),
    MemoryNote(super::memory::NoteInput),
    MemorySearch(MemorySearch),
    HandoverPropose(HandoverPropose),
    ObserveRead(ObserveRead),
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct HandoverPropose {
    /// Another pot, or absent for the user.
    to_pot_id: Option<String>,
    #[serde(default)]
    items: Option<Vec<super::handover::ItemRef>>,
    #[serde(default)]
    reason: String,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct MemorySearch {
    query: String,
    #[serde(default)]
    limit: Option<usize>,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ObserveRead {
    event_id: String,
    #[serde(default)]
    answer_from: usize,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct WorkSend {
    session_id: String,
    instruction: String,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct WorkStatus {
    session_id: String,
    #[serde(default)]
    answer_from: usize,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Send {
    /// Another pot, a thread this pot belongs to, or neither: where it was
    /// woken from.
    to_pot: Option<String>,
    thread_id: Option<String>,
    body: String,
    #[serde(default)]
    mentions: Vec<String>,
}

/// A file the pot hands over, as its host describes it.
#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct FileSend {
    /// Another pot, a thread this pot belongs to, or neither: where it was
    /// woken from.
    to_pot: Option<String>,
    thread_id: Option<String>,
    #[serde(default)]
    text: String,
    file: crate::chat_files::Offered,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct AutonomySet {
    /// Seconds between reviews; null (or absent) turns them off.
    interval_s: Option<i64>,
    #[serde(default)]
    reason: String,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReminderCreate {
    /// When to be woken, Unix epoch milliseconds.
    at: i64,
    note: String,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ThinkingSet {
    level: String,
    #[serde(default)]
    reason: String,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Fallback {
    from: ModelName,
    to: ModelName,
    #[serde(default)]
    reason: String,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ModelName {
    provider: String,
    model: String,
}

impl ModelName {
    fn choice(&self) -> super::store::ModelChoice {
        super::store::ModelChoice {
            provider: self.provider.clone(),
            model: self.model.clone(),
        }
    }
}

/// A parsed pot operation and the call the gate binds.
pub struct PotOp {
    pub op: Op,
    pub call: Call,
}

/// `None`: not a pot operation; `Some(Err)`: invalid arguments. The effect
/// approval a call presents ([`gate::APPROVAL_ARG`]) is taken out before the
/// operation's own arguments are read.
pub fn parse_op(op: &str, args: &Value) -> Option<Result<PotOp, ()>> {
    if !op.starts_with("pot.") {
        return None;
    }
    let call = Call::new(op, args);
    let parsed = parse_args(op, &call.args)?;
    Some(parsed.map(|op| PotOp { op, call }))
}

fn parse_args(op: &str, args: &Value) -> Option<Result<Op, ()>> {
    match op {
        "pot.context" => Some(
            args.as_object()
                .filter(|a| a.is_empty())
                .map(|_| Op::Context)
                .ok_or(()),
        ),
        "pot.file.send" => Some(
            serde_json::from_value::<FileSend>(args.clone())
                .ok()
                .filter(|send| send.to_pot.is_none() || send.thread_id.is_none())
                .map(|send| Op::FileSend(Box::new(send)))
                .ok_or(()),
        ),
        "pot.message.send" => Some(
            serde_json::from_value::<Send>(args.clone())
                .ok()
                .filter(|send| send.to_pot.is_none() || send.thread_id.is_none())
                .map(Op::Send)
                .ok_or(()),
        ),
        "pot.work.open" => Some(
            serde_json::from_value(args.clone())
                .map(Op::WorkOpen)
                .map_err(|_| ()),
        ),
        "pot.work.send" => Some(
            serde_json::from_value(args.clone())
                .map(Op::WorkSend)
                .map_err(|_| ()),
        ),
        "pot.work.status" => Some(
            serde_json::from_value(args.clone())
                .map(Op::WorkStatus)
                .map_err(|_| ()),
        ),
        "pot.autonomy.set" => Some(
            serde_json::from_value::<AutonomySet>(args.clone())
                .map(Op::AutonomySet)
                .map_err(|_| ()),
        ),
        "pot.reminder.create" => Some(
            serde_json::from_value::<ReminderCreate>(args.clone())
                .map(Op::ReminderCreate)
                .map_err(|_| ()),
        ),
        "pot.thinking.set" => Some(
            serde_json::from_value::<ThinkingSet>(args.clone())
                .map(Op::ThinkingSet)
                .map_err(|_| ()),
        ),
        "pot.fallback" => Some(
            serde_json::from_value::<Fallback>(args.clone())
                .map(Op::Fallback)
                .map_err(|_| ()),
        ),
        "pot.budget.status" => Some(
            args.as_object()
                .filter(|a| a.is_empty())
                .map(|_| Op::BudgetStatus)
                .ok_or(()),
        ),
        "pot.budget.request" => Some(
            serde_json::from_value::<super::budget::RequestInput>(args.clone())
                .map(Op::BudgetRequest)
                .map_err(|_| ()),
        ),
        "pot.handover.propose" => Some(
            serde_json::from_value(args.clone())
                .map(Op::HandoverPropose)
                .map_err(|_| ()),
        ),
        "pot.memory.note" => Some(
            serde_json::from_value(args.clone())
                .map(Op::MemoryNote)
                .map_err(|_| ()),
        ),
        "pot.memory.search" => Some(
            serde_json::from_value(args.clone())
                .map(Op::MemorySearch)
                .map_err(|_| ()),
        ),
        "pot.observe.note" => Some(
            serde_json::from_value(args.clone())
                .map(Op::ObserveNote)
                .map_err(|_| ()),
        ),
        "pot.observe.read" => Some(
            serde_json::from_value(args.clone())
                .map(Op::ObserveRead)
                .map_err(|_| ()),
        ),
        _ => None,
    }
}

/// The pot whose own session `session_id` is.
pub fn pot_of_session(conn: &Connection, owner: &str, session_id: &str) -> ApiResult<Pot> {
    let id: Option<String> = conn
        .query_row(
            "SELECT p.id FROM pot_runtime r JOIN pots p ON p.id=r.pot_id
             WHERE r.session_id=?1 AND p.owner_user=?2",
            params![session_id, owner],
            |r| r.get(0),
        )
        .optional()?;
    let id = id.ok_or_else(|| ApiError::new(403, "not_a_pot", "This session is not a pot's"))?;
    store::read(conn, owner, &id)
}

/// A plain-language summary of what the pot may do, for its prompt. It
/// informs the model; the Gateway enforces the permissions themselves.
fn permission_summary(pot: &Pot) -> String {
    let p = &pot.input.permissions;
    let reach = match p.reach {
        Reach::Answer => "You may only answer when addressed.",
        Reach::Observe => "You may observe your sources and suggest, but not start work.",
        Reach::Work => "You may observe, suggest and start work in your work locations.",
    };
    let mut lines = vec![reach.to_owned()];
    if !p.observe.is_empty() {
        let scopes: Vec<String> = p
            .observe
            .iter()
            .map(|s| {
                if s.r#ref.is_empty() {
                    s.kind.as_str().to_owned()
                } else {
                    format!("{} {}", s.kind.as_str(), s.r#ref)
                }
            })
            .collect();
        lines.push(format!("You observe: {}.", scopes.join(", ")));
    }
    if !p.work_locations.is_empty() {
        let places: Vec<String> = p
            .work_locations
            .iter()
            .map(|l| format!("{} ({})", l.workspace_id, l.access.as_str()))
            .collect();
        lines.push(format!("You may work in: {}.", places.join(", ")));
        lines.push(format!(
            "At most {} work sessions at once.",
            p.max_concurrent_works
        ));
    }
    lines.push(format!(
        "Messages to other pots: sending {}, receiving {}.",
        p.dm.send.as_str(),
        p.dm.receive.as_str()
    ));
    lines.join("\n")
}

/// The pot's identity for its prompt, with the notes the user promoted
/// (plans/security.md, Step 4). The caller admits the notes' trust into the
/// pot's context ([`confirmed_trust`]).
pub fn context(conn: &Connection, owner: &str, session_id: &str, zone: &str) -> ApiResult<Value> {
    context_at(conn, owner, session_id, zone, crate::util::now_ms())
}

/// [`context`] at `now`, for tests of calendar boundaries.
pub(super) fn context_at(
    conn: &Connection,
    owner: &str,
    session_id: &str,
    zone: &str,
    now: i64,
) -> ApiResult<Value> {
    let pot = pot_of_session(conn, owner, session_id)?;
    // Only notes the user promoted reach the prompt, oldest first, with their
    // provenance; the pot's other notes stay behind `memory_search`.
    let confirmed: Vec<Value> = super::memory::promoted(conn, &pot.id)?
        .into_iter()
        .map(|note| {
            json!({
                "id": note.id,
                "content": note.content,
                "trust": note.trust,
                "origin": note.origin,
                "createdAt": note.created_at,
                "updatedAt": note.updated_at,
                "writtenAt": note.written_at,
            })
        })
        .collect();
    let work = &pot.input.work;
    let active_fallback: i64 = conn.query_row(
        "SELECT active_fallback FROM pot_runtime WHERE pot_id=?1",
        [&pot.id],
        |r| r.get(0),
    )?;
    let budget_windows = super::budget::windows(zone, now);
    Ok(json!({
        "pot": {
            "id": pot.id,
            "name": pot.input.profile.name,
            "personality": pot.input.profile.personality,
            "answerLength": pot.input.profile.answer_length,
            "intro": work.intro,
            "workDescription": work.description,
            "responsibilities": work.responsibilities,
            "permissions": permission_summary(&pot),
        },
        "models": {
            "main": pot.input.models.main,
            "fallbacks": pot.input.models.fallbacks,
            "activeFallback": active_fallback,
            "thinking": pot.input.models.thinking,
            "thinkingAuto": pot.input.models.thinking_auto,
        },
        "user": { "name": crate::me::display_name(conn, owner)? },
        // Limits already 80 % used, so the pot can economise or ask in time.
        "budget": super::budget::nearly_exhausted(conn, owner, &pot.id, &budget_windows)?,
        // Where the pot reaches the user when a wake has no reply thread
        // (reviews, reminders, observations).
        "directThreadId": super::threads::direct(conn, owner, &pot.id)?.id,
        "confirmedNotes": confirmed,
    }))
}

/// The lowest trust of the promoted notes a [`context`] answer holds.
fn confirmed_trust(context: &Value) -> Trust {
    context["confirmedNotes"]
        .as_array()
        .into_iter()
        .flatten()
        .fold(Trust::Clean, |lowest, note| {
            lowest.and(Trust::parse_or_external(note["trust"].as_str()))
        })
}

/// The pot's attempt `call` of an operation toward `target`, its class from
/// the shared table. An operation that is not in the table is refused.
pub(super) fn of<'a>(call: &'a Call, target: String, own_card: bool) -> ApiResult<Attempt<'a>> {
    let class = pirc_protocol::effect::op_class(&call.op).ok_or_else(|| {
        ApiError::new(
            403,
            "unclassified_operation",
            format!("{} has no effect class, so it is refused", call.op),
        )
    })?;
    Ok(Attempt {
        call,
        class,
        target,
        scope: Scope::Pot,
        own_card,
        reason: None,
    })
}

/// Decide the pot's attempt. `Ok(Err)` is the answer when it waits for the
/// user's card.
///
/// Only for an operation that never waits for a card and never uses an
/// approval: an internal one (the preset table always lets it run) or one
/// whose own confirmation card is the approval. Its write may then follow
/// the decision and validate as it goes: a failing call is refused, with no
/// card and nothing spent. Every other attempt is admitted with
/// [`super::effects::admit_attempt`].
fn attempt(
    app: &AppState,
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    effect: &Effect,
    attempt: &Attempt,
) -> ApiResult<Result<(), Value>> {
    if attempt.class != EffectClass::Internal && !attempt.own_card {
        return Err(ApiError::new(
            500,
            "internal_error",
            format!("{} is not admitted with its write", attempt.call.op),
        ));
    }
    match super::effects::decide_attempt(conn, owner, pot_id, effect, attempt)? {
        Decision::Allowed(_) => Ok(Ok(())),
        Decision::Refused(error) => {
            // A refusal is recorded in the pot's activity.
            app.activity_changed(owner);
            Err(error)
        }
        Decision::AwaitingApproval(approval) => {
            Ok(Err(gate::announce(app, conn, owner, &approval)))
        }
    }
}

/// Bring a read's trust into the pot's context.
fn admit(
    app: &AppState,
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    trust: Trust,
    why: Text,
) -> ApiResult<()> {
    if trust::admit(conn, owner, pot_id, trust, &why)? {
        app.pots_changed(owner);
        app.activity_changed(owner);
    }
    Ok(())
}

/// A session's call of an operation of the user's schedules or calendar.
/// From a pot's own session it is the pot's attempt: decided on the pot's
/// state and the gate, with its class from the shared table, and `admit`
/// makes the change in the step that admits it, given the pot's effective
/// trust to record on a card it makes (P42). From work a pot opened or
/// instructed it is decided by the gate in the same way, with the work's
/// trust ([`Scope::WorkSession`]). The caller validates the call first, so a
/// call that would fail never becomes a card. A pot session whose pot is
/// gone is refused. Any other session's call runs `admit` with no trust.
/// `Ok(Err)` is the answer when it waits for the user's card.
#[allow(clippy::too_many_arguments)]
pub fn admit_feature_op<T>(
    app: &crate::app::App,
    conn: &Connection,
    context: &OpContext,
    call: &Call,
    what: &str,
    target: String,
    own_card: bool,
    admit: impl FnOnce(&Connection, Option<Trust>) -> ApiResult<T>,
) -> ApiResult<Result<T, Value>> {
    let owner = context.user.as_str();
    let session_id = context.session.id.as_str();
    let work_pot: Option<String> = if context.mode.pot {
        None
    } else {
        conn.query_row(
            "SELECT pot_id FROM pot_works WHERE session_id=?1 AND owner_user=?2",
            params![session_id, owner],
            |r| r.get(0),
        )
        .optional()?
    };
    let tombstoned = !context.mode.pot
        && work_pot.is_none()
        && super::tombstone::find(conn, owner, session_id)?.is_some();
    if !context.mode.pot && (work_pot.is_none() || call.approval_id.is_some()) {
        if call.approval_id.is_some() {
            return Err(ApiError::new(
                400,
                "invalid_input",
                format!("Invalid arguments for {}", call.op),
            ));
        }
        if tombstoned {
            // Work whose pot was deleted: decided under Strict at its trust.
            trust::drain_observed(app, conn, session_id)?;
            let attempt = Attempt {
                scope: Scope::WorkSession(session_id.to_owned()),
                ..of(call, target, own_card)?
            };
            let admitted =
                crate::db::atomic(conn, |conn| {
                    match super::tombstone::decide_attempt(conn, owner, &attempt)? {
                        super::tombstone::Verdict::Allowed => {
                            let (trust, _) = super::tombstone::effective(conn, owner, session_id)?;
                            Ok(Ok(admit(conn, Some(trust))?))
                        }
                        super::tombstone::Verdict::Refused(error) => Err(error),
                        super::tombstone::Verdict::Awaiting(approval) => Ok(Err(approval)),
                    }
                })?;
            return Ok(match admitted {
                Ok(value) => Ok(value),
                Err(approval) => Err(gate::announce(app, conn, owner, &approval)),
            });
        }
        return crate::db::atomic(conn, |conn| admit(conn, None)).map(Ok);
    }
    let (pot_id, scope, effect) = match work_pot {
        Some(pot_id) => (
            pot_id,
            Scope::WorkSession(session_id.to_owned()),
            Effect::WorkCall,
        ),
        None => (
            pot_of_session(conn, owner, session_id)?.id,
            Scope::Pot,
            Effect::Feature { what },
        ),
    };
    // What the session's tools read before this call is recorded first.
    trust::drain_observed(app, conn, session_id)?;
    let attempt = Attempt {
        scope: scope.clone(),
        ..of(call, target, own_card)?
    };
    let admitted =
        super::effects::admit_attempt(conn, owner, &pot_id, &effect, &attempt, |conn, pot| {
            let (trust, _) = match &scope {
                Scope::Pot => trust::effective(conn, owner, &pot.id)?,
                Scope::WorkSession(session) => {
                    trust::work_effective(conn, owner, &pot.id, session)?
                }
            };
            admit(conn, Some(trust))
        })?;
    match admitted {
        super::effects::Admitted::Done(value) => Ok(Ok(value)),
        super::effects::Admitted::Refused(error) => {
            // A refusal is recorded in the pot's activity.
            app.activity_changed(owner);
            Err(error)
        }
        super::effects::Admitted::Awaiting(approval) => {
            Ok(Err(gate::announce(app, conn, owner, &approval)))
        }
    }
}

/// Wake whom a pot's message wakes, and the answer the pot gets.
fn sent(app: &AppState, owner: &str, posted: &super::threads::Posted) -> Value {
    for pot in &posted.woken {
        super::runtime::kick(app, owner, pot);
    }
    if !posted.woken.is_empty() {
        app.thread_replies_changed(owner, &posted.message.thread_id);
    }
    app.threads_changed(owner);
    app.activity_changed(owner);
    app.causal_roots_changed(owner);
    json!({
        "message": posted.message,
        "woken": posted.woken,
        "refused": posted.refused,
    })
}

/// The conversation the pot was woken from: where a message or a file without
/// a target goes, as its final answer does.
fn woken_from(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<String> {
    super::roots::handling(conn, owner, pot_id)?
        .thread_id
        .ok_or_else(|| {
            ApiError::new(
                400,
                "no_thread",
                "You were not woken from a conversation: give threadId or toPot",
            )
        })
}

/// A pot hands a file over (P91): its content comes here first, so that the
/// message never shows a file that is not there. `{"state": "fetching"}`:
/// the host is to ask again.
async fn send_file(
    app: &AppState,
    context: &OpContext,
    send: FileSend,
    call: &Call,
) -> ApiResult<Value> {
    use super::threads::{Attempted, PotFile, Target};
    let owner = context.user.as_str();
    let (pot, trust, thread) = {
        let conn = app.db.lock();
        let pot = pot_of_session(&conn, owner, &context.session.id)?;
        let thread = match (&send.to_pot, send.thread_id) {
            (Some(_), _) => None,
            (None, Some(thread)) => Some(thread),
            (None, None) => Some(woken_from(&conn, owner, &pot.id)?),
        };
        if let Some(thread) = &thread
            && !super::threads::get(&conn, owner, thread)?
                .pots
                .contains(&pot.id)
        {
            return Err(ApiError::new(
                403,
                "not_a_member",
                "You are not in that thread",
            ));
        }
        (
            pot.id.clone(),
            trust::effective(&conn, owner, &pot.id)?.0,
            thread,
        )
    };
    let Some(id) =
        crate::chat_files::fetch(app, &context.session, owner, (&pot, trust), &send.file).await?
    else {
        return Ok(json!({ "state": "fetching" }));
    };
    // The user agrees to this content, whichever copy of it is sent.
    let mut call = call.clone();
    if let Some(file) = call.args.get_mut("file").and_then(Value::as_object_mut) {
        file.remove("uploadId");
    }
    let text = send.text.trim();
    let file = PotFile {
        id,
        only: text.is_empty(),
    };
    let body = if file.only { &send.file.name } else { text };
    let target = match (&send.to_pot, &thread) {
        (Some(to), _) => Target::Pot(to),
        (None, Some(thread)) => Target::Thread(thread),
        (None, None) => return Err(ApiError::invalid_input()),
    };
    let conn = app.db.lock();
    let attempted = super::threads::attempt_post_with(
        &conn,
        owner,
        &pot,
        target,
        body,
        Vec::new(),
        Some(&file),
        &call,
    );
    let answer = match attempted {
        Ok(Attempted::Posted(posted)) => {
            drop(conn);
            return Ok(sent(app, owner, &posted));
        }
        Ok(Attempted::Awaiting(approval)) => Ok(gate::announce(app, &conn, owner, &approval)),
        Err(error) => {
            // A refusal is recorded in the pot's activity.
            app.activity_changed(owner);
            Err(error)
        }
    };
    drop(conn);
    crate::chat_files::discard(app, &file.id);
    answer
}

pub async fn run_op(app: &AppState, context: &OpContext, op: PotOp) -> ApiResult<Value> {
    if !context.mode.pot {
        return Err(ApiError::new(
            403,
            "forbidden",
            "Only a pot's own session may ask",
        ));
    }
    let PotOp { op, call } = op;
    let owner = context.user.as_str();
    // The tools this session ran before asking are recorded first, so this
    // call is decided on the level they left.
    trust::drain_observed(app, &app.db.lock(), &context.session.id)?;
    match op {
        Op::Context => {
            let conn = app.db.lock();
            let mut answer =
                self::context(&conn, owner, &context.session.id, &app.config.timezone)?;
            answer["replyLanguage"] = json!(crate::agent_preferences::reply_language(
                &conn,
                &app.config.state_dir,
                owner
            )?);
            // A promoted note keeps the trust of the runs that wrote it:
            // placing it in the prompt brings that trust into the context.
            let pot_id = answer["pot"]["id"].as_str().unwrap_or_default();
            admit(
                app,
                &conn,
                owner,
                pot_id,
                confirmed_trust(&answer),
                Text::OutsideConfirmedNote {},
            )?;
            Ok(answer)
        }
        Op::AutonomySet(set) => {
            let result = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                let fixed = super::combination::Fixed::pots(app);
                // Refused before the gate, so no approval is spent on it.
                super::autonomy::check_combination(&conn, &pot, set.interval_s, &fixed)?;
                let what = Effect::Internal {
                    what: "set its review interval",
                };
                if let Err(waiting) = attempt(
                    app,
                    &conn,
                    owner,
                    &pot.id,
                    &what,
                    &of(&call, format!("pot:{}", pot.id), false)?,
                )? {
                    return Ok(waiting);
                }
                super::autonomy::set_autonomy(
                    &conn,
                    owner,
                    &pot.id,
                    set.interval_s,
                    &set.reason,
                    &fixed,
                )?
            };
            app.pots_changed(owner);
            app.activity_changed(owner);
            Ok(result)
        }
        Op::ReminderCreate(reminder) => {
            let result = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                let what = Effect::Internal {
                    what: "set a reminder",
                };
                if let Err(waiting) = attempt(
                    app,
                    &conn,
                    owner,
                    &pot.id,
                    &what,
                    &of(&call, format!("pot:{}", pot.id), false)?,
                )? {
                    return Ok(waiting);
                }
                super::autonomy::create_reminder(
                    &conn,
                    owner,
                    &pot.id,
                    reminder.at,
                    &reminder.note,
                )?
            };
            app.activity_changed(owner);
            Ok(result)
        }
        Op::ThinkingSet(set) => {
            let result = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                let what = Effect::Internal {
                    what: "set its thinking level",
                };
                if let Err(waiting) = attempt(
                    app,
                    &conn,
                    owner,
                    &pot.id,
                    &what,
                    &of(&call, format!("pot:{}", pot.id), false)?,
                )? {
                    return Ok(waiting);
                }
                super::autonomy::set_thinking(&conn, owner, &pot.id, &set.level, &set.reason)?
            };
            app.pots_changed(owner);
            app.activity_changed(owner);
            Ok(result)
        }
        Op::Fallback(fallback) => {
            let result = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                if let Err(waiting) = attempt(
                    app,
                    &conn,
                    owner,
                    &pot.id,
                    &Effect::Fallback,
                    &of(&call, format!("pot:{}", pot.id), false)?,
                )? {
                    return Ok(waiting);
                }
                super::autonomy::record_fallback(
                    &conn,
                    owner,
                    &pot.id,
                    &fallback.from.choice(),
                    &fallback.to.choice(),
                    &fallback.reason,
                )?
            };
            app.activity_changed(owner);
            Ok(result)
        }
        Op::Send(send) => {
            let attempted = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                let thread = match (&send.to_pot, send.thread_id) {
                    (None, None) => Some(woken_from(&conn, owner, &pot.id)?),
                    (_, thread) => thread,
                };
                let target = match (&send.to_pot, &thread) {
                    (Some(to), _) => super::threads::Target::Pot(to),
                    (_, Some(thread)) => super::threads::Target::Thread(thread),
                    (None, None) => return Err(ApiError::invalid_input()),
                };
                match super::threads::attempt_post(
                    &conn,
                    owner,
                    &pot.id,
                    target,
                    &send.body,
                    send.mentions,
                    &call,
                )
                // A refusal is recorded in the pot's activity.
                .inspect_err(|_| app.activity_changed(owner))?
                {
                    super::threads::Attempted::Posted(posted) => *posted,
                    super::threads::Attempted::Awaiting(approval) => {
                        return Ok(gate::announce(app, &conn, owner, &approval));
                    }
                }
            };
            Ok(sent(app, owner, &attempted))
        }
        Op::FileSend(send) => send_file(app, context, *send, &call).await,
        Op::WorkOpen(input) => {
            let pot = pot_of_session(&app.db.lock(), owner, &context.session.id)?;
            super::work::open_call(app, owner, &pot.id, input, &call).await
        }
        Op::WorkSend(send) => {
            let pot = pot_of_session(&app.db.lock(), owner, &context.session.id)?;
            super::work::send_call(
                app,
                owner,
                &pot.id,
                &send.session_id,
                &send.instruction,
                &call,
            )
            .await
        }
        Op::ObserveNote(note) => {
            let conn = app.db.lock();
            let pot = pot_of_session(&conn, owner, &context.session.id)?;
            let what = Effect::ObserveNote {
                event_id: &note.event_id,
            };
            if let Err(waiting) = attempt(
                app,
                &conn,
                owner,
                &pot.id,
                &what,
                &of(&call, format!("event:{}", note.event_id), false)?,
            )? {
                return Ok(waiting);
            }
            let noted = super::observe::note(&conn, owner, &pot.id, note)?;
            // New evidence is progress for the root the pot is handling.
            super::roots::progress(&conn, owner, &pot.id, "observation")?;
            let push = match (&noted.notification_id, noted.notified) {
                (Some(id), true) => Some(super::observe::push_message(&conn, id)?),
                _ => None,
            };
            drop(conn);
            if noted.notification_id.is_some() {
                app.notifications_changed(owner);
            }
            app.causal_roots_changed(owner);
            if let Some(message) = push {
                app.activity_changed(owner);
                crate::push::notify(app, owner, message);
            }
            Ok(serde_json::to_value(noted).expect("notes serialize"))
        }
        Op::HandoverPropose(input) => {
            let handover = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                let effect = super::effects::Effect::ProposeHandover {
                    to: input.to_pot_id.as_deref(),
                };
                let target = match &input.to_pot_id {
                    Some(to) => format!("pot:{to}"),
                    None => "user".to_owned(),
                };
                // The handover's own confirmation card is the approval (P42);
                // it records the proposer's trust and shows it.
                if let Err(waiting) = attempt(
                    app,
                    &conn,
                    owner,
                    &pot.id,
                    &effect,
                    &of(&call, target, true)?,
                )? {
                    return Ok(waiting);
                }
                let to = match input.to_pot_id {
                    Some(pot_id) => super::handover::To::Pot { pot_id },
                    None => super::handover::To::User,
                };
                let handover = super::handover::propose(
                    &conn,
                    owner,
                    super::handover::NewHandover {
                        from_pot_id: pot.id.clone(),
                        to,
                        items: input.items,
                        reason: input.reason,
                    },
                    super::handover::ProposedBy::Pot,
                )?;
                let card = super::threads::post_card(
                    &conn,
                    owner,
                    &pot.id,
                    &format!("Proposes handing over {} items.", handover.items.len()),
                    super::threads::Card::Handover {
                        handover_id: handover.id.clone(),
                    },
                )?;
                let message = super::notify::handover(&conn, &pot.id, &card);
                (handover, message)
            };
            let (handover, message) = handover;
            app.pots_changed(owner);
            app.threads_changed(owner);
            app.activity_changed(owner);
            crate::push::notify(app, owner, message);
            Ok(json!({ "handover": handover }))
        }
        Op::MemoryNote(input) => {
            let conn = app.db.lock();
            let pot = pot_of_session(&conn, owner, &context.session.id)?;
            let what = Effect::Internal {
                what: "write a note",
            };
            if let Err(waiting) = attempt(
                app,
                &conn,
                owner,
                &pot.id,
                &what,
                &of(&call, format!("pot:{}", pot.id), false)?,
            )? {
                return Ok(waiting);
            }
            let written = super::memory::write(&conn, owner, &pot.id, input)?;
            drop(conn);
            app.pots_changed(owner);
            Ok(serde_json::to_value(written).expect("notes serialize"))
        }
        Op::MemorySearch(search) => {
            let conn = app.db.lock();
            let pot = pot_of_session(&conn, owner, &context.session.id)?;
            let hits = super::memory::search(&conn, owner, &pot.id, &search.query, search.limit)?;
            // A note keeps the trust of the runs that wrote it.
            let read = hits
                .iter()
                .fold(Trust::Clean, |trust, note| trust.and(note.trust));
            admit(app, &conn, owner, &pot.id, read, Text::OutsideNote {})?;
            Ok(json!({ "hits": hits }))
        }
        Op::ObserveRead(read) => {
            // Decided on the pot's state, reach and observe scopes now.
            let pot = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                let decision = super::effects::decide(
                    &conn,
                    owner,
                    &pot.id,
                    &Effect::ObserveRead {
                        event_id: &read.event_id,
                    },
                )?;
                if matches!(decision, Decision::Refused(_)) {
                    app.activity_changed(owner);
                }
                decision.into_result()?;
                pot
            };
            let result =
                super::observe::read(app, owner, &pot.id, &read.event_id, read.answer_from).await?;
            // An observed source's own text is outside content.
            admit(
                app,
                &app.db.lock(),
                owner,
                &pot.id,
                Trust::External,
                Text::OutsideEvent {},
            )?;
            Ok(result)
        }
        Op::WorkStatus(status) => {
            let pot = pot_of_session(&app.db.lock(), owner, &context.session.id)?;
            super::work::status(app, owner, &pot.id, &status.session_id, status.answer_from).await
        }
        Op::BudgetStatus => {
            let conn = app.db.lock();
            let pot = pot_of_session(&conn, owner, &context.session.id)?;
            super::budget::status_for(&conn, owner, &pot.id, &app.config.timezone)
        }
        Op::BudgetRequest(input) => {
            let pot_id = {
                let conn = app.db.lock();
                let pot = pot_of_session(&conn, owner, &context.session.id)?;
                // The request's own card is the approval (P42); it records the
                // asking pot's trust and shows it.
                let target = format!("budget:{}", input.window.as_str());
                if let Err(waiting) = attempt(
                    app,
                    &conn,
                    owner,
                    &pot.id,
                    &Effect::BudgetRequest,
                    &of(&call, target, true)?,
                )? {
                    return Ok(waiting);
                }
                pot.id
            };
            let request = super::budget::request_with_hints(app, owner, &pot_id, input)?;
            Ok(json!({ "request": request }))
        }
    }
}
