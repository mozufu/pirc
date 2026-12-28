//! The Responses API as ChatGPT plan use allows it
//! (`developers.openai.com/siwc/token-sharing-open-source`,
//! `preview-limitations`): `POST {base}/responses` with the session's access
//! token, stored nowhere and always streamed.
//!
//! The request is built from an explicit list of fields, so that nothing the
//! endpoint refuses (an output limit, sampling settings, cache retention,
//! metadata, `previous_response_id`, system-role items) can reach it. There
//! is no retry here; the caller decides from the message.

use std::time::Duration;

use pirc_llm_types::{
    AssistantMessage, CHATGPT_USAGE_LIMIT_MESSAGE, NOT_A_STREAM_MESSAGE, StopReason,
};
use serde_json::{Map, Value, json};

use crate::classify::StreamEnd;
use crate::http::Headers;
use crate::js::{get, truthy};
use crate::outcome::{ErrorKind, LlmError};
use crate::pi::{PiModel, reasoning_effort};
use crate::responses_common::{Failure, tool_choice_name};
use crate::responses_shared::{
    Prepared, Processor, Shell, convert_messages, convert_tools, short_hash,
};
use crate::runtime::RunRequest as StreamRequest;
use crate::sse::SdkDecoder;
use crate::stream::{Cancelled, Emitter};

/// How long the reply's headers may take.
const RESPONSE_TIMEOUT: Duration = Duration::from_secs(600);
/// The most of a refused request's body that is read.
const MAX_ERROR_BODY: usize = 64 * 1024;

const NOT_ELIGIBLE: &str = "ChatGPT plan use is not available for this account or workspace.";
const USAGE_UNAVAILABLE: &str =
    "ChatGPT could not check your plan usage (HTTP 503). Try again shortly.";
const USER_UNAVAILABLE: &str =
    "ChatGPT could not read your account right now (HTTP 503). Try again shortly.";
const UNSUPPORTED: &str = "ChatGPT plan use does not support part of this request (HTTP 400).";
const ROUTE_NOT_SUPPORTED: &str =
    "ChatGPT plan use does not allow this kind of request (HTTP 403).";
const INVALID_USER: &str =
    "ChatGPT did not accept this sign-in. Sign in again in Settings, under model providers.";
const NOT_PERMITTED: &str = "This ChatGPT sign-in does not permit the request (HTTP 403).";
const UNAUTHORIZED: &str = "ChatGPT did not accept the access token (HTTP 401). Sign in again in Settings, under model providers.";
const FORBIDDEN: &str = "ChatGPT refused the request for this account or region (HTTP 403).";
const OVERFLOW: &str = "Model context window exceeded.";
const RATE_LIMITED: &str = "Model provider rate limit reached.";
const UNREACHABLE: &str = "Unable to connect to ChatGPT.";
const TIMED_OUT: &str = "Request timed out.";
const ENDED_EARLY: &str = "The ChatGPT reply ended early (connection terminated).";
const UNREADABLE: &str = "The ChatGPT reply could not be read.";
const FAILED: &str = "ChatGPT could not complete the reply.";

/// The request body. Every field the request can carry is written here.
fn build_body(
    model: &PiModel,
    request: &StreamRequest<'_>,
    prepared: &Prepared,
) -> Result<Map<String, Value>, String> {
    // The system prompt goes in `instructions`, never as a system item.
    let input = convert_messages(model, None, &prepared.context)?;
    let instructions = if request.context.system_prompt.is_empty() {
        "You are a helpful assistant."
    } else {
        request.context.system_prompt
    };
    let mut body = Map::new();
    body.insert("model".to_owned(), json!(model.id));
    body.insert("store".to_owned(), json!(false));
    body.insert("stream".to_owned(), json!(true));
    body.insert("instructions".to_owned(), json!(instructions));
    body.insert("input".to_owned(), Value::Array(input));
    // A cache key of at most 64 characters, which names no node or session.
    body.insert(
        "prompt_cache_key".to_owned(),
        json!(format!("pirc-{}", short_hash(request.options.session_id))),
    );
    let choice = request.options.tool_choice.map_or("auto", tool_choice_name);
    body.insert("tool_choice".to_owned(), json!(choice));
    body.insert("parallel_tool_calls".to_owned(), json!(true));
    if !request.context.tools.is_empty() {
        body.insert(
            "tools".to_owned(),
            Value::Array(convert_tools(request.context.tools, &json!(false))),
        );
    }
    // Models without reasoning take neither a reply detail nor an effort.
    if model.reasoning {
        body.insert(
            "text".to_owned(),
            json!({ "verbosity": request.options.text_verbosity.as_str() }),
        );
        body.insert("include".to_owned(), json!(["reasoning.encrypted_content"]));
        if let Some(effort) = reasoning_effort(request, model) {
            body.insert(
                "reasoning".to_owned(),
                json!({ "effort": model.mapped_effort(&effort), "summary": "auto" }),
            );
        } else if model.level_map("off") != Some(None) {
            let off = model.level_map("off").flatten().unwrap_or("none");
            body.insert("reasoning".to_owned(), json!({ "effort": off }));
        }
    }
    Ok(body)
}

