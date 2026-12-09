//! The pot gate on the agent's tool path (plans/security.md, Step 3 and
//! Step 3b; P40). A pot's own session, and work a pot opened or instructed,
//! ask the Gateway (`gate.tool`) before every tool call that is not a plain
//! read; the tool runs only when the Gateway answers `allowed`. A refusal,
//! a card that waits for the user, no Gateway, or any other answer stops
//! the call. Other sessions never ask, so they pay no extra round trip.
//!
//! The Gateway decides from its own records whose session asks and at which
//! level; what this module sends about the call (a stricter class for a
//! shell command that pushes, say) can only make the decision stricter.

use std::cell::{Cell, RefCell};
use std::rc::Rc;

use pirc_protocol::effect::{
    self, CLAIM_INSTRUCTION_OP, Caller, EffectClass, GATE_TOOL_OP, INSTRUCTION_REFUSED, NodeGate,
};
use serde_json::{Map, Value, json};

use crate::LocalBoxFuture;
use crate::channels::{ChannelError, gateway_enabled, node_channels, team_child_name};
use crate::messages::Message;
use crate::session_store::{EntryData, SessionEntry};
use crate::signal::AbortSignal;

/// Set to `1` by the Node for a session a pot opened or instructed, and by a
/// gated agent for its team children.
pub const POT_WORK_ENV: &str = "PIRC_POT_WORK";
/// The custom message a pot's instruction arrives in.
pub const POT_INSTRUCTION: &str = "pot-instruction";
/// Arguments longer than this (as JSON) are not sent: such a call runs only
/// where the preset lets it run, or under a grant, never through a card.
pub const ARGS_MAX_BYTES: usize = 32 * 1024;
/// The longest description of what a call does that the Gateway accepts.
const WHAT_MAX_CHARS: usize = 100;

/// Carries one `gate.tool` request to the Gateway; its `result`, or the
/// error the Gateway or the channel answered.
pub type GateTransport = Rc<
    dyn Fn(Map<String, Value>, AbortSignal) -> LocalBoxFuture<'static, Result<Value, ChannelError>>,
>;

/// One agent's gate state.
#[derive(Default)]
pub struct EffectGate {
    /// A pot's instruction reached this session: it is a pot's work.
    work: Cell<bool>,
    /// The session was searched for an instruction once; later ones are
    /// marked as they are delivered.
    scanned: Cell<bool>,
    /// Replaces the process's own way to the Gateway (tests).
    transport: RefCell<Option<GateTransport>>,
    /// The same for claiming a pot's instruction (tests).
    claim_transport: RefCell<Option<GateTransport>>,
}

impl EffectGate {
    /// A pot instruction was delivered into this session.
    pub fn mark_work(&self) {
        self.work.set(true);
    }

    /// Whether this session is known to be a pot's work.
    pub fn is_work(&self) -> bool {
        self.work.get() || env_marks_work()
    }

    pub fn set_transport(&self, transport: GateTransport) {
        *self.transport.borrow_mut() = Some(transport);
    }

    pub fn set_claim_transport(&self, transport: GateTransport) {
        *self.claim_transport.borrow_mut() = Some(transport);
    }

    /// The way to the Gateway for claiming a pot's instruction: the test
    /// transport, or the node's Gateway channel for a node's main agent.
    /// A team child is never delivered an instruction, so it has none.
    pub fn claim_transport(&self) -> Option<GateTransport> {
        self.claim_transport
            .borrow()
            .clone()
            .or_else(process_claim_transport)
    }

    /// Whose session asks: a pot's own (`pot`, from the mode), work a pot
    /// opened or instructed (the Node's record in the environment, or an
    /// instruction in the session), or `None` for a session outside the
    /// gate. Once a session is a pot's work it stays one.
    pub fn caller(&self, pot: bool, branch: impl FnOnce() -> Vec<SessionEntry>) -> Option<Caller> {
        if pot {
            return Some(Caller::Pot);
        }
        if !self.work.get() && env_marks_work() {
            self.work.set(true);
        }
        if !self.work.get() && !self.scanned.replace(true) && has_instruction(&branch()) {
            self.work.set(true);
        }
        if self.work.get() {
            return Some(Caller::Work);
        }
        // A team child asks its parent, which answers from its own live
        // state: a child started before its parent became a pot's work is
        // gated from then on too.
        team_child().then_some(Caller::Work)
    }

    /// The way to the Gateway: the test transport, the node's Gateway
    /// channel for a node's main agent, the parent for a team child, else
    /// `None` (every gated call is then refused).
    pub fn transport(&self) -> Option<GateTransport> {
        self.transport.borrow().clone().or_else(process_transport)
    }
}

fn team_child() -> bool {
    team_child_name(&|name: &str| std::env::var(name).ok()).is_some()
}

fn env_marks_work() -> bool {
    std::env::var(POT_WORK_ENV).as_deref() == Ok("1")
}

