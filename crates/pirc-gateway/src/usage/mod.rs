//! The usage ledger (plans/usage.md): one row per model request, recorded where
//! the Gateway finishes running it. Attribution comes from the Node session
//! whose runner capability admitted the request, never from what the agent
//! claims; prices come from the pinned model catalog.

pub mod admission;
pub mod api;
pub mod retention;

use rusqlite::{Connection, OptionalExtension, params};

use pirc_protocol::Usage;
use pirc_protocol::{AssistantMessage, StopReason};
use pirc_providers::{ModelCost, catalog_price, catalog_pricing_revision, custom_pricing_revision};

use crate::app::AppState;
use crate::util::now_ms;

/// How a request was paid for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AuthKind {
    ApiKey,
    Subscription,
    Keyless,
}

impl AuthKind {
    fn as_str(self) -> &'static str {
        match self {
            Self::ApiKey => "api_key",
            Self::Subscription => "subscription",
            Self::Keyless => "keyless",
        }
    }
}

/// What a backend's request costs.
#[derive(Clone, Debug, PartialEq)]
pub struct Pricing {
    pub auth: AuthKind,
    pub plan: Option<String>,
    /// The price billed per token; `None` for subscriptions and unpriced models.
    pub billed: Option<ModelCost>,
    /// Public API price of the same model, for the API-equivalent estimate.
    pub api_equivalent: Option<ModelCost>,
    /// The revision of the prices above.
    pub revision: String,
}

impl Pricing {
    /// Whether requests are paid for at a price the Gateway does not know.
    pub fn unknown(&self) -> bool {
        self.auth == AuthKind::ApiKey && self.billed.is_none()
    }
}

/// The API catalog providers whose prices a subscription's models are
/// estimated with, in order.
fn api_equivalents(subscription: &str) -> &'static [&'static str] {
    match subscription {
        "openai-codex" => &["openai"],
        // Copilot resells several vendors' models under their own IDs.
        "github-copilot" => &["anthropic", "openai"],
        _ => &[],
    }
}

/// Price `model` on backend `provider` as the Gateway runs it.
pub fn pricing(app: &AppState, provider: &str, model: &str) -> Pricing {
    pricing_in(&app.backends.merged(), provider, model)
}

/// Price `model` on backend `provider` of the configured providers `config`.
pub fn pricing_in(config: &pirc_protocol::Models, provider: &str, model: &str) -> Pricing {
    if let Some(subscription) = provider.strip_prefix("oauth:") {
        let plan = pirc_providers::backends::OAUTH_PROVIDERS
            .iter()
            .find(|info| info.id == subscription)
            .map_or(subscription, |info| info.name);
        let api_equivalent = api_equivalents(subscription)
            .iter()
            .find_map(|api| {
                catalog_price(api, model).or_else(|| {
                    // Copilot writes Claude's versions with a dot.
                    (*api == "anthropic")
                        .then(|| catalog_price(api, &model.replace('.', "-")))
                        .flatten()
                })
            })
            .filter(|price| !price.is_zero());
        return Pricing {
            auth: AuthKind::Subscription,
            plan: Some(plan.to_owned()),
            billed: None,
            api_equivalent,
            revision: catalog_pricing_revision().to_owned(),
        };
    }
    let backend = config.providers.get(provider);
    let keyed = backend.is_some_and(|b| b.api_key.as_deref().is_some_and(|k| !k.is_empty()));
    let catalog = backend
        .and_then(|b| b.pi_provider.as_deref())
        .unwrap_or(provider);
    // A price the owner set on the model replaces the catalog's.
    let own = backend
        .and_then(|b| b.models.iter().find(|candidate| candidate.id == model))
        .and_then(|model| model.cost.clone());
    let revision = own.as_ref().map_or_else(
        || catalog_pricing_revision().to_owned(),
        custom_pricing_revision,
    );
    // A catalog price of zero says the price is not known, not that the model
    // is free; a zero the owner set on the model means free.
    let price = own.or_else(|| catalog_price(catalog, model).filter(|price| !price.is_zero()));
    Pricing {
        auth: if keyed {
            AuthKind::ApiKey
        } else {
            AuthKind::Keyless
        },
        plan: None,
        billed: if keyed { price.clone() } else { None },
        api_equivalent: price.filter(|price| !price.is_zero()),
        revision,
    }
}

