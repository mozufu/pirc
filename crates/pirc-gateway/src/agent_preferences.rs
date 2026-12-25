//! What the owner asks of agents on every node and device: the language they
//! ask questions in, and how full the context window gets before a
//! conversation is compacted (`GET|PUT /api/agent-preferences`). It is kept in
//! `<stateDir>/agent-preferences.json` and reaches nodes with the model
//! catalog, so an agent reads it when it starts.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::sync::{Mutex, PoisonError};

use axum::Router;
use axum::extract::State;
use axum::routing::get;
use pirc_protocol::{
    COMPACTION_PERCENT_MAX, COMPACTION_PERCENT_MIN, COMPACTION_PERCENT_STEP, QuestionLanguage,
};
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::{Map, Value, json};

use crate::app::{AppState, ReqBody};
use crate::error::{ApiError, ApiResult};

const FILE: &str = "agent-preferences.json";

/// The file, and the answer of both routes.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Preferences {
    pub question_language: QuestionLanguage,
    /// How full a model's context window gets before a conversation is
    /// compacted, in percent; `None` (`null`) is automatic, a point of its own
    /// for each model.
    pub compaction_percent: Option<u64>,
}

/// Serializes changes, so the last one saved is the last one nodes are told.
#[derive(Default)]
pub struct Writes(Mutex<()>);

/// Whether the owner can choose `percent`.
fn offered(percent: u64) -> bool {
    (COMPACTION_PERCENT_MIN..=COMPACTION_PERCENT_MAX).contains(&percent)
        && percent.is_multiple_of(COMPACTION_PERCENT_STEP)
}

/// The saved preferences. What was never saved, or is not a value this version
/// reads, is the default; one bad value leaves the others as saved.
pub fn read(state_dir: &Path) -> Preferences {
    let mut preferences = Preferences::default();
    let Ok(bytes) = fs::read(state_dir.join(FILE)) else {
        return preferences;
    };
    let saved: Map<String, Value> = match serde_json::from_slice(&bytes) {
        Ok(saved) => saved,
        Err(error) => {
            crate::log::warn(&format!("{FILE} is not readable, using defaults: {error}"));
            return preferences;
        }
    };
    let unreadable = |name: &str| {
        crate::log::warn(&format!(
            "{FILE}: {name} is not readable, using its default"
        ));
    };
    if let Some(value) = saved.get("questionLanguage") {
        match QuestionLanguage::deserialize(value) {
            Ok(language) => preferences.question_language = language,
            Err(_) => unreadable("questionLanguage"),
        }
    }
    if let Some(value) = saved.get("compactionPercent")
        && !value.is_null()
    {
        preferences.compaction_percent = value.as_u64().filter(|percent| offered(*percent));
        if preferences.compaction_percent.is_none() {
            unreadable("compactionPercent");
        }
    }
    preferences
}

/// Save through a fresh 0600 temporary file and a rename.
fn write(state_dir: &Path, preferences: Preferences) -> std::io::Result<()> {
    let temporary = state_dir.join(format!("{FILE}.tmp"));
    let _ = fs::remove_file(&temporary);
    let result = (|| {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&temporary)?;
        file.write_all(&serde_json::to_vec(&preferences)?)?;
        file.sync_all()?;
        fs::rename(&temporary, state_dir.join(FILE))
    })();
    let _ = fs::remove_file(&temporary);
    result
}

pub fn routes() -> Router<AppState> {
    Router::new().route("/api/agent-preferences", get(show).put(change))
}

async fn show(State(app): State<AppState>) -> axum::Json<serde_json::Value> {
    axum::Json(json!(read(&app.config.state_dir)))
}

/// The values to change; one left out keeps its saved value, so a client that
/// does not know it cannot reset it. An unknown field is refused, not guessed.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Change {
    #[serde(default, deserialize_with = "sent")]
    question_language: Option<QuestionLanguage>,
    /// `null` goes back to automatic.
    #[serde(default, deserialize_with = "sent")]
    compaction_percent: Option<Option<u64>>,
}

/// Tells a field that is in the body from one left out. `null` is refused
/// unless it is a value of `T`.
fn sent<'de, D: Deserializer<'de>, T: Deserialize<'de>>(
    deserializer: D,
) -> Result<Option<T>, D::Error> {
    T::deserialize(deserializer).map(Some)
}

