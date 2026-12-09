//! Reading release information from GitHub (P22): the release index on
//! `main`, the Releases API answer for each newer version and that version's
//! `pirc-release.json`. Plain GETs with a fixed user agent; nothing about
//! this installation is sent.

use std::time::Duration;

use pirc_release_info::{Timestamp, Version, parse_index, parse_release_file};
use serde_json::{Map, Value};
use sha2::{Digest, Sha256};

use super::store::{KeptGithub, KeptRelease};

const REPOSITORY: &str = "mozufu/pirc";
const INDEX_URL: &str = "https://raw.githubusercontent.com/mozufu/pirc/main/release/index.json";
const API_BASE: &str = "https://api.github.com";
const WEB_BASE: &str = "https://github.com";
/// Hosts a GitHub answer may redirect to: release downloads move to an
/// asset host.
const REDIRECT_HOSTS: [&str; 5] = [
    "github.com",
    "api.github.com",
    "raw.githubusercontent.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
];
const USER_AGENT: &str = "pirc-update-check";
const TIMEOUT: Duration = Duration::from_secs(30);
const MAX_REDIRECTS: usize = 3;
const INDEX_MAX_BYTES: usize = 1024 * 1024;
const API_MAX_BYTES: usize = 1024 * 1024;
const RELEASE_FILE_MAX_BYTES: usize = 256 * 1024;
/// At most this many newer versions are looked up per check, newest first,
/// so one check stays well inside GitHub's unauthenticated limits.
pub const MAX_RELEASES: usize = 10;

/// Why a check could not use what it fetched. Upstream bodies are never kept
/// or shown.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Failure {
    /// No answer, a timeout or a redirect that was not followed.
    Unreachable,
    /// An answer other than 2xx (404 for a release is not a failure).
    HttpStatus,
    TooLarge,
    InvalidIndex,
    /// The Releases API answered with something that is not a release.
    InvalidRelease,
    /// The index is older than the one kept (index rollback).
    OlderIndex,
    /// The index is dated more than a day ahead of this Gateway's clock.
    FutureIndex,
}

impl Failure {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Unreachable => "unreachable",
            Self::HttpStatus => "http_error",
            Self::TooLarge => "too_large",
            Self::InvalidIndex => "invalid_index",
            Self::InvalidRelease => "invalid_release",
            Self::OlderIndex => "older_index",
            Self::FutureIndex => "future_index",
        }
    }
}

pub struct Github {
    client: reqwest::Client,
    /// `PIRC_UPDATES_GITHUB_BASE`: a local stand-in for every GitHub host.
    base: Option<String>,
}

impl Github {
    pub fn new(base: Option<String>) -> Self {
        // ring, not aws-lc (as pirc-providers).
        let _ = rustls::crypto::ring::default_provider().install_default();
        let stand_in = base.clone();
        let policy = reqwest::redirect::Policy::custom(move |attempt| {
            if attempt.previous().len() >= MAX_REDIRECTS {
                return attempt.stop();
            }
            let url = attempt.url();
            let allowed = match &stand_in {
                Some(base) => url.as_str().starts_with(&format!("{base}/")),
                None => {
                    url.scheme() == "https"
                        && url.port().is_none()
                        && url.username().is_empty()
                        && url
                            .host_str()
                            .is_some_and(|host| REDIRECT_HOSTS.contains(&host))
                }
            };
            if allowed {
                attempt.follow()
            } else {
                attempt.stop()
            }
        });
        // The gateway's outbound proxy rule (`pirc_providers::proxy`); the
        // redirect policy above still limits where a redirect may lead.
        let client = pirc_providers::proxy::apply(reqwest::Client::builder())
            .expect("the proxy variables were checked at startup")
            .redirect(policy)
            // A redirect target learns nothing about where it came from.
            .referer(false)
            .build()
            .expect("the HTTP client builds with the ring provider installed");
        Self { client, base }
    }

    fn index_url(&self) -> String {
        match &self.base {
            Some(base) => format!("{base}/raw/{REPOSITORY}/main/release/index.json"),
            None => INDEX_URL.to_owned(),
        }
    }

    fn release_url(&self, tag: &str) -> String {
        let api = self
            .base
            .as_ref()
            .map_or_else(|| API_BASE.to_owned(), |base| format!("{base}/api"));
        format!("{api}/repos/{REPOSITORY}/releases/tags/{tag}")
    }

    fn release_file_url(&self, tag: &str) -> String {
        let web = self.base.as_deref().unwrap_or(WEB_BASE);
        format!("{web}/{REPOSITORY}/releases/download/{tag}/pirc-release.json")
    }

