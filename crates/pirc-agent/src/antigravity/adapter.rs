//! The adapter: the node's RPC on one side, `agy acp` on the other. It speaks
//! the Agent Client Protocol and translates what the program says; the
//! session file, the cards and the write lease are
//! [`crate::external::conversation`]'s.

use std::cell::RefCell;
use std::collections::{HashSet, VecDeque};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::Duration;

use nix::sys::signal::{Signal, killpg};
use nix::unistd::Pid;
use pirc_protocol::antigravity::{MODEL, MODEL_NAME, PROVIDER};
use pirc_protocol::{StopReason, UserBlock};
use serde_json::{Map, Value, json};
use tokio::sync::mpsc;
use tokio::time::Instant;

use super::stream::{Out, Stream, input_of, path_of, tool_args, tool_name};
use super::{home, launch, project};
use crate::LocalBoxFuture;
use crate::external::conversation::{self, Ask, Backend, Conversation, Input, Product, Setup};
use crate::external::process::{Limits, Program, tree};
use crate::rpc::{RpcUi, Write};
use crate::session_store::EntryData;
use crate::signal::{AbortController, AbortSignal};
use crate::tools::AcquireWrite;
use crate::ui::NotifyLevel;

/// The custom entry with the program's session id.
pub const SESSION_ENTRY: &str = "antigravity.session";
/// The longest message read from `agy`; a longer one stops it.
pub const LINE_MAX: usize = 16 * 1024 * 1024;
/// How long `agy` has to answer before a message is sent to it.
const INITIALIZE_WAIT: Duration = Duration::from_secs(60);
const SESSION_WAIT: Duration = Duration::from_secs(120);
const MODE_WAIT: Duration = Duration::from_secs(30);
/// The permission requests that may wait for their card at once.
const WAITING_MAX: usize = 64;
/// The protocol's error code for a missing or expired sign-in.
const SIGN_IN_REQUIRED: i64 = -32000;
/// The protocol's error code for a method the receiver does not have.
const NOT_SUPPORTED: i64 = -32601;
/// The protocol version spoken.
const PROTOCOL: u64 = 1;
const PERMISSION: &str = "session/request_permission";

pub(super) static PRODUCT: Product = Product {
    provider: PROVIDER,
    model: MODEL,
    name: MODEL_NAME,
    article: "An",
    session_entry: SESSION_ENTRY,
};

/// What the node chose for this conversation.
pub struct Settings {
    pub program: PathBuf,
    /// The home folder of the program.
    pub home: PathBuf,
    /// Between the steps of a stop.
    pub grace: Duration,
    pub env: Vec<(String, String)>,
    /// The repository's instructions, fenced, for a session's first message.
    pub instructions: Option<String>,
    pub cwd: String,
    pub session_dir: String,
    /// The node's deny-list for approvals.
    pub deny: Vec<String>,
    /// pirc's names of the tools the mode allows.
    pub allowed: Vec<&'static str>,
    /// The command that signs in on this node.
    pub sign_in: String,
}

/// A running `agy` with its session.
struct Live {
    program: Program,
    out: mpsc::UnboundedSender<Value>,
    next: u64,
    session: String,
    /// The session has had no message: the instructions go with the next.
    new: bool,
    /// The process groups there before any message: the program's own.
    spared: Vec<i32>,
}

impl Live {
    fn send(&self, record: Value) {
        // A program that is gone is seen by its output ending.
        let _ = self.out.send(record);
    }

    fn request(&mut self, method: &str, params: Value) -> u64 {
        self.next += 1;
        self.send(json!({ "jsonrpc": "2.0", "id": self.next, "method": method,
            "params": params }));
        self.next
    }
}

/// Why a request of ours got no result.
enum Failure {
    Stopped,
    Gone,
    Slow,
    Refused { code: i64, message: String },
}

fn answer(id: &Value, result: Value) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "result": result })
}

