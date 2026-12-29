//! Observation (plans/pots.md, Observation and de-duplication), L0 and L1.
//!
//! The Gateway notices a fact on a source (a session's run finished or started
//! waiting for the user), records it once as an `obs_events` row without
//! content, and wakes every active pot whose observe scope covers the source
//! (`event` wakes; `obs_targets` remembers who was reached and through a lead
//! scope or not). Each pot keeps its own note (`obs_observations`, L1); notes
//! are never merged. A pot only learns of what its scopes cover, and never of
//! its own session, another pot's own session, or work it coordinates itself.

use std::collections::HashMap;

use std::sync::Arc;

use rusqlite::{Connection, OptionalExtension, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::sync::mpsc;

use super::quote::quoted;
use super::runtime::{self, NewWake, Source};
use crate::app::App;
use crate::db::Store;
use crate::dispatch::{node_request, text_of};
use crate::error::{ApiError, ApiResult};
use crate::routes::urlencoding_component;
use crate::util::{new_id, now_ms};

pub const MAX_NOTE: usize = 4000;
const MAX_EVIDENCE: usize = 20;
const MAX_ANSWER: usize = 4000;
/// How often the polled sources (schedules, calendar) are looked at.
const POLL: std::time::Duration = std::time::Duration::from_secs(30);
/// Ended schedule runs younger than this are observed (several polls, in case
/// one is missed; L0 keeps each fact once).
const POLL_WINDOW_MS: i64 = 10 * 60_000;
/// A calendar event is "starting soon" this long before it starts.
const SOON_MS: i64 = 30 * 60_000;

/// A session fact the Gateway observed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SessionCondition {
    RunFinished,
    WaitingInput,
}

impl SessionCondition {
    fn key(self) -> &'static str {
        match self {
            Self::RunFinished => "run_finished",
            Self::WaitingInput => "waiting_input",
        }
    }

    fn phrase(self) -> &'static str {
        match self {
            Self::RunFinished => "finished its run",
            Self::WaitingInput => "is waiting for the user",
        }
    }
}

/// Pots of `owner`, active first, an event about a session reaches, with whether a scope
/// they lead matched.
fn session_targets(
    conn: &Connection,
    owner: &str,
    session_id: &str,
) -> ApiResult<Vec<(String, bool)>> {
    let session = conn.get_session(session_id)?;
    let project: Option<String> = conn
        .query_row(
            "SELECT project_workspace_id FROM conversation_project_memberships
             WHERE session_id=?1 AND resolution='member'",
            [session_id],
            |r| r.get(0),
        )
        .optional()?
        .flatten();
    let rows: Vec<(String, bool)> = conn
        .prepare(
            // A paused pot is reached too, for its summary, but never leads.
            "SELECT p.id, max(s.lead AND p.state='active') FROM pots p
             JOIN pot_permissions perm ON perm.pot_id=p.id
             JOIN pot_observe_scopes s ON s.pot_id=p.id
             WHERE p.owner_user=?1 AND p.state IN ('active','paused')
               AND perm.reach IN ('observe','work')
               -- A project is a repository that conversations belong to, or
               -- the workspace they are in, each in a folder of its own.
               AND ((s.kind='session' AND s.ref=?2)
                 OR (s.kind IN ('workspace','project') AND s.ref=?3)
                 OR (s.kind='project' AND ?4 IS NOT NULL AND s.ref=?4))
               -- Not the pot's own session, nor any pot's, nor work it coordinates.
               AND NOT EXISTS(SELECT 1 FROM pot_runtime r WHERE r.session_id=?2)
               AND NOT EXISTS(SELECT 1 FROM pot_works w WHERE w.session_id=?2 AND w.pot_id=p.id)
             GROUP BY p.id ORDER BY p.state!='active', p.id",
        )?
        .query_map(
            params![owner, session_id, session.workspace_id, project],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?
        .collect::<Result<_, _>>()?;
    Ok(rows)
}

/// One observed fact, as L0 keys it.
struct Fact<'a> {
    owner: &'a str,
    source_kind: &'static str,
    source_ref: &'a str,
    condition: &'a str,
    occurrence: &'a str,
}

/// Record a fact once and queue `event` wakes for the pots it reaches.
/// Returns the pots woken (empty when the fact was already known).
fn emit(
    conn: &Connection,
    fact: Fact,
    targets: Vec<(String, bool)>,
    text: impl Fn(&str) -> String,
    details: Value,
    zone: &str,
) -> ApiResult<Vec<(String, String)>> {
    if targets.is_empty() {
        return Ok(Vec::new());
    }
    // The fact and its wakes are saved together: a fact recorded without
    // them would be known and never delivered.
    crate::db::atomic(conn, |conn| {
        record(conn, fact, targets, text, details, zone)
    })
}

