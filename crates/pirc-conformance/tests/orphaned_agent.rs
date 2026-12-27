//! An agent ends when the process that started it is gone, even while its
//! stdin stays open (a descriptor some other process holds).
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use nix::sys::signal::{Signal, kill};
use nix::unistd::Pid;

fn running(pid: Pid) -> bool {
    kill(pid, None).is_ok()
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[test]
fn an_agent_ends_when_its_parent_is_killed() {
    let Some(bin) = pirc_conformance::bin_dir() else {
        return;
    };
    let dir = tempfile::tempdir().unwrap();
    let pid_file = dir.path().join("agent.pid");
    // The shell stands for the Node: it starts the agent and waits. The agent
    // reads from the pipe this test keeps open.
    let mut parent = Command::new("/bin/sh")
        .args([
            "-c",
            r#"exec 3<&0; "$1" agent --mode rpc --session-dir "$2" <&3 >/dev/null 2>&1 & echo $! >"$3.tmp"; mv "$3.tmp" "$3"; wait"#,
            "sh",
        ])
        .arg(bin.join("pirc-node"))
        .arg(dir.path())
        .arg(&pid_file)
        .current_dir(dir.path())
        .stdin(Stdio::piped())
        .spawn()
        .unwrap();
    let _held_open = parent.stdin.take().unwrap();
    let deadline = Instant::now() + Duration::from_secs(10);
    while !pid_file.exists() {
        assert!(Instant::now() < deadline, "the agent never started");
        std::thread::sleep(Duration::from_millis(20));
    }
    let agent = std::fs::read_to_string(&pid_file).unwrap();
    let agent = Pid::from_raw(agent.trim().parse().unwrap());
    // Long enough for it to be waiting for its configuration.
    std::thread::sleep(Duration::from_secs(1));
    assert!(running(agent), "the agent ended on its own");

    parent.kill().unwrap();
    parent.wait().unwrap();

    let deadline = Instant::now() + Duration::from_secs(8);
    while running(agent) && Instant::now() < deadline {
        std::thread::sleep(Duration::from_millis(50));
    }
    let left = running(agent);
    if left {
        let _ = kill(agent, Signal::SIGKILL);
    }
    assert!(!left, "the agent outlived its parent");
}
