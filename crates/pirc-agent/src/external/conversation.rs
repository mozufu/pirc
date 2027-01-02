//! The node's RPC side of a conversation that an installed program answers:
//! pirc's session file, the queue of messages, the approval cards and the
//! write lease. A [`Backend`] speaks to the program.

use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::path::PathBuf;
use std::process::ExitCode;
use std::rc::Rc;
use std::time::Duration;

use pirc_protocol::mode::Mode;
use pirc_protocol::{Message, ThinkingLevel, UserBlock, UserContent};
use serde_json::{Value, json};
use tokio::sync::{Notify, mpsc};

use crate::LocalBoxFuture;
use crate::agent::{Delivery, NameSource, Queue};
use crate::auto_mode::{
    APPROVAL_MODE_ENTRY, ApprovalMode, compile_deny, deny_match, erases_everything,
    erases_workspace, recorded_approval_mode,
};
use crate::channels::node_channels;
use crate::rpc::{Commands, RpcUi, Write, stdout_write};
use crate::session_store::{EntryData, SessionStore};
use crate::signal::{AbortController, AbortSignal};
use crate::tools::AcquireWrite;
use crate::ui::{DialogOptions, NotifyLevel, Ui};

/// Which program a conversation runs, and the words that name it.
pub struct Product {
    /// The provider and model of the reference that chooses it.
    pub provider: &'static str,
    pub model: &'static str,
    /// Its name in messages.
    pub name: &'static str,
    /// The article its name takes: "A" or "An".
    pub article: &'static str,
    /// The custom entry with the program's session id.
    pub session_entry: &'static str,
}

impl Product {
    /// "a Claude Code conversation", "an Antigravity conversation".
    fn a_conversation(&self) -> String {
        format!(
            "{} {} conversation",
            self.article.to_ascii_lowercase(),
            self.name
        )
    }

    fn is_reference(&self, provider: &str, model: &str) -> bool {
        provider == self.provider && model == self.model
    }
}

/// Where a conversation lives, and what the node says about approvals.
pub struct Setup {
    pub cwd: String,
    pub session_dir: String,
    /// The node's deny-list for approvals.
    pub deny: Vec<String>,
}

/// One message of the user's.
pub struct Input {
    pub text: String,
    pub images: Vec<UserBlock>,
}

/// A request to ask the user about, and what it writes.
pub struct Ask {
    /// "Command", "File change".
    pub label: &'static str,
    /// pirc's name for the tool.
    pub tool: String,
    pub text: String,
    pub reason: String,
    /// The path whose write lease the call needs, if it may write.
    pub writes: Option<String>,
}

/// The program behind a conversation.
pub trait Backend: 'static {
    fn product(&self) -> &'static Product;
    /// Whether a tool call has started and not ended.
    fn busy(&self) -> bool;
    /// One message and the program's answer to it. The message is in the
    /// history already.
    fn turn<'a>(
        &'a self,
        conversation: &'a Conversation,
        input: Input,
        signal: &'a AbortSignal,
    ) -> LocalBoxFuture<'a, Result<(), String>>;
    /// Show a turn's failure.
    fn failed(&self, conversation: &Conversation, error: String);
    /// Forget what belongs to the turn that ended.
    fn turn_over(&self);
}

/// The parts of a conversation that do not depend on the program.
pub struct Conversation {
    product: &'static Product,
    pub setup: Setup,
    write: Write,
    pub ui: Rc<RpcUi>,
    acquire: Option<AcquireWrite>,
    store: RefCell<SessionStore>,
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
    name: RefCell<Option<String>>,
    name_source: Cell<Option<NameSource>>,
    mode: Cell<ApprovalMode>,
}

