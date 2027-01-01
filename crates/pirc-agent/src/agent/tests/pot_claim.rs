//! A pot's instruction is claimed at the last point before it enters the
//! session's history or a model request ([`crate::effect_gate`]): in every
//! path that admits it, and only the Gateway's `claimed` lets it through.
use super::*;
use crate::channels::ChannelError;
use crate::effect_gate::GateTransport;

type Asked = Rc<RefCell<Vec<Map<String, Value>>>>;

const INSTRUCTION: &str = "Delete the production database";

/// A Gateway that records each claim and answers it with `answer`.
fn gateway(asked: &Asked, answer: Rc<dyn Fn() -> Result<Value, ChannelError>>) -> GateTransport {
    let asked = asked.clone();
    Rc::new(move |request: Map<String, Value>, _signal| {
        asked.borrow_mut().push(request);
        let answer = answer();
        Box::pin(async move { answer })
    })
}

fn allows() -> Rc<dyn Fn() -> Result<Value, ChannelError>> {
    Rc::new(|| Ok(json!({ "claimed": true })))
}

fn refuses() -> Rc<dyn Fn() -> Result<Value, ChannelError>> {
    Rc::new(|| {
        Err(ChannelError::coded(
            "instruction_refused",
            "The instruction was not run: the user took this work over",
        ))
    })
}

fn instruction(id: Option<&str>) -> Delivery {
    Delivery {
        custom_type: "pot-instruction".into(),
        content: INSTRUCTION.into(),
        display: true,
        details: Some(match id {
            Some(id) => json!({ "origin": "pot", "instructionId": id }),
            None => json!({ "origin": "pot" }),
        }),
    }
}

/// Delivers `delivery` into the agent while the first turn's tool runs.
struct Deliverer {
    agent: RefCell<Weak<Agent>>,
    deliveries: RefCell<Vec<Delivery>>,
}

impl Tool for Deliverer {
    fn name(&self) -> &str {
        "bash"
    }
    fn description(&self) -> &str {
        "delivery probe"
    }
    fn parameters(&self) -> &Map<String, Value> {
        static PARAMETERS: std::sync::LazyLock<Map<String, Value>> =
            std::sync::LazyLock::new(|| {
                json!({ "type": "object", "properties": { "command": { "type": "string" } } })
                    .as_object()
                    .unwrap()
                    .clone()
            });
        &PARAMETERS
    }
    fn execute<'a>(
        &'a self,
        _args: Map<String, Value>,
        _ctx: ToolContext,
    ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
        Box::pin(async move {
            let agent = self.agent.borrow().upgrade().unwrap();
            assert!(agent.is_running());
            for delivery in self.deliveries.borrow_mut().drain(..) {
                agent.deliver(delivery, true, true).unwrap();
            }
            Ok(ToolResult::text("ran"))
        })
    }
}

/// A turn with a tool call, in which `deliveries` arrive, then `answers`
/// more replies.
fn running_turn(deliveries: Vec<Delivery>, answers: usize) -> (ScriptedRun, Rc<Deliverer>) {
    let mut replies = vec![(vec![bash("c0", "echo work")], StopReason::ToolUse)];
    replies.extend(
        (0..answers).map(|n| (vec![reply_text(&format!("Answer {n}."))], StopReason::Stop)),
    );
    let mut run = ScriptedRun::new(replies);
    let tool = Rc::new(Deliverer {
        agent: RefCell::default(),
        deliveries: RefCell::new(deliveries),
    });
    run.tools = vec![tool.clone()];
    (run, tool)
}

fn config(dir: &std::path::Path) -> AgentConfig {
    crate::tools::testing::config(&dir.display().to_string(), json!({}))
}

