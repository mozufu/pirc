//! The node process turns core dumps off for itself and its children
//! before it starts anything (`pirc_node::process_hardening`, called first
//! in `run_role`): a soft `RLIMIT_CORE` of 0 on Unix, and on Linux a
//! non-dumpable process. The first test runs the settings in a process of
//! its own (they would change this test binary), the second the real node
//! binary, whose `/proc` entry shows both.

use std::process::{Command, Stdio};

use nix::sys::resource::{Resource, getrlimit, setrlimit};

const PROBE: &str = "PIRC_HARDENING_PROBE";

/// In a process of its own: raise the soft core limit to the hard one, apply
/// the settings, and report the limit, the dumpable flag, and the core limit
/// of a child (the shell's `ulimit -c`).
#[test]
fn hardening_probe() {
    if std::env::var_os(PROBE).is_none() {
        return;
    }
    let (_, hard) = getrlimit(Resource::RLIMIT_CORE).unwrap();
    setrlimit(Resource::RLIMIT_CORE, hard, hard).unwrap();
    println!("@@ before {}", hard == 0);
    pirc_node::process_hardening::apply().unwrap();
    let (soft, hard_after) = getrlimit(Resource::RLIMIT_CORE).unwrap();
    println!("@@ soft {soft}");
    println!("@@ hard-kept {}", hard_after == hard);
    #[cfg(target_os = "linux")]
    println!("@@ dumpable {}", nix::sys::prctl::get_dumpable().unwrap());
    let child = Command::new("/bin/sh")
        .args(["-c", "ulimit -S -c"])
        .output()
        .unwrap();
    println!("@@ child {}", String::from_utf8_lossy(&child.stdout).trim());
    std::process::exit(0);
}

fn field<'a>(output: &'a str, name: &str) -> &'a str {
    output
        .lines()
        .find_map(|line| {
            line.split_once("@@ ")?
                .1
                .strip_prefix(name)?
                .strip_prefix(' ')
        })
        .unwrap_or_else(|| panic!("no {name} in {output}"))
        .trim()
}

#[test]
fn the_settings_apply_to_the_process_and_its_children() {
    let output = Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "hardening_probe", "--nocapture"])
        .env(PROBE, "1")
        .stdin(Stdio::null())
        .output()
        .unwrap();
    let text = String::from_utf8_lossy(&output.stdout);
    assert!(output.status.success(), "{text}");
    assert_eq!(field(&text, "soft"), "0", "{text}");
    assert_eq!(field(&text, "hard-kept"), "true", "{text}");
    assert_eq!(field(&text, "child"), "0", "{text}");
    #[cfg(target_os = "linux")]
    assert_eq!(field(&text, "dumpable"), "false", "{text}");
}

/// The real node binary, from its first moments: a soft core limit of 0
/// and a process no other process of the account may read (its
/// `/proc/<pid>/environ` belongs to root). Its limit is raised first, so it does not
/// pass for a limit that was 0 already. The node has no daemon to reach and
/// retries until it is killed.
#[cfg(target_os = "linux")]
#[test]
fn the_node_binary_starts_with_core_dumps_off() {
    use std::os::unix::fs::MetadataExt as _;
    use std::time::{Duration, Instant};

    let dir = tempfile::tempdir().unwrap();
    let (state, config) = (dir.path().join("state"), dir.path().join("config"));
    std::fs::create_dir_all(&state).unwrap();
    std::fs::create_dir_all(&config).unwrap();
    let mut child = Command::new("/bin/sh")
        .args([
            "-c",
            "ulimit -S -c unlimited 2>/dev/null; exec \"$0\"",
            env!("CARGO_BIN_EXE_pirc-node"),
        ])
        .env_clear()
        .env("PATH", std::env::var_os("PATH").unwrap_or_default())
        .env("HOME", dir.path())
        .env("TMPDIR", dir.path())
        .env("PIRC_NODE_ID", "hardening-test")
        .env("PIRC_NODE_TOKEN", "0123456789abcdef0123456789abcdef")
        .env("PIRC_DAEMON_URL", "ws://127.0.0.1:1")
        .env("PIRC_ALLOWED_USERS", "test-user")
        .env("PIRC_STATE_DIR", &state)
        .env("PIRC_CONFIG_DIR", &config)
        .env("PIRC_BROWSER", "false")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let pid = child.id();
    let as_root = nix::unistd::geteuid().is_root();
    let deadline = Instant::now() + Duration::from_secs(20);
    let mut seen = String::new();
    let hardened = loop {
        if child.try_wait().unwrap().is_some() {
            break false;
        }
        let limits = std::fs::read_to_string(format!("/proc/{pid}/limits")).unwrap_or_default();
        let soft_zero = limits
            .lines()
            .find(|line| line.starts_with("Max core file size"))
            .is_some_and(|line| line.split_whitespace().nth(4) == Some("0"));
        let owner = std::fs::metadata(format!("/proc/{pid}/environ")).map(|meta| meta.uid());
        // The environment of a dumpable process belongs to its user, a
        // non-dumpable one's to root (root's own cannot tell).
        let closed = as_root || owner.as_ref().is_ok_and(|uid| *uid == 0);
        seen = format!("limits: {limits:?}, environ owner: {owner:?}");
        if soft_zero && closed {
            break true;
        }
        if Instant::now() > deadline {
            break false;
        }
        std::thread::sleep(Duration::from_millis(10));
    };
    let _ = child.kill();
    let output = child.wait_with_output().unwrap();
    assert!(
        hardened,
        "{seen}\nnode stderr: {}",
        String::from_utf8_lossy(&output.stderr)
    );
}
