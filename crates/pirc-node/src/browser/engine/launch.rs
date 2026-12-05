//! Starting Chromium as Playwright 1.63.0's `launchPersistentContext` does
//! for `node/browser.ts` (headless, the workspace's profile, its default
//! switches; see the M8 scout report), with the CDP pipe on fds 3 and 4.
//!
//! Ported from playwright-core 1.63.0 `src/server/chromium/chromium.ts`,
//! `src/server/chromium/chromiumSwitches.ts`, `src/server/browserType.ts`
//! (Apache-2.0, see `crates/pirc-node/NOTICE`).

use std::collections::BTreeMap;
use std::os::fd::OwnedFd;
use std::os::unix::process::CommandExt as _;
use std::path::Path;
use std::process::Stdio;
use std::sync::Arc;
#[cfg(target_os = "linux")]
use std::sync::Once;

use command_fds::{CommandFdExt as _, FdMapping};
use tokio::net::unix::pipe;
use tokio::process::{Child, Command};

use super::cdp::Connection;

#[cfg(test)]
mod linux_sandbox_probe;

/// Playwright's `chromiumSwitches` for headless Chromium (1.63.0,
/// `coreBundle.js`), in its order, then its `launchPersistentContext`
/// additions. `--remote-debugging-pipe`, `--user-data-dir` and the initial
/// `about:blank` are added by [`launch`].
pub const SWITCHES: &[&str] = &[
    "--disable-field-trial-config",
    "--disable-background-networking",
    "--disable-background-timer-throttling",
    "--disable-backgrounding-occluded-windows",
    "--disable-back-forward-cache",
    "--disable-breakpad",
    "--disable-client-side-phishing-detection",
    "--disable-component-extensions-with-background-pages",
    "--disable-component-update",
    "--no-default-browser-check",
    "--disable-default-apps",
    "--disable-dev-shm-usage",
    "--disable-edgeupdater",
    "--disable-extensions",
    "--disable-features=AvoidUnnecessaryBeforeUnloadCheckSync,DestroyProfileOnBrowserClose,DialMediaRouteProvider,GlobalMediaControls,HttpsUpgrades,LensOverlay,MediaRouter,PaintHolding,ThirdPartyStoragePartitioning,BlockOriginHeaderModificationOnRedirect,Translate,AutoDeElevate,OptimizationHints,msForceBrowserSignIn,msEdgeUpdateLaunchServicesPreferredVersion",
    "--enable-features=CDPScreenshotNewSurface",
    "--allow-pre-commit-input",
    "--disable-hang-monitor",
    "--disable-ipc-flooding-protection",
    "--disable-popup-blocking",
    "--disable-prompt-on-repost",
    "--disable-renderer-backgrounding",
    "--disable-updater-scheduler",
    "--force-color-profile=srgb",
    "--metrics-recording-only",
    "--no-first-run",
    "--password-store=basic",
    "--use-mock-keychain",
    "--no-service-autorun",
    "--export-tagged-pdf",
    "--disable-search-engine-choice-screen",
    "--unsafely-disable-devtools-self-xss-warnings",
    "--edge-skip-compat-layer-relaunch",
    "--disable-infobars",
    "--disable-search-engine-choice-screen",
    "--disable-sync",
    "--enable-unsafe-swiftshader",
    "--headless",
    "--hide-scrollbars",
    "--mute-audio",
    "--blink-settings=primaryHoverType=2,availableHoverTypes=2,primaryPointerType=4,availablePointerTypes=4",
    // No `--no-sandbox`: Chromium keeps its own renderer sandbox on every
    // platform (Linux: user namespaces and seccomp, beside bubblewrap; macOS:
    // its Seatbelt profile, beside the agents'). A launch that fails is
    // reported and never retried without the sandbox.
];

/// Chromium refuses every permission request (camera, location,
/// notifications, …) without asking: added for a page read in a fresh
/// context, where nobody could answer a prompt.
pub const DENY_PERMISSION_PROMPTS: &str = "--deny-permission-prompts";

/// What the node logs when Chromium does not start on Linux: the usual cause
/// once the renderer sandbox is on, and what to do instead of turning it off.
#[cfg(target_os = "linux")]
pub const LINUX_SANDBOX_HINT: &str = "Chromium starts with its renderer sandbox on and is not \
retried without it. Chromium refuses its sandbox when the node runs as root; run the node \
as an ordinary account. If Chromium cannot create user namespaces on this host (for \
example an AppArmor restriction on unprivileged user namespaces), give that Chromium a \
working sandbox (an AppArmor profile or its setuid sandbox helper) or set PIRC_BROWSER=false";

