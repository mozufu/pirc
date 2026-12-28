//! Claude Code's `stream-json` records as pirc's events and session entries
//! (`plans/claude-code.md`, the event table). Pure: [`Stream::record`] says
//! what to do, the adapter does it in order.

use std::collections::{HashMap, HashSet};

use pirc_protocol::{
    AssistantContent, AssistantDelta, AssistantMessage, Message, StopReason, Usage, UserBlock,
};
use serde_json::{Map, Value, json};

use crate::ui::NotifyLevel;

/// The capability the adapter needs (`system/init`): stop and its receipt.
pub const REQUIRED_CAPABILITY: &str = "interrupt_receipt_v1";
/// The custom entry that shows a turn's tokens and Claude Code's cost
/// estimate.
pub const USAGE_ENTRY: &str = "claude-code.usage";
/// How much of a tool's output the conversation keeps.
const RESULT_MAX: usize = 100_000;

/// One thing to do, in the order given.
#[derive(Debug, PartialEq)]
pub enum Out {
    Emit(Value),
    /// Append to the session file.
    Store(Message),
    Init(Init),
    Notify(String, NotifyLevel),
    /// A tool call can now be asked about.
    Call,
    /// An answer Claude Code waits for.
    Reply(Value),
    /// The turn's result; its error, when it failed.
    Done(Option<String>),
}

#[derive(Debug, PartialEq)]
pub struct Init {
    pub session_id: String,
    /// Where the key came from, when the run is paid for by a key.
    pub key_source: Option<String>,
    pub supported: bool,
}

/// A tool call Claude Code's stream showed.
#[derive(Debug)]
pub struct Call {
    /// Claude Code's tool name.
    pub name: String,
    pub input: Map<String, Value>,
    /// Asked about already: a call is asked about once.
    pub claimed: bool,
    pub done: bool,
}

enum Block {
    Text(String),
    Thinking(String),
    Tool {
        id: String,
        name: String,
        input: Value,
        json: String,
    },
}

/// The assistant message being streamed.
struct Partial {
    id: String,
    message: AssistantMessage,
    /// Claude Code's block index to the position in `blocks`.
    index: HashMap<u64, usize>,
    blocks: Vec<Block>,
}

#[derive(Default)]
pub struct Stream {
    partial: Option<Partial>,
    /// Messages that arrived as `stream_event`s: their `assistant` records
    /// repeat them.
    streamed: HashSet<String>,
    /// The calls of this process, by `tool_use_id`.
    pub calls: HashMap<String, Call>,
    /// The turn's failed request: its category and text.
    error: Option<(String, String)>,
    /// The last `rate_limit_event` of the turn: rejected, and when it resets.
    rejected: Option<Option<u64>>,
    warned: bool,
    /// The turn is being stopped: its end is not an error.
    pub stopping: bool,
    model: String,
}

/// pirc's name for one of Claude Code's tools.
pub fn tool_name(name: &str) -> &str {
    match name {
        "Bash" => "bash",
        "Read" => "read",
        "Edit" | "NotebookEdit" => "edit",
        "Write" => "write",
        "AskUserQuestion" => "ask_user_question",
        other => other,
    }
}

/// A call's arguments under pirc's names, which clients know how to show.
pub fn tool_args(name: &str, input: &Map<String, Value>) -> Map<String, Value> {
    let names: &[(&str, &str)] = match name {
        "Bash" => &[("command", "command")],
        "Read" => &[
            ("file_path", "path"),
            ("offset", "offset"),
            ("limit", "limit"),
        ],
        "Edit" => &[
            ("file_path", "path"),
            ("old_string", "oldText"),
            ("new_string", "newText"),
            ("replace_all", "replaceAll"),
        ],
        "Write" => &[("file_path", "path"), ("content", "content")],
        "NotebookEdit" => &[("notebook_path", "path"), ("new_source", "newText")],
        _ => return input.clone(),
    };
    names
        .iter()
        .filter_map(|(from, to)| Some(((*to).to_owned(), input.get(*from)?.clone())))
        .collect()
}

fn text(value: &Value, key: &str) -> String {
    value
        .get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned()
}

fn number(value: &Value, key: &str) -> u64 {
    value.get(key).and_then(Value::as_u64).unwrap_or(0)
}

