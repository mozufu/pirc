//! `pirc-node antigravity`: one Work conversation run by the user's own,
//! installed Antigravity CLI (`plans/antigravity.md`). The node starts this in
//! place of `pirc-node agent`, inside the sandbox, and speaks the same RPC to
//! it; the adapter speaks the Agent Client Protocol to `agy acp`.
//!
//! pirc runs the program unmodified, takes no part in its sign-in, and never
//! opens the file that holds it.

pub mod adapter;
pub mod home;
pub mod launch;
pub mod project;
pub mod status;
pub mod stream;

use std::path::PathBuf;
use std::process::ExitCode;
use std::time::Duration;

use pirc_protocol::mode::Mode;

use self::adapter::{Adapter, Settings};
use crate::channels::process_write_lease;
use crate::external::conversation::{Start, required, run_process};
use crate::external::process::adopt_orphans;

/// What the node tells the adapter: the program, its home folder, the file
/// with the repository's instructions, the command that signs in and the
/// pause between the steps of a stop.
pub const PROGRAM_ENV: &str = "PIRC_ANTIGRAVITY_PROGRAM";
pub const HOME_ENV: &str = "PIRC_ANTIGRAVITY_HOME";
pub const INSTRUCTIONS_ENV: &str = "PIRC_ANTIGRAVITY_INSTRUCTIONS";
pub const SIGN_IN_ENV: &str = "PIRC_ANTIGRAVITY_SIGN_IN";
pub const GRACE_ENV: &str = "PIRC_ANTIGRAVITY_GRACE_MS";
/// Each call of the status check has this long.
pub const STATUS_WAIT_ENV: &str = "PIRC_ANTIGRAVITY_STATUS_WAIT_MS";

/// pirc's names of the tools a mode allows the program to ask for.
fn allowed(mode: &Mode) -> Vec<&'static str> {
    ["bash", "read", "edit", "write", "web_search"]
        .into_iter()
        .filter(|tool| mode.allows_tool(tool))
        .collect()
}

fn process_env(name: &str) -> Option<String> {
    std::env::var(name).ok().filter(|value| !value.is_empty())
}

fn milliseconds(name: &str) -> Option<Duration> {
    process_env(name)?.parse().ok().map(Duration::from_millis)
}

/// What the node's configuration says for a run.
struct Configured {
    /// The program's environment.
    env: Vec<(String, String)>,
    /// The deny-list for approvals.
    deny: Vec<String>,
}

fn configured_here(home: &std::path::Path) -> Result<Configured, String> {
    let node = crate::config::load_global(&|name| std::env::var(name).ok())?;
    let inherited = std::env::vars_os()
        .filter_map(|(name, value)| Some((name.into_string().ok()?, value.into_string().ok()?)));
    Ok(Configured {
        env: launch::with_certificates(
            launch::environment(inherited, &node.env, home),
            cfg!(target_os = "macos").then_some(launch::MACOS_CERTIFICATES),
        ),
        deny: crate::auto_mode::auto_mode_deny(&node.features),
    })
}

async fn serve(args: Vec<String>) -> Result<(), String> {
    let start = Start::read(&adapter::PRODUCT, &args).await?;
    let allowed = allowed(&start.mode);
    if !["bash", "read", "edit", "write"]
        .iter()
        .any(|tool| allowed.contains(tool))
    {
        return Err("This mode allows none of Antigravity's tools".to_owned());
    }
    let home = PathBuf::from(required(HOME_ENV)?);
    let node = configured_here(&home)?;
    let instructions = match process_env(INSTRUCTIONS_ENV) {
        Some(file) if std::path::Path::new(&file).is_file() => Some(
            std::fs::read_to_string(file)
                .map_err(|error| format!("The instructions could not be read: {error}"))?,
        ),
        _ => None,
    };
    let settings = Settings {
        program: PathBuf::from(required(PROGRAM_ENV)?),
        home,
        grace: milliseconds(GRACE_ENV).unwrap_or(Duration::from_secs(5)),
        env: node.env,
        instructions,
        cwd: start.cwd.clone(),
        session_dir: start.session_dir.clone(),
        deny: node.deny,
        allowed,
        sign_in: process_env(SIGN_IN_ENV)
            .unwrap_or_else(|| "pirc-node antigravity login".to_owned()),
    };
    adopt_orphans();
    let adapter = Adapter::open(
        settings,
        start.write.clone(),
        start.ui.clone(),
        process_write_lease(),
    )?;
    start.serve(adapter, adapter::Antigravity::shutdown).await
}

/// Run `pirc-node antigravity`; `args` follow `antigravity`.
pub fn run(args: Vec<String>) -> ExitCode {
    run_process(async {
        if args.first().is_some_and(|arg| arg == "--status") {
            let program = PathBuf::from(required(PROGRAM_ENV)?);
            let home = PathBuf::from(required(HOME_ENV)?);
            home::prepare(&home).map_err(|error| error.to_string())?;
            let env = configured_here(&home)?.env;
            let status = status::status(&program, &env, milliseconds(STATUS_WAIT_ENV)).await;
            println!(
                "{}",
                serde_json::to_string(&status).map_err(|error| error.to_string())?
            );
            Ok(())
        } else {
            serve(args).await
        }
    })
}
