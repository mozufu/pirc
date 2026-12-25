//! Goal settle with a background wake-up that starts a run before the goal
//! feature's settle hook runs.

use super::*;

/// The background feature's settle wake-up: one finished notice that starts
/// a run before the goal feature's settle hook runs.
struct Notice {
    pending: Cell<bool>,
}

impl Feature for Notice {
    fn name(&self) -> &'static str {
        "test-notice"
    }

    fn agent_settled<'a>(&'a self, agent: &'a Rc<Agent>) -> LocalBoxFuture<'a, Result<(), String>> {
        Box::pin(async move {
            if self.pending.replace(false) {
                agent.deliver(
                    Delivery {
                        custom_type: "background-task-finished".to_owned(),
                        content: "1 background task finished:\nabcd1234 · completed".to_owned(),
                        display: true,
                        details: None,
                    },
                    true,
                    false,
                )?;
            }
            Ok(())
        })
    }
}

/// Refuses the second run's start before the goal feature sees the run.
struct FailSecond(Cell<usize>);

impl Feature for FailSecond {
    fn name(&self) -> &'static str {
        "fail-second-start"
    }

    fn before_model_start<'a>(
        &'a self,
        _agent: &'a Rc<Agent>,
        _signal: &'a AbortSignal,
    ) -> LocalBoxFuture<'a, Result<Option<BeforeStart>, String>> {
        Box::pin(async move {
            let count = self.0.get() + 1;
            self.0.set(count);
            if count == 2 {
                Err("startup refused".to_owned())
            } else {
                Ok(None)
            }
        })
    }
}

type Replies = Vec<(Vec<AssistantContent>, StopReason)>;

fn text(value: &str) -> (Vec<AssistantContent>, StopReason) {
    (vec![reply_text(value)], StopReason::Stop)
}

fn notice() -> Vec<Rc<dyn Feature>> {
    vec![Rc::new(Notice {
        pending: Cell::new(true),
    })]
}

fn setup(
    dir: &std::path::Path,
    replies: Replies,
    mut features: Vec<Rc<dyn Feature>>,
) -> (ScriptedRun, Rc<Agent>) {
    let workspace = dir.join("workspace");
    std::fs::create_dir_all(&workspace).unwrap();
    let config = crate::tools::testing::config(
        &workspace.display().to_string(),
        json!({ "goal": { "defaultMaxRounds": 2 } }),
    );
    let mut run = ScriptedRun::new(replies);
    features.push(crate::features::goal::feature());
    run.features = features;
    let agent = run.agent(dir, config);
    (run, agent)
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

fn reason(goal: &Value) -> &str {
    goal["pausedReason"].as_str().unwrap_or_default()
}

async fn start(agent: &Rc<Agent>) {
    agent.init().await.unwrap();
    agent
        .prompt("/goal set Ship it".to_owned(), Vec::new())
        .unwrap();
}

async fn wait_paused(agent: &Rc<Agent>) -> Value {
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        let state = goal(agent);
        if state["phase"] == "paused" && !agent.running.get() && agent.pending_count() == 0 {
            break;
        }
        assert!(
            tokio::time::Instant::now() < deadline,
            "the goal did not pause: {state}"
        );
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    tokio::time::sleep(Duration::from_millis(20)).await;
    assert!(!agent.running.get(), "an extra run started");
    goal(agent)
}

const INTERRUPTED: &str = "The last run was interrupted or failed.";

async fn notice_case(replies: Replies) -> (usize, Value) {
    let dir = tempfile::tempdir().unwrap();
    let (run, agent) = setup(dir.path(), replies, notice());
    start(&agent).await;
    let state = wait_paused(&agent).await;
    let requests = run.stream.requests.borrow().len();
    (requests, state)
}

#[tokio::test]
async fn a_notice_during_a_stopped_or_failed_round_pauses_the_goal() {
    tokio::task::LocalSet::new()
        .run_until(async {
            for (label, replies) in [
                (
                    "stopped",
                    vec![
                        (vec![reply_text("Working")], StopReason::Aborted),
                        text("Notice seen."),
                        text("Another round."),
                    ],
                ),
                (
                    "failed",
                    vec![
                        (Vec::new(), StopReason::Error),
                        text("Notice seen."),
                        text("Another round."),
                    ],
                ),
            ] {
                let (requests, state) = notice_case(replies).await;
                assert_eq!(requests, 2, "{label}");
                assert_eq!(state["rounds"], 1, "{label}");
                assert_eq!(reason(&state), INTERRUPTED, "{label}");
            }
        })
        .await;
}

#[tokio::test]
async fn a_notice_during_a_clean_round_still_advances_the_goal() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let (run, agent) = setup(
                dir.path(),
                vec![
                    text("Round one done."),
                    text("Notice seen."),
                    text("Round two done."),
                ],
                notice(),
            );
            start(&agent).await;
            let state = wait_paused(&agent).await;
            let requests = run.stream.requests.borrow();
            assert_eq!(requests.len(), 3);
            assert!(requests[1].contains("1 background task finished"));
            assert!(requests[2].contains("Goal continuation round 2"));
            assert_eq!(state["rounds"], 2);
            assert_eq!(reason(&state), "Used all 2 continuation rounds.");
        })
        .await;
}

