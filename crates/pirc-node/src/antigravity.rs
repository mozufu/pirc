//! Work conversations that run the user's own, installed Antigravity CLI
//! (`plans/antigravity.md`): whether this node can (`GET /api/antigravity`),
//! which conversations do, what such a conversation's runner is started
//! with, and `pirc-node antigravity login|logout|status`, which the user runs
//! in the node's terminal. The adapter itself is `pirc-node antigravity`
//! ([`pirc_agent::antigravity`]).
//!
//! The program has a home folder of its own in the node's private state, and
//! the system keyring stays closed to it. pirc takes no part in the sign-in
//! and never opens the file that holds it.

use std::os::unix::fs::{DirBuilderExt as _, MetadataExt as _, PermissionsExt as _};
use std::path::{Path, PathBuf};
use std::process::{ExitCode, Stdio};
use std::sync::{Mutex, PoisonError};
use std::time::Duration;

use pirc_agent::antigravity as adapter;
use pirc_agent::antigravity::{home as agy_home, launch as agy_launch, project};
use pirc_config::Env;
use pirc_config::env_allowlist::without_secrets;
use pirc_protocol::ReplyLanguage;
use pirc_protocol::antigravity::{NodeState, NodeStatus};
use pirc_protocol::mode::Mode;
use serde_json::json;

use crate::error::{ApiError, ApiResult};
use crate::external::{self, External, write_private};
use crate::router::{Request, Response};
use crate::sandbox::PrepareInput;
use crate::sandbox::antigravity::{AntigravityAccess, settings_folders, unsupported};
use crate::services::Node;
use crate::store::Store as _;

/// Where `agy` is, when it is not on the node's `PATH`.
pub const PROGRAM_PATH_ENV: &str = "PIRC_ANTIGRAVITY_PATH";
/// The status check runs the program twice, each with its own limit.
const PROBE_WAIT: Duration = Duration::from_secs(60);
/// The file of the repository's instructions, under the session's directory.
const INSTRUCTIONS_FILE: &str = "instructions.md";

/// A check of the state holds this alone, a conversation's start beside other
/// starts: the check may renew the sign-in, which a starting program reads.
static CHECK: tokio::sync::RwLock<()> = tokio::sync::RwLock::const_new(());
/// The last answer of a node (by its state directory), given while one of its
/// conversations runs.
static LAST: Mutex<Option<(PathBuf, NodeStatus)>> = Mutex::new(None);

fn invalid(message: impl Into<String>) -> ApiError {
    External::Antigravity.unavailable(message)
}

/// The installed program: the configured path, or `agy` on the node's `PATH`.
fn program(env: &Env) -> Option<PathBuf> {
    external::program(env, PROGRAM_PATH_ENV, "agy")
}

/// `<state>/antigravity/home`, made if needed and private to the node's
/// account. A link in its place is refused.
pub fn home(state_dir: &Path) -> std::io::Result<PathBuf> {
    let parent = state_dir.join("antigravity");
    let home = parent.join("home");
    for dir in [&parent, &home] {
        match std::fs::DirBuilder::new().mode(0o700).create(dir) {
            Err(error) if error.kind() != std::io::ErrorKind::AlreadyExists => return Err(error),
            _ => {}
        }
        if !std::fs::symlink_metadata(dir)?.is_dir() {
            return Err(std::io::Error::other(format!(
                "{} is not a folder",
                dir.display()
            )));
        }
        std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))?;
    }
    home.canonicalize()
}

/// A word of a shell command.
fn quoted(word: &str) -> String {
    let plain = !word.is_empty()
        && word
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "/._-+=:@,".contains(c));
    if plain {
        word.to_owned()
    } else {
        format!("'{}'", word.replace('\'', "'\\''"))
    }
}

/// Folders a terminal of the node's account has on `PATH` anyway.
const USUAL_PATH: [&str; 5] = ["/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"];

/// The `bwrap` the node uses, on Linux: the sign-in command needs it too.
fn bubblewrap(env: &Env) -> Option<PathBuf> {
    cfg!(target_os = "linux")
        .then(|| crate::sandbox::linux::find_bwrap(env))
        .flatten()
}

