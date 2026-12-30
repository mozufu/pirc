//! Ported from `backend-auth.test.ts` and `backend-discovery.test.ts`
//! (the store, presets and probes; logins are tested with the OAuth flows).

use std::sync::atomic::AtomicUsize;

use super::*;

const SECRET: &str = "fake-secret-token";

fn baseline() -> Models {
    serde_json::from_value(json!({
        "providers": { "file": {
            "api": "openai-chat", "baseUrl": "https://file-backend.example/v1",
            "apiKey": "file-secret", "headers": { "authorization": "file-header-secret" },
            "compat": {}, "models": [{ "id": "file-model", "contextWindow": 1000,
                "maxTokens": 100, "reasoning": false, "input": ["text"], "compat": {} }],
        } },
        "defaultModel": { "provider": "file", "id": "file-model" },
    }))
    .unwrap()
}

fn service(dir: &Path) -> (Arc<BackendService>, Arc<AtomicUsize>) {
    service_with(dir, BackendOptions::default())
}

fn service_with(dir: &Path, options: BackendOptions) -> (Arc<BackendService>, Arc<AtomicUsize>) {
    let service = BackendService::open_with(dir, baseline(), options).unwrap();
    let changes = Arc::new(AtomicUsize::new(0));
    let counter = changes.clone();
    service.set_on_change(move || {
        counter.fetch_add(1, Ordering::SeqCst);
    });
    (service, changes)
}

async fn resolve(service: &BackendService, provider: &str, model: &str) -> Resolved {
    service.resolve(provider, model).await.unwrap()
}

#[tokio::test]
async fn persists_ui_backends_privately_and_keys_are_write_only() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, changes) = service(dir.path());
    let lan = |key: Option<&str>| {
        let mut body = json!({ "api": "openai-completions", "baseUrl": "http://192.168.1.5:8080/v1",
            "models": [{ "id": "local-model" }] });
        if let Some(key) = key {
            body["apiKey"] = json!(key);
        }
        body
    };
    backends
        .save_provider("lan", &lan(Some("ui-secret")), true)
        .unwrap();
    let model = json!({ "api": "openai-chat", "baseUrl": "https://x.example",
        "models": [{ "id": "m" }] });
    assert_eq!(
        backends.save_provider("file", &model, true).unwrap_err(),
        conflict("File-managed backends are read-only")
    );
    let mut credentials = model.clone();
    credentials["baseUrl"] = json!("https://u:p@x.example");
    assert_eq!(
        backends
            .save_provider("bad", &credentials, true)
            .unwrap_err(),
        refused_url()
    );
    let mut command = model.clone();
    command["apiKeyCommand"] = json!(["cat"]);
    assert!(backends.save_provider("cmd", &command, true).is_err());
    assert_eq!(
        backends.save_provider("lan", &model, true).unwrap_err(),
        conflict("Backend ID already exists")
    );
    assert_eq!(
        backends.save_provider("nope", &model, false).unwrap_err(),
        not_found()
    );
    assert_eq!(
        backends
            .save_provider("default-model", &model, true)
            .unwrap_err(),
        invalid("Invalid backend ID")
    );
    // Omitting the key keeps it; an empty string clears it.
    backends.save_provider("lan", &lan(None), false).unwrap();
    assert_eq!(
        resolve(&backends, "lan", "local-model")
            .await
            .api_key
            .as_deref(),
        Some("ui-secret")
    );
    let file = dir.path().join("backends/settings.json");
    let mode = |path: &Path| fs::metadata(path).unwrap().permissions().mode() & 0o777;
    assert_eq!(mode(&file), 0o600);
    assert_eq!(mode(file.parent().unwrap()), 0o700);
    let snapshot = backends.snapshot();
    assert!(!snapshot.to_string().contains("ui-secret"));
    let view = snapshot["providers"]
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["id"] == "lan")
        .unwrap()
        .clone();
    assert_eq!(view["source"], "ui");
    assert_eq!(view["hasApiKey"], true);
    assert_eq!(view["baseUrl"], "http://192.168.1.5:8080/v1");
    backends
        .save_provider("lan", &lan(Some("")), false)
        .unwrap();
    assert_eq!(resolve(&backends, "lan", "local-model").await.api_key, None);
    backends
        .set_default(&json!({ "provider": "lan", "id": "local-model" }))
        .unwrap();
    assert_eq!(
        backends.models().default_model.unwrap().provider,
        "lan".to_owned()
    );
    assert_eq!(changes.load(Ordering::SeqCst), 4);
    assert_eq!(
        backends
            .set_default(&json!({ "provider": "lan", "id": "other" }))
            .unwrap_err(),
        invalid("Model is not configured")
    );
    assert_eq!(
        backends
            .set_default(&json!({ "provider": "lan", "id": "local-model", "x": 1 }))
            .unwrap_err(),
        invalid_settings()
    );
    // Survives a restart; deleting a backend drops a default that pointed to it.
    drop(backends);
    let (reopened, _) = service(dir.path());
    assert_eq!(
        reopened.models().default_model.unwrap().provider,
        "lan".to_owned()
    );
    reopened.delete_provider("lan").unwrap();
    assert_eq!(reopened.models().default_model, baseline().default_model);
    assert!(!fs::read_to_string(&file).unwrap().contains("lan"));
    assert_eq!(reopened.delete_provider("lan").unwrap_err(), not_found());
    assert_eq!(
        reopened.delete_provider("file").unwrap_err(),
        conflict("File-managed backends are read-only")
    );
    assert_eq!(
        reopened.delete_provider("oauth:nope").unwrap_err(),
        not_found()
    );
    reopened.delete_provider("oauth:openai-codex").unwrap();
    // No temporary files are left behind.
    let names: Vec<_> = fs::read_dir(file.parent().unwrap())
        .unwrap()
        .map(|entry| entry.unwrap().file_name())
        .collect();
    assert_eq!(names, ["settings.json"]);
}

#[tokio::test]
async fn keeps_opencode_go_and_the_saved_key_across_restarts() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let input = json!({ "api": "openai-completions", "baseUrl": "https://proxy.example/v1",
        "models": [{ "id": "glm" }], "opencodeGo": true });
    let mut with_key = input.clone();
    with_key["apiKey"] = json!(SECRET);
    backends.save_provider("go", &with_key, true).unwrap();
    assert_eq!(backends.snapshot()["providers"][0]["opencodeGo"], true);
    drop(backends);
    let (reopened, _) = service(dir.path());
    assert_eq!(
        resolve(&reopened, "go", "glm").await.provider.opencode_go,
        Some(true)
    );
    let mut off = input;
    off["opencodeGo"] = json!(false);
    reopened.save_provider("go", &off, false).unwrap();
    let resolved = resolve(&reopened, "go", "glm").await;
    assert_eq!(resolved.provider.opencode_go, Some(false));
    assert_eq!(resolved.api_key.as_deref(), Some(SECRET));
}

#[test]
fn lists_every_login_without_leaking_file_credentials() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let snapshot = backends.snapshot();
    let ids: Vec<_> = snapshot["oauthProviders"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["github-copilot", "openai-codex"]);
    assert_eq!(snapshot["oauthProviders"][0]["requiresPolicyConsent"], true);
    assert_eq!(snapshot["oauthProviders"][0]["usesCallbackServer"], false);
    assert_eq!(snapshot["oauthProviders"][1]["usesCallbackServer"], true);
    let providers = snapshot["providers"].as_array().unwrap();
    assert_eq!(providers.len(), 1);
    assert_eq!(providers[0]["source"], "file");
    assert_eq!(providers[0]["readOnly"], true);
    assert_eq!(providers[0]["hasApiKey"], true);
    assert!(providers[0].get("baseUrl").is_none());
    let text = format!(
        "{snapshot}{}",
        serde_json::to_string(&backends.models()).unwrap()
    );
    for secret in ["file-secret", "file-header-secret", "file-backend.example"] {
        assert!(!text.contains(secret), "{secret}");
    }
}

#[tokio::test]
async fn saving_from_a_preset_keeps_catalog_metadata_gateway_side() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let known = "deepseek/deepseek-v4-flash";
    backends
        .save_provider(
            "router",
            &json!({ "api": "openai-completions", "baseUrl": "https://openrouter.ai/api/v1",
                "apiKey": SECRET, "preset": "openrouter",
                "models": [{ "id": known }, { "id": "vendor/custom" }] }),
            true,
        )
        .unwrap();
    let resolved = resolve(&backends, "router", known).await;
    assert_eq!(resolved.provider.pi_provider.as_deref(), Some("openrouter"));
    assert_eq!(resolved.model.compat["thinkingFormat"], "openrouter");
    assert!(resolved.model.thinking_level_map.is_some());
    assert!(
        resolve(&backends, "router", "vendor/custom")
            .await
            .model
            .compat
            .is_empty()
    );
    let snapshot = backends.snapshot();
    assert_eq!(snapshot["providers"][0]["preset"], "openrouter");
    assert!(!snapshot.to_string().contains("thinkingFormat"));
    assert!(!snapshot.to_string().contains(SECRET));
    // Editing without the preset drops the catalog metadata.
    backends
        .save_provider(
            "router",
            &json!({ "api": "openai-completions", "baseUrl": "https://openrouter.ai/api/v1",
                "models": [{ "id": known }] }),
            false,
        )
        .unwrap();
    let plain = resolve(&backends, "router", known).await;
    assert_eq!(plain.provider.pi_provider, None);
    assert!(plain.model.compat.is_empty());
    assert_eq!(plain.api_key.as_deref(), Some(SECRET));
    for preset in ["ollama", "github-copilot", "nope"] {
        let body = json!({ "api": "openai-completions", "baseUrl": "https://a.example",
            "preset": preset, "models": [{ "id": "m" }] });
        assert_eq!(
            backends
                .save_provider(&format!("x-{preset}"), &body, true)
                .unwrap_err(),
            invalid("Unknown backend preset"),
            "{preset}"
        );
    }
    let mismatch = json!({ "api": "anthropic-messages", "baseUrl": "https://a.example",
        "preset": "openrouter", "models": [{ "id": "m" }] });
    assert_eq!(
        backends
            .save_provider("mismatch", &mismatch, true)
            .unwrap_err(),
        invalid("Unknown backend preset")
    );
}

/// Apps before this one save a preset's models with their IDs, names and
/// thinking alone.
#[tokio::test]
async fn omitted_limits_and_input_of_a_catalog_model_come_from_the_catalog() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let listed = catalog_models("openrouter")
        .iter()
        .find(|model| {
            model.max_tokens <= model.context_window / 2
                && model.max_tokens != 32_000
                && model.input == ["text", "image"]
        })
        .unwrap();
    // Its catalog output limit leaves no room for a request.
    let filled = catalog_models("xai")
        .iter()
        .find(|model| model.max_tokens >= model.context_window)
        .unwrap();
    let body = |preset: &str, base: &str, models: Value| {
        json!({ "api": "openai-completions", "baseUrl": base, "apiKey": SECRET,
            "preset": preset, "models": models })
    };
    backends
        .save_provider(
            "router",
            &body(
                "openrouter",
                "https://openrouter.ai/api/v1",
                json!([{ "id": listed.id }, { "id": "vendor/custom" },
                    { "id": "vendor/small", "contextWindow": 8192 }]),
            ),
            true,
        )
        .unwrap();
    let limits = |model: Model| (model.context_window, model.max_tokens, model.input);
    let text = || vec!["text".to_owned()];
    assert_eq!(
        limits(resolve(&backends, "router", &listed.id).await.model),
        (
            listed.context_window,
            listed.max_tokens,
            listed.input.clone()
        )
    );
    // A model the catalog does not have takes the defaults as before, but
    // never an output limit that fills its window.
    assert_eq!(
        limits(resolve(&backends, "router", "vendor/custom").await.model),
        (200_000, 32_000, text())
    );
    assert_eq!(
        limits(resolve(&backends, "router", "vendor/small").await.model),
        (8192, 2048, text())
    );

    // What the body says is kept.
    backends
        .save_provider(
            "router",
            &body(
                "openrouter",
                "https://openrouter.ai/api/v1",
                json!([{ "id": listed.id, "contextWindow": 9000, "maxTokens": 9000,
                    "input": ["text"] }]),
            ),
            false,
        )
        .unwrap();
    assert_eq!(
        limits(resolve(&backends, "router", &listed.id).await.model),
        (9000, 9000, text())
    );

    let mut grok = body("xai", &filled.base_url, json!([{ "id": filled.id }]));
    grok["api"] = json!(filled.api);
    backends.save_provider("grok", &grok, true).unwrap();
    let model = resolve(&backends, "grok", &filled.id).await.model;
    assert_eq!(
        (model.context_window, model.max_tokens),
        (filled.context_window, 32_000)
    );
}