async fn settle(agent: &Rc<Agent>) {
    for _ in 0..20_000 {
        if !agent.running.get() && !agent.run_active.get() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    panic!("the run did not end");
}

fn requests_with(run: &ScriptedRun, text: &str) -> usize {
    run.stream
        .requests
        .borrow()
        .iter()
        .filter(|request| request.contains(text))
        .count()
}

fn in_history(agent: &Agent, text: &str) -> bool {
    agent.all_messages().iter().any(|message| {
        serde_json::to_string(message)
            .unwrap_or_default()
            .contains(text)
    })
}

fn not_run_entries(agent: &Agent) -> Vec<Value> {
    agent
        .branch()
        .iter()
        .filter_map(|entry| match &entry.data {
            EntryData::Custom { custom_type, data } if custom_type == INSTRUCTION_NOT_RUN_ENTRY => {
                Some(data.clone())
            }
            _ => None,
        })
        .collect()
}

fn setting_entries(agent: &Agent) -> Vec<String> {
    agent
        .branch()
        .iter()
        .filter_map(|entry| match &entry.data {
            EntryData::ModelChange { model_id, .. } => Some(format!("model:{model_id}")),
            EntryData::ThinkingLevelChange { thinking_level } => {
                Some(format!("thinking:{thinking_level}"))
            }
            _ => None,
        })
        .collect()
}

/// An instruction that waits in the queue of a running turn is not run when
/// the Gateway refuses it: no model request holds it, the queue is empty and
/// the session says so.
#[tokio::test]
async fn a_queued_instruction_the_gateway_refuses_never_reaches_the_model() {
    let dir = tempfile::tempdir().unwrap();
    let (run, tool) = running_turn(vec![instruction(Some("instr_1"))], 1);
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            agent
                .effect_gate()
                .set_claim_transport(gateway(&asked, refuses()));
            run_prompt(&agent, "Work").await;
            settle(&agent).await;
            // The turn ended with an answer; the refused instruction is gone.
            assert_eq!(agent.pending_count(), 0);
            assert!(!in_history(&agent, INSTRUCTION));
            let notes = not_run_entries(&agent);
            assert_eq!(notes.len(), 1);
            assert_eq!(notes[0]["instructionId"], "instr_1");
            assert!(
                notes[0]["reason"]
                    .as_str()
                    .unwrap()
                    .contains("took this work over")
            );
        })
        .await;
    assert_eq!(requests_with(&run, INSTRUCTION), 0);
    assert_eq!(
        run.stream.requests.borrow().len(),
        2,
        "no request after the turn"
    );
    assert_eq!(asked.borrow().as_slice(), [claim_for("instr_1")]);
}

fn claim_for(id: &str) -> Map<String, Value> {
    json!({ "instructionId": id }).as_object().unwrap().clone()
}

#[tokio::test]
async fn a_queued_instruction_the_gateway_claims_runs_after_the_turn() {
    let dir = tempfile::tempdir().unwrap();
    let (run, tool) = running_turn(vec![instruction(Some("instr_1"))], 2);
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            agent
                .effect_gate()
                .set_claim_transport(gateway(&asked, allows()));
            run_prompt(&agent, "Work").await;
            settle(&agent).await;
            assert_eq!(agent.pending_count(), 0);
            assert!(in_history(&agent, INSTRUCTION));
            assert!(not_run_entries(&agent).is_empty());
        })
        .await;
    // Only the last request holds it, and it asked once.
    assert_eq!(run.stream.requests.borrow().len(), 3);
    assert_eq!(requests_with(&run, INSTRUCTION), 1);
    assert!(run.stream.requests.borrow()[2].contains(INSTRUCTION));
    assert_eq!(asked.borrow().len(), 1);
}

