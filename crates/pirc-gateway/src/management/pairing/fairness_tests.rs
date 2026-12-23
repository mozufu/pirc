//! How the open pairing requests are shared between the sources they come
//! from, through the router as a proxy sends them.

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use serde_json::{Value, json};

use crate::app::AppState;
use crate::test_support::{app_with_env, call};
use crate::util::{random_bytes, sha256_hex};

const HEADER: &str = "x-pirc-client-address";

fn app() -> (AppState, tempfile::TempDir) {
    app_with_env(json!({}), &[("PIRC_CLIENT_ADDRESS_HEADER", HEADER)])
}

/// A request as an app sent it, with what it takes to claim it.
struct Asked {
    id: String,
    verifier: String,
}

/// One `POST` without identity, the proxy stating these addresses.
async fn post(app: &AppState, path: &str, addresses: &[&str], body: Value) -> (u16, Value) {
    use tower::ServiceExt;
    let mut request = axum::http::Request::builder()
        .method("POST")
        .uri(path)
        .header("host", "a.example")
        .header("content-type", "application/json")
        .header(crate::capabilities::HEADER, "test/2")
        .header(
            crate::request_shape::REQUEST_HEADER,
            crate::request_shape::REQUEST_VALUE,
        )
        .extension(axum::extract::ConnectInfo(
            "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
        ));
    for address in addresses {
        request = request.header(HEADER, *address);
    }
    let response = crate::app::router(app.clone())
        .oneshot(
            request
                .body(axum::body::Body::from(body.to_string()))
                .unwrap(),
        )
        .await
        .unwrap();
    let status = response.status().as_u16();
    let bytes = axum::body::to_bytes(response.into_body(), 1 << 20)
        .await
        .unwrap();
    (
        status,
        serde_json::from_slice(&bytes).unwrap_or(Value::Null),
    )
}

/// Ask to pair from `address`; none when the proxy states none.
async fn ask(app: &AppState, address: Option<&str>) -> (u16, Asked) {
    let verifier = URL_SAFE_NO_PAD.encode(random_bytes::<32>());
    let body = json!({
        "deviceName": "Pixel 9",
        "platform": "android",
        "challenge": sha256_hex(&verifier),
    });
    let addresses: Vec<&str> = address.into_iter().collect();
    let (status, created) = post(app, "/api/pairing/requests", &addresses, body).await;
    let id = created["id"].as_str().unwrap_or_default().to_owned();
    (status, Asked { id, verifier })
}

/// `count` requests from `address`, each of them accepted.
async fn asked(app: &AppState, address: Option<&str>, count: usize) -> Vec<Asked> {
    let mut all = Vec::new();
    for index in 0..count {
        let (status, one) = ask(app, address).await;
        assert_eq!(status, 201, "request {index} from {address:?}");
        all.push(one);
    }
    all
}

/// What the app reads about its request.
async fn read(app: &AppState, asked: &Asked) -> (u16, Value) {
    let path = format!("/api/pairing/requests/{}/claim", asked.id);
    post(app, &path, &[], json!({ "verifier": asked.verifier })).await
}

async fn waits(app: &AppState, asked: &Asked) -> bool {
    read(app, asked).await.0 == 202
}

async fn pushed_out(app: &AppState, asked: &Asked) -> bool {
    let (status, body) = read(app, asked).await;
    (status, body["error"]["code"].as_str()) == (404, Some("pairing_replaced"))
}

/// The approval page of a signed-in browser.
async fn view(app: &AppState, asked: &Asked) -> Value {
    let path = format!("/api/pairing/approvals/{}", asked.id);
    let (status, view) = call(app, "GET", &path, Some("alice"), None, None).await;
    assert_eq!(status, 200, "{view}");
    view
}

async fn approve(app: &AppState, asked: &Asked) -> (u16, Value) {
    let path = format!("/api/pairing/approvals/{}/approve", asked.id);
    call(app, "POST", &path, Some("alice"), None, None).await
}