fn record(
    conn: &Connection,
    fact: Fact,
    targets: Vec<(String, bool)>,
    text: impl Fn(&str) -> String,
    details: Value,
    zone: &str,
) -> ApiResult<Vec<(String, String)>> {
    let id = new_id("obs");
    let inserted = conn.execute(
        "INSERT OR IGNORE INTO obs_events(id,owner_user,source_kind,source_ref,condition_key,occurrence_key,created_at)
         VALUES(?1,?2,?3,?4,?5,?6,?7)",
        params![id, fact.owner, fact.source_kind, fact.source_ref, fact.condition, fact.occurrence, now_ms()],
    )?;
    if inserted == 0 {
        return Ok(Vec::new());
    }
    let text = text(&id);
    let mut details = details;
    details["eventId"] = json!(id);
    details["condition"] = json!(fact.condition);
    // One root per fact: every pot the event reaches shares its
    // depth. A lead scope's pot initiates it, otherwise the first target.
    let initiator = targets
        .iter()
        .find(|(_, lead)| *lead)
        .or_else(|| targets.first())
        .map(|(pot, _)| pot.clone())
        .expect("targets is not empty");
    let root = super::roots::start(
        conn,
        fact.owner,
        &initiator,
        super::roots::Origin::Event,
        &id,
        None,
        zone,
    )?
    .id;
    let purpose = super::guard::purpose(
        &format!("event:{}", fact.source_ref),
        "event",
        &format!("event:{id}"),
    );
    let mut woken = Vec::new();
    for (pot, lead) in targets {
        conn.execute(
            "INSERT INTO obs_targets(event_id,pot_id,lead) VALUES(?1,?2,?3)",
            params![id, pot, lead],
        )?;
        runtime::enqueue(
            conn,
            fact.owner,
            &pot,
            NewWake {
                source: Source::Event,
                thread_id: None,
                causal_root: Some(&root),
                depth: 0,
                from_pot: None,
                caused_by: None,
                purpose: purpose.clone(),
                content: &text,
                details: details.clone(),
                // The fact is typed, but its text quotes free text from the
                // source (a session, schedule or calendar title).
                trust: super::trust::Trust::External,
            },
        )?;
        woken.push((fact.owner.to_owned(), pot));
    }
    Ok(woken)
}

const NOT_A_REQUEST: &str = "Call observe_read with this eventId to look at it, and observe_note to \
     record what you notice. This is not a request from the user.";

/// Record a session fact once and wake the pots observing that session.
pub fn emit_session(
    conn: &Connection,
    session_id: &str,
    condition: SessionCondition,
    occurrence: &str,
    zone: &str,
) -> ApiResult<Vec<(String, String)>> {
    let session = conn.get_session(session_id)?;
    let Some(owner) = session.owner_user.clone() else {
        return Ok(Vec::new());
    };
    let targets = session_targets(conn, &owner, session_id)?;
    emit(
        conn,
        Fact {
            owner: &owner,
            source_kind: "session",
            source_ref: session_id,
            condition: condition.key(),
            occurrence,
        },
        targets,
        |id| {
            format!(
                "Observed (eventId {id}): the session named {} in {} {}. {NOT_A_REQUEST}",
                quoted(&session.name),
                session.workspace_id,
                condition.phrase()
            )
        },
        json!({ "sessionId": session_id }),
        zone,
    )
}

/// Observing pots of `owner`, active first, with a scope of `kind` that is all of
/// that kind (`ref` empty) or exactly `reference`.
fn kind_targets(
    conn: &Connection,
    owner: &str,
    kind: &str,
    reference: &str,
) -> ApiResult<Vec<(String, bool)>> {
    Ok(conn
        .prepare(
            "SELECT p.id, max(s.lead AND p.state='active') FROM pots p
             JOIN pot_permissions perm ON perm.pot_id=p.id
             JOIN pot_observe_scopes s ON s.pot_id=p.id
             WHERE p.owner_user=?1 AND p.state IN ('active','paused')
               AND perm.reach IN ('observe','work')
               AND s.kind=?2 AND (s.ref='' OR s.ref=?3)
             GROUP BY p.id ORDER BY p.state!='active', p.id",
        )?
        .query_map(params![owner, kind, reference], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })?
        .collect::<Result<_, _>>()?)
}

/// Schedule runs that ended recently (completed, failed or missed).
fn poll_schedules(conn: &Connection, now: i64, zone: &str) -> ApiResult<Vec<(String, String)>> {
    let runs: Vec<(String, String, String, String, String)> = conn
        .prepare(
            "SELECT r.id, r.schedule_id, r.owner_user, r.status, s.title FROM schedule_runs r
             JOIN schedules s ON s.id=r.schedule_id
             WHERE r.status IN ('completed','failed','missed')
               AND COALESCE(r.finished_at, r.created_at) >= ?1
             ORDER BY r.created_at LIMIT 500",
        )?
        .query_map([now - POLL_WINDOW_MS], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
        })?
        .collect::<Result<_, _>>()?;
    let mut woken = Vec::new();
    for (run, schedule, owner, status, title) in runs {
        let targets = kind_targets(conn, &owner, "schedules", &schedule)?;
        let condition = format!("run_{status}");
        woken.extend(emit(
            conn,
            Fact {
                owner: &owner,
                source_kind: "schedule_run",
                source_ref: &run,
                condition: &condition,
                occurrence: "1",
            },
            targets,
            |id| {
                format!(
                    "Observed (eventId {id}): a run of the schedule titled {} ended: {status}. {NOT_A_REQUEST}",
                    quoted(&title)
                )
            },
            json!({ "scheduleId": schedule, "runId": run }),
            zone,
        )?);
    }
    Ok(woken)
}