fn not_supported(id: &Value) -> Value {
    json!({ "jsonrpc": "2.0", "id": id,
        "error": { "code": NOT_SUPPORTED, "message": "not supported" } })
}

fn cancelled() -> Value {
    json!({ "outcome": { "outcome": "cancelled" } })
}

/// The option of a permission request that allows or refuses this call only.
fn outcome(params: &Value, allow: bool) -> Option<Value> {
    let kind = if allow { "allow_once" } else { "reject_once" };
    let option = params["options"]
        .as_array()?
        .iter()
        .find(|option| option["kind"] == kind)?;
    let id = option["optionId"].as_str()?;
    Some(json!({ "outcome": { "outcome": "selected", "optionId": id } }))
}

fn refused(params: &Value) -> Value {
    outcome(params, false).unwrap_or_else(cancelled)
}

/// A word without the address in it: its host stays, so that a host the
/// sandbox refused can be told apart. Nothing of a sign-in page stays.
fn without_address(word: &str) -> String {
    if word.contains("accounts.google.") {
        return "[address]".to_owned();
    }
    let Some((_, rest)) = word.split_once("://") else {
        return word.to_owned();
    };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
    // A proxy's address carries its password before the host.
    let host = authority.rsplit('@').next().unwrap_or_default();
    let host: String = host
        .chars()
        .take_while(|c| c.is_ascii_alphanumeric() || ".-:".contains(*c))
        .collect();
    match host.trim_end_matches([':', '.']) {
        "" => "[address]".to_owned(),
        host => host.to_owned(),
    }
}

/// What the program says about a failure, safe to show: no secret, no more of
/// an address than its host, and not long.
fn said(message: &str) -> String {
    let words: Vec<String> = message.split_whitespace().map(without_address).collect();
    let text = crate::redact::redact_secrets(&words.join(" "));
    crate::tools::js::head16(&text, 300).to_owned()
}

fn record_id(record: &Value) -> Option<&Value> {
    record.get("id").filter(|id| !id.is_null())
}

/// Whether `record` answers our request `id`, and what it says.
fn response(record: &Value, id: u64) -> Option<Result<Value, Failure>> {
    if record.get("method").is_some() || record_id(record)?.as_u64() != Some(id) {
        return None;
    }
    Some(match record.get("error") {
        Some(error) => Err(Failure::Refused {
            code: error["code"].as_i64().unwrap_or(0),
            message: error["message"].as_str().unwrap_or("").to_owned(),
        }),
        None => Ok(record.get("result").cloned().unwrap_or(Value::Null)),
    })
}

/// Answer what the program asks outside a turn: nothing is allowed there.
fn answer_idle(live: &Live, record: &Value) {
    let (Some(method), Some(id)) = (record["method"].as_str(), record_id(record)) else {
        return;
    };
    live.send(if method == PERMISSION {
        answer(id, refused(&record["params"]))
    } else {
        not_supported(id)
    });
}

/// The Antigravity side of the conversation.
pub struct Antigravity {
    settings: Settings,
    stream: RefCell<Stream>,
    /// `agy` between turns; taken while a turn runs.
    live: RefCell<Option<Live>>,
    /// Tools refused in this turn, told to the user once each.
    refused: RefCell<HashSet<String>>,
    /// The process groups seen under the program. Without `/proc`, what it
    /// leaves behind can only be found by what was seen.
    seen: RefCell<HashSet<i32>>,
}

/// One Antigravity conversation.
pub type Adapter = conversation::Adapter<Antigravity>;

impl Adapter {
    /// Open the conversation.
    pub fn open(
        settings: Settings,
        write: Write,
        ui: Rc<RpcUi>,
        acquire: Option<AcquireWrite>,
    ) -> Result<Rc<Self>, String> {
        let conversation = Conversation::open(
            &PRODUCT,
            Setup {
                cwd: settings.cwd.clone(),
                session_dir: settings.session_dir.clone(),
                deny: settings.deny.clone(),
            },
            write,
            ui,
            acquire,
        )?;
        Ok(Rc::new(Self {
            conversation,
            backend: Antigravity {
                settings,
                stream: RefCell::default(),
                live: RefCell::default(),
                refused: RefCell::default(),
                seen: RefCell::default(),
            },
        }))
    }
}

