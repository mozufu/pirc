//! What providers' own words say about a failure, and the end of a stream.

use std::sync::LazyLock;

use pirc_llm_types::{NOT_A_STREAM_MESSAGE, STREAM_INTERRUPTED_MESSAGE};
use regex_lite::Regex;

use crate::outcome::{ErrorKind, LlmError};
use crate::runtime::ResolvedEndpoint;
use crate::stream::Emitter;

/// The compatibility flag of a provider whose server ends a stream without
/// saying so.
pub const NO_END_EVENT_COMPAT: &str = "sendsNoEndEvent";

/// The most of a reply that is not a stream that is kept to say why.
#[cfg(any(
    feature = "openai-chat",
    feature = "anthropic-messages",
    feature = "openai-completions",
    feature = "openai-responses",
    feature = "openai-codex-responses"
))]
const MAX_HEAD: usize = 8 * 1024;

static OVERFLOW: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(concat!(
        r"(?i)context.?length|context.?window|maximum context|too many tokens",
        r"|prompt (?:is )?too long|input is too long|request too large|request_too_large",
        r"|exceeds? the (?:model'?s? )?(?:maximum|context)|max_tokens.*exceed",
        // xAI, Groq, llama.cpp, GitHub Copilot, Kimi.
        r"|maximum prompt length is \d+|reduce the length of the messages",
        r"|exceeds the available context size|exceed_context_size",
        r"|prompt token count of [\d,]+ exceeds|model_max_prompt_tokens_exceeded",
        r"|exceeded model token limit",
    ))
    .expect("valid pattern")
});

static OVERLOAD: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)overload|service.?unavailable|over.?capacity").expect("valid pattern")
});

/// The provider says the request does not fit the model.
pub fn is_context_overflow_text(text: &str) -> bool {
    OVERFLOW.is_match(text)
}

/// The provider says it is too busy.
pub fn is_overload_text(text: &str) -> bool {
    OVERLOAD.is_match(text)
}

/// Follows a reply's body to tell how it ended.
#[cfg(any(
    feature = "openai-chat",
    feature = "anthropic-messages",
    feature = "openai-completions",
    feature = "openai-responses",
    feature = "openai-codex-responses"
))]
#[derive(Default)]
pub(crate) struct StreamEnd {
    any_event: bool,
    head: Vec<u8>,
}

#[cfg(any(
    feature = "openai-chat",
    feature = "anthropic-messages",
    feature = "openai-completions",
    feature = "openai-responses",
    feature = "openai-codex-responses"
))]
impl StreamEnd {
    /// The next part of the body and the number of events it completed.
    pub fn read(&mut self, bytes: &[u8], events: usize) {
        self.any_event |= events > 0;
        if !self.any_event {
            let room = MAX_HEAD.saturating_sub(self.head.len()).min(bytes.len());
            self.head.extend_from_slice(&bytes[..room]);
        }
    }

    /// The events left when the body ended.
    #[cfg(any(
        feature = "openai-chat",
        feature = "anthropic-messages",
        feature = "openai-completions",
        feature = "openai-responses"
    ))]
    pub fn finished(&mut self, events: usize) {
        self.any_event |= events > 0;
    }

    /// Why the reply that just ended is not a whole one. `signalled` says
    /// whether the protocol's end signal came.
    pub fn failure(
        &self,
        signalled: bool,
        endpoint: &ResolvedEndpoint,
        emit: &mut Emitter<'_>,
    ) -> Option<&'static str> {
        let message = if !self.any_event {
            NOT_A_STREAM_MESSAGE
        } else if signalled || endpoint.ends_without_signal() {
            return None;
        } else {
            STREAM_INTERRUPTED_MESSAGE
        };
        let diagnostics = if self.any_event {
            message.to_owned()
        } else {
            String::from_utf8_lossy(&self.head).into_owned()
        };
        emit.record_error(LlmError::diagnostic(ErrorKind::Protocol, diagnostics));
        Some(message)
    }
}

/// A reply whose connection broke after it began.
pub(crate) fn broken(error: &reqwest::Error, emit: &mut Emitter<'_>) -> &'static str {
    emit.record_error(LlmError::from_reqwest(error));
    STREAM_INTERRUPTED_MESSAGE
}
