use super::*;
use crate::{
    agent::AgentOptions,
    compaction::{self, UsageContext},
    session_store::{EntryData, SessionStore},
    signal::{AbortController, AbortSignal},
    stream::StreamFn,
    tools::testing,
};
use pirc_protocol::{AssistantDelta, AssistantMessage, Usage, UserContent};
use serde_json::json;
use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};
#[derive(Clone, Copy)]
enum Action {
    Valid,
    Invalid,
    Error,
    SwitchError,
    SwitchInvalid,
    SwitchTimeout,
    Abort,
    LateOperation,
    /// The reply to the `n`th request, from its packet.
    Script(fn(usize, &Value) -> Value),
    /// A provider that counts half as much again as the estimate and takes
    /// this many tokens.
    CountsMore(u64),
}
struct Model {
    action: Cell<Action>,
    calls: Cell<usize>,
    agent: RefCell<Weak<Agent>>,
    signals: RefCell<Vec<AbortSignal>>,
    parent: RefCell<Option<AbortController>>,
}
impl StreamFn for Model {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        _delta: &'a mut dyn FnMut(&AssistantDelta),
    ) -> crate::LocalBoxFuture<'a, AssistantMessage> {
        Box::pin(async move {
            self.calls.set(self.calls.get() + 1);
            self.signals.borrow_mut().push(request.signal.clone());
            let agent = self.agent.borrow().upgrade().unwrap();
            let mut answer = agent.empty_assistant();
            answer.provider = request.provider_name;
            answer.model = request.model.id;
            match self.action.get() {
                Action::SwitchError | Action::SwitchInvalid | Action::SwitchTimeout => {
                    agent.set_model("fake", "other").unwrap();
                }
                Action::LateOperation if self.calls.get() == 1 => {
                    agent.append_entry(EntryData::Custom {
                        custom_type: "ptc.operation".into(),
                        data: json!({"parentToolCallId":"same","toolCallId":"old:op1","toolName":"read","content":[{"type":"text","text":"late original evidence"}]}),
                    }).unwrap();
                }
                Action::Abort => {
                    self.parent.borrow().as_ref().unwrap().abort();
                }
                _ => {}
            }
            match self.action.get() {
                Action::SwitchTimeout => {
                    tokio::time::sleep(Duration::from_secs(1)).await;
                }
                Action::Error | Action::SwitchError => {
                    answer.stop_reason = StopReason::Error;
                    answer.error_message = Some("429 rate limit".into());
                    return answer;
                }
                Action::CountsMore(limit) => {
                    let counted = crate::messages::estimate_tokens(&request.messages[0]) * 3 / 2;
                    if counted > limit {
                        answer.stop_reason = StopReason::Error;
                        answer.error_message = Some(format!(
                            "prompt is too long: {counted} tokens > {limit} maximum"
                        ));
                        return answer;
                    }
                }
                _ => {}
            }
            let text = if matches!(self.action.get(), Action::Invalid | Action::SwitchInvalid) {
                "invalid".into()
            } else {
                let Message::User {
                    content: UserContent::Text(packet),
                    ..
                } = &request.messages[0]
                else {
                    panic!()
                };
                let payload: Value = serde_json::from_str(packet).unwrap();
                let mut state: handoff::State =
                    serde_json::from_value(payload["base"]["state"].clone()).unwrap_or_default();
                if state.goal.is_empty() {
                    let source = &payload["sources"][0];
                    state.goal.push(handoff::Fact {
                        text: "Continue the requested repository task; verify historical claims."
                            .into(),
                        sources: vec![SourceRef {
                            session_id: source["sessionId"].as_str().unwrap().into(),
                            entry_id: source["entryId"].as_str().unwrap().into(),
                        }],
                    });
                }
                if let Action::Script(script) = self.action.get() {
                    script(self.calls.get(), &payload).to_string()
                } else {
                    json!({"state":state,"resolvedConstraints":[]}).to_string()
                }
            };
            answer.content = vec![AssistantContent::Text {
                text,
                text_signature: None,
            }];
            answer
        })
    }
}
fn make(dir: &std::path::Path, action: Action, settings: Value) -> (Rc<Agent>, Rc<Model>) {
    make_with_windows(dir, action, settings, [("main", 8192), ("other", 4096)])
}
fn make_with_windows(
    dir: &std::path::Path,
    action: Action,
    settings: Value,
    windows: [(&str, u64); 2],
) -> (Rc<Agent>, Rc<Model>) {
    let mut config = testing::config(dir.to_str().unwrap(), json!({"compaction":settings}));
    let models: Vec<Value> = windows
        .iter()
        .map(|(id, window)| {
            // A large model's replies are larger too.
            let output = if *window > 100_000 { 32_000 } else { 512 };
            json!({"id": id, "contextWindow": window, "maxTokens": output})
        })
        .collect();
    config.models = serde_json::from_value(json!({"providers": {"fake": {
        "api": "openai-completions", "baseUrl": "https://example.test", "models": models}},
        "defaultModel": {"provider": "fake", "id": "main"}}))
    .unwrap();
    let model = Rc::new(Model {
        action: Cell::new(action),
        calls: Cell::new(0),
        agent: RefCell::new(Weak::new()),
        signals: RefCell::new(vec![]),
        parent: RefCell::new(None),
    });
    let agent = Agent::new(AgentOptions {
        store: SessionStore::open(dir.join("session"), dir.to_str().unwrap()).unwrap(),
        config,
        capabilities: Default::default(),
        role: None,
        emit: Rc::new(|_| {}),
        ui: Rc::new(testing::TestUi::default()),
        has_ui: false,
        tools: vec![],
        features: vec![],
        acquire_write: None,
        allowed_tools: None,
        stream_override: Some(model.clone()),
    });
    *model.agent.borrow_mut() = Rc::downgrade(&agent);
    (agent, model)
}
fn seed(agent: &Agent) {
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("original evidence ".repeat(8000)),
            timestamp: 1,
        }))
        .unwrap();
    let mut reply = agent.empty_assistant();
    reply.content = vec![AssistantContent::Text {
        text: "Verified result".into(),
        text_signature: None,
    }];
    agent
        .append_entry(EntryData::Message(Message::Assistant(reply)))
        .unwrap();
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Continue".into()),
            timestamp: 2,
        }))
        .unwrap();
}
fn settings(agent: &Agent) -> CompactionSettings {
    let mut s = agent.compaction_settings();
    s.keep_recent_tokens = 1;
    s.warm_cache = false;
    s
}
#[tokio::test]
async fn commits_one_atomic_snapshot_and_reopens_with_the_same_boundary() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, model) = make(dir.path(), Action::Valid, json!({}));
    seed(&agent);
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &settings(&agent),
    )
    .await
    .unwrap();
    assert!(result.ok, "{:?}", result.error);
    assert!(model.calls.get() > 1);
    let raw = agent.branch();
    let snapshots = handoff::valid_snapshots(&raw);
    assert_eq!(snapshots.len(), 1);
    let h = handoff::details(snapshots[0]).unwrap();
    assert!(h.previous_snapshot_id.is_none());
    assert!(h.text_only);
    let reopened = SessionStore::open(dir.path().join("session"), "/").unwrap();
    assert_eq!(reopened.context_entries(), agent.context_entries());
    assert!(
        std::fs::read_to_string(dir.path().join("session/session.jsonl"))
            .unwrap()
            .contains("original evidence")
    );
}
#[tokio::test(start_paused = true)]
async fn model_switch_supersedes_old_errors_invalid_json_and_timeout() {
    for action in [
        Action::SwitchError,
        Action::SwitchInvalid,
        Action::SwitchTimeout,
    ] {
        let dir = tempfile::tempdir().unwrap();
        let (agent, model) = make(dir.path(), action, json!({"timeoutMs":500}));
        seed(&agent);
        let result = run(
            &agent,
            CompactionReason::Threshold,
            &AbortSignal::never(),
            None,
            &settings(&agent),
        )
        .await
        .unwrap();
        assert_eq!(result.error.as_deref(), Some("handoff_model_changed"));
        assert_eq!(model.calls.get(), 1);
        assert!(handoff::valid_snapshots(&agent.branch()).is_empty());
        if matches!(action, Action::SwitchTimeout) {
            assert!(model.signals.borrow()[0].aborted());
        }
    }
}
#[tokio::test]
async fn cancellation_wins_and_never_advances_coverage() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, model) = make(dir.path(), Action::Abort, json!({}));
    seed(&agent);
    let parent = AbortController::new();
    *model.parent.borrow_mut() = Some(parent.clone());
    let result = run(
        &agent,
        CompactionReason::Manual,
        &parent.signal(),
        None,
        &settings(&agent),
    )
    .await
    .unwrap();
    assert_eq!(result.error.as_deref(), Some("handoff_aborted"));
    assert!(handoff::valid_snapshots(&agent.branch()).is_empty());
}
#[tokio::test]
async fn retry_identity_survives_restart_and_manual_retry_stays_available() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, model) = make(dir.path(), Action::Invalid, json!({}));
    seed(&agent);
    let first = run(
        &agent,
        CompactionReason::Threshold,
        &AbortSignal::never(),
        None,
        &settings(&agent),
    )
    .await
    .unwrap();
    assert_eq!(first.error.as_deref(), Some("handoff_invalid_output"));
    let (second, second_model) = make(dir.path(), Action::Valid, json!({}));
    let retry = run(
        &second,
        CompactionReason::Threshold,
        &AbortSignal::never(),
        None,
        &settings(&second),
    )
    .await
    .unwrap();
    assert!(retry.error.unwrap().starts_with("handoff_backoff"));
    assert_eq!(second_model.calls.get(), 0);
    let explicit = run(
        &second,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &settings(&second),
    )
    .await
    .unwrap();
    assert!(explicit.ok, "{:?}", explicit.error);
    assert_eq!(model.calls.get(), 1);
}
#[tokio::test]
async fn chunk_limit_failure_keeps_all_raw_context() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, _) = make(dir.path(), Action::Valid, json!({"maxChunks":1}));
    seed(&agent);
    let before = agent.context_entries();
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &settings(&agent),
    )
    .await
    .unwrap();
    assert_eq!(result.error.as_deref(), Some("handoff_chunk_limit"));
    assert_eq!(before, agent.context_entries());
}
#[tokio::test]
async fn route_changes_invalidate_calibration_but_prefix_changes_preserve_scale() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, _) = make(dir.path(), Action::Error, json!({}));
    seed(&agent);
    let mut response = agent.empty_assistant();
    response.provider = "fake".into();
    response.model = "main".into();
    response.usage = Usage {
        input: 20000,
        total_tokens: 20000,
        ..crate::messages::empty_usage()
    };
    agent
        .append_entry(EntryData::Message(Message::Assistant(response.clone())))
        .unwrap();
    let route = agent.resolve_model(None).unwrap();
    *agent.usage_context.borrow_mut() = Some(UsageContext {
        message: response,
        prefix: "previous prefix".into(),
        identity: compaction::route_identity(&route),
        estimated_input: 1000,
    });
    let estimate = compaction::request_input(
        &agent,
        &agent
            .context_entries()
            .into_iter()
            .map(|(_, m)| m)
            .collect::<Vec<_>>(),
    );
    assert_eq!(compaction::input_tokens(&agent), estimate * 20);
    agent.set_model("fake", "other").unwrap();
    assert_eq!(
        compaction::input_tokens(&agent),
        compaction::request_input(
            &agent,
            &agent
                .context_entries()
                .into_iter()
                .map(|(_, m)| m)
                .collect::<Vec<_>>()
        )
    );
}