/// A running Chromium and its CDP connection.
pub struct Launched {
    pub child: Child,
    pub connection: Arc<Connection>,
}

/// Start `executable` on `profile_dir` (created by the caller) with `env` as
/// its whole environment (`withoutSecrets`), with [`SWITCHES`] and then
/// `extra` (this launch's own switches). The error is the reason, for
/// "Could not start the browser: …".
pub fn launch(
    executable: &Path,
    profile_dir: &Path,
    env: &BTreeMap<String, String>,
    extra: &[String],
) -> Result<Launched, String> {
    launch_with_switches(
        executable,
        profile_dir,
        env,
        SWITCHES
            .iter()
            .copied()
            .chain(extra.iter().map(String::as_str)),
        Stdio::null(),
    )
}

/// Linux: no kernel core dump of a crashed Chromium process. Chromium's own
/// crash reporter (Crashpad) has taken what it wants when the crashed process
/// re-raises its signal, and the kernel then dumps the process again through
/// `core_pattern`. On a host that pipes cores (systemd-coredump, apport) that
/// dump of a renderer's huge, mostly empty address space takes minutes, and
/// the crashed renderer keeps every descriptor meanwhile, so the browser sees
/// neither an exit nor a closed channel: the tab hangs instead of failing. A
/// soft `RLIMIT_CORE` of 0, inherited by every Chromium process, ends the dump
/// at once. It applies to the node and its other children too, which have no
/// use for a core file of a process that holds a workspace's data.
#[cfg(target_os = "linux")]
fn disable_core_dumps() {
    use nix::sys::resource::{Resource, getrlimit, setrlimit};
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        let result = getrlimit(Resource::RLIMIT_CORE)
            .and_then(|(_, hard)| setrlimit(Resource::RLIMIT_CORE, 0, hard));
        if let Err(error) = result {
            crate::log::warn(&format!("cannot disable core dumps: {error}"));
        }
    });
}

fn launch_with_switches<'a>(
    executable: &Path,
    profile_dir: &Path,
    env: &BTreeMap<String, String>,
    switches: impl IntoIterator<Item = &'a str>,
    stderr: Stdio,
) -> Result<Launched, String> {
    #[cfg(target_os = "linux")]
    disable_core_dumps();
    let (command_read, command_write) = std::io::pipe().map_err(|e| e.to_string())?;
    let (reply_read, reply_write) = std::io::pipe().map_err(|e| e.to_string())?;
    let mut command = std::process::Command::new(executable);
    command
        .args(switches)
        .arg(format!("--user-data-dir={}", profile_dir.display()))
        .arg("--remote-debugging-pipe")
        .arg("about:blank")
        .env_clear()
        .envs(env)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(stderr)
        // Its own process group, killed as a whole (Playwright spawns it
        // `detached` and kills `-pid`).
        .process_group(0);
    command
        .fd_mappings(vec![
            FdMapping {
                parent_fd: OwnedFd::from(command_read),
                child_fd: 3,
            },
            FdMapping {
                parent_fd: OwnedFd::from(reply_write),
                child_fd: 4,
            },
        ])
        .map_err(|e| e.to_string())?;
    let mut command = Command::from(command);
    command.kill_on_drop(true);
    let child = command.spawn().map_err(|e| e.to_string())?;
    // The child's ends were moved into the mappings and are closed here
    // with `command` (only the child keeps them).
    drop(command);
    let sender =
        pipe::Sender::from_owned_fd(OwnedFd::from(command_write)).map_err(|e| e.to_string())?;
    let receiver =
        pipe::Receiver::from_owned_fd(OwnedFd::from(reply_read)).map_err(|e| e.to_string())?;
    Ok(Launched {
        child,
        connection: Connection::new(sender, receiver),
    })
}

#[cfg(test)]
mod tests {
    use super::SWITCHES;

    #[test]
    fn keeps_the_renderer_sandbox_on_every_platform() {
        for switch in ["--no-sandbox", "--disable-setuid-sandbox", "--no-zygote"] {
            assert!(!SWITCHES.contains(&switch), "{switch}");
        }
    }
}
