//! The Gateway's and the node's logger: one JSON object per line on stderr,
//! like the TS programs' logger (pino levels: 30 info, 40 warn, 50 error),
//! and, with `PIRC_LOG_DIR`, the same line in a rotated file ([`file`]).
//!
//! `level`, `time` and `msg` come first; the other fields are optional. A
//! line holds only ids, states, error codes, counts, sizes, durations and
//! provider and model names: never conversation text, prompts, tool
//! arguments or output, file contents or names, keys, tokens, header values,
//! URLs, user names or addresses.

mod file;

pub use file::FileLog;

use std::collections::HashMap;
use std::future::Future;
use std::io::Write as _;
use std::path::Path;
use std::pin::Pin;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::task::{Context, Poll};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde_json::{Map, Value};

const INFO: u8 = 30;
const WARN: u8 = 40;
const ERROR: u8 = 50;

/// The longest id field.
const ID_MAX_CHARS: usize = 200;
/// The longest provider or model name field.
const NAME_MAX_CHARS: usize = 200;
/// The longest error code field.
const CODE_MAX_CHARS: usize = 64;

/// What [`safe_id`] writes for a value that is not an id.
const NOT_AN_ID: &str = "invalid";

/// One line being built. Nothing is written until [`Line::emit`].
#[must_use = "a line is written only by `emit`"]
pub struct Line {
    level: u8,
    message: String,
    fields: Map<String, Value>,
}

/// An info line for the event `name`.
pub fn info_event(name: &'static str, message: impl Into<String>) -> Line {
    Line::new(INFO, message).event(name)
}

/// A warning line for the event `name`.
pub fn warn_event(name: &'static str, message: impl Into<String>) -> Line {
    Line::new(WARN, message).event(name)
}

/// An error line for the event `name`.
pub fn error_event(name: &'static str, message: impl Into<String>) -> Line {
    Line::new(ERROR, message).event(name)
}

impl Line {
    fn new(level: u8, message: impl Into<String>) -> Self {
        Self {
            level,
            message: message.into(),
            fields: Map::new(),
        }
    }

    fn event(self, name: &'static str) -> Self {
        self.field("event", name)
    }

    /// A number, a flag or a fixed text of the program's own.
    pub fn field(mut self, key: &'static str, value: impl Into<Value>) -> Self {
        self.fields.insert(key.to_owned(), value.into());
        self
    }

    /// An id: see [`safe_id`].
    pub fn id(self, key: &'static str, value: impl AsRef<str>) -> Self {
        let value = safe_id(value.as_ref()).to_owned();
        self.field(key, value)
    }

    /// An id, when there is one.
    pub fn maybe_id(self, key: &'static str, value: Option<impl AsRef<str>>) -> Self {
        match value {
            Some(value) => self.id(key, value),
            None => self,
        }
    }

    /// A provider or model name, from a configuration or a node: cut short
    /// and without control characters.
    pub fn name(self, key: &'static str, value: impl AsRef<str>) -> Self {
        let value: String = value
            .as_ref()
            .chars()
            .filter(|c| !c.is_control())
            .take(NAME_MAX_CHARS)
            .collect();
        self.field(key, value)
    }

    /// An error code. Anything that is not one (a sentence, say) is written
    /// as `other`.
    pub fn code(self, value: &str) -> Self {
        let code = !value.is_empty()
            && value.len() <= CODE_MAX_CHARS
            && value
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"_.-".contains(&b));
        let value = if code { value } else { "other" }.to_owned();
        self.field("code", value)
    }

    /// `durationMs`.
    pub fn duration(self, value: Duration) -> Self {
        self.field("durationMs", millis(value))
    }

    /// Write the line. A line inside [`with_request`] also carries
    /// `request`.
    pub fn emit(self) {
        write(self.render());
    }

    /// The line's JSON, for a program that writes it itself ([`FileLog`]).
    pub fn render(mut self) -> String {
        if !self.fields.contains_key("request")
            && let Some(request) = current_request()
        {
            self.fields
                .insert("request".to_owned(), Value::String(request.to_string()));
        }
        let mut object = Map::new();
        object.insert("level".to_owned(), self.level.into());
        object.insert("time".to_owned(), now_ms().into());
        object.insert("msg".to_owned(), Value::String(self.message));
        object.extend(self.fields);
        Value::Object(object).to_string()
    }

    /// [`Line::emit`], at most once per `interval` for each `reason` and
    /// `subject` (see [`Limiter`]).
    pub fn emit_limited(self, reason: &'static str, subject: &str, interval: Duration) {
        if allowed(reason, subject, interval) {
            self.emit();
        }
    }
}

