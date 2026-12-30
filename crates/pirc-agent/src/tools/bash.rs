//! `bash` and the shell runner (`agent/tools/bash.ts`).

use crate::child_signals::DefaultSignals as _;
use std::borrow::Cow;
use std::os::fd::OwnedFd;
use std::process::Stdio;
use std::time::Duration;

use nix::sys::signal::{Signal, kill};
use nix::unistd::Pid;
use pirc_policy::truncate_output_of;
use serde_json::{Map, Value, json};
use tokio::io::AsyncReadExt;
use tokio::net::unix::pipe;
use tokio::time::{Instant, sleep, sleep_until};

use super::js::{self, fs_error};
use super::progress;
use super::result_schema::{bool_, fields, int, nullable, str_};
use super::{ToolContext, ToolResult, ToolSpec, optional_number, require_string, spec_tool, typed};
use crate::signal::AbortSignal;

/// How long output is still read after the shell's process group was killed:
/// a process that left the group may hold the pipes open forever.
const KILL_DRAIN: Duration = Duration::from_secs(2);

/// Typed result of a shell command (`SHELL_RESULT`; `bash`, `unsandboxed_bash`).
pub fn shell_result_schema() -> Value {
    fields(
        vec![
            (
                "output",
                str_(Some("Combined stdout and stderr, cut to the output limit")),
            ),
            (
                "exitCode",
                nullable(int(Some("null when timed out or aborted"))),
            ),
            ("timedOut", bool_(None)),
            ("aborted", bool_(None)),
            ("truncated", bool_(Some("Output was cut"))),
        ],
        &[],
    )
}

/// `killGroup`: kill a detached child's whole process group, then the child
/// itself.
pub fn kill_group(pid: Option<u32>, signal: Signal) {
    let Some(pid) = pid
        .and_then(|pid| i32::try_from(pid).ok())
        .filter(|pid| *pid > 0)
    else {
        return;
    };
    if kill(Pid::from_raw(-pid), signal).is_err() {
        let _ = kill(Pid::from_raw(pid), signal);
    }
}

/// Process groups of shells still running, for [`kill_live_groups`].
static LIVE_GROUPS: std::sync::Mutex<Vec<i32>> = std::sync::Mutex::new(Vec::new());

/// Kills the shell's process group when [`run_shell`] ends, including when
/// it is dropped before it finishes (a cancelled or panicking caller), so
/// no command outlives its run. TS has no such path: its promise always
/// runs to the end. Only the group is signalled: the shell leads it, so
/// its pid is never signalled on its own after being reaped (and reused).
/// Background tasks hold one too.
pub(crate) struct GroupGuard(Option<i32>);

impl GroupGuard {
    pub(crate) fn new(pid: Option<u32>) -> Self {
        let pgid = pid
            .and_then(|pid| i32::try_from(pid).ok())
            .filter(|pid| *pid > 0);
        if let Some(pgid) = pgid {
            LIVE_GROUPS
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .push(pgid);
        }
        Self(pgid)
    }
}

impl Drop for GroupGuard {
    fn drop(&mut self) {
        if let Some(pgid) = self.0.take() {
            LIVE_GROUPS
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .retain(|live| *live != pgid);
            let _ = kill(Pid::from_raw(-pgid), Signal::SIGKILL);
        }
    }
}

/// Kills the process groups of every shell still running: for exits that
/// skip destructors (`process::exit`).
pub fn kill_live_groups() {
    for pgid in LIVE_GROUPS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .drain(..)
    {
        let _ = kill(Pid::from_raw(-pgid), Signal::SIGKILL);
    }
}

/// `ShellResult`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ShellResult {
    pub output: String,
    pub exit_code: Option<i32>,
    pub timed_out: bool,
    pub aborted: bool,
    pub truncated: bool,
    /// The shell ended by itself and left processes, which end with the call.
    pub left_running: bool,
}

/// The output kept so far, and how long all of it has been.
pub type OnOutput<'a> = &'a dyn Fn(&str, usize);

/// `runShell`'s options.
pub struct ShellOptions<'a> {
    pub cwd: &'a str,
    pub env: &'a [(String, String)],
    pub timeout_ms: u64,
    pub max_bytes: usize,
    /// The most the output may take once escaped as a JSON string: the node
    /// ends an agent whose line is too long, and a control character takes
    /// six bytes there.
    pub max_escaped_bytes: usize,
    /// End the run when the shell has exited, although something it left
    /// behind still holds the output: what arrives within [`KILL_DRAIN`] is
    /// read and the shell's status is the result. Otherwise the run lasts as
    /// long as the output is held, up to the time limit.
    pub ends_with_shell: bool,
    pub signal: &'a AbortSignal,
    pub on_output: Option<OnOutput<'a>>,
}

