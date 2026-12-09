//! A page read (`read`, plans/security.md Step 3b): the page loaded in a
//! fresh browser made for this one read, its accessibility-tree text and
//! its links, for the external content reader.
//!
//! Each read starts its own Chromium on a new, empty profile directory
//! (`<profiles>/reads.d/<uuid>`, 0700): no cookies, storage or logins of a
//! workspace, a pot or an earlier read. It goes through the same launcher
//! and the same host guard ([`super::LazyHosts`]) as every other page, so
//! the same private-host filtering and egress rules apply. Downloads are
//! denied (as in every context) and permission requests are refused
//! without a prompt ([`DENY_PERMISSION_PROMPTS`]). The session's own tab
//! and profile are never touched.
//!
//! The browser is closed and its directory removed when the read ends:
//! after a result, an error or an abort, and by a drop guard otherwise.
//! The directory is removed only once the browser's process has exited, so
//! nothing writes into it afterwards; a browser that does not exit in time
//! leaves it to the sweep of `reads.d` at the node's next start.
//! At most [`READS_IN_FLIGHT_MAX`] reads run on the node at a time; a
//! session's close and the node's shutdown abort its reads.
//!
//! A Chromium older than the release's minimum, or one whose version cannot
//! be read, is not started for a read either (P53, the same check as a
//! profile's launch): the read fails with 503 `runner_unavailable` and the
//! reason, before any page is loaded.
//!
//! The whole result (text and links) goes to the runner, which keeps it
//! from the agent unless the agent asked for the page itself (`raw`).

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use pirc_protocol::reader::{
    READER_LINK_MAX_CHARS, READER_LOAD_TIMEOUT_MS, READER_PAGE_LINKS_MAX, READER_TEXT_MAX_CHARS,
};
use serde_json::{Value, json};
use tokio::task::JoinHandle;

use super::seam::{ContextRef, PageRef};
use super::{Inner, OpError, OpResult, Signal, closing_error};
use crate::browser::BrowserTarget;
use crate::browser::engine::context::CLOSE_GRACE;
use crate::browser::engine::launch::DENY_PERMISSION_PROMPTS;
use crate::browser::hosts::blocked_error;
use crate::browser::util::{arg, check_url, clean_error, clip, int_arg};
use crate::error::{ApiError, ApiResult};

pub use pirc_protocol::reader::READS_IN_FLIGHT_MAX;

/// The browser operation of a page read.
pub const READ_OP: &str = "read";
/// The directory under the profiles directory that holds the reads' fresh
/// profiles. The `.` keeps it apart from every workspace profile name.
pub const READS_DIR: &str = "reads.d";
/// How long the accessibility tree may take once the page loaded.
const TEXT_TIMEOUT: Duration = Duration::from_secs(10);
/// How long one frame's links may take.
const LINKS_TIMEOUT: Duration = Duration::from_secs(5);
/// The longest page title sent on (cut, without a note).
pub const PAGE_TITLE_MAX_CHARS: usize = 300;
/// How long a read's browser may take to close: longer than
/// [`CLOSE_GRACE`], after which closing kills the browser and waits for it
/// to exit.
const READ_CLOSE_TIMEOUT: Duration = Duration::from_secs(CLOSE_GRACE.as_secs() + 10);
/// How long a browser that did not close in time may take to exit once it
/// is dropped (which kills it).
const READ_EXIT_TIMEOUT: Duration = Duration::from_secs(5);
/// What ends a page text cut at [`READER_TEXT_MAX_CHARS`].
pub const TEXT_CUT_NOTE: &str =
    "\n\n[The page text is longer and was cut here; the rest was not read.]";

