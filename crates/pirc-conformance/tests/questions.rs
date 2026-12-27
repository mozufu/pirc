//! Questions to the user (P85): a pot's question is a card in its chat, a
//! question nobody answered in time expires and lets the run go on, and an
//! answered or stopped question ends the waiting of what was waiting for it.

#[path = "question_support/mod.rs"]
mod support;

use pirc_conformance::WORKSPACE_ID;
use serde_json::json;
use support::{
    Session, World, answer, ask, eventually, get, one_open_question, send, settled, world,
};
use support::Step;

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