/// One pipe for a command's standard output and standard error, so that what
/// it writes to both is read in the order it was written. The writing end is
/// for the command; drop the `Command` that holds it once it has started.
pub fn output_pipe() -> std::io::Result<(pipe::Receiver, Stdio, Stdio)> {
    let (reader, writer) = std::io::pipe()?;
    let reader = pipe::Receiver::from_owned_fd(OwnedFd::from(reader))?;
    Ok((reader, writer.try_clone()?.into(), writer.into()))
}

/// The least between two reports of growing output; what arrived meanwhile
/// is reported when it has passed, also if nothing more comes. Above the
/// throttle of the observers, which would otherwise drop it.
const REPORT_EVERY: Duration = Duration::from_millis(120);

/// `TextDecoder` with `{stream: true}`: holds an incomplete sequence back,
/// replaces invalid bytes with U+FFFD.
#[derive(Default)]
pub struct StreamDecoder {
    pending: Vec<u8>,
}

impl StreamDecoder {
    pub fn decode(&mut self, chunk: &[u8]) -> String {
        self.pending.extend_from_slice(chunk);
        let mut out = String::new();
        let mut rest: &[u8] = &self.pending;
        loop {
            match std::str::from_utf8(rest) {
                Ok(text) => {
                    out.push_str(text);
                    rest = &[];
                    break;
                }
                Err(error) => {
                    let (valid, after) = rest.split_at(error.valid_up_to());
                    out.push_str(std::str::from_utf8(valid).expect("valid UTF-8"));
                    match error.error_len() {
                        Some(len) => {
                            out.push('\u{FFFD}');
                            rest = &after[len..];
                        }
                        None => {
                            rest = after;
                            break;
                        }
                    }
                }
            }
        }
        self.pending = rest.to_vec();
        out
    }

    /// The end of the stream (`decode()` without `stream`): an incomplete
    /// sequence held back becomes U+FFFD.
    pub fn finish(&mut self) -> String {
        if std::mem::take(&mut self.pending).is_empty() {
            String::new()
        } else {
            "\u{FFFD}".to_owned()
        }
    }
}