pub fn info(message: &str) {
    Line::new(INFO, message).emit();
}

pub fn warn(message: &str) {
    Line::new(WARN, message).emit();
}

pub fn error(message: &str) {
    Line::new(ERROR, message).emit();
}

/// `text` with what it quotes left out: a parser's error can quote the
/// value it refused.
pub fn without_values(text: &str) -> String {
    let mut out = String::new();
    let mut quoted = false;
    let mut escaped = false;
    for c in text.chars() {
        match c {
            '"' if !escaped => {
                out.push('"');
                if !quoted {
                    out.push_str("...");
                }
                quoted = !quoted;
            }
            _ if quoted => escaped = c == '\\' && !escaped,
            _ => out.push(c),
        }
    }
    out
}

/// The kind of an I/O error as a code. Its text can name a path.
pub fn io_code(error: &std::io::Error) -> &'static str {
    use std::io::ErrorKind;
    match error.kind() {
        ErrorKind::NotFound => "not_found",
        ErrorKind::PermissionDenied => "permission_denied",
        ErrorKind::AlreadyExists => "already_exists",
        ErrorKind::StorageFull => "storage_full",
        ErrorKind::ReadOnlyFilesystem => "read_only_filesystem",
        ErrorKind::QuotaExceeded => "quota_exceeded",
        ErrorKind::DirectoryNotEmpty => "directory_not_empty",
        ErrorKind::TimedOut => "timeout",
        ErrorKind::WouldBlock => "would_block",
        ErrorKind::BrokenPipe => "broken_pipe",
        ErrorKind::ConnectionRefused => "connection_refused",
        ErrorKind::ConnectionReset => "connection_reset",
        ErrorKind::InvalidData => "invalid_data",
        ErrorKind::OutOfMemory => "out_of_memory",
        _ => "io_error",
    }
}

/// `value` when it looks like an id (ASCII letters, digits, `-_.:`, at most
/// 200 characters), else `invalid`: an id a client chose cannot carry text
/// into the log.
pub fn safe_id(value: &str) -> &str {
    let id = !value.is_empty()
        && value.len() <= ID_MAX_CHARS
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-_.:".contains(&b));
    if id { value } else { NOT_AN_ID }
}

/// The milliseconds of `value`.
pub fn millis(value: Duration) -> u64 {
    u64::try_from(value.as_millis()).unwrap_or(u64::MAX)
}

/// The class of a model error text, and the HTTP status it names. The text
/// itself is never logged: it may quote a request.
pub fn model_error_class(text: &str) -> (&'static str, Option<u16>) {
    // What the provider said about itself does not class the failure.
    let text = text
        .split_once(" Provider said: ")
        .map_or(text, |(own, _)| own);
    let lower = text.to_ascii_lowercase();
    let status = lower.match_indices("http ").find_map(|(at, found)| {
        let digits = lower.get(at + found.len()..at + found.len() + 3)?;
        digits
            .parse::<u16>()
            .ok()
            .filter(|status| (400..600).contains(status))
    });
    let has = |words: &[&str]| words.iter().any(|word| lower.contains(word));
    let class = if has(&["context window", "context length", "context_length"]) {
        "context_window_exceeded"
    } else if status.is_some() {
        "http_error"
    } else if has(&["rate limit", "rate_limit", "overloaded"]) {
        "rate_limited"
    } else if has(&["timed out", "timeout"]) {
        "timeout"
    } else if has(&["network", "econnreset", "econnrefused", "unable to connect"]) {
        "network"
    } else {
        "model_error"
    };
    (class, status)
}

/// Milliseconds since the epoch: a line's `time`.
pub fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, millis)
}

/// The number of live [`Capture`]s, so that a line costs no lock without one.
static CAPTURES: AtomicUsize = AtomicUsize::new(0);
static CAPTURED: Mutex<Vec<String>> = Mutex::new(Vec::new());

/// The lines written while it lives, by any thread, for tests.
pub struct Capture {
    from: usize,
}

/// Start keeping the lines.
pub fn capture() -> Capture {
    let captured = CAPTURED.lock().unwrap_or_else(PoisonError::into_inner);
    CAPTURES.fetch_add(1, Ordering::SeqCst);
    Capture {
        from: captured.len(),
    }
}

