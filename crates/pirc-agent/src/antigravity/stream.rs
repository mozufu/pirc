//! The `session/update` notifications of the Agent Client Protocol as pirc's
//! events and session entries. Pure: [`Stream::update`] says what to do, the
//! adapter does it in order.

use std::collections::HashMap;

use pirc_protocol::antigravity::PROVIDER;
use pirc_protocol::{
    AssistantContent, AssistantDelta, AssistantMessage, Message, StopReason, Usage, UserBlock,
};
use serde_json::{Map, Value, json};

/// The custom entry that shows a turn's tokens.
pub const USAGE_ENTRY: &str = "antigravity.usage";
/// How much of a tool's output the conversation keeps.
const RESULT_MAX: usize = 100_000;
/// How much of an answer, text and reasoning, one turn keeps.
const TEXT_MAX: usize = 4 * 1024 * 1024;
/// How much of one argument of a call the conversation keeps.
const ARGUMENT_MAX: usize = 100_000;
/// Calls one process can show.
const CALLS_MAX: usize = 10_000;

/// One thing to do, in the order given.
#[derive(Debug, PartialEq)]
pub enum Out {
    Emit(Value),
    /// Append to the session file.
    Store(Message),
}

/// A tool call the program's stream showed.
#[derive(Debug)]
pub struct Call {
    /// The program's tool name.
    pub name: String,
    pub input: Map<String, Value>,
    /// Asked about already: a call is asked about once.
    pub claimed: bool,
    pub done: bool,
}

enum Block {
    Text(String),
    Thinking(String),
    Tool(AssistantContent),
}

/// The assistant message being streamed.
struct Partial {
    /// The program's id of the message, when its chunks carry one.
    id: Option<String>,
    message: AssistantMessage,
    blocks: Vec<Block>,
}

#[derive(Default)]
pub struct Stream {
    partial: Option<Partial>,
    /// The calls of this process, by `toolCallId`.
    pub calls: HashMap<String, Call>,
    /// The turn's tokens so far.
    usage: Option<Value>,
    /// Text and reasoning kept in this turn.
    kept: usize,
    /// The model `session/new` or `session/load` reported.
    pub model: String,
}

/// pirc's name for one of the program's tools.
pub fn tool_name(name: &str) -> &str {
    match name {
        "run_command" => "bash",
        "read_file" => "read",
        "write_file" => "write",
        "edit_file" => "edit",
        "search_web" => "web_search",
        "ask_question" => "ask_user_question",
        other => other,
    }
}

/// The path a file tool names, under whichever key it uses.
pub fn path_of(input: &Map<String, Value>) -> Option<&str> {
    [
        "AbsolutePath",
        "TargetFile",
        "FilePath",
        "Path",
        "path",
        "file_path",
    ]
    .iter()
    .find_map(|key| input.get(*key)?.as_str())
    .filter(|path| !path.is_empty())
}

fn bounded(value: Value) -> Value {
    match value {
        Value::String(text) if text.len() > ARGUMENT_MAX => {
            Value::String(crate::tools::js::head16(&text, ARGUMENT_MAX).to_owned())
        }
        Value::Array(items) => Value::Array(items.into_iter().map(bounded).collect()),
        Value::Object(map) => Value::Object(
            map.into_iter()
                .map(|(key, value)| (key, bounded(value)))
                .collect(),
        ),
        other => other,
    }
}

/// A call's arguments under pirc's names, which clients know how to show.
pub fn tool_args(name: &str, input: &Map<String, Value>) -> Map<String, Value> {
    let renamed = |from: &str, to: &str| {
        input
            .get(from)
            .map(|value| (to.to_owned(), bounded(value.clone())))
    };
    match name {
        "run_command" => renamed("CommandLine", "command").into_iter().collect(),
        "read_file" | "write_file" | "edit_file" => {
            let mut args: Map<String, Value> = input
                .iter()
                .map(|(key, value)| (key.clone(), bounded(value.clone())))
                .collect();
            if let Some(path) = path_of(input) {
                args.insert("path".to_owned(), Value::String(path.to_owned()));
            }
            args
        }
        _ => input
            .iter()
            .map(|(key, value)| (key.clone(), bounded(value.clone())))
            .collect(),
    }
}