#[tokio::test]
async fn scheduled_tasks_without_human_messages_compact_and_reopen() {
    for kind in ["scheduled-run"] {
        let dir = tempfile::tempdir().unwrap();
        let (agent, _) = make(
            dir.path(),
            Action::Valid,
            json!({"keepRecentTokens":1000000}),
        );
        let add = |text: String| {
            EntryData::Message(Message::Custom {
                custom_type: kind.into(),
                content: text,
                display: true,
                details: None,
                timestamp: 1,
            })
        };
        agent
            .append_entry(add("Original task evidence ".repeat(1000)))
            .unwrap();
        agent
            .append_entry(EntryData::Message(Message::Assistant(
                agent.empty_assistant(),
            )))
            .unwrap();
        let kept = agent
            .append_entry(add("Continue next task".into()))
            .unwrap();
        let result = run(
            &agent,
            CompactionReason::Manual,
            &AbortSignal::never(),
            None,
            &settings(&agent),
        )
        .await
        .unwrap();
        assert!(result.ok, "{:?}", result.error);
        assert!(agent.context_entries().iter().any(|(id, _)| *id == kept.id));
        agent.reopen_session().unwrap();
        assert_eq!(handoff::valid_snapshots(&agent.branch()).len(), 1);
    }
}
#[tokio::test]
async fn crash_with_open_tool_call_can_compact_after_restart_without_inventing_success() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, _) = make(dir.path(), Action::Valid, json!({}));
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Inspect original repository evidence ".repeat(1000)),
            timestamp: 1,
        }))
        .unwrap();
    let mut call = agent.empty_assistant();
    call.stop_reason = StopReason::ToolUse;
    call.content = vec![AssistantContent::ToolCall {
        id: "interrupted".into(),
        name: "bash".into(),
        arguments: json!({"command":"inspect"}).as_object().unwrap().clone(),
        thought_signature: None,
    }];
    agent
        .append_entry(EntryData::Message(Message::Assistant(call)))
        .unwrap();
    drop(agent);
    let (agent, _) = make(dir.path(), Action::Valid, json!({}));
    let kept = agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Resume after crash".into()),
            timestamp: 2,
        }))
        .unwrap();
    let branch = agent.branch();
    let cut = branch.iter().position(|e| e.id == kept.id).unwrap();
    let sources = handoff::sources_before(&branch[..cut], &branch[cut..]);
    assert!(sources.iter().any(|s| s.text.contains("outcome unknown")));
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &settings(&agent),
    )
    .await
    .unwrap();
    assert!(result.ok, "{:?}", result.error);
    agent.reopen_session().unwrap();
    assert_eq!(handoff::valid_snapshots(&agent.branch()).len(), 1);
    assert!(!agent.branch().iter().any(|e|matches!(e.message(),Some(Message::ToolResult{tool_call_id,..}) if tool_call_id=="interrupted")));
}

