//! What a stop leaves behind (P82): nothing starts by itself, nothing that
//! arrived is lost.

use super::*;

/// Holds a run's start until released.
#[derive(Default)]
struct HeldStart {
    hold: Cell<bool>,
    entered: Cell<bool>,
    release: tokio::sync::Notify,
}

impl Feature for HeldStart {
    fn name(&self) -> &'static str {
        "test-held-start"
    }

    fn before_model_start<'a>(
        &'a self,
        _agent: &'a Rc<Agent>,
        _signal: &'a AbortSignal,
    ) -> LocalBoxFuture<'a, Result<Option<BeforeStart>, String>> {
        Box::pin(async move {
            if self.hold.replace(false) {
                self.entered.set(true);
                self.release.notified().await;
            }
            Ok(None)
        })
    }
}

/// Holds a run's end until released, as repository memory does while it
/// finishes.
#[derive(Default)]
struct HeldSettle {
    hold: Cell<bool>,
    entered: Cell<bool>,
    release: tokio::sync::Notify,
}

impl Feature for HeldSettle {
    fn name(&self) -> &'static str {
        "test-held-settle"
    }

    fn agent_settled<'a>(
        &'a self,
        _agent: &'a Rc<Agent>,
    ) -> LocalBoxFuture<'a, Result<(), String>> {
        Box::pin(async move {
            if self.hold.replace(false) {
                self.entered.set(true);
                self.release.notified().await;
            }
            Ok(())
        })
    }
}

fn setup(
    dir: &std::path::Path,
    replies: usize,
    features: Vec<Rc<dyn Feature>>,
) -> (ScriptedRun, Rc<Agent>) {
    let workspace = dir.join("workspace");
    std::fs::create_dir_all(&workspace).unwrap();
    let config = crate::tools::testing::config(&workspace.display().to_string(), json!({}));
    let mut run = ScriptedRun::new(
        (0..replies)
            .map(|_| (vec![reply_text("Done.")], StopReason::Stop))
            .collect(),
    );
    run.features = features;
    let agent = run.agent(dir, config);
    (run, agent)
}

async fn until(what: &str, done: impl Fn() -> bool) {
    for _ in 0..2_000 {
        if done() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(1)).await;
    }
    panic!("never: {what}");
}

/// A minute of the test's clock in which nothing may start.
async fn stays_idle(agent: &Rc<Agent>, run: &ScriptedRun, requests: usize) {
    tokio::time::pause();
    tokio::time::sleep(Duration::from_secs(60)).await;
    tokio::time::resume();
    assert!(!agent.running.get(), "a run started by itself");
    assert_eq!(run.stream.requests.borrow().len(), requests);
}

fn history(agent: &Rc<Agent>) -> String {
    serde_json::to_string(&agent.all_messages()).unwrap()
}

fn finished_notice(text: &str) -> Delivery {
    Delivery {
        custom_type: "background-task-finished".to_owned(),
        content: text.to_owned(),
        display: true,
        details: None,
    }
}

#[tokio::test]
async fn a_stop_during_a_start_refuses_the_message() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let held = Rc::new(HeldStart::default());
            held.hold.set(true);
            let (run, agent) = setup(dir.path(), 1, vec![held.clone()]);
            let sending = {
                let agent = agent.clone();
                tokio::task::spawn_local(async move {
                    agent
                        .prompt_admitted("run the command".to_owned(), Vec::new())
                        .await
                })
            };
            until("the start", || held.entered.get()).await;
            agent.abort();
            assert_eq!(sending.await.unwrap(), Err(STOPPED_BEFORE_SENT.to_owned()));
            agent.idle().await;
            stays_idle(&agent, &run, 0).await;
            assert!(!history(&agent).contains("run the command"));
        })
        .await;
}

#[tokio::test]
async fn a_result_that_woke_a_stopped_start_waits_for_the_next_message() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let held = Rc::new(HeldStart::default());
            held.hold.set(true);
            let (run, agent) = setup(dir.path(), 1, vec![held.clone()]);
            agent
                .deliver(finished_notice("task abcd1234 finished"), true, false)
                .unwrap();
            until("the start", || held.entered.get()).await;
            agent.abort();
            agent.idle().await;
            stays_idle(&agent, &run, 0).await;
            run_prompt(&agent, "what happened?").await;
            let requests = run.stream.requests.borrow();
            assert!(requests[0].contains("task abcd1234 finished"));
        })
        .await;
}

