//! "Sign in with ChatGPT" through the settings store and inference, with the
//! real provider runner against a local stand-in for OpenAI.

use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::AtomicUsize;

use axum::body::Bytes;
use axum::extract::State;
use axum::http::{HeaderMap, StatusCode, Uri};
use axum::response::IntoResponse;
use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use pirc_llm::types::CHATGPT_USAGE_LIMIT_MESSAGE;
use pirc_protocol::{InferenceRequest, ModelApi, StopReason};
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair};

use super::*;
use crate::safe_inference_error;

const PROVIDER: &str = "oauth:openai-codex";
/// Models of the catalog: the first is listed by the fake account.
const LISTED: &str = "gpt-6-sol";
const LATER: &str = "gpt-6-luna";

struct Script {
    base: String,
    nonce: String,
    scope: String,
    /// The lifetime of the next access tokens.
    expires_in: u64,
    /// Numbers the issued tokens.
    issued: u32,
    token_error: Option<(u16, Value)>,
    revoke: u16,
    models: (u16, Vec<&'static str>),
    response: (u16, String),
    /// `(path, authorization, body)`.
    requests: Vec<(String, String, String)>,
}

#[derive(Clone)]
struct Fake {
    script: Arc<Mutex<Script>>,
    key: Arc<(EcdsaKeyPair, SystemRandom)>,
}

impl Fake {
    fn set(&self, change: impl FnOnce(&mut Script)) {
        change(&mut self.script.lock().unwrap());
    }

    fn requests(&self, path: &str) -> Vec<(String, String)> {
        self.script
            .lock()
            .unwrap()
            .requests
            .iter()
            .filter(|(seen, ..)| seen == path)
            .map(|(_, authorization, body)| (authorization.clone(), body.clone()))
            .collect()
    }

    fn id_token(&self, script: &Script) -> String {
        let head = json!({ "alg": "ES256", "kid": "k" });
        let claims = json!({ "iss": script.base, "aud": "oaiapp_1", "sub": "user-1",
            "exp": crate::stream::now_ms() / 1000 + 3600, "nonce": script.nonce });
        let message = format!(
            "{}.{}",
            URL_SAFE_NO_PAD.encode(head.to_string()),
            URL_SAFE_NO_PAD.encode(claims.to_string())
        );
        let (key, random) = &*self.key;
        let signature = key.sign(random, message.as_bytes()).unwrap();
        format!("{message}.{}", URL_SAFE_NO_PAD.encode(signature.as_ref()))
    }
}

async fn serve(
    State(fake): State<Fake>,
    uri: Uri,
    headers: HeaderMap,
    body: Bytes,
) -> axum::response::Response {
    let path = uri.path().to_owned();
    let authorization = headers
        .get("authorization")
        .and_then(|value| value.to_str().ok())
        .unwrap_or_default()
        .to_owned();
    let body = String::from_utf8_lossy(&body).into_owned();
    if path == "/api/accounts/oauth/token" {
        // Long enough for a second caller to arrive during a refresh.
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    let mut script = fake.script.lock().unwrap();
    script
        .requests
        .push((path.clone(), authorization, body.clone()));
    let reply = |status: u16, value: Value| {
        (
            StatusCode::from_u16(status).unwrap(),
            [("content-type", "application/json")],
            value.to_string(),
        )
            .into_response()
    };
    let base = script.base.clone();
    match path.as_str() {
        "/.well-known/openid-configuration" => reply(
            200,
            json!({ "jwks_uri": format!("{base}/jwks"),
                "revocation_endpoint": format!("{base}/revoke") }),
        ),
        "/jwks" => {
            let point = fake.key.0.public_key().as_ref();
            reply(
                200,
                json!({ "keys": [{ "kty": "EC", "kid": "k",
                    "x": URL_SAFE_NO_PAD.encode(&point[1..33]),
                    "y": URL_SAFE_NO_PAD.encode(&point[33..]) }] }),
            )
        }
        "/api/accounts/oauth/token" => {
            if let Some((status, error)) = &script.token_error {
                return reply(*status, error.clone());
            }
            script.issued += 1;
            let n = script.issued;
            reply(
                200,
                json!({ "access_token": format!("access-{n}"),
                    "refresh_token": format!("refresh-{n}"),
                    "id_token": fake.id_token(&script),
                    "scope": script.scope, "expires_in": script.expires_in }),
            )
        }
        "/revoke" => StatusCode::from_u16(script.revoke).unwrap().into_response(),
        "/v1/models" => {
            let (status, ids) = script.models.clone();
            let models: Vec<Value> = ids
                .iter()
                .map(|id| {
                    json!({ "slug": id, "display_name": format!("Listed {id}"),
                    "visibility": "list" })
                })
                .collect();
            reply(status, json!({ "models": models }))
        }
        "/v1/responses" => {
            let (status, body) = script.response.clone();
            (
                StatusCode::from_u16(status).unwrap(),
                [("content-type", "text/event-stream")],
                body,
            )
                .into_response()
        }
        _ => StatusCode::NOT_FOUND.into_response(),
    }
}

async fn fake() -> (Fake, Endpoints) {
    let random = SystemRandom::new();
    let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &random).unwrap();
    let key = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8.as_ref(), &random)
        .unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let completed = format!(
        "data: {}\n\n",
        json!({ "type": "response.completed", "response": { "status": "completed" } })
    );
    let fake = Fake {
        script: Arc::new(Mutex::new(Script {
            base: base.clone(),
            nonce: String::new(),
            scope: pirc_llm::oauth::chatgpt::SCOPE.to_owned(),
            expires_in: 3600,
            issued: 0,
            token_error: None,
            revoke: 200,
            models: (200, vec![LISTED, "not-in-the-catalog"]),
            response: (200, completed),
            requests: Vec::new(),
        })),
        key: Arc::new((key, random)),
    };
    let app = axum::Router::new().fallback(serve).with_state(fake.clone());
    tokio::spawn(async move { axum::serve(listener, app).await });
    let endpoints = Endpoints {
        chatgpt_authorize: "https://auth.example/authorize".to_owned(),
        chatgpt_issuer: base.clone(),
        chatgpt_callback_port: 0,
        chatgpt_api: format!("{base}/v1"),
        ..Endpoints::default()
    };
    (fake, endpoints)
}

