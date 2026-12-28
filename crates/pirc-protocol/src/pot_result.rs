//! What a pot's tools return to `ptc` scripts, defined once for both sides of
//! the pot operations (`pot.*` in [`crate::effect::POT_OPS`]).
//!
//! The Gateway answers an operation with a JSON value. The agent turns that
//! answer into the typed `data` of the tool's result ([`tool_data`]) and
//! declares the shape scripts can rely on ([`result_schema`]); `ptc` holds
//! every result to the declared shape. Both come from this module, and the
//! Gateway's tests run each operation's real answer through them, so what a
//! script is promised and what the Gateway sends cannot drift apart.
//!
//! An answer that is not a result is [`awaiting`]: the call did not run and
//! waits for the user's approval.

use serde_json::{Map, Value, json};

/// The pot tools that call a Gateway operation and return its answer, with
/// the operation each calls. Tools that need no answer (`pot.context`,
/// `pot.fallback`) are not here.
pub const RESULT_TOOLS: &[(&str, &str)] = &[
    ("message_send", "pot.message.send"),
    ("work_open", "pot.work.open"),
    ("work_send", "pot.work.send"),
    ("work_status", "pot.work.status"),
    ("set_autonomy", "pot.autonomy.set"),
    ("remind_me", "pot.reminder.create"),
    ("set_thinking", "pot.thinking.set"),
    ("budget_status", "pot.budget.status"),
    ("budget_request", "pot.budget.request"),
    ("observe_note", "pot.observe.note"),
    ("observe_read", "pot.observe.read"),
    ("memory_note", "pot.memory.note"),
    ("memory_search", "pot.memory.search"),
    ("handover_propose", "pot.handover.propose"),
];

/// A call the Gateway did not run because the user is asked first.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Awaiting {
    /// The card the user answers.
    pub approval_id: String,
    /// The Gateway's words for the pot; none for a model approval.
    pub message: Option<String>,
    /// The card is a work model's approval, not an effect approval.
    pub model_approval: bool,
}

/// Read an operation's answer as a call that waits for the user, if it is one.
/// An effect card carries `effectApprovalId`; a work model's approval carries
/// `approvalId`.
pub fn awaiting(answer: &Value) -> Option<Awaiting> {
    if answer["state"] != "awaiting_approval" {
        return None;
    }
    let text = |key: &str| answer[key].as_str().map(str::to_owned);
    match (text("effectApprovalId"), text("approvalId")) {
        (Some(approval_id), _) => Some(Awaiting {
            approval_id,
            message: text("message"),
            model_approval: false,
        }),
        (None, Some(approval_id)) => Some(Awaiting {
            approval_id,
            message: text("message"),
            model_approval: true,
        }),
        (None, None) => None,
    }
}

/// The typed data a script reads from `tool`'s result, from the Gateway's
/// answer. Most tools hand on the answer; a few keep only what a script uses.
pub fn tool_data(tool: &str, answer: &Value) -> Value {
    match tool {
        "message_send" => json!({
            "messageId": answer["message"]["id"],
            "threadId": answer["message"]["threadId"],
            "woken": answer["woken"],
            "refused": answer["refused"],
        }),
        "remind_me" => json!({
            "reminderId": answer["id"],
            "at": answer["at"],
            "note": answer["note"],
        }),
        "budget_request" => answer["request"].clone(),
        _ => answer.clone(),
    }
}

fn string() -> Value {
    json!({ "type": "string" })
}

fn integer() -> Value {
    json!({ "type": "integer" })
}

fn nullable(kind: &str) -> Value {
    json!({ "type": [kind, "null"] })
}

fn array(items: Value) -> Value {
    json!({ "type": "array", "items": items })
}

/// A closed object whose every property is required unless named in
/// `optional`.
fn object(properties: Vec<(&str, Value)>, optional: &[&str]) -> Value {
    let required: Vec<&str> = properties
        .iter()
        .map(|(key, _)| *key)
        .filter(|key| !optional.contains(key))
        .collect();
    json!({
        "type": "object",
        "properties": properties.into_iter().map(|(key, value)| (key.to_owned(), value)).collect::<Map<String, Value>>(),
        "required": required,
        "additionalProperties": false,
    })
}

/// A record the Gateway owns and may extend: the listed fields are the ones
/// scripts rely on.
fn record(properties: Vec<(&str, Value)>) -> Value {
    let mut schema = object(properties, &[]);
    schema["additionalProperties"] = json!(true);
    schema
}

