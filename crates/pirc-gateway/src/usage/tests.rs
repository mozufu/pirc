use super::*;
use crate::app::App;
use crate::db::{Db, Store};
use crate::pots::budget;
use crate::usage::admission::{self, Reservation};
use pirc_protocol::Models;
use serde_json::json;
use std::sync::Arc;

fn app() -> (AppState, tempfile::TempDir) {
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().join("state");
    let env = pirc_config::Env::new(
        [
            (
                "PIRC_NODE_TOKENS",
                r#"{"node":"0123456789abcdef0123456789abcdef"}"#,
            ),
            ("PIRC_TRUSTED_PROXIES", "127.0.0.1"),
            ("PIRC_PROXY_SECRET_REQUIRED", "false"),
            ("PIRC_ALLOWED_ORIGINS", "https://a.example"),
            ("PIRC_ALLOWED_HOSTS", "a.example"),
            ("PIRC_ALLOWED_USERS", "alice"),
            ("PIRC_STATE_DIR", state.to_str().unwrap()),
            ("PIRC_CONFIG_DIR", dir.path().to_str().unwrap()),
            ("PIRC_TIMEZONE", "UTC"),
            ("HOME", "/home/test"),
        ],
        "/work",
    );
    let models: Models = serde_json::from_value(json!({ "providers": {
        "work-anthropic": { "api": "anthropic-messages", "piProvider": "anthropic",
            "baseUrl": "https://api.anthropic.com", "apiKey": "key",
            "models": [{ "id": "claude-fable-5" }, { "id": "claude-haiku-5-5" }] },
        "codex": { "api": "openai-codex-responses", "piProvider": "openai-codex",
            "baseUrl": "https://chatgpt.com/backend-api", "apiKey": "key",
            "models": [
                { "id": "gpt-codex", "contextWindow": 272000, "maxTokens": 128000 },
                { "id": "gpt-capped", "api": "openai-completions",
                  "contextWindow": 128000, "maxTokens": 4000 }] },
        "codex-override": { "api": "openai-responses", "piProvider": "openai",
            "baseUrl": "https://responses.example/v1", "apiKey": "key",
            "models": [{ "id": "gpt-codex-model", "api": "openai-codex-responses",
                         "contextWindow": 272000, "maxTokens": 64000 }] },
        "local": { "api": "openai-completions", "baseUrl": "http://127.0.0.1:1234/v1",
            "models": [{ "id": "llama" }] },
        "custom": { "api": "openai-completions", "baseUrl": "https://llm.example/v1",
            "apiKey": "key", "models": [{ "id": "house-model" }] },
        "priced": { "api": "openai-completions", "piProvider": "openai",
            "baseUrl": "https://priced.example/v1", "apiKey": "key",
            "models": [{ "id": "gpt-6.1-sol", "cost": {
                "input": 1, "output": 2, "cacheRead": 0.5, "cacheWrite": 0,
                "tiers": [{ "inputTokensAbove": 1000, "input": 3, "output": 4,
                            "cacheRead": 1.5, "cacheWrite": 0 }] } }] }
    }}))
    .unwrap();
    let backends = pirc_providers::backends::BackendService::open(&state, models).unwrap();
    let app = App::new(
        pirc_config::GatewayConfig::load(&env).unwrap(),
        Arc::new(Db::memory()),
        backends,
        crate::app::test_modes(),
    );
    (app, dir)
}

fn pot_input(money: u64, tokens: u64) -> crate::pots::store::PotInput {
    serde_json::from_value(json!({
        "profile": { "name": "Tester", "avatarColor": 1 },
        "work": {},
        "permissions": { "reach": "answer", "dm": { "send": "all", "receive": "all" },
            "maxConcurrentWorks": 0,
            "budgetMoneyMonthMicros": money, "budgetTokensDay": tokens },
        "models": { "main": { "provider": "work-anthropic", "model": "claude-fable-5" },
            "thinking": "off" }
    }))
    .unwrap()
}

fn owner_caps(app: &AppState, money: u64, tokens: u64) {
    app.db
        .lock()
        .execute(
            "INSERT INTO pot_settings(owner_user,cap_money_month_micros,cap_tokens_day)
             VALUES('alice',?1,?2)
             ON CONFLICT(owner_user) DO UPDATE SET
               cap_money_month_micros=?1,cap_tokens_day=?2",
            rusqlite::params![money as i64, tokens as i64],
        )
        .unwrap();
}

/// A pot whose own session is `remote`, exactly as `runtime` allocates it.
fn pot_session(app: &AppState, remote: &str, money: u64, tokens: u64) -> String {
    let session = session(app, remote);
    let pot =
        crate::pots::store::create(&mut app.db.lock(), "alice", pot_input(money, tokens)).unwrap();
    app.db
        .lock()
        .execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            rusqlite::params![session, pot.id],
        )
        .unwrap();
    pot.id
}

fn inference(
    provider: &str,
    model: &str,
    max_tokens: Option<u64>,
) -> pirc_protocol::InferenceRequest {
    pirc_protocol::InferenceRequest {
        purpose: Default::default(),
        provider_name: provider.into(),
        model_id: model.into(),
        system_prompt: "x".repeat(400),
        messages: Vec::new(),
        tools: Vec::new(),
        thinking: pirc_protocol::ThinkingLevel::Off,
        session_id: "agent-chosen".into(),
        max_tokens,
        tool_choice: None,
    }
}

fn answer(input: u64, output: u64) -> AssistantMessage {
    serde_json::from_value(json!({
        "role": "assistant", "content": [{ "type": "text", "text": "ok" }],
        "api": "anthropic-messages", "provider": "work-anthropic", "model": "claude-fable-5",
        "usage": { "input": input, "output": output, "cacheRead": 0, "cacheWrite": 0,
                   "totalTokens": input + output },
        "stopReason": "stop", "timestamp": 1
    }))
    .unwrap()
}

fn session(app: &AppState, remote: &str) -> String {
    let db = app.db.lock();
    db.sync_remote_workspaces(
        "node",
        &[(
            "repo".into(),
            "Repo".into(),
            pirc_protocol::ModeId::new("directory").unwrap(),
        )],
    )
    .unwrap();
    db.create_session(
        "node:repo",
        &format!("node://node/{remote}"),
        "node",
        remote,
        "alice",
    )
    .unwrap()
    .id
}

/// Record at the price in force now.
fn record(
    app: &AppState,
    node_id: &str,
    node_session: &str,
    request: &pirc_protocol::InferenceRequest,
    message: &AssistantMessage,
) {
    let terms = Terms {
        pricing: pricing(app, &request.provider_name, &request.model_id),
        causal_root: None,
    };
    super::record(app, &terms, node_id, node_session, request, message);
}

fn usage(input: u64, output: u64, cache_read: u64, cache_write: u64) -> Usage {
    Usage {
        input,
        output,
        cache_read,
        cache_write,
        cache_write_1h: 0,
        total_tokens: input + output + cache_read + cache_write,
    }
}

#[test]
fn micro_dollars_are_tokens_times_dollars_per_million() {
    let price = ModelCost {
        input: 10.0,
        output: 50.0,
        cache_read: 1.0,
        cache_write: 12.5,
        tiers: vec![],
    };
    // 1,000 input tokens at $10/M is $0.01 = 10,000 micro-dollars.
    assert_eq!(micros(&usage(1_000, 0, 0, 0), &price), 10_000);
    assert_eq!(
        micros(&usage(1_000, 200, 3_000, 40), &price),
        10_000 + 10_000 + 3_000 + 500
    );
    assert_eq!(micros(&usage(0, 0, 0, 0), &price), 0);
}

#[test]
fn cache_writes_are_priced_by_how_long_they_are_kept() {
    let price = |cache_write| ModelCost {
        input: 10.0,
        output: 50.0,
        cache_read: 1.0,
        cache_write,
        tiers: vec![],
    };
    let written = |hour| Usage {
        cache_write_1h: hour,
        ..usage(0, 0, 0, 1_000)
    };
    assert_eq!(micros(&written(0), &price(12.5)), 12_500);
    // An hour costs twice the input price.
    assert_eq!(micros(&written(400), &price(12.5)), 600 * 125 / 10 + 8_000);
    assert_eq!(micros(&written(1_000), &price(12.5)), 20_000);
    // A model without a write price charges writes as input.
    assert_eq!(micros(&written(0), &price(0.0)), 10_000);
}

#[test]
fn backends_are_priced_by_how_they_are_paid() {
    let (app, _dir) = app();
    let keyed = pricing(&app, "work-anthropic", "claude-fable-5");
    assert_eq!(keyed.auth, AuthKind::ApiKey);
    assert_eq!(keyed.plan, None);
    assert!(keyed.billed.is_some());
    assert_eq!(keyed.billed, keyed.api_equivalent);

    let subscription = pricing(&app, "oauth:github-copilot", "claude-fable-5");
    assert_eq!(subscription.auth, AuthKind::Subscription);
    assert_eq!(subscription.plan.as_deref(), Some("GitHub Copilot"));
    assert_eq!(subscription.billed, None);
    assert_eq!(subscription.api_equivalent, keyed.billed);

    let local = pricing(&app, "local", "llama");
    assert_eq!(local.auth, AuthKind::Keyless);
    assert_eq!((local.billed, local.api_equivalent), (None, None));

    let custom = pricing(&app, "custom", "house-model");
    assert_eq!(custom.auth, AuthKind::ApiKey);
    assert_eq!((custom.billed, custom.api_equivalent), (None, None));
}

