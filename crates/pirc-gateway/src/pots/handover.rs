//! Handover (plans/pots.md, Handover, pause, archive, delete): moving a pot's
//! responsibilities, pending reminders, coordinated works and group host roles
//! to another pot or to the user.
//!
//! Each item gets a fit against the receiver when proposed and again when
//! applied: `ok`, `narrowed` (it goes on with what the receiver may do) or
//! `stop` (it cannot continue there). Nothing grants permissions. A pot may
//! propose; only the user confirms. Loop-guard rule 1: a pot may not hand an
//! item to a pot that held it within the owner's cooldown (the user may).

use super::activity_text::Text;
use rusqlite::{Connection, OptionalExtension, Row, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::json;

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::consents::{self, Consent};
use super::effects::{self, Decision, Effect};
use super::quote::quoted;
use super::runtime::{self, NewWake, Source};
use super::store::{self, Pot, Reach};
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};

const MAX_REASON: usize = 2000;
const MAX_RESPONSIBILITIES: i64 = 50;

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ItemKind {
    Responsibility,
    Reminder,
    Work,
    GroupHost,
}

impl ItemKind {
    fn as_str(self) -> &'static str {
        match self {
            Self::Responsibility => "responsibility",
            Self::Reminder => "reminder",
            Self::Work => "work",
            Self::GroupHost => "group_host",
        }
    }

    fn parse(text: &str) -> Option<Self> {
        Some(match text {
            "responsibility" => Self::Responsibility,
            "reminder" => Self::Reminder,
            "work" => Self::Work,
            "group_host" => Self::GroupHost,
            _ => return None,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Fit {
    Ok,
    Narrowed,
    Stop,
}

impl Fit {
    fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Narrowed => "narrowed",
            Self::Stop => "stop",
        }
    }

    fn parse(text: &str) -> Self {
        match text {
            "ok" => Self::Ok,
            "narrowed" => Self::Narrowed,
            _ => Self::Stop,
        }
    }
}

/// Who receives a handover.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(
    tag = "kind",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum To {
    /// An empty `pot_id` is a receiver that has been deleted since.
    Pot {
        #[serde(default, skip_serializing_if = "String::is_empty")]
        pot_id: String,
    },
    User,
}

/// One thing a pot holds.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Held {
    pub kind: ItemKind,
    pub r#ref: String,
    pub label: String,
}

