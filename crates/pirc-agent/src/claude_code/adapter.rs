//! The adapter: the node's RPC on one side, Claude Code on the other. It
//! writes pirc's session file, asks the user through pirc's approval and
//! question cards, takes the node's write lease before a call that may
//! write, and stops Claude Code.

use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::ffi::OsString;
use std::path::PathBuf;
use std::rc::Rc;
use std::time::Duration;

use nix::sys::signal::Signal;
use pirc_protocol::claude_code::{MODEL, MODEL_NAME, PROVIDER, is_reference};
use pirc_protocol::{Message, ThinkingLevel, UserBlock, UserContent};
use serde_json::{Map, Value, json};
use tokio::sync::Notify;
use tokio::time::Instant;

use super::launch::{self, Claude, SessionArg};
use super::stream::{Init, Out, Stream, whole};
use crate::LocalBoxFuture;
use crate::agent::{Delivery, NameSource, Queue};
use crate::auto_mode::{
    APPROVAL_MODE_ENTRY, ApprovalMode, compile_deny, deny_match, recorded_approval_mode,
};
use crate::features::ask_question::{QuestionStatus, ask_questions, validate_questions};
use crate::rpc::{Commands, RpcUi, Write};
use crate::session_store::{EntryData, SessionStore};
use crate::signal::{AbortController, AbortSignal};
use crate::tools::AcquireWrite;
use crate::ui::{DialogOptions, NotifyLevel, Ui};

/// The custom entry with Claude Code's session id.
pub const SESSION_ENTRY: &str = "claude-code.session";
/// How long a permission request waits for its call to appear on the
/// stream, which is read apart from the socket.
const CALL_WAIT: Duration = Duration::from_secs(10);

/// What the node chose for this conversation.
pub struct Settings {
    pub program: PathBuf,
    /// What the node wrote for Claude Code ([`super::write_files`]).
    pub files: PathBuf,
    /// The permission server's socket.
    pub socket: String,
    /// This folder's transcript directory.
    pub transcripts: PathBuf,
    /// Between the steps of a stop.
    pub grace: Duration,
    /// Claude Code's `--tools`.
    pub tools: String,
    pub env: Vec<(String, String)>,
    pub cwd: String,
    pub session_dir: String,
    /// The node's deny-list for approvals.
    pub deny: Vec<String>,
}

struct Input {
    text: String,
    images: Vec<UserBlock>,
}

pub struct Adapter {
    settings: Settings,
    write: Write,
    ui: Rc<RpcUi>,
    acquire: Option<AcquireWrite>,
    store: RefCell<SessionStore>,
    stream: RefCell<Stream>,
    /// Claude Code between turns; taken while a turn runs.
    claude: RefCell<Option<Claude>>,
    running: Cell<bool>,
    done: Notify,
    abort: RefCell<Option<AbortController>>,
    /// The current turn's signal: its cards close when it ends.
    turn: RefCell<Option<AbortSignal>>,
    /// Stop once the running tool calls end.
    boundary: Cell<bool>,
    queue: RefCell<VecDeque<Input>>,
    /// Gateway context to put before the next message.
    notes: RefCell<Vec<String>>,
    /// A call can be asked about.
    calls: Notify,
    name: RefCell<Option<String>>,
    name_source: Cell<Option<NameSource>>,
    mode: Cell<ApprovalMode>,
}

fn allow(input: &Map<String, Value>) -> Value {
    json!({ "behavior": "allow", "updatedInput": input })
}

fn deny(message: impl AsRef<str>) -> Value {
    json!({ "behavior": "deny", "message": message.as_ref() })
}

/// A user message as Claude Code reads it.
fn user_record(text: &str, images: &[UserBlock]) -> Value {
    let mut content: Vec<Value> = images
        .iter()
        .filter_map(|block| match block {
            UserBlock::Image { data, mime_type } => Some(json!({ "type": "image",
                "source": { "type": "base64", "media_type": mime_type, "data": data } })),
            UserBlock::Text { .. } => None,
        })
        .collect();
    content.push(json!({ "type": "text", "text": text }));
    json!({ "type": "user", "message": { "role": "user", "content": content },
        "parent_tool_use_id": null })
}