/// Calendar events starting within the next half hour.
fn poll_calendar(conn: &Connection, now: i64, zone: &str) -> ApiResult<Vec<(String, String)>> {
    let owners: Vec<String> = conn
        .prepare(
            "SELECT DISTINCT p.owner_user FROM pots p
             JOIN pot_observe_scopes s ON s.pot_id=p.id
             WHERE p.state IN ('active','paused') AND s.kind='calendar'",
        )?
        .query_map([], |r| r.get(0))?
        .collect::<Result<_, _>>()?;
    let mut woken = Vec::new();
    for owner in owners {
        let exceptions = crate::calendar::Exceptions::read(conn, &owner)?;
        for event in crate::calendar::list(conn, &owner)? {
            // One event that cannot be expanded holds no other back.
            let Ok(occurrences) =
                crate::calendar::event_occurrences(&exceptions, &event, now, now + SOON_MS)
            else {
                continue;
            };
            for (occurrence, spec) in occurrences {
                if occurrence.start_at < now || occurrence.start_at > now + SOON_MS {
                    continue;
                }
                let targets = kind_targets(conn, &owner, "calendar", &event.id)?;
                let minutes = (occurrence.start_at - now) / 60_000;
                woken.extend(emit(
                    conn,
                    Fact {
                        owner: &owner,
                        source_kind: "calendar",
                        source_ref: &event.id,
                        condition: "starting_soon",
                        occurrence: &occurrence.start_at.to_string(),
                    },
                    targets,
                    |id| {
                        format!(
                            "Observed (eventId {id}): the calendar event titled {} starts in about {minutes} minutes. {NOT_A_REQUEST}",
                            quoted(&spec.title)
                        )
                    },
                    json!({ "calendarEventId": event.id, "startAt": occurrence.start_at }),
                    zone,
                )?);
            }
        }
    }
    Ok(woken)
}

/// Look at the polled sources once; facts already known are skipped.
pub fn poll(conn: &Connection, now: i64, zone: &str) -> ApiResult<Vec<(String, String)>> {
    let mut woken = poll_schedules(conn, now, zone)?;
    woken.extend(poll_calendar(conn, now, zone)?);
    Ok(woken)
}

/// Hands woken pots to the runtime from code that holds only `&App`.
struct Runtime {
    kicks: mpsc::UnboundedSender<(String, String)>,
    /// Sessions that started waiting, whose questions are still to be read.
    waiting: mpsc::UnboundedSender<String>,
}

/// Start delivering the wakes observations queue.
pub fn start(app: &crate::app::AppState) {
    let (kicks, mut pending) = mpsc::unbounded_channel::<(String, String)>();
    let (waiting, mut asking) = mpsc::unbounded_channel::<String>();
    app.slots.set(Arc::new(Runtime { kicks, waiting }));
    let reader = app.clone();
    tokio::spawn(async move {
        while let Some(session_id) = asking.recv().await {
            read_questions(&reader, &session_id).await;
        }
    });
    let kicker = app.clone();
    tokio::spawn(async move {
        while let Some((owner, pot)) = pending.recv().await {
            runtime::kick(&kicker, &owner, &pot);
        }
    });
    let app = app.clone();
    crate::sweeps::spawn("pot observations", move || async move {
        let mut interval = tokio::time::interval(POLL);
        loop {
            interval.tick().await;
            let woken = poll(&app.db.lock(), now_ms(), &app.config.timezone);
            match woken {
                Ok(woken) => {
                    for (owner, pot) in woken {
                        runtime::kick(&app, &owner, &pot);
                    }
                }
                Err(error) => {
                    crate::log::warn_event("pot_observation_failed", "pot observation poll failed")
                        .code(error.code)
                        .emit()
                }
            }
        }
    });
}

/// A report says `session_id` waits for the user. That report repeats after
/// every reconnect and Gateway restart, so what is observed is each question,
/// by its own ID: they are read from the node.
pub fn on_waiting(app: &App, session_id: &str) {
    if let Some(runtime) = app.slots.get::<Runtime>() {
        let _ = runtime.waiting.send(session_id.to_owned());
    }
}

async fn read_questions(app: &crate::app::AppState, session_id: &str) {
    let found = {
        let conn = app.db.lock();
        conn.get_session(session_id).ok().filter(|session| {
            session.owner_user.as_deref().is_some_and(|owner| {
                session_targets(&conn, owner, session_id).is_ok_and(|targets| !targets.is_empty())
            })
        })
    };
    let Some(session) = found else {
        return;
    };
    let (Some(node_id), Some(remote), Some(owner)) = (
        &session.node_id,
        &session.pi_session_id,
        &session.owner_user,
    ) else {
        return;
    };
    let snapshot = node_request(
        app,
        node_id,
        owner,
        pirc_protocol::HttpMethod::Get,
        format!("/api/sessions/{}/snapshot", urlencoding_component(remote)),
        None,
    )
    .await;
    let Ok(snapshot) = snapshot else {
        return;
    };
    for question in snapshot["interactions"].as_array().into_iter().flatten() {
        let pending = question["status"]
            .as_str()
            .is_none_or(|status| status == "pending");
        if let Some(id) = question["id"].as_str()
            && pending
        {
            on_session(app, session_id, SessionCondition::WaitingInput, id);
        }
    }
}

