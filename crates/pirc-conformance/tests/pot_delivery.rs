//! A message to a pot is delivered once and never dropped: the Gateway is
//! killed, or the link broken, while the message is on its way. The Gateway,
//! the chat node and the agent are the real executables; only the model is
//! scripted.

mod pot_delivery_support;

use pirc_conformance::{Gate, Reply};
use pot_delivery_support::{Fault, world};
use serde_json::json;
use std::time::{Duration, Instant};

const CREATION: &str = "/api/session-creations/internal";
const DELIVER: &str = "/deliver";

/// Lost on the link while no agent runs, then the Gateway stopped: Stop ends
/// the reply, and the next message is answered.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_message_lost_on_the_link_can_be_stopped_after_a_crash() {
    let Some(mut world) = world().await else {
        return;
    };
    world.relay.arm(Fault::LoseRequest(DELIVER));
    world.say("LOST-MARKER").await;
    world.relay.hit().await;
    world.crash_with_the_node_out().await;
    world.stop_newest().await;
    world.relay.reopen();
    world.sees("You stopped Tester's reply.").await;

    world.say("NEXT-MARKER").await;
    world.sees("default reply").await;
    let asked = world.cluster.llm.requests();
    assert_eq!(asked.len(), 1, "{asked:?}");
    assert!(asked[0].to_string().contains("NEXT-MARKER"));
}

/// The Gateway stopped while the pot's first session was being made: Stop
/// ends the reply, and the next message is answered in the session made then.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_crash_while_the_session_is_made_does_not_stick_or_make_two() {
    let Some(mut world) = world().await else {
        return;
    };
    world.relay.arm(Fault::LoseAnswer(CREATION));
    world.say("FIRST-MARKER").await;
    world.relay.hit().await;
    world.crash_with_the_node_out().await;
    world.stop_newest().await;
    world.relay.reopen();
    world.sees("You stopped Tester's reply.").await;

    world.say("NEXT-MARKER").await;
    world.sees("default reply").await;
    let made: Vec<_> = world
        .relay
        .answers(CREATION)
        .iter()
        .map(|body| body["session"]["id"].clone())
        .collect();
    assert_eq!(made.len(), 2, "{made:?}");
    assert_eq!(made[0], made[1], "one session, asked for twice");
}

/// The Gateway stopped after the node took the message and before it heard
/// so: the answer the pot gave is posted, and the message is not sent twice.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_crash_after_the_node_took_the_message_brings_its_answer() {
    let Some(mut world) = world().await else {
        return;
    };
    world.relay.arm(Fault::LoseAnswer(DELIVER));
    world.say("TAKEN-MARKER").await;
    world.relay.hit().await;
    world.run_ends().await;
    world.cluster.restart_gateway(true).await;
    world.sees("default reply").await;
    assert_eq!(world.relay.requests(DELIVER), 1);
    assert_eq!(world.cluster.llm.requests().len(), 1);
}

/// The link broke with the message on it, and the Gateway stopped: the
/// message the node never got is sent again, once.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_message_lost_with_the_link_is_sent_again_after_a_crash() {
    let Some(mut world) = world().await else {
        return;
    };
    world.relay.arm(Fault::CutOn(DELIVER));
    world.say("AGAIN-MARKER").await;
    world.relay.hit().await;
    world.cluster.restart_gateway(true).await;
    world.sees("default reply").await;
    let asked = world.cluster.llm.requests();
    assert_eq!(asked.len(), 1, "{asked:?}");
}

