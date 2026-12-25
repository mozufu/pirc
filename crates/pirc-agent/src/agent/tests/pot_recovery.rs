//! A pot wake or work instruction after a restart closes the unknown tool
//! group of the crashed run for compaction without rewriting its history.
use super::*;
use crate::handoff;
use pirc_protocol::RequestPurpose;

#[derive(Default)]
struct Model {
    agent: RefCell<Weak<Agent>>,
    turns: Cell<usize>,
    compactions: Cell<usize>,
    packets: RefCell<Vec<String>>,
    requests: RefCell<Vec<Value>>,
}

impl crate::stream::StreamFn for Model {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        _on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, AssistantMessage> {
        Box::pin(async move {
            let agent = self.agent.borrow().upgrade().unwrap();
            let mut reply = agent.empty_assistant();
            reply.provider = request.provider_name;
            reply.model = request.model.id;
            match request.purpose {
                RequestPurpose::Compaction => {
                    self.compactions.set(self.compactions.get() + 1);
                    let Message::User {
                        content: UserContent::Text(packet),
                        ..
                    } = &request.messages[0]
                    else {
                        panic!("a compaction request holds one text packet");
                    };
                    self.packets.borrow_mut().push(packet.clone());
                    let payload: Value = serde_json::from_str(packet).unwrap();
                    let state = if payload["base"]["state"].is_object() {
                        payload["base"]["state"].clone()
                    } else {
                        let source = &payload["sources"][0];
                        json!({
                            "goal": [{"text": "Continue the task after restart.",
                                "sources": [{"sessionId": source["sessionId"],
                                    "entryId": source["entryId"]}]}],
                            "activeConstraints": [], "progress": [], "decisions": [],
                            "openQuestions": [], "nextSteps": []
                        })
                    };
                    reply.content = vec![reply_text(
                        &json!({"state": state, "resolvedConstraints": []}).to_string(),
                    )];
                    reply.stop_reason = StopReason::Stop;
                }
                _ => {
                    let turn = self.turns.get() + 1;
                    self.turns.set(turn);
                    self.requests
                        .borrow_mut()
                        .push(serde_json::to_value(&request.messages).unwrap());
                    reply.content = vec![reply_text(&format!("Reply {turn}."))];
                    reply.stop_reason = StopReason::Stop;
                }
            }
            reply
        })
    }
}

fn details(kind: &str, n: usize) -> Value {
    match kind {
        "pot-wake" => json!({"origin": "user", "source": "user",
            "wakeId": format!("wake_{n}"), "trust": "clean", "inputTrust": "clean"}),
        "pot-instruction" => json!({"origin": "pot", "potId": "pot_a",
            "potName": "Ada", "workId": "work_a",
            "instructionId": format!("instr_{n}"), "trust": "clean"}),
        _ => panic!("unexpected pot task kind"),
    }
}

fn delivery(kind: &str, text: &str, n: usize) -> Delivery {
    Delivery {
        custom_type: kind.into(),
        content: text.into(),
        display: true,
        details: Some(details(kind, n)),
    }
}

async fn turn(agent: &Rc<Agent>, kind: &str, text: &str, n: usize) {
    agent.deliver(delivery(kind, text, n), true, true).unwrap();
    tokio::time::timeout(Duration::from_secs(2), agent.idle())
        .await
        .unwrap();
}

fn store_crashed_task(dir: &std::path::Path, workspace: &str, kind: &str) {
    let mut store = SessionStore::open(dir.join("session"), workspace).unwrap();
    store
        .append(EntryData::Message(Message::Custom {
            custom_type: kind.into(),
            content: "Start the build".into(),
            display: true,
            details: Some(details(kind, 0)),
            timestamp: 1,
        }))
        .unwrap();
    let call: Message = serde_json::from_value(json!({
        "role": "assistant",
        "content": [{"type": "toolCall", "id": "call_1", "name": "bash",
            "arguments": {"command": "sleep 20"}}],
        "api": "openai-completions", "provider": "fake", "model": "main",
        "usage": {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0,
            "totalTokens": 0},
        "stopReason": "toolUse", "timestamp": 1
    }))
    .unwrap();
    store.append(EntryData::Message(call)).unwrap();
}