/// A session's live activity changed (`node_events.rs`).
pub fn on_session(app: &App, session_id: &str, condition: SessionCondition, occurrence: &str) {
    let woken = match emit_session(
        &app.db.lock(),
        session_id,
        condition,
        occurrence,
        &app.config.timezone,
    ) {
        Ok(woken) => woken,
        Err(error) => {
            crate::log::warn_event(
                "pot_observation_failed",
                format!("observation of {session_id} failed"),
            )
            .id("session", session_id)
            .code(error.code)
            .emit();
            return;
        }
    };
    let mut owners: Vec<&str> = woken.iter().map(|(owner, _)| owner.as_str()).collect();
    owners.sort();
    owners.dedup();
    for owner in owners {
        app.causal_roots_changed(owner);
    }
    if let Some(runtime) = app.slots.get::<Runtime>() {
        for kick in woken {
            let _ = runtime.kicks.send(kick);
        }
    }
}

/// The event, if it reached the pot.
fn reached(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    event_id: &str,
) -> ApiResult<(String, String, String)> {
    conn.query_row(
        "SELECT e.source_kind, e.source_ref, e.condition_key FROM obs_events e
         JOIN obs_targets t ON t.event_id=e.id
         WHERE e.id=?1 AND e.owner_user=?2 AND t.pot_id=?3",
        params![event_id, owner, pot_id],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    )
    .optional()?
    .ok_or_else(|| ApiError::not_found("No such event reached you"))
}

/// Whether an event that reached the pot is still covered by its current
/// reach and observe scopes, matched the way [`emit`] matched them. A session
/// event is covered by a session, workspace or project scope, and not once the
/// session is gone. A schedule or calendar event is covered by a scope of its
/// kind with an empty ref (every source of the kind) or naming its source;
/// the source itself need not still exist.
pub(super) fn observes(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    event_id: &str,
) -> ApiResult<bool> {
    let (kind, reference, _) = reached(conn, owner, pot_id, event_id)?;
    let targets = match kind.as_str() {
        "session" => match session_targets(conn, owner, &reference) {
            Ok(targets) => targets,
            Err(error) if error.status == 404 => return Ok(false),
            Err(error) => return Err(error),
        },
        "schedule_run" => {
            let schedule = event_schedule(conn, pot_id, event_id, &reference)?;
            kind_targets(conn, owner, "schedules", schedule.as_deref().unwrap_or(""))?
        }
        "calendar" => kind_targets(conn, owner, "calendar", &reference)?,
        _ => return Ok(false),
    };
    Ok(targets.iter().any(|(pot, _)| pot == pot_id))
}