/// An address of its own for each `index`.
fn address(index: usize) -> String {
    format!("198.51.{}.{}", 100 + index / 200, 1 + index % 200)
}

#[tokio::test]
async fn one_source_has_a_limit_and_the_others_still_pair() {
    let (app, _dir) = app();
    asked(&app, Some("192.0.2.1"), 8).await;
    assert_eq!(ask(&app, Some("192.0.2.1")).await.0, 429, "the ninth");
    // The same address as a dual-stack proxy writes it.
    assert_eq!(ask(&app, Some("::ffff:192.0.2.1")).await.0, 429);
    asked(&app, Some("192.0.2.2"), 1).await;
    // A decided request frees its place.
    let other = asked(&app, Some("192.0.2.3"), 8).await;
    assert_eq!(ask(&app, Some("192.0.2.3")).await.0, 429);
    let deny = format!("/api/pairing/approvals/{}/deny", other[0].id);
    assert_eq!(
        call(&app, "POST", &deny, Some("alice"), None, None).await.0,
        200
    );
    asked(&app, Some("192.0.2.3"), 1).await;
}

#[tokio::test]
async fn an_ipv6_source_is_its_64() {
    let (app, _dir) = app();
    for host in 1..=8 {
        asked(&app, Some(&format!("2001:db8:1:2::{host}")), 1).await;
    }
    let same = ask(&app, Some("2001:db8:1:2:ffff:ffff:ffff:ffff")).await;
    assert_eq!(same.0, 429, "another host of the same /64");
    asked(&app, Some("2001:db8:1:3::1"), 1).await;
}

#[tokio::test]
async fn a_full_store_is_shared_between_the_sources() {
    let (app, _dir) = app();
    let first = asked(&app, Some("192.0.2.1"), 8).await;
    let second = asked(&app, Some("192.0.2.2"), 8).await;
    let third = asked(&app, Some("192.0.2.3"), 4).await;
    // The two oldest keep their places: one approved, one read in a browser.
    assert_eq!(approve(&app, &first[0]).await.0, 200);
    assert_eq!(view(&app, &first[1]).await["status"], "pending");

    asked(&app, Some("192.0.2.4"), 1).await;
    assert!(
        pushed_out(&app, &first[2]).await,
        "the oldest that may go of those that hold most"
    );
    assert!(waits(&app, &first[1]).await);
    assert_eq!(read(&app, &first[0]).await.1["status"], "approved");
    let shown = view(&app, &first[2]).await;
    assert_eq!(shown["status"], "expired", "{shown}");
    assert_eq!(shown["replaced"], true);
    assert_eq!(approve(&app, &first[2]).await.0, 409);

    // Now the second source holds most.
    asked(&app, Some("192.0.2.4"), 1).await;
    assert!(pushed_out(&app, &second[0]).await);
    assert!(waits(&app, &first[3]).await);
    // One that holds four takes from those that hold seven.
    asked(&app, Some("192.0.2.3"), 1).await;
    assert!(pushed_out(&app, &first[3]).await);
    assert!(waits(&app, &third[0]).await);
}

#[tokio::test]
async fn a_source_takes_a_place_only_from_one_that_holds_two_more() {
    let (app, _dir) = app();
    let mut all = Vec::new();
    for index in 0..20 {
        all.extend(asked(&app, Some(&address(index)), 1).await);
    }
    // Every source holds one: one with a request open gets no second.
    assert_eq!(ask(&app, Some(&address(5))).await.0, 429);
    assert!(waits(&app, &all[0]).await);
    // One with none always gets a place, the oldest one's.
    asked(&app, Some("192.0.2.9"), 1).await;
    assert!(pushed_out(&app, &all[0]).await);
    assert!(waits(&app, &all[1]).await);
}

