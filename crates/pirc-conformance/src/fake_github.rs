//! A stand-in for GitHub on loopback (`PIRC_UPDATES_GITHUB_BASE`): the
//! release index on `main`, the Releases API and release downloads behind a
//! redirect to an asset host, as the Gateway's update checks read them. It
//! answers each path with what the test set and records every request.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use axum::Router;
use axum::extract::{Request, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use tokio::net::TcpListener;
use tokio::task::JoinHandle;

/// Where the Gateway reads the release index under the stand-in.
pub const INDEX_PATH: &str = "/raw/mozufu/pirc/main/release/index.json";

#[derive(Default)]
struct Service {
    answers: HashMap<String, (u16, Vec<u8>, Option<String>)>,
    requests: Vec<GithubRequest>,
}

/// One request the Gateway made.
#[derive(Clone, Debug)]
pub struct GithubRequest {
    pub method: String,
    pub path: String,
    pub query: Option<String>,
    pub headers: HeaderMap,
}

/// The running stand-in; stops when dropped.
pub struct FakeGithub {
    url: String,
    service: Arc<Mutex<Service>>,
    task: JoinHandle<()>,
}

impl FakeGithub {
    pub async fn start() -> std::io::Result<Self> {
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let url = format!("http://{}", listener.local_addr()?);
        let service = Arc::new(Mutex::new(Service::default()));
        let app = Router::new().fallback(answer).with_state(service.clone());
        let task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        Ok(Self { url, service, task })
    }

    /// `http://127.0.0.1:<port>`, the value of `PIRC_UPDATES_GITHUB_BASE`.
    pub fn url(&self) -> &str {
        &self.url
    }

    pub fn answer(&self, path: &str, status: u16, body: impl Into<Vec<u8>>) {
        self.service
            .lock()
            .unwrap()
            .answers
            .insert(path.to_owned(), (status, body.into(), None));
    }

    fn redirect(&self, path: &str, location: String) {
        self.service
            .lock()
            .unwrap()
            .answers
            .insert(path.to_owned(), (302, Vec::new(), Some(location)));
    }

    /// Serve `index` as the release index.
    pub fn index(&self, index: &Value) {
        self.answer(INDEX_PATH, 200, index.to_string());
    }

    /// Publish `file` as the `pirc-release.json` of `version`, with the
    /// Releases API answer GitHub would give.
    pub fn publish(
        &self,
        version: &str,
        published_at: &str,
        immutable: bool,
        prerelease: bool,
        file: &Value,
    ) {
        let bytes = serde_json::to_vec_pretty(file).unwrap();
        let digest: String = Sha256::digest(&bytes)
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        self.answer(
            &format!("/api/repos/mozufu/pirc/releases/tags/v{version}"),
            200,
            json!({
                "tag_name": format!("v{version}"),
                "draft": false,
                "prerelease": prerelease,
                "immutable": immutable,
                "published_at": published_at,
                "assets": [{ "name": "pirc-release.json", "digest": format!("sha256:{digest}") }],
            })
            .to_string(),
        );
        self.redirect(
            &format!("/mozufu/pirc/releases/download/v{version}/pirc-release.json"),
            format!("{}/assets/v{version}", self.url),
        );
        self.answer(&format!("/assets/v{version}"), 200, bytes);
    }

    /// Every request so far, oldest first.
    pub fn requests(&self) -> Vec<GithubRequest> {
        self.service.lock().unwrap().requests.clone()
    }
}

impl Drop for FakeGithub {
    fn drop(&mut self) {
        self.task.abort();
    }
}

async fn answer(State(service): State<Arc<Mutex<Service>>>, request: Request) -> Response {
    let mut service = service.lock().unwrap();
    service.requests.push(GithubRequest {
        method: request.method().to_string(),
        path: request.uri().path().to_owned(),
        query: request.uri().query().map(str::to_owned),
        headers: request.headers().clone(),
    });
    match service.answers.get(request.uri().path()) {
        Some((status, body, location)) => {
            let mut response =
                (StatusCode::from_u16(*status).unwrap(), body.clone()).into_response();
            if let Some(location) = location {
                response
                    .headers_mut()
                    .insert("location", location.parse().unwrap());
            }
            response
        }
        None => StatusCode::NOT_FOUND.into_response(),
    }
}

/// RFC 3339 for `seconds_ago` seconds before now, as GitHub writes it.
pub fn github_time(seconds_ago: u64) -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let seconds = now - seconds_ago;
    let (days, rest) = (seconds / 86_400, seconds % 86_400);
    // Civil date from days since 1970-01-01 (Howard Hinnant's algorithm).
    let z = days as i64 + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
        rest / 3600,
        rest % 3600 / 60,
        rest % 60
    )
}