#[tokio::test]
async fn compacting_after_a_restart_preserves_the_crashed_call_of_pot_work() {
    for kind in ["pot-wake", "pot-instruction"] {
        let dir = tempfile::tempdir().unwrap();
        let (agent, _) = make(dir.path(), Action::Valid, json!({}));
        let message = |text: String, timestamp: u64| {
            EntryData::Message(Message::Custom {
                custom_type: kind.into(),
                content: text,
                display: true,
                details: None,
                timestamp,
            })
        };
        agent
            .append_entry(message("Original task evidence ".repeat(1000), 1))
            .unwrap();
        let mut call = agent.empty_assistant();
        call.stop_reason = StopReason::ToolUse;
        call.content = vec![AssistantContent::ToolCall {
            id: "interrupted".into(),
            name: "bash".into(),
            arguments: json!({"command":"inspect"}).as_object().unwrap().clone(),
            thought_signature: None,
        }];
        agent
            .append_entry(EntryData::Message(Message::Assistant(call)))
            .unwrap();
        drop(agent);
        // A new process opens the same session and receives its next task.
        let (agent, _) = make(dir.path(), Action::Valid, json!({}));
        let kept = agent
            .append_entry(message("Resume after the restart".into(), 2))
            .unwrap();
        let branch = agent.branch();
        let cut = branch.iter().position(|e| e.id == kept.id).unwrap();
        let sources = handoff::sources_before(&branch[..cut], &branch[cut..]);
        assert!(
            sources
                .iter()
                .any(|s| s.text.contains("Tool call interrupted was interrupted")
                    && s.text.contains("outcome unknown")),
            "{kind}: {sources:?}"
        );
        let result = run(
            &agent,
            CompactionReason::Manual,
            &AbortSignal::never(),
            None,
            &settings(&agent),
        )
        .await
        .unwrap();
        assert!(result.ok, "{kind}: {:?}", result.error);
        agent.reopen_session().unwrap();
        assert_eq!(handoff::valid_snapshots(&agent.branch()).len(), 1);
        let stored = agent.branch();
        assert!(!stored.iter().any(|e| matches!(
            e.message(),
            Some(Message::ToolResult { tool_call_id, .. }) if tool_call_id == "interrupted"
        )));
        assert!(stored.iter().any(|e| matches!(
            e.message(),
            Some(Message::Assistant(a))
                if a.stop_reason == StopReason::ToolUse
                    && a.content.iter().any(|part| matches!(
                        part,
                        AssistantContent::ToolCall { id, .. } if id == "interrupted"
                    ))
        )));
    }
}

