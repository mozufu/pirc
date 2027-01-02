//! What a Claude Code conversation's sandbox opens beyond an ordinary
//! session's (`plans/claude-code.md`, Security). Only
//! [`super::Sandbox::prepare_claude`] takes a [`ClaudeAccess`], so no other
//! sandbox changes.
//!
//! - Read of the one file Claude Code keeps its sign-in in. It stays
//!   write-denied. A `denyRead` of the node's operator that covers it wins.
//! - Write of this folder's transcript directory, for resume.
//! - The network host of its model requests.

use std::path::{Path, PathBuf};

use pirc_policy::session::{SessionPolicy, read_agent_config};
use pirc_policy::{expand_home_path, is_inside, real_resolve, resolve_path};

use crate::error::ApiError;

/// This node cannot run Claude Code conversations.
pub fn unsupported() -> ApiError {
    ApiError::new(
        503,
        "claude_code_unsupported",
        "Claude Code conversations are not supported on this node yet",
    )
}

/// The one host Claude Code's model requests go to.
pub const API_HOST: &str = "api.anthropic.com:443";
/// The sign-in file in Claude Code's configuration directory.
pub const CREDENTIALS_FILE: &str = ".credentials.json";

/// The paths of one conversation's additions.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ClaudeAccess {
    /// `<configuration directory>/.credentials.json`.
    pub credentials: PathBuf,
    /// `<configuration directory>/projects/<this folder>`, which exists;
    /// none for the status probe, which writes no transcript.
    pub transcripts: Option<PathBuf>,
}

impl ClaudeAccess {
    /// Widen `policy`. `config_dir` and `home` are the node's, to read the
    /// operator's own denials again; `denied` are the conversation's folder
    /// denials. Either wins over the sign-in addition.
    pub(super) fn apply(
        &self,
        policy: &mut SessionPolicy,
        config_dir: &str,
        home: &str,
        denied: &[String],
    ) {
        let spelled = self.credentials.display().to_string();
        let credentials = real_resolve(&spelled);
        let configured = read_agent_config(config_dir, home);
        let base = resolve_path("/", &configured.config_dir);
        let owner_denies = configured
            .sandbox
            .filesystem
            .deny_read
            .iter()
            .map(|item| real_resolve(&resolve_path(&base, &expand_home_path(item, home))))
            .chain(denied.iter().map(|item| real_resolve(item)))
            .any(|denied| is_inside(&credentials, &denied));
        if !owner_denies {
            policy
                .paths
                .deny_read
                .retain(|denied| denied != &credentials && denied != &spelled);
        }
        if Path::new(&credentials).exists() && !policy.paths.deny_write.contains(&credentials) {
            policy.paths.deny_write.push(credentials);
        }
        if let Some(transcripts) = &self.transcripts {
            let transcripts = real_resolve(&transcripts.display().to_string());
            if !policy.paths.allow_write.contains(&transcripts) {
                policy.paths.allow_write.push(transcripts);
            }
        }
        let host = API_HOST.to_owned();
        if !policy.network.allowed_domains.contains(&host) {
            policy.network.allowed_domains.push(host);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::super::PrepareInput;
    use super::super::common::{self, NodeTmp, test_support};
    use super::*;

    /// The additions are exactly three, and the operator's and the user's
    /// own denials of the sign-in still hold.
    #[test]
    fn a_policy_gains_the_sign_in_the_transcripts_and_one_host() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let (config, env) = test_support::node(&root, &[]);
        let credentials = root.join("home/.claude").join(CREDENTIALS_FILE);
        let transcripts = root.join("home/.claude/projects/-w");
        fs::create_dir_all(&transcripts).unwrap();
        fs::write(&credentials, "{}").unwrap();
        let node_tmp = NodeTmp::new(&config, &env);
        let input = PrepareInput {
            own_folder_only: false,
            grants: Vec::new(),
            session_id: "s".into(),
            workspace_root: root.join("workspace"),
            session_dir: root.join("state/sessions/s"),
            inference_socket: None,
            protected_paths: Vec::new(),
            workspace_memory_file: None,
            recovery: None,
            network_scope: Default::default(),
            command_domains: Vec::new(),
        };
        let session = common::session(&config, &env, &node_tmp, &input).unwrap();
        let usual = session.policy.clone();
        let spelled = credentials.display().to_string();
        assert!(usual.paths.deny_read.contains(&spelled));
        assert!(usual.paths.deny_write.contains(&spelled));

        let access = ClaudeAccess {
            credentials: credentials.clone(),
            transcripts: Some(transcripts.clone()),
        };
        let config_dir = config.config_dir.display().to_string();
        let home = env.home().display().to_string();
        let apply = |denied: &[String]| {
            let mut policy = usual.clone();
            access.apply(&mut policy, &config_dir, &home, denied);
            policy
        };
        let mut expected = usual.clone();
        expected.paths.deny_read.retain(|path| path != &spelled);
        expected
            .paths
            .allow_write
            .push(transcripts.display().to_string());
        expected.network.allowed_domains.push(API_HOST.to_owned());
        assert_eq!(apply(&[]), expected);
        // Still never written.
        assert!(expected.paths.deny_write.contains(&spelled));

        // A conversation's folder denial wins.
        let denied = [root.join("home/.claude").display().to_string()];
        assert!(apply(&denied).paths.deny_read.contains(&spelled));
        // And the operator's.
        fs::write(
            root.join("config/config.json"),
            r#"{"sandbox":{"filesystem":{"denyRead":["~/.claude"]}}}"#,
        )
        .unwrap();
        assert!(apply(&[]).paths.deny_read.contains(&spelled));
        // `session.tmp` removes its directory when dropped.
        drop(session);
    }
}