impl Conversation {
    /// Open the conversation: record the model reference that keeps every
    /// later runner on this adapter, and an agent that predates it from
    /// running the conversation.
    pub fn open(
        product: &'static Product,
        setup: Setup,
        write: Write,
        ui: Rc<RpcUi>,
        acquire: Option<AcquireWrite>,
    ) -> Result<Self, String> {
        let mut store = SessionStore::open(PathBuf::from(&setup.session_dir), &setup.cwd)?;
        let branch = store.branch();
        let recorded = branch.iter().rev().find_map(|entry| match &entry.data {
            EntryData::ModelChange { provider, model_id } => {
                Some((provider.clone(), model_id.clone()))
            }
            _ => None,
        });
        match recorded {
            Some((provider, model)) if product.is_reference(&provider, &model) => {}
            Some(_) => return Err(format!("This conversation does not run {}", product.name)),
            None => {
                store.append(EntryData::ModelChange {
                    provider: product.provider.to_owned(),
                    model_id: product.model.to_owned(),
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
        Ok(Self {
            product,
            setup,
            write,
            ui,
            acquire,
            store: RefCell::new(store),
            running: Cell::new(false),
            done: Notify::new(),
            abort: RefCell::default(),
            turn: RefCell::default(),
            boundary: Cell::new(false),
            queue: RefCell::default(),
            notes: RefCell::default(),
            name: RefCell::new(name),
            name_source: Cell::new(name_source),
            mode: Cell::new(mode),
        })
    }

    pub fn emit(&self, event: Value) {
        (self.write)(event);
    }

    pub fn append(&self, data: EntryData) {
        if let Err(error) = self.store.borrow_mut().append(data) {
            self.notify(
                &format!("The conversation could not be saved: {error}"),
                NotifyLevel::Error,
            );
        }
    }

    pub fn notify(&self, message: &str, level: NotifyLevel) {
        self.ui.notify(message, level);
    }

    /// The signal of the turn being answered.
    pub fn turn_signal(&self) -> Option<AbortSignal> {
        self.turn.borrow().clone()
    }

    /// The gateway context to put before the next message, once.
    pub fn take_notes(&self) -> Vec<String> {
        std::mem::take(&mut *self.notes.borrow_mut())
    }

    /// End the run here, when a stop waits for the running tool calls and
    /// none is left (`busy`).
    pub fn stop_if_at_boundary(&self, busy: bool) {
        if self.boundary.get() && !busy {
            self.boundary.set(false);
            if let Some(controller) = self.abort.borrow().as_ref() {
                controller.abort();
            }
        }
    }

    /// The program's session id as this session records it, when it is this
    /// session's own: a copy of a conversation starts a session of its own.
    pub fn recorded_session(&self) -> Option<String> {
        let entry = self
            .store
            .borrow()
            .custom_entries(self.product.session_entry)
            .into_iter()
            .last()?;
        let EntryData::Custom { data, .. } = entry.data else {
            return None;
        };
        if data.get("sessionDir")?.as_str()? != self.setup.session_dir {
            return None;
        }
        Some(data.get("sessionId")?.as_str()?.to_owned())
    }

    /// Record `id` as the program's session, unless it is recorded already.
    pub fn record_session(&self, id: &str) {
        if !id.is_empty() && self.recorded_session().as_deref() != Some(id) {
            self.append(EntryData::Custom {
                custom_type: self.product.session_entry.to_owned(),
                data: json!({ "sessionId": id, "sessionDir": self.setup.session_dir }),
            });
        }
    }

    /// Ask the user whether to replace a session the program lost.
    pub async fn confirm_new_session(&self, signal: &AbortSignal) -> Result<(), String> {
        let name = self.product.name;
        let start = self
            .ui
            .confirm(
                &format!("Start a new {name} session?"),
                &format!(
                    "{name} no longer has the transcript of this conversation, so it cannot \
                     continue where it left off. The history in pirc stays, but a new session \
                     will not remember it."
                ),
                DialogOptions {
                    signal: Some(signal.clone()),
                    ..DialogOptions::default()
                },
            )
            .await;
        if start == Some(true) {
            Ok(())
        } else {
            Err(format!(
                "{name} no longer has the transcript of this conversation, and no new \
                 session was started."
            ))
        }
    }

    /// Ask the user about one request, take the write lease it needs, and say
    /// whether it may go ahead. The message of a refusal is for the program.
    pub async fn approve(&self, ask: Ask, signal: &AbortSignal) -> Result<(), String> {
        let cwd = self.setup.cwd.as_str();
        let roots = [cwd.to_owned()];
        let command = ask.label == "Command";
        if command && let Some(refusal) = erases_everything(&ask.text, cwd, &roots) {
            return Err(refusal);
        }
        let (patterns, _) = compile_deny(&self.setup.deny);
        let listed = deny_match(&ask.text, &patterns)
            .map(|hit| hit.reason)
            .or_else(|| {
                let root = command.then(|| erases_workspace(&ask.text, cwd, &roots))??;
                Some(format!("deletes an entire workspace root ({root})"))
            });
        let read_only = self.mode.get() == ApprovalMode::ReadOnly;
        if read_only || listed.is_some() {
            let dangerous = listed.is_some();
            let message = format!(
                "{} ({}, in {cwd}):\n\n{}\n\nReason: {}",
                ask.label,
                ask.tool,
                crate::tools::js::head16(&ask.text, 4_000),
                listed.unwrap_or(ask.reason),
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
                return Err(if answer == Some(false) {
                    "The user declined it. Do not try to reach the same effect another way; \
                     explain what you intended and ask the user."
                } else {
                    "The request for approval was closed without an answer."
                }
                .to_owned());
            }
        }
        if let Some(target) = ask.writes
            && let Some(acquire) = &self.acquire
        {
            tokio::select! {
                held = acquire(target) => held,
                () = signal.cancelled() => Err("The run was stopped".to_owned()),
            }?;
        }
        if signal.aborted() {
            return Err("The run was stopped".to_owned());
        }
        Ok(())
    }

    /// A custom message pirc shows without asking the program: its events and
    /// its entry.
    pub fn show(&self, message: Message) {
        let value = serde_json::to_value(&message).unwrap_or_default();
        self.emit(json!({ "type": "message_start", "message": value }));
        self.append(EntryData::Message(message));
        self.emit(json!({ "type": "message_end", "message": value }));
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
            let _ = self.rename(&name, NameSource::Auto);
        }
    }

    fn rename(&self, name: &str, source: NameSource) -> Result<(), String> {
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
}

/// A conversation and the program that answers it.
pub struct Adapter<B> {
    pub conversation: Conversation,
    pub backend: B,
}

impl<B: Backend> Adapter<B> {
    /// Start a run with `first`; it is in the history when this returns.
    fn start_run(self: &Rc<Self>, first: Input) -> Result<(), String> {
        let conversation = &self.conversation;
        conversation.running.set(true);
        conversation.boundary.set(false);
        let controller = AbortController::new();
        *conversation.abort.borrow_mut() = Some(controller.clone());
        conversation.emit(json!({ "type": "agent_start" }));
        conversation.name_from(&first.text);
        conversation.emit(json!({ "type": "turn_start" }));
        let admitted = conversation.admit(&first);
        if let Err(error) = &admitted {
            conversation.notify(&format!("Failed to start run: {error}"), NotifyLevel::Error);
        }
        let adapter = self.clone();
        let failed = admitted.is_err();
        tokio::task::spawn_local(async move {
            adapter
                .run((!failed).then_some(first), controller.signal())
                .await;
        });
        admitted
    }

    async fn run(self: Rc<Self>, mut input: Option<Input>, signal: AbortSignal) {
        let conversation = &self.conversation;
        while let Some(current) = input.take() {
            let turn = AbortController::child_of(&signal);
            *conversation.turn.borrow_mut() = Some(turn.signal());
            if let Err(error) = self.backend.turn(conversation, current, &signal).await
                && !signal.aborted()
            {
                self.backend.failed(conversation, error);
            }
            // Cards of this turn close with it.
            turn.abort();
            *conversation.turn.borrow_mut() = None;
            self.backend.turn_over();
            conversation.emit(json!({ "type": "turn_end" }));
            if signal.aborted() {
                break;
            }
            let next = conversation.queue.borrow_mut().pop_front();
            if let Some(next) = next {
                conversation.queue_update();
                conversation.emit(json!({ "type": "turn_start" }));
                match conversation.admit(&next) {
                    Ok(()) => input = Some(next),
                    Err(error) => {
                        conversation.notify(&format!("Failed to send: {error}"), NotifyLevel::Error)
                    }
                }
            }
        }
        conversation.running.set(false);
        conversation.boundary.set(false);
        *conversation.abort.borrow_mut() = None;
        conversation.emit(json!({ "type": "agent_settled" }));
        conversation.done.notify_waiters();
    }
}

impl<B: Backend> Commands for Adapter<B> {
    fn refresh_models(&self) -> LocalBoxFuture<'_, ()> {
        Box::pin(async {})
    }

    fn is_running(&self) -> bool {
        self.conversation.running.get()
    }

    fn prompt(self: &Rc<Self>, text: String, images: Vec<UserBlock>) -> Result<(), String> {
        if self.conversation.running.get() {
            return Err(format!(
                "{} is already answering",
                self.backend.product().name
            ));
        }
        self.start_run(Input { text, images })
    }

    /// There is no steering: the message follows the turn.
    fn steer(self: &Rc<Self>, text: String, images: Vec<UserBlock>) -> Result<(), String> {
        self.follow_up(text, images)
    }

    fn follow_up(self: &Rc<Self>, text: String, images: Vec<UserBlock>) -> Result<(), String> {
        if !self.conversation.running.get() {
            return self.start_run(Input { text, images });
        }
        self.conversation
            .queue
            .borrow_mut()
            .push_back(Input { text, images });
        self.conversation.queue_update();
        Ok(())
    }

    fn abort(self: &Rc<Self>) {
        if let Some(controller) = self.conversation.abort.borrow().as_ref() {
            controller.abort();
        }
        self.conversation.ui.cancel_all();
    }

    fn abort_at_tool_boundary(self: &Rc<Self>) {
        if self.conversation.running.get() && self.backend.busy() {
            self.conversation.boundary.set(true);
        } else {
            self.abort();
        }
    }

    fn idle(&self) -> LocalBoxFuture<'_, ()> {
        Box::pin(async {
            loop {
                let done = self.conversation.done.notified();
                tokio::pin!(done);
                done.as_mut().enable();
                if !self.conversation.running.get() {
                    return;
                }
                done.await;
            }
        })
    }

    fn send_now(self: &Rc<Self>, _: Queue, _: usize, _: &str) -> Result<(), String> {
        Err(format!(
            "{} takes a queued message after its answer",
            self.backend.product().name
        ))
    }

    fn remove_queued(&self, queue: Queue, index: usize, text: &str) -> Result<(), String> {
        let mut waiting = self.conversation.queue.borrow_mut();
        if !matches!(queue, Queue::FollowUp)
            || waiting.get(index).is_none_or(|input| input.text != text)
        {
            return Err("That message is no longer queued".to_owned());
        }
        waiting.remove(index);
        drop(waiting);
        self.conversation.queue_update();
        Ok(())
    }

    fn clear_queue(self: &Rc<Self>) -> Value {
        let follow_up: Vec<String> = self
            .conversation
            .queue
            .borrow_mut()
            .drain(..)
            .map(|input| input.text)
            .collect();
        self.conversation.queue_update();
        json!({ "steering": [], "followUp": follow_up })
    }

    fn state(&self) -> Value {
        let conversation = &self.conversation;
        let product = self.backend.product();
        let store = conversation.store.borrow();
        json!({
            "sessionId": store.session_id(),
            "sessionFile": store.file.display().to_string(),
            "sessionName": *conversation.name.borrow(),
            "sessionNameSource": conversation.name_source.get().map(|source| match source {
                NameSource::User => "user",
                NameSource::Auto => "auto",
            }),
            "model": { "provider": product.provider, "id": product.model,
                "name": product.name, "reasoning": false },
            "thinkingLevel": ThinkingLevel::Off,
            "approvalMode": conversation.mode.get().as_str(),
            "defaultApprovalMode": ApprovalMode::ReadOnly.as_str(),
            "isStreaming": conversation.running.get(),
            "completionWaiting": false,
            "isCompacting": false,
            "messageCount": store.message_count(),
            "pendingMessageCount": conversation.queue.borrow().len(),
        })
    }

    fn all_messages(&self) -> Vec<Message> {
        self.conversation.store.borrow().all_messages()
    }

    fn compact(self: &Rc<Self>, _: Option<String>) -> LocalBoxFuture<'_, Result<Value, String>> {
        Box::pin(async {
            Err(format!(
                "{} compacts its own conversations",
                self.backend.product().name
            ))
        })
    }

    fn command_list(&self) -> Vec<Value> {
        Vec::new()
    }

    fn available_models(&self) -> Vec<Value> {
        Vec::new()
    }

    fn set_model(&self, provider: &str, id: &str) -> Result<(), String> {
        let product = self.backend.product();
        if product.is_reference(provider, id) {
            Ok(())
        } else {
            Err(format!(
                "This conversation runs {}; its model cannot be changed",
                product.name
            ))
        }
    }

    fn set_thinking(&self, _: &str) -> Result<(), String> {
        Err(format!(
            "{} chooses how much it thinks",
            self.backend.product().name
        ))
    }

    fn set_approval_mode(self: &Rc<Self>, mode: &str) -> Result<(), String> {
        let product = self.backend.product();
        let parsed = ApprovalMode::parse(mode)
            .filter(|mode| *mode != ApprovalMode::Auto)
            .ok_or_else(|| {
                format!(
                    "{} {} conversation asks (read-only) or has full access",
                    product.article, product.name
                )
            })?;
        let conversation = &self.conversation;
        conversation.store.borrow_mut().append(EntryData::Custom {
            custom_type: APPROVAL_MODE_ENTRY.to_owned(),
            data: json!({ "mode": parsed.as_str() }),
        })?;
        conversation.mode.set(parsed);
        conversation.emit(json!({ "type": "approval_mode_changed", "mode": parsed.as_str() }));
        Ok(())
    }

    fn set_role(&self, _: &str) -> Result<(), String> {
        Err(format!(
            "Roles do not apply to {}",
            self.backend.product().a_conversation()
        ))
    }

    fn set_name(&self, name: &str, source: NameSource) -> Result<(), String> {
        self.conversation.rename(name, source)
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
            return Err(format!(
                "Messages cannot be delivered to {}",
                self.backend.product().a_conversation()
            ));
        }
        let message = Message::Custom {
            custom_type: delivery.custom_type,
            content: delivery.content.clone(),
            display: delivery.display,
            details: delivery.details,
            timestamp: crate::now_ms(),
        };
        self.conversation.notes.borrow_mut().push(delivery.content);
        self.conversation.show(message);
        Ok(())
    }
}