/// The arguments of a `toolCall` object: `args`, or `rawInput`.
pub fn input_of(call: &Value) -> Map<String, Value> {
    call.get("args")
        .or_else(|| call.get("rawInput"))
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default()
}

fn text(value: &Value, key: &str) -> String {
    value
        .get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned()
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

fn assistant(model: &str) -> AssistantMessage {
    AssistantMessage {
        content: Vec::new(),
        api: PROVIDER.to_owned(),
        provider: PROVIDER.to_owned(),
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

fn message_event(kind: &str, message: &Message) -> Out {
    Out::Emit(json!({ "type": kind, "message": message }))
}

/// A whole message at once: its start, its entry and its end.
fn whole(message: Message) -> [Out; 3] {
    [
        message_event("message_start", &message),
        Out::Store(message.clone()),
        message_event("message_end", &message),
    ]
}

fn delta(delta: AssistantDelta) -> Out {
    Out::Emit(json!({ "type": "message_update", "assistantMessageEvent": delta }))
}

fn block_of(text: &str) -> UserBlock {
    UserBlock::Text {
        text: crate::tools::js::head16(text, RESULT_MAX).to_owned(),
        text_signature: None,
    }
}

/// What a finished call printed: the `content` of its update, or its
/// `rawOutput`.
fn result_blocks(update: &Value) -> Vec<UserBlock> {
    let mut blocks: Vec<UserBlock> = update
        .get("content")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|item| match item.get("type")?.as_str()? {
            "content" => {
                let content = item.get("content")?;
                match content.get("type")?.as_str()? {
                    "text" => Some(block_of(content.get("text")?.as_str()?)),
                    "image" => Some(UserBlock::Image {
                        data: content.get("data")?.as_str()?.to_owned(),
                        mime_type: content.get("mimeType")?.as_str()?.to_owned(),
                    }),
                    _ => None,
                }
            }
            "diff" => Some(block_of(&format!(
                "Changed {}",
                item.get("path")?.as_str()?
            ))),
            _ => None,
        })
        .filter(|block| !matches!(block, UserBlock::Text { text, .. } if text.is_empty()))
        .collect();
    if blocks.is_empty()
        && let Some(output) = update["rawOutput"]["output"].as_str()
        && !output.is_empty()
    {
        blocks.push(block_of(output));
    }
    if blocks.is_empty() {
        blocks.push(block_of("(no output)"));
    }
    blocks
}

impl Stream {
    /// What the `update` of one `session/update` means.
    pub fn update(&mut self, update: &Value) -> Vec<Out> {
        let mut out = Vec::new();
        match update.get("sessionUpdate").and_then(Value::as_str) {
            Some("agent_message_chunk") => self.chunk(&mut out, update, false),
            Some("agent_thought_chunk") => self.chunk(&mut out, update, true),
            Some("tool_call") => self.call(&mut out, update),
            Some("tool_call_update") => self.progress(&mut out, update),
            Some("usage_update") => {
                let turn = &update["_meta"]["antigravity"]["turnUsage"];
                if turn.is_object() {
                    self.usage = Some(turn.clone());
                }
            }
            // Its plan, its command list and what was said before (a replay)
            // are not the conversation's to show.
            _ => {}
        }
        out
    }

    fn start(&mut self, out: &mut Vec<Out>, id: Option<String>) {
        self.finish(out, None);
        let message = assistant(&self.model);
        out.push(message_event(
            "message_start",
            &Message::Assistant(message.clone()),
        ));
        self.partial = Some(Partial {
            id,
            message,
            blocks: Vec::new(),
        });
    }

    fn chunk(&mut self, out: &mut Vec<Out>, update: &Value, thinking: bool) {
        let content = &update["content"];
        if content["type"] != "text" {
            return;
        }
        let said = text(content, "text");
        if said.is_empty() || self.kept >= TEXT_MAX {
            return;
        }
        let said = crate::tools::js::head16(&said, TEXT_MAX - self.kept).to_owned();
        self.kept += said.len();
        let id = update
            .get("messageId")
            .and_then(Value::as_str)
            .map(str::to_owned);
        if self
            .partial
            .as_ref()
            .is_none_or(|partial| id.is_some() && partial.id.is_some() && partial.id != id)
        {
            self.start(out, id);
        }
        let Some(partial) = self.partial.as_mut() else {
            return;
        };
        let same = matches!(
            (partial.blocks.last(), thinking),
            (Some(Block::Text(_)), false) | (Some(Block::Thinking(_)), true)
        );
        if !same {
            close(out, &partial.blocks);
            let content_index = index(partial.blocks.len());
            if thinking {
                out.push(delta(AssistantDelta::ThinkingStart { content_index }));
                partial.blocks.push(Block::Thinking(String::new()));
            } else {
                out.push(delta(AssistantDelta::TextStart { content_index }));
                partial.blocks.push(Block::Text(String::new()));
            }
        }
        let content_index = index(partial.blocks.len() - 1);
        match partial.blocks.last_mut() {
            Some(Block::Text(all)) => {
                all.push_str(&said);
                out.push(delta(AssistantDelta::TextDelta {
                    content_index,
                    delta: said,
                }));
            }
            Some(Block::Thinking(all)) => {
                all.push_str(&said);
                out.push(delta(AssistantDelta::ThinkingDelta {
                    content_index,
                    delta: said,
                }));
            }
            _ => {}
        }
    }

    /// A tool call: it ends the message that asked for it.
    fn call(&mut self, out: &mut Vec<Out>, update: &Value) {
        let id = text(update, "toolCallId");
        if self.calls.contains_key(&id) {
            self.progress(out, update);
            return;
        }
        let name = text(update, "name");
        if id.is_empty() || name.is_empty() || self.calls.len() >= CALLS_MAX {
            return;
        }
        if self.partial.is_none() {
            self.start(out, None);
        }
        let input = input_of(update);
        let arguments = tool_args(&name, &input);
        let shown = tool_name(&name).to_owned();
        let call = AssistantContent::ToolCall {
            id: id.clone(),
            name: shown.clone(),
            arguments: arguments.clone(),
            thought_signature: None,
        };
        if let Some(partial) = self.partial.as_mut() {
            close(out, &partial.blocks);
            let content_index = index(partial.blocks.len());
            out.push(delta(AssistantDelta::ToolcallStart {
                content_index,
                id: id.clone(),
                tool_name: shown.clone(),
            }));
            out.push(delta(AssistantDelta::ToolcallEnd {
                content_index,
                tool_call: call.clone(),
            }));
            partial.blocks.push(Block::Tool(call));
        }
        self.calls.insert(
            id.clone(),
            Call {
                name,
                input,
                claimed: false,
                done: false,
            },
        );
        self.finish(out, None);
        out.push(Out::Emit(json!({ "type": "tool_execution_start",
            "toolCallId": id, "toolName": shown, "args": arguments })));
        self.progress(out, update);
    }

    /// A change of a call already shown.
    fn progress(&mut self, out: &mut Vec<Out>, update: &Value) {
        let id = text(update, "toolCallId");
        let Some(call) = self.calls.get_mut(&id).filter(|call| !call.done) else {
            return;
        };
        let input = input_of(update);
        if !call.claimed && !input.is_empty() {
            call.input = input;
        }
        match update.get("status").and_then(Value::as_str) {
            Some("completed") => self.result_of(out, &id, result_blocks(update), false),
            Some("failed") => self.result_of(out, &id, result_blocks(update), true),
            _ => {}
        }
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

    /// End the message being streamed: its entry and `message_end`.
    pub fn finish(&mut self, out: &mut Vec<Out>, stop: Option<StopReason>) {
        let Some(mut partial) = self.partial.take() else {
            return;
        };
        close(out, &partial.blocks);
        let mut calls = false;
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
                Block::Tool(call) => {
                    calls = true;
                    call
                }
            });
        }
        if let Some(stop) = stop {
            partial.message.stop_reason = stop;
        } else if calls {
            partial.message.stop_reason = StopReason::ToolUse;
        }
        partial.message.completed_at = Some(crate::now_ms());
        // A message with nothing in it says nothing.
        let message = Message::Assistant(partial.message);
        if matches!(&message, Message::Assistant(m) if !m.content.is_empty()) {
            out.push(Out::Store(message.clone()));
        }
        out.push(message_event("message_end", &message));
    }

    /// Whether a call has started and not ended.
    pub fn busy(&self) -> bool {
        self.calls.values().any(|call| !call.done)
    }

    /// End what is open when a turn ends or is cut short.
    pub fn cut(&mut self, out: &mut Vec<Out>, stop: StopReason) {
        self.finish(out, Some(stop));
        let open: Vec<String> = self
            .calls
            .iter()
            .filter(|(_, call)| !call.done)
            .map(|(id, _)| id.clone())
            .collect();
        for id in open {
            let content = vec![block_of("Stopped before the tool finished")];
            self.result_of(out, &id, content, true);
        }
    }

    /// The failed reply that shows a turn's error.
    pub fn failure(&self, message: String) -> [Out; 3] {
        let mut reply = assistant(&self.model);
        reply.stop_reason = StopReason::Error;
        reply.error_message = Some(message);
        whole(Message::Assistant(reply))
    }

    /// The entry that shows the turn's tokens, from the prompt's answer or
    /// the last update. These requests do not pass through pirc, so the usage
    /// ledger has none.
    pub fn usage_note(&mut self, answer: Option<&Value>) -> Vec<Out> {
        let last = self.usage.take();
        let Some(said) = answer.filter(|usage| usage.is_object()).or(last.as_ref()) else {
            return Vec::new();
        };
        let number = |key: &str| said.get(key).and_then(Value::as_u64).unwrap_or(0);
        let (input, output) = (number("inputTokens"), number("outputTokens"));
        let (cache_read, cache_write) = (number("cachedReadTokens"), number("cachedWriteTokens"));
        if input + output + cache_read + cache_write == 0 {
            return Vec::new();
        }
        let content = format!(
            "Antigravity: {input} input tokens ({cache_read} from its cache), {output} output \
             tokens."
        );
        whole(Message::Custom {
            custom_type: USAGE_ENTRY.to_owned(),
            content,
            display: true,
            details: Some(json!({ "inputTokens": input, "outputTokens": output,
                "cacheReadTokens": cache_read, "cacheWriteTokens": cache_write,
                "thoughtTokens": number("thoughtTokens") })),
            timestamp: crate::now_ms(),
        })
        .into()
    }

    /// Forget what belongs to the turn that ended.
    pub fn next_turn(&mut self) {
        self.usage = None;
        self.kept = 0;
    }
}

fn index(at: usize) -> u32 {
    u32::try_from(at).unwrap_or(u32::MAX)
}

/// The end of the text or reasoning block being streamed.
fn close(out: &mut Vec<Out>, blocks: &[Block]) {
    let content_index = index(blocks.len().saturating_sub(1));
    match blocks.last() {
        Some(Block::Text(content)) => out.push(delta(AssistantDelta::TextEnd {
            content_index,
            content: content.clone(),
        })),
        Some(Block::Thinking(content)) => out.push(delta(AssistantDelta::ThinkingEnd {
            content_index,
            content: content.clone(),
        })),
        _ => {}
    }
}
