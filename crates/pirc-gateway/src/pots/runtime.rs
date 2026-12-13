//! A pot's runtime (plans/pots.md, Runtime): each pot has one persistent session
//! in the chat node's `pots` workspace, allocated on first need. Wakes wait in
//! `pot_wakes` and are delivered one at a time as `pot-wake` messages; when the
//! run that took a wake is over, its last answer is the wake's reply.
//!
//! Delivery is at most once. A wake is claimed (`delivering`) before the
//! request leaves; one whose delivery outcome is unknown is never re-sent, and
//! is failed if the session never shows it.

use std::time::Duration;

use pirc_protocol::InputOrigin;
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};

use super::delivery::Sent;
use super::effects::{self, Decision, Effect};
use super::store::{self, PotState};
use crate::app::AppState;
use crate::db::{Session, Store};
use crate::dispatch::{Progress, read_progress, start_session};
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};

/// Delivery attempts before a wake is failed (each only after a refused send).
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
           caused_by,purpose_json,content,details_json,created_at,origin,input_trust)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)",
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
        ],
    )?;
    if let Some(root_id) = wake.causal_root
        && let Err(error) =
            super::guard::note_wake(conn, root_id, pot_id, wake.from_pot, &wake.purpose)
    {
        crate::log::warn(&format!("loop guard for root {root_id}: {}", error.message));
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
/// has none (or its session is gone).
async fn ensure_session(app: &AppState, owner: &str, pot_id: &str) -> Result<Session, String> {
    let (name, existing) = {
        let conn = app.db.lock();
        let pot = store::read(&conn, owner, pot_id).map_err(|e| e.message)?;
        let existing = pot
            .session_id
            .as_deref()
            .and_then(|id| conn.get_session(id).ok());
        (pot.input.profile.name, existing)
    };
    if let Some(session) = existing {
        return Ok(session);
    }
    let node = app
        .db
        .lock()
        .assistant_node()
        .map_err(|e| e.message)?
        .ok_or("no chat node hosts pots")?;
    let workspace = app
        .db
        .lock()
        .get_workspace(&format!("{node}:{}", pirc_config::POTS_WORKSPACE_ID))
        .map_err(|_| "the chat node has no pots workspace".to_owned())?;
    let session = start_session(app, &workspace, owner, &name, Some(pot_id))
        .await
        .map_err(|failure| failure.0)?;
    app.db
        .lock()
        .execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            params![session.id, pot_id],
        )
        .map_err(|e| e.to_string())?;
    super::autonomy::clear_applied(&app.db.lock(), pot_id).map_err(|e| e.message)?;
    Ok(session)
}

/// What one claim attempt found: the wake to deliver, if any, and the budget
/// notice recorded while blocking it.
#[derive(Default)]
struct Claim {
    wake: Option<(String, String, Value)>,
    notice: Option<super::budget::ExhaustionNotice>,
    /// A queued wake was refused at delivery; its refusal is recorded.
    refused: bool,
}

