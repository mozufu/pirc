//! Secret-safe error texts: upstream bodies can contain request data or
//! credentials, so only fixed classifications leave the gateway.

use std::sync::LazyLock;

use pirc_llm::types::{
    NOT_A_STREAM_MESSAGE, PROVIDER_NO_BALANCE_MESSAGE, PROVIDER_NO_MODEL_MESSAGE,
    PROVIDER_OVERLOADED_MESSAGE, PROVIDER_REASON_MARK, PROVIDER_REFUSED_MESSAGE,
    STREAM_INTERRUPTED_MESSAGE,
};
use pirc_protocol::REMOVED_SIGN_IN_MESSAGE;
use regex_lite::Regex;
use serde_json::Value;

use crate::backends::chatgpt::{RENEWAL_FAILED, SESSION_ENDED};
use crate::claude_token::CLAUDE_TOKEN_REFUSED;

fn regex(pattern: &str) -> Regex {
    Regex::new(pattern).expect("valid pattern")
}

static SAFE_STATUS: LazyLock<Regex> = LazyLock::new(|| regex(r"(?i)HTTP\s*(4\d\d|5\d\d)\b"));
static SAFE_RATE: LazyLock<Regex> = LazyLock::new(|| regex(r"(?i)rate.?limit|overloaded"));
static SAFE_TIMEOUT: LazyLock<Regex> = LazyLock::new(|| regex(r"(?i)timed? ?out|timeout"));
static SAFE_NETWORK: LazyLock<Regex> =
    LazyLock::new(|| regex(r"(?i)ECONNRESET|ECONNREFUSED|network|fetch failed|unable to connect"));

/// `safeInferenceError` (`backends/inference.ts`): keep actionable
/// classifications, never reflect upstream response bodies, URLs or tokens.
pub fn safe_inference_error(text: &str) -> String {
    // The gateway's own fixed refusals say what to do; they quote nothing.
    if [
        REMOVED_SIGN_IN_MESSAGE,
        CLAUDE_TOKEN_REFUSED,
        SESSION_ENDED,
        RENEWAL_FAILED,
        PROVIDER_OVERLOADED_MESSAGE,
        STREAM_INTERRUPTED_MESSAGE,
        NOT_A_STREAM_MESSAGE,
        PROVIDER_REFUSED_MESSAGE,
    ]
    .contains(&text)
    {
        return text.to_owned();
    }
    if pirc_llm::is_context_overflow_text(text) || text.contains("HTTP 413") {
        return "Model context window exceeded".to_owned();
    }
    if let Some(status) = SAFE_STATUS.captures(text).and_then(|c| c.get(1)) {
        return format!("Model request failed (HTTP {})", status.as_str());
    }
    if SAFE_RATE.is_match(text) {
        return "Model rate limit exceeded".to_owned();
    }
    if SAFE_TIMEOUT.is_match(text) {
        return "Model request timed out".to_owned();
    }
    if SAFE_NETWORK.is_match(text) {
        return "Model network request failed".to_owned();
    }
    "Model request failed; check backend configuration or sign in again".to_owned()
}

/// The longest reason that is shown.
const REASON_CHARS: usize = 160;

static REDACTIONS: LazyLock<[(Regex, &str); 4]> = LazyLock::new(|| {
    [
        (regex(r"(?i)\b(?:https?|wss?)://\S+"), "[link]"),
        (
            regex(r"[^\s@'\x22]+@[^\s@'\x22]+\.[A-Za-z]{2,}"),
            "[address]",
        ),
        (regex(r"(?i)\bbearer\s+\S+"), "[removed]"),
        // Keys by their prefix, and anything already partly masked.
        (
            regex(r"(?i)\b(?:sk|rk|pk|key|tok|sess|org|proj)[-_][A-Za-z0-9._*-]{6,}|\S*\*{3,}\S*"),
            "[removed]",
        ),
    ]
});

/// A run of letters and digits this long, with both, is taken for a secret or
/// an identifier and left out.
fn opaque(word: &str) -> bool {
    word.split(|c: char| !c.is_ascii_alphanumeric()).any(|run| {
        run.len() >= 32
            || (run.len() >= 16
                && run.bytes().any(|b| b.is_ascii_digit())
                && run.bytes().any(|b| b.is_ascii_alphabetic()))
    })
}

