//! Page reads ([`super::read`]) with a fake browser behind [`Launcher`]:
//! a fresh profile directory per read, removed after a result, an error
//! and an abort; the host guard; the node-wide limit; the text and link
//! limits.

use std::collections::BTreeMap;
use std::os::unix::fs::PermissionsExt as _;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use futures_util::stream::BoxStream;
use pirc_config::node::{BrowserSettings, Viewport};
use pirc_protocol::reader::{
    READER_LINK_MAX_CHARS, READER_PAGE_LINKS_MAX, READER_TEXT_MAX_CHARS, READS_IN_FLIGHT_MAX,
};
use serde_json::{Value, json};
use tokio::sync::{Notify, watch};

use super::read::{PAGE_TITLE_MAX_CHARS, READS_DIR, TEXT_CUT_NOTE, page_links, reader_text};
use super::seam::{
    ContextApi, ContextRef, FrameApi, FrameSink as CastSink, Launcher, LocatorApi, PageApi,
    PageEvent, PageRef, Selector,
};
use super::{BrowserManager, LazyHosts};
use crate::browser::chromium_version::{CHROMIUM_MINIMUM, ChromiumVersion};
use crate::browser::engine::launch::DENY_PERMISSION_PROMPTS;
use crate::browser::engine::screencast::ScreencastOptions;
use crate::browser::engine::screenshot::ScreenshotOptions;
use crate::browser::engine::{self, LoadState, MouseButton};
use crate::browser::{BoxFuture, BrowserService, BrowserTarget};
use crate::error::ApiError;

/// A public address literal: the host guard allows it without a lookup.
const PAGE: &str = "http://8.8.8.8/start";
const LANDED: &str = "https://8.8.8.8/landed";

/// How a fake navigation goes.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Navigation {
    Loads,
    Fails,
    /// Waits for [`Browser::release`].
    Waits,
}

/// What every fake browser of a test shares.
struct Browser {
    navigation: Mutex<Navigation>,
    released: Notify,
    navigations: AtomicUsize,
    launches: Mutex<Vec<Launch>>,
    closed: AtomicUsize,
    title: Mutex<String>,
    text: Mutex<String>,
    frames: Mutex<Vec<(String, Value)>>,
    running: AtomicUsize,
    most_running: AtomicUsize,
    /// What the fake Chromium reports for `--version` (the minimum).
    version: Mutex<Result<ChromiumVersion, String>>,
}

/// What one launch got.
struct Launch {
    dir: PathBuf,
    mode: u32,
    empty: bool,
    switches: Vec<String>,
    hosts: Arc<LazyHosts>,
}

impl Browser {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            navigation: Mutex::new(Navigation::Loads),
            released: Notify::new(),
            navigations: AtomicUsize::new(0),
            launches: Mutex::new(Vec::new()),
            closed: AtomicUsize::new(0),
            title: Mutex::new("A page".into()),
            text: Mutex::new("- heading \"A page\" [level=1]\n- paragraph: Hello".into()),
            frames: Mutex::new(vec![
                (
                    LANDED.into(),
                    json!([
                        "https://example.com/a",
                        "https://example.com/a",
                        "mailto:x@y"
                    ]),
                ),
                (
                    "https://8.8.8.8/frame".into(),
                    json!(["http://example.org/b"]),
                ),
            ]),
            running: AtomicUsize::new(0),
            most_running: AtomicUsize::new(0),
            version: Mutex::new(Ok(ChromiumVersion::minimum())),
        })
    }

    fn launches(&self) -> usize {
        self.launches.lock().unwrap().len()
    }

    fn dirs(&self) -> Vec<PathBuf> {
        self.launches
            .lock()
            .unwrap()
            .iter()
            .map(|launch| launch.dir.clone())
            .collect()
    }

    fn release(&self) {
        self.released.notify_waiters();
    }
}

struct Frame {
    id: String,
    url: String,
    links: Value,
}