/// Add what an API `usage` object says to `usage`.
fn count(usage: &mut Usage, from: &Value) {
    let set = |field: &mut u64, key: &str| {
        if let Some(value) = from.get(key).and_then(Value::as_u64) {
            *field = value;
        }
    };
    set(&mut usage.input, "input_tokens");
    set(&mut usage.output, "output_tokens");
    set(&mut usage.cache_read, "cache_read_input_tokens");
    set(&mut usage.cache_write, "cache_creation_input_tokens");
    usage.total_tokens = usage.input + usage.output + usage.cache_read + usage.cache_write;
}

fn no_usage() -> Usage {
    Usage {
        input: 0,
        output: 0,
        cache_read: 0,
        cache_write: 0,
        cache_write_1h: 0,
        total_tokens: 0,
    }
}

/// An empty assistant message of Claude Code's.
pub fn assistant(model: &str) -> AssistantMessage {
    AssistantMessage {
        content: Vec::new(),
        api: pirc_protocol::claude_code::PROVIDER.to_owned(),
        provider: pirc_protocol::claude_code::PROVIDER.to_owned(),
        model: model.to_owned(),
        usage: no_usage(),
        stop_reason: StopReason::Stop,
        error_message: None,
        timestamp: crate::now_ms(),
        completed_at: None,
        canonical_provider: None,
        response_id: None,
        response_model: None,
    }
}

/// `message_start` or `message_end` with its message.
pub fn message_event(kind: &str, message: &Message) -> Out {
    Out::Emit(json!({ "type": kind, "message": message }))
}

/// A whole message at once: its start, its entry and its end.
pub fn whole(message: Message) -> Vec<Out> {
    vec![
        message_event("message_start", &message),
        Out::Store(message.clone()),
        message_event("message_end", &message),
    ]
}

fn update(delta: AssistantDelta) -> Out {
    Out::Emit(json!({ "type": "message_update", "assistantMessageEvent": delta }))
}

/// A tool result's content as pirc's blocks, cut to [`RESULT_MAX`].
fn result_blocks(content: Option<&Value>) -> Vec<UserBlock> {
    let block = |text: &str| UserBlock::Text {
        text: crate::tools::js::head16(text, RESULT_MAX).to_owned(),
        text_signature: None,
    };
    let blocks: Vec<UserBlock> = match content {
        Some(Value::String(text)) => vec![block(text)],
        Some(Value::Array(items)) => items
            .iter()
            .filter_map(|item| match item.get("type")?.as_str()? {
                "text" => Some(block(item.get("text")?.as_str()?)),
                "image" => {
                    let source = item.get("source")?;
                    Some(UserBlock::Image {
                        data: source.get("data")?.as_str()?.to_owned(),
                        mime_type: source.get("media_type")?.as_str()?.to_owned(),
                    })
                }
                _ => None,
            })
            .collect(),
        _ => Vec::new(),
    };
    if blocks.is_empty() {
        vec![block("(no output)")]
    } else {
        blocks
    }
}

fn reset_time(at: Option<u64>) -> String {
    at.map_or_else(String::new, |at| {
        format!(" It resets at {}.", crate::iso_time(at * 1000))
    })
}

/// What a failed request's category says to the user.
fn explain(category: &str, message: &str) -> String {
    let lead = match category {
        "authentication_failed" | "oauth_org_not_allowed" => {
            "Claude Code is not signed in on this node, or its sign-in expired. \
             Open a terminal on the node and sign in there."
        }
        "billing_error" => "Claude Code's request was refused for billing.",
        "rate_limit" => "Claude Code's usage limit is reached.",
        "overloaded" | "server_error" => "Anthropic's service did not answer Claude Code.",
        _ => "Claude Code's request failed.",
    };
    if message.is_empty() {
        lead.to_owned()
    } else {
        format!("{lead} ({message})")
    }
}

