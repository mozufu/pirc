//! The request id and the lines of failed requests and commands, through the
//! whole router.
use axum::body::Body;
use axum::http::Request;
use serde_json::{Value, json};
use tower::ServiceExt;

use crate::app::AppState;

const MARKER: &str = "MARKER-gateway-private-words";
const KEY: &str = "sk-gatewayabcdefghijklmnopqrstuvwxyz01";

fn app() -> (AppState, tempfile::TempDir) {
    crate::test_support::app_with_models(json!({}))
}

/// One request from the browser; the status and the returned request id.
async fn send(
    app: &AppState,
    method: &str,
    path: &str,
    user: Option<&str>,
    headers: &[(&str, &str)],
    body: Option<Value>,
) -> (u16, String) {
    let mut request = Request::builder()
        .method(method)
        .uri(path)
        .header("host", "a.example")
        .header("origin", "https://a.example")
        .header(crate::capabilities::HEADER, "test/2")
        .header(
            crate::request_shape::REQUEST_HEADER,
            crate::request_shape::REQUEST_VALUE,
        )
        .extension(axum::extract::ConnectInfo(
            "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
        ));
    if let Some(user) = user {
        request = request.header("x-pirc-user", user);
    }
    for (name, value) in headers {
        request = request.header(*name, *value);
    }
    let body = match body {
        Some(body) => {
            request = request.header("content-type", "application/json");
            Body::from(body.to_string())
        }
        None => Body::empty(),
    };
    let response = crate::app::router(app.clone())
        .oneshot(request.body(body).unwrap())
        .await
        .unwrap();
    let id = response.headers()["x-pirc-request-id"]
        .to_str()
        .unwrap()
        .to_owned();
    (response.status().as_u16(), id)
}

fn lines_of(capture: &crate::log::Capture, request: &str) -> Vec<Value> {
    capture
        .lines()
        .iter()
        .map(|line| serde_json::from_str::<Value>(line).unwrap())
        .filter(|line| line["request"] == request)
        .collect()
}

fn nothing_private(capture: &crate::log::Capture) {
    let all = capture.lines().join("\n");
    assert!(!all.contains(MARKER) && !all.contains(KEY), "{all}");
}

#[tokio::test]
async fn a_requests_id_is_the_clients_or_made_and_a_bad_one_is_never_logged() {
    let (app, _dir) = app();
    let capture = crate::log::capture();
    let (status, id) = send(
        &app,
        "GET",
        "/api/me",
        Some("alice"),
        &[("x-pirc-request-id", "echo1234abcd")],
        None,
    )
    .await;
    assert_eq!((status, &*id), (200, "echo1234abcd"));
    assert!(
        lines_of(&capture, &id).is_empty(),
        "a read that works is not logged"
    );

    for bad in [MARKER, KEY, "short", "UPPERCASE123"] {
        let (status, id) = send(
            &app,
            "GET",
            "/api/sessions/session_missing",
            Some("alice"),
            &[("x-pirc-request-id", bad)],
            None,
        )
        .await;
        assert_eq!(status, 404);
        assert!(id.len() == 12 && pirc_log::valid_request_id(&id), "{id}");
        assert_eq!(lines_of(&capture, &id).len(), 1);
    }
    nothing_private(&capture);
}

#[tokio::test]
async fn a_failed_request_is_logged_once_with_its_route_and_never_its_path_or_headers() {
    let (app, _dir) = app();
    let capture = crate::log::capture();
    let (status, id) = send(
        &app,
        "GET",
        &format!("/api/sessions/session_gone?token={KEY}&q={MARKER}"),
        Some("alice"),
        &[("x-note", MARKER)],
        None,
    )
    .await;
    assert_eq!(status, 404);
    let lines = lines_of(&capture, &id);
    assert_eq!(lines.len(), 1, "{lines:?}");
    let line = &lines[0];
    assert_eq!(line["event"], "request_failed");
    assert_eq!(line["level"], 30);
    assert_eq!(line["method"], "GET");
    assert_eq!(line["route"], "/api/sessions/{id}");
    assert_eq!(line["session"], "session_gone");
    assert_eq!(line["status"], 404);
    assert_eq!(line["code"], "not_found");
    assert!(line["durationMs"].is_u64());

    let bearer = format!("Bearer {KEY}");
    let (status, _) = send(
        &app,
        "GET",
        &format!("/api/{MARKER}"),
        None,
        &[("authorization", &bearer)],
        None,
    )
    .await;
    assert!(status >= 400);
    nothing_private(&capture);
}

#[tokio::test]
async fn a_command_line_links_the_request_the_command_and_the_session() {
    let (app, _dir) = app();
    let capture = crate::log::capture();
    let (status, id) = send(
        &app,
        "POST",
        "/api/sessions/session_gone/commands",
        Some("alice"),
        &[],
        Some(json!({
            "commandId": "command_log_link",
            "clientId": "phone",
            "generation": 1,
            "payload": { "type": "prompt", "message": format!("{MARKER} {KEY}") },
        })),
    )
    .await;
    assert_eq!(status, 404);
    let lines = lines_of(&capture, &id);
    let refused: Vec<&Value> = lines
        .iter()
        .filter(|line| line["event"] == "command_refused")
        .collect();
    assert_eq!(refused.len(), 1, "{lines:?}");
    assert_eq!(refused[0]["session"], "session_gone");
    assert_eq!(refused[0]["command"], "command_log_link");
    assert_eq!(refused[0]["type"], "prompt");
    assert_eq!(refused[0]["status"], 404);
    assert!(lines.iter().any(|line| line["event"] == "request_failed"));
    nothing_private(&capture);
}

#[tokio::test]
async fn a_handler_that_panics_is_one_failed_request_without_its_message() {
    let router = axum::Router::new()
        .route(
            "/boom",
            axum::routing::get(|| async {
                if !MARKER.is_empty() {
                    panic!("{MARKER} {KEY}");
                }
            }),
        )
        .layer(axum::middleware::from_fn(super::layer));
    let capture = crate::log::capture();
    let response = router
        .oneshot(
            Request::builder()
                .uri("/boom")
                .header("x-pirc-request-id", "boom1234abcd")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(response.status().as_u16(), 500);
    let lines = lines_of(&capture, "boom1234abcd");
    assert_eq!(lines.len(), 1, "{lines:?}");
    assert_eq!(lines[0]["level"], 50);
    assert_eq!(lines[0]["code"], "internal_error");
    nothing_private(&capture);
}
