use super::tests::{about, announced, app, code, posted, sent, stored};
use super::*;
use crate::test_support::call;

const ALICE: &str = "alice";
const SPACE: &str = "/api/chat-files/space";
const GIB: u64 = 1024 * 1024 * 1024;

async fn get(app: &AppState, user: &str, path: &str) -> Value {
    let (status, body) = call(app, "GET", path, Some(user), None, None).await;
    assert_eq!(status, 200, "{path}: {body}");
    body
}

/// As if files of `bytes` were sent before, in `thread`.
fn earlier(app: &AppState, thread: &str, id: &str, bytes: u64) {
    app.db
        .lock()
        .execute(
            "INSERT INTO chat_files(id,owner_user,thread_id,name,mime_type,byte_size,sha256,
               state,created_at,touched_at)
             VALUES(?1,'alice',?2,'old','text/plain',?3,?4,'ready',1,?5)",
            params![id, thread, bytes, "0".repeat(64), now_ms()],
        )
        .unwrap();
}

fn names(body: &Value) -> Vec<&str> {
    let files = body["files"].as_array().unwrap();
    files.iter().map(|f| f["name"].as_str().unwrap()).collect()
}

#[tokio::test]
async fn files_past_the_space_are_refused_and_none_is_removed() {
    let (app, _dir, thread) = app();
    let space = get(&app, ALICE, SPACE).await;
    assert_eq!(
        space,
        json!({ "usedBytes": 0, "maxBytes": 5 * GIB, "trashBytes": 0, "level": 0 })
    );
    earlier(&app, &thread, "file-old", 5 * GIB - 10);
    let (status, body) = announced(&app, ALICE, &thread, about("file-large", "a", &[0; 11])).await;
    assert_eq!((status, code(&body)), (507, "files_full"));
    assert_eq!(body["error"]["details"]["maxBytes"], 5 * GIB);
    // One that is on its way has its room already.
    let (status, _) = announced(&app, ALICE, &thread, about("file-small", "b", &[0; 6])).await;
    assert_eq!(status, 200);
    let (status, _) = announced(&app, ALICE, &thread, about("file-other", "c", &[0; 6])).await;
    assert_eq!(status, 507);
    assert_eq!(get(&app, ALICE, SPACE).await["usedBytes"], 5 * GIB - 4);
    assert_eq!(get(&app, "bob", SPACE).await["usedBytes"], 0);

    // More space, and the same file fits; less than is used is taken too.
    let change = |bytes: Value| {
        let body = json!({ "maxBytes": bytes });
        call(
            &app,
            "PUT",
            "/api/chat-files",
            Some(ALICE),
            None,
            Some(body),
        )
    };
    let (status, body) = change(json!(6 * GIB)).await;
    assert_eq!((status, &body["maxBytes"]), (200, &json!(6 * GIB)));
    let (status, _) = announced(&app, ALICE, &thread, about("file-other", "c", &[0; 6])).await;
    assert_eq!(status, 200);
    let (status, body) = change(json!(GIB)).await;
    assert_eq!((status, &body["level"]), (200, &json!(95)));
    assert_eq!(get(&app, "bob", SPACE).await["maxBytes"], 5 * GIB);
    for bad in [
        json!(0),
        json!(GIB - 1),
        json!(1025 * GIB),
        json!("6"),
        json!(null),
    ] {
        assert_eq!(change(bad.clone()).await.0, 400, "{bad}");
    }
    // It outlives a restart.
    let saved = fs::read_to_string(app.config.state_dir.join("chat-files.json")).unwrap();
    assert!(saved.contains(&GIB.to_string()), "{saved}");
}

#[tokio::test]
async fn each_level_is_told_about_once_until_files_go() {
    let (app, _dir, thread) = app();
    let levels = |bytes: u64, id: &'static str| {
        earlier(&app, &thread, id, bytes);
        space::reached(&app, ALICE).unwrap()
    };
    assert_eq!(levels(3 * GIB, "file-00a"), (0, false));
    assert_eq!(levels(GIB, "file-00b"), (80, true));
    assert_eq!(levels(1, "file-00c"), (80, false));
    assert_eq!(levels(GIB - GIB / 5, "file-00d"), (95, true));
    assert_eq!(levels(1, "file-00e"), (95, false));
    let gone = |id: &str| {
        let conn = app.db.lock();
        conn.execute("DELETE FROM chat_files WHERE id=?1", [id])
            .unwrap();
    };
    // Gone with their conversation: a new file finds the level lower.
    gone("file-00d");
    gone("file-00b");
    let (status, _) = announced(&app, ALICE, &thread, about("file-new", "n", b"1")).await;
    assert_eq!(status, 200);
    assert_eq!(levels(GIB, "file-00f"), (80, true));

    let push = space::nearly(80);
    assert_eq!(push.title, "80% of the space for files is used");
    assert_eq!(
        crate::push::text::title_text(&push.title),
        push.text.unwrap()
    );
}