/// The app adds a local server with its wire API and base URL alone: the
/// local presets have no catalog, and the server needs no key.
#[tokio::test]
async fn a_local_server_is_added_without_a_preset_or_a_key() {
    use axum::extract::State;
    use axum::http::{HeaderMap, Uri, header};

    type Seen = Arc<std::sync::Mutex<Vec<(String, String)>>>;
    let seen = Seen::default();
    let app = axum::Router::new()
        .fallback(
            |State(seen): State<Seen>, uri: Uri, headers: HeaderMap| async move {
                let authorization = headers
                    .get(header::AUTHORIZATION)
                    .and_then(|value| value.to_str().ok())
                    .unwrap_or("")
                    .to_owned();
                seen.lock()
                    .unwrap()
                    .push((uri.path().to_owned(), authorization));
                if uri.path() == "/v1/models" {
                    return (
                        [(header::CONTENT_TYPE, "application/json")],
                        r#"{"object":"list","data":[{"id":"llama3:8b","object":"model"}]}"#,
                    );
                }
                (
                    [(header::CONTENT_TYPE, "text/event-stream")],
                    "data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"OK\"},\
                 \"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n",
                )
            },
        )
        .with_state(seen.clone());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move { axum::serve(listener, app).await });
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    // The presets' own host name, which a Gateway beside the server reaches.
    let form = json!({ "api": "openai-completions",
        "baseUrl": format!("http://localhost:{port}/v1") });

    let found = backends.discover(&form).await.unwrap();
    assert_eq!(
        found.iter().map(|m| m.to_json()).collect::<Vec<_>>(),
        [json!({ "id": "llama3:8b", "known": false })]
    );
    let mut probe = form.clone();
    probe["model"] = json!({ "id": "llama3:8b" });
    let tested = backends.test_provider(&probe).await.unwrap().tried.result;
    assert!(tested.ok, "{}", tested.message);
    let mut provider = form.clone();
    provider["models"] = json!([{ "id": "llama3:8b" }]);
    backends.save_provider("ollama", &provider, true).unwrap();

    let resolved = resolve(&backends, "ollama", "llama3:8b").await;
    assert_eq!(resolved.api_key, None);
    assert_eq!(resolved.provider.pi_provider, None);
    let snapshot = backends.snapshot();
    let view = &snapshot["providers"][0];
    // The app names it "Ollama" from the ID, which the Gateway sends as name.
    assert_eq!(
        (view["id"].as_str(), view["name"].as_str()),
        (Some("ollama"), Some("ollama"))
    );
    assert_eq!(view["hasApiKey"], false);
    assert!(view.get("preset").is_none());
    let seen = seen.lock().unwrap();
    let paths: Vec<_> = seen.iter().map(|(path, _)| path.as_str()).collect();
    assert_eq!(paths, ["/v1/models", "/v1/chat/completions"]);
    // No saved or typed key: discovery sends none, and the request sends the
    // placeholder a server without keys ignores.
    assert_eq!(seen[0].1, "");
    assert!(!seen[1].1.contains(SECRET), "{}", seen[1].1);
}

#[tokio::test]
async fn discovery_for_a_preset_puts_its_default_model_first() {
    let app = axum::Router::new().fallback(|| async {
        axum::Json(json!({ "data": [{ "id": "z" }, { "id": "gpt-6.2-sol" }, { "id": "a" }] }))
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, app).await });
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    for (preset, listed) in [
        (Some("openai"), ["gpt-6.2-sol", "a", "z"]),
        // No preset, and a preset whose default the endpoint does not list.
        (None, ["a", "gpt-6.2-sol", "z"]),
        (Some("anthropic"), ["a", "gpt-6.2-sol", "z"]),
    ] {
        let mut probe = json!({ "api": "openai-responses", "baseUrl": base });
        if let Some(preset) = preset {
            probe["preset"] = json!(preset);
        }
        let models = backends.discover(&probe).await.unwrap();
        let ids: Vec<_> = models.iter().map(|m| m.model.id.as_str()).collect();
        assert_eq!(ids, listed, "{preset:?}");
    }
}

#[tokio::test]
async fn an_opencode_model_is_saved_with_its_makers_thinking_settings() {
    use pirc_protocol::ThinkingLevel::{High, Low, Max, Medium, Minimal, Xhigh};

    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let preset = backends
        .presets()
        .iter()
        .find(|preset| preset.id == "opencode-go")
        .unwrap();
    let body = json!({ "api": preset.api, "baseUrl": preset.base_url, "apiKey": SECRET,
        "preset": "opencode-go",
        "models": [{ "id": "claude-haiku-5-5", "reasoning": true },
            { "id": "gpt-6-luna", "reasoning": true }] });
    backends.save_provider("go", &body, true).unwrap();

    let claude = resolve(&backends, "go", "claude-haiku-5-5").await.model;
    assert_eq!(claude.compat["forceAdaptiveThinking"], true);
    let gpt = resolve(&backends, "go", "gpt-6-luna").await.model;
    assert_eq!(
        gpt.thinking_level_map.as_ref().unwrap()["off"].as_deref(),
        Some("none")
    );
    for model in [claude, gpt] {
        assert_eq!(model.thinking_levels(), [Low, Medium, High, Xhigh, Max]);
        // A level chosen while the model offered it still has a request.
        assert_eq!(model.effective_thinking_level(Minimal), Some(Low));
    }
}

#[tokio::test]
async fn file_providers_win_and_baseline_reloads_notify() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, changes) = service(dir.path());
    backends
        .save_provider(
            "later",
            &json!({ "api": "openai-completions", "baseUrl": "https://ui.example",
                "apiKey": "ui-key", "models": [{ "id": "m" }] }),
            true,
        )
        .unwrap();
    let mut next = baseline();
    let mut shadow = next.providers["file"].clone();
    shadow.api_key = Some("file-key".to_owned());
    next.providers.insert("later".to_owned(), shadow);
    backends.set_baseline(next);
    assert_eq!(changes.load(Ordering::SeqCst), 2);
    let resolved = resolve(&backends, "later", "file-model").await;
    assert_eq!(resolved.api_key.as_deref(), Some("file-key"));
    let snapshot = backends.snapshot();
    let later = &snapshot["providers"][0];
    assert_eq!(
        (later["id"].as_str(), later["source"].as_str()),
        (Some("later"), Some("file"))
    );
    assert!(later.get("baseUrl").is_none());
    assert!(backends.resolve("oauth:openai-codex", "m").await.is_err());
    backends.close();
    assert_eq!(
        backends.save_provider("x", &json!({}), true).unwrap_err(),
        closed_error()
    );
    assert!(backends.resolve("file", "file-model").await.is_err());
}

#[test]
fn refuses_unreadable_or_invalid_stores() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("backends/settings.json");
    fs::create_dir_all(file.parent().unwrap()).unwrap();
    for (text, error) in [
        ("{", "Cannot read backend credential store"),
        (
            r#"{"version":2,"providers":{},"oauth":{}}"#,
            "Cannot read backend credential store",
        ),
        (
            r#"{"version":1,"providers":{},"oauth":{},"extra":1}"#,
            "Cannot read backend credential store",
        ),
        (
            r#"{"version":1,"providers":{},"oauth":{"openai-codex":{"access":"a"}}}"#,
            "Cannot read backend credential store",
        ),
        (
            r#"{"version":1,"providers":{"a":{"api":"openai-chat","baseUrl":"https://a","models":[]}},"oauth":{}}"#,
            "Cannot read backend credential store",
        ),
        (
            r#"{"version":1,"providers":{"a":{"api":"openai-chat","baseUrl":"nope","models":[{"id":"m"}]}},"oauth":{}}"#,
            "Cannot read backend credential store",
        ),
        (
            r#"{"version":1,"providers":{"bad id":{"api":"openai-chat","baseUrl":"https://a","models":[{"id":"m"}]}},"oauth":{}}"#,
            "Invalid backend credential store",
        ),
    ] {
        fs::write(&file, text).unwrap();
        assert_eq!(
            BackendService::open(dir.path(), baseline()).unwrap_err(),
            error,
            "{text}"
        );
    }
    fs::write(&file, r#"{"version":1,"oauth":{}}"#).unwrap();
    fs::set_permissions(&file, fs::Permissions::from_mode(0o644)).unwrap();
    BackendService::open(dir.path(), baseline()).unwrap();
    assert_eq!(
        fs::metadata(&file).unwrap().permissions().mode() & 0o777,
        0o600
    );
}

#[tokio::test]
async fn probes_reuse_only_the_edited_web_backend_key() {
    use axum::http::HeaderMap;
    use std::sync::Mutex as StdMutex;
    let seen = Arc::new(StdMutex::new(Vec::<Option<String>>::new()));
    let log = seen.clone();
    let app = axum::Router::new().route(
        "/models",
        axum::routing::get(move |headers: HeaderMap| {
            let log = log.clone();
            async move {
                log.lock().unwrap().push(
                    headers
                        .get("authorization")
                        .map(|v| v.to_str().unwrap().to_owned()),
                );
                json!({ "data": [{ "id": "z" }, { "id": "a" }] }).to_string()
            }
        }),
    );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, app).await });

    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    backends
        .save_provider(
            "saved",
            &json!({ "api": "openai-completions", "baseUrl": base, "apiKey": SECRET,
                "models": [{ "id": "m" }] }),
            true,
        )
        .unwrap();
    let form = |extra: Value| {
        let mut body = json!({ "api": "openai-completions", "baseUrl": base });
        body.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        body
    };
    let models = backends
        .discover(&form(json!({ "backendId": "saved" })))
        .await
        .unwrap();
    let ids: Vec<_> = models.iter().map(|m| m.model.id.as_str()).collect();
    assert_eq!(ids, ["a", "z"]);
    for extra in [
        json!({ "backendId": "saved", "apiKey": "" }),
        json!({ "backendId": "saved", "apiKey": "typed" }),
        json!({ "backendId": "missing" }),
        json!({ "backendId": "file" }),
    ] {
        backends.discover(&form(extra)).await.unwrap();
    }
    assert_eq!(
        *seen.lock().unwrap(),
        [
            Some(format!("Bearer {SECRET}")),
            None,
            Some("Bearer typed".to_owned()),
            None,
            None,
        ]
    );
    assert_eq!(
        backends
            .discover(&form(json!({ "baseUrl": "ftp://a.example" })))
            .await
            .unwrap_err(),
        refused_url()
    );
}

/// A models endpoint that records the credential headers each request
/// carries, as `(path, authorization, x-api-key)`.
async fn credential_log_server() -> (String, Arc<std::sync::Mutex<Vec<SeenCredentials>>>) {
    use axum::http::{HeaderMap, Uri};
    let seen = Arc::new(std::sync::Mutex::new(Vec::<SeenCredentials>::new()));
    let log = seen.clone();
    let app = axum::Router::new().fallback(move |uri: Uri, headers: HeaderMap| {
        let log = log.clone();
        async move {
            let header = |name: &str| headers.get(name).map(|v| v.to_str().unwrap().to_owned());
            log.lock().unwrap().push((
                uri.path().to_owned(),
                header("authorization"),
                header("x-api-key"),
            ));
            json!({ "data": [{ "id": "a" }] }).to_string()
        }
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, app).await });
    (base, seen)
}

type SeenCredentials = (String, Option<String>, Option<String>);

fn saved_for(backends: &BackendService, api: &str, base: &str) {
    let body = json!({ "api": api, "baseUrl": base, "apiKey": SECRET,
        "models": [{ "id": "m" }] });
    if backends.save_provider("saved", &body, true).is_err() {
        backends.save_provider("saved", &body, false).unwrap();
    }
}

fn reused(backends: &BackendService, api: &str, base: &str) -> Option<String> {
    let probe = parse(
        &json!({ "api": api, "baseUrl": base, "backendId": "saved" }),
        schema::probe,
    )
    .unwrap();
    backends.probe_key(&probe)
}

