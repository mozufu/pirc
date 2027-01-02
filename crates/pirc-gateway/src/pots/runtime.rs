//! A pot's runtime (plans/pots.md, Runtime): each pot has one persistent session
//! in the chat node's `pots` workspace, allocated on first need. Wakes wait in
//! `pot_wakes` and are delivered one at a time as `pot-wake` messages; when the
//! run that took a wake is over, its last answer is the wake's reply.
//!
//! Delivery is at most once. A wake is claimed (`delivering`) before the
//! request leaves. One whose delivery outcome is unknown (the request was lost,
//! or the Gateway stopped meanwhile) is checked with the Node: it is sent again
//! only if the Node never got it, and is failed if the session never shows it.
//!
//! While the pot answers the user in a direct thread, the user's next message
//! there joins that round ([`join`]): the session gets it at the agent's next
//! step. Its wake stays `queued`, marked `joined`, until the session shows it;
//! then the round before it ends and it is the one in flight ([`hand_over`]).
//! One message joins at a time. If the session never takes it, it is a round of
//! its own.

use pirc_protocol::{Models, REMOVED_SIGN_IN_MESSAGE};
use std::time::Duration;

use pirc_protocol::InputOrigin;
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};

use super::delivery::Sent;
use super::effects::{self, Decision, Effect};
use super::store::{self, PotState};
use crate::app::AppState;
use crate::db::{Session, Store};
use crate::dispatch::{Part, Progress, read_progress, read_round, start_session};
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};

/// A reminder this late is recorded as missed instead of delivered.
const REMINDER_LATE_MS: i64 = 24 * 3_600_000;
/// Delivery attempts before a wake is failed (each only after a refused send;
/// an absent chat node is not an attempt).
const MAX_ATTEMPTS: i64 = 3;
/// A delivered wake the session never shows is failed after this long.
const UNSEEN_LIMIT_MS: i64 = 10 * 60_000;
/// How often every pot with pending wakes is looked at again.
const SWEEP: Duration = Duration::from_secs(30);

/// A claimed wake: id, source, content, details, causal root and sender.
type QueuedWake = (
    String,
    String,
    String,
    String,
    Option<String>,
    Option<String>,
);

/// Where a wake came from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Source {
    User,
    Group,
    Dm,
    Approval,
    /// A handover a pot proposed and the user confirmed.
    Handover,
    /// A handover the user proposed: the user's own decision.
    UserHandover,
    /// A notice about the user taking over, rather than work passed by a pot.
    Takeover,
    Reminder,
    Review,
    Budget,
    Event,
}

impl Source {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::User => "user",
            Self::Group => "group",
            Self::Dm => "dm",
            Self::Approval => "approval",
            Self::Handover | Self::UserHandover | Self::Takeover => "handover",
            Self::Reminder => "reminder",
            Self::Review => "review",
            Self::Budget => "budget",
            Self::Event => "event",
        }
    }

    /// The run's typed origin (plans/security.md, Step 3), set from the
    /// source and the authenticated sender, never from text.
    pub fn origin(self, from_pot: Option<&str>) -> InputOrigin {
        match self {
            Self::Group if from_pot.is_some() => InputOrigin::Pot,
            Self::User | Self::Group | Self::UserHandover => InputOrigin::User,
            Self::Dm | Self::Handover => InputOrigin::Pot,
            Self::Event => InputOrigin::Event,
            Self::Reminder | Self::Review => InputOrigin::SelfInitiated,
            Self::Approval | Self::Budget | Self::Takeover => InputOrigin::System,
        }
    }
}

/// A wake to queue.
pub struct NewWake<'a> {
    pub source: Source,
    pub thread_id: Option<&'a str>,
    /// The causal root this wake belongs to (`roots::start`).
    pub causal_root: Option<&'a str>,
    /// Hops from the root: 0 for the origin's own wake.
    pub depth: i64,
    /// The pot whose message caused it, when one did.
    pub from_pot: Option<&'a str>,
    /// The wake whose handling caused it, for the fan-out limit.
    pub caused_by: Option<&'a str>,
    /// Structured target, action and source for repeated-purpose detection.
    pub purpose: Value,
    pub content: &'a str,
    pub details: Value,
    /// The trust of `content` (the input trust table of plans/security.md,
    /// Step 3): clean for the user's own text and the Gateway's typed facts,
    /// the sender's recorded trust for a pot's message, the recorded trust of
    /// saved input (a reminder, a card's material), external for free text
    /// from a source pirc did not write.
    pub trust: super::trust::Trust,
}

/// An enqueue whose root was stopped queues nothing, and that is not an error
/// for a caller recording a user decision.
pub fn unless_stopped(queued: ApiResult<String>) -> ApiResult<Option<String>> {
    match queued {
        Ok(id) => Ok(Some(id)),
        Err(error) if error.code == "root_stopped" => Ok(None),
        Err(error) => Err(error),
    }
}

/// Queue a wake for the owner's pot; it is delivered by [`kick`] or the sweep.
/// A wake past its root's depth or fan-out limit is refused with a clear error
/// instead of being queued; the caller still stores what it was doing.
pub fn enqueue(conn: &Connection, owner: &str, pot_id: &str, wake: NewWake) -> ApiResult<String> {
    store::read(conn, owner, pot_id)?;
    if let Some(root_id) = wake.causal_root {
        let root: Option<(i64, i64, String)> = conn
            .query_row(
                "SELECT depth_limit,fanout_limit,state FROM causal_roots WHERE id=?1",
                [root_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?;
        if let Some((depth_limit, fanout_limit, state)) = root {
            if state == "stopped" {
                return Err(ApiError::new(
                    409,
                    "root_stopped",
                    "This causal root was stopped; nothing more is delivered for it",
                ));
            }
            if wake.depth > depth_limit {
                return Err(ApiError::new(
                    409,
                    "wake_depth",
                    format!("The causal root reached its depth limit ({depth_limit})"),
                ));
            }
            if let Some(parent) = wake.caused_by {
                let children: i64 = conn.query_row(
                    "SELECT count(*) FROM pot_wakes WHERE caused_by=?1",
                    [parent],
                    |r| r.get(0),
                )?;
                if children >= fanout_limit {
                    return Err(ApiError::new(
                        409,
                        "wake_fanout",
                        format!(
                            "This wake would exceed the causal root's fan-out limit ({fanout_limit})"
                        ),
                    ));
                }
            }
        }
    }
    // The user's own message, to however many pots, and a report of finished
    // work are not the pots keeping each other busy.
    let users_own = wake.from_pot.is_none() && matches!(wake.source, Source::User | Source::Group);
    let report = wake.details["report"] == true;
    let id = new_id("wake");
    let mut details = match wake.details {
        Value::Object(details) => details,
        _ => Default::default(),
    };
    let origin = wake.source.origin(wake.from_pot);
    // Presentation only: the provider envelope shows them to the model.
    details.insert("origin".into(), json!(origin));
    details.insert("trust".into(), json!(wake.trust));
    // The wake's own input trust, kept when claiming sets `trust` to the
    // run's: a user-origin wake that carries outside text (a handover the
    // user proposed with a pot's text) is still shown inside the envelope.
    details.insert("inputTrust".into(), json!(wake.trust));
    conn.execute(
        "INSERT INTO pot_wakes(id,pot_id,owner_user,source,thread_id,causal_root,depth,from_pot,
           caused_by,purpose_json,content,details_json,created_at,origin,input_trust,expires_at)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16)",
        params![
            id,
            pot_id,
            owner,
            wake.source.as_str(),
            wake.thread_id,
            wake.causal_root,
            wake.depth,
            wake.from_pot,
            wake.caused_by,
            wake.purpose.to_string(),
            wake.content,
            Value::Object(details).to_string(),
            now_ms(),
            super::trust::origin_str(origin),
            wake.trust.as_str(),
            now_ms() + super::replies::EXPIRY_MS,
        ],
    )?;
    if let Some(root_id) = wake.causal_root
        && !users_own
        && !report
        && let Err(error) =
            super::guard::note_wake(conn, root_id, pot_id, wake.from_pot, &wake.purpose)
    {
        crate::log::warn_event(
            "loop_guard_failed",
            format!("loop guard for root {root_id} failed"),
        )
        .id("root", root_id)
        .code(error.code)
        .emit();
    }
    if wake.source != Source::Review {
        super::autonomy::engage(conn, pot_id)?;
    }
    Ok(id)
}

/// A pot wake's state.
#[cfg(test)]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Wake {
    pub id: String,
    pub state: String,
    pub attempts: i64,
    pub reply: Option<String>,
    pub error: Option<String>,
}