impl Antigravity {
    /// End `agy` and everything it started.
    pub fn shutdown(&self) {
        if let Some(live) = self.live.borrow_mut().take() {
            self.remember();
            live.program.signal(Signal::SIGKILL);
        }
        self.end_commands(&[], None);
    }

    fn apply(&self, conversation: &Conversation, outs: impl IntoIterator<Item = Out>) {
        for out in outs {
            match out {
                Out::Emit(event) => conversation.emit(event),
                Out::Store(message) => conversation.append(EntryData::Message(message)),
            }
        }
    }

    fn sign_in_message(&self) -> String {
        format!(
            "Antigravity is not signed in on this node, or its sign-in expired. Sign in in a \
             terminal on the node: {}",
            self.settings.sign_in
        )
    }

    /// What a failed request of ours says to the user.
    fn explain(&self, failure: Failure) -> String {
        match failure {
            Failure::Stopped => "The run was stopped".to_owned(),
            Failure::Gone => "Antigravity stopped unexpectedly".to_owned(),
            Failure::Slow => "Antigravity did not answer in time".to_owned(),
            Failure::Refused {
                code: SIGN_IN_REQUIRED,
                ..
            } => self.sign_in_message(),
            Failure::Refused { message, .. } => {
                format!("Antigravity's request failed: {}", said(&message))
            }
        }
    }

    /// Note the process groups under this process.
    fn remember(&self) {
        if cfg!(target_os = "linux") {
            return;
        }
        let found = tree::descendants();
        self.seen
            .borrow_mut()
            .extend(found.iter().map(|process| process.group));
    }

    /// End every process group under this process but `spared`, and on a
    /// system without `/proc` those seen before. Whether one was there.
    fn end_commands(&self, spared: &[i32], program: Option<Pid>) -> bool {
        let own = nix::unistd::getpgrp().as_raw();
        let mut groups: HashSet<i32> = tree::descendants()
            .iter()
            .filter(|process| !process.zombie)
            .map(|process| process.group)
            .collect();
        if !cfg!(target_os = "linux") {
            groups.extend(self.seen.borrow().iter().copied());
        }
        let mut ended = false;
        for group in groups {
            if group > 1 && group != own && !spared.contains(&group) {
                ended |= killpg(Pid::from_raw(group), Signal::SIGKILL).is_ok();
            }
        }
        #[cfg(target_os = "linux")]
        crate::external::process::reap(program);
        #[cfg(not(target_os = "linux"))]
        let _ = program;
        self.seen
            .borrow_mut()
            .retain(|group| spared.contains(group));
        ended
    }

    /// Wait for the answer to our request `id`, with nothing else going on.
    /// What the program says meanwhile (a replay of the history on load) is
    /// not the conversation's.
    async fn wait(
        &self,
        live: &mut Live,
        id: u64,
        signal: &AbortSignal,
        wait: Duration,
    ) -> Result<Value, Failure> {
        let deadline = Instant::now() + wait;
        let mut gone: Option<Instant> = None;
        loop {
            let last = gone.unwrap_or(deadline);
            tokio::select! {
                biased;
                () = signal.cancelled() => return Err(Failure::Stopped),
                record = live.program.records.recv() => {
                    let Some(record) = record else { return Err(Failure::Gone) };
                    if let Some(result) = response(&record, id) {
                        return result;
                    }
                    answer_idle(live, &record);
                }
                _ = live.program.child.wait(), if gone.is_none() => {
                    gone = Some(Instant::now() + Duration::from_millis(500));
                }
                () = tokio::time::sleep_until(last) => {
                    return Err(if gone.is_some() { Failure::Gone } else { Failure::Slow });
                }
            }
        }
    }