#[tokio::test]
async fn a_saved_key_is_not_sent_to_a_different_endpoint() {
    let (saved_base, saved_seen) = credential_log_server().await;
    let (other_base, other_seen) = credential_log_server().await;
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    saved_for(&backends, "openai-completions", &saved_base);

    // A different base URL, no typed key: nothing credential-like is sent.
    backends
        .discover(&json!({ "api": "openai-completions", "baseUrl": other_base,
            "backendId": "saved" }))
        .await
        .unwrap();
    // The same URL but another wire API: the Anthropic header is not used either.
    backends
        .discover(&json!({ "api": "anthropic-messages", "baseUrl": saved_base,
            "backendId": "saved" }))
        .await
        .unwrap();
    assert_eq!(
        *other_seen.lock().unwrap(),
        [("/models".to_owned(), None, None)]
    );
    assert_eq!(
        *saved_seen.lock().unwrap(),
        [("/v1/models".to_owned(), None, None)]
    );

    // The same endpoint still reuses it, over the wire.
    backends
        .discover(&json!({ "api": "openai-completions", "baseUrl": saved_base,
            "backendId": "saved" }))
        .await
        .unwrap();
    assert_eq!(
        saved_seen.lock().unwrap().last().unwrap(),
        &("/models".to_owned(), Some(format!("Bearer {SECRET}")), None)
    );
}

#[test]
fn a_saved_key_is_reused_only_for_the_same_endpoint() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    saved_for(
        &backends,
        "openai-completions",
        "http://Example.com:8080/v1",
    );
    let key = Some(SECRET.to_owned());
    // Equal, or equal after the crate's trailing-slash and URL-case rules.
    for base in [
        "http://example.com:8080/v1",
        "http://example.com:8080/v1/",
        "HTTP://EXAMPLE.COM:8080/v1",
    ] {
        assert_eq!(reused(&backends, "openai-completions", base), key, "{base}");
    }
    // Same host, different path, port, scheme or host; or a different wire API.
    for base in [
        "http://example.com:8080/v2",
        "http://example.com:8080",
        "http://example.com:8081/v1",
        "http://example.com/v1",
        "https://example.com:8080/v1",
        "http://example.org:8080/v1",
        "http://example.com:8080/V1",
    ] {
        assert_eq!(
            reused(&backends, "openai-completions", base),
            None,
            "{base}"
        );
    }
    assert_eq!(
        reused(&backends, "openai-chat", "http://example.com:8080/v1"),
        None
    );
    // Default ports are the same endpoint.
    saved_for(&backends, "openai-chat", "https://api.example.com");
    assert_eq!(
        reused(&backends, "openai-chat", "https://api.example.com:443/"),
        key
    );
}

#[tokio::test]
async fn discovery_refuses_redirects_and_never_echoes_bodies() {
    use axum::http::StatusCode;
    use axum::response::IntoResponse;
    use std::sync::Mutex as StdMutex;
    let reply = Arc::new(StdMutex::new(0u8));
    let state = reply.clone();
    let app = axum::Router::new().fallback(move || {
        let state = state.clone();
        async move {
            match *state.lock().unwrap() {
                0 => (StatusCode::UNAUTHORIZED, format!("bad key {SECRET}")).into_response(),
                1 => (StatusCode::FOUND, [("location", "https://evil.example")]).into_response(),
                2 => format!("<html>{SECRET}</html>").into_response(),
                3 => StatusCode::NOT_FOUND.into_response(),
                4 => StatusCode::TOO_MANY_REQUESTS.into_response(),
                6 => "\u{feff}{\"data\":[{\"id\":\"bom\"}]}".into_response(),
                _ => StatusCode::BAD_GATEWAY.into_response(),
            }
        }
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, app).await });
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let mut messages = Vec::new();
    for step in 0..6u8 {
        *reply.lock().unwrap() = step;
        let error = backends
            .discover(&json!({ "api": "openai-chat", "baseUrl": base }))
            .await
            .unwrap_err();
        assert_eq!((error.status, error.code), (502, "node_error"));
        messages.push(error.message);
    }
    assert_eq!(
        messages,
        [
            "The endpoint rejected the API key (HTTP 401). Check the key and try again.",
            "The endpoint redirected the request. Use the final base URL.",
            "The endpoint returned an unrecognized model list.",
            "This endpoint does not list its models (HTTP 404). Add model IDs manually.",
            "The endpoint is rate limiting requests (HTTP 429). Try again later.",
            "The endpoint returned HTTP 502 when listing models.",
        ]
    );
    *reply.lock().unwrap() = 6;
    let listed = backends
        .discover(&json!({ "api": "openai-chat", "baseUrl": base }))
        .await
        .unwrap();
    assert_eq!(listed[0].model.id, "bom");
    let closed = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let unreachable = format!("http://{}", closed.local_addr().unwrap());
    drop(closed);
    let error = backends
        .discover(&json!({ "api": "anthropic-messages", "baseUrl": unreachable }))
        .await
        .unwrap_err();
    assert_eq!(
        error.message,
        "Cannot reach the endpoint from the gateway. Check the base URL."
    );
}

#[tokio::test]
async fn probes_are_limited_to_four_at_a_time() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let slots: Vec<_> = (0..4).map(|_| backends.start_probe().unwrap()).collect();
    assert_eq!(backends.start_probe().err().unwrap().status, 429);
    drop(slots);
    assert!(backends.start_probe().is_ok());
}

// ---- subscription logins (`backend-auth.test.ts`) ----

type LoginFn =
    dyn Fn(String, Arc<dyn LoginHooks>) -> BoxFuture<Result<Credentials, String>> + Send + Sync;
type RefreshFn =
    dyn Fn(String, Credentials) -> BoxFuture<Result<Credentials, String>> + Send + Sync;

struct FakeRunner {
    login: Box<LoginFn>,
    refresh: Box<RefreshFn>,
}

impl OAuthRunner for FakeRunner {
    fn login(
        &self,
        provider: String,
        _saved: Option<Credentials>,
        hooks: Arc<dyn LoginHooks>,
    ) -> BoxFuture<Result<Credentials, LoginFailure>> {
        let login = (self.login)(provider, hooks);
        Box::pin(async move { login.await.map_err(LoginFailure::from) })
    }
    fn refresh(
        &self,
        provider: String,
        credentials: Credentials,
    ) -> BoxFuture<Result<Credentials, String>> {
        (self.refresh)(provider, credentials)
    }
}

fn runner(
    login: impl Fn(String, Arc<dyn LoginHooks>) -> BoxFuture<Result<Credentials, String>>
    + Send
    + Sync
    + 'static,
) -> BackendOptions {
    runner_with(login, |_, credentials| {
        Box::pin(async move { Ok(credentials) })
    })
}

fn runner_with(
    login: impl Fn(String, Arc<dyn LoginHooks>) -> BoxFuture<Result<Credentials, String>>
    + Send
    + Sync
    + 'static,
    refresh: impl Fn(String, Credentials) -> BoxFuture<Result<Credentials, String>>
    + Send
    + Sync
    + 'static,
) -> BackendOptions {
    BackendOptions {
        runner: Some(Arc::new(FakeRunner {
            login: Box::new(login),
            refresh: Box::new(refresh),
        })),
        ..BackendOptions::default()
    }
}

fn creds(access: &str, expires: f64) -> Credentials {
    json!({ "access": access, "refresh": "refresh-secret", "expires": expires })
        .as_object()
        .unwrap()
        .clone()
}

fn later() -> f64 {
    crate::stream::now_ms() as f64 + 3_600_000.0
}

async fn until(check: impl Fn() -> bool) {
    for _ in 0..400 {
        if check() {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(5)).await;
    }
    assert!(check(), "condition not reached");
}

const CALLBACK: &str = "http://127.0.0.1:1455/auth/callback?code=the-code&state=abc";

/// A Codex-style flow: authorization URL, then a pasted callback URL,
/// optionally held until `hold` is notified.
fn callback_runner(hold: Option<Arc<tokio::sync::Notify>>) -> BackendOptions {
    runner(move |_, hooks| {
        let hold = hold.clone();
        Box::pin(async move {
            hooks.on_auth(
                "https://auth.example/authorize?redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback&state=abc",
                Some(&format!("Sign in Bearer {SECRET}")),
            )?;
            let input = hooks.manual().await?;
            assert!(input.contains("code=the-code"));
            if let Some(hold) = hold {
                hold.notified().await;
            }
            Ok(creds(SECRET, later()))
        })
    })
}

fn connected(backends: &BackendService, id: &str) -> bool {
    backends.snapshot()["oauthProviders"]
        .as_array()
        .unwrap()
        .iter()
        .any(|p| p["id"] == id && p["connected"] == true)
}

#[tokio::test]
async fn completes_a_login_from_a_pasted_callback_url() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, changes) = service_with(dir.path(), callback_runner(None));
    let view = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap();
    assert_eq!(view["status"], "pending");
    let id = view["id"].as_str().unwrap().to_owned();
    let status = || backends.auth_status("me", &id).unwrap();
    until(|| status()["prompts"].as_array().unwrap().len() == 1).await;
    let view = status();
    assert!(
        view["auth"]["url"]
            .as_str()
            .unwrap()
            .starts_with("https://auth.example/")
    );
    assert!(
        !view["auth"]["instructions"]
            .as_str()
            .unwrap()
            .contains(SECRET)
    );
    let prompt = view["prompts"][0].clone();
    assert_eq!(prompt["kind"], "manual");
    let prompt_id = prompt["id"].as_str().unwrap();
    for bad in [
        "the-code",
        "http://127.0.0.1:1455/auth/callback?code=x&state=other",
        "http://evil.example:1455/auth/callback?code=x&state=abc",
        "http://localhost:1455/auth/callback?code=x&state=abc",
    ] {
        let error = backends
            .auth_input("me", &id, prompt_id, Some(bad))
            .unwrap_err();
        assert!(error.message.contains("callback address"), "{bad}");
    }
    assert_eq!(
        backends.auth_input("me", &id, prompt_id, None).unwrap_err(),
        invalid("A response is required")
    );
    assert_eq!(
        backends.auth_status("someone-else", &id).unwrap_err(),
        not_found()
    );
    backends
        .auth_input("me", &id, prompt_id, Some(CALLBACK))
        .unwrap();
    until(|| status()["status"] == "succeeded").await;
    assert_eq!(changes.load(Ordering::SeqCst), 1);
    assert_eq!(
        backends
            .auth_input("me", &id, prompt_id, Some(CALLBACK))
            .unwrap_err(),
        conflict("Authorization session is no longer pending")
    );
    let model = &crate::catalog::catalog_models("openai-codex")[0];
    let resolved = resolve(&backends, "oauth:openai-codex", &model.id).await;
    assert_eq!(resolved.api_key.as_deref(), Some(SECRET));
    assert_eq!(
        resolved.provider.pi_provider.as_deref(),
        Some("openai-codex")
    );
    assert_eq!(
        resolved.model.api,
        Some(pirc_protocol::ModelApi::OpenaiCodexResponses)
    );
    let published = format!(
        "{}{}",
        serde_json::to_string(&backends.models()).unwrap(),
        backends.snapshot()
    );
    for secret in [SECRET, "refresh-secret", "chatgpt.com"] {
        assert!(!published.contains(secret), "{secret}");
    }
    assert!(connected(&backends, "openai-codex"));
    assert!(
        backends.snapshot()["providers"]
            .as_array()
            .unwrap()
            .iter()
            .any(|p| p["id"] == "oauth:openai-codex"
                && p["source"] == "oauth"
                && p["hasApiKey"] == true)
    );
    // The user's next login replaces the one they left open; another user
    // waits for it to end and cannot read it.
    let second = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap();
    let second_id = second["id"].as_str().unwrap();
    assert_eq!(
        backends
            .start_auth("someone-else", "openai-codex", false, false)
            .unwrap_err(),
        conflict("A login for this provider is already in progress")
    );
    assert_eq!(
        backends.auth_status("someone-else", second_id).unwrap_err(),
        not_found()
    );
    assert_eq!(
        backends.auth_status("me", second_id).unwrap()["status"],
        "pending"
    );
    let third = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap();
    let third_id = third["id"].as_str().unwrap();
    assert_ne!(third_id, second_id);
    assert_eq!(
        backends.auth_status("me", second_id).unwrap()["status"],
        "cancelled"
    );
    // The new one works: its prompt comes and its answer finishes it.
    let read = || backends.auth_status("me", third_id).unwrap();
    until(|| read()["prompts"].as_array().unwrap().len() == 1).await;
    let prompt = read()["prompts"][0]["id"].as_str().unwrap().to_owned();
    backends
        .auth_input("me", third_id, &prompt, Some(CALLBACK))
        .unwrap();
    until(|| read()["status"] == "succeeded").await;
}