#[test]
fn attribution_uses_the_gateway_session_and_its_origin() {
    let (app, _dir) = app();
    let plain = session(&app, "remote-plain");
    let scheduled = session(&app, "remote-scheduled");
    {
        let db = app.db.lock();
        db.execute(
            "INSERT INTO schedule_runs(id,schedule_id,owner_user,due_at,status,session_id,created_at)
             VALUES('run','schedule-1','alice',1,'running',?1,1)",
            [&scheduled],
        )
        .unwrap();
    }
    let db = app.db.lock();
    let who = attribute(&db, "node", "remote-plain").unwrap();
    assert_eq!(
        who,
        Attribution {
            owner: Some("alice".into()),
            session: Some(plain),
            actor_kind: "user",
            actor_id: Some("alice".into()),
        }
    );
    let who = attribute(&db, "node", "remote-scheduled").unwrap();
    assert_eq!(
        (who.actor_kind, who.actor_id.as_deref()),
        ("schedule", Some("schedule-1"))
    );
    // A pot's own session is charged to the pot, whose id comes from the
    // session mapping and never from the agent.
    drop(db);
    let pot = pot_session(&app, "remote-pot", 1_000_000, 1_000_000);
    let db = app.db.lock();
    let who = attribute(&db, "node", "remote-pot").unwrap();
    assert_eq!(
        (
            who.owner.as_deref(),
            who.actor_kind,
            who.actor_id.as_deref()
        ),
        (Some("alice"), "pot", Some(pot.as_str()))
    );
    // Work a pot opened is charged to that pot too.
    drop(db);
    let work = session(&app, "remote-work");
    app.db
        .lock()
        .execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,
               model,state,created_at,updated_at)
             VALUES('work-1','alice',?1,?2,'node:repo','Nightly','work-anthropic',
               'claude-fable-5','open',1,1)",
            rusqlite::params![pot, work],
        )
        .unwrap();
    let db = app.db.lock();
    let who = attribute(&db, "node", "remote-work").unwrap();
    assert_eq!(
        (
            who.owner.as_deref(),
            who.actor_kind,
            who.actor_id.as_deref()
        ),
        (Some("alice"), "pot", Some(pot.as_str()))
    );
    // The same remote ID on another Node is not this session.
    let who = attribute(&db, "other-node", "remote-plain").unwrap();
    assert_eq!((who.owner, who.actor_kind), (None, "system"));
}

/// auth_kind, plan, cost, API-equivalent, outcome, actor kind/purpose.
type Row = (
    String,
    Option<String>,
    Option<i64>,
    Option<i64>,
    String,
    String,
);

#[test]
fn every_finished_request_is_recorded_once_with_its_price() {
    let (app, _dir) = app();
    session(&app, "remote");
    let mut message: AssistantMessage = serde_json::from_value(json!({
        "role": "assistant", "content": [{ "type": "text", "text": "ok" }],
        "api": "anthropic-messages", "provider": "oauth:github-copilot", "model": "claude-fable-5",
        "usage": { "input": 1000, "output": 100, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 1100,
                   "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0 } },
        "stopReason": "stop", "timestamp": 1
    }))
    .unwrap();
    use pirc_protocol::RequestPurpose;
    let request = |provider: &str, purpose| pirc_protocol::InferenceRequest {
        purpose,
        provider_name: provider.into(),
        model_id: "claude-fable-5".into(),
        system_prompt: String::new(),
        messages: Vec::new(),
        tools: Vec::new(),
        thinking: pirc_protocol::ThinkingLevel::Off,
        // The agent's own label; attribution uses the Node session instead.
        session_id: "agent-chosen".into(),
        max_tokens: None,
        tool_choice: None,
    };
    let turn = request("oauth:github-copilot", RequestPurpose::Turn);
    record(&app, "node", "remote", &turn, &message);
    message.stop_reason = StopReason::Error;
    let title = request("work-anthropic", RequestPurpose::Title);
    record(&app, "node", "remote", &title, &message);

    let db = app.db.lock();
    let rows: Vec<Row> = db
        .prepare(
            "SELECT auth_kind,plan,cost_micros,api_equiv_micros,outcome,actor_kind||'/'||purpose
             FROM usage_events ORDER BY id",
        )
        .unwrap()
        .query_map([], |r| {
            Ok((
                r.get(0)?,
                r.get(1)?,
                r.get(2)?,
                r.get(3)?,
                r.get(4)?,
                r.get(5)?,
            ))
        })
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    // claude-fable-5: $10/M input, $50/M output.
    let price = 1_000 * 10 + 100 * 50;
    assert_eq!(
        rows,
        vec![
            (
                "subscription".into(),
                Some("GitHub Copilot".into()),
                None,
                Some(price),
                "ok".into(),
                "user/turn".into()
            ),
            (
                "api_key".into(),
                None,
                Some(price),
                Some(price),
                "error".into(),
                "user/title".into()
            ),
        ]
    );
    let subscription_with_cost = db.execute(
        "INSERT INTO usage_events(at,node_id,node_session,actor_kind,provider,model,auth_kind,plan,
          input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,cost_micros,outcome)
         VALUES(1,'n','s','user','p','m','subscription','Plan',0,0,0,0,5,'ok')",
        [],
    );
    assert!(
        subscription_with_cost.is_err(),
        "subscriptions are never billed per token"
    );
}

#[test]
fn days_follow_the_requested_zone_through_daylight_saving() {
    let date = |text| chrono::NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap();
    let days =
        api::day_bounds_for_tests(date("2026-03-07"), date("2026-03-09"), "America/New_York");
    let hours: Vec<i64> = days.iter().map(|(_, s, e)| (e - s) / 3_600_000).collect();
    // 2026-03-08 is 23 hours long in New York.
    assert_eq!(hours, vec![24, 23, 24]);
    assert_eq!(days[0].0, "2026-03-07");
    // Midnight UTC+8 on 2026-11-24 is 16:00 UTC the day before.
    let taipei = api::day_bounds_for_tests(date("2026-11-24"), date("2026-11-24"), "Asia/Taipei");
    assert_eq!(taipei[0].1, 1_763_913_600_000 + 365 * 86_400_000);
}

#[test]
fn the_report_is_owner_scoped_and_keeps_subscriptions_apart() {
    let (app, _dir) = app();
    let db = app.db.lock();
    let insert = |owner: &str,
                  at: i64,
                  auth: &str,
                  plan: Option<&str>,
                  cost: Option<i64>,
                  equiv: Option<i64>| {
        db.execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,provider,model,
              auth_kind,plan,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,cost_micros,
              api_equiv_micros,outcome,purpose)
             VALUES(?1,?2,'n','s','user',?2,'p','m',?3,?4,100,10,0,0,?5,?6,'ok','turn')",
            rusqlite::params![at, owner, auth, plan, cost, equiv],
        )
        .unwrap();
    };
    let day = 86_400_000;
    insert("alice", 10, "api_key", None, Some(500), Some(500));
    insert(
        "alice",
        day + 10,
        "subscription",
        Some("Plan"),
        None,
        Some(700),
    );
    insert("alice", day + 20, "keyless", None, None, None);
    insert("bob", 30, "api_key", None, Some(9_999), Some(9_999));
    let days = vec![
        ("d1".to_owned(), 0, day),
        ("d2".to_owned(), day, 2 * day),
        ("d3".to_owned(), 2 * day, 3 * day),
    ];
    let report = api::report(&db, "alice", &days).unwrap();
    let requests: Vec<i64> = report["days"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| d["requests"].as_i64().unwrap())
        .collect();
    assert_eq!(requests, vec![1, 2, 0]);
    assert_eq!(report["total"]["billedMicros"], 500);
    assert_eq!(report["total"]["subscriptionApiEquivalentMicros"], 700);
    assert_eq!(report["total"]["subscriptionTokens"], 110);
    assert_eq!(report["total"]["tokens"]["total"], 330);
    // The last day had nothing.
    assert_eq!(report["streakDays"], 0);
    assert_eq!(report["byModel"].as_array().unwrap().len(), 3);
    assert_eq!(report["byPurpose"][0]["purpose"], "turn");
    let streak = api::report(&db, "alice", &days[..2]).unwrap();
    assert_eq!(streak["streakDays"], 2);
}

fn reservation(
    id: &str,
    owner: &str,
    pot: &str,
    windows: budget::Windows,
    money: i64,
    tokens: i64,
) -> Reservation {
    Reservation {
        id: id.into(),
        owner: owner.into(),
        pot_id: pot.into(),
        node_id: "node".into(),
        node_session: "remote".into(),
        root_id: None,
        windows,
        money_micros: money,
        tokens,
        price: pirc_providers::ModelCost {
            input: 10.0,
            output: 50.0,
            cache_read: 1.0,
            cache_write: 12.5,
            tiers: vec![],
        },
        pricing_revision: "old".into(),
    }
}

