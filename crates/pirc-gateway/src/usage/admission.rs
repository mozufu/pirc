//! Budget admission for pot model requests (plans/usage.md, Budget admission).
//!
//! Before a request from a pot's session runs, [`begin`] holds an upper bound
//! from the prompt size, the request's output limit and the accepted pricing
//! revision in `budget_reservations`. The check and the insert share one
//! `BEGIN IMMEDIATE` transaction, so two requests near a cap cannot both pass.
//! When the request finishes, [`finish`] replaces the reservation with the
//! actual usage; a request whose outcome or charge is unknown keeps its upper
//! bound counted instead.

use std::collections::BTreeSet;
use std::sync::{LazyLock, Mutex};

use pirc_protocol::{AssistantMessage, InferenceRequest, ModelApi, StopReason, Usage};
use pirc_providers::{ModelCost, TokenRates};
use rusqlite::{Connection, TransactionBehavior, params};
use serde_json::json;

use crate::app::AppState;
use crate::pots::budget::{self, Exhaustion, Scope, Unit, Windows};
use crate::usage::{self, Pricing};
use crate::util::{new_id, now_ms};

/// A held reservation this old that no running request has ([`RUNNING`]) was
/// left by one that is gone, so it counts as an unknown charge rather than
/// blocking a cap forever.
const STALE_MS: i64 = 15 * 60_000;

/// The reservations of the requests this process admitted and has not yet
/// settled or cancelled. A request whose stream still progresses may run past
/// any fixed age. Empty after a restart, so what an earlier process held ages
/// out.
static RUNNING: LazyLock<Mutex<BTreeSet<String>>> = LazyLock::new(Mutex::default);

fn running() -> std::sync::MutexGuard<'static, BTreeSet<String>> {
    RUNNING.lock().unwrap_or_else(|error| error.into_inner())
}

/// The pricing and bounds a request was admitted at.
#[derive(Clone, Debug, PartialEq)]
pub struct Reservation {
    pub id: String,
    pub owner: String,
    pub pot_id: String,
    pub node_id: String,
    pub node_session: String,
    /// The causal root this request charges, when it belongs to one.
    pub root_id: Option<String>,
    pub windows: Windows,
    pub money_micros: i64,
    pub tokens: i64,
    /// The accepted revision's price; settlement picks its tier.
    pub price: ModelCost,
    pub pricing_revision: String,
}

/// What one request would take from every cap.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Bound {
    pub input_tokens: i64,
    pub output_tokens: i64,
    pub tokens: i64,
    pub money_micros: i64,
}

/// The most one picture takes of a prompt. Providers price a picture by its
/// size in pixels after scaling it down, not by its encoded bytes.
const IMAGE_TOKENS: usize = 6_000;

/// The bytes `value` takes as prompt, a picture as its token bound.
fn prompt_bytes(value: &mut serde_json::Value) -> usize {
    let mut pictures = 0;
    fn strip(value: &mut serde_json::Value, pictures: &mut usize) {
        match value {
            serde_json::Value::Array(items) => {
                items.iter_mut().for_each(|item| strip(item, pictures));
            }
            serde_json::Value::Object(fields) => {
                if fields.get("type").and_then(|kind| kind.as_str()) == Some("image")
                    && fields.remove("data").is_some()
                {
                    *pictures += 1;
                }
                fields.values_mut().for_each(|item| strip(item, pictures));
            }
            _ => {}
        }
    }
    strip(value, &mut pictures);
    serde_json::to_vec(value).map_or(0, |bytes| bytes.len()) + pictures * IMAGE_TOKENS
}

/// A defensible upper bound on a request's input tokens: every prompt byte is
/// at most one token, plus a little room per message and tool schema.
pub fn input_bound(request: &InferenceRequest) -> i64 {
    let messages = serde_json::to_value(&request.messages)
        .map_or(0, |mut messages| prompt_bytes(&mut messages));
    let tools = serde_json::to_vec(&request.tools).map_or(0, |bytes| bytes.len());
    let bytes = request
        .system_prompt
        .len()
        .saturating_add(messages)
        .saturating_add(tools);
    let items = 1 + request.messages.len() + request.tools.len();
    (bytes as i64).saturating_add(64 * items as i64)
}