impl Stream {
    /// What one record means.
    pub fn record(&mut self, record: &Value) -> Vec<Out> {
        // Subagents are not offered; a record of one is not the
        // conversation's.
        if record
            .get("parent_tool_use_id")
            .is_some_and(|id| !id.is_null())
        {
            return Vec::new();
        }
        match record.get("type").and_then(Value::as_str) {
            Some("system") => self.system(record),
            Some("stream_event") => self.event(record.get("event").unwrap_or(&Value::Null)),
            Some("assistant") => self.assistant(record),
            Some("user") => self.user(record),
            Some("result") => self.result(record),
            Some("rate_limit_event") => self.rate_limit(record),
            // Nothing answers these but us: refuse, so it does not wait.
            Some("control_request") => vec![Out::Reply(json!({
                "type": "control_response",
                "response": {
                    "subtype": "error",
                    "request_id": record.get("request_id"),
                    "error": "Not supported",
                },
            }))],
            _ => Vec::new(),
        }
    }

    fn system(&mut self, record: &Value) -> Vec<Out> {
        match record.get("subtype").and_then(Value::as_str) {
            Some("init") => {
                self.model = text(record, "model");
                let source = text(record, "apiKeySource");
                vec![Out::Init(Init {
                    session_id: text(record, "session_id"),
                    key_source: (!source.is_empty() && source != "none").then_some(source),
                    supported: record
                        .get("capabilities")
                        .and_then(Value::as_array)
                        .is_some_and(|all| all.iter().any(|c| c == REQUIRED_CAPABILITY)),
                })]
            }
            Some("api_retry") => vec![Out::Emit(json!({
                "type": "auto_retry_start",
                "attempt": number(record, "attempt"),
                "maxAttempts": number(record, "max_retries"),
                "delayMs": number(record, "retry_delay_ms"),
                "errorMessage": record.get("error").and_then(Value::as_str)
                    .unwrap_or("The request failed"),
            }))],
            _ => Vec::new(),
        }
    }

    fn rate_limit(&mut self, record: &Value) -> Vec<Out> {
        let info = record.get("rate_limit_info").unwrap_or(&Value::Null);
        let resets = info.get("resetsAt").and_then(Value::as_u64);
        match info.get("status").and_then(Value::as_str) {
            Some("rejected") => {
                self.rejected = Some(resets);
                vec![Out::Notify(
                    format!(
                        "Claude Code's usage limit is reached.{}",
                        reset_time(resets)
                    ),
                    NotifyLevel::Warning,
                )]
            }
            Some("allowed_warning") if !self.warned => {
                self.warned = true;
                vec![Out::Notify(
                    format!(
                        "Claude Code is close to its usage limit.{}",
                        reset_time(resets)
                    ),
                    NotifyLevel::Warning,
                )]
            }
            Some("allowed") => {
                self.rejected = None;
                Vec::new()
            }
            _ => Vec::new(),
        }
    }

    /// Start a message, ending the one before it.
    fn start(&mut self, out: &mut Vec<Out>, id: String, model: Option<&str>) {
        self.finish(out, None);
        if let Some(model) = model {
            self.model = model.to_owned();
        }
        let message = assistant(&self.model);
        out.push(message_event(
            "message_start",
            &Message::Assistant(message.clone()),
        ));
        self.partial = Some(Partial {
            id,
            message,
            index: HashMap::new(),
            blocks: Vec::new(),
        });
    }

    /// End the message being streamed: its entry, `message_end` and the
    /// start of each of its tool calls.
    pub fn finish(&mut self, out: &mut Vec<Out>, stop: Option<StopReason>) {
        let Some(mut partial) = self.partial.take() else {
            return;
        };
        let mut calls = Vec::new();
        for block in partial.blocks {
            partial.message.content.push(match block {
                Block::Text(text) => AssistantContent::Text {
                    text,
                    text_signature: None,
                },
                Block::Thinking(thinking) => AssistantContent::Thinking {
                    thinking,
                    signature: None,
                    redacted: None,
                },
                Block::Tool { id, name, .. } => {
                    // A call cut off before its input ended is not one.
                    let Some(call) = self.calls.get(&id) else {
                        continue;
                    };
                    let arguments = tool_args(&name, &call.input);
                    calls.push((id.clone(), tool_name(&name).to_owned(), arguments.clone()));
                    AssistantContent::ToolCall {
                        id,
                        name: tool_name(&name).to_owned(),
                        arguments,
                        thought_signature: None,
                    }
                }
            });
        }
        if let Some(stop) = stop {
            partial.message.stop_reason = stop;
        } else if !calls.is_empty() {
            partial.message.stop_reason = StopReason::ToolUse;
        }
        partial.message.completed_at = Some(crate::now_ms());
        // A message with nothing in it says nothing.
        let message = Message::Assistant(partial.message);
        if matches!(&message, Message::Assistant(m) if !m.content.is_empty()) {
            out.push(Out::Store(message.clone()));
        }
        out.push(message_event("message_end", &message));
        for (id, name, args) in calls {
            out.push(Out::Emit(json!({ "type": "tool_execution_start",
                "toolCallId": id, "toolName": name, "args": args })));
        }
    }

