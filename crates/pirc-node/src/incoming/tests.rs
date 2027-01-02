use super::*;
use crate::app::tests::workspace_test_node;
use crate::store::{ModeId, UploadKind};
use pirc_protocol::HttpMethod;

const SESSION_ROUTE: &str = "/api/sessions/:id/transfers";

async fn fixture() -> (tempfile::TempDir, Node, String) {
    let (dir, node) = workspace_test_node().await;
    let folder = dir.path().join("repository");
    fs::create_dir(&folder).unwrap();
    let session = {
        let db = node.db.lock();
        db.add_workspace(
            "repo",
            "test-node",
            "Repository",
            &folder.to_string_lossy(),
            ModeId::new("directory").unwrap(),
        )
        .unwrap();
        db.create_session("repo", "/private/one", "test-user")
            .unwrap()
            .id
    };
    (dir, node, session)
}

fn request(session: &str, transfer: Option<&str>, offset: Option<u64>, body: Body) -> Request {
    let mut params = vec![("id".to_owned(), session.to_owned())];
    params.extend(transfer.map(|id| ("transfer".to_owned(), id.to_owned())));
    Request {
        method: HttpMethod::Post,
        path: SESSION_ROUTE.into(),
        query: offset
            .map(|offset| ("offset".to_owned(), offset.to_string()))
            .into_iter()
            .collect(),
        params,
        user: "test-user".into(),
        body,
    }
}

/// A file of `size` bytes that is no picture.
fn file(size: usize) -> Vec<u8> {
    (0..size).map(|at| (at % 251) as u8).collect()
}

fn announced(name: &str, bytes: &[u8]) -> Value {
    json!({
        "transferId": "file-1", "name": name, "mimeType": "application/octet-stream",
        "byteSize": bytes.len(), "sha256": sha256_hex(bytes),
    })
}

async fn begins(node: &Node, session: &str, note: &Value) -> ApiResult<Value> {
    let request = request(session, None, None, Body::Json(note.clone()));
    begin(node.clone(), request)
        .await
        .map(|response| response.body.unwrap()["transfer"].clone())
}

async fn sends(node: &Node, session: &str, offset: usize, bytes: &[u8]) -> ApiResult<Value> {
    let body = Body::Raw {
        bytes: bytes.to_vec(),
        content_type: "application/octet-stream".into(),
    };
    piece(
        node.clone(),
        request(session, Some("file-1"), Some(offset as u64), body),
    )
    .await
    .map(|response| response.body.unwrap()["transfer"].clone())
}

fn arriving(node: &Node) -> usize {
    fs::read_dir(directory(&node.config.uploads_dir)).map_or(0, Iterator::count)
}

#[tokio::test]
async fn a_file_that_comes_in_pieces_goes_on_after_a_break() {
    let (_dir, node, session) = fixture().await;
    let bytes = file(FILE_PIECE_BYTES * 2 + 77);
    let note = announced("video.bin", &bytes);
    let begun = begins(&node, &session, &note).await.unwrap();
    assert_eq!(begun["received"], 0);
    assert_eq!(begun["pieceBytes"], FILE_PIECE_BYTES);

    let first = sends(&node, &session, 0, &bytes[..FILE_PIECE_BYTES])
        .await
        .unwrap();
    assert_eq!(first["received"], FILE_PIECE_BYTES);
    assert!(first.get("upload").is_none());
    // The answer was lost: the piece again, then a gap. Neither is taken.
    for offset in [0, FILE_PIECE_BYTES * 2] {
        let refused = sends(&node, &session, offset, &bytes[..8])
            .await
            .unwrap_err();
        assert_eq!(refused.code, "transfer_offset");
        assert_eq!(refused.details.unwrap()["received"], FILE_PIECE_BYTES);
    }
    // After the break the client asks, and goes on from there.
    let again = begins(&node, &session, &note).await.unwrap();
    assert_eq!(again["received"], FILE_PIECE_BYTES);
    sends(
        &node,
        &session,
        FILE_PIECE_BYTES,
        &bytes[FILE_PIECE_BYTES..FILE_PIECE_BYTES * 2],
    )
    .await
    .unwrap();
    let done = sends(
        &node,
        &session,
        FILE_PIECE_BYTES * 2,
        &bytes[FILE_PIECE_BYTES * 2..],
    )
    .await
    .unwrap();
    let id = done["upload"]["id"].as_str().unwrap();
    assert_eq!(done["upload"]["kind"], "file");
    assert_eq!(done["upload"]["filename"], "video.bin");
    let stored = node.db.lock().get_upload(id).unwrap();
    assert_eq!(stored.byte_size as usize, bytes.len());
    assert_eq!(
        fs::read(node.config.uploads_dir.join(&stored.storage_name)).unwrap(),
        bytes
    );
    // The last answer was lost as well.
    let known = begins(&node, &session, &note).await.unwrap();
    assert_eq!(known["upload"]["id"], id);
    let other = announced("other.bin", &bytes);
    assert_eq!(
        begins(&node, &session, &other).await.unwrap_err().status,
        409
    );
    node.close().await;
}

