//! Pots and groups in the trash (`crate::trash`): what ends, what stays, and
//! how they come back.

use serde_json::{Value, json};

use super::super::store::{self, MAX_POTS};
use super::input;
use crate::app::AppState;
use crate::test_support::{app_with_models, call};

async fn ask(app: &AppState, method: &str, path: &str, body: Option<Value>) -> (u16, Value) {
    call(app, method, path, Some("alice"), None, body).await
}

fn app() -> (AppState, tempfile::TempDir) {
    let (app, dir) = app_with_models(json!({}));
    super::db_setup(&app.db.lock());
    (app, dir)
}

fn pot(app: &AppState, name: &str) -> String {
    store::create(&mut app.db.lock(), "alice", input(name))
        .unwrap()
        .id
}

async fn group(app: &AppState, name: &str, host: &str, members: &[&str]) -> String {
    let body = json!({ "name": name, "hostPotId": host, "memberPotIds": members });
    let (status, made) = ask(app, "POST", "/api/threads", Some(body)).await;
    assert_eq!(status, 201, "{made}");
    made["thread"]["id"].as_str().unwrap().to_owned()
}

async fn delete(app: &AppState, pot: &str, targets: Value) {
    let revision = store::read(&app.db.lock(), "alice", pot).unwrap().revision;
    let (status, body) = ask(
        app,
        "POST",
        &format!("/api/pots/{pot}/retire"),
        Some(json!({ "mode": "delete", "revision": revision, "targets": targets })),
    )
    .await;
    assert_eq!(status, 200, "{body}");
}

async fn restore(app: &AppState, kind: &str, id: &str) -> (u16, Value) {
    ask(
        app,
        "POST",
        &format!("/api/trash/{kind}/{id}/restore"),
        None,
    )
    .await
}

/// The ids of the chats that are listed.
async fn threads(app: &AppState) -> Vec<String> {
    let (_, body) = ask(app, "GET", "/api/threads", None).await;
    let listed = body["threads"].as_array().unwrap();
    listed
        .iter()
        .map(|thread| thread["id"].as_str().unwrap().to_owned())
        .collect()
}

fn count(app: &AppState, sql: &str, id: &str) -> i64 {
    app.db
        .lock()
        .query_row(sql, [id], |row| row.get(0))
        .unwrap()
}

#[tokio::test]
async fn a_pot_comes_back_paused_with_its_memory_settings_and_conversation() {
    let (app, _dir) = app();
    let (nova, other) = (pot(&app, "Nova"), pot(&app, "Other"));
    let direct = {
        let conn = app.db.lock();
        conn.execute(
            "INSERT INTO pot_reminders(id,pot_id,owner_user,note,due_at,created_at)
             VALUES('r1',?1,'alice','Look again',?2,0)",
            rusqlite::params![nova, crate::util::now_ms() + 60_000],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at)
             VALUES('w1','alice',?1,'w1','node:repo','Build','p','m',0,0)",
            [&nova],
        )
        .unwrap();
        crate::pots::memory::write(
            &conn,
            "alice",
            &nova,
            serde_json::from_value(json!({ "action": "add", "content": "CI runs at 2am" }))
                .unwrap(),
        )
        .unwrap();
        crate::pots::threads::direct(&conn, "alice", &nova)
            .unwrap()
            .id
    };
    let path = format!("/api/threads/{direct}/messages");
    let (status, sent) = ask(&app, "POST", &path, Some(json!({ "body": "Hello" }))).await;
    assert_eq!(status, 201, "{sent}");
    let before = store::read(&app.db.lock(), "alice", &nova).unwrap();

    delete(
        &app,
        &nova,
        json!([
            { "kind": "work", "ref": "w1", "to": { "kind": "pot", "potId": other } },
            { "kind": "reminder", "ref": "r1", "to": { "kind": "none" } },
        ]),
    )
    .await;
    // Nothing of it is listed or answers, and nothing waits to run.
    let (_, pots) = ask(&app, "GET", "/api/pots", None).await;
    assert_eq!(pots["pots"].as_array().unwrap().len(), 1);
    assert!(!threads(&app).await.contains(&direct));
    let (status, _) = ask(&app, "POST", &path, Some(json!({ "body": "Still?" }))).await;
    assert_eq!(status, 404);
    let (status, _) = ask(&app, "GET", &format!("/api/pots/{nova}"), None).await;
    assert_eq!(status, 404);
    let open = "SELECT count(*) FROM pot_wakes WHERE pot_id=?1
                  AND state IN ('queued','delivering','delivered')";
    assert_eq!(count(&app, open, &nova), 0);
    let (_, trash) = ask(&app, "GET", "/api/trash", None).await;
    assert_eq!(trash["items"][0]["name"], "Nova");
    assert!(trash["items"][0]["appearance"].is_object());

    // Its name is free meanwhile, and taken when it returns.
    pot(&app, "Nova");
    let (status, back) = restore(&app, "pot", &nova).await;
    assert_eq!((status, &back["restored"]["name"]), (200, &json!("Nova 2")));
    let after = store::read(&app.db.lock(), "alice", &nova).unwrap();
    assert_eq!(after.state, store::PotState::Paused);
    assert!(after.revision > before.revision);
    assert_eq!(after.input.work, before.input.work);
    assert_eq!(after.input.permissions, before.input.permissions);
    assert_eq!(after.input.models, before.input.models);
    let notes = crate::pots::memory::list(&app.db.lock(), "alice", &nova).unwrap();
    assert_eq!(notes[0].content, "CI runs at 2am");
    let (_, messages) = ask(&app, "GET", &path, None).await;
    assert_eq!(messages["messages"][0]["body"], "Hello");
    assert_eq!(
        count(
            &app,
            "SELECT count(*) FROM pot_reminders WHERE pot_id=?1",
            &nova
        ),
        1
    );
    assert_eq!(
        count(
            &app,
            "SELECT count(*) FROM pot_works WHERE pot_id=?1",
            &other
        ),
        1,
        "a handed-over work stays with its new owner"
    );
}

