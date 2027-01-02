//! Pot budgets (plans/pots.md, Budgets and the causal root; plans/usage.md,
//! Budget admission).
//!
//! Money is capped per calendar month and tokens per calendar day, per pot and
//! owner-wide. A pot has no limit of its own for a unit the user turned off,
//! for both only once they confirmed it (`store.rs`); the owner-wide caps
//! apply either way. A pot's limit that cannot be read is an error, never no
//! limit. Admission holds an upper bound as a reservation in
//! `budget_reservations` before a model request runs, so two requests near a
//! cap cannot both pass. This module owns the windows, the sums the reservation
//! checks, exhaustion and a pot's budget requests to the user.

use super::activity_text::Text;
use chrono::{Datelike, Duration as ChronoDuration, NaiveDate, TimeZone};
use chrono_tz::Tz;
use rusqlite::{Connection, OptionalExtension, Row, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::runtime::{self, NewWake, Source};
use super::store::{self, PotState};
use super::threads;
use crate::app::AppState;
use crate::db::atomic;
use crate::error::{ApiError, ApiResult};
use crate::push::PushMessage;
use crate::util::{new_id, now_ms};

/// A request body or answer is bounded like its activity row.
const MAX_REASON: usize = 2000;

/// The current calendar windows, in epoch milliseconds.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Windows {
    pub day_start: i64,
    pub day_end: i64,
    pub month_start: i64,
    pub month_end: i64,
}

/// The first instant of `day` in `zone`; a skipped midnight starts at the
/// first valid instant after it.
fn start_of(zone: Tz, day: NaiveDate) -> i64 {
    let midnight = day.and_hms_opt(0, 0, 0).expect("midnight exists");
    zone.from_local_datetime(&midnight)
        .earliest()
        .or_else(|| {
            zone.from_local_datetime(&(midnight + ChronoDuration::hours(1)))
                .earliest()
        })
        .map_or(i64::MAX, |time| time.timestamp_millis())
}

/// The day and month `now` falls in, in the Gateway's zone.
pub fn windows(zone: &str, now: i64) -> Windows {
    let zone: Tz = zone.parse().unwrap_or(chrono_tz::UTC);
    let local = chrono::Utc
        .timestamp_millis_opt(now)
        .single()
        .unwrap_or_else(|| chrono::Utc.timestamp_millis_opt(0).unwrap())
        .with_timezone(&zone);
    let day = local.date_naive();
    let next_day = day.succ_opt().unwrap_or(day);
    let month = NaiveDate::from_ymd_opt(day.year(), day.month(), 1).unwrap_or(day);
    let next_month = if day.month() == 12 {
        NaiveDate::from_ymd_opt(day.year() + 1, 1, 1)
    } else {
        NaiveDate::from_ymd_opt(day.year(), day.month() + 1, 1)
    }
    .unwrap_or(month);
    Windows {
        day_start: start_of(zone, day),
        day_end: start_of(zone, next_day),
        month_start: start_of(zone, month),
        month_end: start_of(zone, next_month),
    }
}

/// Which cap a request would exceed.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Scope {
    Pot,
    Owner,
}

impl Scope {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Pot => "pot",
            Self::Owner => "owner",
        }
    }
}

/// Which unit of a cap a request would exceed.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Unit {
    Tokens,
    Money,
}

impl Unit {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Tokens => "tokens",
            Self::Money => "money",
        }
    }
}

/// A cap that leaves no room for another request.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Exhaustion {
    pub scope: Scope,
    pub unit: Unit,
}

/// The owner's caps for one pot, for one pair of windows.
pub struct Caps {
    /// `None`: the pot has no limit for this unit. Otherwise the pot's
    /// standing cap, plus what the user approved for this window.
    pub pot_money: Option<i64>,
    pub pot_tokens: Option<i64>,
    pub owner_money: i64,
    pub owner_tokens: i64,
    pub count_subscription_money: bool,
}

/// What the user approved for `pot_id` in a window: the approved requests
/// of that window, answered within `[from, to)`. An approval adds to the
/// pot's standing cap for the window it was answered in and for no other;
/// the standing cap itself is only what the user saves.
fn approved_extra(
    conn: &Connection,
    pot_id: &str,
    window: Window,
    from: i64,
    to: i64,
) -> ApiResult<i64> {
    let column = match window {
        Window::Month => "approved_amount_micros",
        Window::Day => "approved_tokens",
    };
    Ok(conn.query_row(
        &format!(
            "SELECT COALESCE(SUM({column}),0) FROM budget_requests
             WHERE pot_id=?1 AND window=?2 AND state IN ('approved','approved_amount')
               AND answered_at>=?3 AND answered_at<?4"
        ),
        params![pot_id, window, from, to],
        |r| r.get(0),
    )?)
}

/// The caps in force for `pot_id` in `windows`.
pub fn caps(conn: &Connection, owner: &str, pot_id: &str, windows: &Windows) -> ApiResult<Caps> {
    let pot = store::read(conn, owner, pot_id)?;
    let settings = store::settings(conn, owner)?;
    let extra_money = approved_extra(
        conn,
        pot_id,
        Window::Month,
        windows.month_start,
        windows.month_end,
    )?;
    let extra_tokens = approved_extra(
        conn,
        pot_id,
        Window::Day,
        windows.day_start,
        windows.day_end,
    )?;
    Ok(Caps {
        pot_money: pot
            .input
            .permissions
            .budget_money_month_micros
            .map(|v| (v as i64).saturating_add(extra_money)),
        pot_tokens: pot
            .input
            .permissions
            .budget_tokens_day
            .map(|v| (v as i64).saturating_add(extra_tokens)),
        owner_money: settings.cap_money_month_micros as i64,
        owner_tokens: settings.cap_tokens_day as i64,
        count_subscription_money: settings.count_subscription_money,
    })
}

