//! The node's side of verification checks: which runs it accepts a round for,
//! one round at a time, and what a round reports. Running the commands is the
//! agent's (`pirc_agent::features::run_checks`); here the test node has no
//! sandbox, so a round that is accepted ends with the node's own refusal.

use std::path::Path;
use std::sync::{Arc, Mutex};

use pirc_protocol::ModeId;
use pirc_protocol::run_checks::{Cancelled, CheckState, Counts, Runner};

use super::*;
use crate::router::Body;

fn request(session: &str, user: &str, body: Value) -> Request {
    Request {
        method: pirc_protocol::HttpMethod::Post,
        path: String::new(),
        query: Vec::new(),
        params: vec![("id".into(), session.into())],
        user: user.into(),
        body: Body::Json(body),
    }
}

fn body(run: &str) -> Value {
    json!({
        "roundId": "chk_1",
        "runId": run,
        "timeoutSeconds": 600,
        "checks": [{ "name": "Tests", "command": "cargo test" }],
    })
}

struct Setup {
    _dir: tempfile::TempDir,
    node: Node,
    session: String,
    run: String,
}

/// A node with a session of `test-user` whose latest run is `status`.
async fn setup(status: RunStatus) -> Setup {
    let (dir, node) = crate::app::tests::workspace_test_node().await;
    let root = Path::new(node.env.get("HOME").unwrap()).join("repository");
    std::fs::create_dir(&root).unwrap();
    let session = {
        let db = node.db.lock();
        db.add_workspace(
            "repo",
            "test-node",
            "Repository",
            &root.to_string_lossy(),
            ModeId::new("directory").unwrap(),
        )
        .unwrap();
        db.create_session("repo", "/private/session", "test-user")
            .unwrap()
            .id
    };
    let run = {
        let db = node.db.lock();
        let run = db.create_run(&session).unwrap();
        db.update_run(&run, status, None).unwrap();
        run
    };
    Setup {
        _dir: dir,
        node,
        session,
        run,
    }
}

#[tokio::test]
async fn the_node_announces_the_feature() {
    let Setup { node, .. } = setup(RunStatus::Succeeded).await;
    let request = Request {
        method: pirc_protocol::HttpMethod::Get,
        path: String::new(),
        query: Vec::new(),
        params: Vec::new(),
        user: "test-user".into(),
        body: Body::None,
    };
    let answer = capabilities(node, request).await.unwrap();
    assert_eq!(
        answer.body,
        Some(json!({ "version": VERSION, "maxChecks": MAX_CHECKS }))
    );
}

#[tokio::test]
async fn only_the_latest_run_that_succeeded_gets_a_round() {
    for status in [
        RunStatus::Queued,
        RunStatus::Running,
        RunStatus::WaitingInput,
        RunStatus::Stopping,
        RunStatus::Failed,
        RunStatus::Cancelled,
        RunStatus::Interrupted,
    ] {
        let s = setup(status).await;
        let refused = start(
            s.node.clone(),
            request(&s.session, "test-user", body(&s.run)),
        )
        .await
        .unwrap_err();
        assert_eq!(refused.status, 409, "{status:?}");
    }
    let s = setup(RunStatus::Succeeded).await;
    // Another run's id, and a run that a later one replaced.
    let other = start(
        s.node.clone(),
        request(&s.session, "test-user", body("run_other")),
    )
    .await
    .unwrap_err();
    assert_eq!(other.status, 409);
    {
        let db = s.node.db.lock();
        let next = db.create_run(&s.session).unwrap();
        db.update_run(&next, RunStatus::Running, None).unwrap();
    }
    let replaced = start(
        s.node.clone(),
        request(&s.session, "test-user", body(&s.run)),
    )
    .await
    .unwrap_err();
    assert_eq!(replaced.status, 409);
}

#[tokio::test]
async fn a_body_that_is_not_a_round_is_refused() {
    let s = setup(RunStatus::Succeeded).await;
    let good = body(&s.run);
    let mut bodies = vec![Value::Null, json!([]), json!({})];
    for (key, value) in [
        ("roundId", json!("")),
        ("roundId", json!(5)),
        ("timeoutSeconds", json!(9)),
        ("timeoutSeconds", json!(3601)),
        ("timeoutSeconds", json!("600")),
        ("checks", json!([])),
        ("checks", json!([{ "name": "", "command": "true" }])),
        ("checks", json!([{ "name": "a", "command": "" }])),
        (
            "checks",
            json!([{ "name": "a", "command": "true", "extra": 1 }]),
        ),
        ("extra", json!(1)),
    ] {
        let mut bad = good.clone();
        bad[key] = value;
        bodies.push(bad);
    }
    let eleven: Vec<Value> = (0..11)
        .map(|i| json!({ "name": format!("c{i}"), "command": "true" }))
        .collect();
    let mut bad = good.clone();
    bad["checks"] = Value::Array(eleven);
    bodies.push(bad);
    for bad in bodies {
        let refused = start(
            s.node.clone(),
            request(&s.session, "test-user", bad.clone()),
        )
        .await
        .unwrap_err();
        assert_eq!(refused.status, 400, "{bad}");
    }
}