struct Store {
    service: Arc<BackendService>,
    /// Calls of the change hook, then of the catalog hook.
    changes: Arc<AtomicUsize>,
    catalogs: Arc<AtomicUsize>,
}

fn open(dir: &Path, endpoints: &Endpoints) -> Store {
    let options = BackendOptions {
        endpoints: endpoints.clone(),
        ..BackendOptions::default()
    };
    let baseline: Models = serde_json::from_value(json!({ "providers": {} })).unwrap();
    let service = BackendService::open_with(dir, baseline, options).unwrap();
    let changes = Arc::new(AtomicUsize::new(0));
    let catalogs = Arc::new(AtomicUsize::new(0));
    let count = changes.clone();
    service.set_on_change(move || {
        count.fetch_add(1, Ordering::SeqCst);
    });
    let count = catalogs.clone();
    service.set_on_catalog(move || {
        count.fetch_add(1, Ordering::SeqCst);
    });
    Store {
        service,
        changes,
        catalogs,
    }
}

/// The stored file, checked against what a Gateway from before the official
/// sign-in takes: no other top-level key, and every account with `access`,
/// `refresh` and `expires`.
fn stored(dir: &Path) -> Value {
    let file: Value =
        serde_json::from_slice(&std::fs::read(dir.join("backends/settings.json")).unwrap())
            .unwrap();
    for key in file.as_object().unwrap().keys() {
        assert!(
            ["version", "providers", "oauth", "defaultModel"].contains(&key.as_str()),
            "{key}"
        );
    }
    for record in file["oauth"].as_object().unwrap().values() {
        assert!(!record["access"].as_str().unwrap().is_empty());
        assert!(!record["refresh"].as_str().unwrap().is_empty());
        assert!(record["expires"].as_f64().unwrap().is_finite());
    }
    file
}