/// Money charged in `[from, to)`: billed API cost, plus the API-equivalent
/// estimate for subscriptions only when the owner enabled that accounting.
pub fn money_used(
    conn: &Connection,
    owner: &str,
    pot: Option<&str>,
    from: i64,
    to: i64,
    count_subscription_money: bool,
) -> rusqlite::Result<i64> {
    let sql = "SELECT COALESCE(SUM(CASE
                 WHEN auth_kind='api_key' THEN COALESCE(cost_micros,0)
                 WHEN auth_kind='subscription' AND ?4 THEN COALESCE(api_equiv_micros,0)
                 ELSE 0 END),0)
               FROM usage_events
               WHERE owner_user=?1 AND actor_kind='pot' AND at>=?2 AND at<?3";
    match pot {
        Some(pot) => conn.query_row(
            &format!("{sql} AND actor_id=?5"),
            params![owner, from, to, count_subscription_money, pot],
            |r| r.get(0),
        ),
        None => conn.query_row(
            sql,
            params![owner, from, to, count_subscription_money],
            |r| r.get(0),
        ),
    }
}

/// Every token an actor used in `[from, to)`, however it was paid for.
pub fn tokens_used(
    conn: &Connection,
    owner: &str,
    pot: Option<&str>,
    from: i64,
    to: i64,
) -> rusqlite::Result<i64> {
    let sql =
        "SELECT COALESCE(SUM(input_tokens+output_tokens+cache_read_tokens+cache_write_tokens),0)
               FROM usage_events
               WHERE owner_user=?1 AND actor_kind='pot' AND at>=?2 AND at<?3";
    match pot {
        Some(pot) => conn.query_row(
            &format!("{sql} AND actor_id=?4"),
            params![owner, from, to, pot],
            |r| r.get(0),
        ),
        None => conn.query_row(sql, params![owner, from, to], |r| r.get(0)),
    }
}

/// Money still held or charged without a usage row, for one window.
pub fn money_reserved(
    conn: &Connection,
    owner: &str,
    pot: Option<&str>,
    month_start: i64,
) -> rusqlite::Result<i64> {
    let sql = "SELECT COALESCE(SUM(CASE WHEN state='charged'
                   THEN COALESCE(actual_money_micros,money_micros) ELSE money_micros END),0)
               FROM budget_reservations
               WHERE owner_user=?1 AND month_start=?2 AND state IN ('held','charged')";
    match pot {
        Some(pot) => conn.query_row(
            &format!("{sql} AND pot_id=?3"),
            params![owner, month_start, pot],
            |r| r.get(0),
        ),
        None => conn.query_row(sql, params![owner, month_start], |r| r.get(0)),
    }
}

/// Tokens still held or charged without a usage row, for one window.
pub fn tokens_reserved(
    conn: &Connection,
    owner: &str,
    pot: Option<&str>,
    day_start: i64,
) -> rusqlite::Result<i64> {
    let sql = "SELECT COALESCE(SUM(CASE WHEN state='charged'
                   THEN COALESCE(actual_tokens,tokens) ELSE tokens END),0)
               FROM budget_reservations
               WHERE owner_user=?1 AND day_start=?2 AND state IN ('held','charged')";
    match pot {
        Some(pot) => conn.query_row(
            &format!("{sql} AND pot_id=?3"),
            params![owner, day_start, pot],
            |r| r.get(0),
        ),
        None => conn.query_row(sql, params![owner, day_start], |r| r.get(0)),
    }
}

/// The first cap `used + reserved` has reached for this pot or its owner.
/// A pot's zero cap is exhausted from the start; a cap the user turned off
/// (`None`) is never reached.
pub fn exhaustion(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    windows: &Windows,
) -> ApiResult<Option<Exhaustion>> {
    used_up(conn, owner, pot_id, windows, true)
}

/// [`exhaustion`], looking at the money caps only when `money` is asked for.
fn used_up(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    windows: &Windows,
    money: bool,
) -> ApiResult<Option<Exhaustion>> {
    let caps = caps(conn, owner, pot_id, windows)?;
    let pot_money = money_used(
        conn,
        owner,
        Some(pot_id),
        windows.month_start,
        windows.month_end,
        caps.count_subscription_money,
    )? + money_reserved(conn, owner, Some(pot_id), windows.month_start)?;
    if money && caps.pot_money.is_some_and(|cap| pot_money >= cap) {
        return Ok(Some(Exhaustion {
            scope: Scope::Pot,
            unit: Unit::Money,
        }));
    }
    let pot_tokens = tokens_used(
        conn,
        owner,
        Some(pot_id),
        windows.day_start,
        windows.day_end,
    )? + tokens_reserved(conn, owner, Some(pot_id), windows.day_start)?;
    if caps.pot_tokens.is_some_and(|cap| pot_tokens >= cap) {
        return Ok(Some(Exhaustion {
            scope: Scope::Pot,
            unit: Unit::Tokens,
        }));
    }
    // An owner-wide cap of zero means the owner set none; per-pot caps always
    // apply (a pot's zero budget means it may not spend).
    if money && caps.owner_money > 0 {
        let owner_money = money_used(
            conn,
            owner,
            None,
            windows.month_start,
            windows.month_end,
            caps.count_subscription_money,
        )? + money_reserved(conn, owner, None, windows.month_start)?;
        if owner_money >= caps.owner_money {
            return Ok(Some(Exhaustion {
                scope: Scope::Owner,
                unit: Unit::Money,
            }));
        }
    }
    if caps.owner_tokens > 0 {
        let owner_tokens = tokens_used(conn, owner, None, windows.day_start, windows.day_end)?
            + tokens_reserved(conn, owner, None, windows.day_start)?;
        if owner_tokens >= caps.owner_tokens {
            return Ok(Some(Exhaustion {
                scope: Scope::Owner,
                unit: Unit::Tokens,
            }));
        }
    }
    Ok(None)
}

