//! The gateway's inference through the node's authenticated Unix socket
//! (`agent/providers/remote.ts`): `GET /models`, `POST /inference` (NDJSON
//! `model_delta`/`model_end`/`model_error`), with the wire limits of
//! `inference-wire.ts`.
//!
//! HTTP is a small hand-written HTTP/1.1 client (`http.rs`): the peer is
//! the node's own local server, and it keeps the agent free of an HTTP
//! stack in the binary.

mod http;

use std::collections::BTreeMap;
use std::rc::Rc;
use std::time::Duration;

use pirc_protocol::{
    AssistantContent, AssistantDelta, AssistantMessage, InferenceConfig, InferenceErrorCode,
    InferenceRequest, Message, Models, StopReason, UserBlock, UserContent, is_inference_progress,
};
use serde::Deserialize;
use serde_json::Value;

use crate::LocalBoxFuture;
use crate::messages::empty_usage;
use crate::stream::{StreamFn, StreamRequest};

pub use pirc_protocol::{
    INFERENCE_BUFFER_MAX_BYTES, INFERENCE_REQUEST_MAX_BYTES, INFERENCE_STREAM_MAX_BYTES,
    INFERENCE_TIMEOUT_MS,
};
/// `fetchRemoteModels`' `AbortSignal.timeout`.
const MODELS_TIMEOUT_MS: u64 = 10_000;
/// A connection failure happened before the request was written. The wording
/// matches the existing retryable connection classification; other inference
/// failures keep "Gateway inference is unavailable".
const INFERENCE_NOT_SENT_MESSAGE: &str = "Gateway inference is unavailable: unable to connect";

/// `inferenceErrorMessage(code)`.
pub fn inference_error_message(code: InferenceErrorCode) -> &'static str {
    match code {
        InferenceErrorCode::Unavailable => "Gateway inference is unavailable",
        InferenceErrorCode::InvalidRequest => "Invalid inference request",
        InferenceErrorCode::LimitExceeded => "Inference transport limit exceeded",
        InferenceErrorCode::Timeout => "Inference request timed out",
        InferenceErrorCode::Cancelled => "Inference request cancelled",
        InferenceErrorCode::InferenceFailed => "Model inference failed",
        InferenceErrorCode::BudgetExhausted => "The pot's budget is exhausted",
    }
}

/// `new URL(value)` succeeds, roughly: a scheme, then anything.
fn url_like(value: &str) -> bool {
    let Some((scheme, rest)) = value.split_once(':') else {
        return false;
    };
    let mut chars = scheme.chars();
    chars.next().is_some_and(|c| c.is_ascii_alphabetic())
        && chars.all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '-' | '.'))
        && !(matches!(
            scheme.to_ascii_lowercase().as_str(),
            "http" | "https" | "ws" | "wss"
        ) && rest.trim_start_matches('/').is_empty())
}

/// `modelsSchema.parse(value)`: the catalog shape and the checks serde
/// does not make (non-empty ids and model lists, positive sizes, input
/// kinds, URLs, a non-empty inference transport).
pub fn parse_models(value: &Value) -> Result<Models, String> {
    let models: Models = serde_json::from_value(value.clone()).map_err(|e| e.to_string())?;
    for (name, provider) in &models.providers {
        let at = |field: &str| format!("providers.{name}.{field}");
        if !url_like(&provider.base_url) {
            return Err(format!("{}: Expected a URL", at("baseUrl")));
        }
        if provider.models.is_empty() {
            return Err(format!("{}: Expected at least one entry", at("models")));
        }
        for (index, model) in provider.models.iter().enumerate() {
            let at = |field: &str| format!("providers.{name}.models.{index}.{field}");
            if model.base_url.as_deref().is_some_and(|url| !url_like(url)) {
                return Err(format!("{}: Expected a URL", at("baseUrl")));
            }
            if model.id.is_empty() {
                return Err(format!("{}: Expected a non-empty string", at("id")));
            }
            for (field, size) in [
                ("contextWindow", model.context_window),
                ("maxTokens", model.max_tokens),
            ] {
                if size == 0 {
                    return Err(format!("{}: Expected a positive number", at(field)));
                }
            }
            if let Some(input) = model
                .input
                .iter()
                .position(|input| input != "text" && input != "image")
            {
                return Err(format!(
                    "{}.{input}: Expected 'text' or 'image'",
                    at("input")
                ));
            }
        }
    }
    if let Some(inference) = &models.inference {
        for (field, value) in [
            ("socketPath", &inference.socket_path),
            ("token", &inference.token),
        ] {
            if value.is_empty() {
                return Err(format!("inference.{field}: Expected a non-empty string"));
            }
        }
    }
    Ok(models)
}

