use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use serde_json::{Value, json};

use crate::agent_ops::OpContext;
use crate::app::AppState;
use crate::db::{ModeId, Store};
use crate::test_support::{app_with_env, call};
use crate::util::now_ms;

const PATH: &str = "/api/pending-proposals";

fn app() -> (AppState, tempfile::TempDir) {
    let (app, dir) = app_with_env(json!({ "providers": {} }), &[]);
    app.db
        .lock()
        .sync_remote_workspaces(
            "node",
            &[(
                "chat".into(),
                "Chat".into(),
                ModeId::new("assistant").unwrap(),
            )],
        )
        .unwrap();
    (app, dir)
}

/// A chat of `user` on the node, as its agent sees it.
fn chat(app: &AppState, user: &str, remote: &str) -> OpContext {
    let session = app
        .db
        .lock()
        .create_session(
            "node:chat",
            &format!("node://node/{remote}"),
            "node",
            remote,
            user,
        )
        .unwrap();
    let workspace = app.db.lock().get_workspace("node:chat").unwrap();
    OpContext {
        mode: app.require_mode(&workspace).unwrap(),
        session,
        workspace,
        user: user.into(),
    }
}

async fn propose_schedule(app: &AppState, chat: &OpContext) {
    let args = json!({ "prompt": "Check the build.", "cron": "0 9 * * *" });
    let op = crate::schedules::parse_op("schedule.create", &args);
    let call = crate::pots::gate::Call::new("schedule.create", &args);
    crate::schedules::run_op(app, chat, op.unwrap().unwrap(), &call)
        .await
        .unwrap();
}

async fn propose_event(app: &AppState, chat: &OpContext) {
    crate::calendar::agent::set_permissions(
        &app.db.lock(),
        &chat.user,
        crate::calendar::agent::Permissions {
            allow_read: false,
            allow_propose: true,
        },
    )
    .unwrap();
    let args = json!({ "spec": {
        "title": "Review", "description": "Private notes", "location": "",
        "start": "2026-10-21T09:00", "end": "2026-10-21T10:00",
        "timezone": "UTC", "allDay": false, "recurrence": null, "reminderMinutes": [],
    } });
    let op = crate::calendar::agent::parse_op("calendar.proposeCreate", &args);
    let call = crate::pots::gate::Call::new("calendar.proposeCreate", &args);
    crate::calendar::agent::run_op(app, chat, op.unwrap().unwrap(), &call)
        .await
        .unwrap();
}

async fn propose_memory(app: &AppState, chat: &OpContext) {
    let args = json!({
        "action": "add",
        "content": "Lives in Taipei.",
        "quote": "I live in Taipei",
        "entryIds": ["entry-1"],
    });
    let op = crate::memory::parse_op("memory.proposeUser", &args);
    // Memory belongs to a mode with full assistant access.
    let mut mode = chat.mode.clone();
    mode.assistant = pirc_protocol::mode::AssistantAccess::Full;
    let assistant = OpContext {
        session: chat.session.clone(),
        workspace: chat.workspace.clone(),
        mode,
        user: chat.user.clone(),
    };
    crate::memory::run_op(app, &assistant, op.unwrap().unwrap())
        .await
        .unwrap();
}

async fn listed(app: &AppState, user: &str) -> Vec<Value> {
    let (status, body) = call(app, "GET", PATH, Some(user), None, None).await;
    assert_eq!(status, 200, "{body}");
    body["proposals"].as_array().unwrap().clone()
}

fn of_kind<'a>(listed: &'a [Value], kind: &str) -> Vec<&'a Value> {
    listed
        .iter()
        .filter(|entry| entry["kind"] == kind)
        .collect()
}

/// How often `user` was told that the list changed, while the guard lives.
fn count_hints(app: &AppState, user: &str) -> (Arc<AtomicUsize>, crate::hints::HintGuard) {
    let count = Arc::new(AtomicUsize::new(0));
    let seen = count.clone();
    let guard = app.hints.proposals.add(
        user.to_owned(),
        Arc::new(move || {
            seen.fetch_add(1, Ordering::SeqCst);
        }),
    );
    (count, guard)
}

fn taken(count: &AtomicUsize) -> usize {
    count.swap(0, Ordering::SeqCst)
}

fn answer(app: &AppState, chat: &OpContext, entry: &Value, confirmed: bool) {
    crate::features::answer_gateway_interaction(
        app,
        &chat.session.id,
        entry["interactionId"].as_str().unwrap(),
        &chat.user,
        "web",
        Some(json!({ "confirmed": confirmed })),
    )
    .unwrap()
    .unwrap();
}