#[test]
fn a_pot_request_is_reserved_admitted_and_reconciled_to_actual_usage() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 1_000_000, 1_000_000);
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .expect("pot requests are admitted");
    assert!(reservation.money_micros > 0);
    assert!(reservation.tokens > 0);
    assert_eq!(
        app.db
            .lock()
            .query_row(
                "SELECT count(*) FROM budget_reservations WHERE state='held'",
                [],
                |r| r.get::<_, i64>(0)
            )
            .unwrap(),
        1
    );
    let message = answer(1_000, 100);
    record(&app, "node", "remote-pot", &request, &message);
    admission::finish(&app, &reservation, &message);
    let db = app.db.lock();
    let (state, money, tokens): (String, i64, i64) = db
        .query_row(
            "SELECT state,actual_money_micros,actual_tokens FROM budget_reservations WHERE id=?1",
            [&reservation.id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!((state.as_str(), tokens), ("settled", 1_100));
    // $10/M input + $50/M output at the accepted price.
    assert_eq!(money, 15_000);
    let status = budget::status(&db, "alice", &pot, reservation.windows).unwrap();
    assert_eq!(status["money"]["usedMicros"], 15_000);
    assert_eq!(status["money"]["reservedMicros"], 0);
    assert_eq!(status["money"]["remainingMicros"], 985_000);
}

#[test]
fn an_uncapped_codex_request_reserves_the_models_output_limit() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    pot_session(&app, "remote-pot", 10_000_000, 100_000_000);
    // Codex never sends max_output_tokens, so a main request's lower dynamic
    // cap cannot lower the pot bound below the model's configured output.
    let codex = inference("codex", "gpt-codex", Some(1_000));
    let reservation = admission::begin(&app, "node", "remote-pot", &codex)
        .unwrap()
        .unwrap();
    assert_eq!(reservation.tokens, admission::input_bound(&codex) + 128_000);
    admission::cancel(&app, Some(&reservation));

    // A model-level Codex route overrides its provider's wire API.
    let overridden = inference("codex-override", "gpt-codex-model", Some(1_000));
    let reservation = admission::begin(&app, "node", "remote-pot", &overridden)
        .unwrap()
        .unwrap();
    assert_eq!(
        reservation.tokens,
        admission::input_bound(&overridden) + 64_000
    );
    admission::cancel(&app, Some(&reservation));

    // A model-level non-Codex override still honors the request cap.
    let capped_override = inference("codex", "gpt-capped", Some(1_000));
    let reservation = admission::begin(&app, "node", "remote-pot", &capped_override)
        .unwrap()
        .unwrap();
    assert_eq!(
        reservation.tokens,
        admission::input_bound(&capped_override) + 1_000
    );
    admission::cancel(&app, Some(&reservation));

    let capped = inference("custom", "house-model", Some(1_000));
    let reservation = admission::begin(&app, "node", "remote-pot", &capped)
        .unwrap()
        .unwrap();
    assert_eq!(reservation.tokens, admission::input_bound(&capped) + 1_000);
}

#[test]
fn a_pots_work_session_spends_that_pots_budget() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 1_000_000, 1_000_000);
    let work = session(&app, "remote-work");
    app.db
        .lock()
        .execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,
               model,state,created_at,updated_at)
             VALUES('work-1','alice',?1,?2,'node:repo','Nightly','work-anthropic',
               'claude-fable-5','open',1,1)",
            rusqlite::params![pot, work],
        )
        .unwrap();
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-work", &request)
        .unwrap()
        .expect("work a pot opened is admitted");
    assert_eq!(reservation.pot_id, pot);
    assert!(reservation.money_micros > 0);
}

#[test]
fn an_exhausted_cap_refuses_typed_and_logs_once_per_window() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 1, 1_000_000);
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let error = admission::begin(&app, "node", "remote-pot", &request).unwrap_err();
    assert_eq!(error.code, "budget_exhausted");
    assert_eq!(error.details.as_ref().unwrap()["scope"], "pot");
    assert_eq!(error.details.as_ref().unwrap()["unit"], "money");
    // The same refusal in this window does not log again.
    for _ in 0..3 {
        let _ = admission::begin(&app, "node", "remote-pot", &request);
    }
    let rows: i64 = app
        .db
        .lock()
        .query_row(
            "SELECT count(*) FROM pot_activity WHERE kind='budget_exhausted'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(rows, 1);
    // Tokens are checked on their own cap.
    app.db
        .lock()
        .execute(
            "UPDATE pot_permissions SET budget_money_month_micros=1000000,budget_tokens_day=1 WHERE pot_id=?1",
            [&pot],
        )
        .unwrap();
    let error = admission::begin(&app, "node", "remote-pot", &request).unwrap_err();
    assert_eq!(error.details.as_ref().unwrap()["unit"], "tokens");
    // The owner's cap refuses every pot.
    app.db
        .lock()
        .execute(
            "UPDATE pot_permissions SET budget_money_month_micros=1000000,budget_tokens_day=1000000 WHERE pot_id=?1",
            [&pot],
        )
        .unwrap();
    owner_caps(&app, 1, 100_000_000);
    let error = admission::begin(&app, "node", "remote-pot", &request).unwrap_err();
    assert_eq!(error.details.as_ref().unwrap()["scope"], "owner");
    assert_eq!(error.details.as_ref().unwrap()["unit"], "money");
}

#[test]
fn a_pot_without_limits_is_admitted_until_an_owner_cap() {
    let (app, _dir) = app();
    let pot = pot_session(&app, "remote-pot", 1, 1);
    app.db
        .lock()
        .execute(
            "UPDATE pot_permissions SET budget_money_month_micros=NULL,budget_tokens_day=NULL
             WHERE pot_id=?1",
            [&pot],
        )
        .unwrap();
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .expect("admitted and reserved");
    assert_eq!(reservation.pot_id, pot);
    for (money, tokens, unit) in [(1, 0, "money"), (0, 1, "tokens")] {
        owner_caps(&app, money, tokens);
        let error = admission::begin(&app, "node", "remote-pot", &request).unwrap_err();
        assert_eq!(error.code, "budget_exhausted");
        assert_eq!(error.details.as_ref().unwrap()["scope"], "owner");
        assert_eq!(error.details.as_ref().unwrap()["unit"], unit);
    }
}

#[tokio::test]
async fn a_refused_admission_pushes_the_owner_once_per_cap_and_window() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 0, 1_000_000);
    let request = inference("work-anthropic", "claude-fable-5", Some(100));

    let (url, service) = crate::push::tests::push_service().await;
    let alice = crate::push::tests::Subscriber::new();
    let push = std::sync::Arc::new(crate::push::Push::new(
        app.db.clone(),
        crate::push::generate_vapid_keys(),
        "mailto:ops@example.com".into(),
        true,
    ));
    push.subscribe(
        "alice",
        &crate::push::tests::input(&format!("{url}/alice"), alice.keys(), "unifiedpush", None),
        None,
    )
    .unwrap();
    app.slots.set(push);
    let activity_hits = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let thread_hits = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let activity = activity_hits.clone();
    let threads = thread_hits.clone();
    let _activity_guard = app.hints.activity.add(
        "alice".into(),
        std::sync::Arc::new(move || {
            activity.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        }),
    );
    let _thread_guard = app.hints.threads.add(
        "alice".into(),
        std::sync::Arc::new(move || {
            threads.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        }),
    );

    for _ in 0..2 {
        let error = admission::begin(&app, "node", "remote-pot", &request).unwrap_err();
        assert_eq!(error.code, "budget_exhausted");
    }
    assert_eq!(activity_hits.load(std::sync::atomic::Ordering::Relaxed), 1);
    assert_eq!(thread_hits.load(std::sync::atomic::Ordering::Relaxed), 1);
    for _ in 0..100 {
        if !service.lock().unwrap().received.is_empty() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
    let received = service.lock().unwrap().received.clone();
    assert_eq!(received.len(), 1, "one push per cap and window");
    let payload = alice.read(&received[0].2);
    assert_eq!(payload["category"], "needs_you");
    let thread: String = app
        .db
        .lock()
        .query_row(
            "SELECT id FROM threads
             WHERE owner_user='alice' AND kind='direct' AND pot_a=?1",
            [&pot],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(
        payload["target"],
        json!({ "potId": pot, "threadId": thread })
    );
}

#[test]
fn subscriptions_count_against_money_only_with_api_equivalent_accounting() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let _pot = pot_session(&app, "remote-pot", 10_000_000, 100_000_000);
    let request = inference("oauth:github-copilot", "claude-fable-5", Some(100));
    let without = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    assert_eq!(
        without.money_micros, 0,
        "not counted until the user opts in"
    );
    assert!(without.tokens > 0, "token caps always apply");
    admission::keep_unknown(&app, Some(&without));

    app.db
        .lock()
        .execute(
            "UPDATE pot_settings SET count_subscription_money=1 WHERE owner_user='alice'",
            [],
        )
        .unwrap();
    let with = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    assert!(with.money_micros > 0, "counted at API-equivalent prices");
    // It is a reservation against the pot, not a billed row.
    let billed: i64 = app
        .db
        .lock()
        .query_row(
            "SELECT count(*) FROM usage_events WHERE cost_micros IS NOT NULL",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(billed, 0);
}

#[test]
fn a_price_change_does_not_reprice_stored_rows_or_an_accepted_reservation() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 1_000_000, 1_000_000);
    let windows = budget::windows("UTC", now_ms());
    app.db
        .lock()
        .execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,provider,
               model,auth_kind,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,
               cost_micros,pricing_revision,outcome)
             VALUES(?1,'alice','node','past','pot',?2,'work-anthropic','claude-fable-5','api_key',
               100,10,0,0,500,'1.0.0','ok')",
            rusqlite::params![now_ms(), pot],
        )
        .unwrap();
    let held = reservation("resv-old", "alice", &pot, windows, 300, 10);
    admission::reserve(&app.db.lock(), &held).unwrap();
    let db = app.db.lock();
    assert_eq!(
        budget::money_used(
            &db,
            "alice",
            Some(&pot),
            windows.month_start,
            windows.month_end,
            false
        )
        .unwrap(),
        500
    );
    assert_eq!(
        budget::money_reserved(&db, "alice", Some(&pot), windows.month_start).unwrap(),
        300
    );
    let status = budget::status(&db, "alice", &pot, windows).unwrap();
    assert_eq!(status["money"]["remainingMicros"], 1_000_000 - 800);
    // The accepted reservation keeps its own prices, whatever the catalog
    // says later.
    let usage = usage(1_000, 100, 0, 0);
    assert_eq!(admission::actual_money(&held, &usage), 15_000);
    let stored: i64 = db
        .query_row(
            "SELECT cost_micros FROM usage_events WHERE node_session='past'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(stored, 500, "past rows are never repriced");
}

