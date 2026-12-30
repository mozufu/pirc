//! Updating the updater of a native install (plans/updates.md, 6a). It is
//! never part of a plan: after a plan is done, the services run the new
//! release from `<root>/current` while the updater still runs from
//! `<root>/updater`. Then the updater starts a job, outside its own service,
//! that runs the **new** binary: it reads the registration and the journal
//! (an updater must read the previous release's formats), points `updater`
//! at the new release, restarts the updater and waits up to
//! [`HEALTHY_WITHIN`] for it to answer `status` on its socket. If it does
//! not, the job points `updater` back and restarts the previous one.
//!
//! Same-user mode starts the job by itself. In system mode the polkit rule
//! lets the updater restart only the pirc services (the owner's choice), so
//! the updater moves the link itself ([`move_link`]) and the administrator
//! only restarts the service. The release it left stays unpacked, and
//! `native update-updater --system --to <it>`, run as the updater's account,
//! points the link back.

use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use pirc_update_plan::NativeMode;
use pirc_update_plan::socket::{MAX_LINE_BYTES, Op, PROTOCOL, Request};

use super::install::{UPDATER_ACCOUNT, UPDATER_LABEL, UPDATER_UNIT};
use super::releases::{Releases, UPDATER};
use super::service::{Manager, Runner};
use super::{Registration, write_private};
use crate::journal::Journal;

/// The new updater must answer on its socket this soon after its restart.
pub const HEALTHY_WITHIN: Duration = Duration::from_secs(60);
/// Where `native serve` records the socket it listens on, for the job.
pub const SOCKET_FILE: &str = "updater-socket";
/// The last version the updater tried to update itself to, and how it went,
/// so a failed try is not repeated after every restart.
pub const ATTEMPT_FILE: &str = "updater-attempt";

/// The updater's own service: its systemd unit or its launchd label.
pub fn own_service(manager: &Manager) -> &'static str {
    match manager {
        Manager::Launchd { .. } => UPDATER_LABEL,
        _ => UPDATER_UNIT,
    }
}

/// Makes `<root>/updater` name the release `current` names, when it names
/// none (a new install).
pub fn ensure_link(releases: &Releases) -> Result<(), String> {
    if releases.named(UPDATER).is_ok() {
        return Ok(());
    }
    releases.point(UPDATER, &releases.current()?)
}

/// The version the updater should update itself to: the release the
/// services run, when the updater runs another one, no plan is under way
/// and that version was not tried already.
pub fn due(releases: &Releases, journal: &Journal, state_dir: &Path) -> Option<String> {
    let current = releases.current().ok()?;
    let running = releases.named(UPDATER).ok()?;
    if current == running || journal.active().ok()?.is_some() {
        return None;
    }
    let tried = std::fs::read_to_string(state_dir.join(ATTEMPT_FILE)).unwrap_or_default();
    if tried.lines().next() == Some(current.as_str()) {
        return None;
    }
    Some(current)
}

/// What the administrator does, as root, after [`move_link`].
pub const RESTART: &str = "systemctl restart pirc-updater.service";

/// The release the updater left the last time its link was moved in system
/// mode: pruning keeps it.
pub fn previous(state_dir: &Path) -> Option<String> {
    let text = std::fs::read_to_string(state_dir.join(ATTEMPT_FILE)).ok()?;
    text.lines().nth(2).map(str::to_owned)
}