/// The request's output limit, or the model's largest possible answer.
fn output_limit(app: &AppState, request: &InferenceRequest) -> i64 {
    let merged = app.backends.merged();
    if let Some((provider, model)) =
        merged
            .providers
            .get(&request.provider_name)
            .and_then(|provider| {
                provider
                    .models
                    .iter()
                    .find(|model| model.id == request.model_id)
                    .map(|model| (provider, model))
            })
    {
        // Neither route of this catalog API (the older Codex one and ChatGPT
        // plan use, which refuses `max_output_tokens`) sends an output cap,
        // so its requests stay bounded by the model's configured limit rather
        // than a smaller request cap. A model-level API overrides its
        // provider's route.
        let uncapped_codex = model.api.unwrap_or(provider.api) == ModelApi::OpenaiCodexResponses;
        if !uncapped_codex && let Some(limit) = request.max_tokens.filter(|limit| *limit > 0) {
            return limit as i64;
        }
        return if model.max_tokens > 0 {
            model.max_tokens as i64
        } else {
            32_000
        };
    }
    // An unknown backend keeps the conservative catalog fallback.
    let mut from_catalog: Option<u64> = None;
    let mut catalog_codex = false;
    for model in pirc_providers::catalog_providers()
        .flat_map(pirc_providers::catalog_models)
        .filter(|model| model.id == request.model_id)
    {
        from_catalog = Some(from_catalog.map_or(model.max_tokens, |max| max.max(model.max_tokens)));
        catalog_codex |= model.api == ModelApi::OpenaiCodexResponses;
    }
    if !catalog_codex && let Some(limit) = request.max_tokens.filter(|limit| *limit > 0) {
        return limit as i64;
    }
    from_catalog.filter(|limit| *limit > 0).unwrap_or(32_000) as i64
}

/// The price money caps use: billed API cost, or the API-equivalent estimate
/// when the owner enabled it. A model with no such price has no money bound.
fn money_price(pricing: &Pricing, count_subscription_money: bool) -> Option<ModelCost> {
    pricing.billed.clone().or_else(|| {
        pricing
            .api_equivalent
            .clone()
            .filter(|_| count_subscription_money)
    })
}

/// What a request of at most these tokens costs at `rates`, at most. Input can
/// be charged as ordinary input, cache read or cache write; the dearest of the
/// three bounds all of them. A model that charges more to write its cache may
/// be asked to keep it for an hour, at twice the input price. Output stands
/// alone.
fn money_bound(input_tokens: i64, output_tokens: i64, rates: TokenRates, hour: bool) -> i64 {
    let mut input_rate = rates.input.max(rates.cache_read).max(rates.cache_write);
    if hour && rates.cache_write > rates.input {
        input_rate = input_rate.max(rates.input * 2.0);
    }
    let total = input_tokens as f64 * input_rate + output_tokens as f64 * rates.output.max(0.0);
    total.round().max(0.0) as i64
}

/// The dearest rates among the tiers a prompt of at most `input_tokens` can
/// reach, with the bound they give.
fn dearest(
    input_tokens: i64,
    output_tokens: i64,
    price: &ModelCost,
    hour: bool,
) -> (i64, TokenRates) {
    price
        .reachable(input_tokens.max(0) as u64)
        .map(|rates| (money_bound(input_tokens, output_tokens, rates, hour), rates))
        .max_by_key(|(bound, _)| *bound)
        .unwrap_or_else(|| (0, price.base()))
}

fn bound(request: &InferenceRequest, app: &AppState, price: &ModelCost) -> Bound {
    let input_tokens = input_bound(request);
    let output_tokens = output_limit(app, request);
    let hour = app.inference.long_cache_retention();
    let money_micros = dearest(input_tokens, output_tokens, price, hour).0;
    Bound {
        input_tokens,
        output_tokens,
        tokens: input_tokens.saturating_add(output_tokens),
        money_micros,
    }
}