#[tokio::test]
async fn copilot_needs_consent_and_checks_its_domain_prompt() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service_with(
        dir.path(),
        runner(|_, hooks| {
            Box::pin(async move {
                let domain = hooks
                    .prompt(Prompt {
                        message: "Enterprise domain".to_owned(),
                        placeholder: None,
                        allow_empty: Some(true),
                    })
                    .await?;
                hooks.on_auth(
                    "https://github.com/login/device",
                    Some("Enter code: AB12-CD34"),
                )?;
                let hold = hooks
                    .prompt(Prompt {
                        message: "Hold".to_owned(),
                        placeholder: None,
                        allow_empty: None,
                    })
                    .await?;
                let domain = if domain.is_empty() {
                    "none".to_owned()
                } else {
                    domain
                };
                Ok(creds(&format!("{domain}-{hold}"), later()))
            })
        }),
    );
    assert!(
        backends
            .start_auth("me", "github-copilot", false, false)
            .unwrap_err()
            .message
            .contains("consent")
    );
    let id = backends
        .start_auth("me", "github-copilot", true, false)
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    let status = || backends.auth_status("me", &id).unwrap();
    until(|| status()["prompts"].as_array().unwrap().len() == 1).await;
    let prompt = status()["prompts"][0]["id"].as_str().unwrap().to_owned();
    assert_eq!(status()["prompts"][0]["allowEmpty"], true);
    let error = backends
        .auth_input("me", &id, &prompt, Some("https://ghe.example/path"))
        .unwrap_err();
    assert!(error.message.contains("Enterprise"));
    backends.auth_input("me", &id, &prompt, Some("")).unwrap();
    until(|| status()["prompts"][0]["message"] == "Hold").await;
    // The device-flow user code is shown apart from the instructions.
    assert_eq!(
        status()["auth"],
        json!({ "url": "https://github.com/login/device",
            "instructions": "Enter code: AB12-CD34", "userCode": "AB12-CD34" })
    );
    let hold = status()["prompts"][0]["id"].as_str().unwrap().to_owned();
    assert_eq!(
        backends
            .auth_input("me", &id, &hold, Some("  "))
            .unwrap_err(),
        invalid("A response is required")
    );
    backends.auth_input("me", &id, &hold, Some("b")).unwrap();
    until(|| status()["status"] == "succeeded").await;
    let model = &crate::catalog::catalog_models("github-copilot")[0];
    let resolved = resolve(&backends, "oauth:github-copilot", &model.id).await;
    assert_eq!(resolved.api_key.as_deref(), Some("none-b"));
}

#[tokio::test]
async fn unsafe_authorization_pages_and_bad_credentials_fail_the_login() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service_with(
        dir.path(),
        runner(|provider, hooks| {
            Box::pin(async move {
                if provider == "openai-codex" {
                    hooks.on_auth("http://insecure.example/authorize", None)?;
                }
                Ok(Credentials::new())
            })
        }),
    );
    for provider in ["openai-codex", "github-copilot"] {
        let id = backends.start_auth("me", provider, true, false).unwrap()["id"]
            .as_str()
            .unwrap()
            .to_owned();
        until(|| backends.auth_status("me", &id).unwrap()["status"] == "failed").await;
        assert_eq!(
            backends.auth_status("me", &id).unwrap()["error"],
            "Authorization failed. Please retry."
        );
        assert!(!connected(&backends, provider));
    }
}