/// Which limit has no room and what it has left, as the chat says it. The
/// app shows this sentence in the user's language (`known_text.dart`).
pub fn limit_sentence(exhaustion: Exhaustion, left: i64) -> String {
    let who = match exhaustion.scope {
        Scope::Pot => "This pot's",
        Scope::Owner => "The account's",
    };
    let (limit, left) = match exhaustion.unit {
        Unit::Money => (
            "monthly money limit",
            format!("US${}.{:02}", left / 1_000_000, left % 1_000_000 / 10_000),
        ),
        Unit::Tokens => ("daily token limit", format!("{left} tokens")),
    };
    format!("{who} {limit} has {left} left, too little for the next request.")
}

/// What [`note_exhausted`] recorded: whether this call was the first notice
/// for the cap and window, and the owner's push for a pot's own cap.
#[derive(Debug, Default)]
pub struct ExhaustionNotice {
    pub recorded: bool,
    pub push: Option<PushMessage>,
}

/// Record an exhaustion once per cap and window, not once per wake. The
/// dedup lookup, activity row and direct-thread notice share one transaction:
/// a failed notice leaves the cap retryable instead of committing its key.
pub fn note_exhausted(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    exhaustion: Exhaustion,
    left: i64,
    window_start: i64,
) -> ApiResult<ExhaustionNotice> {
    let key = format!(
        "{}:{}:{}",
        exhaustion.scope.as_str(),
        exhaustion.unit.as_str(),
        window_start
    );
    atomic(conn, |conn| {
        let seen: Option<i64> = conn
            .query_row(
                "SELECT 1 FROM pot_activity
                 WHERE owner_user=?1 AND pot_id=?2 AND kind='budget_exhausted'
                   AND json_extract(refs_json,'$.budget')=?3 LIMIT 1",
                params![owner, pot_id, key],
                |r| r.get(0),
            )
            .optional()?;
        if seen.is_some() {
            return Ok(ExhaustionNotice::default());
        }
        activity::log(
            conn,
            owner,
            pot_id,
            Entry::new(
                Kind::BudgetExhausted,
                Text::BudgetUsed {
                    scope: exhaustion.scope.as_str().to_owned(),
                    unit: exhaustion.unit.as_str().to_owned(),
                },
            )
            .toward(Counterpart::User)
            .refs(Refs {
                budget: Some(key.clone()),
                ..Refs::default()
            }),
        )?;
        // A notice in the pot's own thread, so the user sees it where the pot is.
        let message = super::threads::post_system(
            conn,
            owner,
            pot_id,
            &format!(
                "{} Messages wait meanwhile: raise the limit, choose another model, or take them back.",
                limit_sentence(exhaustion, left)
            ),
        )?;
        // Only the pot's own caps are news to the owner here. Owner-wide caps
        // keep their existing policy and do not push from this notice.
        let push = (exhaustion.scope == Scope::Pot)
            .then(|| super::notify::budget_exhausted(conn, pot_id, &message.thread_id, &key));
        Ok(ExhaustionNotice {
            recorded: true,
            push,
        })
    })
}

/// How full a pot's limits are, for its next run's prompt: the units at or
/// past 80 % of their cap, and those half used whose rest does not cover two
/// requests like the pot's last one. With large requests the rest stops
/// covering one before 80 % is reached.
pub fn nearly_exhausted(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    windows: &Windows,
) -> ApiResult<Vec<Value>> {
    let caps = caps(conn, owner, pot_id, windows)?;
    let (money_used, tokens_used) = used(conn, owner, Some(pot_id), windows)?;
    let money_reserved = money_reserved(conn, owner, Some(pot_id), windows.month_start)?;
    let tokens_reserved = tokens_reserved(conn, owner, Some(pot_id), windows.day_start)?;
    let (last_money, last_tokens): (i64, i64) = conn
        .query_row(
            "SELECT money_micros,tokens FROM budget_reservations
             WHERE owner_user=?1 AND pot_id=?2 ORDER BY created_at DESC, rowid DESC LIMIT 1",
            params![owner, pot_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?
        .unwrap_or_default();
    let mut out = Vec::new();
    for (unit, window, cap, spent, request) in [
        (
            "money",
            "month",
            caps.pot_money,
            money_used.saturating_add(money_reserved),
            last_money,
        ),
        (
            "tokens",
            "day",
            caps.pot_tokens,
            tokens_used.saturating_add(tokens_reserved),
            last_tokens,
        ),
    ] {
        let Some(cap) = cap.filter(|cap| *cap > 0) else {
            continue;
        };
        let percent = spent.saturating_mul(100) / cap;
        if percent >= 80 || (percent >= 50 && cap - spent < request.saturating_mul(2)) {
            out.push(serde_json::json!({
                "unit": unit, "percent": percent.min(100), "window": window,
            }));
        }
    }
    Ok(out)
}

/// The daily token limit a pot gets when only a money limit would hold a
/// model whose price is not known.
const UNPRICED_TOKENS_DAY: i64 = 5_000_000;
const UNPRICED_OPENING: &str = "No price is known for this model";

/// A money limit cannot stop a model without a price. A pot that has only one
/// gets the default daily token limit and is told, once; a user who removes
/// that limit again keeps it removed. Whether the notice was posted.
pub fn limit_unpriced(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    windows: &Windows,
) -> ApiResult<bool> {
    let caps = caps(conn, owner, pot_id, windows)?;
    if caps.pot_money.is_none() || caps.pot_tokens.is_some() {
        return Ok(false);
    }
    atomic(conn, |conn| {
        let thread = super::threads::direct(conn, owner, pot_id)?;
        let told: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM messages WHERE thread_id=?1 AND author_kind='system'
               AND substr(body,1,?2)=?3)",
            params![thread.id, UNPRICED_OPENING.len() as i64, UNPRICED_OPENING],
            |r| r.get(0),
        )?;
        if told {
            return Ok(false);
        }
        conn.execute(
            "UPDATE pot_permissions SET budget_tokens_day=?2 WHERE pot_id=?1",
            params![pot_id, UNPRICED_TOKENS_DAY],
        )?;
        conn.execute(
            "UPDATE pots SET revision=revision+1,updated_at=?3 WHERE id=?1 AND owner_user=?2",
            params![pot_id, owner, now_ms()],
        )?;
        super::threads::post_system(
            conn,
            owner,
            pot_id,
            &format!(
                "{UNPRICED_OPENING}, so the money limit cannot count it. A daily limit of \
                 {UNPRICED_TOKENS_DAY} tokens was set; change it in this pot's settings."
            ),
        )?;
        Ok(true)
    })
}