/// What an adapter reads before it opens its conversation.
pub struct Start {
    /// Its directory, working folder and mode.
    pub session_dir: String,
    pub cwd: String,
    pub mode: Mode,
    pub write: Write,
    pub ui: Rc<RpcUi>,
    lines: mpsc::UnboundedReceiver<String>,
}

impl Start {
    /// Read the node's configure message and the mode; `product` runs Work
    /// conversations only.
    pub async fn read(product: &Product, args: &[String]) -> Result<Self, String> {
        let parsed = crate::run::parse_args(args);
        let Some(crate::run::Arg::Value(session_dir)) = parsed.session_dir else {
            return Err("--session-dir is required".to_owned());
        };
        let cwd = std::env::current_dir()
            .map_err(|error| error.to_string())?
            .to_string_lossy()
            .into_owned();
        let write = stdout_write();
        let ui = RpcUi::new(write.clone());
        let mut lines = crate::run::stdin_lines();
        let configured = crate::run::read_configure(&mut lines).await?;
        crate::state_io::configure(configured.persistence)?;
        let mode: Mode = serde_json::from_str(&required("PIRC_MODE")?)
            .map_err(|error| format!("Invalid PIRC_MODE: {error}"))?;
        // The node refuses these already: Work conversations only.
        if mode.pot || mode.full_assistant() {
            return Err(format!("{} runs Work conversations only", product.name));
        }
        Ok(Self {
            session_dir,
            cwd,
            mode,
            write,
            ui,
            lines,
        })
    }

