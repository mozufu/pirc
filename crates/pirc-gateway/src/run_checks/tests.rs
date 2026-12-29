//! The Gateway's side of verification checks: the declaration, the rounds and
//! what each outcome needs, with a fake node that answers the three routes.

use std::sync::{Arc, Mutex};

use pirc_protocol::run_checks::{CheckResult, CheckSpec, CheckState, Counts, Report, Runner};
use pirc_protocol::{HttpMethod, NodeHttpRequest, NodeHttpResponse, NodeRole, RegisteredWorkspace};
use serde_json::{Value, json};

use super::store::{self, Ending, Trigger};
use super::verdict::{Outcome, reason};
use super::*;
use crate::db::Store;
use crate::test_support::{app_with_models, call};

/// What the fake node says and what it was asked.
struct NodeState {
    /// The node has the checks routes.
    supported: bool,
    /// Its session's latest run: id and status.
    run: Option<(String, String)>,
    /// The answer to a round's start: a status, or `None` for a lost link.
    start: Option<u16>,
    asked: Vec<NodeHttpRequest>,
    /// No request is answered.
    failing: bool,
    /// The run becomes `succeeded` after being read this many times.
    settles_after: Option<u32>,
}

struct Host {
    app: AppState,
    _dir: tempfile::TempDir,
    node: Arc<Mutex<NodeState>>,
    session: String,
}

fn spec(name: &str, command: &str) -> CheckSpec {
    CheckSpec {
        name: name.into(),
        command: command.into(),
    }
}

fn fake_node(
    state: Arc<Mutex<NodeState>>,
) -> impl Fn(NodeHttpRequest) -> ApiResult<NodeHttpResponse> + Send + Sync + 'static {
    move |request| {
        let mut state = state.lock().unwrap();
        state.asked.push(request.clone());
        if state.failing {
            return Err(crate::nodes::node_offline());
        }
        let reply = |status: u16, body: Value| {
            Ok(NodeHttpResponse {
                status,
                body: Some(body),
            })
        };
        let run = state
            .run
            .as_ref()
            .map(|(id, status)| json!({ "id": id, "status": status }));
        match (request.method, request.url.as_str()) {
            (HttpMethod::Get, "/api/run-checks/capabilities") if state.supported => {
                reply(200, json!({ "version": 1, "maxChecks": 10 }))
            }
            (HttpMethod::Get, "/api/run-checks/capabilities") => {
                reply(404, json!({ "error": { "code": "not_found" } }))
            }
            (HttpMethod::Get, "/api/sessions/r1/run-checks") => {
                let run = match state.settles_after {
                    Some(0) => Some(json!({ "id": "run-1", "status": "succeeded" })),
                    _ => run,
                };
                state.settles_after = state.settles_after.map(|reads| reads.saturating_sub(1));
                reply(200, json!({ "run": run }))
            }
            (HttpMethod::Post, "/api/sessions/r1/run-checks") => match state.start {
                Some(status) => reply(status, json!({ "accepted": status == 202 })),
                None => Err(crate::nodes::node_offline()),
            },
            (HttpMethod::Get, url)
                if url.split('?').next() == Some("/api/sessions/r1/snapshot") =>
            {
                reply(
                    200,
                    json!({ "session": { "runnerState": "stopped" }, "history": [], "run": run }),
                )
            }
            _ => reply(404, json!({ "error": { "code": "not_found" } })),
        }
    }
}

fn host() -> Host {
    let (app, dir) = app_with_models(json!({}));
    let directory = || pirc_protocol::ModeId::new("directory").unwrap();
    let node = Arc::new(Mutex::new(NodeState {
        supported: true,
        run: Some(("run-1".into(), "succeeded".into())),
        start: Some(202),
        asked: Vec::new(),
        failing: false,
        settles_after: None,
    }));
    app.nodes.set_test_node(
        crate::nodes::ConnectedNode {
            id: "node".into(),
            role: NodeRole::Chat,
            modes: vec![directory()],
            workspaces: vec![RegisteredWorkspace {
                checkpoint_private: false,
                id: "repo".into(),
                display_name: "Repo".into(),
                mode: directory(),
                roles: None,
                repo: None,
                ledger_key: None,
            }],
            connected_at: crate::util::now_ms(),
            last_seen_at: crate::util::now_ms(),
            host: None,
            updater: None,
            added: Default::default(),
        },
        fake_node(node.clone()),
    );
    let session = {
        let conn = app.db.lock();
        conn.sync_remote_workspaces("node", &[("repo".into(), "Repo".into(), directory())])
            .unwrap();
        conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
            .unwrap()
            .id
    };
    Host {
        app,
        _dir: dir,
        node,
        session,
    }
}

impl Host {
    /// The same node on a new connection.
    fn reconnect(&self) {
        let mut node = self.app.nodes.get("node").unwrap();
        node.connected_at += 1;
        self.app
            .nodes
            .set_test_node(node, fake_node(self.node.clone()));
    }

    fn declare(&self, checks: &[CheckSpec]) {
        self.declare_as("alice", checks);
    }

    fn declare_as(&self, user: &str, checks: &[CheckSpec]) {
        store::put_settings(&self.app.db.lock(), "node:repo", user, None, checks, 600, 1).unwrap();
    }

    fn run(&self, id: &str, status: &str) {
        self.node.lock().unwrap().run = Some((id.into(), status.into()));
    }