/// The command that signs in on this node, for a terminal of its account. It
/// names everything the node was started with that the command needs, a
/// `bwrap` that only the node's own `PATH` has among them.
fn sign_in_command(
    env: &Env,
    state_dir: &Path,
    program: &Path,
    bwrap: Option<&Path>,
    executable: &str,
) -> String {
    let mut words = vec![
        "env".to_owned(),
        format!(
            "PIRC_STATE_DIR={}",
            quoted(&state_dir.display().to_string())
        ),
    ];
    let own = bwrap
        .and_then(Path::parent)
        .filter(|dir| !USUAL_PATH.iter().any(|usual| *dir == Path::new(usual)));
    if let Some(dir) = own {
        words.push(format!(
            "PATH={}:\"$PATH\"",
            quoted(&dir.display().to_string())
        ));
    }
    if let Some(config) = env.get("PIRC_CONFIG_DIR").filter(|dir| !dir.is_empty()) {
        words.push(format!(
            "PIRC_CONFIG_DIR={}",
            quoted(&env.resolve(config).display().to_string())
        ));
    }
    words.push(format!(
        "{PROGRAM_PATH_ENV}={}",
        quoted(&program.display().to_string())
    ));
    words.push(quoted(executable));
    words.push("antigravity login".to_owned());
    words.join(" ")
}

fn own_executable() -> String {
    std::env::current_exe().map_or_else(
        |_| "pirc-node".to_owned(),
        |path| path.display().to_string(),
    )
}

/// The account this process runs as.
fn account(env: &Env) -> Option<String> {
    nix::unistd::User::from_uid(nix::unistd::getuid())
        .ok()
        .flatten()
        .map(|user| user.name)
        .or_else(|| env.get("USER").map(str::to_owned))
}

/// A conversation that runs Antigravity: Work only.
pub fn require_work(node: &Node, session_id: &str, mode: &Mode) -> ApiResult<()> {
    External::Antigravity.require_work(node, session_id, mode)
}

/// Whether the session's history records Antigravity as its model.
pub fn runs(private_session_path: &str) -> bool {
    External::of_session(private_session_path) == Some(External::Antigravity)
}

/// Wait for a check of the state to end, and keep others out until the guard
/// is dropped.
pub async fn starting() -> tokio::sync::RwLockReadGuard<'static, ()> {
    CHECK.read().await
}

/// What an Antigravity conversation's runner is started with, beyond an
/// agent's.
pub struct Launch {
    pub access: AntigravityAccess,
    /// Added to the runner's environment.
    pub env: Vec<(String, String)>,
}

/// The settings folder of `root` or a parent that this platform's sandbox
/// cannot cover: a link anywhere; on Linux also one with settings, since a
/// folder that appears there later cannot be covered without making it in
/// the user's project.
fn uncovered(root: &Path, linux: bool) -> Option<PathBuf> {
    if linux {
        return project::found(root);
    }
    settings_folders(root)
        .into_iter()
        .find(|folder| std::fs::symlink_metadata(folder).is_ok_and(|found| found.is_symlink()))
}

