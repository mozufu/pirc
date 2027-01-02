use super::*;
use crate::test_support::{call, raw};
use crate::util::sha256_hex;

const ALICE: &str = "alice";

pub(super) fn app() -> (AppState, tempfile::TempDir, String) {
    let (app, dir) = crate::test_support::app_with_models(json!({}));
    let thread = {
        let mut conn = app.db.lock();
        crate::pots::tests::db_setup(&conn);
        let pot = crate::pots::tests::new_pot(&mut conn, "Tester");
        threads::direct(&conn, ALICE, &pot).unwrap().id
    };
    (app, dir, thread)
}

pub(super) fn about(id: &str, name: &str, bytes: &[u8]) -> Value {
    json!({ "fileId": id, "name": name, "mimeType": "application/pdf",
        "byteSize": bytes.len(), "sha256": sha256_hex(bytes) })
}

pub(super) async fn announced(
    app: &AppState,
    user: &str,
    thread: &str,
    body: Value,
) -> (u16, Value) {
    let path = format!("/api/threads/{thread}/files");
    call(app, "POST", &path, Some(user), None, Some(body)).await
}

async fn put(
    app: &AppState,
    user: &str,
    thread: &str,
    id: &str,
    offset: usize,
    bytes: &[u8],
) -> (u16, Value) {
    let path = format!("/api/threads/{thread}/files/{id}?offset={offset}");
    let binary = [("content-type", "application/octet-stream")];
    let (status, _, body) = raw(app, "PUT", &path, user, &binary, bytes.to_vec()).await;
    let body = serde_json::from_slice(&body.unwrap_or_default()).unwrap_or_default();
    (status, body)
}

/// Send the whole file into the thread.
pub(crate) async fn sent(app: &AppState, thread: &str, id: &str, name: &str, bytes: &[u8]) {
    let (status, body) = announced(app, ALICE, thread, about(id, name, bytes)).await;
    assert_eq!(status, 200, "{body}");
    let mut offset = 0;
    loop {
        let to = (offset + FILE_PIECE_BYTES).min(bytes.len());
        let (status, body) = put(app, ALICE, thread, id, offset, &bytes[offset..to]).await;
        assert_eq!(status, 200, "{body}");
        offset = to;
        if body["file"]["ready"] == true {
            return;
        }
    }
}

pub(crate) async fn posted(app: &AppState, thread: &str, body: Value) -> (u16, Value) {
    let path = format!("/api/threads/{thread}/messages");
    call(app, "POST", &path, Some(ALICE), None, Some(body)).await
}

async fn content_of(app: &AppState, user: &str, thread: &str, id: &str) -> (u16, Vec<u8>) {
    let path = format!("/api/threads/{thread}/files/{id}/content");
    let (status, headers, body) = raw(app, "GET", &path, user, &[], Vec::new()).await;
    if status == 200 {
        assert_eq!(headers["content-type"], "application/octet-stream");
        assert!(
            headers["content-disposition"]
                .to_str()
                .unwrap()
                .starts_with("attachment;")
        );
    }
    (status, body.unwrap_or_default().to_vec())
}

pub(super) fn code(body: &Value) -> &str {
    body["error"]["code"].as_str().unwrap_or("")
}

pub(super) fn stored(app: &AppState) -> usize {
    fs::read_dir(app.config.state_dir.join("chat-files")).map_or(0, Iterator::count)
}

fn bytes(length: usize) -> Vec<u8> {
    (0..length).map(|at| (at % 249) as u8).collect()
}