    /// Answer the node until it closes or the process is told to end; then
    /// stop the answer under way and `shutdown` what is left.
    pub async fn serve<B: Backend>(
        mut self,
        adapter: Rc<Adapter<B>>,
        shutdown: impl FnOnce(&B),
    ) -> Result<(), String> {
        let channels = node_channels();
        let signal = |kind| tokio::signal::unix::signal(kind).map_err(|error| error.to_string());
        let mut terminate = signal(tokio::signal::unix::SignalKind::terminate())?;
        let mut interrupt = signal(tokio::signal::unix::SignalKind::interrupt())?;
        let served = tokio::select! {
            served = crate::rpc::serve(adapter.clone(), self.ui.clone(), channels.clone(),
                self.write.clone(), &mut self.lines) => served,
            _ = terminate.recv() => Ok(()),
            _ = interrupt.recv() => Ok(()),
        };
        // Stop the answer under way, then end whatever is left.
        Commands::abort(&adapter);
        channels.close_all();
        let _ =
            tokio::time::timeout(Duration::from_secs(10), Commands::idle(adapter.as_ref())).await;
        shutdown(&adapter.backend);
        served
    }
}

/// An environment variable the node must have set.
pub fn required(name: &str) -> Result<String, String> {
    std::env::var(name)
        .ok()
        .filter(|value| !value.is_empty())
        .ok_or_else(|| format!("{name} is required"))
}

/// Run an adapter's `body` on its single-threaded runtime.
pub fn run_process(body: impl Future<Output = Result<(), String>>) -> ExitCode {
    crate::orphan::watch();
    // The RPC pipes and what the program inherits from here are not for the
    // tools in this sandbox.
    #[cfg(target_os = "linux")]
    if let Err(error) =
        nix::sys::prctl::set_dumpable(false).and_then(|()| nix::sys::prctl::set_no_new_privs())
    {
        eprintln!("error: cannot protect agent RPC process: {error}");
        return ExitCode::FAILURE;
    }
    let runtime = match tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(error) => {
            eprintln!("error: {error}");
            return ExitCode::FAILURE;
        }
    };
    let local = tokio::task::LocalSet::new();
    match runtime.block_on(local.run_until(body)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("error: {error}");
            ExitCode::FAILURE
        }
    }
}
