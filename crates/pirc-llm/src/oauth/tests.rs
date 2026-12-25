//! The login flows against local stand-ins for the providers.

use std::sync::{Arc, Mutex};

use axum::Router;
use axum::body::Bytes;
use axum::extract::State;
use axum::http::{HeaderMap, Method, Uri};
use axum::response::IntoResponse;

use super::*;

fn policy_model_ids() -> Vec<String> {
    vec![
        "host-selected-first".to_owned(),
        "host-selected-second".to_owned(),
    ]
}

#[derive(Default)]
struct Seen {
    requests: Vec<(String, String, HeaderMap, String)>,
    polls: usize,
}

type Shared = Arc<Mutex<Seen>>;

fn jwt(account: &str) -> String {
    let payload = json!({ CODEX_JWT_CLAIM: { "chatgpt_account_id": account } }).to_string();
    format!(
        "h.{}.s",
        base64::engine::general_purpose::STANDARD.encode(payload)
    )
}

async fn provider(
    State(seen): State<Shared>,
    method: Method,
    uri: Uri,
    headers: HeaderMap,
    body: Bytes,
) -> axum::response::Response {
    let path = uri.path().to_owned();
    let body = String::from_utf8_lossy(&body).into_owned();
    let polls = {
        let mut seen = seen.lock().unwrap();
        seen.requests
            .push((method.to_string(), path.clone(), headers, body.clone()));
        if path == "/login/oauth/access_token" {
            seen.polls += 1;
        }
        seen.polls
    };
    let json = |value: Value| ([("content-type", "application/json")], value.to_string());
    match path.as_str() {
        "/codex/token" => json(json!({ "access_token": jwt("acct-1"),
            "refresh_token": "c-refresh", "expires_in": 600 }))
        .into_response(),
        "/login/device/code" => json(json!({ "device_code": "dev", "user_code": "ABCD-1234",
            "verification_uri": "https://github.example/login/device", "interval": 0,
            "expires_in": 30 }))
        .into_response(),
        "/login/oauth/access_token" if polls == 1 => {
            json(json!({ "error": "authorization_pending" })).into_response()
        }
        "/login/oauth/access_token" => json(json!({ "access_token": "gh-token" })).into_response(),
        "/api/copilot_internal/v2/token" => json(json!({
            "token": "tid=1;proxy-ep=proxy.example.com;", "expires_at": 2_000_000_000 }))
        .into_response(),
        _ => json(json!({})).into_response(),
    }
}

async fn start() -> (String, Shared) {
    let seen = Shared::default();
    let app = Router::new().fallback(provider).with_state(seen.clone());
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, app).await });
    (base, seen)
}

fn free_port() -> u16 {
    std::net::TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port()
}

fn endpoints(base: &str) -> Endpoints {
    Endpoints {
        chatgpt_authorize: "https://auth.example/authorize".to_owned(),
        chatgpt_issuer: base.to_owned(),
        chatgpt_callback_port: 0,
        chatgpt_api: format!("{base}/v1"),
        codex_token: format!("{base}/codex/token"),
        callback_host: "127.0.0.1".to_owned(),
        github_override: Some(base.to_owned()),
        copilot_api_override: Some(format!("{base}/copilot")),
        poll_floor: Duration::from_millis(10),
    }
}

/// A user who answers prompts from a script.
#[derive(Default)]
struct User {
    auth: Mutex<Vec<(String, Option<String>)>>,
    progress: Mutex<Vec<String>>,
    prompts: Mutex<Vec<Prompt>>,
    answers: Mutex<Vec<String>>,
}

impl LoginHooks for User {
    fn on_auth(&self, url: &str, instructions: Option<&str>) -> Result<(), String> {
        self.auth
            .lock()
            .unwrap()
            .push((url.to_owned(), instructions.map(str::to_owned)));
        Ok(())
    }

    fn on_progress(&self, text: &str) {
        self.progress.lock().unwrap().push(text.to_owned());
    }

    fn prompt(&self, prompt: Prompt) -> BoxFuture<Result<String, String>> {
        self.prompts.lock().unwrap().push(prompt);
        let answer = self.answers.lock().unwrap().pop().unwrap_or_default();
        Box::pin(async move { Ok(answer) })
    }

    fn manual(&self) -> BoxFuture<Result<String, String>> {
        Box::pin(std::future::pending())
    }
}

fn client() -> reqwest::Client {
    let tls = rustls::ClientConfig::builder_with_provider(Arc::new(
        rustls::crypto::ring::default_provider(),
    ))
    .with_safe_default_protocol_versions()
    .unwrap()
    .with_root_certificates(rustls::RootCertStore::empty())
    .with_no_client_auth();
    reqwest::Client::builder()
        .no_proxy()
        .tls_backend_preconfigured(tls)
        .build()
        .unwrap()
}

