//! Native Linux acceptance of the shipped switches: Chromium starts with its
//! renderer sandbox on under `NoNewPrivileges`, its live renderers get their
//! own PID namespace and seccomp filters, and CDP and denied downloads work.
//! Run by the "Chromium renderer sandbox (native Linux)" CI job.

use std::path::PathBuf;
use std::process::Stdio;
use std::time::Duration;

use nix::sys::signal::{Signal, killpg};
use nix::unistd::{Pid, Uid};
use serde_json::json;

use super::{SWITCHES, launch_with_switches};

fn field<'a>(status: &'a str, name: &str) -> &'a str {
    status
        .lines()
        .find_map(|line| line.strip_prefix(name))
        .unwrap_or_else(|| panic!("missing /proc status field {name}"))
        .trim()
}

fn filters(status: &str) -> u32 {
    field(status, "Seccomp_filters:").parse().unwrap()
}

fn pid_depth(status: &str) -> usize {
    let depth = field(status, "NSpid:").split_whitespace().count();
    assert!(depth > 0, "missing PID namespace depth");
    depth
}

#[test]
fn distinguishes_inherited_filters_from_renderer_isolation() {
    let browser = "NSpid:\t102\nNoNewPrivs:\t1\nSeccomp:\t2\nSeccomp_filters:\t1\n";
    let renderer = "NSpid:\t110\t3\nNoNewPrivs:\t1\nSeccomp:\t2\nSeccomp_filters:\t2\n";
    assert_eq!(pid_depth(browser), 1);
    assert_eq!(pid_depth(renderer), 2);
    assert!(filters(renderer) > filters(browser));
}

/// The launcher puts Chromium in its own process group. Clean up its helpers
/// even when a policy assertion or CDP request fails.
struct BrowserGroup(Pid);

impl Drop for BrowserGroup {
    fn drop(&mut self) {
        let _ = killpg(self.0, Signal::SIGKILL);
    }
}

#[tokio::test]
#[ignore = "requires native Linux, Chromium, and setpriv --no-new-privs"]
async fn native_linux_renderer_sandbox() {
    assert_eq!(std::env::consts::OS, "linux");
    assert!(!Uid::effective().is_root(), "run as an ordinary user");
    let probe = std::fs::read_to_string("/proc/self/status").unwrap();
    assert_eq!(
        field(&probe, "NoNewPrivs:"),
        "1",
        "start the test with setpriv --no-new-privs"
    );
    let executable = PathBuf::from(
        std::env::var_os("PIRC_BROWSER_EXECUTABLE").expect("set PIRC_BROWSER_EXECUTABLE"),
    );
    assert!(executable.is_absolute() && executable.is_file());
    let scratch = tempfile::tempdir().unwrap();
    let profile = scratch.path().join("profile");
    let home = scratch.path().join("home");
    std::fs::create_dir(&profile).unwrap();
    std::fs::create_dir(&home).unwrap();
    let env = [
        ("PATH".into(), std::env::var("PATH").unwrap()),
        ("HOME".into(), home.to_str().unwrap().into()),
        ("TMPDIR".into(), scratch.path().to_str().unwrap().into()),
    ]
    .into();
    // The shipped switches as they are; the resolver rule only keeps the
    // probe off the network.
    let switches = SWITCHES
        .iter()
        .copied()
        .chain(["--host-resolver-rules=MAP * ~NOTFOUND"]);
    let launched = launch_with_switches(&executable, &profile, &env, switches, Stdio::inherit())
        .expect("start sandboxed Chromium; no unsandboxed retry");
    let browser_pid = launched.child.id().expect("Chromium PID");
    let group = BrowserGroup(Pid::from_raw(i32::try_from(browser_pid).unwrap()));
    let browser = launched.connection.browser();
    tokio::time::timeout(Duration::from_secs(40), async {
        let version = browser
            .call("Browser.getVersion", json!({}))
            .await
            .expect("Chromium must start with its sandbox under NoNewPrivileges");
        eprintln!("Sandbox candidate: {}", version["product"]);
        let target = browser
            .call("Target.createTarget", json!({ "url": "about:blank" }))
            .await
            .unwrap();
        let attached = browser
            .call(
                "Target.attachToTarget",
                json!({ "targetId": target["targetId"], "flatten": true }),
            )
            .await
            .unwrap();
        let page = launched
            .connection
            .session(attached["sessionId"].as_str().unwrap());
        let evaluated = page
            .call(
                "Runtime.evaluate",
                json!({ "expression": "document.body.textContent = 'sandbox fixture'; 6 * 7",
                    "returnByValue": true }),
            )
            .await
            .unwrap();
        assert_eq!(evaluated["result"]["value"], 42);

        let status = |pid| std::fs::read_to_string(format!("/proc/{pid}/status"));
        let processes = browser
            .call("SystemInfo.getProcessInfo", json!({}))
            .await
            .unwrap();
        let parent = status(u64::from(browser_pid)).unwrap();
        assert_eq!(field(&parent, "NoNewPrivs:"), "1");
        let (parent_depth, parent_filters) = (pid_depth(&parent), filters(&parent));
        let mut checked = 0;
        for process in processes["processInfo"].as_array().unwrap() {
            if process["type"] != "renderer" {
                continue;
            }
            let pid = process["id"].as_u64().unwrap();
            let renderer = match status(pid) {
                Ok(status) => status,
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => continue,
                Err(error) => panic!("could not inspect renderer {pid}: {error}"),
            };
            assert_eq!(field(&renderer, "NoNewPrivs:"), "1");
            assert!(
                pid_depth(&renderer) > parent_depth,
                "renderer {pid} has no nested PID namespace"
            );
            assert_eq!(field(&renderer, "Seccomp:"), "2", "renderer {pid}");
            assert!(
                filters(&renderer) > parent_filters,
                "renderer {pid} has only the browser parent's seccomp filters"
            );
            checked += 1;
        }
        assert!(checked > 0, "must inspect at least one live renderer");
        eprintln!("Checked {checked} renderers: PID isolation and added seccomp filters");

        let mut events = browser.listen();
        browser
            .call(
                "Browser.setDownloadBehavior",
                json!({ "behavior": "deny", "eventsEnabled": true }),
            )
            .await
            .unwrap();
        page.call(
            "Runtime.evaluate",
            json!({ "expression": "const a = document.createElement('a'); \
                a.href = 'data:text/plain,synthetic'; a.download = 'pirc-probe.txt'; \
                document.body.append(a); a.click();", "userGesture": true }),
        )
        .await
        .unwrap();
        loop {
            let event = events
                .recv()
                .await
                .expect("CDP ended before download result");
            if event.method == "Browser.downloadProgress" && event.params["state"] != "inProgress" {
                assert_eq!(event.params["state"], "canceled");
                break;
            }
        }
        drop(group);
    })
    .await
    .expect("sandboxed Chromium CDP, renderer and download probe timed out");
}