#[test]
fn two_concurrent_requests_near_a_cap_cannot_both_pass() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let pot = {
        let db = Db::open(&path).unwrap();
        let mut conn = db.lock();
        let pot =
            crate::pots::store::create(&mut conn, "alice", pot_input(1_000, 10_000_000)).unwrap();
        conn.execute(
            "INSERT INTO pot_settings(owner_user,cap_money_month_micros,cap_tokens_day)
             VALUES('alice',1000000,100000000)",
            [],
        )
        .unwrap();
        pot.id
    };
    let windows = budget::windows("UTC", now_ms());
    let barrier = Arc::new(std::sync::Barrier::new(2));
    let run = |id: &'static str| {
        let path = path.clone();
        let pot = pot.clone();
        let barrier = barrier.clone();
        std::thread::spawn(move || {
            let conn = rusqlite::Connection::open(&path).unwrap();
            conn.busy_timeout(std::time::Duration::from_secs(10))
                .unwrap();
            let held = reservation(id, "alice", &pot, windows, 800, 10);
            barrier.wait();
            admission::reserve(&conn, &held).unwrap()
        })
    };
    let first = run("resv-a");
    let second = run("resv-b");
    let results = [first.join().unwrap(), second.join().unwrap()];
    let refused: Vec<_> = results.iter().filter(|result| result.is_some()).collect();
    assert_eq!(
        refused.len(),
        1,
        "only one of two 800-micro requests fits 1,000"
    );
    assert_eq!(refused[0].unwrap().scope, budget::Scope::Pot);
    assert_eq!(refused[0].unwrap().unit, budget::Unit::Money);
    let held: i64 = rusqlite::Connection::open(&path)
        .unwrap()
        .query_row(
            "SELECT count(*) FROM budget_reservations WHERE state='held'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(held, 1);
}

/// Catalog `claude-haiku-5-5`: $0.10 / $0.50 / $0.01 / $0.125 per million up
/// to a 100,000-token prompt, five times that above it.
const HAIKU: &str = "claude-haiku-5-5";

/// A response whose prompt is `input + cache_read + cache_write` tokens.
fn split_answer(input: u64, output: u64, cache_read: u64, cache_write: u64) -> AssistantMessage {
    let mut message = answer(input, output);
    message.usage = usage(input, output, cache_read, cache_write);
    message
}

/// `(input, cache read, cache write, micro-dollars)` with 1,000 output tokens:
/// a prompt just below the limit, at it, and just above it.
const AROUND_THE_LIMIT: [(u64, u64, u64, i64); 3] = [
    // 99,999: 1,000 + 799.99 + 1,250 + 500.
    (10_000, 79_999, 10_000, 3_550),
    // 100,000: 1,000 + 800 + 1,250 + 500.
    (10_000, 80_000, 10_000, 3_550),
    // 100,001, so five times each: 5,000 + 4,000.05 + 6,250 + 2,500.
    (10_000, 80_001, 10_000, 17_750),
];

#[test]
fn the_whole_prompt_with_its_cache_picks_the_price_tier() {
    let (app, _dir) = app();
    let price = pricing(&app, "work-anthropic", HAIKU).billed.unwrap();
    for (input, cache_read, cache_write, expected) in AROUND_THE_LIMIT {
        assert_eq!(
            micros(&usage(input, 1_000, cache_read, cache_write), &price),
            expected,
            "{}",
            input + cache_read + cache_write
        );
    }
    // The answer's length never moves a request into a tier.
    assert_eq!(micros(&usage(100_000, 200_000, 0, 0), &price), 110_000);
}

#[test]
fn each_row_keeps_the_cost_of_its_tier_and_the_summary_adds_them() {
    let (app, _dir) = app();
    session(&app, "remote");
    for provider in ["work-anthropic", "oauth:github-copilot"] {
        let request = inference(provider, HAIKU, None);
        for (input, cache_read, cache_write, _) in AROUND_THE_LIMIT {
            let message = split_answer(input, 1_000, cache_read, cache_write);
            record(&app, "node", "remote", &request, &message);
        }
    }
    let db = app.db.lock();
    let rows: Vec<(Option<i64>, Option<i64>, String)> = db
        .prepare(
            "SELECT cost_micros,api_equiv_micros,pricing_revision FROM usage_events ORDER BY id",
        )
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    let revision = pirc_providers::catalog_pricing_revision();
    let expected: Vec<_> = AROUND_THE_LIMIT
        .iter()
        .map(|row| (Some(row.3), Some(row.3), revision.to_owned()))
        // A subscription is never billed; its estimate has the same tiers.
        .chain(
            AROUND_THE_LIMIT
                .iter()
                .map(|row| (None, Some(row.3), revision.to_owned())),
        )
        .collect();
    assert_eq!(rows, expected);
    let now = now_ms();
    let report = api::report(
        &db,
        "alice",
        &[("today".to_owned(), now - 60_000, now + 60_000)],
    )
    .unwrap();
    assert_eq!(report["total"]["billedMicros"], 24_850);
    assert_eq!(report["total"]["subscriptionApiEquivalentMicros"], 24_850);
    assert_eq!(report["pricingRevision"], revision);
}

/// A request whose input bound is exactly `bound` tokens: its prompt bytes,
/// two empty lists and 64 for the one item.
fn bounded(provider: &str, model: &str, bound: usize) -> pirc_protocol::InferenceRequest {
    let mut request = inference(provider, model, Some(1_000));
    request.system_prompt = "x".repeat(bound - 68);
    assert_eq!(admission::input_bound(&request), bound as i64);
    request
}

#[test]
fn a_reservation_holds_the_dearest_price_the_prompt_can_reach() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    pot_session(&app, "remote-pot", 10_000_000, 100_000_000);
    // Input at the cache write rate, the dearest, and 1,000 of output.
    for (bound, held) in [
        (99_999, 13_000),  // 12,499.875 + 500
        (100_000, 13_000), // 12,500 + 500
        (100_001, 65_001), // 62,500.625 + 2,500
    ] {
        let request = bounded("work-anthropic", HAIKU, bound);
        let reservation = admission::begin(&app, "node", "remote-pot", &request)
            .unwrap()
            .unwrap();
        assert_eq!(reservation.money_micros, held, "{bound}");
        // Settlement charges the tier the request really reached, whatever
        // was held.
        for (input, cache_read, cache_write, cost) in AROUND_THE_LIMIT {
            let used = usage(input, 1_000, cache_read, cache_write);
            assert_eq!(admission::actual_money(&reservation, &used), cost);
        }
        admission::cancel(&app, Some(&reservation));
    }

    // Held above the limit, answered below it.
    let request = bounded("work-anthropic", HAIKU, 100_001);
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    admission::finish(&app, &reservation, &split_answer(100, 10, 900, 0));
    let (money, revision): (i64, String) = app
        .db
        .lock()
        .query_row(
            "SELECT actual_money_micros,pricing_revision FROM budget_reservations WHERE id=?1",
            [&reservation.id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    // 100 input at $0.10, 900 cache read at $0.01, 10 output at $0.50.
    assert_eq!(money, 24);
    assert_eq!(revision, pirc_providers::catalog_pricing_revision());
}

#[test]
fn a_cap_refuses_a_request_that_could_reach_the_dearer_tier() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    pot_session(&app, "remote-pot", 20_000, 100_000_000);
    let below = bounded("work-anthropic", HAIKU, 100_000);
    let held = admission::begin(&app, "node", "remote-pot", &below)
        .unwrap()
        .unwrap();
    admission::cancel(&app, Some(&held));
    let above = bounded("work-anthropic", HAIKU, 100_001);
    let error = admission::begin(&app, "node", "remote-pot", &above).unwrap_err();
    assert_eq!(error.details.as_ref().unwrap()["unit"], "money");
}

