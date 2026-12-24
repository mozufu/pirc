//! What the Gateway answers a pot's operations with is what the agent's tools
//! declare for `ptc` scripts: each operation's real answer, made data by
//! [`pirc_protocol::pot_result::tool_data`], is held to
//! [`pirc_protocol::pot_result::result_schema`], the one definition both
//! sides use. A call that waits for the user's approval is [`awaiting`], never
//! a result.
//!
//! [`awaiting`]: pirc_protocol::pot_result::awaiting

use super::super::observe::{self, SessionCondition};
use super::super::ops;
use super::super::trust::TrustPreset;
use super::gate::{Pots, make_external, pots, user_run};
use crate::db::Store;
use pirc_protocol::pot_result::{self, RESULT_TOOLS};
use serde_json::{Value, json};

/// The problems of `value` against `schema`, which uses only the keywords the
/// result definitions use (anything else fails here, so a new one is added
/// to this check on purpose).
fn violations(value: &Value, schema: &Value, at: &str, out: &mut Vec<String>) {
    let object = schema.as_object().expect("a schema is an object");
    for key in object.keys() {
        assert!(
            [
                "type",
                "properties",
                "required",
                "additionalProperties",
                "items"
            ]
            .contains(&key.as_str()),
            "the check does not know the keyword {key}"
        );
    }
    let kinds: Vec<&str> = match &schema["type"] {
        Value::String(kind) => vec![kind.as_str()],
        Value::Array(kinds) => kinds.iter().filter_map(Value::as_str).collect(),
        _ => vec![],
    };
    let fits = |kind: &str| match kind {
        "string" => value.is_string(),
        "integer" => value.is_i64() || value.is_u64(),
        "boolean" => value.is_boolean(),
        "null" => value.is_null(),
        "array" => value.is_array(),
        "object" => value.is_object(),
        other => panic!("unknown type {other}"),
    };
    if !kinds.iter().any(|kind| fits(kind)) {
        out.push(format!("{at}: {value} is not {kinds:?}"));
        return;
    }
    if let (Some(map), Some(properties)) = (value.as_object(), schema["properties"].as_object()) {
        for required in schema["required"].as_array().into_iter().flatten() {
            let name = required.as_str().unwrap();
            if !map.contains_key(name) {
                out.push(format!("{at}.{name} is missing"));
            }
        }
        for (name, member) in map {
            match properties.get(name) {
                Some(property) => violations(member, property, &format!("{at}.{name}"), out),
                None if schema["additionalProperties"] == json!(true) => {}
                None => out.push(format!("{at}.{name} is not allowed")),
            }
        }
    }
    if let (Some(items), Some(schema)) = (value.as_array(), schema.get("items")) {
        for (index, item) in items.iter().enumerate() {
            violations(item, schema, &format!("{at}[{index}]"), out);
        }
    }
}

/// `answer` of `tool`'s operation, as a script's data, holds to the declared
/// result. Returns the data.
fn holds(tool: &str, answer: &Value) -> Value {
    assert!(
        pot_result::awaiting(answer).is_none(),
        "{tool} was answered as waiting: {answer}"
    );
    let data = pot_result::tool_data(tool, answer);
    let schema = pot_result::result_schema(tool).expect(tool);
    let mut problems = Vec::new();
    violations(&data, &schema, tool, &mut problems);
    assert!(problems.is_empty(), "{problems:?}\n{answer}");
    data
}

async fn run(w: &Pots, op: &str, args: Value) -> Value {
    let parsed = ops::parse_op(op, &args).unwrap().unwrap();
    ops::run_op(&w.app, &w.context, parsed).await.unwrap()
}

/// A watched session's finished run, and the event it sent the pot.
fn event(w: &Pots) -> String {
    let conn = w.app.db.lock();
    let watched = conn
        .create_session(
            "node:repo",
            "node://node/watched",
            "node",
            "watched",
            "alice",
        )
        .unwrap()
        .id;
    observe::emit_session(&conn, &watched, SessionCondition::RunFinished, "1", "UTC").unwrap();
    conn.query_row(
        "SELECT event_id FROM obs_targets WHERE pot_id=?1",
        [&w.pot],
        |r| r.get::<_, String>(0),
    )
    .unwrap()
}