fn exhausted(exhaustion: Exhaustion) -> crate::error::ApiError {
    crate::error::ApiError::new(
        402,
        "budget_exhausted",
        format!(
            "Budget exhausted: the {} {} cap has no room for this request",
            exhaustion.scope.as_str(),
            exhaustion.unit.as_str()
        ),
    )
    .with_details(json!({
        "scope": exhaustion.scope,
        "unit": exhaustion.unit,
    }))
}

fn window_start(exhaustion: Exhaustion, windows: &Windows) -> i64 {
    if exhaustion.unit == Unit::Money {
        windows.month_start
    } else {
        windows.day_start
    }
}

/// Warn once when this request brought a limit of the pot close to its end.
fn note_near(app: &AppState, reservation: &Reservation) {
    let notice = {
        let db = app.db.lock();
        budget::note_nearly(
            &db,
            &reservation.owner,
            &reservation.pot_id,
            &reservation.windows,
        )
        .unwrap_or_default()
    };
    if notice.recorded {
        app.threads_changed(&reservation.owner);
    }
    if let Some(push) = notice.push {
        crate::push::notify(app, &reservation.owner, push);
    }
}

/// Record a refused cap and send its owner push after the database lock is
/// released. A notice failure never changes the admission outcome.
fn note_cap(
    app: &AppState,
    owner: &str,
    pot_id: &str,
    exhaustion: Exhaustion,
    left: i64,
    windows: &Windows,
) {
    let notice = {
        let db = app.db.lock();
        budget::note_exhausted(
            &db,
            owner,
            pot_id,
            exhaustion,
            left,
            window_start(exhaustion, windows),
        )
        .unwrap_or_default()
    };
    if notice.recorded {
        // The notice in the thread sends its own hint.
        app.activity_changed(owner);
    }
    if let Some(push) = notice.push {
        crate::push::notify(app, owner, push);
    }
}

/// The first cap without room for a request that would take `money` and
/// `tokens`, and what that cap has left. A request that costs no money is not
/// held back by a money cap.
pub fn shortfall(
    conn: &Connection,
    owner: &str,
    pot_id: &str,
    windows: &Windows,
    money: i64,
    tokens: i64,
) -> crate::error::ApiResult<Option<(Exhaustion, i64)>> {
    let caps = budget::caps(conn, owner, pot_id, windows)?;
    let short = |scope, unit, cap: i64, used: i64, asked: i64| {
        (asked > 0 && used.saturating_add(asked) > cap)
            .then(|| (Exhaustion { scope, unit }, cap.saturating_sub(used).max(0)))
    };
    // An owner-wide cap of zero means the owner set none.
    let owner_money = (caps.owner_money > 0).then_some(caps.owner_money);
    let owner_tokens = (caps.owner_tokens > 0).then_some(caps.owner_tokens);
    for (scope, pot, money_cap, tokens_cap) in [
        (Scope::Pot, Some(pot_id), caps.pot_money, caps.pot_tokens),
        (Scope::Owner, None, owner_money, owner_tokens),
    ] {
        if let Some(cap) = money_cap {
            let used = budget::money_used(
                conn,
                owner,
                pot,
                windows.month_start,
                windows.month_end,
                caps.count_subscription_money,
            )? + budget::money_reserved(conn, owner, pot, windows.month_start)?;
            if let Some(found) = short(scope, Unit::Money, cap, used, money) {
                return Ok(Some(found));
            }
        }
        if let Some(cap) = tokens_cap {
            let used = budget::tokens_used(conn, owner, pot, windows.day_start, windows.day_end)?
                + budget::tokens_reserved(conn, owner, pot, windows.day_start)?;
            if let Some(found) = short(scope, Unit::Tokens, cap, used, tokens) {
                return Ok(Some(found));
            }
        }
    }
    Ok(None)
}

