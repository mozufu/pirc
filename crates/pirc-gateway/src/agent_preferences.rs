//! What the owner asks of agents on every node and device: the language they
//! ask questions in (`GET|PUT /api/agent-preferences`). It is kept in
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
use pirc_protocol::QuestionLanguage;
use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::app::{AppState, ReqBody};
use crate::error::{ApiError, ApiResult};

const FILE: &str = "agent-preferences.json";

/// The file, and the body of both routes.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Preferences {
    pub question_language: QuestionLanguage,
}

/// Serializes changes, so the last one saved is the last one nodes are told.
#[derive(Default)]
pub struct Writes(Mutex<()>);

/// The saved preferences: the defaults when nothing was saved, or when the
/// file is not one this version reads.
pub fn read(state_dir: &Path) -> Preferences {
    let Ok(bytes) = fs::read(state_dir.join(FILE)) else {
        return Preferences::default();
    };
    serde_json::from_slice(&bytes).unwrap_or_else(|error| {
        crate::log::warn(&format!("{FILE} is not readable, using defaults: {error}"));
        Preferences::default()
    })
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

/// The whole document, so a field a client does not know is not guessed.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Change {
    question_language: QuestionLanguage,
}

async fn change(
    State(app): State<AppState>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<serde_json::Value>> {
    let change: Change = body.parse()?;
    let preferences = Preferences {
        question_language: change.question_language,
    };
    let _writes = app
        .preference_writes
        .0
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    write(&app.config.state_dir, preferences).map_err(|error| {
        crate::log::error(&format!("cannot save {FILE}: {error}"));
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
        assert_eq!(
            get().await,
            (200, json!({ "questionLanguage": "conversation" }))
        );
        // The default is not sent, so a catalog is as before the setting.
        assert!(app.public_models().get("questionLanguage").is_none());

        for language in ["zh-Hant", "en"] {
            let saved = json!({ "questionLanguage": language });
            assert_eq!(put(&app, saved.clone()).await, (200, saved.clone()));
            assert_eq!(get().await, (200, saved));
            assert_eq!(app.public_models()["questionLanguage"], language);
        }
        for bad in [
            json!({}),
            json!({ "questionLanguage": "fr" }),
            json!({ "questionLanguage": "en", "other": 1 }),
        ] {
            assert_eq!(put(&app, bad.clone()).await.0, 400, "{bad}");
        }
        assert_eq!(get().await.1, json!({ "questionLanguage": "en" }));
        assert_eq!(
            put(&app, json!({ "questionLanguage": "conversation" }))
                .await
                .0,
            200
        );
        assert!(app.public_models().get("questionLanguage").is_none());
    }

    #[tokio::test]
    async fn an_identity_is_required_and_a_bad_file_means_the_default() {
        let (app, _dir) = app_with_models(json!({}));
        let (code, _) = call(&app, "PUT", PATH, None, None, Some(json!({}))).await;
        assert_eq!(code, 401);
        let file = app.config.state_dir.join(FILE);
        for text in ["", "{", r#"{"questionLanguage":"fr"}"#] {
            fs::write(&file, text).unwrap();
            assert_eq!(
                read(&app.config.state_dir),
                Preferences::default(),
                "{text}"
            );
        }
    }
}