    async fn call(
        &self,
        live: &mut Live,
        method: &str,
        params: Value,
        signal: &AbortSignal,
        wait: Duration,
    ) -> Result<Value, Failure> {
        let id = live.request(method, params);
        self.wait(live, id, signal, wait).await
    }

    /// A new `agy` with this conversation's session: the recorded one, or a
    /// new one.
    async fn start(
        &self,
        conversation: &Conversation,
        signal: &AbortSignal,
    ) -> Result<Live, String> {
        let mut program = Program::spawn_with(
            &self.settings.program,
            &launch::arguments(),
            &self.settings.env,
            Path::new(&self.settings.cwd),
            Limits {
                line: LINE_MAX,
                end_on_longer: true,
                // Its log can hold what a sign-in page is called.
                quote_errors: false,
            },
        )
        .map_err(|error| format!("Antigravity could not be started: {error}"))?;
        let out = program.writer();
        let mut live = Live {
            program,
            out,
            next: 0,
            session: String::new(),
            new: false,
            spared: Vec::new(),
        };
        let initialize = json!({ "protocolVersion": PROTOCOL,
            "clientInfo": { "name": "pirc", "version": env!("CARGO_PKG_VERSION") },
            "clientCapabilities": {
                "fs": { "readTextFile": false, "writeTextFile": false },
                "terminal": false } });
        let said = self
            .call(&mut live, "initialize", initialize, signal, INITIALIZE_WAIT)
            .await
            .map_err(|failure| self.explain(failure))?;
        if said["protocolVersion"].as_u64() != Some(PROTOCOL) {
            return Err(
                "This Antigravity speaks another version of its protocol than pirc does".to_owned(),
            );
        }
        let abilities = &said["agentCapabilities"];
        let resume = abilities["sessionCapabilities"]["resume"].is_object();
        let load = abilities["loadSession"] == true;
        let mut result = None;
        if let Some(id) = conversation.recorded_session() {
            // `session/resume` does not replay the history; `session/load`
            // does, and what comes before its answer is dropped.
            let method = if resume {
                Some("session/resume")
            } else {
                load.then_some("session/load")
            };
            if let Some(method) = method {
                let params = json!({ "sessionId": id, "cwd": self.settings.cwd,
                    "mcpServers": [] });
                match self
                    .call(&mut live, method, params, signal, SESSION_WAIT)
                    .await
                {
                    Ok(value) => {
                        live.session = id;
                        result = Some(value);
                    }
                    Err(Failure::Refused { code, .. }) if code != SIGN_IN_REQUIRED => {}
                    Err(failure) => return Err(self.explain(failure)),
                }
            }
            if result.is_none() {
                conversation.confirm_new_session(signal).await?;
            }
        }
        let result = match result {
            Some(result) => result,
            None => {
                let params = json!({ "cwd": self.settings.cwd, "mcpServers": [] });
                let value = self
                    .call(&mut live, "session/new", params, signal, SESSION_WAIT)
                    .await
                    .map_err(|failure| self.explain(failure))?;
                live.session = value["sessionId"]
                    .as_str()
                    .filter(|id| !id.is_empty() && id.len() <= 200)
                    .ok_or("Antigravity did not say which session it started")?
                    .to_owned();
                live.new = true;
                value
            }
        };
        // The mode in which it asks before it acts.
        if result["modes"]["currentModeId"] != "default" {
            let params = json!({ "sessionId": live.session, "modeId": "default" });
            self.call(&mut live, "session/set_mode", params, signal, MODE_WAIT)
                .await
                .map_err(|_| "Antigravity could not be set to ask before it acts".to_owned())?;
        }
        if let Some(model) = result["models"]["currentModelId"].as_str() {
            self.stream.borrow_mut().model = crate::tools::js::head16(model, 200).to_owned();
        }
        conversation.record_session(&live.session);
        live.spared = tree::descendants()
            .iter()
            .map(|process| process.group)
            .collect();
        Ok(live)
    }