/// Every tool the shared table names gets a real answer from the Gateway that
/// its declared result accepts, and no operation of the table is left out.
#[tokio::test]
async fn every_pot_operation_answers_what_its_tool_declares() {
    let w = pots(TrustPreset::Standard);
    user_run(&w.app.db.lock(), &w.pot);
    let event = event(&w);
    let reminder_at = crate::util::now_ms() + 3_600_000;
    let calls: Vec<(&str, Value)> = vec![
        ("message_send", json!({ "toPot": w.other, "body": "hi" })),
        (
            "work_open",
            json!({ "workspaceId": "node:repo", "title": "Fix CI", "instruction": "Make it green." }),
        ),
        (
            "set_autonomy",
            json!({ "intervalS": null, "reason": "off" }),
        ),
        ("remind_me", json!({ "at": reminder_at, "note": "check" })),
        ("set_thinking", json!({ "level": "low", "reason": "easy" })),
        ("budget_status", json!({})),
        (
            "budget_request",
            json!({ "window": "month", "amountMicros": 1_000_000, "reason": "More tests" }),
        ),
        ("observe_read", json!({ "eventId": event })),
        (
            "observe_note",
            json!({ "eventId": event, "note": "A failed migration.", "notify": true }),
        ),
        (
            "memory_note",
            json!({ "action": "add", "content": "CI runs at 2am" }),
        ),
        ("memory_search", json!({ "query": "CI" })),
        ("handover_propose", json!({})),
    ];
    let mut seen = Vec::new();
    let mut session = String::new();
    for (tool, args) in calls {
        let op = RESULT_TOOLS
            .iter()
            .find(|(name, _)| *name == tool)
            .unwrap()
            .1;
        let answer = run(&w, op, args).await;
        if tool == "work_open" {
            session = answer["work"]["sessionId"].as_str().unwrap().to_owned();
        }
        let data = holds(tool, &answer);
        if tool == "message_send" {
            assert_eq!(data["woken"], json!([w.other]), "{data}");
            assert!(data["messageId"].is_string(), "{data}");
        }
        seen.push(tool);
    }
    // The tools that name the work they act on.
    let sent = run(
        &w,
        "pot.work.send",
        json!({ "sessionId": session, "instruction": "Also the lints." }),
    )
    .await;
    holds("work_send", &sent);
    seen.push("work_send");
    let status = run(&w, "pot.work.status", json!({ "sessionId": session })).await;
    holds("work_status", &status);
    seen.push("work_status");
    // A note removed has no note left in the answer.
    let note = run(
        &w,
        "pot.memory.note",
        json!({ "action": "add", "content": "Short-lived" }),
    )
    .await;
    let removed = run(
        &w,
        "pot.memory.note",
        json!({ "action": "remove", "id": note["note"]["id"], "baseRevision": note["note"]["revision"] }),
    )
    .await;
    holds("memory_note", &removed);
    // A work that finished carries its answer.
    w.fake.answer();
    let over = run(&w, "pot.work.status", json!({ "sessionId": session })).await;
    assert_eq!(over["run"], "over", "{over}");
    holds("work_status", &over);

    for (tool, _) in RESULT_TOOLS {
        assert!(seen.contains(tool), "{tool} was not run");
    }
}

/// A pot without limits of its own has no remainder to name; a script still
/// reads its budget.
#[tokio::test]
async fn the_budget_of_a_pot_without_limits_answers_what_its_tool_declares() {
    let w = pots(TrustPreset::Standard);
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_permissions SET budget_money_month_micros=NULL,budget_tokens_day=NULL
             WHERE pot_id=?1",
            [&w.pot],
        )
        .unwrap();
    let status = run(&w, "pot.budget.status", json!({})).await;
    let data = holds("budget_status", &status);
    assert_eq!(data["money"]["remainingMicros"], Value::Null, "{data}");
    assert_eq!(data["tokens"]["remaining"], Value::Null, "{data}");
}

/// A call the user is asked about is answered as waiting, whichever card it
/// waits for, and the answer names the card.
#[tokio::test]
async fn a_call_waiting_for_the_user_is_answered_as_waiting() {
    let w = pots(TrustPreset::Strict);
    make_external(&w.app.db.lock(), &w.pot);
    let sent = run(
        &w,
        "pot.message.send",
        json!({ "toPot": w.other, "body": "hi" }),
    )
    .await;
    let waiting = pot_result::awaiting(&sent).expect("an effect card");
    assert!(!waiting.model_approval);
    assert!(waiting.approval_id.starts_with("eappr"), "{sent}");
    assert!(waiting.message.is_some(), "{sent}");
    assert!(sent.get("woken").is_none(), "nothing was posted: {sent}");

    let ask = run(
        &w,
        "pot.work.open",
        json!({ "workspaceId": "node:repo", "title": "Fix CI", "instruction": "Make it green.",
                "provider": "oauth:openai-codex", "model": "claude-opus-5" }),
    )
    .await;
    let waiting = pot_result::awaiting(&ask).expect("a model approval");
    assert!(waiting.model_approval, "{ask}");
    assert!(waiting.approval_id.starts_with("appr"), "{ask}");
}
