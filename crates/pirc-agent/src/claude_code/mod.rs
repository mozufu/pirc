//! `pirc-node claude`: one Work conversation run by the user's own,
//! installed Claude Code (`plans/claude-code.md`). The node starts this in
//! place of `pirc-node agent`, inside the sandbox, and speaks the same RPC
//! to it.
//!
//! pirc runs the program unmodified, never offers its sign-in, and never
//! reads, copies or keeps its credentials.

pub mod adapter;
pub mod launch;
pub mod permission;
pub mod status;
pub mod stream;

use std::path::PathBuf;
use std::process::ExitCode;
use std::rc::Rc;
use std::time::Duration;

use pirc_protocol::mode::Mode;
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt as _, AsyncReadExt as _, AsyncWriteExt as _};

use self::adapter::{Adapter, Settings};
use crate::channels::{node_channels, process_write_lease};
use crate::rpc::{RpcUi, stdout_write};

/// What the node tells the adapter: the program, the directory of the files
/// it wrote, the permission socket, this folder's transcript directory and
/// the pause between the steps of a stop.
pub const PROGRAM_ENV: &str = "PIRC_CLAUDE_CODE_PROGRAM";
pub const FILES_ENV: &str = "PIRC_CLAUDE_CODE_FILES";
pub const SOCKET_ENV: &str = "PIRC_CLAUDE_CODE_SOCKET";
pub const TRANSCRIPTS_ENV: &str = "PIRC_CLAUDE_CODE_TRANSCRIPTS";
pub const GRACE_ENV: &str = "PIRC_CLAUDE_CODE_GRACE_MS";

/// The files the node writes for Claude Code, where its sandbox reads them
/// and cannot write them.
pub const MCP_FILE: &str = "mcp.json";
pub const SETTINGS_FILE: &str = "settings.json";
pub const INSTRUCTIONS_FILE: &str = "instructions.md";

/// The only MCP server of a run: pirc's permission server, which may wait
/// for the user as long as a card does.
pub fn mcp_config(command: &str, socket: &str) -> Value {
    json!({ "mcpServers": { permission::SERVER: {
        "type": "stdio",
        "command": command,
        "args": ["claude-permission", socket],
        "timeout": 100_000_000,
    } } })
}

/// Rules Claude Code enforces itself: its own tools do not read its
/// credential file. `config_dir` is set when the node moves the
/// configuration directory.
pub fn settings(config_dir: Option<&str>) -> Value {
    let mut deny = vec!["Read(~/.claude/.credentials.json)".to_owned()];
    if let Some(dir) = config_dir {
        // `//` starts an absolute path in a rule.
        deny.push(format!(
            "Read(/{}/.credentials.json)",
            dir.trim_end_matches('/')
        ));
    }
    json!({ "permissions": { "deny": deny } })
}

/// Claude Code's tools for a mode; `None` when the mode allows none.
fn tools(mode: &Mode) -> Option<String> {
    let tools: Vec<&str> = [
        ("bash", "Bash"),
        ("read", "Read"),
        ("edit", "Edit"),
        ("write", "Write"),
        ("edit", "NotebookEdit"),
        ("ask_user_question", "AskUserQuestion"),
    ]
    .into_iter()
    .filter(|(pirc, _)| mode.allows_tool(pirc))
    .map(|(_, claude)| claude)
    .collect();
    (!tools.is_empty()).then(|| tools.join(","))
}

fn required(name: &str) -> Result<String, String> {
    std::env::var(name)
        .ok()
        .filter(|value| !value.is_empty())
        .ok_or_else(|| format!("{name} is required"))
}

fn process_env(name: &str) -> Option<String> {
    std::env::var(name).ok()
}

/// What the node's configuration says for a run.
struct Configured {
    /// Claude Code's environment: the adapter's own and the node's `env`
    /// entries.
    env: Vec<(String, String)>,
    /// The deny-list for approvals.
    deny: Vec<String>,
}

fn configured_here() -> Result<Configured, String> {
    let node = crate::config::load_global(&process_env)?;
    let inherited = std::env::vars_os()
        .filter_map(|(name, value)| Some((name.into_string().ok()?, value.into_string().ok()?)));
    Ok(Configured {
        env: launch::environment(inherited, &node.env),
        deny: crate::auto_mode::auto_mode_deny(&node.features),
    })
}

/// The longest request the permission socket takes.
const REQUEST_MAX: u64 = 4 * 1024;
/// Requests answered at once; more wait to be accepted.
const REQUESTS: usize = 32;

