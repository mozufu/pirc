//! Running declared checks: the shell, the workspace and environment they get,
//! the timeout, the bounded and redacted output, and the request's own checks.

use pirc_protocol::run_checks::{Counts, Runner};
use serde_json::json;

use super::*;

fn check(name: &str, command: &str) -> CheckSpec {
    CheckSpec {
        name: name.into(),
        command: command.into(),
    }
}

fn sh() -> &'static str {
    "/bin/sh"
}

async fn run(command: &str, env: &[(String, String)]) -> CheckResult {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().canonicalize().unwrap().display().to_string();
    run_one(
        sh(),
        &check("c", command),
        30,
        &cwd,
        env,
        &AbortSignal::never(),
    )
    .await
}

#[tokio::test]
async fn an_exit_code_decides_passed_or_failed() {
    let passed = run("echo fine", &[]).await;
    assert_eq!(passed.state, CheckState::Passed);
    assert_eq!(passed.exit_code, Some(0));
    assert_eq!(passed.output, "fine\n");
    assert!(!passed.output_truncated);
    assert_eq!((passed.runner, passed.counts), (None, None));

    let failed = run("echo no >&2; exit 3", &[]).await;
    assert_eq!(failed.state, CheckState::Failed);
    assert_eq!(failed.exit_code, Some(3));
    assert_eq!(failed.output, "no\n");
}

#[tokio::test]
async fn a_check_runs_in_the_workspace_with_the_agents_environment() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().canonicalize().unwrap().display().to_string();
    let env = vec![("CHECK_VAR".to_owned(), "from-config".to_owned())];
    let result = run_one(
        sh(),
        &check("c", "pwd; echo $CHECK_VAR; echo ${NODE_TOKEN:-unset}"),
        30,
        &cwd,
        &env,
        &AbortSignal::never(),
    )
    .await;
    assert_eq!(result.output, format!("{cwd}\nfrom-config\nunset\n"));
}

#[tokio::test]
async fn a_check_that_runs_past_the_timeout_is_stopped() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().canonicalize().unwrap().display().to_string();
    let result = run_one(
        sh(),
        &check("slow", "echo start; sleep 30"),
        1,
        &cwd,
        &[],
        &AbortSignal::never(),
    )
    .await;
    assert_eq!(result.state, CheckState::TimedOut);
    assert_eq!(result.exit_code, None);
    assert!(result.output.starts_with("start"));
    assert!(result.duration_ms >= 1000 && result.duration_ms < 20_000);
}

/// Runs `command` as a check in a directory of its own, and ends whatever
/// wrote `child.pid` there.
async fn run_leaving_a_process(command: &str, limit: u32) -> CheckResult {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().canonicalize().unwrap().display().to_string();
    let result = tokio::time::timeout(
        std::time::Duration::from_secs(20),
        run_one(
            sh(),
            &check("c", command),
            limit,
            &cwd,
            &[],
            &AbortSignal::never(),
        ),
    )
    .await;
    if let Some(pid) = std::fs::read_to_string(dir.path().join("child.pid"))
        .ok()
        .and_then(|pid| pid.trim().parse().ok())
    {
        let _ = nix::sys::signal::kill(
            nix::unistd::Pid::from_raw(pid),
            nix::sys::signal::Signal::SIGKILL,
        );
    }
    result.expect("the round ends although something still holds the output")
}

/// Leaves a process in a session of its own that holds the check's output.
const OWN_SESSION: &str = "python3 -c 'import os, time; os.setsid(); \
f=open(\"child.pid\", \"w\"); f.write(str(os.getpid())); f.close(); time.sleep(60)' &\n\
while [ ! -s child.pid ]; do sleep 0.01; done\n";

#[tokio::test]
async fn a_process_in_its_own_session_does_not_outlast_the_time_limit() {
    let result = run_leaving_a_process(&format!("{OWN_SESSION}sleep 30"), 3).await;
    assert_eq!(result.state, CheckState::TimedOut);
    assert!(result.duration_ms < 15_000);
}

