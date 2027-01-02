//! What is asked of agents on every node and device (`GET|PUT
//! /api/agent-preferences`): the language they write to a user in, each
//! user's own (the table `reply_languages`), and how full the context window
//! gets before a conversation is compacted, for all users
//! (`<stateDir>/agent-preferences.json`). Both reach nodes with the model
//! catalog, so an agent reads them when it starts; a pot hears the language
//! before each round (`pots/ops.rs`).

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::sync::{Mutex, PoisonError};

use axum::extract::State;
use axum::routing::get;
use axum::{Extension, Router};
use indexmap::IndexMap;
use pirc_protocol::{
    COMPACTION_PERCENT_MAX, COMPACTION_PERCENT_MIN, COMPACTION_PERCENT_STEP, ReplyLanguage,
};
use rusqlite::{Connection, OptionalExtension, params};
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::{Map, Value, json};

use crate::app::{AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};

const FILE: &str = "agent-preferences.json";

/// The language a user chose for what agents write to them.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum Choice {
    /// The one their app is shown in.
    #[default]
    #[serde(rename = "app")]
    App,
    #[serde(rename = "zh-Hant")]
    TraditionalChinese,
    #[serde(rename = "en")]
    English,
}
crate::pots::store::text_enum!(Choice {
    App = "app",
    TraditionalChinese = "zh-Hant",
    English = "en",
});

/// A language the app can be shown in.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum AppLanguage {
    #[serde(rename = "zh-Hant")]
    TraditionalChinese,
    #[serde(rename = "en")]
    English,
}
crate::pots::store::text_enum!(AppLanguage {
    TraditionalChinese = "zh-Hant",
    English = "en",
});

impl Choice {
    /// What was saved while the setting was for questions only. To match the
    /// conversation was its default, and is that of a user without a choice.
    fn of_questions(language: ReplyLanguage) -> Self {
        match language {
            ReplyLanguage::Conversation => Self::App,
            ReplyLanguage::TraditionalChinese => Self::TraditionalChinese,
            ReplyLanguage::English => Self::English,
        }
    }

    /// The language agents are told, for a user whose app is shown in `app`.
    fn spoken(self, app: Option<AppLanguage>) -> ReplyLanguage {
        match (self, app) {
            (Self::TraditionalChinese, _) | (Self::App, Some(AppLanguage::TraditionalChinese)) => {
                ReplyLanguage::TraditionalChinese
            }
            (Self::English, _) | (Self::App, Some(AppLanguage::English)) => ReplyLanguage::English,
            (Self::App, None) => ReplyLanguage::Conversation,
        }
    }
}