impl Capture {
    /// The lines written since the capture began.
    pub fn lines(&self) -> Vec<String> {
        let captured = CAPTURED.lock().unwrap_or_else(PoisonError::into_inner);
        captured.get(self.from..).unwrap_or_default().to_vec()
    }
}

impl Drop for Capture {
    fn drop(&mut self) {
        let mut captured = CAPTURED.lock().unwrap_or_else(PoisonError::into_inner);
        if CAPTURES.fetch_sub(1, Ordering::SeqCst) == 1 {
            captured.clear();
        }
    }
}

fn write(line: String) {
    if CAPTURES.load(Ordering::SeqCst) > 0 {
        CAPTURED
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(line.clone());
    }
    // A closed stderr must not stop the program (`eprintln!` panics).
    let _ = writeln!(std::io::stderr().lock(), "{line}");
    file::append(line);
}

/// Also append every line to `name` in `dir` (`PIRC_LOG_DIR`), from now on.
/// A directory or file that cannot be used is reported once on stderr and the
/// program runs on. The first call wins.
pub fn init_file(dir: Option<&Path>, name: &str) {
    if let Some(dir) = dir {
        file::init(dir, name);
    }
}

/// From now on, a panic of this program is also a line: where it happened,
/// never its message, which can quote what the program was working on. Rust's
/// own report still goes to stderr alone. The line is in the file before the
/// hook returns: a panic of the main thread ends the program.
pub fn log_panics() {
    let report = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |panic| {
        report(panic);
        panic_line(panic.location()).emit();
        // The log thread cannot wait for itself.
        if std::thread::current().name() != Some(file::WRITER) {
            flush();
        }
    }));
}

fn panic_line(place: Option<&std::panic::Location<'_>>) -> Line {
    let line = error_event("panic", "the program panicked");
    match place {
        Some(place) => line.field(
            "at",
            format!(
                "{}:{}:{}",
                source_path(place.file()),
                place.line(),
                place.column()
            ),
        ),
        None => line,
    }
}

/// A source file's path without what names the machine it was built on (a
/// user's home, a registry checkout).
pub fn source_path(path: &str) -> String {
    if let Some((_, rest)) = path.split_once("/registry/src/") {
        return rest
            .split_once('/')
            .map_or(rest, |(_, file)| file)
            .to_owned();
    }
    if let Some(rest) = path.strip_prefix("/rustc/") {
        return rest
            .split_once('/')
            .map_or(rest, |(_, file)| file)
            .to_owned();
    }
    if !path.starts_with('/') {
        return path.to_owned();
    }
    if let Some(at) = path.rfind("/crates/") {
        return path[at + 1..].to_owned();
    }
    let parts: Vec<&str> = path.split('/').collect();
    parts[parts.len().saturating_sub(3)..].join("/")
}

/// Wait (briefly) until the lines so far are in the file: before the program
/// ends.
pub fn flush() {
    file::flush();
}

/// How many (reason, subject) pairs the limiter remembers at once.
const LIMITED_KEYS_MAX: usize = 256;

/// Remembers when each (reason, subject) pair was last logged.
#[derive(Default)]
pub struct Limiter {
    last: HashMap<(&'static str, String), Instant>,
}

impl Limiter {
    /// True when this reason has not been logged for this subject within
    /// `interval`; the call counts as the logging. Subjects can come from a
    /// request, so past `LIMITED_KEYS_MAX` pairs they share one entry per
    /// reason: a flood of made-up subjects cannot hide another reason.
    pub fn allow(
        &mut self,
        reason: &'static str,
        subject: &str,
        interval: Duration,
        now: Instant,
    ) -> bool {
        let mut key = (reason, subject.to_owned());
        if !self.last.contains_key(&key) && self.last.len() >= LIMITED_KEYS_MAX {
            self.last
                .retain(|_, at| now.saturating_duration_since(*at) < interval);
            if self.last.len() >= LIMITED_KEYS_MAX {
                key.1.clear();
            }
        }
        match self.last.get(&key) {
            Some(at) if now.saturating_duration_since(*at) < interval => false,
            _ => {
                self.last.insert(key, now);
                true
            }
        }
    }
}

fn allowed(reason: &'static str, subject: &str, interval: Duration) -> bool {
    static LIMITER: Mutex<Option<Limiter>> = Mutex::new(None);
    LIMITER
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get_or_insert_with(Limiter::default)
        .allow(reason, subject, interval, Instant::now())
}

/// A warning logged at most once per `interval` for each `reason` and
/// `subject` (a node id, say): other reasons and other subjects log on their
/// own clocks.
pub fn warn_limited(reason: &'static str, subject: &str, interval: Duration, message: &str) {
    if allowed(reason, subject, interval) {
        warn(message);
    }
}

/// The header a client names its request with, and the Gateway answers with.
pub const REQUEST_ID_HEADER: &str = "x-pirc-request-id";

/// `^[a-z0-9]{8,32}$`: the only request ids that are ever logged.
pub fn valid_request_id(value: &str) -> bool {
    (8..=32).contains(&value.len())
        && value
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
}

thread_local! {
    static REQUEST: std::cell::RefCell<Option<Arc<str>>> = const { std::cell::RefCell::new(None) };
}

/// The request id of the [`with_request`] future being polled.
pub fn current_request() -> Option<Arc<str>> {
    REQUEST.with(|request| request.borrow().clone())
}

/// `future`, whose lines carry `request` as their `request` field. Lines of a
/// task it spawns do not, unless that future is wrapped too.
pub fn with_request<F: Future>(request: Option<Arc<str>>, future: F) -> WithRequest<F> {
    WithRequest {
        request,
        future: Box::pin(future),
    }
}

/// See [`with_request`].
pub struct WithRequest<F> {
    request: Option<Arc<str>>,
    future: Pin<Box<F>>,
}

impl<F: Future> Future for WithRequest<F> {
    type Output = F::Output;