#[tokio::test]
async fn a_file_arrives_in_pieces_and_stays_with_its_message() {
    let (app, _dir, thread) = app();
    let report = bytes(FILE_PIECE_BYTES * 2 + 10);
    sent(&app, &thread, "file-report", "報告.pdf", &report).await;
    sent(&app, &thread, "file-notes", "notes.txt", b"").await;
    // Announced again, as after a lost answer, it is all here.
    let (_, again) = announced(
        &app,
        ALICE,
        &thread,
        about("file-report", "報告.pdf", &report),
    )
    .await;
    assert_eq!(again["file"]["received"], report.len());
    assert_eq!(again["file"]["ready"], true);

    let (status, body) = posted(
        &app,
        &thread,
        json!({ "body": "Read this", "fileIds": ["file-notes", "file-report"] }),
    )
    .await;
    assert_eq!(status, 201, "{body}");
    let files = &body["message"]["files"];
    assert_eq!(files[0]["name"], "notes.txt");
    assert_eq!(
        files[1],
        json!({ "id": "file-report", "name": "報告.pdf", "mimeType": "application/pdf",
            "byteSize": report.len() })
    );
    assert!(body["message"].get("onlyFiles").is_none());
    // A picture also says how large it is shown.
    let mut picture = b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR".to_vec();
    picture.extend([0, 0, 2, 0, 0, 0, 1, 0]);
    sent(&app, &thread, "file-picture", "sea.png", &picture).await;
    let (_, shown) = posted(
        &app,
        &thread,
        json!({ "body": "", "fileIds": ["file-picture"] }),
    )
    .await;
    let file = &shown["message"]["files"][0];
    assert_eq!(
        (&file["width"], &file["height"]),
        (&json!(512), &json!(256))
    );
    // Another device reads the same from the thread, and opens it.
    let list = threads::messages(&app.db.lock(), ALICE, &thread, None).unwrap();
    assert_eq!(list[list.len() - 2].files.len(), 2);
    assert_eq!(
        content_of(&app, ALICE, &thread, "file-report").await,
        (200, report)
    );
    // It was sent: it can be neither sent again nor forgotten.
    let (status, body) = posted(
        &app,
        &thread,
        json!({ "body": "Again", "fileIds": ["file-report"] }),
    )
    .await;
    assert_eq!((status, code(&body)), (409, "file_not_ready"));
    let path = format!("/api/threads/{thread}/files/file-report");
    let (status, _) = call(&app, "DELETE", &path, Some(ALICE), None, None).await;
    assert_eq!(status, 404);
}

#[tokio::test]
async fn a_message_of_files_alone_names_them_for_an_older_app() {
    let (app, _dir, thread) = app();
    sent(&app, &thread, "file-one", "a.pdf", b"one").await;
    sent(&app, &thread, "file-two", "b.pdf", b"two").await;
    let (status, body) = posted(
        &app,
        &thread,
        json!({ "body": "  ", "fileIds": ["file-one", "file-two"] }),
    )
    .await;
    assert_eq!(status, 201, "{body}");
    assert_eq!(body["message"]["body"], "a.pdf, b.pdf");
    assert_eq!(body["message"]["onlyFiles"], true);
    // Nothing at all is still no message.
    assert_eq!(posted(&app, &thread, json!({ "body": "" })).await.0, 400);
    let many: Vec<String> = (0..17).map(|at| format!("file-{at:04}")).collect();
    let (status, _) = posted(&app, &thread, json!({ "body": "x", "fileIds": many })).await;
    assert_eq!(status, 400);
}

#[tokio::test]
async fn only_its_user_reaches_a_file() {
    let (app, _dir, thread) = app();
    sent(&app, &thread, "file-secret", "s.pdf", b"secret").await;
    let about = about("file-other", "o.pdf", b"other");
    assert!(announced(&app, "bob", &thread, about).await.0 >= 400);
    assert!(put(&app, "bob", &thread, "file-secret", 0, b"x").await.0 >= 400);
    assert!(content_of(&app, "bob", &thread, "file-secret").await.0 >= 400);
    // Nor does another conversation of the user's own.
    let other = {
        let mut conn = app.db.lock();
        let pot = crate::pots::tests::new_pot(&mut conn, "Other");
        threads::direct(&conn, ALICE, &pot).unwrap().id
    };
    assert_eq!(content_of(&app, ALICE, &other, "file-secret").await.0, 404);
    let (status, _) = posted(
        &app,
        &other,
        json!({ "body": "x", "fileIds": ["file-secret"] }),
    )
    .await;
    assert_eq!(status, 409);
}