#[tokio::test]
async fn a_queued_message_and_a_result_left_after_a_stop_start_nothing() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let settling = Rc::new(HeldSettle::default());
            settling.hold.set(true);
            let (run, agent) = setup(dir.path(), 2, vec![settling.clone()]);
            agent.prompt("first".to_owned(), Vec::new()).unwrap();
            until("the run's end", || settling.entered.get()).await;
            // The run is over, its settling is not: a result arrives, and
            // the user stops.
            agent
                .follow_ups
                .borrow_mut()
                .push(QueueItem::Custom(Box::new(Message::Custom {
                    custom_type: "background-task-finished".to_owned(),
                    content: "task abcd1234 finished".to_owned(),
                    display: true,
                    details: None,
                    timestamp: 1,
                })));
            agent.abort();
            settling.release.notify_one();
            stays_idle(&agent, &run, 1).await;
            assert!(history(&agent).contains("task abcd1234 finished"));
            run_prompt(&agent, "what happened?").await;
            assert!(run.stream.requests.borrow()[1].contains("task abcd1234 finished"));
        })
        .await;
}

#[tokio::test]
async fn clearing_the_queue_keeps_background_results() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let held = Rc::new(HeldStart::default());
            held.hold.set(true);
            let (run, agent) = setup(dir.path(), 1, vec![held.clone()]);
            agent.prompt("first".to_owned(), Vec::new()).unwrap();
            until("the start", || held.entered.get()).await;
            agent
                .deliver(finished_notice("task abcd1234 finished"), true, false)
                .unwrap();
            agent.follow_up("later".to_owned(), Vec::new()).unwrap();
            assert_eq!(
                agent.clear_queue(),
                json!({ "steering": [], "followUp": ["later"] })
            );
            agent.abort();
            agent.idle().await;
            stays_idle(&agent, &run, 0).await;
            run_prompt(&agent, "what happened?").await;
            let requests = run.stream.requests.borrow();
            assert!(requests[0].contains("task abcd1234 finished"));
            assert!(!requests[0].contains("later"));
        })
        .await;
}

#[tokio::test]
async fn a_todo_list_due_at_a_stopped_start_is_sent_with_the_next_run() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let held = Rc::new(HeldStart::default());
            let (run, agent) = setup(
                dir.path(),
                1,
                vec![crate::features::todo::feature(), held.clone()],
            );
            agent.init().await.unwrap();
            // A compaction drops the list from the context: it is due again.
            agent
                .prompt("/todo add Write the report".to_owned(), Vec::new())
                .unwrap();
            tokio::task::yield_now().await;
            for feature in agent.features.clone() {
                feature.after_compact(&agent).await.unwrap();
            }
            let before = history(&agent).matches("Write the report").count();
            held.hold.set(true);
            agent.prompt("first".to_owned(), Vec::new()).unwrap();
            until("the start", || held.entered.get()).await;
            agent.abort();
            agent.idle().await;
            assert!(history(&agent).matches("Write the report").count() > before);
            run_prompt(&agent, "go on").await;
            assert!(run.stream.requests.borrow()[0].contains("Write the report"));
        })
        .await;
}

fn goal(agent: &Rc<Agent>) -> Value {
    agent
        .custom_entries("goal-state-v1")
        .into_iter()
        .rev()
        .find_map(|entry| match entry.data {
            EntryData::Custom { data, .. } => Some(data),
            _ => None,
        })
        .unwrap_or(Value::Null)
}

#[tokio::test]
async fn a_stop_while_the_next_round_starts_pauses_the_goal() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let held = Rc::new(HeldStart::default());
            held.hold.set(true);
            let (run, agent) = setup(
                dir.path(),
                1,
                vec![crate::features::goal::feature(), held.clone()],
            );
            agent.init().await.unwrap();
            agent
                .prompt("/goal set Ship it".to_owned(), Vec::new())
                .unwrap();
            until("the round's start", || held.entered.get()).await;
            agent.abort();
            agent.idle().await;
            assert_eq!(goal(&agent)["phase"], "paused");
            stays_idle(&agent, &run, 0).await;
        })
        .await;
}

#[tokio::test]
async fn a_stop_after_a_round_ended_pauses_the_goal() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let settling = Rc::new(HeldSettle::default());
            settling.hold.set(true);
            let (run, agent) = setup(
                dir.path(),
                1,
                vec![settling.clone(), crate::features::goal::feature()],
            );
            agent.init().await.unwrap();
            agent
                .prompt("/goal set Ship it".to_owned(), Vec::new())
                .unwrap();
            until("the round's end", || settling.entered.get()).await;
            agent.abort();
            settling.release.notify_one();
            stays_idle(&agent, &run, 1).await;
            assert_eq!(goal(&agent)["phase"], "paused");
        })
        .await;
}