/// The schedule a run event is about. Old runs are pruned, so the event's
/// own wake, which names the schedule, is read first. Without either, only a
/// scope over every schedule covers the event.
fn event_schedule(
    conn: &Connection,
    pot_id: &str,
    event_id: &str,
    run_id: &str,
) -> ApiResult<Option<String>> {
    let from_wake: Option<String> = conn
        .query_row(
            "SELECT json_extract(details_json,'$.scheduleId') FROM pot_wakes
             WHERE pot_id=?1 AND source='event' AND json_extract(details_json,'$.eventId')=?2
             ORDER BY rowid LIMIT 1",
            params![pot_id, event_id],
            |r| r.get(0),
        )
        .optional()?
        .flatten();
    if from_wake.is_some() {
        return Ok(from_wake);
    }
    Ok(conn
        .query_row(
            "SELECT schedule_id FROM schedule_runs WHERE id=?1",
            [run_id],
            |r| r.get(0),
        )
        .optional()?)
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Note {
    pub event_id: String,
    pub note: String,
    #[serde(default)]
    pub evidence: Vec<String>,
    /// Ask to tell the user (L2): the lead pot does, or everyone's notes merge.
    #[serde(default)]
    pub notify: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Observation {
    pub id: String,
    pub pot_id: String,
    pub event_id: String,
    pub note: String,
    pub evidence: Vec<String>,
    pub created_at: i64,
    /// The pot's effective trust when it wrote the note.
    pub trust: super::trust::Trust,
}

/// What a note did beyond being kept.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Noted {
    pub observation: Observation,
    /// The event's notification, if there is one; the note is attached to it.
    pub notification_id: Option<String>,
    /// This note created the notification: the user is told now.
    pub notified: bool,
    /// A lead pot tells the user about this event, not this pot.
    pub lead_pot: Option<String>,
}

/// Attach an observation to the event's notification, if there is one.
fn attach(
    conn: &Connection,
    owner: &str,
    event_id: &str,
    observation_id: &str,
) -> ApiResult<Option<String>> {
    let id: Option<String> = conn
        .query_row(
            "SELECT id FROM obs_notifications WHERE owner_user=?1 AND event_id=?2",
            params![owner, event_id],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(id) = &id {
        conn.execute(
            "UPDATE obs_notifications SET observation_ids_json=json_insert(observation_ids_json,'$[#]',?2),
              updated_at=?3, state='open' WHERE id=?1
              AND NOT EXISTS(SELECT 1 FROM json_each(observation_ids_json) WHERE value=?2)",
            params![id, observation_id, now_ms()],
        )?;
    }
    Ok(id)
}

/// Attach the notes written before the event had a notification, oldest
/// first.
fn attach_earlier(conn: &Connection, owner: &str, event_id: &str) -> ApiResult<()> {
    let earlier: Vec<String> = conn
        .prepare(
            "SELECT o.id FROM obs_observations o JOIN pots p ON p.id=o.pot_id
             WHERE o.event_id=?1 AND p.owner_user=?2 ORDER BY o.created_at, o.rowid",
        )?
        .query_map(params![event_id, owner], |r| r.get(0))?
        .collect::<Result<_, _>>()?;
    for observation in earlier {
        attach(conn, owner, event_id, &observation)?;
    }
    Ok(())
}

/// The pot's L1 note on an event that reached it (one per pot and event),
/// attached to the event's notification; with `notify`, the notification is
/// created by the lead pot, or merged when the event reached no lead.
pub fn note(conn: &Connection, owner: &str, pot_id: &str, input: Note) -> ApiResult<Noted> {
    let notify = input.notify;
    let event_id = input.event_id.clone();
    let observation = keep_note(conn, owner, pot_id, input)?;
    // A lead that was paused or retired since the event tells nobody, so it
    // holds no other pot back.
    let leads: Vec<String> = conn
        .prepare(
            "SELECT t.pot_id FROM obs_targets t JOIN pots p ON p.id=t.pot_id
             WHERE t.event_id=?1 AND t.lead=1 AND p.state='active' ORDER BY t.pot_id",
        )?
        .query_map([&event_id], |r| r.get(0))?
        .collect::<Result<_, _>>()?;
    let mut lead_pot = None;
    let mut notified = false;
    if notify {
        if !leads.is_empty() && !leads.iter().any(|lead| lead == pot_id) {
            lead_pot = Some(
                conn.query_row("SELECT name FROM pots WHERE id=?1", [&leads[0]], |r| {
                    r.get(0)
                })
                .unwrap_or_else(|_| leads[0].clone()),
            );
        } else {
            let issuer = (!leads.is_empty()).then_some(pot_id);
            let stamp = now_ms();
            notified = conn.execute(
                "INSERT OR IGNORE INTO obs_notifications(id,owner_user,event_id,issuer_pot_id,created_at,updated_at)
                 VALUES(?1,?2,?3,?4,?5,?5)",
                params![new_id("notif"), owner, event_id, issuer, stamp],
            )? == 1;
        }
    }
    if notified {
        attach_earlier(conn, owner, &event_id)?;
    }
    let notification_id = attach(conn, owner, &event_id, &observation.id)?;
    if notified {
        let preview: String = observation.note.chars().take(160).collect();
        super::activity::log(
            conn,
            owner,
            pot_id,
            super::activity::Entry::new(
                super::activity::Kind::ForwardedToUser,
                format!("Told the user: {preview}"),
            )
            .toward(super::activity::Counterpart::User),
        )?;
    }
    Ok(Noted {
        observation,
        notification_id,
        notified,
        lead_pot,
    })
}

fn keep_note(conn: &Connection, owner: &str, pot_id: &str, input: Note) -> ApiResult<Observation> {
    reached(conn, owner, pot_id, &input.event_id)?;
    let note = input.note.trim();
    if note.is_empty() || note.chars().count() > MAX_NOTE {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "A note is 1 to 4000 characters",
        ));
    }
    if input.evidence.len() > MAX_EVIDENCE
        || input.evidence.iter().any(|e| e.is_empty() || e.len() > 500)
    {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "Up to 20 evidence references of 1 to 500 bytes",
        ));
    }
    let id = new_id("obsn");
    let (trust, _) = super::trust::effective(conn, owner, pot_id)?;
    let inserted = conn.execute(
        "INSERT OR IGNORE INTO obs_observations(id,pot_id,event_id,note,evidence_json,created_at,trust)
         VALUES(?1,?2,?3,?4,?5,?6,?7)",
        params![
            id,
            pot_id,
            input.event_id,
            note,
            serde_json::to_string(&input.evidence).expect("strings serialize"),
            now_ms(),
            trust.as_str()
        ],
    )?;
    if inserted == 0 {
        return Err(ApiError::new(
            409,
            "already_noted",
            "You already noted this event",
        ));
    }
    Ok(Observation {
        id,
        pot_id: pot_id.to_owned(),
        event_id: input.event_id,
        note: note.to_owned(),
        evidence: input.evidence,
        created_at: now_ms(),
        trust,
    })
}

/// The part of an answer a pot is shown, `from` characters in, and where the
/// next part starts when the answer goes on.
pub(super) fn answer_part(text: &str, from: usize) -> (String, Option<usize>) {
    let mut rest = text.chars().skip(from);
    let part = rest.by_ref().take(MAX_ANSWER).collect();
    let next = rest.next().map(|_| from + MAX_ANSWER);
    (part, next)
}