/// Messages written while the chat node is away wait for it, arrive in the
/// order they were written, and one can be taken back meanwhile.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn messages_wait_for_a_chat_node_that_is_away() {
    let Some(mut world) = world().await else {
        return;
    };
    world.cluster.stop_node(false).await;
    world.say("FIRST-MARKER").await;
    world.say("SECOND-MARKER").await;
    world.say("THIRD-MARKER").await;
    let replies = world.replies().await;
    assert!(
        replies.iter().all(|reply| reply["waiting"] == "host_away"),
        "{replies:?}"
    );
    let second = replies[1]["triggerMessageId"].as_str().unwrap().to_owned();
    let taken = world
        .post(
            &format!("/api/threads/{}/messages/{second}/take-back", world.thread),
            json!({}),
        )
        .await;
    assert_eq!(taken["removed"], true);
    world.cluster.resume_node().await;
    let deadline = Instant::now() + Duration::from_secs(60);
    while world.cluster.llm.requests().len() < 2 {
        assert!(Instant::now() < deadline, "{:?}", world.replies().await);
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    let asked: Vec<String> = world
        .cluster
        .llm
        .requests()
        .iter()
        .map(|request| format!("{request:?}"))
        .collect();
    assert!(asked[0].contains("FIRST-MARKER"), "{asked:?}");
    assert!(asked[1].contains("THIRD-MARKER"), "{asked:?}");
    assert!(!asked[1].contains("SECOND-MARKER"), "{asked:?}");
}

/// The chat node was replaced: the pot's old session is gone, the chat says
/// so, and a new session answers.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_replaced_chat_node_answers_from_a_new_session() {
    let Some(mut world) = world().await else {
        return;
    };
    world.say("BEFORE-MARKER").await;
    world.sees("default reply").await;
    let old = world.session_id().await;

    world.cluster.stop_node(false).await;
    world.cluster.wipe_node_state();
    world.cluster.resume_node().await;
    world.say("AFTER-MARKER").await;
    let deadline = Instant::now() + Duration::from_secs(60);
    while world.cluster.llm.requests().len() < 2 {
        assert!(Instant::now() < deadline, "{:?}", world.replies().await);
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    world.sees("earlier session is gone").await;
    assert_ne!(world.session_id().await, old);
}

/// The link broke after the Node took a stop: the reply ends stopped, without
/// the part the pot had written.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_stop_whose_answer_is_lost_posts_no_partial_reply() {
    let Some(world) = world().await else {
        return;
    };
    let gate = Gate::new();
    world.cluster.llm.push([Reply::Held(
        gate.clone(),
        Box::new(Reply::Text("PARTIAL-MARKER and the rest".into())),
    )]);
    world.say("Write a lot").await;
    let deadline = Instant::now() + Duration::from_secs(30);
    while world.cluster.llm.requests().is_empty() {
        assert!(Instant::now() < deadline, "the model was never asked");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    // Let the first part reach the transcript.
    tokio::time::sleep(Duration::from_millis(500)).await;
    world.relay.arm(Fault::CutAfter("/commands"));
    world.stop_newest().await;
    world.relay.hit().await;
    let deadline = Instant::now() + Duration::from_secs(60);
    while world.replies().await[0]["phase"] != "stopped" {
        assert!(Instant::now() < deadline, "{:?}", world.replies().await);
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    let messages = world.messages().await;
    assert!(
        !messages.iter().any(|m| m.contains("PARTIAL-MARKER")),
        "{messages:?}"
    );
    gate.open();
}

/// Whether the node got a message is unknown while the link is down: the
/// reply says it is being checked, and the check runs once the node is back.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn an_unknown_delivery_is_checked_when_the_node_is_back() {
    let Some(world) = world().await else {
        return;
    };
    let gate = Gate::new();
    world.cluster.llm.push([Reply::Held(
        gate.clone(),
        Box::new(Reply::Text("CHECKED-ANSWER".into())),
    )]);
    world.relay.arm(Fault::CutAfter(DELIVER));
    world.say("Are you there").await;
    world.relay.hit().await;
    world.relay.block();
    let deadline = Instant::now() + Duration::from_secs(30);
    while world.replies().await[0]["checking"] != true {
        assert!(Instant::now() < deadline, "{:?}", world.replies().await);
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    world.relay.reopen();
    // Well before the sweep that would look at the pot anyway.
    let deadline = Instant::now() + Duration::from_secs(20);
    while world.replies().await[0]["checking"] == true {
        assert!(Instant::now() < deadline, "{:?}", world.replies().await);
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    gate.open();
    world.sees("CHECKED-ANSWER").await;
    assert_eq!(world.cluster.llm.requests().len(), 1);
}
