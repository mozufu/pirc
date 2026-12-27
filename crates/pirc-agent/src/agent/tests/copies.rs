//! A model call copies the messages it sends once, and no others.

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