#[tokio::test]
async fn a_check_that_exited_0_passed_whatever_it_left_behind() {
    for command in [
        "echo ok; sleep 60 & echo $! > child.pid".to_owned(),
        format!("{OWN_SESSION}echo ok"),
    ] {
        let result = run_leaving_a_process(&command, 30).await;
        assert_eq!(result.state, CheckState::Passed, "{command}");
        assert_eq!(result.exit_code, Some(0));
        assert_eq!(result.output, "ok\n");
        assert!(result.duration_ms < 15_000, "not held until the limit");
    }
}

#[tokio::test]
async fn a_shell_that_cannot_start_is_an_error_not_a_pass() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().display().to_string();
    let result = run_one(
        "/nonexistent/shell",
        &check("c", "true"),
        30,
        &cwd,
        &[],
        &AbortSignal::never(),
    )
    .await;
    assert_eq!(result.state, CheckState::Error);
    assert_eq!(result.exit_code, None);
    assert!(!result.state.is_passed());
}

#[tokio::test]
async fn the_output_keeps_only_its_tail() {
    let result = run(
        "i=0; while [ $i -lt 400 ]; do echo \"line $i xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"; i=$((i+1)); done; echo the-end",
        &[],
    )
    .await;
    assert!(result.output_truncated);
    assert!(result.output.len() <= OUTPUT_TAIL_BYTES);
    assert!(result.output.ends_with("the-end\n"));
    assert!(!result.output.contains("line 0 "));
}

#[tokio::test]
async fn secrets_are_redacted_before_the_output_is_cut() {
    let env = vec![(
        "DEPLOY_API_TOKEN".to_owned(),
        "0123456789abcdefghij".to_owned(),
    )];
    let result = run(
        "echo $DEPLOY_API_TOKEN; echo ghp_abcdefghijklmnopqrstuvwxyz0123456789",
        &env,
    )
    .await;
    assert!(result.output.contains("[REDACTED DEPLOY_API_TOKEN]"));
    assert!(result.output.contains("ghp_[REDACTED]"));
    assert!(!result.output.contains("0123456789abcdefghij"));
    assert!(
        !result
            .output
            .contains("abcdefghijklmnopqrstuvwxyz0123456789")
    );

    // A secret the tail would cut in half is gone whole, not shown in part.
    let secret = "sk-abcdefghijklmnopqrstuvwxyz0123456789";
    let after = OUTPUT_TAIL_BYTES - 20;
    let command =
        format!("printf 'a%.0s' $(seq 1 50); printf ' {secret} '; printf 'b%.0s' $(seq 1 {after})");
    let result = run(&command, &[]).await;
    assert!(result.output_truncated);
    assert!(!result.output.contains("rstuvwxyz0123456789"));
    assert!(!result.output.contains(secret));
}

#[tokio::test]
async fn a_runner_the_command_names_gets_counts_only_when_they_agree_with_the_exit_code() {
    let summary = "printf 'test result: ok. 3 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0s\\n'";
    let passing = run(&format!("cargo() {{ {summary}; }}; cargo test"), &[]).await;
    assert_eq!(passing.state, CheckState::Passed);
    assert_eq!(passing.runner, Some(Runner::Cargo));
    assert_eq!(
        passing.counts,
        Some(Counts {
            passed: 3,
            failed: 0,
            skipped: 1
        })
    );

    // The summary says all passed but the command failed: no counts.
    let contradicted = run(
        &format!("cargo() {{ {summary}; return 1; }}; cargo test"),
        &[],
    )
    .await;
    assert_eq!(contradicted.state, CheckState::Failed);
    assert_eq!(contradicted.runner, Some(Runner::Cargo));
    assert_eq!(contradicted.counts, None);

    // A runner that is named and prints nothing it can read: the runner, no counts.
    let unreadable = run("cargo() { echo hi; }; cargo test", &[]).await;
    assert_eq!(unreadable.runner, Some(Runner::Cargo));
    assert_eq!(unreadable.counts, None);

    // An unknown command is never guessed at, whatever it prints.
    let unknown = run(summary, &[]).await;
    assert_eq!((unknown.runner, unknown.counts), (None, None));
}

