//! A Claude subscription token is not an API key. pirc offers no Claude
//! sign-in and never sends such a token, however it was entered.

use pirc_protocol::{Model, Models, Provider};

/// What the user is told where one is refused.
pub const CLAUDE_TOKEN_REFUSED: &str = "A Claude subscription token (sk-ant-oat) is not an API key, and pirc does not send it. Use an API key from the Claude Console.";

pub(crate) fn is_claude_token(value: &str) -> bool {
    value.contains("sk-ant-oat")
}

/// Whether a request for `model` of `provider` with `key` would carry one, as
/// the key or in a configured header.
pub(crate) fn carries_claude_token(provider: &Provider, model: &Model, key: Option<&str>) -> bool {
    key.into_iter()
        .chain(provider.headers.values().map(String::as_str))
        .chain(
            model
                .headers
                .iter()
                .flatten()
                .map(|(_, value)| value.as_str()),
        )
        .any(is_claude_token)
}

/// The providers of `models` whose requests are refused for one, for the
/// Gateway's log. Never the values.
pub fn claude_token_providers(models: &Models) -> Vec<&str> {
    models
        .providers
        .iter()
        .filter(|(_, provider)| {
            provider
                .models
                .iter()
                .any(|model| carries_claude_token(provider, model, provider.api_key.as_deref()))
        })
        .map(|(name, _)| name.as_str())
        .collect()
}