/// What an observed session shows, read only: its name, run status and last
/// answer.
pub async fn read(
    app: &App,
    owner: &str,
    pot_id: &str,
    event_id: &str,
    answer_from: usize,
) -> ApiResult<Value> {
    let (kind, source, condition) = reached(&app.db.lock(), owner, pot_id, event_id)?;
    match kind.as_str() {
        "schedule_run" => {
            let run: Option<(String, String, Option<String>, Option<String>)> = app
                .db
                .lock()
                .query_row(
                    "SELECT s.title, r.status, r.result, r.session_id FROM schedule_runs r
                     JOIN schedules s ON s.id=r.schedule_id WHERE r.id=?1 AND r.owner_user=?2",
                    params![source, owner],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                )
                .optional()?;
            let Some((title, status, result, session)) = run else {
                return Ok(json!({ "eventId": event_id, "condition": condition, "gone": true }));
            };
            let (result, next) = match result {
                Some(text) => {
                    let (part, next) = answer_part(&text, answer_from);
                    (Some(part), next)
                }
                None => (None, None),
            };
            let mut out = json!({
                "eventId": event_id,
                "condition": condition,
                "scheduleRun": { "id": source, "title": title, "status": status, "result": result, "sessionId": session },
            });
            if let Some(next) = next {
                out["answerNext"] = json!(next);
            }
            return Ok(out);
        }
        "calendar" => {
            let event = crate::calendar::list(&app.db.lock(), owner)?
                .into_iter()
                .find(|event| event.id == source);
            let Some(event) = event else {
                return Ok(json!({ "eventId": event_id, "condition": condition, "gone": true }));
            };
            return Ok(json!({
                "eventId": event_id,
                "condition": condition,
                "calendarEvent": {
                    "id": event.id, "title": event.spec.title, "start": event.spec.start,
                    "end": event.spec.end, "timezone": event.spec.timezone,
                    "location": event.spec.location, "description": event.spec.description,
                },
            }));
        }
        _ => {}
    }
    let session = app.db.lock().get_session(&source)?;
    let mut out = json!({
        "eventId": event_id,
        "condition": condition,
        "session": { "id": session.id, "name": session.name, "workspaceId": session.workspace_id },
    });
    let (Some(node), Some(remote)) = (&session.node_id, &session.pi_session_id) else {
        return Ok(out);
    };
    let snapshot = node_request(
        app,
        node,
        owner,
        pirc_protocol::HttpMethod::Get,
        format!("/api/sessions/{}/snapshot", urlencoding_component(remote)),
        None,
    )
    .await
    .map_err(|failure| ApiError::new(503, "node_unavailable", failure.0))?;
    out["run"] = snapshot["run"]["status"].clone();
    let answer = snapshot["history"]
        .as_array()
        .and_then(|history| {
            history
                .iter()
                .rev()
                .find(|m| m["role"] == "assistant" && !text_of(m).is_empty())
        })
        .map(|m| answer_part(&text_of(m), answer_from));
    if let Some(next) = answer.as_ref().and_then(|(_, next)| *next) {
        out["answerNext"] = json!(next);
    }
    out["lastAnswer"] = json!(answer.map(|(part, _)| part));
    Ok(out)
}

/// One notification as the user sees it: the event and every attached note.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Notification {
    pub id: String,
    pub event_id: String,
    pub source_kind: String,
    pub source_ref: String,
    /// The session of an observed scheduled run, to open it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
    pub condition: String,
    /// The lead pot that told the user; absent when merged.
    pub issuer_pot_id: Option<String>,
    pub observations: Vec<NotedBy>,
    pub state: String,
    pub created_at: i64,
    pub updated_at: i64,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NotedBy {
    pub pot_id: String,
    pub pot_name: String,
    pub note: String,
    pub evidence: Vec<String>,
    pub created_at: i64,
    /// The noting pot's effective trust when it wrote the note; absent once
    /// the pot is deleted and its note with it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub trust: Option<super::trust::Trust>,
}

fn notification(conn: &Connection, row: NotificationRow) -> ApiResult<Notification> {
    Ok(assembled(conn, vec![row])?.remove(0))
}