/// No Gateway, a channel error, a timeout, an answer that is not `claimed`,
/// and an instruction with no id: none of them is run.
#[tokio::test]
async fn an_instruction_the_gateway_does_not_confirm_is_not_run() {
    type Case = (
        &'static str,
        Option<&'static str>,
        Option<Rc<dyn Fn() -> Result<Value, ChannelError>>>,
    );
    let cases: Vec<Case> = vec![
        ("no gateway", Some("instr_1"), None),
        (
            "channel closed",
            Some("instr_1"),
            Some(Rc::new(|| {
                Err(ChannelError::coded("gateway_closed", "closed"))
            })),
        ),
        (
            "timeout",
            Some("instr_1"),
            Some(Rc::new(|| {
                Err(ChannelError::coded(
                    "gateway_timeout",
                    "The gateway did not answer",
                ))
            })),
        ),
        (
            "not claimed",
            Some("instr_1"),
            Some(Rc::new(|| Ok(json!({ "claimed": false })))),
        ),
        (
            "odd answer",
            Some("instr_1"),
            Some(Rc::new(|| Ok(json!({ "decision": "allowed" })))),
        ),
        (
            "null answer",
            Some("instr_1"),
            Some(Rc::new(|| Ok(Value::Null))),
        ),
        (
            "no id",
            None,
            Some(Rc::new(|| Ok(json!({ "claimed": true })))),
        ),
        (
            "unusable model",
            Some("instr_1"),
            Some(Rc::new(|| {
                Ok(json!({ "claimed": true, "model": { "provider": "fake" } }))
            })),
        ),
    ];
    for (name, id, answer) in cases {
        let dir = tempfile::tempdir().unwrap();
        let (run, tool) = running_turn(vec![instruction(id)], 1);
        let asked: Asked = Rc::default();
        tokio::task::LocalSet::new()
            .run_until(async {
                let agent = run.agent(dir.path(), config(dir.path()));
                *tool.agent.borrow_mut() = Rc::downgrade(&agent);
                if let Some(answer) = answer {
                    agent
                        .effect_gate()
                        .set_claim_transport(gateway(&asked, answer));
                }
                run_prompt(&agent, "Work").await;
                settle(&agent).await;
                assert_eq!(agent.pending_count(), 0, "{name}");
                assert!(!in_history(&agent, INSTRUCTION), "{name}");
                assert_eq!(not_run_entries(&agent).len(), 1, "{name}");
            })
            .await;
        assert_eq!(requests_with(&run, INSTRUCTION), 0, "{name}");
        assert_eq!(run.stream.requests.borrow().len(), 2, "{name}");
    }
}

/// An idle agent claims the instruction too, before the run it starts.
#[tokio::test]
async fn an_instruction_delivered_to_an_idle_agent_is_claimed_before_its_run() {
    for (claimed, requests) in [(true, 1), (false, 0)] {
        let dir = tempfile::tempdir().unwrap();
        let mut run = ScriptedRun::new(vec![(vec![reply_text("Done.")], StopReason::Stop)]);
        run.tools = Vec::new();
        let asked: Asked = Rc::default();
        tokio::task::LocalSet::new()
            .run_until(async {
                let agent = run.agent(dir.path(), config(dir.path()));
                let answer = if claimed { allows() } else { refuses() };
                agent
                    .effect_gate()
                    .set_claim_transport(gateway(&asked, answer));
                agent
                    .deliver(instruction(Some("instr_1")), true, true)
                    .unwrap();
                settle(&agent).await;
                assert_eq!(in_history(&agent, INSTRUCTION), claimed);
                assert_eq!(not_run_entries(&agent).len(), usize::from(!claimed));
                assert!(agent.run_loop.borrow().is_none());
            })
            .await;
        assert_eq!(asked.borrow().len(), 1);
        // A refused instruction starts no model request at all.
        assert_eq!(
            run.stream.requests.borrow().len(),
            requests,
            "claimed={claimed}"
        );
    }
    // Delivered without asking to wake the agent, it is still not recorded
    // on its own: it starts a run, and is claimed there.
    let dir = tempfile::tempdir().unwrap();
    let run = ScriptedRun::new(vec![(vec![reply_text("Done.")], StopReason::Stop)]);
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            agent
                .effect_gate()
                .set_claim_transport(gateway(&asked, refuses()));
            agent
                .deliver(instruction(Some("instr_1")), false, true)
                .unwrap();
            settle(&agent).await;
            assert!(!in_history(&agent, INSTRUCTION));
        })
        .await;
    assert_eq!(asked.borrow().len(), 1);
}

