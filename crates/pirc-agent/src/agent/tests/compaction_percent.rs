//! Where the configured percentage compacts, and what it never refuses.
//! Sizes are measured against the agent's own estimate: the system prompt
//! holds the temporary folder's path, whose length differs between machines.
use super::*;
use pirc_protocol::{RequestPurpose, UserContent};

#[derive(Default)]
struct Model {
    agent: RefCell<Weak<Agent>>,
    purposes: RefCell<Vec<RequestPurpose>>,
    /// Compaction requests get a reply that is no handoff.
    broken: Cell<bool>,
}

impl Model {
    fn calls(&self, purpose: RequestPurpose) -> usize {
        self.purposes
            .borrow()
            .iter()
            .filter(|p| **p == purpose)
            .count()
    }
}

impl crate::stream::StreamFn for Model {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        _on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, AssistantMessage> {
        Box::pin(async move {
            self.purposes.borrow_mut().push(request.purpose);
            let agent = self.agent.borrow().upgrade().unwrap();
            let text = if request.purpose != RequestPurpose::Compaction {
                "Done.".to_owned()
            } else if self.broken.get() {
                "no handoff".to_owned()
            } else {
                let Message::User {
                    content: UserContent::Text(packet),
                    ..
                } = &request.messages[0]
                else {
                    panic!("a compaction request holds one text message")
                };
                let packet: Value = serde_json::from_str(packet).unwrap();
                let mut state = packet["base"]["state"].clone();
                if state.is_null() {
                    let source = &packet["sources"][0];
                    state = json!({"goal": [{"text": "Carry on with the task.", "sources": [
                        {"sessionId": source["sessionId"], "entryId": source["entryId"]}]}],
                        "activeConstraints": [], "progress": [], "decisions": [],
                        "openQuestions": [], "nextSteps": []});
                }
                json!({"state": state, "resolvedConstraints": []}).to_string()
            };
            let mut reply = agent.empty_assistant();
            reply.provider = request.provider_name;
            reply.model = request.model.id;
            reply.content = vec![reply_text(&text)];
            reply.stop_reason = StopReason::Stop;
            reply
        })
    }
}

struct Session {
    agent: Rc<Agent>,
    model: Rc<Model>,
    errors: Rc<RefCell<Vec<String>>>,
    _dir: tempfile::TempDir,
}

impl Session {
    /// `percent` is what the Gateway sends; an older one sends nothing.
    fn new(window: u64, percent: Option<u64>, features: Value) -> Self {
        let dir = tempfile::tempdir().unwrap();
        let model = Rc::new(Model::default());
        let mut config = crate::tools::testing::config(&dir.path().display().to_string(), features);
        let mut catalog = json!({
            "providers": {"fake": {"api": "openai-completions", "baseUrl": "https://example.test",
                "models": [{"id": "main", "contextWindow": window, "maxTokens": 512}]}},
            "defaultModel": {"provider": "fake", "id": "main"}
        });
        if let Some(percent) = percent {
            catalog["compactionPercent"] = json!(percent);
        }
        config.models = serde_json::from_value(catalog).unwrap();
        let errors: Rc<RefCell<Vec<String>>> = Rc::default();
        let seen = errors.clone();
        let workspace = config.workspace.clone();
        let agent = Agent::new(AgentOptions {
            store: SessionStore::open(dir.path().join("session"), &workspace).unwrap(),
            config,
            capabilities: Default::default(),
            role: None,
            emit: Rc::new(move |event: Value| {
                if event["type"] == "agent_error" {
                    seen.borrow_mut().push(event["error"].to_string());
                }
            }),
            ui: Rc::new(crate::tools::testing::TestUi::default()),
            has_ui: false,
            tools: Vec::new(),
            features: Vec::new(),
            acquire_write: None,
            allowed_tools: None,
            stream_override: Some(model.clone()),
        });
        *model.agent.borrow_mut() = Rc::downgrade(&agent);
        Self {
            agent,
            model,
            errors,
            _dir: dir,
        }
    }

    fn used(&self) -> u64 {
        crate::compaction::input_tokens(&self.agent)
    }

    fn limit_and_point(&self) -> (u64, u64) {
        let resolved = self.agent.resolve_model(None).unwrap();
        let settings = self.agent.compaction_settings();
        let budget = crate::compaction::main_budget(&self.agent, &resolved, &settings);
        (budget.input, self.agent.compaction_point(&budget))
    }