#[test]
fn a_price_from_models_json_replaces_the_catalog_and_has_its_own_revision() {
    let (app, _dir) = app();
    session(&app, "remote");
    let own = pricing(&app, "priced", "gpt-6.1-sol");
    let price = own.billed.clone().unwrap();
    assert_eq!((price.input, price.tiers.len()), (1.0, 1));
    assert_ne!(
        Some(&price),
        catalog_price("openai", "gpt-6.1-sol").as_ref()
    );
    assert!(own.revision.starts_with("custom-"), "{}", own.revision);
    assert_eq!(own.api_equivalent, own.billed);

    let request = inference("priced", "gpt-6.1-sol", None);
    record(
        &app,
        "node",
        "remote",
        &request,
        &split_answer(500, 100, 500, 0),
    );
    record(
        &app,
        "node",
        "remote",
        &request,
        &split_answer(501, 100, 500, 0),
    );
    let rows: Vec<(i64, String)> = app
        .db
        .lock()
        .prepare("SELECT cost_micros,pricing_revision FROM usage_events ORDER BY id")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    // 500 + 250 + 200, then 1,503 + 750 + 400.
    assert_eq!(
        rows,
        vec![(950, own.revision.clone()), (2_653, own.revision.clone())]
    );

    let mut changed = (*app.backends.merged()).clone();
    let model = &mut changed.providers["priced"].models[0];
    model.cost.as_mut().unwrap().tiers[0].output = 5.0;
    assert_ne!(
        pricing_in(&changed, "priced", "gpt-6.1-sol").revision,
        own.revision
    );
}

/// One scripted provider response: `chunks` are sent as raw SSE, then the
/// stream ends or stays open forever.
struct ScriptedModel {
    chunks: Vec<String>,
    hang: bool,
    calls: std::sync::atomic::AtomicUsize,
}

async fn scripted_model(chunks: Vec<String>, hang: bool) -> (String, Arc<ScriptedModel>) {
    use axum::extract::State;
    use axum::response::IntoResponse;
    async fn handle(State(model): State<Arc<ScriptedModel>>) -> axum::response::Response {
        model
            .calls
            .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let chunks = model.chunks.clone();
        let hang = model.hang;
        let stream =
            futures_util::stream::unfold((chunks, 0usize), move |(chunks, index)| async move {
                if let Some(chunk) = chunks.get(index).cloned() {
                    Some((
                        Ok::<_, std::convert::Infallible>(axum::body::Bytes::from(chunk)),
                        (chunks, index + 1),
                    ))
                } else if hang {
                    std::future::pending::<()>().await;
                    unreachable!()
                } else {
                    None
                }
            });
        (
            [(axum::http::header::CONTENT_TYPE, "text/event-stream")],
            axum::body::Body::from_stream(stream),
        )
            .into_response()
    }
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let model = Arc::new(ScriptedModel {
        chunks,
        hang,
        calls: std::sync::atomic::AtomicUsize::new(0),
    });
    let router = axum::Router::new()
        .fallback(handle)
        .with_state(model.clone());
    tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });
    (base, model)
}

async fn charging_app(base: &str) -> (AppState, tempfile::TempDir, String) {
    let (app, dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 10_000_000, 100_000_000);
    let mut models = (*app.backends.merged()).clone();
    models.providers.get_mut("work-anthropic").unwrap().base_url = base.to_owned();
    app.backends.set_baseline(models);
    (app, dir, pot)
}

fn sse(event: &str, data: serde_json::Value) -> String {
    format!("event: {event}\ndata: {data}\n\n")
}

fn usage_start() -> String {
    sse(
        "message_start",
        json!({
            "type": "message_start",
            "message": {
                "id": "msg_1", "type": "message", "role": "assistant",
                "content": [], "stop_reason": null,
                "usage": {
                    "input_tokens": 1000, "cache_read_input_tokens": 4000,
                    "cache_creation_input_tokens": 200, "output_tokens": 1
                }
            }
        }),
    )
}

fn content_start() -> String {
    sse(
        "content_block_start",
        json!({
            "type": "content_block_start", "index": 0,
            "content_block": { "type": "text", "text": "" }
        }),
    )
}