fn account(store: &Store) -> Value {
    store.service.snapshot()["oauthProviders"]
        .as_array()
        .unwrap()
        .iter()
        .find(|account| account["id"] == "openai-codex")
        .unwrap()
        .clone()
}

fn offered(store: &Store) -> Vec<String> {
    store
        .service
        .models()
        .providers
        .get(PROVIDER)
        .map(|provider| provider.models.iter().map(|m| m.id.clone()).collect())
        .unwrap_or_default()
}

fn params(url: &str) -> HashMap<String, String> {
    reqwest::Url::parse(url)
        .unwrap()
        .query_pairs()
        .into_owned()
        .collect()
}

/// Start a sign-in and wait for its address and paste prompt.
async fn start(store: &Store, new_account: bool) -> (String, String, HashMap<String, String>) {
    let view = store
        .service
        .start_auth("me", "openai-codex", false, new_account)
        .unwrap();
    let id = view["id"].as_str().unwrap().to_owned();
    for _ in 0..400 {
        let view = store.service.auth_status("me", &id).unwrap();
        if let Some(prompt) = view["prompts"][0]["id"].as_str() {
            let auth = params(view["auth"]["url"].as_str().unwrap());
            return (id, prompt.to_owned(), auth);
        }
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    panic!("no prompt");
}

async fn finished(store: &Store, id: &str) -> Value {
    for _ in 0..1000 {
        let view = store.service.auth_status("me", id).unwrap();
        if view["status"] != "pending" {
            return view;
        }
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    panic!("the sign-in did not end");
}

/// Sign in by pasting the callback address, as from another machine.
async fn sign_in(store: &Store, fake: &Fake) -> Value {
    let (id, prompt, auth) = start(store, false).await;
    fake.set(|script| script.nonce = auth["nonce"].clone());
    let callback = format!(
        "{}?code=the-code&state={}&client_id=oaiapp_1",
        auth["redirect_uri"], auth["state"]
    );
    store
        .service
        .auth_input("me", &id, &prompt, Some(&callback))
        .unwrap();
    finished(store, &id).await
}

async fn infer(store: &Store, model: &str) -> pirc_protocol::AssistantMessage {
    let request: InferenceRequest = serde_json::from_value(json!({
        "providerName": PROVIDER, "modelId": model, "systemPrompt": "s",
        "messages": [{ "role": "user", "content": "hi", "timestamp": 1 }],
        "tools": [], "thinking": "low", "sessionId": "session-1", "maxTokens": 100 }))
    .unwrap();
    Inference::with_cache_retention(true)
        .run(store.service.as_ref(), &request, "node", &mut |_, _| {})
        .await
}

fn write_old_sign_in(dir: &Path) {
    std::fs::create_dir_all(dir.join("backends")).unwrap();
    std::fs::write(
        dir.join("backends/settings.json"),
        json!({ "version": 1, "providers": {}, "oauth": { "openai-codex": {
            "access": "old-access", "refresh": "old-refresh",
            "expires": crate::stream::now_ms() + 3_600_000, "accountId": "acct",
            "textVerbosity": "high" } } })
        .to_string(),
    )
    .unwrap();
}

#[tokio::test]
async fn an_old_sign_in_keeps_working_until_the_official_one_replaces_it() {
    let (fake, endpoints) = fake().await;
    let dir = tempfile::tempdir().unwrap();
    write_old_sign_in(dir.path());
    let store = open(dir.path(), &endpoints);

    let before = account(&store);
    assert_eq!(before["connected"], true);
    assert_eq!(before["legacySignIn"], true);
    assert_eq!(before["officialSignIn"], true);
    assert_eq!(before["registered"], false);
    let catalog = crate::catalog::catalog_models("openai-codex");
    let old = store
        .service
        .resolve(PROVIDER, &catalog[0].id)
        .await
        .unwrap();
    assert_eq!(old.api_key.as_deref(), Some("old-access"));
    assert_eq!(
        old.model.base_url.as_deref(),
        Some("https://chatgpt.com/backend-api")
    );
    assert!(!old.provider.compat.contains_key(account::PLAN_COMPAT));
    assert_eq!(offered(&store).len(), catalog.len());

    let view = sign_in(&store, &fake).await;
    assert_eq!(view["status"], "succeeded", "{view}");
    assert_eq!(store.changes.load(Ordering::SeqCst), 1);
    let file = stored(dir.path());
    assert!(file["oauth"].get("openai-codex").is_none());
    let record = &file["oauth"]["openai-chatgpt"];
    assert_eq!(record["method"], "chatgpt");
    assert_eq!(record["clientId"], "oaiapp_1");
    assert_eq!(record["access"], "access-1");
    assert_eq!(record["refresh"], "refresh-1");
    assert_eq!(record["textVerbosity"], "high");
    assert!(record["hostId"].as_str().unwrap().starts_with("urn:uuid:"));

    let after = account(&store);
    assert_eq!(after["connected"], true);
    assert_eq!(after["legacySignIn"], false);
    assert_eq!(after["registered"], true);
    assert_eq!(after["textVerbosity"], "high");
    assert_eq!(after["modelCount"], 1);
    assert_eq!(offered(&store), [LISTED]);
    let shown = &store.service.models().providers[PROVIDER].models[0];
    assert_eq!(shown.name.as_deref(), Some("Listed gpt-6-sol"));
    assert_eq!(shown.api, Some(ModelApi::OpenaiCodexResponses));

    // Nothing secret is published or shown with the session.
    let published = format!(
        "{}{}{view}",
        serde_json::to_string(&store.service.models()).unwrap(),
        store.service.snapshot()
    );
    for secret in [
        "access-1",
        "refresh-1",
        "the-code",
        "eyJ",
        "oaiapp_1",
        "urn:uuid",
    ] {
        assert!(!published.contains(secret), "{secret}");
    }

    // Requests go to the official endpoint, without the fields it refuses.
    let reply = infer(&store, LISTED).await;
    assert_eq!(
        reply.stop_reason,
        StopReason::Stop,
        "{:?}",
        reply.error_message
    );
    assert_eq!(reply.api, "openai-responses");
    let (authorization, body) = fake.requests("/v1/responses").remove(0);
    assert_eq!(authorization, "Bearer access-1");
    let body: Value = serde_json::from_str(&body).unwrap();
    assert_eq!(body["text"]["verbosity"], "high");
    assert_eq!(body["store"], false);
    for field in [
        "background",
        "conversation",
        "max_output_tokens",
        "max_tool_calls",
        "metadata",
        "moderation",
        "multi_agent",
        "previous_response_id",
        "prompt",
        "prompt_cache_retention",
        "safety_identifier",
        "temperature",
        "top_logprobs",
        "top_p",
        "truncation",
        "user",
    ] {
        assert!(body.get(field).is_none(), "{field}");
    }

    // The next sign-in returns to the same client and host.
    let (id, _, auth) = start(&store, false).await;
    assert_eq!(auth["client_id"], "oaiapp_1");
    assert_eq!(
        auth["ext_agent_host_id"],
        record["hostId"].as_str().unwrap()
    );
    assert!(auth.contains_key("id_token_hint"));
    store.service.cancel_auth("me", &id).unwrap();
    // Another account registers its own, from the same host.
    let (id, _, auth) = start(&store, true).await;
    assert_eq!(auth["client_id"], "dynamic_agent_client");
    assert_eq!(
        auth["ext_agent_host_id"],
        record["hostId"].as_str().unwrap()
    );
    assert!(!auth.contains_key("id_token_hint"));
    store.service.cancel_auth("me", &id).unwrap();
}

#[tokio::test]
async fn refreshes_once_rotates_and_ends_the_session_when_openai_does() {
    let (fake, endpoints) = fake().await;
    let dir = tempfile::tempdir().unwrap();
    let store = open(dir.path(), &endpoints);
    // Access tokens that end within a minute are renewed before each use.
    fake.set(|script| script.expires_in = 30);
    assert_eq!(sign_in(&store, &fake).await["status"], "succeeded");
    fake.set(|script| script.expires_in = 3600);

    let (first, second) = tokio::join!(
        store.service.resolve(PROVIDER, LISTED),
        store.service.resolve(PROVIDER, LISTED)
    );
    assert_eq!(first.unwrap().api_key.as_deref(), Some("access-2"));
    assert_eq!(second.unwrap().api_key.as_deref(), Some("access-2"));
    let refreshes: Vec<String> = fake
        .requests("/api/accounts/oauth/token")
        .into_iter()
        .map(|(_, body)| body)
        .filter(|body| body.contains("grant_type=refresh_token"))
        .collect();
    assert_eq!(refreshes.len(), 1);
    assert!(refreshes[0].contains("refresh_token=refresh-1"));
    assert!(refreshes[0].contains("client_id=oaiapp_1"));
    assert_eq!(
        stored(dir.path())["oauth"]["openai-chatgpt"]["refresh"],
        "refresh-2"
    );

    // A service problem keeps the session.
    fake.set(|script| {
        script.expires_in = 30;
        script.token_error = Some((500, json!({ "error": "server_error" })));
    });
    let expire = || {
        let mut inner = store.service.lock();
        let mut next = inner.state.clone();
        next.oauth[account::ACCOUNT].insert("expires".to_owned(), json!(1));
        store.service.commit(&mut inner, next).unwrap();
    };
    expire();
    let error = store.service.resolve(PROVIDER, LISTED).await.err().unwrap();
    assert_eq!(error, account::RENEWAL_FAILED);
    assert_eq!(safe_inference_error(&error), error);
    assert_eq!(
        stored(dir.path())["oauth"]["openai-chatgpt"]["refresh"],
        "refresh-2"
    );

    fake.set(|script| {
        script.token_error = Some((400, json!({ "error": "refresh_token_reused" })));
    });
    let reply = infer(&store, LISTED).await;
    assert_eq!(reply.stop_reason, StopReason::Error);
    assert_eq!(reply.error_message.as_deref(), Some(account::SESSION_ENDED));
    assert_eq!(store.catalogs.load(Ordering::SeqCst), 1);
    let record = stored(dir.path())["oauth"]["openai-chatgpt"].clone();
    assert_eq!(record["access"], "signed-out");
    assert_eq!(record["refresh"], "signed-out");
    assert_eq!(record["clientId"], "oaiapp_1");
    assert!(!record.to_string().contains("refresh-2"));
    let shown = account(&store);
    assert_eq!(shown["connected"], false);
    assert_eq!(shown["signInEnded"], true);
    // Its models stay, so that whoever uses them is told why.
    assert_eq!(offered(&store), [LISTED]);
    let calls = fake.requests("/api/accounts/oauth/token").len();
    let error = store.service.resolve(PROVIDER, LISTED).await.err().unwrap();
    assert_eq!(error, account::SESSION_ENDED);
    assert_eq!(fake.requests("/api/accounts/oauth/token").len(), calls);

    // A new sign-in brings it back.
    fake.set(|script| {
        script.token_error = None;
        script.expires_in = 3600;
    });
    assert_eq!(sign_in(&store, &fake).await["status"], "succeeded");
    assert_eq!(account(&store)["connected"], true);
}

#[tokio::test]
async fn sign_out_revokes_and_says_when_that_was_not_confirmed() {
    let (fake, endpoints) = fake().await;
    let dir = tempfile::tempdir().unwrap();
    let store = open(dir.path(), &endpoints);
    for (status, confirmed) in [(200, true), (400, false)] {
        assert_eq!(sign_in(&store, &fake).await["status"], "succeeded");
        fake.set(|script| script.revoke = status);
        let refresh = stored(dir.path())["oauth"]["openai-chatgpt"]["refresh"]
            .as_str()
            .unwrap()
            .to_owned();
        store
            .service
            .set_default(&json!({ "provider": PROVIDER, "id": LISTED }))
            .unwrap();
        assert_eq!(
            store.service.remove_provider(PROVIDER).await.unwrap(),
            Some(confirmed)
        );
        let (_, body) = fake.requests("/revoke").pop().unwrap();
        assert!(body.contains(&format!("token={refresh}")), "{body}");
        assert!(body.contains("token_type_hint=refresh_token"));
        assert!(body.contains("client_id=oaiapp_1"));
        let file = stored(dir.path());
        assert!(file.get("defaultModel").is_none());
        let record = &file["oauth"]["openai-chatgpt"];
        assert_eq!(record["access"], "signed-out");
        assert_eq!(record["clientId"], "oaiapp_1");
        assert!(record.get("models").is_none());
        assert_eq!(account(&store)["connected"], false);
        assert_eq!(account(&store)["signInEnded"], false);
        assert!(offered(&store).is_empty());
    }
    // Nothing left to revoke.
    assert_eq!(store.service.remove_provider(PROVIDER).await.unwrap(), None);
}

#[tokio::test]
async fn a_sign_in_without_plan_use_keeps_only_the_registration() {
    let (fake, endpoints) = fake().await;
    let dir = tempfile::tempdir().unwrap();
    let store = open(dir.path(), &endpoints);
    fake.set(|script| script.scope = "openid offline_access".to_owned());
    let view = sign_in(&store, &fake).await;
    assert_eq!(view["status"], "failed");
    assert_eq!(view["errorCode"], "plan_not_granted");
    assert!(!view.to_string().contains("access-1"));
    assert_eq!(account(&store)["connected"], false);
    assert_eq!(account(&store)["registered"], true);
    let record = stored(dir.path())["oauth"]["openai-chatgpt"].clone();
    assert_eq!(record["access"], "signed-out");
    assert!(offered(&store).is_empty());
    let (id, _, auth) = start(&store, false).await;
    assert_eq!(auth["client_id"], "oaiapp_1");
    assert_eq!(auth["prompt"], "consent");
    store.service.cancel_auth("me", &id).unwrap();
}

#[tokio::test]
async fn the_model_list_is_replaced_only_by_a_good_read() {
    let (fake, endpoints) = fake().await;
    let dir = tempfile::tempdir().unwrap();
    let store = open(dir.path(), &endpoints);
    assert_eq!(sign_in(&store, &fake).await["status"], "succeeded");
    for failed in [(500, vec![LATER]), (200, vec![]), (200, vec!["unknown"])] {
        fake.set(|script| script.models = failed);
        store.service.read_models().await;
        assert_eq!(offered(&store), [LISTED]);
    }
    assert_eq!(store.catalogs.load(Ordering::SeqCst), 0);
    fake.set(|script| script.models = (200, vec![LISTED, LATER]));
    store.service.read_models().await;
    assert_eq!(offered(&store), [LISTED, LATER]);
    assert_eq!(store.catalogs.load(Ordering::SeqCst), 1);
    // The same list again changes nothing, and requests are not cancelled.
    store.service.read_models().await;
    assert_eq!(store.catalogs.load(Ordering::SeqCst), 1);
    assert_eq!(store.changes.load(Ordering::SeqCst), 1);
    // A restart keeps the list.
    let reopened = open(dir.path(), &endpoints);
    assert_eq!(offered(&reopened), [LISTED, LATER]);
}

#[tokio::test]
async fn a_reached_plan_limit_is_told_in_words_and_asked_once() {
    let (fake, endpoints) = fake().await;
    let dir = tempfile::tempdir().unwrap();
    let store = open(dir.path(), &endpoints);
    assert_eq!(sign_in(&store, &fake).await["status"], "succeeded");
    fake.set(|script| {
        script.response = (
            429,
            json!({ "error": { "code": "subscription_sharing_usage_limit_exceeded" } }).to_string(),
        );
    });
    let reply = infer(&store, LISTED).await;
    assert_eq!(reply.stop_reason, StopReason::Error);
    assert_eq!(
        reply.error_message.as_deref(),
        Some(CHATGPT_USAGE_LIMIT_MESSAGE)
    );
    assert_eq!(fake.requests("/v1/responses").len(), 1);
    // The session stays.
    assert_eq!(account(&store)["connected"], true);
}