#[tokio::test]
async fn every_sent_file_is_listed_searched_and_ordered() {
    let (app, _dir, thread) = app();
    for (at, (name, bytes)) in [("plan 100%.pdf", 30), ("Sea.png", 20), ("notes.txt", 40)]
        .into_iter()
        .enumerate()
    {
        let id = format!("file-00{at}");
        sent(&app, &thread, &id, name, &vec![1; bytes]).await;
        let (status, _) = posted(&app, &thread, json!({ "body": "", "fileIds": [id] })).await;
        assert_eq!(status, 201);
        app.db
            .lock()
            .execute(
                "UPDATE chat_files SET created_at=?2,mime_type=?3 WHERE id=?1",
                params![id, at, ["application/pdf", "image/png", "text/plain"][at]],
            )
            .unwrap();
    }
    // Not sent, so not listed.
    sent(&app, &thread, "file-wait", "waits.txt", b"w").await;

    let all = get(&app, ALICE, "/api/chat-files").await;
    assert_eq!(names(&all), ["notes.txt", "Sea.png", "plan 100%.pdf"]);
    assert!(all.get("next").is_none());
    assert_eq!(
        all["chats"],
        json!([{ "threadId": thread, "files": 3, "bytes": 90 }])
    );
    let file = &all["files"][0];
    assert_eq!(file["threadId"], *thread);
    assert_eq!(file["authorKind"], "user");
    let list = threads::messages(&app.db.lock(), ALICE, &thread, None).unwrap();
    let seq = list.iter().find(|m| m.id == file["messageId"]).unwrap().seq;
    assert_eq!(file["messageSeq"], seq);

    for (query, found) in [
        (
            "order=largest",
            &["notes.txt", "plan 100%.pdf", "Sea.png"][..],
        ),
        ("search=sea", &["Sea.png"]),
        ("search=100%25", &["plan 100%.pdf"]),
        ("search=%25", &["plan 100%.pdf"]),
        ("kind=image", &["Sea.png"]),
        ("kind=other", &["notes.txt", "plan 100%.pdf"]),
        ("kind=audio", &[]),
        ("in=thread_other", &[]),
        ("order=largest&after=30.file-000", &["Sea.png"]),
        ("after=1.file-001", &["plan 100%.pdf"]),
    ] {
        let body = get(&app, ALICE, &format!("/api/chat-files?{query}")).await;
        assert_eq!(names(&body), found, "{query}");
    }
    assert!(names(&get(&app, "bob", "/api/chat-files").await).is_empty());
    for bad in ["kind=zip", "order=oldest", "after=x", "other=1"] {
        let path = format!("/api/chat-files?{bad}");
        assert_eq!(
            call(&app, "GET", &path, Some(ALICE), None, None).await.0,
            400
        );
    }
}

#[tokio::test]
async fn a_long_list_comes_in_pages() {
    let (app, _dir, thread) = app();
    sent(&app, &thread, "file-one", "one", b"1").await;
    let (_, message) = posted(
        &app,
        &thread,
        json!({ "body": "", "fileIds": ["file-one"] }),
    )
    .await;
    for at in 0..120 {
        earlier(&app, &thread, &format!("file-{at:03}"), 5);
    }
    app.db
        .lock()
        .execute(
            "UPDATE chat_files SET message_id=?1",
            [message["message"]["id"].as_str().unwrap()],
        )
        .unwrap();
    let first = get(&app, ALICE, "/api/chat-files?order=largest").await;
    assert_eq!(names(&first).len(), 100);
    let next = first["next"].as_str().unwrap();
    let path = format!("/api/chat-files?order=largest&after={next}");
    let last = get(&app, ALICE, &path).await;
    assert_eq!(names(&last).len(), 21);
    assert!(last.get("next").is_none() && last.get("chats").is_none());
    let ids: std::collections::HashSet<_> = [&first, &last]
        .iter()
        .flat_map(|page| page["files"].as_array().unwrap())
        .map(|file| file["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids.len(), 121);
}

#[tokio::test]
async fn a_deleted_file_leaves_its_name_in_the_message() {
    let (app, _dir, thread) = app();
    sent(&app, &thread, "file-plan", "plan.pdf", b"plan").await;
    let delete = |user: &'static str| {
        call(
            &app,
            "DELETE",
            "/api/chat-files/file-plan",
            Some(user),
            None,
            None,
        )
    };
    // One that was not sent is taken back where it was added.
    assert_eq!(delete(ALICE).await.0, 404);
    posted(
        &app,
        &thread,
        json!({ "body": "Read", "fileIds": ["file-plan"] }),
    )
    .await;
    assert_eq!(delete("bob").await.0, 404);
    assert_eq!(stored(&app), 1);
    assert_eq!(delete(ALICE).await.0, 204);
    assert_eq!(delete(ALICE).await.0, 204);
    assert_eq!(stored(&app), 0);

    assert!(names(&get(&app, ALICE, "/api/chat-files").await).is_empty());
    assert_eq!(get(&app, ALICE, SPACE).await["usedBytes"], 0);
    let list = threads::messages(&app.db.lock(), ALICE, &thread, None).unwrap();
    let file = &list.last().unwrap().files[0];
    assert_eq!((file.name.as_str(), file.deleted), ("plan.pdf", true));
    let path = format!("/api/threads/{thread}/files/file-plan/content");
    let (status, body) = call(&app, "GET", &path, Some(ALICE), None, None).await;
    assert_eq!((status, code(&body)), (410, "file_deleted"));
}

#[tokio::test]
async fn files_in_the_trash_count_but_are_not_listed() {
    let (app, _dir, thread) = app();
    sent(&app, &thread, "file-plan", "plan.pdf", b"plan").await;
    posted(
        &app,
        &thread,
        json!({ "body": "", "fileIds": ["file-plan"] }),
    )
    .await;
    app.db
        .lock()
        .execute(
            "INSERT INTO trash(kind,ref,owner_user,deleted_at,purge_at)
             SELECT 'pot',pot_a,'alice',1,2 FROM threads WHERE id=?1",
            [&thread],
        )
        .unwrap();
    let list = get(&app, ALICE, "/api/chat-files").await;
    assert_eq!((names(&list).len(), &list["chats"]), (0, &json!([])));
    let space = get(&app, ALICE, SPACE).await;
    assert_eq!(
        (&space["usedBytes"], &space["trashBytes"]),
        (&json!(4), &json!(4))
    );
    let path = "/api/chat-files/file-plan";
    assert_eq!(
        call(&app, "DELETE", path, Some(ALICE), None, None).await.0,
        404
    );
}
