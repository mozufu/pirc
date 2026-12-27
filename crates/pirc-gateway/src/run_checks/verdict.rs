//! What a finished round says: its outcome, and the test counts it adds up to.
//! Only the node's results are read. A word a model wrote, or a command an
//! agent ran by itself, never makes a round `verified`.

use pirc_protocol::run_checks::{CheckResult, CheckSpec, CheckState, Counts, OUTPUT_TAIL_BYTES};

/// The outcome of a round (and of a run's verification).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Outcome {
    /// The round has been sent and has no end yet.
    Checking,
    /// At least one check ran and every one exited 0.
    Verified,
    /// A check failed, timed out or could not be run.
    ChecksFailed,
    /// Nothing proves the run either way: the checks ran while the workspace
    /// was changing. A run with no checks declared has no `verification` at
    /// all.
    Unverified,
    /// The round's end was lost, or it could not be run at all.
    Unknown,
}

impl Outcome {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Checking => "checking",
            Self::Verified => "verified",
            Self::ChecksFailed => "checksFailed",
            Self::Unverified => "unverified",
            Self::Unknown => "unknown",
        }
    }

    pub fn parse(text: &str) -> Option<Self> {
        Some(match text {
            "checking" => Self::Checking,
            "verified" => Self::Verified,
            "checksFailed" => Self::ChecksFailed,
            "unverified" => Self::Unverified,
            "unknown" => Self::Unknown,
            _ => return None,
        })
    }
}

/// Why a round is `unknown`: short codes, never text from a node.
pub mod reason {
    /// The node was offline when the round was to start.
    pub const NODE_OFFLINE: &str = "node_offline";
    /// The node has no checks (it is older than the feature).
    pub const HOST_UNSUPPORTED: &str = "host_unsupported";
    /// The node refused the round (the run is no longer the latest, or a
    /// round was already running for the session).
    pub const REFUSED: &str = "refused";
    /// The node or its agent could not run the commands, or its report did
    /// not answer the declared checks.
    pub const NOT_RUN: &str = "not_run";
    /// The link to the node dropped while the round ran.
    pub const NODE_LOST: &str = "node_lost";
    /// The Gateway restarted while the round ran.
    pub const GATEWAY_RESTARTED: &str = "gateway_restarted";
    /// No report came before the round's deadline.
    pub const NO_ANSWER: &str = "no_answer";
    /// The session started a new run, so the round was stopped: the agent
    /// would be changing the workspace under the commands.
    pub const SUPERSEDED: &str = "superseded";
    /// The session was stopped, and the round with it.
    pub const STOPPED: &str = "stopped";
    /// Checks are declared and no round was made for the run (the link to
    /// its node was down when it ended, or they were declared later).
    pub const NOT_CHECKED: &str = "not_checked";
    /// Another conversation wrote in the workspace while the checks ran.
    pub const WORKSPACE_CHANGED: &str = "workspace_changed";
}

/// A result that counts as a pass: the command ran and exited 0.
fn passed(result: &CheckResult) -> bool {
    result.state == CheckState::Passed && result.exit_code == Some(0)
}

/// The results as a round stores them: exactly the declared checks, in order,
/// with every output back inside its limit. `None` when they are not that.
pub fn accept(results: Vec<CheckResult>, declared: &[CheckSpec]) -> Option<Vec<CheckResult>> {
    if results.len() != declared.len() {
        return None;
    }
    let mut kept = Vec::with_capacity(results.len());
    for (mut result, check) in results.into_iter().zip(declared) {
        if result.name != check.name || result.command != check.command {
            return None;
        }
        if result.output.len() > OUTPUT_TAIL_BYTES {
            let mut from = result.output.len() - OUTPUT_TAIL_BYTES;
            while !result.output.is_char_boundary(from) {
                from += 1;
            }
            result.output = result.output[from..].to_owned();
            result.output_truncated = true;
        }
        kept.push(result);
    }
    Some(kept)
}

/// The outcome of a round that returned `results` (already [`accept`]ed).
pub fn outcome(results: &[CheckResult]) -> Outcome {
    if !results.is_empty() && results.iter().all(passed) {
        Outcome::Verified
    } else {
        Outcome::ChecksFailed
    }
}

/// The tests a round ran, added up, only when that is the whole truth: every
/// check whose command is a known test runner has counts. A check that is no
/// test runner (a linter, a build) adds nothing; one test check whose output
/// could not be read reliably leaves the total out. Never a guess.
pub fn totals(results: &[CheckResult]) -> Option<Counts> {
    let mut total = Counts {
        passed: 0,
        failed: 0,
        skipped: 0,
    };
    let mut any = false;
    for result in results {
        if result.runner.is_none() {
            continue;
        }
        let counts = result.counts?;
        any = true;
        total.passed = total.passed.checked_add(counts.passed)?;
        total.failed = total.failed.checked_add(counts.failed)?;
        total.skipped = total.skipped.checked_add(counts.skipped)?;
    }
    any.then_some(total)
}
