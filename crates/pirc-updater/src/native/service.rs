//! Starting, stopping and watching the services of a native install
//! through their service manager: systemd (user units in same-user mode,
//! system units in system mode, where a polkit rule lets the `pirc-updater`
//! account do only this) or launchd (LaunchAgents, same-user mode only).
//! Commands run through [`Runner`], so tests check the exact commands
//! without a service manager.

use std::process::Command;
use std::time::{Duration, Instant};

/// Runs a program and returns its standard output.
pub trait Runner {
    fn run(&self, program: &str, args: &[String]) -> Result<String, String>;
}

/// The real commands.
pub struct System;

impl Runner for System {
    fn run(&self, program: &str, args: &[String]) -> Result<String, String> {
        let output = Command::new(program)
            .args(args)
            .output()
            .map_err(|error| format!("cannot run {program}: {error}"))?;
        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(format!(
                "{program} {} failed: {}",
                args.join(" "),
                stderr.trim()
            ));
        }
        Ok(String::from_utf8_lossy(&output.stdout).into_owned())
    }
}

/// The service manager of an install.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Manager {
    /// `systemctl --user`.
    SystemdUser,
    /// `systemctl`, as the `pirc-updater` account under the polkit rule.
    SystemdSystem,
    /// `launchctl` in the user's GUI domain; `agents` is the LaunchAgents
    /// directory with each label's plist.
    Launchd { uid: u32, agents: String },
}

/// What the manager says about a service.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Running {
    pub active: bool,
    /// The process now running it, if any.
    pub pid: Option<u32>,
}

