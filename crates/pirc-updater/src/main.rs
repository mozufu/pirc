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

mod backup;
mod compose;
mod docker;
mod images;
mod journal;
mod serve;
mod target;

const USAGE: &str = "usage:
  pirc-updater compose status
  pirc-updater compose update <version> [--prereleases] [--now] [--settle <seconds>] [--no-backup]
  pirc-updater compose rollback [--settle <seconds>] [--no-backup]
  pirc-updater compose serve [--socket <path>] [--socket-owner <uid>:<gid>] [--settle <seconds>]
  pirc-updater --version
Run it from the install directory (docs/deploy/docker.md).";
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
    let command = match Command::parse(&args) {
        Ok(command) => command,
        Err(problem) => {
            eprintln!("{problem}\n{USAGE}");
            return ExitCode::from(2);
        }
    };
    match run(command) {
        Ok(()) => ExitCode::SUCCESS,
        Err(problem) => {
            eprintln!("error: {problem}");
            ExitCode::FAILURE
        }
    }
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
        if words.next() != Some("compose") {
            return Err("only Compose installs are updated so far".to_owned());
        }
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
            action,
            prereleases: false,
            now: false,
            settle: Duration::from_secs(DEFAULT_SETTLE_SECONDS),
            no_backup: false,
        };
        let updating = matches!(command.action, Action::Update(_));
        while let Some(word) = words.next() {
            match word {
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
fn stand_ins() -> Result<(Option<String>, String), String> {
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
            github_base: github,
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