#[tokio::test]
async fn what_does_not_arrive_as_announced_is_refused() {
    let (app, _dir, thread) = app();
    let mut large = about("file-large", "l.pdf", b"");
    large["byteSize"] = json!(app.config.file_max_bytes + 1);
    let (status, body) = announced(&app, ALICE, &thread, large).await;
    assert_eq!((status, code(&body)), (413, "file_too_large"));
    for name in ["", "a/b.pdf", "a\nb.pdf"] {
        let (status, _) = announced(&app, ALICE, &thread, about("file-name", name, b"x")).await;
        assert_eq!(status, 400, "{name:?}");
    }
    let whole = about("file-damaged", "d.pdf", b"four");
    assert_eq!(announced(&app, ALICE, &thread, whole.clone()).await.0, 200);
    let (status, body) = announced(
        &app,
        ALICE,
        &thread,
        about("file-damaged", "other.pdf", b"four"),
    )
    .await;
    assert_eq!((status, code(&body)), (409, "file_exists"));
    assert_eq!(
        put(&app, ALICE, &thread, "file-damaged", 0, b"fo").await.0,
        200
    );
    // The app learns where to go on.
    let (status, body) = put(&app, ALICE, &thread, "file-damaged", 0, b"fo").await;
    assert_eq!((status, code(&body)), (409, "transfer_offset"));
    assert_eq!(body["error"]["details"]["received"], 2);
    let (status, body) = put(&app, ALICE, &thread, "file-damaged", 2, b"xx").await;
    assert_eq!((status, code(&body)), (409, "transfer_damaged"));
    // Not all of it is here: it is not sent.
    let (status, _) = posted(
        &app,
        &thread,
        json!({ "body": "x", "fileIds": ["file-damaged"] }),
    )
    .await;
    assert_eq!(status, 409);
    let path = format!("/api/threads/{thread}/files/file-damaged");
    assert_eq!(
        call(&app, "DELETE", &path, Some(ALICE), None, None).await.0,
        204
    );
    assert_eq!(
        put(&app, ALICE, &thread, "file-damaged", 0, b"four")
            .await
            .0,
        404
    );
}

#[tokio::test]
async fn files_never_sent_are_removed_after_a_day() {
    let (app, _dir, thread) = app();
    sent(&app, &thread, "file-sent", "s.pdf", b"sent").await;
    sent(&app, &thread, "file-left", "l.pdf", b"left").await;
    posted(
        &app,
        &thread,
        json!({ "body": "x", "fileIds": ["file-sent"] }),
    )
    .await;
    fs::write(
        app.config.state_dir.join("chat-files/file-nobody.part"),
        "x",
    )
    .unwrap();
    sweep(&app, now_ms()).unwrap();
    assert_eq!(stored(&app), 2);
    sweep(&app, now_ms() + WAITS_MS + 1000).unwrap();
    assert_eq!(stored(&app), 1);
    assert_eq!(content_of(&app, ALICE, &thread, "file-sent").await.0, 200);
    // A conversation that is gone takes its files along.
    app.db
        .lock()
        .execute("DELETE FROM threads WHERE id=?1", [&thread])
        .unwrap();
    sweep(&app, now_ms()).unwrap();
    assert_eq!(stored(&app), 0);
}

#[tokio::test]
async fn a_file_from_outside_stays_so_when_it_is_sent_on() {
    let (app, _dir, thread) = app();
    sent(&app, &thread, "file-clean", "c.pdf", b"mine").await;
    sent(&app, &thread, "file-known", "k.pdf", b"from the web").await;
    let message = {
        app.db
            .lock()
            .execute(
                "UPDATE chat_files SET trust='external' WHERE id='file-known'",
                [],
            )
            .unwrap();
        posted(
            &app,
            &thread,
            json!({ "body": "x", "fileIds": ["file-clean"] }),
        )
        .await;
        app.db
            .lock()
            .query_row(
                "SELECT input_trust FROM pot_wakes ORDER BY rowid DESC LIMIT 1",
                [],
                |r| r.get::<_, String>(0),
            )
            .unwrap()
    };
    assert_eq!(message, "clean");
    // The same content under another name, uploaded by the user.
    sent(&app, &thread, "file-again", "mine.pdf", b"from the web").await;
    posted(
        &app,
        &thread,
        json!({ "body": "y", "fileIds": ["file-again"] }),
    )
    .await;
    let trust: String = app
        .db
        .lock()
        .query_row(
            "SELECT input_trust FROM pot_wakes ORDER BY rowid DESC LIMIT 1",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(trust, "external");
}
