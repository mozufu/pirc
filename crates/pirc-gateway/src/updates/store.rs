//! The update settings and what the checks found (`updates/schema.sql`).

use rusqlite::{Connection, OptionalExtension, params};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::error::{ApiError, ApiResult};

/// The Gateway-wide settings of update checks.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Settings {
    /// Check for updates every 12 hours.
    pub check_for_updates: bool,
    /// Also offer pre-releases (P52).
    pub also_offer_prereleases: bool,
    pub revision: i64,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SettingsPatch {
    pub revision: i64,
    #[serde(default)]
    pub check_for_updates: Option<bool>,
    #[serde(default)]
    pub also_offer_prereleases: Option<bool>,
}

pub fn settings(conn: &Connection) -> ApiResult<Settings> {
    conn.execute(
        "INSERT OR IGNORE INTO update_settings(singleton) VALUES(1)",
        [],
    )?;
    Ok(conn.query_row(
        "SELECT check_enabled, allow_prereleases, revision FROM update_settings WHERE singleton=1",
        [],
        |row| {
            Ok(Settings {
                check_for_updates: row.get(0)?,
                also_offer_prereleases: row.get(1)?,
                revision: row.get(2)?,
            })
        },
    )?)
}

pub fn update_settings(conn: &Connection, patch: &SettingsPatch) -> ApiResult<Settings> {
    let tx = conn.unchecked_transaction()?;
    let current = settings(&tx)?;
    if patch.revision != current.revision {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            "The update settings changed; read them again",
        ));
    }
    tx.execute(
        "UPDATE update_settings SET check_enabled=?1, allow_prereleases=?2, revision=revision+1
         WHERE singleton=1",
        params![
            patch.check_for_updates.unwrap_or(current.check_for_updates),
            patch
                .also_offer_prereleases
                .unwrap_or(current.also_offer_prereleases),
        ],
    )?;
    let updated = settings(&tx)?;
    tx.commit()?;
    Ok(updated)
}

/// The facts kept for one release: newer than this Gateway, or its own (P71).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct KeptRelease {
    pub tag: String,
    /// The release's `pirc-release.json`, as fetched (it parsed strictly).
    pub file: Value,
    pub github: KeptGithub,
}

/// What the GitHub Releases API reported for the release.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KeptGithub {
    pub immutable: bool,
    pub prerelease: bool,
    /// GitHub's `published_at`, never the index's claim.
    pub published_at: String,
}

/// The stored state of the checks.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Checked {
    /// The accepted index, with every advisory seen earlier.
    pub index: Option<Value>,
    pub releases: Vec<KeptRelease>,
    /// The tags the last good check looked up.
    pub looked_up: Vec<String>,
    pub last_attempt_at: Option<i64>,
    pub last_good_at: Option<i64>,
    pub last_result: Option<String>,
}

pub fn checked(conn: &Connection) -> ApiResult<Checked> {
    let row = conn
        .query_row(
            "SELECT index_json, releases_json, looked_up_json, last_attempt_at, last_good_at,
               last_result
             FROM update_check WHERE singleton=1",
            [],
            |row| {
                let index: Option<String> = row.get(0)?;
                let releases: String = row.get(1)?;
                let looked_up: String = row.get(2)?;
                Ok(Checked {
                    // Stored by this Gateway; text it cannot read again counts
                    // as none.
                    index: index.and_then(|text| serde_json::from_str(&text).ok()),
                    releases: serde_json::from_str(&releases).unwrap_or_default(),
                    looked_up: serde_json::from_str(&looked_up).unwrap_or_default(),
                    last_attempt_at: row.get(3)?,
                    last_good_at: row.get(4)?,
                    last_result: row.get(5)?,
                })
            },
        )
        .optional()?;
    Ok(row.unwrap_or_default())
}

/// A check that fetched and accepted new data.
pub fn record_good(
    conn: &Connection,
    index: &Value,
    releases: &[KeptRelease],
    looked_up: &[String],
    now: i64,
) -> ApiResult<()> {
    let releases = serde_json::to_string(releases).map_err(|_| ApiError::internal())?;
    let looked_up = serde_json::to_string(looked_up).map_err(|_| ApiError::internal())?;
    conn.execute(
        "INSERT INTO update_check(singleton, index_json, releases_json, looked_up_json,
           last_attempt_at, last_good_at, last_result)
         VALUES(1, ?1, ?2, ?3, ?4, ?4, 'ok')
         ON CONFLICT(singleton) DO UPDATE SET index_json=excluded.index_json,
           releases_json=excluded.releases_json, looked_up_json=excluded.looked_up_json,
           last_attempt_at=excluded.last_attempt_at, last_good_at=excluded.last_good_at,
           last_result=excluded.last_result",
        params![index.to_string(), releases, looked_up, now],
    )?;
    Ok(())
}

/// A check whose result could not be used: the data kept stays as it was.
pub fn record_failed(conn: &Connection, result: &str, now: i64) -> ApiResult<()> {
    conn.execute(
        "INSERT INTO update_check(singleton, last_attempt_at, last_result) VALUES(1, ?1, ?2)
         ON CONFLICT(singleton) DO UPDATE SET last_attempt_at=excluded.last_attempt_at,
           last_result=excluded.last_result",
        params![now, result],
    )?;
    Ok(())
}