#[tokio::test]
async fn every_check_runs_in_order_even_after_a_failure() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().canonicalize().unwrap().display().to_string();
    let checks = [
        check("first", "echo 1 >> order; exit 1"),
        check("second", "echo 2 >> order; cat order"),
    ];
    let results = run_all(sh(), &checks, 30, &cwd, &[], &AbortSignal::never()).await;
    let states: Vec<_> = results.iter().map(|r| (r.name.as_str(), r.state)).collect();
    assert_eq!(
        states,
        [
            ("first", CheckState::Failed),
            ("second", CheckState::Passed)
        ]
    );
    assert_eq!(results[1].output, "1\n2\n");
}

#[tokio::test]
async fn a_piped_runner_gets_no_counts() {
    let summary =
        "echo 'test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out'";
    let piped = run(
        &format!("cargo() {{ {summary}; }}; cargo test 2>&1 | tail -n 5"),
        &[],
    )
    .await;
    assert_eq!(piped.state, CheckState::Passed);
    assert_eq!(piped.runner, Some(Runner::Cargo));
    assert_eq!(piped.counts, None);
}

#[test]
fn the_request_is_checked_again_here() {
    let ok = json!({ "type": "run_checks", "checks": [{ "name": " a ", "command": "true" }],
        "timeoutSeconds": 600 });
    let (checks, timeout) = request(&ok).unwrap();
    assert_eq!((checks, timeout), (vec![check("a", "true")], 600));
    for bad in [
        json!({ "checks": [{ "name": "a", "command": "true" }] }),
        json!({ "checks": [{ "name": "a", "command": "true" }], "timeoutSeconds": 9 }),
        json!({ "checks": [{ "name": "a", "command": "true" }], "timeoutSeconds": 3601 }),
        json!({ "checks": [{ "name": "a", "command": "true", "extra": 1 }], "timeoutSeconds": 60 }),
        json!({ "checks": [{ "name": "", "command": "true" }], "timeoutSeconds": 60 }),
        json!({ "checks": "true", "timeoutSeconds": 60 }),
        json!({ "timeoutSeconds": 60 }),
    ] {
        assert!(request(&bad).is_err(), "{bad}");
    }
}

#[tokio::test]
async fn the_run_checks_command_answers_through_the_agents_rpc() {
    use crate::agent::{Agent, AgentOptions};
    use crate::session_store::SessionStore;

    let dir = tempfile::tempdir().unwrap();
    let workspace = dir.path().canonicalize().unwrap().display().to_string();
    let config = crate::tools::testing::config(&workspace, json!({}));
    let store = SessionStore::open(dir.path().join("session"), &config.workspace).unwrap();
    let agent: Rc<Agent> = Agent::new(AgentOptions {
        config,
        capabilities: Default::default(),
        role: None,
        store,
        emit: Rc::new(|_| {}),
        ui: Rc::new(crate::tools::testing::TestUi::default()),
        has_ui: false,
        tools: crate::tools::builtin_tools(),
        features: crate::features::builtin_features(),
        acquire_write: None,
        allowed_tools: None,
        stream_override: None,
    });
    let answer = crate::rpc::handle_command(
        &agent,
        &json!({ "type": "run_checks", "timeoutSeconds": 30,
            "checks": [{ "name": "ok", "command": "echo hi" }, { "name": "bad", "command": "exit 2" }] }),
    )
    .await
    .unwrap()
    .unwrap();
    assert_eq!(answer["results"][0]["state"], "passed");
    assert_eq!(answer["results"][0]["output"], "hi\n");
    assert_eq!(answer["results"][1]["state"], "failed");
    assert_eq!(answer["results"][1]["exitCode"], 2);
    // A request that is not valid never runs anything.
    let refused = crate::rpc::handle_command(
        &agent,
        &json!({ "type": "run_checks", "timeoutSeconds": 1, "checks": [] }),
    )
    .await;
    assert!(refused.is_err());
}

