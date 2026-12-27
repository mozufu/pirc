//! Questions to the user (P85): a pot's question is a card in its chat, a
//! question nobody answered in time expires and lets the run go on, and an
//! answered or stopped question ends the waiting of what was waiting for it.

#[path = "question_support/mod.rs"]
mod support;

use std::time::Duration;

use pirc_conformance::WORKSPACE_ID;
use serde_json::{Value, json};
use support::{
    Session, Step, World, answer, ask, asked, eventually, frames_for, get, one_open_question,
    pot_session, pot_world, run_status, send, settled, status_of, ttl, world,
};

/// The card the thread shows, if it shows one.
async fn card(w: &World, thread: &str) -> Option<Value> {
    get(w, &format!("/api/threads/{thread}/messages"))
        .await
        .body["messages"]
        .as_array()?
        .iter()
        .find(|message| message["card"]["kind"] == "question")
        .map(|message| message["card"].clone())
}

async fn needs_you(w: &World, pot: &str) -> Value {
    get(w, &format!("/api/pots/{pot}")).await.body["pot"]["needsYou"].clone()
}

async fn says(w: &World, thread: &str, text: &str) -> bool {
    get(w, &format!("/api/threads/{thread}/messages"))
        .await
        .body
        .to_string()
        .contains(text)
}