/// A request field's name, if it is one that is safe to show and that reads
/// as no reason to try the same request again.
fn shown_field(param: &str) -> Option<&str> {
    let plain = (1..=60).contains(&param.len())
        && param
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '[' | ']'));
    let lower = param.to_ascii_lowercase();
    let retries = [
        "ratelimit",
        "rate_limit",
        "rate.limit",
        "overloaded",
        "timeout",
        "socket",
        "network",
        "terminated",
    ]
    .iter()
    .any(|word| lower.contains(word));
    (plain && !retries).then_some(param)
}

/// The message of one of the plan's error codes.
fn by_code(code: &str, param: Option<&str>) -> Option<String> {
    Some(
        match code {
            "subscription_sharing_user_not_eligible" => NOT_ELIGIBLE,
            "subscription_sharing_usage_limit_exceeded" => CHATGPT_USAGE_LIMIT_MESSAGE,
            "subscription_sharing_usage_unavailable" => USAGE_UNAVAILABLE,
            "subscription_sharing_user_unavailable" => USER_UNAVAILABLE,
            "subscription_sharing_unsupported_capability" => {
                return Some(match param.and_then(shown_field) {
                    Some(field) => format!("{UNSUPPORTED} Field: {field}"),
                    None => UNSUPPORTED.to_owned(),
                });
            }
            "subscription_sharing_route_not_supported" => ROUTE_NOT_SUPPORTED,
            "subscription_sharing_invalid_user" => INVALID_USER,
            "chatpass_v2_scope_not_authorized" | "chatpass_v2_invalid_authorization_context" => {
                NOT_PERMITTED
            }
            "context_length_exceeded" => OVERFLOW,
            "rate_limit_exceeded" => RATE_LIMITED,
            "server_error" => "Model provider request failed (HTTP 500).",
            _ => return None,
        }
        .to_owned(),
    )
}

/// The message of an error object `{code, param}`, if its code is known.
fn of_error(error: Option<&Value>) -> Option<String> {
    let code = get(error, "code").and_then(Value::as_str)?;
    by_code(code, get(error, "param").and_then(Value::as_str))
}

/// The message of a request refused before its stream opened. The body is
/// only classified: a `detail` text is for diagnosis, not for showing.
fn refused(status: u16, body: &str) -> String {
    let parsed: Option<Value> = serde_json::from_str(body).ok();
    if let Some(message) = of_error(get(parsed.as_ref(), "error")) {
        return message;
    }
    match status {
        401 => UNAUTHORIZED.to_owned(),
        403 => FORBIDDEN.to_owned(),
        413 => OVERFLOW.to_owned(),
        _ => format!("Model provider request failed (HTTP {status})."),
    }
}

pub struct PlanRun {
    shell: Shell,
    processor: Processor,
}

impl PlanRun {
    pub fn new(request: &StreamRequest<'_>) -> Self {
        Self {
            shell: Shell::new(request),
            processor: Processor::default(),
        }
    }

    /// The result when the run is cancelled.
    pub fn aborted(&self) -> AssistantMessage {
        self.shell.aborted()
    }

    fn failed(&self, message: String) -> AssistantMessage {
        let mut result = self.shell.out.clone();
        result.stop_reason = StopReason::Error;
        result.error_message = Some(message);
        result
    }

    pub async fn run(
        &mut self,
        client: &reqwest::Client,
        request: &StreamRequest<'_>,
        emit: &mut Emitter<'_>,
    ) -> Result<AssistantMessage, Cancelled> {
        let prepared = match self.shell.prepare(request, emit) {
            Ok(prepared) => prepared,
            Err(result) => return Ok(*result),
        };
        match self.stream(client, request, &prepared, emit).await {
            Ok(result) => Ok(result),
            Err(Failure::Cancelled) => Err(Cancelled),
            Err(Failure::Upstream(message)) => Ok(self.failed(message)),
        }
    }

