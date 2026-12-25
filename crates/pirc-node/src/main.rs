//! `pirc-node`: the coding node (no subcommand), the chat node (`chat`),
//! and the internal subcommands its agents and sandbox run (`agent`,
//! `claude`, `claude-permission`, `antigravity`, `ptc-guest`, `sandbox-bridge`). See
//! `pirc_node` for the modules.

use std::process::ExitCode;

use pirc_node::cli::{self, Command};

fn main() -> ExitCode {
    match cli::parse(std::env::args().skip(1).collect()) {
        Command::Run(role) => pirc_node::run_role(role),
        Command::Version => {
            println!("{}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        Command::Help => {
            print!("{}", cli::USAGE);
            ExitCode::SUCCESS
        }
        Command::Archive(args) => pirc_node::archive::run_cli(args),
        Command::Agent(args) => pirc_agent::run_agent(args),
        Command::Claude(args) => pirc_agent::claude_code::run(args),
        Command::ClaudePermission(args) => pirc_agent::claude_code::permission::run(args),
        Command::Antigravity(args) => {
            if args
                .first()
                .is_some_and(|word| pirc_node::antigravity::is_command(word))
            {
                pirc_node::antigravity::command(&args)
            } else {
                pirc_agent::antigravity::run(args)
            }
        }
        Command::PtcGuest => pirc_ptc::guest::run(),
        Command::SandboxBridge(args) => pirc_node::sandbox::bridge::run(args),
        Command::Unknown(command) => {
            eprint!("Unknown command: {command}\n\n{}", cli::USAGE);
            ExitCode::from(2)
        }
    }
}
