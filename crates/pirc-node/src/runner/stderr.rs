//! The last part of an agent's stderr, as the node may log it.
//!
//! stderr can quote conversation content (a panic message can), so only
//! lines of known forms are kept, each rebuilt from the parts that cannot
//! carry text: where a panic happened (never its message), the frames of a
//! backtrace, and the fixed beginnings of the agent's own error lines. Every
//! other line is only counted.

use std::sync::LazyLock;

use pirc_agent::redact::redact_secrets;
use pirc_log::source_path;
use regex_lite::Regex;

/// The raw bytes kept.
const KEPT_BYTES: usize = 32 * 1024;
/// The longest line looked at while bytes arrive.
const PARTIAL_BYTES: usize = 4 * 1024;
/// The limits of what is logged.
const MAX_LINES: usize = 40;
const MAX_BYTES: usize = 4 * 1024;
const MAX_LINE_CHARS: usize = 300;

/// The agent's and the runtime's lines that may be named: a line that begins
/// so is logged as this beginning alone, with the OS error number it ends
/// with.
const FIXED: &[&str] = &[
    "error: cannot protect agent RPC process",
    "error: cannot protect the permission server",
    "error: claude-permission needs a socket",
    "could not record operation",
    "could not record the ptc store",
    "team: a child did not switch its approval mode",
    "fatal runtime error: stack overflow",
    "pirc-node sandbox-bridge: launch was not authorized",
    "pirc-node sandbox-bridge: cannot protect the agent's channel",
    "pirc-node sandbox-bridge: cannot give up the agent's channel",
    "pirc-node sandbox-bridge: cannot listen on",
];

fn regex(pattern: &str) -> Regex {
    Regex::new(pattern).expect("valid pattern")
}

/// `panicked at <file>:<line>:<column>`, at the start of a panic's report.
/// The file is a source file's path, without spaces.
static PANIC: LazyLock<Regex> = LazyLock::new(|| {
    regex(r"^thread '.*' (?:\([0-9]+\) )?panicked at ([A-Za-z0-9_./+-]+\.rs):([0-9]+):([0-9]+):?$")
});
/// A backtrace's `at` line.
static FRAME_AT: LazyLock<Regex> =
    LazyLock::new(|| regex(r"^ +at ([A-Za-z0-9_./+-]+\.rs):([0-9]+)(:[0-9]+)?$"));
/// A backtrace's numbered line.
static FRAME: LazyLock<Regex> =
    LazyLock::new(|| regex(r"^ *([0-9]{1,3}): +(?:0x[0-9a-f]+ - )?(.+)$"));
static OS_ERROR: LazyLock<Regex> = LazyLock::new(|| regex(r"\(os error [0-9]+\)$"));
static DROPPED_INPUT: LazyLock<Regex> =
    LazyLock::new(|| regex(r"^pirc agent: dropped a stdin line longer than [0-9]+ bytes$"));
static ALLOCATION: LazyLock<Regex> =
    LazyLock::new(|| regex(r"^memory allocation of [0-9]+ bytes failed$"));

/// A Rust path: `a::b::{{closure}}`, `<T as a::B>::c`. Spaces only between
/// angle brackets.
fn symbol(text: &str) -> bool {
    let mut depth = 0_i32;
    for c in text.chars() {
        match c {
            '<' => depth += 1,
            '>' => depth -= 1,
            ' ' if depth <= 0 => return false,
            c if c.is_ascii_alphanumeric() || " _:{}#[]&'*,.$()-+;=".contains(c) => {}
            _ => return false,
        }
    }
    text.contains("::") || text == "<unknown>"
}

fn panic_location(line: &str) -> Option<String> {
    let found = PANIC.captures(line)?;
    Some(format!(
        "{}:{}:{}",
        source_path(&found[1]),
        &found[2],
        &found[3]
    ))
}