fn bearer(config: &InferenceConfig) -> String {
    format!("Bearer {}", config.token)
}

/// Statuses `redirect: 'error'` refuses.
fn redirect(status: u16) -> bool {
    matches!(status, 301 | 302 | 303 | 307 | 308)
}

/// `fetchRemoteModels`: the current public catalog.
pub async fn fetch_remote_models(config: &InferenceConfig) -> Result<Models, String> {
    let fetch = async {
        let authorization = bearer(config);
        let mut response = http::request(
            &config.socket_path,
            "GET",
            "/models",
            &[("Authorization", &authorization)],
            None,
        )
        .await
        .map_err(|_| "fetch failed".to_owned())?;
        if redirect(response.status) {
            return Err("fetch failed".to_owned());
        }
        if !response.ok() {
            return Err("Node model catalog is unavailable".to_owned());
        }
        let mut body = Vec::new();
        while let Some(chunk) = response
            .chunk()
            .await
            .map_err(|_| "fetch failed".to_owned())?
        {
            body.extend_from_slice(&chunk);
            if body.len() > INFERENCE_BUFFER_MAX_BYTES {
                return Err("Node model catalog exceeds limit".to_owned());
            }
        }
        let value: Value = serde_json::from_str(&String::from_utf8_lossy(&body))
            .map_err(|error| error.to_string())?;
        parse_models(&value)
    };
    tokio::time::timeout(Duration::from_millis(MODELS_TIMEOUT_MS), fetch)
        .await
        .unwrap_or_else(|_| Err("The operation timed out.".to_owned()))
}

/// `inferenceRequest(request)`: the explicit projection, never provider
/// options, endpoints or credentials.
pub fn inference_request(request: &StreamRequest) -> InferenceRequest {
    InferenceRequest {
        purpose: request.purpose,
        provider_name: request.provider_name.clone(),
        model_id: request.model.id.clone(),
        system_prompt: request.system_prompt.clone(),
        messages: request.messages.clone(),
        tools: request.tools.clone(),
        thinking: request.thinking,
        session_id: request.session_id.clone(),
        max_tokens: request.max_tokens,
        tool_choice: request.tool_choice,
    }
}

/// One NDJSON line (`inferenceEventSchema`).
#[derive(Debug, PartialEq)]
pub enum InferenceEvent {
    Delta(AssistantDelta),
    End(AssistantMessage),
    Error(InferenceErrorCode),
}

/// Parse and check one event line; `None` when it is not a valid event.
pub fn parse_event(line: &str) -> Option<InferenceEvent> {
    let value: Value = serde_json::from_str(line).ok()?;
    match value.get("type")?.as_str()? {
        "model_delta" => {
            let delta = AssistantDelta::deserialize(value.get("delta")?).ok()?;
            if let AssistantDelta::ToolcallEnd { tool_call, .. } = &delta
                && !matches!(tool_call, AssistantContent::ToolCall { .. })
            {
                return None;
            }
            Some(InferenceEvent::Delta(delta))
        }
        "model_end" => match Message::deserialize(value.get("message")?).ok()? {
            Message::Assistant(message) => Some(InferenceEvent::End(message)),
            _ => None,
        },
        "model_error" => Some(InferenceEvent::Error(
            InferenceErrorCode::deserialize(value.get("code")?).ok()?,
        )),
        _ => None,
    }
}

