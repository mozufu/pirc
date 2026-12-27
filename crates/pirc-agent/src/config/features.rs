//! The switches in the node's `features`: what the owner wrote is settled once,
//! so that every feature reads the same answer.

use pirc_protocol::mode::FEATURE_NAMES;
use serde_json::{Map, Value, json};

/// Settings that are not switches of a mode's features.
const OTHER: [&str; 2] = ["autoMode", "compaction"];

/// Makes every switch readable in `features` and returns what the user should
/// be told. `true` and `false` stand for `{"enabled": …}`. A switch that cannot
/// be read turns its feature off: the owner wanted something other than the
/// default. Repository memory has its own check.
pub(super) fn settle(features: &mut Map<String, Value>) -> Vec<String> {
    let mut warnings = Vec::new();
    for (name, value) in features.iter_mut() {
        if name == "workspaceMemory" || OTHER.contains(&name.as_str()) {
            continue;
        }
        if !FEATURE_NAMES.contains(&name.as_str()) {
            warnings.push(format!("features.{name} is not a feature and is ignored."));
            continue;
        }
        match value {
            Value::Bool(enabled) => *value = json!({ "enabled": *enabled }),
            Value::Object(settings) => {
                if let Some(enabled) = settings.get_mut("enabled")
                    && !enabled.is_boolean()
                {
                    *enabled = Value::Bool(false);
                    warnings.push(format!(
                        "features.{name}.enabled must be true or false; {name} is off until it is corrected."
                    ));
                }
            }
            _ => {
                *value = json!({ "enabled": false });
                warnings.push(format!(
                    "features.{name} must be an object; {name} is off until it is corrected."
                ));
            }
        }
    }
    warnings.extend(crate::auto_mode::auto_mode_warnings(features));
    warnings
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settled(raw: Value) -> (Map<String, Value>, Vec<String>) {
        let mut features = raw.as_object().unwrap().clone();
        let warnings = settle(&mut features);
        (features, warnings)
    }

    #[test]
    fn plain_true_and_false_are_switches() {
        let (features, warnings) = settled(json!({ "skills": false, "browser": true }));
        assert_eq!(features["skills"], json!({ "enabled": false }));
        assert_eq!(features["browser"], json!({ "enabled": true }));
        assert!(warnings.is_empty(), "{warnings:?}");
    }

    #[test]
    fn a_switch_that_cannot_be_read_is_off_and_said() {
        for value in [json!("off"), json!(null), json!([]), json!(0)] {
            let (features, warnings) = settled(json!({ "webSearch": value }));
            assert_eq!(features["webSearch"], json!({ "enabled": false }));
            assert_eq!(warnings.len(), 1, "{warnings:?}");
        }
        for value in [json!("false"), json!(null), json!(0)] {
            let (features, warnings) =
                settled(json!({ "goal": { "enabled": value, "defaultMaxRounds": 3 } }));
            assert_eq!(
                features["goal"],
                json!({ "enabled": false, "defaultMaxRounds": 3 })
            );
            assert!(warnings[0].contains("features.goal.enabled"));
        }
    }

    #[test]
    fn a_misspelt_name_is_said() {
        let (_, warnings) = settled(json!({ "websearch": { "enabled": false } }));
        assert_eq!(
            warnings,
            ["features.websearch is not a feature and is ignored."]
        );
        let (_, none) = settled(json!({ "compaction": {}, "autoMode": { "mode": "auto" } }));
        assert!(none.is_empty(), "{none:?}");
    }
}