    fn poll(mut self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<F::Output> {
        /// Puts the thread's earlier id back, after a panic too.
        struct Restore(Option<Arc<str>>);
        impl Drop for Restore {
            fn drop(&mut self) {
                REQUEST.with(|request| *request.borrow_mut() = self.0.take());
            }
        }
        let request = self.request.clone();
        let _restore = Restore(REQUEST.with(|current| current.replace(request)));
        self.future.as_mut().poll(context)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(capture: &Capture, message: &str) -> Value {
        let found: Vec<Value> = capture
            .lines()
            .iter()
            .map(|line| serde_json::from_str::<Value>(line).unwrap())
            .filter(|line| line["msg"] == message)
            .collect();
        assert_eq!(found.len(), 1, "{message}");
        found[0].clone()
    }

    #[test]
    fn level_time_and_msg_come_first_and_fields_follow() {
        let capture = capture();
        warn_event("run_ended", "a run ended here")
            .id("run", "run_1")
            .maybe_id("command", None::<&str>)
            .duration(Duration::from_millis(12))
            .emit();
        error("a plain sentence here");
        let fields = line(&capture, "a run ended here");
        let keys: Vec<&str> = fields.as_object().unwrap().keys().map(|k| &**k).collect();
        assert_eq!(keys, ["level", "time", "msg", "event", "run", "durationMs"]);
        assert_eq!(fields["level"], 40);
        assert_eq!(fields["durationMs"], 12);
        let plain = line(&capture, "a plain sentence here");
        assert_eq!(plain.as_object().unwrap().len(), 3);
        assert_eq!(plain["level"], 50);
    }

    #[test]
    fn ids_and_codes_cannot_carry_text() {
        assert_eq!(safe_id("session_1:a.b-c"), "session_1:a.b-c");
        for text in ["", "two words", "a/b", "é", &"a".repeat(201)] {
            assert_eq!(safe_id(text), "invalid", "{text:?}");
        }
        let capture = capture();
        info_event("x", "codes are fixed words")
            .code("Please read my secret")
            .emit();
        assert_eq!(line(&capture, "codes are fixed words")["code"], "other");
    }

    #[test]
    fn model_errors_are_classes_and_statuses() {
        for (text, expected) in [
            ("Model request failed (HTTP 503)", ("http_error", Some(503))),
            (
                "Model context window exceeded",
                ("context_window_exceeded", None),
            ),
            ("Model rate limit exceeded", ("rate_limited", None)),
            ("Model request timed out", ("timeout", None)),
            ("Model network request failed", ("network", None)),
            ("something a provider said", ("model_error", None)),
            ("HTTP é", ("model_error", None)),
        ] {
            assert_eq!(model_error_class(text), expected, "{text}");
        }
    }

    #[test]
    fn request_ids_are_short_lowercase_words() {
        assert!(valid_request_id("abcd1234"));
        assert!(valid_request_id(&"a".repeat(32)));
        for bad in [
            "abcd123",
            &"a".repeat(33),
            "ABCD1234",
            "abcd 1234",
            "abcd-1234",
        ] {
            assert!(!valid_request_id(bad), "{bad}");
        }
    }

    #[test]
    fn lines_inside_a_request_carry_its_id() {
        let capture = capture();
        let mut future = with_request(Some("abcdefgh1234".into()), async {
            info("inside one request");
        });
        let mut context = Context::from_waker(std::task::Waker::noop());
        assert!(Pin::new(&mut future).poll(&mut context).is_ready());
        info("outside every request");
        assert_eq!(
            line(&capture, "inside one request")["request"],
            "abcdefgh1234"
        );
        assert!(
            line(&capture, "outside every request")
                .get("request")
                .is_none()
        );
    }

    #[test]
    fn each_reason_and_subject_has_its_own_clock() {
        let minute = Duration::from_secs(60);
        let start = Instant::now();
        let mut limiter = Limiter::default();
        assert!(limiter.allow("credentials", "a", minute, start));
        assert!(!limiter.allow("credentials", "a", minute, start + Duration::from_secs(3)));
        // Another reason, or another node, is not held back by it.
        assert!(limiter.allow("protocol", "a", minute, start + Duration::from_secs(3)));
        assert!(limiter.allow("credentials", "b", minute, start + Duration::from_secs(3)));
        // After the interval the same pair logs again.
        assert!(limiter.allow("credentials", "a", minute, start + minute));
    }

    #[test]
    fn made_up_subjects_cannot_hide_another_reason() {
        let minute = Duration::from_secs(60);
        let start = Instant::now();
        let mut limiter = Limiter::default();
        for index in 0..LIMITED_KEYS_MAX * 2 {
            limiter.allow("credentials", &format!("node-{index}"), minute, start);
        }
        assert!(limiter.last.len() <= LIMITED_KEYS_MAX + 1);
        assert!(limiter.allow("protocol", "real", minute, start));
        assert!(!limiter.allow("protocol", "real", minute, start));
    }

    #[test]
    fn a_panic_is_a_line_with_its_place_and_not_its_message() {
        log_panics();
        let captured = capture();
        let thread = std::thread::spawn(|| panic!("private words of a message"));
        let line = line!() - 1;
        assert!(thread.join().is_err());
        let _ = std::panic::take_hook();
        let lines = captured.lines();
        let found = lines
            .iter()
            .find(|line| line.contains(r#""event":"panic""#))
            .expect("a line for the panic");
        assert!(found.contains(&format!("src/lib.rs:{line}:")), "{found}");
        assert!(found.contains(r#""level":50"#), "{found}");
        assert!(!lines.join("\n").contains("private words"));
    }

    /// Set for the copy of this test program that the next test starts.
    const PANIC_DIR: &str = "PIRC_LOG_TEST_PANIC_DIR";

    /// The program of the next test: a log file whose thread is behind, then a
    /// panic and an end that waits for nothing.
    #[test]
    fn a_program_that_panics_and_ends() {
        let Some(dir) = std::env::var_os(PANIC_DIR) else {
            return;
        };
        let dir = Path::new(&dir);
        init_file(Some(dir), "panic.jsonl");
        log_panics();
        for _ in 0..3000 {
            info("a line ahead of the panic");
        }
        // Held by another writer, so the log thread cannot go on: its own
        // panic must not wait for it.
        let held = std::fs::File::open(dir.join("panic.jsonl")).unwrap();
        held.lock().unwrap();
        info("one more line behind the lock");
        let started = Instant::now();
        let writer = std::thread::Builder::new()
            .name(file::WRITER.to_owned())
            .spawn(|| panic!("in the log thread"))
            .unwrap();
        assert!(writer.join().is_err());
        assert!(started.elapsed() < Duration::from_secs(1));
        held.unlock().unwrap();
        assert!(std::panic::catch_unwind(|| panic!("in any thread")).is_err());
        std::process::exit(0);
    }

    #[test]
    fn a_panic_s_line_is_in_the_file_when_the_program_ends() {
        let dir = std::env::temp_dir().join(format!("pirc-log-panic-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let status = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "tests::a_program_that_panics_and_ends"])
            .env(PANIC_DIR, &dir)
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()
            .unwrap();
        assert!(status.success());
        let text = std::fs::read_to_string(dir.join("panic.jsonl")).unwrap();
        // Both panics, the second as the last line.
        assert!(
            text.lines().last().unwrap().contains(r#""event":"panic""#),
            "{}",
            text.lines().count()
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