impl FrameApi for Frame {
    fn id(&self) -> String {
        self.id.clone()
    }
    fn url(&self) -> String {
        self.url.clone()
    }
    fn evaluate<'a>(&'a self, function: &'a str) -> BoxFuture<'a, engine::Result<Value>> {
        assert!(
            function.contains("a.href"),
            "only links are read from frames"
        );
        let links = self.links.clone();
        Box::pin(async move {
            if links.is_null() {
                Err(engine::Error::new("frame gone"))
            } else {
                Ok(links)
            }
        })
    }
}

struct Page {
    browser: Arc<Browser>,
    url: Mutex<String>,
    closed: AtomicBool,
}

impl PageApi for Page {
    fn bind_resource(&self, _: crate::browser::effects::Guard) -> crate::error::ApiResult<()> {
        Ok(())
    }
    fn subscribe(&self) -> BoxStream<'static, PageEvent> {
        Box::pin(futures_util::stream::empty())
    }
    fn url(&self) -> String {
        self.url.lock().unwrap().clone()
    }
    fn title(&self) -> BoxFuture<'_, engine::Result<String>> {
        let title = self.browser.title.lock().unwrap().clone();
        Box::pin(async move { Ok(title) })
    }
    fn content(&self) -> BoxFuture<'_, engine::Result<String>> {
        unimplemented!("a read takes no HTML")
    }
    fn frames(&self) -> Vec<Arc<dyn FrameApi>> {
        if self.url() == "about:blank" {
            return Vec::new();
        }
        self.browser
            .frames
            .lock()
            .unwrap()
            .iter()
            .enumerate()
            .map(|(index, (url, links))| {
                Arc::new(Frame {
                    id: format!("F{index}"),
                    url: url.clone(),
                    links: links.clone(),
                }) as Arc<dyn FrameApi>
            })
            .collect()
    }
    fn goto<'a>(
        &'a self,
        url: &'a str,
        _: LoadState,
        _: Duration,
    ) -> BoxFuture<'a, engine::Result<Option<u16>>> {
        Box::pin(async move {
            if url == "about:blank" {
                "about:blank".clone_into(&mut self.url.lock().unwrap());
                return Ok(None);
            }
            self.browser.navigations.fetch_add(1, Ordering::SeqCst);
            let navigation = *self.browser.navigation.lock().unwrap();
            match navigation {
                Navigation::Fails => return Err(engine::Error::new("net::ERR_NAME_NOT_RESOLVED")),
                Navigation::Waits => self.browser.released.notified().await,
                Navigation::Loads => {}
            }
            LANDED.clone_into(&mut self.url.lock().unwrap());
            Ok(Some(200))
        })
    }
    fn go_back(&self, _: LoadState, _: Duration) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn go_forward(&self, _: Duration) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn reload(&self, _: Duration) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn wait_for_load_state(&self, _: LoadState, _: Duration) -> BoxFuture<'_, engine::Result<()>> {
        Box::pin(async { Ok(()) })
    }
    fn evaluate<'a>(&'a self, _: &'a str) -> BoxFuture<'a, engine::Result<Value>> {
        unimplemented!("a read evaluates in frames")
    }
    fn aria_snapshot(&self, _: Duration) -> BoxFuture<'_, engine::Result<String>> {
        unimplemented!("a read takes the text without refs")
    }
    fn aria_text(&self, _: Duration) -> BoxFuture<'_, engine::Result<String>> {
        let text = self.browser.text.lock().unwrap().clone();
        Box::pin(async move { Ok(text) })
    }
    fn locator(self: Arc<Self>, _: Selector) -> Box<dyn LocatorApi> {
        unimplemented!()
    }
    fn press<'a>(&'a self, _: &'a str) -> BoxFuture<'a, engine::Result<()>> {
        unimplemented!()
    }
    fn insert_text<'a>(&'a self, _: &'a str) -> BoxFuture<'a, engine::Result<()>> {
        unimplemented!()
    }
    fn mouse_move(&self, _: f64, _: f64) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn mouse_down(&self, _: MouseButton, _: u32) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn mouse_up(&self, _: MouseButton, _: u32) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn mouse_wheel(&self, _: f64, _: f64) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn screenshot(&self, _: ScreenshotOptions) -> BoxFuture<'_, engine::Result<Vec<u8>>> {
        unimplemented!()
    }
    fn start_screencast(
        &self,
        _: ScreencastOptions,
        _: CastSink,
    ) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!("nobody watches a read")
    }
    fn stop_screencast(&self) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn show_actions(&self) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn bring_to_front(&self) -> BoxFuture<'_, engine::Result<()>> {
        unimplemented!()
    }
    fn close(&self) -> BoxFuture<'_, engine::Result<()>> {
        self.closed.store(true, Ordering::SeqCst);
        Box::pin(async { Ok(()) })
    }
    fn is_closed(&self) -> bool {
        self.closed.load(Ordering::SeqCst)
    }
}