#[tokio::test]
async fn cancellation_wins_over_a_late_login() {
    let dir = tempfile::tempdir().unwrap();
    let hold = Arc::new(tokio::sync::Notify::new());
    let (backends, _) = service_with(dir.path(), callback_runner(Some(hold.clone())));
    let id = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    let status = || backends.auth_status("me", &id).unwrap();
    until(|| status()["prompts"].as_array().unwrap().len() == 1).await;
    let prompt = status()["prompts"][0]["id"].as_str().unwrap().to_owned();
    backends
        .auth_input("me", &id, &prompt, Some(CALLBACK))
        .unwrap();
    assert_eq!(
        backends.cancel_auth("me", &id).unwrap()["status"],
        "cancelled"
    );
    hold.notify_waiters();
    tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    assert!(!connected(&backends, "openai-codex"));
    assert!(backends.resolve("oauth:openai-codex", "x").await.is_err());
    // A cancelled view keeps no prompts or links.
    let view = status();
    assert!(view.get("auth").is_none());
    assert!(view["prompts"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn logins_expire() {
    let dir = tempfile::tempdir().unwrap();
    let mut options = runner(|_, hooks| {
        Box::pin(async move {
            hooks.manual().await?;
            Err("unused".to_owned())
        })
    });
    options.session_timeout = std::time::Duration::from_millis(30);
    let (backends, _) = service_with(dir.path(), options);
    let id = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    until(|| backends.auth_status("me", &id).unwrap()["status"] == "expired").await;
}

#[tokio::test]
async fn refreshes_once_for_concurrent_requests_and_sign_out_discards_it() {
    let dir = tempfile::tempdir().unwrap();
    let refreshes = Arc::new(AtomicUsize::new(0));
    let gate = Arc::new(tokio::sync::Semaphore::new(1));
    let (counter, gated) = (refreshes.clone(), gate.clone());
    let (backends, changes) = service_with(
        dir.path(),
        runner_with(
            |_, _| Box::pin(async { Ok(creds("old", 0.0)) }),
            move |_, mut credentials| {
                let n = counter.fetch_add(1, Ordering::SeqCst) + 1;
                let gate = gated.clone();
                Box::pin(async move {
                    let _permit = gate.acquire().await.unwrap();
                    credentials.insert("access".to_owned(), json!(format!("new-{n}")));
                    credentials.insert("expires".to_owned(), json!(later()));
                    Ok(credentials)
                })
            },
        ),
    );
    let id = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    until(|| backends.auth_status("me", &id).unwrap()["status"] == "succeeded").await;
    let model = crate::catalog::catalog_models("openai-codex")[0].id.clone();
    let (a, b) = tokio::join!(
        backends.resolve("oauth:openai-codex", &model),
        backends.resolve("oauth:openai-codex", &model)
    );
    assert_eq!(a.unwrap().api_key.as_deref(), Some("new-1"));
    assert_eq!(b.unwrap().api_key.as_deref(), Some("new-1"));
    assert_eq!(refreshes.load(Ordering::SeqCst), 1);
    // Refreshes are saved without a change notification.
    assert_eq!(changes.load(Ordering::SeqCst), 1);
    let file = dir.path().join("backends/settings.json");
    assert!(fs::read_to_string(&file).unwrap().contains("new-1"));

    // Force another refresh, then sign out while it is still running.
    {
        let mut inner = backends.lock();
        let mut next = inner.state.clone();
        next.oauth["openai-codex"].insert("expires".to_owned(), json!(0));
        backends.commit(&mut inner, next).unwrap();
    }
    let permit = gate.clone().acquire_owned().await.unwrap();
    let pending = {
        let backends = backends.clone();
        let model = model.clone();
        tokio::spawn(async move { backends.resolve("oauth:openai-codex", &model).await })
    };
    until(|| refreshes.load(Ordering::SeqCst) == 2).await;
    backends.delete_provider("oauth:openai-codex").unwrap();
    drop(permit);
    let error = pending.await.unwrap().err().unwrap();
    assert!(error.contains("sign in again"), "{error}");
    assert!(!connected(&backends, "openai-codex"));
    tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    assert!(!fs::read_to_string(&file).unwrap().contains("new-2"));
}

#[tokio::test]
async fn closing_cancels_logins() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service_with(dir.path(), callback_runner(None));
    let id = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    backends.close();
    assert_eq!(
        backends.auth_status("me", &id).unwrap()["status"],
        "cancelled"
    );
    assert_eq!(
        backends
            .start_auth("me", "openai-codex", false, false)
            .unwrap_err(),
        closed_error()
    );
}

#[tokio::test]
async fn a_refresh_with_rotated_credentials_returns_the_saved_ones() {
    let dir = tempfile::tempdir().unwrap();
    let refreshes = Arc::new(AtomicUsize::new(0));
    let counter = refreshes.clone();
    let (backends, _) = service_with(
        dir.path(),
        runner_with(
            |_, _| Box::pin(async { Ok(creds("fresh", later())) }),
            move |_, credentials| {
                counter.fetch_add(1, Ordering::SeqCst);
                Box::pin(async move { Ok(credentials) })
            },
        ),
    );
    let id = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    until(|| backends.auth_status("me", &id).unwrap()["status"] == "succeeded").await;
    // Credentials read before another refresh rotated them.
    let stale = creds("stale", 0.0);
    let saved = backends.refresh("openai-codex", stale).await.unwrap();
    assert_eq!(saved["access"], "fresh");
    assert_eq!(refreshes.load(Ordering::SeqCst), 0);
    backends.close();
    assert!(backends.refresh("openai-codex", saved).await.is_err());
}

#[tokio::test]
async fn opencode_presets_persist_native_model_routes_and_keep_custom_endpoints() {
    use pirc_protocol::ModelApi;
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let cases = [
        (
            "deepseek-v4.1-flash",
            ModelApi::OpenaiCompletions,
            "openai/v1",
        ),
        ("gpt-6-luna", ModelApi::OpenaiResponses, "openai/v1"),
        ("claude-haiku-5-5", ModelApi::AnthropicMessages, "anthropic"),
    ];
    for preset_id in ["opencode", "opencode-go"] {
        let preset = backends
            .presets()
            .iter()
            .find(|p| p.id == preset_id)
            .unwrap();
        let models: Vec<_> = cases
            .iter()
            .map(|(id, _, _)| {
                preset
                    .models
                    .iter()
                    .find(|m| m.id == *id)
                    .unwrap()
                    .to_json()
            })
            .collect();
        let mut body = json!({ "api": preset.api, "baseUrl": format!("{}/", preset.base_url),
            "preset": preset_id, "apiKey": SECRET, "models": models });
        backends.save_provider(preset_id, &body, true).unwrap();
        for (id, api, suffix) in cases {
            let resolved = resolve(&backends, preset_id, id).await;
            assert_eq!(resolved.model.api, Some(api));
            let plan = if preset_id == "opencode-go" {
                "/go"
            } else {
                ""
            };
            assert_eq!(
                resolved.model.base_url.as_deref(),
                Some(format!("https://opencode.ai/inference{plan}/{suffix}").as_str())
            );
            assert_eq!(resolved.api_key.as_deref(), Some(SECRET));
        }
        body["baseUrl"] = json!("https://proxy.example/custom/v1");
        let proxy_id = format!("{preset_id}-proxy");
        backends.save_provider(&proxy_id, &body, true).unwrap();
        for (id, _, _) in cases {
            let resolved = resolve(&backends, &proxy_id, id).await;
            assert_eq!(resolved.model.api, None);
            assert_eq!(resolved.model.base_url, None);
            assert_eq!(
                resolved.provider.base_url,
                "https://proxy.example/custom/v1"
            );
        }
        body["baseUrl"] = json!(if preset_id == "opencode-go" {
            "https://opencode.ai/zen/go/v1"
        } else {
            "https://opencode.ai/zen/v1"
        });
        let legacy_id = format!("{preset_id}-legacy");
        backends.save_provider(&legacy_id, &body, true).unwrap();
        assert_eq!(
            resolve(&backends, &legacy_id, "gpt-6-luna").await.model.api,
            Some(ModelApi::OpenaiResponses)
        );
    }
    let snapshot = backends.snapshot().to_string();
    assert!(!snapshot.contains(SECRET));
    assert!(!snapshot.contains("/inference/anthropic"));
    drop(backends);
    let (reopened, _) = service(dir.path());
    for preset in ["opencode", "opencode-go"] {
        assert_eq!(
            resolve(&reopened, preset, "gpt-6-luna").await.model.api,
            Some(ModelApi::OpenaiResponses)
        );
        assert_eq!(
            resolve(&reopened, &format!("{preset}-proxy"), "gpt-6-luna")
                .await
                .model
                .api,
            None
        );
    }
}

#[tokio::test]
async fn opencode_catalog_routes_stream_through_all_three_local_wire_apis() {
    use axum::body::Bytes;
    use axum::http::{HeaderMap, Uri};
    use axum::response::IntoResponse;
    use pirc_protocol::{InferenceRequest, StopReason};
    let seen = Arc::new(Mutex::new(Vec::<Value>::new()));
    let captured = seen.clone();
    let app = axum::Router::new().fallback(move |uri: Uri, headers: HeaderMap, body: Bytes| {
        let captured = captured.clone();
        async move {
            let path = uri.path();
            captured.lock().unwrap().push(json!({ "path": path,
                "session": headers.get("x-opencode-session").unwrap().to_str().unwrap(),
                "key": headers.get(if path.ends_with("/messages") { "x-api-key" } else { "authorization" }).unwrap().to_str().unwrap(),
                "body": serde_json::from_slice::<Value>(&body).unwrap() }));
            let group = if path.ends_with("/responses") { "responses" }
                else if path.ends_with("/messages") { "anthropic" } else { "completions" };
            let file = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("tests/parity/fixtures/{group}.json"));
            let fixtures: Value = serde_json::from_slice(&fs::read(file).unwrap()).unwrap();
            let chunks = fixtures[0]["responses"][0]["chunks"].as_array().unwrap()
                .iter().map(|v| v.as_str().unwrap()).collect::<String>();
            ([("content-type", "text/event-stream")], chunks).into_response()
        }
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let server = tokio::spawn(async move { axum::serve(listener, app).await });
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let models = ["deepseek-v4.1-flash", "gpt-6-luna", "claude-haiku-5-5"];
    let preset = backends
        .presets()
        .iter()
        .find(|p| p.id == "opencode-go")
        .unwrap();
    backends.save_provider("go", &json!({ "api": preset.api, "baseUrl": preset.base_url,
        "preset": preset.id, "apiKey": SECRET,
        "models": models.iter().map(|id| preset.models.iter().find(|m| m.id == *id).unwrap().to_json()).collect::<Vec<_>>() }), true).unwrap();
    let inference = Inference::new();
    for id in models {
        let mut resolved = resolve(&backends, "go", id).await;
        let original = reqwest::Url::parse(resolved.model.base_url.as_deref().unwrap()).unwrap();
        // Preserve the catalog's entire path and API, redirecting only the
        // origin to our synthetic loopback server. No hosted inference runs.
        resolved.model.base_url = Some(format!("http://{address}{}", original.path()));
        resolved.provider.opencode_go = Some(true);
        let request: InferenceRequest = serde_json::from_value(json!({
            "providerName": "go", "modelId": id, "systemPrompt": "test",
            "messages": [{ "role": "user", "content": "synthetic ping", "timestamp": 1 }],
            "tools": [], "thinking": "off", "sessionId": "catalog-test" }))
        .unwrap();
        let reply = tokio::time::timeout(
            Duration::from_secs(5),
            inference.run(&resolved, &request, "test-node", &mut |_, _| {}),
        )
        .await
        .unwrap();
        assert_eq!(
            reply.stop_reason,
            StopReason::Stop,
            "{id}: {:?}",
            reply.error_message
        );
        assert!(
            serde_json::to_string(&reply.content)
                .unwrap()
                .contains("Hello from the fake model.")
        );
    }
    server.abort();
    let requests = seen.lock().unwrap();
    assert_eq!(requests.len(), 3);
    for ((request, id), suffix) in requests.iter().zip(models).zip([
        "openai/v1/chat/completions",
        "openai/v1/responses",
        "anthropic/v1/messages",
    ]) {
        assert_eq!(request["path"], format!("/inference/go/{suffix}"));
        // A hash of the node, session and provider, so it names none of them.
        let session = request["session"].as_str().unwrap();
        assert!(
            session.starts_with("pirc-") && session.len() == 37,
            "{session}"
        );
        assert_eq!(request["body"]["model"], id);
        assert_eq!(
            request["key"],
            if suffix.ends_with("messages") {
                SECRET.to_owned()
            } else {
                format!("Bearer {SECRET}")
            }
        );
    }
}

#[tokio::test]
async fn refreshed_multi_api_presets_keep_native_routes_without_redirecting_custom_proxies() {
    use pirc_protocol::ModelApi;
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    for provider in ["openrouter", "fireworks"] {
        let preset = backends
            .presets()
            .iter()
            .find(|p| p.id == provider)
            .unwrap();
        let catalog = crate::catalog::catalog_models(provider);
        let anthropic = catalog
            .iter()
            .find(|m| m.api == ModelApi::AnthropicMessages)
            .unwrap();
        let chat = catalog
            .iter()
            .find(|m| m.api == ModelApi::OpenaiCompletions)
            .unwrap();
        let mut body = json!({"api": preset.api, "baseUrl": preset.base_url,
            "preset": provider, "apiKey": SECRET,
            "models": [{"id": anthropic.id}, {"id": chat.id}]});
        backends.save_provider(provider, &body, true).unwrap();
        for expected in [anthropic, chat] {
            let resolved = resolve(&backends, provider, &expected.id).await;
            assert_eq!(resolved.model.api, Some(expected.api));
            assert_eq!(
                resolved.model.base_url.as_deref(),
                Some(expected.base_url.as_str())
            );
        }
        body["baseUrl"] = json!("https://my-proxy.example/v1");
        backends.save_provider(provider, &body, false).unwrap();
        let custom = resolve(&backends, provider, &anthropic.id).await;
        assert_eq!(custom.provider.base_url, "https://my-proxy.example/v1");
        assert_eq!(custom.model.api, None);
        assert_eq!(custom.model.base_url, None);
    }
}

/// The level of the Codex account in the snapshot, `None` when not shown.
fn shown_verbosity(backends: &BackendService) -> Option<String> {
    backends.snapshot()["oauthProviders"]
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["id"] == "openai-codex")
        .and_then(|p| p["textVerbosity"].as_str())
        .map(str::to_owned)
}

/// Sign in to the Codex account with [`callback_runner`]'s flow.
async fn sign_in_codex(backends: &Arc<BackendService>) {
    let id = backends
        .start_auth("me", "openai-codex", false, false)
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_owned();
    until(|| {
        backends.auth_status("me", &id).unwrap()["prompts"]
            .as_array()
            .is_some_and(|prompts| !prompts.is_empty())
    })
    .await;
    let prompt = backends.auth_status("me", &id).unwrap()["prompts"][0]["id"]
        .as_str()
        .unwrap()
        .to_owned();
    backends
        .auth_input("me", &id, &prompt, Some(CALLBACK))
        .unwrap();
    until(|| backends.auth_status("me", &id).unwrap()["status"] == "succeeded").await;
}

#[tokio::test]
async fn the_codex_account_keeps_its_reply_detail() {
    use pirc_llm::TextVerbosity;

    let dir = tempfile::tempdir().unwrap();
    let (backends, changes) = service_with(dir.path(), callback_runner(None));
    let id = "oauth:openai-codex";
    let high = json!({ "textVerbosity": "high" });
    assert_eq!(shown_verbosity(&backends), None);
    assert_eq!(backends.save_account(id, &high).unwrap_err(), not_found());
    sign_in_codex(&backends).await;
    assert_eq!(shown_verbosity(&backends).as_deref(), Some("medium"));
    let file = dir.path().join("backends/settings.json");
    let before = fs::read(&file).unwrap();
    let model = crate::catalog::catalog_models("openai-codex")[0].id.clone();
    assert_eq!(
        resolve(&backends, id, &model).await.text_verbosity,
        TextVerbosity::Medium
    );

    for bad in [
        json!({}),
        json!(null),
        json!({ "textVerbosity": "loud" }),
        json!({ "textVerbosity": 1 }),
        json!({ "textVerbosity": "high", "apiKey": "x" }),
    ] {
        assert_eq!(
            backends.save_account(id, &bad).unwrap_err(),
            invalid_settings(),
            "{bad}"
        );
    }
    for other in ["oauth:github-copilot", "openai-codex"] {
        assert_eq!(
            backends.save_account(other, &high).unwrap_err(),
            invalid("Invalid backend ID"),
            "{other}"
        );
    }
    assert_eq!(fs::read(&file).unwrap(), before);

    // The next request has the new level, and requests in flight go on: no
    // change notification.
    let notified = changes.load(Ordering::SeqCst);
    backends.save_account(id, &high).unwrap();
    assert_eq!(changes.load(Ordering::SeqCst), notified);
    assert_eq!(shown_verbosity(&backends).as_deref(), Some("high"));
    assert_eq!(
        resolve(&backends, id, &model).await.text_verbosity,
        TextVerbosity::High
    );
    // Only the account's record gains a key: an older Gateway refuses
    // unknown keys at the top of the file, not in a record.
    let saved: Value = serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
    let keys: Vec<&String> = saved.as_object().unwrap().keys().collect();
    assert_eq!(keys, ["version", "providers", "oauth"]);
    assert_eq!(saved["oauth"]["openai-codex"]["textVerbosity"], "high");

    // It survives a restart and a new sign-in.
    drop(backends);
    let (backends, _) = service_with(dir.path(), callback_runner(None));
    assert_eq!(shown_verbosity(&backends).as_deref(), Some("high"));
    sign_in_codex(&backends).await;
    assert_eq!(shown_verbosity(&backends).as_deref(), Some("high"));

    // Low is kept as chosen; medium is the default and leaves no key behind.
    backends
        .save_account(id, &json!({ "textVerbosity": "low" }))
        .unwrap();
    assert_eq!(shown_verbosity(&backends).as_deref(), Some("low"));
    assert!(fs::read_to_string(&file).unwrap().contains("textVerbosity"));
    backends
        .save_account(id, &json!({ "textVerbosity": "medium" }))
        .unwrap();
    assert!(!fs::read_to_string(&file).unwrap().contains("textVerbosity"));
    backends.save_account(id, &high).unwrap();
    backends.delete_provider(id).unwrap();
    assert_eq!(shown_verbosity(&backends), None);
    sign_in_codex(&backends).await;
    assert_eq!(shown_verbosity(&backends).as_deref(), Some("medium"));
}

#[tokio::test]
async fn a_token_refresh_keeps_the_reply_detail_and_others_keep_none() {
    use pirc_llm::TextVerbosity;

    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service_with(
        dir.path(),
        runner_with(
            |_, _| Box::pin(async { Ok(creds("old", 0.0)) }),
            // As the real flows do, the new record has only the token.
            |_, _| Box::pin(async { Ok(creds("new", later())) }),
        ),
    );
    for provider in ["openai-codex", "github-copilot"] {
        let id = backends.start_auth("me", provider, true, false).unwrap()["id"]
            .as_str()
            .unwrap()
            .to_owned();
        until(|| backends.auth_status("me", &id).unwrap()["status"] == "succeeded").await;
    }
    backends
        .save_account("oauth:openai-codex", &json!({ "textVerbosity": "high" }))
        .unwrap();
    let model = crate::catalog::catalog_models("openai-codex")[0].id.clone();
    let resolved = resolve(&backends, "oauth:openai-codex", &model).await;
    assert_eq!(resolved.api_key.as_deref(), Some("new"));
    assert_eq!(resolved.text_verbosity, TextVerbosity::High);
    assert_eq!(shown_verbosity(&backends).as_deref(), Some("high"));
    let model = crate::catalog::catalog_models("github-copilot")[0]
        .id
        .clone();
    assert_eq!(
        resolve(&backends, "oauth:github-copilot", &model)
            .await
            .text_verbosity,
        TextVerbosity::Medium
    );
}

// ---- the removed Claude subscription sign-in ----

const CLAUDE_ACCESS: &str = "sk-ant-oat01-stored-access";

fn write_store(dir: &Path, store: &Value) -> PathBuf {
    let file = dir.join("backends/settings.json");
    fs::create_dir_all(file.parent().unwrap()).unwrap();
    fs::write(&file, serde_json::to_vec(store).unwrap()).unwrap();
    file
}

#[tokio::test]
async fn erases_a_stored_claude_sign_in_and_leaves_the_rest() {
    let dir = tempfile::tempdir().unwrap();
    let codex = json!({ "access": "codex-access", "refresh": "codex-refresh",
        "expires": later() });
    let web = json!({ "api": "openai-completions", "baseUrl": "https://lan.example/v1",
        "apiKey": "lan-key", "models": [{ "id": "local", "contextWindow": 1000,
            "maxTokens": 100, "reasoning": false, "input": ["text"] }] });
    let chosen = json!({ "provider": "oauth:anthropic", "id": "claude-opus-5" });
    let file = write_store(
        dir.path(),
        &json!({ "version": 1, "providers": { "lan": web },
            // Not even complete: it goes without being looked at.
            "oauth": { "anthropic": { "access": CLAUDE_ACCESS, "refresh": "claude-refresh" },
                "openai-codex": codex },
            "defaultModel": chosen }),
    );
    let interrupted = file.with_file_name("settings.json.1234.tmp");
    fs::write(&interrupted, CLAUDE_ACCESS).unwrap();

    let (backends, _) = service(dir.path());
    assert!(backends.erased_claude_sign_in());
    let saved = fs::read_to_string(&file).unwrap();
    for gone in [CLAUDE_ACCESS, "claude-refresh", "\"anthropic\""] {
        assert!(!saved.contains(gone), "{gone}");
    }
    assert!(!interrupted.exists());
    let saved: Value = serde_json::from_str(&saved).unwrap();
    assert_eq!(saved["oauth"]["openai-codex"], codex);
    assert_eq!(saved["providers"]["lan"]["apiKey"], "lan-key");
    assert!(connected(&backends, "openai-codex"));
    assert_eq!(
        resolve(&backends, "lan", "local").await.api_key.as_deref(),
        Some("lan-key")
    );

    // The default keeps naming it, so nothing else takes its place, not even
    // the models file's default.
    let default = backends.models().default_model.unwrap();
    assert_eq!(default.provider, "oauth:anthropic");
    assert!(backends.models().removed_sign_in(&default.provider));
    assert_eq!(backends.snapshot()["defaultModel"], chosen);
    assert_eq!(
        backends
            .resolve("oauth:anthropic", "claude-opus-5")
            .await
            .err()
            .unwrap(),
        REMOVED_SIGN_IN_MESSAGE
    );
    assert_eq!(
        backends.delete_provider("oauth:anthropic").unwrap_err(),
        not_found()
    );
    assert_eq!(
        backends
            .start_auth("me", "anthropic", false, false)
            .unwrap_err(),
        invalid("Unknown OAuth provider")
    );
    drop(backends);
    let (reopened, _) = service(dir.path());
    assert!(!reopened.erased_claude_sign_in());
    // The user picks another model.
    reopened
        .set_default(&json!({ "provider": "lan", "id": "local" }))
        .unwrap();
    assert_eq!(reopened.models().default_model.unwrap().provider, "lan");
}

#[tokio::test]
async fn a_models_file_provider_of_the_same_name_is_an_ordinary_backend() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let mut next = baseline();
    let mut own = next.providers["file"].clone();
    own.api_key = Some("sk-ant-api03-own".to_owned());
    next.providers.insert("oauth:anthropic".to_owned(), own);
    backends.set_baseline(next);
    let resolved = resolve(&backends, "oauth:anthropic", "file-model").await;
    assert_eq!(resolved.api_key.as_deref(), Some("sk-ant-api03-own"));
}

#[tokio::test]
async fn refuses_a_claude_token_given_as_an_api_key() {
    let dir = tempfile::tempdir().unwrap();
    let model = json!({ "id": "m", "contextWindow": 1000, "maxTokens": 100,
        "reasoning": false, "input": ["text"] });
    let form = |key: Option<&str>| {
        let mut body = json!({ "api": "anthropic-messages",
            "baseUrl": "https://api.anthropic.com", "models": [{ "id": "m" }] });
        if let Some(key) = key {
            body["apiKey"] = json!(key);
        }
        body
    };
    // Saved by an earlier version: the store still opens.
    write_store(
        dir.path(),
        &json!({ "version": 1, "oauth": {}, "providers": { "old": {
            "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
            "apiKey": CLAUDE_ACCESS, "models": [model] } } }),
    );
    let (backends, changes) = service(dir.path());
    let refused = invalid(CLAUDE_TOKEN_REFUSED);
    assert_eq!(
        backends
            .save_provider("new", &form(Some(CLAUDE_ACCESS)), true)
            .unwrap_err(),
        refused
    );
    // Keeping the saved key is entering it again.
    assert_eq!(
        backends
            .save_provider("old", &form(None), false)
            .unwrap_err(),
        refused
    );
    let mut probe = form(Some(CLAUDE_ACCESS));
    probe.as_object_mut().unwrap().remove("models");
    assert_eq!(backends.discover(&probe).await.unwrap_err(), refused);
    let mut test = form(Some(CLAUDE_ACCESS));
    test.as_object_mut().unwrap().remove("models");
    test["model"] = json!({ "id": "m" });
    assert_eq!(backends.test_provider(&test).await.unwrap_err(), refused);
    assert_eq!(changes.load(Ordering::SeqCst), 0);
    // A real key replaces it.
    backends
        .save_provider("old", &form(Some("sk-ant-api03-new")), false)
        .unwrap();
}

/// A model that leaves its backend's list stays the default it was chosen as:
/// the choice is reported as unavailable, and no other model is promoted.
#[test]
fn a_default_whose_model_is_gone_is_kept_and_not_replaced() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let lan = |models: Value| {
        json!({ "api": "openai-completions",
        "baseUrl": "http://192.168.1.5:8080/v1", "models": models })
    };
    backends
        .save_provider("lan", &lan(json!([{ "id": "old" }, { "id": "new" }])), true)
        .unwrap();
    let chosen = json!({ "provider": "lan", "id": "old" });
    backends.set_default(&chosen).unwrap();
    backends
        .save_provider("lan", &lan(json!([{ "id": "new" }])), false)
        .unwrap();
    let kept = backends.models().default_model.clone().unwrap();
    assert_eq!((kept.provider.as_str(), kept.id.as_str()), ("lan", "old"));
    assert_eq!(backends.snapshot()["defaultModel"]["id"], "old");
    // It cannot be chosen again, and choosing another replaces it.
    assert_eq!(
        backends.set_default(&chosen).unwrap_err(),
        invalid("Model is not configured")
    );
    backends
        .set_default(&json!({ "provider": "lan", "id": "new" }))
        .unwrap();
    assert_eq!(backends.models().default_model.clone().unwrap().id, "new");
}