/// `runShell`: `<shell> -c command` in its own process group, with timeout,
/// abort and output cap. `Err` is the spawn failure.
pub async fn run_shell(
    shell: &str,
    command: &str,
    options: ShellOptions<'_>,
) -> Result<ShellResult, String> {
    let (reader, out, err) = output_pipe().map_err(|error| fs_error(&error, "pipe", None))?;
    let mut child = tokio::process::Command::new(shell)
        .arg("-c")
        .arg(command)
        .current_dir(options.cwd)
        .envs(options.env.iter().map(|(k, v)| (k, v)))
        .stdin(Stdio::null())
        .stdout(out)
        .stderr(err)
        .process_group(0)
        .default_signals()
        .kill_on_drop(true)
        .spawn()
        .map_err(|error| fs_error(&error, "posix_spawn", Some(shell)))?;
    let pid = child.id();
    // The shell exited (or the caller dropped us); orphaned descendants must
    // not linger.
    let _group = GroupGuard::new(pid);
    let mut pipe = Some(reader);
    let mut output = String::new();
    let mut units = 0usize;
    // Whether the window below has dropped output.
    let mut windowed = false;
    let mut decoded = 0usize;
    // Everything read, in UTF-16 units, however much of it is kept.
    let mut written = 0usize;
    let cap = options.max_bytes * 4;
    let mut timed_out = false;
    let mut aborted = false;
    let mut kill_at: Option<Instant> = None;
    let mut drain_at: Option<Instant> = None;
    // An already aborted signal fires no listener (`addEventListener`).
    let mut listening = !options.signal.aborted();
    let timer = sleep(Duration::from_millis(options.timeout_ms.max(1)));
    tokio::pin!(timer);
    let mut timer_armed = true;
    let mut decoder = StreamDecoder::default();
    let mut buffer = vec![0u8; 65_536];
    let mut status: Option<i32> = None;
    // When the next report may be made, and one that waits for that.
    let mut report_at = Instant::now();
    let mut unreported = false;
    let stop = |kill_at: &mut Option<Instant>, drain_at: &mut Option<Instant>| {
        if drain_at.is_some() {
            return;
        }
        kill_group(pid, Signal::SIGTERM);
        if kill_at.is_none() {
            *kill_at = Some(Instant::now() + Duration::from_secs(1));
        }
    };
    while pipe.is_some() || status.is_none() {
        let mut chunk = None;
        tokio::select! {
            read = async { pipe.as_mut().expect("pipe").read(&mut buffer).await }, if pipe.is_some() => {
                match read {
                    Ok(0) | Err(_) => pipe = None,
                    Ok(n) => chunk = Some(n),
                }
            }
            // The shell's status counts once the output is drained; after the
            // group is killed, wait even while a process outside the group
            // holds it.
            exit = child.wait(), if status.is_none()
                && (options.ends_with_shell
                    || drain_at.is_some()
                    || pipe.is_none()) => {
                status = Some(match exit {
                    Ok(exit) => exit_code(exit),
                    Err(_) => -1,
                });
                // The shell ended in time: the limit no longer applies to
                // what it left behind, which the group guard then ends.
                if options.ends_with_shell && !timed_out && !aborted {
                    timer_armed = false;
                    drain_at = Some(Instant::now() + KILL_DRAIN);
                }
            }
            () = &mut timer, if timer_armed => {
                timer_armed = false;
                timed_out = true;
                stop(&mut kill_at, &mut drain_at);
            }
            () = options.signal.cancelled(), if listening => {
                listening = false;
                aborted = true;
                stop(&mut kill_at, &mut drain_at);
            }
            () = async { sleep_until(kill_at.expect("a kill deadline")).await }, if kill_at.is_some() => {
                kill_at = None;
                kill_group(pid, Signal::SIGKILL);
                drain_at = Some(Instant::now() + KILL_DRAIN);
            }
            () = sleep_until(report_at), if unreported => {}
            () = async { sleep_until(drain_at.expect("a drain deadline")).await }, if drain_at.is_some() => {
                // A process outside the group still holds the pipes; report
                // what was read rather than waiting for its end.
                break;
            }
        }
        if let Some(n) = chunk {
            let piece = decoder.decode(&buffer[..n]);
            let added = js::len16(&piece);
            units += added;
            written += added;
            output.push_str(&piece);
            decoded += piece.len();
            // Keep a bounded head+tail window; the final cut trims to max_bytes.
            if units > cap {
                output = format!(
                    "{}{}",
                    js::head16(&output, cap / 2),
                    js::tail16(&output, cap / 2)
                );
                units = js::len16(&output);
                windowed = true;
            }
            unreported = options.on_output.is_some();
        }
        if unreported
            && let Some(on_output) = options.on_output
            && Instant::now() >= report_at
        {
            on_output(&output, written);
            unreported = false;
            report_at = Instant::now() + REPORT_EVERY;
        }
    }
    // Nothing more is read: what was held back of a last sequence shows.
    let last = decoder.finish();
    decoded += last.len();
    output.push_str(&last);
    let mut left_running = false;
    if !timed_out && !aborted {
        left_running = group_alive(pid);
        // One that is just ending is not one that was to go on.
        if left_running {
            sleep(Duration::from_millis(100)).await;
            left_running = group_alive(pid);
        }
    }
    let (text, cut) = fit(
        &output,
        options.max_bytes,
        options.max_escaped_bytes,
        decoded,
    );
    Ok(ShellResult {
        output: text.into_owned(),
        exit_code: if timed_out || aborted { None } else { status },
        timed_out,
        aborted,
        truncated: cut || windowed,
        left_running,
    })
}

/// Whether the shell's process group still has a process.
fn group_alive(pid: Option<u32>) -> bool {
    pid.and_then(|pid| i32::try_from(pid).ok())
        .filter(|pid| *pid > 0)
        .is_some_and(|pid| kill(Pid::from_raw(-pid), None).is_ok())
}

/// `text`, kept of `total` bytes, as [`truncate_output_of`] cuts it to `max_bytes`, and further until
/// its JSON string is at most `max_escaped` bytes.
fn fit(text: &str, mut max_bytes: usize, max_escaped: usize, total: usize) -> (Cow<'_, str>, bool) {
    if text.len() <= max_bytes && text.len().saturating_mul(6) <= max_escaped {
        return (Cow::Borrowed(text), false);
    }
    loop {
        let (cut, was_cut) = truncate_output_of(text, max_bytes, total);
        let escaped = escaped_len(&cut);
        if escaped <= max_escaped || max_bytes == 0 {
            return (Cow::Owned(cut), was_cut);
        }
        max_bytes = (max_bytes as u128 * max_escaped as u128 / escaped as u128) as usize;
    }
}

