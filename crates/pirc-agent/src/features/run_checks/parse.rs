//! Test counts from a check's output (P79): which runner a command names and
//! what the runner's own summary says.
//!
//! A count is reported only when the command names a runner that is known
//! here, the summary is whole, and it agrees with the exit code (exit 0 only
//! with no failures, a failing exit only with failures). Anything else gives
//! no counts, never an estimate. Parsers read the runner's default output;
//! `go test` needs `-v` or `-json` for counts and says nothing more than `ok`
//! per package without them. Other runners need nothing added.

use std::sync::LazyLock;

use pirc_protocol::run_checks::{Counts, Runner};
use regex_lite::Regex;

/// Words that come before the runner without being it: environment
/// assignments are skipped separately.
const WRAPPERS: &[&str] = &[
    "env",
    "time",
    "command",
    "exec",
    "npx",
    "bunx",
    "pnpm",
    "yarn",
    "npm",
    "dlx",
    "run",
    "uv",
    "poetry",
    "python",
    "python3",
    "python3.11",
    "python3.12",
    "python3.13",
    "-m",
    "--",
    "x",
];

fn is_assignment(word: &str) -> bool {
    word.split_once('=').is_some_and(|(name, _)| {
        !name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
    })
}

/// The runner one simple command (no `&&`, `;` or pipe) names.
fn runner_of(segment: &str) -> Option<Runner> {
    let mut words = segment
        .split_whitespace()
        .skip_while(|word| is_assignment(word) || WRAPPERS.contains(word));
    let first = words.next()?;
    let command = first.rsplit('/').next().unwrap_or(first);
    let mut rest = words.skip_while(|word| word.starts_with('+'));
    match command {
        "cargo" => (rest.next() == Some("test")).then_some(Runner::Cargo),
        "flutter" => (rest.next() == Some("test")).then_some(Runner::Flutter),
        "dart" => (rest.next() == Some("test")).then_some(Runner::Dart),
        "go" => (rest.next() == Some("test")).then_some(Runner::Go),
        "pytest" | "py.test" => Some(Runner::Pytest),
        "jest" => Some(Runner::Jest),
        _ => None,
    }
}

/// The one runner a command line names. A line that runs several different
/// runners names none, and a runner that reports one summary (everything but
/// `cargo test` and `go test`, which are added up) is named only when it runs
/// once.
pub fn detect(command: &str) -> Option<Runner> {
    let mut found: Vec<Runner> = Vec::new();
    for segment in command.split(['\n', ';', '|', '&']) {
        if let Some(runner) = runner_of(segment) {
            found.push(runner);
        }
    }
    let first = *found.first()?;
    let adds_up = matches!(first, Runner::Cargo | Runner::Go);
    let same = found.iter().all(|runner| *runner == first);
    (same && (found.len() == 1 || adds_up)).then_some(first)
}

/// Whether all of the runner's output reaches the check. Behind a pipe only
/// what the next command lets through does, so a summary read there can be a
/// part of the whole; `tee` passes everything on.
pub fn whole_output(command: &str) -> bool {
    let mut after_runner = false;
    for (at, stage) in command.replace("||", ";").split('|').enumerate() {
        let next = stage.trim_start_matches('&').split_whitespace().next();
        if at > 0 && after_runner && next != Some("tee") {
            return false;
        }
        after_runner |= stage
            .split(['\n', ';', '&'])
            .any(|segment| runner_of(segment).is_some());
    }
    true
}

/// Terminal control sequences and control characters removed; a carriage
/// return starts a new line, because progress reporters overwrite one.
pub fn plain(text: &str) -> String {
    static CONTROLS: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[@-Z\\-_]|\u{9b}[0-9;?]*[ -/]*[@-~]")
            .unwrap()
    });
    let text = text.replace("\r\n", "\n").replace('\r', "\n");
    CONTROLS
        .replace_all(&text, "")
        .chars()
        .filter(|c| !matches!(c, '\0'..='\u{8}' | '\u{b}'..='\u{1f}' | '\u{7f}'))
        .collect()
}

fn number(text: &str) -> Option<u32> {
    text.parse().ok()
}

/// What `runner`'s summary says about `output` (already [`plain`]), or
/// nothing. `truncated`: the head of the output was cut, so only a summary
/// printed once at the end can still be read whole.
fn summary(runner: Runner, output: &str, truncated: bool) -> Option<Counts> {
    match runner {
        Runner::Cargo => (!truncated).then(|| cargo(output)).flatten(),
        Runner::Flutter | Runner::Dart => dart(output),
        Runner::Pytest => pytest(output),
        Runner::Go => (!truncated).then(|| go(output)).flatten(),
        Runner::Jest => jest(output),
    }
}

/// The counts for a check that ended with `exit_code`, when they can be
/// trusted: `None` for a timeout or a stop, a summary that was not found
/// whole, and one the exit code contradicts.
pub fn counts(
    runner: Runner,
    output: &str,
    truncated: bool,
    exit_code: Option<i32>,
) -> Option<Counts> {
    let exit_code = exit_code?;
    let found = summary(runner, output, truncated)?;
    let failing = exit_code != 0;
    ((found.failed > 0) == failing).then_some(found)
}