    fn started(&self) -> Vec<NodeHttpRequest> {
        self.node
            .lock()
            .unwrap()
            .asked
            .iter()
            .filter(|request| request.method == HttpMethod::Post)
            .cloned()
            .collect()
    }

    async fn snapshot(&self) -> Value {
        let (status, body) = call(
            &self.app,
            "GET",
            &format!("/api/sessions/{}/snapshot", self.session),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(status, 200, "{body}");
        body
    }

    async fn rounds(&self) -> Value {
        let (status, body) = call(
            &self.app,
            "GET",
            &format!("/api/sessions/{}/checks", self.session),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(status, 200, "{body}");
        body
    }

    async fn again(&self, body: Value) -> (u16, Value) {
        call(
            &self.app,
            "POST",
            &format!("/api/sessions/{}/checks", self.session),
            Some("alice"),
            None,
            Some(body),
        )
        .await
    }

    /// The node reports a round's end.
    fn report(&self, report: &Report) {
        let mut event = serde_json::Map::new();
        event.insert("type".into(), json!("run_checks"));
        event.insert("data".into(), serde_json::to_value(report).unwrap());
        self.app.on_node_event("node", "r1", event);
    }
}

fn result(check: &CheckSpec, state: CheckState, exit_code: Option<i32>) -> CheckResult {
    CheckResult {
        name: check.name.clone(),
        command: check.command.clone(),
        state,
        exit_code,
        duration_ms: 12,
        output: "tail of the output".into(),
        output_truncated: false,
        runner: None,
        counts: None,
    }
}

fn passed(check: &CheckSpec) -> CheckResult {
    result(check, CheckState::Passed, Some(0))
}

fn report(round: &Value, results: Vec<CheckResult>) -> Report {
    Report {
        round_id: round["roundId"].as_str().unwrap().into(),
        run_id: round["runId"].as_str().unwrap().into(),
        results,
        error: None,
        cancelled: None,
        workspace_changed: false,
    }
}

async fn begin_automatic(host: &Host) -> Option<store::Round> {
    begin(&host.app, &host.session, Trigger::RunEnded, None)
        .await
        .unwrap()
}

// ---- the declaration -------------------------------------------------------

#[tokio::test]
async fn a_project_declares_its_checks_within_the_limits() {
    let host = host();
    let path = "/api/workspaces/node:repo/checks";
    let put = |body: Value| call(&host.app, "PUT", path, Some("alice"), None, Some(body));

    let (status, body) = call(&host.app, "GET", path, Some("alice"), None, None).await;
    assert_eq!(status, 200);
    assert_eq!(body["revision"], 0);
    assert_eq!(body["checks"], json!([]));
    assert_eq!(body["timeoutSeconds"], 600);
    assert_eq!(body["limits"]["maxChecks"], 10);
    assert_eq!(body["limits"]["outputTailBytes"], 8192);
    assert!(body.get("updatedAt").is_none());

    let (status, body) = put(json!({
        "checks": [
            { "name": " Tests ", "command": " cargo test " },
            { "name": "Lint", "command": "cargo clippy" },
        ],
        "timeoutSeconds": 120,
        "revision": 0,
    }))
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["revision"], 1);
    assert_eq!(body["timeoutSeconds"], 120);
    assert_eq!(
        body["checks"],
        json!([
            { "name": "Tests", "command": "cargo test" },
            { "name": "Lint", "command": "cargo clippy" },
        ])
    );
    let (_, again) = call(&host.app, "GET", path, Some("alice"), None, None).await;
    assert_eq!(again, body);

    // An edit made from an older read is refused, and changes nothing.
    let (status, refused) = put(json!({ "checks": [], "revision": 0 })).await;
    assert_eq!(status, 409);
    assert_eq!(refused["error"]["code"], "stale_checks");
    // No timeout means the default; no revision means a plain replace.
    let (status, body) = put(json!({ "checks": [{ "name": "a", "command": "true" }] })).await;
    assert_eq!(status, 200);
    assert_eq!(
        (body["revision"].clone(), body["timeoutSeconds"].clone()),
        (json!(2), json!(600))
    );
    // Nothing declared is allowed, and the revision still goes up.
    let (status, body) = put(json!({ "checks": [] })).await;
    assert_eq!(status, 200);
    assert_eq!(
        (body["revision"].clone(), body["checks"].clone()),
        (json!(3), json!([]))
    );
}

#[tokio::test]
async fn a_declaration_outside_the_bounds_is_refused_and_stores_nothing() {
    let host = host();
    let path = "/api/workspaces/node:repo/checks";
    let one = |name: &str, command: &str| json!({ "name": name, "command": command });
    let eleven: Vec<Value> = (0..11).map(|i| one(&format!("c{i}"), "true")).collect();
    let ten: Vec<Value> = (0..10).map(|i| one(&format!("c{i}"), "true")).collect();
    let bad = [
        json!({ "checks": eleven }),
        json!({ "checks": [one("", "true")] }),
        json!({ "checks": [one(&"n".repeat(61), "true")] }),
        json!({ "checks": [one("a\nb", "true")] }),
        json!({ "checks": [one("a", "")] }),
        json!({ "checks": [one("a", &"c".repeat(2001))] }),
        json!({ "checks": [], "timeoutSeconds": 9 }),
        json!({ "checks": [], "timeoutSeconds": 3601 }),
        json!({ "checks": [], "timeoutSeconds": "600" }),
        json!({ "checks": [{ "name": "a", "command": "b", "cwd": "/" }] }),
        json!({ "checks": [], "extra": true }),
        json!({}),
        json!([]),
    ];
    for body in bad {
        let (status, answer) = call(
            &host.app,
            "PUT",
            path,
            Some("alice"),
            None,
            Some(body.clone()),
        )
        .await;
        assert_eq!(status, 400, "{body} {answer}");
    }
    assert_eq!(
        store::settings(&host.app.db.lock(), "node:repo", "alice")
            .unwrap()
            .revision,
        0
    );
    // The bounds themselves are allowed.
    for timeout in [10, 3600] {
        let (status, _) = call(
            &host.app,
            "PUT",
            path,
            Some("alice"),
            None,
            Some(json!({ "checks": ten, "timeoutSeconds": timeout })),
        )
        .await;
        assert_eq!(status, 200);
    }
    let (status, _) = call(
        &host.app,
        "PUT",
        path,
        Some("alice"),
        None,
        Some(json!({ "checks": [one(&"n".repeat(60), &"c".repeat(2000))] })),
    )
    .await;
    assert_eq!(status, 200);
}

#[tokio::test]
async fn another_users_private_project_has_no_checks_to_read_or_set() {
    let host = host();
    {
        let conn = host.app.db.lock();
        conn.mark_checkpoint_workspace_private("node:repo").unwrap();
        conn.claim_checkpoint_workspace("node:repo", "alice")
            .unwrap();
    }
    let path = "/api/workspaces/node:repo/checks";
    for method in ["GET", "PUT"] {
        let body = (method == "PUT").then(|| json!({ "checks": [] }));
        let (status, _) = call(&host.app, method, path, Some("bob"), None, body.clone()).await;
        assert_eq!(status, 404, "{method}");
        let (status, _) = call(&host.app, method, path, Some("alice"), None, body).await;
        assert_eq!(status, 200, "{method}");
    }
    let (status, _) = call(
        &host.app,
        "GET",
        "/api/workspaces/node:nothing/checks",
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 404);
    // Not another user's session either.
    let (status, _) = call(
        &host.app,
        "GET",
        &format!("/api/sessions/{}/checks", host.session),
        Some("bob"),
        None,
        None,
    )
    .await;
    assert_ne!(status, 200);
}

// ---- outcomes --------------------------------------------------------------

#[tokio::test]
async fn nothing_declared_means_no_round_and_no_verification() {
    let host = host();
    assert!(begin_automatic(&host).await.is_none());
    assert!(host.started().is_empty());
    let snapshot = host.snapshot().await;
    assert_eq!(snapshot["run"]["status"], "succeeded");
    assert!(snapshot["run"].get("verification").is_none());
    let (status, body) = host.again(json!({})).await;
    assert_eq!(status, 409);
    assert_eq!(body["error"]["code"], "no_checks_configured");
    assert!(host.rounds().await["rounds"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn a_succeeded_run_is_checked_and_is_verified_only_by_the_nodes_results() {
    let host = host();
    let checks = [spec("Tests", "cargo test"), spec("Lint", "cargo clippy")];
    host.declare(&checks);
    let heard = Arc::new(Mutex::new(Vec::new()));
    let events = Arc::new(Mutex::new(Vec::new()));
    let sink = events.clone();
    let _events = host.app.events.subscribe_all(Arc::new(move |event| {
        sink.lock()
            .unwrap()
            .push((event.kind.clone(), event.data.clone()));
    }));
    let sink = heard.clone();
    let _hint = host.app.hints.run_checks.add(
        "alice".into(),
        Arc::new(move |session| sink.lock().unwrap().push(session.to_owned())),
    );
    let bob_heard = Arc::new(Mutex::new(0));
    let sink = bob_heard.clone();
    let _bob = host
        .app
        .hints
        .run_checks
        .add("bob".into(), Arc::new(move |_| *sink.lock().unwrap() += 1));

    let round = begin_automatic(&host).await.unwrap();
    assert_eq!(round.outcome, Outcome::Checking);
    assert_eq!(round.seq, 1);
    let sent = host.started();
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].user, "alice");
    let payload = sent[0].payload.clone().unwrap();
    assert_eq!(payload["roundId"], json!(round.id));
    assert_eq!(payload["runId"], "run-1");
    assert_eq!(payload["timeoutSeconds"], 600);
    assert_eq!(payload["checks"], json!(checks));

    // While it runs the run is neither verified nor failed.
    let snapshot = host.snapshot().await;
    assert_eq!(snapshot["run"]["verification"]["outcome"], "checking");
    assert_eq!(
        heard.lock().unwrap().as_slice(),
        std::slice::from_ref(&host.session)
    );

    let mut tests = passed(&checks[0]);
    tests.runner = Some(Runner::Cargo);
    tests.counts = Some(Counts {
        passed: 32,
        failed: 0,
        skipped: 1,
    });
    let reported = report(
        &json!({ "roundId": round.id, "runId": "run-1" }),
        vec![tests, passed(&checks[1])],
    );
    host.report(&reported);
    let snapshot = host.snapshot().await;
    let verification = &snapshot["run"]["verification"];
    assert_eq!(verification["outcome"], "verified");
    assert_eq!(verification["roundId"], json!(round.id));
    assert_eq!(
        verification["counts"],
        json!({ "passed": 32, "failed": 0, "skipped": 1 })
    );
    assert_eq!(verification["results"].as_array().unwrap().len(), 2);
    // The snapshot is the compact form: no output tails.
    assert!(verification["results"][0].get("output").is_none());
    assert_eq!(verification["results"][0]["exitCode"], 0);
    // The rounds route has them.
    let rounds = host.rounds().await;
    assert_eq!(rounds["runId"], "run-1");
    assert_eq!(
        rounds["rounds"][0]["results"][0]["output"],
        "tail of the output"
    );
    assert_eq!(rounds["settings"]["revision"], 1);
    assert_eq!(heard.lock().unwrap().len(), 2, "started and ended");
    assert_eq!(*bob_heard.lock().unwrap(), 0, "another user hears nothing");
    // The session's own stream says so too, and never carries the node's
    // report (output tails) itself.
    let events = events.lock().unwrap().clone();
    let rounds: Vec<_> = events
        .iter()
        .filter(|(kind, _)| kind == CHANGED_EVENT)
        .collect();
    assert_eq!(rounds.len(), 2);
    assert_eq!(rounds[0].1.as_ref().unwrap()["outcome"], "checking");
    assert_eq!(rounds[1].1.as_ref().unwrap()["outcome"], "verified");
    assert_eq!(
        rounds[1].1.as_ref().unwrap()["sessionId"],
        json!(host.session)
    );
    assert!(events.iter().all(|(kind, _)| kind != "run_checks"));

    // The automatic round of a run is made once.
    assert!(begin_automatic(&host).await.is_none());
    assert_eq!(host.started().len(), 1);
}

#[tokio::test]
async fn one_failing_check_is_checks_failed_and_a_pass_needs_exit_zero() {
    let host = host();
    let checks = [spec("Tests", "cargo test"), spec("Lint", "cargo clippy")];
    host.declare(&checks);
    let round = begin_automatic(&host).await.unwrap();
    let id = json!({ "roundId": round.id, "runId": "run-1" });
    host.report(&report(
        &id,
        vec![
            passed(&checks[0]),
            result(&checks[1], CheckState::TimedOut, None),
        ],
    ));
    let snapshot = host.snapshot().await;
    assert_eq!(snapshot["run"]["verification"]["outcome"], "checksFailed");
    assert!(snapshot["run"]["verification"].get("counts").is_none());

    // A "passed" state without exit code 0 is not a pass.
    let again = host.again(json!({})).await;
    assert_eq!(again.0, 202, "{}", again.1);
    let round = again.1["round"].clone();
    host.report(&report(
        &round,
        vec![
            passed(&checks[0]),
            result(&checks[1], CheckState::Passed, Some(2)),
        ],
    ));
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "checksFailed"
    );
    // And one that did not run all the declared checks is not a result.
    let again = host.again(json!({})).await;
    let round = again.1["round"].clone();
    host.report(&report(&round, vec![passed(&checks[0])]));
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["outcome"], "unknown");
    assert_eq!(verification["reason"], reason::NOT_RUN);
}