#[tokio::test]
async fn copilot_device_flow_mints_a_token_and_enables_models() {
    let (base, seen) = start().await;
    let endpoints = endpoints(&base);
    let user = User::default();
    let credentials = copilot_login(&client(), &endpoints, &user, &policy_model_ids())
        .await
        .unwrap();
    assert_eq!(credentials["refresh"], "gh-token");
    assert_eq!(credentials["access"], "tid=1;proxy-ep=proxy.example.com;");
    assert_eq!(
        credentials["expires"].as_f64(),
        Some(2_000_000_000_000.0 - FIVE_MINUTES_MS)
    );
    assert!(credentials.get("enterpriseUrl").is_none());
    assert_eq!(
        user.auth.lock().unwrap()[0],
        (
            "https://github.example/login/device".to_owned(),
            Some("Enter code: ABCD-1234".to_owned())
        )
    );
    assert_eq!(user.prompts.lock().unwrap()[0].allow_empty, Some(true));
    assert_eq!(*user.progress.lock().unwrap(), ["Enabling models..."]);
    let seen = seen.lock().unwrap();
    assert_eq!(seen.polls, 2);
    let token = seen
        .requests
        .iter()
        .find(|r| r.1 == "/api/copilot_internal/v2/token")
        .unwrap();
    assert_eq!(token.2["authorization"], "Bearer gh-token");
    assert_eq!(token.2["editor-version"], "vscode/1.107.0");
    let policies = seen
        .requests
        .iter()
        .filter(|r| r.1.ends_with("/policy"))
        .count();
    assert_eq!(policies, policy_model_ids().len());
}

#[tokio::test]
async fn copilot_refuses_an_invalid_enterprise_domain() {
    let (base, _) = start().await;
    let user = User {
        answers: Mutex::new(vec!["https://".to_owned()]),
        ..User::default()
    };
    let error = copilot_login(&client(), &endpoints(&base), &user, &policy_model_ids())
        .await
        .unwrap_err();
    assert_eq!(error, "Invalid GitHub Enterprise URL/domain");
}

#[tokio::test]
async fn refreshes_each_provider() {
    let (base, seen) = start().await;
    let endpoints = endpoints(&base);
    let credentials = |refresh: &str, extra: Value| {
        let mut out = json!({ "access": "x", "refresh": refresh, "expires": 0 });
        out.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        out.as_object().unwrap().clone()
    };
    let http = client();
    let fresh = refresh(
        &http,
        &endpoints,
        "openai-codex",
        &credentials("c-old", json!({})),
    )
    .await
    .unwrap();
    assert_eq!(fresh["accountId"], "acct-1");
    let fresh = refresh(
        &http,
        &endpoints,
        "github-copilot",
        &credentials("gh-token", json!({ "enterpriseUrl": "ghe.example" })),
    )
    .await
    .unwrap();
    assert_eq!(fresh["enterpriseUrl"], "ghe.example");
    assert_eq!(fresh["refresh"], "gh-token");
    let first = seen.lock().unwrap().requests[0].3.clone();
    assert!(first.contains("grant_type=refresh_token&refresh_token=c-old"));
    assert!(
        refresh(&http, &endpoints, "nope", &Credentials::new())
            .await
            .is_err()
    );
}

#[test]
fn reads_codex_account_ids() {
    assert_eq!(codex_account_id(&jwt("acct")).as_deref(), Some("acct"));
    let padded = format!(
        "h.{}.s",
        base64::engine::general_purpose::STANDARD.encode(r#"{"a":1}"#)
    );
    assert_eq!(codex_account_id(&padded), None);
    assert_eq!(codex_account_id("not-a-jwt"), None);
    assert_eq!(codex_account_id(&jwt("")), None);
}

#[test]
fn pkce_challenges_match_their_verifiers() {
    let (verifier, challenge) = pkce();
    assert_eq!(verifier.len(), 43);
    assert_eq!(
        challenge,
        URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
    );
    assert!(!verifier.contains(['+', '/', '=']));
}

#[test]
fn pages_escape_their_text() {
    let page = error_html("<bad>", Some("a & b"));
    assert!(page.contains("<p>&lt;bad&gt;</p>"));
    assert!(page.contains(r#"<div class="details">a &amp; b</div>"#));
    assert!(!success_html("ok").contains("class=\"details\""));
}

#[tokio::test]
async fn an_empty_host_policy_list_skips_post_login_model_requests() {
    let (base, seen) = start().await;
    let user = User::default();
    let reply = copilot_login(&client(), &endpoints(&base), &user, &[])
        .await
        .unwrap();
    assert_eq!(reply["refresh"], "gh-token");
    assert!(
        !seen
            .lock()
            .unwrap()
            .requests
            .iter()
            .any(|request| request.1.ends_with("/policy"))
    );
}

#[tokio::test]
async fn dropping_callback_server_closes_listener_and_incomplete_connections() {
    use tokio::io::AsyncReadExt;
    let port = free_port();
    let server = CallbackServer::start("127.0.0.1", port, |_| CallbackReply {
        status: 200,
        html: "ok".to_owned(),
        code: None,
    })
    .await
    .unwrap();
    let mut connection = tokio::net::TcpStream::connect(("127.0.0.1", port))
        .await
        .unwrap();
    tokio::task::yield_now().await;
    drop(server);
    tokio::time::timeout(Duration::from_secs(2), async {
        let mut byte = [0];
        // A half-open request is closed too, not leaked in a detached task.
        let read = connection.read(&mut byte).await;
        assert!(read.is_err() || read.unwrap() == 0);
        loop {
            if let Ok(listener) = TcpListener::bind(("127.0.0.1", port)).await {
                drop(listener);
                break;
            }
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    })
    .await
    .expect("server drop releases listener and connections");
}
