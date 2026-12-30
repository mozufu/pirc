//! What a failed reply's error message says about the failure.

use std::sync::LazyLock;

use pirc_llm_types::{
    AssistantMessage, CHATGPT_USAGE_LIMIT_MESSAGE, PROVIDER_NO_BALANCE_MESSAGE,
    PROVIDER_NO_MODEL_MESSAGE, PROVIDER_REASON_MARK, StopReason,
};
use regex_lite::Regex;

use crate::{Failure, FailureKind};

static RETRYABLE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)HTTP (408|409|429|5\d\d)|rate.?limit|overloaded|timeout|timed out|ECONNRESET|ECONNREFUSED|socket|network|fetch failed|terminated|unable to connect",
    )
    .unwrap()
});

static RATE_LIMITED: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)HTTP 429|rate.?limit|overloaded").unwrap());

static OVERFLOW: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)context.?length|context.?window|maximum context|too many tokens|prompt is too long|input is too long|exceeds? the (?:model'?s? )?(?:maximum|context)|max_tokens.*exceed|request too large|HTTP 413",
    )
    .unwrap()
});

/// The part of an error message that pirc wrote. What a provider said about
/// itself is for the user and decides nothing.
pub fn own_words(message: &str) -> &str {
    message
        .split_once(PROVIDER_REASON_MARK)
        .map_or(message, |(own, _)| own)
}

/// An error a later attempt may not get: a rate limit, an overload, a
/// 408/409/5xx, a dropped connection, a timeout. Says nothing about
/// whether retrying is safe (what was streamed, what the host allows).
pub fn is_retryable(message: &str) -> bool {
    !message.is_empty() && RETRYABLE.is_match(own_words(message))
}

/// A subscription plan's usage limit is reached. The same model is not asked
/// again, since no reset time is known, but another one may answer.
pub fn is_plan_limit(message: &str) -> bool {
    message == CHATGPT_USAGE_LIMIT_MESSAGE
}

/// The provider has no balance left or no longer has the model. The same
/// model is not asked again, but another one may answer.
pub fn is_model_unavailable(message: &str) -> bool {
    [PROVIDER_NO_BALANCE_MESSAGE, PROVIDER_NO_MODEL_MESSAGE].contains(&own_words(message))
}

/// `reply` failed because the request did not fit the model's context.
pub fn is_context_overflow(reply: &AssistantMessage) -> bool {
    reply.stop_reason == StopReason::Error
        && OVERFLOW.is_match(own_words(
            reply.error_message.as_deref().unwrap_or_default(),
        ))
}

impl Failure {
    /// The failure `reply` reports, if it is an error reply, classified by
    /// its message. `retryable` is [`is_retryable`] of the message; the host
    /// still decides whether a retry is safe. `outcome_unknown` is false:
    /// a reply is the request's outcome.
    pub fn of_reply(reply: &AssistantMessage) -> Option<Self> {
        if reply.stop_reason != StopReason::Error {
            return None;
        }
        let message = reply.error_message.clone().unwrap_or_default();
        let kind = if is_context_overflow(reply) {
            FailureKind::ContextOverflow
        } else if RATE_LIMITED.is_match(own_words(&message)) {
            FailureKind::RateLimited
        } else if is_retryable(&message) {
            FailureKind::Transport
        } else {
            FailureKind::Other
        };
        Some(Self {
            retryable: is_retryable(&message),
            kind,
            message,
            retry_after_ms: None,
            outcome_unknown: false,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_a_provider_said_does_not_decide_the_handling() {
        use pirc_llm_types::{PROVIDER_OVERLOADED_MESSAGE, STREAM_INTERRUPTED_MESSAGE};
        assert!(is_retryable(PROVIDER_OVERLOADED_MESSAGE));
        assert!(is_retryable(STREAM_INTERRUPTED_MESSAGE));
        let refused = format!(
            "Model provider request failed (HTTP 400).{PROVIDER_REASON_MARK}[x] network timeout, \
             context length, rate limit"
        );
        assert!(!is_retryable(&refused));
        assert!(!RATE_LIMITED.is_match(own_words(&refused)));
        assert!(!OVERFLOW.is_match(own_words(&refused)));
    }

    #[test]
    fn a_plan_limit_is_never_retried_on_the_same_model() {
        assert!(is_plan_limit(CHATGPT_USAGE_LIMIT_MESSAGE));
        assert!(!is_retryable(CHATGPT_USAGE_LIMIT_MESSAGE));
        assert!(!is_plan_limit("Model provider rate limit reached."));
    }

    /// The fixed texts of the ChatGPT plan route and of its account
    /// (`pirc-llm/src/chatgpt_plan.rs`, `pirc-providers/src/backends/chatgpt.rs`).
    #[test]
    fn chatgpt_plan_errors_are_retried_only_when_waiting_can_help() {
        for message in [
            "ChatGPT could not check your plan usage (HTTP 503). Try again shortly.",
            "ChatGPT could not read your account right now (HTTP 503). Try again shortly.",
            "The ChatGPT sign-in could not be renewed (network or service problem). Try again shortly.",
            "Model provider rate limit reached.",
            "Model provider request failed (HTTP 500).",
            "Unable to connect to ChatGPT.",
            "Request timed out.",
            "The ChatGPT reply ended early (connection terminated).",
        ] {
            assert!(is_retryable(message), "{message}");
        }
        for message in [
            "ChatGPT plan use is not available for this account or workspace.",
            "ChatGPT plan use does not support part of this request (HTTP 400). Field: tools[0]",
            "ChatGPT plan use does not allow this kind of request (HTTP 403).",
            "ChatGPT did not accept this sign-in. Sign in again in Settings, under model providers.",
            "This ChatGPT sign-in does not permit the request (HTTP 403).",
            "ChatGPT did not accept the access token (HTTP 401). Sign in again in Settings, under model providers.",
            "ChatGPT refused the request for this account or region (HTTP 403).",
            "Your ChatGPT sign-in ended. Sign in again in Settings, under model providers.",
            "ChatGPT could not complete the reply.",
        ] {
            assert!(!is_retryable(message), "{message}");
            assert!(!is_plan_limit(message), "{message}");
        }
    }
}
