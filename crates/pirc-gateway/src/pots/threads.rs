//! Threads with and between pots (plans/pots.md, Threads and messaging).
//!
//! - A direct thread per pot holds the user's conversation with it.
//! - A group has members, a host, and optionally a project. A user message
//!   without a mention wakes only the host; `@pot` wakes that member; `@all`
//!   (the user's only) wakes every member.
//! - A pot DM thread holds two pots' messages; sending needs the sender's send
//!   rule and the receiver's receive rule.
//!
//! Every thread is readable by the user. Authors come from the Gateway: a
//! user message from the signed-in owner, a pot message from the pot whose
//! session sent it or whose wake it answers.

use super::activity_text::Text;
use std::collections::HashMap;

use rusqlite::{Connection, OptionalExtension, Row, params};
use serde::{Deserialize, Serialize};
use serde_json::json;

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::appearance::{self, Appearance};
use super::effects::{self, Decision, Effect};
use super::runtime::{self, NewWake, Source};
use super::store;
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};

pub const MAX_THREADS: i64 = 200;
pub const MAX_MEMBERS: usize = 16;
pub const MAX_BODY: usize = 32 * 1024;
const PAGE: i64 = 50;

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Thread {
    pub id: String,
    pub kind: String,
    pub name: String,
    pub avatar_color: Option<u8>,
    /// A group's own colour, `#RRGGBB` (P100); `avatar_color` is then the
    /// nearest given one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub avatar_custom_color: Option<String>,
    pub host_pot_id: Option<String>,
    pub project_id: Option<String>,
    /// Member pots: the direct thread's pot, a DM's two pots, a group's members.
    pub pots: Vec<String>,
    pub last_seq: i64,
    /// Messages after the user's read position.
    pub unread: i64,
    /// The newest message in short: who wrote it and its first line.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_message: Option<LastMessage>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub avatar_image: Option<String>,
    /// A direct thread whose pot was deleted: the look the pot had, for the
    /// row. Absent for a thread whose pot exists (its look is the pot's).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deleted_pot_appearance: Option<Appearance>,
    pub revision: i64,
    pub updated_at: i64,
    /// A deleted pot's files are still on their Node, which has not confirmed
    /// their removal.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub cleanup_pending: bool,
}

/// The newest message of a thread, for its row.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LastMessage {
    /// `user`, `pot` or `system`.
    pub author_kind: String,
    /// The pot that wrote it, when one did.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub author_id: Option<String>,
    pub author_name: String,
    /// The look of an author pot that was deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub author_appearance: Option<Appearance>,
    pub body: String,
    pub created_at: i64,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Message {
    pub id: String,
    pub thread_id: String,
    pub seq: i64,
    pub author_kind: String,
    pub author_id: Option<String>,
    /// A deleted author pot's name.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub author_name: Option<String>,
    /// A deleted author pot's look (a creature or a solid colour).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub author_appearance: Option<Appearance>,
    pub body: String,
    /// The body is the first part of a longer answer
    /// (`GET /api/threads/{id}/messages/{messageId}/full`).
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub cut: bool,
    pub mentions: Vec<String>,
    pub all: bool,
    pub created_at: i64,
    /// A Gateway card on a system message; the client reads the item by id.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub card: Option<Card>,
    /// A pot's message: its sender's trust when it was sent (P42), `clean`
    /// or `external`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sender_trust: Option<String>,
    /// The reply (a `pot_wakes` round, `GET /api/threads/{id}/replies`) that
    /// produced this pot message; absent for every other message.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub wake_id: Option<String>,
    /// The confirmed handovers made from this message, oldest first; absent
    /// when there are none. Only a handover that recorded this message as its
    /// source counts, so a message is never given one by guesswork.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub handovers: Vec<super::handover::Summary>,
    /// The files that came with it, in order (chat_files.rs).
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub files: Vec<crate::chat_files::ChatFile>,
    /// The body only names the files: the user wrote nothing.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub only_files: bool,
}

/// What a card points at. The item's own route has its current state.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(
    tag = "kind",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum Card {
    /// `GET /api/model-approvals/{approvalId}`.
    ModelApproval { approval_id: String },
    /// `GET /api/budget-requests/{requestId}`.
    BudgetRequest { request_id: String },
    /// `GET /api/pot-works/{workId}`; the work session is `sessionId`.
    Work { work_id: String, session_id: String },
    /// `GET /api/handovers/{handoverId}`: a pot proposes a handover.
    Handover { handover_id: String },
    /// `GET /api/causal-roots/{rootId}`: the loop guard suspended the root.
    LoopGuard { root_id: String },
    /// `GET /api/effect-approvals/{approvalId}`: the gate asks before a call.
    EffectApproval { approval_id: String },
    /// The pot asks the user (`pots/questions.rs`). `interaction` is as a
    /// snapshot of `sessionId` lists it, and is answered with that session's
    /// interaction route.
    Question {
        session_id: String,
        interaction: serde_json::Value,
    },
    /// What a Gateway notice says, as a code with values, so that the app
    /// writes it for its reader. The message's body keeps the English
    /// sentence, which older apps show.
    Notice {
        code: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        pot_id: Option<String>,
        #[serde(default)]
        values: serde_json::Value,
    },
}

impl Card {
    /// The [`Card::Notice`] `code` about `pot_id`.
    pub(super) fn notice(code: &str, pot_id: Option<&str>, values: serde_json::Value) -> Self {
        Self::Notice {
            code: code.to_owned(),
            pot_id: pot_id.map(str::to_owned),
            values,
        }
    }
}

fn thread_row(row: &Row) -> rusqlite::Result<Thread> {
    Ok(Thread {
        id: row.get(0)?,
        kind: row.get(1)?,
        name: row.get(2)?,
        avatar_color: row.get(3)?,
        avatar_custom_color: row.get(14)?,
        host_pot_id: row.get(4)?,
        project_id: row.get(5)?,
        pots: [row.get::<_, Option<String>>(6)?, row.get(7)?]
            .into_iter()
            .flatten()
            .collect(),
        last_seq: row.get(8)?,
        unread: 0,
        last_message: None,
        avatar_image: row.get(10)?,
        deleted_pot_appearance: appearance::parse_retained(row.get(12)?),
        revision: row.get(11)?,
        updated_at: row.get(9)?,
        cleanup_pending: row.get(13)?,
    })
}

/// The `SELECT` list [`message_row`] reads, with the look of a deleted
/// author pot last.
fn message_columns() -> String {
    format!(
        "id,thread_id,seq,author_kind,author_id,body,mentions_json,all_mention,created_at,card_json,author_name,sender_trust,{},wake_id,{},only_files",
        appearance::retained_json("pot_id", "messages.author_id"),
        cut_column()
    )
}

/// Whether a row of `messages` is a pot's own answer cut short: the beginning
/// of its wake's reply, at a length replies are cut at (8,192 characters in
/// older versions, [`MAX_BODY`] bytes now). Only such a row reads its reply.
fn cut_column() -> String {
    // The characters `str::trim` takes off.
    const SPACE: &str = "char(9,10,11,12,13,32,133,160,5760,8192,8193,8194,8195,8196,8197,8198,\
                         8199,8200,8201,8202,8232,8233,8239,8287,12288)";
    format!(
        "CASE WHEN messages.author_kind='pot' AND messages.card_json IS NULL
              AND messages.wake_id IS NOT NULL
              AND (octet_length(messages.body)>={near} OR length(messages.body)=8192)
         THEN EXISTS(SELECT 1 FROM pot_wakes w
              WHERE w.id=messages.wake_id AND w.pot_id=messages.author_id
                AND length(w.reply)>length(messages.body)
                AND (substr(w.reply,1,length(messages.body))=messages.body
                  OR (substr(trim(w.reply,{SPACE}),1,length(messages.body))=messages.body
                      AND length(trim(w.reply,{SPACE}))>length(messages.body))))
         ELSE 0 END",
        // A character is at most 4 bytes, so a cut ends within 3 of the limit.
        near = MAX_BODY - 3
    )
}

fn thread_columns() -> String {
    format!(
        "SELECT id,kind,name,avatar_color,host_pot_id,project_id,pot_a,pot_b,last_seq,updated_at,avatar_image,revision,{},
         EXISTS(SELECT 1 FROM pot_session_cleanups c WHERE c.thread_id=threads.id
                AND NOT EXISTS(SELECT 1 FROM session_deletions d
                    WHERE d.session_id=c.session_id AND d.status='deleted')),
         avatar_custom_color
         FROM threads",
        appearance::retained_json("direct_thread_id", "threads.id")
    )
}