    /// Add a block's start.
    fn open(&mut self, out: &mut Vec<Out>, index: u64, block: &Value) {
        let Some(partial) = self.partial.as_mut() else {
            return;
        };
        let position = partial.blocks.len();
        let content_index = u32::try_from(position).unwrap_or(u32::MAX);
        let block = match block.get("type").and_then(Value::as_str) {
            Some("text") => {
                out.push(update(AssistantDelta::TextStart { content_index }));
                Block::Text(String::new())
            }
            Some("thinking") => {
                out.push(update(AssistantDelta::ThinkingStart { content_index }));
                Block::Thinking(String::new())
            }
            Some("tool_use") => {
                let (id, name) = (text(block, "id"), text(block, "name"));
                out.push(update(AssistantDelta::ToolcallStart {
                    content_index,
                    id: id.clone(),
                    tool_name: tool_name(&name).to_owned(),
                }));
                Block::Tool {
                    id,
                    name,
                    input: block.get("input").cloned().unwrap_or(Value::Null),
                    json: String::new(),
                }
            }
            _ => return,
        };
        partial.index.insert(index, position);
        partial.blocks.push(block);
    }

    fn delta(&mut self, out: &mut Vec<Out>, index: u64, delta: &Value) {
        let Some(partial) = self.partial.as_mut() else {
            return;
        };
        let Some(&position) = partial.index.get(&index) else {
            return;
        };
        let content_index = u32::try_from(position).unwrap_or(u32::MAX);
        match (&mut partial.blocks[position], delta["type"].as_str()) {
            (Block::Text(all), Some("text_delta")) => {
                let delta = text(delta, "text");
                all.push_str(&delta);
                out.push(update(AssistantDelta::TextDelta {
                    content_index,
                    delta,
                }));
            }
            (Block::Thinking(all), Some("thinking_delta")) => {
                let delta = text(delta, "thinking");
                all.push_str(&delta);
                out.push(update(AssistantDelta::ThinkingDelta {
                    content_index,
                    delta,
                }));
            }
            // Arguments are shown once, under pirc's names, when complete.
            (Block::Tool { json, .. }, Some("input_json_delta")) => {
                json.push_str(&text(delta, "partial_json"));
            }
            _ => {}
        }
    }

    fn close(&mut self, out: &mut Vec<Out>, index: u64) {
        let Some(partial) = self.partial.as_mut() else {
            return;
        };
        let Some(&position) = partial.index.get(&index) else {
            return;
        };
        let content_index = u32::try_from(position).unwrap_or(u32::MAX);
        match &partial.blocks[position] {
            Block::Text(content) => out.push(update(AssistantDelta::TextEnd {
                content_index,
                content: content.clone(),
            })),
            Block::Thinking(content) => out.push(update(AssistantDelta::ThinkingEnd {
                content_index,
                content: content.clone(),
            })),
            Block::Tool {
                id,
                name,
                input,
                json,
            } => {
                let input = if json.is_empty() {
                    input.as_object().cloned()
                } else {
                    serde_json::from_str::<Map<String, Value>>(json).ok()
                };
                let Some(input) = input else { return };
                out.push(Out::Emit(json!({ "type": "message_update",
                    "assistantMessageEvent": { "type": "toolcall_end",
                        "contentIndex": content_index,
                        "toolCall": { "type": "toolCall", "id": id,
                            "name": tool_name(name), "arguments": tool_args(name, &input) } } })));
                if !id.is_empty() && !self.calls.contains_key(id) {
                    self.calls.insert(
                        id.clone(),
                        Call {
                            name: name.clone(),
                            input,
                            claimed: false,
                            done: false,
                        },
                    );
                    out.push(Out::Call);
                }
            }
        }
    }

