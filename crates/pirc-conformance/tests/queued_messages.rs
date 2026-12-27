//! Messages that wait while the agent is busy outlive the node (P82): after a
//! restart they are reported as not sent, and none of them runs.
mod node_sessions_support;

use node_sessions_support::{HeldLlm, Hold, Session, Step, held_cluster};
use pirc_conformance::GatewayOptions;
use serde_json::{Value, json};

fn live(snapshot: &Value) -> bool {
    matches!(
        snapshot["run"]["status"].as_str(),
        Some("queued" | "running" | "waiting_input" | "stopping")
    )
}

/// The not-sent messages as `(kind, message)`.
fn not_sent(snapshot: &Value) -> Vec<(&str, &str)> {
    snapshot["notSent"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|entry| {
            (
                entry["kind"].as_str().unwrap(),
                entry["message"].as_str().unwrap(),
            )
        })
        .collect()
}

async fn queued_messages_survive_a_node_restart(crash: bool) {
    let llm = HeldLlm::start().await;
    let models = tempfile::tempdir().unwrap();
    let Some(mut cluster) = held_cluster(&llm, models.path(), GatewayOptions::default()).await
    else {
        return;
    };
    let (mut session, _) = Session::start(&cluster.api(), "first question").await;
    session
        .snapshot_until("the first run to end", |snapshot| !live(snapshot))
        .await;
    let hold = Hold::new();
    llm.push([Step::held(&hold, Step::text("held answer"))]);
    session.acquire().await;
    let answer = session
        .command(json!({ "type": "prompt", "message": "hold on" }))
        .await;
    assert_eq!(answer.status, 202, "{}", answer.body);
    llm.wait_requests(2).await;
    for (kind, message) in [("steer", "steer this"), ("follow_up", "then this")] {
        let answer = session
            .command(json!({ "type": kind, "message": message }))
            .await;
        assert_eq!(answer.status, 202, "{}", answer.body);
    }
    // While their agent holds them they wait; they are not "not sent".
    let waiting = session.snapshot().await;
    assert!(not_sent(&waiting.body).is_empty(), "{}", waiting.body);

    cluster.restart_node(crash).await;

    let snapshot = session
        .snapshot_until("the interrupted run to end", |snapshot| !live(snapshot))
        .await;
    assert_eq!(
        not_sent(&snapshot.body),
        [("steer", "steer this"), ("follow_up", "then this")],
        "{}",
        snapshot.body
    );
    let history = snapshot.body["history"].to_string();
    assert!(!history.contains("steer this") && !history.contains("then this"));
    assert_eq!(llm.requests().len(), 2, "a queued message ran");

    // Discarding one leaves the other.
    session.acquire().await;
    let answer = session
        .command_with(
            "discard",
            json!({ "type": "remove_queued", "queue": "notSent", "index": 0,
                "message": "steer this" }),
        )
        .await;
    assert_eq!(answer.status, 202, "{}", answer.body);
    let after = session.snapshot().await;
    assert_eq!(
        not_sent(&after.body),
        [("follow_up", "then this")],
        "{}",
        after.body
    );
    assert_eq!(llm.requests().len(), 2);
    hold.release();
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn queued_messages_survive_a_stopped_node() {
    queued_messages_survive_a_node_restart(false).await;
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn queued_messages_survive_a_killed_node() {
    queued_messages_survive_a_node_restart(true).await;
}
