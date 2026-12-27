//! `run-checks` (P79): the owner's verification commands, run after a run
//! ended `succeeded`.
//!
//! The node asks for a round with the `run_checks` RPC and the agent answers
//! when every command has ended. The commands run here, in the agent process,
//! because that is the one place that is already inside the session's OS
//! sandbox: the same workspace, the same writable and readable paths, the same
//! network scope and the same environment as the agent's own `bash`. They run
//! one after the other through the shell runner `bash` uses, so a timeout
//! stops the whole process group. They are declared by the owner and are not
//! tool calls: the model neither chooses them nor is asked to approve them.
//!
//! What goes back is the exit code, the duration, the last
//! [`OUTPUT_TAIL_BYTES`] of the combined output with secrets redacted before
//! the cut, and test counts when [`parse`] reads them reliably. Nothing is
//! derived from the model's words or from commands the agent ran in the
//! session.

mod parse;

use std::cell::RefCell;
use std::rc::Rc;
use std::time::Instant;

use pirc_protocol::run_checks::{
    CheckResult, CheckSpec, CheckState, OUTPUT_TAIL_BYTES, valid_timeout, validate,
};
use serde_json::{Value, json};

use crate::LocalBoxFuture;
use crate::agent::Agent;
use crate::feature::Feature;
use crate::redact::redact_with;
use crate::signal::{AbortController, AbortSignal};
use crate::tools::bash::{ShellOptions, default_shell, run_shell};

const RPC_TYPES: &[&str] = &["run_checks", "cancel_checks"];

/// How long a request to cancel waits for the commands to be gone.
const CANCEL_WAIT: std::time::Duration = std::time::Duration::from_secs(10);

/// What one check's output is read from: far more than the tail a result
/// keeps, so a summary printed before a long log is still found.
const CAPTURE_BYTES: usize = 1024 * 1024;

pub fn feature() -> Rc<dyn Feature> {
    Rc::new(RunChecks::default())
}

/// At most one round runs at a time; it can be cancelled from another RPC.
#[derive(Default)]
struct RunChecks {
    active: RefCell<Option<AbortController>>,
}

/// Clears the round that is running when the answer is made, whatever way
/// it ends.
struct Active<'a>(&'a RefCell<Option<AbortController>>);

impl Drop for Active<'_> {
    fn drop(&mut self) {
        self.0.borrow_mut().take();
    }
}

impl Feature for RunChecks {
    fn name(&self) -> &'static str {
        "run-checks"
    }

    fn rpc_types(&self) -> &'static [&'static str] {
        RPC_TYPES
    }

    fn rpc<'a>(
        &'a self,
        agent: &'a Rc<Agent>,
        _kind: &'a str,
        command: &'a Value,
    ) -> LocalBoxFuture<'a, Result<Option<Value>, String>> {
        Box::pin(async move {
            if command.get("type").and_then(Value::as_str) == Some("cancel_checks") {
                return Ok(Some(json!({ "cancelled": self.cancel().await })));
            }
            let (checks, timeout_seconds) = request(command)?;
            let controller = AbortController::new();
            {
                let mut active = self.active.borrow_mut();
                if active.is_some() {
                    return Err("A round of checks is already running".to_owned());
                }
                *active = Some(controller.clone());
            }
            let _active = Active(&self.active);
            let config = agent.config();
            let signal = controller.signal();
            let results = run_all(
                default_shell(),
                &checks,
                timeout_seconds,
                &config.workspace,
                &config.env,
                &signal,
            )
            .await;
            // A cancelled round has no result worth keeping: the commands
            // were stopped, and the workspace is about to change.
            Ok(Some(if signal.aborted() {
                json!({ "cancelled": true })
            } else {
                json!({ "results": results })
            }))
        })
    }
}

impl RunChecks {
    /// Stop the round that is running, if any: its commands' process group is
    /// killed, no later check starts, and this returns once the round has
    /// ended (or after [`CANCEL_WAIT`]). Whether a round was running.
    async fn cancel(&self) -> bool {
        let Some(controller) = self.active.borrow().clone() else {
            return false;
        };
        controller.abort();
        let waited = tokio::time::timeout(CANCEL_WAIT, async {
            while self.active.borrow().is_some() {
                tokio::time::sleep(std::time::Duration::from_millis(10)).await;
            }
        })
        .await;
        let _ = waited;
        true
    }
}

