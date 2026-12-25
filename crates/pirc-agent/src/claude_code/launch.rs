//! Claude Code's command line and its environment. Its process is
//! [`crate::external::process`]'s.

use std::ffi::OsString;
use std::path::Path;

#[cfg(target_os = "linux")]
pub use crate::external::process::reap;
pub use crate::external::process::{Program as Claude, adopt_orphans, end_descendants};

/// Variables Claude Code gets from the adapter's environment besides the
/// operator's `env` entries: who it runs as, and what the sandbox set for
/// the network and its temporary files.
const KEPT: &[&str] = &[
    "HOME",
    "USER",
    "LOGNAME",
    "PATH",
    "LANG",
    "TMPDIR",
    "CLAUDE_CODE_TMPDIR",
    "SANDBOX_RUNTIME",
    // The sandbox's proxy.
    "NO_PROXY",
    "no_proxy",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "http_proxy",
    "https_proxy",
    "ALL_PROXY",
    "all_proxy",
    "GRPC_PROXY",
    "grpc_proxy",
    "FTP_PROXY",
    "ftp_proxy",
    "RSYNC_PROXY",
    "DOCKER_HTTP_PROXY",
    "DOCKER_HTTPS_PROXY",
    "CLOUDSDK_PROXY_TYPE",
    "CLOUDSDK_PROXY_ADDRESS",
    "CLOUDSDK_PROXY_PORT",
    "CLOUDSDK_PROXY_USERNAME",
    "CLOUDSDK_PROXY_PASSWORD",
    "GIT_CONFIG_PARAMETERS",
    "GIT_SSH_COMMAND",
    // The sandbox's private caches.
    "XDG_CACHE_HOME",
    "CARGO_HOME",
    "BUN_INSTALL_CACHE_DIR",
    "npm_config_cache",
    "NPM_CONFIG_CACHE",
    "YARN_CACHE_FOLDER",
    "PIP_CACHE_DIR",
    "GOCACHE",
    "GOMODCACHE",
    "GRADLE_USER_HOME",
    // Claude Code's own, as the operator set them.
    "CLAUDE_CONFIG_DIR",
    "CLAUDE_CODE_OAUTH_TOKEN",
];
/// Prefixes of the operator's model provider settings.
pub const OPERATOR_PREFIXES: &[&str] = &["ANTHROPIC_", "CLAUDE_CODE_USE_"];

/// Set for every run: nothing kept between conversations, no connectors of
/// the signed-in account, no self-update, and no background work that would
/// outlive a turn. A permission card waits for the user as long as any other
/// card does (the per-server timeout of [`super::mcp_config`]).
const SET: &[(&str, &str)] = &[
    ("CLAUDE_CODE_DISABLE_AUTO_MEMORY", "1"),
    ("ENABLE_CLAUDEAI_MCP_SERVERS", "false"),
    ("DISABLE_AUTOUPDATER", "1"),
    ("CLAUDE_CODE_DISABLE_BACKGROUND_TASKS", "1"),
];

/// Whether a variable never reaches Claude Code: pirc's own, and what marks
/// a process as running inside another Claude Code.
fn removed(name: &str) -> bool {
    name.starts_with("PIRC_")
        || name.starts_with("CLAUDE_CODE_MESSAGING_")
        || name == "CLAUDECODE"
        || name == "CLAUDE_CODE_SESSION_ID"
}

/// Claude Code's environment from the adapter's and the operator's `env`
/// entries of the node's `config.json`, which win.
pub fn environment(
    inherited: impl IntoIterator<Item = (String, String)>,
    configured: &[(String, String)],
) -> Vec<(String, String)> {
    let mut env: Vec<(String, String)> = inherited
        .into_iter()
        .filter(|(name, _)| {
            KEPT.contains(&name.as_str())
                || OPERATOR_PREFIXES
                    .iter()
                    .any(|prefix| name.starts_with(prefix))
        })
        .collect();
    let forced = SET
        .iter()
        .map(|(name, value)| ((*name).to_owned(), (*value).to_owned()));
    for (name, value) in configured.iter().cloned().chain(forced) {
        env.retain(|(kept, _)| *kept != name);
        env.push((name, value));
    }
    env.retain(|(name, _)| !removed(name));
    env
}

/// Which Claude Code session a process continues.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SessionArg {
    New(String),
    Resume(String),
}

impl SessionArg {
    pub fn id(&self) -> &str {
        match self {
            Self::New(id) | Self::Resume(id) => id,
        }
    }
}

/// The command line (`plans/claude-code.md`). `files` holds what the node
/// wrote ([`super::write_files`]); `tools` are Claude Code's tool names.
/// Never `--bare`, and never a mode that skips permissions.
pub fn arguments(files: &Path, tools: &str, session: &SessionArg) -> Vec<OsString> {
    let file = |name: &str| files.join(name).into_os_string();
    let mut args: Vec<OsString> = [
        "-p",
        "--input-format",
        "stream-json",
        "--output-format",
        "stream-json",
        "--verbose",
        "--include-partial-messages",
        "--replay-user-messages",
        "--setting-sources",
        "",
        "--strict-mcp-config",
        "--permission-prompt-tool",
        super::permission::PROMPT_TOOL,
        "--permission-mode",
        "default",
        "--tools",
        tools,
    ]
    .iter()
    .map(OsString::from)
    .collect();
    args.extend(["--mcp-config".into(), file(super::MCP_FILE)]);
    args.extend(["--settings".into(), file(super::SETTINGS_FILE)]);
    if files.join(super::INSTRUCTIONS_FILE).is_file() {
        args.extend([
            "--append-system-prompt-file".into(),
            file(super::INSTRUCTIONS_FILE),
        ]);
    }
    let flag = match session {
        SessionArg::New(_) => "--session-id",
        SessionArg::Resume(_) => "--resume",
    };
    args.extend([flag.into(), session.id().into()]);
    args
}