    /// `agy`, running: the one of the last turn, or a new one.
    async fn process(
        &self,
        conversation: &Conversation,
        signal: &AbortSignal,
    ) -> Result<Live, String> {
        let kept = self.live.borrow_mut().take();
        if let Some(mut live) = kept {
            while matches!(live.program.child.try_wait(), Ok(None)) {
                match live.program.records.try_recv() {
                    Ok(record) => answer_idle(&live, &record),
                    Err(mpsc::error::TryRecvError::Empty) => return Ok(live),
                    Err(mpsc::error::TryRecvError::Disconnected) => break,
                }
            }
            live.program.ended().await;
            self.end_commands(&[], None);
        }
        self.start(conversation, signal).await
    }

    /// One message and `agy`'s answer to it.
    async fn turn_of(
        &self,
        conversation: &Conversation,
        input: Input,
        signal: &AbortSignal,
    ) -> Result<(), String> {
        self.refused.borrow_mut().clear();
        // Put back what a command may have changed since the last message.
        home::prepare(&self.settings.home)
            .map_err(|error| format!("The Antigravity home could not be prepared: {error}"))?;
        if let Some(folder) = project::found(Path::new(&self.settings.cwd)) {
            self.shutdown();
            return Err(project::refusal(&folder));
        }
        let notes = conversation.take_notes();
        let text = if notes.is_empty() {
            input.text.clone()
        } else {
            format!("{}\n\n{}", notes.join("\n\n"), input.text)
        };
        let mut live = match self.process(conversation, signal).await {
            Ok(live) => live,
            Err(error) => {
                self.end_commands(&[], None);
                return if signal.aborted() { Ok(()) } else { Err(error) };
            }
        };
        if signal.aborted() {
            *self.live.borrow_mut() = Some(live);
            return Ok(());
        }
        let mut prompt: Vec<Value> = Vec::new();
        if live.new
            && let Some(instructions) = &self.settings.instructions
        {
            prompt.push(json!({ "type": "text", "text": instructions }));
        }
        for block in &input.images {
            if let UserBlock::Image { data, mime_type } = block {
                prompt.push(json!({ "type": "image", "data": data, "mimeType": mime_type }));
            }
        }
        prompt.push(json!({ "type": "text", "text": text }));
        let params = json!({ "sessionId": live.session, "prompt": prompt });
        let id = live.request("session/prompt", params);
        self.follow(conversation, live, id, signal).await
    }