/// The edit the app sends to replace a key: of a listed provider, every field
/// an edit accepts. A field new to the list fails here until it is either sent
/// back or named as derived.
fn listed_edit(backends: &BackendService, id: &str, key: &str) -> Value {
    const MODEL: [&str; 6] = [
        "id",
        "name",
        "contextWindow",
        "maxTokens",
        "reasoning",
        "input",
    ];
    let snapshot = backends.snapshot();
    let view = snapshot["providers"]
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["id"] == id)
        .unwrap()
        .as_object()
        .unwrap();
    for field in view.keys() {
        assert!(
            [
                "id",
                "name",
                "source",
                "readOnly",
                "api",
                "opencodeGo",
                "baseUrl",
                "preset",
                "hasApiKey",
                "models"
            ]
            .contains(&field.as_str()),
            "{field}"
        );
    }
    let models: Vec<Value> = view["models"]
        .as_array()
        .unwrap()
        .iter()
        .map(|model| {
            let model = model.as_object().unwrap();
            for field in model.keys() {
                assert!(
                    MODEL.contains(&field.as_str())
                        || ["api", "thinkingLevelMap", "compat"].contains(&field.as_str()),
                    "{field}"
                );
            }
            model
                .iter()
                .filter(|(field, _)| MODEL.contains(&field.as_str()))
                .map(|(field, value)| (field.clone(), value.clone()))
                .collect::<Map<_, _>>()
                .into()
        })
        .collect();
    let mut body = json!({ "api": view["api"], "baseUrl": view["baseUrl"],
        "models": models, "apiKey": key });
    if let Some(preset) = view.get("preset") {
        body["preset"] = preset.clone();
    }
    if view["opencodeGo"] == json!(true) {
        body["opencodeGo"] = json!(true);
    }
    body
}

/// What apps sent to replace a key before they sent the other fields back.
fn bare_edit(backends: &BackendService, id: &str, key: &str) -> Value {
    let listed = listed_edit(backends, id, key);
    let models: Vec<Value> = listed["models"]
        .as_array()
        .unwrap()
        .iter()
        .map(|model| json!({ "id": model["id"] }))
        .collect();
    json!({ "api": listed["api"], "baseUrl": listed["baseUrl"], "models": models,
        "apiKey": key })
}

fn stored(dir: &Path) -> Value {
    serde_json::from_slice(&fs::read(dir.join("backends/settings.json")).unwrap()).unwrap()
}

/// Change the store as an older Gateway would have left it, and open it.
fn reopen_as(dir: &Path, change: impl FnOnce(&mut Value)) -> Arc<BackendService> {
    let mut state = stored(dir);
    change(&mut state["providers"]);
    fs::write(
        dir.join("backends/settings.json"),
        serde_json::to_vec(&state).unwrap(),
    )
    .unwrap();
    service(dir).0
}

/// A save of a preset's models as its catalog lists them.
fn preset_body(backends: &BackendService, preset: &str, models: &[&str]) -> Value {
    let preset = backends.presets().iter().find(|p| p.id == preset).unwrap();
    let models: Vec<Value> = models
        .iter()
        .map(|id| {
            preset
                .models
                .iter()
                .find(|m| m.id == *id)
                .unwrap()
                .to_json()
        })
        .collect();
    json!({ "api": preset.api, "baseUrl": preset.base_url, "preset": preset.id,
        "apiKey": SECRET, "models": models })
}

#[test]
fn replacing_a_key_changes_only_the_key() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let opencode = preset_body(
        &backends,
        "opencode-go",
        &["deepseek-v4.1-flash", "gpt-6-luna", "claude-haiku-5-5"],
    );
    backends.save_provider("go", &opencode, true).unwrap();
    let deepseek = preset_body(&backends, "deepseek", &["deepseek-flash"]);
    backends.save_provider("ds", &deepseek, true).unwrap();
    let custom = json!({ "api": "anthropic-messages", "baseUrl": "https://proxy.example/v1",
        "apiKey": SECRET, "opencodeGo": false, "models": [{ "id": "glm", "name": "GLM",
            "contextWindow": 1000, "maxTokens": 100, "reasoning": true,
            "input": ["text", "image"] }] });
    backends.save_provider("proxy", &custom, true).unwrap();
    let local = json!({ "api": "openai-chat", "baseUrl": "http://localhost:11434/v1/",
        "models": [{ "id": "llama3:8b" }] });
    backends.save_provider("lan", &local, true).unwrap();
    drop(backends);
    // Settings an older catalog gave, and a model it has since dropped.
    let backends = reopen_as(dir.path(), |providers| {
        let models = providers["go"]["models"].as_array_mut().unwrap();
        models[0]["thinkingLevelMap"] = json!({ "low": "older" });
        let mut retired = models[2].clone();
        retired["id"] = json!("retired-model");
        retired["compat"] = json!({ "older": true });
        models.push(retired);
    });
    let mut key = 0;
    for id in ["go", "ds", "proxy", "lan"] {
        for edit in [listed_edit, bare_edit] {
            key += 1;
            let new_key = format!("replaced-{key}");
            let mut expected = stored(dir.path());
            expected["providers"][id]["apiKey"] = json!(new_key);
            let mut view = backends.snapshot();
            for provider in view["providers"].as_array_mut().unwrap() {
                if provider["id"] == id {
                    provider["hasApiKey"] = json!(true);
                }
            }
            let body = edit(&backends, id, &new_key);
            backends.save_provider(id, &body, false).unwrap();
            assert_eq!(stored(dir.path()), expected, "{id}: {body}");
            assert_eq!(backends.snapshot(), view, "{id}: {body}");
        }
    }
}

#[tokio::test]
async fn an_edit_of_the_models_keeps_what_is_saved_of_the_ones_that_stay() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let ids = ["deepseek-flash", "deepseek-v4-pro"];
    let body = preset_body(&backends, "deepseek", &ids);
    backends.save_provider("ds", &body, true).unwrap();
    drop(backends);
    // Limits an app wrote by default, which the catalog fills as it reads them,
    // and a model the catalog has since dropped.
    let backends = reopen_as(dir.path(), |providers| {
        let models = providers["ds"]["models"].as_array_mut().unwrap();
        app_defaults(&mut models[0]);
        models[0]["reasoning"] = json!(false);
        let mut retired = models[1].clone();
        retired["id"] = json!("retired-model");
        older_settings(&mut retired);
        models[1] = retired;
    });
    let saved = stored(dir.path())["providers"]["ds"].clone();
    // What the app sends: the listed values of the two that stay, a new one,
    // and no key.
    let mut edit = listed_edit(&backends, "ds", "unused");
    edit.as_object_mut().unwrap().remove("apiKey");
    edit["models"]
        .as_array_mut()
        .unwrap()
        .push(body["models"][1].clone());
    backends.save_provider("ds", &edit, false).unwrap();
    let after = stored(dir.path())["providers"]["ds"].clone();
    assert_eq!(after["apiKey"], SECRET);
    assert_eq!(after["piProvider"], "deepseek");
    let kept = &after["models"][0];
    for field in ["contextWindow", "maxTokens", "reasoning", "input"] {
        assert_eq!(kept[field], saved["models"][0][field], "{field}");
    }
    assert_eq!(after["models"][1], saved["models"][1]);
    assert_eq!(after["models"][2]["id"], "deepseek-v4-pro");
    // So a later catalog is still applied to them.
    let entry = catalog_entry("deepseek", "deepseek-flash");
    let model = resolve(&backends, "ds", "deepseek-flash").await.model;
    assert_eq!(model.context_window, entry.context_window);

    // The same from values listed before the Gateway was updated.
    let mut removed = listed_edit(&backends, "ds", "unused");
    removed.as_object_mut().unwrap().remove("apiKey");
    removed["models"].as_array_mut().unwrap().pop();
    app_defaults(&mut removed["models"][0]);
    removed["models"][0]["reasoning"] = json!(false);
    backends.save_provider("ds", &removed, false).unwrap();
    let after = stored(dir.path())["providers"]["ds"].clone();
    assert_eq!(after["models"].as_array().unwrap().len(), 2);
    assert_eq!(after["models"][0]["contextWindow"], 200_000);
    assert_eq!(after["models"][1], saved["models"][1]);
}

