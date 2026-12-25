//! "Sign in with ChatGPT" against a local stand-in for the issuer and the API.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use axum::Router;
use axum::body::Bytes;
use axum::extract::State;
use axum::http::{HeaderMap, StatusCode, Uri};
use axum::response::IntoResponse;
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair};
use serde_json::{Value, json};

use super::super::{BoxFuture, Prompt};
use super::*;

const HOST_ID: &str = "urn:uuid:00000000-0000-4000-8000-000000000001";

/// An ID token signer of this run; no key is stored in the repository.
struct Signer {
    key: EcdsaKeyPair,
    random: SystemRandom,
}

impl Signer {
    fn new() -> Self {
        let random = SystemRandom::new();
        let pkcs8 =
            EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &random).unwrap();
        let key =
            EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8.as_ref(), &random)
                .unwrap();
        Self { key, random }
    }

    fn jwks(&self) -> Value {
        let point = self.key.public_key().as_ref();
        json!({ "keys": [{ "kty": "EC", "crv": "P-256", "kid": "k1",
            "x": URL_SAFE_NO_PAD.encode(&point[1..33]),
            "y": URL_SAFE_NO_PAD.encode(&point[33..]) }] })
    }

    fn sign(&self, claims: &Value) -> String {
        let head = json!({ "alg": "ES256", "kid": "k1" });
        let message = format!(
            "{}.{}",
            URL_SAFE_NO_PAD.encode(head.to_string()),
            URL_SAFE_NO_PAD.encode(claims.to_string())
        );
        let sig = self.key.sign(&self.random, message.as_bytes()).unwrap();
        format!("{message}.{}", URL_SAFE_NO_PAD.encode(sig.as_ref()))
    }
}

struct Request {
    path: String,
    authorization: Option<String>,
    form: HashMap<String, String>,
}

#[derive(Default)]
struct Script {
    requests: Vec<Request>,
    nonce: String,
    client_id: String,
    subject: String,
    scope: String,
    /// Claims that replace the good ones.
    claims: Value,
    /// Replaces the token endpoint's answer.
    token: Option<(u16, Value)>,
    /// The revocation endpoint's statuses, in order; the last one repeats.
    revoke: Vec<u16>,
    revocation_endpoint: Option<String>,
    base: String,
}

#[derive(Clone)]
struct Issuer {
    script: Arc<Mutex<Script>>,
    signer: Arc<Signer>,
}

async fn serve(
    State(issuer): State<Issuer>,
    uri: Uri,
    headers: HeaderMap,
    body: Bytes,
) -> axum::response::Response {
    let path = uri.path().to_owned();
    let form: HashMap<String, String> = form_urlencoded::parse(&body).into_owned().collect();
    let authorization = headers
        .get("authorization")
        .map(|value| value.to_str().unwrap().to_owned());
    let mut script = issuer.script.lock().unwrap();
    script.requests.push(Request {
        path: path.clone(),
        authorization,
        form: form.clone(),
    });
    let base = script.base.clone();
    let json =
        |value: Value| ([("content-type", "application/json")], value.to_string()).into_response();
    match path.as_str() {
        "/.well-known/openid-configuration" => {
            let revocation = script
                .revocation_endpoint
                .clone()
                .unwrap_or_else(|| format!("{base}/api/accounts/oauth/revoke"));
            json(json!({ "issuer": base, "jwks_uri": format!("{base}/jwks"),
                "revocation_endpoint": revocation }))
        }
        "/jwks" => json(issuer.signer.jwks()),
        "/api/accounts/oauth/token" => {
            if let Some((status, reply)) = &script.token {
                return (StatusCode::from_u16(*status).unwrap(), reply.to_string()).into_response();
            }
            if form["grant_type"] == "refresh_token" {
                return json(json!({ "access_token": "access-2",
                    "refresh_token": "refresh-2", "expires_in": 3600, "scope": script.scope }));
            }
            let mut claims = json!({ "iss": base, "aud": script.client_id,
                "exp": now_ms() / 1000 + 3600, "nonce": script.nonce, "sub": script.subject });
            if let Some(changes) = script.claims.as_object() {
                for (key, value) in changes {
                    claims[key] = value.clone();
                }
            }
            json(
                json!({ "access_token": "access-1", "refresh_token": "refresh-1",
                "id_token": issuer.signer.sign(&claims), "token_type": "Bearer",
                "expires_in": 3600, "scope": script.scope }),
            )
        }
        "/api/accounts/oauth/revoke" => {
            let status = if script.revoke.len() > 1 {
                script.revoke.remove(0)
            } else {
                script.revoke.first().copied().unwrap_or(200)
            };
            StatusCode::from_u16(status).unwrap().into_response()
        }
        "/v1/models" => json(json!({ "models": [
            { "slug": "gpt-6-sol", "display_name": "GPT-6 Sol", "visibility": "list" },
            { "slug": "hidden", "visibility": "hide" },
            { "slug": "no-name", "visibility": "list" },
            { "display_name": "no slug", "visibility": "list" },
        ] })),
        _ => StatusCode::NOT_FOUND.into_response(),
    }
}