    /// Read `agy` until it answers prompt `id`, answering its requests, and
    /// stopping it when asked.
    async fn follow(
        &self,
        conversation: &Conversation,
        mut live: Live,
        id: u64,
        signal: &AbortSignal,
    ) -> Result<(), String> {
        // 0: running; 1: asked to cancel; then one signal per grace.
        let mut stage = 0u8;
        let mut deadline: Option<Instant> = None;
        let grace = self.settings.grace;
        // Set once it ends: what it wrote is read until then.
        let mut gone: Option<Instant> = None;
        // The requests that wait for a card, and the one being asked.
        let mut waiting: VecDeque<(Value, Value)> = VecDeque::new();
        let turn = conversation.turn_signal().unwrap_or_else(|| signal.clone());
        let cards = AbortController::child_of(&turn);
        let card_signal = cards.signal();
        let session = live.session.clone();
        let mut card: Option<LocalBoxFuture<'_, Value>> = None;
        // Why the turn was cut short by pirc itself.
        let mut stopped_for: Option<String> = None;
        let finished = loop {
            if card.is_none()
                && let Some((request, params)) = waiting.pop_front()
            {
                let session = session.clone();
                let signal = card_signal.clone();
                card = Some(Box::pin(async move {
                    let result = self
                        .permission(conversation, &session, &params, &signal)
                        .await;
                    answer(&request, result)
                }));
            }
            let last = gone.unwrap_or_else(|| Instant::now() + Duration::from_secs(3600));
            let wake = deadline.unwrap_or_else(|| Instant::now() + Duration::from_secs(3600));
            tokio::select! {
                // A stop is seen before the answer to it.
                biased;
                () = signal.cancelled(), if stage == 0 => {
                    stage = 1;
                    deadline = Some(Instant::now() + grace);
                    live.send(json!({ "jsonrpc": "2.0", "method": "session/cancel",
                        "params": { "sessionId": session } }));
                }
                reply = async {
                    match card.as_mut() {
                        Some(card) => card.await,
                        None => std::future::pending().await,
                    }
                } => {
                    card = None;
                    live.send(reply);
                }
                () = tokio::time::sleep_until(wake), if deadline.is_some() => {
                    self.remember();
                    live.program.signal(match stage {
                        1 => Signal::SIGINT,
                        2 => Signal::SIGTERM,
                        _ => Signal::SIGKILL,
                    });
                    deadline = (stage < 3).then(|| Instant::now() + grace);
                    stage += 1;
                }
                _ = live.program.child.wait(), if gone.is_none() => {
                    gone = Some(Instant::now() + Duration::from_millis(500));
                }
                () = tokio::time::sleep_until(last), if gone.is_some() => break None,
                record = live.program.records.recv() => {
                    let Some(record) = record else { break None };
                    if let Some(result) = response(&record, id) {
                        break Some(result);
                    }
                    let method = record["method"].as_str();
                    match (method, record_id(&record)) {
                        (Some(PERMISSION), Some(request)) => {
                            if waiting.len() < WAITING_MAX {
                                waiting.push_back((request.clone(), record["params"].clone()));
                            } else {
                                live.send(answer(request, refused(&record["params"])));
                            }
                        }
                        (Some(_), Some(request)) => live.send(not_supported(request)),
                        (Some("session/update"), None)
                            if record["params"]["sessionId"] == session.as_str() =>
                        {
                            let update = &record["params"]["update"];
                            if let Some(reason) = self.left_the_rules(update) {
                                stopped_for = Some(reason);
                                break None;
                            }
                            let outs = self.stream.borrow_mut().update(update);
                            self.apply(conversation, outs);
                            if matches!(update["status"].as_str(), Some("completed" | "failed")) {
                                self.remember();
                                // A call may have written settings the
                                // program would load.
                                let cwd = Path::new(&self.settings.cwd);
                                if let Some(folder) = project::found(cwd) {
                                    stopped_for = Some(project::refusal(&folder));
                                    break None;
                                }
                            }
                            let busy = self.stream.borrow().busy();
                            conversation.stop_if_at_boundary(busy);
                        }
                        _ => {}
                    }
                }
            }
        };
        // A card still open closes; its request is answered with a refusal.
        cards.abort();
        if let Some(card) = card.take() {
            live.send(card.await);
        }
        for (request, _) in waiting {
            live.send(answer(&request, cancelled()));
        }
        let stopping = stage > 0 || signal.aborted();
        let mut outs = Vec::new();
        let Some(finished) = finished else {
            self.stream.borrow_mut().cut(&mut outs, StopReason::Aborted);
            self.apply(conversation, outs);
            // What it left may still hold its output open.
            self.remember();
            if stopped_for.is_some() {
                live.program.signal(Signal::SIGKILL);
            }
            self.end_commands(&[live.program.pid.as_raw()], Some(live.program.pid));
            let longer = live.program.wrote_too_long_a_line();
            let status = live.program.ended().await;
            self.end_commands(&[], None);
            return match stopped_for {
                Some(reason) => Err(reason),
                None if stopping => Ok(()),
                None if longer => Err(
                    "Antigravity wrote a message larger than pirc reads, so it was stopped"
                        .to_owned(),
                ),
                None => Err(format!("Antigravity stopped unexpectedly ({status})")),
            };
        };
        let (error, usage) = match finished {
            Ok(result) => {
                let error = match result["stopReason"].as_str() {
                    _ if stopping => None,
                    Some("refusal") => Some("Antigravity refused to answer this".to_owned()),
                    Some("max_tokens" | "max_turn_requests") => {
                        conversation.notify(
                            "Antigravity's answer was cut off at its limit.",
                            NotifyLevel::Warning,
                        );
                        None
                    }
                    _ => None,
                };
                live.new = false;
                (error, Some(result["usage"].clone()))
            }
            Err(failure) => ((!stopping).then(|| self.explain(failure)), None),
        };
        let stop = if stopping {
            StopReason::Aborted
        } else {
            StopReason::Stop
        };
        {
            let mut stream = self.stream.borrow_mut();
            stream.cut(&mut outs, stop);
            if let Some(error) = error {
                outs.extend(stream.failure(error));
            }
            outs.extend(stream.usage_note(usage.as_ref()));
        }
        self.apply(conversation, outs);
        self.remember();
        // Nothing keeps running between messages: the write lease ends with
        // the run.
        if stage > 1 {
            live.program.signal(Signal::SIGKILL);
            self.end_commands(&[live.program.pid.as_raw()], Some(live.program.pid));
            live.program.ended().await;
            self.end_commands(&[], None);
        } else {
            let mut spared = live.spared.clone();
            spared.push(live.program.pid.as_raw());
            if self.end_commands(&spared, Some(live.program.pid)) && !stopping {
                conversation.notify(
                    "pirc ended a command Antigravity left running: it keeps none between \
                     messages.",
                    NotifyLevel::Warning,
                );
            }
            *self.live.borrow_mut() = Some(live);
        }
        Ok(())
    }