/// One frame's absolute `http(s)` link targets (`a.href`, `area.href`),
/// without repeats, at most [`READER_PAGE_LINKS_MAX`] of at most
/// [`READER_LINK_MAX_CHARS`] (longer ones are left out, never cut). An SVG
/// `<a>`'s `href` is not a string and is left out.
fn links_script() -> String {
    format!(
        "() => {{
  const out = [];
  const seen = new Set();
  for (const a of document.querySelectorAll('a[href], area[href]')) {{
    const href = a.href;
    if (typeof href !== 'string' || href.length > {READER_LINK_MAX_CHARS} || seen.has(href)
        || !/^https?:\\/\\//i.test(href))
      continue;
    seen.add(href);
    out.push(href);
    if (out.length >= {READER_PAGE_LINKS_MAX})
      break;
  }}
  return out;
}}"
    )
}

/// Every frame's links in frame order, as the reader may see them: `http(s)`,
/// at most [`READER_LINK_MAX_CHARS`] characters (a longer one is left out:
/// a cut link is not in the page), each once, at most
/// [`READER_PAGE_LINKS_MAX`].
pub fn page_links(frames: impl IntoIterator<Item = Vec<String>>) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    let mut out = Vec::new();
    for link in frames.into_iter().flatten() {
        if out.len() >= READER_PAGE_LINKS_MAX {
            break;
        }
        let lower = link.get(..8).unwrap_or(&link).to_ascii_lowercase();
        let web = lower.starts_with("http://") || lower.starts_with("https://");
        if web && link.chars().count() <= READER_LINK_MAX_CHARS && seen.insert(link.clone()) {
            out.push(link);
        }
    }
    out
}

/// The text the reader gets: `text` itself, or, when it is longer than
/// [`READER_TEXT_MAX_CHARS`] characters, its start and [`TEXT_CUT_NOTE`],
/// together exactly that long.
pub fn reader_text(text: &str) -> String {
    if text.chars().count() <= READER_TEXT_MAX_CHARS {
        return text.to_owned();
    }
    let kept = READER_TEXT_MAX_CHARS - TEXT_CUT_NOTE.chars().count();
    let end = text
        .char_indices()
        .nth(kept)
        .map_or(text.len(), |(at, _)| at);
    format!("{}{TEXT_CUT_NOTE}", &text[..end])
}

/// The agent's answer to a raw read (`raw: true`) of `page` (a `read`
/// result): the page's text clipped by `args.offset`/`args.maxChars` (as
/// `web_fetch`'s content), marked untrusted. Every page of a raw read is a
/// new load in a new fresh browser, so pages may differ between calls.
pub fn raw_answer(requested: &str, page: &Value, args: &Value) -> Value {
    let text = page["text"].as_str().unwrap_or_default();
    let clipped = clip(
        text,
        int_arg(arg(args, "offset"), 0, 0, 1_000_000_000) as usize,
        int_arg(
            arg(args, "maxChars"),
            super::ops::FETCH_CHARS,
            1_000,
            super::ops::MAX_CHARS,
        ) as usize,
    );
    json!({
        "url": requested,
        "finalUrl": page["finalUrl"],
        "title": page["title"],
        "text": clipped.content,
        "offset": clipped.offset,
        "totalChars": clipped.total_chars,
        "truncated": clipped.truncated,
        "untrusted": true,
    })
}

/// The first `max` characters of `text`.
fn first_chars(text: &str, max: usize) -> &str {
    text.char_indices()
        .nth(max)
        .map_or(text, |(at, _)| &text[..at])
}

fn aborted() -> ApiError {
    ApiError::new(499, "aborted", "Aborted")
}

/// A read in progress, as close and shutdown see it.
pub(super) struct ActiveRead {
    pub(super) session: String,
    pub(super) signal: Signal,
}

/// A read's entry in the manager's state, removed on drop.
struct Registered {
    inner: Arc<Inner>,
    id: u64,
}

impl Drop for Registered {
    fn drop(&mut self) {
        self.inner.lock().reads.remove(&self.id);
    }
}

/// A read's fresh browser and its profile directory. [`FreshRead::finish`]
/// closes the browser (one still starting is waited for) and then removes
/// the directory; dropped unfinished, it does the same in the background.
pub(super) struct FreshRead {
    dir: PathBuf,
    launching: Option<JoinHandle<Result<ContextRef, String>>>,
    context: Option<ContextRef>,
    finished: bool,
}