impl Manager {
    pub fn name(&self) -> &'static str {
        match self {
            Self::SystemdUser => "systemd-user",
            Self::SystemdSystem => "systemd",
            Self::Launchd { .. } => "launchd",
        }
    }

    fn systemctl(&self, words: &[&str]) -> (String, Vec<String>) {
        let mut args = Vec::new();
        if *self == Self::SystemdUser {
            args.push("--user".to_owned());
        }
        args.extend(words.iter().map(|word| (*word).to_owned()));
        ("systemctl".to_owned(), args)
    }

    fn target(uid: u32, label: &str) -> String {
        format!("gui/{uid}/{label}")
    }

    /// Restarts `service`: it starts from the release `current` names now.
    pub fn restart(&self, runner: &dyn Runner, service: &str) -> Result<(), String> {
        let (program, args) = match self {
            Self::Launchd { uid, .. } => (
                "launchctl".to_owned(),
                vec![
                    "kickstart".to_owned(),
                    "-k".to_owned(),
                    Self::target(*uid, service),
                ],
            ),
            _ => self.systemctl(&["restart", service]),
        };
        runner.run(&program, &args).map(|_| ())
    }

    /// Stops `service`, so its state can be restored.
    pub fn stop(&self, runner: &dyn Runner, service: &str) -> Result<(), String> {
        let (program, args) = match self {
            // A LaunchAgent that keeps alive comes back after a kill, so it
            // is unloaded; `start` loads it again.
            Self::Launchd { uid, .. } => (
                "launchctl".to_owned(),
                vec!["bootout".to_owned(), Self::target(*uid, service)],
            ),
            _ => self.systemctl(&["stop", service]),
        };
        match runner.run(&program, &args) {
            Ok(_) => Ok(()),
            // Not loaded: it is stopped already.
            Err(problem)
                if matches!(self, Self::Launchd { .. })
                    && (problem.contains("No such process")
                        || problem.contains("Could not find service")) =>
            {
                Ok(())
            }
            Err(problem) => Err(problem),
        }
    }

    /// Starts `service` after [`Manager::stop`].
    pub fn start(&self, runner: &dyn Runner, service: &str) -> Result<(), String> {
        let (program, args) = match self {
            Self::Launchd { uid, agents } => {
                runner.run(
                    "launchctl",
                    &[
                        "bootstrap".to_owned(),
                        format!("gui/{uid}"),
                        format!("{agents}/{service}.plist"),
                    ],
                )?;
                // An agent loaded by a process that is not in the user's own
                // session (the updater is a LaunchAgent itself) is left
                // pending by launchd; kickstarting it starts it now, and does
                // nothing to one that is already running.
                (
                    "launchctl".to_owned(),
                    vec!["kickstart".to_owned(), Self::target(*uid, service)],
                )
            }
            _ => self.systemctl(&["start", service]),
        };
        runner.run(&program, &args).map(|_| ())
    }

    pub fn running(&self, runner: &dyn Runner, service: &str) -> Result<Running, String> {
        match self {
            Self::Launchd { uid, .. } => {
                let text = runner.run(
                    "launchctl",
                    &["print".to_owned(), Self::target(*uid, service)],
                )?;
                // `launchctl print` writes `key = value` lines; the first
                // `state` and `pid` are the job's own.
                let value = |key: &str| {
                    text.lines().find_map(|line| {
                        let (name, value) = line.trim().split_once(" = ")?;
                        (name == key).then(|| value.trim().to_owned())
                    })
                };
                // launchd reports `xpcproxy` for the moment between starting a
                // process and its exec of the program: the same process, running.
                Ok(Running {
                    active: matches!(value("state").as_deref(), Some("running" | "xpcproxy")),
                    pid: value("pid").and_then(|pid| pid.parse().ok()),
                })
            }
            _ => {
                let (program, args) =
                    self.systemctl(&["show", service, "--property=ActiveState,MainPID"]);
                let text = runner.run(&program, &args)?;
                let value = |key: &str| {
                    text.lines()
                        .find_map(|line| line.strip_prefix(key)?.strip_prefix('='))
                        .map(str::to_owned)
                };
                Ok(Running {
                    active: value("ActiveState").as_deref() == Some("active"),
                    pid: value("MainPID")
                        .and_then(|pid| pid.parse().ok())
                        .filter(|pid| *pid != 0),
                })
            }
        }
    }

    /// Restarts `service` and waits `settle`: it must keep running in one
    /// process all that time.
    pub fn restart_and_settle(
        &self,
        runner: &dyn Runner,
        service: &str,
        settle: Duration,
        pause: Duration,
    ) -> Result<(), String> {
        self.restart(runner, service)?;
        self.settle(runner, service, settle, pause)
    }

    /// Waits `settle`, looking every `pause`: the service must be running,
    /// and in the same process.
    pub fn settle(
        &self,
        runner: &dyn Runner,
        service: &str,
        settle: Duration,
        pause: Duration,
    ) -> Result<(), String> {
        let start = Instant::now();
        let mut first: Option<u32> = None;
        loop {
            let running = self.running(runner, service)?;
            let problem = match (running.active, running.pid, first) {
                (false, ..) | (true, None, _) => Some("is not running"),
                (true, Some(pid), Some(seen)) if pid != seen => Some("restarted"),
                _ => None,
            };
            if let Some(problem) = problem {
                return Err(format!("{service} {problem} ({})", self.logs_hint(service)));
            }
            first = running.pid;
            if start.elapsed() >= settle {
                return Ok(());
            }
            std::thread::sleep(pause);
        }
    }

    fn logs_hint(&self, service: &str) -> String {
        match self {
            Self::SystemdUser => format!("see journalctl --user -u {service}"),
            Self::SystemdSystem => format!("see journalctl -u {service}"),
            Self::Launchd { .. } => format!("see the log the LaunchAgent {service} writes"),
        }
    }
}

#[cfg(test)]
pub mod testing {
    use std::cell::RefCell;
    use std::collections::VecDeque;

    use super::Runner;

    /// Records each command and answers from a script; an empty script
    /// answers with empty output.
    #[derive(Default)]
    pub struct Fake {
        pub commands: RefCell<Vec<String>>,
        pub answers: RefCell<VecDeque<Result<String, String>>>,
    }

    impl Fake {
        pub fn answer(&self, answer: Result<&str, &str>) {
            self.answers
                .borrow_mut()
                .push_back(answer.map(str::to_owned).map_err(str::to_owned));
        }
    }