/// Of `threads`: those that are not in the trash, themselves or with the pot
/// they are the direct conversation of.
pub const LIVE: &str =
    "NOT EXISTS(SELECT 1 FROM trash WHERE trash.kind='group' AND trash.ref=threads.id)
  AND NOT EXISTS(SELECT 1 FROM trash WHERE trash.kind='pot' AND trash.ref=threads.pot_a
    AND threads.kind='direct')";

/// The members of groups, and the unread count and newest message of each of
/// `threads`: three statements however many there are. `scope` picks their
/// rows of `threads t`, with `key` as `?1`.
fn fill(conn: &Connection, threads: &mut [Thread], scope: &str, key: &str) -> rusqlite::Result<()> {
    let at: HashMap<String, usize> = threads
        .iter()
        .enumerate()
        .map(|(index, thread)| (thread.id.clone(), index))
        .collect();

    let mut statement = conn.prepare(&format!(
        "SELECT g.thread_id,g.pot_id FROM threads t JOIN thread_members g ON g.thread_id=t.id
         WHERE {scope}
           AND NOT EXISTS(SELECT 1 FROM trash WHERE trash.kind='pot' AND trash.ref=g.pot_id)
         ORDER BY g.thread_id,g.pot_id"
    ))?;
    let mut rows = statement.query([key])?;
    while let Some(r) = rows.next()? {
        if let Some(&index) = at.get(&r.get::<_, String>(0)?)
            && threads[index].kind == "group"
        {
            threads[index].pots.push(r.get(1)?);
        }
    }

    let mut statement = conn.prepare(&format!(
        "SELECT m.thread_id,count(*) FROM threads t
         JOIN messages m ON m.thread_id=t.id AND m.seq>t.last_read_seq
         WHERE {scope} GROUP BY m.thread_id"
    ))?;
    let mut rows = statement.query([key])?;
    while let Some(r) = rows.next()? {
        if let Some(&index) = at.get(&r.get::<_, String>(0)?) {
            threads[index].unread = r.get(1)?;
        }
    }

    let mut statement = conn.prepare(&format!(
        "SELECT m.thread_id, m.author_kind, m.author_id, COALESCE(m.author_name,
           (SELECT p.name FROM pots p WHERE p.id=m.author_id), ''),
           m.body, m.created_at, {}
         FROM threads t JOIN messages m ON m.thread_id=t.id
           AND m.seq=(SELECT max(seq) FROM messages WHERE thread_id=t.id)
         WHERE {scope}",
        appearance::retained_json("pot_id", "m.author_id")
    ))?;
    let mut rows = statement.query([key])?;
    while let Some(r) = rows.next()? {
        if let Some(&index) = at.get(&r.get::<_, String>(0)?) {
            threads[index].last_message = Some(LastMessage {
                author_kind: r.get(1)?,
                author_id: r.get(2)?,
                author_name: r.get(3)?,
                body: r.get(4)?,
                created_at: r.get(5)?,
                author_appearance: appearance::parse_retained(r.get(6)?),
            });
        }
    }
    Ok(())
}

/// Whether `pot` is a member of the group `thread_id` now.
pub fn is_group_member(conn: &Connection, thread_id: &str, pot_id: &str) -> ApiResult<bool> {
    Ok(conn
        .query_row(
            "SELECT 1 FROM thread_members WHERE thread_id=?1 AND pot_id=?2",
            [thread_id, pot_id],
            |_| Ok(()),
        )
        .optional()?
        .is_some())
}

pub fn get(conn: &Connection, owner: &str, id: &str) -> ApiResult<Thread> {
    let mut thread = conn
        .query_row(
            &format!(
                "{} WHERE id=?1 AND owner_user=?2 AND {LIVE}",
                thread_columns()
            ),
            params![id, owner],
            thread_row,
        )
        .optional()?
        .ok_or_else(|| ApiError::not_found("Thread not found"))?;
    fill(conn, std::slice::from_mut(&mut thread), "t.id=?1", id)?;
    Ok(thread)
}

pub fn list(conn: &Connection, owner: &str) -> ApiResult<Vec<Thread>> {
    let mut threads: Vec<Thread> = conn
        .prepare(&format!(
            "{} WHERE owner_user=?1 AND {LIVE} ORDER BY updated_at DESC, id",
            thread_columns()
        ))?
        .query_map([owner], thread_row)?
        .collect::<Result<_, _>>()?;
    fill(conn, &mut threads, "t.owner_user=?1", owner)?;
    Ok(threads)
}

fn count(conn: &Connection, owner: &str) -> ApiResult<()> {
    let n: i64 = conn.query_row(
        "SELECT count(*) FROM threads WHERE owner_user=?1",
        [owner],
        |r| r.get(0),
    )?;
    if n >= MAX_THREADS {
        return Err(ApiError::new(
            409,
            "limit_reached",
            "You have the most threads allowed",
        ));
    }
    Ok(())
}

fn insert(
    conn: &Connection,
    owner: &str,
    kind: &str,
    pot_a: Option<&str>,
    pot_b: Option<&str>,
) -> ApiResult<String> {
    // A pot's direct thread is not counted: there is one per pot (at most 32),
    // and notices to the pot must always find it.
    if kind != "direct" {
        count(conn, owner)?;
    }
    let id = new_id("thread");
    let stamp = now_ms();
    conn.execute(
        "INSERT INTO threads(id,owner_user,kind,pot_a,pot_b,created_at,updated_at) VALUES(?1,?2,?3,?4,?5,?6,?6)",
        params![id, owner, kind, pot_a, pot_b, stamp],
    )?;
    Ok(id)
}

