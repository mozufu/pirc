//! `pirc-updater`: updates a pirc install to a release it has checked on
//! GitHub itself (M10 step 5d, first part: the Compose install, run by the
//! owner), and serves the coordinator's control socket to the Gateway (step
//! 6a). See docs/deploy/docker.md.

use std::path::PathBuf;
use std::process::ExitCode;
use std::time::Duration;

use pirc_release_fetch::Github;
use pirc_release_info::{Version, github_stand_in};
use pirc_update_plan::socket::DEFAULT_SOCKET;

#[macro_use]
mod logfile;
mod backup;
mod compose;
mod compose_self;
mod cross;
mod docker;
mod images;
mod install_lock;
mod journal;
mod native;
mod participate;
mod serve;
mod space;
mod target;

const USAGE: &str = "usage:
  pirc-updater compose status
  pirc-updater compose update <version> [--prereleases] [--now] [--settle <seconds>] [--no-backup]
  pirc-updater compose rollback [--settle <seconds>] [--no-backup]
  pirc-updater compose serve [--socket <path>] [--socket-owner <uid>:<gid>] [--settle <seconds>]
  pirc-updater install --mode user|system --root <dir> --service gateway|chat|node --name <unit>
      [--state <dir>] [--archive <pirc-v<version>-<target>.tar.gz>]
  pirc-updater uninstall [--system]
  pirc-updater native status [--system]
  pirc-updater native update <version> [--system] [--prereleases] [--now] [--settle <seconds>] [--no-backup]
  pirc-updater native rollback [--system] [--settle <seconds>] [--no-backup]
  pirc-updater native serve --socket <path> [--system] [--socket-owner <uid>:<gid>] [--settle <seconds>]
  pirc-updater native participate [--socket <the node's participant socket>] [--settle <seconds>]
  pirc-updater native update-updater --to <version> [--system]
  pirc-updater native state-job --gateway <dir> --chat <dir>   (system mode: run by pirc-updater-state.service)
  pirc-updater compose update-updater --to <image>@<digest>   (started by the updater itself)
  pirc-updater --version
Run compose commands from the install directory (docs/deploy/docker.md); native installs
are in docs/deploy/upgrades.md.";
const USER_AGENT: &str = "pirc-updater";
/// Where release images come from (P47).
const REGISTRY: &str = "ghcr.io/mozufu";
const DEFAULT_SETTLE_SECONDS: u64 = 30;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().map(String::as_str) == Some("--version") {
        println!("{}", env!("CARGO_PKG_VERSION"));
        return ExitCode::SUCCESS;
    }
    // The command and its action only: further arguments can be paths.
    logfile::record(
        logfile::Level::Info,
        &format!(
            "started: {}",
            args.iter()
                .take(2)
                .take_while(|arg| arg.bytes().all(|b| b.is_ascii_lowercase() || b == b'-'))
                .map(String::as_str)
                .collect::<Vec<_>>()
                .join(" ")
        ),
    );
    match args.first().map(String::as_str) {
        Some("install") => return finish(install(&args[1..])),
        Some("uninstall") => return finish(uninstall(&args[1..])),
        Some("native") if args.get(1).map(String::as_str) == Some("update-updater") => {
            return finish(update_updater(&args[2..]));
        }
        Some("native") if args.get(1).map(String::as_str) == Some("participate") => {
            return finish(participate(&args[2..]));
        }
        Some("native") if args.get(1).map(String::as_str) == Some("state-job") => {
            return finish(state_job(&args[2..]));
        }
        Some("compose") if args.get(1).map(String::as_str) == Some("update-updater") => {
            return finish(compose::update_updater(&args[2..]));
        }
        _ => {}
    }
    let command = match Command::parse(&args) {
        Ok(command) => command,
        Err(problem) => {
            logfile::record(logfile::Level::Error, &problem);
            eprintln!("{problem}\n{USAGE}");
            return ExitCode::from(2);
        }
    };
    finish(run(command))
}

fn finish(result: Result<(), String>) -> ExitCode {
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(problem) => {
            report!(Error, "error: {problem}");
            ExitCode::FAILURE
        }
    }
}

/// The paths `install` and `uninstall` write for this user.
fn install_paths(system: bool) -> Result<native::install::Paths, String> {
    let uid = native::service::Runner::run(&native::service::System, "id", &["-u".to_owned()])?
        .trim()
        .parse()
        .map_err(|_| "`id -u` gave no uid".to_owned())?;
    Ok(native::install::Paths {
        state_dir: native::state_dir(system),
        prefix: PathBuf::from("/"),
        home: std::env::var_os("HOME")
            .map(PathBuf::from)
            .unwrap_or_default(),
        uid,
        launchd: cfg!(target_os = "macos"),
    })
}

