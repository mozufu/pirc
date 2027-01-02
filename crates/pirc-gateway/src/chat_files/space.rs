//! How much the files of Chat may take together (P91): 5 GB for each user
//! until they choose otherwise (`PUT /api/chat-files` `{maxBytes}`).
//!
//! Every file counts from its announcement until its content is removed, those
//! of conversations in the trash too. At [`LEVELS`] the user gets one
//! notification each, again only after the files took less than that. Nothing
//! is removed to make room.
//!
//! Kept in `<stateDir>/chat-files.json`.

use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::io::Write as _;
use std::os::unix::fs::OpenOptionsExt as _;
use std::path::Path;
use std::sync::{Mutex, MutexGuard, PoisonError};

use axum::extract::{Extension, State};
use rusqlite::{Connection, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::app::{App, AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::push::text::{self, PushText};
use crate::push::{Category, PushMessage};

const FILE: &str = "chat-files.json";
const GIB: u64 = 1024 * 1024 * 1024;
const DEFAULT_BYTES: u64 = 5 * GIB;
/// What can be chosen.
pub const MIN_BYTES: u64 = GIB;
pub const MAX_BYTES: u64 = 1024 * GIB;
/// The parts of the space, in percent, that are told about when they are used.
const LEVELS: [u64; 2] = [95, 80];

/// What is saved of one user.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct Saved {
    /// Absent: [`DEFAULT_BYTES`].
    #[serde(skip_serializing_if = "Option::is_none")]
    max_bytes: Option<u64>,
    /// The highest level that was told about and is still reached.
    told: u64,
}

type Users = BTreeMap<String, Saved>;

/// Read from the file when it is first needed. The database may be locked
/// while this is taken, never the other way round.
#[derive(Default)]
pub struct Spaces(Mutex<Option<Users>>);

fn read(state_dir: &Path) -> Users {
    let Ok(bytes) = fs::read(state_dir.join(FILE)) else {
        return Users::new();
    };
    serde_json::from_slice(&bytes).unwrap_or_else(|error| {
        crate::log::warn(&format!("{FILE} is not readable, using defaults: {error}"));
        Users::new()
    })
}

/// Save through a fresh 0600 temporary file and a rename.
fn write(state_dir: &Path, users: &Users) -> std::io::Result<()> {
    let temporary = state_dir.join(format!("{FILE}.tmp"));
    let _ = fs::remove_file(&temporary);
    let result = (|| {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&temporary)?;
        file.write_all(&serde_json::to_vec(users)?)?;
        file.sync_all()?;
        fs::rename(&temporary, state_dir.join(FILE))
    })();
    let _ = fs::remove_file(&temporary);
    result
}

impl Spaces {
    fn users(&self, app: &App) -> MutexGuard<'_, Option<Users>> {
        let mut users = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        if users.is_none() {
            *users = Some(read(&app.config.state_dir));
        }
        users
    }

    fn of(&self, app: &App, owner: &str) -> Saved {
        self.users(app)
            .as_ref()
            .and_then(|users| users.get(owner))
            .copied()
            .unwrap_or_default()
    }

    /// Change what is saved of `owner`; what could not be saved is not changed.
    fn save(&self, app: &App, owner: &str, change: impl FnOnce(&mut Saved)) -> std::io::Result<()> {
        let mut users = self.users(app);
        let mut next = users.clone().unwrap_or_default();
        let saved = next.entry(owner.to_owned()).or_default();
        let before = *saved;
        change(saved);
        if *saved != before {
            write(&app.config.state_dir, &next)?;
            *users = Some(next);
        }
        Ok(())
    }

    fn max_bytes(&self, app: &App, owner: &str) -> u64 {
        self.of(app, owner).max_bytes.unwrap_or(DEFAULT_BYTES)
    }

    /// 507 `files_full` when `bytes` more are too much.
    pub fn require(&self, app: &App, conn: &Connection, owner: &str, bytes: u64) -> ApiResult<()> {
        let saved = self.of(app, owner);
        let max = saved.max_bytes.unwrap_or(DEFAULT_BYTES);
        let used = used(conn, owner)?;
        // Files also go with their conversation: the next time is told again.
        let now = level(used, max);
        if now < saved.told {
            let _ = self.save(app, owner, |saved| saved.told = now);
        }
        if used.saturating_add(bytes) > max {
            return Err(ApiError::new(
                507,
                "files_full",
                "The space for files in Chat is used up. Delete files in Settings, or allow more \
                 space there",
            )
            .with_details(json!({ "usedBytes": used, "maxBytes": max })));
        }
        Ok(())
    }
}