    impl Runner for Fake {
        fn run(&self, program: &str, args: &[String]) -> Result<String, String> {
            self.commands
                .borrow_mut()
                .push(format!("{program} {}", args.join(" ")));
            self.answers
                .borrow_mut()
                .pop_front()
                .unwrap_or_else(|| Ok(String::new()))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::testing::Fake;
    use super::*;

    const NONE: Duration = Duration::ZERO;

    #[test]
    fn systemd_commands() {
        let fake = Fake::default();
        let user = Manager::SystemdUser;
        user.restart(&fake, "pirc-gateway.service").unwrap();
        user.stop(&fake, "pirc-gateway.service").unwrap();
        user.start(&fake, "pirc-gateway.service").unwrap();
        Manager::SystemdSystem
            .restart(&fake, "pirc-gateway.service")
            .unwrap();
        assert_eq!(
            *fake.commands.borrow(),
            [
                "systemctl --user restart pirc-gateway.service",
                "systemctl --user stop pirc-gateway.service",
                "systemctl --user start pirc-gateway.service",
                "systemctl restart pirc-gateway.service",
            ]
        );
    }

    #[test]
    fn launchd_commands() {
        let fake = Fake::default();
        let agents = Manager::Launchd {
            uid: 501,
            agents: "/Users/pirc/Library/LaunchAgents".to_owned(),
        };
        agents.restart(&fake, "dev.pirc.gateway").unwrap();
        fake.answer(Err("Boot-out failed: 3: No such process"));
        agents.stop(&fake, "dev.pirc.gateway").unwrap();
        agents.start(&fake, "dev.pirc.gateway").unwrap();
        assert_eq!(
            *fake.commands.borrow(),
            [
                "launchctl kickstart -k gui/501/dev.pirc.gateway",
                "launchctl bootout gui/501/dev.pirc.gateway",
                "launchctl bootstrap gui/501 /Users/pirc/Library/LaunchAgents/dev.pirc.gateway.plist",
                "launchctl kickstart gui/501/dev.pirc.gateway",
            ]
        );
    }

    #[test]
    fn a_service_must_keep_one_process_while_it_settles() {
        let fake = Fake::default();
        let user = Manager::SystemdUser;
        fake.answer(Ok("ActiveState=active\nMainPID=41\n"));
        fake.answer(Ok("ActiveState=active\nMainPID=41\n"));
        user.settle(&fake, "pirc-gateway.service", NONE, NONE)
            .unwrap();

        // It started again in another process.
        fake.answer(Ok("ActiveState=active\nMainPID=41\n"));
        fake.answer(Ok("ActiveState=active\nMainPID=42\n"));
        let error = user
            .settle(&fake, "pirc-gateway.service", Duration::from_secs(60), NONE)
            .unwrap_err();
        assert!(error.contains("restarted"), "{error}");
        assert!(error.contains("journalctl --user -u pirc-gateway.service"));

        fake.answer(Ok("ActiveState=failed\nMainPID=0\n"));
        let error = user
            .settle(&fake, "pirc-gateway.service", NONE, NONE)
            .unwrap_err();
        assert!(error.contains("is not running"), "{error}");

        let agents = Manager::Launchd {
            uid: 501,
            agents: String::new(),
        };
        fake.answer(Ok(
            "gui/501/dev.pirc.gateway = {\n\tstate = running\n\tpid = 7\n\tendpoints = {\n\t\tstate = active\n\t}\n}\n",
        ));
        assert_eq!(
            agents.running(&fake, "dev.pirc.gateway").unwrap(),
            Running {
                active: true,
                pid: Some(7)
            }
        );
        // The instant after a start: the process is there, launchd still
        // names its state after the helper that execs the program.
        fake.answer(Ok(
            "gui/501/dev.pirc.gateway = {\n\tstate = xpcproxy\n\tpid = 8\n}\n",
        ));
        assert_eq!(
            agents.running(&fake, "dev.pirc.gateway").unwrap(),
            Running {
                active: true,
                pid: Some(8)
            }
        );
    }
}