#[tokio::test]
async fn a_failed_start_before_the_goal_hook_does_not_reuse_a_clean_round() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let (run, agent) = setup(
                dir.path(),
                vec![text("Round one done.")],
                vec![Rc::new(FailSecond(Cell::new(0)))],
            );
            start(&agent).await;
            let state = wait_paused(&agent).await;
            assert_eq!(run.stream.requests.borrow().len(), 1);
            assert_eq!(state["rounds"], 2);
            assert_eq!(reason(&state), INTERRUPTED);
        })
        .await;
}

/// Sends the user's next message while the first run is still settling, and
/// asks for a new goal at the end of the run that message started.
#[derive(Default)]
struct UserReply {
    sent: Cell<bool>,
    answer: RefCell<Option<String>>,
}

impl Feature for UserReply {
    fn name(&self) -> &'static str {
        "test-user-reply"
    }

    fn agent_end<'a>(
        &'a self,
        agent: &'a Rc<Agent>,
        _produced: &'a [Message],
    ) -> LocalBoxFuture<'a, Result<(), String>> {
        Box::pin(async move {
            if self.sent.get() {
                let context = crate::tools::testing::context(
                    crate::tools::testing::config("/", json!({})),
                    AbortSignal::never(),
                );
                let args = json!({ "objective": "Another goal" });
                let result = agent
                    .get_tool("create_goal")
                    .expect("the goal tool")
                    .execute(args.as_object().unwrap().clone(), context.ctx)
                    .await?;
                *self.answer.borrow_mut() =
                    Some(serde_json::to_string(&result.content).unwrap_or_default());
            }
            Ok(())
        })
    }

    fn agent_settled<'a>(&'a self, agent: &'a Rc<Agent>) -> LocalBoxFuture<'a, Result<(), String>> {
        Box::pin(async move {
            if !self.sent.replace(true) {
                agent.prompt("Set a new goal".to_owned(), Vec::new())?;
            }
            Ok(())
        })
    }
}

#[tokio::test]
async fn a_user_message_while_a_failed_round_settles_may_still_change_the_goal() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let user = Rc::new(UserReply::default());
            let (run, agent) = setup(
                dir.path(),
                vec![(Vec::new(), StopReason::Error), text("Seen.")],
                vec![user.clone()],
            );
            start(&agent).await;
            let state = wait_paused(&agent).await;
            assert_eq!(reason(&state), INTERRUPTED);
            assert_eq!(run.stream.requests.borrow().len(), 2);
            // The tool takes this as the user's own request: it answers about
            // the open goal, not that only the user may ask.
            let answer = user.answer.borrow().clone().expect("the tool answered");
            assert!(answer.contains("change it with update_goal"), "{answer}");
        })
        .await;
}