/// The checks and the timeout of a `run_checks` command, validated again: the
/// agent does not trust what the node sent.
fn request(command: &Value) -> Result<(Vec<CheckSpec>, u32), String> {
    let invalid = || "run_checks needs checks and a timeoutSeconds in range".to_owned();
    let checks: Vec<CheckSpec> =
        serde_json::from_value(command.get("checks").cloned().ok_or_else(invalid)?)
            .map_err(|_| invalid())?;
    let timeout_seconds = command
        .get("timeoutSeconds")
        .and_then(Value::as_u64)
        .and_then(|seconds| u32::try_from(seconds).ok())
        .filter(|seconds| valid_timeout(*seconds))
        .ok_or_else(invalid)?;
    let checks = validate(&checks).map_err(|error| error.message().to_owned())?;
    Ok((checks, timeout_seconds))
}

/// Every check, in order, each under its own timeout. All of them run even
/// when an earlier one failed, so the owner sees every result.
pub(crate) async fn run_all(
    shell: &str,
    checks: &[CheckSpec],
    timeout_seconds: u32,
    cwd: &str,
    env: &[(String, String)],
    signal: &AbortSignal,
) -> Vec<CheckResult> {
    let mut results = Vec::with_capacity(checks.len());
    for check in checks {
        if signal.aborted() {
            break;
        }
        results.push(run_one(shell, check, timeout_seconds, cwd, env, signal).await);
    }
    results
}

async fn run_one(
    shell: &str,
    check: &CheckSpec,
    timeout_seconds: u32,
    cwd: &str,
    env: &[(String, String)],
    signal: &AbortSignal,
) -> CheckResult {
    let runner = parse::detect(&check.command);
    let started = Instant::now();
    let ran = run_shell(
        shell,
        &check.command,
        ShellOptions {
            cwd,
            env,
            timeout_ms: u64::from(timeout_seconds) * 1000,
            max_bytes: CAPTURE_BYTES,
            max_escaped_bytes: usize::MAX,
            // A check is over when its command is.
            ends_with_shell: true,
            signal,
            on_output: None,
        },
    )
    .await;
    let duration_ms = u64::try_from(started.elapsed().as_millis()).unwrap_or(u64::MAX);
    let base = |state, exit_code, output: String, truncated, counts| CheckResult {
        name: check.name.clone(),
        command: check.command.clone(),
        state,
        exit_code,
        duration_ms,
        output,
        output_truncated: truncated,
        runner,
        counts,
    };
    match ran {
        Err(error) => base(
            CheckState::Error,
            None,
            tail(&redact_with(&error, env)).0,
            false,
            None,
        ),
        Ok(ran) => {
            let plain = parse::plain(&ran.output);
            let (output, cut) = tail(&redact_with(&plain, env));
            let state = if ran.timed_out {
                CheckState::TimedOut
            } else if ran.aborted {
                CheckState::Error
            } else if ran.exit_code == Some(0) {
                CheckState::Passed
            } else {
                CheckState::Failed
            };
            let counts = runner
                .filter(|_| parse::whole_output(&check.command))
                .and_then(|runner| parse::counts(runner, &plain, ran.truncated, ran.exit_code));
            base(state, ran.exit_code, output, cut || ran.truncated, counts)
        }
    }
}

/// The last [`OUTPUT_TAIL_BYTES`] of `text`, from a character boundary, and
/// whether anything was cut.
fn tail(text: &str) -> (String, bool) {
    if text.len() <= OUTPUT_TAIL_BYTES {
        return (text.to_owned(), false);
    }
    let mut start = text.len() - OUTPUT_TAIL_BYTES;
    while !text.is_char_boundary(start) {
        start += 1;
    }
    (text[start..].to_owned(), true)
}

#[cfg(test)]
mod tests;
