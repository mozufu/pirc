//! The adapter: the node's RPC on one side, Claude Code on the other. It
//! speaks to Claude Code and translates what it says; the session file, the
//! cards and the write lease are [`crate::external::conversation`]'s.

use std::cell::RefCell;
use std::ffi::OsString;
use std::path::PathBuf;
use std::rc::Rc;
use std::time::Duration;

use nix::sys::signal::Signal;
use pirc_protocol::UserBlock;
use pirc_protocol::claude_code::{MODEL, MODEL_NAME, PROVIDER};
use serde_json::{Map, Value, json};
use tokio::sync::Notify;
use tokio::time::Instant;

use super::launch::{self, Claude, SessionArg};
use super::stream::{Init, Out, Stream};
use crate::LocalBoxFuture;
use crate::external::conversation::{self, Ask, Backend, Conversation, Input, Product, Setup};
use crate::features::ask_question::{QuestionStatus, ask_questions, validate_questions};
use crate::rpc::{RpcUi, Write};
use crate::session_store::EntryData;
use crate::signal::AbortSignal;
use crate::tools::AcquireWrite;
use crate::ui::NotifyLevel;

/// The custom entry with Claude Code's session id.
pub const SESSION_ENTRY: &str = "claude-code.session";
/// How long a permission request waits for its call to appear on the
/// stream, which is read apart from the socket.
const CALL_WAIT: Duration = Duration::from_secs(10);

pub(super) static PRODUCT: Product = Product {
    provider: PROVIDER,
    model: MODEL,
    name: MODEL_NAME,
    article: "A",
    session_entry: SESSION_ENTRY,
};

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

/// The Claude Code side of the conversation.
pub struct ClaudeCode {
    settings: Settings,
    stream: RefCell<Stream>,
    /// Claude Code between turns; taken while a turn runs.
    claude: RefCell<Option<Claude>>,
    /// A call can be asked about.
    calls: Notify,
}

/// One Claude Code conversation.
pub type Adapter = conversation::Adapter<ClaudeCode>;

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
            backend: ClaudeCode {
                settings,
                stream: RefCell::default(),
                claude: RefCell::default(),
                calls: Notify::new(),
            },
        }))
    }

    /// The answer to the permission server about call `id` of tool `tool`.
    pub async fn permission(&self, id: &str, tool: &str) -> Value {
        self.backend.permission(&self.conversation, id, tool).await
    }
}

impl ClaudeCode {
    /// End Claude Code and everything it started.
    pub fn shutdown(&self) {
        if let Some(claude) = self.claude.borrow_mut().take() {
            claude.signal(Signal::SIGKILL);
        }
        launch::end_descendants(None);
    }

    /// What needs no answer. Returns the rest.
    fn apply(&self, conversation: &Conversation, outs: Vec<Out>) -> Vec<Out> {
        let mut rest = Vec::new();
        for out in outs {
            match out {
                Out::Emit(event) => conversation.emit(event),
                Out::Store(message) => conversation.append(EntryData::Message(message)),
                Out::Notify(text, level) => conversation.notify(&text, level),
                Out::Call => self.calls.notify_waiters(),
                other => rest.push(other),
            }
        }
        rest
    }

    /// One message and Claude Code's answer to it.
    async fn answer(
        &self,
        conversation: &Conversation,
        input: Input,
        signal: &AbortSignal,
    ) -> Result<(), String> {
        let notes = conversation.take_notes();
        let text = if notes.is_empty() {
            input.text.clone()
        } else {
            format!("{}\n\n{}", notes.join("\n\n"), input.text)
        };
        let mut claude = self.process(conversation, signal).await?;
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
        self.follow(conversation, claude, signal).await
    }

    /// Claude Code, running: the one of the last turn, or a new one.
    async fn process(
        &self,
        conversation: &Conversation,
        signal: &AbortSignal,
    ) -> Result<Claude, String> {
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
        let session = self.session(conversation, signal).await?;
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

    /// Which session to start Claude Code with. A recorded one whose
    /// transcript is gone is replaced only when the user says so.
    async fn session(
        &self,
        conversation: &Conversation,
        signal: &AbortSignal,
    ) -> Result<SessionArg, String> {
        let Some(id) = conversation.recorded_session() else {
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
        conversation.confirm_new_session(signal).await?;
        Ok(SessionArg::New(crate::random_uuid()))
    }

    /// `system/init`: check the version's capabilities, record the session
    /// and say when a key pays for the run.
    fn init(&self, conversation: &Conversation, init: Init, told: &mut bool) -> Result<(), String> {
        if !init.supported {
            return Err(format!(
                "This Claude Code does not support what pirc needs ({}). Update Claude Code \
                 on this node.",
                super::stream::REQUIRED_CAPABILITY
            ));
        }
        conversation.record_session(&init.session_id);
        if let Some(source) = init.key_source
            && !*told
        {
            *told = true;
            conversation.notify(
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
    async fn follow(
        &self,
        conversation: &Conversation,
        mut claude: Claude,
        signal: &AbortSignal,
    ) -> Result<(), String> {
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
                    for out in self.apply(conversation, outs) {
                        match out {
                            Out::Init(init) => {
                                fatal = self.init(conversation, init, &mut told).err();
                            }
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
                    let busy = self.stream.borrow().busy();
                    conversation.stop_if_at_boundary(busy);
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
                self.apply(conversation, outs);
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
    async fn permission(&self, conversation: &Conversation, id: &str, tool: &str) -> Value {
        const UNKNOWN: &str = "pirc did not see this call, so it is refused";
        let Some(signal) = conversation.turn_signal() else {
            return deny("No message is being answered, so the call is refused");
        };
        let Some((name, input)) = self.claim(id, &signal).await else {
            return deny(UNKNOWN);
        };
        if name != tool {
            return deny(UNKNOWN);
        }
        if name == "AskUserQuestion" {
            return self.ask(conversation, &input, &signal).await;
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
        let ask = Ask {
            label,
            tool: super::stream::tool_name(&name).to_owned(),
            text,
            reason,
            writes,
        };
        match conversation.approve(ask, &signal).await {
            Ok(()) => allow(&input),
            Err(refusal) => deny(refusal),
        }
    }

    /// `AskUserQuestion`: a question card per question.
    async fn ask(
        &self,
        conversation: &Conversation,
        input: &Map<String, Value>,
        signal: &AbortSignal,
    ) -> Value {
        let questions = match validate_questions(input) {
            Ok(questions) => questions,
            Err(error) => return deny(error),
        };
        let result = ask_questions(conversation.ui.as_ref(), true, &questions, signal).await;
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

impl Backend for ClaudeCode {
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
        Box::pin(self.answer(conversation, input, signal))
    }

    fn failed(&self, conversation: &Conversation, error: String) {
        let outs = self.stream.borrow().failure(error);
        self.apply(conversation, outs);
    }

    fn turn_over(&self) {
        self.stream.borrow_mut().next_turn();
    }
}
