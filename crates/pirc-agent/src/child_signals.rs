//! Default signal handling for the processes the agent and the node start.
//!
//! A process inherits ignored signals across `exec`, so a node started from
//! `nohup`, an init script or a non-interactive background job (all of which
//! ignore `SIGINT`, `SIGQUIT` or `SIGHUP`) would hand that on to every shell,
//! terminal and tool it runs: Ctrl-C in a terminal task would do nothing.
//! Children therefore reset every signal disposition to the default and
//! clear the signal mask between `fork` and `exec`. This module is the one
//! place that does so; spawn sites call [`DefaultSignals::default_signals`]
//! or [`pty_command`] instead of writing `pre_exec` themselves.
//!
//! It is the one place of this crate that needs `unsafe` (`pre_exec` and
//! `sigaction`); the code that runs in the forked child only makes
//! async-signal-safe system calls and allocates nothing.
#![allow(unsafe_code)]

use std::io;

use nix::sys::signal::{
    SaFlags, SigAction, SigHandler, SigSet, SigmaskHow, Signal, pthread_sigmask, sigaction,
};

/// Runs in the forked child, before `exec`: every signal back to its default
/// action, nothing blocked.
fn reset() -> io::Result<()> {
    let default = SigAction::new(SigHandler::SigDfl, SaFlags::empty(), SigSet::empty());
    for signal in Signal::iterator() {
        if matches!(signal, Signal::SIGKILL | Signal::SIGSTOP) {
            continue;
        }
        // SAFETY: restoring the default action is a plain system call; no
        // handler of this process is involved. A signal the platform
        // refuses (EINVAL) is skipped: it cannot have been ignored either.
        let _ = unsafe { sigaction(signal, &default) };
    }
    pthread_sigmask(SigmaskHow::SIG_SETMASK, Some(&SigSet::empty()), None).map_err(io::Error::from)
}

/// A command that starts its process with default signal dispositions and an
/// empty signal mask.
pub trait DefaultSignals {
    fn default_signals(&mut self) -> &mut Self;
}

impl DefaultSignals for std::process::Command {
    fn default_signals(&mut self) -> &mut Self {
        use std::os::unix::process::CommandExt;
        // SAFETY: `reset` only makes async-signal-safe system calls.
        unsafe { self.pre_exec(reset) }
    }
}

impl DefaultSignals for tokio::process::Command {
    fn default_signals(&mut self) -> &mut Self {
        // SAFETY: `reset` only makes async-signal-safe system calls.
        unsafe { self.pre_exec(reset) }
    }
}

/// [`DefaultSignals`] for a command on a pseudo-terminal (it runs after the
/// terminal's own `setsid` and controlling-terminal setup).
pub fn pty_command(command: pty_process::Command) -> pty_process::Command {
    // SAFETY: `reset` only makes async-signal-safe system calls.
    unsafe { command.pre_exec(reset) }
}

#[cfg(test)]
mod tests {
    use std::process::Stdio;

    use super::*;

    /// Ignores `SIGINT` and `SIGQUIT` in this process for as long as it
    /// lives, as a `nohup` or background-job parent does.
    struct Inherited {
        previous: Vec<(Signal, SigAction)>,
    }

    impl Inherited {
        fn new() -> Self {
            let ignore = SigAction::new(SigHandler::SigIgn, SaFlags::empty(), SigSet::empty());
            let previous = [Signal::SIGINT, Signal::SIGQUIT]
                .into_iter()
                .map(|signal| (signal, unsafe { sigaction(signal, &ignore) }.unwrap()))
                .collect();
            Self { previous }
        }
    }

    impl Drop for Inherited {
        fn drop(&mut self) {
            for (signal, action) in &self.previous {
                let _ = unsafe { sigaction(*signal, action) };
            }
        }
    }

    /// `sh` signals itself; it prints `alive` only if the signal did not
    /// terminate it.
    fn probe(signal: &str) -> String {
        format!("kill -{signal} $$; echo alive")
    }

    fn output(command: &mut std::process::Command, script: &str) -> String {
        let output = command
            .args(["-c", script])
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
            .unwrap();
        String::from_utf8(output.stdout).unwrap()
    }

    #[test]
    fn children_do_not_inherit_ignored_signals() {
        // One test, since the dispositions are the whole process's.
        let _inherited = Inherited::new();
        for signal in ["INT", "QUIT"] {
            assert_eq!(
                output(&mut std::process::Command::new("/bin/sh"), &probe(signal)).trim(),
                "alive",
                "without the reset, {signal} is ignored"
            );
            let mut command = std::process::Command::new("/bin/sh");
            command.default_signals();
            assert_eq!(
                output(&mut command, &probe(signal)),
                "",
                "{signal} must terminate the child"
            );
        }
    }
}