#[tokio::test]
async fn resuming_a_goal_delivers_the_reports_a_stop_held_back() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let held = Rc::new(HeldStart::default());
            held.hold.set(true);
            let (team, report) = crate::features::team::reporting_feature();
            let (run, agent) = setup(
                dir.path(),
                2,
                vec![team, crate::features::goal::feature(), held.clone()],
            );
            // Two rounds are left after the stopped one.
            agent.init().await.unwrap();
            agent
                .prompt("/goal set Ship it".to_owned(), Vec::new())
                .unwrap();
            tokio::task::yield_now().await;
            until("the round's start", || held.entered.get()).await;
            agent
                .prompt("/goal rounds 3".to_owned(), Vec::new())
                .unwrap();
            agent.abort();
            agent.idle().await;
            report(
                &agent,
                json!({ "id": "e1", "kind": "result", "from": "scout", "body": "found it" }),
            );
            stays_idle(&agent, &run, 0).await;
            agent.prompt("/goal resume".to_owned(), Vec::new()).unwrap();
            until("the resumed round", || {
                !run.stream.requests.borrow().is_empty()
            })
            .await;
            assert!(run.stream.requests.borrow()[0].contains("found it"));
            agent.abort();
            agent.idle().await;
        })
        .await;
}

/// The node's model catalog, answered only once released.
fn held_catalog(path: &std::path::Path) -> (Rc<Cell<bool>>, Rc<tokio::sync::Notify>) {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let listener = tokio::net::UnixListener::bind(path).unwrap();
    let asked = Rc::new(Cell::new(false));
    let release = Rc::new(tokio::sync::Notify::new());
    let (seen, go) = (asked.clone(), release.clone());
    tokio::task::spawn_local(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut request = [0u8; 4096];
        let _ = socket.read(&mut request).await.unwrap();
        seen.set(true);
        go.notified().await;
        let body = json!({ "providers": {} }).to_string();
        let response = format!(
            "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
            body.len()
        );
        socket.write_all(response.as_bytes()).await.unwrap();
    });
    (asked, release)
}

#[tokio::test]
async fn a_stop_before_the_agent_takes_the_message_cancels_it() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let socket = dir.path().join("i.sock");
            let (asked, release) = held_catalog(&socket);
            let workspace = dir.path().join("workspace");
            std::fs::create_dir_all(&workspace).unwrap();
            let mut config =
                crate::tools::testing::config(&workspace.display().to_string(), json!({}));
            config.models = serde_json::from_value(json!({ "providers": {}, "inference":
                { "socketPath": socket.display().to_string(), "token": "t" } }))
            .unwrap();
            let events: Rc<RefCell<Vec<String>>> = Rc::default();
            let sink = events.clone();
            let agent = Agent::new(AgentOptions {
                store: SessionStore::open(dir.path().join("session"), &config.workspace).unwrap(),
                config,
                capabilities: Default::default(),
                role: None,
                emit: Rc::new(move |event: Value| {
                    sink.borrow_mut()
                        .push(event["type"].as_str().unwrap_or_default().to_owned())
                }),
                ui: Rc::new(crate::tools::testing::TestUi::default()),
                has_ui: false,
                tools: Vec::new(),
                features: Vec::new(),
                acquire_write: None,
                allowed_tools: None,
                stream_override: None,
            });
            let sending = {
                let agent = agent.clone();
                tokio::task::spawn_local(async move {
                    crate::rpc::handle_command(
                        &agent,
                        &json!({ "type": "prompt", "message": "run the command" }),
                    )
                    .await
                })
            };
            until("the catalog request", || asked.get()).await;
            crate::rpc::handle_command(&agent, &json!({ "type": "abort" }))
                .await
                .unwrap();
            release.notify_one();
            assert_eq!(sending.await.unwrap(), Err(STOPPED_BEFORE_SENT.to_owned()));
            assert!(agent.all_messages().is_empty());
            assert_eq!(
                *events.borrow(),
                ["agent_start", "agent_end", "agent_settled"]
            );
        })
        .await;
}

