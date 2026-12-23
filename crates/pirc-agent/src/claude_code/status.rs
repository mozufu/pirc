//! `pirc-node claude --status`: whether the installed Claude Code can run a
//! conversation. The node runs this inside the sandbox a conversation would
//! get, so the sandbox decides whether the sign-in is reachable.
//!
//! Of `claude auth status` only the exit code and `loggedIn` are read; its
//! other fields are never looked at, printed or kept.

use std::path::Path;
use std::process::Stdio;
use std::time::Duration;

use pirc_protocol::claude_code::{MINIMUM_VERSION, NodeState, NodeStatus};
use serde_json::Value;

use crate::child_signals::DefaultSignals as _;
use crate::socket_stdio::SocketStdio;

/// Each of the two calls has this long.
const WAIT: Duration = Duration::from_secs(20);

/// `major.minor.patch` at the start of `claude --version`'s line.
fn version(text: &str) -> Option<(u64, u64, u64)> {
    let mut parts = text.split_whitespace().next()?.splitn(3, '.');
    let mut next = || {
        let part = parts.next()?;
        let digits = part.split(|c: char| !c.is_ascii_digit()).next()?;
        digits.parse::<u64>().ok()
    };
    Some((next()?, next()?, next()?))
}

/// Run `program` with `args`: whether it succeeded, and what it printed.
/// `None` when it could not run or did not end.
async fn call(program: &Path, args: &[&str], env: &[(String, String)]) -> Option<(bool, String)> {
    let mut command = tokio::process::Command::new(program);
    command
        .args(args)
        .env_clear()
        .envs(env.iter().map(|(name, value)| (name, value)))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .default_signals()
        .kill_on_drop(true);
    // As a conversation's: only the adapter and the program hold the answer's
    // channel. The command holds the program's ends until it is dropped.
    let channel = SocketStdio::open(&mut command).ok()?;
    let mut child = command.spawn().ok()?;
    channel.attach(&mut child);
    drop(command);
    let output = tokio::time::timeout(WAIT, child.wait_with_output())
        .await
        .ok()?
        .ok()?;
    Some((
        output.status.success(),
        String::from_utf8_lossy(&output.stdout).into_owned(),
    ))
}

/// The state of `program`.
pub async fn status(program: &Path, env: &[(String, String)]) -> NodeStatus {
    let Some((true, said)) = call(program, &["--version"], env).await else {
        return NodeState::NotInstalled.into();
    };
    let found = version(&said);
    let shown = found.map(|(major, minor, patch)| format!("{major}.{minor}.{patch}"));
    let with = |state| NodeStatus {
        state,
        version: shown.clone(),
    };
    if found.is_none() || found < version(MINIMUM_VERSION) {
        return with(NodeState::TooOld);
    }
    let signed_in = call(program, &["auth", "status"], env)
        .await
        .is_some_and(|(success, said)| {
            success
                && serde_json::from_str::<Value>(&said)
                    .is_ok_and(|answer| answer.get("loggedIn") == Some(&Value::Bool(true)))
        });
    with(if signed_in {
        NodeState::Ready
    } else {
        NodeState::NotSignedIn
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_are_read_and_compared() {
        assert_eq!(version("2.1.354 (Claude Code)\n"), Some((2, 1, 354)));
        assert_eq!(version("2.1.354-beta.1"), Some((2, 1, 354)));
        assert_eq!(version("claude"), None);
        assert!(version("2.1.99") < version(MINIMUM_VERSION));
        assert!(version("2.10.0") > version(MINIMUM_VERSION));
    }
}