/// System mode: points `updater` at `to` under the install lock, as the
/// updater's own account, and returns what to do next. The service is not
/// restarted here. Moving it back from the release the services run is
/// recorded so that it is not moved forward again.
pub fn move_link(
    releases: &Releases,
    state_dir: &Path,
    runner: &dyn Runner,
    to: &str,
) -> Result<String, String> {
    let lock = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(state_dir.join(super::LOCK))
        .map_err(|error| format!("cannot open {}: {error}", super::LOCK))?;
    if !crate::install_lock::take(&lock) {
        return Err("another pirc-updater is working on this install".to_owned());
    }
    // The new binary must read what the previous one wrote.
    Registration::read(state_dir)?;
    let journal = Journal::open(state_dir)?;
    if journal.active()?.is_some() {
        return Err("a plan is under way: the updater updates itself after it".to_owned());
    }
    journal.last()?;
    let from = releases.named(UPDATER)?;
    if from == to {
        return Ok(format!("the updater link already names {to}"));
    }
    if !releases.has(to) {
        return Err(format!("{to} is not unpacked"));
    }
    let current = releases.current()?;
    let (not_again, outcome) = if to == current {
        (to, "awaiting restart")
    } else {
        (current.as_str(), "put back")
    };
    let record = |outcome: &str| {
        write_private(
            &state_dir.join(ATTEMPT_FILE),
            &format!("{not_again}\n{outcome}\n{from}\n"),
        )
    };
    let binary = releases.path(to).join("bin/pirc-updater");
    if let Err(error) = runner.run(&binary.display().to_string(), &["--version".to_owned()]) {
        record("does not run")?;
        return Err(format!(
            "the updater of {to} does not run on this host, so the link stays at {from}: {error}"
        ));
    }
    record(outcome)?;
    releases.point(UPDATER, to)?;
    let back = releases.path(to).join("bin/pirc-updater");
    Ok(format!(
        "the updater link now names {to}. As root, run `{RESTART}`. To go back to {from}, run \
         `{} native update-updater --system --to {from}` as the {UPDATER_ACCOUNT} account, then \
         restart the service again",
        back.display()
    ))
}

/// Asks the updater on `socket` for its status: it answers in our protocol.
pub fn answers(socket: &Path) -> bool {
    let ask = || -> Option<bool> {
        let mut stream = UnixStream::connect(socket).ok()?;
        stream.set_read_timeout(Some(Duration::from_secs(5))).ok()?;
        let mut line = serde_json::to_string(&Request::new(Op::Status {})).ok()?;
        line.push('\n');
        stream.write_all(line.as_bytes()).ok()?;
        let mut answer = String::new();
        BufReader::new(std::io::Read::take(stream, MAX_LINE_BYTES as u64 + 1))
            .read_line(&mut answer)
            .ok()?;
        let value: serde_json::Value = serde_json::from_str(&answer).ok()?;
        Some(
            value.get("protocol").and_then(serde_json::Value::as_u64) == Some(u64::from(PROTOCOL))
                && value.get("status").is_some(),
        )
    };
    ask().unwrap_or(false)
}

/// The job: points `updater` at `to`, restarts the updater and keeps the
/// new one only if `healthy` says so within `within`.
pub struct Swap<'a> {
    pub releases: &'a Releases,
    pub manager: &'a Manager,
    pub runner: &'a dyn Runner,
    pub state_dir: &'a Path,
    pub healthy: &'a dyn Fn() -> bool,
    pub within: Duration,
    pub pause: Duration,
}

impl Swap<'_> {
    pub fn run(&self, to: &str) -> Result<String, String> {
        // The new binary must read what the previous one wrote.
        Registration::read(self.state_dir)?;
        let journal = Journal::open(self.state_dir)?;
        if journal.active()?.is_some() {
            return Err("a plan is under way: the updater updates itself after it".to_owned());
        }
        journal.last()?;
        let previous = self.releases.named(UPDATER)?;
        if previous == to {
            return Ok(format!("the updater already runs {to}"));
        }
        if !self.releases.has(to) {
            return Err(format!("{to} is not unpacked"));
        }
        let record = |outcome: &str| {
            write_private(
                &self.state_dir.join(ATTEMPT_FILE),
                &format!("{to}\n{outcome}\n"),
            )
        };
        record("trying")?;
        let service = own_service(self.manager);
        self.releases.point(UPDATER, to)?;
        if self.restarted_and_healthy(service) {
            record("done")?;
            return Ok(format!("the updater now runs {to}"));
        }
        self.releases.point(UPDATER, &previous)?;
        let back = self.restarted_and_healthy(service);
        record("rolled back")?;
        Err(format!(
            "the updater of {to} did not answer within {} s; {}",
            self.within.as_secs(),
            if back {
                format!("the updater of {previous} runs again")
            } else {
                format!(
                    "the updater of {previous} does not answer either: restart {service} by hand"
                )
            }
        ))
    }

    fn restarted_and_healthy(&self, service: &str) -> bool {
        if self.manager.restart(self.runner, service).is_err() {
            return false;
        }
        let started = Instant::now();
        loop {
            if (self.healthy)() {
                return true;
            }
            if started.elapsed() >= self.within {
                return false;
            }
            std::thread::sleep(self.pause);
        }
    }
}

