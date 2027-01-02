use super::*;
use axum::http::HeaderValue;

fn headers(values: &[&str]) -> HeaderMap {
    let mut map = HeaderMap::new();
    for value in values {
        map.append(HEADER, HeaderValue::from_str(value).unwrap());
    }
    map
}

fn uri(text: &str) -> Uri {
    text.parse().unwrap()
}

#[test]
fn only_the_current_api_version_is_served() {
    let path = uri("/api/sessions");
    assert!(require(&headers(&["app/2"]), &path, false).is_ok());
    assert!(require(&headers(&["web-1.0_x/2"]), &path, false).is_ok());
    for bad in [
        vec![],
        vec!["app/1"],
        vec!["app/3"],
        vec!["app/02"],
        vec!["app"],
        vec!["/2"],
        vec!["app/2", "app/2"],
        vec!["app/two"],
        vec!["a p p/2"],
    ] {
        let error = require(&headers(&bad), &path, false).unwrap_err();
        assert_eq!(
            (error.status, error.code),
            (426, "client_upgrade_required"),
            "{bad:?}"
        );
    }
}

#[test]
fn health_capabilities_updates_and_non_api_paths_are_exempt() {
    for path in [
        "/api/health",
        "/api/capabilities",
        "/api/updates",
        "/node/connect",
        "/",
    ] {
        assert!(
            require(&HeaderMap::new(), &uri(path), false).is_ok(),
            "{path}"
        );
    }
    for path in [
        "/api/capabilities/x",
        "/api/updates/check",
        "/api/updates/settings",
    ] {
        assert!(
            require(&HeaderMap::new(), &uri(path), false).is_err(),
            "{path}"
        );
    }
}

#[test]
fn websocket_upgrades_may_name_the_client_in_the_query() {
    let path = uri("/api/events?sessionId=s&client=web%2F2");
    assert!(require(&HeaderMap::new(), &path, true).is_ok());
    assert!(require(&HeaderMap::new(), &uri("/api/events?client=web/2"), true).is_ok());
    // Only upgrades: an ordinary request must use the header.
    assert!(require(&HeaderMap::new(), &path, false).is_err());
    assert!(require(&HeaderMap::new(), &uri("/api/events?client=web/1"), true).is_err());
    // A header, when present, wins and must itself be valid.
    assert!(require(&headers(&["web/1"]), &path, true).is_err());
}

/// The app shows a hint to an owner whose Gateway was not told where a
/// pairing request comes from.
#[tokio::test]
async fn pairing_says_whether_the_gateway_can_tell_a_requests_address() {
    for (env, known) in [
        (vec![], false),
        (
            vec![("PIRC_CLIENT_ADDRESS_HEADER", "x-pirc-client-address")],
            true,
        ),
    ] {
        let (app, _dir) = crate::test_support::app_with_env(json!({}), &env);
        let (status, body) =
            crate::test_support::call(&app, "GET", "/api/capabilities", Some("alice"), None, None)
                .await;
        assert_eq!(status, 200, "{body}");
        assert_eq!(
            body["features"]["pairing"]["clientAddress"], known,
            "{env:?}"
        );
    }
}

/// A browser saves a file itself and sends no header of ours.
#[test]
fn a_file_to_save_may_declare_its_client_in_the_address() {
    let none = headers(&[]);
    for path in [
        "/api/sessions/s1/files/download?path=a.txt&",
        "/api/sessions/s1/uploads/upload_1/content?",
        "/api/sessions/s1/archives/zip-1/content?",
    ] {
        assert!(require(&none, &uri(&format!("{path}client=web%2F2")), false).is_ok());
        assert!(require(&none, &uri(&format!("{path}client=web%2F1")), false).is_err());
        assert!(require(&none, &uri(path), false).is_err());
    }
    for path in [
        "/api/sessions/s1/files",
        "/api/sessions/s1/files/content",
        "/api/sessions/s1/archives/zip-1",
        "/api/sessions/s1/content",
        "/api/uploads/u1/content",
    ] {
        let path = uri(&format!("{path}?client=web%2F2"));
        assert!(require(&none, &path, false).is_err(), "{path}");
    }
}