/// A provider's sentence as it may be shown: one short line without the
/// request's credentials, links, addresses or long opaque strings.
fn filtered(text: &str, secrets: &[&str]) -> String {
    let mut text = text.to_owned();
    for secret in secrets.iter().filter(|secret| secret.len() >= 4) {
        text = text.replace(secret, "[removed]");
    }
    for (pattern, stand_in) in REDACTIONS.iter() {
        text = pattern.replace_all(&text, *stand_in).into_owned();
    }
    let text = text
        .split(|c: char| c.is_whitespace() || c.is_control())
        .filter(|word| !word.is_empty())
        .map(|word| if opaque(word) { "[removed]" } else { word })
        .collect::<Vec<_>>()
        .join(" ");
    match text.char_indices().nth(REASON_CHARS) {
        Some((end, _)) => format!("{}...", &text[..end]),
        None => text,
    }
}

/// The code and reason of a refusal, from the body or the stream event the
/// provider sent. Only the fields an API error has are read: a page or a
/// plain text is not shown.
pub fn provider_reason(diagnostics: &str, secrets: &[&str]) -> Option<String> {
    // The native routes put the status before the body.
    let body = &diagnostics[diagnostics.find('{')?..];
    let value: Value = serde_json::from_str(body).ok()?;
    let error = [value.get("error"), value.pointer("/response/error")]
        .into_iter()
        .flatten()
        .find(|error| !error.is_null())
        .unwrap_or(&value);
    let field = |name: &str| error.get(name).and_then(Value::as_str);
    let code = [field("code"), field("type")]
        .into_iter()
        .flatten()
        .find(|code| {
            (1..=64).contains(&code.len())
                && code
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-'))
                // An event's own name says nothing about the refusal.
                && *code != "error"
                && !code.starts_with("response.")
                // The same filter as for the message; a code it would change
                // is left out.
                && filtered(code, secrets) == *code
        });
    let message = field("message")
        .or_else(|| error.as_str())
        .map(|message| filtered(message, secrets))
        .filter(|message| !message.is_empty());
    match (code, message) {
        (Some(code), Some(message)) => Some(format!("[{code}] {message}")),
        (Some(code), None) => Some(format!("[{code}]")),
        (None, message) => message,
    }
}

/// pirc's own sentence for a refusal another model may not give: no balance
/// (402), or a 404 whose body is an API error about the model. Any other 404,
/// as a wrong address gives, keeps its text.
pub fn unavailable_message(status: u16, diagnostics: &str, model_id: &str) -> Option<&'static str> {
    match status {
        402 => Some(PROVIDER_NO_BALANCE_MESSAGE),
        404 if names_missing_model(diagnostics, model_id) => Some(PROVIDER_NO_MODEL_MESSAGE),
        _ => None,
    }
}

fn names_missing_model(diagnostics: &str, model_id: &str) -> bool {
    let Some(value) = diagnostics
        .find('{')
        .and_then(|start| serde_json::from_str::<Value>(&diagnostics[start..]).ok())
    else {
        return false;
    };
    let error = value.get("error").unwrap_or(&value);
    if ["code", "type"]
        .iter()
        .any(|name| error.get(name).and_then(Value::as_str) == Some("model_not_found"))
    {
        return true;
    }
    let Some(message) = error
        .get("message")
        .unwrap_or(error)
        .as_str()
        .map(str::to_ascii_lowercase)
    else {
        return false;
    };
    let names_it = message
        .split(|c: char| c.is_whitespace() || matches!(c, '\'' | '"' | '`' | ',' | '(' | ')'))
        .map(|word| word.trim_end_matches(['.', ':']))
        .any(|word| {
            let id = model_id.to_ascii_lowercase();
            word == id || word.strip_prefix("models/") == Some(&id)
        });
    names_it
        || message.contains("model")
            && ["not found", "not exist", "no longer available"]
                .iter()
                .any(|words| message.contains(words))
}