/// What a pot holds that a handover can move.
pub fn held(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<Vec<Held>> {
    store::read(conn, owner, pot_id)?;
    let mut out = Vec::new();
    let mut add = |kind: ItemKind, sql: &str| -> ApiResult<()> {
        let rows: Vec<(String, String)> = conn
            .prepare(sql)?
            .query_map([pot_id], |r| Ok((r.get(0)?, r.get(1)?)))?
            .collect::<Result<_, _>>()?;
        out.extend(
            rows.into_iter()
                .map(|(r#ref, label)| Held { kind, r#ref, label }),
        );
        Ok(())
    };
    add(
        ItemKind::Responsibility,
        "SELECT id, title FROM pot_responsibilities WHERE pot_id=?1 ORDER BY position",
    )?;
    add(
        ItemKind::Reminder,
        "SELECT id, note FROM pot_reminders WHERE pot_id=?1 AND state='pending' ORDER BY due_at",
    )?;
    add(
        ItemKind::Work,
        // A work whose conversation was deleted is gone.
        "SELECT id, title FROM pot_works WHERE pot_id=?1 AND state='open'
           AND session_id NOT IN (SELECT session_id FROM unavailable_sessions)
         ORDER BY created_at",
    )?;
    add(
        ItemKind::GroupHost,
        "SELECT id, name FROM threads WHERE host_pot_id=?1 AND kind='group'
           AND id NOT IN (SELECT ref FROM trash WHERE kind='group')
         ORDER BY created_at",
    )?;
    Ok(out)
}

fn reach_rank(reach: Reach) -> u8 {
    match reach {
        Reach::Answer => 0,
        Reach::Observe => 1,
        Reach::Work => 2,
    }
}

/// When a fit is worked out: proposing only informs; applying is the
/// receiver's effect and is decided, its refusals recorded.
#[derive(Clone, Copy, PartialEq, Eq)]
enum When<'a> {
    Proposed,
    /// The handover being applied.
    Applied(&'a str),
}

/// Where an item can go, and why not.
fn fit(
    conn: &Connection,
    owner: &str,
    from: &Pot,
    item: &Held,
    to: &To,
    receiver: Option<&Pot>,
    when: When<'_>,
) -> ApiResult<(Fit, Option<String>)> {
    let Some(receiver) = receiver else {
        // To the user: works are taken over; the rest has no place.
        return Ok(match item.kind {
            ItemKind::Work => (Fit::Ok, None),
            ItemKind::Responsibility => (
                Fit::Stop,
                Some("The user does not hold a pot's responsibilities".into()),
            ),
            ItemKind::Reminder => (Fit::Stop, Some("The reminder ends".into())),
            ItemKind::GroupHost => (Fit::Stop, Some("A group is hosted by a pot".into())),
        });
    };
    debug_assert!(matches!(to, To::Pot { .. }));
    let permissions = &receiver.input.permissions;
    Ok(match item.kind {
        ItemKind::Responsibility => {
            if reach_rank(permissions.reach) < reach_rank(from.input.permissions.reach) {
                (
                    Fit::Narrowed,
                    Some(format!("{} may do less", receiver.input.profile.name)),
                )
            } else {
                (Fit::Ok, None)
            }
        }
        ItemKind::Reminder => (Fit::Ok, None),
        ItemKind::Work => {
            let workspace: Option<String> = conn
                .query_row(
                    "SELECT workspace_id FROM pot_works WHERE id=?1",
                    [&item.r#ref],
                    |r| r.get(0),
                )
                .optional()?;
            let allowed = match workspace.as_deref() {
                None => false,
                Some(workspace_id) => {
                    let effect = Effect::TakeWork {
                        workspace_id,
                        handover_id: match when {
                            When::Applied(id) => Some(id),
                            When::Proposed => None,
                        },
                    };
                    match when {
                        When::Proposed => {
                            effects::check(conn, owner, &receiver.id, &effect).is_ok()
                        }
                        When::Applied(_) => matches!(
                            effects::decide(conn, owner, &receiver.id, &effect)?,
                            Decision::Allowed(_)
                        ),
                    }
                }
            };
            if allowed {
                (Fit::Ok, None)
            } else {
                (
                    Fit::Stop,
                    Some(format!(
                        "{} may not work there",
                        receiver.input.profile.name
                    )),
                )
            }
        }
        ItemKind::GroupHost => {
            let member: bool = conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM thread_members WHERE thread_id=?1 AND pot_id=?2)",
                params![item.r#ref, receiver.id],
                |r| r.get(0),
            )?;
            if member {
                (Fit::Ok, None)
            } else {
                (
                    Fit::Stop,
                    Some(format!(
                        "{} is not in the group",
                        receiver.input.profile.name
                    )),
                )
            }
        }
    })
}

/// How an item is recognised across handovers: responsibilities by title (their
/// ids change when the pot is edited), the rest by id.
fn item_key(item: &Held) -> String {
    match item.kind {
        ItemKind::Responsibility => format!("responsibility:{}", item.label),
        kind => format!("{}:{}", kind.as_str(), item.r#ref),
    }
}

/// Loop-guard rule 1: `receiver` held this item within the cooldown.
fn handed_back(conn: &Connection, owner: &str, receiver: &str, key: &str) -> ApiResult<bool> {
    let cooldown_s = store::settings(conn, owner)?.handback_cooldown_s as i64;
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM pot_handover_items i JOIN pot_handovers h ON h.id=i.handover_id
          WHERE h.owner_user=?1 AND h.state='applied' AND h.from_pot_id=?2 AND i.item_key=?3
            AND i.fit!='stop' AND h.applied_at>=?4)",
        params![owner, receiver, key, now_ms() - cooldown_s * 1000],
        |r| r.get(0),
    )?)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ProposedBy {
    User,
    Pot,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    pub kind: ItemKind,
    pub r#ref: String,
    pub label: String,
    pub fit: Fit,
    pub reason: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Handover {
    pub id: String,
    pub from_pot_id: Option<String>,
    pub to: To,
    /// The receiver's name, once that pot is deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub to_name: Option<String>,
    pub proposed_by: String,
    pub reason: String,
    pub state: String,
    pub revision: i64,
    pub items: Vec<Item>,
    /// While proposed: the consents that confirming would end.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub consents: Vec<Consent>,
    pub created_at: i64,
    pub applied_at: Option<i64>,
    /// The trust of the proposer's context: a pot's effective trust when it
    /// proposed, clean for the user. Confirming the card is the approval for
    /// this handover (P42); an external context is shown on the card.
    pub context_trust: super::trust::Trust,
    /// The thread and message the proposal came from, when they were known
    /// when it was made; never guessed, so a handover without them shows no
    /// label on any message.
    pub thread_id: Option<String>,
    pub message_id: Option<String>,
}

const SELECT: &str = "SELECT id,from_pot_id,to_kind,to_pot_id,proposed_by,reason,state,revision,created_at,applied_at,context_trust,thread_id,message_id,to_name FROM pot_handovers";

fn handover_row(r: &Row) -> rusqlite::Result<Handover> {
    let to_kind: String = r.get(2)?;
    let to_pot: Option<String> = r.get(3)?;
    Ok(Handover {
        id: r.get(0)?,
        from_pot_id: r.get(1)?,
        to: match to_kind.as_str() {
            "pot" => To::Pot {
                pot_id: to_pot.unwrap_or_default(),
            },
            _ => To::User,
        },
        to_name: r.get(13)?,
        proposed_by: r.get(4)?,
        reason: r.get(5)?,
        state: r.get(6)?,
        revision: r.get(7)?,
        items: Vec::new(),
        consents: Vec::new(),
        created_at: r.get(8)?,
        applied_at: r.get(9)?,
        context_trust: super::trust::stored(r.get(10)?),
        thread_id: r.get(11)?,
        message_id: r.get(12)?,
    })
}

fn with_items(conn: &Connection, mut handover: Handover) -> ApiResult<Handover> {
    handover.items = conn
        .prepare("SELECT kind,ref,label,fit,reason FROM pot_handover_items WHERE handover_id=?1 ORDER BY rowid")?
        .query_map([&handover.id], |r| {
            let kind: String = r.get(0)?;
            let fit: String = r.get(3)?;
            Ok(Item {
                kind: ItemKind::parse(&kind).unwrap_or(ItemKind::Responsibility),
                r#ref: r.get(1)?,
                label: r.get(2)?,
                fit: Fit::parse(&fit),
                reason: r.get(4)?,
            })
        })?
        .collect::<Result<_, _>>()?;
    if handover.state == "proposed"
        && let Some(from) = &handover.from_pot_id
    {
        let moving: Vec<(ItemKind, &str)> = handover
            .items
            .iter()
            .filter(|item| item.fit != Fit::Stop)
            .map(|item| (item.kind, item.r#ref.as_str()))
            .collect();
        handover.consents = ending(conn, from, &handover.to, &moving)?;
    }
    Ok(handover)
}

/// The consents that moving these items ends. A responsibility changes both
/// pots' revisions, which ends all of their consents; a work ends those
/// limited to its session.
pub(super) fn ending(
    conn: &Connection,
    from: &str,
    to: &To,
    moving: &[(ItemKind, &str)],
) -> ApiResult<Vec<Consent>> {
    let mut out = consents::open(conn, from)?;
    if moving
        .iter()
        .any(|(kind, _)| *kind == ItemKind::Responsibility)
    {
        if let To::Pot { pot_id } = to {
            out.extend(consents::open(conn, pot_id)?);
        }
        return Ok(out);
    }
    let mut sessions = Vec::new();
    for (_, work) in moving.iter().filter(|(kind, _)| *kind == ItemKind::Work) {
        let session: Option<String> = conn
            .query_row(
                "SELECT session_id FROM pot_works WHERE id=?1",
                [work],
                |r| r.get(0),
            )
            .optional()?
            .flatten();
        sessions.extend(session);
    }
    out.retain(|consent| {
        consent
            .session_id
            .as_ref()
            .is_some_and(|session| sessions.contains(session))
    });
    Ok(out)
}

pub fn get(conn: &Connection, owner: &str, id: &str) -> ApiResult<Handover> {
    let handover = conn
        .query_row(
            &format!("{SELECT} WHERE id=?1 AND owner_user=?2"),
            params![id, owner],
            handover_row,
        )
        .optional()?
        .ok_or_else(|| ApiError::not_found("Handover not found"))?;
    with_items(conn, handover)
}

pub fn list(conn: &Connection, owner: &str, state: Option<&str>) -> ApiResult<Vec<Handover>> {
    if state.is_some_and(|s| !matches!(s, "proposed" | "applied" | "rejected")) {
        return Err(invalid("state is proposed, applied or rejected"));
    }
    let rows: Vec<Handover> = conn
        .prepare(&format!(
            "{SELECT} WHERE owner_user=?1 AND (?2 IS NULL OR state=?2)
               AND NOT (state='proposed' AND EXISTS(SELECT 1 FROM trash WHERE kind='pot'
                 AND ref IN (from_pot_id,to_pot_id)))
             ORDER BY created_at DESC, rowid DESC LIMIT 200"
        ))?
        .query_map(params![owner, state], handover_row)?
        .collect::<Result<_, _>>()?;
    rows.into_iter().map(|h| with_items(conn, h)).collect()
}

/// One item a confirmed handover moved, as a message's label names it.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SummaryItem {
    pub kind: ItemKind,
    pub r#ref: String,
    pub label: String,
    pub fit: Fit,
}

/// What a message shows of a confirmed handover made from it: who took over
/// and what. The whole handover is `GET /api/handovers/{id}`.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Summary {
    pub id: String,
    /// The pot that handed over; absent once it is deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub from_pot_id: Option<String>,
    /// `pot` or `user`.
    pub to_kind: String,
    /// The receiving pot; absent for the user, and once the pot is deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub to_pot_id: Option<String>,
    /// The receiving pot's name, once it is deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub to_name: Option<String>,
    /// Always `applied`: only confirmed handovers are summarised.
    pub state: String,
    pub applied_at: i64,
    pub items: Vec<SummaryItem>,
}

/// The confirmed handovers made from each of `message_ids`, in one query: a
/// message's handovers in the order they were applied. An exact match on the
/// recorded `message_id`; a handover without one belongs to no message.
pub fn applied_from_messages(
    conn: &Connection,
    owner: &str,
    message_ids: &[&str],
) -> ApiResult<std::collections::HashMap<String, Vec<Summary>>> {
    let mut out: std::collections::HashMap<String, Vec<Summary>> = std::collections::HashMap::new();
    if message_ids.is_empty() {
        return Ok(out);
    }
    let marks = vec!["?"; message_ids.len()].join(",");
    let mut args: Vec<&dyn rusqlite::ToSql> = vec![&owner];
    args.extend(message_ids.iter().map(|id| id as &dyn rusqlite::ToSql));
    let mut statement = conn.prepare(&format!(
        "SELECT h.message_id,h.id,h.from_pot_id,h.to_kind,h.to_pot_id,h.applied_at,
                i.kind,i.ref,i.label,i.fit,h.to_name
         FROM pot_handovers h LEFT JOIN pot_handover_items i ON i.handover_id=h.id
         WHERE h.owner_user=? AND h.state='applied' AND h.message_id IN ({marks})
         ORDER BY h.applied_at,h.rowid,i.rowid"
    ))?;
    let mut rows = statement.query(args.as_slice())?;
    while let Some(r) = rows.next()? {
        let message: String = r.get(0)?;
        let id: String = r.get(1)?;
        let list = out.entry(message).or_default();
        if list.last().is_none_or(|last| last.id != id) {
            list.push(Summary {
                id,
                from_pot_id: r.get(2)?,
                to_kind: r.get(3)?,
                to_pot_id: r.get(4)?,
                to_name: r.get(10)?,
                state: "applied".into(),
                applied_at: r.get::<_, Option<i64>>(5)?.unwrap_or_default(),
                items: Vec::new(),
            });
        }
        if let Some(kind) = r.get::<_, Option<String>>(6)? {
            let fit: String = r.get(9)?;
            list.last_mut()
                .expect("a summary was just pushed")
                .items
                .push(SummaryItem {
                    kind: ItemKind::parse(&kind).unwrap_or(ItemKind::Responsibility),
                    r#ref: r.get(7)?,
                    label: r.get(8)?,
                    fit: Fit::parse(&fit),
                });
        }
    }
    Ok(out)
}

/// Which items to move: all, or the listed ones.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ItemRef {
    pub kind: ItemKind,
    pub r#ref: String,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct NewHandover {
    pub from_pot_id: String,
    pub to: To,
    /// Absent: everything the pot holds.
    #[serde(default)]
    pub items: Option<Vec<ItemRef>>,
    #[serde(default)]
    pub reason: String,
}

/// A handover the user proposes, as the API takes it: the handover itself and
/// where in a thread the user acted from.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct UserHandover {
    pub from_pot_id: String,
    pub to: To,
    #[serde(default)]
    pub items: Option<Vec<ItemRef>>,
    #[serde(default)]
    pub reason: String,
    /// The thread the user proposed it from, and the message in it.
    #[serde(default)]
    pub thread_id: Option<String>,
    #[serde(default)]
    pub message_id: Option<String>,
}

impl UserHandover {
    pub fn split(self) -> (NewHandover, Origin) {
        (
            NewHandover {
                from_pot_id: self.from_pot_id,
                to: self.to,
                items: self.items,
                reason: self.reason,
            },
            Origin {
                thread_id: self.thread_id,
                message_id: self.message_id,
            },
        )
    }
}

/// Where in a thread a proposal came from, as the user names it.
#[derive(Clone, Debug, Default)]
pub struct Origin {
    pub thread_id: Option<String>,
    pub message_id: Option<String>,
}

type Recorded = (Option<String>, Option<String>);

/// The user's own: a thread of theirs, and a message in that thread.
fn user_source(conn: &Connection, owner: &str, origin: Origin) -> ApiResult<Recorded> {
    let Origin {
        thread_id,
        message_id,
    } = origin;
    let Some(thread_id) = thread_id else {
        if message_id.is_some() {
            return Err(invalid("A message needs the thread it is in"));
        }
        return Ok((None, None));
    };
    super::threads::get(conn, owner, &thread_id)?;
    if let Some(message) = &message_id {
        let there: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM messages WHERE id=?1 AND thread_id=?2)",
            params![message, thread_id],
            |r| r.get(0),
        )?;
        if !there {
            return Err(invalid("That message is not in that thread"));
        }
    }
    Ok((Some(thread_id), message_id))
}