/// One fresh browser: its first page, open until closed.
struct Context {
    browser: Arc<Browser>,
    page: PageRef,
    gone: watch::Sender<bool>,
}

impl ContextApi for Context {
    fn pages(&self) -> Vec<PageRef> {
        vec![self.page.clone()]
    }
    fn new_page(&self) -> BoxFuture<'_, engine::Result<PageRef>> {
        unimplemented!("a read uses the browser's first page")
    }
    fn closed(&self) -> BoxFuture<'_, ()> {
        let mut gone = self.gone.subscribe();
        Box::pin(async move {
            let _ = gone.wait_for(|gone| *gone).await;
        })
    }
    fn close(&self) -> BoxFuture<'_, ()> {
        Box::pin(async {
            if !self.gone.send_replace(true) {
                self.browser.closed.fetch_add(1, Ordering::SeqCst);
                self.browser.running.fetch_sub(1, Ordering::SeqCst);
            }
        })
    }
}

impl Launcher for Arc<Browser> {
    fn launch(
        &self,
        _: &Path,
        profile_dir: &Path,
        _: (u32, u32),
        _: BTreeMap<String, String>,
        hosts: Arc<LazyHosts>,
        switches: &[&str],
    ) -> BoxFuture<'static, Result<ContextRef, String>> {
        let metadata = std::fs::metadata(profile_dir).expect("the profile exists at launch");
        self.launches.lock().unwrap().push(Launch {
            dir: profile_dir.to_owned(),
            mode: metadata.permissions().mode() & 0o777,
            empty: std::fs::read_dir(profile_dir).unwrap().next().is_none(),
            switches: switches.iter().map(|&s| s.to_owned()).collect(),
            hosts,
        });
        // Something the browser writes into its profile.
        std::fs::write(profile_dir.join("Cookies"), "session=1").unwrap();
        let running = self.running.fetch_add(1, Ordering::SeqCst) + 1;
        self.most_running.fetch_max(running, Ordering::SeqCst);
        let context = Arc::new(Context {
            browser: self.clone(),
            page: Arc::new(Page {
                browser: self.clone(),
                url: Mutex::new("about:blank".into()),
                closed: AtomicBool::new(false),
            }),
            gone: watch::channel(false).0,
        });
        Box::pin(async move { Ok(context as ContextRef) })
    }

    fn version(
        &self,
        _: &Path,
        _: &BTreeMap<String, String>,
    ) -> BoxFuture<'static, Result<ChromiumVersion, String>> {
        let found = self.version.lock().unwrap().clone();
        Box::pin(async move { found })
    }
}