/// The user's direct thread with `pot_id`, made on first use.
pub fn direct(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<Thread> {
    store::read(conn, owner, pot_id)?;
    let found: Option<String> = conn
        .query_row(
            "SELECT id FROM threads WHERE owner_user=?1 AND kind='direct' AND pot_a=?2",
            params![owner, pot_id],
            |r| r.get(0),
        )
        .optional()?;
    let id = match found {
        Some(id) => id,
        None => insert(conn, owner, "direct", Some(pot_id), None)?,
    };
    get(conn, owner, &id)
}

/// A Gateway notice in the pot's direct thread (`author_kind='system'`), such
/// as the reason a model approval was denied. It wakes no one.
pub fn post_system(conn: &Connection, owner: &str, pot_id: &str, body: &str) -> ApiResult<Message> {
    let thread = direct(conn, owner, pot_id)?;
    append(
        conn,
        &thread,
        &Author::System,
        body,
        &[],
        false,
        None,
        None,
        None,
    )
}

/// [`post_system`] with what it says as a [`Card::Notice`].
pub fn post_notice(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    body: &str,
    notice: Card,
) -> ApiResult<Message> {
    let thread = direct(conn, owner, pot_id)?;
    append(
        conn,
        &thread,
        &Author::System,
        body,
        &[],
        false,
        None,
        Some(&notice),
        None,
    )
}

/// A card from the Gateway about something the pot did, in the thread of the
/// wake it is handling (so a group that asked sees it there), or else in the
/// pot's direct thread. It wakes no one.
pub fn post_card(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    body: &str,
    card: Card,
) -> ApiResult<Message> {
    let current: Option<String> = conn
        .query_row(
            "SELECT w.thread_id FROM pot_wakes w JOIN threads t ON t.id=w.thread_id
             WHERE w.pot_id=?1 AND w.owner_user=?2 AND w.state IN ('delivering','delivered')",
            params![pot_id, owner],
            |r| r.get(0),
        )
        .optional()?;
    post_card_in(conn, owner, pot_id, current.as_deref(), body, card)
}

/// [`post_card`] in a named thread (a causal root's thread), else the pot's
/// direct thread.
pub fn post_card_in(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    thread_id: Option<&str>,
    body: &str,
    card: Card,
) -> ApiResult<Message> {
    let thread = match thread_id {
        Some(id) => match get(conn, owner, id) {
            Ok(thread) => thread,
            Err(error) if error.status == 404 => direct(conn, owner, pot_id)?,
            Err(error) => return Err(error),
        },
        None => direct(conn, owner, pot_id)?,
    };
    append(
        conn,
        &thread,
        &Author::System,
        body,
        &[],
        false,
        None,
        Some(&card),
        None,
    )
}

/// The DM thread between two pots, made on first use.
pub(super) fn pot_dm(conn: &Connection, owner: &str, a: &str, b: &str) -> ApiResult<Thread> {
    let (a, b) = if a < b { (a, b) } else { (b, a) };
    let found: Option<String> = conn
        .query_row(
            "SELECT id FROM threads WHERE owner_user=?1 AND kind='pot_dm' AND pot_a=?2 AND pot_b=?3",
            params![owner, a, b],
            |r| r.get(0),
        )
        .optional()?;
    let id = match found {
        Some(id) => id,
        None => insert(conn, owner, "pot_dm", Some(a), Some(b))?,
    };
    get(conn, owner, &id)
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GroupInput {
    pub name: String,
    #[serde(default)]
    pub avatar_color: Option<u8>,
    /// Any colour; `avatar_color` is then the nearest given one.
    #[serde(default)]
    pub avatar_custom_color: Option<String>,
    #[serde(default)]
    pub avatar_image: Option<String>,
    pub host_pot_id: String,
    pub member_pot_ids: Vec<String>,
    #[serde(default)]
    pub project_id: Option<String>,
}

/// A group's own colour as it is stored; it stands beside a given one.
fn own_color(given: Option<u8>, custom: Option<&str>) -> ApiResult<Option<String>> {
    let Some(custom) = custom else {
        return Ok(None);
    };
    if given.is_none() {
        return Err(invalid(
            "avatarCustomColor needs avatarColor, the nearest given colour",
        ));
    }
    appearance::custom_color(custom).map(Some)
}

pub fn create_group(conn: &Connection, owner: &str, input: GroupInput) -> ApiResult<Thread> {
    create_group_as(conn, owner, input, new_id("thread"))
}

/// [`create_group`] under the given ID.
pub fn create_group_as(
    conn: &Connection,
    owner: &str,
    input: GroupInput,
    id: String,
) -> ApiResult<Thread> {
    let name = input.name.trim();
    if name.is_empty() || name.chars().count() > 60 {
        return Err(invalid("A group name is 1 to 60 characters"));
    }
    if input.avatar_color.is_some_and(|c| !(1..=5).contains(&c)) {
        return Err(invalid("avatarColor must be 1 to 5"));
    }
    let custom_color = own_color(input.avatar_color, input.avatar_custom_color.as_deref())?;
    let mut members = input.member_pot_ids.clone();
    if !members.contains(&input.host_pot_id) {
        members.push(input.host_pot_id.clone());
    }
    members.sort();
    members.dedup();
    if members.len() < 2 || members.len() > MAX_MEMBERS {
        return Err(invalid("A group has 2 to 16 pots"));
    }
    for pot in &members {
        store::read(conn, owner, pot)?;
    }
    count(conn, owner)?;
    let stamp = now_ms();
    if let Some(image) = &input.avatar_image {
        super::images_owned(conn, owner, image)?;
    }
    conn.execute(
        "INSERT INTO threads(id,owner_user,kind,name,avatar_color,avatar_image,host_pot_id,project_id,created_at,updated_at,avatar_custom_color)
         VALUES(?1,?2,'group',?3,?4,?8,?5,?6,?7,?7,?9)",
        params![id, owner, name, input.avatar_color, input.host_pot_id, input.project_id, stamp, input.avatar_image, custom_color],
    )?;
    for pot in &members {
        conn.execute(
            "INSERT INTO thread_members(thread_id,pot_id) VALUES(?1,?2)",
            params![id, pot],
        )?;
    }
    get(conn, owner, &id)
}

/// A question's card says how long it has left by the Gateway's clock, so a
/// device with another time still counts it right.
fn with_time_left(mut card: Card) -> Card {
    if let Card::Question { interaction, .. } = &mut card {
        crate::util::add_time_left(interaction);
    }
    card
}

fn message_row(row: &Row) -> rusqlite::Result<Message> {
    let mentions: String = row.get(6)?;
    Ok(Message {
        id: row.get(0)?,
        thread_id: row.get(1)?,
        seq: row.get(2)?,
        author_kind: row.get(3)?,
        author_id: row.get(4)?,
        body: row.get(5)?,
        mentions: serde_json::from_str(&mentions).unwrap_or_default(),
        all: row.get(7)?,
        created_at: row.get(8)?,
        card: row
            .get::<_, Option<String>>(9)?
            .and_then(|card| serde_json::from_str(&card).ok())
            .map(with_time_left),
        author_name: row.get(10)?,
        sender_trust: row.get(11)?,
        author_appearance: appearance::parse_retained(row.get(12)?),
        wake_id: row.get(13)?,
        cut: row.get(14)?,
        handovers: Vec::new(),
        files: Vec::new(),
        only_files: row.get(15)?,
    })
}

/// The whole text of a message that was cut to what a message holds.
pub fn full_body(
    conn: &Connection,
    owner: &str,
    thread_id: &str,
    message_id: &str,
) -> ApiResult<String> {
    conn.query_row(
        &format!(
            "SELECT (SELECT reply FROM pot_wakes WHERE id=messages.wake_id)
             FROM messages JOIN threads t ON t.id=messages.thread_id
             WHERE messages.id=?1 AND t.id=?2 AND t.owner_user=?3 AND {}",
            cut_column()
        ),
        params![message_id, thread_id, owner],
        |r| r.get::<_, String>(0),
    )
    .optional()?
    .map(|reply| reply.trim().to_owned())
    .ok_or_else(|| ApiError::not_found("Message not found"))
}

/// The user has read up to `seq` (never past what the thread has).
pub fn mark_read(conn: &Connection, owner: &str, id: &str, seq: i64) -> ApiResult<Thread> {
    let thread = get(conn, owner, id)?;
    let seq = seq.max(0).min(thread.last_seq);
    conn.execute(
        "UPDATE threads SET last_read_seq=max(last_read_seq,?2) WHERE id=?1",
        params![id, seq],
    )?;
    get(conn, owner, id)
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GroupPatch {
    pub revision: i64,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default, deserialize_with = "crate::me::present_u8")]
    pub avatar_color: Option<Option<u8>>,
    /// Any colour, or `null` to remove it. `avatarColor` without it removes
    /// it too: an older app chose a given colour or the members' faces.
    #[serde(default, deserialize_with = "crate::me::present")]
    pub avatar_custom_color: Option<Option<String>>,
    #[serde(default, deserialize_with = "crate::me::present")]
    pub avatar_image: Option<Option<String>>,
    #[serde(default)]
    pub host_pot_id: Option<String>,
    #[serde(default)]
    pub member_pot_ids: Option<Vec<String>>,
}

/// A group's name, colour, picture, host and members; the user only.
pub fn update_group(
    conn: &Connection,
    owner: &str,
    id: &str,
    patch: GroupPatch,
) -> ApiResult<Thread> {
    let thread = get(conn, owner, id)?;
    if thread.kind != "group" {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "Only a group can be changed",
        ));
    }
    if patch.revision != thread.revision {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            "The group changed; read it again",
        ));
    }
    let name = match patch.name.as_deref().map(str::trim) {
        None => thread.name.clone(),
        Some(name) if name.is_empty() || name.chars().count() > 60 => {
            return Err(invalid("A group name is 1 to 60 characters"));
        }
        Some(name) => name.to_owned(),
    };
    let custom_color = match &patch.avatar_custom_color {
        Some(color) => color.clone(),
        None if patch.avatar_color.is_some() => None,
        None => thread.avatar_custom_color.clone(),
    };
    let color = match patch.avatar_color {
        None => thread.avatar_color,
        Some(color) => {
            if color.is_some_and(|c| !(1..=5).contains(&c)) {
                return Err(invalid("avatarColor must be 1 to 5"));
            }
            color
        }
    };
    let custom_color = own_color(color, custom_color.as_deref())?;
    let image = match patch.avatar_image {
        None => thread.avatar_image.clone(),
        Some(None) => None,
        Some(Some(id)) => {
            super::images_owned(conn, owner, &id)?;
            Some(id)
        }
    };
    let host = patch
        .host_pot_id
        .unwrap_or_else(|| thread.host_pot_id.clone().unwrap_or_default());
    let mut members = patch.member_pot_ids.unwrap_or_else(|| thread.pots.clone());
    if host.is_empty() {
        return Err(invalid("A group has a host"));
    }
    if !members.contains(&host) {
        members.push(host.clone());
    }
    members.sort();
    members.dedup();
    if members.len() < 2 || members.len() > MAX_MEMBERS {
        return Err(invalid("A group has 2 to 16 pots"));
    }
    for pot in &members {
        store::read(conn, owner, pot)?;
    }
    let tx = conn.unchecked_transaction()?;
    tx.execute(
        "UPDATE threads SET name=?2,avatar_color=?3,avatar_image=?4,host_pot_id=?5,revision=revision+1,updated_at=?6,avatar_custom_color=?7
         WHERE id=?1",
        params![id, name, color, image, host, now_ms(), custom_color],
    )?;
    // A member in the trash is not shown, and stays one if it comes back.
    tx.execute(
        "DELETE FROM thread_members WHERE thread_id=?1
           AND pot_id NOT IN (SELECT ref FROM trash WHERE kind='pot')",
        [id],
    )?;
    for pot in &members {
        tx.execute(
            "INSERT INTO thread_members(thread_id,pot_id) VALUES(?1,?2)",
            params![id, pot],
        )?;
    }
    if thread.avatar_image != image {
        super::images_release(&tx, thread.avatar_image.as_deref())?;
    }
    tx.commit()?;
    get(conn, owner, id)
}

