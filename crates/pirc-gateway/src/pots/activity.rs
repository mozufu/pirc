//! Pot activity (plans/pots.md, Activity and point of view): one row per thing a
//! pot did or that happened to it, written by the Gateway code that did it
//! through [`log`]. A row snapshots the pot's name and look (its creature or
//! solid colour, a picture as the default creature), so it still reads after
//! the pot is deleted; the owner's retention removes old rows.

use rusqlite::{Connection, OptionalExtension, params};
use serde::{Deserialize, Serialize};

use super::activity_text::Text;
use super::appearance::Appearance;
use crate::app::App;
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};

/// The longest summary kept; longer ones are cut at a character boundary.
pub const MAX_SUMMARY: usize = 400;

// Kinds are written as their steps land (plans/roadmap.md M4 steps 5–10).
#[allow(dead_code)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Created,
    Updated,
    Paused,
    Resumed,
    Archived,
    Restored,
    Deleted,
    Dm,
    GroupMessage,
    Assign,
    WorkOpened,
    WorkInstruction,
    FileRead,
    ThinkingAdjust,
    Fallback,
    AutonomyChanged,
    ReminderSet,
    Review,
    HandoverProposed,
    AwaitingConfirm,
    AwaitingApproval,
    ApprovalAnswered,
    ForwardedToUser,
    BudgetRequest,
    BudgetExhausted,
    LoopGuard,
    /// The Gateway refused an effect (plans/security.md, Step 2).
    Refused,
    /// The gate asked the user before an effect, or a grant or approval let
    /// one run (Step 3).
    EffectApproval,
    /// The user reset the pot's trust: a fresh context.
    TrustReset,
    /// The pot's context admitted outside content and became external.
    ContextExternal,
}

impl Kind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Created => "created",
            Self::Updated => "updated",
            Self::Paused => "paused",
            Self::Resumed => "resumed",
            Self::Archived => "archived",
            Self::Restored => "restored",
            Self::Deleted => "deleted",
            Self::Dm => "dm",
            Self::GroupMessage => "group_message",
            Self::Assign => "assign",
            Self::WorkOpened => "work_opened",
            Self::WorkInstruction => "work_instruction",
            Self::FileRead => "file_read",
            Self::ThinkingAdjust => "thinking_adjust",
            Self::Fallback => "fallback",
            Self::AutonomyChanged => "autonomy_changed",
            Self::ReminderSet => "reminder_set",
            Self::Review => "review",
            Self::HandoverProposed => "handover_proposed",
            Self::AwaitingConfirm => "awaiting_confirm",
            Self::AwaitingApproval => "awaiting_approval",
            Self::ApprovalAnswered => "approval_answered",
            Self::ForwardedToUser => "forwarded_to_user",
            Self::BudgetRequest => "budget_request",
            Self::BudgetExhausted => "budget_exhausted",
            Self::LoopGuard => "loop_guard",
            Self::Refused => "refused",
            Self::EffectApproval => "effect_approval",
            Self::TrustReset => "trust_reset",
            Self::ContextExternal => "context_external",
        }
    }
}

/// Who or what the pot acted toward.
#[allow(dead_code)] // Work sessions and workspaces arrive with M4 steps 6b and 9.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(tag = "kind", content = "id", rename_all = "snake_case")]
pub enum Counterpart {
    User,
    Pot(String),
    WorkSession(String),
    Workspace(String),
    System,
}

impl Counterpart {
    fn columns(&self) -> (&'static str, Option<&str>) {
        match self {
            Self::User => ("user", None),
            Self::Pot(id) => ("pot", Some(id)),
            Self::WorkSession(id) => ("work_session", Some(id)),
            Self::Workspace(id) => ("workspace", Some(id)),
            Self::System => ("system", None),
        }
    }
}