    fn event(&mut self, event: &Value) -> Vec<Out> {
        let mut out = Vec::new();
        let index = number(event, "index");
        match event.get("type").and_then(Value::as_str) {
            Some("message_start") => {
                let message = event.get("message").unwrap_or(&Value::Null);
                let id = text(message, "id");
                self.streamed.insert(id.clone());
                self.start(&mut out, id, message.get("model").and_then(Value::as_str));
                if let Some(partial) = self.partial.as_mut() {
                    count(&mut partial.message.usage, &message["usage"]);
                }
            }
            Some("content_block_start") => {
                self.open(&mut out, index, &event["content_block"]);
            }
            Some("content_block_delta") => self.delta(&mut out, index, &event["delta"]),
            Some("content_block_stop") => self.close(&mut out, index),
            Some("message_delta") => {
                if let Some(partial) = self.partial.as_mut() {
                    count(&mut partial.message.usage, &event["usage"]);
                    if event["delta"]["stop_reason"] == "max_tokens" {
                        partial.message.stop_reason = StopReason::Length;
                    }
                }
            }
            Some("message_stop") => {
                let stop = self
                    .partial
                    .as_ref()
                    .map(|partial| partial.message.stop_reason)
                    .filter(|stop| *stop == StopReason::Length);
                self.finish(&mut out, stop);
            }
            _ => {}
        }
        out
    }

    /// A whole `assistant` record: one not streamed, or a failed request.
    fn assistant(&mut self, record: &Value) -> Vec<Out> {
        let message = record.get("message").unwrap_or(&Value::Null);
        let content = message.get("content").and_then(Value::as_array);
        if let Some(category) = record.get("error").and_then(Value::as_str) {
            let said = content
                .into_iter()
                .flatten()
                .filter_map(|block| block.get("text").and_then(Value::as_str))
                .collect::<Vec<_>>()
                .join(" ");
            self.error = Some((category.to_owned(), said));
            return Vec::new();
        }
        let id = text(message, "id");
        let mut out = Vec::new();
        if self.streamed.contains(&id) {
            return out;
        }
        if self.partial.as_ref().is_none_or(|partial| partial.id != id) {
            self.start(&mut out, id, message.get("model").and_then(Value::as_str));
        }
        for block in content.into_iter().flatten() {
            let index = self.partial.as_ref().map_or(0, |p| p.blocks.len() as u64);
            self.open(&mut out, index, block);
            let delta = match block.get("type").and_then(Value::as_str) {
                Some("text") => Some(json!({ "type": "text_delta", "text": block["text"] })),
                Some("thinking") => {
                    Some(json!({ "type": "thinking_delta", "thinking": block["thinking"] }))
                }
                _ => None,
            };
            if let Some(delta) = delta {
                self.delta(&mut out, index, &delta);
            }
            self.close(&mut out, index);
        }
        if let Some(partial) = self.partial.as_mut() {
            count(&mut partial.message.usage, &message["usage"]);
        }
        out
    }

    fn user(&mut self, record: &Value) -> Vec<Out> {
        let mut out = Vec::new();
        // `--replay-user-messages` echoes what the adapter wrote.
        if record.get("isReplay") == Some(&Value::Bool(true)) {
            return out;
        }
        let content = record["message"]["content"].as_array();
        for block in content.into_iter().flatten() {
            if block["type"] != "tool_result" {
                continue;
            }
            self.finish(&mut out, None);
            let id = text(block, "tool_use_id");
            let failed = block["is_error"] == true;
            self.result_of(&mut out, &id, result_blocks(block.get("content")), failed);
        }
        out
    }

