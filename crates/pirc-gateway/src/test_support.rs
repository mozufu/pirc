//! Helpers for HTTP-level tests: an app whose backends serve given models, and
//! one request through the whole router with a browser or device identity.

use std::sync::Arc;

use serde_json::Value;

use crate::app::{App, AppState};
use crate::db::Db;

/// An app on an in-memory database whose file-managed providers are `models`
/// (the `providers` object of a models file).
pub fn app_with_models(providers: Value) -> (AppState, tempfile::TempDir) {
    app_with_catalog(serde_json::json!({ "providers": providers }))
}

/// An app on an in-memory database with a whole models file: `providers` and
/// an optional `defaultModel`.
pub fn app_with_catalog(catalog: Value) -> (AppState, tempfile::TempDir) {
    app_with_env(catalog, &[])
}

/// As [`app_with_catalog`], with `PIRC_NODE_TOKENS` set to `tokens`.
pub fn app_with_node_tokens(catalog: Value, tokens: &str) -> (AppState, tempfile::TempDir) {
    app_with_env(catalog, &[("PIRC_NODE_TOKENS", tokens)])
}

/// As [`app_with_catalog`], with `extra` settings over the usual ones.
pub fn app_with_env(catalog: Value, extra: &[(&str, &str)]) -> (AppState, tempfile::TempDir) {
    app_with_options(catalog, extra, Default::default())
}

/// As [`app_with_env`], with the backends' options (a fake sign-in runner).
pub fn app_with_options(
    catalog: Value,
    extra: &[(&str, &str)],
    options: pirc_providers::backends::BackendOptions,
) -> (AppState, tempfile::TempDir) {
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().join("state");
    let env = pirc_config::Env::new(
        [
            (
                "PIRC_NODE_TOKENS",
                r#"{"node":"0123456789abcdef0123456789abcdef"}"#,
            ),
            ("PIRC_TRUSTED_PROXIES", "127.0.0.1"),
            ("PIRC_PROXY_SECRET_REQUIRED", "false"),
            ("PIRC_ALLOWED_ORIGINS", "https://a.example"),
            ("PIRC_ALLOWED_HOSTS", "a.example"),
            ("PIRC_ALLOWED_USERS", "alice,bob"),
            ("PIRC_STATE_DIR", state.to_str().unwrap()),
            ("PIRC_CONFIG_DIR", dir.path().to_str().unwrap()),
            ("PIRC_TIMEZONE", "UTC"),
            ("HOME", "/home/test"),
        ]
        .into_iter()
        .chain(extra.iter().copied()),
        "/work",
    );
    let models = serde_json::from_value(catalog).unwrap();
    let backends =
        pirc_providers::backends::BackendService::open_with(&state, models, options).unwrap();
    let app = App::new(
        pirc_config::GatewayConfig::load(&env).unwrap(),
        Arc::new(Db::memory()),
        backends,
        crate::app::test_modes(),
    );
    (app, dir)
}

/// One request as `user` from the browser (or with a device `token`).
pub async fn call(
    app: &AppState,
    method: &str,
    path: &str,
    user: Option<&str>,
    token: Option<&str>,
    body: Option<Value>,
) -> (u16, Value) {
    let (content_type, bytes) = match body {
        Some(body) => (Some("application/json"), body.to_string().into_bytes()),
        None => (None, Vec::new()),
    };
    call_with(app, method, path, user, token, content_type, bytes).await
}

/// A POST of raw `bytes` (an upload) as `user`.
pub async fn upload(app: &AppState, path: &str, user: &str, bytes: Vec<u8>) -> (u16, Value) {
    call_with(
        app,
        "POST",
        path,
        Some(user),
        None,
        Some("application/octet-stream"),
        bytes,
    )
    .await
}

async fn call_with(
    app: &AppState,
    method: &str,
    path: &str,
    user: Option<&str>,
    token: Option<&str>,
    content_type: Option<&str>,
    bytes: Vec<u8>,
) -> (u16, Value) {
    use tower::ServiceExt;
    let mut req = axum::http::Request::builder()
        .method(method)
        .uri(path)
        .header("host", "a.example")
        .header(crate::capabilities::HEADER, "test/2")
        .header(
            crate::request_shape::REQUEST_HEADER,
            crate::request_shape::REQUEST_VALUE,
        )
        .extension(axum::extract::ConnectInfo(
            "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
        ));
    if token.is_none() {
        req = req.header("origin", "https://a.example");
    }
    if let Some(user) = user {
        req = req.header("x-pirc-user", user);
    }
    if let Some(token) = token {
        req = req.header("authorization", format!("Bearer {token}"));
    }
    if let Some(content_type) = content_type {
        req = req.header("content-type", content_type);
    }
    let response = crate::app::router(app.clone())
        .oneshot(req.body(axum::body::Body::from(bytes)).unwrap())
        .await
        .unwrap();
    let code = response.status().as_u16();
    let bytes = axum::body::to_bytes(response.into_body(), 4 * 1024 * 1024)
        .await
        .unwrap();
    (code, serde_json::from_slice(&bytes).unwrap_or(Value::Null))
}

/// A request as `user` with its own `headers`, and the whole answer: also for
/// one that is not JSON, or that breaks (`None` for the bytes).
pub async fn raw(
    app: &AppState,
    method: &str,
    path: &str,
    user: &str,
    headers: &[(&str, &str)],
    bytes: Vec<u8>,
) -> (u16, axum::http::HeaderMap, Option<axum::body::Bytes>) {
    use tower::ServiceExt;
    let mut req = axum::http::Request::builder()
        .method(method)
        .uri(path)
        .header("host", "a.example")
        .header("origin", "https://a.example")
        .header("x-pirc-user", user)
        .header(crate::capabilities::HEADER, "test/2")
        .header(
            crate::request_shape::REQUEST_HEADER,
            crate::request_shape::REQUEST_VALUE,
        )
        .extension(axum::extract::ConnectInfo(
            "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
        ));
    for (name, value) in headers {
        req = req.header(*name, *value);
    }
    let response = crate::app::router(app.clone())
        .oneshot(req.body(axum::body::Body::from(bytes)).unwrap())
        .await
        .unwrap();
    let (code, headers) = (response.status().as_u16(), response.headers().clone());
    let body = axum::body::to_bytes(response.into_body(), 256 * 1024 * 1024).await;
    (code, headers, body.ok())
}

/// How many statements `run` executes on `conn`.
pub fn statements(conn: &mut rusqlite::Connection, run: impl FnOnce(&rusqlite::Connection)) -> u64 {
    use std::sync::atomic::{AtomicU64, Ordering};

    use rusqlite::trace::{TraceEvent, TraceEventCodes};

    let count = Arc::new(AtomicU64::new(0));
    let seen = count.clone();
    conn.trace_v2(
        TraceEventCodes::SQLITE_TRACE_PROFILE,
        Some(move |event: TraceEvent<'_>| {
            if let TraceEvent::Profile(..) = event {
                seen.fetch_add(1, Ordering::Relaxed);
            }
        }),
    )
    .expect("setup: trace");
    run(conn);
    conn.trace_v2(TraceEventCodes::empty(), None::<fn(TraceEvent<'_>)>)
        .expect("setup: trace off");
    count.load(Ordering::Relaxed)
}