impl FreshRead {
    /// `<profiles>/reads.d/<uuid>`, created 0700 and empty.
    fn create(profiles: &Path) -> ApiResult<Self> {
        use std::os::unix::fs::DirBuilderExt as _;
        let reads = profiles.join(READS_DIR);
        let io = |error: std::io::Error| ApiError::new(500, "browser_error", error.to_string());
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&reads)
            .map_err(io)?;
        let dir = reads.join(crate::util::uuid());
        std::fs::DirBuilder::new()
            .mode(0o700)
            .create(&dir)
            .map_err(io)?;
        Ok(Self {
            dir,
            launching: None,
            context: None,
            finished: false,
        })
    }

    fn cleanup(&mut self) -> impl Future<Output = ()> + Send + 'static {
        let launching = self.launching.take();
        let context = self.context.take();
        let dir = self.dir.clone();
        async move {
            let mut contexts: Vec<ContextRef> = context.into_iter().collect();
            if let Some(launching) = launching
                && let Ok(Ok(context)) = launching.await
            {
                contexts.push(context);
            }
            let mut exited = true;
            for context in contexts {
                let gone = context.exited();
                let _ = tokio::time::timeout(READ_CLOSE_TIMEOUT, async {
                    context.close().await;
                    context.closed().await;
                })
                .await;
                // The last reference: dropping it kills a browser that is
                // still running.
                drop(context);
                exited &= tokio::time::timeout(READ_EXIT_TIMEOUT, gone).await.is_ok();
            }
            // Never while the browser may still write into it.
            if exited {
                let _ = std::fs::remove_dir_all(&dir);
            } else {
                crate::log::warn(&format!(
                    "a page read's browser did not exit; {} is removed at the next start",
                    dir.display()
                ));
            }
        }
    }

    /// Close and remove, outside the request's effect scope: a fenced
    /// session must not keep its read's browser alive.
    async fn finish(mut self) {
        self.finished = true;
        let _ = tokio::spawn(self.cleanup()).await;
    }
}

impl Drop for FreshRead {
    fn drop(&mut self) {
        if self.finished {
            return;
        }
        let cleanup = self.cleanup();
        match tokio::runtime::Handle::try_current() {
            Ok(runtime) => {
                runtime.spawn(cleanup);
            }
            Err(_) => {
                let _ = std::fs::remove_dir_all(&self.dir);
            }
        }
    }
}

impl Inner {
    /// `read(url)` for `target`'s session: `{url, finalUrl, title, status,
    /// text, links}` of the page, loaded in a fresh browser.
    pub(super) async fn read(
        self: &Arc<Self>,
        target: &BrowserTarget,
        args: &Value,
        signal: &Signal,
    ) -> ApiResult<Value> {
        let url = check_url(arg(args, "url"))?;
        // Known from now on: a close aborts a read still waiting for its
        // turn as well as a running one.
        let _registered = self.register_read(&target.session_id, signal)?;
        // Refused before anything starts; the navigation checks again.
        let hosts = self.hosts();
        let blocked = tokio::select! {
            biased;
            () = signal.wait() => return Err(aborted()),
            blocked = hosts.blocked_reason(&url) => blocked,
        };
        if let Some(reason) = blocked {
            return Err(blocked_error(&url, &reason));
        }
        let _slot = tokio::select! {
            biased;
            () = signal.wait() => return Err(aborted()),
            slot = self.read_slots.clone().acquire_owned() => slot
                .map_err(|_| ApiError::runner_unavailable("The node is shutting down"))?,
        };
        crate::browser::effects::check()?;
        let mut fresh = FreshRead::create(&self.settings.profiles_dir)?;
        let result = tokio::select! {
            biased;
            () = signal.wait() => Err(aborted().into()),
            result = self.load(&mut fresh, &url, args) => result,
        };
        fresh.finish().await;
        result.map_err(|error| match error {
            OpError::Api(error) => error,
            OpError::Engine(error) => {
                ApiError::new(400, "browser_error", clean_error(&error.message))
            }
        })
    }