fn test_agent(dir: &std::path::Path) -> (String, Rc<crate::agent::Agent>) {
    use crate::agent::{Agent, AgentOptions};
    use crate::session_store::SessionStore;

    let workspace = dir.canonicalize().unwrap().display().to_string();
    let config = crate::tools::testing::config(&workspace, json!({}));
    let store = SessionStore::open(dir.join("session"), &config.workspace).unwrap();
    let agent = Agent::new(AgentOptions {
        config,
        capabilities: Default::default(),
        role: None,
        store,
        emit: Rc::new(|_| {}),
        ui: Rc::new(crate::tools::testing::TestUi::default()),
        has_ui: false,
        tools: crate::tools::builtin_tools(),
        features: crate::features::builtin_features(),
        acquire_write: None,
        allowed_tools: None,
        stream_override: None,
    });
    (workspace, agent)
}

#[tokio::test]
async fn a_round_in_progress_is_cancelled_by_a_second_command_and_leaves_no_result() {
    let dir = tempfile::tempdir().unwrap();
    let (workspace, agent) = test_agent(dir.path());
    let marker = format!("{workspace}/started");
    let started = marker.clone();
    let command = json!({ "type": "run_checks", "timeoutSeconds": 600,
        "checks": [
            { "name": "slow", "command": format!("touch {started}; sleep 600") },
            { "name": "never", "command": "touch should-not-exist" },
        ] });
    let running = crate::rpc::handle_command(&agent, &command);
    let cancelling = async {
        // Cancel once the first command is really running.
        for _ in 0..200 {
            if std::path::Path::new(&marker).exists() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
        let before = std::time::Instant::now();
        let answer = crate::rpc::handle_command(&agent, &json!({ "type": "cancel_checks" }))
            .await
            .unwrap()
            .unwrap();
        (answer, before.elapsed())
    };
    let (answer, (cancel, took)) = tokio::join!(running, cancelling);
    let answer = answer.unwrap().unwrap();
    assert_eq!(
        answer,
        json!({ "cancelled": true }),
        "no results of a cancelled round"
    );
    assert_eq!(cancel, json!({ "cancelled": true }));
    assert!(took < std::time::Duration::from_secs(8), "{took:?}");
    assert!(
        !std::path::Path::new(&format!("{workspace}/should-not-exist")).exists(),
        "no later check starts"
    );
    // Nothing is left to cancel, and the next round runs normally.
    let idle = crate::rpc::handle_command(&agent, &json!({ "type": "cancel_checks" }))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(idle, json!({ "cancelled": false }));
    let next = crate::rpc::handle_command(
        &agent,
        &json!({ "type": "run_checks", "timeoutSeconds": 30,
            "checks": [{ "name": "ok", "command": "true" }] }),
    )
    .await
    .unwrap()
    .unwrap();
    assert_eq!(next["results"][0]["state"], "passed");
}

#[tokio::test]
async fn only_one_round_runs_at_a_time() {
    let dir = tempfile::tempdir().unwrap();
    let (workspace, agent) = test_agent(dir.path());
    let marker = format!("{workspace}/started");
    let command = json!({ "type": "run_checks", "timeoutSeconds": 600,
        "checks": [{ "name": "slow", "command": format!("touch {marker}; sleep 600") }] });
    let first = crate::rpc::handle_command(&agent, &command);
    let second = async {
        for _ in 0..200 {
            if std::path::Path::new(&marker).exists() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
        let refused = crate::rpc::handle_command(
            &agent,
            &json!({ "type": "run_checks", "timeoutSeconds": 30,
                "checks": [{ "name": "ok", "command": "true" }] }),
        )
        .await;
        crate::rpc::handle_command(&agent, &json!({ "type": "cancel_checks" }))
            .await
            .unwrap();
        refused
    };
    let (first, refused) = tokio::join!(first, second);
    assert!(refused.is_err());
    assert_eq!(first.unwrap().unwrap(), json!({ "cancelled": true }));
}