/// The fields a script can rely on in the data of `tool`'s result, as a
/// closed object schema (`text` and `images` are added by the agent).
/// `None`: not one of [`RESULT_TOOLS`].
pub fn result_schema(tool: &str) -> Option<Value> {
    Some(match tool {
        "message_send" => object(
            vec![
                ("messageId", string()),
                ("threadId", string()),
                ("woken", array(string())),
                ("refused", array(record(vec![("potId", string())]))),
            ],
            &[],
        ),
        "work_open" => object(
            vec![
                ("state", string()),
                ("work", work()),
                ("instruction", record(vec![("delivery", string())])),
            ],
            &[],
        ),
        "work_send" => object(
            vec![
                ("instructionId", string()),
                ("delivery", string()),
                ("error", nullable("string")),
            ],
            &[],
        ),
        "work_status" => object(
            vec![
                ("work", work()),
                ("run", string()),
                ("lastInstruction", record(vec![("id", string())])),
                ("status", string()),
                ("failureReason", nullable("string")),
                ("answer", string()),
                ("answerNext", integer()),
                ("contentAvailable", json!({ "type": "boolean" })),
            ],
            &[
                "lastInstruction",
                "status",
                "failureReason",
                "answer",
                "answerNext",
                "contentAvailable",
            ],
        ),
        "set_autonomy" => object(
            vec![
                ("intervalS", nullable("integer")),
                ("nextReviewAt", nullable("integer")),
            ],
            &[],
        ),
        "remind_me" => object(
            vec![
                ("reminderId", string()),
                ("at", integer()),
                ("note", string()),
            ],
            &[],
        ),
        "set_thinking" => object(vec![("level", string()), ("appliesFrom", string())], &[]),
        // `null`: the pot has no limit of its own for that unit.
        "budget_status" => object(
            vec![
                (
                    "money",
                    record(vec![("remainingMicros", nullable("integer"))]),
                ),
                ("tokens", record(vec![("remaining", nullable("integer"))])),
                ("owner", record(vec![])),
                ("windows", record(vec![])),
            ],
            &[],
        ),
        "budget_request" => record(vec![
            ("id", string()),
            ("window", string()),
            ("state", string()),
        ]),
        "observe_note" => object(
            vec![
                ("observation", record(vec![("id", string())])),
                ("notificationId", nullable("string")),
                ("notified", json!({ "type": "boolean" })),
                ("leadPot", nullable("string")),
            ],
            &[],
        ),
        "observe_read" => object(
            vec![
                ("eventId", string()),
                ("condition", string()),
                ("gone", json!({ "type": "boolean" })),
                ("scheduleRun", record(vec![("id", string())])),
                ("calendarEvent", record(vec![("id", string())])),
                ("session", record(vec![("id", string())])),
                ("run", nullable("string")),
                ("lastAnswer", nullable("string")),
                ("answerNext", integer()),
            ],
            &[
                "answerNext",
                "gone",
                "scheduleRun",
                "calendarEvent",
                "session",
                "run",
                "lastAnswer",
            ],
        ),
        "memory_note" => object(
            vec![
                (
                    "note",
                    json!({
                        "type": ["object", "null"],
                        "properties": { "id": string(), "revision": integer() },
                        "required": ["id", "revision"],
                        "additionalProperties": true,
                    }),
                ),
                ("removed", json!({ "type": "boolean" })),
                ("used", integer()),
                ("budget", integer()),
            ],
            &[],
        ),
        "memory_search" => object(
            vec![(
                "hits",
                array(record(vec![
                    ("id", string()),
                    ("content", string()),
                    ("revision", integer()),
                ])),
            )],
            &[],
        ),
        "handover_propose" => object(
            vec![(
                "handover",
                record(vec![
                    ("id", string()),
                    ("state", string()),
                    ("items", array(record(vec![("kind", string())]))),
                ]),
            )],
            &[],
        ),
        _ => return None,
    })
}

/// A work as the Gateway describes it.
fn work() -> Value {
    record(vec![
        ("id", string()),
        ("sessionId", string()),
        ("state", string()),
    ])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_result_tool_has_a_closed_schema() {
        for (tool, op) in RESULT_TOOLS {
            let schema = result_schema(tool).unwrap_or_else(|| panic!("{tool}"));
            assert_eq!(schema["type"], "object", "{tool}");
            assert!(op.starts_with("pot."), "{op}");
            assert!(
                crate::effect::op_class(op).is_some(),
                "{op} is not a pot operation"
            );
        }
        assert!(result_schema("bash").is_none());
    }

    #[test]
    fn a_card_and_a_model_approval_are_both_awaited() {
        let card = json!({ "state": "awaiting_approval", "effectApprovalId": "eappr_1",
                           "message": "The user is asked." });
        assert_eq!(
            awaiting(&card),
            Some(Awaiting {
                approval_id: "eappr_1".into(),
                message: Some("The user is asked.".into()),
                model_approval: false,
            })
        );
        let model = json!({ "state": "awaiting_approval", "approvalId": "appr_1" });
        assert_eq!(
            awaiting(&model),
            Some(Awaiting {
                approval_id: "appr_1".into(),
                message: None,
                model_approval: true,
            })
        );
        assert_eq!(awaiting(&json!({ "state": "started" })), None);
        assert_eq!(awaiting(&json!({ "state": "awaiting_approval" })), None);
    }
}
