//! `pirc-node antigravity --status`: whether the installed `agy` can run a
//! conversation. The node runs this inside the sandbox a conversation would
//! get, so the sandbox decides whether the sign-in is reachable.
//!
//! `agy login --status` contacts Google and may renew the sign-in, so it runs
//! only when somebody asks. Of its output only the words "not signed in" are
//! looked for; nothing of it is printed or kept.

use std::path::Path;
use std::process::Stdio;
use std::time::Duration;

use pirc_protocol::antigravity::{MINIMUM_VERSION, NodeState, NodeStatus};

use crate::child_signals::DefaultSignals as _;
use crate::socket_stdio::SocketStdio;

/// Each of the two calls has this long.
const WAIT: Duration = Duration::from_secs(20);
/// What `agy login --status` says when there is no sign-in.
const NOT_SIGNED_IN: &str = "not signed in";

/// The first `major.minor.patch` in `agy --version`'s answer.
fn version(text: &str) -> Option<(u64, u64, u64)> {
    text.split_whitespace().find_map(|word| {
        let mut parts = word.trim_start_matches('v').splitn(3, '.');
        let mut next = || {
            let part = parts.next()?;
            let digits = part.split(|c: char| !c.is_ascii_digit()).next()?;
            digits.parse::<u64>().ok()
        };
        Some((next()?, next()?, next()?))
    })
}

/// Run `program` with `args`: whether it succeeded, and what it printed.
/// `None` when it could not run or did not end in `wait`.
async fn call(
    program: &Path,
    args: &[&str],
    env: &[(String, String)],
    wait: Duration,
) -> Option<(bool, String)> {
    let mut command = tokio::process::Command::new(program);
    command
        .args(args)
        .env_clear()
        .envs(env.iter().map(|(name, value)| (name, value)))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .default_signals()
        .kill_on_drop(true);
    // As a conversation's: only the adapter and the program hold the answer's
    // channel. The command holds the program's ends until it is dropped.
    let channel = SocketStdio::open(&mut command).ok()?;
    let mut child = command.spawn().ok()?;
    channel.attach(&mut child);
    drop(command);
    let output = tokio::time::timeout(wait, child.wait_with_output())
        .await
        .ok()?
        .ok()?;
    let mut said = String::from_utf8_lossy(&output.stdout).into_owned();
    said.push_str(&String::from_utf8_lossy(&output.stderr));
    Some((output.status.success(), said))
}

/// The state of `program`, each call with `wait`.
pub async fn status(
    program: &Path,
    env: &[(String, String)],
    wait: Option<Duration>,
) -> NodeStatus {
    let wait = wait.unwrap_or(WAIT);
    let Some((true, said)) = call(program, &["--version"], env, wait).await else {
        return NodeState::NotInstalled.into();
    };
    let found = version(&said);
    let shown = found.map(|(major, minor, patch)| format!("{major}.{minor}.{patch}"));
    let with = |state| {
        let mut status = NodeStatus::from(state);
        status.version.clone_from(&shown);
        status
    };
    if found.is_none() || found < version(MINIMUM_VERSION) {
        return with(NodeState::TooOld);
    }
    with(
        match call(program, &["login", "--status"], env, wait).await {
            Some((true, _)) => NodeState::Ready,
            Some((false, said)) if said.contains(NOT_SIGNED_IN) => NodeState::NotSignedIn,
            _ => NodeState::CouldNotCheck,
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_are_read_and_compared() {
        assert_eq!(version("1.6.4\n"), Some((1, 6, 4)));
        assert_eq!(version("agy version v1.7.0-rc.1"), Some((1, 7, 0)));
        assert_eq!(version("agy"), None);
        assert!(version("1.5.9") < version(MINIMUM_VERSION));
        assert!(version("1.10.0") > version(MINIMUM_VERSION));
    }
}
