//! The gateway model catalog and private node socket envelope.
//! Shared DTOs retain their old public imports through re-exports.

use indexmap::IndexMap;
use serde::de::value::StrDeserializer;
use serde::{Deserialize, Deserializer, Serialize};

pub use pirc_llm_types::{
    Model, ModelApi, ModelCost, ModelRef, PriceTier, Provider, ThinkingLevel, TokenRates,
};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Models {
    #[serde(default)]
    pub providers: IndexMap<String, Provider>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub default_model: Option<ModelRef>,
    /// The node's local inference socket, added for its agents only.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub inference: Option<InferenceConfig>,
    /// The owner's choice of the language agents ask questions in, sent
    /// with the catalog so an agent has it when it starts. Absent for the
    /// default, and from a gateway without the setting.
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        deserialize_with = "known_language"
    )]
    pub question_language: Option<QuestionLanguage>,
    /// The owner's choice of how full a model's context window gets before a
    /// conversation is compacted, in percent. Absent when the owner has chosen
    /// none, and from a gateway without the setting: each model then has its
    /// own automatic point ([`COMPACTION_AUTO_PERCENT`], at most
    /// [`COMPACTION_AUTO_TOKENS`]). A node clamps it to the allowed range.
    #[serde(
        default,
        skip_serializing_if = "Option::is_none",
        deserialize_with = "whole_number"
    )]
    pub compaction_percent: Option<u64>,
}

/// The lowest and highest share of the context window the owner can choose,
/// and the step between two choices.
pub const COMPACTION_PERCENT_MIN: u64 = 25;
pub const COMPACTION_PERCENT_MAX: u64 = 95;
pub const COMPACTION_PERCENT_STEP: u64 = 5;

/// Without a choice, a conversation is compacted at this share of the window,
/// or at this many tokens when that is earlier: attention suffers in a very
/// long context, however large the window is.
pub const COMPACTION_AUTO_PERCENT: u64 = 80;
pub const COMPACTION_AUTO_TOKENS: u64 = 400_000;

/// Anything but a whole number reads as absent, not as a broken catalog.
fn whole_number<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Option<u64>, D::Error> {
    Ok(Option::<serde_json::Value>::deserialize(deserializer)?.and_then(|value| value.as_u64()))
}

/// The language agents ask the owner questions in.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum QuestionLanguage {
    /// The language of the conversation.
    #[default]
    #[serde(rename = "conversation")]
    Conversation,
    #[serde(rename = "zh-Hant")]
    TraditionalChinese,
    #[serde(rename = "en")]
    English,
}

/// A language a newer gateway knows and this build does not reads as absent,
/// not as a broken catalog.
fn known_language<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<QuestionLanguage>, D::Error> {
    let value = Option::<String>::deserialize(deserializer)?;
    Ok(value.and_then(|value| {
        QuestionLanguage::deserialize(StrDeserializer::<serde::de::value::Error>::new(&value)).ok()
    }))
}

/// The provider ID of the Claude subscription sign-in pirc no longer offers.
/// Settings saved before its removal can still name it.
pub const REMOVED_SIGN_IN_PROVIDER: &str = "oauth:anthropic";

/// What a user is told wherever a setting or a session still names it.
pub const REMOVED_SIGN_IN_MESSAGE: &str = "Claude subscription sign-in was removed from pirc, so this model is no longer available. Choose another model in the model picker or in Settings.";

impl Models {
    /// Whether `provider` is the removed sign-in. A provider a models file
    /// defines under the same ID is an ordinary backend and still served.
    pub fn removed_sign_in(&self, provider: &str) -> bool {
        provider == REMOVED_SIGN_IN_PROVIDER && !self.providers.contains_key(provider)
    }
}

/// A node's private inference endpoint for its agents.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InferenceConfig {
    pub socket_path: String,
    pub token: String,
}

impl std::fmt::Debug for InferenceConfig {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("InferenceConfig")
            .field("socket_path", &self.socket_path)
            .field("token", &"<redacted>")
            .finish()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::round_trip;
    use serde_json::json;

    #[test]
    fn the_compaction_percent_is_optional_and_never_breaks_the_catalog() {
        let read = |models: serde_json::Value| {
            serde_json::from_value::<Models>(models)
                .unwrap()
                .compaction_percent
        };
        assert_eq!(read(json!({})), None);
        assert_eq!(read(json!({ "compactionPercent": null })), None);
        for other in [json!("70"), json!(70.5), json!(-1), json!({})] {
            assert_eq!(read(json!({ "compactionPercent": other })), None);
        }
        // Out of range is read as sent, for the node to clamp.
        assert_eq!(read(json!({ "compactionPercent": 1000 })), Some(1000));
        round_trip::<Models>(&json!({ "providers": {}, "compactionPercent": 70 })).unwrap();
    }

    #[test]
    fn keeps_provider_order_and_hides_secrets_from_debug() {
        let models = json!({ "providers": {
            "zeta": { "api": "openai-completions", "baseUrl": "https://z", "headers": {},
                "compat": {}, "models": [{ "id": "m", "contextWindow": 1, "maxTokens": 1,
                    "reasoning": false, "input": ["text"], "compat": {},
                    "headers": { "authorization": "Bearer model-secret" } }], "apiKey": "sk-z" },
            "alpha": { "api": "anthropic-messages", "baseUrl": "https://a", "headers": {},
                "compat": {}, "models": [{ "id": "m", "contextWindow": 1, "maxTokens": 1,
                    "reasoning": false, "input": ["text"], "compat": {} }] },
        }, "inference": { "socketPath": "/s", "token": "secret-token" } });
        let parsed = round_trip::<Models>(&models).unwrap();
        assert_eq!(
            parsed.providers.keys().collect::<Vec<_>>(),
            ["zeta", "alpha"]
        );
        let debug = format!("{parsed:?}");
        for secret in ["sk-z", "secret-token", "model-secret"] {
            assert!(!debug.contains(secret), "{debug}");
        }
    }
}