#[tokio::test]
async fn counts_are_summed_only_when_every_test_check_has_them() {
    let checks = [
        spec("Rust", "cargo test"),
        spec("Dart", "flutter test"),
        spec("Lint", "x"),
    ];
    let counted = |check: &CheckSpec, runner, passed_n| {
        let mut r = passed(check);
        r.runner = Some(runner);
        r.counts = Some(Counts {
            passed: passed_n,
            failed: 0,
            skipped: 0,
        });
        r
    };
    let mut unparsed = passed(&checks[1]);
    unparsed.runner = Some(Runner::Flutter);
    let lint = passed(&checks[2]);
    // A check that is no test runner adds nothing and blocks nothing.
    let total = verdict::totals(&[
        counted(&checks[0], Runner::Cargo, 5),
        counted(&checks[1], Runner::Flutter, 7),
        lint.clone(),
    ]);
    assert_eq!(
        total,
        Some(Counts {
            passed: 12,
            failed: 0,
            skipped: 0
        })
    );
    // One test check that was not read leaves the total out.
    assert_eq!(
        verdict::totals(&[
            counted(&checks[0], Runner::Cargo, 5),
            unparsed,
            lint.clone()
        ]),
        None
    );
    // No test check, no total.
    assert_eq!(verdict::totals(&[lint]), None);
    assert_eq!(verdict::totals(&[]), None);
    let huge = counted(&checks[0], Runner::Cargo, u32::MAX);
    assert_eq!(verdict::totals(&[huge.clone(), huge]), None);
}