async fn say(w: &World, thread: &str, text: &str) {
    let posted = send(
        w,
        "POST",
        &format!("/api/threads/{thread}/messages"),
        json!({ "body": text }),
    )
    .await;
    assert_eq!(posted.status, 201, "{}", posted.body);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_pots_question_is_a_card_in_its_chat_and_is_answered_there() {
    let Some((w, pot, thread)) = pot_world(Vec::new()).await else {
        return;
    };
    w.llm
        .push([ask("q1", "Which branch?"), Step::text("Testing main.")]);
    say(&w, &thread, "Run the nightly tests.").await;

    let shown = eventually("the card", async || card(&w, &thread).await).await;
    assert_eq!(shown["interaction"]["status"], "pending", "{shown}");
    assert_eq!(shown["interaction"]["request"]["title"], "Which branch?");
    let left = shown["interaction"]["expiresInMs"].as_i64().unwrap();
    assert!(
        left > 23 * 3_600_000,
        "a pot's question waits a day: {left}"
    );
    eventually("the pot to need the user", async || {
        (needs_you(&w, &pot).await == 1).then_some(())
    })
    .await;

    let session = shown["sessionId"].as_str().unwrap();
    let id = shown["interaction"]["id"].as_str().unwrap();
    let s = Session::existing(&w.cluster.api(), session);
    let answered = answer(&s, "browser", id, "main").await;
    assert_eq!(answered.status, 200, "{}", answered.body);

    eventually("the pot's answer", async || {
        says(&w, &thread, "Testing main.").await.then_some(())
    })
    .await;
    eventually("the card to say answered", async || {
        (card(&w, &thread).await?["interaction"]["status"] == "answered").then_some(())
    })
    .await;
    assert_eq!(needs_you(&w, &pot).await, 0);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_pot_takes_the_next_message_after_its_question_expired() {
    let Some((w, pot, thread)) = pot_world(ttl(5_000)).await else {
        return;
    };
    w.llm.push([
        ask("q1", "Which branch?"),
        Step::text("Nobody answered."),
        Step::text("SECOND-MARKER"),
    ]);
    say(&w, &thread, "Run the nightly tests.").await;
    let session = pot_session(&w, &pot).await;
    one_open_question(&session).await;
    say(&w, &thread, "And dev?").await;

    eventually("the answer to the second message", async || {
        says(&w, &thread, "SECOND-MARKER").await.then_some(())
    })
    .await;
    let shown = card(&w, &thread).await.expect("the card stays");
    assert_eq!(shown["interaction"]["status"], "expired", "{shown}");
    assert_eq!(needs_you(&w, &pot).await, 0);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn an_expired_question_is_recorded_and_the_run_goes_on_without_consent() {
    let Some(w) = world(ttl(5_000)).await else {
        return;
    };
    let api = w.cluster.api();
    let (mut s, _) = Session::create(&api).await;
    assert_eq!(s.acquire().await.status, 200);
    let mut events = s.events().await;
    w.llm
        .push([ask("q1", "Restart the runner?"), Step::text("Done.")]);
    s.command(json!({ "type": "prompt", "message": "ask me" }))
        .await;
    let id = one_open_question(&s).await;

    let snapshot = settled(&s).await;
    assert_eq!(run_status(&snapshot), "succeeded");
    assert_eq!(status_of(&snapshot, &id), "expired");
    let told = w.llm.requests()[1].to_string();
    assert!(told.contains("unanswered"), "{told}");

    let late = answer(&s, "browser", &id, "yes").await;
    assert_eq!(late.status, 409, "{}", late.body);
    let ended: Vec<Value> = frames_for(&mut events, Duration::from_secs(1))
        .await
        .iter()
        .filter(|frame| frame["type"] == "interaction_answered")
        .map(|frame| frame["data"]["status"].clone())
        .collect();
    assert_eq!(ended, [json!("expired")]);
}

/// The status of the newest run of `schedule`.
async fn run_of(w: &World, schedule: &str) -> String {
    get(w, &format!("/api/schedules/{schedule}")).await.body["runs"]
        .as_array()
        .and_then(|runs| runs.last())
        .and_then(|run| run["status"].as_str())
        .unwrap_or("(none)")
        .to_owned()
}

/// A schedule run by hand whose agent waits with a question.
async fn waiting_run(w: &World) -> (String, Session) {
    let made = send(
        w,
        "POST",
        "/api/schedules",
        json!({ "workspaceId": WORKSPACE_ID, "title": "Nightly check", "prompt": "Check the build.",
            "cron": "0 9 1 1 *", "timezone": "UTC" }),
    )
    .await;
    assert_eq!(made.status, 201, "{}", made.body);
    let schedule = made.body["schedule"]["id"].as_str().unwrap().to_owned();
    let path = format!("/api/schedules/{schedule}");
    let started = send(w, "POST", &format!("{path}/run"), json!({})).await;
    assert!(started.status < 300, "{}", started.body);
    let session = eventually("the run's session", async || {
        get(w, &path).await.body["runs"][0]["sessionId"]
            .as_str()
            .map(str::to_owned)
    })
    .await;
    eventually("the run to wait for the user", async || {
        (run_of(w, &schedule).await == "waiting_input").then_some(())
    })
    .await;
    (schedule, Session::existing(&w.cluster.api(), &session))
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_scheduled_run_is_over_once_its_question_was_answered() {
    let Some(w) = world(Vec::new()).await else {
        return;
    };
    w.llm
        .push([ask("q1", "Restart the runner?"), Step::text("All green.")]);
    let (schedule, s) = waiting_run(&w).await;
    let id = one_open_question(&s).await;
    let answered = answer(&s, "browser", &id, "yes").await;
    assert_eq!(answered.status, 200, "{}", answered.body);

    eventually("the scheduled run to complete", async || {
        (run_of(&w, &schedule).await == "completed").then_some(())
    })
    .await;
    let path = format!("/api/schedules/{schedule}/run");
    let again = send(&w, "POST", &path, json!({})).await;
    assert!(again.status < 300, "{}", again.body);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_scheduled_run_is_over_once_its_question_was_stopped() {
    let Some(w) = world(Vec::new()).await else {
        return;
    };
    w.llm.push([ask("q1", "Restart the runner?")]);
    let (schedule, s) = waiting_run(&w).await;
    let stopped = s
        .post(
            "/commands",
            json!({ "commandId": "stop-1", "clientId": "browser", "payload": { "type": "stop" } }),
        )
        .await;
    assert_eq!(stopped.status, 202, "{}", stopped.body);
    settled(&s).await;
    eventually("the scheduled run to end", async || {
        (run_of(&w, &schedule).await == "failed").then_some(())
    })
    .await;
}

/// A new session's question, answered in time, for comparison with the expiry.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn control_a_question_answered_in_time_is_answered() {
    let Some(w) = world(ttl(60_000)).await else {
        return;
    };
    let (s, id) = asked(&w, "Continue?").await;
    let answered = answer(&s, "browser", &id, "yes").await;
    assert_eq!(answered.status, 200, "{}", answered.body);
    assert_eq!(status_of(&settled(&s).await, &id), "answered");
}
