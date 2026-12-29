//! Reading release information from GitHub (P22): the release index on
//! `main`, the Releases API answer for one version and that version's
//! `pirc-release.json`, checked against the API's digest. Plain GETs with a
//! fixed user agent; nothing about the installation is sent. Shared by the
//! Gateway's update check (step 1) and the updater (step 5d), which each
//! decide with `pirc-release-info`.

use std::time::Duration;

use pirc_release_info::{GithubRelease, ReleaseFile, Timestamp, parse_index, parse_release_file};
use serde_json::{Map, Value};
use sha2::{Digest, Sha256};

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

const TIMEOUT: Duration = Duration::from_secs(30);
const MAX_REDIRECTS: usize = 3;
const INDEX_MAX_BYTES: usize = 1024 * 1024;
const API_MAX_BYTES: usize = 1024 * 1024;
const RELEASE_FILE_MAX_BYTES: usize = 256 * 1024;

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
    /// A downloaded asset's size or SHA-256 differs from the release file's.
    Mismatch,
    /// The downloaded asset could not be written.
    Write,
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
            Self::Mismatch => "mismatch",
            Self::Write => "write",
        }
    }
}

/// One release as GitHub reports it, with its checked `pirc-release.json`.
#[derive(Clone, Debug)]
pub struct Release {
    pub tag: String,
    /// The release file as published (it parsed and matched the API's digest).
    pub file: Value,
    pub parsed: ReleaseFile,
    pub github: GithubRelease,
}

pub struct Github {
    client: reqwest::Client,
    user_agent: &'static str,
    /// A local stand-in for every GitHub host
    /// ([`pirc_release_info::github_stand_in`]).
    base: Option<String>,
}

