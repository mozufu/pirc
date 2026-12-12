//! The host Chromium's minimum version (P53) in the manager: a Chromium that
//! is too old, or whose version cannot be read, is not started and the
//! browser tools fail with the reason; the version is read once per
//! executable file; the node's report says what was found.

use std::collections::BTreeMap;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use pirc_config::node::{BrowserSettings, Viewport};
use pirc_protocol::{ChromiumReport, ChromiumStatus};
use serde_json::json;

use super::seam::{ContextRef, Launcher};
use super::{BrowserManager, LazyHosts};
use crate::browser::chromium_version::{CHROMIUM_MINIMUM, ChromiumVersion};
use crate::browser::{BoxFuture, BrowserService, BrowserTarget};
use crate::error::ApiError;

/// A launcher whose Chromium has the version `found`, and whose launches
/// fail with `launched`: a launch that was refused never gets that far.
struct Versioned {
    found: Mutex<Result<ChromiumVersion, String>>,
    reads: AtomicUsize,
    launches: AtomicUsize,
}

impl Versioned {
    fn of(found: Result<&str, &str>) -> Arc<Self> {
        Arc::new(Self {
            found: Mutex::new(found.map(version).map_err(str::to_owned)),
            reads: AtomicUsize::new(0),
            launches: AtomicUsize::new(0),
        })
    }
}

impl Launcher for Versioned {
    fn launch(
        &self,
        _: &Path,
        _: &Path,
        _: (u32, u32),
        _: BTreeMap<String, String>,
        _: Arc<LazyHosts>,
        _: &[&str],
    ) -> BoxFuture<'static, Result<ContextRef, String>> {
        self.launches.fetch_add(1, Ordering::SeqCst);
        Box::pin(async { Err("launched".to_owned()) })
    }

    fn version(
        &self,
        _: &Path,
        _: &BTreeMap<String, String>,
    ) -> BoxFuture<'static, Result<ChromiumVersion, String>> {
        self.reads.fetch_add(1, Ordering::SeqCst);
        let found = self.found.lock().unwrap().clone();
        Box::pin(async move { found })
    }
}

fn version(text: &str) -> ChromiumVersion {
    ChromiumVersion::parse(text).unwrap()
}

fn settings(profiles: &Path, enabled: bool, executable: Option<&str>) -> BrowserSettings {
    BrowserSettings {
        enabled,
        executable: executable.map(Into::into),
        ffmpeg: "ffmpeg".into(),
        profiles_dir: profiles.to_owned(),
        idle_ms: 60_000,
        viewport: Viewport {
            width: 800,
            height: 600,
        },
        allow_private_hosts: Vec::new(),
        gateway_host: String::new(),
        blocked_hosts: Vec::new(),
    }
}

fn manager(
    launcher: &Arc<Versioned>,
    enabled: bool,
    executable: Option<&str>,
) -> (BrowserManager, tempfile::TempDir) {
    let profiles = tempfile::tempdir().unwrap();
    let manager = BrowserManager::with_launcher(
        settings(profiles.path(), enabled, executable),
        BTreeMap::new(),
        launcher.clone(),
    );
    (manager, profiles)
}

fn target() -> BrowserTarget {
    BrowserTarget {
        session_id: "s".into(),
        workspace_id: "w".into(),
        root: std::env::temp_dir(),
        pot: None,
    }
}

async fn browse(manager: &BrowserManager, op: &str) -> Result<serde_json::Value, ApiError> {
    manager.handle(target(), op.into(), json!({})).await
}

#[tokio::test]
async fn a_chromium_older_than_the_minimum_is_not_started() {
    let launcher = Versioned::of(Ok("120.0.6099.109"));
    let (manager, _profiles) = manager(&launcher, true, Some("/fake/chromium"));
    for _ in 0..3 {
        let error = browse(&manager, "snapshot").await.unwrap_err();
        assert_eq!((error.status, &*error.code), (503, "runner_unavailable"));
        assert!(
            error.message.starts_with("Could not start the browser: "),
            "{}",
            error.message
        );
        assert!(
            error.message.contains("120.0.6099.109") && error.message.contains(CHROMIUM_MINIMUM),
            "{}",
            error.message
        );
        assert!(!error.message.contains('\n'));
    }
    // Never started, and its version was read once for all three.
    assert_eq!(launcher.launches.load(Ordering::SeqCst), 0);
    assert_eq!(launcher.reads.load(Ordering::SeqCst), 1);
    // The node stays up: what needs no browser still answers.
    let status = browse(&manager, "status").await.unwrap();
    assert_eq!(status["active"], false);
    manager.shutdown().await;
}

