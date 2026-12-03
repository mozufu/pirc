//! The pot gate on the tool path ([`crate::effect_gate`]): a gated session's
//! tool runs only after the Gateway answers `allowed`; other sessions never
//! ask.
use super::*;
use crate::effect_gate::GateTransport;

type Asked = Rc<RefCell<Vec<Map<String, Value>>>>;

/// A Gateway that answers each request by the command it carries, and
/// records what it was asked.
fn gateway(asked: &Asked) -> GateTransport {
    let asked = asked.clone();
    Rc::new(move |request: Map<String, Value>, _signal| {
        asked.borrow_mut().push(request.clone());
        let command = request["args"]["command"]
            .as_str()
            .unwrap_or_default()
            .to_owned();
        Box::pin(async move {
            match command.as_str() {
                "echo refused" => Ok(json!({ "decision": "refused", "code": "x",
                    "message": "not in the pot's permissions" })),
                "git push" => Ok(json!({ "decision": "awaiting_approval",
                    "effectApprovalId": "eappr_1", "message": "The user is asked." })),
                "echo lost" => Err(crate::channels::ChannelError::coded(
                    "gateway_timeout",
                    "The gateway did not answer",
                )),
                "echo odd" => Ok(json!({ "decision": "maybe" })),
                _ => Ok(json!({ "decision": "allowed", "scope": "pot" })),
            }
        })
    })
}

fn run_with(commands: &[&str]) -> (ScriptedRun, Rc<Shell>) {
    let calls = commands
        .iter()
        .enumerate()
        .map(|(index, command)| bash(&format!("c{index}"), command))
        .collect();
    let mut run = ScriptedRun::new(vec![
        (calls, StopReason::ToolUse),
        (vec![reply_text("Done.")], StopReason::Stop),
    ]);
    let shell = Rc::new(Shell::default());
    run.tools = vec![shell.clone()];
    (run, shell)
}

fn ran(shell: &Shell) -> Vec<String> {
    shell
        .ran
        .borrow()
        .iter()
        .map(|(command, _)| command.clone())
        .collect()
}

#[tokio::test]
async fn a_gated_tool_runs_only_after_an_allowed_answer() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let (run, shell) = run_with(&[
        "echo refused",
        "git push",
        "echo lost",
        "echo odd",
        "echo allowed",
    ]);
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.effect_gate().set_transport(gateway(&asked));
            run_prompt(&agent, "Run them").await;
        })
        .await;
    // Refused, waiting for the user, no answer, an answer it cannot read:
    // none of them ran.
    assert_eq!(ran(&shell), ["echo allowed"]);
    let asked = asked.borrow();
    assert_eq!(asked.len(), 5);
    assert!(asked.iter().all(|request| request["tool"] == "bash"));
    // The push is named and asked about as outbound.
    assert_eq!(asked[1]["class"], "irreversible_or_outbound");
    assert_eq!(asked[1]["what"], "git push");
    assert!(asked[0].get("class").is_none());
    // The model is told why each call did not run.
    let requests = run.stream.requests.borrow();
    let results = format!("{:?}", requests.last().unwrap());
    for shown in [
        "not in the pot's permissions",
        "The user is asked.",
        "the pot gate could not decide it",
        "no usable answer",
    ] {
        assert!(results.contains(shown), "{shown}: {results}");
    }
}

#[tokio::test]
async fn work_a_pot_instructed_is_gated_and_other_sessions_never_ask() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let (run, shell) = run_with(&["echo refused"]);
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config.clone());
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.effect_gate().set_transport(gateway(&asked));
            run_prompt(&agent, "Run it").await;
            // Not a pot's session: no round trip, the tool ran.
            assert!(asked.borrow().is_empty());
            assert_eq!(ran(&shell), ["echo refused"]);
            // A pot's instruction arrives: from now on every call asks.
            agent
                .deliver(
                    Delivery {
                        custom_type: "pot-instruction".into(),
                        content: "Instruction from Tester".into(),
                        display: true,
                        details: Some(json!({ "origin": "pot", "trust": "external" })),
                    },
                    false,
                    true,
                )
                .unwrap();
            assert_eq!(
                agent.effect_gate().caller(false, Vec::new),
                Some(pirc_protocol::effect::Caller::Work)
            );
        })
        .await;
    // A new agent on the same session finds the instruction in it.
    let (run, shell) = run_with(&["echo refused"]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.effect_gate().set_transport(gateway(&asked));
            run_prompt(&agent, "Run it again").await;
        })
        .await;
    assert_eq!(asked.borrow().len(), 1);
    assert!(ran(&shell).is_empty());
}