/// Prepare what the runner of an Antigravity conversation needs: the
/// repository's instructions, under the session's directory (which its
/// sandbox cannot write), the program's home and what the adapter is told.
pub fn launch(
    node: &Node,
    session_dir: &Path,
    root: &Path,
    language: ReplyLanguage,
) -> ApiResult<Launch> {
    let program =
        program(&node.env).ok_or_else(|| invalid("Antigravity is not installed on this node"))?;
    let root = root
        .canonicalize()
        .map_err(|_| invalid("The working folder is not available"))?;
    if let Some(folder) = uncovered(&root, cfg!(target_os = "linux")) {
        return Err(invalid(project::refusal(&folder)));
    }
    let files = session_dir.join("antigravity");
    let failed = |error: std::io::Error| {
        crate::log::error_event("file_operation_failed", "cannot write Antigravity's files")
            .code(crate::log::io_code(&error))
            .emit();
        ApiError::internal()
    };
    let home = home(&node.config.state_dir).map_err(failed)?;
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&files)
        .map_err(failed)?;
    let text = |path: &Path| path.display().to_string();
    let command = sign_in_command(
        &node.env,
        &node.config.state_dir,
        &program,
        bubblewrap(&node.env).as_deref(),
        &own_executable(),
    );
    let mut env = vec![
        (adapter::PROGRAM_ENV.to_owned(), text(&program)),
        (adapter::HOME_ENV.to_owned(), text(&home)),
        (adapter::SIGN_IN_ENV.to_owned(), command),
        (
            adapter::GRACE_ENV.to_owned(),
            node.config.shutdown_grace_ms.to_string(),
        ),
    ];
    let path = files.join(INSTRUCTIONS_FILE);
    match external::with_language(language, external::instructions(&root, &["AGENTS.md"])) {
        Some(instructions) => {
            write_private(&files, INSTRUCTIONS_FILE, &instructions).map_err(failed)?;
            env.push((adapter::INSTRUCTIONS_ENV.to_owned(), text(&path)));
        }
        None => match std::fs::remove_file(path) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                return Err(failed(error));
            }
            _ => {}
        },
    }
    Ok(Launch {
        access: AntigravityAccess {
            home,
            covered: settings_folders(&root),
            program: Some(program),
        },
        env,
    })
}

/// Ask the program in the sandbox a conversation would get.
async fn probe(node: &Node, user: &str, program: &Path) -> ApiResult<NodeStatus> {
    // A conversation's folder and session directory, empty. They are beside
    // the private folder of the home, which the sandbox closes.
    let (root, session_dir) = external::probe_folders(node, "antigravity-check")?;
    let home = home(&node.config.state_dir).map_err(|error| {
        crate::log::error_event("file_operation_failed", "cannot make Antigravity's home")
            .code(crate::log::io_code(&error))
            .emit();
        ApiError::internal()
    })?;
    let prepared = node
        .sandbox
        .prepare_antigravity(
            PrepareInput {
                own_folder_only: false,
                recovery: None,
                session_id: "antigravity-status".to_owned(),
                workspace_root: root.clone(),
                session_dir,
                inference_socket: None,
                protected_paths: Vec::new(),
                workspace_memory_file: None,
                grants: Vec::new(),
                network_scope: Default::default(),
                command_domains: node.command_domains.of(Some(user)),
            },
            AntigravityAccess {
                home: home.clone(),
                covered: settings_folders(&root),
                program: Some(program.to_owned()),
            },
            vec!["--status".to_owned()],
        )
        .await?;
    let mut env = without_secrets(&node.env, &[]);
    env.insert(
        adapter::PROGRAM_ENV.to_owned(),
        program.display().to_string(),
    );
    env.insert(adapter::HOME_ENV.to_owned(), home.display().to_string());
    let answer = external::run_probe(
        &prepared,
        &root,
        env,
        PROBE_WAIT,
        "antigravity_status_failed",
        "Antigravity",
    )
    .await;
    prepared.terminate_processes();
    prepared.cleanup();
    answer
}

/// Whether a conversation of this node is running or starting Antigravity.
pub(crate) fn busy(node: &Node) -> ApiResult<bool> {
    let open = node.db.lock().active_runs()?;
    Ok(open.iter().any(|(session_id, _)| {
        let session = node.db.lock().get_session(session_id);
        session.is_ok_and(|session| runs(&session.private_session_path))
    }))
}