/// What an activity row points at; absent fields are left out.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Refs {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub thread: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub approval: Option<String>,
    /// An effect approval (`/api/effect-approvals/{id}`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub effect_approval: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub handover: Option<String>,
    /// A budget request id, or the key of a logged exhaustion window.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub budget: Option<String>,
    /// A causal root (`plans/pots.md`, Budgets and the causal root).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub root: Option<String>,
}

/// One activity to record.
#[derive(Clone, Debug)]
pub struct Entry {
    pub kind: Kind,
    pub counterpart: Option<Counterpart>,
    /// What it says: the English sentence and its words for the app.
    pub text: Text,
    pub refs: Refs,
    pub causal_root: Option<String>,
    /// The origin of the run it happened in, when known.
    pub origin: Option<super::trust::InputOrigin>,
    /// The effective trust it was decided at, when it was.
    pub trust: Option<super::trust::Trust>,
}

impl Entry {
    pub fn new(kind: Kind, text: Text) -> Self {
        Self {
            kind,
            counterpart: None,
            text,
            refs: Refs::default(),
            causal_root: None,
            origin: None,
            trust: None,
        }
    }

    pub fn provenance(
        mut self,
        origin: Option<super::trust::InputOrigin>,
        trust: Option<super::trust::Trust>,
    ) -> Self {
        self.origin = origin;
        self.trust = trust;
        self
    }

    pub fn toward(mut self, counterpart: Counterpart) -> Self {
        self.counterpart = Some(counterpart);
        self
    }

    pub fn refs(mut self, refs: Refs) -> Self {
        self.refs = refs;
        self
    }

    pub fn root(mut self, causal_root: Option<&str>) -> Self {
        self.causal_root = causal_root.map(str::to_owned);
        self
    }
}

fn clip(summary: &str) -> String {
    let summary = summary.trim();
    match summary.char_indices().nth(MAX_SUMMARY) {
        Some((cut, _)) => summary[..cut].to_owned(),
        None => summary.to_owned(),
    }
}

/// Record an activity of the owner's pot, inside the caller's transaction when
/// it has one. Returns the row's id. Callers that hold the app also call
/// [`App::activity_changed`] (or use [`App::log_activity`]).
pub fn log(conn: &Connection, owner: &str, pot_id: &str, entry: Entry) -> ApiResult<String> {
    let summary = clip(&entry.text.summary());
    if summary.is_empty() {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "An activity needs a summary",
        ));
    }
    let (counterpart_kind, counterpart_id) = match &entry.counterpart {
        Some(counterpart) => {
            let (kind, id) = counterpart.columns();
            (Some(kind), id)
        }
        None => (None, None),
    };
    let id = new_id("act");
    let inserted = conn.execute(
        &format!(
            "INSERT INTO pot_activity(id,owner_user,pot_id,pot_name,
           pot_avatar_kind,pot_avatar_swatch,pot_avatar_shape,pot_avatar_seed,pot_avatar_custom_color,at,kind,
           counterpart_kind,counterpart_id,summary,refs_json,causal_root,origin,trust,text_json)
         SELECT ?1,?2,p.id,p.name,{},?4,?5,?6,?7,?8,?9,?10,?11,?12,?13 FROM pots p WHERE p.id=?3 AND p.owner_user=?2",
            super::appearance::RETAINED_COLUMNS
        ),
        params![
            id,
            owner,
            pot_id,
            now_ms(),
            entry.kind.as_str(),
            counterpart_kind,
            counterpart_id,
            summary,
            serde_json::to_string(&entry.refs).expect("refs serialize"),
            entry.causal_root,
            entry.origin.map(super::trust::origin_str),
            entry.trust.map(super::trust::Trust::as_str),
            entry.text.words().map(|words| words.to_string()),
        ],
    )?;
    if inserted != 1 {
        return Err(ApiError::not_found("Pot not found"));
    }
    Ok(id)
}