#[tokio::test]
async fn a_run_that_did_not_succeed_is_not_checked_and_shows_nothing() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    // An earlier run's round stays with that run.
    let round = begin_automatic(&host).await.unwrap();
    host.report(&report(
        &json!({ "roundId": round.id, "runId": "run-1" }),
        vec![passed(&spec("Tests", "cargo test"))],
    ));
    for status in [
        "failed",
        "cancelled",
        "interrupted",
        "running",
        "waiting_input",
    ] {
        host.run("run-2", status);
        assert!(begin_automatic(&host).await.is_none(), "{status}");
        let snapshot = host.snapshot().await;
        assert!(snapshot["run"].get("verification").is_none(), "{status}");
        let (code, body) = host.again(json!({})).await;
        assert_eq!(code, 409, "{status}");
        assert_eq!(body["error"]["code"], "run_not_succeeded");
    }
    assert_eq!(host.started().len(), 1, "only the succeeded run was sent");
    // No run at all.
    host.node.lock().unwrap().run = None;
    assert!(begin_automatic(&host).await.is_none());
    // Asking for a run that is not the latest.
    host.run("run-3", "succeeded");
    let (code, _) = host.again(json!({ "runId": "run-1" })).await;
    assert_eq!(code, 409);
    let (code, _) = host.again(json!({ "runId": "run-3" })).await;
    assert_eq!(code, 202);
}