/// Put a group in the trash. What waits in it ends, and a reply being written
/// for it is stopped. Returns the pots that were writing one.
pub fn trash_group(
    conn: &Connection,
    by: crate::trash::By<'_>,
    id: &str,
) -> ApiResult<Vec<String>> {
    let thread = get(conn, by.owner, id)?;
    if thread.kind != "group" {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "Only a group can be deleted",
        ));
    }
    crate::db::atomic(conn, |conn| {
        conn.execute(
            "UPDATE pot_wakes SET state='failed',error='The group was deleted',settled_at=?2
             WHERE thread_id=?1 AND state='queued'",
            params![id, now_ms()],
        )?;
        conn.execute(
            "UPDATE pot_wakes SET stop_state='stopping',stop_requested_at=?2
             WHERE thread_id=?1 AND state IN ('delivering','delivered') AND stop_state IS NULL",
            params![id, now_ms()],
        )?;
        crate::trash::put(conn, by, crate::trash::Kind::Group, id, false)
    })?;
    Ok(conn
        .prepare(
            "SELECT DISTINCT pot_id FROM pot_wakes
             WHERE thread_id=?1 AND state IN ('delivering','delivered')",
        )?
        .query_map([id], |r| r.get(0))?
        .collect::<Result<_, _>>()?)
}

/// A group that leaves the trash, under another name when its own was taken
/// meanwhile. A host that is gone leaves it without one. Returns the name.
pub fn bring_back(conn: &Connection, owner: &str, id: &str) -> ApiResult<String> {
    let groups: Vec<Thread> = list(conn, owner)?
        .into_iter()
        .filter(|thread| thread.kind == "group")
        .collect();
    let (group, others): (Vec<_>, Vec<_>) = groups.into_iter().partition(|other| other.id == id);
    let name = group.into_iter().next().map(|group| group.name);
    let name = name.ok_or_else(|| ApiError::not_found("Thread not found"))?;
    let others: Vec<String> = others.into_iter().map(|other| other.name).collect();
    let name = crate::trash::free_name(&others, &name, 60);
    conn.execute(
        "UPDATE threads SET name=?2,revision=revision+1,
           host_pot_id=CASE WHEN host_pot_id IN (SELECT ref FROM trash WHERE kind='pot')
             THEN NULL ELSE host_pot_id END
         WHERE id=?1",
        params![id, name],
    )?;
    Ok(name)
}

/// Remove a group and its messages for good.
pub fn delete_group(conn: &Connection, owner: &str, id: &str) -> ApiResult<()> {
    let image: Option<Option<String>> = conn
        .query_row(
            "SELECT avatar_image FROM threads WHERE id=?1 AND owner_user=?2 AND kind='group'",
            params![id, owner],
            |r| r.get(0),
        )
        .optional()?;
    let image = image.ok_or_else(|| ApiError::not_found("Thread not found"))?;
    crate::db::atomic(conn, |conn| {
        conn.execute("DELETE FROM threads WHERE id=?1", [id])?;
        super::images_release(conn, image.as_deref())
    })
}

/// A page of messages, newest last; `before` is a sequence number.
pub fn messages(
    conn: &Connection,
    owner: &str,
    thread_id: &str,
    before: Option<i64>,
) -> ApiResult<Vec<Message>> {
    get(conn, owner, thread_id)?;
    let mut page: Vec<Message> = conn
        .prepare(&format!(
            "SELECT {} FROM messages WHERE thread_id=?1 AND seq<?2 ORDER BY seq DESC LIMIT ?3",
            message_columns()
        ))?
        .query_map(
            params![thread_id, before.unwrap_or(i64::MAX), PAGE],
            message_row,
        )?
        .collect::<Result<_, _>>()?;
    page.reverse();
    attach_handovers(conn, owner, &mut page)?;
    attach_files(conn, &mut page)?;
    Ok(page)
}

/// The pot's own messages older than `before` (a creation time and row ID),
/// newest first, at most `limit`, in one statement.
pub(super) fn sent_by(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    before: (i64, i64),
    limit: i64,
) -> ApiResult<Vec<Message>> {
    Ok(conn
        .prepare(&format!(
            "SELECT {} FROM messages WHERE rowid IN (
               SELECT m.rowid FROM messages m JOIN threads t ON t.id=m.thread_id
               WHERE t.owner_user=?1 AND m.author_kind='pot' AND m.author_id=?2
                 AND (m.created_at<?3 OR (m.created_at=?3 AND m.rowid<?4))
               ORDER BY m.created_at DESC, m.rowid DESC LIMIT ?5)
             ORDER BY created_at DESC, rowid DESC",
            message_columns()
        ))?
        .query_map(
            params![owner, pot_id, before.0, before.1, limit],
            message_row,
        )?
        .collect::<Result<_, _>>()?)
}

/// Give each message the confirmed handovers made from it, in one query.
pub(super) fn attach_handovers(
    conn: &Connection,
    owner: &str,
    messages: &mut [Message],
) -> ApiResult<()> {
    let ids: Vec<&str> = messages.iter().map(|m| m.id.as_str()).collect();
    let mut found = super::handover::applied_from_messages(conn, owner, &ids)?;
    for message in messages {
        message.handovers = found.remove(&message.id).unwrap_or_default();
    }
    Ok(())
}

/// Give each message its files, in one query.
pub(super) fn attach_files(conn: &Connection, messages: &mut [Message]) -> ApiResult<()> {
    let ids: Vec<&str> = messages.iter().map(|m| m.id.as_str()).collect();
    let mut found = crate::chat_files::of_messages(conn, &ids)?;
    for message in messages {
        message.files = found.remove(&message.id).unwrap_or_default();
    }
    Ok(())
}

/// Call `written` with the owner of every message stored from now on, so that
/// no writer has to remember the `threads_changed` hint: cards and notices are
/// written deep inside other work. It runs while the database is locked,
/// before the write is committed; a client's read takes the same lock, so it
/// sees what was committed.
pub fn watch_messages(
    conn: &Connection,
    written: impl Fn(&str) + Send + 'static,
) -> rusqlite::Result<()> {
    let written = std::panic::AssertUnwindSafe(written);
    conn.create_scalar_function(
        "pirc_message_written",
        1,
        rusqlite::functions::FunctionFlags::SQLITE_UTF8,
        move |context| {
            let written = &written;
            written(&context.get::<String>(0)?);
            Ok(0)
        },
    )?;
    conn.execute_batch(
        "CREATE TEMP TRIGGER pirc_messages_written AFTER INSERT ON main.messages BEGIN
           SELECT pirc_message_written(owner_user) FROM threads WHERE id=NEW.thread_id;
         END;",
    )
}

/// Who wrote a message.
pub enum Author<'a> {
    User,
    Pot(&'a str),
    /// A Gateway notice in a thread, such as an approval's denial reason.
    System,
}

