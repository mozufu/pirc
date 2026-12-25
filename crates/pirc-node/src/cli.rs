//! `pirc-node`'s command line (`entry/common.ts`, `entry/node-runtime.ts`):
//! one executable for both node roles (historical decisions indexed in
//! docs/development/historical-records.md), specified by conformance tests.

use pirc_protocol::NodeRole;

use crate::sandbox::BRIDGE_SUBCOMMAND;

/// The help text; internal subcommands are not listed.
pub const USAGE: &str = "Usage: pirc-node [chat] [--help | --version]
       pirc-node archive [list | --archive <id>... | --restore <id>...] [--apply]

Starts the coding node with no arguments, or the chat node with `chat`.

`pirc-node antigravity login|logout|status` manages the sign-in of Antigravity
conversations, in a terminal of the node's account.

`pirc-node archive` lists or changes the offline workspace archive list while
the node is stopped; see docs/deploy/node.md.
";

/// What the arguments ask for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Command {
    /// No subcommand: the coding node; `chat`: the chat node.
    Run(NodeRole),
    Version,
    Help,
    /// Offline workspace archive list/preview/apply.
    Archive(Vec<String>),
    /// Internal: a session agent, with its arguments.
    Agent(Vec<String>),
    /// Internal: the adapter of a Claude Code conversation, or with
    /// `--status` its probe, with their arguments.
    Claude(Vec<String>),
    /// Internal: the permission server Claude Code runs.
    ClaudePermission(Vec<String>),
    /// The adapter of an Antigravity conversation or its probe (internal), or
    /// the user's `login`, `logout` and `status`, with their arguments.
    Antigravity(Vec<String>),
    /// Internal: one `ptc` script's QuickJS process.
    PtcGuest,
    /// Internal: the native sandbox's in-sandbox bridge, with its arguments.
    SandboxBridge(Vec<String>),
    /// Print "Unknown command: <it>" and the usage on stderr, exit 2.
    Unknown(String),
}

/// The command `args` (without the program name) ask for.
pub fn parse(args: Vec<String>) -> Command {
    // Only the agent, its adapters and the bridge take arguments. Never silently
    // ignore typos after public help/version commands or ptc-guest.
    let public_len = if args.first().is_some_and(|arg| arg == "chat") {
        2
    } else {
        1
    };
    if args.len() > public_len
        && !args.first().is_some_and(|arg| {
            arg == "agent"
                || arg == "claude"
                || arg == "claude-permission"
                || arg == "antigravity"
                || arg == "archive"
                || arg == BRIDGE_SUBCOMMAND
        })
    {
        return Command::Unknown(args[public_len].clone());
    }
    let mut args = args.into_iter();
    let Some(command) = args.next() else {
        return Command::Run(NodeRole::Node);
    };
    match command.as_str() {
        // `pirc-chat --help` / `--version` worked as the top level's.
        "chat" => match args.next().as_deref() {
            None => Command::Run(NodeRole::Chat),
            Some("version" | "--version") => Command::Version,
            Some("help" | "--help" | "-h") => Command::Help,
            Some(extra) => Command::Unknown(extra.to_owned()),
        },
        "version" | "--version" => Command::Version,
        "help" | "--help" | "-h" => Command::Help,
        "archive" => Command::Archive(args.collect()),
        "agent" => Command::Agent(args.collect()),
        "claude" => Command::Claude(args.collect()),
        "claude-permission" => Command::ClaudePermission(args.collect()),
        "antigravity" => Command::Antigravity(args.collect()),
        "ptc-guest" => Command::PtcGuest,
        name if name == BRIDGE_SUBCOMMAND => Command::SandboxBridge(args.collect()),
        _ => Command::Unknown(command),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse_str(args: &[&str]) -> Command {
        parse(args.iter().map(|arg| (*arg).to_owned()).collect())
    }

    #[test]
    fn subcommands() {
        assert_eq!(parse_str(&[]), Command::Run(NodeRole::Node));
        assert_eq!(parse_str(&["chat"]), Command::Run(NodeRole::Chat));
        assert_eq!(parse_str(&["chat", "x"]), Command::Unknown("x".into()));
        assert_eq!(parse_str(&["--version"]), Command::Version);
        for version in ["version", "--version"] {
            assert_eq!(parse_str(&["chat", version]), Command::Version);
        }
        for help in ["help", "--help", "-h"] {
            assert_eq!(parse_str(&["chat", help]), Command::Help);
        }
        assert_eq!(parse_str(&["version", "x"]), Command::Unknown("x".into()));
        assert_eq!(
            parse_str(&["chat", "--help", "x"]),
            Command::Unknown("x".into())
        );
        assert_eq!(parse_str(&["ptc-guest", "x"]), Command::Unknown("x".into()));
        for help in ["help", "--help", "-h"] {
            assert_eq!(parse_str(&[help]), Command::Help);
        }
        assert_eq!(
            parse_str(&["agent", "--mode", "rpc"]),
            Command::Agent(vec!["--mode".into(), "rpc".into()])
        );
        assert_eq!(parse_str(&["ptc-guest"]), Command::PtcGuest);
        assert_eq!(
            parse_str(&["claude", "--status"]),
            Command::Claude(vec!["--status".into()])
        );
        assert_eq!(
            parse_str(&["claude-permission", "@s"]),
            Command::ClaudePermission(vec!["@s".into()])
        );
        assert_eq!(
            parse_str(&["sandbox-bridge", "a"]),
            Command::SandboxBridge(vec!["a".into()])
        );
        assert_eq!(parse_str(&["archive"]), Command::Archive(Vec::new()));
        assert_eq!(
            parse_str(&["archive", "--archive", "repo", "--apply"]),
            Command::Archive(vec!["--archive".into(), "repo".into(), "--apply".into()])
        );
        for unknown in [
            "node",
            "gateway",
            "srt",
            "ptc-worker",
            "oauth-worker",
            "--chat",
        ] {
            assert_eq!(parse_str(&[unknown]), Command::Unknown(unknown.into()));
        }
        assert!(!USAGE.contains("ptc-guest") && !USAGE.contains("agent"));
    }
}