/// Hold `reservation` against its pot and owner caps, or report which cap has
/// no room. The sums include reservations still held by other requests.
pub fn reserve(
    conn: &Connection,
    reservation: &Reservation,
) -> crate::error::ApiResult<Option<Exhaustion>> {
    let tx = rusqlite::Transaction::new_unchecked(conn, TransactionBehavior::Immediate)?;
    // No request runs these any more: keep their upper bound as an unknown
    // charge instead of blocking the window.
    let running = serde_json::Value::from_iter(running().iter().cloned()).to_string();
    crate::pots::roots::expire_stale(&tx, now_ms() - STALE_MS, &running)?;
    tx.execute(
        "UPDATE budget_reservations
         SET state='charged',actual_money_micros=money_micros,actual_tokens=tokens,settled_at=?1
         WHERE state='held' AND created_at<?2
           AND id NOT IN (SELECT value FROM json_each(?3))",
        params![now_ms(), now_ms() - STALE_MS, running],
    )?;
    if let Some((exhaustion, _)) = shortfall(
        &tx,
        &reservation.owner,
        &reservation.pot_id,
        &reservation.windows,
        reservation.money_micros,
        reservation.tokens,
    )? {
        return Ok(Some(exhaustion));
    }
    if let Some(root_id) = &reservation.root_id {
        crate::pots::roots::hold(
            &tx,
            root_id,
            &reservation.id,
            reservation.money_micros,
            reservation.tokens,
        )?;
    }
    tx.execute(
        "INSERT INTO budget_reservations(id,owner_user,pot_id,node_id,node_session,
           month_start,month_end,day_start,day_end,money_micros,tokens,
           input_price,output_price,cache_read_price,cache_write_price,pricing_revision,
           state,created_at)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,'held',?17)",
        params![
            reservation.id,
            reservation.owner,
            reservation.pot_id,
            reservation.node_id,
            reservation.node_session,
            reservation.windows.month_start,
            reservation.windows.month_end,
            reservation.windows.day_start,
            reservation.windows.day_end,
            reservation.money_micros,
            reservation.tokens,
            // The base rates, as a record only: settlement reads the whole
            // price from `reservation`, and a lost request is charged its
            // bound.
            reservation.price.input,
            reservation.price.output,
            reservation.price.cache_read,
            reservation.price.cache_write,
            reservation.pricing_revision,
            now_ms(),
        ],
    )?;
    tx.commit()?;
    Ok(None)
}

/// Admit a request from a pot's own session. Requests from other sessions are
/// not capped here and return `None`.
pub fn begin(
    app: &AppState,
    node_id: &str,
    node_session: &str,
    request: &InferenceRequest,
) -> crate::error::ApiResult<Option<Reservation>> {
    let (who, windows, caps, root_id) = {
        let db = app.db.lock();
        let who = usage::attribute(&db, node_id, node_session)?;
        if who.actor_kind != "pot" {
            return Ok(None);
        }
        let (Some(owner), Some(pot_id)) = (who.owner.clone(), who.actor_id.clone()) else {
            return Ok(None);
        };
        let windows = budget::windows(&app.config.timezone, now_ms());
        let caps = budget::caps(&db, &owner, &pot_id, &windows)?;
        let root_id = match &who.session {
            Some(session) => crate::pots::roots::session_root(&db, &owner, &pot_id, session)?,
            None => None,
        };
        (who, windows, caps, root_id)
    };
    let owner = who.owner.clone().expect("checked above");
    let pot_id = who.actor_id.clone().expect("checked above");
    let pricing = usage::pricing(app, &request.provider_name, &request.model_id);
    if pricing.unknown() && budget::limit_unpriced(&app.db.lock(), &owner, &pot_id, &windows)? {
        app.threads_changed(&owner);
        app.pots_changed(&owner);
    }
    let price = money_price(&pricing, caps.count_subscription_money).unwrap_or_default();
    let bound = bound(request, app, &price);
    let reservation = Reservation {
        id: new_id("resv"),
        owner: owner.clone(),
        pot_id: pot_id.clone(),
        node_id: node_id.to_owned(),
        node_session: node_session.to_owned(),
        root_id,
        windows,
        money_micros: bound.money_micros,
        tokens: bound.tokens,
        price,
        pricing_revision: pricing.revision,
    };
    let (exhaustion, left) = {
        let db = app.db.lock();
        let Some(exhaustion) = reserve(&db, &reservation)? else {
            if let Some(session) = &who.session {
                crate::pots::runtime::admitted(&db, &pot_id, session)?;
            }
            // Only one that reaches its request: else it ages out.
            running().insert(reservation.id.clone());
            return Ok(Some(reservation));
        };
        let left = shortfall(
            &db,
            &owner,
            &pot_id,
            &windows,
            reservation.money_micros,
            reservation.tokens,
        )?
        .map_or(0, |(_, left)| left);
        if let Some(session) = &who.session {
            crate::pots::runtime::refused_for_budget(
                &db,
                &owner,
                &pot_id,
                session,
                (reservation.money_micros, reservation.tokens),
                &budget::limit_sentence(exhaustion, left),
            )?;
        }
        (exhaustion, left)
    };
    note_cap(app, &owner, &pot_id, exhaustion, left, &windows);
    Err(exhausted(exhaustion))
}

