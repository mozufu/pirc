//! A model's price, in US dollars per million tokens. Some models charge more
//! once a request's prompt passes a length, so a price is a base rate plus
//! optional tiers.

use serde::{Deserialize, Serialize};

/// The four per-token rates one request is charged at.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TokenRates {
    pub input: f64,
    pub output: f64,
    pub cache_read: f64,
    pub cache_write: f64,
}

impl TokenRates {
    fn values(self) -> [f64; 4] {
        [self.input, self.output, self.cache_read, self.cache_write]
    }
}

/// The rates of a whole request whose prompt is longer than a limit.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PriceTier {
    /// The tier applies when the prompt (input, cache read and cache write
    /// tokens together) is strictly longer than this.
    pub input_tokens_above: u64,
    pub input: f64,
    pub output: f64,
    pub cache_read: f64,
    pub cache_write: f64,
}

impl PriceTier {
    pub fn rates(&self) -> TokenRates {
        TokenRates {
            input: self.input,
            output: self.output,
            cache_read: self.cache_read,
            cache_write: self.cache_write,
        }
    }
}

/// A model's price. Without tiers the same rates apply to every request.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ModelCost {
    pub input: f64,
    pub output: f64,
    pub cache_read: f64,
    pub cache_write: f64,
    /// In increasing order of `input_tokens_above`.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tiers: Vec<PriceTier>,
}

impl ModelCost {
    /// The rates below every tier.
    pub fn base(&self) -> TokenRates {
        TokenRates {
            input: self.input,
            output: self.output,
            cache_read: self.cache_read,
            cache_write: self.cache_write,
        }
    }

    /// The rates of a whole request with `prompt_tokens` of prompt: those of
    /// the highest tier it is longer than, else the base ones.
    pub fn rates(&self, prompt_tokens: u64) -> TokenRates {
        self.tiers
            .iter()
            .filter(|tier| prompt_tokens > tier.input_tokens_above)
            .max_by_key(|tier| tier.input_tokens_above)
            .map_or_else(|| self.base(), PriceTier::rates)
    }

    /// Every rate a request with at most `prompt_tokens` of prompt can be
    /// charged at.
    pub fn reachable(&self, prompt_tokens: u64) -> impl Iterator<Item = TokenRates> {
        std::iter::once(self.base()).chain(
            self.tiers
                .iter()
                .filter(move |tier| prompt_tokens > tier.input_tokens_above)
                .map(PriceTier::rates),
        )
    }

    /// Whether the source lists the model as free (all zero), which for
    /// subscription catalogs means "no per-token price", not "costs nothing".
    pub fn is_zero(&self) -> bool {
        std::iter::once(self.base())
            .chain(self.tiers.iter().map(PriceTier::rates))
            .all(|rates| rates.values() == [0.0; 4])
    }

    /// Rates are zero or more, and tier limits are positive and increasing.
    pub fn validate(&self) -> Result<(), String> {
        let valid = |rates: TokenRates| {
            rates
                .values()
                .iter()
                .all(|rate| rate.is_finite() && *rate >= 0.0)
        };
        if !valid(self.base()) {
            return Err("Expected rates of zero or more".to_owned());
        }
        let mut limit = 0;
        for (index, tier) in self.tiers.iter().enumerate() {
            if !valid(tier.rates()) {
                return Err(format!("tiers.{index}: Expected rates of zero or more"));
            }
            if tier.input_tokens_above <= limit {
                return Err(format!(
                    "tiers.{index}.inputTokensAbove: Expected a positive number above the one before"
                ));
            }
            limit = tier.input_tokens_above;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tiered() -> ModelCost {
        serde_json::from_value(serde_json::json!({
            "input": 1, "output": 2, "cacheRead": 0.1, "cacheWrite": 1.25,
            "tiers": [
                { "inputTokensAbove": 100, "input": 3, "output": 4, "cacheRead": 0.3, "cacheWrite": 3.75 },
                { "inputTokensAbove": 1000, "input": 5, "output": 6, "cacheRead": 0.5, "cacheWrite": 6.25 }
            ]
        }))
        .unwrap()
    }

    #[test]
    fn a_tier_applies_strictly_above_its_limit() {
        let cost = tiered();
        for (prompt, input) in [(99, 1.0), (100, 1.0), (101, 3.0), (1000, 3.0), (1001, 5.0)] {
            assert_eq!(cost.rates(prompt).input, input, "{prompt}");
        }
        let reachable = |prompt| cost.reachable(prompt).map(|r| r.input).collect::<Vec<_>>();
        assert_eq!(reachable(100), [1.0]);
        assert_eq!(reachable(101), [1.0, 3.0]);
        assert_eq!(reachable(5000), [1.0, 3.0, 5.0]);
    }

    #[test]
    fn a_price_is_free_only_when_every_tier_is() {
        assert!(ModelCost::default().is_zero());
        let mut cost = ModelCost::default();
        cost.tiers.push(PriceTier {
            input_tokens_above: 10,
            input: 1.0,
            output: 0.0,
            cache_read: 0.0,
            cache_write: 0.0,
        });
        assert!(!cost.is_zero());
    }

    #[test]
    fn prices_are_checked_and_one_price_serializes_without_tiers() {
        assert_eq!(tiered().validate(), Ok(()));
        let one = ModelCost {
            input: 1.0,
            ..Default::default()
        };
        assert_eq!(
            serde_json::to_value(&one).unwrap(),
            serde_json::json!({ "input": 1.0, "output": 0.0, "cacheRead": 0.0, "cacheWrite": 0.0 })
        );
        let mut negative = tiered();
        negative.tiers[1].output = -1.0;
        assert!(negative.validate().unwrap_err().starts_with("tiers.1:"));
        let mut unordered = tiered();
        unordered.tiers[1].input_tokens_above = 100;
        assert!(
            unordered
                .validate()
                .unwrap_err()
                .contains("inputTokensAbove")
        );
        let mut zero = tiered();
        zero.tiers[0].input_tokens_above = 0;
        assert!(zero.validate().is_err());
        for invalid in [
            serde_json::json!({ "input": 1, "output": 2 }),
            serde_json::json!({ "input": 1, "output": 2, "cacheRead": 0, "cacheWrite": 0, "perImage": 1 }),
        ] {
            assert!(serde_json::from_value::<ModelCost>(invalid).is_err());
        }
    }
}