impl App {
    /// [`log`], then tell the owner's clients (`activity=1`).
    #[allow(dead_code)] // For writers outside a store transaction (M4 steps 6b–10).
    pub fn log_activity(&self, owner: &str, pot_id: &str, entry: Entry) -> ApiResult<String> {
        let id = log(&self.db.lock(), owner, pot_id, entry)?;
        self.activity_changed(owner);
        Ok(id)
    }
}

/// The kind of an entry about no pot: an update of pirc. Only listed for a
/// client that asks ([`Query::include_updates`]).
pub const UPDATE_KIND: &str = "update";
/// The kind of an entry about the trash (`trash.rs`).
pub const DELETION_KIND: &str = "deletion";

/// One activity row as clients see it.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Activity {
    pub id: String,
    /// `None` once the pot is deleted; the name and the look remain.
    pub pot_id: Option<String>,
    pub pot_name: String,
    /// The pot's look when this happened: a creature or a solid colour (a
    /// picture is recorded as the default creature). Absent, as the colour
    /// is, for an entry about no pot.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pot_appearance: Option<Appearance>,
    /// `pot_appearance` as the 1 to 5 colour an older app reads
    /// ([`Appearance::legacy_color`]).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pot_avatar_color: Option<u8>,
    pub at: i64,
    pub kind: String,
    pub counterpart: Option<CounterpartView>,
    pub summary: String,
    /// The same as a key and its values (`{key, args}`), for the app's own
    /// language; absent for rows written before it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<serde_json::Value>,
    pub refs: Refs,
    pub causal_root: Option<String>,
    /// The origin of the run it happened in: `user`, `pot`, `event`, `self`,
    /// `system` or `unknown`; absent when not recorded.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub origin: Option<String>,
    /// `clean` or `external`: the trust it was decided at; absent when not
    /// recorded.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub trust: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct CounterpartView {
    pub kind: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
}

/// Filters for [`list`]; every field narrows the result.
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Query {
    pub pot_id: Option<String>,
    /// Comma-separated kinds.
    pub kind: Option<String>,
    /// Inclusive lower bound, epoch ms.
    pub since: Option<i64>,
    /// Exclusive upper bound, epoch ms.
    pub until: Option<i64>,
    /// The last id of the previous page.
    pub before: Option<String>,
    pub limit: Option<u32>,
    /// `1`: also the entries about updates of pirc. An app that does not ask
    /// gets only what pots did, which is all an older one can show.
    pub include_updates: Option<String>,
    /// `1`: also who deleted, brought back or finally removed something
    /// (`trash.rs`).
    pub include_deletions: Option<String>,
}

pub const PAGE: u32 = 50;
pub const MAX_PAGE: u32 = 200;

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Page {
    pub activity: Vec<Activity>,
    /// Pass as `before` for the next (older) page; absent on the last page.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_before: Option<String>,
}

const KINDS: &[&str] = &[
    "created",
    "updated",
    "paused",
    "resumed",
    "archived",
    "restored",
    "deleted",
    "dm",
    "group_message",
    "assign",
    "work_opened",
    "work_instruction",
    "file_read",
    "thinking_adjust",
    "fallback",
    "autonomy_changed",
    "reminder_set",
    "review",
    "handover_proposed",
    "awaiting_confirm",
    "awaiting_approval",
    "approval_answered",
    "forwarded_to_user",
    "budget_request",
    "budget_exhausted",
    "loop_guard",
    "refused",
    "effect_approval",
    "trust_reset",
    "context_external",
];

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

