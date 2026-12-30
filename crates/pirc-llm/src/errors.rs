use std::sync::LazyLock;

use pirc_llm_types::{NOT_A_STREAM_MESSAGE, PROVIDER_REFUSED_MESSAGE, STREAM_INTERRUPTED_MESSAGE};
use regex_lite::Regex;

use crate::is_context_overflow_text;
fn regex(pattern: &str) -> Regex {
    Regex::new(pattern).expect("valid pattern")
}
static PI_RATE_LIMIT: LazyLock<Regex> =
    LazyLock::new(|| regex(r"(?i)rate.?limit|too many requests|usage limit|quota"));

fn pi_failure_with(
    status: Option<u16>,
    upstream: Option<&str>,
    rate_limit_before_status: bool,
) -> String {
    let upstream = upstream.filter(|text| !text.is_empty());
    // The transport's own sentences say what happened; they pass unchanged.
    if let Some(own) = upstream.filter(|text| {
        [
            STREAM_INTERRUPTED_MESSAGE,
            NOT_A_STREAM_MESSAGE,
            PROVIDER_REFUSED_MESSAGE,
        ]
        .contains(text)
    }) {
        return own.to_owned();
    }
    let rate_limited = upstream.is_some_and(|text| PI_RATE_LIMIT.is_match(text));
    let status = status.filter(|&status| status >= 400);
    if status == Some(413)
        || upstream.is_some_and(|text| is_context_overflow_text(text) && !rate_limited)
    {
        "Model context window exceeded.".to_owned()
    } else if rate_limited && (rate_limit_before_status || status.is_none()) {
        "Model provider rate limit reached.".to_owned()
    } else if let Some(status) = status {
        format!("Model provider request failed (HTTP {status}).")
    } else {
        "Model provider request failed.".to_owned()
    }
}

/// The error text of a failed Codex Pi stream (`fail()` in `backends/pi-adapter.ts`).
/// `status` is the status of a response that started streaming.
#[cfg(any(feature = "openai-responses", feature = "openai-codex-responses"))]
pub fn pi_failure(status: Option<u16>, upstream: Option<&str>) -> String {
    pi_failure_with(status, upstream, false)
}

/// The error text of a failed Anthropic, Completions or Responses Pi request.
///
/// Overflow and rate-limit classifications keep their fixed texts; any other
/// 4xx/5xx status is kept so a caller can retry or switch models. Upstream
/// text is only classified, never echoed.
pub fn pi_response_failure(status: Option<u16>, upstream: Option<&str>) -> String {
    pi_failure_with(status, upstream, true)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(any(feature = "openai-responses", feature = "openai-codex-responses"))]
    #[test]
    fn classifies_pi_failures() {
        assert_eq!(
            pi_failure(None, Some("400 This model's maximum context length is 8k")),
            "Model context window exceeded."
        );
        assert_eq!(
            pi_failure(None, Some("429 rate limit: context window")),
            "Model provider rate limit reached."
        );
        assert_eq!(
            pi_failure(Some(400), Some("400 usage limit hit")),
            "Model provider request failed (HTTP 400)."
        );
        assert_eq!(
            pi_failure(Some(502), Some("x")),
            "Model provider request failed (HTTP 502)."
        );
        assert_eq!(
            pi_failure(Some(413), None),
            "Model context window exceeded."
        );
        assert_eq!(pi_failure(None, Some("")), "Model provider request failed.");
    }

    #[test]
    fn classifies_pi_response_failures_with_status_without_echoing() {
        for status in [408, 409, 500, 503, 529] {
            let text = pi_response_failure(Some(status), Some("503 synthetic-secret"));
            assert_eq!(
                text,
                format!("Model provider request failed (HTTP {status}).")
            );
            assert!(!text.contains("synthetic-secret"));
        }
        assert_eq!(
            pi_response_failure(Some(400), Some("400 context window synthetic-secret")),
            "Model context window exceeded."
        );
        assert_eq!(
            pi_response_failure(Some(413), Some("413 synthetic-secret")),
            "Model context window exceeded."
        );
        assert_eq!(
            pi_response_failure(Some(429), Some("429 rate limit synthetic-secret")),
            "Model provider rate limit reached."
        );
        assert_eq!(
            pi_response_failure(Some(400), Some("400 usage limit synthetic-secret")),
            "Model provider rate limit reached."
        );
        assert_eq!(
            pi_response_failure(Some(429), Some("429 status code (no body)")),
            "Model provider request failed (HTTP 429)."
        );
    }
}
