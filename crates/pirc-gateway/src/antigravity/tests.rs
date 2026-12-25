use std::fs;
use std::os::unix::fs::PermissionsExt as _;

use super::*;
use crate::test_support::{app_with_models, call};

const SWITCH: &str = "/api/antigravity";

async fn put(app: &AppState, body: Value) -> (u16, Value) {
    call(app, "PUT", SWITCH, Some("alice"), None, Some(body)).await
}

async fn get_json(app: &AppState, path: &str) -> (u16, Value) {
    call(app, "GET", path, Some("alice"), None, None).await
}

#[tokio::test]
async fn the_switch_goes_on_only_with_the_current_notice() {
    let (app, _dir) = app_with_models(json!({}));
    let capability =
        || async { get_json(&app, "/api/capabilities").await.1["features"]["antigravity"].clone() };
    let off = json!({ "enabled": false, "noticeVersion": NOTICE_VERSION });
    let on = json!({ "enabled": true, "noticeVersion": NOTICE_VERSION });
    assert_eq!(get_json(&app, SWITCH).await, (200, off.clone()));
    assert_eq!(
        capability().await,
        json!({ "supported": true, "enabled": false, "version": 1 })
    );
    // No notice accepted, or another one than is current.
    for body in [
        json!({ "enabled": true }),
        json!({ "enabled": true, "noticeVersion": NOTICE_VERSION + 1 }),
        json!({ "enabled": true, "noticeVersion": 0 }),
    ] {
        let (code, answer) = put(&app, body.clone()).await;
        assert_eq!(
            (code, answer["error"]["code"].as_str()),
            (409, Some("antigravity_notice_required")),
            "{body}"
        );
        assert!(!enabled(&app.config.state_dir), "{body}");
    }
    assert_eq!(put(&app, on.clone()).await, (200, on.clone()));
    assert_eq!(get_json(&app, SWITCH).await, (200, on.clone()));
    assert_eq!(capability().await["enabled"], true);
    let saved = app.config.state_dir.join("backends/antigravity.json");
    assert_eq!(
        fs::metadata(&saved).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert_eq!(
        fs::read_to_string(&saved).unwrap(),
        format!(r#"{{"enabled":true,"noticeVersion":{NOTICE_VERSION}}}"#)
    );
    assert!(
        !app.config
            .state_dir
            .join("backends/claude-code.json")
            .exists()
    );

    // A saved acceptance of an earlier notice no longer counts.
    fs::write(&saved, r#"{"enabled":true,"noticeVersion":0}"#).unwrap();
    assert!(!enabled(&app.config.state_dir));
    assert_eq!(get_json(&app, SWITCH).await, (200, off.clone()));
    fs::write(&saved, r#"{"enabled":true}"#).unwrap();
    assert!(!enabled(&app.config.state_dir));

    // Switching off needs nothing and forgets the acceptance.
    put(&app, on).await;
    assert_eq!(put(&app, json!({ "enabled": false })).await, (200, off));
    assert_eq!(fs::read_to_string(&saved).unwrap(), r#"{"enabled":false}"#);
    for bad in [
        json!({}),
        json!({ "enabled": 1 }),
        json!({ "enabled": false, "x": 1 }),
    ] {
        assert_eq!(put(&app, bad.clone()).await.0, 400, "{bad}");
    }
    let no_identity = call(
        &app,
        "PUT",
        SWITCH,
        None,
        None,
        Some(json!({"enabled":false})),
    )
    .await;
    assert_eq!(no_identity.0, 401);
}

#[tokio::test]
async fn only_work_conversations_are_admitted() {
    let (app, _dir) = app_with_models(json!({}));
    put(
        &app,
        json!({ "enabled": true, "noticeVersion": NOTICE_VERSION }),
    )
    .await;
    let work = pirc_protocol::mode::default_work();
    require_admissible(&app, &work).unwrap();
    let mut pot = work.clone();
    pot.pot = true;
    let mut assistant = work.clone();
    assistant.assistant = pirc_protocol::mode::AssistantAccess::Full;
    for mode in [pot, assistant] {
        assert_eq!(
            require_admissible(&app, &mode).unwrap_err().code,
            "antigravity_work_only"
        );
    }
}