    async fn stream(
        &mut self,
        client: &reqwest::Client,
        request: &StreamRequest<'_>,
        prepared: &Prepared,
        emit: &mut Emitter<'_>,
    ) -> Result<AssistantMessage, Failure> {
        let body = build_body(&self.shell.model, request, prepared).map_err(|error| {
            emit.record_error(LlmError::diagnostic(ErrorKind::InvalidRequest, error));
            Failure::upstream(UNREADABLE)
        })?;
        let mut headers = Headers::default();
        headers.set("Authorization", &format!("Bearer {}", prepared.api_key));
        headers.set("Accept", "text/event-stream");
        headers.set("Content-Type", "application/json");
        headers.set("User-Agent", "pirc");
        let headers = headers.to_map().ok_or_else(|| {
            emit.record_error(LlmError::new(ErrorKind::InvalidRequest));
            Failure::upstream(FAILED)
        })?;
        let url = format!(
            "{}/responses",
            self.shell.model.base_url.trim_end_matches('/')
        );
        let send = client
            .post(url)
            .headers(headers)
            .body(serde_json::to_vec(&body).unwrap_or_default())
            .send();
        let mut response = match tokio::time::timeout(RESPONSE_TIMEOUT, send).await {
            Err(_) => {
                emit.record_error(LlmError::new(ErrorKind::Timeout));
                return Err(Failure::upstream(TIMED_OUT));
            }
            Ok(Err(error)) => {
                emit.record_error(LlmError::from_reqwest(&error));
                return Err(Failure::upstream(if error.is_timeout() {
                    TIMED_OUT
                } else {
                    UNREACHABLE
                }));
            }
            Ok(Ok(response)) => response,
        };
        let status = response.status().as_u16();
        self.shell.saw_status(status);
        if !response.status().is_success() {
            let mut bytes = Vec::new();
            while let Ok(Some(chunk)) = response.chunk().await {
                bytes.extend_from_slice(&chunk);
                if bytes.len() > MAX_ERROR_BODY {
                    break;
                }
            }
            let body = String::from_utf8_lossy(&bytes).into_owned();
            let message = refused(status, &body);
            emit.record_error(LlmError::http(status, body));
            return Err(Failure::Upstream(message));
        }
        if emit.cancelled() {
            return Err(Failure::Cancelled);
        }
        self.shell.started = true;

        let mut decoder = SdkDecoder::default();
        let mut stream = StreamEnd::default();
        loop {
            let (events, ended) = match response.chunk().await {
                Ok(Some(bytes)) => {
                    let events = decoder.push(&bytes);
                    stream.read(&bytes, events.len());
                    (events, false)
                }
                Ok(None) => {
                    let events = decoder.finish();
                    stream.finished(events.len());
                    (events, true)
                }
                Err(error) => {
                    emit.record_error(LlmError::from_reqwest(&error));
                    return Err(Failure::upstream(ENDED_EARLY));
                }
            };
            for event in events {
                if event.data.starts_with("[DONE]") {
                    continue;
                }
                let parsed: Value = crate::json_parse::parse_event(&event.data).map_err(|_| {
                    emit.record_error(LlmError::diagnostic(ErrorKind::Protocol, &event.data));
                    Failure::upstream(UNREADABLE)
                })?;
                if self.event(&parsed, emit)? {
                    return Ok(self.shell.out.clone());
                }
            }
            if ended {
                break;
            }
        }
        // Only a terminal event ends a reply.
        if let Some(NOT_A_STREAM_MESSAGE) = stream.failure(false, request.endpoint, emit) {
            return Err(Failure::upstream(NOT_A_STREAM_MESSAGE));
        }
        emit.record_error(LlmError::diagnostic(ErrorKind::Protocol, ENDED_EARLY));
        Err(Failure::upstream(ENDED_EARLY))
    }

    /// Process one event; `true` once the reply completed.
    fn event(&mut self, event: &Value, emit: &mut Emitter<'_>) -> Result<bool, Failure> {
        let kind = get(Some(event), "type").and_then(Value::as_str);
        let response = get(Some(event), "response");
        let error = match kind {
            Some("response.failed") => Some(get(response, "error")),
            Some("error") => Some(
                get(Some(event), "error")
                    .filter(|error| truthy(Some(error)))
                    .or(Some(event)),
            ),
            _ => None,
        };
        if let Some(error) = error {
            emit.record_error(LlmError::upstream(event.to_string()));
            return Err(Failure::Upstream(
                of_error(error).unwrap_or_else(|| FAILED.to_owned()),
            ));
        }
        // Cut short for any reason but the model's own output limit, the
        // reply is a failure.
        if kind == Some("response.incomplete")
            && get(get(response, "incomplete_details"), "reason").and_then(Value::as_str)
                != Some("max_output_tokens")
        {
            emit.record_error(LlmError::upstream(event.to_string()));
            return Err(Failure::upstream(FAILED));
        }
        let delta = self
            .processor
            .event(&mut self.shell.out, event)
            .map_err(|error| {
                emit.record_error(LlmError::diagnostic(ErrorKind::Protocol, error));
                Failure::upstream(UNREADABLE)
            })?;
        let last = matches!(kind, Some("response.completed" | "response.incomplete"));
        if last && self.shell.out.stop_reason == StopReason::Error {
            emit.record_error(LlmError::upstream(event.to_string()));
            return Err(Failure::upstream(FAILED));
        }
        if let Some(delta) = delta {
            emit.emit(delta, &self.shell.out)
                .map_err(|Cancelled| Failure::Cancelled)?;
        }
        Ok(last)
    }
}
