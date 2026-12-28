//! `creationId`: a form sent again makes nothing twice.

use serde_json::{Value, json};

use crate::app::AppState;
use crate::test_support::{app_with_models, call};

async fn post(app: &AppState, user: &str, path: &str, body: &Value) -> (u16, Value) {
    call(app, "POST", path, Some(user), None, Some(body.clone())).await
}

fn app() -> (AppState, tempfile::TempDir) {
    let (app, dir) = app_with_models(json!({
        "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
            "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
        "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
            "apiKey": "k", "models": [{ "id": "gpt-5" }] }
    }));
    super::db_setup(&app.db.lock());
    (app, dir)
}

fn pot(name: &str, creation: Option<&str>) -> Value {
    let mut body = serde_json::to_value(super::input(name)).expect("a pot input");
    body["confirmCombination"] = json!(true);
    if let Some(creation) = creation {
        body["creationId"] = json!(creation);
    }
    body
}

async fn names(app: &AppState, path: &str, key: &str) -> usize {
    let (status, body) = call(app, "GET", path, Some("alice"), None, None).await;
    assert_eq!(status, 200, "{body}");
    body[key].as_array().expect("a list").len()
}

#[tokio::test]
async fn the_same_creation_id_returns_what_it_made() {
    let (app, _dir) = app();
    let body = pot("Tester", Some("form-1"));
    let (status, first) = post(&app, "alice", "/api/pots", &body).await;
    assert_eq!(status, 201, "{first}");
    let (status, again) = post(&app, "alice", "/api/pots", &body).await;
    assert_eq!((status, &again["pot"]["id"]), (201, &first["pot"]["id"]));
    assert_eq!(names(&app, "/api/pots", "pots").await, 1);
    // Another form, another owner and no ID each make their own.
    for (user, body) in [
        ("alice", pot("Helper", Some("form-2"))),
        ("bob", body.clone()),
        ("alice", pot("Tester", None)),
    ] {
        let (status, made) = post(&app, user, "/api/pots", &body).await;
        assert_eq!(status, 201, "{made}");
        assert_ne!(made["pot"]["id"], first["pot"]["id"]);
        let id = made["pot"]["id"].as_str().expect("a pot");
        assert!(id.starts_with("pot_") && id.len() == 40, "{id}");
    }
    let (status, _) = post(&app, "alice", "/api/pots", &pot("Other", Some("not an id"))).await;
    assert_eq!(status, 400);

    let group = json!({
        "name": "Team", "hostPotId": first["pot"]["id"], "creationId": "form-1",
        "memberPotIds": [first["pot"]["id"], second_pot(&app).await],
    });
    let (status, made) = post(&app, "alice", "/api/threads", &group).await;
    assert_eq!(status, 201, "{made}");
    let (_, again) = post(&app, "alice", "/api/threads", &group).await;
    assert_eq!(again["thread"]["id"], made["thread"]["id"]);
    let (_, listed) = call(&app, "GET", "/api/threads", Some("alice"), None, None).await;
    let groups = listed["threads"].as_array().expect("threads");
    assert_eq!(groups.iter().filter(|t| t["kind"] == "group").count(), 1);
}

/// What was deleted does not come back while something still names it.
#[tokio::test]
async fn a_deleted_ones_id_is_not_taken_again_while_it_is_named() {
    let (app, _dir) = app();
    let body = pot("Tester", Some("form-1"));
    let (_, first) = post(&app, "alice", "/api/pots", &body).await;
    let first = first["pot"]["id"].as_str().expect("a pot").to_owned();
    let second = second_pot(&app).await;
    let group = json!({ "name": "Team", "hostPotId": first, "memberPotIds": [first, second],
        "creationId": "form-1" });
    let (_, made) = post(&app, "alice", "/api/threads", &group).await;
    let made = made["thread"]["id"].as_str().expect("a group").to_owned();
    // A message wakes the host, and the wake outlives the group.
    let path = format!("/api/threads/{made}/messages");
    let (status, posted) = post(&app, "alice", &path, &json!({ "body": "Hello" })).await;
    assert_eq!(status, 201, "{posted}");
    let path = format!("/api/threads/{made}");
    let (status, _) = call(&app, "DELETE", &path, Some("alice"), None, None).await;
    assert!(status < 300);
    let (status, anew) = post(&app, "alice", "/api/threads", &group).await;
    assert_eq!(status, 201, "{anew}");
    assert_ne!(anew["thread"]["id"], made.as_str());
    // A pot that hosts a group is not retired before the group is settled.
    let path = format!("/api/threads/{}", anew["thread"]["id"].as_str().unwrap());
    let (status, _) = call(&app, "DELETE", &path, Some("alice"), None, None).await;
    assert!(status < 300);

    let path = format!("/api/pots/{first}/retire");
    let pot_path = format!("/api/pots/{first}");
    let (_, read) = call(&app, "GET", &pot_path, Some("alice"), None, None).await;
    let retire = json!({ "mode": "delete", "revision": read["pot"]["revision"] });
    let (status, retired) = post(&app, "alice", &path, &retire).await;
    assert_eq!(status, 200, "{retired}");
    let (status, anew) = post(&app, "alice", "/api/pots", &body).await;
    assert_eq!(status, 201, "{anew}");
    assert_ne!(anew["pot"]["id"], first.as_str());
}

/// Two presses at the same moment make one.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_same_form_twice_at_once_makes_one() {
    let (app, _dir) = app();
    let send = |path: &'static str, body: Value| {
        let app = app.clone();
        tokio::spawn(async move { post(&app, "alice", path, &body).await })
    };
    let body = pot("Tester", Some("form-1"));
    let (one, two) = tokio::join!(send("/api/pots", body.clone()), send("/api/pots", body));
    let (one, two) = (one.unwrap(), two.unwrap());
    assert_eq!((one.0, two.0), (201, 201), "{} {}", one.1, two.1);
    assert_eq!(one.1["pot"]["id"], two.1["pot"]["id"]);
    let host = one.1["pot"]["id"].clone();
    let group = json!({ "name": "Team", "hostPotId": host, "creationId": "form-2",
        "memberPotIds": [host, second_pot(&app).await] });
    let (one, two) = tokio::join!(
        send("/api/threads", group.clone()),
        send("/api/threads", group)
    );
    let (one, two) = (one.unwrap(), two.unwrap());
    assert_eq!((one.0, two.0), (201, 201), "{} {}", one.1, two.1);
    assert_eq!(one.1["thread"]["id"], two.1["thread"]["id"]);
}

async fn second_pot(app: &AppState) -> String {
    let (_, made) = post(app, "alice", "/api/pots", &pot("Second", None)).await;
    made["pot"]["id"].as_str().expect("a pot").to_string()
}