/// Claim the pot's next queued wake, unless one is in flight or the pot is
/// not active. The partial unique index makes a second claim fail.
fn claim(conn: &Connection, owner: &str, pot_id: &str, zone: &str) -> ApiResult<Claim> {
    let pot = store::read(conn, owner, pot_id)?;
    if pot.state != PotState::Active {
        return Ok(Claim::default());
    }
    // While an update drains, wakes stay queued; lifting the fence kicks
    // the pots again ([`release_held`]).
    if crate::updates::drain::fenced(conn)? {
        return Ok(Claim::default());
    }
    let mut refused = false;
    let (id, source, content, details, root, from_pot) = loop {
        let Some(next) = next_queued(conn, pot_id)? else {
            return Ok(Claim {
                refused,
                ..Claim::default()
            });
        };
        if let Some(refusal) = refusal(conn, owner, pot_id, &next)? {
            // Refused at delivery: the wake leaves the queue, so it never
            // blocks the wakes behind it.
            conn.execute(
                "UPDATE pot_wakes SET state='failed',settled_at=?2,error=?3 WHERE id=?1 AND state='queued'",
                params![next.0, now_ms(), refusal.message],
            )?;
            refused = true;
            continue;
        }
        break next;
    };
    // An exhausted pot's model wakes wait; the answer to its budget request
    // still reaches it so it learns the user's decision.
    if source != "budget"
        && let Some(notice) = super::budget::wake_blocked(conn, owner, pot_id, zone)?
    {
        return Ok(Claim {
            wake: None,
            notice: Some(notice),
            refused,
        });
    }
    // Rate ceilings delay delivery: the oldest wake stays queued until the
    // root or the pair is allowed again.
    let waiting = Claim {
        refused,
        ..Claim::default()
    };
    if super::guard::delivery_blocked(conn, root.as_deref(), from_pot.as_deref(), pot_id)? {
        return Ok(waiting);
    }
    let claimed = conn.execute(
        "UPDATE pot_wakes SET state='delivering' WHERE id=?1 AND state='queued'
         AND NOT EXISTS(SELECT 1 FROM pot_wakes WHERE pot_id=?2 AND state IN ('delivering','delivered'))",
        params![id, pot_id],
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
    let mut details: Value = serde_json::from_str(&details).unwrap_or_else(|_| json!({}));
    details["wakeId"] = json!(id);
    details["source"] = json!(source);
    // The envelope shows the run's trust: its input and the context it
    // enters (presentation only; the Gateway decides from its own records).
    details["trust"] = json!(run_trust);
    Ok(Claim {
        wake: Some((id, content, details)),
        notice: None,
        refused,
    })
}

/// The pot's oldest queued wake whose root still delivers. A suspended or
/// stopped root delivers nothing: its wakes stay queued.
fn next_queued(conn: &Connection, pot_id: &str) -> ApiResult<Option<QueuedWake>> {
    Ok(conn
        .query_row(
            "SELECT w.id,w.source,w.content,w.details_json,w.causal_root,w.from_pot
             FROM pot_wakes w
             WHERE w.pot_id=?1 AND w.state='queued'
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
    Ok(claim(conn, owner, pot_id, zone)?.wake.map(|(id, _, _)| id))
}

/// Deliver the pot's next wake if nothing is in flight.
pub async fn pump(app: &AppState, owner: &str, pot_id: &str) -> ApiResult<()> {
    // The claim records any cap notice under the lock; its hints and push are
    // sent only after the lock is released.
    let claimed = {
        let db = app.db.lock();
        claim(&db, owner, pot_id, &app.config.timezone)?
    };
    if claimed.refused {
        app.activity_changed(owner);
    }
    if let Some(notice) = claimed.notice {
        if notice.recorded {
            app.activity_changed(owner);
            app.threads_changed(owner);
        }
        if let Some(push) = notice.push {
            crate::push::notify(app, owner, push);
        }
    }
    let Some((id, content, details)) = claimed.wake else {
        return Ok(());
    };
    let session = match ensure_session(app, owner, pot_id).await {
        Ok(session) => session,
        Err(reason) => {
            // Nothing left: the wake waits for the chat node, attempts unchanged.
            app.db.lock().execute(
                "UPDATE pot_wakes SET state='queued',error=?2 WHERE id=?1",
                params![id, reason],
            )?;
            return Ok(());
        }
    };
    let settings = super::autonomy::wake_settings(&app.db.lock(), owner, pot_id)?;
    let mut message = json!({ "customType": "pot-wake", "content": content, "details": details });
    if let Some((model, thinking)) = &settings {
        message["model"] = json!({ "provider": model.provider, "id": model.model });
        message["thinking"] = json!(thinking);
    }
    let sent = super::delivery::send(app, &session, owner, message).await;
    let conn = app.db.lock();
    match sent {
        Sent::Delivered => {
            if let Some((model, thinking)) = &settings {
                super::autonomy::mark_applied(&conn, pot_id, model, thinking)?;
            }
            conn.execute(
                "UPDATE pot_wakes SET state='delivered',delivered_at=?2,error=NULL WHERE id=?1",
                params![id, now_ms()],
            )?;
        }
        // It may have run: followed like a delivered wake, never sent again;
        // if the session never shows it, it is failed later.
        Sent::Uncertain(reason) => {
            conn.execute(
                "UPDATE pot_wakes SET state='delivered',delivered_at=?2,error=?3 WHERE id=?1",
                params![id, now_ms(), reason],
            )?;
        }
        Sent::Refused(reason) => {
            // The Node refused or was never asked: the message did not run.
            conn.execute(
                "UPDATE pot_wakes SET attempts=attempts+1,error=?2,
                  state=CASE WHEN attempts+1>=?3 THEN 'failed' ELSE 'queued' END WHERE id=?1",
                params![id, reason, MAX_ATTEMPTS],
            )?;
        }
    }
    Ok(())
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

/// Whether the user reads `thread` (a direct or group thread, not a pot DM).
fn user_in_thread(conn: &Connection, thread_id: &str) -> ApiResult<bool> {
    let kind: Option<String> = conn
        .query_row("SELECT kind FROM threads WHERE id=?1", [thread_id], |r| {
            r.get(0)
        })
        .optional()?;
    Ok(matches!(kind.as_deref(), Some("direct" | "group")))
}

/// Follow the pot's delivered wake; when its run is over, keep the answer and
/// move on to the next wake.
pub async fn check(app: &AppState, owner: &str, pot_id: &str) -> ApiResult<()> {
    let found: Option<(String, i64, Option<String>)> = {
        let conn = app.db.lock();
        conn.query_row(
            "SELECT w.id, COALESCE(w.delivered_at,w.created_at), r.session_id FROM pot_wakes w
             JOIN pot_runtime r ON r.pot_id=w.pot_id
             WHERE w.pot_id=?1 AND w.state IN ('delivering','delivered')",
            [pot_id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()?
    };
    let Some((id, delivered_at, Some(session_id))) = found else {
        return pump(app, owner, pot_id).await;
    };
    let session = app.db.lock().get_session(&session_id)?;
    let progress = read_progress(app, &session, owner, delivered_at, |message| {
        message
            .get("details")
            .and_then(|details| details.get("wakeId"))
            .and_then(Value::as_str)
            == Some(id.as_str())
    })
    .await
    .map_err(|failure| ApiError::new(503, "node_unavailable", failure.0))?;
    let settled = {
        let conn = app.db.lock();
        match progress {
            Progress::Over {
                answer,
                failure_reason,
                ..
            } => {
                conn.execute(
                    "UPDATE pot_wakes SET state='settled',settled_at=?2,reply=?3,error=?4 WHERE id=?1",
                    params![id, now_ms(), answer, failure_reason],
                )?;
                if let Some(message) = super::threads::post_reply(&conn, &id)? {
                    app.threads_changed(owner);
                    app.causal_roots_changed(owner);
                    if let Some(push) = reply_push(&conn, pot_id, &message)? {
                        crate::push::notify(app, owner, push);
                    }
                } else if super::threads::post_wake_failure(&conn, &id)?.is_some() {
                    // A run that failed without an answer says so where the
                    // user wrote, instead of staying silent.
                    app.threads_changed(owner);
                }
                true
            }
            Progress::Dropped => {
                conn.execute(
                    "UPDATE pot_wakes SET state='failed',settled_at=?2,error='The pot stopped before it took the message' WHERE id=?1",
                    params![id, now_ms()],
                )?;
                true
            }
            // Never seen in the session: the delivery outcome is unknown. It is
            // not re-sent; after a while it is given up.
            Progress::Queued if now_ms() - delivered_at > UNSEEN_LIMIT_MS => {
                conn.execute(
                    "UPDATE pot_wakes SET state='failed',settled_at=?2,error='Delivery could not be confirmed' WHERE id=?1",
                    params![id, now_ms()],
                )?;
                true
            }
            Progress::Queued | Progress::Working | Progress::Waiting(_) | Progress::Unknown => {
                false
            }
        }
    };
    if settled {
        app.pots_changed(owner);
        pump(app, owner, pot_id).await?;
    }
    Ok(())
}

/// Look at the pot again soon, without waiting for the sweep.
pub fn kick(app: &AppState, owner: &str, pot_id: &str) {
    let (app, owner, pot_id) = (app.clone(), owner.to_owned(), pot_id.to_owned());
    tokio::spawn(async move {
        if let Err(error) = check(&app, &owner, &pot_id).await {
            crate::log::warn(&format!("pot {pot_id}: {}", error.message));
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
    let subscription = app.events.subscribe_all(std::sync::Arc::new(move |event| {
        if crate::dispatch::is_watched_event(event) {
            let _ = sender.send(event.session_id.clone());
        }
        // A tool that returns outside content lowers the trust of the pot or
        // work session that ran it (plans/security.md, Step 3).
        if event.kind == "pi_event" && noting.note(&event.session_id, event.data.as_ref()) {
            let _ = noted.send(event.session_id.clone());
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
        let allowed = checker
            .slots
            .get_or_init(super::tool_gate::Allowed::default);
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
                Err(error) => crate::log::warn(&format!(
                    "session {session_id}: checking {tool} against the gate: {}",
                    error.message
                )),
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
                Err(error) => {
                    crate::log::warn(&format!("session {session_id} trust: {}", error.message))
                }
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
    tokio::spawn(async move {
        loop {
            let mut pots = pending(&app.db.lock()).unwrap_or_default();
            match super::autonomy::sweep(&app.db.lock()) {
                Ok(woken) => {
                    for (owner, _) in &woken {
                        app.activity_changed(owner);
                        app.causal_roots_changed(owner);
                    }
                    pots.extend(woken);
                }
                Err(error) => crate::log::warn(&format!("pot autonomy: {}", error.message)),
            }
            pots.sort();
            pots.dedup();
            for (owner, pot_id) in pots {
                if let Err(error) = check(&app, &owner, &pot_id).await {
                    crate::log::warn(&format!("pot {pot_id}: {}", error.message));
                }
            }
            tokio::time::sleep(SWEEP).await;
        }
    });
}