#[tokio::test]
async fn approved_and_read_requests_are_never_pushed_out() {
    let (app, _dir) = app();
    let mut all = Vec::new();
    for index in 0..20 {
        all.extend(asked(&app, Some(&address(index)), 1).await);
    }
    for (index, one) in all.iter().enumerate() {
        if index % 2 == 0 {
            assert_eq!(approve(&app, one).await.0, 200);
        } else {
            view(&app, one).await;
        }
    }
    assert_eq!(ask(&app, Some("192.0.2.9")).await.0, 429);
    for one in &all {
        assert!(waits(&app, one).await);
    }
}

#[tokio::test]
async fn unknown_sources_keep_the_total_and_give_way_to_known_ones() {
    let (app, _dir) = app();
    // No limit of their own: all twenty places, as without the header.
    let unknown = asked(&app, None, 20).await;
    assert_eq!(ask(&app, None).await.0, 429);
    let known = asked(&app, Some("192.0.2.1"), 1).await;
    assert!(pushed_out(&app, &unknown[0]).await);
    // They take nobody's place.
    assert_eq!(ask(&app, None).await.0, 429);
    assert!(waits(&app, &known[0]).await);
    // A known source gets up to its limit out of theirs.
    asked(&app, Some("192.0.2.1"), 7).await;
    assert_eq!(ask(&app, Some("192.0.2.1")).await.0, 429);
    assert!(waits(&app, &known[0]).await);
}

#[tokio::test]
async fn an_address_that_is_repeated_or_malformed_is_unknown() {
    let (app, _dir) = app();
    for addresses in [
        vec!["192.0.2.1", "192.0.2.2"],
        vec!["192.0.2.1, 192.0.2.2"],
        vec!["192.0.2.1:443"],
    ] {
        let verifier = URL_SAFE_NO_PAD.encode(random_bytes::<32>());
        let body = json!({
            "deviceName": "Pixel",
            "platform": "android",
            "challenge": sha256_hex(&verifier),
        });
        let (status, created) = post(&app, "/api/pairing/requests", &addresses, body).await;
        assert_eq!(status, 201, "{created}");
        let id = created["id"].as_str().unwrap().to_owned();
        let shown = view(&app, &Asked { id, verifier }).await;
        assert_eq!(shown.get("sourceAddress"), None, "{addresses:?}");
    }
}

#[tokio::test]
async fn without_the_setting_the_header_says_nothing() {
    let (app, _dir) = app_with_env(json!({}), &[]);
    let all = asked(&app, Some("192.0.2.1"), 20).await;
    assert_eq!(view(&app, &all[0]).await.get("sourceAddress"), None);
    assert_eq!(ask(&app, Some("192.0.2.2")).await.0, 429);
}

#[tokio::test]
async fn the_approval_page_is_told_when_and_from_where() {
    let (app, _dir) = app();
    let one = asked(&app, Some("2001:DB8::7"), 1).await;
    let shown = view(&app, &one[0]).await;
    assert_eq!(shown["sourceAddress"], "2001:db8::7");
    let created = shown["createdAt"].as_i64().unwrap();
    let now = shown["serverNow"].as_i64().unwrap();
    assert!((0..60_000).contains(&(now - created)), "{shown}");
    assert_eq!(
        shown["expiresAt"].as_i64().unwrap() - created,
        super::PAIRING_REQUEST_TTL_MS
    );
    assert_eq!(shown.get("replaced"), None);
    let unknown = asked(&app, None, 1).await;
    let shown = view(&app, &unknown[0]).await;
    assert_eq!(shown.get("sourceAddress"), None);
    assert!(shown["createdAt"].is_i64());
}

#[tokio::test]
async fn many_replaced_requests_do_not_stop_pairing_or_management() {
    let (app, _dir) = app();
    for index in 0..1100 {
        let (status, _) = ask(&app, Some(&address(index))).await;
        assert_eq!(status, 201, "request {index}");
    }
    let (_, token) = app.devices.create("alice", "Phone").unwrap();
    let (status, body) = call(
        &app,
        "POST",
        "/api/native-management/requests",
        None,
        Some(&token),
        Some(json!({ "challenge": sha256_hex("x"), "capabilities": ["providers"] })),
    )
    .await;
    assert_eq!(status, 201, "{body}");
}