/// Why a stream ended without a final message.
enum Failure {
    Code(InferenceErrorCode),
    /// The socket could not be connected, before any request byte was
    /// written: the request is provably unsent.
    NotSent,
    /// A transport or protocol problem (`unavailable`).
    Broken,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum StreamedKind {
    Text,
    Thinking,
}

/// The visible content a stream delivered, for a reply that stops early.
/// Like the local adapters' abort, it keeps only complete text and thinking
/// blocks: a tool call's arguments stream as unparsed JSON, so an unfinished
/// call is never part of a stopped reply. The stream's byte limit bounds it.
#[derive(Default)]
struct StreamedContent {
    blocks: BTreeMap<u32, (StreamedKind, String)>,
}

impl StreamedContent {
    fn set(&mut self, index: u32, kind: StreamedKind, content: &str) {
        self.blocks.insert(index, (kind, content.to_owned()));
    }

    fn append(&mut self, index: u32, kind: StreamedKind, delta: &str) {
        match self.blocks.get_mut(&index) {
            Some((current, content)) if *current == kind => content.push_str(delta),
            _ => self.set(index, kind, delta),
        }
    }

    fn apply(&mut self, delta: &AssistantDelta) {
        match delta {
            AssistantDelta::TextStart { content_index } => {
                self.set(*content_index, StreamedKind::Text, "");
            }
            AssistantDelta::TextDelta {
                content_index,
                delta,
            } => self.append(*content_index, StreamedKind::Text, delta),
            AssistantDelta::TextEnd {
                content_index,
                content,
            } => self.set(*content_index, StreamedKind::Text, content),
            AssistantDelta::ThinkingStart { content_index } => {
                self.set(*content_index, StreamedKind::Thinking, "");
            }
            AssistantDelta::ThinkingDelta {
                content_index,
                delta,
            } => self.append(*content_index, StreamedKind::Thinking, delta),
            AssistantDelta::ThinkingEnd {
                content_index,
                content,
            } => self.set(*content_index, StreamedKind::Thinking, content),
            // A tool call is kept only in the final `model_end` message.
            AssistantDelta::ToolcallStart { .. }
            | AssistantDelta::ToolcallDelta { .. }
            | AssistantDelta::ToolcallEnd { .. } => {}
        }
    }