#[tokio::test]
async fn another_users_session_and_an_unknown_one_are_not_reachable() {
    let s = setup(RunStatus::Succeeded).await;
    let other = start(
        s.node.clone(),
        request(&s.session, "someone-else", body(&s.run)),
    )
    .await
    .unwrap_err();
    assert!(matches!(other.status, 403 | 404), "{}", other.status);
    let unknown = start(
        s.node.clone(),
        request("no-such", "test-user", body(&s.run)),
    )
    .await
    .unwrap_err();
    assert_eq!(unknown.status, 404);
}

/// The events of kind `run_checks` the node publishes, as reports.
fn reports(node: &Node) -> (Arc<Mutex<Vec<Report>>>, crate::events::Subscription) {
    let seen = Arc::new(Mutex::new(Vec::new()));
    let sink = seen.clone();
    let subscription = node.events.subscribe_all(Arc::new(move |event| {
        if event.kind == EVENT {
            sink.lock()
                .unwrap()
                .push(serde_json::from_value(event.data.clone()).unwrap());
        }
    }));
    (seen, subscription)
}

#[tokio::test]
async fn an_accepted_round_ends_with_a_report_and_only_one_runs_at_a_time() {
    let s = setup(RunStatus::Succeeded).await;
    let (seen, _subscription) = reports(&s.node);
    let held = s.node.runners.begin_checks(&s.session).unwrap();
    let busy = start(
        s.node.clone(),
        request(&s.session, "test-user", body(&s.run)),
    )
    .await
    .unwrap_err();
    assert_eq!(busy.status, 409);
    drop(held);

    let answer = start(
        s.node.clone(),
        request(&s.session, "test-user", body(&s.run)),
    )
    .await
    .unwrap();
    assert_eq!(answer.status, 202);
    assert_eq!(
        answer.body,
        Some(json!({ "accepted": true, "roundId": "chk_1" }))
    );
    // This node has no sandbox, so no agent starts: the round ends with the
    // reason and no result, never with a pass.
    for _ in 0..200 {
        if !seen.lock().unwrap().is_empty() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
    }
    let reported = seen.lock().unwrap().clone();
    assert_eq!(reported.len(), 1);
    assert_eq!(reported[0].round_id, "chk_1");
    assert_eq!(reported[0].run_id, s.run);
    assert!(reported[0].results.is_empty());
    assert!(reported[0].error.is_some());
    // The guard is released: the next round is accepted again.
    for _ in 0..200 {
        if s.node.runners.begin_checks(&s.session).is_some() {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
    }
    panic!("the round never released the session");
}

fn spec(name: &str, command: &str) -> CheckSpec {
    CheckSpec {
        name: name.into(),
        command: command.into(),
    }
}

fn answer(results: Value) -> Map<String, Value> {
    match json!({ "success": true, "data": { "results": results } }) {
        Value::Object(map) => map,
        _ => unreachable!(),
    }
}

#[test]
fn the_agents_results_must_answer_the_declared_checks_in_order() {
    let checks = [spec("Tests", "cargo test"), spec("Lint", "cargo clippy")];
    let result = |name: &str, command: &str| {
        json!({ "name": name, "command": command, "state": "passed", "exitCode": 0,
            "durationMs": 5, "output": "", "outputTruncated": false })
    };
    let ok = results(
        &answer(json!([
            result("Tests", "cargo test"),
            result("Lint", "cargo clippy")
        ])),
        &checks,
    )
    .unwrap();
    assert_eq!(ok.len(), 2);
    assert_eq!(ok[0].state, CheckState::Passed);
    for bad in [
        json!([result("Tests", "cargo test")]),
        json!([
            result("Lint", "cargo clippy"),
            result("Tests", "cargo test")
        ]),
        json!([result("Tests", "cargo test"), result("Lint", "other")]),
        json!([result("Tests", "cargo test"), { "name": "Lint" }]),
        json!("passed"),
    ] {
        assert!(results(&answer(bad.clone()), &checks).is_none(), "{bad}");
    }
    assert!(results(&Map::new(), &checks).is_none());
}

#[test]
fn a_result_keeps_its_runner_and_counts() {
    let value = json!({ "name": "T", "command": "cargo test", "state": "failed", "exitCode": 101,
        "durationMs": 9, "output": "x", "outputTruncated": true, "runner": "cargo",
        "counts": { "passed": 32, "failed": 3, "skipped": 0 } });
    let parsed: CheckResult = serde_json::from_value(value).unwrap();
    assert_eq!(parsed.runner, Some(Runner::Cargo));
    assert_eq!(
        parsed.counts,
        Some(Counts {
            passed: 32,
            failed: 3,
            skipped: 0
        })
    );
}

#[tokio::test]
async fn the_latest_run_is_readable_by_its_owner_only() {
    let s = setup(RunStatus::Succeeded).await;
    let get = |user: &str| {
        let mut asked = request(&s.session, user, Value::Null);
        asked.method = pirc_protocol::HttpMethod::Get;
        asked.body = Body::None;
        asked
    };
    let answer = latest(s.node.clone(), get("test-user")).await.unwrap();
    let run = &answer.body.unwrap()["run"];
    assert_eq!(run["id"], json!(s.run));
    assert_eq!(run["status"], json!("succeeded"));
    assert!(latest(s.node.clone(), get("someone-else")).await.is_err());
}

fn started(checks: &[CheckSpec]) -> Start {
    Start {
        round_id: "chk_1".into(),
        run_id: "run-1".into(),
        timeout_seconds: 600,
        checks: checks.to_vec(),
    }
}

fn agent_answer(data: Value) -> ApiResult<Map<String, Value>> {
    match json!({ "success": true, "data": data }) {
        Value::Object(map) => Ok(map),
        _ => unreachable!(),
    }
}

#[test]
fn a_round_that_was_stopped_reports_why_and_has_no_results() {
    let checks = [spec("Tests", "cargo test")];
    let done = json!({ "results": [{ "name": "Tests", "command": "cargo test", "state": "passed",
        "exitCode": 0, "durationMs": 5, "output": "", "outputTruncated": false }] });
    // The node asked for the stop: whatever the agent got to, no result.
    for why in [Cancelled::Superseded, Cancelled::Stopped] {
        for answer in [
            agent_answer(json!({ "cancelled": true })),
            agent_answer(done.clone()),
            Err(ApiError::new(503, "runner_unavailable", "Runner exited")),
        ] {
            let report = report_of(&started(&checks), &checks, answer, Some(why));
            assert_eq!(report.cancelled, Some(why));
            assert!(report.results.is_empty() && report.error.is_none());
            assert_eq!(
                (report.round_id.as_str(), report.run_id.as_str()),
                ("chk_1", "run-1")
            );
        }
    }
    // The agent stopped it on its own: still a stopped round, never a result.
    let report = report_of(
        &started(&checks),
        &checks,
        agent_answer(json!({ "cancelled": true })),
        None,
    );
    assert_eq!(report.cancelled, Some(Cancelled::Stopped));
    assert!(report.results.is_empty());
    // Not stopped: the results, or the error.
    let report = report_of(&started(&checks), &checks, agent_answer(done), None);
    assert_eq!(
        (report.cancelled, report.results.len(), report.error),
        (None, 1, None)
    );
    let report = report_of(
        &started(&checks),
        &checks,
        Err(ApiError::new(503, "runner_unavailable", "Runner exited")),
        None,
    );
    assert_eq!(report.cancelled, None);
    assert_eq!(report.error.as_deref(), Some("Runner exited"));
}

#[tokio::test]
async fn a_round_is_stopped_for_the_first_reason_and_only_while_it_runs() {
    let s = setup(RunStatus::Succeeded).await;
    // No round: nothing is recorded, and the next round starts clean.
    s.node
        .runners
        .cancel_checks(&s.session, Cancelled::Superseded)
        .await;
    s.node
        .runners
        .cancel_checks_now(&s.session, Cancelled::Stopped);
    let guard = s.node.runners.begin_checks(&s.session).unwrap();
    assert_eq!(s.node.runners.checks_cancelled(&s.session), None);
    // A round that runs: the first reason stays.
    s.node
        .runners
        .cancel_checks(&s.session, Cancelled::Superseded)
        .await;
    s.node
        .runners
        .cancel_checks_now(&s.session, Cancelled::Stopped);
    assert_eq!(
        s.node.runners.checks_cancelled(&s.session),
        Some(Cancelled::Superseded)
    );
    // A second round is refused and leaves the first one's reason alone.
    assert!(s.node.runners.begin_checks(&s.session).is_none());
    assert_eq!(
        s.node.runners.checks_cancelled(&s.session),
        Some(Cancelled::Superseded)
    );
    // The next round does not inherit it.
    drop(guard);
    let _next = s.node.runners.begin_checks(&s.session).unwrap();
    assert_eq!(s.node.runners.checks_cancelled(&s.session), None);
}