#[tokio::test]
async fn a_chromium_at_or_above_the_minimum_is_started() {
    for found in [CHROMIUM_MINIMUM, "131.0.6778.85", "140.0.1.2", "999.0.0.0"] {
        let launcher = Versioned::of(Ok(found));
        let (manager, _profiles) = manager(&launcher, true, Some("/fake/chromium"));
        let error = browse(&manager, "snapshot").await.unwrap_err();
        assert_eq!(
            error.message, "Could not start the browser: launched",
            "{found}"
        );
        assert_eq!(launcher.launches.load(Ordering::SeqCst), 1, "{found}");
        manager.shutdown().await;
    }
}

/// A version nobody could read is not trusted: nothing shows it meets the
/// minimum. It is read again after a while, as a wrapper may have been busy.
#[tokio::test(start_paused = true)]
async fn a_version_that_cannot_be_read_is_not_started_and_is_read_again_later() {
    let launcher = Versioned::of(Err("--version printed nothing"));
    let (manager, _profiles) = manager(&launcher, true, Some("/fake/chromium"));
    let error = browse(&manager, "snapshot").await.unwrap_err();
    assert_eq!((error.status, &*error.code), (503, "runner_unavailable"));
    assert!(
        error.message.contains("--version printed nothing")
            && error.message.contains(CHROMIUM_MINIMUM)
            && error.message.contains("PIRC_BROWSER_EXECUTABLE"),
        "{}",
        error.message
    );
    browse(&manager, "snapshot").await.unwrap_err();
    assert_eq!(launcher.reads.load(Ordering::SeqCst), 1);
    assert_eq!(launcher.launches.load(Ordering::SeqCst), 0);

    *launcher.found.lock().unwrap() = Ok(version("132.0.6834.83"));
    tokio::time::advance(Duration::from_secs(61)).await;
    let error = browse(&manager, "snapshot").await.unwrap_err();
    assert_eq!(error.message, "Could not start the browser: launched");
    assert_eq!(launcher.reads.load(Ordering::SeqCst), 2);
    manager.shutdown().await;
}

#[tokio::test]
async fn the_report_says_what_was_found() {
    async fn report(
        found: Result<&str, &str>,
        enabled: bool,
        executable: Option<&str>,
    ) -> Option<ChromiumReport> {
        let launcher = Versioned::of(found);
        let (manager, _profiles) = manager(&launcher, enabled, executable);
        let report = manager.chromium().await;
        assert_eq!(
            launcher.launches.load(Ordering::SeqCst),
            0,
            "a report starts nothing"
        );
        report
    }
    let wanted = |status, found: Option<&str>| {
        Some(ChromiumReport {
            minimum: CHROMIUM_MINIMUM.into(),
            version: found.map(Into::into),
            status,
        })
    };
    let fake = Some("/fake/chromium");
    assert_eq!(
        report(Ok("131.0.6778.85"), true, fake).await,
        wanted(ChromiumStatus::Ok, Some("131.0.6778.85"))
    );
    assert_eq!(
        report(Ok("120.0.6099.109"), true, fake).await,
        wanted(ChromiumStatus::TooOld, Some("120.0.6099.109"))
    );
    assert_eq!(
        report(Err("--version printed nothing"), true, fake).await,
        wanted(ChromiumStatus::Unknown, None)
    );
    // No Chromium, or the browser turned off: nothing was read.
    assert_eq!(
        report(Ok("131.0.6778.85"), true, None).await,
        wanted(ChromiumStatus::Unavailable, None)
    );
    assert_eq!(
        report(Ok("131.0.6778.85"), false, fake).await,
        wanted(ChromiumStatus::Unavailable, None)
    );
}

/// The node hears of a version that was read anew (a launch check or a
/// report that found the executable changed), so it can tell the Gateway
/// at once; an answer from the earlier read wakes nobody.
#[tokio::test]
async fn a_new_read_of_the_version_wakes_the_node_and_a_remembered_one_does_not() {
    let launcher = Versioned::of(Ok("131.0.6778.85"));
    let (manager, _profiles) = manager(&launcher, true, Some("/fake/chromium"));
    let reads = manager.chromium_reads().expect("a manager reads versions");
    let woken = |reads: &Arc<tokio::sync::Notify>| {
        let reads = reads.clone();
        async move {
            tokio::time::timeout(Duration::from_millis(50), reads.notified())
                .await
                .is_ok()
        }
    };
    assert!(!woken(&reads).await, "nothing was read yet");
    // A browser launch is the first read.
    let _ = browse(&manager, "snapshot").await;
    assert_eq!(launcher.reads.load(Ordering::SeqCst), 1);
    assert!(woken(&reads).await, "the launch check read the version");
    // Later launches and reports use that read.
    let _ = browse(&manager, "snapshot").await;
    manager.chromium().await;
    assert_eq!(launcher.reads.load(Ordering::SeqCst), 1);
    assert!(!woken(&reads).await, "nothing was read anew");
}