impl Adapter {
    /// Open the conversation: record the model reference that keeps every
    /// later runner on the adapter, and an agent that predates it from
    /// running the conversation.
    pub fn open(
        settings: Settings,
        write: Write,
        ui: Rc<RpcUi>,
        acquire: Option<AcquireWrite>,
    ) -> Result<Rc<Self>, String> {
        let mut store = SessionStore::open(PathBuf::from(&settings.session_dir), &settings.cwd)?;
        let branch = store.branch();
        let recorded = branch.iter().rev().find_map(|entry| match &entry.data {
            EntryData::ModelChange { provider, model_id } => {
                Some((provider.clone(), model_id.clone()))
            }
            _ => None,
        });
        match recorded {
            Some((provider, model)) if is_reference(&provider, &model) => {}
            Some(_) => return Err("This conversation does not run Claude Code".to_owned()),
            None => {
                store.append(EntryData::ModelChange {
                    provider: PROVIDER.to_owned(),
                    model_id: MODEL.to_owned(),
                })?;
            }
        }
        let branch = store.branch();
        let named = branch.iter().rev().find_map(|entry| match &entry.data {
            EntryData::SessionInfo { name, source } => Some((
                name.clone(),
                match source.as_deref() {
                    Some("auto") => NameSource::Auto,
                    _ => NameSource::User,
                },
            )),
            _ => None,
        });
        // "Ask" unless the user chose full access here.
        let mode = match recorded_approval_mode(&branch) {
            Some(ApprovalMode::FullAccess) => ApprovalMode::FullAccess,
            _ => ApprovalMode::ReadOnly,
        };
        let (name, name_source) = named.unzip();
        Ok(Rc::new(Self {
            settings,
            write,
            ui,
            acquire,
            store: RefCell::new(store),
            stream: RefCell::default(),
            claude: RefCell::default(),
            running: Cell::new(false),
            done: Notify::new(),
            abort: RefCell::default(),
            turn: RefCell::default(),
            boundary: Cell::new(false),
            queue: RefCell::default(),
            notes: RefCell::default(),
            calls: Notify::new(),
            name: RefCell::new(name),
            name_source: Cell::new(name_source),
            mode: Cell::new(mode),
        }))
    }

    /// End Claude Code and everything it started.
    pub fn shutdown(&self) {
        if let Some(claude) = self.claude.borrow_mut().take() {
            claude.signal(Signal::SIGKILL);
        }
        launch::end_descendants(None);
    }

    fn emit(&self, event: Value) {
        (self.write)(event);
    }

    fn append(&self, data: EntryData) {
        if let Err(error) = self.store.borrow_mut().append(data) {
            self.ui.notify(
                &format!("The conversation could not be saved: {error}"),
                NotifyLevel::Error,
            );
        }
    }

    /// What needs no answer. Returns the rest.
    fn apply(&self, outs: Vec<Out>) -> Vec<Out> {
        let mut rest = Vec::new();
        for out in outs {
            match out {
                Out::Emit(event) => self.emit(event),
                Out::Store(message) => self.append(EntryData::Message(message)),
                Out::Notify(text, level) => self.ui.notify(&text, level),
                Out::Call => self.calls.notify_waiters(),
                other => rest.push(other),
            }
        }
        rest
    }

    fn queue_update(&self) {
        let follow_up: Vec<String> = self
            .queue
            .borrow()
            .iter()
            .map(|input| input.text.clone())
            .collect();
        self.emit(json!({ "type": "queue_update", "steering": [], "followUp": follow_up }));
    }

    /// Append the user's message and show it.
    fn admit(&self, input: &Input) -> Result<(), String> {
        let content = if input.images.is_empty() {
            UserContent::Text(input.text.clone())
        } else {
            let mut blocks = vec![UserBlock::Text {
                text: input.text.clone(),
                text_signature: None,
            }];
            blocks.extend(input.images.iter().cloned());
            UserContent::Blocks(blocks)
        };
        let message = Message::User {
            content,
            timestamp: crate::now_ms(),
        };
        self.store
            .borrow_mut()
            .append(EntryData::Message(message.clone()))?;
        let value = serde_json::to_value(&message).unwrap_or_default();
        self.emit(json!({ "type": "message_start", "message": value }));
        self.emit(json!({ "type": "message_end", "message": value }));
        Ok(())
    }

