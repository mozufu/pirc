//! Pure serializable model/message DTOs, extracted from pirc-protocol without
//! changing their wire representation. No runtime, HTTP, OAuth, environment or
//! credential persistence is provided here.
//!
//! [`Provider`] and [`Model`] intentionally retain the existing endpoint/header
//! configuration fields for type identity and byte compatibility. They are not
//! guaranteed secret-free: hosts must redact and project them before disclosure.
//! Splitting credential configuration from model metadata is not part of this
//! compatibility checkpoint. Routing envelopes and local socket configuration
//! remain owned by pirc-protocol.
//!
//! JSON object insertion order and absent-versus-null opaque details are part of
//! the serialization contract. `serde_json/preserve_order` is enabled directly by
//! this crate's dependency, including for consumers outside the pirc workspace.

use std::borrow::Cow;

mod cost;
mod inference;
mod models;

pub use cost::{ModelCost, PriceTier, TokenRates};
pub use inference::{
    AssistantContent, AssistantDelta, AssistantMessage, InferenceErrorCode, Message, StopReason,
    ToolChoice, ToolSpec, Usage, UserBlock, UserContent,
};
pub use models::{
    Model, ModelApi, ModelRef, Provider, THINKING_LEVELS, ThinkingLevel, effective_thinking_level,
    model_thinking_levels, supports_thinking_level,
};

/// The reply when the ChatGPT plan's usage limit is reached. The transport
/// writes it and the agent loop reads it: the same model is not asked again,
/// but a fallback the user configured may take over.
pub const CHATGPT_USAGE_LIMIT_MESSAGE: &str = "Your ChatGPT plan's usage limit is reached. Open Manage usage to check it: https://chatgpt.com/settings/usage";
/// The model is too busy to answer. A later attempt may work.
pub const PROVIDER_OVERLOADED_MESSAGE: &str = "Model provider is overloaded.";
/// The provider's stream stopped before its end signal. The words make it
/// retryable while nothing of the answer was shown; the app recognizes the
/// sentence and marks the answer as interrupted.
pub const STREAM_INTERRUPTED_MESSAGE: &str =
    "The reply was interrupted: the connection terminated before the provider finished it.";
/// A successful status whose body is not an event stream.
pub const NOT_A_STREAM_MESSAGE: &str = "The provider's answer was not an event stream.";
/// The provider refused to answer or cut the answer with its content filter.
/// Asking again does not change that.
pub const PROVIDER_REFUSED_MESSAGE: &str = "The model provider refused or filtered this answer.";
/// The provider answered HTTP 402. The same model cannot answer before the
/// account is topped up, but a fallback the user configured may.
pub const PROVIDER_NO_BALANCE_MESSAGE: &str =
    "Model provider request failed (HTTP 402): no balance left.";
/// The provider does not have the model (anymore). Another one may answer.
pub const PROVIDER_NO_MODEL_MESSAGE: &str =
    "Model provider request failed (HTTP 404): the model was not found.";
/// What follows it in an error message is the provider's own code and reason.
/// It is shown to the user and never decides how the failure is handled.
pub const PROVIDER_REASON_MARK: &str = " Provider said: ";

/// Preserve explicit null separately from an absent opaque field.
mod opaque {
    use serde::{Deserialize, Deserializer};
    use serde_json::Value;

    pub fn present<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Option<Value>, D::Error> {
        Value::deserialize(deserializer).map(Some)
    }
}

/// What the request says after an answer the user stopped part way through.
pub const STOPPED_REPLY_NOTE: &str = "[The user stopped your previous answer part way through.]";

/// The history as a model is to see it when answers were stopped. Routes
/// leave out an aborted reply, whole or in part, while the user still sees
/// what it had said: its text is sent as a reply of its own, followed by a
/// note that it was stopped. Its reasoning and tool calls are unfinished and
/// stay out.
pub fn mark_stopped_replies<'a>(
    messages: impl IntoIterator<Item = &'a Message>,
) -> Vec<Cow<'a, Message>> {
    let mut out = Vec::new();
    let mut messages = messages.into_iter().peekable();
    while let Some(message) = messages.next() {
        // A reply interrupted by a message sent now has its own note, with
        // the text in it.
        let noted = matches!(messages.peek(),
            Some(Message::Custom { custom_type, .. }) if custom_type == "interrupted");
        match message {
            Message::Assistant(reply)
                if reply.stop_reason == StopReason::Aborted
                    && !noted
                    && reply.content.iter().any(|part| {
                        matches!(part,
                        AssistantContent::Text { text, .. } if !text.trim().is_empty())
                    }) =>
            {
                let mut reply = reply.clone();
                reply.content.retain_mut(|part| match part {
                    AssistantContent::Text {
                        text,
                        text_signature,
                    } => {
                        *text_signature = None;
                        !text.trim().is_empty()
                    }
                    _ => false,
                });
                reply.stop_reason = StopReason::Stop;
                let timestamp = reply.timestamp;
                out.push(Cow::Owned(Message::Assistant(reply)));
                out.push(Cow::Owned(Message::Custom {
                    custom_type: "stopped-reply".to_owned(),
                    content: STOPPED_REPLY_NOTE.to_owned(),
                    display: false,
                    details: None,
                    timestamp,
                }));
            }
            message => out.push(Cow::Borrowed(message)),
        }
    }
    out
}
