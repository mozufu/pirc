//! Verification checks (P79): the commands an owner declares for a project and
//! what a node reports after it ran them for a run that ended `succeeded`.
//!
//! These are shapes and limits shared by the Gateway (which stores the
//! declaration and the rounds), the node (which starts a round and reports it)
//! and the agent (which runs the commands inside the session's sandbox). They
//! are not link frames: the Gateway asks a node through an ordinary `request`
//! frame (`POST /api/sessions/:id/run-checks`) and the node answers through an
//! ordinary `event` frame of kind [`EVENT`], so `NODE_PROTOCOL_VERSION` is
//! unchanged. A node announces the feature at `GET /api/run-checks/capabilities`
//! (an earlier node has no such route and the Gateway reports the checks as
//! unavailable on that host).
//!
//! Lengths count characters (Unicode scalar values), as SQLite's `length()`.

use serde::{Deserialize, Serialize};

/// The version of the node's `run-checks` routes, announced at
/// `GET /api/run-checks/capabilities`.
pub const VERSION: u32 = 1;
/// The kind of the session event a node sends when a round has ended.
pub const EVENT: &str = "run_checks";
/// The most checks a project declares.
pub const MAX_CHECKS: usize = 10;
/// The longest name of a check.
pub const NAME_MAX_CHARS: usize = 60;
/// The longest command of a check.
pub const COMMAND_MAX_CHARS: usize = 2_000;
/// A check's timeout when the project does not choose one: 10 minutes.
pub const DEFAULT_TIMEOUT_SECONDS: u32 = 600;
/// The shortest timeout a project may choose: 10 seconds.
pub const MIN_TIMEOUT_SECONDS: u32 = 10;
/// The longest timeout a project may choose: 60 minutes.
pub const MAX_TIMEOUT_SECONDS: u32 = 3_600;
/// The output a result keeps: the last this many bytes of a check's stdout and
/// stderr, redacted, cut at a character boundary.
pub const OUTPUT_TAIL_BYTES: usize = 8 * 1024;

/// One declared check.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CheckSpec {
    /// What the owner calls it ("Unit tests").
    pub name: String,
    /// The shell command line, run with `bash -c` in the workspace.
    pub command: String,
}

/// Why a declaration is not acceptable.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Invalid {
    TooMany,
    Name,
    Command,
    Timeout,
}

impl Invalid {
    pub fn message(self) -> &'static str {
        match self {
            Self::TooMany => "A project has at most 10 checks",
            Self::Name => "A check needs a name of 1 to 60 characters on one line",
            Self::Command => "A check needs a command of 1 to 2000 characters",
            Self::Timeout => "A check's timeout is 10 seconds to 60 minutes",
        }
    }
}

/// A name or command with its edges trimmed; names are one line.
fn clean(text: &str) -> &str {
    text.trim()
}

/// The checks of a declaration, trimmed, or the first thing wrong with them.
/// Names need not be unique: the order is the order they run in.
pub fn validate(checks: &[CheckSpec]) -> Result<Vec<CheckSpec>, Invalid> {
    if checks.len() > MAX_CHECKS {
        return Err(Invalid::TooMany);
    }
    checks
        .iter()
        .map(|check| {
            let name = clean(&check.name);
            let command = clean(&check.command);
            let name_chars = name.chars().count();
            if name_chars == 0
                || name_chars > NAME_MAX_CHARS
                || name.chars().any(|c| c.is_control())
            {
                return Err(Invalid::Name);
            }
            let command_chars = command.chars().count();
            if command_chars == 0 || command_chars > COMMAND_MAX_CHARS || command.contains('\0') {
                return Err(Invalid::Command);
            }
            Ok(CheckSpec {
                name: name.to_owned(),
                command: command.to_owned(),
            })
        })
        .collect()
}

/// Whether `seconds` is a timeout a project may choose.
pub fn valid_timeout(seconds: u32) -> bool {
    (MIN_TIMEOUT_SECONDS..=MAX_TIMEOUT_SECONDS).contains(&seconds)
}

/// How one check ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CheckState {
    /// Exit code 0.
    Passed,
    /// A non-zero exit code.
    Failed,
    /// It ran past the timeout and was stopped.
    TimedOut,
    /// It could not be started (no shell, no sandbox for it).
    Error,
}

impl CheckState {
    pub fn is_passed(self) -> bool {
        self == Self::Passed
    }
}

/// The test runner a command names, when it names one the parsers know.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Runner {
    Cargo,
    Flutter,
    Dart,
    Pytest,
    Go,
    Jest,
}

/// Test counts a parser read from a check's output. Only ever present when
/// the runner is known, its summary was found whole and it agrees with the
/// exit code; never estimated.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Counts {
    pub passed: u32,
    pub failed: u32,
    pub skipped: u32,
}