#[tokio::test]
async fn a_lost_node_leaves_the_round_unknown_and_checking_again_is_never_automatic() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    let round = begin_automatic(&host).await.unwrap();
    host.app.on_node_disconnect("node");
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["outcome"], "unknown");
    assert_eq!(verification["reason"], reason::NODE_LOST);
    assert_eq!(host.started().len(), 1, "nothing was sent again");
    // The owner asks again: a round of its own.
    let (code, body) = host.again(json!({})).await;
    assert_eq!(code, 202, "{body}");
    assert_eq!(body["round"]["seq"], 2);
    assert_eq!(body["round"]["trigger"], "again");
    assert_ne!(body["round"]["roundId"], json!(round.id));
    // A second request while that one runs is refused.
    let (code, body) = host.again(json!({})).await;
    assert_eq!(code, 409);
    assert_eq!(body["error"]["code"], "checks_running");
}

#[tokio::test]
async fn a_late_result_is_stored_with_its_own_round_and_never_overwrites_a_newer_one() {
    let host = host();
    let check = spec("Tests", "cargo test");
    host.declare(std::slice::from_ref(&check));
    let first = begin_automatic(&host).await.unwrap();
    host.app.on_node_disconnect("node");
    let second = host.again(json!({})).await.1["round"].clone();
    // The second round ends first.
    host.report(&report(&second, vec![passed(&check)]));
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "verified"
    );
    // The first round's late result lands on the first round only.
    host.report(&report(
        &json!({ "roundId": first.id, "runId": "run-1" }),
        vec![result(&check, CheckState::Failed, Some(1))],
    ));
    let snapshot = host.snapshot().await;
    assert_eq!(
        snapshot["run"]["verification"]["roundId"],
        second["roundId"]
    );
    assert_eq!(snapshot["run"]["verification"]["outcome"], "verified");
    let rounds = host.rounds().await;
    let by_seq = |seq: i64| {
        rounds["rounds"]
            .as_array()
            .unwrap()
            .iter()
            .find(|round| round["seq"] == seq)
            .unwrap()
            .clone()
    };
    assert_eq!(by_seq(1)["outcome"], "checksFailed");
    assert_eq!(by_seq(2)["outcome"], "verified");
    // A report for a round that has its outcome changes nothing.
    host.report(&report(
        &second,
        vec![result(&check, CheckState::Failed, Some(1))],
    ));
    assert_eq!(host.rounds().await["rounds"][0]["outcome"], "verified");
}

#[tokio::test]
async fn reports_that_do_not_belong_to_a_round_are_ignored() {
    let host = host();
    let check = spec("Tests", "cargo test");
    host.declare(std::slice::from_ref(&check));
    let round = begin_automatic(&host).await.unwrap();
    // Another run's id, another round's id, and checks that were not declared.
    host.report(&report(
        &json!({ "roundId": round.id, "runId": "run-9" }),
        vec![passed(&check)],
    ));
    host.report(&report(
        &json!({ "roundId": "chk_nothing", "runId": "run-1" }),
        vec![passed(&check)],
    ));
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "checking"
    );
    host.report(&report(
        &json!({ "roundId": round.id, "runId": "run-1" }),
        vec![passed(&spec("Other", "true"))],
    ));
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "unknown"
    );
    // The node says it could not run them.
    let again = host.again(json!({})).await.1["round"].clone();
    host.report(&Report {
        error: Some("no agent".into()),
        ..report(&again, vec![])
    });
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["outcome"], "unknown");
    assert_eq!(verification["reason"], reason::NOT_RUN);
    // The error text of a node is not carried.
    assert!(!verification.to_string().contains("no agent"));
}

#[tokio::test]
async fn an_output_is_held_to_the_limit_whatever_the_node_sends() {
    let check = spec("Tests", "cargo test");
    let mut long = passed(&check);
    long.output = format!("{}{}", "é".repeat(10_000), "end");
    let kept = verdict::accept(vec![long], &[check]).unwrap();
    assert!(kept[0].output.len() <= pirc_protocol::run_checks::OUTPUT_TAIL_BYTES);
    assert!(kept[0].output.ends_with("end"));
    assert!(kept[0].output_truncated);
}

#[tokio::test]
async fn a_node_that_refuses_or_is_gone_leaves_an_unknown_round_with_the_reason() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    host.node.lock().unwrap().start = Some(409);
    let round = begin_automatic(&host).await.unwrap();
    assert_eq!(
        (round.outcome, round.reason.as_deref()),
        (Outcome::Unknown, Some(reason::REFUSED))
    );
    host.node.lock().unwrap().start = None;
    let (code, body) = host.again(json!({})).await;
    assert_eq!(code, 200, "a round that ended at once is not 202: {body}");
    assert_eq!(body["round"]["outcome"], "unknown");
    assert_eq!(body["round"]["reason"], reason::NODE_OFFLINE);
    host.node.lock().unwrap().start = Some(500);
    let (_, body) = host.again(json!({})).await;
    assert_eq!(body["round"]["reason"], reason::NOT_RUN);
}