    /// Name an unnamed conversation after its first message: there is no
    /// model of pirc's to name it.
    fn name_from(&self, text: &str) {
        if self.name.borrow().is_some() {
            return;
        }
        let line = text.lines().map(str::trim).find(|line| !line.is_empty());
        if let Some(line) = line {
            let name = crate::tools::js::head16(line, 60).to_owned();
            let _ = Commands::set_name(self, &name, NameSource::Auto);
        }
    }

    /// Start a run with `first`; it is in the history when this returns.
    fn start_run(self: &Rc<Self>, first: Input) -> Result<(), String> {
        self.running.set(true);
        self.boundary.set(false);
        let controller = AbortController::new();
        *self.abort.borrow_mut() = Some(controller.clone());
        self.emit(json!({ "type": "agent_start" }));
        self.name_from(&first.text);
        self.emit(json!({ "type": "turn_start" }));
        let admitted = self.admit(&first);
        if let Err(error) = &admitted {
            self.ui
                .notify(&format!("Failed to start run: {error}"), NotifyLevel::Error);
        }
        let adapter = self.clone();
        let failed = admitted.clone().is_err();
        tokio::task::spawn_local(async move {
            adapter
                .run((!failed).then_some(first), controller.signal())
                .await;
        });
        admitted
    }

    async fn run(self: Rc<Self>, mut input: Option<Input>, signal: AbortSignal) {
        while let Some(current) = input.take() {
            let turn = AbortController::child_of(&signal);
            *self.turn.borrow_mut() = Some(turn.signal());
            if let Err(error) = self.turn(current, &signal).await
                && !signal.aborted()
            {
                let outs = self.stream.borrow().failure(error);
                self.apply(outs);
            }
            // Cards of this turn close with it.
            turn.abort();
            *self.turn.borrow_mut() = None;
            self.stream.borrow_mut().next_turn();
            self.emit(json!({ "type": "turn_end" }));
            if signal.aborted() {
                break;
            }
            let next = self.queue.borrow_mut().pop_front();
            if let Some(next) = next {
                self.queue_update();
                self.emit(json!({ "type": "turn_start" }));
                match self.admit(&next) {
                    Ok(()) => input = Some(next),
                    Err(error) => self
                        .ui
                        .notify(&format!("Failed to send: {error}"), NotifyLevel::Error),
                }
            }
        }
        self.running.set(false);
        self.boundary.set(false);
        *self.abort.borrow_mut() = None;
        self.emit(json!({ "type": "agent_settled" }));
        self.done.notify_waiters();
    }

    /// One message and Claude Code's answer to it.
    async fn turn(&self, input: Input, signal: &AbortSignal) -> Result<(), String> {
        let notes = std::mem::take(&mut *self.notes.borrow_mut());
        let text = if notes.is_empty() {
            input.text.clone()
        } else {
            format!("{}\n\n{}", notes.join("\n\n"), input.text)
        };
        let mut claude = self.process(signal).await?;
        if signal.aborted() {
            *self.claude.borrow_mut() = Some(claude);
            return Ok(());
        }
        if claude
            .send(&user_record(&text, &input.images))
            .await
            .is_err()
        {
            let status = claude.ended().await;
            launch::end_descendants(None);
            return Err(format!("Claude Code stopped unexpectedly ({status})"));
        }
        self.follow(claude, signal).await
    }

    /// Claude Code, running: the one of the last turn, or a new one.
    async fn process(&self, signal: &AbortSignal) -> Result<Claude, String> {
        let kept = self.claude.borrow_mut().take();
        if let Some(mut claude) = kept {
            // Drop what it said between turns.
            while matches!(claude.child.try_wait(), Ok(None)) {
                match claude.records.try_recv() {
                    Ok(_) => {}
                    Err(tokio::sync::mpsc::error::TryRecvError::Empty) => return Ok(claude),
                    Err(tokio::sync::mpsc::error::TryRecvError::Disconnected) => break,
                }
            }
            claude.ended().await;
            launch::end_descendants(None);
        }
        let session = self.session(signal).await?;
        let args: Vec<OsString> =
            launch::arguments(&self.settings.files, &self.settings.tools, &session);
        Claude::spawn(
            &self.settings.program,
            &args,
            &self.settings.env,
            std::path::Path::new(&self.settings.cwd),
        )
        .map_err(|error| format!("Claude Code could not be started: {error}"))
    }