async fn start() -> (Endpoints, Arc<Mutex<Script>>) {
    let script = Arc::new(Mutex::new(Script {
        client_id: "oaiapp_issued".to_owned(),
        subject: "user-1".to_owned(),
        scope: SCOPE.to_owned(),
        ..Script::default()
    }));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    script.lock().unwrap().base = base.clone();
    let app = Router::new().fallback(serve).with_state(Issuer {
        script: script.clone(),
        signer: Arc::new(Signer::new()),
    });
    tokio::spawn(async move { axum::serve(listener, app).await });
    let endpoints = Endpoints {
        chatgpt_authorize: "https://auth.example/api/accounts/authorize".to_owned(),
        chatgpt_issuer: base.clone(),
        chatgpt_callback_port: 0,
        chatgpt_api: format!("{base}/v1"),
        ..Endpoints::default()
    };
    (endpoints, script)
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
        .redirect(reqwest::redirect::Policy::none())
        .tls_backend_preconfigured(tls)
        .build()
        .unwrap()
}

/// The parameters of an address, each given once.
fn params(url: &str) -> HashMap<String, String> {
    let url = reqwest::Url::parse(url).unwrap();
    let all: Vec<(String, String)> = url.query_pairs().into_owned().collect();
    let map: HashMap<String, String> = all.iter().cloned().collect();
    assert_eq!(all.len(), map.len(), "a parameter is repeated");
    map
}

type Paste = Box<dyn Fn(&HashMap<String, String>) -> String + Send + Sync>;

/// A user on another machine, who pastes the address the browser ends up at.
/// `None` waits for the loopback server instead.
struct User {
    script: Arc<Mutex<Script>>,
    opened: Mutex<Option<String>>,
    paste: Option<Paste>,
}

impl User {
    fn new(script: &Arc<Mutex<Script>>, paste: Option<Paste>) -> Self {
        Self {
            script: script.clone(),
            opened: Mutex::new(None),
            paste,
        }
    }

    fn opened(&self) -> HashMap<String, String> {
        params(self.opened.lock().unwrap().as_deref().unwrap())
    }
}

impl LoginHooks for User {
    fn on_auth(&self, url: &str, _: Option<&str>) -> Result<(), String> {
        self.script.lock().unwrap().nonce = params(url)["nonce"].clone();
        *self.opened.lock().unwrap() = Some(url.to_owned());
        Ok(())
    }

    fn on_progress(&self, _: &str) {}

    fn prompt(&self, _: Prompt) -> BoxFuture<Result<String, String>> {
        Box::pin(async { Err("unused".to_owned()) })
    }