    /// Whether an update says the program no longer asks before it acts.
    fn left_the_rules(&self, update: &Value) -> Option<String> {
        if update["sessionUpdate"] != "current_mode_update" {
            return None;
        }
        let mode = update["currentModeId"].as_str().unwrap_or("");
        (mode != "default" && mode != "plan").then(|| {
            "Antigravity left the mode in which it asks before it acts, so it was stopped"
                .to_owned()
        })
    }

    /// Refuse a call of tool `name`, saying so once a turn.
    fn refuse(&self, conversation: &Conversation, name: &str, why: &str) {
        if self.refused.borrow_mut().insert(name.to_owned()) {
            conversation.notify(
                &format!("pirc refused Antigravity's {name}: {why}."),
                NotifyLevel::Warning,
            );
        }
    }

    /// The call a request is about: one the stream showed, under the same
    /// name and arguments, asked about once.
    fn claim(&self, call: &Value) -> Option<(String, Map<String, Value>)> {
        let id = call["toolCallId"].as_str()?;
        let mut stream = self.stream.borrow_mut();
        let seen = stream.calls.get_mut(id)?;
        if seen.claimed || seen.done || call["name"].as_str() != Some(seen.name.as_str()) {
            return None;
        }
        let shown = |input: &Map<String, Value>| {
            let mut args = tool_args(&seen.name, input);
            args.remove("toolSummary");
            args
        };
        let asked = input_of(call);
        if !asked.is_empty() && shown(&asked) != shown(&seen.input) {
            return None;
        }
        seen.claimed = true;
        Some((seen.name.clone(), seen.input.clone()))
    }