/// `line` as it may be logged, or `None`.
fn allowed(line: &str, backtrace: &mut bool) -> Option<String> {
    if let Some(location) = panic_location(line) {
        return Some(format!("panicked at {location}"));
    }
    if line == "stack backtrace:" {
        *backtrace = true;
        return Some(line.to_owned());
    }
    if *backtrace {
        if let Some(found) = FRAME.captures(line)
            && symbol(&found[2])
        {
            return Some(format!("{}: {}", &found[1], &found[2]));
        }
        if let Some(found) = FRAME_AT.captures(line) {
            let column = found.get(3).map_or("", |column| column.as_str());
            return Some(format!(
                "  at {}:{}{column}",
                source_path(&found[1]),
                &found[2]
            ));
        }
    }
    if DROPPED_INPUT.is_match(line) || ALLOCATION.is_match(line) {
        return Some(line.to_owned());
    }
    if line.starts_with("thread '") && line.ends_with("' has overflowed its stack") {
        return Some("a thread has overflowed its stack".to_owned());
    }
    let fixed = FIXED.iter().find(|fixed| line.starts_with(**fixed))?;
    Some(match OS_ERROR.find(line) {
        Some(error) => format!("{fixed} {}", error.as_str()),
        None => (*fixed).to_owned(),
    })
}

/// The filtered lines, the last ones within the limits, and how many lines
/// were left out.
pub(super) fn filtered(text: &str) -> (Vec<String>, usize) {
    let mut kept = Vec::new();
    let mut left_out = 0;
    let mut backtrace = false;
    for line in text.lines() {
        let line: String = line
            .chars()
            .filter_map(|c| match c {
                '\t' => Some(' '),
                c if c.is_control() => None,
                c => Some(c),
            })
            .collect();
        let line = line.trim_end();
        if line.is_empty() {
            continue;
        }
        match allowed(line, &mut backtrace) {
            Some(line) => {
                let line: String = redact_secrets(&line).chars().take(MAX_LINE_CHARS).collect();
                kept.push(line);
            }
            None => left_out += 1,
        }
    }
    // The newest lines, leaving room for the count.
    let mut bytes = 64;
    let mut from = kept.len();
    while from > 0 && kept.len() - from < MAX_LINES - 1 && bytes + kept[from - 1].len() <= MAX_BYTES
    {
        from -= 1;
        bytes += kept[from].len();
    }
    left_out += from;
    kept.drain(..from);
    (kept, left_out)
}