#[cfg(test)]
pub fn wake(conn: &Connection, id: &str) -> ApiResult<Wake> {
    conn.query_row(
        "SELECT id,state,attempts,reply,error FROM pot_wakes WHERE id=?1",
        [id],
        |r| {
            Ok(Wake {
                id: r.get(0)?,
                state: r.get(1)?,
                attempts: r.get(2)?,
                reply: r.get(3)?,
                error: r.get(4)?,
            })
        },
    )
    .optional()?
    .ok_or_else(|| ApiError::not_found("Wake not found"))
}

/// The pot's own session, allocated in the chat node's `pots` workspace when it
/// has none (or its session is gone). `wake_id` records the key the session is
/// made under, so that a Gateway that stopped meanwhile does not make two.
async fn ensure_session(
    app: &AppState,
    owner: &str,
    pot_id: &str,
    wake_id: &str,
) -> Result<Session, String> {
    let (name, existing) = {
        let conn = app.db.lock();
        let pot = store::read(&conn, owner, pot_id).map_err(|e| e.message)?;
        let existing = pot
            .session_id
            .as_deref()
            .and_then(|id| conn.get_session(id).ok());
        (pot.input.profile.name, existing)
    };
    let bound = app.db.lock().assistant_node().map_err(|e| e.message)?;
    if let Some(session) = existing {
        // Another node hosts pots now: the one with the session was replaced.
        if bound.is_none() || bound == session.node_id {
            return Ok(session);
        }
        forget_session(app, owner, pot_id, &session.id).map_err(|e| e.message)?;
    }
    let node = bound.ok_or("no chat node hosts pots")?;
    let workspace = app
        .db
        .lock()
        .get_workspace(&format!("{node}:{}", pirc_config::POTS_WORKSPACE_ID))
        .map_err(|_| "the chat node has no pots workspace".to_owned())?;
    let key = session_key(&app.db.lock(), pot_id, wake_id).map_err(|e| e.to_string())?;
    let session = start_session(app, &workspace, owner, &name, Some(pot_id), Some(&key))
        .await
        .map_err(|failure| failure.0)?;
    let saved = app
        .db
        .lock()
        .execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            params![session.id, pot_id],
        )
        .map_err(|e| e.to_string())?;
    if saved == 0 {
        // Deleted while the session was being made: nobody else knows of it.
        super::api::delete_pot_session(app, owner, &session.id).await;
        return Err("the pot was deleted".into());
    }
    {
        let conn = app.db.lock();
        conn.execute(
            "UPDATE pot_wakes SET details_json=json_remove(details_json,'$.sessionKey')
             WHERE pot_id=?1 AND json_extract(details_json,'$.sessionKey') IS NOT NULL",
            [pot_id],
        )
        .map_err(|e| e.to_string())?;
        super::autonomy::clear_applied(&conn, pot_id).map_err(|e| e.message)?;
    }
    Ok(session)
}

/// The pot's session is gone with its node: drop it and say so in the chat.
/// The next delivery makes a new one.
pub(super) fn forget_session(
    app: &AppState,
    owner: &str,
    pot_id: &str,
    session_id: &str,
) -> ApiResult<()> {
    {
        let conn = app.db.lock();
        let changed = conn.execute(
            "UPDATE pot_runtime SET session_id=NULL WHERE pot_id=?1 AND session_id=?2",
            params![pot_id, session_id],
        )?;
        if changed == 0 {
            return Ok(());
        }
        super::autonomy::clear_applied(&conn, pot_id)?;
        super::threads::post_notice(
            &conn,
            owner,
            pot_id,
            "The pot's earlier session is gone, so a new one was started. \
             It does not remember what was said before.",
            super::threads::Card::notice("session_restarted", Some(pot_id), json!({})),
        )?;
    }
    app.threads_changed(owner);
    app.pots_changed(owner);
    Ok(())
}

/// The key a pot's session is being made under: the one an earlier attempt
/// recorded, or a new one, noted on the wake that needs the session.
fn session_key(conn: &Connection, pot_id: &str, wake_id: &str) -> rusqlite::Result<String> {
    let earlier: Option<String> = conn
        .query_row(
            "SELECT json_extract(details_json,'$.sessionKey') FROM pot_wakes
             WHERE pot_id=?1 AND json_extract(details_json,'$.sessionKey') IS NOT NULL LIMIT 1",
            [pot_id],
            |r| r.get(0),
        )
        .optional()?;
    let key = earlier.unwrap_or_else(|| new_id("own"));
    conn.execute(
        "UPDATE pot_wakes SET details_json=json_set(details_json,'$.sessionKey',?2) WHERE id=?1",
        params![wake_id, key],
    )?;
    Ok(key)
}

/// What one claim attempt found: the wake to deliver, if any, and the budget
/// notice recorded while blocking it.
#[derive(Default)]
struct Claim {
    wake: Option<(String, String, Value)>,
    notice: Option<super::budget::ExhaustionNotice>,
    /// A queued wake was refused at delivery; its refusal is recorded.
    refused: bool,
    /// The wakes refused (their replies changed).
    refused_wakes: Vec<String>,
}

/// Claim the pot's next queued wake, unless one is in flight or the pot is
/// not active. The partial unique index makes a second claim fail.
fn claim(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    zone: &str,
    models: Option<&Models>,
) -> ApiResult<Claim> {
    let pot = store::read_any(conn, owner, pot_id)?;
    if pot.state != PotState::Active {
        return Ok(Claim::default());
    }
    // While an update drains, wakes stay queued; lifting the fence kicks
    // the pots again ([`release_held`]).
    if crate::updates::drain::fenced(conn)? {
        return Ok(Claim::default());
    }
    let mut refused = false;
    let mut refused_wakes = Vec::new();
    let (id, source, content, details, root, from_pot) = loop {
        let Some(next) = next_queued(conn, pot_id)? else {
            return Ok(Claim {
                refused,
                refused_wakes,
                ..Claim::default()
            });
        };
        // A summary of events loses the ones the pot may not observe now.
        if next.1 == "event" && super::missed::prune(conn, owner, pot_id, &next.0, &next.3)? {
            continue;
        }
        // A wake would run the model; the user is told instead, and no other
        // model is tried.
        let gone = super::autonomy::model_removed(conn, owner, pot_id, models)?
            .then(|| ApiError::new(409, "model_unavailable", REMOVED_SIGN_IN_MESSAGE));
        let refusal = match gone {
            Some(gone) => Some(gone),
            None => match missed(&next) {
                Some(note) => {
                    log_missed(conn, owner, pot_id, &note)?;
                    Some(ApiError::new(
                        409,
                        "reminder_missed",
                        "Missed: the reminder was more than a day late",
                    ))
                }
                None => refusal(conn, owner, pot_id, &next)?,
            },
        };
        if let Some(refusal) = refusal {
            // Refused at delivery: the wake leaves the queue, so it never
            // blocks the wakes behind it.
            conn.execute(
                "UPDATE pot_wakes SET state='failed',settled_at=?2,error=?3,refused=1
                 WHERE id=?1 AND state='queued'",
                params![next.0, now_ms(), refusal.message],
            )?;
            refused = true;
            refused_wakes.push(next.0.clone());
            continue;
        }
        break next;
    };
    // A pot without allowance has its model wakes wait; the answer to its
    // budget request still reaches it so it learns the user's decision.
    if source != "budget"
        && let Some((exhaustion, left)) = short_of_budget(conn, owner, pot_id, zone, models)?
    {
        return Ok(Claim {
            wake: None,
            notice: Some(super::budget::note_blocked(
                conn, owner, pot_id, zone, exhaustion, left,
            )?),
            refused,
            refused_wakes,
        });
    }
    // Rate ceilings delay delivery: the oldest wake stays queued until the
    // root or the pair is allowed again.
    let waiting = Claim {
        refused,
        refused_wakes: refused_wakes.clone(),
        ..Claim::default()
    };
    if super::guard::delivery_blocked(conn, root.as_deref(), from_pot.as_deref(), pot_id)? {
        return Ok(waiting);
    }
    // A wake may go out more than once under its id: each send is named, so
    // that the session's copy of an earlier one is not read as this one.
    let delivery = new_id("dlv");
    let claimed = conn.execute(
        "UPDATE pot_wakes SET state='delivering',
           details_json=json_set(
             json_remove(details_json,'$.needs','$.refusal','$.admitted','$.joinedTo'),
             '$.deliveryId',?3)
         WHERE id=?1 AND state='queued'
         AND NOT EXISTS(SELECT 1 FROM pot_wakes WHERE pot_id=?2 AND state IN ('delivering','delivered'))",
        params![id, pot_id, delivery],
    );
    let run_trust = match claimed {
        // The wake's input enters the context as it is claimed.
        Ok(1) => super::trust::admit_wake(conn, owner, pot_id, &id)?,
        Ok(_) => return Ok(waiting),
        Err(rusqlite::Error::SqliteFailure(failure, _))
            if failure.code == rusqlite::ErrorCode::ConstraintViolation =>
        {
            return Ok(waiting);
        }
        Err(error) => return Err(error.into()),
    };
    let details = envelope(&details, &id, &delivery, &source, run_trust);
    Ok(Claim {
        wake: Some((id, content, details)),
        notice: None,
        refused,
        refused_wakes,
    })
}