/// Adds the provider's reason to an error message that does not say why.
pub fn with_provider_reason(message: &str, diagnostics: &str, secrets: &[&str]) -> Option<String> {
    let unexplained = [
        "Model provider request failed",
        "Model request failed (HTTP",
        "ChatGPT could not complete the reply.",
    ]
    .iter()
    .any(|start| message.starts_with(start));
    if !unexplained {
        return None;
    }
    let reason = provider_reason(diagnostics, secrets)?;
    Some(format!("{message}{PROVIDER_REASON_MARK}{reason}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn classifies_without_echoing() {
        assert_eq!(
            safe_inference_error("HTTP 500: secret body"),
            "Model request failed (HTTP 500)"
        );
        assert_eq!(
            safe_inference_error("HTTP 400: context_length_exceeded"),
            "Model context window exceeded"
        );
        assert_eq!(
            safe_inference_error("Overloaded"),
            "Model rate limit exceeded"
        );
        assert_eq!(
            safe_inference_error("Request timed out."),
            "Model request timed out"
        );
        assert_eq!(
            safe_inference_error("Unable to connect. Is the computer able to access the url?"),
            "Model network request failed"
        );
        for own in [
            REMOVED_SIGN_IN_MESSAGE,
            CLAUDE_TOKEN_REFUSED,
            SESSION_ENDED,
            RENEWAL_FAILED,
        ] {
            assert_eq!(safe_inference_error(own), own);
        }
        for sentence in [
            "request (9000 tokens) exceeds the available context size (8192 tokens), try increasing it",
            "prompt token count of 150000 exceeds the limit of 128000",
            "Please reduce the length of the messages or completion.",
            "This model's maximum prompt length is 131072 but the request contains 537812 tokens.",
            "Your request exceeded model token limit: 262144 (requested: 291351)",
        ] {
            assert_eq!(
                safe_inference_error(&format!("HTTP 400: {sentence}")),
                "Model context window exceeded",
                "{sentence}"
            );
        }
        assert_eq!(
            safe_inference_error("sk-secret"),
            "Model request failed; check backend configuration or sign in again"
        );
    }

    #[test]
    fn a_code_passes_the_filter_of_a_message() {
        for code in [
            "insufficient_quota",
            "invalid_request_error",
            "model_not_found",
            "context_length_exceeded",
            "subscription_sharing_usage_limit_exceeded",
        ] {
            let body = json!({ "error": { "code": code } });
            assert_eq!(
                provider_reason(&body.to_string(), &[]),
                Some(format!("[{code}]"))
            );
        }
        let code = |code: &str| {
            let body = json!({ "error": { "type": code, "message": "No." } });
            provider_reason(&body.to_string(), &["my-key-value"]).unwrap()
        };
        assert_eq!(code("my-key-value"), "No.");
        assert_eq!(code("sk-proj-abcdefgh12345678"), "No.");
        assert_eq!(code("7f3a9c2e1b4d5e6f8a9b"), "No.");
    }

    #[test]
    fn a_reason_is_a_short_filtered_line() {
        let body = json!({ "error": { "type": "invalid_request_error", "message":
            "Model gpt-5.6-mini is not available.\nKey sk-proj-abcdefgh12345678 and Bearer tok.en, \
             see https://example.com/x?key=1 or mail a.b@example.com id 7f3a9c2e1b4d5e6f8a9b my-key-value" } });
        let reason = provider_reason(&body.to_string(), &["my-key-value"]).unwrap();
        assert_eq!(
            reason,
            "[invalid_request_error] Model gpt-5.6-mini is not available. Key [removed] and \
             [removed] see [link] or mail [address] id [removed] [removed]"
        );
        let long = json!({ "error": { "code": "x", "message": "word ".repeat(100) } });
        let reason = provider_reason(&long.to_string(), &[]).unwrap();
        assert_eq!(reason.chars().count(), "[x] ".len() + 160 + 3);
        // A stream event, a native body and what is not an API error.
        assert_eq!(
            provider_reason(
                r#"{"type":"response.failed","response":{"error":{"code":"bad","message":"No."}}}"#,
                &[]
            )
            .unwrap(),
            "[bad] No."
        );
        assert_eq!(
            provider_reason(r#"HTTP 400: {"error":{"message":"No."}}"#, &[]).unwrap(),
            "No."
        );
        for other in [
            "<html>secret page</html>",
            "503 secret",
            "{\"other\":1}",
            "",
        ] {
            assert_eq!(provider_reason(other, &[]), None, "{other}");
        }
        assert_eq!(
            with_provider_reason("Model provider rate limit reached.", &body.to_string(), &[]),
            None
        );
    }
}