    /// Appends a finished turn of about `tokens` tokens.
    fn turn_of(&self, tokens: u64) {
        let mut reply = self.agent.empty_assistant();
        reply.content = vec![reply_text("Noted.")];
        reply.stop_reason = StopReason::Stop;
        for message in [
            Message::User {
                content: UserContent::Text(words(tokens)),
                timestamp: 1,
            },
            Message::Assistant(reply),
        ] {
            self.agent
                .append_entry(EntryData::Message(message))
                .unwrap();
        }
    }

    /// Brings the input estimate to about `tokens` with one finished turn.
    fn fill_to(&self, tokens: u64) {
        self.turn_of(tokens - self.used());
        assert!(self.used().abs_diff(tokens) < 30, "{}", self.used());
    }

    async fn say(&self, text: &str) {
        run_prompt(&self.agent, text).await;
    }

    fn compactions(&self) -> usize {
        self.model.calls(RequestPurpose::Compaction)
    }

    fn turns(&self) -> usize {
        self.model.calls(RequestPurpose::Turn)
    }
}

/// About `tokens` tokens of plain English.
fn words(tokens: u64) -> String {
    "abc ".repeat(tokens as usize)
}

fn local() -> tokio::task::LocalSet {
    tokio::task::LocalSet::new()
}

#[test]
fn the_compaction_point_is_the_percentage_capped_by_the_input_limit() {
    // Automatic is 80%, and never past 400,000 tokens; a chosen 80% is.
    for (window, at_25, at_80, at_95, automatic) in [
        (2_000_000, 500_000, 1_600_000, 1_900_000, 400_000),
        (1_048_576, 262_144, 838_860, 996_147, 400_000),
        (1_000_000, 250_000, 800_000, 950_000, 400_000),
        (500_000, 125_000, 400_000, 475_000, 400_000),
        (400_000, 100_000, 320_000, 380_000, 320_000),
        (128_000, 32_000, 102_400, 111_616, 102_400),
        (8_192, 2_048, 6_144, 6_144, 6_144),
    ] {
        for (percent, expected) in [
            (Some(25), at_25),
            (Some(80), at_80),
            (Some(95), at_95),
            (None, automatic),
        ] {
            let session = Session::new(window, percent, json!({}));
            assert_eq!(
                session.limit_and_point().1,
                expected,
                "{window} at {percent:?}"
            );
        }
    }
    // No window is large enough to overflow.
    assert_eq!(
        crate::compaction::compaction_point(u64::MAX, Some(95), u64::MAX),
        u64::MAX / 100 * 95 + u64::MAX % 100 * 95 / 100
    );
}

#[test]
fn a_configured_reserve_applies_where_it_is_stricter() {
    for (reserve, percent, limit, point) in [
        (40_000, 80, 88_000, 88_000),
        (40_000, 50, 88_000, 64_000),
        (1_000, 95, 123_903, 121_600),
    ] {
        let session = Session::new(
            128_000,
            Some(percent),
            json!({"compaction": {"reserveTokens": reserve}}),
        );
        assert_eq!(
            session.limit_and_point(),
            (limit, point),
            "{reserve} at {percent}"
        );
    }
}

#[tokio::test]
async fn a_turn_compacts_once_past_the_point_and_not_before() {
    local()
        .run_until(async {
            // The points are written out, not asked of the agent, so that this
            // fails if a turn compacts anywhere else.
            for (window, percent, point) in [
                (8_192, Some(50), 4_096),
                (8_192, None, 6_144),
                (128_000, Some(25), 32_000),
                (128_000, Some(50), 64_000),
                (128_000, None, 102_400),
                (128_000, Some(95), 111_616),
                (1_000_000, None, 400_000),
            ] {
                for past in [false, true] {
                    let session = Session::new(window, percent, json!({}));
                    let margin = window / 50;
                    session.fill_to(if past { point + margin } else { point - margin });
                    session.say("Go on").await;
                    let case = format!("{window} at {percent:?}, past: {past}");
                    // A small window takes the text in more than one request.
                    let branch = session.agent.branch();
                    let written = crate::handoff::valid_snapshots(&branch).len();
                    assert_eq!(written, usize::from(past), "{case}");
                    assert_eq!(session.turns(), 1, "{case}");
                    assert!(session.errors.borrow().is_empty(), "{case}");
                }
            }
        })
        .await;
}