#[tokio::test]
async fn a_file_that_cannot_be_taken_is_refused_before_it_is_sent() {
    let (_dir, node, session) = fixture().await;
    let mut note = announced("big.bin", b"test");
    note["byteSize"] = json!(node.config.file_max_bytes + 1);
    let refused = begins(&node, &session, &note).await.unwrap_err();
    assert_eq!((refused.status, &*refused.code), (413, "file_too_large"));
    assert_eq!(
        refused.details.unwrap()["maxBytes"],
        node.config.file_max_bytes
    );

    note["byteSize"] = json!(50 * 1024 * 1024);
    let uploads = node.config.uploads_dir.clone();
    // Enough to store it, not to give it to the project too.
    disk::FREE
        .lock()
        .unwrap()
        .push((uploads.clone(), 120 * 1024 * 1024));
    let refused = begins(&node, &session, &note).await.unwrap_err();
    assert_eq!((refused.status, &*refused.code), (507, "no_space"));
    assert_eq!(arriving(&node), 0);
    disk::FREE
        .lock()
        .unwrap()
        .retain(|(dir, _)| *dir != uploads);
    begins(&node, &session, &note).await.unwrap();
    for (key, value) in [
        ("name", json!("../x")),
        ("name", json!(" ")),
        ("byteSize", json!(0)),
        ("sha256", json!("short")),
        ("mimeType", json!("text")),
        ("extra", json!(1)),
    ] {
        let mut wrong = note.clone();
        wrong[key] = value;
        let refused = begins(&node, &session, &wrong).await.unwrap_err();
        assert_eq!(refused.status, 400, "{key}");
    }
    node.close().await;
}

#[tokio::test]
async fn a_full_disk_keeps_what_arrived_and_a_damaged_file_is_dropped() {
    let (_dir, node, session) = fixture().await;
    let bytes = file(3000);
    let note = announced("notes.bin", &bytes);
    begins(&node, &session, &note).await.unwrap();
    sends(&node, &session, 0, &bytes[..1000]).await.unwrap();
    disk::FULL
        .lock()
        .unwrap()
        .push((node.config.uploads_dir.clone(), 400));
    let refused = sends(&node, &session, 1000, &bytes[1000..2000])
        .await
        .unwrap_err();
    assert_eq!((refused.status, &*refused.code), (507, "no_space"));
    // Room was made: the 400 bytes of the broken write are not in the file.
    sends(&node, &session, 1000, &bytes[1000..2000])
        .await
        .unwrap();
    let damaged = sends(&node, &session, 2000, &[0; 1000]).await.unwrap_err();
    assert_eq!((damaged.status, &*damaged.code), (409, "transfer_damaged"));
    let uploads: i64 = node
        .db
        .lock()
        .query_row("SELECT count(*) FROM uploads", [], |r| r.get(0))
        .unwrap();
    assert_eq!(uploads, 0);
    // From its start, it arrives.
    assert_eq!(begins(&node, &session, &note).await.unwrap()["received"], 0);
    let done = sends(&node, &session, 0, &bytes).await.unwrap();
    assert!(done["upload"]["id"].is_string());
    node.close().await;
}

#[tokio::test]
async fn what_arrived_goes_when_it_is_cancelled_old_or_its_conversation_goes() {
    let (_dir, node, session) = fixture().await;
    let bytes = file(3000);
    let note = announced("notes.bin", &bytes);
    let start = async || {
        begins(&node, &session, &note).await.unwrap();
        sends(&node, &session, 0, &bytes[..1000]).await.unwrap();
        assert_eq!(arriving(&node), 2);
    };
    start().await;
    let stop = request(&session, Some("file-1"), None, Body::None);
    assert_eq!(cancel(node.clone(), stop).await.unwrap().status, 204);
    assert_eq!(arriving(&node), 0);
    let unknown = sends(&node, &session, 1000, &bytes[1000..])
        .await
        .unwrap_err();
    assert_eq!(unknown.code, "transfer_unknown");

    start().await;
    sweep(&node.config.uploads_dir, SystemTime::now());
    assert_eq!(arriving(&node), 2);
    sweep(&node.config.uploads_dir, SystemTime::now() + KEPT * 2);
    assert_eq!(arriving(&node), 0);

    start().await;
    forget_session(&node.config.uploads_dir, "another");
    assert_eq!(arriving(&node), 2);
    forget_session(&node.config.uploads_dir, &session);
    assert_eq!(arriving(&node), 0);
    node.close().await;
}

#[tokio::test]
async fn only_a_picture_that_a_model_takes_is_sent_as_one() {
    let png = |size: usize| {
        let mut bytes = b"\x89PNG\r\n\x1a\n".to_vec();
        bytes.resize(size, 0);
        bytes
    };
    let (_dir, node, session) = fixture().await;
    for (size, kind) in [
        (1000, UploadKind::Image),
        (node.config.upload_max_bytes + 1, UploadKind::File),
    ] {
        let bytes = png(size);
        let note = announced("photo.png", &bytes);
        begins(&node, &session, &note).await.unwrap();
        let mut last = Value::Null;
        for (at, part) in bytes.chunks(FILE_PIECE_BYTES).enumerate() {
            last = sends(&node, &session, at * FILE_PIECE_BYTES, part)
                .await
                .unwrap();
        }
        assert_eq!(last["upload"]["kind"], json!(kind), "{size}");
        assert_eq!(last["upload"]["mimeType"], "image/png");
        let stop = request(&session, Some("file-1"), None, Body::None);
        cancel(node.clone(), stop).await.unwrap();
    }
    node.close().await;
}
