//! What a pot's tools return to `ptc` scripts: the shape each declares is the
//! one the Gateway's answers are checked against
//! ([`pirc_protocol::pot_result`]), and a call waiting for the user's approval
//! is never a result.

use std::rc::Rc;

use pirc_protocol::pot_result::RESULT_TOOLS;
use serde_json::{Map, Value, json};

use super::{answered, autonomy, budget, handover, memory, observe, send, work};
use crate::ptc::{registry, validate_schema};
use crate::tools::{Tool, ToolResult};

/// The text of a tool result.
pub(super) fn text_of(result: &ToolResult) -> String {
    result
        .content
        .iter()
        .filter_map(|part| match part {
            pirc_protocol::UserBlock::Text { text, .. } => Some(text.as_str()),
            _ => None,
        })
        .collect()
}

fn pot_tools() -> Vec<Rc<dyn Tool>> {
    let mut tools = vec![
        autonomy::set_autonomy_tool(),
        autonomy::remind_me_tool(),
        autonomy::set_thinking_tool(Default::default()),
        send::tool(),
    ];
    tools.extend(work::tools());
    tools.push(budget::status_tool());
    tools.push(budget::request_tool());
    tools.extend(observe::tools());
    tools.push(handover::tool());
    tools.extend(memory::tools());
    tools
}

/// What the Gateway answers each operation with, keyed by the tool that calls
/// it (the Gateway's own tests run every operation's real answer through the
/// same definition).
fn answers() -> Vec<(&'static str, Value)> {
    let work = json!({ "id": "work_1", "potId": "pot_1", "sessionId": "session_1",
        "workspaceId": "node:repo", "title": "Fix CI", "provider": "p", "model": "m",
        "thinking": null, "causalRoot": "root_1", "state": "open",
        "createdAt": 1, "trust": "clean" });
    let note = json!({ "id": "mem_1", "content": "a note", "revision": 1, "createdAt": 1,
        "updatedAt": 1, "trust": "clean", "origin": "user", "wakeId": "wake_1",
        "writtenAt": 1, "promoted": false });
    vec![
        (
            "message_send",
            json!({
                "message": { "id": "msg_1", "threadId": "thread_1", "seq": 1, "body": "hi" },
                "woken": ["pot_2"],
                "refused": [{ "potId": "pot_3", "code": "dm_refused", "reason": "no" }],
            }),
        ),
        (
            "work_open",
            json!({ "state": "started", "work": work,
                "instruction": { "instructionId": "instr_1", "delivery": "delivered", "error": null } }),
        ),
        (
            "work_send",
            json!({ "instructionId": "instr_2", "delivery": "delivered", "error": null }),
        ),
        (
            "work_status",
            json!({ "work": work,
                "lastInstruction": { "id": "instr_2", "delivery": "delivered" },
                "run": "over", "status": "succeeded", "failureReason": null, "answer": "Done." }),
        ),
        (
            "set_autonomy",
            json!({ "intervalS": null, "nextReviewAt": null }),
        ),
        (
            "remind_me",
            json!({ "id": "rem_1", "at": 1, "note": "n", "trust": "clean" }),
        ),
        (
            "set_thinking",
            json!({ "level": "low", "appliesFrom": "next_wake" }),
        ),
        (
            "budget_status",
            json!({
                "money": { "capMicros": 1, "usedMicros": 0, "reservedMicros": 0, "remainingMicros": 1 },
                "tokens": { "cap": 1, "used": 0, "reserved": 0, "remaining": 1 },
                "owner": { "money": { "remainingMicros": null, "unlimited": true } },
                "windows": { "monthStart": 1 },
            }),
        ),
        (
            "budget_request",
            json!({ "request": { "id": "budget_1", "potId": "pot_1", "window": "month",
                "amountMicros": 5, "tokens": null, "state": "pending" } }),
        ),
        (
            "observe_note",
            json!({ "observation": { "id": "obsn_1" }, "notificationId": null,
                "notified": false, "leadPot": null }),
        ),
        (
            "observe_read",
            json!({ "eventId": "obse_1", "condition": "run_finished",
                "session": { "id": "session_1" }, "run": "idle", "lastAnswer": null }),
        ),
        (
            "memory_note",
            json!({ "note": note, "removed": false, "used": 6, "budget": 20000 }),
        ),
        ("memory_search", json!({ "hits": [note] })),
        (
            "handover_propose",
            json!({ "handover": { "id": "handover_1", "state": "proposed",
                "items": [{ "kind": "work", "ref": "work_1", "label": "Fix CI", "fit": "ok" }] } }),
        ),
    ]
}

/// Every tool that returns a Gateway answer declares the shared result shape,
/// and the result a script gets for each answer passes the contract `ptc`
/// holds it to.
#[test]
fn every_pot_tool_result_holds_to_its_declared_contract() {
    let tools = pot_tools();
    let answers = answers();
    for (tool_name, _) in RESULT_TOOLS {
        let tool = tools
            .iter()
            .find(|tool| tool.name() == *tool_name)
            .unwrap_or_else(|| panic!("{tool_name} is no pot tool"));
        assert_eq!(
            tool.result_schema(),
            pirc_protocol::pot_result::result_schema(tool_name).as_ref(),
            "{tool_name}"
        );
        let (_, answer) = answers
            .iter()
            .find(|(name, _)| name == tool_name)
            .unwrap_or_else(|| panic!("no answer for {tool_name}"));
        let result = answered(tool_name, answer, |_| "Done.".to_owned());
        assert!(!result.is_error, "{tool_name}");
        // The data `ptc` builds: the text, then the typed fields.
        let mut data = Map::new();
        data.insert("text".to_owned(), json!(text_of(&result)));
        data.extend(result.data.clone().expect("typed data"));
        let schema = registry::result_schema_of(tool.as_ref());
        let violations = validate_schema(&Value::Object(data), schema.as_object().unwrap());
        assert!(violations.is_empty(), "{tool_name}: {violations:?}");
    }
    // Every pot tool that is not in the table returns no Gateway answer.
    for tool in &tools {
        assert_eq!(
            tool.result_schema().is_some(),
            RESULT_TOOLS.iter().any(|(name, _)| *name == tool.name()),
            "{}",
            tool.name()
        );
    }
}

/// A call the Gateway did not run, because the user is asked first, is an
/// error saying so and naming the approval, as a node tool waiting for
/// approval answers; it is never read as a success, and `ptc` reports it as
/// awaiting approval, not as failed.
#[test]
fn a_call_waiting_for_the_user_did_not_run_yet() {
    let card = json!({ "state": "awaiting_approval", "effectApprovalId": "eappr_1",
        "message": "The user is asked before this call." });
    for (tool_name, _) in RESULT_TOOLS {
        let result = answered(tool_name, &card, |_| "Sent.".to_owned());
        assert!(result.is_error, "{tool_name}");
        assert!(result.awaiting_approval, "{tool_name}");
        assert!(result.data.is_none(), "{tool_name}");
        assert_eq!(
            text_of(&result),
            format!(
                "{tool_name} did not run yet. The user is asked before this call. (approval eappr_1)"
            )
        );
    }
    let model = answered(
        "work_open",
        &json!({ "state": "awaiting_approval", "approvalId": "appr_1" }),
        |_| "Started.".to_owned(),
    );
    assert!(model.is_error && model.awaiting_approval);
    assert!(text_of(&model).contains("(approval appr_1)"));
    // Any other answer is not waiting.
    let started = answered("work_open", &json!({ "state": "started" }), |_| {
        "Started.".to_owned()
    });
    assert!(!started.is_error && !started.awaiting_approval);
}