#[allow(clippy::too_many_arguments)]
fn append(
    conn: &Connection,
    thread: &Thread,
    author: &Author,
    body: &str,
    mentions: &[String],
    all: bool,
    causal_root: Option<&str>,
    card: Option<&Card>,
    sender_trust: Option<super::trust::Trust>,
) -> ApiResult<Message> {
    let body = body.trim();
    if body.is_empty() || body.len() > MAX_BODY {
        return Err(invalid("A message is 1 byte to 32 KiB"));
    }
    let (kind, id) = match author {
        Author::User => ("user", None),
        Author::Pot(pot) => ("pot", Some(*pot)),
        Author::System => ("system", None),
    };
    let seq = conn.query_row(
        "UPDATE threads SET last_seq=last_seq+1,updated_at=?2 WHERE id=?1 RETURNING last_seq",
        params![thread.id, now_ms()],
        |r| r.get::<_, i64>(0),
    )?;
    let message_id = new_id("msg");
    conn.execute(
        "INSERT INTO messages(id,thread_id,seq,author_kind,author_id,body,mentions_json,all_mention,causal_root,created_at,card_json,sender_trust)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
        params![
            message_id,
            thread.id,
            seq,
            kind,
            id,
            body,
            serde_json::to_string(mentions).expect("strings serialize"),
            all,
            causal_root,
            now_ms(),
            card.map(|card| serde_json::to_string(card).expect("cards serialize")),
            sender_trust.map(super::trust::Trust::as_str),
        ],
    )?;
    if matches!(author, Author::User) {
        // The user's own message is read by them where it was written.
        conn.execute(
            "UPDATE threads SET last_read_seq=max(last_read_seq,?2) WHERE id=?1",
            params![thread.id, seq],
        )?;
    }
    message(conn, &message_id)
}

/// One message by id (callers have checked the owner).
pub fn message(conn: &Connection, id: &str) -> ApiResult<Message> {
    let mut message = conn.query_row(
        &format!("SELECT {} FROM messages WHERE id=?1", message_columns()),
        [id],
        message_row,
    )?;
    attach_files(conn, std::slice::from_mut(&mut message))?;
    Ok(message)
}

/// Say which reply (wake round) a pot's message belongs to.
fn link_wake(conn: &Connection, mut message: Message, wake_id: &str) -> ApiResult<Message> {
    conn.execute(
        "UPDATE messages SET wake_id=?2 WHERE id=?1",
        params![message.id, wake_id],
    )?;
    message.wake_id = Some(wake_id.to_owned());
    Ok(message)
}

pub(crate) fn pot_name(conn: &Connection, pot: &str) -> String {
    conn.query_row("SELECT name FROM pots WHERE id=?1", [pot], |r| r.get(0))
        .unwrap_or_else(|_| pot.to_owned())
}

/// What a woken pot reads: where the message is, who wrote it, and the text.
fn wake_text(
    conn: &Connection,
    owner: &str,
    thread: &Thread,
    author: &Author,
    body: &str,
) -> String {
    let who = match author {
        Author::User => format!("the user ({owner})"),
        Author::Pot(pot) => format!("pot {}", pot_name(conn, pot)),
        Author::System => "the Gateway".to_owned(),
    };
    let place = match thread.kind.as_str() {
        "direct" => "your direct conversation with the user".to_owned(),
        "group" => format!("the group \"{}\"", thread.name),
        _ => "a direct message between pots".to_owned(),
    };
    format!("Message from {who} in {place}. Your final answer is posted there.\n\n{body}")
}

/// Which pots a message wakes.
fn addressees(thread: &Thread, author: &Author, mentions: &[String], all: bool) -> Vec<String> {
    let sender = match author {
        Author::Pot(pot) => Some(*pot),
        Author::User | Author::System => None,
    };
    let mut woken: Vec<String> = match thread.kind.as_str() {
        "direct" | "pot_dm" => thread.pots.clone(),
        _ if all => thread.pots.clone(),
        _ if !mentions.is_empty() => mentions
            .iter()
            .filter(|m| thread.pots.contains(m))
            .cloned()
            .collect(),
        _ => thread.host_pot_id.iter().cloned().collect(),
    };
    woken.retain(|pot| Some(pot.as_str()) != sender);
    woken.sort();
    woken.dedup();
    woken
}

/// A pot that was not woken, and why, for the sender's notice.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Refused {
    pub pot_id: String,
    pub code: String,
    pub reason: String,
}

/// A posted message: what was stored, who was woken, who was not and why.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Posted {
    pub message: Message,
    pub woken: Vec<String>,
    pub refused: Vec<Refused>,
}

/// The `http(s)` addresses in a user's message, conservatively: each
/// maximal run of non-whitespace that starts at `http://` or `https://`,
/// without trailing `.,;:!?'"` and without a trailing `)`, `]` or `>` that
/// has no opening partner in the run. The exact text is kept.
pub fn message_urls(body: &str) -> Vec<String> {
    let mut urls = Vec::new();
    let mut rest = body;
    while let Some(at) = ["http://", "https://"]
        .iter()
        .filter_map(|scheme| rest.find(scheme))
        .min()
    {
        let run = &rest[at..];
        let end = run.find(char::is_whitespace).unwrap_or(run.len());
        let mut url = &run[..end];
        loop {
            let before = url.len();
            url = url.trim_end_matches(['.', ',', ';', ':', '!', '?', '\'', '"']);
            for (open, close) in [('(', ')'), ('[', ']'), ('<', '>')] {
                if url.ends_with(close) && url.matches(close).count() > url.matches(open).count() {
                    url = &url[..url.len() - 1];
                }
            }
            if url.len() == before {
                break;
            }
        }
        if !urls.iter().any(|known| known == url) {
            urls.push(url.to_owned());
        }
        rest = &run[end..];
    }
    urls
}

#[cfg(test)]
/// The user posts in a thread. A user message starts a causal root that every
/// wake it causes, and everything those wakes cause, inherits.
pub fn post_user(
    conn: &Connection,
    owner: &str,
    thread_id: &str,
    body: &str,
    mentions: Vec<String>,
    all: bool,
    zone: &str,
) -> ApiResult<Posted> {
    let post = UserPost {
        body: body.to_owned(),
        mentions,
        all,
        file_ids: Vec::new(),
    };
    post_user_with(conn, owner, thread_id, post, zone)
}

/// What the user sends.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct UserPost {
    /// May be empty with files.
    #[serde(default)]
    pub body: String,
    #[serde(default)]
    pub mentions: Vec<String>,
    #[serde(default)]
    pub all: bool,
    /// Files sent to this thread before (chat_files.rs).
    #[serde(default)]
    pub file_ids: Vec<String>,
}

pub fn post_user_with(
    conn: &Connection,
    owner: &str,
    thread_id: &str,
    post: UserPost,
    zone: &str,
) -> ApiResult<Posted> {
    // The message, its files and the wakes it causes are saved together.
    crate::db::atomic(conn, |conn| {
        save_user_post(conn, owner, thread_id, post, zone)
    })
}

/// Whether the user can send into the thread.
pub fn require_post(thread: &Thread) -> ApiResult<()> {
    if thread.kind == "pot_dm" {
        return Err(ApiError::new(
            403,
            "read_only",
            "Pots' messages to each other are read-only",
        ));
    }
    // A deleted pot's conversation has nobody to answer: nothing is stored.
    if thread.kind == "direct" && thread.pots.is_empty() {
        let name = match thread.name.as_str() {
            "" => "This pot",
            name => name,
        };
        return Err(ApiError::new(
            409,
            "pot_deleted",
            format!("{name} was deleted; the message was not sent"),
        ));
    }
    Ok(())
}