/// Each row with its attached notes, all the notes read with one statement.
fn assembled(conn: &Connection, rows: Vec<NotificationRow>) -> ApiResult<Vec<Notification>> {
    let rows: Vec<(NotificationRow, Vec<String>)> = rows
        .into_iter()
        .map(|row| {
            let ids = serde_json::from_str(&row.6).unwrap_or_default();
            (row, ids)
        })
        .collect();
    let wanted: Vec<&String> = rows.iter().flat_map(|(_, ids)| ids).collect();
    let mut notes: HashMap<String, NotedBy> = conn
        .prepare(
            "SELECT o.id, o.pot_id, p.name, o.note, o.evidence_json, o.created_at, o.trust
             FROM obs_observations o JOIN pots p ON p.id=o.pot_id
             WHERE o.id IN (SELECT value FROM json_each(?1))",
        )?
        .query_map(
            [serde_json::to_string(&wanted).expect("strings serialize")],
            |r| {
                let evidence: String = r.get(4)?;
                Ok((
                    r.get(0)?,
                    NotedBy {
                        pot_id: r.get(1)?,
                        pot_name: r.get(2)?,
                        note: r.get(3)?,
                        evidence: serde_json::from_str(&evidence).unwrap_or_default(),
                        created_at: r.get(5)?,
                        trust: Some(super::trust::stored(r.get(6)?)),
                    },
                ))
            },
        )?
        .collect::<Result<_, _>>()?;
    // A note that is gone went with its pot: its name is kept.
    if wanted.iter().any(|id| !notes.contains_key(*id)) {
        notes.extend(deleted_noters(conn, &rows)?);
    }
    let runs: Vec<&String> = rows
        .iter()
        .filter(|(row, _)| row.2 == "schedule_run")
        .map(|(row, _)| &row.3)
        .collect();
    let sessions: HashMap<String, String> = if runs.is_empty() {
        HashMap::new()
    } else {
        conn.prepare(
            "SELECT id, session_id FROM schedule_runs
             WHERE session_id IS NOT NULL AND id IN (SELECT value FROM json_each(?1))",
        )?
        .query_map(
            [serde_json::to_string(&runs).expect("strings serialize")],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?
        .collect::<Result<_, _>>()?
    };
    Ok(rows
        .into_iter()
        .map(|(row, ids)| {
            let (
                id,
                event_id,
                source_kind,
                source_ref,
                condition,
                issuer,
                _,
                state,
                created_at,
                updated_at,
            ) = row;
            // Several conditions of one run are notifications of their own.
            let session_id = (source_kind == "schedule_run")
                .then(|| sessions.get(&source_ref).cloned())
                .flatten();
            Notification {
                id,
                event_id,
                source_kind,
                source_ref,
                session_id,
                condition,
                issuer_pot_id: issuer,
                // A note is attached to one notification, once.
                observations: ids.iter().filter_map(|id| notes.remove(id)).collect(),
                state,
                created_at,
                updated_at,
            }
        })
        .collect())
}

/// Keep the name of a pot in the notifications that show its notes, before
/// the pot is deleted. The notes themselves go with it.
pub(super) fn keep_noter_name(conn: &Connection, pot_id: &str, name: &str) -> ApiResult<()> {
    conn.execute(
        "UPDATE obs_notifications SET deleted_noters_json=json_patch(
             COALESCE(deleted_noters_json,'{}'),
             (SELECT json_group_object(o.id, json_object('potId',o.pot_id,'name',?2))
              FROM json_each(obs_notifications.observation_ids_json) j
              JOIN obs_observations o ON o.id=j.value WHERE o.pot_id=?1))
         WHERE EXISTS(SELECT 1 FROM json_each(obs_notifications.observation_ids_json) j
             JOIN obs_observations o ON o.id=j.value WHERE o.pot_id=?1)",
        params![pot_id, name],
    )?;
    Ok(())
}

/// The deleted pots that had noted something in `rows`, by the note: their
/// names, without a note.
fn deleted_noters(
    conn: &Connection,
    rows: &[(NotificationRow, Vec<String>)],
) -> ApiResult<Vec<(String, NotedBy)>> {
    let ids: Vec<&String> = rows.iter().map(|(row, _)| &row.0).collect();
    Ok(conn
        .prepare(
            "SELECT k.key, json_extract(k.value,'$.potId'), json_extract(k.value,'$.name')
             FROM obs_notifications n, json_each(n.deleted_noters_json) k
             WHERE n.id IN (SELECT value FROM json_each(?1))",
        )?
        .query_map(
            [serde_json::to_string(&ids).expect("strings serialize")],
            |r| {
                Ok((
                    r.get(0)?,
                    NotedBy {
                        pot_id: r.get(1)?,
                        pot_name: r.get(2)?,
                        note: String::new(),
                        evidence: Vec::new(),
                        created_at: 0,
                        trust: None,
                    },
                ))
            },
        )?
        .collect::<Result<_, _>>()?)
}

const NOTIFICATION: &str =
    "SELECT n.id, n.event_id, e.source_kind, e.source_ref, e.condition_key, n.issuer_pot_id,
  n.observation_ids_json, n.state, n.created_at, n.updated_at
  FROM obs_notifications n JOIN obs_events e ON e.id=n.event_id";

type NotificationRow = (
    String,
    String,
    String,
    String,
    String,
    Option<String>,
    String,
    String,
    i64,
    i64,
);

fn notification_row(r: &rusqlite::Row) -> rusqlite::Result<NotificationRow> {
    Ok((
        r.get(0)?,
        r.get(1)?,
        r.get(2)?,
        r.get(3)?,
        r.get(4)?,
        r.get(5)?,
        r.get(6)?,
        r.get(7)?,
        r.get(8)?,
        r.get(9)?,
    ))
}

/// The owner's notifications, newest first; `state` is `open` or `read`.
pub fn notifications(
    conn: &Connection,
    owner: &str,
    state: Option<&str>,
) -> ApiResult<Vec<Notification>> {
    if state.is_some_and(|s| s != "open" && s != "read") {
        return Err(ApiError::new(400, "invalid_input", "state is open or read"));
    }
    let rows: Vec<NotificationRow> = conn
        .prepare(&format!(
            "{NOTIFICATION} WHERE n.owner_user=?1 AND (?2 IS NULL OR n.state=?2) ORDER BY n.updated_at DESC, n.rowid DESC LIMIT 200"
        ))?
        .query_map(params![owner, state], notification_row)?
        .collect::<Result<_, _>>()?;
    assembled(conn, rows)
}