#[tokio::test]
async fn a_pot_removed_for_good_takes_its_conversation_and_leaves_its_name_in_groups() {
    let (app, _dir) = app();
    let (nova, host) = (pot(&app, "Nova"), pot(&app, "Host"));
    let team = group(&app, "Team", &host, &[&nova]).await;
    app.db
        .lock()
        .execute(
            "INSERT INTO messages(id,thread_id,seq,author_kind,author_id,body,created_at)
             VALUES('m1',?1,1,'pot',?2,'Done',1)",
            [&team, &nova],
        )
        .unwrap();
    crate::pots::threads::direct(&app.db.lock(), "alice", &nova).unwrap();
    delete(&app, &nova, json!([])).await;
    let (status, body) = ask(&app, "DELETE", &format!("/api/trash/pot/{nova}"), None).await;
    assert_eq!((status, &body["removed"]), (200, &json!(true)));
    assert_eq!(
        count(
            &app,
            "SELECT count(*) FROM threads WHERE kind='direct' AND pot_a IS NOT ?1",
            ""
        ),
        0
    );
    let (_, messages) = ask(&app, "GET", &format!("/api/threads/{team}/messages"), None).await;
    assert_eq!(messages["messages"][0]["authorName"], "Nova");
}

#[tokio::test]
async fn a_member_in_the_trash_is_still_one_when_it_returns() {
    let (app, _dir) = app();
    let (nova, host) = (pot(&app, "Nova"), pot(&app, "Host"));
    let third = pot(&app, "Third");
    let team = group(&app, "Team", &host, &[&nova, &third]).await;
    let members = async || {
        let (_, body) = ask(&app, "GET", &format!("/api/threads/{team}"), None).await;
        body["thread"]["pots"].as_array().unwrap().len()
    };
    assert_eq!(members().await, 3);
    delete(&app, &nova, json!([])).await;
    assert_eq!(members().await, 2);
    // The group is changed meanwhile, by an app that does not see the pot.
    let revision = count(&app, "SELECT revision FROM threads WHERE id=?1", &team);
    let (status, body) = ask(
        &app,
        "PATCH",
        &format!("/api/threads/{team}"),
        Some(
            json!({ "name": "Crew", "hostPotId": host, "memberPotIds": [host, third],
            "revision": revision }),
        ),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(restore(&app, "pot", &nova).await.0, 200);
    assert_eq!(members().await, 3);
}

#[tokio::test]
async fn a_group_comes_back_with_its_messages_and_needs_a_host_that_is_there() {
    let (app, _dir) = app();
    let (nova, host) = (pot(&app, "Nova"), pot(&app, "Host"));
    let team = group(&app, "Team", &host, &[&nova]).await;
    let path = format!("/api/threads/{team}/messages");
    let (status, sent) = ask(&app, "POST", &path, Some(json!({ "body": "Hello" }))).await;
    assert_eq!(status, 201, "{sent}");
    let (status, _) = ask(&app, "DELETE", &format!("/api/threads/{team}"), None).await;
    assert_eq!(status, 204);
    assert!(!threads(&app).await.contains(&team));
    let queued = "SELECT count(*) FROM pot_wakes WHERE thread_id=?1 AND state='queued'";
    assert_eq!(count(&app, queued, &team), 0);

    // A group in the trash keeps no pot from being deleted.
    delete(&app, &host, json!([])).await;
    let third = pot(&app, "Third");
    group(&app, "team", &nova, &[&third]).await;
    let (status, back) = restore(&app, "group", &team).await;
    assert_eq!((status, &back["restored"]["name"]), (200, &json!("Team 2")));
    let (_, body) = ask(&app, "GET", &format!("/api/threads/{team}"), None).await;
    assert_eq!(body["thread"]["hostPotId"], Value::Null);
    let (_, messages) = ask(&app, "GET", &path, None).await;
    assert_eq!(messages["messages"][0]["body"], "Hello");
}

#[tokio::test]
async fn a_pot_comes_back_only_while_there_is_room() {
    let (app, _dir) = app();
    let first = pot(&app, "Pot 0");
    for n in 1..MAX_POTS {
        pot(&app, &format!("Pot {n}"));
    }
    delete(&app, &first, json!([])).await;
    pot(&app, "One more");
    let (status, body) = restore(&app, "pot", &first).await;
    assert_eq!(
        (status, &body["error"]["code"]),
        (409, &json!("limit_reached"))
    );
    let (_, trash) = ask(&app, "GET", "/api/trash", None).await;
    assert_eq!(trash["items"].as_array().unwrap().len(), 1);
}