impl Github {
    /// `user_agent` names the program and nothing about this installation;
    /// `configure` adds the caller's own client settings (the Gateway's
    /// outbound proxy rule). `base` must already have passed
    /// [`pirc_release_info::github_stand_in`].
    pub fn new(
        base: Option<String>,
        user_agent: &'static str,
        configure: impl FnOnce(reqwest::ClientBuilder) -> reqwest::ClientBuilder,
    ) -> Self {
        // ring, not aws-lc (as pirc-providers).
        let _ = rustls::crypto::ring::default_provider().install_default();
        let stand_in = base.clone();
        let policy = reqwest::redirect::Policy::custom(move |attempt| {
            // The first of `previous` is the request itself.
            if attempt.previous().len() > MAX_REDIRECTS {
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
        // The caller's settings first; the redirect policy below still
        // limits where a redirect may lead.
        let client = configure(reqwest::Client::builder())
            .redirect(policy)
            // A redirect target learns nothing about where it came from.
            .referer(false)
            .build()
            .expect("the HTTP client builds with the ring provider installed");
        Self {
            client,
            user_agent,
            base,
        }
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

    fn asset_url(&self, tag: &str, name: &str) -> String {
        let web = self.base.as_deref().unwrap_or(WEB_BASE);
        format!("{web}/{REPOSITORY}/releases/download/{tag}/{name}")
    }

    /// The body of a 2xx answer; `None` for 404.
    async fn get(&self, url: &str, accept: &str, limit: usize) -> Result<Option<Vec<u8>>, Failure> {
        let mut response = self
            .client
            .get(url)
            .header("accept", accept)
            .header("user-agent", self.user_agent)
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
    pub async fn release(&self, tag: &str) -> Result<Option<Release>, Failure> {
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
        let Ok(parsed) = parse_release_file(text) else {
            return Ok(None);
        };
        let Ok(file) = serde_json::from_str(text) else {
            return Ok(None);
        };
        Ok(Some(Release {
            tag: tag.to_owned(),
            file,
            parsed,
            github: GithubRelease {
                immutable,
                prerelease,
                published_at,
            },
        }))
    }
}

/// How long one asset download may take.
const ASSET_TIMEOUT: Duration = Duration::from_secs(30 * 60);

impl Github {
    /// Downloads the release asset `name` of `tag` into the new file `to`
    /// (created here, never replaced) and checks it against the size and
    /// SHA-256 the checked release file lists (`sha256`, lower-case hex).
    /// Nothing larger than `size` is read; on any failure the file is
    /// removed. A missing asset is [`Failure::HttpStatus`].
    pub async fn asset(
        &self,
        tag: &str,
        name: &str,
        size: u64,
        sha256: &str,
        to: &std::path::Path,
    ) -> Result<(), Failure> {
        let mut file = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(to)
            .map_err(|_| Failure::Write)?;
        // Only the file created here is removed.
        let result = self.download(tag, name, size, sha256, &mut file).await;
        if result.is_err() {
            drop(file);
            let _ = std::fs::remove_file(to);
        }
        result
    }

    async fn download(
        &self,
        tag: &str,
        name: &str,
        size: u64,
        sha256: &str,
        file: &mut std::fs::File,
    ) -> Result<(), Failure> {
        use std::io::Write as _;
        let mut response = self
            .client
            .get(self.asset_url(tag, name))
            .header("accept", "application/octet-stream")
            .header("user-agent", self.user_agent)
            .timeout(ASSET_TIMEOUT)
            .send()
            .await
            .map_err(|_| Failure::Unreachable)?;
        let status = response.status().as_u16();
        if (300..400).contains(&status) {
            return Err(Failure::Unreachable);
        }
        if !(200..300).contains(&status) {
            return Err(Failure::HttpStatus);
        }
        if response
            .content_length()
            .is_some_and(|length| length > size)
        {
            return Err(Failure::TooLarge);
        }
        let mut hasher = Sha256::new();
        let mut read: u64 = 0;
        while let Some(chunk) = response.chunk().await.map_err(|_| Failure::Unreachable)? {
            read += chunk.len() as u64;
            if read > size {
                return Err(Failure::TooLarge);
            }
            hasher.update(&chunk);
            file.write_all(&chunk).map_err(|_| Failure::Write)?;
        }
        if read != size || hex(&hasher.finalize()) != sha256 {
            return Err(Failure::Mismatch);
        }
        file.sync_all().map_err(|_| Failure::Write)?;
        Ok(())
    }
}

fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write;
    bytes.iter().fold(String::new(), |mut text, byte| {
        let _ = write!(text, "{byte:02x}");
        text
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    /// A stand-in GitHub that serves `body` for every request.
    async fn serve(body: &'static [u8]) -> String {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(async move {
            loop {
                let (mut stream, _) = listener.accept().await.unwrap();
                let mut request = [0u8; 4096];
                let _ = stream.read(&mut request).await;
                let head = format!(
                    "HTTP/1.1 200 OK\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
                    body.len()
                );
                let _ = stream.write_all(head.as_bytes()).await;
                let _ = stream.write_all(body).await;
            }
        });
        format!("http://{address}")
    }

    #[tokio::test]
    async fn an_asset_is_kept_only_when_its_size_and_digest_match() {
        let base = serve(b"archive bytes").await;
        let github = Github::new(Some(base), "pirc-test", |builder| builder);
        let dir = tempfile::tempdir().unwrap();
        let sha = hex(&Sha256::digest(b"archive bytes"));

        let good = dir.path().join("good.tar.gz");
        github
            .asset("v1.0.0", "a.tar.gz", 13, &sha, &good)
            .await
            .unwrap();
        assert_eq!(std::fs::read(&good).unwrap(), b"archive bytes");

        let wrong = dir.path().join("wrong.tar.gz");
        let other = hex(&Sha256::digest(b"other"));
        assert_eq!(
            github.asset("v1.0.0", "a.tar.gz", 13, &other, &wrong).await,
            Err(Failure::Mismatch)
        );
        assert!(!wrong.exists());

        let short = dir.path().join("short.tar.gz");
        assert_eq!(
            github.asset("v1.0.0", "a.tar.gz", 5, &sha, &short).await,
            Err(Failure::TooLarge)
        );
        assert!(!short.exists());

        // An existing file is never replaced.
        assert_eq!(
            github.asset("v1.0.0", "a.tar.gz", 13, &sha, &good).await,
            Err(Failure::Write)
        );
        assert_eq!(std::fs::read(&good).unwrap(), b"archive bytes");
    }

    #[tokio::test]
    async fn three_redirects_are_followed_and_a_fourth_is_not() {
        for (redirects, followed) in [(3, true), (4, false)] {
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let base = format!("http://{}", listener.local_addr().unwrap());
            let target = base.clone();
            tokio::spawn(async move {
                let mut asked = 0;
                loop {
                    let (mut stream, _) = listener.accept().await.unwrap();
                    let mut request = [0u8; 4096];
                    let _ = stream.read(&mut request).await;
                    let answer = match asked < redirects {
                        true => format!(
                            "HTTP/1.1 302 Found\r\nlocation: {target}/{asked}\r\n\
                             content-length: 0\r\nconnection: close\r\n\r\n"
                        ),
                        false => "HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\
                                  connection: close\r\n\r\nok"
                            .to_owned(),
                    };
                    asked += 1;
                    let _ = stream.write_all(answer.as_bytes()).await;
                }
            });
            let github = Github::new(Some(base), "pirc-test", |builder| builder);
            let dir = tempfile::tempdir().unwrap();
            let got = github
                .asset(
                    "v1.0.0",
                    "a.tar.gz",
                    2,
                    &hex(&Sha256::digest(b"ok")),
                    &dir.path().join("a"),
                )
                .await;
            assert_eq!(got.is_ok(), followed, "{redirects}: {got:?}");
        }
    }
}