#[test]
fn an_edit_of_the_models_keeps_a_preset_the_catalog_no_longer_has() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let body = preset_body(
        &backends,
        "deepseek",
        &["deepseek-flash", "deepseek-v4-pro"],
    );
    backends.save_provider("ds", &body, true).unwrap();
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        providers["ds"]["piProvider"] = json!("gone-service");
    });
    let saved = stored(dir.path())["providers"]["ds"].clone();
    let mut edit = listed_edit(&backends, "ds", "unused");
    edit.as_object_mut().unwrap().remove("apiKey");
    edit["models"].as_array_mut().unwrap().remove(0);
    backends.save_provider("ds", &edit, false).unwrap();
    let after = stored(dir.path())["providers"]["ds"].clone();
    assert_eq!(after["piProvider"], "gone-service");
    assert_eq!(after["models"], json!([saved["models"][1]]));
}

#[test]
fn an_edit_that_changes_more_than_the_key_is_built_again() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let ids = ["deepseek-flash", "deepseek-v4-pro"];
    let body = preset_body(&backends, "deepseek", &ids);
    backends.save_provider("ds", &body, true).unwrap();
    let current = stored(dir.path())["providers"]["ds"].clone();
    drop(backends);
    let older = |providers: &mut Value| {
        for model in providers["ds"]["models"].as_array_mut().unwrap() {
            model["thinkingLevelMap"] = json!({ "low": "older" });
        }
    };
    let backends = reopen_as(dir.path(), older);
    // One changed value: the whole backend takes the catalog's settings.
    let mut renamed = listed_edit(&backends, "ds", "replaced");
    renamed["models"][0]["name"] = json!("Renamed");
    backends.save_provider("ds", &renamed, false).unwrap();
    let saved = stored(dir.path())["providers"]["ds"].clone();
    assert_eq!(saved["models"][0]["name"], "Renamed");
    assert_eq!(saved["models"][1], current["models"][1]);
    drop(backends);
    // Without a key it is a save of the settings, not a new key.
    let backends = reopen_as(dir.path(), older);
    let mut saved_again = listed_edit(&backends, "ds", "unused");
    saved_again.as_object_mut().unwrap().remove("apiKey");
    backends.save_provider("ds", &saved_again, false).unwrap();
    let saved = stored(dir.path())["providers"]["ds"].clone();
    assert_eq!(
        saved["models"][1]["thinkingLevelMap"],
        current["models"][1]["thinkingLevelMap"]
    );
    // Another endpoint is another backend: nothing is carried over to it.
    let mut moved = bare_edit(&backends, "ds", "replaced");
    moved["baseUrl"] = json!("https://proxy.example/v1");
    backends.save_provider("ds", &moved, false).unwrap();
    let saved = stored(dir.path())["providers"]["ds"].clone();
    assert!(saved.get("piProvider").is_none());
    assert!(saved["models"][0].get("thinkingLevelMap").is_none());
    assert_eq!(saved["models"][1]["contextWindow"], 200_000);
}

#[test]
fn replacing_a_key_works_for_a_preset_the_catalog_no_longer_has() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let body = preset_body(&backends, "deepseek", &["deepseek-flash"]);
    backends.save_provider("ds", &body, true).unwrap();
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        providers["ds"]["piProvider"] = json!("gone-service");
    });
    for edit in [listed_edit, bare_edit] {
        let mut expected = stored(dir.path());
        expected["providers"]["ds"]["apiKey"] = json!("replaced");
        let body = edit(&backends, "ds", "replaced");
        backends.save_provider("ds", &body, false).unwrap();
        assert_eq!(stored(dir.path()), expected);
    }
    // It cannot be newly chosen.
    let create = listed_edit(&backends, "ds", SECRET);
    assert_eq!(
        backends.save_provider("new", &create, true).unwrap_err(),
        invalid("Unknown backend preset")
    );
    let subscription = listed_edit(&backends, "ds", "sk-ant-oat01-fake");
    assert_eq!(
        backends
            .save_provider("ds", &subscription, false)
            .unwrap_err(),
        invalid(CLAUDE_TOKEN_REFUSED)
    );
}

/// The bytes of the store, which a refresh leaves as they are.
fn store_bytes(dir: &Path) -> Vec<u8> {
    fs::read(dir.join("backends/settings.json")).unwrap()
}

fn catalog_entry(preset: &str, id: &str) -> CatalogModel {
    catalog_models(preset)
        .iter()
        .find(|model| model.id == id)
        .unwrap()
        .clone()
}

/// The settings of a model as an app wrote them without catalog data.
fn app_defaults(model: &mut Value) {
    model["contextWindow"] = json!(200_000);
    model["maxTokens"] = json!(32_000);
    model["input"] = json!(["text"]);
}

/// The request settings an older catalog could have given a model.
fn older_settings(model: &mut Value) {
    model["thinkingLevelMap"] = json!({ "low": "older" });
    model["compat"] = json!({ "older": true });
    model["headers"] = json!({ "x-older": "1" });
}

fn assert_current_settings(model: &Model, entry: &CatalogModel) {
    let id = &model.id;
    assert_eq!(
        model.compat,
        entry.compat.clone().unwrap_or_default(),
        "{id}"
    );
    assert_eq!(model.headers, entry.headers, "{id}");
    assert_eq!(model.thinking_level_map, entry.thinking_level_map, "{id}");
}

#[tokio::test]
async fn a_saved_preset_provider_takes_the_current_catalogs_settings() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let ids = ["claude-haiku-5-5", "gpt-6-luna", "deepseek-v4.1-flash"];
    let body = preset_body(&backends, "opencode-go", &ids);
    backends.save_provider("go", &body, true).unwrap();
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        let models = providers["go"]["models"].as_array_mut().unwrap();
        for model in models.iter_mut() {
            older_settings(model);
            model["api"] = json!("openai-completions");
            model["baseUrl"] = json!("https://opencode.ai/inference/go/older");
        }
        models[0]["name"] = json!("Mine");
        let mut retired = models[1].clone();
        retired["id"] = json!("retired-model");
        models.insert(1, retired);
    });
    let before = store_bytes(dir.path());
    for id in ids {
        let entry = catalog_entry("opencode-go", id);
        let resolved = resolve(&backends, "go", id).await;
        assert_current_settings(&resolved.model, &entry);
        assert_eq!(resolved.model.api, Some(entry.api), "{id}");
        assert_eq!(resolved.model.base_url, Some(entry.base_url), "{id}");
        assert_eq!(resolved.api_key.as_deref(), Some(SECRET));
    }
    let merged = backends.merged();
    let models = &merged.providers["go"].models;
    assert_eq!(
        models.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(),
        [ids[0], "retired-model", ids[1], ids[2]]
    );
    assert_eq!(models[0].name.as_deref(), Some("Mine"));
    // A model the catalog no longer has keeps what was saved.
    assert_eq!(
        serde_json::to_value(&models[1]).unwrap(),
        stored(dir.path())["providers"]["go"]["models"][1]
    );
    // What the app lists is what requests use.
    let view = &backends.snapshot()["providers"][0]["models"][0];
    assert_eq!(
        view["thinkingLevelMap"],
        json!(catalog_entry("opencode-go", ids[0]).thinking_level_map)
    );
    assert_eq!(store_bytes(dir.path()), before);
}

#[tokio::test]
async fn refreshed_routes_follow_the_endpoint_the_owner_saved() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let id = "claude-haiku-5-5";
    let body = preset_body(&backends, "opencode-go", &[id]);
    for name in ["proxy", "legacy", "unknown", "moved-api"] {
        backends.save_provider(name, &body, true).unwrap();
    }
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        for name in ["proxy", "legacy", "unknown", "moved-api"] {
            let model = &mut providers[name]["models"][0];
            older_settings(model);
            model.as_object_mut().unwrap().remove("api");
            model.as_object_mut().unwrap().remove("baseUrl");
        }
        providers["proxy"]["baseUrl"] = json!("https://proxy.example/v1");
        providers["legacy"]["baseUrl"] = json!("https://opencode.ai/zen/go/v1");
        providers["unknown"]["piProvider"] = json!("gone-service");
        providers["moved-api"]["api"] = json!("anthropic-messages");
    });
    let entry = catalog_entry("opencode-go", id);
    // A custom proxy keeps its endpoint and wire API: no route leads away.
    let proxy = resolve(&backends, "proxy", id).await;
    assert_current_settings(&proxy.model, &entry);
    assert_eq!(proxy.provider.base_url, "https://proxy.example/v1");
    assert_eq!((proxy.model.api, proxy.model.base_url), (None, None));
    let legacy = resolve(&backends, "legacy", id).await;
    assert_eq!(legacy.model.api, Some(entry.api));
    assert_eq!(legacy.model.base_url, Some(entry.base_url));
    // Without a preset of that name and API the saved settings stand.
    for name in ["unknown", "moved-api"] {
        let saved = resolve(&backends, name, id).await.model;
        assert_eq!(saved.compat["older"], true, "{name}");
        assert_eq!((saved.api, saved.base_url), (None, None), "{name}");
    }
}

#[tokio::test]
async fn limits_an_app_wrote_by_default_come_from_the_catalog() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let listed: Vec<&CatalogModel> = catalog_models("openrouter")
        .iter()
        .filter(|model| {
            model.reasoning
                && model.input == ["text", "image"]
                && model.context_window != 200_000
                && model.context_window >= 100_000
                && model.max_tokens <= model.context_window / 2
                && model.max_tokens != 32_000
        })
        .take(5)
        .collect();
    let ids: Vec<&str> = listed.iter().map(|model| model.id.as_str()).collect();
    let body = preset_body(&backends, "openrouter", &ids);
    backends.save_provider("router", &body, true).unwrap();
    // Its catalog output limit leaves no room for a request.
    let filled = catalog_models("xai")
        .iter()
        .find(|model| model.max_tokens >= model.context_window)
        .unwrap();
    let grok = preset_body(&backends, "xai", &[&filled.id]);
    backends.save_provider("grok", &grok, true).unwrap();
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        let models = providers["router"]["models"].as_array_mut().unwrap();
        for model in models.iter_mut() {
            app_defaults(model);
        }
        models[0]["reasoning"] = json!(false);
        // One value an app did not write by default keeps all of them.
        models[2]["contextWindow"] = json!(100_000);
        models[3]["maxTokens"] = json!(8_000);
        models[4]["input"] = json!(["text", "image"]);
        for index in [2, 3, 4] {
            models[index]["reasoning"] = json!(false);
        }
        app_defaults(&mut providers["grok"]["models"][0]);
    });
    let settings = |model: Model| {
        (
            model.context_window,
            model.max_tokens,
            model.input,
            model.reasoning,
        )
    };
    for entry in &listed[..2] {
        assert_eq!(
            settings(resolve(&backends, "router", &entry.id).await.model),
            (
                entry.context_window,
                entry.max_tokens,
                entry.input.clone(),
                true
            ),
            "{}",
            entry.id
        );
    }
    let text = || vec!["text".to_owned()];
    let both = || vec!["text".to_owned(), "image".to_owned()];
    for (index, kept) in [
        (2, (100_000, 32_000, text(), false)),
        (3, (200_000, 8_000, text(), false)),
        (4, (200_000, 32_000, both(), false)),
    ] {
        assert_eq!(
            settings(resolve(&backends, "router", ids[index]).await.model),
            kept,
            "{}",
            ids[index]
        );
    }
    let model = resolve(&backends, "grok", &filled.id).await.model;
    assert_eq!(
        (model.context_window, model.max_tokens),
        (filled.context_window, 32_000)
    );
}

#[tokio::test]
async fn replacing_the_key_of_a_refreshed_provider_writes_the_key_alone() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let body = preset_body(
        &backends,
        "deepseek",
        &["deepseek-flash", "deepseek-v4-pro"],
    );
    backends.save_provider("ds", &body, true).unwrap();
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        for model in providers["ds"]["models"].as_array_mut().unwrap() {
            older_settings(model);
            app_defaults(model);
            model["reasoning"] = json!(false);
        }
    });
    // What an app listed before the Gateway was updated still holds the saved
    // values.
    let mut listed_before = listed_edit(&backends, "ds", "replaced-before");
    for model in listed_before["models"].as_array_mut().unwrap() {
        app_defaults(model);
        model["reasoning"] = json!(false);
    }
    for edit in [
        listed_edit(&backends, "ds", "replaced-after"),
        listed_before,
    ] {
        let mut expected = stored(dir.path());
        expected["providers"]["ds"]["apiKey"] = edit["apiKey"].clone();
        backends.save_provider("ds", &edit, false).unwrap();
        assert_eq!(stored(dir.path()), expected, "{edit}");
        assert!(
            resolve(&backends, "ds", "deepseek-flash")
                .await
                .model
                .reasoning
        );
    }
}