fn save_user_post(
    conn: &Connection,
    owner: &str,
    thread_id: &str,
    post: UserPost,
    zone: &str,
) -> ApiResult<Posted> {
    let thread = get(conn, owner, thread_id)?;
    require_post(&thread)?;
    let UserPost {
        mut body,
        mentions,
        all,
        file_ids,
    } = post;
    if file_ids.len() > crate::chat_files::MAX_FILES {
        return Err(invalid("A message has at most 16 files"));
    }
    let only_files = body.trim().is_empty() && !file_ids.is_empty();
    if only_files {
        body = crate::chat_files::names(conn, owner, &file_ids)?.join(", ");
    }
    if all && thread.kind != "group" {
        return Err(invalid("@all is for groups"));
    }
    if mentions.iter().any(|m| !thread.pots.contains(m)) {
        return Err(invalid("Mentions must be members of the thread"));
    }
    let mut message = append(
        conn,
        &thread,
        &Author::User,
        &body,
        &mentions,
        all,
        None,
        None,
        None,
    )?;
    let trust = crate::chat_files::attach(conn, owner, &thread.id, &message.id, &file_ids)?;
    if only_files {
        conn.execute(
            "UPDATE messages SET only_files=1 WHERE id=?1",
            [&message.id],
        )?;
    }
    if !file_ids.is_empty() {
        message = self::message(conn, &message.id)?;
    }
    let mut woken = addressees(&thread, &Author::User, &mentions, all);
    // An archived pot is not woken; the sender is told.
    let mut refused = Vec::new();
    for pot in std::mem::take(&mut woken) {
        if super::store::read(conn, owner, &pot)?.state == super::store::PotState::Archived {
            refused.push(Refused {
                pot_id: pot,
                code: "pot_archived".into(),
                reason: "The pot is archived".into(),
            });
        } else {
            woken.push(pot);
        }
    }
    // The host leads a group; otherwise the first addressee is the root's
    // initiating pot and its remaining budget caps the root.
    let initiator = thread
        .host_pot_id
        .clone()
        .filter(|host| woken.contains(host))
        .or_else(|| woken.first().cloned());
    let root = match initiator {
        Some(pot) => Some(
            super::roots::start(
                conn,
                owner,
                &pot,
                super::roots::Origin::UserMessage,
                &message.id,
                Some(&thread.id),
                zone,
            )?
            .id,
        ),
        None => None,
    };
    // Addresses in the user's own text are given to the pots it wakes (P41).
    let urls = message_urls(&message.body);
    for pot in &woken {
        super::store::remember_urls(
            conn,
            pot,
            urls.iter().map(String::as_str),
            super::store::UrlSource::User,
        )?;
    }
    let files = crate::chat_files::described(&message.files);
    let said = if only_files {
        "(no text, only files)"
    } else {
        message.body.as_str()
    };
    let text = wake_text(
        conn,
        owner,
        &thread,
        &Author::User,
        &format!("{said}{files}"),
    );
    let source = if thread.kind == "group" {
        Source::Group
    } else {
        Source::User
    };
    let purpose = super::guard::purpose(
        &format!("thread:{}", thread.id),
        "user_message",
        &format!("message:{}", message.id),
    );
    for pot in &woken {
        runtime::enqueue(
            conn,
            owner,
            pot,
            NewWake {
                source,
                thread_id: Some(&thread.id),
                causal_root: root.as_deref(),
                depth: 0,
                from_pot: None,
                caused_by: None,
                purpose: purpose.clone(),
                content: &text,
                details: json!({ "threadId": thread.id, "messageId": message.id }),
                // The user's own text, and files that may have come from
                // outside.
                trust,
            },
        )?;
    }
    Ok(Posted {
        message,
        woken,
        refused,
    })
}

/// Take back the user's message from every pot that has not got it: their
/// waiting wakes, and those a stop left not sent, go, and the message too when no pot had it.
pub fn take_back(
    conn: &Connection,
    owner: &str,
    thread_id: &str,
    message_id: &str,
) -> ApiResult<bool> {
    get(conn, owner, thread_id)?;
    let author: Option<String> = conn
        .query_row(
            "SELECT author_kind FROM messages WHERE id=?1 AND thread_id=?2",
            [message_id, thread_id],
            |r| r.get(0),
        )
        .optional()?;
    if author.as_deref() != Some("user") {
        return Err(ApiError::not_found("Message not found"));
    }
    crate::db::atomic(conn, |conn| {
        let taken = conn.execute(
            "DELETE FROM pot_wakes WHERE thread_id=?1 AND owner_user=?2
               AND ((state='queued' AND json_extract(details_json,'$.joined') IS NULL)
                 OR (state='settled' AND json_extract(details_json,'$.notSent')))
               AND json_extract(details_json,'$.messageId')=?3",
            [thread_id, owner, message_id],
        )?;
        if taken == 0 {
            return Err(ApiError::new(
                409,
                "already_delivered",
                "The message is no longer waiting",
            ));
        }
        // With the message gone its files wait again: the draft it goes back
        // to has them.
        crate::chat_files::touch(conn, message_id)?;
        let removed = conn.execute(
            "DELETE FROM messages WHERE id=?1 AND NOT EXISTS(
               SELECT 1 FROM pot_wakes WHERE thread_id=?2
                 AND json_extract(details_json,'$.messageId')=?1)",
            [message_id, thread_id],
        )?;
        Ok(removed == 1)
    })
}

/// Where a pot sends: an existing thread it belongs to, or another pot.
pub enum Target<'a> {
    Thread(&'a str),
    Pot(&'a str),
}

/// What a pot's attempt to post answers: posted, or waiting for the user's
/// approval card.
pub enum Attempted {
    Posted(Box<Posted>),
    Awaiting(Box<super::gate::EffectApproval>),
}

/// The pot's attempt `call` to post ([`post_pot`]), decided by the gate
/// first (plans/security.md, Step 3). Messaging another pot, or a group
/// where other pots read and may be woken, is a reversible effect; writing
/// to the user in the pot's direct thread is internal.
pub fn attempt_post(
    conn: &Connection,
    owner: &str,
    from: &str,
    target: Target,
    body: &str,
    mentions: Vec<String>,
    call: &super::gate::Call,
) -> ApiResult<Attempted> {
    attempt_post_with(conn, owner, from, target, body, mentions, None, call)
}

/// As [`attempt_post`], with a file the pot hands over (chat_files.rs).
#[allow(clippy::too_many_arguments)]
pub fn attempt_post_with(
    conn: &Connection,
    owner: &str,
    from: &str,
    target: Target,
    body: &str,
    mentions: Vec<String>,
    file: Option<&PotFile>,
    call: &super::gate::Call,
) -> ApiResult<Attempted> {
    use pirc_protocol::effect::EffectClass;
    let root = super::roots::handling(conn, owner, from)?.root;
    let thread = match target {
        Target::Thread(id) => Some(get(conn, owner, id)?),
        Target::Pot(_) => None,
    };
    let other = thread.as_ref().and_then(|thread| {
        (thread.kind == "pot_dm")
            .then(|| thread.pots.iter().find(|pot| pot.as_str() != from).cloned())
            .flatten()
    });
    let decided = match (&target, &thread, &other) {
        // A message to itself, or into a thread it is not in, is refused
        // by the post itself.
        (Target::Pot(to), _, _) if *to == from => None,
        (Target::Thread(_), Some(thread), _) if !thread.pots.iter().any(|p| p == from) => None,
        (Target::Pot(to), _, _) => Some((
            Effect::Dm {
                to,
                root: root.as_deref(),
            },
            EffectClass::ReversibleEffect,
            format!("pot:{to}"),
        )),
        (Target::Thread(_), _, Some(to)) => {
            let to: &str = to;
            Some((
                Effect::Dm {
                    to,
                    root: root.as_deref(),
                },
                EffectClass::ReversibleEffect,
                format!("pot:{to}"),
            ))
        }
        (Target::Thread(_), Some(thread), None) => Some((
            Effect::Post {
                thread_id: &thread.id,
                group: thread.kind == "group",
            },
            if thread.kind == "direct" {
                EffectClass::Internal
            } else {
                EffectClass::ReversibleEffect
            },
            format!("thread:{}", thread.id),
        )),
        (Target::Thread(_), None, _) => None,
    };
    let Some((effect, class, target_name)) = decided else {
        return post_pot_with(conn, owner, from, target, body, mentions, file)
            .map(|posted| Attempted::Posted(Box::new(posted)));
    };
    // What the post itself would refuse is refused first, so a message
    // that cannot be sent never becomes a card. The thread a DM to a pot
    // will use is checked as a pot DM.
    let kind = thread
        .as_ref()
        .map_or("pot_dm", |thread| thread.kind.as_str());
    if kind != "group" && !mentions.is_empty() {
        return Err(invalid("Mentions are for groups"));
    }
    let trimmed = body.trim();
    if trimmed.is_empty() || trimmed.len() > MAX_BODY {
        return Err(invalid("A message is 1 byte to 32 KiB"));
    }
    let attempt = super::gate::Attempt {
        call,
        class,
        target: target_name,
        scope: super::gate::Scope::Pot,
        own_card: false,
        reason: None,
    };
    // The approval or grant the decision uses is spent only with the post.
    match effects::admit_attempt(conn, owner, from, &effect, &attempt, |conn, _| {
        post_pot_with(conn, owner, from, target, body, mentions, file)
    })? {
        effects::Admitted::Done(posted) => Ok(Attempted::Posted(Box::new(posted))),
        effects::Admitted::Refused(error) => Err(error),
        effects::Admitted::Awaiting(approval) => Ok(Attempted::Awaiting(approval)),
    }
}

/// Whether what a pot now sends `to`, while handling `wake_id`, is its report
/// on work `to` gave it: the wake is `to`'s message, not itself a report, and
/// nothing has been reported for it yet.
fn reports_to(conn: &Connection, wake_id: &str, to: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM pot_wakes w
           WHERE w.id=?1 AND w.source='dm' AND w.from_pot=?2
             AND NOT COALESCE(json_extract(w.details_json,'$.report'),0)
             AND NOT EXISTS(SELECT 1 FROM pot_wakes r WHERE r.caused_by=w.id AND r.pot_id=?2
               AND COALESCE(json_extract(r.details_json,'$.report'),0)))",
        params![wake_id, to],
        |r| r.get(0),
    )?)
}

