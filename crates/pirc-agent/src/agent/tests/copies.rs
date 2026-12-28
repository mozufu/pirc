//! A model call copies the messages it sends once, and no others; a
//! compaction does not copy the history again for each page.

use super::*;

/// A length nothing else is likely to allocate: every allocation of it is
/// taken to be a copy of one seeded message's text.
const TEXT: usize = 1_009;
const MESSAGES: usize = 2_000;

#[tokio::test]
async fn a_model_call_copies_what_it_sends_once() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let mut run = ScriptedRun::new(vec![(vec![], StopReason::Stop)]);
            run.context_window = 2_000_000;
            let config = crate::tools::testing::config(
                &dir.path().display().to_string(),
                json!({ "compaction": { "enabled": false } }),
            );
            let agent = run.agent(dir.path(), config);
            // Half of the history is behind a compaction.
            let mut kept = String::new();
            for at in 0..MESSAGES {
                let id = agent
                    .append_message(Message::User {
                        content: UserContent::Text(format!("{at:0>TEXT$}")),
                        timestamp: 1,
                    })
                    .unwrap();
                if at == MESSAGES / 2 {
                    kept = id;
                }
            }
            agent
                .append_entry(EntryData::Compaction {
                    summary: "earlier".into(),
                    first_kept_entry_id: kept,
                    tokens_before: 1,
                    details: None,
                })
                .unwrap();

            let before = crate::allocations::of_size(TEXT);
            agent
                .stream(
                    "prompt",
                    &AbortController::new().signal(),
                    StreamOptions {
                        refresh_prompt: true,
                        ..StreamOptions::default()
                    },
                )
                .await
                .unwrap();
            let copies = crate::allocations::of_size(TEXT) - before;
            assert_eq!(run.stream.requests.borrow().len(), 1);
            let sent = MESSAGES / 2;
            assert!(
                copies <= sent + sent / 10,
                "{copies} copies to send {sent} messages"
            );
        })
        .await;
}

/// Answers each compaction request with a handoff of its first page.
#[derive(Default)]
struct Summarizer {
    agent: RefCell<Weak<Agent>>,
    requests: std::cell::Cell<usize>,
}

impl crate::stream::StreamFn for Summarizer {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        _on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, AssistantMessage> {
        Box::pin(async move {
            self.requests.set(self.requests.get() + 1);
            let agent = self.agent.borrow().upgrade().unwrap();
            let Message::User {
                content: UserContent::Text(packet),
                ..
            } = &request.messages[0]
            else {
                panic!("a compaction request holds one text message")
            };
            let packet: Value = serde_json::from_str(packet).unwrap();
            let page = &packet["sources"][0];
            let state = json!({"goal": [{"text": "Carry on.", "sources": [
                {"sessionId": page["sessionId"], "entryId": page["entryId"]}]}],
                "activeConstraints": [], "progress": [], "decisions": [],
                "openQuestions": [], "nextSteps": []});
            let mut reply = agent.empty_assistant();
            reply.content = vec![reply_text(
                &json!({"state": state, "resolvedConstraints": []}).to_string(),
            )];
            reply.stop_reason = StopReason::Stop;
            reply
        })
    }
}

#[tokio::test]
async fn a_compaction_reads_each_message_for_its_own_page() {
    tokio::task::LocalSet::new()
        .run_until(async {
            let dir = tempfile::tempdir().unwrap();
            let summarizer = Rc::new(Summarizer::default());
            let mut config = crate::tools::testing::config(
                &dir.path().display().to_string(),
                json!({ "compaction": { "keepRecentTokens": 1, "warmCache": false } }),
            );
            config.models = serde_json::from_value(json!({"providers": {"fake": {
                "api": "openai-completions", "baseUrl": "https://example.test",
                "models": [{"id": "main", "contextWindow": 32_000, "maxTokens": 4_000}]}},
                "defaultModel": {"provider": "fake", "id": "main"}}))
            .unwrap();
            let workspace = config.workspace.clone();
            let agent = Agent::new(AgentOptions {
                store: SessionStore::open(dir.path().join("session"), &workspace).unwrap(),
                config,
                capabilities: Default::default(),
                role: None,
                emit: Rc::new(|_| {}),
                ui: Rc::new(crate::tools::testing::TestUi::default()),
                has_ui: false,
                tools: Vec::new(),
                features: Vec::new(),
                acquire_write: None,
                allowed_tools: None,
                stream_override: Some(summarizer.clone()),
            });
            *summarizer.agent.borrow_mut() = Rc::downgrade(&agent);
            let messages = 400;
            for at in 0..messages {
                agent
                    .append_message(Message::User {
                        content: UserContent::Text(format!("{at:0>TEXT$}")),
                        timestamp: 1,
                    })
                    .unwrap();
            }

            let before = crate::allocations::of_size(TEXT);
            let result = agent.compact(None).await.unwrap();
            let copies = crate::allocations::of_size(TEXT) - before;
            assert_eq!(result["ok"], true, "{result}");
            let requests = summarizer.requests.get();
            assert!(requests >= 4, "{requests} requests");
            // The number of copies a message gets does not grow with the
            // pages before it, or with the number of requests.
            assert!(
                copies <= messages * 24,
                "{copies} copies of {messages} messages in {requests} requests"
            );
        })
        .await;
}