/// Tell the user, once per limit and window, that a pot's limit is nearly
/// used up: a notice in its chat and one push.
pub fn note_nearly(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    windows: &Windows,
) -> ApiResult<ExhaustionNotice> {
    let near = nearly_exhausted(conn, owner, pot_id, windows)?;
    if near.is_empty() {
        return Ok(ExhaustionNotice::default());
    }
    let status = status(conn, owner, pot_id, *windows)?;
    atomic(conn, |conn| {
        let mut notice = ExhaustionNotice::default();
        for found in &near {
            let (limit, start, left) = if found["unit"] == "money" {
                let left = status["money"]["remainingMicros"].as_i64().unwrap_or(0);
                (
                    "monthly money limit",
                    windows.month_start,
                    format!("US${}.{:02}", left / 1_000_000, left % 1_000_000 / 10_000),
                )
            } else {
                let left = status["tokens"]["remaining"].as_i64().unwrap_or(0);
                (
                    "daily token limit",
                    windows.day_start,
                    format!("{left} tokens"),
                )
            };
            let opening = format!("This pot's {limit} is nearly used up");
            let thread = super::threads::direct(conn, owner, pot_id)?;
            let told: bool = conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM messages WHERE thread_id=?1 AND author_kind='system'
                   AND created_at>=?2 AND substr(body,1,?3)=?4)",
                params![thread.id, start, opening.len() as i64, opening],
                |r| r.get(0),
            )?;
            if told {
                continue;
            }
            let message = super::threads::post_system(
                conn,
                owner,
                pot_id,
                &format!("{opening}: {left} left."),
            )?;
            notice.recorded = true;
            notice.push = Some(super::notify::budget_nearly(
                conn,
                pot_id,
                &message.thread_id,
                &format!("{limit}:{start}"),
            ));
        }
        Ok(notice)
    })
}

/// The used-up cap that keeps a pot's model wakes queued. A model that costs
/// no money (`free`) is not held by a money cap.
pub fn blocking(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    zone: &str,
    free: bool,
) -> ApiResult<Option<Exhaustion>> {
    let windows = windows(zone, now_ms());
    // A free model only waits for tokens.
    let Some(exhaustion) = used_up(conn, owner, pot_id, &windows, !free)? else {
        return Ok(None);
    };
    // Owner-wide exhaustion follows `on_exhausted`: `pause_all` stops every
    // pot's wakes; `ask` lets a wake run, be refused by admission and tell the
    // user, instead of silently queueing forever.
    if exhaustion.scope == Scope::Owner && store::settings(conn, owner)?.on_exhausted != "pause_all"
    {
        return Ok(None);
    }
    Ok(Some(exhaustion))
}

/// Record that a pot's wakes wait for `exhaustion`, once per cap and window,
/// and return the notice so the caller can push after it releases the lock.
pub fn note_blocked(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    zone: &str,
    exhaustion: Exhaustion,
    left: i64,
) -> ApiResult<ExhaustionNotice> {
    let windows = windows(zone, now_ms());
    let start = if exhaustion.unit == Unit::Money {
        windows.month_start
    } else {
        windows.day_start
    };
    note_exhausted(conn, owner, pot_id, exhaustion, left, start)
}

fn used(
    conn: &Connection,
    owner: &str,
    pot: Option<&str>,
    windows: &Windows,
) -> ApiResult<(i64, i64)> {
    let count = store::settings(conn, owner)?.count_subscription_money;
    Ok((
        money_used(
            conn,
            owner,
            pot,
            windows.month_start,
            windows.month_end,
            count,
        )?,
        tokens_used(conn, owner, pot, windows.day_start, windows.day_end)?,
    ))
}

pub(super) fn remaining(cap: Option<i64>, used: i64, reserved: i64) -> Option<i64> {
    cap.map(|cap| cap.saturating_sub(used).saturating_sub(reserved).max(0))
}

