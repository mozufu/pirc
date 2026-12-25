//! A command whose agent dies after writing the user message keeps its durable
//! uncertain receipt, and a proven refusal stays rejected.
mod node_sessions_support;

use node_sessions_support::{HeldLlm, Session, held_cluster};
use pirc_conformance::GatewayOptions;
use serde_json::{Value, json};

/// The node ends an agent that writes a longer line. The agent writes the
/// message first and announces it afterwards, so this length makes it die
/// between the two.
const LINE_LIMIT: usize = 128 * 1024;

fn live(snapshot: &Value) -> bool {
    matches!(
        snapshot["run"]["status"].as_str(),
        Some("queued" | "running" | "waiting_input" | "stopping")
    )
}

fn copies(history: &Value, marker: &str) -> usize {
    history
        .as_array()
        .unwrap()
        .iter()
        .filter(|message| message["role"] == "user" && message.to_string().contains(marker))
        .count()
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn message_written_before_the_agent_dies_stays_unknown_and_is_not_resent() {
    let llm = HeldLlm::start().await;
    let models = tempfile::tempdir().unwrap();
    let options = GatewayOptions {
        node_env: vec![("PIRC_RPC_MAX_LINE_BYTES", LINE_LIMIT.to_string())],
        ..GatewayOptions::default()
    };
    let Some(cluster) = held_cluster(&llm, models.path(), options).await else {
        return;
    };
    let (mut session, _) = Session::start(&cluster.api(), "first question").await;
    session
        .snapshot_until("the first run to end", |snapshot| !live(snapshot))
        .await;
    let message = format!("read this {}", "x".repeat(LINE_LIMIT + 20_000));
    let payload = json!({ "type": "prompt", "message": message });
    session.acquire().await;
    let answer = session
        .command_with("written-then-crash", payload.clone())
        .await;
    assert_eq!(answer.status, 503, "{}", answer.body);
    let receipt = session.get("/commands/written-then-crash").await;
    assert_eq!(receipt.status, 200, "{}", receipt.body);
    assert_eq!(
        receipt.body["command"]["status"], "outcome_unknown",
        "{}",
        receipt.body
    );
    assert!(
        receipt.body["command"]["error"]
            .as_str()
            .is_some_and(|error| !error.is_empty())
    );
    let snapshot = session
        .snapshot_until("the interrupted run to end", |snapshot| !live(snapshot))
        .await;
    assert_eq!(copies(&snapshot.body["history"], "read this"), 1);

    // The same command ID returns the stored receipt without dispatching or
    // starting another run.
    let requests = llm.requests().len();
    let duplicate = session.command_with("written-then-crash", payload).await;
    assert_eq!(duplicate.status, 200, "{}", duplicate.body);
    assert_eq!(duplicate.body["duplicate"], true);
    assert_eq!(
        duplicate.body["command"]["status"], "outcome_unknown",
        "{}",
        duplicate.body
    );
    let after = session.snapshot().await;
    assert!(!live(&after.body));
    assert_eq!(copies(&after.body["history"], "read this"), 1);
    assert_eq!(llm.requests().len(), requests);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_proven_rejection_stays_rejected() {
    let llm = HeldLlm::start().await;
    let models = tempfile::tempdir().unwrap();
    let Some(cluster) = held_cluster(&llm, models.path(), GatewayOptions::default()).await else {
        return;
    };
    let (mut session, _) = Session::start(&cluster.api(), "first question").await;
    session
        .snapshot_until("the first run to end", |snapshot| !live(snapshot))
        .await;
    session.acquire().await;
    let answer = session
        .command_with(
            "bad-thinking-level",
            json!({ "type": "set_thinking", "level": "extreme" }),
        )
        .await;
    assert_eq!(answer.status, 400, "{}", answer.body);
    let receipt = session.get("/commands/bad-thinking-level").await;
    assert_eq!(receipt.status, 200, "{}", receipt.body);
    assert_eq!(
        receipt.body["command"]["status"], "rejected",
        "{}",
        receipt.body
    );
}
