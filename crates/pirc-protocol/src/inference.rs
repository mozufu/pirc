//! The secret-free inference protocol (`apps/gateway/src/inference-wire.ts`):
//! what an agent asks the gateway to run, and the streamed answer.

use serde::{Deserialize, Serialize};

use crate::models::ThinkingLevel;

// Keep the legacy imports as aliases of the reusable leaf DTOs.
pub use pirc_llm_types::{
    AssistantContent, AssistantDelta, AssistantMessage, InferenceErrorCode, Message, StopReason,
    ToolChoice, ToolSpec, Usage, UserBlock, UserContent, mark_stopped_replies,
};

/// Wire limits (`inference-wire.ts`), shared by the agent (client), the
/// node (its Unix-socket server and the link relay) and the gateway.
/// One `POST /inference` body.
pub const INFERENCE_REQUEST_MAX_BYTES: usize = 8 * 1024 * 1024;
/// One NDJSON line, and what may wait unsent in a buffer.
pub const INFERENCE_BUFFER_MAX_BYTES: usize = 16 * 1024 * 1024;
/// Everything one stream may carry.
pub const INFERENCE_STREAM_MAX_BYTES: usize = 256 * 1024 * 1024;
/// Streams in flight per node (the node's socket answers 429 beyond).
pub const INFERENCE_MAX_REQUESTS: usize = 32;
/// How long one request may go without genuine progress.
pub const INFERENCE_TIMEOUT_MS: u64 = 10 * 60_000;

/// Whether a streamed delta is genuine progress for an idle model request:
/// new text, thinking or tool arguments, or a finished non-empty block. Block
/// starts and empty deltas, such as provider heartbeats, are not progress.
pub fn is_inference_progress(delta: &AssistantDelta) -> bool {
    match delta {
        AssistantDelta::TextDelta { delta, .. }
        | AssistantDelta::ThinkingDelta { delta, .. }
        | AssistantDelta::ToolcallDelta { delta, .. } => !delta.is_empty(),
        AssistantDelta::TextEnd { content, .. } | AssistantDelta::ThinkingEnd { content, .. } => {
            !content.is_empty()
        }
        AssistantDelta::ToolcallEnd { tool_call, .. } => match tool_call {
            AssistantContent::ToolCall {
                id,
                name,
                arguments,
                ..
            } => !id.is_empty() || !name.is_empty() || !arguments.is_empty(),
            _ => false,
        },
        AssistantDelta::TextStart { .. }
        | AssistantDelta::ThinkingStart { .. }
        | AssistantDelta::ToolcallStart { .. } => false,
    }
}

/// The Gateway's description of who or what originated a Pot wake or work
/// instruction. Sent in custom message details, not inferred from its text.
/// This is provenance for presentation, never authorization.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum InputOrigin {
    User,
    Pot,
    Event,
    #[serde(rename = "self")]
    SelfInitiated,
    System,
    #[default]
    Unknown,
}

/// What a model request is for. The default is an ordinary agent turn.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RequestPurpose {
    #[default]
    Turn,
    Title,
    Classifier,
    Compaction,
    Memory,
    Recap,
    /// The external content reader's digest of a page for a pot's
    /// `web_read` (plans/security.md, Step 3b).
    Reader,
    /// The settings page trying a provider's model.
    ConnectionTest,
}

impl RequestPurpose {
    pub fn is_turn(&self) -> bool {
        *self == Self::Turn
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Turn => "turn",
            Self::Title => "title",
            Self::Classifier => "classifier",
            Self::Compaction => "compaction",
            Self::Memory => "memory",
            Self::Recap => "recap",
            Self::Reader => "reader",
            Self::ConnectionTest => "connection_test",
        }
    }
}

