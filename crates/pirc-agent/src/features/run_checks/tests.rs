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
    run_one(sh(), &check("c", command), 30, &cwd, env).await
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
    )
    .await;
    assert_eq!(result.output, format!("{cwd}\nfrom-config\nunset\n"));
}

#[tokio::test]
async fn a_check_that_runs_past_the_timeout_is_stopped() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().canonicalize().unwrap().display().to_string();
    let result = run_one(sh(), &check("slow", "echo start; sleep 30"), 1, &cwd, &[]).await;
    assert_eq!(result.state, CheckState::TimedOut);
    assert_eq!(result.exit_code, None);
    assert!(result.output.starts_with("start"));
    assert!(result.duration_ms >= 1000 && result.duration_ms < 20_000);
}

#[tokio::test]
async fn a_shell_that_cannot_start_is_an_error_not_a_pass() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = dir.path().display().to_string();
    let result = run_one("/nonexistent/shell", &check("c", "true"), 30, &cwd, &[]).await;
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
    let results = run_all(sh(), &checks, 30, &cwd, &[]).await;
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