/// How the updater starts the job outside its own service, so restarting
/// the service does not end the job: a transient systemd unit, or (launchd)
/// a process in its own group, which the LaunchAgent leaves running.
pub fn job_command(registration: &Registration, to: &str) -> Result<(String, Vec<String>), String> {
    let binary = Releases::new(&registration.root)
        .path(to)
        .join("bin/pirc-updater");
    let binary = binary.display().to_string();
    let job = vec![
        "native".to_owned(),
        "update-updater".to_owned(),
        "--to".to_owned(),
        to.to_owned(),
    ];
    match (registration.mode, &registration.manager) {
        (NativeMode::System, _) => Err("system mode moves the updater link itself".to_owned()),
        (NativeMode::User, Manager::Launchd { .. }) => Ok((binary, job)),
        (NativeMode::User, _) => {
            let mut words = vec![
                "--user".to_owned(),
                "--collect".to_owned(),
                "--unit=pirc-updater-swap".to_owned(),
                binary,
            ];
            words.extend(job);
            Ok(("systemd-run".to_owned(), words))
        }
    }
}

/// Starts the job (same-user mode). launchd: in its own process group, so
/// stopping the LaunchAgent (`AbandonProcessGroup`) leaves it running.
pub fn start_job(registration: &Registration, to: &str) -> Result<(), String> {
    let (program, args) = job_command(registration, to)?;
    let mut command = std::process::Command::new(&program);
    command
        .args(&args)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null());
    if matches!(registration.manager, Manager::Launchd { .. }) {
        use std::os::unix::process::CommandExt;
        command.process_group(0);
        command.spawn().map(drop)
    } else {
        command.status().and_then(|status| match status.success() {
            true => Ok(()),
            false => Err(std::io::Error::other(format!(
                "{program} ended with {status}"
            ))),
        })
    }
    .map_err(|error| format!("cannot start the updater's own update: {error}"))
}