    /// Claude Code's session id as this session records it, when it is this
    /// session's own: a copy of a conversation starts a session of its own.
    fn recorded_session(&self) -> Option<String> {
        let entry = self
            .store
            .borrow()
            .custom_entries(SESSION_ENTRY)
            .into_iter()
            .last()?;
        let EntryData::Custom { data, .. } = entry.data else {
            return None;
        };
        if data.get("sessionDir")?.as_str()? != self.settings.session_dir {
            return None;
        }
        Some(data.get("sessionId")?.as_str()?.to_owned())
    }

    /// Which session to start Claude Code with. A recorded one whose
    /// transcript is gone is replaced only when the user says so.
    async fn session(&self, signal: &AbortSignal) -> Result<SessionArg, String> {
        let Some(id) = self.recorded_session() else {
            return Ok(SessionArg::New(crate::random_uuid()));
        };
        // Only a session id names a file here.
        let plain = id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-');
        if plain
            && self
                .settings
                .transcripts
                .join(format!("{id}.jsonl"))
                .is_file()
        {
            return Ok(SessionArg::Resume(id));
        }
        let start = self
            .ui
            .confirm(
                "Start a new Claude Code session?",
                "Claude Code no longer has the transcript of this conversation, so it \
                 cannot continue where it left off. The history in pirc stays, but a new \
                 session will not remember it.",
                DialogOptions {
                    signal: Some(signal.clone()),
                    ..DialogOptions::default()
                },
            )
            .await;
        if start == Some(true) {
            Ok(SessionArg::New(crate::random_uuid()))
        } else {
            Err(
                "Claude Code no longer has the transcript of this conversation, and no new \
                 session was started."
                    .to_owned(),
            )
        }
    }

    /// `system/init`: check the version's capabilities, record the session
    /// and say when a key pays for the run.
    fn init(&self, init: Init, told: &mut bool) -> Result<(), String> {
        if !init.supported {
            return Err(format!(
                "This Claude Code does not support what pirc needs ({}). Update Claude Code \
                 on this node.",
                super::stream::REQUIRED_CAPABILITY
            ));
        }
        if !init.session_id.is_empty() && self.recorded_session().as_ref() != Some(&init.session_id)
        {
            self.append(EntryData::Custom {
                custom_type: SESSION_ENTRY.to_owned(),
                data: json!({ "sessionId": init.session_id,
                    "sessionDir": self.settings.session_dir }),
            });
        }
        if let Some(source) = init.key_source
            && !*told
        {
            *told = true;
            self.ui.notify(
                &format!(
                    "This run uses an API key ({source}), and is billed to it rather than \
                     to a Claude subscription."
                ),
                NotifyLevel::Warning,
            );
        }
        Ok(())
    }