fn install(args: &[String]) -> Result<(), String> {
    let request = native::install::Request::parse(args)?;
    let paths = install_paths(request.mode == pirc_update_plan::NativeMode::System)?;
    let next = native::install::install(&request, &paths, &native::service::System)?;
    println!("{next}");
    Ok(())
}

/// `native update-updater --to <version>`: the job that updates the
/// updater, run from the new release's binary; in system mode, the move of
/// the updater link alone (native/selfupdate.rs).
fn update_updater(args: &[String]) -> Result<(), String> {
    let (system, to) = match args {
        [flag, version] if flag == "--to" => (false, version),
        [system, flag, version] | [flag, version, system]
            if flag == "--to" && system == "--system" =>
        {
            (true, version)
        }
        _ => return Err("update-updater takes --to <version> [--system]".to_owned()),
    };
    let state_dir = native::state_dir(system);
    if system {
        // Root only restarts the service; what the updater keeps stays its
        // own account's to read and write.
        if install_paths(true)?.uid == 0 {
            return Err(format!(
                "run this as the {} account, not as root; then, as root, run `{}`",
                native::install::UPDATER_ACCOUNT,
                native::selfupdate::RESTART
            ));
        }
        let registration = native::Registration::read(&state_dir)?;
        let releases = native::releases::Releases::new(&registration.root);
        let next =
            native::selfupdate::move_link(&releases, &state_dir, &native::service::System, to)?;
        println!("{next}");
        return Ok(());
    }
    let registration = native::Registration::read(&state_dir)?;
    let releases = native::releases::Releases::new(&registration.root);
    let socket = native::selfupdate::recorded_socket(&state_dir)?;
    let healthy = || native::selfupdate::answers(&socket);
    let swap = native::selfupdate::Swap {
        releases: &releases,
        manager: &registration.manager,
        runner: &native::service::System,
        state_dir: &state_dir,
        healthy: &healthy,
        within: native::selfupdate::HEALTHY_WITHIN,
        pause: native::PAUSE,
    };
    println!("{}", swap.run(to)?);
    Ok(())
}

/// `native participate`: the updater of a node host takes part in the
/// coordinator's plans through its node's participant socket (step 6a,
/// P48).
fn participate(args: &[String]) -> Result<(), String> {
    let mut socket = None;
    let mut settle = Duration::from_secs(DEFAULT_SETTLE_SECONDS);
    let mut words = args.iter().map(String::as_str);
    while let Some(word) = words.next() {
        match word {
            "--socket" => {
                let path = words.next().ok_or("--socket takes a path")?;
                if !path.starts_with('/') {
                    return Err("--socket takes an absolute path".to_owned());
                }
                socket = Some(PathBuf::from(path));
            }
            "--settle" => {
                let seconds = words
                    .next()
                    .and_then(|seconds| seconds.parse::<u64>().ok())
                    .filter(|seconds| (1..=600).contains(seconds))
                    .ok_or("--settle takes 1 to 600 seconds")?;
                settle = Duration::from_secs(seconds);
            }
            other => return Err(format!("unknown argument `{other}`")),
        }
    }
    let state_dir = native::state_dir(false);
    let registration = native::Registration::read(&state_dir)?;
    if registration.mode == pirc_update_plan::NativeMode::System {
        return Err(
            "a node host in system mode is updated by hand: its participant is not \
                    supported yet (same-user mode only)"
                .to_owned(),
        );
    }
    // The backup needs the node's state, whichever socket it is reached by.
    registration.node_host()?;
    let socket = match socket {
        Some(socket) => socket,
        None => participate::default_socket(&registration)?,
    };
    let (github, _) = stand_ins()?;
    let mut setup = participate::Setup::new(state_dir, github.clone(), settle);
    // For tests on this host only, with the GitHub stand-in: the rounds'
    // pace, `idle,active,reply` in milliseconds.
    if let Some(pace) = std::env::var("PIRC_UPDATER_PARTICIPANT_POLL_MILLIS")
        .ok()
        .filter(|text| !text.trim().is_empty())
    {
        if github.is_none() {
            return Err(
                "PIRC_UPDATER_PARTICIPANT_POLL_MILLIS may only be set together with \
                        PIRC_UPDATES_GITHUB_BASE (tests)"
                    .to_owned(),
            );
        }
        let millis: Vec<u64> = pace
            .split(',')
            .map(|part| part.trim().parse())
            .collect::<Result<_, _>>()
            .map_err(|_| "PIRC_UPDATER_PARTICIPANT_POLL_MILLIS takes whole numbers".to_owned())?;
        let [idle, active, reply, health] = millis[..] else {
            return Err(
                "PIRC_UPDATER_PARTICIPANT_POLL_MILLIS takes idle,active,reply,health".to_owned(),
            );
        };
        setup.idle_poll = Duration::from_millis(idle);
        setup.active_poll = Duration::from_millis(active);
        setup.reply_wait = Duration::from_millis(reply);
        setup.catch_up_health = Duration::from_millis(health);
        setup.pause = Duration::from_millis(100);
    }
    participate::run(participate::Participant::new(setup), &socket)
}

