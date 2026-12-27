//! A scheduled run always ends: a hard stop of the Gateway while it hands a
//! run over leaves nothing "running", and the next time runs normally.

#[path = "question_support/mod.rs"]
mod support;

use pirc_conformance::WORKSPACE_ID;
use serde_json::{Value, json};
use support::{Step, World, eventually, get, send, world};

/// The runs of the schedule at `path`, newest first.
async fn runs(w: &World, path: &str) -> Vec<Value> {
    get(w, path).await.body["runs"]
        .as_array()
        .cloned()
        .unwrap_or_default()
}

/// Kill the Gateway `after` a run began, and see that run end and a new one go.
async fn killed_after(after: std::time::Duration) {
    let Some(mut w) = world(Vec::new()).await else {
        return;
    };
    w.llm
        .push([Step::text("All green."), Step::text("All green.")]);
    let made = send(
        &w,
        "POST",
        "/api/schedules",
        json!({ "workspaceId": WORKSPACE_ID, "title": "Nightly check", "prompt": "Check the build.",
            "cron": "0 9 1 1 *", "timezone": "UTC" }),
    )
    .await;
    assert_eq!(made.status, 201, "{}", made.body);
    let path = format!(
        "/api/schedules/{}",
        made.body["schedule"]["id"].as_str().unwrap()
    );
    let started = send(&w, "POST", &format!("{path}/run"), json!({})).await;
    assert!(started.status < 300, "{}", started.body);
    tokio::time::sleep(after).await;
    w.cluster.restart_gateway(true).await;

    let first = eventually("the interrupted run to end", async || {
        let run = runs(&w, &path).await.pop()?;
        (run["status"] == "completed" || run["status"] == "failed").then_some(run)
    })
    .await;
    if first["status"] == "completed" {
        assert_eq!(first["result"], "All green.", "{first}");
    }
    eventually("a new run to start", async || {
        let again = send(&w, "POST", &format!("{path}/run"), json!({})).await;
        (again.status < 300).then_some(())
    })
    .await;
    eventually("the new run to complete", async || {
        let runs = runs(&w, &path).await;
        (runs.len() == 2 && runs[0]["status"] == "completed").then_some(())
    })
    .await;
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_run_cut_at_once_ends_and_the_next_one_runs() {
    killed_after(std::time::Duration::ZERO).await;
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_run_cut_during_the_hand_over_ends_and_the_next_one_runs() {
    killed_after(std::time::Duration::from_millis(60)).await;
}
