//! The updater's lines in `updater.jsonl` under `PIRC_LOG_DIR`, besides what
//! it prints. What it prints is unchanged; the file gets the same message as
//! a JSON line, cut short and without what can name a user or carry a token.
//! Several updater processes can write at once ([`pirc_log::FileLog`]). A
//! directory or file that cannot be used is reported once and never stops an
//! update.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use pirc_log::FileLog;

/// The file's name in the log directory.
const NAME: &str = "updater.jsonl";
/// The longest message written.
const MAX_CHARS: usize = 500;

/// `println!`, and the line in the log file.
macro_rules! progress {
    ($level:ident, $($text:tt)*) => {{
        let text = format!($($text)*);
        println!("{text}");
        $crate::logfile::record($crate::logfile::Level::$level, &text);
    }};
}

/// `eprintln!`, and the line in the log file.
macro_rules! report {
    ($level:ident, $($text:tt)*) => {{
        let text = format!($($text)*);
        eprintln!("{text}");
        $crate::logfile::record($crate::logfile::Level::$level, &text);
    }};
}

#[derive(Clone, Copy)]
pub(crate) enum Level {
    Info,
    Warn,
    Error,
}

enum State {
    Unopened,
    Off,
    Open(FileLog),
}

/// One log file of this process.
struct Sink {
    dir: Option<PathBuf>,
    state: State,
}

impl Sink {
    /// `dir` is `PIRC_LOG_DIR`; unset or empty writes nothing.
    fn new(dir: Option<PathBuf>) -> Self {
        Self {
            dir: dir.filter(|dir| !dir.as_os_str().is_empty()),
            state: State::Unopened,
        }
    }

    /// Append, or say once why not.
    fn write(&mut self, level: Level, message: &str) -> Result<(), &'static str> {
        if matches!(self.state, State::Unopened) {
            let Some(dir) = self.dir.as_deref() else {
                self.state = State::Off;
                return Ok(());
            };
            self.state = State::Off;
            if !dir.is_absolute() {
                return Err("PIRC_LOG_DIR must be an absolute path");
            }
            self.state = State::Open(open(dir)?);
        }
        let State::Open(file) = &mut self.state else {
            return Ok(());
        };
        if file.append(&line(level, message)).is_err() {
            self.state = State::Off;
            return Err("the log file cannot be written");
        }
        Ok(())
    }
}

fn open(dir: &Path) -> Result<FileLog, &'static str> {
    FileLog::open(dir, NAME).map_err(|_| "the log file cannot be opened")
}

fn line(level: Level, message: &str) -> String {
    let message = scrubbed(message);
    let line = match level {
        Level::Info => pirc_log::info_event("updater", message),
        Level::Warn => pirc_log::warn_event("updater", message),
        Level::Error => pirc_log::error_event("updater", message),
    };
    line.field("pid", std::process::id()).render()
}

/// A word without what names a user or can be a credential.
fn scrubbed_word(word: &str) -> String {
    // A URL's query and its user part.
    if let Some((scheme, rest)) = word.split_once("://") {
        let rest = rest.split(['?', '#']).next().unwrap_or_default();
        let (host, path) = rest.split_once('/').unwrap_or((rest, ""));
        let host = host.rsplit_once('@').map_or(host, |(_, host)| host);
        let slash = if rest.contains('/') { "/" } else { "" };
        return format!("{scheme}://{host}{slash}{path}");
    }
    let mut word = word.to_owned();
    for home in ["/home/", "/Users/"] {
        if let Some(at) = word.find(home) {
            let name = at + home.len();
            let end = word[name..]
                .find(['/', ':', '"', '\'', ',', ')'])
                .map_or(word.len(), |end| name + end);
            word.replace_range(name..end, "...");
        }
    }
    // A long run without separators that is not a digest.
    let token = word.len() >= 40
        && !word.contains("sha256:")
        && !word.contains('/')
        && word.bytes().any(|b| b.is_ascii_uppercase())
        && word.bytes().any(|b| b.is_ascii_lowercase())
        && word.bytes().any(|b| b.is_ascii_digit());
    if token { "...".to_owned() } else { word }
}

/// The first line of `message`, scrubbed and cut to [`MAX_CHARS`].
fn scrubbed(message: &str) -> String {
    let mut lines = message.lines();
    let first = lines.next().unwrap_or_default();
    let mut out: String = first
        .split(' ')
        .map(scrubbed_word)
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .filter(|c| !c.is_control())
        .take(MAX_CHARS)
        .collect();
    let more = lines.count();
    if more > 0 {
        out.push_str(&format!(" ({more} more lines left out)"));
    }
    out
}

/// Write `message` to the log file, when one is configured.
pub(crate) fn record(level: Level, message: &str) {
    static SINK: Mutex<Option<Sink>> = Mutex::new(None);
    let problem = SINK
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get_or_insert_with(|| Sink::new(std::env::var_os("PIRC_LOG_DIR").map(PathBuf::from)))
        .write(level, message);
    if let Err(problem) = problem {
        eprintln!("pirc-updater: warning: {problem}; going on without it");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn two_writers_keep_every_line_whole() {
        let dir = tempfile::tempdir().unwrap();
        let logs = dir.path().join("logs");
        let writers: Vec<_> = ["one", "two"]
            .into_iter()
            .map(|who| {
                let logs = logs.clone();
                std::thread::spawn(move || {
                    let mut sink = Sink::new(Some(logs));
                    for index in 0..200 {
                        sink.write(Level::Info, &format!("{who} {index}")).unwrap();
                    }
                })
            })
            .collect();
        for writer in writers {
            writer.join().unwrap();
        }
        let text = std::fs::read_to_string(logs.join(NAME)).unwrap();
        let mut messages: Vec<String> = text
            .lines()
            .map(|line| {
                let line: serde_json::Value = serde_json::from_str(line).unwrap();
                assert_eq!(line["level"], 30);
                assert!(line["time"].is_u64() && line["pid"].is_u64());
                line["msg"].as_str().unwrap().to_owned()
            })
            .collect();
        messages.sort();
        messages.dedup();
        assert_eq!(messages.len(), 400);
    }

    #[test]
    fn what_cannot_be_used_is_said_once() {
        let dir = tempfile::tempdir().unwrap();
        let taken = dir.path().join("taken");
        std::fs::write(&taken, "").unwrap();
        for bad in [taken, PathBuf::from("relative")] {
            let mut sink = Sink::new(Some(bad));
            assert!(sink.write(Level::Warn, "first").is_err());
            assert!(sink.write(Level::Warn, "second").is_ok());
        }
        assert!(Sink::new(None).write(Level::Info, "nowhere").is_ok());
        assert!(!Path::new("relative").exists());
    }

    #[test]
    fn a_message_is_one_scrubbed_line() {
        assert_eq!(
            scrubbed(
                "cannot write /home/alice/pirc/compose.yaml: https://bob:pw@host.example/a?token=1 \
                 Abcdefghij0123456789Abcdefghij0123456789\ndocker said this\nand this"
            ),
            "cannot write /home/.../pirc/compose.yaml: https://host.example/a ... \
             (2 more lines left out)"
        );
        let digest = format!("ghcr.io/mozufu/pirc@sha256:{}", "a1".repeat(32));
        assert_eq!(scrubbed(&digest), digest);
        assert_eq!(scrubbed(&"long ".repeat(200)).chars().count(), MAX_CHARS);
    }
}