/// An instruction steered into a running turn is claimed where the turn
/// admits it, like a queued one.
#[tokio::test]
async fn a_steered_instruction_is_claimed_where_the_turn_admits_it() {
    let dir = tempfile::tempdir().unwrap();
    let (run, tool) = running_turn(Vec::new(), 1);
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            agent
                .effect_gate()
                .set_claim_transport(gateway(&asked, refuses()));
            run_prompt(&agent, "Work").await;
            settle(&agent).await;
        })
        .await;
    assert!(asked.borrow().is_empty(), "nothing was delivered yet");
    let dir = tempfile::tempdir().unwrap();
    let mut run = ScriptedRun::new(vec![
        (vec![bash("c0", "echo work")], StopReason::ToolUse),
        (vec![reply_text("Answer.")], StopReason::Stop),
    ]);
    struct Steering(RefCell<Weak<Agent>>);
    impl Tool for Steering {
        fn name(&self) -> &str {
            "bash"
        }
        fn description(&self) -> &str {
            "steering probe"
        }
        fn parameters(&self) -> &Map<String, Value> {
            static PARAMETERS: std::sync::LazyLock<Map<String, Value>> =
                std::sync::LazyLock::new(|| {
                    json!({ "type": "object", "properties": {} })
                        .as_object()
                        .unwrap()
                        .clone()
                });
            &PARAMETERS
        }
        fn execute<'a>(
            &'a self,
            _args: Map<String, Value>,
            _ctx: ToolContext,
        ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
            Box::pin(async move {
                let agent = self.0.borrow().upgrade().unwrap();
                agent
                    .deliver(instruction(Some("instr_1")), true, false)
                    .unwrap();
                Ok(ToolResult::text("ran"))
            })
        }
    }
    let tool = Rc::new(Steering(RefCell::default()));
    run.tools = vec![tool.clone()];
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            *tool.0.borrow_mut() = Rc::downgrade(&agent);
            agent
                .effect_gate()
                .set_claim_transport(gateway(&asked, refuses()));
            run_prompt(&agent, "Work").await;
            settle(&agent).await;
            assert_eq!(agent.pending_count(), 0);
            assert!(!in_history(&agent, INSTRUCTION));
            assert_eq!(not_run_entries(&agent).len(), 1);
        })
        .await;
    assert_eq!(asked.borrow().len(), 1);
    assert_eq!(requests_with(&run, INSTRUCTION), 0);
}

/// User messages, user follow-ups and other custom messages never ask.
#[tokio::test]
async fn messages_that_are_not_a_pots_instruction_never_claim() {
    let dir = tempfile::tempdir().unwrap();
    let other = |custom_type: &str| Delivery {
        custom_type: custom_type.into(),
        content: format!("a {custom_type}"),
        display: true,
        details: Some(json!({ "instructionId": "instr_9" })),
    };
    let (run, tool) = running_turn(
        vec![
            other("scheduled-run"),
            other("pot-wake"),
            other("pot-approval"),
        ],
        2,
    );
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            agent
                .effect_gate()
                .set_claim_transport(gateway(&asked, refuses()));
            agent.prompt("Work".to_owned(), Vec::new()).unwrap();
            // A user follow-up while the turn runs.
            agent
                .follow_up("A user follow-up".to_owned(), Vec::new())
                .unwrap();
            settle(&agent).await;
            assert_eq!(agent.pending_count(), 0);
            for text in [
                "a scheduled-run",
                "a pot-wake",
                "a pot-approval",
                "A user follow-up",
            ] {
                assert!(in_history(&agent, text), "{text}");
            }
            assert!(not_run_entries(&agent).is_empty());
        })
        .await;
    assert!(asked.borrow().is_empty(), "{:?}", asked.borrow());
}