/// What a Gateway from before the key-only edit left behind: the endpoint,
/// the model IDs and the key.
fn replaced_by_an_older_app(provider: &mut Value) {
    let ids: Vec<Value> = provider["models"]
        .as_array()
        .unwrap()
        .iter()
        .map(|model| model["id"].clone())
        .collect();
    let models: Vec<Value> = ids
        .into_iter()
        .map(|id| {
            json!({ "id": id, "contextWindow": 200_000, "maxTokens": 32_000,
                "reasoning": false, "input": ["text"], "compat": {} })
        })
        .collect();
    provider.as_object_mut().unwrap().remove("piProvider");
    provider["models"] = json!(models);
}

#[tokio::test]
async fn a_preset_dropped_by_an_older_key_replacement_is_recovered() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let id = "claude-haiku-5-5";
    for (name, preset, model) in [
        ("deepseek", "deepseek", "deepseek-flash"),
        ("anthropic", "anthropic", id),
        ("opencode-go", "opencode-go", id),
    ] {
        let body = preset_body(&backends, preset, &[model]);
        backends.save_provider(name, &body, true).unwrap();
    }
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        for name in ["deepseek", "anthropic", "opencode-go"] {
            replaced_by_an_older_app(&mut providers[name]);
        }
    });
    let before = store_bytes(dir.path());
    for (name, model) in [
        ("deepseek", "deepseek-flash"),
        ("anthropic", id),
        ("opencode-go", id),
    ] {
        let entry = catalog_entry(name, model);
        let resolved = resolve(&backends, name, model).await;
        assert_eq!(resolved.provider.pi_provider.as_deref(), Some(name));
        assert_current_settings(&resolved.model, &entry);
        assert_eq!(resolved.model.context_window, entry.context_window);
        assert!(resolved.model.reasoning);
        assert_eq!(resolved.model.api.is_some(), name == "opencode-go");
    }
    assert_eq!(store_bytes(dir.path()), before);
    // The list names the preset, and a key replaced from it changes the key.
    let edit = listed_edit(&backends, "deepseek", "replaced");
    assert_eq!(edit["preset"], "deepseek");
    let mut expected = stored(dir.path());
    expected["providers"]["deepseek"]["apiKey"] = json!("replaced");
    backends.save_provider("deepseek", &edit, false).unwrap();
    assert_eq!(stored(dir.path()), expected);
}

#[tokio::test]
async fn a_preset_is_recovered_only_for_its_own_name_endpoint_and_bare_settings() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let body = preset_body(&backends, "deepseek", &["deepseek-flash"]);
    backends.save_provider("deepseek", &body, true).unwrap();
    backends.save_provider("work", &body, true).unwrap();
    drop(backends);
    let backends = reopen_as(dir.path(), |providers| {
        replaced_by_an_older_app(&mut providers["work"]);
    });
    assert_eq!(
        resolve(&backends, "work", "deepseek-flash")
            .await
            .provider
            .pi_provider,
        None
    );
    drop(backends);
    let original = stored(dir.path())["providers"]["deepseek"].clone();
    type Change = fn(&mut Value);
    let changes: [(&str, Change); 6] = [
        ("another endpoint", |p| {
            p["baseUrl"] = json!("https://api.deepseek.com/v1");
        }),
        ("another API", |p| p["api"] = json!("openai-responses")),
        ("a setting of the form", |p| p["opencodeGo"] = json!(false)),
        ("a name", |p| p["models"][0]["name"] = json!("Mine")),
        ("a limit", |p| p["models"][0]["maxTokens"] = json!(8_000)),
        ("thinking", |p| p["models"][0]["reasoning"] = json!(true)),
    ];
    for (label, change) in changes {
        let backends = reopen_as(dir.path(), |providers| {
            providers["deepseek"] = original.clone();
            replaced_by_an_older_app(&mut providers["deepseek"]);
            change(&mut providers["deepseek"]);
        });
        let resolved = resolve(&backends, "deepseek", "deepseek-flash").await;
        assert_eq!(resolved.provider.pi_provider, None, "{label}");
        assert!(resolved.model.compat.is_empty(), "{label}");
    }
}

#[tokio::test]
async fn a_models_file_provider_is_used_exactly_as_written() {
    let written = json!({ "providers": { "deepseek": {
        "api": "openai-completions", "piProvider": "deepseek",
        "baseUrl": "https://api.deepseek.com", "apiKey": "file-secret",
        "models": [{ "id": "deepseek-flash" }] } } });
    let file: Models = serde_json::from_value(written).unwrap();
    let dir = tempfile::tempdir().unwrap();
    let backends = BackendService::open(dir.path(), file.clone()).unwrap();
    assert_eq!(backends.merged().providers, file.providers);
    backends.set_baseline(file.clone());
    let resolved = resolve(&backends, "deepseek", "deepseek-flash").await;
    assert!(resolved.provider == file.providers["deepseek"]);
}

/// A thinking level chosen before an update may be one the model no longer
/// offers.
#[tokio::test]
async fn a_thinking_level_the_refreshed_model_lacks_is_sent_as_the_nearest() {
    use pirc_protocol::{InferenceRequest, StopReason, ThinkingLevel};

    type Seen = Arc<std::sync::Mutex<Vec<Value>>>;
    let seen = Seen::default();
    let capture = seen.clone();
    let app = axum::Router::new().fallback(move |body: axum::Json<Value>| {
        capture.lock().unwrap().push(body.0);
        async {
            (
                [(axum::http::header::CONTENT_TYPE, "text/event-stream")],
                "data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"OK\"},\
                 \"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n",
            )
        }
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, app).await });
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let mut body = preset_body(&backends, "deepseek", &["deepseek-v4-pro"]);
    body["baseUrl"] = json!(base);
    backends.save_provider("ds", &body, true).unwrap();
    drop(backends);
    // The level was offered when the provider was added.
    let backends = reopen_as(dir.path(), |providers| {
        providers["ds"]["models"][0]["thinkingLevelMap"] = json!({ "low": "low" });
    });
    let request = InferenceRequest {
        purpose: Default::default(),
        provider_name: "ds".to_owned(),
        model_id: "deepseek-v4-pro".to_owned(),
        system_prompt: String::new(),
        messages: vec![
            serde_json::from_value(json!({ "role": "user", "content": "ping", "timestamp": 1 }))
                .unwrap(),
        ],
        tools: Vec::new(),
        thinking: ThinkingLevel::Low,
        session_id: "session".to_owned(),
        max_tokens: None,
        tool_choice: None,
    };
    let reply = Inference::new()
        .run(&*backends, &request, "node", &mut |_, _| {})
        .await;
    assert_eq!(
        reply.stop_reason,
        StopReason::Stop,
        "{:?}",
        reply.error_message
    );
    // DeepSeek V4 Pro offers high and max alone.
    assert_eq!(seen.lock().unwrap()[0]["reasoning_effort"], "high");
}

#[tokio::test]
async fn a_model_saved_without_reasoning_takes_the_catalogs_answer() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let preset = backends
        .presets()
        .iter()
        .find(|preset| preset.id == "anthropic")
        .unwrap();
    let id = preset
        .models
        .iter()
        .find(|model| model.reasoning == Some(true))
        .unwrap()
        .id
        .clone();
    for (name, given, expected) in [
        ("left-out", None, true),
        ("yes", Some(true), true),
        ("no", Some(false), false),
    ] {
        let mut model = json!({ "id": id });
        if let Some(given) = given {
            model["reasoning"] = json!(given);
        }
        backends
            .save_provider(
                name,
                &json!({ "api": preset.api, "baseUrl": preset.base_url, "preset": preset.id,
                    "apiKey": SECRET, "models": [model] }),
                true,
            )
            .unwrap();
        let resolved = resolve(&backends, name, &id).await;
        assert_eq!(resolved.model.reasoning, expected, "{name}");
    }
}

#[tokio::test]
async fn a_server_without_an_end_event_is_saved_shown_and_kept() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let body = |extra: Value| {
        let mut body = json!({ "api": "openai-completions", "baseUrl": "http://localhost:1/v1",
            "apiKey": SECRET, "models": [{ "id": "m" }] });
        body.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        body
    };
    let flag = || backends.snapshot()["providers"][0]["noEndEvent"].clone();
    let told = async || {
        let resolved = resolve(&backends, "local", "m").await;
        resolved.provider.compat.get("sendsNoEndEvent") == Some(&json!(true))
    };
    backends
        .save_provider("local", &body(json!({ "noEndEvent": true })), true)
        .unwrap();
    assert_eq!((flag(), told().await), (json!(true), true));
    // An app that does not know the field leaves it as it is, whether it
    // replaces the key or changes the models.
    backends
        .save_provider("local", &body(json!({})), false)
        .unwrap();
    assert!(told().await);
    let mut more = body(json!({}));
    more["models"] = json!([{ "id": "m" }, { "id": "n" }]);
    backends.save_provider("local", &more, false).unwrap();
    assert!(told().await);
    backends
        .save_provider("local", &body(json!({ "noEndEvent": false })), false)
        .unwrap();
    assert_eq!((flag(), told().await), (Value::Null, false));
}

#[tokio::test]
async fn a_price_of_the_users_own_model_is_saved_shown_and_kept() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    let body = |base: &str, model: Value| json!({ "api": "openai-completions", "baseUrl": base, "models": [model] });
    let base = "http://localhost:1/v1";
    let price = json!({ "input": 1.5, "output": 6.0, "cacheRead": 0.2, "cacheWrite": 0.0 });
    let priced = || {
        backends.merged().providers["local"].models[0]
            .cost
            .clone()
            .map(|cost| json!(cost))
    };
    let shown = || backends.snapshot()["providers"][0]["models"][0]["cost"].clone();
    backends
        .save_provider(
            "local",
            &body(base, json!({ "id": "m", "cost": price })),
            true,
        )
        .unwrap();
    assert_eq!(priced(), Some(price.clone()));
    assert_eq!(shown(), price);

    // Left out, it stays, whatever else of the model changes.
    for edit in [json!({ "id": "m" }), json!({ "id": "m", "maxTokens": 512 })] {
        backends
            .save_provider("local", &body(base, edit), false)
            .unwrap();
        assert_eq!(priced(), Some(price.clone()));
    }
    // `null` removes it.
    backends
        .save_provider(
            "local",
            &body(base, json!({ "id": "m", "cost": null })),
            false,
        )
        .unwrap();
    assert_eq!(priced(), None);
    assert_eq!(shown(), Value::Null);

    for bad in [
        json!({ "input": 1.0 }),
        json!({ "input": -1.0, "output": 0, "cacheRead": 0, "cacheWrite": 0 }),
        json!({ "input": 1, "output": 1, "cacheRead": 1, "cacheWrite": 1, "tiers": [] }),
    ] {
        assert!(
            backends
                .save_provider(
                    "local",
                    &body(base, json!({ "id": "m", "cost": bad })),
                    false
                )
                .is_err()
        );
    }
}

#[tokio::test]
async fn a_base_url_without_a_scheme_is_refused_by_name() {
    let dir = tempfile::tempdir().unwrap();
    let (backends, _) = service(dir.path());
    for url in [
        "api.example.com/v1",
        "localhost:11434/v1",
        "",
        "ftp://a.example",
    ] {
        let form = json!({ "api": "openai-completions", "baseUrl": url });
        let mut saved = form.clone();
        saved["models"] = json!([{ "id": "m" }]);
        let mut test = form.clone();
        test["model"] = json!({ "id": "m" });
        for error in [
            backends.save_provider("p", &saved, true).unwrap_err(),
            backends.discover(&form).await.unwrap_err(),
            backends.test_provider(&test).await.map(|_| ()).unwrap_err(),
        ] {
            assert_eq!(error.status, 400, "{url}");
            assert!(
                error.message.starts_with("baseUrl:"),
                "{url}: {}",
                error.message
            );
        }
    }
}

fn refused_url() -> BackendError {
    BackendError::new(
        400,
        "invalid_input",
        "baseUrl: Expected a full http:// or https:// URL without a user name, query or fragment",
    )
}