    /// Note the read so that its session's close (and shutdown) aborts it;
    /// refused once that close has begun.
    fn register_read(self: &Arc<Self>, session: &str, signal: &Signal) -> ApiResult<Registered> {
        let mut state = self.lock();
        if state.closing {
            return Err(ApiError::runner_unavailable("The node is shutting down"));
        }
        if state.closing_sessions.contains(session) {
            return Err(closing_error());
        }
        let id = self.next_seq();
        state.reads.insert(
            id,
            ActiveRead {
                session: session.to_owned(),
                signal: signal.clone(),
            },
        );
        Ok(Registered {
            inner: self.clone(),
            id,
        })
    }

    async fn load(
        self: &Arc<Self>,
        fresh: &mut FreshRead,
        url: &str,
        args: &Value,
    ) -> OpResult<Value> {
        let Some(executable) = self.settings.executable.clone() else {
            return Err(ApiError::runner_unavailable(
                "No Chromium found on this node; set PIRC_BROWSER_EXECUTABLE",
            )
            .into());
        };
        // A Chromium older than this release's minimum is not started (P53),
        // by the same check as a profile's launch.
        if let Some(reason) = self.chromium_refusal(&executable).await {
            return Err(super::could_not_start(reason).into());
        }
        // Started outside the request's effect scope, as a profile's launch.
        let launching = self.launcher.launch(
            &executable,
            &fresh.dir,
            self.viewport(),
            self.env.clone(),
            self.hosts.clone(),
            &[DENY_PERMISSION_PROMPTS],
        );
        let launch = fresh.launching.insert(tokio::spawn(launching));
        let launched = launch
            .await
            .unwrap_or_else(|error| Err(super::panicked(error).message));
        fresh.launching = None;
        let context = launched.map_err(super::could_not_start)?;
        fresh.context = Some(context.clone());
        crate::browser::effects::check()?;
        let page = match context
            .pages()
            .into_iter()
            .find(|page| page.url() == "about:blank")
        {
            Some(page) => page,
            None => context.new_page().await?,
        };
        if let Some(guard) = crate::browser::effects::resource() {
            page.bind_resource(guard)?;
        }
        let status = self
            .goto_within(&page, url, Duration::from_millis(READER_LOAD_TIMEOUT_MS))
            .await?;
        super::ops::stay_on_origin(&page, url, args).await?;
        self.assert_allowed(&page).await?;
        let final_url = page.url();
        let title = page.title().await?;
        let text = page.aria_text(TEXT_TIMEOUT).await?;
        let links = self.links(&page).await;
        Ok(json!({
            "url": url,
            "finalUrl": final_url,
            "title": first_chars(&title, PAGE_TITLE_MAX_CHARS),
            "status": status,
            "text": text,
            "links": links,
        }))
    }

    /// [`page_links`] of every frame; a frame that fails gives none.
    async fn links(&self, page: &PageRef) -> Vec<String> {
        let script = links_script();
        let frames = page.frames();
        let found = futures_util::future::join_all(frames.iter().map(|frame| {
            let script = &script;
            async move {
                match tokio::time::timeout(LINKS_TIMEOUT, frame.evaluate(script)).await {
                    Ok(Ok(Value::Array(items))) => items
                        .into_iter()
                        .filter_map(|item| match item {
                            Value::String(link) => Some(link),
                            _ => None,
                        })
                        .collect(),
                    _ => Vec::new(),
                }
            }
        }))
        .await;
        page_links(found)
    }
}

#[cfg(test)]
mod cleanup_tests {
    use tokio::sync::watch;

    use super::*;
    use crate::browser::BoxFuture;
    use crate::browser::engine;
    use crate::browser::manager::seam::ContextApi;