#[tokio::test]
async fn ptc_interleaving_uses_raw_operation_boundaries_when_recent_budget_prefers_an_unsafe_cut() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, _) = make(dir.path(), Action::Valid, json!({}));
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("original repository evidence ".repeat(100)),
            timestamp: 1,
        }))
        .unwrap();
    let mut call = agent.empty_assistant();
    call.stop_reason = pirc_protocol::StopReason::ToolUse;
    call.content = vec![AssistantContent::ToolCall {
        id: "ptc_parent".into(),
        name: "ptc".into(),
        arguments: Default::default(),
        thought_signature: None,
    }];
    agent
        .append_entry(EntryData::Message(Message::Assistant(call)))
        .unwrap();
    let unsafe_id = agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("interleaved task ".repeat(100)),
            timestamp: 2,
        }))
        .unwrap();
    agent.append_entry(EntryData::Custom { custom_type:"ptc.operation".into(), data:json!({"parentToolCallId":"ptc_parent","toolCallId":"nested","toolName":"read","content":[{"type":"text","text":"recorded evidence"}],"isError":false}) }).unwrap();
    let kept = agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Continue".into()),
            timestamp: 3,
        }))
        .unwrap();
    assert_eq!(
        compaction::find_cut_point(&agent.context_entries(), 100),
        Some(unsafe_id.id)
    );
    let mut s = settings(&agent);
    s.keep_recent_tokens = 100;
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &s,
    )
    .await
    .unwrap();
    assert!(result.ok, "{:?}", result.error);
    let branch = agent.branch();
    let snapshots = handoff::valid_snapshots(&branch);
    assert_eq!(snapshots.len(), 1);
    assert!(
        matches!(&snapshots[0].data, EntryData::Compaction { first_kept_entry_id, .. } if first_kept_entry_id == &kept.id)
    );
    let reopened = SessionStore::open(dir.path().join("session"), "/").unwrap();
    assert_eq!(reopened.context_entries(), agent.context_entries());
}