fn activity_row(r: &rusqlite::Row) -> rusqlite::Result<Activity> {
    let refs: String = r.get(8)?;
    let counterpart_kind: Option<String> = r.get(5)?;
    let look = Appearance {
        kind: r.get(12)?,
        swatch: r.get(13)?,
        custom_color: r.get(18)?,
        shape: r.get(14)?,
        seed: r.get(15)?,
        image: None,
    };
    Ok(Activity {
        id: r.get(0)?,
        pot_id: r.get(1)?,
        pot_name: r.get(2)?,
        pot_avatar_color: Some(look.legacy_color()),
        pot_appearance: Some(look),
        at: r.get(3)?,
        kind: r.get(4)?,
        counterpart: counterpart_kind.map(|kind| CounterpartView {
            kind,
            id: r.get(6).ok().flatten(),
        }),
        summary: r.get(7)?,
        text: r
            .get::<_, Option<String>>(16)?
            .and_then(|text| serde_json::from_str(&text).ok()),
        refs: serde_json::from_str(&refs).unwrap_or_default(),
        causal_root: r.get(9)?,
        origin: r.get(10)?,
        trust: r.get(11)?,
    })
}

/// The owner's activity, newest first: what pots did and, when asked, the
/// updates of pirc, merged by time.
pub fn list(conn: &Connection, owner: &str, query: &Query) -> ApiResult<Page> {
    let limit = query.limit.unwrap_or(PAGE);
    if !(1..=MAX_PAGE).contains(&limit) {
        return Err(invalid("limit is 1 to 200"));
    }
    let asked = |value: &Option<String>, name: &str| match value.as_deref() {
        None => Ok(false),
        Some("1") => Ok(true),
        Some(_) => Err(invalid(&format!("{name} is 1 or absent"))),
    };
    let include_updates = asked(&query.include_updates, "includeUpdates")?;
    let include_deletions = asked(&query.include_deletions, "includeDeletions")?;
    let kinds: Option<Vec<&str>> = query.kind.as_ref().map(|kinds| {
        kinds
            .split(',')
            .map(str::trim)
            .filter(|k| !k.is_empty())
            .collect()
    });
    let known = |k: &&str| {
        KINDS.contains(k)
            || (include_updates && *k == UPDATE_KIND)
            || (include_deletions && *k == DELETION_KIND)
    };
    if kinds.as_ref().is_some_and(|kinds| {
        kinds.is_empty() || kinds.len() > KINDS.len() + 2 || !kinds.iter().all(known)
    }) {
        return Err(invalid("Unknown activity kind"));
    }
    let cursor = query
        .before
        .as_deref()
        .map(|before| cursor(conn, owner, before, include_updates, include_deletions))
        .transpose()?;

    let mut rows = pot_rows(conn, owner, query, kinds.as_deref(), cursor, limit)?;
    // An update is about no pot, so a filter on one leaves it out.
    if include_updates
        && query.pot_id.is_none()
        && kinds
            .as_ref()
            .is_none_or(|kinds| kinds.contains(&UPDATE_KIND))
    {
        rows.extend(update_rows(conn, owner, query, cursor, limit)?);
    }
    if include_deletions
        && kinds
            .as_ref()
            .is_none_or(|kinds| kinds.contains(&DELETION_KIND))
    {
        rows.extend(deletion_rows(conn, owner, query, cursor, limit)?);
    }
    rows.sort_by_key(|(place, _)| std::cmp::Reverse(*place));
    let more = rows.len() > limit as usize;
    rows.truncate(limit as usize);
    let activity: Vec<Activity> = rows.into_iter().map(|(_, activity)| activity).collect();
    let next_before = activity.last().filter(|_| more).map(|a| a.id.clone());
    Ok(Page {
        activity,
        next_before,
    })
}

/// Where a row stands in the list, newest first: its time, then which of the
/// tables holds it, then its row.
type Place = (i64, Source, i64);

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Source {
    Pot,
    Update,
    Deletion,
}

fn cursor(
    conn: &Connection,
    owner: &str,
    id: &str,
    include_updates: bool,
    include_deletions: bool,
) -> ApiResult<Place> {
    let place = |table: &str| {
        conn.query_row(
            &format!("SELECT at,rowid FROM {table} WHERE id=?1 AND owner_user=?2"),
            params![id, owner],
            |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)),
        )
        .optional()
    };
    if let Some((at, rowid)) = place("pot_activity")? {
        return Ok((at, Source::Pot, rowid));
    }
    if include_updates && let Some((at, rowid)) = place("update_activity")? {
        return Ok((at, Source::Update, rowid));
    }
    if include_deletions && let Some((at, rowid)) = place("deletion_records")? {
        return Ok((at, Source::Deletion, rowid));
    }
    Err(invalid("Unknown page cursor"))
}