/// `native state-job --gateway <dir> --chat <dir>`: the backup or restore the
/// updater asked for in system mode, run as the account that owns the state
/// (native/statejob.rs).
fn state_job(args: &[String]) -> Result<(), String> {
    let [gateway_flag, gateway, chat_flag, chat] = args else {
        return Err("state-job takes --gateway <dir> --chat <dir>".to_owned());
    };
    if gateway_flag != "--gateway" || chat_flag != "--chat" {
        return Err("state-job takes --gateway <dir> --chat <dir>".to_owned());
    }
    native::statejob::run(
        &native::statejob::Handoff::default(),
        std::path::Path::new(gateway),
        std::path::Path::new(chat),
    )
}

fn uninstall(args: &[String]) -> Result<(), String> {
    let system = match args {
        [] => false,
        [flag] if flag == "--system" => true,
        _ => return Err("uninstall takes only --system".to_owned()),
    };
    println!("{}", native::install::uninstall(&install_paths(system)?)?);
    Ok(())
}

enum Action {
    Status,
    Update(Version),
    Rollback,
    /// The control socket for the Gateway (6a).
    Serve {
        socket: PathBuf,
        owner: Option<(u32, u32)>,
    },
}

struct Command {
    /// `None`: Compose; else a native install, in system mode or not.
    native: Option<bool>,
    action: Action,
    prereleases: bool,
    now: bool,
    settle: Duration,
    /// `--no-backup`: neither back up nor restore state (the way back when
    /// a backup cannot be taken or restored), also for an unfinished plan
    /// the run finds and rolls back first.
    no_backup: bool,
}

impl Command {
    fn parse(args: &[String]) -> Result<Self, String> {
        let mut words = args.iter().map(String::as_str);
        let native = match words.next() {
            Some("compose") => None,
            Some("native") => Some(false),
            _ => return Err("no command".to_owned()),
        };
        let action = match words.next() {
            Some("status") => Action::Status,
            Some("rollback") => Action::Rollback,
            Some("serve") => Action::Serve {
                socket: PathBuf::from(DEFAULT_SOCKET),
                owner: None,
            },
            Some("update") => {
                let version = words.next().ok_or("update needs a version")?;
                let version = version.strip_prefix('v').unwrap_or(version);
                Action::Update(
                    Version::parse(version).map_err(|_| format!("`{version}` is not a version"))?,
                )
            }
            _ => return Err("no command".to_owned()),
        };
        let mut command = Self {
            native,
            action,
            prereleases: false,
            now: false,
            settle: Duration::from_secs(DEFAULT_SETTLE_SECONDS),
            no_backup: false,
        };
        let updating = matches!(command.action, Action::Update(_));
        while let Some(word) = words.next() {
            match word {
                "--system" if command.native.is_some() => command.native = Some(true),
                "--prereleases" if updating => command.prereleases = true,
                "--now" if updating => command.now = true,
                "--no-backup" if matches!(command.action, Action::Update(_) | Action::Rollback) => {
                    command.no_backup = true;
                }
                "--socket" => match &mut command.action {
                    Action::Serve { socket, .. } => {
                        let path = words.next().ok_or("--socket takes a path")?;
                        if !path.starts_with('/') {
                            return Err("--socket takes an absolute path".to_owned());
                        }
                        *socket = PathBuf::from(path);
                    }
                    _ => return Err("--socket is for serve".to_owned()),
                },
                "--socket-owner" => match &mut command.action {
                    Action::Serve { owner, .. } => {
                        let ids = words
                            .next()
                            .and_then(|ids| ids.split_once(':'))
                            .and_then(|(uid, gid)| Some((uid.parse().ok()?, gid.parse().ok()?)))
                            .ok_or("--socket-owner takes <uid>:<gid>")?;
                        *owner = Some(ids);
                    }
                    _ => return Err("--socket-owner is for serve".to_owned()),
                },
                "--settle" if !matches!(command.action, Action::Status) => {
                    let seconds = words
                        .next()
                        .and_then(|seconds| seconds.parse::<u64>().ok())
                        .filter(|seconds| (1..=600).contains(seconds))
                        .ok_or("--settle takes 1 to 600 seconds")?;
                    command.settle = Duration::from_secs(seconds);
                }
                other => return Err(format!("unknown argument `{other}`")),
            }
        }
        Ok(command)
    }
}