/// Answer the permission server, and whatever else in the sandbox connects:
/// only a call Claude Code's stream showed gets a card.
async fn serve_permissions(listener: tokio::net::UnixListener, adapter: Rc<Adapter>) {
    let slots = std::sync::Arc::new(tokio::sync::Semaphore::new(REQUESTS));
    loop {
        let Ok(slot) = slots.clone().acquire_owned().await else {
            return;
        };
        let Ok((stream, _)) = listener.accept().await else {
            return;
        };
        let adapter = adapter.clone();
        tokio::task::spawn_local(async move {
            let _slot = slot;
            let (read, mut write) = stream.into_split();
            let mut line = String::new();
            let mut input = tokio::io::BufReader::new(read.take(REQUEST_MAX));
            let read = input.read_line(&mut line);
            // A connection that sends nothing gives its place back.
            if !matches!(
                tokio::time::timeout(Duration::from_secs(5), read).await,
                Ok(Ok(_))
            ) {
                return;
            }
            let Ok(request) = serde_json::from_str::<Value>(&line) else {
                return;
            };
            let text = |key: &str| request.get(key).and_then(Value::as_str).unwrap_or("");
            let answer = adapter
                .permission(text("toolUseId"), text("toolName"))
                .await;
            let _ = write.write_all(format!("{answer}\n").as_bytes()).await;
        });
    }
}

async fn serve(args: Vec<String>) -> Result<(), String> {
    let parsed = crate::run::parse_args(&args);
    let Some(crate::run::Arg::Value(session_dir)) = parsed.session_dir else {
        return Err("--session-dir is required".to_owned());
    };
    let cwd = std::env::current_dir()
        .map_err(|error| error.to_string())?
        .to_string_lossy()
        .into_owned();
    let write = stdout_write();
    let ui = RpcUi::new(write.clone());
    let mut lines = crate::run::stdin_lines();
    let configured = crate::run::read_configure(&mut lines).await?;
    crate::state_io::configure(configured.persistence)?;
    let mode: Mode = serde_json::from_str(&required("PIRC_MODE")?)
        .map_err(|error| format!("Invalid PIRC_MODE: {error}"))?;
    // The node refuses these already: Work conversations only.
    if mode.pot || mode.full_assistant() {
        return Err("Claude Code runs Work conversations only".to_owned());
    }
    let tools = tools(&mode).ok_or("This mode allows none of Claude Code's tools")?;
    let node = configured_here()?;
    let settings = Settings {
        program: PathBuf::from(required(PROGRAM_ENV)?),
        files: PathBuf::from(required(FILES_ENV)?),
        socket: required(SOCKET_ENV)?,
        transcripts: PathBuf::from(required(TRANSCRIPTS_ENV)?),
        grace: Duration::from_millis(
            process_env(GRACE_ENV)
                .and_then(|value| value.parse().ok())
                .unwrap_or(5_000),
        ),
        tools,
        env: node.env,
        cwd,
        session_dir,
        deny: node.deny,
    };
    let socket = settings.socket.clone();
    let listener = permission::bind(&socket)
        .and_then(|listener| {
            listener.set_nonblocking(true)?;
            tokio::net::UnixListener::from_std(listener)
        })
        .map_err(|error| format!("The permission socket could not be opened: {error}"))?;
    launch::adopt_orphans();
    let adapter = Adapter::open(settings, write.clone(), ui.clone(), process_write_lease())?;
    tokio::task::spawn_local(serve_permissions(listener, adapter.clone()));
    let channels = node_channels();
    let signal = |kind| tokio::signal::unix::signal(kind).map_err(|error| error.to_string());
    let mut terminate = signal(tokio::signal::unix::SignalKind::terminate())?;
    let mut interrupt = signal(tokio::signal::unix::SignalKind::interrupt())?;
    let served = tokio::select! {
        served = crate::rpc::serve(adapter.clone(), ui.clone(), channels.clone(), write,
            &mut lines) => served,
        _ = terminate.recv() => Ok(()),
        _ = interrupt.recv() => Ok(()),
    };
    // Stop the answer under way, then end whatever is left.
    crate::rpc::Commands::abort(&adapter);
    channels.close_all();
    let _ = tokio::time::timeout(
        Duration::from_secs(10),
        crate::rpc::Commands::idle(adapter.as_ref()),
    )
    .await;
    adapter.shutdown();
    served
}

/// Run `pirc-node claude`; `args` follow `claude`.
pub fn run(args: Vec<String>) -> ExitCode {
    // The RPC pipes and what Claude Code inherits from here are not for the
    // tools in this sandbox.
    #[cfg(target_os = "linux")]
    if let Err(error) =
        nix::sys::prctl::set_dumpable(false).and_then(|()| nix::sys::prctl::set_no_new_privs())
    {
        eprintln!("error: cannot protect agent RPC process: {error}");
        return ExitCode::FAILURE;
    }
    let runtime = match tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(error) => {
            eprintln!("error: {error}");
            return ExitCode::FAILURE;
        }
    };
    let local = tokio::task::LocalSet::new();
    let outcome = runtime.block_on(local.run_until(async {
        if args.first().is_some_and(|arg| arg == "--status") {
            let program = PathBuf::from(required(PROGRAM_ENV)?);
            let status = status::status(&program, &configured_here()?.env).await;
            println!(
                "{}",
                serde_json::to_string(&status).map_err(|error| error.to_string())?
            );
            Ok(())
        } else {
            serve(args).await
        }
    }));
    match outcome {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("error: {error}");
            ExitCode::FAILURE
        }
    }
}