fn settings(profiles: &Path) -> BrowserSettings {
    BrowserSettings {
        enabled: true,
        executable: Some("/fake/chromium".into()),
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

struct Fixture {
    manager: Arc<BrowserManager>,
    browser: Arc<Browser>,
    profiles: tempfile::TempDir,
}

impl Fixture {
    fn new() -> Self {
        let profiles = tempfile::tempdir().unwrap();
        let browser = Browser::new();
        let manager = Arc::new(BrowserManager::with_launcher(
            settings(profiles.path()),
            BTreeMap::new(),
            Arc::new(browser.clone()),
        ));
        Self {
            manager,
            browser,
            profiles,
        }
    }

    fn reads(&self) -> PathBuf {
        self.profiles.path().join(READS_DIR)
    }

    /// The fresh profiles still on disk.
    fn left(&self) -> usize {
        std::fs::read_dir(self.reads()).map_or(0, Iterator::count)
    }

    fn read(&self, session: &str, args: Value) -> tokio::task::JoinHandle<Result<Value, ApiError>> {
        let manager = self.manager.clone();
        let target = target(session);
        tokio::spawn(async move { manager.handle(target, "read".into(), args).await })
    }

    /// Nothing of the session-tab world was started.
    fn no_tab_or_profile(&self) {
        let state = self.manager.inner.lock();
        assert!(state.tabs.is_empty());
        assert!(state.profiles.is_empty());
        assert!(state.reads.is_empty());
        assert!(!self.profiles.path().join("w").exists());
    }
}

fn target(session: &str) -> BrowserTarget {
    BrowserTarget {
        session_id: session.into(),
        workspace_id: "w".into(),
        root: std::env::temp_dir(),
        pot: None,
    }
}

async fn until(what: &str, check: impl Fn() -> bool) {
    tokio::time::timeout(Duration::from_secs(5), async {
        while !check() {
            tokio::time::sleep(Duration::from_millis(2)).await;
        }
    })
    .await
    .unwrap_or_else(|_| panic!("{what} within 5 s"));
}

#[tokio::test]
async fn each_read_has_a_fresh_private_profile_removed_afterwards() {
    let f = Fixture::new();
    let first = f.read("s", json!({ "url": PAGE })).await.unwrap().unwrap();
    assert_eq!(
        first,
        json!({
            "url": PAGE, "finalUrl": LANDED, "title": "A page", "status": 200,
            "text": "- heading \"A page\" [level=1]\n- paragraph: Hello",
            "links": ["https://example.com/a", "http://example.org/b"],
        })
    );
    f.read("s", json!({ "url": PAGE })).await.unwrap().unwrap();
    let launches = f.browser.launches.lock().unwrap();
    assert_eq!(launches.len(), 2);
    assert_ne!(launches[0].dir, launches[1].dir);
    for launch in launches.iter() {
        assert_eq!(launch.dir.parent(), Some(f.reads().as_path()));
        assert_eq!(launch.mode, 0o700);
        assert!(launch.empty, "nothing of an earlier read");
        assert_eq!(launch.switches, [DENY_PERMISSION_PROMPTS]);
        assert!(!launch.dir.exists(), "removed after the read");
    }
    drop(launches);
    assert_eq!(f.browser.closed.load(Ordering::SeqCst), 2);
    assert_eq!(f.left(), 0);
    f.no_tab_or_profile();
}

#[tokio::test]
async fn a_failed_load_also_closes_the_browser_and_removes_its_profile() {
    let f = Fixture::new();
    *f.browser.navigation.lock().unwrap() = Navigation::Fails;
    let error = f
        .read("s", json!({ "url": PAGE }))
        .await
        .unwrap()
        .unwrap_err();
    assert_eq!((error.status, error.code.as_ref()), (400, "browser_error"));
    assert!(
        error.message.contains("ERR_NAME_NOT_RESOLVED"),
        "{}",
        error.message
    );
    assert_eq!(f.browser.launches(), 1);
    assert_eq!(f.browser.closed.load(Ordering::SeqCst), 1);
    assert_eq!(f.left(), 0);
    f.no_tab_or_profile();
}

#[tokio::test]
async fn an_aborted_read_closes_the_browser_and_removes_its_profile() {
    let f = Fixture::new();
    *f.browser.navigation.lock().unwrap() = Navigation::Waits;
    let (abort, aborted) = watch::channel(false);
    let manager = f.manager.clone();
    let reading = tokio::spawn(async move {
        manager
            .handle_with_abort(target("s"), "read".into(), json!({ "url": PAGE }), aborted)
            .await
    });
    until("the navigation", || {
        f.browser.navigations.load(Ordering::SeqCst) == 1
    })
    .await;
    assert_eq!(f.left(), 1);
    abort.send_replace(true);
    let error = reading.await.unwrap().unwrap_err();
    assert_eq!((error.status, error.code.as_ref()), (499, "aborted"));
    assert_eq!(f.browser.closed.load(Ordering::SeqCst), 1);
    assert_eq!(f.left(), 0);
    f.no_tab_or_profile();
}

#[tokio::test]
async fn closing_the_session_ends_its_read_but_not_another_sessions() {
    let f = Fixture::new();
    *f.browser.navigation.lock().unwrap() = Navigation::Waits;
    let closed = f.read("closed", json!({ "url": PAGE }));
    let other = f.read("other", json!({ "url": PAGE }));
    until("both navigations", || {
        f.browser.navigations.load(Ordering::SeqCst) == 2
    })
    .await;
    tokio::time::timeout(Duration::from_secs(5), f.manager.close_session("closed"))
        .await
        .expect("the close does not wait for the page")
        .unwrap();
    let error = closed.await.unwrap().unwrap_err();
    assert_eq!(error.code, "aborted");
    assert_eq!(f.left(), 1, "the other session's read goes on");
    f.browser.release();
    other.await.unwrap().unwrap();
    assert_eq!(f.left(), 0);
    // A closed session starts no read until its close is over; shutdown
    // ends every read.
    *f.browser.navigation.lock().unwrap() = Navigation::Waits;
    let late = f.read("late", json!({ "url": PAGE }));
    until("the late navigation", || {
        f.browser.navigations.load(Ordering::SeqCst) == 3
    })
    .await;
    tokio::time::timeout(Duration::from_secs(5), f.manager.shutdown())
        .await
        .expect("shutdown does not wait for the page");
    assert_eq!(late.await.unwrap().unwrap_err().code, "aborted");
    assert_eq!(f.left(), 0);
    assert_eq!(f.browser.closed.load(Ordering::SeqCst), 3);
    f.no_tab_or_profile();
}

#[tokio::test]
async fn reads_use_the_managers_host_guard() {
    let f = Fixture::new();
    for blocked in [
        "http://127.0.0.1:8080/",
        "http://localhost/",
        "http://10.1.2.3/",
        "http://[::1]/",
    ] {
        let error = f
            .read("s", json!({ "url": blocked }))
            .await
            .unwrap()
            .unwrap_err();
        assert_eq!(
            (error.status, error.code.as_ref()),
            (403, "forbidden"),
            "{blocked}"
        );
        assert!(
            error.message.starts_with("The browser may not open"),
            "{}",
            error.message
        );
    }
    assert_eq!(f.browser.launches(), 0, "refused before any browser starts");
    for invalid in [json!({}), json!({ "url": "file:///etc/passwd" })] {
        let error = f.read("s", invalid).await.unwrap().unwrap_err();
        assert_eq!(error.status, 400);
    }
    assert_eq!(f.browser.launches(), 0);
    // A frame that ends up on a private host is refused after the load.
    f.browser
        .frames
        .lock()
        .unwrap()
        .push(("http://192.168.1.1/".into(), json!([])));
    let error = f
        .read("s", json!({ "url": PAGE }))
        .await
        .unwrap()
        .unwrap_err();
    assert_eq!(error.code, "forbidden");
    assert!(error.message.contains("192.168.1.1"), "{}", error.message);
    let launches = f.browser.launches.lock().unwrap();
    assert_eq!(launches.len(), 1);
    assert!(Arc::ptr_eq(&launches[0].hosts, &f.manager.inner.hosts));
    drop(launches);
    assert_eq!(f.left(), 0);
}

/// Chromium gives a frame without a document no URL, or `:`.
#[tokio::test]
async fn a_frame_without_a_document_is_judged_by_its_refused_hop_only() {
    for url in ["", ":"] {
        let f = Fixture::new();
        f.browser
            .frames
            .lock()
            .unwrap()
            .push((url.into(), json!([])));
        let read = f.read("s", json!({ "url": PAGE })).await.unwrap().unwrap();
        assert_eq!(read["finalUrl"], LANDED, "{url:?}");
        // Its first navigation was refused at a hop: that hop is named.
        f.manager
            .inner
            .hosts()
            .note_refused_hop("F2", "http://192.168.1.1/x".into(), "why".into());
        let error = f
            .read("s", json!({ "url": PAGE }))
            .await
            .unwrap()
            .unwrap_err();
        assert_eq!(error.code, "forbidden");
        assert!(
            error
                .message
                .starts_with("The browser may not open http://192.168.1.1/x: why."),
            "{}",
            error.message
        );
        assert_eq!(f.left(), 0);
    }
}

#[tokio::test]
async fn at_most_two_reads_run_on_the_node() {
    let f = Fixture::new();
    *f.browser.navigation.lock().unwrap() = Navigation::Waits;
    let reads: Vec<_> = (0..READS_IN_FLIGHT_MAX + 2)
        .map(|n| f.read(&format!("s{n}"), json!({ "url": PAGE })))
        .collect();
    until("the first reads", || {
        f.browser.navigations.load(Ordering::SeqCst) == READS_IN_FLIGHT_MAX
    })
    .await;
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(f.browser.launches(), READS_IN_FLIGHT_MAX, "the others wait");
    *f.browser.navigation.lock().unwrap() = Navigation::Loads;
    f.browser.release();
    for read in reads {
        read.await.unwrap().unwrap();
    }
    assert_eq!(f.browser.launches(), READS_IN_FLIGHT_MAX + 2);
    assert_eq!(
        f.browser.most_running.load(Ordering::SeqCst),
        READS_IN_FLIGHT_MAX
    );
    assert_eq!(f.left(), 0);
    let dirs = f.browser.dirs();
    let unique: std::collections::HashSet<_> = dirs.iter().collect();
    assert_eq!(unique.len(), dirs.len());
}

#[tokio::test]
async fn closing_a_session_ends_its_read_waiting_for_a_turn() {
    let f = Fixture::new();
    *f.browser.navigation.lock().unwrap() = Navigation::Waits;
    let running: Vec<_> = ["a", "b"]
        .into_iter()
        .map(|session| f.read(session, json!({ "url": PAGE })))
        .collect();
    until("both slots taken", || {
        f.browser.navigations.load(Ordering::SeqCst) == READS_IN_FLIGHT_MAX
    })
    .await;
    let queued = f.read("q", json!({ "url": PAGE }));
    until("the queued read", || {
        f.manager.inner.lock().reads.len() == 3
    })
    .await;
    tokio::time::timeout(Duration::from_secs(1), f.manager.close_session("q"))
        .await
        .expect("the close does not wait for a turn")
        .unwrap();
    assert_eq!(queued.await.unwrap().unwrap_err().code, "aborted");
    assert_eq!(
        f.browser.launches(),
        READS_IN_FLIGHT_MAX,
        "it never started"
    );
    assert_eq!(f.left(), READS_IN_FLIGHT_MAX);
    *f.browser.navigation.lock().unwrap() = Navigation::Loads;
    f.browser.release();
    for read in running {
        read.await.unwrap().unwrap();
    }
    assert_eq!(f.left(), 0);
    f.no_tab_or_profile();
}

#[tokio::test]
async fn titles_and_links_are_limited_and_failing_frames_give_none() {
    let f = Fixture::new();
    *f.browser.title.lock().unwrap() = "t".repeat(PAGE_TITLE_MAX_CHARS + 5);
    let mut many: Vec<String> = (0..READER_PAGE_LINKS_MAX + 10)
        .map(|n| format!("https://example.com/{n}"))
        .collect();
    many.insert(
        0,
        format!("https://example.com/{}", "x".repeat(READER_LINK_MAX_CHARS)),
    );
    *f.browser.frames.lock().unwrap() = vec![
        (LANDED.into(), Value::Null),
        ("https://8.8.8.8/a".into(), json!(many)),
    ];
    let read = f.read("s", json!({ "url": PAGE })).await.unwrap().unwrap();
    assert_eq!(
        read["title"].as_str().unwrap().chars().count(),
        PAGE_TITLE_MAX_CHARS
    );
    let links = read["links"].as_array().unwrap();
    assert_eq!(links.len(), READER_PAGE_LINKS_MAX);
    assert_eq!(
        links[0], "https://example.com/0",
        "the long link is left out"
    );
}

#[test]
fn page_links_keep_web_links_once_and_never_cut_one() {
    let long = format!("https://example.com/{}", "é".repeat(READER_LINK_MAX_CHARS));
    let exact = format!(
        "https://example.com/{}",
        "a".repeat(READER_LINK_MAX_CHARS - "https://example.com/".len())
    );
    assert_eq!(exact.chars().count(), READER_LINK_MAX_CHARS);
    let links = page_links([
        vec![
            "https://a.example/".into(),
            "javascript:alert(1)".into(),
            "HTTP://B.example/".into(),
            long,
            exact.clone(),
        ],
        vec!["https://a.example/".into(), "ftp://c.example/".into()],
    ]);
    assert_eq!(
        links,
        ["https://a.example/", "HTTP://B.example/", exact.as_str()]
    );
}

#[test]
fn reader_text_is_cut_with_a_note_within_the_limit() {
    assert_eq!(reader_text("short"), "short");
    let exact = "é".repeat(READER_TEXT_MAX_CHARS);
    assert_eq!(reader_text(&exact), exact);
    let long = "é".repeat(READER_TEXT_MAX_CHARS + 1);
    let cut = reader_text(&long);
    assert_eq!(cut.chars().count(), READER_TEXT_MAX_CHARS);
    assert!(cut.ends_with(TEXT_CUT_NOTE));
    assert!(cut.starts_with(&"é".repeat(READER_TEXT_MAX_CHARS - TEXT_CUT_NOTE.chars().count())));
}

#[test]
fn a_new_manager_removes_profiles_an_earlier_run_left() {
    let profiles = tempfile::tempdir().unwrap();
    let left = profiles.path().join(READS_DIR).join("left-behind");
    std::fs::create_dir_all(&left).unwrap();
    std::fs::write(left.join("Cookies"), "x").unwrap();
    let workspace = profiles.path().join("w");
    std::fs::create_dir_all(&workspace).unwrap();
    let _manager = BrowserManager::with_launcher(
        settings(profiles.path()),
        BTreeMap::new(),
        Arc::new(Browser::new()),
    );
    assert!(!profiles.path().join(READS_DIR).exists());
    assert!(workspace.exists(), "workspace profiles stay");
}

/// P53 keeps the host Chromium older than the release's minimum, or one whose
/// version cannot be read, from starting: a page read, which starts its own
/// fresh browser from the same executable, is refused with the same reason
/// as the browser tools, before anything is launched.
#[tokio::test]
async fn a_page_read_is_refused_on_a_chromium_older_than_the_minimum() {
    for (found, said) in [
        (Ok("120.0.6099.109"), "120.0.6099.109"),
        (
            Err("--version printed nothing"),
            "--version printed nothing",
        ),
    ] {
        let f = Fixture::new();
        *f.browser.version.lock().unwrap() = found
            .map(|text| ChromiumVersion::parse(text).unwrap())
            .map_err(str::to_owned);
        let error = f
            .read("s", json!({ "url": PAGE }))
            .await
            .unwrap()
            .unwrap_err();
        assert_eq!((error.status, &*error.code), (503, "runner_unavailable"));
        assert!(
            error.message.starts_with("Could not start the browser: ")
                && error.message.contains(said)
                && error.message.contains(CHROMIUM_MINIMUM),
            "{}",
            error.message
        );
        assert!(!error.message.contains('\n'));
        assert_eq!(f.browser.launches(), 0, "no browser was started");
        assert_eq!(f.browser.navigations.load(Ordering::SeqCst), 0);
        assert_eq!(f.left(), 0, "the fresh profile is removed");
        // The browser tools of the same node say the same.
        let tools = f
            .manager
            .handle(target("s"), "snapshot".into(), json!({}))
            .await
            .unwrap_err();
        assert_eq!(tools.message, error.message);
        assert_eq!(f.browser.launches(), 0);
        f.manager.shutdown().await;
    }
}

/// A Chromium at or above the minimum reads pages as before.
#[tokio::test]
async fn a_page_read_works_on_a_chromium_at_or_above_the_minimum() {
    for found in [CHROMIUM_MINIMUM, "131.0.6778.85", "140.0.1.2", "999.0.0.0"] {
        let f = Fixture::new();
        *f.browser.version.lock().unwrap() = Ok(ChromiumVersion::parse(found).unwrap());
        let page = f.read("s", json!({ "url": PAGE })).await.unwrap().unwrap();
        assert_eq!(page["finalUrl"], LANDED, "{found}");
        assert_eq!(f.browser.launches(), 1, "{found}");
        f.manager.shutdown().await;
    }
}