/// `pot.budget.status`: the pot's remaining money and tokens for the current
/// windows, its reservations, and the owner-wide remainder.
pub fn status(conn: &Connection, owner: &str, pot_id: &str, windows: Windows) -> ApiResult<Value> {
    let caps = caps(conn, owner, pot_id, &windows)?;
    let (pot_money_used, pot_tokens_used) = used(conn, owner, Some(pot_id), &windows)?;
    let pot_money_reserved = money_reserved(conn, owner, Some(pot_id), windows.month_start)?;
    let pot_tokens_reserved = tokens_reserved(conn, owner, Some(pot_id), windows.day_start)?;
    let (owner_money_used, owner_tokens_used) = used(conn, owner, None, &windows)?;
    let owner_money_reserved = money_reserved(conn, owner, None, windows.month_start)?;
    let owner_tokens_reserved = tokens_reserved(conn, owner, None, windows.day_start)?;
    Ok(json!({
        "money": {
            "capMicros": caps.pot_money,
            "usedMicros": pot_money_used,
            "reservedMicros": pot_money_reserved,
            "remainingMicros": remaining(caps.pot_money, pot_money_used, pot_money_reserved),
        },
        "tokens": {
            "cap": caps.pot_tokens,
            "used": pot_tokens_used,
            "reserved": pot_tokens_reserved,
            "remaining": remaining(caps.pot_tokens, pot_tokens_used, pot_tokens_reserved),
        },
        "owner": {
            "money": {
                "capMicros": caps.owner_money,
                "usedMicros": owner_money_used,
                "reservedMicros": owner_money_reserved,
                "remainingMicros": remaining((caps.owner_money > 0).then_some(caps.owner_money), owner_money_used, owner_money_reserved),
                "unlimited": caps.owner_money == 0,
            },
            "tokens": {
                "cap": caps.owner_tokens,
                "used": owner_tokens_used,
                "reserved": owner_tokens_reserved,
                "remaining": remaining((caps.owner_tokens > 0).then_some(caps.owner_tokens), owner_tokens_used, owner_tokens_reserved),
                "unlimited": caps.owner_tokens == 0,
            },
            "countSubscriptionMoney": caps.count_subscription_money,
        },
        "windows": {
            "monthStart": windows.month_start,
            "monthEnd": windows.month_end,
            "dayStart": windows.day_start,
            "dayEnd": windows.day_end,
        },
    }))
}

/// The window a budget request asks for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Window {
    Month,
    Day,
}

impl Window {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Month => "month",
            Self::Day => "day",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "month" => Some(Self::Month),
            "day" => Some(Self::Day),
            _ => None,
        }
    }
}
crate::db::sql_text_enum!(Window);

/// What a pot asks for: money for the current month or tokens for today.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RequestInput {
    #[serde(default)]
    pub amount_micros: Option<u64>,
    #[serde(default)]
    pub tokens: Option<u64>,
    pub window: Window,
    #[serde(default)]
    pub reason: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RequestState {
    Pending,
    Approved,
    ApprovedAmount,
    Denied,
}

impl RequestState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Pending => "pending",
            Self::Approved => "approved",
            Self::ApprovedAmount => "approved_amount",
            Self::Denied => "denied",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "pending" => Some(Self::Pending),
            "approved" => Some(Self::Approved),
            "approved_amount" => Some(Self::ApprovedAmount),
            "denied" => Some(Self::Denied),
            _ => None,
        }
    }
}
crate::db::sql_text_enum!(RequestState);

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BudgetRequest {
    pub id: String,
    pub pot_id: String,
    pub window: Window,
    pub amount_micros: Option<u64>,
    pub tokens: Option<u64>,
    pub reason: String,
    pub state: RequestState,
    pub approved_amount_micros: Option<u64>,
    pub approved_tokens: Option<u64>,
    pub created_at: i64,
    pub answered_at: Option<i64>,
    /// The trust of the asking pot's context when it asked. The card is the
    /// approval for this request (P42); an external context is shown on it.
    pub context_trust: super::trust::Trust,
}

const SELECT: &str = "SELECT id,pot_id,window,amount_micros,tokens,reason,state,
  approved_amount_micros,approved_tokens,created_at,answered_at,context_trust FROM budget_requests";

fn row(row: &Row) -> rusqlite::Result<BudgetRequest> {
    Ok(BudgetRequest {
        id: row.get(0)?,
        pot_id: row.get(1)?,
        window: row.get(2)?,
        amount_micros: row.get::<_, Option<i64>>(3)?.map(|v| v as u64),
        tokens: row.get::<_, Option<i64>>(4)?.map(|v| v as u64),
        reason: row.get(5)?,
        state: row.get(6)?,
        approved_amount_micros: row.get::<_, Option<i64>>(7)?.map(|v| v as u64),
        approved_tokens: row.get::<_, Option<i64>>(8)?.map(|v| v as u64),
        created_at: row.get(9)?,
        answered_at: row.get(10)?,
        context_trust: super::trust::stored(row.get(11)?),
    })
}

fn not_found() -> ApiError {
    ApiError::not_found("Budget request not found")
}

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

fn find(conn: &Connection, owner: &str, id: &str) -> ApiResult<Option<BudgetRequest>> {
    Ok(conn
        .query_row(
            &format!("{SELECT} WHERE id=?1 AND owner_user=?2"),
            params![id, owner],
            row,
        )
        .optional()?)
}

pub fn read(conn: &Connection, owner: &str, id: &str) -> ApiResult<BudgetRequest> {
    find(conn, owner, id)?.ok_or_else(not_found)
}

/// The owner's requests, newest first, optionally only one state.
/// A pot in the trash asks for nothing.
const NOT_IN_TRASH: &str = "pot_id NOT IN (SELECT ref FROM trash WHERE kind='pot')";

pub fn list(
    conn: &Connection,
    owner: &str,
    state: Option<RequestState>,
) -> ApiResult<Vec<BudgetRequest>> {
    let query = match state {
        Some(_) => {
            format!(
                "{SELECT} WHERE owner_user=?1 AND state=?2 AND {NOT_IN_TRASH} ORDER BY created_at DESC,rowid DESC"
            )
        }
        None => format!(
            "{SELECT} WHERE owner_user=?1 AND {NOT_IN_TRASH} ORDER BY created_at DESC,rowid DESC"
        ),
    };
    let mut statement = conn.prepare(&query)?;
    let requests = match state {
        Some(state) => statement
            .query_map(params![owner, state], row)?
            .collect::<Result<_, _>>()?,
        None => statement
            .query_map([owner], row)?
            .collect::<Result<_, _>>()?,
    };
    Ok(requests)
}