/// What the files of `owner` take.
fn used(conn: &Connection, owner: &str) -> rusqlite::Result<u64> {
    conn.query_row(
        "SELECT COALESCE(sum(byte_size),0) FROM chat_files
         WHERE owner_user=?1 AND state!='deleted'",
        [owner],
        |r| r.get(0),
    )
}

fn level(used: u64, max: u64) -> u64 {
    LEVELS
        .into_iter()
        .find(|level| u128::from(used) * 100 >= u128::from(max) * u128::from(*level))
        .unwrap_or(0)
}

/// After the files of `owner` became more or fewer, or may take another size:
/// the level they are at, and whether it is a new one.
pub(super) fn reached(app: &App, owner: &str) -> ApiResult<(u64, bool)> {
    let used = used(&app.db.lock(), owner)?;
    let saved = app.file_space.of(app, owner);
    let now = level(used, saved.max_bytes.unwrap_or(DEFAULT_BYTES));
    if now != saved.told
        && let Err(error) = app.file_space.save(app, owner, |saved| saved.told = now)
    {
        crate::log::error_event("chat_files_failed", format!("cannot save {FILE}"))
            .code(crate::log::io_code(&error))
            .emit();
        // Not said again and again when it cannot be remembered.
        return Ok((now, false));
    }
    Ok((now, now > saved.told))
}

/// Tell the user when a file brought them to another level.
pub fn tell(app: &App, owner: &str) {
    app.threads_changed(owner);
    if let Ok((level, true)) = reached(app, owner) {
        crate::push::notify(app, owner, nearly(level));
    }
}

/// After files were deleted or the space was changed: the user sees it.
pub fn settle(app: &App, owner: &str) {
    let _ = reached(app, owner);
    app.threads_changed(owner);
}

pub(super) fn nearly(level: u64) -> PushMessage {
    let percent = format!("{level}%");
    PushMessage {
        title: format!("{percent} of the space for files is used"),
        body: text::FILES_NEARLY_BODY.to_owned(),
        tag: "chat-files".to_owned(),
        target: json!({ "files": true }),
        category: Some(Category::NeedsYou),
        interaction: None,
        text: Some(PushText::new(text::FILES_NEARLY, &[("percent", &percent)])),
    }
}

/// `{usedBytes, maxBytes, trashBytes, level}`: `trashBytes` are those of
/// conversations in the trash, which no list shows; `level` is 0, 80 or 95.
fn state(app: &App, owner: &str) -> ApiResult<Value> {
    let conn = app.db.lock();
    let used = used(&conn, owner)?;
    let trash: i64 = conn.query_row(
        &format!(
            "SELECT COALESCE(sum(byte_size),0) FROM chat_files JOIN threads
               ON threads.id=chat_files.thread_id
             WHERE chat_files.owner_user=?1 AND chat_files.state!='deleted' AND NOT ({})",
            crate::pots::threads::LIVE
        ),
        params![owner],
        |r| r.get(0),
    )?;
    let max = app.file_space.max_bytes(app, owner);
    Ok(json!({
        "usedBytes": used,
        "maxBytes": max,
        "trashBytes": trash,
        "level": level(used, max),
    }))
}

/// `GET /api/chat-files/space`.
pub async fn show(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<axum::Json<Value>> {
    Ok(axum::Json(state(&app, &identity.user)?))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Change {
    max_bytes: u64,
}

/// `PUT /api/chat-files` `{maxBytes}`. Less than what is used is taken: then
/// nothing new fits until files are deleted.
pub async fn change(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let Change { max_bytes } = body.parse()?;
    if !(MIN_BYTES..=MAX_BYTES).contains(&max_bytes) {
        return Err(ApiError::invalid_input());
    }
    app.file_space
        .save(&app, &identity.user, |saved| {
            saved.max_bytes = Some(max_bytes);
        })
        .map_err(|error| {
            crate::log::error_event("preferences_save_failed", format!("cannot save {FILE}"))
                .code(crate::log::io_code(&error))
                .emit();
            ApiError::new(500, "node_error", "Unable to save the preferences")
        })?;
    settle(&app, &identity.user);
    Ok(axum::Json(state(&app, &identity.user)?))
}