/// The ledger has one aborted row with the reported part, and the
/// reservation settled at its price.
fn partial_aborted(app: &AppState) {
    let db = app.db.lock();
    let rows: Vec<(i64, i64, i64, i64, i64, String)> = db
        .prepare(
            "SELECT input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,
                    cost_micros,outcome FROM usage_events ORDER BY id",
        )
        .unwrap()
        .query_map([], |r| {
            Ok((
                r.get(0)?,
                r.get(1)?,
                r.get(2)?,
                r.get(3)?,
                r.get(4)?,
                r.get(5)?,
            ))
        })
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(rows, vec![(1000, 1, 4000, 200, 16_550, "aborted".into())]);
    let (state, money, tokens): (String, i64, i64) = db
        .query_row(
            "SELECT state,actual_money_micros,actual_tokens FROM budget_reservations",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!((state.as_str(), money, tokens), ("settled", 16_550, 5201));
}

#[tokio::test]
async fn a_stopped_request_records_usage_reported_before_text_once_and_settles() {
    let (base, model) = scripted_model(vec![usage_start(), content_start()], true).await;
    let (app, _dir, _pot) = charging_app(&base).await;
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let (stop, mut stopped) = tokio::sync::watch::channel(false);
    let stop_on_delta = stop.clone();
    let mut on_delta = |_: &pirc_protocol::AssistantDelta, _: &pirc_protocol::AssistantMessage| {
        stop_on_delta.send_replace(true);
    };
    let ran = crate::nodes::run_charged(
        &app,
        "node",
        "remote-pot",
        &request,
        Some(&reservation),
        &mut on_delta,
        async move {
            let _ = stopped.wait_for(|stop| *stop).await;
        },
        std::time::Duration::from_secs(5),
        true,
    )
    .await;
    assert!(matches!(ran, crate::nodes::Charged::Stopped));
    assert_eq!(model.calls.load(std::sync::atomic::Ordering::SeqCst), 1);
    partial_aborted(&app);
}

#[tokio::test]
async fn a_timed_out_request_records_usage_reported_before_text_once_and_settles() {
    // A provider that reports its usage in `message_start` and then hangs,
    // before any text delta exists.
    let (base, model) = scripted_model(vec![usage_start()], true).await;
    let (app, _dir, _pot) = charging_app(&base).await;
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let mut on_delta = |_: &pirc_protocol::AssistantDelta, _: &pirc_protocol::AssistantMessage| {};
    let ran = crate::nodes::run_charged(
        &app,
        "node",
        "remote-pot",
        &request,
        Some(&reservation),
        &mut on_delta,
        std::future::pending::<()>(),
        std::time::Duration::from_secs(1),
        true,
    )
    .await;
    assert!(matches!(ran, crate::nodes::Charged::TimedOut));
    assert_eq!(model.calls.load(std::sync::atomic::Ordering::SeqCst), 1);
    partial_aborted(&app);
}

#[tokio::test]
async fn an_aborted_charged_run_settles_reported_usage_once_on_drop() {
    let (base, model) = scripted_model(vec![usage_start(), content_start()], true).await;
    let (app, _dir, _pot) = charging_app(&base).await;
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let (seen_tx, seen_rx) = tokio::sync::oneshot::channel();
    let task = tokio::spawn({
        let app = app.clone();
        let request = request.clone();
        let reservation = reservation.clone();
        async move {
            let mut seen_tx = Some(seen_tx);
            let mut on_delta =
                |_: &pirc_protocol::AssistantDelta, _: &pirc_protocol::AssistantMessage| {
                    if let Some(tx) = seen_tx.take() {
                        let _ = tx.send(());
                    }
                };
            let _ = crate::nodes::run_charged(
                &app,
                "node",
                "remote-pot",
                &request,
                Some(&reservation),
                &mut on_delta,
                std::future::pending::<()>(),
                std::time::Duration::from_secs(30),
                true,
            )
            .await;
        }
    });
    tokio::time::timeout(std::time::Duration::from_secs(5), seen_rx)
        .await
        .expect("the stream emitted a delta")
        .unwrap();
    task.abort();
    let _ = task.await;
    assert_eq!(model.calls.load(std::sync::atomic::Ordering::SeqCst), 1);
    partial_aborted(&app);
}

#[tokio::test]
async fn a_stopped_request_without_reported_usage_keeps_its_upper_bound() {
    let (base, model) = scripted_model(Vec::new(), true).await;
    let (app, _dir, _pot) = charging_app(&base).await;
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let (upper_money, upper_tokens) = (reservation.money_micros, reservation.tokens);
    let (stop, mut stopped) = tokio::sync::watch::channel(false);
    let task = tokio::spawn({
        let app = app.clone();
        let request = request.clone();
        let reservation = reservation.clone();
        async move {
            let mut on_delta =
                |_: &pirc_protocol::AssistantDelta, _: &pirc_protocol::AssistantMessage| {};
            crate::nodes::run_charged(
                &app,
                "node",
                "remote-pot",
                &request,
                Some(&reservation),
                &mut on_delta,
                async move {
                    let _ = stopped.wait_for(|stop| *stop).await;
                },
                std::time::Duration::from_secs(30),
                true,
            )
            .await
        }
    });
    let until = std::time::Instant::now() + std::time::Duration::from_secs(5);
    while model.calls.load(std::sync::atomic::Ordering::SeqCst) == 0 {
        assert!(
            std::time::Instant::now() < until,
            "the provider was not called"
        );
        tokio::time::sleep(std::time::Duration::from_millis(5)).await;
    }
    stop.send_replace(true);
    let ran = task.await.unwrap();
    assert!(matches!(ran, crate::nodes::Charged::Stopped));
    let db = app.db.lock();
    let rows: i64 = db
        .query_row("SELECT count(*) FROM usage_events", [], |r| r.get(0))
        .unwrap();
    assert_eq!(rows, 0, "no fee is guessed without reported usage");
    let (state, money, tokens): (String, i64, i64) = db
        .query_row(
            "SELECT state,actual_money_micros,actual_tokens FROM budget_reservations",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!(
        (state.as_str(), money, tokens),
        ("charged", upper_money, upper_tokens)
    );
}

#[tokio::test]
async fn a_normal_answer_still_records_its_usage_once_and_settles() {
    let chunks = vec![
        usage_start(),
        sse(
            "content_block_delta",
            json!({
                "type": "content_block_delta", "index": 0,
                "delta": { "type": "text_delta", "text": "Hello" }
            }),
        ),
        sse(
            "content_block_stop",
            json!({ "type": "content_block_stop", "index": 0 }),
        ),
        sse(
            "message_delta",
            json!({
                "type": "message_delta",
                "delta": { "stop_reason": "end_turn", "stop_sequence": null },
                "usage": { "output_tokens": 300 }
            }),
        ),
        sse("message_stop", json!({ "type": "message_stop" })),
    ];
    let (base, model) = scripted_model(chunks, false).await;
    let (app, _dir, _pot) = charging_app(&base).await;
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let mut on_delta = |_: &pirc_protocol::AssistantDelta, _: &pirc_protocol::AssistantMessage| {};
    let ran = crate::nodes::run_charged(
        &app,
        "node",
        "remote-pot",
        &request,
        Some(&reservation),
        &mut on_delta,
        std::future::pending::<()>(),
        std::time::Duration::from_secs(5),
        true,
    )
    .await;
    assert!(matches!(ran, crate::nodes::Charged::Answered(_)));
    assert_eq!(model.calls.load(std::sync::atomic::Ordering::SeqCst), 1);
    let db = app.db.lock();
    let rows: Vec<(i64, i64, i64, i64, i64, String)> = db
        .prepare(
            "SELECT input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,
                    cost_micros,outcome FROM usage_events ORDER BY id",
        )
        .unwrap()
        .query_map([], |r| {
            Ok((
                r.get(0)?,
                r.get(1)?,
                r.get(2)?,
                r.get(3)?,
                r.get(4)?,
                r.get(5)?,
            ))
        })
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(rows, vec![(1000, 300, 4000, 200, 31_500, "ok".into())]);
    let (state, money, tokens): (String, i64, i64) = db
        .query_row(
            "SELECT state,actual_money_micros,actual_tokens FROM budget_reservations",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!((state.as_str(), money, tokens), ("settled", 31_500, 5500));
}

/// A conversation with pictures is bounded by what they can cost as pictures,
/// not by their encoded size.
#[test]
fn pictures_are_reserved_by_the_picture_not_by_their_bytes() {
    let mut with_pictures = inference("work-anthropic", "claude-fable-5", Some(100));
    let picture = json!({ "type": "image", "data": "A".repeat(700_000), "mimeType": "image/png" });
    with_pictures.messages = serde_json::from_value(json!([
        { "role": "user", "content": [picture, picture, picture], "timestamp": 1 },
    ]))
    .unwrap();
    let bound = admission::input_bound(&with_pictures);
    assert!((18_000..30_000).contains(&bound), "{bound}");
}

/// With large requests the rest stops covering one before 80 % of a limit is
/// used: the warning comes while one still fits, reaches the pot's next run,
/// and the user is told once.
#[test]
fn a_limit_is_warned_of_while_the_next_request_still_fits() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 100_000_000, 1_000_000);
    let request = inference("work-anthropic", "claude-fable-5", None);
    let one = admission::input_bound(&request) + 32_000;
    app.db
        .lock()
        .execute(
            "UPDATE pot_permissions SET budget_tokens_day=?2 WHERE pot_id=?1",
            rusqlite::params![pot, one * 5 / 2],
        )
        .unwrap();
    let windows = budget::windows(&app.config.timezone, crate::util::now_ms());
    let warned = || budget::nearly_exhausted(&app.db.lock(), "alice", &pot, &windows).unwrap();
    let notices = || -> i64 {
        app.db
            .lock()
            .query_row(
                "SELECT count(*) FROM messages WHERE body LIKE '%nearly used up%'",
                [],
                |r| r.get(0),
            )
            .unwrap()
    };
    for round in 0..2 {
        let held = admission::begin(&app, "node", "remote-pot", &request)
            .unwrap()
            .expect("a pot request");
        let used = if round == 0 { one * 3 / 2 } else { 1 };
        let answered = answer(used as u64 - 1, 1);
        record(&app, "node", "remote-pot", &request, &answered);
        admission::finish(&app, &held, &answered);
        if round == 0 {
            // 60 % used: one more request fits, two do not.
            assert_eq!(warned()[0]["percent"], 60);
        }
    }
    assert_eq!(notices(), 1);
}

/// A catalog price of zero means unknown; a zero the owner set means free.
#[test]
fn an_unknown_price_is_not_a_price_of_zero() {
    let (app, _dir) = app();
    let mut models = (*app.backends.merged()).clone();
    let zero = ModelCost {
        input: 0.0,
        output: 0.0,
        cache_read: 0.0,
        cache_write: 0.0,
        tiers: Vec::new(),
    };
    let unknown = crate::usage::pricing_in(&models, "custom", "house-model");
    assert!(unknown.unknown());
    assert_eq!(unknown.billed, None);
    models.providers.get_mut("custom").unwrap().models[0].cost = Some(zero.clone());
    let free = crate::usage::pricing_in(&models, "custom", "house-model");
    assert!(!free.unknown());
    assert_eq!(free.billed, Some(zero));
}

/// A pot with only a money limit gets a daily token limit for a model without
/// a price, is told once, and keeps it removed once the user removes it.
#[test]
fn a_model_without_a_price_brings_a_token_limit_once() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 10_000_000, 1_000_000);
    let limit = || -> Option<i64> {
        app.db
            .lock()
            .query_row(
                "SELECT budget_tokens_day FROM pot_permissions WHERE pot_id=?1",
                [&pot],
                |r| r.get(0),
            )
            .unwrap()
    };
    let clear = || {
        app.db
            .lock()
            .execute(
                "UPDATE pot_permissions SET budget_tokens_day=NULL WHERE pot_id=?1",
                [&pot],
            )
            .unwrap();
    };
    clear();
    let request = inference("custom", "house-model", Some(100));
    admission::begin(&app, "node", "remote-pot", &request).unwrap();
    assert_eq!(limit(), Some(5_000_000));
    clear();
    admission::begin(&app, "node", "remote-pot", &request).unwrap();
    assert_eq!(limit(), None);
    let notices: i64 = app
        .db
        .lock()
        .query_row(
            "SELECT count(*) FROM messages WHERE body LIKE 'No price is known%'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(notices, 1);
}

/// A provider that reports no usage still counts against the token limit,
/// by an estimate marked as one.
#[test]
fn an_answer_without_usage_is_counted_by_an_estimate() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 10_000_000, 1_000);
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let mut silent = answer(0, 0);
    silent.content = serde_json::from_value(json!([
        { "type": "text", "text": "x".repeat(4_000) },
    ]))
    .unwrap();
    record(&app, "node", "remote-pot", &request, &silent);
    let (tokens, estimated): (i64, i64) = app
        .db
        .lock()
        .query_row(
            "SELECT input_tokens+output_tokens,estimated FROM usage_events",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert!(tokens > 1_000, "{tokens}");
    assert_eq!(estimated, 1);
    let windows = budget::windows(&app.config.timezone, crate::util::now_ms());
    let used_up = budget::exhaustion(&app.db.lock(), "alice", &pot, &windows).unwrap();
    assert!(used_up.is_some());
}

#[test]
fn copilots_claude_models_are_estimated_at_the_anthropic_price() {
    let (app, _dir) = app();
    for (copilot, anthropic) in [
        ("claude-fable-5.1", "claude-fable-5-1"),
        ("claude-fable-5.2", "claude-fable-5-2"),
        ("claude-haiku-4.5", "claude-haiku-4-5"),
        ("claude-haiku-5.5", "claude-haiku-5-5"),
        ("claude-opus-4.8", "claude-opus-4-8"),
        ("claude-opus-5.5", "claude-opus-5-5"),
        ("claude-sonnet-4.6", "claude-sonnet-4-6"),
        ("claude-sonnet-5.5", "claude-sonnet-5-5"),
    ] {
        let price = pricing(&app, "oauth:github-copilot", copilot).api_equivalent;
        assert!(price.is_some(), "{copilot}");
        assert_eq!(
            price,
            pirc_providers::catalog_price("anthropic", anthropic),
            "{copilot}"
        );
    }
}