#[tokio::test]
async fn a_host_without_checks_is_unavailable_never_verified() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    host.node.lock().unwrap().supported = false;
    assert!(begin_automatic(&host).await.is_none());
    assert!(host.started().is_empty());
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["outcome"], "unknown");
    assert_eq!(verification["reason"], reason::HOST_UNSUPPORTED);
    let (code, body) = host.again(json!({})).await;
    assert_eq!(code, 409);
    assert_eq!(body["error"]["code"], "checks_unavailable");
    // Nothing declared: nothing to be unavailable.
    host.declare(&[]);
    assert!(host.snapshot().await["run"].get("verification").is_none());
}

#[tokio::test]
async fn rounds_still_open_are_given_up_on_by_deadline_restart_and_node_loss() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    let round = begin_automatic(&host).await.unwrap();
    let conn = host.app.db.lock();
    // Not before its deadline.
    assert!(
        store::expire(&conn, round.started_at + 1000)
            .unwrap()
            .is_empty()
    );
    let late = round.started_at + 600_000 + store::DEADLINE_SLACK_MS + 1;
    let expired = store::expire(&conn, late).unwrap();
    assert_eq!(expired, [(round.id.clone(), host.session.clone())]);
    let now = store::round(&conn, &round.id).unwrap().unwrap();
    assert_eq!(
        (now.outcome, now.reason.as_deref()),
        (Outcome::Unknown, Some(reason::NO_ANSWER))
    );
    // A round that has ended is left as it is.
    assert!(store::lose_all(&conn, late).unwrap().is_empty());
    let next = store::open_round(
        &conn,
        &host.session,
        "run-1",
        Trigger::Again,
        &store::settings(&conn, "node:repo", "alice").unwrap(),
        late,
    )
    .unwrap()
    .unwrap();
    assert_eq!(next.seq, 2);
    assert_eq!(store::lose_all(&conn, late).unwrap().len(), 1);
    assert_eq!(
        store::round(&conn, &next.id)
            .unwrap()
            .unwrap()
            .reason
            .as_deref(),
        Some(reason::GATEWAY_RESTARTED)
    );
    // A real report still lands on a round that was given up on.
    let ending = Ending {
        outcome: Outcome::Verified,
        reason: None,
        results: vec![passed(&spec("Tests", "cargo test"))],
    };
    assert!(
        store::finish_round(&conn, &next.id, &ending, late)
            .unwrap()
            .is_some()
    );
    assert!(
        store::finish_round(&conn, &next.id, &Ending::unknown(reason::NO_ANSWER), late)
            .unwrap()
            .is_none()
    );
}

#[tokio::test]
async fn only_the_newest_rounds_of_a_session_are_kept() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    let conn = host.app.db.lock();
    let settings = store::settings(&conn, "node:repo", "alice").unwrap();
    for n in 0..(store::ROUNDS_KEPT + 5) {
        store::open_round(&conn, &host.session, "run-1", Trigger::Again, &settings, n).unwrap();
    }
    let rounds = store::rounds_of(&conn, &host.session, "run-1").unwrap();
    assert_eq!(rounds.len() as i64, store::ROUNDS_KEPT);
    assert_eq!(rounds[0].seq, store::ROUNDS_KEPT + 5);
}

#[tokio::test]
async fn the_feature_is_announced_and_its_hint_is_a_kind_clients_may_ask_for() {
    let host = host();
    let (status, body) = call(
        &host.app,
        "GET",
        "/api/capabilities",
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200);
    assert_eq!(
        body["features"]["runChecks"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
    assert!(
        body["hintKinds"]
            .as_array()
            .unwrap()
            .contains(&json!("runChecks"))
    );
    assert_eq!(body["apiVersion"], crate::capabilities::API_VERSION);
}

// ---- checks are declared per account and project ---------------------------

#[tokio::test]
async fn checks_are_declared_per_account_and_project() {
    let host = host();
    let path = "/api/workspaces/node:repo/checks";
    let alice =
        json!({ "checks": [{ "name": "Alice", "command": "cargo test" }], "timeoutSeconds": 90 });
    let (status, body) = call(&host.app, "PUT", path, Some("alice"), None, Some(alice)).await;
    assert_eq!(status, 200, "{body}");
    // Another account reads its own declaration, not alice's.
    let (status, body) = call(&host.app, "GET", path, Some("bob"), None, None).await;
    assert_eq!(status, 200);
    assert_eq!(body["revision"], 0);
    assert_eq!(body["checks"], json!([]));
    assert_eq!(body["timeoutSeconds"], 600);
    // Saving its own changes nothing of alice's, and the revisions are separate.
    let bob = json!({ "checks": [{ "name": "Bob", "command": "make test" }], "revision": 0 });
    let (status, body) = call(&host.app, "PUT", path, Some("bob"), None, Some(bob)).await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["revision"], 1);
    let (_, alices) = call(&host.app, "GET", path, Some("alice"), None, None).await;
    assert_eq!(
        alices["checks"],
        json!([{ "name": "Alice", "command": "cargo test" }])
    );
    assert_eq!(
        (alices["revision"].clone(), alices["timeoutSeconds"].clone()),
        (json!(1), json!(90))
    );
    let (_, bobs) = call(&host.app, "GET", path, Some("bob"), None, None).await;
    assert_eq!(
        bobs["checks"],
        json!([{ "name": "Bob", "command": "make test" }])
    );
    // The rounds route shows the caller's declaration too.
    let rounds = host.rounds().await;
    assert_eq!(rounds["settings"]["checks"], alices["checks"]);
}

#[tokio::test]
async fn another_accounts_declaration_never_runs_in_a_session() {
    let host = host();
    // Only bob declared checks; the session is alice's.
    host.declare_as("bob", &[spec("Bob's", "make bobs")]);
    assert!(begin_automatic(&host).await.is_none());
    assert!(host.started().is_empty(), "nothing of bob's is sent");
    assert!(host.snapshot().await["run"].get("verification").is_none());
    let (code, body) = host.again(json!({})).await;
    assert_eq!(code, 409);
    assert_eq!(body["error"]["code"], "no_checks_configured");
    // Alice declares her own: only hers run.
    host.declare_as("alice", &[spec("Alice's", "make alices")]);
    let round = begin_automatic(&host).await.unwrap();
    assert_eq!(round.checks, [spec("Alice's", "make alices")]);
    let sent = host.started();
    assert_eq!(sent.len(), 1);
    assert_eq!(
        sent[0].payload.as_ref().unwrap()["checks"],
        json!([spec("Alice's", "make alices")])
    );
}

#[tokio::test]
async fn a_host_without_checks_is_reported_for_the_owners_declaration_only() {
    let host = host();
    host.node.lock().unwrap().supported = false;
    host.declare_as("bob", &[spec("Bob's", "make bobs")]);
    assert!(host.snapshot().await["run"].get("verification").is_none());
    host.declare_as("alice", &[spec("Alice's", "make alices")]);
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["reason"], reason::HOST_UNSUPPORTED);
    assert_eq!(
        verification["checks"],
        json!([spec("Alice's", "make alices")])
    );
}

