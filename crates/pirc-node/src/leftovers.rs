//! Agent processes of a Node that did not end them. Each start is noted in
//! the Node's private state with the process's start stamp, and a starting
//! Node ends the noted processes that are still the same ones. A PID alone
//! proves nothing: it may have been given to another process since.

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use nix::sys::signal::{Signal, killpg};
use nix::unistd::Pid;

const DIRECTORY: &str = "agent-processes";
/// How long a leftover gets to end its own children after `SIGTERM`.
const GRACE: Duration = Duration::from_secs(3);

fn record(state_dir: &Path, pid: u32) -> PathBuf {
    state_dir.join(DIRECTORY).join(pid.to_string())
}

/// What tells the process `pid` apart from any other that has or had the
/// number; `None` when it is not running.
#[cfg(target_os = "linux")]
fn stamp(pid: u32) -> Option<String> {
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
    // The command name may hold spaces and parentheses: fields count from
    // the last one. The state comes first, the start time 19 fields later.
    let mut fields = stat.rsplit_once(')')?.1.split_whitespace();
    if fields.next()? == "Z" {
        return None;
    }
    let started = fields.nth(18)?;
    let boot = std::fs::read_to_string("/proc/sys/kernel/random/boot_id").ok()?;
    Some(format!("{} {started}", boot.trim()))
}

#[cfg(not(target_os = "linux"))]
fn stamp(pid: u32) -> Option<String> {
    let output = std::process::Command::new("/bin/ps")
        .args(["-o", "stat=,lstart=", "-p", &pid.to_string()])
        .env_clear()
        .env("LC_ALL", "C")
        .env("TZ", "UTC")
        .output()
        .ok()?;
    let line = String::from_utf8(output.stdout).ok()?;
    let (state, started) = line.trim().split_once(char::is_whitespace)?;
    (!state.starts_with('Z')).then(|| started.trim().to_owned())
}

/// Note a process this Node started as the leader of its own group.
pub(crate) fn note(state_dir: &Path, pid: u32) {
    let Some(stamp) = stamp(pid) else {
        return;
    };
    let written = crate::private_dir::create_private_dirs(&state_dir.join(DIRECTORY))
        .and_then(|()| std::fs::write(record(state_dir, pid), stamp));
    if let Err(error) = written {
        crate::log::warn(&format!("cannot note an agent process: {error}"));
    }
}

/// The process was reaped.
pub(crate) fn forget(state_dir: &Path, pid: u32) {
    let _ = std::fs::remove_file(record(state_dir, pid));
}

/// End the noted processes that are still running, with their groups. Only
/// the Node that holds the state lock calls this, before it starts any.
pub(crate) fn end(state_dir: &Path) {
    let Ok(entries) = std::fs::read_dir(state_dir.join(DIRECTORY)) else {
        return;
    };
    let mut running = Vec::new();
    for entry in entries.flatten() {
        let pid = entry
            .file_name()
            .to_str()
            .and_then(|name| name.parse::<u32>().ok());
        if let Some(pid) = pid.filter(|pid| *pid > 1)
            && let Ok(noted) = std::fs::read_to_string(entry.path())
            && stamp(pid).is_some_and(|now| now == noted)
            && let Ok(group) = i32::try_from(pid)
        {
            crate::log::warn(&format!("ending a leftover agent process (pid {pid})"));
            let _ = killpg(Pid::from_raw(group), Signal::SIGTERM);
            running.push((pid, Pid::from_raw(group), noted));
        }
        let _ = std::fs::remove_file(entry.path());
    }
    let deadline = Instant::now() + GRACE;
    for (pid, group, noted) in running {
        while stamp(pid).as_ref() == Some(&noted) {
            if Instant::now() >= deadline {
                let _ = killpg(group, Signal::SIGKILL);
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::process::CommandExt as _;
    use std::process::Command;

    use super::*;

    fn sleeper() -> std::process::Child {
        Command::new("/bin/sleep")
            .arg("30")
            .process_group(0)
            .spawn()
            .unwrap()
    }

    #[test]
    fn a_noted_process_is_ended_and_another_with_its_number_is_not() {
        let state = tempfile::tempdir().unwrap();
        let mut ours = sleeper();
        let mut other = sleeper();
        note(state.path(), ours.id());
        // A record whose process is gone and whose number is in use again.
        note(state.path(), other.id());
        std::fs::write(record(state.path(), other.id()), "an earlier start").unwrap();

        end(state.path());

        assert!(ours.wait().unwrap().code().is_none(), "ended by a signal");
        assert!(other.try_wait().unwrap().is_none(), "still running");
        assert!(!record(state.path(), other.id()).exists());
        other.kill().unwrap();
        other.wait().unwrap();
    }
}