#[tokio::test]
async fn a_gated_session_without_a_gateway_runs_nothing_but_reads() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let (run, shell) = run_with(&["echo allowed"]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            run_prompt(&agent, "Run it").await;
        })
        .await;
    assert!(ran(&shell).is_empty());
    let requests = run.stream.requests.borrow();
    assert!(format!("{:?}", requests.last().unwrap()).contains("no way to the pot gate"));
}

/// A `ptc` script's operations go through the same chain as direct calls
/// (`invoke_operation`), so each is asked about too.
#[tokio::test]
async fn an_operation_from_a_script_is_asked_about_like_a_direct_call() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let (run, shell) = run_with(&[]);
    let asked: Asked = Rc::default();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.effect_gate().set_transport(gateway(&asked));
            for command in ["echo refused", "echo allowed"] {
                let outcome = agent
                    .run_operation(
                        "ptc-1",
                        "bash",
                        json!({ "command": command }).as_object().unwrap().clone(),
                        &AbortSignal::never(),
                        &format!("op-{command}"),
                        OperationOptions::default(),
                    )
                    .await;
                assert_eq!(
                    outcome.stage == OperationStage::Executed,
                    command == "echo allowed",
                    "{command}: {:?}",
                    outcome.result
                );
            }
        })
        .await;
    assert_eq!(asked.borrow().len(), 2);
    assert_eq!(ran(&shell), ["echo allowed"]);
}

/// A call cancelled while it waits for the gate's answer never runs, even
/// if the answer then allows it.
#[tokio::test]
async fn a_call_cancelled_while_the_gate_decides_never_runs() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let (run, shell) = run_with(&[]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            let controller = crate::signal::AbortController::new();
            let asked = Rc::new(tokio::sync::Notify::new());
            let notify = asked.clone();
            agent
                .effect_gate()
                .set_transport(Rc::new(move |_request, signal| {
                    let notify = notify.clone();
                    Box::pin(async move {
                        notify.notify_one();
                        signal.cancelled().await;
                        // An answer that would allow it, arriving too late.
                        Ok(json!({ "decision": "allowed" }))
                    })
                }));
            let signal = controller.signal();
            let call = {
                let agent = agent.clone();
                tokio::task::spawn_local(async move {
                    agent
                        .run_operation(
                            "ptc-1",
                            "bash",
                            json!({ "command": "echo late" })
                                .as_object()
                                .unwrap()
                                .clone(),
                            &signal,
                            "op-late",
                            OperationOptions::default(),
                        )
                        .await
                })
            };
            asked.notified().await;
            controller.abort();
            let outcome = call.await.unwrap();
            assert_eq!(outcome.stage, OperationStage::Cancelled);
        })
        .await;
    assert!(ran(&shell).is_empty());
}

/// The Gateway matches each allowed call with the Node's report of its end
/// by the call id: the id the gate is asked with is the id of the call's
/// `tool_execution_end`, for a direct call and for a script's operation.
#[tokio::test]
async fn the_gate_is_asked_with_the_id_the_call_ends_with() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let (run, shell) = run_with(&["echo direct"]);
    let asked: Asked = Rc::default();
    let events: Rc<RefCell<Vec<Value>>> = Rc::default();
    let seen = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event: Value| {
        if event["type"] == "tool_execution_end" {
            seen.borrow_mut().push(event);
        }
    });
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.effect_gate().set_transport(gateway(&asked));
            run_prompt(&agent, "Run it").await;
            let outcome = agent
                .run_operation(
                    "ptc-1",
                    "bash",
                    json!({ "command": "echo operation" })
                        .as_object()
                        .unwrap()
                        .clone(),
                    &AbortSignal::never(),
                    "op-1",
                    OperationOptions::default(),
                )
                .await;
            assert_eq!(outcome.stage, OperationStage::Executed);
        })
        .await;
    assert_eq!(ran(&shell), ["echo direct", "echo operation"]);
    let asked: Vec<Value> = asked
        .borrow()
        .iter()
        .map(|request| request["toolCallId"].clone())
        .collect();
    let ended: Vec<Value> = events
        .borrow()
        .iter()
        .map(|event| event["toolCallId"].clone())
        .collect();
    assert_eq!(asked, [json!("c0"), json!("op-1")]);
    assert_eq!(ended, asked);
}