/// The socket `native serve` recorded.
pub fn recorded_socket(state_dir: &Path) -> Result<PathBuf, String> {
    let text = std::fs::read_to_string(state_dir.join(SOCKET_FILE))
        .map_err(|error| format!("the updater recorded no socket: {error}"))?;
    Ok(PathBuf::from(text.trim()))
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;
    use std::fs;

    use super::super::service::testing::Fake;
    use super::super::tests::{fixture, fixture_in};
    use super::*;

    #[test]
    fn the_updater_moves_to_the_services_release_and_back_when_it_does_not_answer() {
        let f = fixture();
        let releases = Releases::new(&f.root);
        ensure_link(&releases).unwrap();
        assert_eq!(releases.named(UPDATER).unwrap(), "0.11.0");
        let journal = Journal::open(&f.state).unwrap();
        assert_eq!(due(&releases, &journal, &f.state), None);
        releases.switch("0.11.1").unwrap();
        assert_eq!(
            due(&releases, &journal, &f.state).as_deref(),
            Some("0.11.1")
        );

        // The new updater never answers: the previous one comes back.
        let fake = Fake::default();
        let healthy = || releases.named(UPDATER).unwrap() == "0.11.0";
        let swap = Swap {
            releases: &releases,
            manager: &Manager::SystemdUser,
            runner: &fake,
            state_dir: &f.state,
            healthy: &healthy,
            within: Duration::ZERO,
            pause: Duration::ZERO,
        };
        let error = swap.run("0.11.1").unwrap_err();
        assert!(
            error.contains("the updater of 0.11.0 runs again"),
            "{error}"
        );
        assert_eq!(releases.named(UPDATER).unwrap(), "0.11.0");
        assert_eq!(
            *fake.commands.borrow(),
            [
                "systemctl --user restart pirc-updater.service",
                "systemctl --user restart pirc-updater.service",
            ]
        );
        // Not tried again after a restart.
        assert_eq!(due(&releases, &journal, &f.state), None);
        assert!(
            fs::read_to_string(f.state.join(ATTEMPT_FILE))
                .unwrap()
                .contains("rolled back")
        );

        // Once it answers, the updater stays on the new release; the
        // services' release is untouched either way.
        fs::remove_file(f.state.join(ATTEMPT_FILE)).unwrap();
        let tries = Cell::new(0);
        let healthy = || {
            tries.set(tries.get() + 1);
            tries.get() > 2
        };
        let swap = Swap {
            healthy: &healthy,
            within: Duration::from_secs(5),
            ..swap
        };
        assert_eq!(swap.run("0.11.1").unwrap(), "the updater now runs 0.11.1");
        assert_eq!(releases.named(UPDATER).unwrap(), "0.11.1");
        assert_eq!(releases.current().unwrap(), "0.11.1");
        assert_eq!(due(&releases, &journal, &f.state), None);
    }

    #[test]
    fn the_job_runs_outside_the_updater_s_service() {
        let f = fixture();
        let registration = Registration::read(&f.state).unwrap();
        let (program, args) = job_command(&registration, "0.11.1").unwrap();
        assert_eq!(program, "systemd-run");
        assert_eq!(
            args[..3],
            ["--user", "--collect", "--unit=pirc-updater-swap"]
        );
        assert!(args[3].ends_with("releases/0.11.1/bin/pirc-updater"));
        assert_eq!(args[4..], ["native", "update-updater", "--to", "0.11.1"]);
        let system = Registration {
            mode: NativeMode::System,
            manager: Manager::SystemdSystem,
            ..registration
        };
        assert!(job_command(&system, "0.11.1").is_err());
    }

    #[test]
    fn system_mode_moves_the_link_and_leaves_the_restart_to_the_administrator() {
        let f = fixture_in(NativeMode::System);
        let releases = Releases::new(&f.root);
        ensure_link(&releases).unwrap();
        releases.switch("0.11.1").unwrap();
        let fake = Fake::default();

        // Not while another updater works on the install.
        let held = fs::File::create(f.state.join(crate::native::LOCK)).unwrap();
        held.lock().unwrap();
        assert!(move_link(&releases, &f.state, &fake, "0.11.1").is_err());
        assert_eq!(releases.named(UPDATER).unwrap(), "0.11.0");
        held.unlock().unwrap();

        let next = move_link(&releases, &f.state, &fake, "0.11.1").unwrap();
        assert!(
            next.contains(&format!("As root, run `{RESTART}`")),
            "{next}"
        );
        assert!(
            next.contains("--system --to 0.11.0` as the pirc-updater"),
            "{next}"
        );
        assert_eq!(releases.named(UPDATER).unwrap(), "0.11.1");
        // Nothing but the check that the new binary runs: no restart.
        let commands = fake.commands.borrow().clone();
        assert_eq!(commands.len(), 1, "{commands:?}");
        assert!(commands[0].ends_with("releases/0.11.1/bin/pirc-updater --version"));
        assert_eq!(previous(&f.state).as_deref(), Some("0.11.0"));
        let journal = Journal::open(&f.state).unwrap();
        assert_eq!(due(&releases, &journal, &f.state), None);

        // Put back: not moved forward again by the updater itself.
        move_link(&releases, &f.state, &fake, "0.11.0").unwrap();
        assert_eq!(releases.named(UPDATER).unwrap(), "0.11.0");
        assert_eq!(due(&releases, &journal, &f.state), None);
    }

    #[test]
    fn an_updater_that_does_not_run_is_not_linked() {
        let f = fixture_in(NativeMode::System);
        let releases = Releases::new(&f.root);
        ensure_link(&releases).unwrap();
        releases.switch("0.11.1").unwrap();
        let fake = Fake::default();
        fake.answer(Err("exec format error"));
        assert!(move_link(&releases, &f.state, &fake, "0.11.1").is_err());
        assert_eq!(releases.named(UPDATER).unwrap(), "0.11.0");
    }

    #[test]
    fn a_socket_with_no_updater_does_not_answer() {
        let dir = tempfile::tempdir().unwrap();
        assert!(!answers(&dir.path().join("none.sock")));
    }
}