/// Whether a pot's instruction is in the session.
pub fn has_instruction(branch: &[SessionEntry]) -> bool {
    branch.iter().any(|entry| {
        matches!(&entry.data, EntryData::Message(Message::Custom { custom_type, .. })
            if custom_type == POT_INSTRUCTION)
    })
}

fn process_transport() -> Option<GateTransport> {
    let env = |name: &str| std::env::var(name).ok();
    if team_child_name(&env).is_some() {
        return Some(Rc::new(|args, signal| {
            let call = crate::features::team::channel::parent_channel().call(
                "gate_request",
                json!({ "args": args }),
                Some(&signal),
            );
            Box::pin(async move { relayed(call.await?) })
        }));
    }
    if !gateway_enabled(&env) {
        return None;
    }
    Some(Rc::new(|args, signal| {
        let call = node_channels()
            .gateway
            .request(GATE_TOOL_OP, args, Some(&signal));
        Box::pin(call)
    }))
}

fn process_claim_transport() -> Option<GateTransport> {
    let env = |name: &str| std::env::var(name).ok();
    if team_child_name(&env).is_some() || !gateway_enabled(&env) {
        return None;
    }
    Some(Rc::new(|args, signal| {
        let call = node_channels()
            .gateway
            .request(CLAIM_INSTRUCTION_OP, args, Some(&signal));
        Box::pin(call)
    }))
}

/// What the Gateway let a claimed instruction bring with it: the model and
/// thinking level its first instruction was admitted with.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Claim {
    pub model: Option<(String, String)>,
    pub thinking: Option<String>,
}

/// The id of the instruction a pot-instruction message carries.
pub fn instruction_id(details: Option<&Value>) -> Option<String> {
    details?
        .get("instructionId")
        .and_then(Value::as_str)
        .filter(|id| !id.is_empty())
        .map(str::to_owned)
}

/// The `gate.instruction` arguments for one instruction.
pub fn claim_request(instruction_id: &str) -> Map<String, Value> {
    let mut request = Map::new();
    request.insert("instructionId".to_owned(), json!(instruction_id));
    request
}

/// Read the Gateway's answer to a claim: `Ok` only for `claimed: true`.
/// Anything else is the reason the instruction does not run.
pub fn read_claim(result: Result<Value, ChannelError>) -> Result<Claim, String> {
    let value = match result {
        Ok(value) => value,
        Err(error) if error.code() == Some(INSTRUCTION_REFUSED) => {
            return Err(error.message().trim_end_matches('.').to_owned());
        }
        Err(error) => {
            return Err(format!(
                "the gateway could not confirm it ({})",
                error.message().trim_end_matches('.')
            ));
        }
    };
    if value.get("claimed") != Some(&Value::Bool(true)) {
        return Err("the gateway gave no usable answer".to_owned());
    }
    let model = match value.get("model") {
        None | Some(Value::Null) => None,
        Some(model) => {
            let field = |name: &str| model.get(name).and_then(Value::as_str);
            match (field("provider"), field("id")) {
                (Some(provider), Some(id)) if !provider.is_empty() && !id.is_empty() => {
                    Some((provider.to_owned(), id.to_owned()))
                }
                _ => return Err("the gateway gave no usable model".to_owned()),
            }
        }
    };
    let thinking = match value.get("thinking") {
        None | Some(Value::Null) => None,
        Some(Value::String(level)) if !level.is_empty() => Some(level.clone()),
        Some(_) => return Err("the gateway gave no usable thinking level".to_owned()),
    };
    Ok(Claim { model, thinking })
}

/// A parent's answer to a child's `gate_request`: `{result}` or `{error}`.
fn relayed(answer: Value) -> Result<Value, ChannelError> {
    if let Some(error) = answer.get("error").filter(|e| !e.is_null()) {
        let field = |name: &str| error.get(name).and_then(Value::as_str).unwrap_or_default();
        return Err(ChannelError::coded(field("code"), field("message")));
    }
    Ok(answer.get("result").cloned().unwrap_or(Value::Null))
}

/// The parent's side of a child's `gate_request`: when the parent's own
/// session is not gated (`gated` is false, read when the child asks), the
/// call is allowed here; otherwise it is asked as the parent's session,
/// since the Gateway knows only that one. Errors are values, as on the team
/// channel.
pub async fn relay_request(
    gated: bool,
    transport: Option<GateTransport>,
    message: &Value,
    signal: AbortSignal,
) -> Value {
    if !gated {
        return json!({ "result": { "decision": "allowed", "scope": "none" } });
    }
    let Some(transport) = transport else {
        return json!({ "error": { "code": "unavailable",
            "message": "This team has no way to the pot gate" } });
    };
    let args = match message.get("args") {
        Some(Value::Object(args)) => args.clone(),
        _ => {
            return json!({ "error": { "code": "invalid_input",
                "message": "A gate request needs its arguments" } });
        }
    };
    match transport(args, signal).await {
        Ok(result) => json!({ "result": result }),
        Err(error) => {
            json!({ "error": { "code": error.code().unwrap_or("internal_error"), "message": error.message() } })
        }
    }
}