#[tokio::test]
async fn lists_the_users_own_confirmations_of_every_chat() {
    let (app, _dir) = app();
    assert!(listed(&app, "alice").await.is_empty());
    let (first, second, third) = (
        chat(&app, "alice", "c1"),
        chat(&app, "alice", "c2"),
        chat(&app, "alice", "c3"),
    );
    let theirs = chat(&app, "bob", "c4");
    propose_schedule(&app, &first).await;
    propose_event(&app, &second).await;
    propose_memory(&app, &third).await;
    propose_schedule(&app, &theirs).await;

    let mine = listed(&app, "alice").await;
    assert_eq!(mine.len(), 3, "{mine:?}");
    for (kind, chat, title) in [
        ("schedule", &first, "Schedule this task?"),
        ("calendar", &second, "Create this event?"),
        ("memory", &third, "Add USER memory?"),
    ] {
        let [entry] = of_kind(&mine, kind)[..] else {
            panic!("one {kind} proposal: {mine:?}")
        };
        // The card the chat shows: same question, same title as the push.
        let [card] = &app.pending_gateway_interactions(&chat.session.id, "alice")[..] else {
            panic!("one card in the chat")
        };
        assert_eq!(
            entry,
            &json!({
                "sessionId": chat.session.id,
                "sessionName": chat.session.name,
                "interactionId": card["id"],
                "epoch": "0",
                "kind": kind,
                "title": title,
                "createdAt": card["createdAt"],
                "expiresAt": card["expiresAt"],
            })
        );
        assert_eq!(card["request"]["title"], title);
    }
    assert_eq!(of_kind(&mine, "memory")[0]["expiresAt"], Value::Null);

    let bobs = listed(&app, "bob").await;
    assert_eq!(bobs.len(), 1);
    assert_eq!(bobs[0]["sessionId"], theirs.session.id.as_str());

    // A paired device reads it as it reads the chat; nobody else does.
    let (_, token) = app.devices.create("alice", "Phone").unwrap();
    let (status, body) = call(&app, "GET", PATH, None, Some(&token), None).await;
    assert_eq!(status, 200);
    assert_eq!(body["proposals"], Value::Array(mine));
    assert_eq!(call(&app, "GET", PATH, None, None, None).await.0, 401);
    assert_eq!(
        call(&app, "POST", PATH, Some("alice"), None, None).await.0,
        404
    );

    let (_, capabilities) = call(&app, "GET", "/api/capabilities", Some("alice"), None, None).await;
    assert_eq!(
        capabilities["features"]["pendingProposals"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
    assert_eq!(capabilities["apiVersion"], 2);
}

#[tokio::test]
async fn closed_proposals_leave_the_list_and_every_change_is_hinted() {
    let (app, _dir) = app();
    let (hints, _guard) = count_hints(&app, "alice");
    let (others, _other_guard) = count_hints(&app, "bob");
    let mine = chat(&app, "alice", "c1");

    propose_schedule(&app, &mine).await;
    assert!(taken(&hints) > 0, "a new schedule proposal");
    propose_event(&app, &mine).await;
    assert!(taken(&hints) > 0, "a new calendar proposal");
    propose_memory(&app, &mine).await;
    assert!(taken(&hints) > 0, "a new memory proposal");
    let all = listed(&app, "alice").await;

    answer(&app, &mine, of_kind(&all, "schedule")[0], false);
    assert!(taken(&hints) > 0, "a rejected schedule proposal");
    assert!(of_kind(&listed(&app, "alice").await, "schedule").is_empty());

    answer(&app, &mine, of_kind(&all, "memory")[0], true);
    assert!(taken(&hints) > 0, "an approved memory proposal");
    assert!(of_kind(&listed(&app, "alice").await, "memory").is_empty());

    // An expired one is not listed, even before the sweep has closed it.
    app.db
        .lock()
        .execute("UPDATE calendar_proposals SET expires_at=1", [])
        .unwrap();
    assert!(listed(&app, "alice").await.is_empty());
    crate::calendar::agent::sweep_expired(&app, now_ms()).unwrap();
    assert!(taken(&hints) > 0, "an expired calendar proposal");
    assert_eq!(taken(&others), 0);
}

#[tokio::test]
async fn a_deleted_chat_takes_its_confirmations_with_it() {
    let (app, _dir) = app();
    let mine = chat(&app, "alice", "c1");
    propose_schedule(&app, &mine).await;
    propose_event(&app, &mine).await;
    propose_memory(&app, &mine).await;
    let (hints, _guard) = count_hints(&app, "alice");

    app.db
        .lock()
        .begin_session_deletion(&mine.session.id, "alice")
        .unwrap();
    assert!(
        listed(&app, "alice").await.is_empty(),
        "while being deleted"
    );
    {
        let conn = app.db.lock();
        app.forget_session_memory(&conn, "alice", &mine.session.id)
            .unwrap();
        conn.finish_session_deletion(&mine.session.id).unwrap();
    }
    app.memory_changed("alice");
    assert!(taken(&hints) > 0, "the memory card of a chat that is gone");
    assert!(listed(&app, "alice").await.is_empty());
}

#[tokio::test]
async fn the_list_is_bounded_and_newest_first() {
    let (app, _dir) = app();
    let mine = chat(&app, "alice", "c1");
    propose_schedule(&app, &mine).await;
    {
        let conn = app.db.lock();
        conn.rename_session(&mine.session.id, &"n".repeat(300))
            .unwrap();
        // More than the limits on proposals let happen.
        for index in 0..60_i64 {
            conn.execute(
                "INSERT INTO schedule_proposals
                 (id,owner_user,session_id,schedule_id,spec_json,status,expires_at,created_at,operation)
                 SELECT ?1,owner_user,session_id,schedule_id,spec_json,status,expires_at,
                        created_at+?2,operation
                 FROM schedule_proposals ORDER BY created_at LIMIT 1",
                rusqlite::params![format!("copy-{index}"), index + 1],
            )
            .unwrap();
        }
    }
    let listed = listed(&app, "alice").await;
    assert_eq!(listed.len(), super::LISTED_MAX);
    assert_eq!(listed[0]["interactionId"], "copy-59");
    assert_eq!(
        listed[0]["sessionName"].as_str().unwrap().chars().count(),
        200
    );
}

#[tokio::test]
async fn a_confirmation_answered_on_one_device_says_so_on_the_others() {
    let (app, _dir) = app();
    let chat = chat(&app, "alice", "c1");
    propose_schedule(&app, &chat).await;
    let [card] = &app.pending_gateway_interactions(&chat.session.id, "alice")[..] else {
        panic!("one card in the chat")
    };
    let id = card["id"].as_str().unwrap().to_owned();
    let events = Arc::new(std::sync::Mutex::new(Vec::new()));
    let sink = events.clone();
    let _listening = app.events.subscribe_all(Arc::new(move |event| {
        sink.lock()
            .unwrap()
            .push(event.data.clone().unwrap_or_default());
    }));
    let answer_as = |client: &str, confirmed: bool| {
        crate::features::answer_gateway_interaction(
            &app,
            &chat.session.id,
            &id,
            "alice",
            client,
            Some(json!({ "confirmed": confirmed })),
        )
    };

    answer_as("phone", false).unwrap().unwrap();

    let told = events.lock().unwrap().last().unwrap().clone();
    assert_eq!(told["interactionId"], id.as_str());
    assert_eq!(told["answeredBy"], "phone");
    assert_eq!(told["confirmed"], false);
    // A press on the other device is refused with a reason.
    let refused = answer_as("desktop", true).unwrap_err();
    assert_eq!((refused.status, refused.code), (409, "stale_interaction"));
    let (status, body) = call(
        &app,
        "GET",
        &format!("/api/sessions/{}/interactions/{id}", chat.session.id),
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200, "{body}");
    let shown = crate::interaction_answers::recent(&app.db.lock(), &chat.session.id).unwrap();
    assert_eq!(shown.len(), 1);
    assert_eq!(shown[0]["status"], "answered");
    assert_eq!(shown[0]["request"]["title"], card["request"]["title"]);
}

/// The card of `chat`'s only waiting confirmation.
fn only_card(app: &AppState, chat: &OpContext) -> Value {
    let [card] = &app.pending_gateway_interactions(&chat.session.id, &chat.user)[..] else {
        panic!("one card in the chat")
    };
    card["request"].clone()
}

/// Every string and number of `values` is in the English sentence.
fn said(values: &Value, message: &str) {
    match values {
        Value::Object(map) => map
            .iter()
            // Codes, which the sentence puts in words.
            .filter(|(key, _)| !["operation", "action", "scope", "notify"].contains(&key.as_str()))
            .for_each(|(_, value)| said(value, message)),
        Value::Array(list) => list.iter().for_each(|value| said(value, message)),
        Value::String(text) => assert!(message.contains(text), "{text} in {message}"),
        Value::Number(number) => {
            assert!(
                message.contains(&number.to_string()),
                "{number} in {message}"
            );
        }
        Value::Bool(_) | Value::Null => {}
    }
}

#[tokio::test]
async fn a_schedule_card_carries_the_values_of_its_sentences() {
    let (app, _dir) = app();
    let chat = chat(&app, "alice", "c1");
    let args = json!({ "prompt": "Check the build.", "title": "Build",
        "cron": "0 9 * * *", "timezone": "Asia/Taipei", "notify": "none" });
    let op = crate::schedules::parse_op("schedule.create", &args);
    let call = crate::pots::gate::Call::new("schedule.create", &args);
    crate::schedules::run_op(&app, &chat, op.unwrap().unwrap(), &call)
        .await
        .unwrap();
    let request = only_card(&app, &chat);
    let message = request["message"].as_str().unwrap();
    let values = &request["proposal"]["values"];
    assert_eq!(request["proposal"]["code"], "schedule_change");
    assert_eq!(values["operation"], "create");
    assert_eq!(
        values["workspace"],
        json!({ "name": "Chat", "host": "node" })
    );
    assert_eq!(
        values["when"],
        json!({ "cron": "0 9 * * *", "timezone": "Asia/Taipei" })
    );
    assert_eq!(values["notify"], "none");
    assert!(message.contains("Notifications: none"), "{message}");
    assert!(values.get("model").is_none());
    said(values, message);
}

#[tokio::test]
async fn calendar_cards_carry_the_values_of_their_sentences() {
    let (app, _dir) = app();
    let chat = chat(&app, "alice", "c1");
    propose_event(&app, &chat).await;
    let request = only_card(&app, &chat);
    let fields = json!({ "start": "2026-10-21T09:00", "end": "2026-10-21T10:00",
        "timezone": "UTC", "allDay": false, "description": "Private notes" });
    assert_eq!(
        request["proposal"],
        json!({ "code": "calendar_change", "values": {
            "operation": "create", "title": "Review", "event": fields,
        } })
    );
    said(
        &request["proposal"]["values"],
        request["message"].as_str().unwrap(),
    );

    // A change and a deletion of a stored event show it as it is now.
    let event = {
        let spec = serde_json::from_value(json!({ "title": "Review",
            "start": "2026-10-21T09:00", "end": "2026-10-21T10:00", "timezone": "UTC",
            "location": "Room 1", "reminderMinutes": [10, 60],
            "recurrence": { "frequency": "weekly", "weekdays": [3] } }))
        .unwrap();
        crate::calendar::create(&app.db.lock(), "alice", "key", &spec, now_ms()).unwrap()
    };
    for (op, args, scope_key) in [
        (
            "calendar.proposeUpdate",
            json!({ "id": event.id, "revision": event.revision, "spec": { "title": "Retro",
                "start": "2026-10-22T09:00", "end": "2026-10-22T10:00", "timezone": "UTC" } }),
            "after",
        ),
        (
            "calendar.proposeDelete",
            json!({ "id": event.id, "revision": event.revision }),
            "current",
        ),
    ] {
        app.db
            .lock()
            .execute("DELETE FROM calendar_proposals", [])
            .unwrap();
        let parsed = crate::calendar::agent::parse_op(op, &args)
            .unwrap()
            .unwrap();
        let call = crate::pots::gate::Call::new(op, &args);
        crate::calendar::agent::run_op(&app, &chat, parsed, &call)
            .await
            .unwrap();
        let request = only_card(&app, &chat);
        let values = &request["proposal"]["values"];
        assert_eq!(values["scope"], "series");
        assert_eq!(values["current"]["location"], "Room 1");
        assert_eq!(values["current"]["reminderMinutes"], json!([10, 60]));
        assert_eq!(values.get("after").is_some(), scope_key == "after");
        let message = request["message"].as_str().unwrap();
        for side in ["current", "after"] {
            let Some(shown) = values.get(side) else {
                continue;
            };
            for key in ["start", "end", "timezone", "location"] {
                if let Some(text) = shown[key].as_str() {
                    assert!(message.contains(text), "{text} in {message}");
                }
            }
        }
    }
}

#[tokio::test]
async fn a_memory_card_carries_the_values_of_its_sentences() {
    let (app, _dir) = app();
    let chat = chat(&app, "alice", "c1");
    propose_memory(&app, &chat).await;
    let request = only_card(&app, &chat);
    assert_eq!(
        request["proposal"],
        json!({ "code": "memory_change", "values": {
            "action": "add", "proposed": "Lives in Taipei.", "quote": "I live in Taipei",
        } })
    );
    said(
        &request["proposal"]["values"],
        request["message"].as_str().unwrap(),
    );
}