fn money(value: u64, field: &str) -> ApiResult<i64> {
    i64::try_from(value).map_err(|_| invalid(&format!("{field} is too large")))
}

impl RequestInput {
    fn normalize(self) -> ApiResult<Self> {
        let reason = self.reason.trim();
        if reason.chars().count() > MAX_REASON {
            return Err(invalid("reason must be at most 2000 characters"));
        }
        let (amount_micros, tokens) = match (self.amount_micros, self.tokens) {
            (Some(amount), None) if self.window == Window::Month && amount > 0 => {
                (Some(money(amount, "amountMicros")? as u64), None)
            }
            (None, Some(tokens)) if self.window == Window::Day && tokens > 0 => {
                (None, Some(money(tokens, "tokens")? as u64))
            }
            (Some(_), None) => {
                return Err(invalid("A month request asks in amountMicros"));
            }
            (None, Some(_)) => return Err(invalid("A day request asks in tokens")),
            _ => return Err(invalid("Give exactly one of amountMicros or tokens")),
        };
        Ok(Self {
            amount_micros,
            tokens,
            window: self.window,
            reason: reason.to_owned(),
        })
    }

    /// The activity row of the ask.
    fn asked(&self) -> Text {
        match (self.amount_micros, self.tokens) {
            (Some(micros), _) => Text::BudgetAskedMoney { micros },
            (_, Some(tokens)) => Text::BudgetAskedTokens { tokens },
            _ => unreachable!("normalize requires one amount"),
        }
    }

    fn describe(&self) -> String {
        match (self.amount_micros, self.tokens) {
            (Some(amount), _) => format!("{amount} more micro-dollars this month"),
            (_, Some(tokens)) => format!("{tokens} more tokens today"),
            _ => unreachable!("normalize requires one amount"),
        }
    }
}

/// Whether the user wrote to the pot's direct thread after `since`.
fn user_wrote_since(conn: &Connection, owner: &str, pot_id: &str, since: i64) -> ApiResult<bool> {
    Ok(conn
        .query_row(
            "SELECT 1 FROM messages m JOIN threads t ON t.id=m.thread_id
             WHERE t.owner_user=?1 AND t.kind='direct' AND t.pot_a=?2
               AND m.author_kind='user' AND m.created_at>?3 LIMIT 1",
            params![owner, pot_id, since - 1],
            |r| r.get::<_, i64>(0),
        )
        .optional()?
        .is_some())
}

/// A pot asks the user for more budget. One request may be open per pot, and a
/// denial blocks that window until the user writes in the pot's direct thread.
pub fn request(
    conn: &mut Connection,
    owner: &str,
    pot_id: &str,
    input: RequestInput,
) -> ApiResult<BudgetRequest> {
    let pot = store::read(conn, owner, pot_id)?;
    if pot.state == PotState::Archived {
        return Err(ApiError::new(
            409,
            "pot_archived",
            "Restore the pot before asking for budget",
        ));
    }
    let input = input.normalize()?;
    // An approval raises the pot's own cap, so for a limit that is off there
    // is nothing the user could approve.
    let permissions = &pot.input.permissions;
    let off = match input.window {
        Window::Month if permissions.budget_money_month_micros.is_none() => Some("money"),
        Window::Day if permissions.budget_tokens_day.is_none() => Some("token"),
        _ => None,
    };
    if let Some(unit) = off {
        return Err(ApiError::new(
            409,
            "budget_unlimited",
            format!(
                "This pot has no {unit} limit of its own, so there is no {unit} budget to ask \
                 for; only the user changes the owner-wide caps"
            ),
        ));
    }
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let open: Option<String> = tx
        .query_row(
            "SELECT id FROM budget_requests WHERE pot_id=?1 AND state='pending'",
            [pot_id],
            |r| r.get(0),
        )
        .optional()?;
    if open.is_some() {
        return Err(ApiError::new(
            409,
            "budget_request_open",
            "This pot already has an open budget request",
        ));
    }
    let denied: Option<i64> = tx
        .query_row(
            "SELECT answered_at FROM budget_requests
             WHERE pot_id=?1 AND window=?2 AND state='denied' AND answered_at IS NOT NULL
             ORDER BY answered_at DESC LIMIT 1",
            params![pot_id, input.window],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(denied_at) = denied
        && !user_wrote_since(&tx, owner, pot_id, denied_at)?
    {
        return Err(ApiError::new(
            409,
            "budget_request_denied",
            "The user denied this window; wait for a new message from them before asking again",
        ));
    }
    let id = new_id("budget");
    let handling = super::roots::handling(&tx, owner, pot_id)?;
    let (context_trust, _) = super::trust::effective(&tx, owner, pot_id)?;
    tx.execute(
        "INSERT INTO budget_requests(id,owner_user,pot_id,window,amount_micros,tokens,reason,
           causal_root,depth,state,created_at,context_trust)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?9,?10,'pending',?8,?11)",
        params![
            id,
            owner,
            pot_id,
            input.window,
            input.amount_micros.map(|v| v as i64),
            input.tokens.map(|v| v as i64),
            input.reason,
            now_ms(),
            handling.root,
            handling.depth,
            context_trust.as_str(),
        ],
    )?;
    let ask = input.describe();
    let body = match input.reason.as_str() {
        "" => format!("Budget request: {ask}."),
        reason => format!("Budget request: {ask}.\n\nReason: {reason}"),
    };
    threads::post_card(
        &tx,
        owner,
        pot_id,
        &body,
        threads::Card::BudgetRequest {
            request_id: id.clone(),
        },
    )?;
    activity::log(
        &tx,
        owner,
        pot_id,
        Entry::new(Kind::BudgetRequest, input.asked())
            .toward(Counterpart::User)
            .refs(Refs {
                budget: Some(id.clone()),
                ..Refs::default()
            }),
    )?;
    tx.commit()?;
    read(conn, owner, &id)
}