#[tokio::test]
async fn an_empty_session_keeps_the_public_nothing_to_compact_result() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, model) = make(dir.path(), Action::Valid, json!({}));
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &settings(&agent),
    )
    .await
    .unwrap();
    assert!(!result.ok);
    assert_eq!(result.error.as_deref(), Some("Nothing to compact"));
    assert_eq!(model.calls.get(), 0);
}

#[tokio::test]
async fn a_late_execution_reopens_an_earlier_snapshot_and_recovers_without_losing_raw_sources() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, _) = make(dir.path(), Action::Valid, json!({}));
    let first = agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Original evidence ".repeat(200)),
            timestamp: 1,
        }))
        .unwrap();
    let mut call = agent.empty_assistant();
    call.stop_reason = StopReason::ToolUse;
    call.content = vec![AssistantContent::ToolCall {
        id: "same".into(),
        name: "ptc".into(),
        arguments: Default::default(),
        thought_signature: None,
    }];
    agent
        .append_entry(EntryData::Message(Message::Assistant(call.clone())))
        .unwrap();
    agent
        .append_entry(EntryData::Message(Message::ToolResult {
            tool_call_id: "same".into(),
            tool_name: "ptc".into(),
            content: vec![],
            details: Some(json!({"executionId":"old"})),
            is_error: true,
            timestamp: 1,
        }))
        .unwrap();
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Next interaction".into()),
            timestamp: 2,
        }))
        .unwrap();
    let mut limits = settings(&agent);
    limits.keep_recent_tokens = 0;
    let initial = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &limits,
    )
    .await
    .unwrap();
    assert!(initial.ok, "{:?}", initial.error);
    assert_eq!(handoff::valid_snapshots(&agent.branch()).len(), 1);
    assert!(
        !agent
            .context_entries()
            .iter()
            .any(|(id, _)| id == &first.id)
    );
    // The earlier source was compacted before this late evidence existed.
    agent
        .append_entry(EntryData::Message(Message::Assistant(call)))
        .unwrap();
    let late = agent.append_entry(EntryData::Custom {custom_type:"ptc.operation".into(),data:json!({"parentToolCallId":"same","toolCallId":"old:op1","toolName":"read","content":[{"type":"text","text":"late original evidence"}],"isError":false})}).unwrap();
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Continue with all evidence".into()),
            timestamp: 3,
        }))
        .unwrap();
    assert!(handoff::valid_snapshots(&agent.branch()).is_empty());
    assert!(
        agent
            .context_entries()
            .iter()
            .any(|(id, _)| id == &first.id)
    );
    agent.reopen_session().unwrap();
    assert!(handoff::valid_snapshots(&agent.branch()).is_empty());
    let recovery = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &limits,
    )
    .await
    .unwrap();
    assert!(recovery.ok, "{:?}", recovery.error);
    let branch = agent.branch();
    let snapshots = handoff::valid_snapshots(&branch);
    assert_eq!(snapshots.len(), 1);
    let snapshot = snapshots[0];
    let EntryData::Compaction {
        first_kept_entry_id,
        ..
    } = &snapshot.data
    else {
        panic!()
    };
    let cut = branch
        .iter()
        .position(|e| &e.id == first_kept_entry_id)
        .unwrap();
    assert!(branch[..cut].iter().any(|e| e.id == late.id));
    let reopened = SessionStore::open(dir.path().join("session"), "/").unwrap();
    assert_eq!(reopened.context_entries(), agent.context_entries());
}