/// What `user` chose and the language of their app. `questions` is what the
/// file has from before a choice of their own.
fn language_of(
    conn: &Connection,
    questions: ReplyLanguage,
    user: &str,
) -> rusqlite::Result<(Choice, Option<AppLanguage>)> {
    let saved: Option<(Option<Choice>, Option<AppLanguage>)> = conn
        .query_row(
            "SELECT choice,app_language FROM reply_languages WHERE owner_user=?1",
            [user],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    let (choice, app) = saved.unwrap_or_default();
    Ok((
        choice.unwrap_or_else(|| Choice::of_questions(questions)),
        app,
    ))
}

/// The language agents write to `user` in.
pub fn reply_language(
    conn: &Connection,
    state_dir: &Path,
    user: &str,
) -> rusqlite::Result<ReplyLanguage> {
    let (choice, app) = language_of(conn, read(state_dir).question_language, user)?;
    Ok(choice.spoken(app))
}

/// The file.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Preferences {
    /// From before the setting was each user's own: read, and not changed.
    pub question_language: ReplyLanguage,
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
        match ReplyLanguage::deserialize(value) {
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

/// The answer of both routes.
fn answer(conn: &Connection, preferences: Preferences, user: &str) -> ApiResult<axum::Json<Value>> {
    let (choice, app_language) = language_of(conn, preferences.question_language, user)?;
    // An app from before the choice was for all that agents write has no name
    // for "as the app": it shows that as the language of the conversation.
    let questions = match choice {
        Choice::App => ReplyLanguage::Conversation,
        other => other.spoken(None),
    };
    Ok(axum::Json(json!({
        "questionLanguage": questions,
        "compactionPercent": preferences.compaction_percent,
        "replyLanguage": choice,
        "appLanguage": app_language,
    })))
}

async fn show(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<axum::Json<Value>> {
    let preferences = read(&app.config.state_dir);
    answer(&app.db.lock(), preferences, &identity.user)
}

/// The languages nodes are told with the catalog, each user's own; and the one
/// they all have, for a node that knows only one.
pub fn languages(
    app: &crate::app::App,
) -> (IndexMap<String, ReplyLanguage>, Option<ReplyLanguage>) {
    let questions = read(&app.config.state_dir).question_language;
    let conn = app.db.lock();
    let mut users: Vec<&String> = app.config.auth.allowed_users.iter().collect();
    users.sort();
    let spoken: Vec<(&String, ReplyLanguage)> = users
        .into_iter()
        .map(|user| {
            // A catalog without a language is better than none.
            let (choice, app) = language_of(&conn, questions, user).unwrap_or_default();
            (user, choice.spoken(app))
        })
        .collect();
    let common = spoken
        .first()
        .map(|(_, language)| *language)
        .filter(|first| spoken.iter().all(|(_, language)| language == first))
        .filter(|language| *language != ReplyLanguage::Conversation);
    let chosen = spoken
        .into_iter()
        .filter(|(_, language)| *language != ReplyLanguage::Conversation)
        .map(|(user, language)| (user.clone(), language))
        .collect();
    (chosen, common)
}

/// The values to change; one left out keeps its saved value, so a client that
/// does not know it cannot reset it. An unknown field is refused, not guessed.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Change {
    /// From an app that knows only the language of questions.
    #[serde(default, deserialize_with = "sent")]
    question_language: Option<ReplyLanguage>,
    #[serde(default, deserialize_with = "sent")]
    reply_language: Option<Choice>,
    /// The language the user's app is shown in now.
    #[serde(default, deserialize_with = "sent")]
    app_language: Option<AppLanguage>,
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
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let change: Change = body.parse()?;
    let choice = change
        .reply_language
        .or(change.question_language.map(Choice::of_questions));
    if (choice.is_none() && change.app_language.is_none() && change.compaction_percent.is_none())
        || (change.reply_language.is_some() && change.question_language.is_some())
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
    if let Some(percent) = change.compaction_percent {
        preferences.compaction_percent = percent;
        write(&app.config.state_dir, preferences).map_err(|error| {
            crate::log::error_event("preferences_save_failed", format!("cannot save {FILE}"))
                .code(crate::log::io_code(&error))
                .emit();
            ApiError::new(500, "node_error", "Unable to save the preferences")
        })?;
    }
    if choice.is_some() || change.app_language.is_some() {
        app.db.lock().execute(
            "INSERT INTO reply_languages(owner_user,choice,app_language) VALUES(?1,?2,?3)
             ON CONFLICT(owner_user) DO UPDATE SET choice=COALESCE(?2,choice),
               app_language=COALESCE(?3,app_language)",
            params![identity.user, choice, change.app_language],
        )?;
    }
    // Running agents keep what they started with; requests in flight go on.
    app.nodes
        .broadcast(&json!({ "type": "models", "models": app.public_models() }));
    answer(&app.db.lock(), preferences, &identity.user)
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

    /// The user's answer: what they chose, and the language of their app.
    fn says(choice: &str, app: Option<&str>, percent: Option<u64>) -> Value {
        let questions = if choice == "app" {
            "conversation"
        } else {
            choice
        };
        json!({ "questionLanguage": questions, "compactionPercent": percent,
            "replyLanguage": choice, "appLanguage": app })
    }

    async fn of(app: &AppState, user: &str) -> Value {
        let (status, body) = call(app, "GET", PATH, Some(user), None, None).await;
        assert_eq!(status, 200);
        body
    }

    /// What a pot of `alice` and the nodes are told.
    fn told(app: &AppState) -> (Value, Value) {
        let models = app.public_models();
        let spoken = reply_language(&app.db.lock(), &app.config.state_dir, "alice").unwrap();
        (json!(spoken), models["replyLanguages"].clone())
    }

    #[tokio::test]
    async fn replies_follow_the_app_until_the_user_chooses() {
        let (app, _dir) = app_with_models(json!({}));
        assert_eq!(of(&app, "alice").await, says("app", None, None));
        // Until the app says its language, that of the conversation.
        assert_eq!(told(&app), (json!("conversation"), Value::Null));
        for language in ["en", "zh-Hant"] {
            let shown = put(&app, json!({ "appLanguage": language })).await;
            assert_eq!(shown, (200, says("app", Some(language), None)));
            assert_eq!(told(&app), (json!(language), json!({ "alice": language })));
        }
        // A choice counts whatever the app is shown in, and is the user's own.
        let chosen = put(&app, json!({ "replyLanguage": "en" })).await;
        assert_eq!(chosen, (200, says("en", Some("zh-Hant"), None)));
        assert_eq!(told(&app), (json!("en"), json!({ "alice": "en" })));
        assert_eq!(put(&app, json!({ "appLanguage": "zh-Hant" })).await.0, 200);
        assert_eq!(of(&app, "alice").await, says("en", Some("zh-Hant"), None));
        assert_eq!(of(&app, "bob").await, says("app", None, None));
        let back = put(&app, json!({ "replyLanguage": "app" })).await;
        assert_eq!(back, (200, says("app", Some("zh-Hant"), None)));
        assert_eq!(told(&app).0, "zh-Hant");
        for bad in [
            json!({}),
            json!({ "replyLanguage": "fr" }),
            json!({ "replyLanguage": "conversation" }),
            json!({ "replyLanguage": null }),
            json!({ "appLanguage": "app" }),
            json!({ "appLanguage": null }),
            json!({ "replyLanguage": "en", "questionLanguage": "en" }),
            json!({ "replyLanguage": "en", "other": 1 }),
        ] {
            assert_eq!(put(&app, bad.clone()).await.0, 400, "{bad}");
        }
        assert_eq!(of(&app, "alice").await, back.1);
    }

    /// The setting was for questions only, one for all users: what was saved
    /// stays each user's choice until they make one, and an app from then
    /// still reads and changes it.
    #[tokio::test]
    async fn the_language_saved_for_questions_is_carried_over() {
        let (app, _dir) = app_with_models(json!({}));
        let file = app.config.state_dir.join(FILE);
        for (saved, choice) in [
            ("zh-Hant", "zh-Hant"),
            ("en", "en"),
            ("conversation", "app"),
        ] {
            fs::write(&file, json!({ "questionLanguage": saved }).to_string()).unwrap();
            assert_eq!(of(&app, "alice").await, says(choice, None, None));
        }
        fs::write(&file, r#"{"questionLanguage":"zh-Hant"}"#).unwrap();
        assert_eq!(told(&app).0, "zh-Hant");
        // The language of the app changes nothing about a choice.
        let shown = put(&app, json!({ "appLanguage": "en" })).await;
        assert_eq!(shown, (200, says("zh-Hant", Some("en"), None)));
        // An app from then: it matches the conversation, which is now the app.
        let matched = put(&app, json!({ "questionLanguage": "conversation" })).await;
        assert_eq!(matched, (200, says("app", Some("en"), None)));
        assert_eq!(told(&app).0, "en");
        let chosen = put(&app, json!({ "questionLanguage": "zh-Hant" })).await;
        assert_eq!(chosen, (200, says("zh-Hant", Some("en"), None)));
        // Bob made no choice of their own.
        assert_eq!(of(&app, "bob").await, says("zh-Hant", None, None));
    }

    /// A node from before the languages of each user is told the one that all
    /// have, if there is one.
    #[tokio::test]
    async fn an_older_node_is_told_a_language_all_users_have() {
        let (app, _dir) = app_with_models(json!({}));
        let users = app.config.auth.allowed_users.clone();
        assert!(users.len() > 1, "the test needs several users");
        let set = async |user: &str| {
            let change = json!({ "replyLanguage": "en" });
            call(&app, "PUT", PATH, Some(user), None, Some(change))
                .await
                .0
        };
        let mut last = Value::Null;
        for user in &users {
            assert!(last.is_null(), "one without the language is left");
            assert_eq!(set(user).await, 200);
            last = app.public_models()["questionLanguage"].clone();
        }
        assert_eq!(last, "en");
    }

    #[tokio::test]
    async fn the_compaction_percent_is_saved_alone_and_sent_with_the_catalog() {
        let (app, _dir) = app_with_models(json!({}));
        assert!(app.public_models().get("compactionPercent").is_none());
        assert_eq!(put(&app, json!({ "questionLanguage": "en" })).await.0, 200);

        for percent in (25..=95).step_by(5) {
            let change = json!({ "compactionPercent": percent });
            assert_eq!(
                put(&app, change).await,
                (200, says("en", None, Some(percent)))
            );
            assert_eq!(
                read(&app.config.state_dir).compaction_percent,
                Some(percent)
            );
            let sent = app.public_models();
            assert_eq!(sent["replyLanguages"], json!({ "alice": "en" }));
            // Every choice is sent, 80 too: it is not what automatic does on a
            // large window.
            assert_eq!(sent["compactionPercent"], percent);
        }
        // A change of the language keeps the percentage, and both can be sent.
        assert_eq!(
            put(&app, json!({ "questionLanguage": "zh-Hant" })).await,
            (200, says("zh-Hant", None, Some(95)))
        );
        let chosen = json!({ "replyLanguage": "en", "compactionPercent": 60 });
        assert_eq!(put(&app, chosen).await, (200, says("en", None, Some(60))));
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
        assert_eq!(
            read(&app.config.state_dir),
            read_as("conversation", Some(60))
        );

        // Back to automatic, which a node learns from the field's absence.
        assert_eq!(
            put(&app, json!({ "compactionPercent": null })).await,
            (200, says("en", None, None))
        );
        assert_eq!(read(&app.config.state_dir), read_as("conversation", None));
        assert!(app.public_models().get("compactionPercent").is_none());
    }

    fn read_as(language: &str, percent: Option<u64>) -> Preferences {
        Preferences {
            question_language: ReplyLanguage::named(language).unwrap(),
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