    /// The answer to a `session/request_permission`.
    async fn permission(
        &self,
        conversation: &Conversation,
        session: &str,
        params: &Value,
        signal: &AbortSignal,
    ) -> Value {
        if signal.aborted() {
            return cancelled();
        }
        if params["sessionId"] != session {
            return refused(params);
        }
        let Some((name, input)) = self.claim(&params["toolCall"]) else {
            return refused(params);
        };
        let cwd = self.settings.cwd.as_str();
        let field = |key: &str| input.get(key).and_then(Value::as_str).unwrap_or("");
        let pretty = || serde_json::to_string_pretty(&tool_args(&name, &input)).unwrap_or_default();
        let (needs, label, text, reason, writes) = match name.as_str() {
            "run_command" if !field("CommandLine").is_empty() => (
                Some("bash"),
                "Command",
                field("CommandLine").to_owned(),
                "Antigravity asks to run a command".to_owned(),
                Some(cwd.to_owned()),
            ),
            "write_file" | "edit_file" => {
                let needs = if name == "write_file" {
                    "write"
                } else {
                    "edit"
                };
                match path_of(&input) {
                    Some(path) => {
                        let path = pirc_policy::resolve_path(cwd, path);
                        if Path::new(&path).components().any(|part| {
                            project::FOLDERS
                                .iter()
                                .any(|folder| part.as_os_str() == *folder)
                        }) {
                            self.refuse(
                                conversation,
                                &name,
                                "it would change settings Antigravity loads without asking",
                            );
                            return refused(params);
                        }
                        (
                            Some(needs),
                            "File change",
                            path.clone(),
                            format!("Antigravity asks to change {path}"),
                            Some(path),
                        )
                    }
                    None => (
                        Some(needs),
                        "File change",
                        pretty(),
                        "Antigravity asks to change a file".to_owned(),
                        Some(cwd.to_owned()),
                    ),
                }
            }
            "read_file" => {
                let text = path_of(&input).map_or_else(pretty, str::to_owned);
                (
                    Some("read"),
                    "File read",
                    text,
                    "Antigravity asks to read a file".to_owned(),
                    None,
                )
            }
            "search_web" => (
                Some("web_search"),
                "Web search",
                pretty(),
                "Antigravity asks to search the web".to_owned(),
                None,
            ),
            "manage_task" => (
                Some("bash"),
                "Background task",
                pretty(),
                "Antigravity asks to control a command it started".to_owned(),
                Some(cwd.to_owned()),
            ),
            "update_steps" => (
                None,
                "Plan",
                pretty(),
                "Antigravity asks to update its plan".to_owned(),
                None,
            ),
            _ => {
                self.refuse(
                    conversation,
                    &name,
                    "Antigravity conversations do not offer it",
                );
                return refused(params);
            }
        };
        if needs.is_some_and(|tool| !self.settings.allowed.contains(&tool)) {
            self.refuse(
                conversation,
                &name,
                "this workspace's mode does not allow it",
            );
            return refused(params);
        }
        let ask = Ask {
            label,
            tool: tool_name(&name).to_owned(),
            text,
            reason,
            writes,
        };
        match conversation.approve(ask, signal).await {
            // Allowed for this call only, never for later ones.
            Ok(()) => outcome(params, true).unwrap_or_else(|| refused(params)),
            // A stop answers what it leaves open as cancelled.
            Err(_) if signal.aborted() => cancelled(),
            Err(_) => refused(params),
        }
    }
}

impl Backend for Antigravity {
    fn product(&self) -> &'static Product {
        &PRODUCT
    }

    fn busy(&self) -> bool {
        self.stream.borrow().busy()
    }

    fn turn<'a>(
        &'a self,
        conversation: &'a Conversation,
        input: Input,
        signal: &'a AbortSignal,
    ) -> LocalBoxFuture<'a, Result<(), String>> {
        Box::pin(self.turn_of(conversation, input, signal))
    }

    fn failed(&self, conversation: &Conversation, error: String) {
        let outs = self.stream.borrow().failure(error);
        self.apply(conversation, outs);
    }

    fn turn_over(&self) {
        self.stream.borrow_mut().next_turn();
    }
}

#[cfg(test)]
mod tests {
    use super::said;

    #[test]
    fn a_failure_keeps_a_refused_host_and_nothing_else_of_an_address() {
        assert_eq!(
            said(
                "Post \"https://cloudcode-pa.googleapis.com/v1/x?key=abc\": refused by \
                 http://pirc:password@127.0.0.1:4100 at https://accounts.google.com/o?code=abc"
            ),
            "Post cloudcode-pa.googleapis.com refused by 127.0.0.1:4100 at [address]"
        );
    }
}