#[tokio::test]
async fn a_late_operation_during_inference_rejects_the_cut_before_commit_and_recovers() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, model) = make(dir.path(), Action::LateOperation, json!({}));
    let first = agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Original evidence ".repeat(200)),
            timestamp: 1,
        }))
        .unwrap();
    let mut call = agent.empty_assistant();
    call.stop_reason = StopReason::ToolUse;
    call.content = vec![AssistantContent::ToolCall {
        id: "same".into(),
        name: "ptc".into(),
        arguments: Default::default(),
        thought_signature: None,
    }];
    agent
        .append_entry(EntryData::Message(Message::Assistant(call)))
        .unwrap();
    agent
        .append_entry(EntryData::Message(Message::ToolResult {
            tool_call_id: "same".into(),
            tool_name: "ptc".into(),
            content: vec![],
            details: Some(json!({"executionId":"old"})),
            is_error: true,
            timestamp: 1,
        }))
        .unwrap();
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Retained interaction".into()),
            timestamp: 2,
        }))
        .unwrap();
    let mut limits = settings(&agent);
    limits.keep_recent_tokens = 0;
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &limits,
    )
    .await
    .unwrap();
    assert!(!result.ok);
    assert_eq!(result.error.as_deref(), Some("handoff_source_changed"));
    assert!(
        !agent
            .branch()
            .iter()
            .any(|e| matches!(e.data, EntryData::Compaction { .. }))
    );
    assert!(
        agent
            .context_entries()
            .iter()
            .any(|(id, _)| id == &first.id)
    );
    agent.reopen_session().unwrap();
    assert!(
        agent
            .context_entries()
            .iter()
            .any(|(id, _)| id == &first.id)
    );
    let late = agent.branch().iter().find(|e|matches!(&e.data,EntryData::Custom {custom_type,..} if custom_type=="ptc.operation")).unwrap().id.clone();
    model.action.set(Action::Valid);
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text("Next safe interaction".into()),
            timestamp: 3,
        }))
        .unwrap();
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &limits,
    )
    .await
    .unwrap();
    assert!(result.ok, "{:?}", result.error);
    let branch = agent.branch();
    let snapshots = handoff::valid_snapshots(&branch);
    assert_eq!(snapshots.len(), 1);
    let EntryData::Compaction {
        first_kept_entry_id,
        ..
    } = &snapshots[0].data
    else {
        panic!()
    };
    let cut = branch
        .iter()
        .position(|e| &e.id == first_kept_entry_id)
        .unwrap();
    assert!(branch[..cut].iter().any(|e| e.id == late));
    let reopened = SessionStore::open(dir.path().join("session"), "/").unwrap();
    assert_eq!(reopened.context_entries(), agent.context_entries());
}