#[tokio::test]
async fn a_session_without_an_owner_runs_no_checks() {
    let host = host();
    host.declare_as("bob", &[spec("Bob's", "make bobs")]);
    host.app
        .db
        .lock()
        .execute("UPDATE sessions SET owner_user=NULL", [])
        .unwrap();
    assert!(
        begin(&host.app, &host.session, Trigger::RunEnded, None)
            .await
            .is_err()
    );
    assert!(host.started().is_empty());
}

#[tokio::test]
async fn results_from_a_workspace_that_changed_verify_nothing() {
    let host = host();
    let check = spec("Tests", "cargo test");
    host.declare(std::slice::from_ref(&check));
    let round = begin_automatic(&host).await.unwrap();
    host.report(&Report {
        workspace_changed: true,
        ..report(
            &json!({ "roundId": round.id, "runId": "run-1" }),
            vec![passed(&check)],
        )
    });
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["outcome"], "unverified");
    assert_eq!(verification["reason"], reason::WORKSPACE_CHANGED);
}

#[tokio::test]
async fn a_run_that_settles_unseen_by_activity_still_gets_its_round() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    start(&host.app);
    let mut event = serde_json::Map::new();
    event.insert("type".into(), json!("pi_event"));
    event.insert("data".into(), json!({ "type": "agent_settled" }));
    host.app.on_node_event("node", "r1", event);
    for _ in 0..200 {
        if !host.started().is_empty() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
    assert_eq!(host.started().len(), 1);
}

#[tokio::test]
async fn a_succeeded_run_without_a_round_says_the_checks_have_not_run() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["outcome"], "unverified");
    assert_eq!(verification["reason"], reason::NOT_CHECKED);
}

#[tokio::test]
async fn a_round_whose_acceptance_was_lost_still_takes_its_report() {
    let host = host();
    let check = spec("Tests", "cargo test");
    host.declare(std::slice::from_ref(&check));
    host.node.lock().unwrap().start = None;
    let round = begin_automatic(&host).await.unwrap();
    assert_eq!(round.outcome, Outcome::Unknown);
    host.report(&report(
        &json!({ "roundId": round.id, "runId": "run-1" }),
        vec![passed(&check)],
    ));
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "verified"
    );
}

#[tokio::test]
async fn an_automatic_round_does_not_hide_one_the_owner_asked_for() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    assert_eq!(host.again(json!({})).await.0, 202);
    host.node.lock().unwrap().start = Some(409);
    assert!(begin_automatic(&host).await.is_none());
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "checking"
    );
}

// ---- a round the session replaced or stopped --------------------------------

fn stopped(round: &Value, why: pirc_protocol::run_checks::Cancelled) -> Report {
    Report {
        cancelled: Some(why),
        ..report(round, vec![])
    }
}

#[tokio::test]
async fn a_round_stopped_by_a_new_run_or_a_stop_is_unknown_and_stays_so() {
    use pirc_protocol::run_checks::Cancelled;
    let check = spec("Tests", "cargo test");
    for (why, code) in [
        (Cancelled::Superseded, reason::SUPERSEDED),
        (Cancelled::Stopped, reason::STOPPED),
    ] {
        let host = host();
        host.declare(std::slice::from_ref(&check));
        let round = begin_automatic(&host).await.unwrap();
        let id = json!({ "roundId": round.id, "runId": "run-1" });
        host.report(&stopped(&id, why));
        let verification = host.snapshot().await["run"]["verification"].clone();
        assert_eq!(verification["outcome"], "unknown", "{code}");
        assert_eq!(verification["reason"], code);
        assert_eq!(verification["results"], json!([]));
        // A late report of the commands cannot make it a pass, or a failure.
        host.report(&report(&id, vec![passed(&check)]));
        host.report(&report(
            &id,
            vec![result(&check, CheckState::Failed, Some(1))],
        ));
        host.report(&stopped(&id, Cancelled::Stopped));
        host.report(&stopped(&id, Cancelled::Superseded));
        let verification = host.snapshot().await["run"]["verification"].clone();
        assert_eq!(verification["outcome"], "unknown", "{code}");
        assert_eq!(verification["reason"], code);
        assert_eq!(verification["results"], json!([]));
        // The owner may check again; the old round stays as it was.
        let (status, body) = host.again(json!({})).await;
        assert_eq!(status, 202, "{body}");
        assert_eq!(body["round"]["seq"], 2);
        let rounds = host.rounds().await;
        assert_eq!(rounds["rounds"][1]["reason"], code);
    }
}