/// A pot sends a message. In a group, mentions wake only members the DM rules
/// allow; a pot can never address everyone. The message inherits the root and
/// depth+1 of the wake the pot is handling; every message it causes does too.
/// Callers hold the Gateway database lock across the checks and writes.
#[cfg(test)]
pub fn post_pot(
    conn: &Connection,
    owner: &str,
    from: &str,
    target: Target,
    body: &str,
    mentions: Vec<String>,
    causal_root: Option<&str>,
) -> ApiResult<Posted> {
    save_pot_post(conn, owner, from, target, body, mentions, causal_root, None)
}

/// A file a pot hands over, fetched already.
pub struct PotFile {
    pub id: String,
    /// The pot wrote nothing: the body names the file.
    pub only: bool,
}

/// The message and its file are saved together.
fn post_pot_with(
    conn: &Connection,
    owner: &str,
    from: &str,
    target: Target,
    body: &str,
    mentions: Vec<String>,
    file: Option<&PotFile>,
) -> ApiResult<Posted> {
    crate::db::atomic(conn, |conn| {
        save_pot_post(conn, owner, from, target, body, mentions, None, file)
    })
}

#[allow(clippy::too_many_arguments)]
fn save_pot_post(
    conn: &Connection,
    owner: &str,
    from: &str,
    target: Target,
    body: &str,
    mentions: Vec<String>,
    causal_root: Option<&str>,
    file: Option<&PotFile>,
) -> ApiResult<Posted> {
    let handling = super::roots::handling(conn, owner, from)?;
    let root = causal_root
        .map(str::to_owned)
        .or_else(|| handling.root.clone());
    let depth = handling.depth + 1;
    let (thread, dm_recipient) = match target {
        Target::Pot(to) => {
            if to == from {
                return Err(invalid("A pot cannot message itself"));
            }
            effects::require(
                conn,
                owner,
                from,
                &Effect::Dm {
                    to,
                    root: root.as_deref(),
                },
            )?;
            (pot_dm(conn, owner, from, to)?, Some(to.to_owned()))
        }
        Target::Thread(id) => {
            let thread = get(conn, owner, id)?;
            if !thread.pots.iter().any(|p| p == from) {
                return Err(ApiError::new(
                    403,
                    "not_a_member",
                    "You are not in that thread",
                ));
            }
            let recipient = if thread.kind == "pot_dm" {
                let to = thread
                    .pots
                    .iter()
                    .find(|pot| pot.as_str() != from)
                    .ok_or_else(effects::dm_refused)?;
                effects::require(
                    conn,
                    owner,
                    from,
                    &Effect::Dm {
                        to,
                        root: root.as_deref(),
                    },
                )?;
                Some(to.clone())
            } else {
                effects::require(
                    conn,
                    owner,
                    from,
                    &Effect::Post {
                        thread_id: &thread.id,
                        group: thread.kind == "group",
                    },
                )?;
                None
            };
            (thread, recipient)
        }
    };
    if thread.kind != "group" && !mentions.is_empty() {
        return Err(invalid("Mentions are for groups"));
    }
    let author = Author::Pot(from);
    // The sender's trust when it sends (P42): the wakes this message causes
    // carry it.
    let (sender_trust, _) = super::trust::effective(conn, owner, from)?;
    let message = append(
        conn,
        &thread,
        &author,
        body,
        &mentions,
        false,
        root.as_deref(),
        None,
        Some(sender_trust),
    )?;
    // A message written while the pot handles a message of this very thread
    // belongs to that reply.
    let message = match &handling.wake_id {
        Some(wake_id) if handling.thread_id.as_deref() == Some(thread.id.as_str()) => {
            link_wake(conn, message, wake_id)?
        }
        _ => message,
    };
    let message = match file {
        None => message,
        Some(file) => {
            crate::chat_files::attach_of_pot(conn, owner, &thread.id, &message.id, &file.id)?;
            if file.only {
                conn.execute(
                    "UPDATE messages SET only_files=1 WHERE id=?1",
                    [&message.id],
                )?;
            }
            self::message(conn, &message.id)?
        }
    };
    // A message the user reads is progress; a pot DM is part of a possible
    // no-progress exchange and counts as a message.
    if let Some(root_id) = &root
        && matches!(thread.kind.as_str(), "direct" | "group")
        && let Err(error) = super::guard::progress(conn, root_id, from, "message")
    {
        crate::log::warn_event("loop_guard_failed", "loop guard progress failed")
            .code(error.code)
            .emit();
    }
    let preview: String = message
        .body
        .lines()
        .next()
        .unwrap_or_default()
        .chars()
        .take(160)
        .collect();
    let (kind, counterpart, text) = match (dm_recipient.as_deref(), thread.kind.as_str()) {
        (Some(to), _) => (
            Kind::Dm,
            Counterpart::Pot(to.to_owned()),
            Text::MessageToPot {
                name: pot_name(conn, to),
                preview,
            },
        ),
        (_, "group") => (
            Kind::GroupMessage,
            Counterpart::System,
            Text::MessageInGroup {
                group: thread.name.clone(),
                preview,
            },
        ),
        _ => (
            Kind::ForwardedToUser,
            Counterpart::User,
            Text::MessageToUser { preview },
        ),
    };
    activity::log(
        conn,
        owner,
        from,
        Entry::new(kind, text)
            .toward(counterpart)
            .refs(Refs {
                thread: Some(thread.id.clone()),
                message: Some(message.id.clone()),
                ..Refs::default()
            })
            .root(root.as_deref()),
    )?;
    let mut woken = Vec::new();
    let mut refused = Vec::new();
    for pot in addressees(&thread, &author, &mentions, false) {
        // In a group, only a mention wakes another pot, and only if allowed.
        if thread.kind == "group" {
            if mentions.is_empty() {
                continue;
            }
            let mention = Effect::Mention {
                to: &pot,
                thread_id: &thread.id,
                root: root.as_deref(),
            };
            match effects::decide(conn, owner, from, &mention)? {
                Decision::Allowed(_) => {}
                Decision::Refused(_) | Decision::AwaitingApproval(_) => continue,
            }
        }
        if thread.kind == "direct" {
            // A pot writing in its own direct thread notifies the user, wakes no one.
            continue;
        }
        let action = if thread.kind == "group" {
            "group_message"
        } else {
            "dm"
        };
        let purpose = super::guard::purpose(
            &format!("pot:{pot}"),
            action,
            &format!("root:{}", root.as_deref().unwrap_or("")),
        );
        // A message back to the pot whose work this one is doing reports on
        // it; it is not another turn of a loop.
        let report = thread.kind == "pot_dm"
            && match &handling.wake_id {
                Some(wake_id) => reports_to(conn, wake_id, &pot)?,
                None => false,
            };
        if let Some(root_id) = &root
            && thread.kind == "pot_dm"
            && !report
            && let Err(error) = super::guard::note_message(conn, root_id, from, &pot, &purpose)
        {
            crate::log::warn_event("loop_guard_failed", "loop guard message failed")
                .code(error.code)
                .emit();
        }
        let text = wake_text(conn, owner, &thread, &author, &message.body);
        let source = if thread.kind == "group" {
            Source::Group
        } else {
            Source::Dm
        };
        let wake = runtime::enqueue(
            conn,
            owner,
            &pot,
            NewWake {
                source,
                thread_id: Some(&thread.id),
                causal_root: root.as_deref(),
                depth,
                from_pot: Some(from),
                caused_by: handling.wake_id.as_deref(),
                purpose,
                content: &text,
                details: json!({ "threadId": thread.id, "messageId": message.id, "fromPot": from,
                    "report": report }),
                trust: sender_trust,
            },
        );
        match wake {
            Ok(_) => woken.push(pot),
            Err(error) if error.status == 409 => {
                let refused_pot = Refused {
                    pot_id: pot,
                    code: error.code.to_owned(),
                    reason: error.message.clone(),
                };
                activity::log(
                    conn,
                    owner,
                    from,
                    Entry::new(
                        Kind::LoopGuard,
                        Text::PotNotWoken {
                            name: pot_name(conn, &refused_pot.pot_id),
                            code: refused_pot.code.clone(),
                            reason: refused_pot.reason.clone(),
                        },
                    )
                    .toward(Counterpart::Pot(refused_pot.pot_id.clone()))
                    .refs(Refs {
                        thread: Some(thread.id.clone()),
                        message: Some(message.id.clone()),
                        root: root.clone(),
                        ..Refs::default()
                    })
                    .root(root.as_deref()),
                )?;
                refused.push(refused_pot);
            }
            Err(error) => return Err(error),
        }
    }
    if !refused.is_empty() {
        let lines: Vec<String> = refused
            .iter()
            .map(|refused| {
                format!(
                    "{} was not woken: {}",
                    pot_name(conn, &refused.pot_id),
                    refused.reason
                )
            })
            .collect();
        let pots: Vec<serde_json::Value> = refused
            .iter()
            .map(|refused| {
                json!({
                    "potId": refused.pot_id,
                    "name": pot_name(conn, &refused.pot_id),
                    "code": refused.code,
                    "reason": refused.reason,
                })
            })
            .collect();
        append(
            conn,
            &thread,
            &Author::System,
            &format!("Not everything here was woken.\n\n{}", lines.join("\n")),
            &[],
            false,
            root.as_deref(),
            Some(&Card::notice(
                "pots_not_woken",
                None,
                json!({ "pots": pots }),
            )),
            None,
        )?;
    }
    Ok(Posted {
        message,
        woken,
        refused,
    })
}