    /// The body of a 2xx answer; `None` for 404.
    async fn get(&self, url: &str, accept: &str, limit: usize) -> Result<Option<Vec<u8>>, Failure> {
        let mut response = self
            .client
            .get(url)
            .header("accept", accept)
            .header("user-agent", USER_AGENT)
            .header("x-github-api-version", "2022-11-28")
            .timeout(TIMEOUT)
            .send()
            .await
            .map_err(|_| Failure::Unreachable)?;
        let status = response.status().as_u16();
        if status == 404 {
            return Ok(None);
        }
        if (300..400).contains(&status) {
            return Err(Failure::Unreachable);
        }
        if !(200..300).contains(&status) {
            return Err(Failure::HttpStatus);
        }
        if response
            .content_length()
            .is_some_and(|length| length > limit as u64)
        {
            return Err(Failure::TooLarge);
        }
        let mut body = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(|_| Failure::Unreachable)? {
            if body.len() + chunk.len() > limit {
                return Err(Failure::TooLarge);
            }
            body.extend_from_slice(&chunk);
        }
        Ok(Some(body))
    }

    /// The release index as JSON; it must parse.
    pub async fn index(&self) -> Result<Value, Failure> {
        let body = self
            .get(&self.index_url(), "application/json", INDEX_MAX_BYTES)
            .await?
            .ok_or(Failure::HttpStatus)?;
        let text = std::str::from_utf8(&body).map_err(|_| Failure::InvalidIndex)?;
        parse_index(text).map_err(|_| Failure::InvalidIndex)?;
        serde_json::from_str(text).map_err(|_| Failure::InvalidIndex)
    }

    /// The facts for `tag`: `None` when the release, its `pirc-release.json`
    /// or a valid copy of it is missing (the version is then refused).
    pub async fn release(&self, tag: &str) -> Result<Option<KeptRelease>, Failure> {
        let Some(body) = self
            .get(
                &self.release_url(tag),
                "application/vnd.github+json",
                API_MAX_BYTES,
            )
            .await?
        else {
            return Ok(None);
        };
        let api: Map<String, Value> =
            serde_json::from_slice(&body).map_err(|_| Failure::InvalidRelease)?;
        let (Some(tag_name), Some(draft), Some(prerelease), Some(published_at)) = (
            api.get("tag_name").and_then(Value::as_str),
            api.get("draft").and_then(Value::as_bool),
            api.get("prerelease").and_then(Value::as_bool),
            api.get("published_at").and_then(Value::as_str),
        ) else {
            return Err(Failure::InvalidRelease);
        };
        if tag_name != tag || draft {
            return Ok(None);
        }
        let published_at = Timestamp::parse(published_at).map_err(|_| Failure::InvalidRelease)?;
        // GitHub reports `immutable` for every release; an answer without it
        // is not taken as immutable.
        let immutable = api.get("immutable").and_then(Value::as_bool) == Some(true);
        let asset = api
            .get("assets")
            .and_then(Value::as_array)
            .and_then(|assets| {
                assets.iter().find(|asset| {
                    asset.get("name").and_then(Value::as_str) == Some("pirc-release.json")
                })
            });
        // Without the API's digest of the file there is nothing to check
        // the download against: the version is refused.
        let Some(digest) = asset
            .and_then(|asset| asset.get("digest"))
            .and_then(Value::as_str)
            .map(str::to_owned)
        else {
            return Ok(None);
        };
        let Some(file) = self
            .get(
                &self.release_file_url(tag),
                "application/octet-stream",
                RELEASE_FILE_MAX_BYTES,
            )
            .await?
        else {
            return Ok(None);
        };
        if digest != format!("sha256:{}", hex(&Sha256::digest(&file))) {
            return Ok(None);
        }
        let Ok(text) = std::str::from_utf8(&file) else {
            return Ok(None);
        };
        if parse_release_file(text).is_err() {
            return Ok(None);
        }
        let Ok(file) = serde_json::from_str(text) else {
            return Ok(None);
        };
        Ok(Some(KeptRelease {
            tag: tag.to_owned(),
            file,
            github: KeptGithub {
                immutable,
                prerelease,
                published_at: published_at.to_rfc3339(),
            },
        }))
    }
}

fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write;
    bytes.iter().fold(String::new(), |mut text, byte| {
        let _ = write!(text, "{byte:02x}");
        text
    })
}

/// The tags to look up: versions newer than `installed` that the index does
/// not list as withdrawn, at most [`MAX_RELEASES`]: stable versions first,
/// newest first, so pre-releases never crowd out a stable update.
pub fn newer_tags(index: &pirc_release_info::ReleaseIndex, installed: &Version) -> Vec<String> {
    use pirc_release_info::ReleaseStatus;
    let mut entries: Vec<_> = index
        .releases
        .iter()
        .filter(|entry| {
            entry.version > *installed
                && matches!(
                    entry.status,
                    ReleaseStatus::Supported | ReleaseStatus::Deprecated
                )
        })
        .collect();
    entries.sort_by(|a, b| {
        a.prerelease
            .cmp(&b.prerelease)
            .then_with(|| b.version.cmp(&a.version))
    });
    entries
        .into_iter()
        .take(MAX_RELEASES)
        .map(|entry| entry.tag.clone())
        .collect()
}