/// `test result: ok. 32 passed; 3 failed; 1 ignored; ...`, once for every
/// test binary and doc-test; the lines are added up. A binary that says how
/// many tests it runs and never gives its result (it crashed) leaves the sum
/// short, so there is none.
fn cargo(output: &str) -> Option<Counts> {
    static STARTED: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^running \d+ tests?$").unwrap());
    static LINE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
            r"^test result: (?:ok|FAILED)\. (\d+) passed; (\d+) failed; (\d+) ignored; \d+ measured; \d+ filtered out",
        )
        .unwrap()
    });
    let mut total = Counts::default();
    let mut lines = 0;
    for line in output.lines() {
        if let Some(found) = LINE.captures(line.trim_start()) {
            total.passed = total.passed.checked_add(number(&found[1])?)?;
            total.failed = total.failed.checked_add(number(&found[2])?)?;
            total.skipped = total.skipped.checked_add(number(&found[3])?)?;
            lines += 1;
        }
    }
    let started = output
        .lines()
        .filter(|line| STARTED.is_match(line.trim()))
        .count();
    (lines > 0 && lines >= started).then_some(total)
}

/// The last progress line of `dart test` and `flutter test`, when it is the
/// final one: `00:05 +32 ~2 -3: Some tests failed.` or `+35: All tests passed!`.
fn dart(output: &str) -> Option<Counts> {
    static LINE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
            r"^\d+:\d\d(?::\d\d)? \+(\d+)(?: ~(\d+))?(?: -(\d+))?: (All tests passed!|Some tests failed\.)",
        )
        .unwrap()
    });
    output.lines().rev().find_map(|line| {
        let found = LINE.captures(line.trim())?;
        Some(Counts {
            passed: number(&found[1])?,
            skipped: found.get(2).map_or(Some(0), |m| number(m.as_str()))?,
            failed: found.get(3).map_or(Some(0), |m| number(m.as_str()))?,
        })
    })
}

/// pytest's last line: `=== 3 failed, 32 passed, 1 skipped, 2 warnings in 1.23s ===`
/// (with `-q`, no rules). Errors count as failures, an expected failure as
/// skipped and an unexpected pass as passed.
fn pytest(output: &str) -> Option<Counts> {
    static LINE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
            r"^(?:=+ )?(\d+ [a-z]+(?:, \d+ [a-z]+)*) in \d+(?:\.\d+)?s(?: \([0-9:]+\))?(?: =+)?$",
        )
        .unwrap()
    });
    let line = output
        .lines()
        .rev()
        .find_map(|line| LINE.captures(line.trim()).map(|found| found[1].to_owned()))?;
    let mut total = Counts::default();
    let mut tests = 0;
    for part in line.split(", ") {
        let (count, what) = part.split_once(' ')?;
        let count = number(count)?;
        let slot = match what {
            "passed" | "xpassed" => &mut total.passed,
            "failed" | "error" | "errors" => &mut total.failed,
            "skipped" | "xfailed" => &mut total.skipped,
            "warning" | "warnings" | "deselected" | "rerun" | "subtests" => continue,
            _ => return None,
        };
        *slot = slot.checked_add(count)?;
        tests += count;
    }
    (tests > 0).then_some(total)
}

/// Jest's `Tests:       1 failed, 2 skipped, 1 todo, 32 passed, 36 total`.
/// The parts must add up to the total, and a todo counts as skipped.
fn jest(output: &str) -> Option<Counts> {
    let line = output
        .lines()
        .rev()
        .find_map(|line| line.trim().strip_prefix("Tests:").map(str::to_owned))?;
    let mut total = Counts::default();
    let mut all = None;
    let mut parts_sum: u32 = 0;
    for part in line.trim().split(", ") {
        let (count, what) = part.trim().split_once(' ')?;
        let count = number(count)?;
        match what {
            "total" => all = Some(count),
            "passed" => total.passed = count,
            "failed" => total.failed = count,
            "skipped" | "todo" => total.skipped = total.skipped.checked_add(count)?,
            _ => return None,
        }
        if what != "total" {
            parts_sum = parts_sum.checked_add(count)?;
        }
    }
    (all? == parts_sum && parts_sum > 0).then_some(total)
}

/// `go test -json` events, else `go test -v` result lines. Each test and
/// subtest is counted once; plain `go test` prints neither and gives no counts.
fn go(output: &str) -> Option<Counts> {
    let mut json = Counts::default();
    let mut events = 0;
    for line in output.lines().filter(|line| line.starts_with('{')) {
        let Ok(event) = serde_json::from_str::<serde_json::Value>(line) else {
            continue;
        };
        let test = event["Test"].as_str().is_some_and(|test| !test.is_empty());
        let slot = match event["Action"].as_str() {
            Some("pass") if test => &mut json.passed,
            Some("fail") if test => &mut json.failed,
            Some("skip") if test => &mut json.skipped,
            _ => continue,
        };
        *slot = slot.checked_add(1)?;
        events += 1;
    }
    if events > 0 {
        return Some(json);
    }
    static LINE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^\s*--- (PASS|FAIL|SKIP): \S+ \(").unwrap());
    let mut verbose = Counts::default();
    let mut lines = 0;
    for line in output.lines() {
        let Some(found) = LINE.captures(line) else {
            continue;
        };
        let slot = match &found[1] {
            "PASS" => &mut verbose.passed,
            "FAIL" => &mut verbose.failed,
            _ => &mut verbose.skipped,
        };
        *slot = slot.checked_add(1)?;
        lines += 1;
    }
    (lines > 0).then_some(verbose)
}

#[cfg(test)]
mod tests;