/// A pot's: the message its current wake answers, when the wake is a reply to
/// a message. A pot proposing out of its own review or a reminder has none.
fn pot_source(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<Recorded> {
    let Some(wake) = super::roots::handling(conn, owner, pot_id)?.wake_id else {
        return Ok((None, None));
    };
    let found: Option<(Option<String>, String)> = conn
        .query_row(
            "SELECT thread_id,details_json FROM pot_wakes
             WHERE id=?1 AND source IN ('user','group','dm')",
            [&wake],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    let Some((Some(thread_id), details)) = found else {
        return Ok((None, None));
    };
    let message = serde_json::from_str::<serde_json::Value>(&details)
        .ok()
        .and_then(|details| details["messageId"].as_str().map(str::to_owned));
    let Some(message) = message else {
        return Ok((None, None));
    };
    let there: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM messages WHERE id=?1 AND thread_id=?2)",
        params![message, thread_id],
        |r| r.get(0),
    )?;
    Ok(if there {
        (Some(thread_id), Some(message))
    } else {
        (None, None)
    })
}

/// The receiving pot, if it may receive the handover now.
fn receiver(
    conn: &Connection,
    owner: &str,
    from: &str,
    to: &To,
    when: When<'_>,
) -> ApiResult<Option<Pot>> {
    match to {
        To::User => Ok(None),
        To::Pot { pot_id } => {
            if pot_id == from {
                return Err(invalid("A pot cannot hand over to itself"));
            }
            let effect = Effect::TakeHandover;
            let pot = match when {
                When::Proposed => effects::check(conn, owner, pot_id, &effect)?,
                // The refusal is the user's error and the confirm's transaction
                // keeps nothing of it.
                When::Applied(_) => effects::require(conn, owner, pot_id, &effect)?,
            };
            Ok(Some(pot))
        }
    }
}