    fn into_content(self) -> Vec<AssistantContent> {
        self.blocks
            .into_values()
            .filter_map(|(kind, content)| {
                if content.is_empty() {
                    return None;
                }
                Some(match kind {
                    StreamedKind::Text => AssistantContent::Text {
                        text: content,
                        text_signature: None,
                    },
                    StreamedKind::Thinking => AssistantContent::Thinking {
                        thinking: content,
                        signature: None,
                        redacted: None,
                    },
                })
            })
            .collect()
    }
}

/// The request's stream: deltas as they come, then the final message.
async fn run(
    config: &InferenceConfig,
    body: Vec<u8>,
    on_delta: &mut dyn FnMut(&AssistantDelta),
) -> Result<AssistantMessage, Failure> {
    let authorization = bearer(config);
    let mut response = http::request(
        &config.socket_path,
        "POST",
        "/inference",
        &[
            ("Authorization", &authorization),
            ("Content-Type", "application/json"),
        ],
        Some(&body),
    )
    .await
    .map_err(|error| match error {
        http::RequestError::Connect => Failure::NotSent,
        http::RequestError::Other => Failure::Broken,
    })?;
    if redirect(response.status) {
        return Err(Failure::Broken);
    }
    let mut buffer: Vec<u8> = Vec::new();
    let mut bytes = 0usize;
    while let Some(chunk) = response.chunk().await.map_err(|_| Failure::Broken)? {
        bytes += chunk.len();
        if bytes > INFERENCE_STREAM_MAX_BYTES {
            return Err(Failure::Broken);
        }
        buffer.extend_from_slice(&chunk);
        let mut start = 0;
        while let Some(at) = buffer[start..].iter().position(|b| *b == b'\n') {
            let line = &buffer[start..start + at];
            start += at + 1;
            if line.len() > INFERENCE_BUFFER_MAX_BYTES {
                return Err(Failure::Broken);
            }
            if line.is_empty() {
                continue;
            }
            match parse_event(&String::from_utf8_lossy(line)) {
                Some(InferenceEvent::Delta(delta)) => on_delta(&delta),
                Some(InferenceEvent::End(message)) => return Ok(message),
                Some(InferenceEvent::Error(code)) => return Err(Failure::Code(code)),
                None => return Err(Failure::Broken),
            }
        }
        buffer.drain(..start);
        if buffer.len() > INFERENCE_BUFFER_MAX_BYTES {
            return Err(Failure::Broken);
        }
    }
    // Ended without `model_end` (with or without a partial line).
    Err(Failure::Broken)
}

/// Placeholder text shown to the model where an older user image was left
/// out of a request body to fit the inference transport limit.
const OMITTED_IMAGE_PLACEHOLDER: &str =
    "(older image omitted to fit the inference request size limit)";
/// Placeholder text shown to the model where an older tool-result image was
/// left out of a request body to fit the inference transport limit.
const OMITTED_TOOL_IMAGE_PLACEHOLDER: &str =
    "(older tool image omitted to fit the inference request size limit)";

struct ByteCount(usize);

impl std::io::Write for ByteCount {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        self.0 += bytes.len();
        Ok(bytes.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

/// The exact serialized length of `value`, without keeping the bytes.
fn serialized_len<T: serde::Serialize + ?Sized>(value: &T) -> usize {
    let mut count = ByteCount(0);
    let _ = serde_json::to_writer(&mut count, value);
    count.0
}

fn placeholder_len(text: &str) -> usize {
    serialized_len(&UserBlock::Text {
        text: text.to_owned(),
        text_signature: None,
    })
}

struct ImageSlot {
    message: usize,
    block: usize,
    placeholder: &'static str,
    saved: usize,
}

fn collect_image_slots(
    blocks: &[UserBlock],
    message: usize,
    placeholder: &'static str,
    placeholder_len: usize,
    out: &mut Vec<ImageSlot>,
) {
    for (block_index, block) in blocks.iter().enumerate() {
        if matches!(block, UserBlock::Image { .. }) {
            let old_len = serialized_len(block);
            if old_len > placeholder_len {
                out.push(ImageSlot {
                    message,
                    block: block_index,
                    placeholder,
                    saved: old_len - placeholder_len,
                });
            }
        }
    }
}

/// Whether `message` begins the current task turn: a user prompt, a
/// scheduled run, or a pot's wake or instruction. Pot and scheduled tasks
/// start with custom messages rather than a user message.
fn starts_task(message: &Message) -> bool {
    match message {
        Message::User { .. } => true,
        Message::Custom { custom_type, .. } => {
            matches!(custom_type.as_str(), "scheduled-run" | "pot-wake")
                || custom_type == crate::effect_gate::POT_INSTRUCTION
        }
        _ => false,
    }
}

/// Replace the oldest historical images with text placeholders until the
/// request shrinks by at least `excess` bytes. Returns the number omitted and
/// leaves the messages untouched when even all of them cannot cover `excess`.
///
/// The current turn (from its task start message on) and everything after it
/// (active tool results) stays verbatim. Images are measured as serialized
/// JSON blocks, so the caller's request body shrinks by the exact saved byte
/// count without re-encoding it per image.
fn omit_oldest_images(messages: &mut [Message], excess: usize) -> usize {
    if excess == 0 {
        return 0;
    }
    let Some(last_task) = messages.iter().rposition(starts_task) else {
        return 0;
    };
    let user_placeholder_len = placeholder_len(OMITTED_IMAGE_PLACEHOLDER);
    let tool_placeholder_len = placeholder_len(OMITTED_TOOL_IMAGE_PLACEHOLDER);
    let mut slots = Vec::new();
    for (index, message) in messages.iter().enumerate().take(last_task) {
        match message {
            Message::User {
                content: UserContent::Blocks(blocks),
                ..
            } => collect_image_slots(
                blocks,
                index,
                OMITTED_IMAGE_PLACEHOLDER,
                user_placeholder_len,
                &mut slots,
            ),
            Message::ToolResult { content, .. } => collect_image_slots(
                content,
                index,
                OMITTED_TOOL_IMAGE_PLACEHOLDER,
                tool_placeholder_len,
                &mut slots,
            ),
            _ => {}
        }
    }
    let available: usize = slots.iter().map(|slot| slot.saved).sum();
    if available < excess {
        return 0;
    }
    let mut saved = 0usize;
    let mut chosen = Vec::new();
    for slot in slots {
        if saved >= excess {
            break;
        }
        saved += slot.saved;
        chosen.push(slot);
    }
    let omitted = chosen.len();
    for slot in chosen {
        let blocks = match &mut messages[slot.message] {
            Message::User {
                content: UserContent::Blocks(blocks),
                ..
            } => blocks,
            Message::ToolResult { content, .. } => content,
            _ => unreachable!("an image slot always names a user or tool-result message"),
        };
        blocks[slot.block] = UserBlock::Text {
            text: slot.placeholder.to_owned(),
            text_signature: None,
        };
    }
    omitted
}

enum PreparedRequest {
    Ready {
        body: Vec<u8>,
        omitted_images: usize,
    },
    TooLarge {
        bytes: usize,
    },
}

/// Serialize the inference request projection once, and when it is over
/// `limit` omit only the oldest historical images needed from the projection
/// copy. The original body is dropped before re-encoding so two huge JSON
/// buffers never coexist.
fn prepare_request(
    request: &StreamRequest,
    limit: usize,
) -> Result<PreparedRequest, serde_json::Error> {
    let mut projection = inference_request(request);
    let body = serde_json::to_vec(&projection)?;
    let bytes = body.len();
    if bytes <= limit {
        return Ok(PreparedRequest::Ready {
            body,
            omitted_images: 0,
        });
    }
    drop(body);
    let omitted_images = omit_oldest_images(&mut projection.messages, bytes - limit);
    if omitted_images == 0 {
        return Ok(PreparedRequest::TooLarge { bytes });
    }
    let body = serde_json::to_vec(&projection)?;
    if body.len() > limit {
        return Ok(PreparedRequest::TooLarge { bytes: body.len() });
    }
    Ok(PreparedRequest::Ready {
        body,
        omitted_images,
    })
}

fn request_limit_message(bytes: usize, limit: usize) -> String {
    let mib = limit / (1024 * 1024);
    format!(
        "The model request is {bytes} bytes, over the {mib} MiB ({limit}-byte) inference limit. \
         Older history images are omitted when possible; the latest turn's images and active \
         tool images are kept. Use /compact to reduce the conversation."
    )
}

/// `createRemoteStream(config)`.
pub struct RemoteStream {
    pub config: InferenceConfig,
}

impl RemoteStream {
    fn stream_with_notify<'a>(
        &'a self,
        request: StreamRequest,
        on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
        notify: Option<&'a dyn Fn(usize)>,
    ) -> LocalBoxFuture<'a, pirc_protocol::AssistantMessage> {
        Box::pin(async move {
            let api = request.model.api.unwrap_or(request.provider.api);
            let partial = AssistantMessage {
                content: Vec::new(),
                api: serde_json::to_value(api)
                    .ok()
                    .and_then(|api| api.as_str().map(str::to_owned))
                    .unwrap_or_default(),
                provider: request.provider_name.clone(),
                model: request.model.id.clone(),
                usage: empty_usage(),
                stop_reason: StopReason::Stop,
                error_message: None,
                timestamp: crate::now_ms(),
                completed_at: None,
                canonical_provider: None,
                response_id: None,
                response_model: None,
            };
            let signal = request.signal.clone();
            let failure = |message: &str, content: Vec<AssistantContent>| {
                let aborted = signal.aborted();
                AssistantMessage {
                    // Whatever was already shown stays with the user: a
                    // failure or idle timeout must not discard streamed text.
                    content,
                    stop_reason: if aborted {
                        StopReason::Aborted
                    } else {
                        StopReason::Error
                    },
                    error_message: Some(
                        if aborted {
                            inference_error_message(InferenceErrorCode::Cancelled)
                        } else {
                            message
                        }
                        .to_owned(),
                    ),
                    completed_at: Some(crate::now_ms()),
                    ..partial.clone()
                }
            };
            let Ok(prepared) = prepare_request(&request, INFERENCE_REQUEST_MAX_BYTES) else {
                return failure(
                    inference_error_message(InferenceErrorCode::Unavailable),
                    Vec::new(),
                );
            };
            let (body, omitted_images) = match prepared {
                PreparedRequest::Ready {
                    body,
                    omitted_images,
                } => (body, omitted_images),
                PreparedRequest::TooLarge { bytes } => {
                    let message = request_limit_message(bytes, INFERENCE_REQUEST_MAX_BYTES);
                    return failure(&message, Vec::new());
                }
            };
            if omitted_images > 0
                && let Some(notify) = notify
            {
                notify(omitted_images);
            }
            let mut streamed = StreamedContent::default();
            let outcome = {
                let (progress, mut progress_rx) = tokio::sync::watch::channel(0_u64);
                let mut progress_open = true;
                let mut forward = |delta: &AssistantDelta| {
                    if signal.aborted() {
                        return;
                    }
                    streamed.apply(delta);
                    if is_inference_progress(delta) {
                        progress.send_modify(|version| *version = version.wrapping_add(1));
                    }
                    on_delta(delta);
                };
                let window = Duration::from_millis(INFERENCE_TIMEOUT_MS);
                let run = run(&self.config, body, &mut forward);
                tokio::pin!(run);
                let deadline = tokio::time::sleep(window);
                tokio::pin!(deadline);
                loop {
                    tokio::select! {
                        biased;
                        () = signal.cancelled() => {
                            break Err(Failure::Code(InferenceErrorCode::Cancelled));
                        }
                        () = &mut deadline => {
                            break Err(Failure::Code(InferenceErrorCode::Timeout));
                        }
                        changed = progress_rx.changed(), if progress_open => {
                            if changed.is_err() {
                                progress_open = false;
                            } else {
                                progress_rx.borrow_and_update();
                                deadline
                                    .as_mut()
                                    .reset(tokio::time::Instant::now() + window);
                            }
                        }
                        outcome = &mut run => break outcome,
                    }
                }
            };
            match outcome {
                Ok(message) => message,
                Err(failed) => {
                    let content = streamed.into_content();
                    match failed {
                        Failure::Code(code) => failure(inference_error_message(code), content),
                        Failure::NotSent => failure(INFERENCE_NOT_SENT_MESSAGE, content),
                        Failure::Broken => failure(
                            inference_error_message(InferenceErrorCode::Unavailable),
                            content,
                        ),
                    }
                }
            }
        })
    }
}

impl StreamFn for RemoteStream {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, pirc_protocol::AssistantMessage> {
        self.stream_with_notify(request, on_delta, None)
    }
}

/// The agent's inference stream: like [`RemoteStream`], and tells the UI how
/// many older history images a request had to omit to fit the transport limit.
pub(crate) struct NotifyingRemoteStream {
    remote: RemoteStream,
    notify: Rc<dyn Fn(usize)>,
}

impl NotifyingRemoteStream {
    pub(crate) fn new(config: InferenceConfig, notify: Rc<dyn Fn(usize)>) -> Self {
        Self {
            remote: RemoteStream { config },
            notify,
        }
    }
}

impl StreamFn for NotifyingRemoteStream {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, pirc_protocol::AssistantMessage> {
        self.remote
            .stream_with_notify(request, on_delta, Some(&*self.notify))
    }
}

#[cfg(test)]
mod tests;