/// The conditions the tables share: the owner, the time range and the rows
/// after `cursor`.
fn narrowed(
    sql: &mut String,
    args: &mut Vec<rusqlite::types::Value>,
    source: Source,
    query: &Query,
    cursor: Option<Place>,
) {
    if let Some(since) = query.since {
        sql.push_str(" AND at>=?");
        args.push(since.into());
    }
    if let Some(until) = query.until {
        sql.push_str(" AND at<?");
        args.push(until.into());
    }
    if let Some((at, of, rowid)) = cursor {
        match source.cmp(&of) {
            // At the same time, the other table's rows are all still to come
            // or all already listed.
            std::cmp::Ordering::Less => {
                sql.push_str(" AND at<=?");
                args.push(at.into());
            }
            std::cmp::Ordering::Greater => {
                sql.push_str(" AND at<?");
                args.push(at.into());
            }
            std::cmp::Ordering::Equal => {
                sql.push_str(" AND (at<? OR (at=? AND rowid<?))");
                args.extend([at.into(), at.into(), rowid.into()]);
            }
        }
    }
}

fn pot_rows(
    conn: &Connection,
    owner: &str,
    query: &Query,
    kinds: Option<&[&str]>,
    cursor: Option<Place>,
    limit: u32,
) -> ApiResult<Vec<(Place, Activity)>> {
    let mut sql = String::from(
        "SELECT id,pot_id,pot_name,at,kind,counterpart_kind,counterpart_id,summary,refs_json,causal_root,origin,trust,
           pot_avatar_kind,pot_avatar_swatch,pot_avatar_shape,pot_avatar_seed,text_json,rowid,
           pot_avatar_custom_color
         FROM pot_activity WHERE owner_user=?",
    );
    let mut args: Vec<rusqlite::types::Value> = vec![owner.to_owned().into()];
    if let Some(pot) = &query.pot_id {
        sql.push_str(" AND pot_id=?");
        args.push(pot.clone().into());
    }
    if let Some(kinds) = kinds {
        sql.push_str(&format!(
            " AND kind IN ({})",
            vec!["?"; kinds.len()].join(",")
        ));
        args.extend(kinds.iter().map(|k| (*k).to_owned().into()));
    }
    narrowed(&mut sql, &mut args, Source::Pot, query, cursor);
    sql.push_str(" ORDER BY at DESC, rowid DESC LIMIT ?");
    args.push(i64::from(limit + 1).into());
    Ok(conn
        .prepare(&sql)?
        .query_map(rusqlite::params_from_iter(args), |r| {
            let activity = activity_row(r)?;
            Ok(((activity.at, Source::Pot, r.get(17)?), activity))
        })?
        .collect::<Result<_, _>>()?)
}

fn update_rows(
    conn: &Connection,
    owner: &str,
    query: &Query,
    cursor: Option<Place>,
    limit: u32,
) -> ApiResult<Vec<(Place, Activity)>> {
    let mut sql = String::from(
        "SELECT id,at,outcome,version,other_version,rowid FROM update_activity WHERE owner_user=?",
    );
    let mut args: Vec<rusqlite::types::Value> = vec![owner.to_owned().into()];
    narrowed(&mut sql, &mut args, Source::Update, query, cursor);
    sql.push_str(" ORDER BY at DESC, rowid DESC LIMIT ?");
    args.push(i64::from(limit + 1).into());
    Ok(conn
        .prepare(&sql)?
        .query_map(rusqlite::params_from_iter(args), |r| {
            let at = r.get(1)?;
            let text =
                crate::updates::activity::text(&r.get::<_, String>(2)?, r.get(3)?, r.get(4)?);
            let activity = Activity {
                id: r.get(0)?,
                pot_id: None,
                pot_name: String::new(),
                pot_appearance: None,
                pot_avatar_color: None,
                at,
                kind: UPDATE_KIND.to_owned(),
                counterpart: None,
                summary: text.summary(),
                text: text.words(),
                refs: Refs::default(),
                causal_root: None,
                origin: None,
                trust: None,
            };
            Ok(((at, Source::Update, r.get(5)?), activity))
        })?
        .collect::<Result<_, _>>()?)
}