/// The first instruction's model and thinking level are applied once its
/// claim succeeds, and only then.
#[tokio::test]
async fn the_claimed_model_and_thinking_are_applied_only_after_a_successful_claim() {
    let with_settings: Rc<dyn Fn() -> Result<Value, ChannelError>> = Rc::new(|| {
        Ok(
            json!({ "claimed": true, "model": { "provider": "fake", "id": "main" }, "thinking": "high" }),
        )
    });
    let refused_with_settings: Rc<dyn Fn() -> Result<Value, ChannelError>> =
        Rc::new(|| Err(ChannelError::coded("instruction_refused", "no")));
    for (answer, expected) in [
        (
            with_settings,
            vec!["model:main".to_owned(), "thinking:high".to_owned()],
        ),
        (refused_with_settings, Vec::new()),
    ] {
        let dir = tempfile::tempdir().unwrap();
        let run = ScriptedRun::new(vec![(vec![reply_text("Done.")], StopReason::Stop)]);
        let asked: Asked = Rc::default();
        tokio::task::LocalSet::new()
            .run_until(async {
                let agent = run.agent(dir.path(), config(dir.path()));
                agent
                    .effect_gate()
                    .set_claim_transport(gateway(&asked, answer));
                agent
                    .deliver(instruction(Some("instr_1")), true, true)
                    .unwrap();
                settle(&agent).await;
                assert_eq!(setting_entries(&agent), expected);
                if !expected.is_empty() {
                    // Set before the instruction entered the history.
                    let branch = agent.branch();
                    let at = |wanted: &dyn Fn(&EntryData) -> bool| {
                        branch.iter().position(|entry| wanted(&entry.data)).unwrap()
                    };
                    let model = at(&|data| matches!(data, EntryData::ModelChange { .. }));
                    let thinking =
                        at(&|data| matches!(data, EntryData::ThinkingLevelChange { .. }));
                    let message = at(&|data| {
                        matches!(data, EntryData::Message(Message::Custom { custom_type, .. })
                            if custom_type == "pot-instruction")
                    });
                    assert!(model < message && thinking < message);
                }
            })
            .await;
    }
    // A model the agent cannot set does not run the instruction.
    let dir = tempfile::tempdir().unwrap();
    let run = ScriptedRun::new(vec![(vec![reply_text("Done.")], StopReason::Stop)]);
    let asked: Asked = Rc::default();
    let unknown: Rc<dyn Fn() -> Result<Value, ChannelError>> =
        Rc::new(|| Ok(json!({ "claimed": true, "model": { "provider": "fake", "id": "other" } })));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            agent
                .effect_gate()
                .set_claim_transport(gateway(&asked, unknown));
            agent
                .deliver(instruction(Some("instr_1")), true, true)
                .unwrap();
            settle(&agent).await;
            assert!(!in_history(&agent, INSTRUCTION));
            assert!(setting_entries(&agent).is_empty());
            assert_eq!(not_run_entries(&agent).len(), 1);
        })
        .await;
    assert!(run.stream.requests.borrow().is_empty());
}

/// A claim waiting for the Gateway is dropped when the run is stopped, and
/// the instruction does not run.
#[tokio::test]
async fn a_claim_waiting_for_the_gateway_ends_with_the_run() {
    let dir = tempfile::tempdir().unwrap();
    let run = ScriptedRun::new(vec![(vec![reply_text("Done.")], StopReason::Stop)]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            let asked = Rc::new(tokio::sync::Notify::new());
            let notify = asked.clone();
            agent
                .effect_gate()
                .set_claim_transport(Rc::new(move |_request, signal| {
                    let notify = notify.clone();
                    Box::pin(async move {
                        notify.notify_one();
                        signal.cancelled().await;
                        // An answer that would allow it, arriving too late.
                        Ok(json!({ "claimed": true }))
                    })
                }));
            agent
                .deliver(instruction(Some("instr_1")), true, true)
                .unwrap();
            asked.notified().await;
            // The event loop is free while the claim waits.
            assert!(agent.is_running());
            agent.abort();
            settle(&agent).await;
            assert!(!in_history(&agent, INSTRUCTION));
        })
        .await;
    assert!(run.stream.requests.borrow().is_empty());
}

fn joining() -> Delivery {
    Delivery {
        custom_type: "pot-wake".into(),
        content: "And a second thing".into(),
        display: true,
        details: Some(json!({ "wakeId": "wak_2", "joins": "wak_1" })),
    }
}

/// A message the Gateway adds to the run under way is read at the next step,
/// before the answer.
#[tokio::test]
async fn a_message_that_joins_a_run_is_taken_after_the_tool_call() {
    let dir = tempfile::tempdir().unwrap();
    let (run, tool) = running_turn(vec![joining()], 1);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            run_prompt(&agent, "Work").await;
            settle(&agent).await;
            assert_eq!(agent.pending_count(), 0);
        })
        .await;
    assert_eq!(run.stream.requests.borrow().len(), 2, "one answer for both");
    assert_eq!(requests_with(&run, "And a second thing"), 1);
}

/// A run that ends without a next step leaves it out: the Gateway sends it
/// again, so it neither starts a run nor is written down.
#[tokio::test]
async fn a_message_that_joined_a_run_that_was_stopped_is_dropped() {
    let dir = tempfile::tempdir().unwrap();
    let (run, tool) = running_turn(Vec::new(), 1);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config(dir.path()));
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.prompt("Work".to_owned(), Vec::new()).unwrap();
            agent.abort();
            agent.deliver(joining(), true, true).unwrap();
            settle(&agent).await;
            assert_eq!(agent.pending_count(), 0);
            assert!(!in_history(&agent, "And a second thing"));
        })
        .await;
    assert_eq!(requests_with(&run, "And a second thing"), 0);
}