/// The user's answer: approve the ask, approve a different amount, or deny.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Decision {
    Approve,
    ApproveAmount,
    Deny,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Answer {
    pub answer: Decision,
    #[serde(default)]
    pub amount: Option<u64>,
}

fn already_answered() -> ApiError {
    ApiError::new(
        409,
        "already_answered",
        "This budget request was already answered",
    )
}

/// Answer a pending request. Approval raises the pot's cap for the stated
/// window only, the current month or day (by the asked amount or the user's
/// amount): when that window ends the pot's limit is its standing cap again,
/// and the user's own edits of the standing cap are unaffected. Every answer
/// wakes the pot and is posted as a system message in its direct thread.
pub fn answer(
    conn: &mut Connection,
    owner: &str,
    id: &str,
    answer: Answer,
) -> ApiResult<BudgetRequest> {
    let amount = match (answer.answer, answer.amount) {
        (Decision::ApproveAmount, Some(amount)) if amount > 0 => {
            Some(money(amount, "amount")? as u64)
        }
        (Decision::ApproveAmount, Some(_)) => {
            return Err(invalid("amount must be greater than zero"));
        }
        (Decision::ApproveAmount, None) => {
            return Err(invalid("approve_amount needs an amount"));
        }
        (Decision::Deny, Some(_)) => return Err(invalid("A deny answer takes no amount")),
        (_, None) => None,
        (Decision::Approve, Some(_)) => {
            return Err(invalid("Only approve_amount takes an amount"));
        }
    };
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let current = read(&tx, owner, id)?;
    if current.state != RequestState::Pending {
        return Err(already_answered());
    }
    // An approval raises the pot's own limit of the request's unit: with that
    // one off there is nothing to raise, and a stored amount would count once
    // it is on again. Not a 409: that reads as "already answered", and this
    // request is still open.
    let permissions = store::read(&tx, owner, &current.pot_id)?.input.permissions;
    let no_limits = permissions.no_limits();
    let off = match current.window {
        Window::Month if permissions.budget_money_month_micros.is_none() => Some("money"),
        Window::Day if permissions.budget_tokens_day.is_none() => Some("token"),
        _ => None,
    };
    if answer.answer != Decision::Deny
        && let Some(unit) = off
    {
        let which = if no_limits {
            "This pot has no budget limit now, so there is no limit".to_owned()
        } else {
            format!("This pot has no {unit} limit of its own now, so there is nothing")
        };
        return Err(ApiError::new(
            422,
            "budget_unlimited",
            format!(
                "{which} for an approval to raise. Nothing changed; deny the request to close it."
            ),
        ));
    }
    let (state, approved_micros, approved_tokens) = match answer.answer {
        Decision::Deny => (RequestState::Denied, None, None),
        Decision::Approve | Decision::ApproveAmount => {
            let (micros, tokens) = match current.window {
                Window::Month => (
                    Some(amount.unwrap_or_else(|| current.amount_micros.unwrap_or(0))),
                    None,
                ),
                Window::Day => (
                    None,
                    Some(amount.unwrap_or_else(|| current.tokens.unwrap_or(0))),
                ),
            };
            let state = if answer.answer == Decision::ApproveAmount {
                RequestState::ApprovedAmount
            } else {
                RequestState::Approved
            };
            (state, micros, tokens)
        }
    };
    let changed = tx.execute(
        "UPDATE budget_requests SET state=?1,approved_amount_micros=?2,approved_tokens=?3,answered_at=?4
         WHERE id=?5 AND owner_user=?6 AND state='pending'",
        params![
            state,
            approved_micros.map(|v| v as i64),
            approved_tokens.map(|v| v as i64),
            now_ms(),
            id,
            owner,
        ],
    )?;
    if changed != 1 {
        return Err(already_answered());
    }
    // The approved amount is recorded on the request and counts toward the
    // pot's cap for the window it was answered in ([`caps`]); the pot's
    // standing cap, its permissions and its revision do not change.
    let request = read(&tx, owner, id)?;
    let grant = match (request.window, approved_micros, approved_tokens) {
        (Window::Month, Some(micros), _) => {
            format!("{micros} more micro-dollars this month")
        }
        (Window::Day, _, Some(tokens)) => format!("{tokens} more tokens today"),
        _ => "no increase".to_owned(),
    };
    let (system, wake) = if request.state == RequestState::Denied {
        (
            "Budget request denied.".to_owned(),
            "The user denied your budget request for this window. You cannot ask again for it until the user writes to you in your direct thread.".to_owned(),
        )
    } else {
        (
            format!("Budget request approved: {grant}."),
            format!(
                "The user approved your budget request: {grant}. Your cap was raised for that window only."
            ),
        )
    };
    let notice = match (request.window, approved_micros, approved_tokens) {
        _ if request.state == RequestState::Denied => {
            // With no limit the user was only offered Dismiss.
            threads::Card::notice(
                "budget_request_denied",
                Some(&request.pot_id),
                if no_limits {
                    json!({ "noLimit": true })
                } else {
                    json!({})
                },
            )
        }
        (Window::Month, Some(micros), _) => threads::Card::notice(
            "budget_request_approved",
            Some(&request.pot_id),
            json!({ "amountMicros": micros }),
        ),
        (Window::Day, _, tokens) => threads::Card::notice(
            "budget_request_approved",
            Some(&request.pot_id),
            json!({ "tokens": tokens }),
        ),
        _ => threads::Card::notice("budget_request_approved", Some(&request.pot_id), json!({})),
    };
    threads::post_notice(&tx, owner, &request.pot_id, &system, notice)?;
    // The answer continues the root of the wake that asked, at its depth.
    let (root, depth): (Option<String>, i64) = tx.query_row(
        "SELECT causal_root,depth FROM budget_requests WHERE id=?1",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    if let Some(root_id) = &root {
        super::guard::progress(&tx, root_id, &request.pot_id, "budget_answered")?;
    }
    let thread = threads::direct(&tx, owner, &request.pot_id)?;
    let woken = runtime::enqueue(
        &tx,
        owner,
        &request.pot_id,
        NewWake {
            source: Source::Budget,
            thread_id: Some(&thread.id),
            causal_root: root.as_deref(),
            depth,
            from_pot: None,
            caused_by: None,
            purpose: super::guard::purpose(
                &format!("pot:{}", request.pot_id),
                "budget_answer",
                &request.id,
            ),
            content: &wake,
            details: json!({
                "budgetRequestId": request.id,
                "potId": request.pot_id,
                "state": request.state,
                "window": request.window,
                "amountMicros": approved_micros,
                "tokens": approved_tokens,
            }),
            // A typed answer to text written in the asking context.
            trust: request.context_trust,
        },
    );
    // A stopped root takes nothing more; the answer itself still stands.
    runtime::unless_stopped(woken)?;
    activity::log(
        &tx,
        owner,
        &request.pot_id,
        Entry::new(
            Kind::BudgetRequest,
            match (
                request.state,
                request.window,
                approved_micros,
                approved_tokens,
            ) {
                (RequestState::Denied, ..) => Text::BudgetDenied {},
                (_, Window::Month, Some(micros), _) => Text::BudgetGrantedMoney { micros },
                (_, Window::Day, _, Some(tokens)) => Text::BudgetGrantedTokens { tokens },
                _ => Text::BudgetGrantedNothing {},
            },
        )
        .toward(Counterpart::User)
        .refs(Refs {
            budget: Some(request.id.clone()),
            ..Refs::default()
        }),
    )?;
    tx.commit()?;
    Ok(request)
}

/// `pot.budget.request` with the client hints a store write cannot send.
pub fn request_with_hints(
    app: &AppState,
    owner: &str,
    pot_id: &str,
    input: RequestInput,
) -> ApiResult<BudgetRequest> {
    let (request, message) = {
        let mut conn = app.db.lock();
        let request = request(&mut conn, owner, pot_id, input)?;
        let message = super::notify::budget_request(&conn, &request);
        (request, message)
    };
    app.budget_requests_changed(owner);
    app.threads_changed(owner);
    app.activity_changed(owner);
    crate::push::notify(app, owner, message);
    Ok(request)
}

/// The pot's current status, for the agent operation.
pub fn status_for(conn: &Connection, owner: &str, pot_id: &str, zone: &str) -> ApiResult<Value> {
    status(conn, owner, pot_id, windows(zone, now_ms()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_follow_the_zone_and_calendar_boundaries() {
        // 2026-11-25 01:30 UTC is 2026-11-25 09:30 in Taipei.
        let now = chrono::Utc
            .with_ymd_and_hms(2026, 11, 25, 1, 30, 0)
            .unwrap()
            .timestamp_millis();
        let taipei = windows("Asia/Taipei", now);
        assert_eq!(
            taipei.day_start,
            chrono::Utc
                .with_ymd_and_hms(2026, 11, 24, 16, 0, 0)
                .unwrap()
                .timestamp_millis()
        );
        assert_eq!(taipei.day_end - taipei.day_start, 86_400_000);
        // New York's 2026-03-08 is 23 hours long.
        let new_york = windows("America/New_York", 1_772_949_600_000);
        assert_eq!(new_york.day_end - new_york.day_start, 23 * 3_600_000);
        assert!(new_york.month_start < new_york.day_start);
    }

    #[test]
    fn december_and_its_neighbours_end_where_the_next_month_begins() {
        let at = |text: &str| {
            chrono::DateTime::parse_from_rfc3339(text)
                .unwrap()
                .timestamp_millis()
        };
        for (zone, offset) in [("UTC", "Z"), ("Asia/Taipei", "+08:00")] {
            let local = |text: &str| at(&format!("{text}{offset}"));
            for (now, month_start, month_end) in [
                (
                    "2026-11-30T23:59:59",
                    "2026-11-01T00:00:00",
                    "2026-12-01T00:00:00",
                ),
                (
                    "2026-12-01T00:00:00",
                    "2026-12-01T00:00:00",
                    "2027-01-01T00:00:00",
                ),
                (
                    "2026-12-31T23:59:59",
                    "2026-12-01T00:00:00",
                    "2027-01-01T00:00:00",
                ),
                (
                    "2027-01-01T00:00:00",
                    "2027-01-01T00:00:00",
                    "2027-02-01T00:00:00",
                ),
            ] {
                let found = windows(zone, local(now));
                assert_eq!(
                    (found.month_start, found.month_end),
                    (local(month_start), local(month_end)),
                    "{zone} {now}"
                );
            }
            let last = windows(zone, local("2026-12-31T12:00:00"));
            assert_eq!(last.day_end, local("2027-01-01T00:00:00"), "{zone}");
        }
    }
}