/// The reference of the packet's `n`th source page.
fn page_ref(packet: &Value, n: usize) -> Value {
    let page = &packet["sources"][n];
    json!({"sessionId": page["sessionId"], "entryId": page["entryId"]})
}

/// The packet's state so far, or an empty one.
fn base_state(packet: &Value) -> Value {
    if packet["base"]["state"].is_object() {
        packet["base"]["state"].clone()
    } else {
        json!({"goal": [], "activeConstraints": [], "progress": [], "decisions": [],
            "openQuestions": [], "nextSteps": []})
    }
}

fn say(agent: &Agent, text: String) {
    agent
        .append_entry(EntryData::Message(Message::User {
            content: UserContent::Text(text),
            timestamp: 1,
        }))
        .unwrap();
}

/// The first line of a page's text, as the model reads it.
fn first_line(packet: &Value, n: usize) -> String {
    let text = packet["sources"][n]["text"].as_str().unwrap();
    text.lines().next().unwrap().to_owned()
}

/// Longer than half a request, so that each takes a request of its own.
fn page_of(first: &str) -> String {
    format!("{first}\n{}", "filler text ".repeat(1200))
}

async fn compact(agent: &Rc<Agent>) -> CompactionResult {
    run(
        agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        None,
        &settings(agent),
    )
    .await
    .unwrap()
}

/// Keeps the established constraints as they are; the first time, takes the
/// first line of the first page for one.
fn keep_constraints(_: usize, packet: &Value) -> Value {
    let mut state = base_state(packet);
    if state["activeConstraints"] == json!([]) {
        state["activeConstraints"] =
            json!([{"text": first_line(packet, 0), "sources": [page_ref(packet, 0)]}]);
    }
    state["goal"] = json!([{"text": "Carry on.", "sources": [page_ref(packet, 0)]}]);
    json!({"state": state, "resolvedConstraints": []})
}

#[tokio::test]
async fn a_limit_that_names_a_label_survives_every_compaction() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, _model) = make(dir.path(), Action::Script(keep_constraints), json!({}));
    say(&agent, page_of("Never edit a [user] or [custom] line."));
    say(&agent, "Continue".into());
    assert!(compact(&agent).await.ok);
    say(&agent, page_of("More work."));
    say(&agent, "Go on".into());
    let second = compact(&agent).await;
    assert!(second.ok, "{:?}", second.error);
    let summary = second.summary.unwrap();
    assert!(
        summary.contains("Never edit a \\[user] or \\[custom] line."),
        "{summary}"
    );
}

/// The user's limit, then its withdrawal, then a new one that replaces the
/// permission, each on a page of its own.
fn changes_a_limit(call: usize, packet: &Value) -> Value {
    let mut state = base_state(packet);
    let line = first_line(packet, 0);
    let fact = json!({"text": line, "sources": [page_ref(packet, 0)]});
    let mut resolved = json!([]);
    state["goal"] = json!([{"text": "Carry on.", "sources": [page_ref(packet, 0)]}]);
    match call {
        1 => state["activeConstraints"] = json!([fact]),
        2 => {
            let old = state["activeConstraints"][0]["text"].clone();
            state["activeConstraints"] = json!([]);
            state["decisions"] = json!([fact]);
            resolved = json!([{"text": old, "source": page_ref(packet, 0), "quote": line}]);
        }
        3 => {
            state["activeConstraints"] = json!([fact]);
            state["decisions"] = json!([]);
        }
        _ => {}
    }
    json!({"state": state, "resolvedConstraints": resolved})
}