fn deletion_rows(
    conn: &Connection,
    owner: &str,
    query: &Query,
    cursor: Option<Place>,
    limit: u32,
) -> ApiResult<Vec<(Place, Activity)>> {
    let mut sql = format!(
        "SELECT {} FROM deletion_records r WHERE owner_user=?",
        crate::trash::RECORD_COLUMNS
    );
    let mut args: Vec<rusqlite::types::Value> = vec![owner.to_owned().into()];
    if let Some(pot) = &query.pot_id {
        sql.push_str(" AND kind='pot' AND ref=?");
        args.push(pot.clone().into());
    }
    narrowed(&mut sql, &mut args, Source::Deletion, query, cursor);
    sql.push_str(" ORDER BY at DESC, rowid DESC LIMIT ?");
    args.push(i64::from(limit + 1).into());
    Ok(conn
        .prepare(&sql)?
        .query_map(rusqlite::params_from_iter(args), |r| {
            let record = crate::trash::listed(r)?;
            let activity = Activity {
                id: record.id,
                pot_id: record.pot_id,
                pot_name: String::new(),
                pot_appearance: None,
                pot_avatar_color: None,
                at: record.at,
                kind: DELETION_KIND.to_owned(),
                counterpart: None,
                summary: record.text.summary(),
                text: record.text.words(),
                refs: Refs::default(),
                causal_root: None,
                origin: None,
                trust: None,
            };
            Ok(((record.at, Source::Deletion, record.row), activity))
        })?
        .collect::<Result<_, _>>()?)
}

/// Remove rows older than each owner's retention (default 90 days).
pub fn sweep(conn: &Connection, now: i64) -> rusqlite::Result<usize> {
    let mut removed = crate::trash::sweep_records(conn, now)?;
    for table in ["pot_activity", "update_activity"] {
        removed += conn.execute(
            &format!(
                "DELETE FROM {table} WHERE at < ?1 - 86400000 * COALESCE(
                   (SELECT activity_retention_days FROM pot_settings s
                    WHERE s.owner_user={table}.owner_user), 90)"
            ),
            [now],
        )?;
    }
    Ok(removed)
}

/// Sweep retention hourly.
pub fn start(app: &crate::app::AppState) {
    let app = app.clone();
    crate::sweeps::spawn("pot retention", move || async move {
        let mut interval = tokio::time::interval(std::time::Duration::from_secs(3600));
        loop {
            interval.tick().await;
            if let Err(error) = sweep(&app.db.lock(), now_ms()) {
                crate::log::warn_event(
                    "pot_retention_failed",
                    format!("pot activity retention: {error}"),
                )
                .emit();
            }
            if let Err(error) = super::retire::sweep(&app.db.lock(), now_ms()) {
                crate::log::warn_event(
                    "pot_retention_failed",
                    format!("deleted pots' threads retention: {error}"),
                )
                .emit();
            }
            if let Err(error) =
                crate::usage::retention::sweep(&app.db.lock(), &app.config.timezone, now_ms())
            {
                crate::log::warn_event("usage_retention_failed", format!("old usage: {error}"))
                    .emit();
            }
            if let Err(error) = crate::images::sweep(&app.db.lock(), now_ms()) {
                crate::log::warn_event("pot_retention_failed", format!("unused pictures: {error}"))
                    .emit();
            }
        }
    });
}
