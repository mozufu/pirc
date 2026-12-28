//! What `read`, `edit` and `grep` share to read files that may be huge, not
//! files at all, or searched with a pattern that must not run away.

use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, Read as _};
use std::os::unix::fs::OpenOptionsExt;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use super::js::{self, JsRegex, fs_error};
use crate::signal::AbortSignal;

/// Bytes of one line a search looks at.
pub(super) const SEARCHED_LINE_BYTES: usize = 1024 * 1024;

/// A flag that blocking work can poll, set when `signal` aborts.
pub(super) fn stop_flag(signal: &AbortSignal) -> Arc<AtomicBool> {
    let stop = Arc::new(AtomicBool::new(signal.aborted()));
    let set = stop.clone();
    signal.on_abort(move || set.store(true, Ordering::Relaxed));
    stop
}

pub(super) fn check(stop: &AtomicBool) -> Result<(), String> {
    if stop.load(Ordering::Relaxed) {
        Err("Aborted".to_owned())
    } else {
        Ok(())
    }
}

/// Open a file for reading. A pipe, socket or device is refused: reading it
/// may never end.
pub(super) fn open_regular(path: &str) -> Result<File, String> {
    let error = |error: &io::Error| fs_error(error, "open", Some(path));
    // Non-blocking, so that opening a pipe nobody writes to returns.
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(nix::libc::O_NONBLOCK)
        .open(path)
        .map_err(|e| error(&e))?;
    let info = file.metadata().map_err(|e| error(&e))?;
    if !info.is_file() && !info.is_dir() {
        return Err(format!(
            "{path} is not a regular file (a pipe, socket or device), so it is not read"
        ));
    }
    Ok(file)
}

/// The whole of a file, unless stopped.
pub(super) fn read_all(path: &str, stop: &AtomicBool) -> Result<Vec<u8>, String> {
    let mut file = open_regular(path)?;
    let mut out = Vec::new();
    loop {
        check(stop)?;
        let read = (&mut file)
            .take(1024 * 1024)
            .read_to_end(&mut out)
            .map_err(|error| fs_error(&error, "read", None))?;
        if read == 0 {
            return Ok(out);
        }
    }
}

/// The lines of a file as `split('\n')` gives them, each kept up to a limit.
pub(super) struct Lines<R> {
    reader: R,
    done: bool,
    /// A NUL byte was seen: the file is not text.
    pub binary: bool,
}

impl<R: BufRead> Lines<R> {
    pub fn new(reader: R) -> Self {
        Self {
            reader,
            done: false,
            binary: false,
        }
    }

    /// Put the next line's first `keep` bytes into `line`; `Some(true)` when
    /// more of it was left out, `None` at the end.
    pub fn next(
        &mut self,
        line: &mut Vec<u8>,
        keep: usize,
        stop: &AtomicBool,
    ) -> Result<Option<bool>, String> {
        line.clear();
        if self.done {
            return Ok(None);
        }
        let mut cut = false;
        loop {
            check(stop)?;
            let buffer = self
                .reader
                .fill_buf()
                .map_err(|error| fs_error(&error, "read", None))?;
            if buffer.is_empty() {
                self.done = true;
                return Ok(Some(cut));
            }
            let newline = memchr::memchr(b'\n', buffer);
            let part = &buffer[..newline.unwrap_or(buffer.len())];
            self.binary |= memchr::memchr(0, part).is_some();
            let room = keep.saturating_sub(line.len()).min(part.len());
            line.extend_from_slice(&part[..room]);
            cut |= room < part.len();
            let used = part.len() + usize::from(newline.is_some());
            self.reader.consume(used);
            if newline.is_some() {
                return Ok(Some(cut));
            }
        }
    }
}

/// A `grep` pattern: written as a JavaScript regular expression, run by an
/// engine whose time grows linearly with the text.
pub(super) fn linear_regex(source: &str, ignore_case: bool) -> Result<regex_lite::Regex, String> {
    // What is no JavaScript expression is refused in its usual words.
    JsRegex::new(source, if ignore_case { "i" } else { "" })?;
    regex_lite::RegexBuilder::new(&translated(source, ignore_case))
        .case_insensitive(ignore_case)
        .build()
        .map_err(|error| {
            format!(
                "Invalid regular expression: grep runs in linear time, without look-around or \
                 back-references ({error})"
            )
        })
}

/// The differences between the two syntaxes that patterns meet: a `{` that
/// starts no repetition is itself, and ignoring case also holds for letters
/// outside ASCII.
fn translated(source: &str, ignore_case: bool) -> String {
    let mut out = String::with_capacity(source.len());
    let mut chars = source.char_indices();
    let mut in_class = false;
    // Set after an escape that takes braces, such as `\u{..}`.
    let mut braces_belong = false;
    while let Some((at, c)) = chars.next() {
        let after_escape = std::mem::take(&mut braces_belong);
        match c {
            '\\' => {
                out.push(c);
                if let Some((_, next)) = chars.next() {
                    out.push(next);
                    braces_belong = matches!(next, 'u' | 'x');
                }
                continue;
            }
            '[' if !in_class => in_class = true,
            ']' => in_class = false,
            '{' if !in_class && !after_escape && !is_repetition(&source[at + 1..]) => {
                out.push('\\');
            }
            _ => {}
        }
        let (lower, upper) = (single(c.to_lowercase()), single(c.to_uppercase()));
        match (lower, upper) {
            (Some(lower), Some(upper)) if ignore_case && !c.is_ascii() && lower != upper => {
                if !in_class {
                    out.push('[');
                }
                out.push(lower);
                out.push(upper);
                if !in_class {
                    out.push(']');
                }
            }
            _ => out.push(c),
        }
    }
    out
}

fn single(mut chars: impl Iterator<Item = char>) -> Option<char> {
    chars.next().filter(|_| chars.next().is_none())
}

/// Whether the text after a `{` makes it `{n}`, `{n,}` or `{n,m}`.
fn is_repetition(rest: &str) -> bool {
    let Some((inside, _)) = rest.split_once('}') else {
        return false;
    };
    let (least, most) = inside.split_once(',').unwrap_or((inside, ""));
    !least.is_empty() && js::is_digits(least) && js::is_digits(most)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn patterns_read_as_in_javascript() {
        for (pattern, ignore_case, text) in [
            (r"fn main\(\) {", false, "fn main() {"),
            ("a{2,3}b", false, "aab"),
            ("x{", false, "x{"),
            (r"\{\d+\}", false, "{12}"),
            (r"a\/b", false, "a/b"),
            ("(?<name>a)", false, "a"),
            ("[{}]", false, "}"),
            ("école", true, "ÉCOLE"),
            ("[é]", true, "É"),
        ] {
            let regex = linear_regex(pattern, ignore_case).unwrap();
            assert!(regex.is_match(text), "{pattern} {text}");
        }
        let error = linear_regex("a(?=b)", false).unwrap_err();
        assert!(error.contains("look-around"), "{error}");
    }
}