/// Whether this node can run Antigravity, for `user`. It asks the program,
/// which asks Google about a saved sign-in: only on request, one check at a
/// time, and not beside a conversation that runs it, when the last answer is
/// given instead.
pub async fn status(node: &Node, user: &str) -> ApiResult<NodeStatus> {
    let agent = node.config.agent_args.first().is_some_and(|a| a == "agent");
    if !cfg!(any(target_os = "linux", target_os = "macos")) || !agent {
        return Ok(NodeState::Unsupported.into());
    }
    let Some(program) = program(&node.env) else {
        return Ok(NodeState::NotInstalled.into());
    };
    let _check = CHECK.write().await;
    let last = || LAST.lock().unwrap_or_else(PoisonError::into_inner);
    if busy(node)? {
        return last()
            .as_ref()
            .filter(|(state_dir, _)| *state_dir == node.config.state_dir)
            .map(|(_, status)| status.clone())
            .ok_or_else(|| {
                ApiError::new(
                    409,
                    "antigravity_busy",
                    "Antigravity is working on this node. Check again when it has finished.",
                )
            });
    }
    let mut status = match probe(node, user, &program).await {
        // The sandbox of this node cannot add what a conversation needs.
        Err(error) if error.code == unsupported().code => {
            return Ok(NodeState::Unsupported.into());
        }
        answer => answer?,
    };
    if matches!(
        status.state,
        NodeState::Ready | NodeState::NotSignedIn | NodeState::CouldNotCheck
    ) {
        status.sign_in_command = Some(sign_in_command(
            &node.env,
            &node.config.state_dir,
            &program,
            bubblewrap(&node.env).as_deref(),
            &own_executable(),
        ));
        status.account = account(&node.env);
    }
    *last() = Some((node.config.state_dir.clone(), status.clone()));
    Ok(status)
}

/// `GET /api/antigravity`.
pub(crate) async fn status_route(node: Node, request: Request) -> ApiResult<Response> {
    Ok(Response::json(json!(status(&node, &request.user).await?)))
}

/// The macOS profile of the terminal commands: everything but the keychain.
fn keychain_profile(user_home: &Path) -> String {
    let keychains = user_home.join("Library/Keychains").display().to_string();
    let keychains = keychains.replace('\\', "\\\\").replace('"', "\\\"");
    format!(
        "(version 1)(allow default)\
         (deny file-read* file-write* (subpath \"{keychains}\"))\
         (deny mach-lookup (global-name \"com.apple.SecurityServer\") \
         (global-name \"com.apple.securityd.xpc\"))"
    )
}

/// `program` with `args`, run with the system keyring closed: on Linux no
/// session bus, no `/run/user` and no keyring files; on macOS no keychain.
fn keyring_closed(
    user_home: &Path,
    program: &Path,
    args: &[&str],
) -> Result<std::process::Command, String> {
    let mut command;
    if cfg!(target_os = "linux") {
        command = std::process::Command::new("bwrap");
        command.args(["--die-with-parent", "--dev-bind", "/", "/"]);
        let keyrings = user_home.join(".local/share/keyrings");
        for closed in [Path::new("/run/user"), &keyrings] {
            if closed.is_dir() {
                command.arg("--tmpfs").arg(closed);
            }
        }
        command.arg("--");
    } else if cfg!(target_os = "macos") {
        command = std::process::Command::new("/usr/bin/sandbox-exec");
        command.arg("-p").arg(keychain_profile(user_home));
    } else {
        return Err("Antigravity conversations are not supported on this platform".to_owned());
    }
    command.arg(program).args(args);
    Ok(command)
}

/// What the three terminal commands work with.
struct Terminal {
    home: PathBuf,
    user_home: PathBuf,
    /// The program's environment.
    env: Vec<(String, String)>,
}

/// The node's home for the program, for the account that runs the command.
fn terminal(env: &Env) -> Result<Terminal, String> {
    let state_dir = env.resolve(env.get("PIRC_STATE_DIR").unwrap_or(".state"));
    let owner = std::fs::metadata(&state_dir).map_err(|_| {
        format!(
            "There is no node state in {}. Set PIRC_STATE_DIR to the node's state directory.",
            state_dir.display()
        )
    })?;
    if owner.uid() != nix::unistd::getuid().as_raw() {
        return Err("Run this as the account the node runs as".to_owned());
    }
    let home = home(&state_dir).map_err(|error| format!("The home cannot be used: {error}"))?;
    agy_home::prepare(&home).map_err(|error| format!("The home cannot be prepared: {error}"))?;
    let user_home = env.home();
    // The operator's `env` entries, a proxy's for one.
    let config_dir = env.get("PIRC_CONFIG_DIR").map(str::to_owned);
    let settings = pirc_agent::config::load_global(&|name| {
        if name == "PIRC_CONFIG_DIR" {
            config_dir.clone()
        } else {
            env.get(name).map(str::to_owned)
        }
    })?;
    let inherited = env
        .vars()
        .map(|(name, value)| (name.to_owned(), value.to_owned()));
    Ok(Terminal {
        env: agy_launch::environment(inherited, &settings.env, &home),
        home,
        user_home,
    })
}