/// `tokens × dollars-per-million-tokens` is exactly micro-dollars. The rates
/// for the request's prompt length apply to all of its tokens.
pub fn micros(usage: &Usage, price: &ModelCost) -> i64 {
    let price = price.rates(
        usage
            .input
            .saturating_add(usage.cache_read)
            .saturating_add(usage.cache_write),
    );
    // Writes of a model without a write price are charged as input. Writes
    // kept for an hour cost twice the input price (Anthropic's rule).
    let write_price = if price.cache_write > 0.0 {
        price.cache_write
    } else {
        price.input
    };
    let hour = usage.cache_write_1h.min(usage.cache_write);
    let total = usage.input as f64 * price.input
        + usage.output as f64 * price.output
        + usage.cache_read as f64 * price.cache_read
        + (usage.cache_write - hour) as f64 * write_price
        + hour as f64 * price.input * 2.0;
    total.round().max(0.0) as i64
}

/// Who a request is charged to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Attribution {
    pub owner: Option<String>,
    pub session: Option<String>,
    pub actor_kind: &'static str,
    pub actor_id: Option<String>,
}

pub fn attribute(
    conn: &Connection,
    node_id: &str,
    node_session: &str,
) -> rusqlite::Result<Attribution> {
    let session: Option<(String, Option<String>)> = conn
        .query_row(
            "SELECT id, owner_user FROM sessions WHERE node_id=?1 AND pi_session_id=?2",
            params![node_id, node_session],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    let Some((session, owner)) = session else {
        return Ok(Attribution {
            owner: None,
            session: None,
            actor_kind: "system",
            actor_id: None,
        });
    };
    let schedule: Option<String> = conn
        .query_row(
            "SELECT schedule_id FROM schedule_runs WHERE session_id=?1 ORDER BY created_at DESC LIMIT 1",
            [&session],
            |r| r.get(0),
        )
        .optional()?;
    // A pot's own session, or a work session it opened, is charged to the pot.
    let (actor_kind, actor_id) = if let Some(pot) = conn
        .query_row(
            "SELECT pot_id FROM pot_runtime WHERE session_id=?1
             UNION SELECT pot_id FROM pot_works WHERE session_id=?1 LIMIT 1",
            [&session],
            |r| r.get::<_, String>(0),
        )
        .optional()?
    {
        ("pot", Some(pot))
    } else if let Some(schedule) = schedule {
        ("schedule", Some(schedule))
    } else {
        ("user", owner.clone())
    };
    Ok(Attribution {
        owner,
        session: Some(session),
        actor_kind,
        actor_id,
    })
}

/// Whether the provider reported nonzero usage for a request. An all-zero
/// report is still an unknown charge for an interrupted request.
pub fn reported(usage: &Usage) -> bool {
    usage
        .input
        .saturating_add(usage.output)
        .saturating_add(usage.cache_read)
        .saturating_add(usage.cache_write)
        > 0
}

/// What was settled about a request when it began.
#[derive(Clone, Debug)]
pub struct Terms {
    /// Its provider may be changed or removed before it is answered.
    pub pricing: Pricing,
    /// The chain of a pot's request.
    pub causal_root: Option<String>,
}

/// Record the finished request `message` ran for Node session `node_session`.
pub fn record(
    app: &AppState,
    terms: &Terms,
    node_id: &str,
    node_session: &str,
    request: &pirc_protocol::InferenceRequest,
    message: &AssistantMessage,
) {
    // An answer without usage still cost something.
    let silent = !reported(&message.usage)
        && !matches!(message.stop_reason, StopReason::Error | StopReason::Aborted);
    let usage = if silent {
        estimate(request, message)
    } else {
        message.usage.clone()
    };
    insert(
        app,
        terms,
        node_id,
        node_session,
        request,
        &usage,
        message.stop_reason,
        silent,
        None,
    );
}

/// Record a connection test the settings page ran for `owner`. It is charged
/// like any request, to the provider as it was tried.
pub fn record_test(app: &AppState, owner: &str, tested: &pirc_providers::backends::Tested) {
    // A test that got no answer in time reported nothing to count.
    let Some(answer) = &tested.tried.answer else {
        return;
    };
    let failed = matches!(answer.stop_reason, StopReason::Error | StopReason::Aborted);
    if failed && !reported(&answer.usage) {
        return;
    }
    let models = pirc_protocol::Models {
        providers: [(tested.provider_id.clone(), tested.provider.clone())]
            .into_iter()
            .collect(),
        default_model: None,
        inference: None,
        compaction_percent: None,
        reply_language: None,
        reply_languages: Default::default(),
    };
    let terms = Terms {
        pricing: pricing_in(&models, &tested.provider_id, &tested.tried.request.model_id),
        causal_root: None,
    };
    let who = Attribution {
        owner: Some(owner.to_owned()),
        session: None,
        actor_kind: "user",
        actor_id: Some(owner.to_owned()),
    };
    let silent = !reported(&answer.usage);
    let usage = if silent {
        estimate(&tested.tried.request, answer)
    } else {
        answer.usage.clone()
    };
    insert(
        app,
        &terms,
        "gateway",
        "settings",
        &tested.tried.request,
        &usage,
        answer.stop_reason,
        silent,
        Some(who),
    );
}

/// A rough count from the size of what was sent and answered, at four bytes
/// to a token.
fn estimate(request: &pirc_protocol::InferenceRequest, message: &AssistantMessage) -> Usage {
    let answer = serde_json::to_vec(&message.content).map_or(0, |bytes| bytes.len());
    let input = u64::try_from(admission::input_bound(request) / 4).unwrap_or(0);
    let output = answer.div_ceil(4) as u64;
    Usage {
        input,
        output,
        cache_read: 0,
        cache_write: 0,
        cache_write_1h: 0,
        total_tokens: input + output,
    }
}

/// Record the usage a stopped, disconnected or timed-out request had already
/// reported. Its outcome is `aborted`.
pub fn record_aborted(
    app: &AppState,
    terms: &Terms,
    node_id: &str,
    node_session: &str,
    request: &pirc_protocol::InferenceRequest,
    usage: &Usage,
) {
    record_usage(
        app,
        terms,
        node_id,
        node_session,
        request,
        usage,
        StopReason::Aborted,
    );
}

pub(crate) fn record_usage(
    app: &AppState,
    terms: &Terms,
    node_id: &str,
    node_session: &str,
    request: &pirc_protocol::InferenceRequest,
    usage: &Usage,
    stop_reason: StopReason,
) {
    insert(
        app,
        terms,
        node_id,
        node_session,
        request,
        usage,
        stop_reason,
        false,
        None,
    );
}

#[allow(clippy::too_many_arguments)]
fn insert(
    app: &AppState,
    terms: &Terms,
    node_id: &str,
    node_session: &str,
    request: &pirc_protocol::InferenceRequest,
    usage: &Usage,
    stop_reason: StopReason,
    estimated: bool,
    // Who to charge, where no session says.
    who: Option<Attribution>,
) {
    let (provider, model) = (request.provider_name.as_str(), request.model_id.as_str());
    let pricing = &terms.pricing;
    let outcome = match stop_reason {
        StopReason::Error => "error",
        StopReason::Aborted => "aborted",
        _ => "ok",
    };
    let db = app.db.lock();
    let who = who.map_or_else(|| attribute(&db, node_id, node_session), Ok);
    let result = who.and_then(|who| {
        db.execute(
            "INSERT INTO usage_events(at,owner_user,session_id,node_id,node_session,actor_kind,actor_id,
              provider,model,auth_kind,plan,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,
              cost_micros,api_equiv_micros,pricing_revision,outcome,purpose,estimated,causal_root)
             VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19,?20,?21,?22)",
            params![
                now_ms(),
                who.owner,
                who.session,
                node_id,
                node_session,
                who.actor_kind,
                who.actor_id,
                provider,
                model,
                pricing.auth.as_str(),
                pricing.plan,
                usage.input as i64,
                usage.output as i64,
                usage.cache_read as i64,
                usage.cache_write as i64,
                pricing.billed.as_ref().map(|price| micros(usage, price)),
                pricing
                    .api_equivalent
                    .as_ref()
                    .map(|price| micros(usage, price)),
                pricing.revision,
                outcome,
                request.purpose.as_str(),
                estimated,
                terms.causal_root,
            ],
        )
    });
    if let Err(error) = result {
        crate::log::warn_event(
            "usage_record_failed",
            format!("could not record model usage: {error}"),
        )
        .emit();
    }
}

#[cfg(test)]
mod tests;