#[tokio::test]
async fn a_round_lost_with_the_link_still_takes_what_the_node_says_it_did() {
    use pirc_protocol::run_checks::Cancelled;
    let check = spec("Tests", "cargo test");
    let host = host();
    host.declare(std::slice::from_ref(&check));
    // Lost with the link: the real result may still arrive.
    let first = begin_automatic(&host).await.unwrap();
    host.app.on_node_disconnect("node");
    let id = json!({ "roundId": first.id, "runId": "run-1" });
    host.report(&report(&id, vec![passed(&check)]));
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "verified"
    );
    // Lost with the link, then it turns out the node had stopped it.
    let (_, body) = host.again(json!({})).await;
    let second = body["round"].clone();
    host.app.on_node_disconnect("node");
    assert_eq!(
        host.snapshot().await["run"]["verification"]["reason"],
        reason::NODE_LOST
    );
    host.report(&stopped(&second, Cancelled::Superseded));
    assert_eq!(
        host.snapshot().await["run"]["verification"]["reason"],
        reason::SUPERSEDED
    );
    // A round given up on for other reasons is not changed by a report either.
    let (_, body) = host.again(json!({})).await;
    let third = body["round"].clone();
    {
        let conn = host.app.db.lock();
        store::finish_round(
            &conn,
            third["roundId"].as_str().unwrap(),
            &Ending::unknown(reason::REFUSED),
            1,
        )
        .unwrap();
    }
    host.report(&report(&third, vec![passed(&check)]));
    let verification = host.snapshot().await["run"]["verification"].clone();
    assert_eq!(verification["outcome"], "unknown");
    assert_eq!(verification["reason"], reason::REFUSED);
}

#[tokio::test]
async fn a_nodes_answer_about_checks_is_remembered_only_for_the_connection_that_gave_it() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    host.node.lock().unwrap().supported = false;
    assert!(begin_automatic(&host).await.is_none());
    // The host was updated, which it says by connecting again.
    host.node.lock().unwrap().supported = true;
    assert!(begin_automatic(&host).await.is_none());
    host.reconnect();
    assert!(begin_automatic(&host).await.is_some());
}

#[tokio::test]
async fn a_failed_question_about_checks_is_asked_again() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    host.node.lock().unwrap().failing = true;
    assert!(
        begin(&host.app, &host.session, Trigger::RunEnded, None)
            .await
            .is_err()
    );
    host.node.lock().unwrap().failing = false;
    assert!(begin_automatic(&host).await.is_some());
}

#[tokio::test]
async fn an_update_that_drains_or_a_read_only_session_starts_no_round_again() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    host.app
        .db
        .lock()
        .execute(
            "INSERT INTO update_drain_fence(singleton,plan_id,since) VALUES(1,'upd_x',1)",
            [],
        )
        .unwrap();
    let (code, body) = host.again(json!({})).await;
    assert_eq!(
        (code, &body["error"]["code"]),
        (409, &json!("update_draining"))
    );
    host.app
        .db
        .lock()
        .execute_batch("DELETE FROM update_drain_fence; UPDATE workspaces SET kind='gone';")
        .unwrap();
    let (code, body) = host.again(json!({})).await;
    assert_eq!(body["error"]["code"], "mode_unavailable", "{code} {body}");
    assert!(host.started().is_empty());
}

#[tokio::test]
async fn a_rounds_deadline_allows_every_check_its_own_timeout() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test"), spec("Lint", "cargo clippy")]);
    let round = begin_automatic(&host).await.unwrap();
    let conn = host.app.db.lock();
    let late = round.started_at + 2 * 600_000 + store::DEADLINE_SLACK_MS;
    assert!(store::expire(&conn, late).unwrap().is_empty());
    assert_eq!(store::expire(&conn, late + 1).unwrap().len(), 1);
}

#[tokio::test]
async fn a_report_from_another_session_ends_no_round() {
    let host = host();
    let check = spec("Tests", "cargo test");
    host.declare(std::slice::from_ref(&check));
    let round = begin_automatic(&host).await.unwrap();
    host.app
        .db
        .lock()
        .create_session("node:repo", "node://node/r2", "node", "r2", "alice")
        .unwrap();
    let report = report(
        &json!({ "roundId": round.id, "runId": "run-1" }),
        vec![passed(&check)],
    );
    let mut event = serde_json::Map::new();
    event.insert("type".into(), json!("run_checks"));
    event.insert("data".into(), serde_json::to_value(&report).unwrap());
    host.app.on_node_event("node", "r2", event);
    assert_eq!(
        host.snapshot().await["run"]["verification"]["outcome"],
        "checking"
    );
}

#[tokio::test]
async fn an_automatic_round_waits_for_the_run_to_be_recorded_as_over() {
    let host = host();
    host.declare(&[spec("Tests", "cargo test")]);
    host.run("run-1", "running");
    host.node.lock().unwrap().settles_after = Some(2);
    assert!(begin_automatic(&host).await.is_some());
}