    /// The end of call `id`, when it is one and has not ended.
    fn result_of(&mut self, out: &mut Vec<Out>, id: &str, content: Vec<UserBlock>, failed: bool) {
        let Some(call) = self.calls.get_mut(id).filter(|call| !call.done) else {
            return;
        };
        call.done = true;
        // Its input is not needed again; the id stays, so it is not reused.
        call.input = Map::new();
        let name = tool_name(&call.name).to_owned();
        let mut result = json!({ "content": content });
        if failed {
            result["isError"] = Value::Bool(true);
        }
        out.push(Out::Emit(json!({ "type": "tool_execution_end",
            "toolCallId": id, "toolName": name, "result": result, "isError": failed })));
        out.extend(whole(Message::ToolResult {
            tool_call_id: id.to_owned(),
            tool_name: name,
            content,
            details: None,
            is_error: failed,
            timestamp: crate::now_ms(),
        }));
    }

    /// Whether a call has started and not ended.
    pub fn busy(&self) -> bool {
        self.calls.values().any(|call| !call.done)
    }

    /// End what is open when a turn is cut short.
    pub fn cut(&mut self, out: &mut Vec<Out>, stop: StopReason) {
        self.finish(out, Some(stop));
        let open: Vec<String> = self
            .calls
            .iter()
            .filter(|(_, call)| !call.done)
            .map(|(id, _)| id.clone())
            .collect();
        for id in open {
            let content = result_blocks(Some(&json!("Stopped before the tool finished")));
            self.result_of(out, &id, content, true);
        }
    }

    /// The failed reply that shows a turn's error.
    pub fn failure(&self, message: String) -> Vec<Out> {
        let mut reply = assistant(&self.model);
        reply.stop_reason = StopReason::Error;
        reply.error_message = Some(message);
        whole(Message::Assistant(reply))
    }

    /// Forget what belongs to the turn that ended.
    pub fn next_turn(&mut self) {
        self.error = None;
        self.rejected = None;
        self.warned = false;
        self.stopping = false;
    }

    fn result(&mut self, record: &Value) -> Vec<Out> {
        let mut out = Vec::new();
        let failed = !self.stopping
            && (record.get("is_error") == Some(&Value::Bool(true))
                || record.get("subtype").and_then(Value::as_str) != Some("success"));
        let stop = if self.stopping {
            Some(StopReason::Aborted)
        } else {
            None
        };
        self.cut(&mut out, stop.unwrap_or(StopReason::Stop));
        let error = failed.then(|| {
            let said = record
                .get("result")
                .and_then(Value::as_str)
                .map(str::to_owned)
                .unwrap_or_else(|| {
                    record["errors"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(Value::as_str)
                        .collect::<Vec<_>>()
                        .join("; ")
                });
            if let Some(resets) = self.rejected {
                format!(
                    "Claude Code's usage limit is reached.{}",
                    reset_time(resets)
                )
            } else if let Some((category, message)) = &self.error {
                explain(category, message)
            } else if record.get("api_error_status").and_then(Value::as_u64) == Some(401) {
                explain("authentication_failed", &said)
            } else if said.is_empty() {
                format!("Claude Code stopped: {}", text(record, "subtype"))
            } else {
                format!("Claude Code stopped: {said}")
            }
        });
        if let Some(error) = &error {
            out.extend(self.failure(error.clone()));
        }
        if let Some(usage) = usage_note(record) {
            out.extend(whole(usage));
        }
        out.push(Out::Done(error));
        out
    }
}

/// The entry that shows a turn's tokens and Claude Code's cost estimate.
/// These requests do not pass through pirc, so the usage ledger has none.
fn usage_note(record: &Value) -> Option<Message> {
    let mut usage = no_usage();
    count(&mut usage, &record["usage"]);
    let cost = record.get("total_cost_usd").and_then(Value::as_f64);
    if usage.total_tokens == 0 {
        return None;
    }
    let input = usage.input + usage.cache_read + usage.cache_write;
    let mut content = format!(
        "Claude Code: {input} input tokens ({} from its cache), {} output tokens.",
        usage.cache_read, usage.output
    );
    if let Some(cost) = cost {
        content.push_str(&format!(
            " Its own estimate of the cost so far: ${cost:.4}."
        ));
    }
    Some(Message::Custom {
        custom_type: USAGE_ENTRY.to_owned(),
        content,
        display: true,
        details: Some(
            json!({ "inputTokens": usage.input, "outputTokens": usage.output,
            "cacheReadTokens": usage.cache_read, "cacheWriteTokens": usage.cache_write,
            "estimatedCostUsd": cost }),
        ),
        timestamp: crate::now_ms(),
    })
}