pub fn mark_read(conn: &Connection, owner: &str, id: &str) -> ApiResult<Notification> {
    if conn.execute(
        "UPDATE obs_notifications SET state='read' WHERE id=?1 AND owner_user=?2",
        params![id, owner],
    )? == 0
    {
        return Err(ApiError::not_found("Notification not found"));
    }
    let row = conn.query_row(
        &format!("{NOTIFICATION} WHERE n.id=?1"),
        [id],
        notification_row,
    )?;
    notification(conn, row)
}

/// What a notification shows as a push: the pot that noticed and a fixed
/// line. The note itself stays in the notification the push opens.
pub fn push_message(
    conn: &Connection,
    notification_id: &str,
) -> ApiResult<crate::push::PushMessage> {
    let row = conn.query_row(
        &format!("{NOTIFICATION} WHERE n.id=?1"),
        [notification_id],
        notification_row,
    )?;
    let shown = notification(conn, row)?;
    let first = shown.observations.first();
    Ok(crate::push::PushMessage {
        title: first.map_or_else(
            || crate::push::text::NOTICED_TITLE.to_owned(),
            |o| format!("{} noticed something", o.pot_name),
        ),
        body: crate::push::text::NOTICED_BODY.to_owned(),
        tag: format!("pot-notification:{}", shown.id),
        target: json!({ "activityNotificationId": shown.id }),
        category: Some(crate::push::Category::Done),
        interaction: None,
        text: first.map(|o| {
            crate::push::text::PushText::new(
                crate::push::text::POT_NOTICED,
                &[("pot", &o.pot_name)],
            )
        }),
    })
}

/// The purpose a work start serves for an event (L3): target, action, event.
fn purpose(workspace_id: &str, event_id: &str) -> String {
    format!("{workspace_id}|work_open|{event_id}")
}

fn handled_by(conn: &Connection, owner: &str, key: &str) -> ApiResult<Option<String>> {
    Ok(conn
        .query_row(
            "SELECT p.name FROM obs_dispatches d JOIN pots p ON p.id=d.pot_id
             WHERE d.owner_user=?1 AND d.purpose_key=?2 AND d.state='active'",
            params![owner, key],
            |r| r.get(0),
        )
        .optional()?)
}

fn already_handled(name: &str) -> ApiError {
    ApiError::new(
        409,
        "already_handled",
        format!("{name} is already handling this; add what you know with observe_note"),
    )
}

/// The observed event behind what the pot is handling now, for a start that
/// does not name it: without it, a second pot could take the same event.
pub fn handled_event(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<Option<String>> {
    let Some(root) = super::roots::handling(conn, owner, pot_id)?.root else {
        return Ok(None);
    };
    Ok(conn
        .query_row(
            "SELECT t.event_id FROM causal_roots r
             JOIN obs_targets t ON t.event_id=r.origin_ref AND t.pot_id=?2
             WHERE r.id=?1 AND r.origin_kind='event'",
            [root.as_str(), pot_id],
            |r| r.get(0),
        )
        .optional()?)
}

/// Before asking for an approval: is this purpose already someone's?
pub fn check_dispatch(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    event_id: &str,
    workspace_id: &str,
) -> ApiResult<()> {
    reached(conn, owner, pot_id, event_id)?;
    match handled_by(conn, owner, &purpose(workspace_id, event_id))? {
        Some(name) => Err(already_handled(&name)),
        None => Ok(()),
    }
}

/// Claim the purpose for this pot's work start; a second pot is refused with
/// who handles it.
pub fn claim_dispatch(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    event_id: &str,
    workspace_id: &str,
) -> ApiResult<String> {
    reached(conn, owner, pot_id, event_id)?;
    let key = purpose(workspace_id, event_id);
    let id = new_id("disp");
    let inserted = conn.execute(
        "INSERT OR IGNORE INTO obs_dispatches(id,owner_user,event_id,purpose_key,pot_id,created_at)
         VALUES(?1,?2,?3,?4,?5,?6)",
        params![id, owner, event_id, key, pot_id, now_ms()],
    )?;
    if inserted == 0 {
        let name = handled_by(conn, owner, &key)?.unwrap_or_else(|| "another pot".to_owned());
        return Err(already_handled(&name));
    }
    Ok(id)
}

pub fn dispatch_started(conn: &Connection, dispatch_id: &str, work_id: &str) -> ApiResult<()> {
    conn.execute(
        "UPDATE obs_dispatches SET work_id=?2 WHERE id=?1",
        params![dispatch_id, work_id],
    )?;
    Ok(())
}

/// The start failed, or the user took the work over: the purpose is free.
pub fn release_dispatch(conn: &Connection, dispatch_id: &str) -> ApiResult<()> {
    conn.execute(
        "UPDATE obs_dispatches SET state='released' WHERE id=?1",
        [dispatch_id],
    )?;
    Ok(())
}

pub fn release_work(conn: &Connection, work_id: &str) -> ApiResult<()> {
    conn.execute(
        "UPDATE obs_dispatches SET state='released' WHERE work_id=?1",
        [work_id],
    )?;
    Ok(())
}