/// Propose a handover; the user confirms it (a user's own proposal too).
pub fn propose(
    conn: &Connection,
    owner: &str,
    input: NewHandover,
    by: ProposedBy,
) -> ApiResult<Handover> {
    propose_from(conn, owner, input, by, Origin::default())
}

/// [`propose`], recording the message it came from: the user names it
/// (`origin`); a pot's is the message its wake answers, whatever it passes.
pub fn propose_from(
    conn: &Connection,
    owner: &str,
    input: NewHandover,
    by: ProposedBy,
    origin: Origin,
) -> ApiResult<Handover> {
    let reason = input.reason.trim();
    if reason.chars().count() > MAX_REASON {
        return Err(invalid("A reason is at most 2000 characters"));
    }
    let from = store::read(conn, owner, &input.from_pot_id)?;
    let receiver = receiver(conn, owner, &from.id, &input.to, When::Proposed)?;
    let all = held(conn, owner, &from.id)?;
    let chosen: Vec<Held> = match &input.items {
        None => all,
        Some(refs) => {
            let mut chosen = Vec::new();
            for wanted in refs {
                let item = all
                    .iter()
                    .find(|h| h.kind == wanted.kind && h.r#ref == wanted.r#ref)
                    .ok_or_else(|| invalid("Hand over only what the pot holds"))?;
                if !chosen.contains(item) {
                    chosen.push(item.clone());
                }
            }
            chosen
        }
    };
    if chosen.is_empty() {
        return Err(invalid("There is nothing to hand over"));
    }
    let (source_thread, source_message) = match by {
        ProposedBy::User => user_source(conn, owner, origin)?,
        ProposedBy::Pot => pot_source(conn, owner, &from.id)?,
    };
    let id = new_id("handover");
    let (to_kind, to_pot) = match &input.to {
        To::Pot { pot_id } => ("pot", Some(pot_id.as_str())),
        To::User => ("user", None),
    };
    let (by_text, context_trust) = match by {
        ProposedBy::User => ("user", super::trust::Trust::Clean),
        ProposedBy::Pot => ("pot", super::trust::effective(conn, owner, &from.id)?.0),
    };
    conn.execute(
        "INSERT INTO pot_handovers(id,owner_user,from_pot_id,to_kind,to_pot_id,proposed_by,reason,created_at,context_trust,thread_id,message_id)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
        params![id, owner, from.id, to_kind, to_pot, by_text, reason, now_ms(), context_trust.as_str(), source_thread, source_message],
    )?;
    for item in &chosen {
        let (mut fit, mut why) = fit(
            conn,
            owner,
            &from,
            item,
            &input.to,
            receiver.as_ref(),
            When::Proposed,
        )?;
        if by == ProposedBy::Pot
            && let Some(receiver) = &receiver
            && handed_back(conn, owner, &receiver.id, &item_key(item))?
        {
            fit = Fit::Stop;
            why = Some(format!(
                "{} had this recently; only the user can hand it back",
                receiver.input.profile.name
            ));
        }
        conn.execute(
            "INSERT INTO pot_handover_items(handover_id,kind,ref,label,item_key,fit,reason) VALUES(?1,?2,?3,?4,?5,?6,?7)",
            params![id, item.kind.as_str(), item.r#ref, item.label, item_key(item), fit.as_str(), why],
        )?;
    }
    activity::log(
        conn,
        owner,
        &from.id,
        Entry::new(
            Kind::HandoverProposed,
            Text::HandoverProposed {
                count: chosen.len(),
                to: receiver_name(receiver.as_ref()),
            },
        )
        .toward(match &input.to {
            To::Pot { pot_id } => Counterpart::Pot(pot_id.clone()),
            To::User => Counterpart::User,
        })
        .refs(Refs {
            handover: Some(id.clone()),
            ..Refs::default()
        }),
    )?;
    get(conn, owner, &id)
}

/// The receiving pot's name; empty for the user.
fn receiver_name(receiver: Option<&Pot>) -> String {
    receiver.map_or_else(String::new, |pot| pot.input.profile.name.clone())
}

/// Move one item that fits; `false` when it is gone or stops after all.
fn move_item(conn: &Connection, owner: &str, from: &Pot, item: &Item, to: &To) -> ApiResult<bool> {
    let changed = match (item.kind, to) {
        (ItemKind::Responsibility, To::Pot { pot_id }) => {
            let count: i64 = conn.query_row(
                "SELECT count(*) FROM pot_responsibilities WHERE pot_id=?1",
                [pot_id],
                |r| r.get(0),
            )?;
            if count >= MAX_RESPONSIBILITIES {
                return Ok(false);
            }
            conn.execute(
                "UPDATE pot_responsibilities SET pot_id=?2,
                  position=(SELECT COALESCE(max(position),-1)+1 FROM pot_responsibilities WHERE pot_id=?2)
                 WHERE id=?1 AND pot_id=?3",
                params![item.r#ref, pot_id, from.id],
            )?
        }
        (ItemKind::Reminder, To::Pot { pot_id }) => conn.execute(
            "UPDATE pot_reminders SET pot_id=?2 WHERE id=?1 AND pot_id=?3 AND state='pending'",
            params![item.r#ref, pot_id, from.id],
        )?,
        (ItemKind::Work, To::Pot { pot_id }) => {
            let moved = conn.execute(
                "UPDATE pot_works SET pot_id=?2, updated_at=?4 WHERE id=?1 AND pot_id=?3 AND state='open'
                   AND session_id NOT IN (SELECT session_id FROM unavailable_sessions)",
                params![item.r#ref, pot_id, from.id, now_ms()],
            )?;
            // The event the work was opened for stays claimed, by its receiver.
            conn.execute(
                "UPDATE obs_dispatches SET pot_id=?2 WHERE work_id=?1 AND ?3",
                params![item.r#ref, pot_id, moved == 1],
            )?;
            moved
        }
        (ItemKind::Work, To::User) => {
            let open: bool = conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM pot_works WHERE id=?1 AND pot_id=?2 AND state='open'
                   AND session_id NOT IN (SELECT session_id FROM unavailable_sessions))",
                params![item.r#ref, from.id],
                |r| r.get(0),
            )?;
            if open {
                super::work::take_over(conn, owner, &item.r#ref)?;
            }
            usize::from(open)
        }
        (ItemKind::GroupHost, To::Pot { pot_id }) => conn.execute(
            "UPDATE threads SET host_pot_id=?2 WHERE id=?1 AND host_pot_id=?3 AND kind='group'",
            params![item.r#ref, pot_id, from.id],
        )?,
        _ => 0,
    };
    Ok(changed == 1)
}

/// The user confirms: fits are checked again, what fits moves, the receiver
/// is woken. Returns the handover and the pot to kick, if any.
pub fn confirm(
    conn: &mut Connection,
    owner: &str,
    id: &str,
    revision: i64,
) -> ApiResult<(Handover, Option<String>)> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let applied = apply(&tx, owner, id, revision)?;
    tx.commit()?;
    Ok(applied)
}

/// [`confirm`] inside the caller's transaction (retire applies several).
pub fn apply(
    conn: &Connection,
    owner: &str,
    id: &str,
    revision: i64,
) -> ApiResult<(Handover, Option<String>)> {
    let handover = get(conn, owner, id)?;
    if handover.revision != revision {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            "The handover changed; read it again",
        ));
    }
    if handover.state != "proposed" {
        return Err(ApiError::new(
            409,
            "already_decided",
            "This handover was already decided",
        ));
    }
    let from_id = handover
        .from_pot_id
        .clone()
        .ok_or_else(|| ApiError::not_found("Pot not found"))?;
    let from = store::read(conn, owner, &from_id)?;
    if matches!(&handover.to, To::Pot { pot_id } if pot_id.is_empty()) {
        let name = handover.to_name.as_deref().unwrap_or("The receiving pot");
        return Err(ApiError::new(
            409,
            "receiver_gone",
            format!("{name} was deleted; nothing was handed over"),
        ));
    }
    let receiver = receiver(conn, owner, &from.id, &handover.to, When::Applied(id))?;
    let mut moved = Vec::new();
    for item in &handover.items {
        let current = Held {
            kind: item.kind,
            r#ref: item.r#ref.clone(),
            label: item.label.clone(),
        };
        // A rule-1 stop stays a stop; otherwise the fit is checked again now.
        let (fit, why) = if item.fit == Fit::Stop {
            (Fit::Stop, item.reason.clone())
        } else {
            fit(
                conn,
                owner,
                &from,
                &current,
                &handover.to,
                receiver.as_ref(),
                When::Applied(id),
            )?
        };
        let done = fit != Fit::Stop && move_item(conn, owner, &from, item, &handover.to)?;
        let (fit, why) = if fit != Fit::Stop && !done {
            (Fit::Stop, Some("It changed or is gone".to_owned()))
        } else {
            (fit, why)
        };
        conn.execute(
            "UPDATE pot_handover_items SET fit=?3, reason=?4 WHERE handover_id=?1 AND kind=?2 AND ref=?5",
            params![id, item.kind.as_str(), fit.as_str(), why, item.r#ref],
        )?;
        if done {
            moved.push(item.clone());
        }
    }
    conn.execute(
        "UPDATE pot_handovers SET state='applied', applied_at=?2, revision=revision+1 WHERE id=?1",
        params![id, now_ms()],
    )?;
    if moved
        .iter()
        .any(|item| item.kind == ItemKind::Responsibility)
    {
        conn.execute(
            "UPDATE pots SET revision=revision+1, updated_at=?2 WHERE id=?1",
            params![from.id, now_ms()],
        )?;
        if let To::Pot { pot_id } = &handover.to {
            conn.execute(
                "UPDATE pots SET revision=revision+1, updated_at=?2 WHERE id=?1",
                params![pot_id, now_ms()],
            )?;
        }
    }
    activity::log(
        conn,
        owner,
        &from.id,
        Entry::new(
            Kind::Assign,
            Text::HandedOver {
                count: moved.len(),
                to: receiver_name(receiver.as_ref()),
            },
        )
        .toward(match &handover.to {
            To::Pot { pot_id } => Counterpart::Pot(pot_id.clone()),
            To::User => Counterpart::User,
        })
        .refs(Refs {
            handover: Some(id.to_owned()),
            ..Refs::default()
        }),
    )?;
    let mut kick = None;
    if let (To::Pot { pot_id }, false) = (&handover.to, moved.is_empty()) {
        let list: Vec<String> = moved
            .iter()
            .map(|item| format!("- {} ({})", quoted(&item.label), item.kind.as_str()))
            .collect();
        let thread = super::threads::direct(conn, owner, pot_id)?;
        // The receiver reads the proposer's text and the moved items' labels:
        // the lowest of their trust.
        let mut trust = handover.context_trust;
        for item in &moved {
            trust = trust.and(item_trust(conn, item)?);
        }
        runtime::enqueue(
            conn,
            owner,
            pot_id,
            NewWake {
                source: if handover.proposed_by == "user" {
                    Source::UserHandover
                } else {
                    Source::Handover
                },
                thread_id: Some(&thread.id),
                causal_root: None,
                depth: 0,
                from_pot: None,
                caused_by: None,
                purpose: super::guard::purpose(
                    &format!("pot:{pot_id}"),
                    "handover",
                    &format!("handover:{id}"),
                ),
                content: &format!(
                    "The user handed you these from {}:\n{}\n\nYou act on them with your own permissions.",
                    from.input.profile.name,
                    list.join("\n")
                ),
                details: json!({ "handoverId": id, "fromPotId": from.id }),
                trust,
            },
        )?;
        kick = Some(pot_id.clone());
    }
    Ok((get(conn, owner, id)?, kick))
}

/// The trust a moved item keeps: reminders and works carry their own;
/// responsibilities and group threads are the user's settings.
fn item_trust(conn: &Connection, item: &Item) -> ApiResult<super::trust::Trust> {
    let sql = match item.kind {
        ItemKind::Reminder => "SELECT trust FROM pot_reminders WHERE id=?1",
        ItemKind::Work => "SELECT trust FROM pot_works WHERE id=?1",
        ItemKind::Responsibility | ItemKind::GroupHost => return Ok(super::trust::Trust::Clean),
    };
    let trust: Option<String> = conn
        .query_row(sql, [&item.r#ref], |r| r.get(0))
        .optional()?;
    Ok(super::trust::stored(trust))
}

pub fn reject(conn: &Connection, owner: &str, id: &str) -> ApiResult<Handover> {
    let changed = conn.execute(
        "UPDATE pot_handovers SET state='rejected', revision=revision+1 WHERE id=?1 AND owner_user=?2 AND state='proposed'",
        params![id, owner],
    )?;
    if changed == 0 {
        get(conn, owner, id)?;
        return Err(ApiError::new(
            409,
            "already_decided",
            "This handover was already decided",
        ));
    }
    get(conn, owner, id)
}