    /// A browser whose close takes `close_takes` (forever when `None`); its
    /// process exits when the close ends or, if `exits_when_dropped`, when it
    /// is dropped.
    struct SlowContext {
        close_takes: Option<Duration>,
        exits_when_dropped: bool,
        exited: watch::Sender<bool>,
        closed: watch::Sender<bool>,
    }

    impl ContextApi for SlowContext {
        fn pages(&self) -> Vec<PageRef> {
            Vec::new()
        }
        fn new_page(&self) -> BoxFuture<'_, engine::Result<PageRef>> {
            unimplemented!()
        }
        fn closed(&self) -> BoxFuture<'_, ()> {
            let mut closed = self.closed.subscribe();
            Box::pin(async move {
                let _ = closed.wait_for(|closed| *closed).await;
            })
        }
        fn close(&self) -> BoxFuture<'_, ()> {
            Box::pin(async {
                match self.close_takes {
                    Some(takes) => tokio::time::sleep(takes).await,
                    None => std::future::pending().await,
                }
                self.exited.send_replace(true);
                self.closed.send_replace(true);
            })
        }
        fn exited(&self) -> BoxFuture<'static, ()> {
            let mut exited = self.exited.subscribe();
            Box::pin(async move {
                // A process that never exits stays running after the drop.
                if exited.wait_for(|exited| *exited).await.is_err() {
                    std::future::pending::<()>().await;
                }
            })
        }
    }

    impl Drop for SlowContext {
        fn drop(&mut self) {
            if self.exits_when_dropped {
                self.exited.send_replace(true);
            }
        }
    }

    /// A read whose browser is `context`, in a new directory under
    /// `profiles`, finishing in the background.
    fn finishing(profiles: &Path, context: SlowContext) -> (PathBuf, JoinHandle<()>) {
        let mut fresh = FreshRead::create(profiles).unwrap();
        std::fs::write(fresh.dir.join("Cookies"), "session=1").unwrap();
        fresh.context = Some(Arc::new(context));
        let dir = fresh.dir.clone();
        (dir, tokio::spawn(fresh.finish()))
    }

    fn slow(close_takes: Option<Duration>, exits_when_dropped: bool) -> SlowContext {
        SlowContext {
            close_takes,
            exits_when_dropped,
            exited: watch::channel(false).0,
            closed: watch::channel(false).0,
        }
    }

    async fn after(time: Duration) {
        tokio::time::sleep(time).await;
        // Let the cleanup run up to its next wait.
        for _ in 0..10 {
            tokio::task::yield_now().await;
        }
    }

    /// A browser that takes longer than [`CLOSE_GRACE`] to close keeps its
    /// directory until it has exited.
    #[tokio::test(start_paused = true)]
    async fn the_directory_outlives_a_slow_browser() {
        let profiles = tempfile::tempdir().unwrap();
        let (dir, cleanup) = finishing(
            profiles.path(),
            slow(Some(CLOSE_GRACE + Duration::from_secs(3)), false),
        );
        after(CLOSE_GRACE + Duration::from_secs(1)).await;
        assert!(dir.exists(), "the browser is still closing");
        cleanup.await.unwrap();
        assert!(!dir.exists());
    }

    /// A browser that never finishes closing is dropped (which kills it),
    /// and its directory is removed once it exited; one that does not exit
    /// even then keeps its directory, within a bounded wait.
    #[tokio::test(start_paused = true)]
    async fn a_browser_that_does_not_close_is_killed_first() {
        let profiles = tempfile::tempdir().unwrap();
        let (dir, cleanup) = finishing(profiles.path(), slow(None, true));
        after(READ_CLOSE_TIMEOUT - Duration::from_secs(1)).await;
        assert!(dir.exists());
        cleanup.await.unwrap();
        assert!(!dir.exists());

        let (dir, cleanup) = finishing(profiles.path(), slow(None, false));
        let started = tokio::time::Instant::now();
        cleanup.await.unwrap();
        assert_eq!(started.elapsed(), READ_CLOSE_TIMEOUT + READ_EXIT_TIMEOUT);
        assert!(dir.exists(), "left for the sweep at the next start");
    }
}