/// One model request, as an agent's node forwards it (`model_start`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct InferenceRequest {
    /// Why the agent makes this request; informational, for usage breakdowns.
    /// An ordinary turn is not written, so turn requests keep their old shape.
    #[serde(default, skip_serializing_if = "RequestPurpose::is_turn")]
    pub purpose: RequestPurpose,
    pub provider_name: String,
    pub model_id: String,
    pub system_prompt: String,
    pub messages: Vec<Message>,
    pub tools: Vec<ToolSpec>,
    pub thinking: ThinkingLevel,
    pub session_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_tokens: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tool_choice: Option<ToolChoice>,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::round_trip;
    use serde_json::{Value, json};

    #[test]
    fn round_trips_every_message_role() {
        let messages = json!([
            { "role": "user", "content": "hi", "timestamp": 1 },
            { "role": "user", "content": [{ "type": "text", "text": "a" },
                { "type": "image", "data": "AA==", "mimeType": "image/png" }], "timestamp": 2 },
            { "role": "assistant", "content": [
                { "type": "thinking", "thinking": "hm", "signature": "s" },
                { "type": "text", "text": "ok" },
                { "type": "toolCall", "id": "c1", "name": "read", "arguments": { "path": "a" } }],
              "api": "openai-completions", "provider": "fake", "model": "m",
              "usage": { "input": 1, "output": 2, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 3 },
              "stopReason": "toolUse", "timestamp": 3 },
            { "role": "toolResult", "toolCallId": "c1", "toolName": "read",
              "content": [{ "type": "text", "text": "x" }], "details": null, "isError": false,
              "timestamp": 4 },
            { "role": "custom", "customType": "note", "content": "c", "display": true,
              "timestamp": 5 },
            { "role": "compactionSummary", "summary": "s", "tokensBefore": 9, "timestamp": 6 },
        ]);
        round_trip::<Vec<Message>>(&messages).unwrap();
    }

    #[test]
    fn keeps_the_order_of_tool_schemas_and_arguments() {
        let text = r#"{"providerName":"p","modelId":"m","systemPrompt":"","messages":[{"role":"assistant","content":[{"type":"toolCall","id":"c","name":"n","arguments":{"z":1,"a":2}}],"api":"a","provider":"p","model":"m","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":"toolUse","timestamp":1}],"tools":[{"name":"t","description":"d","parameters":{"type":"object","properties":{"z":{},"a":{}}}}],"thinking":"low","sessionId":"s"}"#;
        let request: InferenceRequest = serde_json::from_str(text).unwrap();
        let back = serde_json::to_string(&request).unwrap();
        assert!(back.contains(r#""arguments":{"z":1,"a":2}"#), "{back}");
        assert!(back.contains(r#""properties":{"z":{},"a":{}}"#), "{back}");
    }

    #[test]
    fn purposes_are_written_as_their_names() {
        for purpose in [
            RequestPurpose::Turn,
            RequestPurpose::Title,
            RequestPurpose::Classifier,
            RequestPurpose::Compaction,
            RequestPurpose::Memory,
            RequestPurpose::Recap,
            RequestPurpose::Reader,
            RequestPurpose::ConnectionTest,
        ] {
            assert_eq!(
                serde_json::to_value(purpose).unwrap(),
                json!(purpose.as_str())
            );
        }
        let request = json!({ "purpose": "reader", "providerName": "p", "modelId": "m",
            "systemPrompt": "", "messages": [], "tools": [], "thinking": "off", "sessionId": "s" });
        let parsed = round_trip::<InferenceRequest>(&request).unwrap();
        assert_eq!(parsed.purpose, RequestPurpose::Reader);
    }

    #[test]
    fn rejects_unknown_request_fields() {
        let request = json!({ "providerName": "p", "modelId": "m", "systemPrompt": "",
            "messages": [], "tools": [], "thinking": "low", "sessionId": "s", "extra": 1 });
        assert!(round_trip::<InferenceRequest>(&request).is_err());
    }

    #[test]
    fn only_content_counts_as_inference_progress() {
        let text = |text: &str| AssistantContent::Text {
            text: text.to_owned(),
            text_signature: None,
        };
        let call = |arguments: Value| AssistantContent::ToolCall {
            id: "call".to_owned(),
            name: "bash".to_owned(),
            arguments: arguments.as_object().cloned().unwrap_or_default(),
            thought_signature: None,
        };
        for progress in [
            AssistantDelta::TextDelta {
                content_index: 0,
                delta: "a".into(),
            },
            AssistantDelta::ThinkingDelta {
                content_index: 0,
                delta: "a".into(),
            },
            AssistantDelta::ToolcallDelta {
                content_index: 0,
                delta: "a".into(),
            },
            AssistantDelta::TextEnd {
                content_index: 0,
                content: "a".into(),
            },
            AssistantDelta::ThinkingEnd {
                content_index: 0,
                content: "a".into(),
            },
            AssistantDelta::ToolcallEnd {
                content_index: 0,
                tool_call: call(json!({ "command": "true" })),
            },
        ] {
            assert!(is_inference_progress(&progress), "{progress:?}");
        }
        for idle in [
            AssistantDelta::TextStart { content_index: 0 },
            AssistantDelta::ThinkingStart { content_index: 0 },
            AssistantDelta::ToolcallStart {
                content_index: 0,
                id: "call".into(),
                tool_name: "bash".into(),
            },
            AssistantDelta::TextDelta {
                content_index: 0,
                delta: String::new(),
            },
            AssistantDelta::ThinkingDelta {
                content_index: 0,
                delta: String::new(),
            },
            AssistantDelta::ToolcallDelta {
                content_index: 0,
                delta: String::new(),
            },
            AssistantDelta::TextEnd {
                content_index: 0,
                content: String::new(),
            },
            AssistantDelta::ThinkingEnd {
                content_index: 0,
                content: String::new(),
            },
            AssistantDelta::ToolcallEnd {
                content_index: 0,
                tool_call: AssistantContent::ToolCall {
                    id: String::new(),
                    name: String::new(),
                    arguments: serde_json::Map::new(),
                    thought_signature: None,
                },
            },
        ] {
            assert!(!is_inference_progress(&idle), "{idle:?}");
        }
        assert!(!is_inference_progress(&AssistantDelta::ToolcallEnd {
            content_index: 0,
            tool_call: text("not a call"),
        }));
    }
}
