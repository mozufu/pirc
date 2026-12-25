//! The node's lines about one agent process: its start and end, its runs,
//! and the retries, fallbacks and compactions within them.
//!
//! Only ids, states, codes, counts, durations and provider and model names:
//! nothing of what the agent's events carry.

use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Instant;

use serde_json::{Map, Value};

use super::process::Runner;
use super::stderr::StderrTail;
use crate::log::{self, Line};

/// What the lines of a process need, besides its runs.
pub(super) struct Life {
    started: Instant,
    /// `stop` asked for the end.
    stop_requested: AtomicBool,
    /// The node killed it for something it did.
    killed: AtomicBool,
    stderr: Mutex<StderrTail>,
}

impl Default for Life {
    fn default() -> Self {
        Self {
            started: Instant::now(),
            stop_requested: AtomicBool::new(false),
            killed: AtomicBool::new(false),
            stderr: Mutex::default(),
        }
    }
}

impl Life {
    fn stderr(&self) -> std::sync::MutexGuard<'_, StderrTail> {
        self.stderr
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }
}

struct RunStarted {
    run: String,
    command: Option<String>,
    at: Instant,
}

/// The run under way, under the runner's lock.
#[derive(Default)]
pub(super) struct Trace {
    run: Option<RunStarted>,
    /// Provider and model of the last assistant turn.
    model: Option<(String, String)>,
    /// The last assistant turn was stopped.
    stopped: bool,
    compaction: Option<Instant>,
}

/// The class of a compaction's error: its text can be a provider's.
fn compaction_code(error: &str) -> &str {
    let word = error.split(':').next().unwrap_or_default();
    if word.starts_with("handoff_") && word.bytes().all(|b| b.is_ascii_lowercase() || b == b'_') {
        return word;
    }
    if error == "Nothing to compact" {
        return "nothing_to_compact";
    }
    log::model_error_class(error).0
}

impl Runner {
    /// A line about this process, with the run under way.
    fn line(&self, line: Line) -> Line {
        let (run, command) = {
            let inner = self.lock();
            match &inner.trace.run {
                Some(started) => (Some(started.run.clone()), started.command.clone()),
                None => (None, None),
            }
        };
        line.id("nodeSession", &self.session_id)
            .maybe_id("run", run)
            .maybe_id("command", command)
    }

    pub(super) fn trace_process_started(&self, pid: Option<u32>) {
        let mut line = log::info_event("agent_process_started", "an agent process started")
            .id("nodeSession", &self.session_id)
            .field("epoch", self.epoch);
        if let Some(pid) = pid {
            line = line.field("pid", pid);
        }
        line.emit();
    }

    pub(super) fn trace_stop_requested(&self) {
        self.life.stop_requested.store(true, Ordering::SeqCst);
    }

    pub(super) fn trace_killed(&self) {
        self.life.killed.store(true, Ordering::SeqCst);
    }

    /// Bytes the agent wrote on stderr.
    pub(super) fn trace_stderr(&self, bytes: &[u8]) {
        let panics = self.life.stderr().push(bytes);
        for place in panics {
            self.line(log::error_event("agent_panic", "an agent panicked"))
                .field("at", place)
                .emit();
        }
    }

    /// The process ended; `asked` when a stop or the node's shutdown did it.
    pub(super) fn trace_process_exited(
        &self,
        code: Option<i32>,
        signal: Option<&str>,
        node_closing: bool,
    ) {
        let asked = node_closing || self.life.stop_requested.load(Ordering::SeqCst);
        let line = if asked {
            log::info_event("agent_process_exited", "an agent process exited")
        } else {
            log::error_event(
                "agent_process_exited",
                "an agent process exited without being asked to",
            )
        };
        let mut line = self
            .line(line)
            .field("epoch", self.epoch)
            .field("requested", asked)
            .duration(self.life.started.elapsed());
        if let Some(code) = code {
            line = line.field("exitCode", code);
        }
        if let Some(signal) = signal {
            line = line.field("signal", signal);
        }
        if self.life.killed.load(Ordering::SeqCst) {
            line = line.code("killed_by_node");
        }
        if !asked {
            let (mut lines, left_out) = self.life.stderr().filtered();
            if left_out > 0 {
                lines.push(format!("{left_out} other lines left out"));
            }
            line = line.field("stderr", lines);
        }
        line.emit();
    }

    /// `run` began, for `command` when one asked for it.
    pub(super) fn trace_run_started(&self, run: &str, command: Option<&str>) {
        {
            let mut inner = self.lock();
            if inner.trace.run.as_ref().is_some_and(|t| t.run == run) {
                return;
            }
            inner.trace.stopped = false;
            inner.trace.run = Some(RunStarted {
                run: run.to_owned(),
                command: command.map(str::to_owned),
                at: Instant::now(),
            });
        }
        self.line(log::info_event("run_started", "a run started"))
            .emit();
    }