#[tokio::test]
async fn a_stop_ends_a_running_tool_hook_at_once() {
    for after_tool in [false, true] {
        tokio::task::LocalSet::new()
            .run_until(async {
                let dir = tempfile::tempdir().unwrap();
                let workspace = dir.path().join("workspace");
                std::fs::create_dir_all(&workspace).unwrap();
                let mut config =
                    crate::tools::testing::config(&workspace.display().to_string(), json!({}));
                let slow = crate::config::HookConfig {
                    command: "touch started; sleep 60".to_owned(),
                    matcher: None,
                    timeout_ms: 90_000,
                };
                if after_tool {
                    config.hooks.after_tool.push(slow);
                } else {
                    config.hooks.before_tool.push(slow);
                }
                let mut run = ScriptedRun::new(vec![(vec![probe("c1")], StopReason::ToolUse)]);
                let tool = Rc::new(BoundaryProbe::default());
                run.tools = vec![tool.clone()];
                let agent = run.agent(dir.path(), config);
                *tool.agent.borrow_mut() = Rc::downgrade(&agent);
                agent.prompt("Run it".to_owned(), Vec::new()).unwrap();
                let started = workspace.join("started");
                until("the hook", || started.exists()).await;
                let stopped = std::time::Instant::now();
                agent.abort();
                agent.idle().await;
                assert!(stopped.elapsed() < Duration::from_secs(1), "{after_tool}");
                assert_eq!(tool.ran.borrow().len(), usize::from(after_tool));
            })
            .await;
    }
}

/// A queued message taken to open the run after a failed one is still in the
/// stop's answer while its `beforePrompt` hook runs.
#[tokio::test]
async fn a_stop_finds_a_queued_message_that_is_being_admitted() {
    for queue in ["steer", "follow_up"] {
        tokio::task::LocalSet::new()
            .run_until(async {
                let dir = tempfile::tempdir().unwrap();
                let workspace = dir.path().join("workspace");
                std::fs::create_dir_all(&workspace).unwrap();
                let mut config =
                    crate::tools::testing::config(&workspace.display().to_string(), json!({}));
                config.hooks.before_prompt.push(crate::config::HookConfig {
                    command: "if grep -q second; then touch holding; sleep 60; fi".to_owned(),
                    matcher: None,
                    timeout_ms: 90_000,
                });
                let run = ScriptedRun::new(vec![(vec![reply_text("no")], StopReason::Error)]);
                let agent = run.agent(dir.path(), config);
                agent.prompt("first".to_owned(), Vec::new()).unwrap();
                if queue == "steer" {
                    agent.steer("second".to_owned(), Vec::new()).unwrap();
                } else {
                    agent.follow_up("second".to_owned(), Vec::new()).unwrap();
                }
                let holding = workspace.join("holding");
                until("the hook", || holding.exists()).await;
                let cleared = agent.clear_queue();
                agent.abort();
                agent.idle().await;
                let texts = [&cleared["steering"], &cleared["followUp"]]
                    .iter()
                    .flat_map(|list| list.as_array().unwrap().clone())
                    .collect::<Vec<_>>();
                assert_eq!(texts, [json!("second")], "{queue}");
                assert!(!history(&agent).contains("second"), "{queue}");
            })
            .await;
    }
}

/// Messages run in the order they were sent, also when one arrives between a
/// failed run and the run of what was queued during it.
#[tokio::test]
async fn a_later_message_does_not_overtake_queued_ones() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let settling = Rc::new(HeldSettle::default());
            settling.hold.set(true);
            let workspace = dir.path().join("workspace");
            std::fs::create_dir_all(&workspace).unwrap();
            let config = crate::tools::testing::config(&workspace.display().to_string(), json!({}));
            let mut run = ScriptedRun::new(vec![
                (vec![reply_text("no")], StopReason::Error),
                (vec![reply_text("Done.")], StopReason::Stop),
                (vec![reply_text("Done.")], StopReason::Stop),
            ]);
            run.features = vec![settling.clone()];
            let agent = run.agent(dir.path(), config);
            agent.prompt("message 0".to_owned(), Vec::new()).unwrap();
            agent.follow_up("message 1".to_owned(), Vec::new()).unwrap();
            agent.follow_up("message 2".to_owned(), Vec::new()).unwrap();
            until("the run's end", || settling.entered.get()).await;
            run_prompt(&agent, "message 3").await;
            settling.release.notify_one();
            agent.idle().await;
            tokio::time::sleep(Duration::from_millis(50)).await;
            agent.idle().await;
            let history = history(&agent);
            let at = |n: u32| history.find(&format!("message {n}")).unwrap();
            assert!(at(1) < at(2) && at(2) < at(3), "{history}");
        })
        .await;
}