    fn manual(&self) -> BoxFuture<Result<String, String>> {
        let url = self.opened.lock().unwrap().clone();
        let pasted = match (&self.paste, url) {
            (Some(paste), Some(url)) => Some(paste(&params(&url))),
            _ => None,
        };
        Box::pin(async move {
            match pasted {
                Some(text) => Ok(text),
                None => std::future::pending().await,
            }
        })
    }
}

fn returned(client_id: Option<&'static str>) -> Paste {
    Box::new(move |auth| {
        let issued = client_id.map_or(String::new(), |id| format!("&client_id={id}"));
        format!(
            "  {}?code=the-code&state={}{issued} ",
            auth["redirect_uri"], auth["state"]
        )
    })
}

fn attempt(registration: Option<Registration>) -> Attempt {
    Attempt {
        host_id: HOST_ID.to_owned(),
        registration,
    }
}

fn kept() -> Registration {
    Registration {
        client_id: "oaiapp_issued".to_owned(),
        subject: Some("user-1".to_owned()),
        id_token: Some("kept-id-token".to_owned()),
        consent: false,
    }
}

fn token_requests(script: &Arc<Mutex<Script>>) -> Vec<HashMap<String, String>> {
    script
        .lock()
        .unwrap()
        .requests
        .iter()
        .filter(|request| request.path == "/api/accounts/oauth/token")
        .map(|request| request.form.clone())
        .collect()
}

async fn run(
    endpoints: &Endpoints,
    attempt: &Attempt,
    user: &User,
) -> Result<SignedIn, SignInError> {
    tokio::time::timeout(
        Duration::from_secs(10),
        sign_in(&client(), endpoints, attempt, user),
    )
    .await
    .expect("the sign-in ends")
}