/// What a node reports for one check.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CheckResult {
    pub name: String,
    pub command: String,
    pub state: CheckState,
    /// Absent when it timed out, was stopped or never started.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exit_code: Option<i32>,
    pub duration_ms: u64,
    /// The last [`OUTPUT_TAIL_BYTES`] of stdout and stderr, redacted.
    pub output: String,
    /// The output was longer than what `output` keeps.
    pub output_truncated: bool,
    /// The runner the command names, even when its output did not parse.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub runner: Option<Runner>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub counts: Option<Counts>,
}

/// Why a node stopped a round that was running: the agent would be changing
/// the workspace under the commands, so what they returned would not describe
/// the run the round is attached to.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Cancelled {
    /// The session started a new run.
    Superseded,
    /// The session was stopped.
    Stopped,
}

/// The payload of a node's [`EVENT`] event.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Report {
    pub round_id: String,
    pub run_id: String,
    /// Every declared check, in order, when the round ran to its end.
    #[serde(default)]
    pub results: Vec<CheckResult>,
    /// Why there are no results: the agent could not run the round.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    /// The round was stopped on the node before it ended, and why. A round
    /// that was stopped has no results.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cancelled: Option<Cancelled>,
    /// Another conversation wrote in the workspace while the checks ran, so
    /// the results do not describe the run.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub workspace_changed: bool,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec(name: &str, command: &str) -> CheckSpec {
        CheckSpec {
            name: name.into(),
            command: command.into(),
        }
    }

    #[test]
    fn a_declaration_is_trimmed_and_bounded() {
        let ok = validate(&[spec("  Tests ", " cargo test \n")]).unwrap();
        assert_eq!(ok, [spec("Tests", "cargo test")]);
        assert_eq!(validate(&[]).unwrap(), []);
        let eleven: Vec<_> = (0..11).map(|i| spec(&format!("c{i}"), "true")).collect();
        assert_eq!(validate(&eleven), Err(Invalid::TooMany));
        assert_eq!(validate(&eleven[..10]).map(|v| v.len()), Ok(10));
        assert_eq!(validate(&[spec(" ", "true")]), Err(Invalid::Name));
        assert_eq!(validate(&[spec("a\nb", "true")]), Err(Invalid::Name));
        assert_eq!(
            validate(&[spec(&"n".repeat(61), "true")]),
            Err(Invalid::Name)
        );
        assert!(validate(&[spec(&"n".repeat(60), "true")]).is_ok());
        assert_eq!(validate(&[spec("a", "  ")]), Err(Invalid::Command));
        assert_eq!(validate(&[spec("a", "a\0b")]), Err(Invalid::Command));
        assert_eq!(
            validate(&[spec("a", &"c".repeat(2_001))]),
            Err(Invalid::Command)
        );
        assert!(validate(&[spec("a", &"c".repeat(2_000))]).is_ok());
    }

    #[test]
    fn timeouts_stay_within_their_bounds() {
        assert!(!valid_timeout(9));
        assert!(valid_timeout(10));
        assert!(valid_timeout(DEFAULT_TIMEOUT_SECONDS));
        assert!(valid_timeout(3_600));
        assert!(!valid_timeout(3_601));
    }

    #[test]
    fn a_report_round_trips() {
        let report = Report {
            round_id: "chk_1".into(),
            run_id: "run_1".into(),
            results: vec![CheckResult {
                name: "Tests".into(),
                command: "cargo test".into(),
                state: CheckState::Failed,
                exit_code: Some(101),
                duration_ms: 1200,
                output: "boom".into(),
                output_truncated: false,
                runner: Some(Runner::Cargo),
                counts: Some(Counts {
                    passed: 32,
                    failed: 3,
                    skipped: 0,
                }),
            }],
            error: None,
            cancelled: None,
            workspace_changed: false,
        };
        let value = serde_json::to_value(&report).unwrap();
        assert_eq!(value["results"][0]["exitCode"], 101);
        assert_eq!(value["results"][0]["state"], "failed");
        assert_eq!(value["results"][0]["runner"], "cargo");
        assert_eq!(value["results"][0]["counts"]["passed"], 32);
        let back: Report = serde_json::from_value(value).unwrap();
        assert_eq!(back, report);
        // A stopped round says why, and nothing else.
        let stopped = Report {
            round_id: "chk_1".into(),
            run_id: "run-1".into(),
            results: Vec::new(),
            error: None,
            cancelled: Some(Cancelled::Superseded),
            workspace_changed: false,
        };
        let value = serde_json::to_value(&stopped).unwrap();
        assert_eq!(value["cancelled"], "superseded");
        assert!(value.get("error").is_none());
        assert_eq!(serde_json::from_value::<Report>(value).unwrap(), stopped);
        let value = serde_json::to_value(Cancelled::Stopped).unwrap();
        assert_eq!(value, "stopped");
    }
}