    /// Read Claude Code until the turn ends, stopping it when asked.
    async fn follow(&self, mut claude: Claude, signal: &AbortSignal) -> Result<(), String> {
        // 0: running; 1: asked to interrupt; then one signal per grace.
        let mut stage = 0u8;
        let mut deadline: Option<Instant> = None;
        let mut told = false;
        let grace = self.settings.grace;
        // Set once it ends: what it wrote is read until then.
        let mut gone: Option<Instant> = None;
        let finished = loop {
            let last = gone.unwrap_or_else(|| Instant::now() + Duration::from_secs(3600));
            let wake = deadline.unwrap_or_else(|| Instant::now() + Duration::from_secs(3600));
            tokio::select! {
                // A stop is seen before the record that answers it.
                biased;
                () = signal.cancelled(), if stage == 0 => {
                    stage = 1;
                    deadline = Some(Instant::now() + grace);
                    self.stream.borrow_mut().stopping = true;
                    let interrupt = json!({ "type": "control_request",
                        "request_id": crate::random_uuid(),
                        "request": { "subtype": "interrupt" } });
                    // One that does not read is stopped by the signals.
                    let _ = tokio::time::timeout(grace, claude.send(&interrupt)).await;
                }
                () = tokio::time::sleep_until(wake), if deadline.is_some() => {
                    claude.signal(match stage {
                        1 => Signal::SIGINT,
                        2 => Signal::SIGTERM,
                        _ => Signal::SIGKILL,
                    });
                    deadline = (stage < 3).then(|| Instant::now() + grace);
                    stage += 1;
                }
                _ = claude.child.wait(), if gone.is_none() => {
                    gone = Some(Instant::now() + Duration::from_millis(500));
                }
                () = tokio::time::sleep_until(last), if gone.is_some() => break None,
                record = claude.records.recv() => {
                    let Some(record) = record else { break None };
                    let outs = self.stream.borrow_mut().record(&record);
                    let mut error = None;
                    let mut fatal = None;
                    for out in self.apply(outs) {
                        match out {
                            Out::Init(init) => fatal = self.init(init, &mut told).err(),
                            Out::Reply(reply) => {
                                let _ = claude.send(&reply).await;
                            }
                            Out::Done(failed) => error = Some(failed),
                            _ => {}
                        }
                    }
                    if let Some(fatal) = fatal {
                        claude.signal(Signal::SIGKILL);
                        claude.ended().await;
                        launch::end_descendants(None);
                        return Err(fatal);
                    }
                    if error.is_some() {
                        break error;
                    }
                    if self.boundary.get() && !self.stream.borrow().busy() {
                        self.boundary.set(false);
                        if let Some(controller) = self.abort.borrow().as_ref() {
                            controller.abort();
                        }
                    }
                }
            }
        };
        match finished {
            Some(_) => {
                // A stop ends the shells; Claude Code stays for the next
                // turn unless it had to be signalled.
                if stage > 1 {
                    claude.ended().await;
                    launch::end_descendants(None);
                } else {
                    if signal.aborted() {
                        launch::end_descendants(Some((claude.pid, &self.settings.socket)));
                    }
                    #[cfg(target_os = "linux")]
                    launch::reap(Some(claude.pid));
                    *self.claude.borrow_mut() = Some(claude);
                }
                Ok(())
            }
            None => {
                let mut outs = Vec::new();
                self.stream
                    .borrow_mut()
                    .cut(&mut outs, pirc_protocol::StopReason::Aborted);
                self.apply(outs);
                // What it left may still hold its output open.
                launch::end_descendants(Some((claude.pid, &self.settings.socket)));
                let status = claude.ended().await;
                launch::end_descendants(None);
                if stage > 0 {
                    Ok(())
                } else {
                    Err(format!("Claude Code stopped unexpectedly ({status})"))
                }
            }
        }
    }

    /// The call `id` of Claude Code's stream, taken to be asked about: it is
    /// given out once.
    async fn claim(&self, id: &str, signal: &AbortSignal) -> Option<(String, Map<String, Value>)> {
        let deadline = Instant::now() + CALL_WAIT;
        loop {
            let seen = self.calls.notified();
            tokio::pin!(seen);
            seen.as_mut().enable();
            if let Some(call) = self.stream.borrow_mut().calls.get_mut(id) {
                if call.claimed || call.done {
                    return None;
                }
                call.claimed = true;
                return Some((call.name.clone(), call.input.clone()));
            }
            tokio::select! {
                () = seen => {}
                () = signal.cancelled() => return None,
                () = tokio::time::sleep_until(deadline) => return None,
            }
        }
    }