fn actual(usage: &Usage, price: &ModelCost) -> (i64, i64) {
    (
        usage::micros(usage, price),
        (usage.input + usage.output + usage.cache_read + usage.cache_write) as i64,
    )
}

/// Finish a reservation: the actual usage replaces it, or an unknown charge
/// keeps its upper bound. Also records a cap that this request exhausted.
pub fn finish(app: &AppState, reservation: &Reservation, message: &AssistantMessage) {
    let known = crate::usage::reported(&message.usage)
        || !matches!(message.stop_reason, StopReason::Error | StopReason::Aborted);
    // A settled reservation is replaced by the usage row, so its own actual
    // figures are only an audit trail; a charged one keeps counting.
    settle(app, reservation, known.then_some(&message.usage));
}

/// Finish a reservation for a stopped, disconnected or timed-out request: if
/// it had a reported usage charge, replace the bound with that usage; else
/// keep the upper bound as an unknown charge. No fee is guessed.
pub fn finish_interrupted(
    app: &AppState,
    reservation: Option<&Reservation>,
    usage: Option<&Usage>,
) {
    let Some(reservation) = reservation else {
        return;
    };
    match usage.filter(|usage| crate::usage::reported(usage)) {
        Some(usage) => settle(app, reservation, Some(usage)),
        None => keep_unknown(app, Some(reservation)),
    }
}

/// Keep a reservation whose request was stopped or timed out as an unknown
/// charge; it still counts toward its windows.
/// The request never left (refused after admission): its reservation goes.
pub fn cancel(app: &AppState, reservation: Option<&Reservation>) {
    let Some(reservation) = reservation else {
        return;
    };
    let removed = app.db.lock().execute(
        "DELETE FROM budget_reservations WHERE id=?1 AND state='held'",
        [&reservation.id],
    );
    running().remove(&reservation.id);
    match removed {
        Ok(1) => {
            if let Some(root_id) = &reservation.root_id {
                crate::pots::roots::release(
                    &app.db.lock(),
                    &reservation.id,
                    root_id,
                    reservation.money_micros,
                    reservation.tokens,
                );
            }
        }
        Ok(_) => {}
        Err(error) => {
            crate::log::warn_event(
                "budget_record_failed",
                format!("budget reservation {}: {error}", reservation.id),
            )
            .id("reservation", &reservation.id)
            .emit();
        }
    }
}

pub fn keep_unknown(app: &AppState, reservation: Option<&Reservation>) {
    if let Some(reservation) = reservation {
        settle(app, reservation, None);
    }
}