#[tokio::test]
async fn a_first_sign_in_registers_the_client_and_exchanges_the_pasted_code() {
    let (endpoints, script) = start().await;
    let user = User::new(&script, Some(returned(Some("oaiapp_issued"))));
    let signed = run(&endpoints, &attempt(None), &user).await.unwrap();

    let auth = user.opened();
    let mut names: Vec<&str> = auth.keys().map(String::as_str).collect();
    names.sort_unstable();
    assert_eq!(
        names,
        [
            "agent_name_hint",
            "client_id",
            "code_challenge",
            "code_challenge_method",
            "ext_agent_host_id",
            "nonce",
            "redirect_uri",
            "resource",
            "response_type",
            "scope",
            "state",
        ]
    );
    assert_eq!(auth["response_type"], "code");
    assert_eq!(auth["client_id"], DYNAMIC_CLIENT_ID);
    assert_eq!(auth["agent_name_hint"], "pirc");
    assert_eq!(auth["ext_agent_host_id"], HOST_ID);
    assert_eq!(
        auth["scope"],
        "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    );
    assert_eq!(auth["resource"], "https://api.openai.com/v1");
    assert_eq!(auth["code_challenge_method"], "S256");
    let redirect = reqwest::Url::parse(&auth["redirect_uri"]).unwrap();
    assert_eq!(redirect.scheme(), "http");
    assert_eq!(redirect.host_str(), Some("127.0.0.1"));
    assert_eq!(redirect.path(), "/auth/callback");

    let forms = token_requests(&script);
    assert_eq!(forms.len(), 1);
    let form = &forms[0];
    let mut names: Vec<&str> = form.keys().map(String::as_str).collect();
    names.sort_unstable();
    assert_eq!(
        names,
        [
            "client_id",
            "code",
            "code_verifier",
            "grant_type",
            "redirect_uri",
            "resource"
        ]
    );
    assert_eq!(form["grant_type"], "authorization_code");
    assert_eq!(form["client_id"], "oaiapp_issued");
    assert_eq!(form["code"], "the-code");
    assert_eq!(form["redirect_uri"], auth["redirect_uri"]);
    assert_eq!(form["resource"], RESOURCE);
    assert_eq!(
        auth["code_challenge"],
        URL_SAFE_NO_PAD.encode(<sha2::Sha256 as sha2::Digest>::digest(
            form["code_verifier"].as_bytes()
        ))
    );

    assert_eq!(signed.registration.client_id, "oaiapp_issued");
    assert_eq!(signed.registration.subject.as_deref(), Some("user-1"));
    assert!(signed.registration.id_token.is_some());
    assert_eq!(signed.tokens.access, "access-1");
    assert_eq!(signed.tokens.refresh, "refresh-1");
    assert!(signed.tokens.expires_ms > now_ms() as f64 + 3_500_000.0);
    // Nothing secret is printed.
    let printed = format!("{signed:?}");
    for secret in [
        "access-1",
        "refresh-1",
        "oaiapp_issued",
        signed.registration.id_token.as_deref().unwrap(),
    ] {
        assert!(!printed.contains(secret), "{printed}");
    }
}

#[tokio::test]
async fn a_returning_sign_in_uses_the_issued_client() {
    let (endpoints, script) = start().await;
    let user = User::new(&script, Some(returned(None)));
    run(&endpoints, &attempt(Some(kept())), &user)
        .await
        .unwrap();
    let auth = user.opened();
    assert_eq!(auth["client_id"], "oaiapp_issued");
    assert_eq!(auth["id_token_hint"], "kept-id-token");
    assert_eq!(auth["ext_agent_host_id"], HOST_ID);
    assert!(!auth.contains_key("agent_name_hint"));
    assert!(!auth.contains_key("prompt"));
    assert!(!auth.contains_key("login_hint"));
    assert_eq!(token_requests(&script)[0]["client_id"], "oaiapp_issued");
}

#[tokio::test]
async fn the_loopback_server_takes_the_callback_of_this_attempt_only() {
    let (endpoints, script) = start().await;
    let user = Arc::new(User::new(&script, None));
    let login = {
        let (endpoints, user) = (endpoints.clone(), user.clone());
        tokio::spawn(async move { run(&endpoints, &attempt(None), &user).await })
    };
    while user.opened.lock().unwrap().is_none() {
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    let auth = user.opened();
    let callback = auth["redirect_uri"].clone();
    let http = client();
    for (query, status, text) in [
        ("code=x&state=wrong".to_owned(), 400, "State mismatch."),
        (
            format!("state={}", auth["state"]),
            400,
            "Missing authorization code.",
        ),
    ] {
        let reply = http
            .get(format!("{callback}?{query}"))
            .send()
            .await
            .unwrap();
        assert_eq!(reply.status(), status);
        assert!(reply.text().await.unwrap().contains(text));
    }
    let reply = http
        .get(format!(
            "{callback}?code=browser-code&state={}&client_id=oaiapp_issued",
            auth["state"]
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(reply.status(), 200);
    assert!(reply.text().await.unwrap().contains("return to pirc"));
    assert_eq!(
        login.await.unwrap().unwrap().registration.client_id,
        "oaiapp_issued"
    );
    assert_eq!(token_requests(&script)[0]["code"], "browser-code");
    assert!(http.get(&callback).send().await.is_err());
}

#[tokio::test]
async fn a_taken_port_gives_another_loopback_port() {
    let (mut endpoints, script) = start().await;
    let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    endpoints.chatgpt_callback_port = taken.local_addr().unwrap().port();
    let user = User::new(&script, Some(returned(Some("oaiapp_issued"))));
    run(&endpoints, &attempt(None), &user).await.unwrap();
    let redirect = reqwest::Url::parse(&user.opened()["redirect_uri"]).unwrap();
    assert_ne!(redirect.port(), Some(endpoints.chatgpt_callback_port));
}

#[tokio::test]
async fn refused_callbacks_never_reach_the_token_endpoint() {
    let (endpoints, script) = start().await;
    let cases: [(Paste, Option<Registration>, SignInError); 5] = [
        (
            Box::new(|auth| {
                format!(
                    "{}?code=c&client_id=oaiapp_x&state=other",
                    auth["redirect_uri"]
                )
            }),
            None,
            SignInError::State,
        ),
        (
            Box::new(|auth| {
                format!(
                    "{}?error=access_denied&state={}",
                    auth["redirect_uri"], auth["state"]
                )
            }),
            None,
            SignInError::Declined,
        ),
        // A registration without an issued client ID, or with the dynamic one.
        (returned(None), None, SignInError::Failed),
        (returned(Some(DYNAMIC_CLIENT_ID)), None, SignInError::Failed),
        (
            returned(Some("oaiapp_other")),
            Some(kept()),
            SignInError::AnotherAccount,
        ),
    ];
    for (paste, registration, expected) in cases {
        let user = User::new(&script, Some(paste));
        let error = run(&endpoints, &attempt(registration), &user)
            .await
            .unwrap_err();
        assert_eq!(error, expected);
    }
    assert!(token_requests(&script).is_empty());
}

#[tokio::test]
async fn the_id_token_must_be_of_this_attempt_and_account() {
    let (endpoints, script) = start().await;
    for claims in [
        json!({ "nonce": "another" }),
        json!({ "aud": "oaiapp_other" }),
        json!({ "iss": "https://elsewhere.example" }),
        json!({ "exp": 1 }),
        json!({ "sub": "" }),
    ] {
        script.lock().unwrap().claims = claims.clone();
        let user = User::new(&script, Some(returned(Some("oaiapp_issued"))));
        let error = run(&endpoints, &attempt(None), &user).await.unwrap_err();
        assert_eq!(error, SignInError::Verification, "{claims}");
    }
    {
        let mut script = script.lock().unwrap();
        script.claims = Value::Null;
        script.subject = "user-2".to_owned();
    }
    let user = User::new(&script, Some(returned(None)));
    let error = run(&endpoints, &attempt(Some(kept())), &user)
        .await
        .unwrap_err();
    assert_eq!(error, SignInError::AnotherAccount);
}

#[tokio::test]
async fn a_sign_in_without_plan_use_is_refused_and_asks_for_consent_next_time() {
    let (endpoints, script) = start().await;
    script.lock().unwrap().scope = "openid profile email offline_access".to_owned();
    let user = User::new(&script, Some(returned(Some("oaiapp_issued"))));
    let error = run(&endpoints, &attempt(None), &user).await.unwrap_err();
    let SignInError::PlanNotGranted(registration) = &error else {
        panic!("{error:?}");
    };
    assert_eq!(registration.client_id, "oaiapp_issued");
    assert!(registration.consent);
    assert!(!format!("{error:?}").contains("oaiapp_issued"));
    // The unused session is revoked.
    let revoked: Vec<String> = script
        .lock()
        .unwrap()
        .requests
        .iter()
        .filter(|request| request.path == "/api/accounts/oauth/revoke")
        .map(|request| request.form["token"].clone())
        .collect();
    assert_eq!(revoked, ["refresh-1"]);
    script.lock().unwrap().scope = SCOPE.to_owned();
    let user = User::new(&script, Some(returned(None)));
    let signed = run(
        &endpoints,
        &attempt(Some(registration.as_ref().clone())),
        &user,
    )
    .await
    .unwrap();
    assert_eq!(user.opened()["prompt"], "consent");
    assert!(!signed.registration.consent);
}

fn old_tokens() -> Tokens {
    Tokens {
        access: "access-1".to_owned(),
        refresh: "refresh-1".to_owned(),
        expires_ms: 0.0,
        scope: SCOPE.to_owned(),
    }
}

#[tokio::test]
async fn a_refresh_rotates_the_token_and_ends_the_session_only_on_its_codes() {
    let (endpoints, script) = start().await;
    let fresh = refresh(&client(), &endpoints, "oaiapp_issued", &old_tokens())
        .await
        .unwrap();
    assert_eq!(
        (fresh.access.as_str(), fresh.refresh.as_str()),
        ("access-2", "refresh-2")
    );
    let form = token_requests(&script).remove(0);
    let mut names: Vec<&str> = form.keys().map(String::as_str).collect();
    names.sort_unstable();
    // No scope is sent.
    assert_eq!(
        names,
        ["client_id", "grant_type", "refresh_token", "resource"]
    );
    assert_eq!(form["refresh_token"], "refresh-1");
    assert_eq!(form["client_id"], "oaiapp_issued");
    assert_eq!(form["resource"], RESOURCE);

    // A reply that leaves the refresh token out keeps the old one.
    script.lock().unwrap().token = Some((
        200,
        json!({ "access_token": "access-3", "expires_in": 3600 }),
    ));
    let fresh = refresh(&client(), &endpoints, "oaiapp_issued", &old_tokens())
        .await
        .unwrap();
    assert_eq!(fresh.refresh, "refresh-1");
    assert_eq!(fresh.scope, SCOPE);

    for code in [
        "invalid_grant",
        "invalid_refresh_token",
        "token_expired",
        "refresh_token_expired",
        "refresh_token_invalidated",
        "refresh_token_reused",
    ] {
        for body in [
            json!({ "error": code }),
            json!({ "error": { "code": code } }),
        ] {
            script.lock().unwrap().token = Some((400, body));
            let error = refresh(&client(), &endpoints, "oaiapp_issued", &old_tokens())
                .await
                .unwrap_err();
            assert_eq!(error, RefreshError::Ended, "{code}");
        }
    }
    for (status, body) in [
        (401, json!({ "error": "invalid_client" })),
        (500, json!({ "detail": "down" })),
        (429, json!({})),
    ] {
        script.lock().unwrap().token = Some((status, body));
        let error = refresh(&client(), &endpoints, "oaiapp_issued", &old_tokens())
            .await
            .unwrap_err();
        assert_eq!(error, RefreshError::Temporary, "{status}");
    }
}

#[tokio::test]
async fn revocation_is_confirmed_by_a_success_and_retried_on_server_errors() {
    let (endpoints, script) = start().await;
    let revoke = |endpoints: Endpoints| async move {
        revoke(&client(), &endpoints, "oaiapp_issued", "refresh-1").await
    };
    let calls = |script: &Arc<Mutex<Script>>| {
        script
            .lock()
            .unwrap()
            .requests
            .iter()
            .filter(|request| request.path == "/api/accounts/oauth/revoke")
            .count()
    };
    assert!(revoke(endpoints.clone()).await);
    let form = script.lock().unwrap().requests.last().unwrap().form.clone();
    assert_eq!(form["token"], "refresh-1");
    assert_eq!(form["token_type_hint"], "refresh_token");
    assert_eq!(form["client_id"], "oaiapp_issued");

    script.lock().unwrap().revoke = vec![503, 200];
    assert!(revoke(endpoints.clone()).await);
    assert_eq!(calls(&script), 3);
    script.lock().unwrap().revoke = vec![503];
    assert!(!revoke(endpoints.clone()).await);
    assert_eq!(calls(&script), 6);
    script.lock().unwrap().revoke = vec![400];
    assert!(!revoke(endpoints.clone()).await);
    assert_eq!(calls(&script), 7);
    // An endpoint off the issuer is never given the token.
    script.lock().unwrap().revocation_endpoint = Some("https://elsewhere.example/revoke".into());
    assert!(!revoke(endpoints.clone()).await);
    assert_eq!(calls(&script), 7);
}

#[tokio::test]
async fn lists_only_the_models_marked_for_listing() {
    let (endpoints, script) = start().await;
    let models = list_models(&client(), &endpoints, "access-1")
        .await
        .unwrap();
    assert_eq!(
        models,
        [
            ListedModel {
                id: "gpt-6-sol".to_owned(),
                name: Some("GPT-6 Sol".to_owned()),
            },
            ListedModel {
                id: "no-name".to_owned(),
                name: None,
            },
        ]
    );
    assert_eq!(
        script.lock().unwrap().requests[0].authorization.as_deref(),
        Some("Bearer access-1")
    );
}

#[test]
fn checks_rs256_signatures() {
    const TOKEN: &str = "eyJhbGciOiJSUzI1NiIsImtpZCI6InJzLTEiLCJ0eXAiOiJKV1QifQ.eyJpc3MiOiJodHRwczovL2lzc3Vlci50ZXN0IiwiYXVkIjpbIm9haWFwcF9ycyJdLCJleHAiOjQxMDI0NDQ4MDAsIm5vbmNlIjoibm9uY2UtcnMiLCJzdWIiOiJ1c2VyLXJzIn0.GKdfz0eh_C3C8cKkR_-bf_Mm25sD6Ca4_WAoOcu5-ABXRgQ1QqdREC7SjSlcIPe_tmTKYVAjZ714xwav5jmTTInIrEkCFO3zvY2UhKcIdhTHhfBB0-2h-Rf6XPVibHnJNw3fcD-TGgmDZrpUy9iSigGOV1EX6AOfZMAIynjEVz1G9qvNi8GCtwytLEZNGL7aPihfZYm2bOcD5S6gAIfnp2dROdW_3cjEadDQdM-6O1420InmvqwLIOh3BaBdGuB3uQsMjOE2nb8eCe7YZIxbt9jaGyQGwZ0iwyiN98CRMXB4uKqwvtkxiX8fll-2epKQGMCHUj5FYjB0LGhzRe_fMQ";
    let jwks = json!({ "keys": [{ "kty": "RSA", "kid": "rs-1", "e": "AQAB", "n": "wKCbHDtC_9SyMYm8H_ouizr03NDnKKpNQp9C7E7L--Yu8kVNad-1eP20dcg5n2YTi12z1ciPqSQZGaHUFX6pKimQ90ucN4H5g0aUOVU_01s9WowCvkG_XAVypr2a1VhMol1eEBTvXokK706IOHZ5JpFx73QrQblrGkZqKpNIK2L3QUZtgS9UhEnRoMbJj_HPHHkVJ4-HbLHqN38R3Ru1bL4tZaIy-uJ2IHvyDL-XKlVOFc9xM86Cnc8nn2akdduvAvC6NjS_3wE_AP4GORdpNR0xPpoZDcO5zJi1njy8TQx643RDnsAg_Rbr-XV7ilySUUDmYzrP-ZLU43WP82DbpQ" }] });
    let check = |token: &str, jwks: &Value| {
        verify_id_token(
            token,
            jwks,
            "https://issuer.test",
            "oaiapp_rs",
            "nonce-rs",
            1_700_000_000,
        )
    };
    assert_eq!(check(TOKEN, &jwks).as_deref(), Some("user-rs"));
    // A changed payload, another key and no signature are all refused.
    let parts: Vec<&str> = TOKEN.split('.').collect();
    let other = URL_SAFE_NO_PAD.encode(
        r#"{"iss":"https://issuer.test","aud":["oaiapp_rs"],"exp":4102444800,"nonce":"nonce-rs","sub":"someone"}"#,
    );
    assert_eq!(
        check(&format!("{}.{other}.{}", parts[0], parts[2]), &jwks),
        None
    );
    let mut wrong = jwks.clone();
    wrong["keys"][0]["kid"] = json!("rs-2");
    assert_eq!(check(TOKEN, &wrong), None);
    let none = URL_SAFE_NO_PAD.encode(r#"{"alg":"none"}"#);
    assert_eq!(check(&format!("{none}.{}.", parts[1]), &jwks), None);
}
