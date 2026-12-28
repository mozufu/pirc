//! What each pot of an owner is doing now, what waits for the user and what
//! is left of its budget, read with a fixed number of statements however many
//! pots there are.

use std::collections::HashMap;

use rusqlite::{Connection, params};

use super::budget::{self, Window};
use super::store::{self, Pot};
use super::trust::{self, Context};
use crate::error::ApiResult;
use crate::util::now_ms;

pub(super) struct Standing {
    /// The user's confirmation of the capability combination is stored.
    pub confirmed: bool,
    /// The pot's session and the Node it is on.
    pub session: Option<(Option<String>, String)>,
    pub delivering: bool,
    pub needs_you: i64,
    pub context: Context,
    /// `None`: no limit for this unit.
    pub money_left: Option<i64>,
    pub tokens_left: Option<i64>,
}

/// The standing of every pot in `pots`, all of `owner`.
pub(super) fn read(
    conn: &Connection,
    owner: &str,
    pots: &[Pot],
    zone: &str,
) -> ApiResult<HashMap<String, Standing>> {
    let mut standing: HashMap<String, Standing> = conn
        .prepare(
            "SELECT p.id, p.combination_confirmed_revision, s.node_id, s.id,
                    r.context_trust, r.context_external_since, r.context_started_at
             FROM pots p LEFT JOIN pot_runtime r ON r.pot_id=p.id
             LEFT JOIN sessions s ON s.id=r.session_id
             WHERE p.owner_user=?1",
        )?
        .query_map([owner], |r| {
            let session: Option<String> = r.get(3)?;
            Ok((
                r.get::<_, String>(0)?,
                Standing {
                    confirmed: r.get::<_, Option<i64>>(1)?.is_some(),
                    session: match session {
                        Some(id) => Some((r.get(2)?, id)),
                        None => None,
                    },
                    delivering: false,
                    needs_you: 0,
                    context: Context {
                        trust: trust::stored(r.get(4)?),
                        external_since: r.get(5)?,
                        started_at: r.get(6)?,
                    },
                    money_left: None,
                    tokens_left: None,
                },
            ))
        })?
        .collect::<Result<_, _>>()?;

    let mut statement = conn.prepare(
        "SELECT DISTINCT pot_id FROM pot_wakes
         WHERE pot_id IN (SELECT id FROM pots WHERE owner_user=?1)
           AND state IN ('delivering','delivered')",
    )?;
    for pot in statement.query_map([owner], |r| r.get::<_, String>(0))? {
        if let Some(found) = standing.get_mut(&pot?) {
            found.delivering = true;
        }
    }

    // The `state` terms next to `effective_state` let the indexes of the
    // open rows be used.
    let mut statement = conn.prepare(
        "SELECT pot_id, count(*) FROM (
           SELECT pot_id FROM model_approval_states
             WHERE pot_id IN (SELECT id FROM pots WHERE owner_user=?1)
               AND state='pending' AND effective_state='pending'
           UNION ALL SELECT pot_id FROM budget_requests
             WHERE owner_user=?1 AND state='pending'
           UNION ALL SELECT from_pot_id FROM pot_handovers
             WHERE owner_user=?1 AND state='proposed'
           UNION ALL SELECT initiator_pot FROM causal_roots
             WHERE owner_user=?1 AND state='suspended'
           UNION ALL SELECT pot_id FROM effect_approval_states
             WHERE pot_id IN (SELECT id FROM pots WHERE owner_user=?1)
               AND state='pending' AND effective_state='pending'
         ) WHERE pot_id IS NOT NULL GROUP BY pot_id",
    )?;
    for row in statement.query_map([owner], |r| Ok((r.get::<_, String>(0)?, r.get(1)?)))? {
        let (pot, waiting) = row?;
        if let Some(found) = standing.get_mut(&pot) {
            found.needs_you = waiting;
        }
    }

    let windows = budget::windows(zone, now_ms());
    let settings = store::settings(conn, owner)?;
    // What the user approved on top of a pot's cap, for the current windows.
    let extra: HashMap<String, (i64, i64)> = conn
        .prepare(
            "SELECT pot_id,
                    COALESCE(SUM(CASE WHEN window=?4 AND answered_at<?3
                        THEN approved_amount_micros END),0),
                    COALESCE(SUM(CASE WHEN window=?7 AND answered_at>=?5 AND answered_at<?6
                        THEN approved_tokens END),0)
             FROM budget_requests
             WHERE owner_user=?1 AND state IN ('approved','approved_amount') AND answered_at>=?2
             GROUP BY pot_id",
        )?
        .query_map(
            params![
                owner,
                windows.month_start,
                windows.month_end,
                Window::Month,
                windows.day_start,
                windows.day_end,
                Window::Day,
            ],
            |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?))),
        )?
        .collect::<Result<_, _>>()?;
    // One read of the month's usage, whoever used it. `+actor_id` keeps the
    // planner on the owner's rows of the window.
    let used: HashMap<String, (i64, i64)> = conn
        .prepare(
            "SELECT actor_id,
                    COALESCE(SUM(CASE
                        WHEN auth_kind='api_key' THEN COALESCE(cost_micros,0)
                        WHEN auth_kind='subscription' AND ?4 THEN COALESCE(api_equiv_micros,0)
                        ELSE 0 END),0),
                    COALESCE(SUM(CASE WHEN at>=?5 AND at<?6
                        THEN input_tokens+output_tokens+cache_read_tokens+cache_write_tokens
                        END),0)
             FROM usage_events
             WHERE owner_user=?1 AND actor_kind='pot' AND at>=?2 AND at<?3
             GROUP BY +actor_id",
        )?
        .query_map(
            params![
                owner,
                windows.month_start,
                windows.month_end,
                settings.count_subscription_money,
                windows.day_start,
                windows.day_end,
            ],
            |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?))),
        )?
        .collect::<Result<_, _>>()?;
    let money_reserved: HashMap<String, i64> = conn
        .prepare(
            "SELECT pot_id, SUM(CASE WHEN state='charged'
                    THEN COALESCE(actual_money_micros,money_micros) ELSE money_micros END)
             FROM budget_reservations
             WHERE owner_user=?1 AND month_start=?2 AND state IN ('held','charged')
             GROUP BY +pot_id",
        )?
        .query_map(params![owner, windows.month_start], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })?
        .collect::<Result<_, _>>()?;
    let tokens_reserved: HashMap<String, i64> = conn
        .prepare(
            "SELECT pot_id, SUM(CASE WHEN state='charged'
                    THEN COALESCE(actual_tokens,tokens) ELSE tokens END)
             FROM budget_reservations
             WHERE owner_user=?1 AND day_start=?2 AND state IN ('held','charged')
             GROUP BY +pot_id",
        )?
        .query_map(params![owner, windows.day_start], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })?
        .collect::<Result<_, _>>()?;

    for pot in pots {
        let Some(found) = standing.get_mut(&pot.id) else {
            continue;
        };
        let permissions = &pot.input.permissions;
        let (extra_money, extra_tokens) = extra.get(&pot.id).copied().unwrap_or_default();
        let (used_money, used_tokens) = used.get(&pot.id).copied().unwrap_or_default();
        found.money_left = budget::remaining(
            permissions
                .budget_money_month_micros
                .map(|cap| (cap as i64).saturating_add(extra_money)),
            used_money,
            money_reserved.get(&pot.id).copied().unwrap_or_default(),
        );
        found.tokens_left = budget::remaining(
            permissions
                .budget_tokens_day
                .map(|cap| (cap as i64).saturating_add(extra_tokens)),
            used_tokens,
            tokens_reserved.get(&pot.id).copied().unwrap_or_default(),
        );
    }
    Ok(standing)
}