fn settle(app: &AppState, reservation: &Reservation, usage: Option<&Usage>) {
    let known = usage.is_some();
    let (money, tokens) = match usage {
        Some(usage) => actual(usage, &reservation.price),
        None => (reservation.money_micros, reservation.tokens),
    };
    let result = {
        let db = app.db.lock();
        let changed = db.execute(
            "UPDATE budget_reservations
             SET state=?1,actual_money_micros=?2,actual_tokens=?3,settled_at=?4
             WHERE id=?5 AND state='held'",
            params![
                if known { "settled" } else { "charged" },
                money,
                tokens,
                now_ms(),
                reservation.id,
            ],
        );
        // Settled, or left to age out when the write failed.
        running().remove(&reservation.id);
        if changed.as_ref().is_ok_and(|changed| *changed == 1)
            && let Some(root_id) = &reservation.root_id
        {
            crate::pots::roots::settle(
                &db,
                &reservation.id,
                root_id,
                reservation.money_micros,
                reservation.tokens,
                money,
                tokens,
            )
            .unwrap_or_else(|error| {
                crate::log::warn_event(
                    "budget_record_failed",
                    format!("root {root_id} settlement: {error}"),
                )
                .id("root", root_id)
                .emit();
            });
        }
        changed
    };
    if let Err(error) = result {
        crate::log::warn_event(
            "budget_record_failed",
            format!("could not settle budget reservation: {error}"),
        )
        .emit();
        return;
    }
    let windows = reservation.windows;
    let exhausted = {
        let db = app.db.lock();
        budget::exhaustion(&db, &reservation.owner, &reservation.pot_id, &windows)
            .ok()
            .flatten()
    };
    let Some(exhaustion) = exhausted else {
        note_near(app, reservation);
        return;
    };
    note_cap(
        app,
        &reservation.owner,
        &reservation.pot_id,
        exhaustion,
        0,
        &windows,
    );
}

/// The money actual usage costs at the reservation's accepted prices.
#[cfg(test)]
pub fn actual_money(reservation: &Reservation, usage: &Usage) -> i64 {
    actual(usage, &reservation.price).0
}

#[cfg(test)]
mod tests {
    use super::*;
    use pirc_protocol::{InferenceRequest, Message, ThinkingLevel};

    fn request(max_tokens: Option<u64>) -> InferenceRequest {
        let user = Message::User {
            content: pirc_protocol::UserContent::Text("hello".into()),
            timestamp: 1,
        };
        InferenceRequest {
            purpose: Default::default(),
            provider_name: "p".into(),
            model_id: "m".into(),
            system_prompt: "You are a pot.".into(),
            messages: vec![user],
            tools: Vec::new(),
            thinking: ThinkingLevel::Off,
            session_id: "agent".into(),
            max_tokens,
            tool_choice: None,
        }
    }

    #[test]
    fn the_input_bound_grows_with_the_prompt_and_never_shrinks_below_bytes() {
        let small = input_bound(&request(None));
        let mut large = request(None);
        large.system_prompt.push_str(&"x".repeat(10_000));
        assert!(input_bound(&large) >= small + 10_000);
        assert!(small > 0);
    }

    #[test]
    fn the_money_bound_prices_input_at_its_dearest_cache_rate_and_all_output() {
        let price = ModelCost {
            input: 10.0,
            output: 50.0,
            cache_read: 1.0,
            cache_write: 12.5,
            tiers: vec![],
        };
        let reservation = Reservation {
            id: "r".into(),
            owner: "alice".into(),
            pot_id: "pot".into(),
            node_id: "node".into(),
            node_session: "remote".into(),
            root_id: None,
            windows: budget::windows("UTC", 0),
            money_micros: 0,
            tokens: 100,
            price,
            pricing_revision: "old".into(),
        };
        let usage = Usage {
            input: 1_000,
            output: 100,
            cache_read: 0,
            cache_write: 0,
            cache_write_1h: 0,
            total_tokens: 1_100,
        };
        // 1,000 input at $10/M + 100 output at $50/M.
        assert_eq!(actual_money(&reservation, &usage), 15_000);
    }

    #[test]
    fn a_long_kept_cache_raises_the_bound_of_a_model_that_charges_writes() {
        let rates = |cache_write| TokenRates {
            input: 10.0,
            output: 50.0,
            cache_read: 1.0,
            cache_write,
        };
        assert_eq!(money_bound(1_000, 0, rates(12.5), false), 12_500);
        assert_eq!(money_bound(1_000, 0, rates(12.5), true), 20_000);
        assert_eq!(money_bound(1_000, 0, rates(0.0), true), 10_000);
    }
}