    /// The answer to the permission server about call `id` of tool `tool`.
    pub async fn permission(&self, id: &str, tool: &str) -> Value {
        const UNKNOWN: &str = "pirc did not see this call, so it is refused";
        let Some(signal) = self.turn.borrow().clone() else {
            return deny("No message is being answered, so the call is refused");
        };
        let Some((name, input)) = self.claim(id, &signal).await else {
            return deny(UNKNOWN);
        };
        if name != tool {
            return deny(UNKNOWN);
        }
        if name == "AskUserQuestion" {
            return self.ask(&input, &signal).await;
        }
        let field = |key: &str| input.get(key).and_then(Value::as_str).unwrap_or("");
        let cwd = self.settings.cwd.as_str();
        let (label, text, reason, writes) = match name.as_str() {
            "Bash" => (
                "Command",
                field("command").to_owned(),
                "Claude Code asks to run a command".to_owned(),
                Some(cwd.to_owned()),
            ),
            "Write" | "Edit" | "NotebookEdit" => {
                let path = if name == "NotebookEdit" {
                    field("notebook_path")
                } else {
                    field("file_path")
                };
                let path = pirc_policy::resolve_path(cwd, path);
                (
                    "File change",
                    path.clone(),
                    format!("Claude Code asks to change {path}"),
                    Some(path),
                )
            }
            "Read" => {
                let path = field("file_path").to_owned();
                (
                    "File read",
                    path.clone(),
                    format!("Claude Code asks to read {path}"),
                    None,
                )
            }
            _ => return deny("This tool is not offered in this conversation"),
        };
        let (patterns, _) = compile_deny(&self.settings.deny);
        let listed = deny_match(&text, &patterns);
        let read_only = self.mode.get() == ApprovalMode::ReadOnly;
        if read_only || listed.is_some() {
            let dangerous = listed.is_some();
            let message = format!(
                "{label} ({}, in {cwd}):\n\n{}\n\nReason: {}",
                super::stream::tool_name(&name),
                crate::tools::js::head16(&text, 4_000),
                listed.map_or(reason, |hit| hit.reason),
            );
            let answer = self
                .ui
                .confirm(
                    if dangerous {
                        pirc_protocol::AUTO_MODE_APPROVAL_TITLE
                    } else {
                        pirc_protocol::READ_ONLY_APPROVAL_TITLE
                    },
                    &message,
                    DialogOptions {
                        signal: Some(signal.clone()),
                        ..DialogOptions::default()
                    },
                )
                .await;
            if answer != Some(true) {
                return deny(if answer == Some(false) {
                    "The user declined it. Do not try to reach the same effect another way; \
                     explain what you intended and ask the user."
                } else {
                    "The request for approval was closed without an answer."
                });
            }
        }
        if let Some(target) = writes
            && let Some(acquire) = &self.acquire
        {
            let held = tokio::select! {
                held = acquire(target) => held,
                () = signal.cancelled() => Err("The run was stopped".to_owned()),
            };
            if let Err(error) = held {
                return deny(error);
            }
        }
        if signal.aborted() {
            return deny("The run was stopped");
        }
        allow(&input)
    }

    /// `AskUserQuestion`: a question card per question.
    async fn ask(&self, input: &Map<String, Value>, signal: &AbortSignal) -> Value {
        let questions = match validate_questions(input) {
            Ok(questions) => questions,
            Err(error) => return deny(error),
        };
        let result = ask_questions(self.ui.as_ref(), true, &questions, signal).await;
        if result.status != QuestionStatus::Answered {
            return deny("The user did not answer");
        }
        let answers: Map<String, Value> = result
            .answers
            .into_iter()
            .map(|answer| {
                let mut parts = answer.selected;
                parts.extend(answer.custom_text);
                (answer.question, Value::String(parts.join(", ")))
            })
            .collect();
        let mut updated = input.clone();
        updated.insert("answers".to_owned(), Value::Object(answers));
        allow(&updated)
    }
}