/// The last message the pot wrote to the user while it handled the settled wake
/// `wake_id`, with a tool: in the thread of the wake or in another the user
/// reads.
pub fn last_said(conn: &Connection, pot_id: &str, wake_id: &str) -> ApiResult<Option<Message>> {
    let began: Option<i64> = conn.query_row(
        "SELECT delivered_at FROM pot_wakes WHERE id=?1",
        [wake_id],
        |r| r.get(0),
    )?;
    let Some(began) = began else {
        return Ok(None);
    };
    // The newest first, and no further back than the round: the messages of a
    // pot have no index of their own.
    let mut newest = conn.prepare(
        "SELECT m.id,m.created_at,m.author_kind='pot' AND m.author_id=?1
           AND t.kind IN ('direct','group')
         FROM messages m CROSS JOIN threads t ON t.id=m.thread_id ORDER BY m.rowid DESC",
    )?;
    let mut rows = newest.query([pot_id])?;
    while let Some(row) = rows.next()? {
        if row.get::<_, i64>(1)? < began {
            break;
        }
        if row.get::<_, Option<bool>>(2)? == Some(true) {
            return Ok(Some(message(conn, &row.get::<_, String>(0)?)?));
        }
    }
    Ok(None)
}

/// The longest reason a failure notice quotes, in characters.
const FAILURE_REASON_MAX: usize = 400;

/// A wake whose run failed and left no answer tells the user so in the thread
/// it was for (the pot's direct thread when it had none, or that thread is
/// gone): a short Gateway notice with the reason. It wakes no one.
pub fn post_wake_failure(conn: &Connection, wake_id: &str) -> ApiResult<Option<Message>> {
    type Failed = (
        String,
        String,
        Option<String>,
        Option<String>,
        Option<String>,
    );
    let found: Option<Failed> = conn
        .query_row(
            "SELECT owner_user,pot_id,thread_id,reply,error
             FROM pot_wakes WHERE id=?1 AND state='settled'",
            [wake_id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
        )
        .optional()?;
    let Some((owner, pot, thread_id, reply, Some(reason))) = found else {
        return Ok(None);
    };
    if !reply.unwrap_or_default().trim().is_empty() || reason.trim().is_empty() {
        return Ok(None);
    }
    let thread = match thread_id.map(|id| get(conn, &owner, &id)) {
        Some(Ok(thread)) => thread,
        Some(Err(error)) if error.status != 404 => return Err(error),
        _ => direct(conn, &owner, &pot)?,
    };
    // A group the pot left gets no notice about it.
    if thread.kind == "group" && !is_group_member(conn, &thread.id, &pot)? {
        return Ok(None);
    }
    let reason = reason.trim();
    let shown: String = reason.chars().take(FAILURE_REASON_MAX).collect();
    let more = if shown.len() < reason.len() {
        "..."
    } else {
        ""
    };
    let name = pot_name(conn, &pot);
    let notice = Card::notice(
        "reply_failed",
        Some(&pot),
        json!({ "name": name, "reason": format!("{shown}{more}") }),
    );
    append(
        conn,
        &thread,
        &Author::System,
        &format!("{name} could not answer this message: {shown}{more}"),
        &[],
        false,
        None,
        Some(&notice),
        None,
    )
    .map(Some)
}

/// A reply the user stopped says so where the user wrote: one Gateway line,
/// never a partial answer. It wakes no one.
pub fn post_stop_notice(conn: &Connection, wake_id: &str) -> ApiResult<Option<Message>> {
    let found: Option<(String, String, Option<String>)> = conn
        .query_row(
            "SELECT owner_user,pot_id,thread_id FROM pot_wakes
             WHERE id=?1 AND stop_state='stopped'",
            [wake_id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()?;
    let Some((owner, pot, Some(thread_id))) = found else {
        return Ok(None);
    };
    let thread = match get(conn, &owner, &thread_id) {
        Ok(thread) => thread,
        Err(error) if error.status == 404 => return Ok(None),
        Err(error) => return Err(error),
    };
    let name = pot_name(conn, &pot);
    let notice = Card::notice("reply_stopped", Some(&pot), json!({ "name": name }));
    append(
        conn,
        &thread,
        &Author::System,
        &format!("You stopped {name}'s reply."),
        &[],
        false,
        None,
        Some(&notice),
        None,
    )
    .map(Some)
}

/// A settled wake's answer becomes the pot's message in the wake's thread.
/// Replies wake no one: a pot addresses others only by sending.
pub fn post_reply(conn: &Connection, wake_id: &str) -> ApiResult<Option<Message>> {
    type Settled = (
        String,
        String,
        Option<String>,
        Option<String>,
        Option<String>,
        Option<String>,
    );
    let found: Option<Settled> = conn
        .query_row(
            "SELECT owner_user,pot_id,thread_id,reply,causal_root,run_trust
             FROM pot_wakes WHERE id=?1 AND state='settled'",
            [wake_id],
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
        .optional()?;
    let Some((owner, pot, Some(thread_id), Some(reply), root, run_trust)) = found else {
        return Ok(None);
    };
    if reply.trim().is_empty() {
        return Ok(None);
    }
    // The thread may have been deleted while the pot worked.
    let thread = match get(conn, &owner, &thread_id) {
        Ok(thread) => thread,
        Err(error) if error.status == 404 => return Ok(None),
        Err(error) => return Err(error),
    };
    // A pot that left the group since its wake was queued posts nothing into
    // it; the reply stays on the wake and the pot's activity says so.
    if thread.kind == "group" && !is_group_member(conn, &thread_id, &pot)? {
        activity::log(
            conn,
            &owner,
            &pot,
            Entry::new(Kind::Refused, Text::ReplyNotPosted {})
                .toward(Counterpart::System)
                .refs(Refs {
                    thread: Some(thread_id.clone()),
                    ..Refs::default()
                }),
        )?;
        return Ok(None);
    }
    let full = reply.trim();
    let shown = full.floor_char_boundary(MAX_BODY);
    // The run's trust, lowered by anything its context admitted since.
    let sender_trust =
        super::trust::stored(run_trust).and(super::trust::context(conn, &pot)?.trust);
    let message = append(
        conn,
        &thread,
        &Author::Pot(&pot),
        &full[..shown],
        &[],
        false,
        root.as_deref(),
        None,
        Some(sender_trust),
    )?;
    let mut message = link_wake(conn, message, wake_id)?;
    // As a later read of the row says it (`cut_column`).
    message.cut = shown < full.len();
    // A reply the user reads is progress. A reply into a pot DM wakes nobody,
    // so it cannot keep a loop going.
    if let Some(root_id) = &root
        && matches!(thread.kind.as_str(), "direct" | "group")
        && let Err(error) = super::guard::progress(conn, root_id, &pot, "reply")
    {
        crate::log::warn_event("loop_guard_failed", "loop guard reply failed")
            .code(error.code)
            .emit();
    }
    Ok(Some(message))
}