    /// `run` ended as `outcome`; nothing when it is not the one under way.
    pub(super) fn trace_run_ended(&self, run: &str, outcome: &'static str, code: Option<&str>) {
        let started = {
            let mut inner = self.lock();
            if inner.trace.run.as_ref().is_none_or(|t| t.run != run) {
                return;
            }
            inner.trace.run.take()
        };
        let Some(started) = started else {
            return;
        };
        let line = if outcome == "succeeded" || outcome == "stopped" {
            log::info_event("run_ended", "a run ended")
        } else {
            log::warn_event("run_ended", "a run ended")
        };
        let mut line = line
            .id("nodeSession", &self.session_id)
            .id("run", &started.run)
            .maybe_id("command", started.command)
            .field("outcome", outcome)
            .duration(started.at.elapsed());
        if let Some(code) = code {
            line = line.code(code);
        }
        line.emit();
    }

    /// The run settled: `error` is the last turn's, if it failed.
    pub(super) fn trace_run_settled(&self, run: &str, error: Option<&str>) {
        match error {
            Some(error) => {
                let code = log::model_error_class(error).0;
                self.trace_run_ended(run, "failed", Some(code));
            }
            None => {
                let stopped = self.lock().trace.stopped;
                let outcome = if stopped { "stopped" } else { "succeeded" };
                self.trace_run_ended(run, outcome, None);
            }
        }
    }

    /// An event of the agent's that a line is written for.
    pub(super) fn trace_event(&self, kind: &str, message: &Map<String, Value>) {
        let text = |key: &str| message.get(key).and_then(Value::as_str);
        match kind {
            "message_end" => {
                let Some(turn) = message.get("message") else {
                    return;
                };
                if turn["role"] != "assistant" {
                    return;
                }
                let mut inner = self.lock();
                inner.trace.stopped = turn["stopReason"] == "aborted";
                if let (Some(provider), Some(model)) =
                    (turn["provider"].as_str(), turn["model"].as_str())
                {
                    inner.trace.model = Some((provider.to_owned(), model.to_owned()));
                }
            }
            "auto_retry_start" => {
                let model = self.lock().trace.model.clone();
                let (code, status) =
                    log::model_error_class(text("errorMessage").unwrap_or_default());
                let mut line = self
                    .line(log::warn_event("agent_retry", "a model request is retried"))
                    .code(code);
                if let Some(status) = status {
                    line = line.field("status", status);
                }
                if let Some((provider, model)) = model {
                    line = line.name("provider", provider).name("model", model);
                }
                for key in ["attempt", "delayMs"] {
                    if let Some(value) = message.get(key).and_then(Value::as_u64) {
                        line = line.field(key, value);
                    }
                }
                line.emit();
            }
            "extension_ui_request" => {
                if text("method") != Some("notify") {
                    return;
                }
                let Some(switch) =
                    text("message").and_then(pirc_agent::fallback_notice::FallbackNotice::parse)
                else {
                    return;
                };
                self.line(log::warn_event(
                    "model_fallback",
                    "a run switched to a fallback model",
                ))
                .name("from", &switch.from)
                .name("model", &switch.to)
                .code(log::model_error_class(&switch.reason).0)
                .emit();
            }
            "compaction_start" => {
                self.lock().trace.compaction = Some(Instant::now());
                let mut line = self.line(log::info_event(
                    "compaction_started",
                    "a compaction started",
                ));
                if let Some(reason) = text("reason") {
                    line = line.id("reason", reason);
                }
                line.emit();
            }
            "compaction_end" => {
                let started = self.lock().trace.compaction.take();
                let failed = message.get("errorMessage").and_then(Value::as_str);
                let outcome = if message.get("aborted") == Some(&Value::Bool(true)) {
                    "aborted"
                } else if failed.is_some() {
                    "failed"
                } else {
                    "succeeded"
                };
                let line = if outcome == "failed" {
                    log::warn_event("compaction_ended", "a compaction ended")
                } else {
                    log::info_event("compaction_ended", "a compaction ended")
                };
                let mut line = self.line(line).field("outcome", outcome);
                if let Some(reason) = text("reason") {
                    line = line.id("reason", reason);
                }
                if let Some(tokens) = message
                    .get("result")
                    .and_then(|result| result["tokensBefore"].as_u64())
                {
                    line = line.field("tokensBefore", tokens);
                }
                if let Some(started) = started {
                    line = line.duration(started.elapsed());
                }
                if let Some(error) = failed {
                    line = line.code(compaction_code(error));
                }
                line.emit();
            }
            "agent_error" => {
                let (mut lines, left_out) = self.life.stderr().filtered();
                if left_out > 0 {
                    lines.push(format!("{left_out} other lines left out"));
                }
                // The error's text can quote the conversation.
                self.line(log::error_event(
                    "agent_loop_error",
                    "an agent's loop failed",
                ))
                .field("stderr", lines)
                .emit();
            }
            _ => {}
        }
    }
}