impl Commands for Adapter {
    fn refresh_models(&self) -> LocalBoxFuture<'_, ()> {
        Box::pin(async {})
    }

    fn is_running(&self) -> bool {
        self.running.get()
    }

    fn prompt(self: &Rc<Self>, text: String, images: Vec<UserBlock>) -> Result<(), String> {
        if self.running.get() {
            return Err("Claude Code is already answering".to_owned());
        }
        self.start_run(Input { text, images })
    }

    /// There is no steering: the message follows the turn.
    fn steer(self: &Rc<Self>, text: String, images: Vec<UserBlock>) {
        self.follow_up(text, images);
    }

    fn follow_up(self: &Rc<Self>, text: String, images: Vec<UserBlock>) {
        if !self.running.get() {
            let _ = self.start_run(Input { text, images });
            return;
        }
        self.queue.borrow_mut().push_back(Input { text, images });
        self.queue_update();
    }

    fn abort(self: &Rc<Self>) {
        if let Some(controller) = self.abort.borrow().as_ref() {
            controller.abort();
        }
        self.ui.cancel_all();
    }

    fn abort_at_tool_boundary(self: &Rc<Self>) {
        if self.running.get() && self.stream.borrow().busy() {
            self.boundary.set(true);
        } else {
            self.abort();
        }
    }

    fn idle(&self) -> LocalBoxFuture<'_, ()> {
        Box::pin(async {
            loop {
                let done = self.done.notified();
                tokio::pin!(done);
                done.as_mut().enable();
                if !self.running.get() {
                    return;
                }
                done.await;
            }
        })
    }

    fn send_now(self: &Rc<Self>, _: Queue, _: usize, _: &str) -> Result<(), String> {
        Err("Claude Code takes a queued message after its answer".to_owned())
    }

    fn clear_queue(self: &Rc<Self>) -> Value {
        let follow_up: Vec<String> = self
            .queue
            .borrow_mut()
            .drain(..)
            .map(|input| input.text)
            .collect();
        self.queue_update();
        json!({ "steering": [], "followUp": follow_up })
    }

    fn state(&self) -> Value {
        let store = self.store.borrow();
        json!({
            "sessionId": store.session_id(),
            "sessionFile": store.file.display().to_string(),
            "sessionName": *self.name.borrow(),
            "sessionNameSource": self.name_source.get().map(|source| match source {
                NameSource::User => "user",
                NameSource::Auto => "auto",
            }),
            "model": { "provider": PROVIDER, "id": MODEL, "name": MODEL_NAME,
                "reasoning": false },
            "thinkingLevel": ThinkingLevel::Off,
            "approvalMode": self.mode.get().as_str(),
            "defaultApprovalMode": ApprovalMode::ReadOnly.as_str(),
            "isStreaming": self.running.get(),
            "completionWaiting": false,
            "isCompacting": false,
            "messageCount": store.all_messages().len(),
            "pendingMessageCount": self.queue.borrow().len(),
        })
    }

    fn all_messages(&self) -> Vec<Message> {
        self.store.borrow().all_messages()
    }

    fn compact(self: &Rc<Self>, _: Option<String>) -> LocalBoxFuture<'_, Result<Value, String>> {
        Box::pin(async { Err("Claude Code compacts its own conversations".to_owned()) })
    }

    fn command_list(&self) -> Vec<Value> {
        Vec::new()
    }

    fn available_models(&self) -> Vec<Value> {
        Vec::new()
    }

    fn set_model(&self, provider: &str, id: &str) -> Result<(), String> {
        if is_reference(provider, id) {
            Ok(())
        } else {
            Err("This conversation runs Claude Code; its model cannot be changed".to_owned())
        }
    }

    fn set_thinking(&self, _: &str) -> Result<(), String> {
        Err("Claude Code chooses how much it thinks".to_owned())
    }

    fn set_approval_mode(self: &Rc<Self>, mode: &str) -> Result<(), String> {
        let parsed = ApprovalMode::parse(mode)
            .filter(|mode| *mode != ApprovalMode::Auto)
            .ok_or("A Claude Code conversation asks (read-only) or has full access")?;
        self.store.borrow_mut().append(EntryData::Custom {
            custom_type: APPROVAL_MODE_ENTRY.to_owned(),
            data: json!({ "mode": parsed.as_str() }),
        })?;
        self.mode.set(parsed);
        self.emit(json!({ "type": "approval_mode_changed", "mode": parsed.as_str() }));
        Ok(())
    }

    fn set_role(&self, _: &str) -> Result<(), String> {
        Err("Roles do not apply to a Claude Code conversation".to_owned())
    }

    fn set_name(&self, name: &str, source: NameSource) -> Result<(), String> {
        if self.name.borrow().as_deref() == Some(name) && self.name_source.get() == Some(source) {
            return Ok(());
        }
        let source_text = match source {
            NameSource::User => "user",
            NameSource::Auto => "auto",
        };
        self.store.borrow_mut().append(EntryData::SessionInfo {
            name: name.to_owned(),
            source: Some(source_text.to_owned()),
        })?;
        *self.name.borrow_mut() = Some(name.to_owned());
        self.name_source.set(Some(source));
        self.emit(json!({ "type": "session_name_changed", "name": name,
            "source": source_text }));
        Ok(())
    }

    fn last_context(&self) -> Option<Value> {
        None
    }

    fn panel_state(self: &Rc<Self>) -> Value {
        json!({})
    }

    /// Context without a turn (an environment change) goes before the next
    /// message; nothing from the gateway may wake this conversation.
    fn deliver(
        self: &Rc<Self>,
        delivery: Delivery,
        trigger_turn: bool,
        _follow_up: bool,
    ) -> Result<(), String> {
        if trigger_turn {
            return Err("Messages cannot be delivered to a Claude Code conversation".to_owned());
        }
        let message = Message::Custom {
            custom_type: delivery.custom_type,
            content: delivery.content.clone(),
            display: delivery.display,
            details: delivery.details,
            timestamp: crate::now_ms(),
        };
        self.notes.borrow_mut().push(delivery.content);
        for out in whole(message) {
            match out {
                Out::Emit(event) => self.emit(event),
                Out::Store(message) => self.append(EntryData::Message(message)),
                _ => {}
            }
        }
        Ok(())
    }
}