#[tokio::test]
async fn switched_off_compaction_ignores_the_percentage() {
    local()
        .run_until(async {
            let session =
                Session::new(128_000, Some(50), json!({"compaction": {"enabled": false}}));
            session.fill_to(100_000);
            session.say("Go on").await;
            assert_eq!(session.compactions(), 0);
            assert_eq!(session.turns(), 1);
        })
        .await;
}

/// Nothing precedes the first message, so there is nothing to compact.
#[tokio::test]
async fn a_long_first_message_past_the_point_is_still_sent() {
    local()
        .run_until(async {
            for window in [8_192, 128_000] {
                let session = Session::new(window, Some(50), json!({}));
                let (limit, point) = session.limit_and_point();
                let room = (point + limit) / 2 - session.used();
                session.say(&words(room)).await;
                assert!(session.used() > point, "{window}: {}", session.used());
                assert_eq!(session.compactions(), 0, "{window}");
                assert_eq!(session.turns(), 1, "{window}");
                assert!(session.errors.borrow().is_empty(), "{window}");
            }
        })
        .await;
}

/// The most recent 20,000 tokens are kept, which alone is past a quarter of an
/// 80,000-token window: compaction cannot get under the percentage there.
#[tokio::test]
async fn compaction_that_stays_past_the_point_waits_for_the_conversation_to_grow() {
    local()
        .run_until(async {
            let window = 80_000;
            let session = Session::new(window, Some(25), json!({}));
            let (limit, point) = session.limit_and_point();
            assert_eq!((limit, point), (63_616, 20_000));
            for _ in 0..11 {
                session.turn_of(2_000);
            }
            session.say("Go on").await;
            // Once, although the request is prepared again after it.
            assert_eq!(session.compactions(), 1);
            assert_eq!(session.turns(), 1);
            assert!(session.used() > point, "{}", session.used());
            // Under a fifth of the window since: sent as it is.
            session.say(&words(10_000)).await;
            assert_eq!(session.compactions(), 1);
            assert_eq!(session.turns(), 2);
            // Over a fifth: compacted again.
            session.say(&words(7_000)).await;
            assert_eq!(session.compactions(), 2);
            assert_eq!(session.turns(), 3);
            assert!(session.used() < limit);
            assert!(session.errors.borrow().is_empty());
        })
        .await;
}

#[tokio::test]
async fn a_failed_compaction_stops_a_turn_only_past_the_input_limit() {
    local()
        .run_until(async {
            let session = Session::new(128_000, Some(50), json!({}));
            session.model.broken.set(true);
            session.fill_to(70_000);
            session.say("Go on").await;
            assert_eq!(session.compactions(), 1);
            assert_eq!(session.turns(), 1);
            assert!(session.errors.borrow().is_empty());

            session.fill_to(115_000);
            session.say("Go on").await;
            assert_eq!(session.turns(), 1);
            let errors = session.errors.borrow();
            assert_eq!(errors.len(), 1, "{errors:?}");
            assert!(
                errors[0].contains("Automatic compaction stopped: handoff_invalid_output"),
                "{errors:?}"
            );
        })
        .await;
}

#[tokio::test]
async fn messages_near_the_point_do_not_compact_each_time() {
    local()
        .run_until(async {
            // Compaction keeps the latest turn, which leaves less than a fifth
            // of the window free below the point of 25,000.
            let session = Session::new(
                100_000,
                Some(25),
                json!({"compaction": {"keepRecentTokens": 1, "warmCache": false}}),
            );
            for _ in 0..20 {
                session.say(&words(15_000)).await;
            }
            assert_eq!(session.turns(), 20, "{:?}", session.errors.borrow());
            let count = session.compactions();
            assert!((5..=10).contains(&count), "{count} compactions");
        })
        .await;
}

#[tokio::test]
async fn a_failed_compaction_waits_for_the_conversation_to_grow() {
    local()
        .run_until(async {
            let session = Session::new(128_000, Some(50), json!({}));
            session.model.broken.set(true);
            session.fill_to(70_000);
            for _ in 0..4 {
                session.say("Go on").await;
            }
            assert_eq!((session.compactions(), session.turns()), (1, 4));
            // A twentieth of the window more.
            session.say(&words(7_000)).await;
            session.say("Go on").await;
            assert_eq!((session.compactions(), session.turns()), (2, 6));
            assert!(session.errors.borrow().is_empty());
        })
        .await;
}