async fn change(
    State(app): State<AppState>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<serde_json::Value>> {
    let change: Change = body.parse()?;
    if (change.question_language.is_none() && change.compaction_percent.is_none())
        || change
            .compaction_percent
            .flatten()
            .is_some_and(|percent| !offered(percent))
    {
        return Err(ApiError::invalid_input());
    }
    let _writes = app
        .preference_writes
        .0
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    let mut preferences = read(&app.config.state_dir);
    if let Some(language) = change.question_language {
        preferences.question_language = language;
    }
    if let Some(percent) = change.compaction_percent {
        preferences.compaction_percent = percent;
    }
    write(&app.config.state_dir, preferences).map_err(|error| {
        crate::log::error_event("preferences_save_failed", format!("cannot save {FILE}"))
            .code(crate::log::io_code(&error))
            .emit();
        ApiError::new(500, "node_error", "Unable to save the preferences")
    })?;
    // Running agents keep what they started with; requests in flight go on.
    app.nodes
        .broadcast(&json!({ "type": "models", "models": app.public_models() }));
    Ok(axum::Json(json!(preferences)))
}

#[cfg(test)]
mod tests {
    use serde_json::{Value, json};

    use super::*;
    use crate::test_support::{app_with_models, call};

    const PATH: &str = "/api/agent-preferences";

    async fn put(app: &AppState, body: Value) -> (u16, Value) {
        call(app, "PUT", PATH, Some("alice"), None, Some(body)).await
    }

    #[tokio::test]
    async fn the_question_language_is_saved_and_sent_with_the_catalog() {
        let (app, _dir) = app_with_models(json!({}));
        let get = || call(&app, "GET", PATH, Some("alice"), None, None);
        assert_eq!(get().await, (200, both("conversation", None)));
        // The default is not sent, so a catalog is as before the setting.
        assert!(app.public_models().get("questionLanguage").is_none());

        for language in ["zh-Hant", "en"] {
            // What an app that knows the language alone sends.
            let change = json!({ "questionLanguage": language });
            assert_eq!(put(&app, change).await, (200, both(language, None)));
            assert_eq!(get().await, (200, both(language, None)));
            assert_eq!(app.public_models()["questionLanguage"], language);
        }
        for bad in [
            json!({}),
            json!({ "questionLanguage": "fr" }),
            json!({ "questionLanguage": null }),
            json!({ "questionLanguage": "en", "other": 1 }),
        ] {
            assert_eq!(put(&app, bad.clone()).await.0, 400, "{bad}");
        }
        assert_eq!(get().await.1, both("en", None));
        assert_eq!(
            put(&app, json!({ "questionLanguage": "conversation" }))
                .await
                .0,
            200
        );
        assert!(app.public_models().get("questionLanguage").is_none());
    }

    fn both(language: &str, percent: Option<u64>) -> Value {
        json!({ "questionLanguage": language, "compactionPercent": percent })
    }

    #[tokio::test]
    async fn the_compaction_percent_is_saved_alone_and_sent_with_the_catalog() {
        let (app, _dir) = app_with_models(json!({}));
        assert!(app.public_models().get("compactionPercent").is_none());
        assert_eq!(put(&app, json!({ "questionLanguage": "en" })).await.0, 200);

        for percent in (25..=95).step_by(5) {
            let change = json!({ "compactionPercent": percent });
            assert_eq!(put(&app, change).await, (200, both("en", Some(percent))));
            assert_eq!(
                read(&app.config.state_dir).compaction_percent,
                Some(percent)
            );
            let sent = app.public_models();
            assert_eq!(sent["questionLanguage"], "en");
            // Every choice is sent, 80 too: it is not what automatic does on a
            // large window.
            assert_eq!(sent["compactionPercent"], percent);
        }
        // A change of the language keeps the percentage, and both can be sent.
        assert_eq!(
            put(&app, json!({ "questionLanguage": "zh-Hant" })).await,
            (200, both("zh-Hant", Some(95)))
        );
        let chosen = both("en", Some(60));
        assert_eq!(put(&app, chosen.clone()).await, (200, chosen));
        for bad in [
            json!(0),
            json!(20),
            json!(24),
            json!(26),
            json!(51),
            json!(82),
            json!(96),
            json!(100),
            json!(-80),
            json!(80.5),
            json!("80"),
            json!("auto"),
        ] {
            let change = json!({ "compactionPercent": bad });
            assert_eq!(put(&app, change.clone()).await.0, 400, "{change}");
        }
        assert_eq!(read(&app.config.state_dir), read_as("en", Some(60)));

        // Back to automatic, which a node learns from the field's absence.
        assert_eq!(
            put(&app, json!({ "compactionPercent": null })).await,
            (200, both("en", None))
        );
        assert_eq!(read(&app.config.state_dir), read_as("en", None));
        assert!(app.public_models().get("compactionPercent").is_none());
    }

    fn read_as(language: &str, percent: Option<u64>) -> Preferences {
        Preferences {
            question_language: serde_json::from_value(json!(language)).unwrap(),
            compaction_percent: percent,
        }
    }

    #[tokio::test]
    async fn an_identity_is_required_and_a_bad_file_means_the_default() {
        let (app, _dir) = app_with_models(json!({}));
        let (code, _) = call(&app, "PUT", PATH, None, None, Some(json!({}))).await;
        assert_eq!(code, 401);
        let file = app.config.state_dir.join(FILE);
        for text in [
            "",
            "{",
            "[]",
            r#"{"questionLanguage":"fr"}"#,
            r#"{"compactionPercent":42}"#,
            r#"{"compactionPercent":20}"#,
            r#"{"compactionPercent":null}"#,
            r#"{"compactionPercent":"70"}"#,
        ] {
            fs::write(&file, text).unwrap();
            assert_eq!(
                read(&app.config.state_dir),
                Preferences::default(),
                "{text}"
            );
        }
        // A file saved before the percentage, and one bad value beside a good
        // one.
        for (text, expected) in [
            (r#"{"questionLanguage":"en"}"#, read_as("en", None)),
            (
                r#"{"questionLanguage":"en","compactionPercent":99}"#,
                read_as("en", None),
            ),
            (
                r#"{"questionLanguage":"fr","compactionPercent":65}"#,
                read_as("conversation", Some(65)),
            ),
        ] {
            fs::write(&file, text).unwrap();
            assert_eq!(read(&app.config.state_dir), expected, "{text}");
        }
    }
}