/// A path in a wrapper's line.
static PATHS: LazyLock<Regex> = LazyLock::new(|| regex(r#"/[^\s:'",]+"#));

/// What a sandbox wrapper that could not start said: its own lines, without
/// paths, and the cause in words when it is a known one. Empty when the
/// wrapper said nothing.
pub(super) fn wrapper_failure(text: &str) -> (Vec<String>, &'static str) {
    let lines: Vec<String> = text
        .lines()
        .filter(|line| line.starts_with("bwrap: ") || line.starts_with("sandbox-exec: "))
        .take(MAX_LINES)
        .map(|line| {
            let line: String = line.chars().filter(|c| !c.is_control()).collect();
            redact_secrets(&PATHS.replace_all(&line, "<path>"))
                .chars()
                .take(MAX_LINE_CHARS)
                .collect()
        })
        .collect();
    let said = |part: &str| lines.iter().any(|line| line.contains(part));
    let cause = if said("No permissions to create")
        || said("Creating new namespace failed")
        || said("setting up uid map")
        || said("RTM_NEWADDR")
        || said("user namespaces")
    {
        "this host does not let the sandbox create user namespaces"
    } else if said("execvp ") && said("No such file or directory") {
        "a program the sandbox has to run is missing on this host"
    } else {
        "the sandbox program failed; the host's log has what it said"
    };
    (lines, cause)
}

/// The end of what one agent wrote on stderr.
#[derive(Default)]
pub(super) struct StderrTail {
    bytes: Vec<u8>,
    /// Bytes were dropped from the front.
    cut: bool,
    /// The line not yet ended, for the panics.
    partial: Vec<u8>,
}

impl StderrTail {
    /// Keep `bytes`; the places of the panics whose report begins in them.
    pub(super) fn push(&mut self, bytes: &[u8]) -> Vec<String> {
        let mut panics = Vec::new();
        for &byte in bytes {
            if byte == b'\n' {
                let line = String::from_utf8_lossy(&self.partial);
                panics.extend(panic_location(line.trim_end()));
                self.partial.clear();
            } else if self.partial.len() < PARTIAL_BYTES {
                self.partial.push(byte);
            }
        }
        self.bytes.extend_from_slice(bytes);
        if self.bytes.len() > KEPT_BYTES {
            let dropped = self.bytes.len() - KEPT_BYTES;
            self.bytes.drain(..dropped);
            self.cut = true;
        }
        panics
    }

    /// [`filtered`] of the kept bytes.
    pub(super) fn filtered(&self) -> (Vec<String>, usize) {
        let text = String::from_utf8_lossy(&self.bytes);
        // The first line of a cut text is a piece of one.
        let (piece, text) = match text.split_once('\n') {
            Some((_, rest)) if self.cut => (1, rest),
            _ if self.cut => (1, ""),
            _ => (0, &*text),
        };
        let (lines, left_out) = filtered(text);
        (lines, left_out + piece)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MARKER: &str = "MARKER-private-words";
    const KEY: &str = "sk-abcdefghijklmnopqrstuvwxyz012345";

    #[test]
    fn a_panic_keeps_its_place_and_never_its_message() {
        let text = format!(
            "thread 'main' panicked at crates/pirc-agent/src/agent.rs:12:5:\n\
             {MARKER} {KEY}\n\
             thread 'tokio-runtime-worker' (4242) panicked at /Users/someone/.cargo/registry/src/index.crates.io-1949/axum-0.8.9/src/lib.rs:7:9:\n\
             called `Result::unwrap()` on an `Err` value: {MARKER}\n\
             stack backtrace:\n\
             \x20  0: std::panicking::begin_panic_handler\n\
             \x20            at /rustc/0123456789012345678901234567890123456789/library/std/src/panicking.rs:697:5\n\
             \x20  1: <pirc_agent::agent::Agent as core::ops::Drop>::drop\n\
             \x20  2: {MARKER}\n\
             \x20  3: {MARKER}::with words\n\
             \x20            at /home/someone/pirc/crates/pirc-agent/src/run.rs:3\n\
             note: Some details are omitted\n"
        );
        let (lines, left_out) = filtered(&text);
        assert_eq!(
            lines,
            [
                "panicked at crates/pirc-agent/src/agent.rs:12:5",
                "panicked at axum-0.8.9/src/lib.rs:7:9",
                "stack backtrace:",
                "0: std::panicking::begin_panic_handler",
                "  at library/std/src/panicking.rs:697:5",
                "1: <pirc_agent::agent::Agent as core::ops::Drop>::drop",
                "  at crates/pirc-agent/src/run.rs:3",
            ]
        );
        assert_eq!(left_out, 5);
    }

    #[test]
    fn other_lines_are_counted_not_repeated() {
        let text = format!(
            "{MARKER}\n\
             error: {MARKER}\n\
             error: cannot protect agent RPC process: {MARKER} (os error 1)\n\
             could not record operation {MARKER}: {KEY}\n\
             panicked at {MARKER}.rs:1:1\n\
             thread 'main' panicked at '{MARKER}', src/main.rs:1:1\n\
             pirc agent: dropped a stdin line longer than 16777216 bytes\n\
             thread 'main' has overflowed its stack\n\
             \n\
             \x20  0: looks::like_a_frame\n"
        );
        let (lines, left_out) = filtered(&text);
        assert_eq!(
            lines,
            [
                "error: cannot protect agent RPC process (os error 1)",
                "could not record operation",
                "pirc agent: dropped a stdin line longer than 16777216 bytes",
                "a thread has overflowed its stack",
            ]
        );
        assert_eq!(left_out, 5);
        assert!(!lines.join("\n").contains(MARKER));
    }

    #[test]
    fn the_newest_lines_within_the_limits() {
        let text: String = (0..100)
            .map(|line| format!("thread 'main' panicked at src/a.rs:{line}:1:\n"))
            .collect();
        let (lines, left_out) = filtered(&text);
        assert_eq!((lines.len(), left_out), (39, 61));
        assert_eq!(lines.last().unwrap(), "panicked at src/a.rs:99:1");
        let long = format!(
            "stack backtrace:\n{}",
            format!("1: a::{}\n", "b".repeat(1000)).repeat(30)
        );
        let (lines, _) = filtered(&long);
        assert!(lines.iter().all(|line| line.chars().count() <= 300));
        assert!(lines.iter().map(String::len).sum::<usize>() <= 4096);
    }

    #[test]
    fn a_tail_cut_and_split_anywhere() {
        let mut tail = StderrTail::default();
        assert!(tail.push(b"thread 'main' panicked at src/a.").is_empty());
        assert_eq!(tail.push(b"rs:1:2:\nwords\n"), ["src/a.rs:1:2"]);
        tail.push(&vec![b'x'; KEPT_BYTES]);
        tail.push(b"\ncould not record the ptc store: no\n");
        let (lines, left_out) = tail.filtered();
        assert_eq!(lines, ["could not record the ptc store"]);
        assert!(left_out >= 1);
    }
}