#[tokio::test]
async fn a_pot_task_after_a_restart_answers_compacts_and_keeps_the_open_call() {
    for kind in ["pot-wake", "pot-instruction"] {
        let dir = tempfile::tempdir().unwrap();
        let mut config =
            crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
        config.models = serde_json::from_value(json!({
            "providers": {"fake": {"api": "openai-completions",
                "baseUrl": "https://example.test",
                "models": [{"id": "main", "contextWindow": 8192, "maxTokens": 512}]}},
            "defaultModel": {"provider": "fake", "id": "main"}
        }))
        .unwrap();
        let workspace = config.workspace.clone();
        store_crashed_task(dir.path(), &workspace, kind);
        let errors: Rc<RefCell<Vec<String>>> = Rc::default();
        let seen = errors.clone();
        let emit: crate::rpc::Write = Rc::new(move |event: Value| {
            if event["type"] == "agent_error" {
                seen.borrow_mut()
                    .push(event["error"].as_str().unwrap_or("?").to_owned());
            }
        });
        tokio::task::LocalSet::new()
            .run_until(async {
                let model = Rc::new(Model::default());
                let shell = Rc::new(Shell::default());
                let agent = Agent::new(AgentOptions {
                    store: SessionStore::open(dir.path().join("session"), &workspace).unwrap(),
                    config,
                    capabilities: Default::default(),
                    role: None,
                    emit,
                    ui: Rc::new(crate::tools::testing::TestUi::default()),
                    has_ui: false,
                    tools: vec![shell.clone()],
                    features: vec![],
                    acquire_write: None,
                    allowed_tools: None,
                    stream_override: Some(model.clone()),
                });
                *model.agent.borrow_mut() = Rc::downgrade(&agent);
                *shell.agent.borrow_mut() = Rc::downgrade(&agent);
                if kind == "pot-instruction" {
                    let claim: crate::effect_gate::GateTransport = Rc::new(|_request, _signal| {
                        Box::pin(async { Ok(json!({"claimed": true})) })
                    });
                    agent.effect_gate().set_claim_transport(claim);
                }
                turn(&agent, kind, "Where are we after the restart?", 1).await;
                assert!(errors.borrow().is_empty(), "{kind}: {:?}", errors.borrow());
                assert_eq!(model.turns.get(), 1, "{kind}: the first task is answered");
                let first = model.requests.borrow()[0].to_string();
                assert!(
                    first.contains("Tool call was interrupted before producing a result."),
                    "{kind}: {first}"
                );
                assert!(
                    first.contains("\"toolCallId\":\"call_1\",\"toolName\":\"bash\"")
                        && first.contains("\"isError\":true"),
                    "{kind}: {first}"
                );
                assert!(!first.contains("\"isError\":false"), "{kind}: {first}");
                assert!(
                    shell.ran.borrow().is_empty(),
                    "{kind}: no old effect runs again"
                );
                let stored = agent.branch();
                assert_eq!(
                    stored
                        .iter()
                        .filter(|entry| matches!(
                            entry.message(),
                            Some(Message::Assistant(done))
                                if done.stop_reason == StopReason::ToolUse
                                    && done.content.iter().any(|part| matches!(
                                        part,
                                        AssistantContent::ToolCall { id, .. } if id == "call_1"
                                    ))
                        ))
                        .count(),
                    1,
                    "{kind}: the crashed call stays in the journal"
                );
                assert!(
                    !stored.iter().any(|entry| matches!(
                        entry.message(),
                        Some(Message::ToolResult { tool_call_id, .. }) if tool_call_id == "call_1"
                    )),
                    "{kind}: no result is fabricated in the journal"
                );
                let mut sent = 1;
                while model.compactions.get() == 0 && sent <= 6 {
                    sent += 1;
                    let text = format!("Continue the task {sent}. {}", "detail ".repeat(1500));
                    turn(&agent, kind, &text, sent).await;
                    assert!(
                        errors.borrow().is_empty(),
                        "{kind} {sent}: {:?}",
                        errors.borrow()
                    );
                }
                assert!(
                    model.compactions.get() > 0,
                    "{kind}: automatic compaction ran"
                );
                assert_eq!(model.turns.get(), sent, "{kind}: every task is answered");
                assert!(!handoff::valid_snapshots(&agent.branch()).is_empty());
                {
                    let packets = model.packets.borrow();
                    assert!(
                        packets
                            .iter()
                            .any(|packet| packet.contains("Tool call call_1 was interrupted")
                                && packet.contains("outcome unknown")),
                        "{kind}: {packets:?}"
                    );
                }
                assert_eq!(model.requests.borrow().len(), sent);
                assert!(
                    !agent.branch().iter().any(|entry| matches!(
                        entry.message(),
                        Some(Message::ToolResult { tool_call_id, .. }) if tool_call_id == "call_1"
                    )),
                    "{kind}: compaction leaves the journal without a result"
                );
                turn(&agent, kind, "After compaction?", sent + 1).await;
                assert_eq!(model.turns.get(), sent + 1, "{kind}: replying continues");
                assert!(errors.borrow().is_empty(), "{kind}: {:?}", errors.borrow());
                assert!(
                    shell.ran.borrow().is_empty(),
                    "{kind}: no old effect runs again"
                );
            })
            .await;
    }
}