/// What the agent's own rules found about a shell command: a stricter
/// class, and a few words on what it does.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Hint {
    pub class: Option<EffectClass>,
    pub what: Option<String>,
    /// Where an outbound command sends to, when its text says it. A grant
    /// for an outbound shell command is bound to it; without one the user
    /// can allow the call once only.
    pub destination: Option<String>,
}

impl Hint {
    /// A shell command that writes over the network or deletes, or that
    /// the static rules find dangerous, cannot be undone in the work
    /// location: the user is asked about it unless the preset lets
    /// irreversible calls run. Other commands keep their tool's class.
    pub fn shell(command: &str, danger: Option<&str>) -> Self {
        let found = crate::auto_mode::rules::outbound_or_deleting(command);
        let destination =
            found.and_then(|what| crate::auto_mode::rules::network_destination(command, what));
        let what = found
            .map(str::to_owned)
            .or_else(|| danger.map(str::to_owned));
        Self {
            class: what
                .is_some()
                .then_some(EffectClass::IrreversibleOrOutbound),
            what: what.map(|what| what.chars().take(WHAT_MAX_CHARS).collect()),
            destination: destination.map(|to| to.chars().take(WHAT_MAX_CHARS).collect()),
        }
    }
}

/// The shell command a call runs, for the tools that run one.
pub fn shell_command<'a>(tool: &str, args: &'a Map<String, Value>) -> Option<&'a str> {
    let field = match (tool, args.get("action").and_then(Value::as_str)) {
        ("bash" | "unsandboxed_bash", _) | ("background_task", Some("start")) => "command",
        ("background_task", Some("write")) => "input",
        _ => return None,
    };
    args.get(field).and_then(Value::as_str)
}

/// Whether `tool` is asked about for `caller`.
pub fn asks(tool: &str, caller: Caller) -> bool {
    effect::node_gate(tool, caller) != NodeGate::Run
}

/// The `gate.tool` arguments for one call.
pub fn request(tool: &str, args: &Map<String, Value>, hint: &Hint) -> Map<String, Value> {
    let mut request = Map::new();
    request.insert("tool".to_owned(), json!(tool));
    let args = Value::Object(args.clone());
    if args.to_string().len() <= ARGS_MAX_BYTES {
        request.insert("args".to_owned(), args);
    }
    if let Some(class) = hint.class {
        request.insert("class".to_owned(), json!(class.as_str()));
    }
    if let Some(what) = &hint.what {
        request.insert("what".to_owned(), json!(what));
    }
    if let Some(destination) = &hint.destination {
        request.insert("destination".to_owned(), json!(destination));
    }
    request
}

/// Why the gate stopped a call: the text the model is shown instead of the
/// tool's result.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Stop {
    pub text: String,
    /// The call did not run yet because the user is asked first (an effect
    /// card waits); it is neither refused nor failed.
    pub awaiting_approval: bool,
}

impl Stop {
    fn new(text: String) -> Self {
        Self {
            text,
            awaiting_approval: false,
        }
    }
}

/// Read the Gateway's answer: `Ok` only for `allowed`; anything else stops
/// the call.
pub fn answer(tool: &str, result: Result<Value, ChannelError>) -> Result<(), Stop> {
    let value = match result {
        Ok(value) => value,
        Err(error) => {
            return Err(Stop::new(format!(
                "{tool} did not run: the pot gate could not decide it ({}). Nothing was done.",
                error.message()
            )));
        }
    };
    let text = |key: &str| value.get(key).and_then(Value::as_str).unwrap_or_default();
    match text("decision") {
        "allowed" => Ok(()),
        "refused" => Err(Stop::new(format!(
            "{tool} was refused: {}",
            text("message")
        ))),
        "awaiting_approval" => Err(Stop {
            text: format!(
                "{tool} did not run yet. {} (approval {})",
                text("message"),
                text("effectApprovalId")
            ),
            awaiting_approval: true,
        }),
        _ => Err(Stop::new(format!(
            "{tool} did not run: the pot gate gave no usable answer. Nothing was done."
        ))),
    }
}

/// A `reason` argument for the page tools of a pot's own session (P40),
/// added to a schema that does not have one.
pub fn with_page_reason(parameters: &Map<String, Value>) -> Option<Map<String, Value>> {
    let properties = parameters.get("properties")?.as_object()?;
    if properties.contains_key(effect::PAGE_REASON_ARG) {
        return None;
    }
    let mut parameters = parameters.clone();
    parameters["properties"][effect::PAGE_REASON_ARG] = json!({
        "type": "string",
        "minLength": 1,
        "maxLength": effect::PAGE_REASON_MAX,
        "description": "Why you need the page itself rather than a digest of it. The user \
                        is asked before every call and sees this reason.",
    });
    let mut required: Vec<Value> = parameters
        .get("required")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    required.push(json!(effect::PAGE_REASON_ARG));
    parameters.insert("required".to_owned(), Value::Array(required));
    Some(parameters)
}

#[cfg(test)]
mod tests;