#[tokio::test]
async fn a_request_keeps_the_price_it_began_with() {
    let (base, _model) = scripted_model(vec![usage_start()], true).await;
    let (app, _dir, _pot) = charging_app(&base).await;
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let price = pricing(&app, "work-anthropic", "claude-fable-5");
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let mut on_delta = |_: &pirc_protocol::AssistantDelta, _: &pirc_protocol::AssistantMessage| {};
    let run = crate::nodes::run_charged(
        &app,
        "node",
        "remote-pot",
        &request,
        Some(&reservation),
        &mut on_delta,
        std::future::pending::<()>(),
        std::time::Duration::from_secs(1),
        true,
    );
    // The provider is removed while its answer is still on the way.
    let remove = async {
        tokio::time::sleep(std::time::Duration::from_millis(300)).await;
        let mut models = (*app.backends.merged()).clone();
        models.providers.shift_remove("work-anthropic");
        app.backends.set_baseline(models);
    };
    tokio::join!(run, remove);
    let db = app.db.lock();
    let (auth, billed, revision): (String, Option<i64>, String) = db
        .query_row(
            "SELECT auth_kind,cost_micros,pricing_revision FROM usage_events",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!(auth, "api_key");
    assert!(billed.is_some_and(|micros| micros > 0), "{billed:?}");
    assert_eq!(revision, price.revision);
}

#[tokio::test]
async fn a_pots_requests_are_recorded_under_the_chain_they_belong_to() {
    let (base, _model) = scripted_model(vec![usage_start()], true).await;
    let (app, _dir, pot) = charging_app(&base).await;
    let root = {
        let db = app.db.lock();
        let root = crate::pots::roots::start(
            &db,
            "alice",
            &pot,
            crate::pots::roots::Origin::UserMessage,
            "message",
            None,
            "UTC",
        )
        .unwrap();
        db.execute(
            "INSERT INTO pot_wakes(id,pot_id,owner_user,source,causal_root,content,state,created_at)
             VALUES('wake',?1,'alice','user',?2,'go','delivered',1)",
            rusqlite::params![pot, root.id],
        )
        .unwrap();
        root.id
    };
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let reservation = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let mut on_delta = |_: &pirc_protocol::AssistantDelta, _: &pirc_protocol::AssistantMessage| {};
    crate::nodes::run_charged(
        &app,
        "node",
        "remote-pot",
        &request,
        Some(&reservation),
        &mut on_delta,
        std::future::pending::<()>(),
        std::time::Duration::from_secs(1),
        true,
    )
    .await;
    let (rows, cost): (i64, i64) = app
        .db
        .lock()
        .query_row(
            "SELECT count(*),sum(cost_micros) FROM usage_events WHERE causal_root=?1",
            [&root],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!(rows, 1);
    assert!(cost > 0);
}

/// A request that runs past the stale window while its answer still streams
/// keeps its reservation held, so it is counted once when it ends. A
/// reservation no running request has (the Gateway restarted) is charged.
#[test]
fn a_long_running_request_is_counted_once_and_an_abandoned_one_is_charged() {
    let (app, _dir) = app();
    owner_caps(&app, 100_000_000, 100_000_000);
    let pot = pot_session(&app, "remote-pot", 50_000_000, 50_000_000);
    let root = {
        let db = app.db.lock();
        let root = crate::pots::roots::start(
            &db,
            "alice",
            &pot,
            crate::pots::roots::Origin::UserMessage,
            "message",
            None,
            "UTC",
        )
        .unwrap();
        db.execute(
            "INSERT INTO pot_wakes(id,pot_id,owner_user,source,causal_root,content,state,created_at)
             VALUES('wake',?1,'alice','user',?2,'go','delivered',1)",
            rusqlite::params![pot, root.id],
        )
        .unwrap();
        root.id
    };
    let request = inference("work-anthropic", "claude-fable-5", Some(100));
    let long = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    assert_eq!(long.root_id.as_deref(), Some(root.as_str()));
    let mut abandoned = reservation("resv-abandoned", "alice", &pot, long.windows, 7, 7);
    abandoned.root_id = Some(root.clone());
    hold(&app, &abandoned);
    app.db
        .lock()
        .execute(
            "UPDATE budget_reservations SET created_at=created_at-?1",
            [16 * 60_000],
        )
        .unwrap();
    // Any other admission looks for stale reservations.
    let other = admission::begin(&app, "node", "remote-pot", &request)
        .unwrap()
        .unwrap();
    let state = |id: &str| -> String {
        app.db
            .lock()
            .query_row(
                "SELECT state FROM budget_reservations WHERE id=?1",
                [id],
                |r| r.get(0),
            )
            .unwrap()
    };
    assert_eq!(state(&long.id), "held");
    assert_eq!(state(&abandoned.id), "charged");

    let message = answer(1_000, 100);
    record(&app, "node", "remote-pot", &request, &message);
    admission::finish(&app, &long, &message);
    assert_eq!(state(&long.id), "settled");
    let db = app.db.lock();
    let status = budget::status(&db, "alice", &pot, long.windows).unwrap();
    assert_eq!(status["money"]["usedMicros"], 15_000);
    assert_eq!(status["money"]["reservedMicros"], 7 + other.money_micros);
    let (spent, held): (i64, i64) = db
        .query_row(
            "SELECT spent_money_micros,reserved_money_micros FROM causal_roots WHERE id=?1",
            [&root],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((spent, held), (7 + 15_000, other.money_micros));
}

#[test]
fn a_devices_today_is_the_day_at_its_own_offset() {
    let (app, _dir) = app();
    session(&app, "remote");
    let message = answer(10, 5);
    record(
        &app,
        "node",
        "remote",
        &inference("work-anthropic", "claude-fable-5", Some(100)),
        &message,
    );
    let db = app.db.lock();
    // 20:00 on 10 March where the Gateway is.
    let at = chrono::DateTime::parse_from_rfc3339("2026-03-10T20:00:00Z")
        .unwrap()
        .timestamp_millis();
    db.execute("UPDATE usage_events SET at=?1", [at]).unwrap();
    let requests = |zone: &str, day: &str| {
        let day = chrono::NaiveDate::parse_from_str(day, "%Y-%m-%d").unwrap();
        let days = api::days_in(zone, day, day).unwrap();
        api::report(&db, "alice", &days).unwrap()["total"]["requests"].clone()
    };
    // A device a day ahead, and one that is still in the morning.
    assert_eq!(requests("+14:00", "2026-03-11"), 1);
    assert_eq!(requests("+14:00", "2026-03-10"), 0);
    assert_eq!(requests("-12:00", "2026-03-10"), 1);
    assert_eq!(requests("-12:00", "2026-03-11"), 0);
    assert_eq!(requests("Asia/Taipei", "2026-03-11"), 1);
    for bad in ["+25:00", "Mars/Base", ""] {
        let day = chrono::NaiveDate::from_ymd_opt(2026, 3, 10).unwrap();
        assert!(api::days_in(bad, day, day).is_err(), "{bad}");
    }
}

#[test]
fn usage_older_than_400_days_is_kept_as_each_days_totals() {
    let (app, _dir) = app();
    session(&app, "remote");
    let now = chrono::DateTime::parse_from_rfc3339("2026-12-28T12:00:00Z")
        .unwrap()
        .timestamp_millis();
    let db_insert = |days_ago: i64, provider: &str, message: &AssistantMessage| {
        record(
            &app,
            "node",
            "remote",
            &inference(provider, "claude-fable-5", Some(100)),
            message,
        );
        app.db
            .lock()
            .execute(
                "UPDATE usage_events SET at=?1 WHERE id=(SELECT max(id) FROM usage_events)",
                [now - days_ago * 86_400_000],
            )
            .unwrap();
    };
    for days_ago in [0, 399, 401, 450, 500] {
        // Two alike, and one that was not priced.
        db_insert(days_ago, "work-anthropic", &answer(1_000, 100));
        db_insert(days_ago, "work-anthropic", &answer(2_000, 200));
        db_insert(days_ago, "custom", &answer(10, 1));
    }
    let report = || {
        let db = app.db.lock();
        let today = chrono::NaiveDate::from_ymd_opt(2026, 12, 28).unwrap();
        ["2025-08-15", "2025-10-04", "2025-11-22"]
            .into_iter()
            .map(|from| chrono::NaiveDate::parse_from_str(from, "%Y-%m-%d").unwrap())
            .chain([today - chrono::Duration::days(399)])
            .map(|from| {
                let to = (from + chrono::Duration::days(399)).min(today);
                api::report(&db, "alice", &api::days_in("UTC", from, to).unwrap()).unwrap()
            })
            .collect::<Vec<_>>()
    };
    let before = report();
    assert!(before[0]["total"]["requests"].as_u64().unwrap() >= 9);
    let rows = || -> i64 {
        app.db
            .lock()
            .query_row("SELECT count(*) FROM usage_events", [], |r| r.get(0))
            .unwrap()
    };
    assert_eq!(rows(), 15);
    assert_eq!(
        super::retention::sweep(&app.db.lock(), "UTC", now).unwrap(),
        9
    );
    // The two recent days as they were, and two rows for each older one.
    assert_eq!(rows(), 6 + 3 * 2);
    assert_eq!(report(), before);
    assert_eq!(
        super::retention::sweep(&app.db.lock(), "UTC", now).unwrap(),
        0
    );
    assert_eq!(rows(), 12);
}

#[tokio::test]
async fn a_connection_test_is_recorded_as_one() {
    let chunks = vec![
        usage_start(),
        sse(
            "message_delta",
            json!({ "type": "message_delta", "delta": { "stop_reason": "end_turn" },
                    "usage": { "output_tokens": 2 } }),
        ),
        sse("message_stop", json!({ "type": "message_stop" })),
    ];
    let (base, _model) = scripted_model(chunks, false).await;
    let (app, _dir) = app();
    let tested = app
        .backends
        .test_provider(&json!({ "api": "anthropic-messages", "baseUrl": base,
            "apiKey": "key", "model": { "id": "house-model" } }))
        .await
        .unwrap();
    assert!(tested.tried.result.ok, "{}", tested.tried.result.message);
    super::record_test(&app, "alice", &tested);
    let row: (String, String, String, String, i64, Option<i64>) = app
        .db
        .lock()
        .query_row(
            "SELECT purpose,owner_user,actor_kind,model,input_tokens,cost_micros FROM usage_events",
            [],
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
        .unwrap();
    assert_eq!(
        (row.0.as_str(), row.1.as_str(), row.2.as_str()),
        ("connection_test", "alice", "user")
    );
    assert_eq!(row.3, "house-model");
    assert!(row.4 > 0);
    assert_eq!(row.5, None);
}

fn spent(app: &AppState, pot: &str, at: i64, micros: i64, tokens: i64) {
    app.db
        .lock()
        .execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,
               provider,model,auth_kind,input_tokens,output_tokens,cache_read_tokens,
               cache_write_tokens,cost_micros,outcome)
             VALUES(?1,'alice','node','past','pot',?2,'work-anthropic','claude-fable-5',
               'api_key',?3,0,0,0,?4,'ok')",
            rusqlite::params![at, pot, tokens, micros],
        )
        .unwrap();
}

fn hold(app: &AppState, held: &Reservation) {
    assert_eq!(admission::reserve(&app.db.lock(), held).unwrap(), None);
}

/// What `pot` has left of the first cap a request of this size does not fit.
fn short(
    app: &AppState,
    pot: &str,
    windows: budget::Windows,
    money: i64,
    tokens: i64,
) -> Option<(budget::Scope, budget::Unit, i64)> {
    admission::shortfall(&app.db.lock(), "alice", pot, &windows, money, tokens)
        .unwrap()
        .map(|(cap, left)| (cap.scope, cap.unit, left))
}

#[test]
fn only_this_windows_spending_counts_against_its_caps() {
    use budget::{Scope, Unit};
    let now = chrono::DateTime::parse_from_rfc3339("2027-01-01T00:00:00Z")
        .unwrap()
        .timestamp_millis();
    let this = budget::windows("UTC", now);
    let last = budget::windows("UTC", now - 1);
    for scope in [Scope::Pot, Scope::Owner] {
        let (app, _dir) = app();
        let pot = pot_session(&app, "remote-pot", 1_000, 1_000);
        if scope == Scope::Pot {
            owner_caps(&app, 0, 0);
        } else {
            owner_caps(&app, 1_000, 1_000);
            app.db
                .lock()
                .execute(
                    "UPDATE pot_permissions
                     SET budget_money_month_micros=NULL,budget_tokens_day=NULL",
                    [],
                )
                .unwrap();
        }
        // Last month: billed, still held, and of unknown charge.
        spent(&app, &pot, this.month_start - 1, 900, 900);
        hold(&app, &reservation("held", "alice", &pot, last, 40, 40));
        let unknown = reservation("unknown", "alice", &pot, last, 40, 40);
        hold(&app, &unknown);
        admission::keep_unknown(&app, Some(&unknown));
        // Past the end of the windows asked about.
        spent(&app, &pot, this.month_end, 900, 0);
        spent(&app, &pot, this.day_end, 0, 900);
        assert_eq!(short(&app, &pot, this, 1_000, 1_000), None, "{scope:?}");

        spent(&app, &pot, this.month_start, 300, 0);
        assert_eq!(
            short(&app, &pot, this, 701, 1),
            Some((scope, Unit::Money, 700))
        );
        spent(&app, &pot, this.day_start, 0, 200);
        assert_eq!(
            short(&app, &pot, this, 1, 801),
            Some((scope, Unit::Tokens, 800))
        );
    }
}

#[test]
fn an_unknown_charge_keeps_its_upper_bound_and_a_settled_one_leaves_the_reservations() {
    let (app, _dir) = app();
    owner_caps(&app, 0, 0);
    let pot = pot_session(&app, "remote-pot", 1_000_000, 1_000_000);
    let windows = budget::windows("UTC", now_ms());
    let unknown = reservation("unknown", "alice", &pot, windows, 600, 60);
    hold(&app, &unknown);
    admission::keep_unknown(&app, Some(&unknown));
    let settled = reservation("settled", "alice", &pot, windows, 200, 20);
    hold(&app, &settled);
    admission::finish(&app, &settled, &answer(10, 1));
    let db = app.db.lock();
    let status = budget::status(&db, "alice", &pot, windows).unwrap();
    // The settled request counts through its usage row, not here.
    assert_eq!(status["money"]["reservedMicros"], 600);
    assert_eq!(status["tokens"]["reserved"], 60);
}

#[test]
fn a_failed_answer_is_charged_its_bound_unless_it_reported_usage() {
    for stop_reason in [StopReason::Error, StopReason::Aborted] {
        for reported in [false, true] {
            let (app, _dir) = app();
            owner_caps(&app, 0, 0);
            pot_session(&app, "remote-pot", 10_000_000, 1_000_000);
            let request = inference("work-anthropic", "claude-fable-5", Some(100));
            let held = admission::begin(&app, "node", "remote-pot", &request)
                .unwrap()
                .unwrap();
            let mut failed = if reported {
                answer(10, 1)
            } else {
                answer(0, 0)
            };
            failed.stop_reason = stop_reason;
            admission::finish(&app, &held, &failed);
            let row: (String, i64, i64) = app
                .db
                .lock()
                .query_row(
                    "SELECT state,actual_money_micros,actual_tokens FROM budget_reservations",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .unwrap();
            let expected = if reported {
                (
                    "settled".into(),
                    admission::actual_money(&held, &failed.usage),
                    11,
                )
            } else {
                ("charged".into(), held.money_micros, held.tokens)
            };
            assert_eq!(row, expected, "{stop_reason:?} reported={reported}");
        }
    }
}

/// A chain's record of what it used: a request is reserved while it runs, then
/// spent once, at its actual charge or at its bound when that is unknown.
#[test]
fn a_chain_records_each_request_once() {
    use crate::pots::roots;
    let (app, _dir) = app();
    owner_caps(&app, 0, 0);
    let pot = pot_session(&app, "remote-pot", 1_000_000, 1_000_000);
    let root = roots::start(
        &app.db.lock(),
        "alice",
        &pot,
        roots::Origin::UserMessage,
        "message",
        None,
        "UTC",
    )
    .unwrap()
    .id;
    let windows = budget::windows("UTC", now_ms());
    let held = |id, money, tokens| {
        let mut held = reservation(id, "alice", &pot, windows, money, tokens);
        held.root_id = Some(root.clone());
        hold(&app, &held);
        held
    };
    // (reserved money, reserved tokens, spent money, spent tokens)
    let record = || {
        let root = roots::read(&app.db.lock(), "alice", &root).unwrap();
        (
            root.reserved_money_micros,
            root.reserved_tokens,
            root.spent_money_micros,
            root.spent_tokens,
        )
    };

    let refused = held("cancelled", 100_000, 2_000);
    assert_eq!(record(), (100_000, 2_000, 0, 0));
    admission::cancel(&app, Some(&refused));
    assert_eq!(record(), (0, 0, 0, 0));

    let answered = held("answered", 100_000, 2_000);
    // $10/M input and $50/M output.
    admission::finish(&app, &answered, &answer(1_000, 100));
    assert_eq!(record(), (0, 0, 15_000, 1_100));
    // A second report of the same request changes nothing.
    admission::keep_unknown(&app, Some(&answered));
    assert_eq!(record(), (0, 0, 15_000, 1_100));

    let unknown = held("unknown", 400, 40);
    admission::keep_unknown(&app, Some(&unknown));
    assert_eq!(record(), (0, 0, 15_400, 1_140));

    // One whose task is long gone is settled by the next admission.
    held("lost", 70, 7);
    app.db
        .lock()
        .execute(
            "UPDATE budget_reservations SET created_at=?1 WHERE id='lost'",
            [now_ms() - 16 * 60_000],
        )
        .unwrap();
    held("running", 30, 3);
    assert_eq!(record(), (30, 3, 15_470, 1_147));
    let lost: (String, i64, i64) = app
        .db
        .lock()
        .query_row(
            "SELECT state,actual_money_micros,actual_tokens FROM budget_reservations
             WHERE id='lost'",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert_eq!(lost, ("charged".into(), 70, 7));
}