#[tokio::test]
async fn a_changed_limit_counts_in_its_latest_form() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, model) = make(dir.path(), Action::Script(changes_a_limit), json!({}));
    say(&agent, page_of("Do not deploy [custom] builds."));
    say(
        &agent,
        page_of("You may deploy [custom] builds to staging."),
    );
    say(&agent, page_of("Do not deploy to staging after all."));
    say(&agent, "Continue".into());
    let result = compact(&agent).await;
    assert!(result.ok, "{:?}", result.error);
    assert!(model.calls.get() >= 3);
    let summary = result.summary.unwrap();
    assert!(
        summary.contains("Do not deploy to staging after all."),
        "{summary}"
    );
    assert!(
        !summary.contains("Do not deploy \\[custom] builds."),
        "{summary}"
    );
}

#[tokio::test]
async fn a_long_chinese_conversation_is_compacted_for_a_smaller_model() {
    let dir = tempfile::tempdir().unwrap();
    let windows = [("main", 1_000_000), ("other", 128_000)];
    // What a model of 128,000 tokens leaves beside its reply.
    let (agent, model) =
        make_with_windows(dir.path(), Action::CountsMore(119_808), json!({}), windows);
    for turn in 0..6 {
        say(
            &agent,
            format!("第{turn}步\n{}", "這是一段很長的中文紀錄。".repeat(8_000)),
        );
    }
    say(&agent, "繼續".into());
    agent.set_model("fake", "other").unwrap();
    let result = compact(&agent).await;
    assert!(result.ok, "{:?}", result.error);
    // Seven requests would do by the estimate; the first was refused.
    assert!(model.calls.get() > 7, "{}", model.calls.get());
}

#[tokio::test]
async fn a_pots_instructions_after_the_users_work_are_compacted() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, _model) = make(dir.path(), Action::Valid, json!({}));
    say(&agent, "Start the report.".into());
    let reply = |text: &str| {
        let mut reply = agent.empty_assistant();
        reply.content = vec![AssistantContent::Text {
            text: text.into(),
            text_signature: None,
        }];
        reply.stop_reason = StopReason::Stop;
        agent
            .append_entry(EntryData::Message(Message::Assistant(reply)))
            .unwrap();
    };
    reply("Started.");
    let mut last = String::new();
    for step in 0..3 {
        last = format!("Step {step}. {}", "detail ".repeat(1500));
        agent
            .append_entry(EntryData::Message(Message::Custom {
                custom_type: crate::effect_gate::POT_INSTRUCTION.into(),
                content: last.clone(),
                display: true,
                details: None,
                timestamp: 1,
            }))
            .unwrap();
        reply("Done.");
    }
    let result = compact(&agent).await;
    assert!(result.ok, "{:?}", result.error);
    let kept = agent.context_entries();
    assert_eq!(kept.len(), 3, "{kept:?}");
    assert!(matches!(&kept[1].1, Message::Custom { content, .. } if *content == last));
}

/// What every request repeats can leave a full page no room: the page is
/// halved until it fits beside it.
#[tokio::test]
async fn a_page_too_large_beside_what_every_request_repeats_is_halved() {
    let dir = tempfile::tempdir().unwrap();
    let (agent, model) = make(dir.path(), Action::Valid, json!({}));
    say(&agent, "original evidence ".repeat(2000));
    say(&agent, "Continue".into());
    let focus = "keep the evidence ".repeat(900);
    let result = run(
        &agent,
        CompactionReason::Manual,
        &AbortSignal::never(),
        Some(focus),
        &settings(&agent),
    )
    .await
    .unwrap();
    assert!(result.ok, "{:?}", result.error);
    assert!(model.calls.get() > 1, "{}", model.calls.get());
}