/// The length of `text` inside a JSON string, as `serde_json` writes it.
fn escaped_len(text: &str) -> usize {
    text.bytes()
        .map(|byte| match byte {
            b'"' | b'\\' | b'\n' | b'\r' | b'\t' | 8 | 12 => 2,
            0..=31 => 6,
            _ => 1,
        })
        .sum()
}

/// Bun's `exited`: the code, or 128 + the signal that ended the process.
fn exit_code(status: std::process::ExitStatus) -> i32 {
    use std::os::unix::process::ExitStatusExt;
    status
        .code()
        .unwrap_or_else(|| 128 + status.signal().unwrap_or(0))
}

/// The shell of `bash` and approved host commands: `/bin/bash`, or `bash`
/// from `PATH` on hosts without it (NixOS, where the node's unit puts bash
/// on its `PATH`).
pub fn default_shell() -> &'static str {
    shell_for(std::path::Path::new("/bin/bash").exists())
}

fn shell_for(has_bin_bash: bool) -> &'static str {
    if has_bin_bash { "/bin/bash" } else { "bash" }
}

pub struct BashTool {
    spec: ToolSpec,
    shell: String,
}

impl Default for BashTool {
    fn default() -> Self {
        Self::new()
    }
}

impl BashTool {
    pub fn new() -> Self {
        Self::with_shell(default_shell())
    }

    /// The tool running another bash (tests on systems without `/bin/bash`).
    pub fn with_shell(shell: &str) -> Self {
        Self {
            spec: ToolSpec::new(
                "bash",
                json!({
                    "type": "object",
                    "properties": {
                        "command": { "type": "string" },
                        "timeout": { "type": "number", "description": "Timeout in seconds" },
                    },
                    "required": ["command"],
                    "additionalProperties": false,
                }),
                // A non-zero exit fails the operation; the error carries these
                // fields as `data`.
                Some(shell_result_schema()),
            ),
            shell: shell.to_owned(),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let command = require_string(&args, "command")?;
        let seconds = optional_number(&args, "timeout")?;
        let timeout_ms = match seconds {
            Some(seconds) if seconds != 0.0 => (seconds * 1000.0).clamp(1.0, 3_600_000.0) as u64,
            _ => ctx.config.limits.bash_timeout_ms,
        };
        let update = ctx.update.clone();
        let on_output = move |output: &str, written: usize| {
            let mut partial = ToolResult::text(output);
            partial.details = Some(json!({ (progress::OUTPUT_UNITS): written }));
            update(partial);
        };
        let result = run_shell(
            &self.shell,
            command,
            ShellOptions {
                cwd: &ctx.cwd,
                env: &ctx.env,
                timeout_ms,
                max_bytes: ctx.config.limits.tool_output_bytes as usize,
                ends_with_shell: false,
                // A line may carry the output twice, and more beside it.
                max_escaped_bytes: ctx.config.limits.rpc_max_line_bytes / 8,
                signal: &ctx.signal,
                on_output: Some(&on_output),
            },
        )
        .await?;
        let status = if result.timed_out {
            "[timed out]".to_owned()
        } else if result.aborted {
            "[aborted]".to_owned()
        } else {
            format!(
                "[exit {}]",
                result
                    .exit_code
                    .map_or_else(|| "null".to_owned(), |code| code.to_string())
            )
        };
        let separator = if result.output.ends_with('\n') || result.output.is_empty() {
            ""
        } else {
            "\n"
        };
        let mut body = format!("{}{separator}{status}", result.output);
        if result.left_running {
            body.push_str(
                "\n[Processes the command left running were ended with it. To keep a program \
                 running, start it with the background_task tool from a ptc script.]",
            );
        }
        Ok(typed(
            body,
            json!({
                "output": result.output,
                "exitCode": result.exit_code,
                "timedOut": result.timed_out,
                "aborted": result.aborted,
                "truncated": result.truncated,
            }),
            Some(json!({ "exitCode": result.exit_code, "truncated": result.truncated })),
            result.exit_code != Some(0),
        ))
    }
}

spec_tool!(BashTool, ptc: true);

#[cfg(test)]
mod shell_tests {
    use super::*;

    #[test]
    fn falls_back_to_bash_on_path_without_bin_bash() {
        assert_eq!(shell_for(true), "/bin/bash");
        assert_eq!(shell_for(false), "bash");
    }
}
