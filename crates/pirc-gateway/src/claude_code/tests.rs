use std::os::unix::fs::PermissionsExt as _;

use super::*;
use crate::test_support::{app_with_models, call};

const SWITCH: &str = "/api/claude-code";

async fn switch(app: &AppState, enabled: bool) {
    let body = json!({ "enabled": enabled });
    let answer = call(app, "PUT", SWITCH, Some("alice"), None, Some(body.clone())).await;
    assert_eq!(answer, (200, body));
}

async fn get_json(app: &AppState, path: &str) -> (u16, Value) {
    call(app, "GET", path, Some("alice"), None, None).await
}

#[tokio::test]
async fn the_switch_is_off_until_saved_in_a_file_of_its_own() {
    let (app, _dir) = app_with_models(json!({}));
    let capability =
        || async { get_json(&app, "/api/capabilities").await.1["features"]["claudeCode"].clone() };
    assert_eq!(
        get_json(&app, SWITCH).await,
        (200, json!({ "enabled": false }))
    );
    assert_eq!(
        capability().await,
        json!({ "supported": true, "enabled": false, "version": 1 })
    );
    switch(&app, true).await;
    assert_eq!(
        get_json(&app, SWITCH).await,
        (200, json!({ "enabled": true }))
    );
    assert_eq!(capability().await["enabled"], true);
    let saved = app.config.state_dir.join("backends/claude-code.json");
    assert_eq!(
        fs::metadata(&saved).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert_eq!(fs::read_to_string(&saved).unwrap(), r#"{"enabled":true}"#);
    assert!(!app.config.state_dir.join("backends/settings.json").exists());

    for bad in [
        json!({}),
        json!({ "enabled": 1 }),
        json!({ "enabled": true, "x": 1 }),
    ] {
        let answer = call(&app, "PUT", SWITCH, Some("alice"), None, Some(bad.clone())).await;
        assert_eq!(answer.0, 400, "{bad}");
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
    assert!(enabled(&app.config.state_dir));
    fs::write(&saved, "{").unwrap();
    assert!(!enabled(&app.config.state_dir));
}

#[tokio::test]
async fn only_work_conversations_are_admitted() {
    let (app, _dir) = app_with_models(json!({}));
    switch(&app, true).await;
    let work = pirc_protocol::mode::default_work();
    require_admissible(&app, &work).unwrap();
    let mut pot = work.clone();
    pot.pot = true;
    let mut assistant = work.clone();
    assistant.assistant = pirc_protocol::mode::AssistantAccess::Full;
    for mode in [pot, assistant] {
        assert_eq!(
            require_admissible(&app, &mode).unwrap_err().code,
            "claude_code_work_only"
        );
    }
}