fn installed(env: &Env) -> Result<PathBuf, String> {
    program(env).ok_or_else(|| {
        format!(
            "The Antigravity CLI (agy) was not found. Install it, or set {PROGRAM_PATH_ENV} to \
             its absolute path."
        )
    })
}

/// `agy login --no-browser`, on the user's terminal. pirc reads and keeps
/// nothing of the exchange.
fn login(env: &Env) -> Result<ExitCode, String> {
    let program = installed(env)?;
    let terminal = terminal(env)?;
    let status = keyring_closed(&terminal.user_home, &program, &["login", "--no-browser"])?
        .env_clear()
        .envs(terminal.env)
        .current_dir(&terminal.home)
        .status()
        .map_err(|error| format!("The sign-in could not be started: {error}"))?;
    Ok(if status.success() {
        println!("Done. Press \"Check again\" in the app.");
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    })
}

/// Remove the saved sign-in of this node, without opening it.
fn logout(env: &Env) -> Result<ExitCode, String> {
    let terminal = terminal(env)?;
    match std::fs::remove_file(agy_home::sign_in_file(&terminal.home)) {
        Ok(()) => {
            println!("The sign-in was removed from this node. This does not revoke it with Google.")
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            println!("This node has no saved sign-in.");
        }
        Err(error) => return Err(format!("The sign-in could not be removed: {error}")),
    }
    Ok(ExitCode::SUCCESS)
}

/// The state as the app would show it, asked without a sandbox of the node's
/// but with the keyring closed.
fn check(env: &Env) -> Result<ExitCode, String> {
    let program = installed(env)?;
    let terminal = terminal(env)?;
    let executable = std::env::current_exe().map_err(|error| error.to_string())?;
    let mut command = keyring_closed(
        &terminal.user_home,
        &executable,
        &["antigravity", "--status"],
    )?;
    command
        .env_clear()
        .envs(terminal.env)
        .env(adapter::PROGRAM_ENV, &program)
        .env(adapter::HOME_ENV, &terminal.home)
        .stdin(Stdio::null())
        .stderr(Stdio::inherit());
    if let Some(config) = env.get("PIRC_CONFIG_DIR") {
        command.env("PIRC_CONFIG_DIR", config);
    }
    let output = command
        .output()
        .map_err(|error| format!("The check could not be started: {error}"))?;
    let status: NodeStatus = serde_json::from_slice(&output.stdout)
        .map_err(|_| "The state could not be read".to_owned())?;
    let version = status
        .version
        .map(|version| format!(" (agy {version})"))
        .unwrap_or_default();
    let said = match status.state {
        NodeState::Ready => "Signed in and ready",
        NodeState::NotSignedIn => "Not signed in",
        NodeState::NotInstalled => "agy could not be run",
        NodeState::TooOld => "agy is too old; update it",
        _ => "The sign-in could not be checked",
    };
    println!("{said}{version}.");
    Ok(ExitCode::SUCCESS)
}

/// The words `pirc-node antigravity` takes from a user; any other is the
/// adapter's.
pub fn is_command(word: &str) -> bool {
    matches!(word, "login" | "logout" | "status")
}

/// Run `pirc-node antigravity login|logout|status`.
pub fn command(args: &[String]) -> ExitCode {
    let env = Env::from_process();
    let done = match args {
        [word] if word == "login" => login(&env),
        [word] if word == "logout" => logout(&env),
        [word] if word == "status" => check(&env),
        _ => Err("Usage: pirc-node antigravity login|logout|status".to_owned()),
    };
    done.unwrap_or_else(|message| {
        eprintln!("pirc-node: {message}");
        ExitCode::FAILURE
    })
}

#[cfg(test)]
mod tests;