/// A local stand-in for GitHub and for the registry, for tests on this
/// host only: `PIRC_UPDATES_GITHUB_BASE` as for the Gateway, and
/// `PIRC_UPDATER_REGISTRY` (`127.0.0.1:<port>` or `localhost:<port>`), which
/// is refused unless GitHub is a stand-in too.
pub(crate) fn stand_ins() -> Result<(Option<String>, String), String> {
    let read = |name: &str| {
        std::env::var(name)
            .ok()
            .map(|value| value.trim().to_owned())
            .filter(|value| !value.is_empty())
    };
    let github = match read("PIRC_UPDATES_GITHUB_BASE") {
        None => None,
        Some(value) => Some(github_stand_in(&value).ok_or(
            "PIRC_UPDATES_GITHUB_BASE may only name a local test server: \
             http://127.0.0.1:<port> or http://[::1]:<port>",
        )?),
    };
    let registry = match read("PIRC_UPDATER_REGISTRY") {
        None => REGISTRY.to_owned(),
        Some(value) => {
            let port = value
                .strip_prefix("127.0.0.1:")
                .or_else(|| value.strip_prefix("localhost:"));
            let local = port.is_some_and(|port| port.parse::<u16>().is_ok_and(|port| port > 0));
            if !local || github.is_none() {
                return Err("PIRC_UPDATER_REGISTRY may only name a local test registry \
                     (127.0.0.1:<port> or localhost:<port>), together with \
                     PIRC_UPDATES_GITHUB_BASE"
                    .to_owned());
            }
            value
        }
    };
    Ok((github, registry))
}

fn run(command: Command) -> Result<(), String> {
    if let Some(system) = command.native {
        let state_dir = native::state_dir(system);
        let options = native::Options {
            allow_prereleases: command.prereleases,
            inside_waiting_period: command.now,
            settle: command.settle,
            backup: !command.no_backup,
        };
        return match command.action {
            Action::Status => native::status(&state_dir),
            Action::Rollback => native::rollback(&state_dir, &options),
            Action::Update(version) => tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .map_err(|error| format!("cannot start: {error}"))?
                .block_on(native::update(&state_dir, &version, &options)),
            Action::Serve { socket, owner } => {
                if socket.as_path() == std::path::Path::new(DEFAULT_SOCKET) {
                    return Err("native serve needs --socket <path>".to_owned());
                }
                let (github, registry) = stand_ins()?;
                serve::serve(serve::ServeOptions {
                    socket,
                    owner,
                    compose: compose::Options {
                        allow_prereleases: false,
                        inside_waiting_period: false,
                        settle: command.settle,
                        registry,
                        backup: true,
                    },
                    limits: cross::Limits::from_env(github.is_some())?,
                    github_base: github,
                    native: Some(state_dir),
                    group_socket: system,
                })
            }
        };
    }
    let (github, registry) = stand_ins()?;
    let options = compose::Options {
        allow_prereleases: command.prereleases,
        inside_waiting_period: command.now,
        settle: command.settle,
        registry,
        backup: !command.no_backup,
    };
    match command.action {
        Action::Status => compose::status(&options),
        Action::Rollback => compose::rollback(&options),
        Action::Serve { socket, owner } => serve::serve(serve::ServeOptions {
            socket,
            owner,
            compose: options,
            limits: cross::Limits::from_env(github.is_some())?,
            github_base: github,
            native: None,
            group_socket: false,
        }),
        Action::Update(version) => {
            let runtime = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .map_err(|error| format!("cannot start: {error}"))?;
            let github = Github::new(github, USER_AGENT, |builder| builder);
            runtime.block_on(compose::update(&github, &version, &options))
        }
    }
}