/// The details the session gets with a wake.
fn envelope(
    details: &str,
    wake_id: &str,
    delivery_id: &str,
    source: &str,
    run_trust: super::trust::Trust,
) -> Value {
    let mut details: Value = serde_json::from_str(details).unwrap_or_else(|_| json!({}));
    if let Some(details) = details.as_object_mut() {
        for own in [
            "sessionKey",
            "needs",
            "refusal",
            "admitted",
            "joined",
            "joinedTo",
        ] {
            details.remove(own);
        }
    }
    details["wakeId"] = json!(wake_id);
    details["deliveryId"] = json!(delivery_id);
    details["source"] = json!(source);
    // The envelope shows the run's trust: its input and the context it
    // enters (presentation only; the Gateway decides from its own records).
    details["trust"] = json!(run_trust);
    details
}

/// The model the pot is set to, as a refused wake records it.
fn configured_model(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<(String, String)> {
    let model = store::read(conn, owner, pot_id)?.input.models.main;
    Ok((model.provider, model.model))
}

/// What keeps the pot's next wake from the model: a used-up cap, or one with
/// less left than the request that was refused for this wake needed. Another
/// model is tried again.
pub(super) fn short_of_budget(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    zone: &str,
    models: Option<&Models>,
) -> ApiResult<Option<(super::budget::Exhaustion, i64)>> {
    let (provider, model) = configured_model(conn, owner, pot_id)?;
    let free = match models {
        Some(models) => {
            let count = store::settings(conn, owner)?.count_subscription_money;
            let pricing = crate::usage::pricing_in(models, &provider, &model);
            pricing.billed.is_none() && !(count && pricing.api_equivalent.is_some())
        }
        None => false,
    };
    if let Some(exhaustion) = super::budget::blocking(conn, owner, pot_id, zone, free)? {
        return Ok(Some((exhaustion, 0)));
    }
    let Some((_, _, _, details, ..)) = next_queued(conn, pot_id)? else {
        return Ok(None);
    };
    let needs = serde_json::from_str::<Value>(&details)
        .ok()
        .map(|mut details| details["needs"].take())
        .unwrap_or_default();
    if needs["provider"] != provider.as_str() || needs["model"] != model.as_str() {
        return Ok(None);
    }
    let windows = super::budget::windows(zone, now_ms());
    crate::usage::admission::shortfall(
        conn,
        owner,
        pot_id,
        &windows,
        needs["money"].as_i64().unwrap_or(0),
        needs["tokens"].as_i64().unwrap_or(0),
    )
}

/// A request of the pot's own session was admitted: the wake it handles ran.
pub fn admitted(conn: &Connection, pot_id: &str, session_id: &str) -> ApiResult<()> {
    conn.execute(
        "UPDATE pot_wakes SET details_json=json_set(details_json,'$.admitted',1)
         WHERE pot_id=?1 AND state IN ('delivering','delivered')
           AND EXISTS(SELECT 1 FROM pot_runtime WHERE pot_id=?1 AND session_id=?2)",
        params![pot_id, session_id],
    )?;
    Ok(())
}

/// A request of the pot's own session found no room: the wake it handles
/// notes what it needs and which limit said no.
pub fn refused_for_budget(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    session_id: &str,
    (money, tokens): (i64, i64),
    sentence: &str,
) -> ApiResult<()> {
    let (provider, model) = configured_model(conn, owner, pot_id)?;
    let needs = json!({ "provider": provider, "model": model, "money": money, "tokens": tokens });
    conn.execute(
        "UPDATE pot_wakes SET details_json=json_set(details_json,'$.needs',json(?3),'$.refusal',?4)
         WHERE pot_id=?1 AND state IN ('delivering','delivered')
           AND EXISTS(SELECT 1 FROM pot_runtime WHERE pot_id=?1 AND session_id=?2)",
        params![pot_id, session_id, needs.to_string(), sentence],
    )?;
    Ok(())
}

/// The note of a reminder that is too late to be delivered.
fn missed(wake: &QueuedWake) -> Option<String> {
    let (_, source, content, details, ..) = wake;
    if source != "reminder" {
        return None;
    }
    let due = serde_json::from_str::<Value>(details).ok()?["dueAt"].as_i64()?;
    (now_ms() - due > REMINDER_LATE_MS).then(|| content.clone())
}

fn log_missed(conn: &Connection, owner: &str, pot_id: &str, note: &str) -> ApiResult<()> {
    super::activity::log(
        conn,
        owner,
        pot_id,
        super::activity::Entry::new(
            super::activity::Kind::Refused,
            super::activity_text::Text::ReminderMissed {
                note: crate::dispatch::clip(&crate::dispatch::one_line(note), 200),
            },
        )
        .toward(super::activity::Counterpart::System),
    )?;
    Ok(())
}

/// Whether the chat node that hosts pots is bound and not connected. Nothing
/// is claimed for it meanwhile: the wakes wait, in order.
pub fn host_away(app: &crate::app::App) -> bool {
    let bound = app.db.lock().assistant_node().ok().flatten();
    bound.is_some_and(|node| app.nodes.get(&node).is_none())
}

/// Close a wake that was not delivered if nobody wants it any more: the user
/// stopped it, or its pot was archived.
fn close_if_unwanted(conn: &Connection, wake_id: &str) -> ApiResult<()> {
    let stopping: bool = conn.query_row(
        "SELECT stop_state IS 'stopping' FROM pot_wakes WHERE id=?1",
        [wake_id],
        |r| r.get(0),
    )?;
    if stopping && super::replies::not_sent(conn, wake_id)? {
        return Ok(());
    }
    conn.execute(
        "UPDATE pot_wakes SET state='failed',settled_at=?2,error='The pot was archived'
         WHERE id=?1 AND state IN ('queued','delivering','delivered')
           AND EXISTS(SELECT 1 FROM pots p WHERE p.id=pot_wakes.pot_id AND p.state='archived')",
        params![wake_id, now_ms()],
    )?;
    Ok(())
}

/// The pot's oldest queued wake whose root still delivers. A suspended or
/// stopped root delivers nothing: its wakes stay queued.
fn next_queued(conn: &Connection, pot_id: &str) -> ApiResult<Option<QueuedWake>> {
    Ok(conn
        .query_row(
            "SELECT w.id,w.source,w.content,w.details_json,w.causal_root,w.from_pot
             FROM pot_wakes w
             WHERE w.pot_id=?1 AND w.state='queued'
               AND json_extract(w.details_json,'$.joined') IS NULL
               AND (w.causal_root IS NULL
                 OR EXISTS(SELECT 1 FROM causal_roots r
                           WHERE r.id=w.causal_root AND r.state='active'))
             ORDER BY w.created_at, w.rowid LIMIT 1",
            [pot_id],
            |r| {
                Ok((
                    r.get(0)?,
                    r.get(1)?,
                    r.get(2)?,
                    r.get(3)?,
                    r.get(4)?,
                    r.get(5)?,
                ))
            },
        )
        .optional()?)
}

/// Why a queued wake may no longer be delivered, decided now: a pot's message
/// by the sender's and receiver's current rules, an observed event by the
/// receiver's current observe scopes. Other wakes come from the user or the
/// Gateway and need only the receiver to be active.
fn refusal(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    wake: &QueuedWake,
) -> ApiResult<Option<ApiError>> {
    let (wake_id, source, _, details, _, from_pot) = wake;
    // A group's wake is delivered only to a pot that is still in the group.
    let group = if source == "group" {
        let thread: Option<String> = conn
            .query_row(
                "SELECT thread_id FROM pot_wakes WHERE id=?1",
                [wake_id],
                |r| r.get(0),
            )
            .optional()?
            .flatten();
        Some(thread.unwrap_or_default())
    } else {
        None
    };
    if let (Some(thread_id), None) = (&group, from_pot) {
        // The user's own message in the group: no sender's rules apply.
        if !super::threads::is_group_member(conn, thread_id, pot_id)? {
            return Ok(Some(ApiError::new(
                403,
                "not_a_member",
                "You are no longer a member of that group",
            )));
        }
    }
    let effect = match (source.as_str(), from_pot.as_deref()) {
        ("group" | "dm", Some(from)) => Some((
            from,
            Effect::WakePot {
                to: pot_id,
                group: group.as_deref(),
            },
        )),
        ("event", _) => {
            let details: Value = serde_json::from_str(details).unwrap_or_else(|_| json!({}));
            match details["eventId"].as_str() {
                Some(event) => {
                    return decided(effects::decide(
                        conn,
                        owner,
                        pot_id,
                        &Effect::ObserveEvent { event_id: event },
                    ));
                }
                None => None,
            }
        }
        _ => None,
    };
    match effect {
        Some((from, effect)) => decided(effects::decide(conn, owner, from, &effect)),
        None => Ok(None),
    }
}

/// A decision as a refusal; a pot or event that is gone refuses too.
fn decided(decision: ApiResult<Decision>) -> ApiResult<Option<ApiError>> {
    match decision {
        Ok(Decision::Allowed(_)) => Ok(None),
        Ok(Decision::Refused(refusal)) => Ok(Some(refusal)),
        // A delivery is decided on permissions only; it never waits for a
        // card, and anything that did is not delivered.
        Ok(waiting @ Decision::AwaitingApproval(_)) => Ok(waiting.into_result().err()),
        Err(error) if error.status == 404 => Ok(Some(error)),
        Err(error) => Err(error),
    }
}

/// Claim the pot's next wake, for budget tests that must not need a Node.
#[cfg(test)]
pub fn claim_next(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    zone: &str,
) -> ApiResult<Option<String>> {
    Ok(claim(conn, owner, pot_id, zone, None)?
        .wake
        .map(|(id, _, _)| id))
}

/// Deliver the pot's next wake if nothing is in flight.
pub async fn pump(app: &AppState, owner: &str, pot_id: &str) -> ApiResult<()> {
    // The claim records any cap notice under the lock; its hints and push are
    // sent only after the lock is released.
    if promote_joined(&app.db.lock(), pot_id)? {
        return Box::pin(check_locked(app, owner, pot_id)).await;
    }
    if host_away(app) {
        return Ok(());
    }
    let models = app.models();
    let claimed = {
        let db = app.db.lock();
        claim(&db, owner, pot_id, &app.config.timezone, Some(&models))?
    };
    if claimed.refused {
        app.activity_changed(owner);
    }
    for wake_id in &claimed.refused_wakes {
        super::replies::changed(app, wake_id);
    }
    if let Some(notice) = claimed.notice {
        if notice.recorded {
            // The notice in the thread sends its own hint.
            app.activity_changed(owner);
        }
        if let Some(push) = notice.push {
            crate::push::notify(app, owner, push);
        }
    }
    let Some((id, content, details)) = claimed.wake else {
        return Ok(());
    };
    let session = match ensure_session(app, owner, pot_id, &id).await {
        Ok(session) => session,
        Err(reason) => {
            // Nothing left: the wake waits for the chat node, attempts unchanged.
            app.db.lock().execute(
                "UPDATE pot_wakes SET state='queued',error=?2 WHERE id=?1 AND state='delivering'",
                params![id, reason],
            )?;
            return Ok(());
        }
    };
    let settings = {
        let conn = app.db.lock();
        // Closed while its session was made ready: its pot was deleted.
        let wanted: bool = conn.query_row(
            "SELECT state='delivering' FROM pot_wakes WHERE id=?1",
            [&id],
            |r| r.get(0),
        )?;
        if !wanted {
            return Ok(());
        }
        super::autonomy::wake_settings(&conn, owner, pot_id)?
    };
    let mut message = json!({ "customType": "pot-wake", "content": content, "details": details });
    if let Some((model, thinking)) = &settings {
        message["model"] = json!({ "provider": model.provider, "id": model.model });
        message["thinking"] = json!(thinking);
    }
    let sent = match bring_files(app, &session, owner, &mut message).await {
        Ok(()) => super::delivery::send(app, &session, owner, message).await,
        Err(held) => held,
    };
    if matches!(sent, Sent::Gone(_)) {
        // The next attempt makes a new session.
        forget_session(app, owner, pot_id, &session.id)?;
        not_run(&app.db.lock(), &id)?;
        super::replies::changed(app, &id);
        return Box::pin(pump(app, owner, pot_id)).await;
    }
    let stop_asked = {
        let conn = app.db.lock();
        match sent {
            // Handled above.
            Sent::Gone(_) => {}
            Sent::Delivered => {
                if let Some((model, thinking)) = &settings {
                    super::autonomy::mark_applied(&conn, pot_id, model, thinking)?;
                }
                conn.execute(
                    "UPDATE pot_wakes SET state='delivered',delivered_at=?2,error=NULL,expires_at=?3
                     WHERE id=?1 AND state='delivering'",
                    params![id, now_ms(), now_ms() + super::replies::EXPIRY_MS],
                )?;
            }
            // It may have run: followed like a delivered wake, never sent again;
            // if the session never shows it, it is failed later.
            Sent::Uncertain(reason) => {
                conn.execute(
                    "UPDATE pot_wakes SET state='delivered',delivered_at=?2,error=?3,expires_at=?4
                     WHERE id=?1 AND state='delivering'",
                    params![id, now_ms(), reason, now_ms() + super::replies::EXPIRY_MS],
                )?;
            }
            // Nothing left the Gateway: it waits, and no attempt is counted.
            Sent::Offline(reason) => {
                close_if_unwanted(&conn, &id)?;
                conn.execute(
                    "UPDATE pot_wakes SET state='queued',error=?2 WHERE id=?1 AND state='delivering'",
                    params![id, reason],
                )?;
            }
            Sent::Refused(reason) => {
                close_if_unwanted(&conn, &id)?;
                // The Node refused or was never asked: the message did not run.
                conn.execute(
                    "UPDATE pot_wakes SET attempts=attempts+1,error=?2,
                      state=CASE WHEN attempts+1>=?3 THEN 'failed' ELSE 'queued' END
                     WHERE id=?1 AND state='delivering'",
                    params![id, reason, MAX_ATTEMPTS],
                )?;
            }
        }
        crate::trash::halt_again(&conn, pot_id)?;
        // The user asked to stop it while it was being sent.
        conn.query_row(
            "SELECT stop_state='stopping' AND state='delivered' FROM pot_wakes WHERE id=?1",
            [&id],
            |r| r.get::<_, Option<bool>>(0),
        )?
        .unwrap_or(false)
    };
    super::replies::changed(app, &id);
    if stop_asked {
        kick(app, owner, pot_id);
    }
    Ok(())
}

/// The files of the message a wake is about go to the pot's folder first. A
/// pot whose host cannot take them still gets the message, with the reason.
async fn bring_files(
    app: &AppState,
    session: &Session,
    owner: &str,
    message: &mut Value,
) -> Result<(), Sent> {
    use crate::chat_files::Handed;
    let Some(id) = message["details"]["messageId"].as_str().map(str::to_owned) else {
        return Ok(());
    };
    match crate::chat_files::hand_over(app, session, owner, &id).await {
        Handed::Uploads(uploads) if uploads.is_empty() => Ok(()),
        Handed::Uploads(uploads) => {
            message["uploadIds"] = json!(uploads);
            Ok(())
        }
        Handed::Without(reason) => {
            let content = message["content"].as_str().unwrap_or_default();
            message["content"] = json!(format!(
                "{content}\n\nThe files could not be brought to you: {reason}. \
                 Tell the user if you need them."
            ));
            Ok(())
        }
        Handed::Offline(reason) => Err(Sent::Offline(reason)),
        Handed::Failed(reason) => Err(Sent::Refused(reason)),
    }
}

/// The push for a pot's reply: only a pot's message in a thread the user
/// reads is news to the user.
pub(super) fn reply_push(
    conn: &Connection,
    pot_id: &str,
    message: &super::threads::Message,
) -> ApiResult<Option<crate::push::PushMessage>> {
    Ok(
        (message.author_kind == "pot" && user_in_thread(conn, &message.thread_id)?)
            .then(|| super::notify::reply(conn, pot_id, message)),
    )
}

/// The push for a round whose final answer is not in a thread the user reads,
/// when it wrote to the user before.
fn said_push(
    conn: &Connection,
    pot_id: &str,
    wake_id: &str,
) -> ApiResult<Option<crate::push::PushMessage>> {
    match super::threads::last_said(conn, pot_id, wake_id)? {
        Some(message) => reply_push(conn, pot_id, &message),
        None => Ok(None),
    }
}

/// Whether the user reads `thread` (a direct or group thread, not a pot DM).
fn user_in_thread(conn: &Connection, thread_id: &str) -> ApiResult<bool> {
    let kind: Option<String> = conn
        .query_row("SELECT kind FROM threads WHERE id=?1", [thread_id], |r| {
            r.get(0)
        })
        .optional()?;
    Ok(matches!(kind.as_deref(), Some("direct" | "group")))
}

/// One look at a pot at a time: a stop, a settlement and a delivery of the
/// same pot never interleave, so a stop is never mistaken for a natural end.
#[derive(Default)]
struct PotLocks(
    std::sync::Mutex<std::collections::HashMap<String, std::sync::Arc<tokio::sync::Mutex<()>>>>,
);

impl PotLocks {
    fn of(&self, pot_id: &str) -> std::sync::Arc<tokio::sync::Mutex<()>> {
        self.0
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .entry(pot_id.to_owned())
            .or_default()
            .clone()
    }
}

/// How long to wait before sending a stop again that the Node did not accept.
const STOP_RETRY_MS: i64 = 5_000;

/// What the Node answered to a session `stop`.
enum StopSent {
    /// The Node took the stop: the run in flight ends.
    Accepted,
    /// Not accepted (nothing to stop, the Node refused, or the answer was
    /// lost): the round's own outcome decides unless it is sent again.
    NotAccepted,
}

/// The session's `stop` command, the one the apps send, as the Gateway's own
/// client. Only [`check`] calls it, for the round in flight that has a stop
/// recorded.
async fn send_stop(app: &AppState, session: &Session, owner: &str) -> StopSent {
    let (Some(node_id), Some(remote)) = (&session.node_id, &session.pi_session_id) else {
        return StopSent::NotAccepted;
    };
    let request = pirc_protocol::NodeHttpRequest {
        method: pirc_protocol::HttpMethod::Post,
        url: format!(
            "/api/sessions/{}/commands",
            crate::routes::urlencoding_component(remote)
        ),
        user: owner.to_owned(),
        payload: Some(json!({
            "commandId": new_id("cmd"),
            "clientId": "gateway",
            "generation": 0,
            "payload": { "type": "stop" },
        })),
        body_base64: None,
        content_type: None,
    };
    match app.nodes.request(node_id, request).await {
        Ok(response) if response.status == 202 || response.status == 200 => StopSent::Accepted,
        _ => StopSent::NotAccepted,
    }
}

/// Follow the pot's delivered wake; when its run is over, keep the answer and
/// move on to the next wake.
pub async fn check(app: &AppState, owner: &str, pot_id: &str) -> ApiResult<()> {
    let lock = app.slots.get_or_init(PotLocks::default).of(pot_id);
    let _one_at_a_time = lock.lock().await;
    check_locked(app, owner, pot_id).await
}

/// The wake in flight.
struct InFlight {
    id: String,
    /// When it was delivered (else written).
    delivered_at: i64,
    session_id: Option<String>,
    stop_state: Option<String>,
    state: String,
    stop_acked: bool,
    stop_sent_at: i64,
    /// The name of its latest send; a wake sent by an older Gateway has none.
    delivery_id: Option<String>,
    /// The direct thread in which it answers the user.
    direct: Option<String>,
}

/// The message that joined the round in flight.
struct Joined {
    id: String,
    delivery_id: String,
    at: i64,
}

fn joined(conn: &Connection, pot_id: &str) -> rusqlite::Result<Option<Joined>> {
    conn.query_row(
        "SELECT id,json_extract(details_json,'$.deliveryId'),json_extract(details_json,'$.joined.at')
         FROM pot_wakes
         WHERE pot_id=?1 AND state='queued' AND json_extract(details_json,'$.joined') IS NOT NULL
         ORDER BY created_at,rowid LIMIT 1",
        [pot_id],
        |r| {
            Ok(Joined {
                id: r.get(0)?,
                delivery_id: r.get(1)?,
                at: r.get(2)?,
            })
        },
    )
    .optional()
}

/// The round in flight ended without the session having shown the message
/// that joined it: it is followed like a wake whose delivery is not confirmed,
/// so it is sent again only if the session never got it.
fn promote_joined(conn: &Connection, pot_id: &str) -> ApiResult<bool> {
    Ok(conn.execute(
        "UPDATE pot_wakes SET state='delivered',error=?2,expires_at=?3,
           delivered_at=json_extract(details_json,'$.joined.at'),
           details_json=json_remove(details_json,'$.joined')
         WHERE pot_id=?1 AND state='queued' AND json_extract(details_json,'$.joined') IS NOT NULL
           AND NOT EXISTS(SELECT 1 FROM pot_wakes w
             WHERE w.pot_id=?1 AND w.state IN ('delivering','delivered'))",
        params![pot_id, UNCONFIRMED, now_ms() + super::replies::EXPIRY_MS],
    )? > 0)
}

/// The user's next message in the thread of the round in flight, claimed to
/// join it: as [`claim`], without ending anything that would refuse it. What
/// keeps it from the running reply (an update, a used-up allowance, other
/// model settings) leaves it in the queue for [`claim`].
fn claim_join(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    (round, thread): (&str, &str),
    zone: &str,
    models: Option<&Models>,
) -> ApiResult<Option<(String, String, Value)>> {
    if store::read_any(conn, owner, pot_id)?.state != PotState::Active
        || crate::updates::drain::fenced(conn)?
        || joined(conn, pot_id)?.is_some()
    {
        return Ok(None);
    }
    let next: Option<(String, String, String, Option<String>)> = conn
        .query_row(
            "SELECT w.id,w.content,w.details_json,w.causal_root FROM pot_wakes w
             WHERE w.pot_id=?1 AND w.thread_id=?2 AND w.source='user' AND w.from_pot IS NULL
               AND w.state='queued' AND w.attempts=0 AND w.stop_state IS NULL
               AND (w.causal_root IS NULL
                 OR EXISTS(SELECT 1 FROM causal_roots r
                           WHERE r.id=w.causal_root AND r.state='active'))
             ORDER BY w.created_at, w.rowid LIMIT 1",
            params![pot_id, thread],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .optional()?;
    let Some((id, content, details, root)) = next else {
        return Ok(None);
    };
    if super::autonomy::model_removed(conn, owner, pot_id, models)?
        || super::autonomy::wake_settings(conn, owner, pot_id)?.is_some()
        || short_of_budget(conn, owner, pot_id, zone, models)?.is_some()
        || super::guard::delivery_blocked(conn, root.as_deref(), None, pot_id)?
    {
        return Ok(None);
    }
    let delivery = new_id("dlv");
    let run_trust = crate::db::atomic(conn, |conn| {
        conn.execute(
            "UPDATE pot_wakes SET details_json=json_set(
               json_remove(details_json,'$.needs','$.refusal','$.admitted','$.joinedTo'),
               '$.deliveryId',?2,'$.joined',json_object('to',?3,'at',?4))
             WHERE id=?1 AND state='queued'",
            params![id, delivery, round, now_ms()],
        )?;
        super::trust::admit_wake(conn, owner, pot_id, &id)
    })?;
    let mut details = envelope(&details, &id, &delivery, "user", run_trust);
    // The agent takes it at its next step; one that does not know this takes
    // it at the end of its run.
    details["joins"] = json!(round);
    Ok(Some((id, content, details)))
}

/// A message that could not join the round in flight waits for it to end.
fn part_again(conn: &Connection, wake_id: &str, refused: bool) -> ApiResult<()> {
    crate::db::atomic(conn, |conn| {
        conn.execute(
            "UPDATE pot_wakes SET details_json=json_remove(details_json,'$.joined'),
               attempts=attempts+?2
             WHERE id=?1 AND state='queued'",
            params![wake_id, i64::from(refused)],
        )?;
        // The user asked to stop it, or the round it joined, while it was
        // being sent.
        close_if_unwanted(conn, wake_id)
    })
}

/// Send the user's next message in the same direct thread into the round in
/// flight, which the session is working on.
async fn join(
    app: &AppState,
    owner: &str,
    pot_id: &str,
    session: &Session,
    round: (&str, &str),
) -> ApiResult<()> {
    let models = app.models();
    let claimed = claim_join(
        &app.db.lock(),
        owner,
        pot_id,
        round,
        &app.config.timezone,
        Some(&models),
    )?;
    let Some((id, content, details)) = claimed else {
        return Ok(());
    };
    let mut message = json!({ "customType": "pot-wake", "content": content, "details": details });
    let sent = match bring_files(app, session, owner, &mut message).await {
        Ok(()) => super::delivery::send(app, session, owner, message).await,
        Err(held) => held,
    };
    match sent {
        // Whether an uncertain one arrived shows in the session.
        Sent::Delivered | Sent::Uncertain(_) => {}
        Sent::Refused(_) => part_again(&app.db.lock(), &id, true)?,
        Sent::Offline(_) | Sent::Gone(_) => part_again(&app.db.lock(), &id, false)?,
    }
    super::replies::changed(app, &id);
    Ok(())
}

/// What the end of a round posted, told once it is saved.
#[derive(Default)]
struct Posted {
    message: bool,
    answered: bool,
    push: Option<crate::push::PushMessage>,
}

impl Posted {
    /// Post the answer of the settled round, or why it failed without one. The
    /// user is told of a round once, however many messages it wrote.
    fn of(conn: &Connection, pot_id: &str, wake_id: &str) -> ApiResult<Self> {
        if crate::trash::hides_wake(conn, wake_id)? {
            return Ok(Self::default());
        }
        if let Some(message) = super::threads::post_reply(conn, wake_id)? {
            return Ok(Self {
                message: true,
                answered: true,
                push: match reply_push(conn, pot_id, &message)? {
                    None => said_push(conn, pot_id, wake_id)?,
                    push => push,
                },
            });
        }
        // A run that failed without an answer says so where the user wrote,
        // instead of staying silent.
        Ok(Self {
            message: super::threads::post_wake_failure(conn, wake_id)?.is_some(),
            answered: false,
            push: said_push(conn, pot_id, wake_id)?,
        })
    }

    fn tell(self, app: &AppState, owner: &str) {
        if self.message {
            app.threads_changed(owner);
        }
        if self.answered {
            app.causal_roots_changed(owner);
        }
        if let Some(push) = self.push {
            crate::push::notify(app, owner, push);
        }
    }
}

/// The session took the message that joined the round in flight: the round
/// ends with the answer it had given, or with none when one answer is owed to
/// both, and the message's own round is the one in flight.
fn hand_over(
    conn: &Connection,
    pot_id: &str,
    wake_id: &str,
    next: &Joined,
    part: &Part,
    replying: bool,
) -> ApiResult<Posted> {
    crate::db::atomic(conn, |conn| {
        let (stopping, acked): (bool, bool) = conn.query_row(
            "SELECT stop_state IS 'stopping',stop_acked_at IS NOT NULL FROM pot_wakes WHERE id=?1",
            [wake_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let cut = matches!(part, Part::Cut(_));
        let posted = if stopping && cut {
            Posted {
                message: settle_stopped(conn, wake_id)?,
                ..Posted::default()
            }
        } else {
            let (reply, error) = match part {
                Part::Open => (None, None),
                Part::Answered(answer) | Part::Cut(answer) => (Some(answer), None),
                Part::Failed { answer, reason } => (Some(answer), Some(reason)),
            };
            conn.execute(
                "UPDATE pot_wakes SET state='settled',settled_at=?2,reply=?3,error=?4,
                   stop_state=CASE WHEN ?5 THEN 'stopped' ELSE stop_state END
                 WHERE id=?1",
                params![
                    wake_id,
                    now_ms(),
                    reply,
                    error,
                    stopping && *part == Part::Open
                ],
            )?;
            Posted::of(conn, pot_id, wake_id)?
        };
        let same_run = matches!(part, Part::Open | Part::Answered(_));
        conn.execute(
            "UPDATE pot_wakes SET state='delivered',delivered_at=?2,error=NULL,expires_at=?3,
               replying_at=CASE WHEN ?4 THEN ?5 END,
               details_json=CASE WHEN ?6
                 THEN json_set(json_remove(details_json,'$.joined'),'$.joinedTo',?7)
                 ELSE json_remove(details_json,'$.joined') END
             WHERE id=?1 AND state='queued'",
            params![
                next.id,
                next.at,
                now_ms() + super::replies::EXPIRY_MS,
                replying,
                now_ms(),
                same_run,
                wake_id
            ],
        )?;
        // The stop was for the run that goes on.
        if stopping && (*part == Part::Open || (acked && !cut)) {
            conn.execute(
                "UPDATE pot_wakes SET stop_state='stopping',
                   (stop_requested_at,stop_sent_at,stop_acked_at)=
                     (SELECT stop_requested_at,stop_sent_at,stop_acked_at
                      FROM pot_wakes WHERE id=?2)
                 WHERE id=?1",
                params![next.id, wake_id],
            )?;
        }
        Ok(posted)
    })
}

/// Why a wake is failed when its delivery stays unknown.
const UNCONFIRMED: &str = "Delivery could not be confirmed";

/// End a wake in flight because the user asked to stop it, without an answer.
fn settle_stopped(conn: &Connection, wake_id: &str) -> ApiResult<bool> {
    crate::db::atomic(conn, |conn| {
        let stopped = conn.execute(
            "UPDATE pot_wakes SET state='settled',settled_at=?2,reply=NULL,error=NULL,
               stop_state='stopped'
             WHERE id=?1 AND state IN ('delivering','delivered') AND stop_state='stopping'",
            params![wake_id, now_ms()],
        )? == 1;
        if stopped {
            super::threads::post_stop_notice(conn, wake_id)?;
        }
        Ok(stopped)
    })
}

/// A wake in flight that provably never ran: it ends as stopped if the user
/// asked for that, else it waits to be sent again.
fn not_run(conn: &Connection, wake_id: &str) -> ApiResult<()> {
    close_if_unwanted(conn, wake_id)?;
    conn.execute(
        "UPDATE pot_wakes SET attempts=attempts+1,delivered_at=NULL,
           error=CASE WHEN attempts+1>=?2 THEN ?3 END,
           settled_at=CASE WHEN attempts+1>=?2 THEN ?4 END,
           state=CASE WHEN attempts+1>=?2 THEN 'failed' ELSE 'queued' END
         WHERE id=?1 AND state IN ('delivering','delivered')",
        params![wake_id, MAX_ATTEMPTS, UNCONFIRMED, now_ms()],
    )?;
    Ok(())
}

/// The node no longer knows the session a wake in flight was sent to. A wake
/// whose delivery was never confirmed goes to a new session; one the pot was
/// working on ends as failed.
async fn lost_session(
    app: &AppState,
    owner: &str,
    pot_id: &str,
    session_id: &str,
    wake_id: &str,
    stopping: bool,
) -> ApiResult<()> {
    forget_session(app, owner, pot_id, session_id)?;
    {
        let conn = app.db.lock();
        let confirmed: bool = conn.query_row(
            "SELECT error IS NULL FROM pot_wakes WHERE id=?1",
            [wake_id],
            |r| r.get(0),
        )?;
        if stopping && confirmed {
            settle_stopped(&conn, wake_id)?;
        } else if confirmed {
            crate::db::atomic(&conn, |conn| {
                conn.execute(
                    "UPDATE pot_wakes SET state='settled',settled_at=?2,error=?3
                     WHERE id=?1 AND state='delivered'",
                    params![wake_id, now_ms(), "The pot's session is gone"],
                )?;
                super::threads::post_wake_failure(conn, wake_id)
            })?;
        } else {
            not_run(&conn, wake_id)?;
        }
    }
    app.threads_changed(owner);
    moved_on(app, owner, pot_id, wake_id).await
}

/// A wake in flight ended without the run having been followed: tell the apps
/// and go on with the pot's next one.
async fn moved_on(app: &AppState, owner: &str, pot_id: &str, wake_id: &str) -> ApiResult<()> {
    super::replies::changed(app, wake_id);
    app.threads_changed(owner);
    app.pots_changed(owner);
    pump(app, owner, pot_id).await
}

async fn check_locked(app: &AppState, owner: &str, pot_id: &str) -> ApiResult<()> {
    let found: Option<InFlight> = {
        let conn = app.db.lock();
        conn.query_row(
            "SELECT w.id, COALESCE(w.delivered_at,w.created_at), r.session_id, w.stop_state,
                    w.state, w.stop_acked_at IS NOT NULL, COALESCE(w.stop_sent_at,0),
                    json_extract(w.details_json,'$.deliveryId'),
                    (SELECT t.id FROM threads t
                     WHERE t.id=w.thread_id AND t.kind='direct' AND w.source='user')
             FROM pot_wakes w
             JOIN pot_runtime r ON r.pot_id=w.pot_id
             WHERE w.pot_id=?1 AND w.state IN ('delivering','delivered')",
            [pot_id],
            |r| {
                Ok(InFlight {
                    id: r.get(0)?,
                    delivered_at: r.get(1)?,
                    session_id: r.get(2)?,
                    stop_state: r.get(3)?,
                    state: r.get(4)?,
                    stop_acked: r.get(5)?,
                    stop_sent_at: r.get(6)?,
                    delivery_id: r.get(7)?,
                    direct: r.get(8)?,
                })
            },
        )
        .optional()?
    };
    let Some(mut wake) = found else {
        return pump(app, owner, pot_id).await;
    };
    let id = wake.id.clone();
    let Some(session_id) = wake.session_id.clone() else {
        // The pot's session was still being made: nothing was sent.
        not_run(&app.db.lock(), &id)?;
        return moved_on(app, owner, pot_id, &id).await;
    };
    // Only a send holds a wake `delivering`, and a send holds this pot's lock:
    // the Gateway stopped during one, so its outcome is unknown.
    if wake.state == "delivering" {
        let now = now_ms();
        app.db.lock().execute(
            "UPDATE pot_wakes SET state='delivered',delivered_at=?2,error=?3,expires_at=?4
             WHERE id=?1 AND state='delivering'",
            params![id, now, UNCONFIRMED, now + super::replies::EXPIRY_MS],
        )?;
        wake.state = "delivered".into();
        wake.delivered_at = now;
        super::replies::changed(app, &id);
    }
    let stopping = wake.stop_state.as_deref() == Some("stopping");
    let InFlight {
        delivered_at,
        stop_acked: acked,
        stop_sent_at,
        delivery_id,
        direct,
        ..
    } = wake;
    let next = joined(&app.db.lock(), pot_id)?;
    let found = app.db.lock().get_session(&session_id);
    let session = match found {
        Ok(session) => session,
        Err(error) if error.status == 404 => {
            return lost_session(app, owner, pot_id, &session_id, &id, stopping).await;
        }
        Err(error) => return Err(error),
    };
    let is_wake = |message: &Value, id: &str, delivery: Option<&str>| {
        let said = |key| {
            message
                .get("details")
                .and_then(|details| details.get(key))
                .and_then(Value::as_str)
        };
        said("wakeId") == Some(id)
            && delivery.is_none_or(|delivery| said("deliveryId") == Some(delivery))
    };
    let is_ours = |message: &Value| is_wake(message, &id, delivery_id.as_deref());
    let read_at = now_ms();
    let (mut progress, part) = read_round(app, &session, owner, delivered_at, is_ours, |message| {
        next.as_ref()
            .is_some_and(|next| is_wake(message, &next.id, Some(&next.delivery_id)))
    })
    .await
    .map_err(|failure| ApiError::new(503, "node_unavailable", failure.0))?;
    if let (Some(next), Some(part)) = (&next, part) {
        let replying = super::replies::shows_text(app, &session_id, &next.id);
        let posted = hand_over(&app.db.lock(), pot_id, &id, next, &part, replying)?;
        posted.tell(app, owner);
        super::replies::changed(app, &id);
        super::replies::changed(app, &next.id);
        app.pots_changed(owner);
        return Box::pin(check_locked(app, owner, pot_id)).await;
    }
    if progress == Progress::Gone {
        super::questions::reconcile(app, &session_id, &[], read_at);
        return lost_session(app, owner, pot_id, &session_id, &id, stopping).await;
    }
    // The session does not show it. If the Node does not hold it either, it
    // never ran; the transcript is read once more, after the Node's answer.
    if matches!(progress, Progress::Queued | Progress::Dropped)
        && super::delivery::held(app, &session, owner, &id).await == Some(false)
    {
        progress = read_progress(app, &session, owner, delivered_at, is_ours)
            .await
            .map_err(|failure| ApiError::new(503, "node_unavailable", failure.0))?;
        if matches!(progress, Progress::Queued | Progress::Dropped) {
            not_run(&app.db.lock(), &id)?;
            return moved_on(app, owner, pot_id, &id).await;
        }
    }
    match &progress {
        Progress::Waiting(dialogs) => {
            super::questions::reconcile(app, &session_id, dialogs, read_at);
        }
        Progress::Working | Progress::Over { .. } | Progress::Dropped => {
            super::questions::reconcile(app, &session_id, &[], read_at);
        }
        Progress::Queued | Progress::Unknown | Progress::Gone => {}
    }
    let mut stopped = false;
    // A stop is recorded for the round in flight: it is carried out before
    // anything else is decided about the round.
    if stopping {
        let over = matches!(progress, Progress::Over { .. } | Progress::Dropped);
        let mut accepted = acked;
        // A run that ended on its own before the stop landed keeps its own
        // result; otherwise the stop goes out (again, if the Node did not
        // take it a moment ago).
        let mut sent_at = stop_sent_at;
        if !accepted && !over && now_ms() - stop_sent_at >= STOP_RETRY_MS {
            // Recorded before it goes: the Node may take a stop whose answer
            // never comes back.
            sent_at = now_ms();
            app.db.lock().execute(
                "UPDATE pot_wakes SET stop_sent_at=?2
                 WHERE id=?1 AND state='delivered' AND stop_state='stopping'",
                params![id, sent_at],
            )?;
            let sent = send_stop(app, &session, owner).await;
            accepted = matches!(sent, StopSent::Accepted);
            if accepted {
                app.db.lock().execute(
                    "UPDATE pot_wakes SET stop_acked_at=?2
                     WHERE id=?1 AND state='delivered' AND stop_state='stopping'",
                    params![id, now_ms()],
                )?;
            }
            progress = read_progress(app, &session, owner, delivered_at, is_ours)
                .await
                .map_err(|failure| ApiError::new(503, "node_unavailable", failure.0))?;
        }
        let over = matches!(progress, Progress::Over { .. } | Progress::Dropped);
        // A run cut short after a stop went out was stopped by it.
        accepted |= sent_at > 0
            && matches!(&progress, Progress::Over { status, .. }
                if status == "cancelled" || status == "interrupted");
        if accepted {
            match progress {
                // The stop landed: whatever the run says now, the round ends
                // as stopped, without its answer. A stop clears the queue, so
                // a message the session never took is gone too.
                Progress::Over { .. } | Progress::Dropped | Progress::Queued => {
                    stopped = settle_stopped(&app.db.lock(), &id)?;
                    if stopped {
                        app.threads_changed(owner);
                    }
                }
                // Still ending: the next wake stays held.
                Progress::Working | Progress::Waiting(_) | Progress::Unknown | Progress::Gone => {
                    super::replies::renew(&app.db.lock(), pot_id, now_ms())?;
                    return Ok(());
                }
            }
        } else if !over {
            // The stop is not through yet and the run goes on: hold.
            super::replies::renew(&app.db.lock(), pot_id, now_ms())?;
            return Ok(());
        }
    }
    // An unconfirmed delivery turned out to have arrived.
    let mut checked = false;
    // What the round's end posted, told after it is saved.
    let mut posted = Posted::default();
    let working = progress == Progress::Working;
    // The end of the round and the message it posts are saved together.
    let settled = stopped
        || crate::db::atomic(&app.db.lock(), |conn| {
            // Refused before the model saw it: it waits for allowance.
            let waits = matches!(progress, Progress::Over { .. })
                && conn.execute(
                    "UPDATE pot_wakes SET state='queued',delivered_at=NULL,expires_at=NULL,error=NULL
                     WHERE id=?1 AND state='delivered' AND source!='budget'
                       AND json_extract(details_json,'$.needs') IS NOT NULL
                       AND json_extract(details_json,'$.admitted') IS NULL",
                    [&id],
                )? == 1;
            match progress {
                _ if waits => Ok(true),
                Progress::Over {
                    answer,
                    failure_reason,
                    ..
                } => {
                    conn.execute(
                        "UPDATE pot_wakes SET state='settled',settled_at=?2,reply=?3,
                       error=CASE WHEN ?4 IS NULL THEN NULL
                         ELSE COALESCE(json_extract(details_json,'$.refusal'),?4) END
                     WHERE id=?1",
                        params![id, now_ms(), answer, failure_reason],
                    )?;
                    posted = Posted::of(conn, pot_id, &id)?;
                    Ok(true)
                }
                Progress::Dropped => {
                    conn.execute(
                    "UPDATE pot_wakes SET state='failed',settled_at=?2,error='The pot stopped before it took the message' WHERE id=?1",
                    params![id, now_ms()],
                )?;
                    Ok(true)
                }
                // Never seen in the session: the delivery outcome is unknown. It is
                // not re-sent; after a while it is given up.
                Progress::Queued if now_ms() - delivered_at > UNSEEN_LIMIT_MS => {
                    conn.execute(
                        "UPDATE pot_wakes SET state='failed',settled_at=?2,error=?3 WHERE id=?1",
                        params![id, now_ms(), UNCONFIRMED],
                    )?;
                    Ok(true)
                }
                // Alive: its replies live on.
                Progress::Queued | Progress::Working | Progress::Waiting(_) => {
                    // It was taken after all: nothing is being checked any more.
                    if !matches!(progress, Progress::Queued)
                        && conn.execute(
                            "UPDATE pot_wakes SET error=NULL WHERE id=?1 AND state='delivered'
                               AND error IS NOT NULL",
                            [&id],
                        )? == 1
                    {
                        checked = true;
                    }
                    super::replies::renew(conn, pot_id, now_ms())?;
                    Ok(false)
                }
                Progress::Unknown | Progress::Gone => Ok(false),
            }
        })?;
    posted.tell(app, owner);
    if checked {
        super::replies::changed(app, &id);
    }
    if settled {
        super::replies::changed(app, &id);
        app.pots_changed(owner);
        pump(app, owner, pot_id).await?;
    } else if let (true, false, Some(thread)) = (working, stopping, &direct) {
        join(app, owner, pot_id, &session, (&id, thread)).await?;
    }
    Ok(())
}

/// Look at the pot again soon, without waiting for the sweep.
pub fn kick(app: &AppState, owner: &str, pot_id: &str) {
    let (app, owner, pot_id) = (app.clone(), owner.to_owned(), pot_id.to_owned());
    tokio::spawn(async move {
        if let Err(error) = check(&app, &owner, &pot_id).await {
            crate::log::warn_event("pot_failed", format!("pot {pot_id}: a step failed"))
                .id("pot", &pot_id)
                .code(error.code)
                .emit();
        }
    });
}

/// The pot whose own session `session_id` is, if any.
pub fn pot_of(conn: &Connection, session_id: &str) -> Option<(String, String)> {
    conn.query_row(
        "SELECT p.owner_user, p.id FROM pot_runtime r JOIN pots p ON p.id=r.pot_id WHERE r.session_id=?1",
        [session_id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )
    .optional()
    .ok()
    .flatten()
}

/// Kicks every pot with wakes waiting: the update drain fence was lifted.
pub fn release_held(app: &AppState) {
    let pots = pending(&app.db.lock()).unwrap_or_default();
    for (owner, pot_id) in pots {
        kick(app, &owner, &pot_id);
    }
}

/// Every pot with wakes not yet settled.
fn pending(conn: &Connection) -> rusqlite::Result<Vec<(String, String)>> {
    conn.prepare(
        "SELECT DISTINCT owner_user, pot_id FROM pot_wakes WHERE state IN ('queued','delivering','delivered')",
    )?
    .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
    .collect()
}

/// Keeps the event subscription alive for the Gateway's lifetime.
struct Runtime {
    _events: std::sync::Mutex<Option<crate::events::Subscription>>,
}

/// Follow pot sessions' events, and sweep for pots after a restart or a
/// missed event.
pub fn start(app: &AppState) {
    // Listeners run under the hub's lock: only hand the session on.
    let (sender, mut sessions) = tokio::sync::mpsc::unbounded_channel::<String>();
    let (noted, mut observed_sessions) = tokio::sync::mpsc::unbounded_channel::<String>();
    let observed = app.slots.get_or_init(super::trust::Observed::default);
    let noting = observed.clone();
    let (ended, mut ended_calls) =
        tokio::sync::mpsc::unbounded_channel::<(String, String, String)>();
    // Output a pot's session shows for the wake it took (`replying`).
    let replying = app.slots.get_or_init(super::replies::Observed::default);
    let (shown, mut shown_signals) =
        tokio::sync::mpsc::unbounded_channel::<super::replies::Signal>();
    let allowed = app.slots.get_or_init(super::tool_gate::Allowed::default);
    let finishing = allowed.clone();
    let subscription = app.events.subscribe_all(std::sync::Arc::new(move |event| {
        if crate::dispatch::is_watched_event(event) {
            let _ = sender.send(event.session_id.clone());
        }
        // A tool that returns outside content lowers the trust of the pot or
        // work session that ran it (plans/security.md, Step 3).
        if event.kind == "pi_event" && noting.note(&event.session_id, event.data.as_ref()) {
            let _ = noted.send(event.session_id.clone());
        }
        if let Some(signal) = replying.note(event) {
            let _ = shown.send(signal);
        }
        if event.kind == "pi_event" {
            finishing.forget_failed(&event.session_id, event.data.as_ref());
        }
        // A gated tool's call that ended: it must have been allowed.
        if event.kind == "pi_event"
            && let Some((tool, call)) = super::tool_gate::ended_call(event.data.as_ref())
        {
            let _ = ended.send((event.session_id.clone(), tool, call));
        }
    }));
    let checker = app.clone();
    tokio::spawn(async move {
        while let Some((session_id, tool, call)) = ended_calls.recv().await {
            let flagged = crate::db::atomic(&checker.db.lock(), |conn| {
                super::tool_gate::ended_unasked(conn, &allowed, &session_id, &tool, &call)
            });
            match flagged {
                Ok(Some(owner)) => {
                    checker.pots_changed(&owner);
                    checker.activity_changed(&owner);
                }
                Ok(None) => {}
                Err(error) => crate::log::warn_event(
                    "tool_gate_failed",
                    format!("session {session_id}: checking {tool} against the gate failed"),
                )
                .id("session", session_id)
                .code(error.code)
                .emit(),
            }
        }
    });
    let marker = app.clone();
    tokio::spawn(async move {
        while let Some(signal) = shown_signals.recv().await {
            if let Err(error) = super::replies::apply(&marker, signal) {
                crate::log::warn_event("reply_phase_failed", "reply phase failed")
                    .code(error.code)
                    .emit();
            }
        }
    });
    let recorder = app.clone();
    tokio::spawn(async move {
        while let Some(session_id) = observed_sessions.recv().await {
            let changed = observed.drain(&recorder.db.lock(), &session_id);
            match changed {
                Ok(Some(owner)) => {
                    recorder.pots_changed(&owner);
                    recorder.activity_changed(&owner);
                }
                Ok(None) => {}
                Err(error) => crate::log::warn_event(
                    "node_trust_failed",
                    format!("session {session_id} trust failed"),
                )
                .id("session", session_id)
                .code(error.code)
                .emit(),
            }
        }
    });
    app.slots.set(std::sync::Arc::new(Runtime {
        _events: std::sync::Mutex::new(Some(subscription)),
    }));
    let follower = app.clone();
    tokio::spawn(async move {
        while let Some(session_id) = sessions.recv().await {
            let found = pot_of(&follower.db.lock(), &session_id);
            if let Some((owner, pot_id)) = found {
                kick(&follower, &owner, &pot_id);
            }
        }
    });
    let app = app.clone();
    crate::sweeps::spawn("pot autonomy", move || async move {
        loop {
            let mut pots = pending(&app.db.lock()).unwrap_or_default();
            let models = app.models();
            match super::autonomy::sweep_served(&app.db.lock(), Some(&models), &app.config.timezone)
            {
                Ok(woken) => {
                    for (owner, _) in &woken {
                        app.activity_changed(owner);
                        app.causal_roots_changed(owner);
                    }
                    pots.extend(woken);
                }
                Err(error) => crate::log::warn_event("pot_failed", "pot autonomy failed")
                    .code(error.code)
                    .emit(),
            }
            pots.sort();
            pots.dedup();
            for (owner, pot_id) in pots {
                if let Err(error) = check(&app, &owner, &pot_id).await {
                    crate::log::warn_event("pot_failed", format!("pot {pot_id}: a step failed"))
                        .id("pot", &pot_id)
                        .code(error.code)
                        .emit();
                }
            }
            super::cleanup::retry(&app).await;
            tokio::time::sleep(SWEEP).await;
        }
    });
}
