use super::super::tests::{app, count, disk_app, input};
use super::*;
use crate::db::Db;

fn prepared(app: &AppState) -> Input {
    let mut input = input();
    input.submission.attachments[0].sha256 = sha256_hex(b"test");
    reserve(&mut app.db.lock(), "alice", &input).unwrap();
    input
}
fn file(app: &AppState, operation: &str) -> PathBuf {
    let row = lookup(&app.db.lock(), "alice", operation).unwrap();
    root(app).join(row.session_id).join("file-1.bin")
}
#[test]
fn immutable_file_retries_and_receipts_survive_response_loss_and_restart() {
    let (app, _dir) = disk_app();
    let path = app.config.state_dir.join("gateway.sqlite");
    prepared(&app);
    let first = stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    assert_eq!(first.staged_attachment_ids, ["file-1"]);
    let location = file(&app, "draft-1");
    assert_eq!(fs::read(&location).unwrap(), b"test");
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    assert_eq!(
        count(&app.db.lock(), "conversation_submission_attachments"),
        1
    );
    assert_eq!(fs::read_dir(location.parent().unwrap()).unwrap().count(), 1);
    assert_eq!(count(&app.db.lock(), "sessions"), 0);
    assert_eq!(count(&app.db.lock(), "commands"), 0);
    let reopened = Db::open(&path).unwrap();
    assert_eq!(
        lookup(&reopened.lock(), "alice", "draft-1")
            .unwrap()
            .staged_attachment_ids,
        ["file-1"]
    );
    assert_eq!(
        fs::metadata(&location).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert_eq!(
        fs::metadata(location.parent().unwrap())
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o700
    );
}
#[test]
fn wrong_owner_manifest_size_or_checksum_never_writes_a_file() {
    let (app, _dir) = app();
    prepared(&app);
    for (owner, id, bytes, status) in [
        ("bob", "file-1", b"test".as_slice(), 404),
        ("alice", "missing", b"test".as_slice(), 404),
        ("alice", "file-1", b"bad!".as_slice(), 409),
        ("alice", "file-1", b"bad".as_slice(), 409),
    ] {
        assert_eq!(
            stage(&app, owner, "draft-1", id, bytes).unwrap_err().status,
            status
        );
    }
    assert!(!root(&app).exists());
    assert_eq!(
        count(&app.db.lock(), "conversation_submission_attachments"),
        0
    );
}
#[test]
fn crash_after_complete_file_before_receipt_is_adopted_without_overwriting() {
    let (app, _dir) = app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    app.db
        .lock()
        .execute("DELETE FROM conversation_submission_attachments", [])
        .unwrap();
    let location = file(&app, "draft-1");
    let before = fs::metadata(&location).unwrap().modified().unwrap();
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    assert_eq!(fs::metadata(&location).unwrap().modified().unwrap(), before);
    assert_eq!(
        count(&app.db.lock(), "conversation_submission_attachments"),
        1
    );
    // Unexpected content is left intact, rather than silently replaced.
    fs::write(&location, b"oops").unwrap();
    assert_eq!(
        stage(&app, "alice", "draft-1", "file-1", b"test")
            .unwrap_err()
            .status,
        503
    );
    assert_eq!(fs::read(&location).unwrap(), b"oops");
    assert!(
        lookup(&app.db.lock(), "alice", "draft-1")
            .unwrap()
            .staged_attachment_ids
            .is_empty()
    );
}
#[test]
fn cancellation_keeps_a_durable_cleanup_job_and_retry_cannot_revive_files() {
    let (app, _dir) = app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    let location = file(&app, "draft-1");
    let cancelled = cancel(&app.db.lock(), "alice", "draft-1").unwrap();
    assert!(cancelled.cleanup_pending);
    assert!(cancelled.staged_attachment_ids.is_empty());
    assert!(location.exists());
    assert_eq!(sweep(&app, now_ms()).unwrap(), 1);
    assert!(!location.exists());
    assert!(
        !lookup(&app.db.lock(), "alice", "draft-1")
            .unwrap()
            .cleanup_pending
    );
    assert_eq!(
        stage(&app, "alice", "draft-1", "file-1", b"test")
            .unwrap_err()
            .status,
        409
    );
    assert!(!location.exists());
    cancel(&app.db.lock(), "alice", "draft-1").unwrap();
    assert_eq!(sweep(&app, now_ms()).unwrap(), 0);
}
#[test]
fn seven_day_expiry_removes_only_unaccepted_bytes_and_preserves_the_draft() {
    let (app, _dir) = app();
    let input = prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    let location = file(&app, "draft-1");
    let deadline = lookup(&app.db.lock(), "alice", "draft-1")
        .unwrap()
        .attachments_expires_at
        .unwrap();
    assert!(deadline >= now_ms() + RETENTION_MS - 1000);
    assert_eq!(sweep(&app, deadline - 1).unwrap(), 0);
    assert!(location.exists());
    assert_eq!(sweep(&app, deadline).unwrap(), 1);
    assert!(!location.exists());
    let row = lookup(&app.db.lock(), "alice", "draft-1").unwrap();
    assert_eq!(row.state, Phase::Preparing);
    assert_eq!(row.submission.unwrap().message, input.submission.message);
    assert!(row.staged_attachment_ids.is_empty());
    assert_eq!(row.attachments_expired_at, Some(deadline));
    let restaged = stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    assert_eq!(restaged.staged_attachment_ids, ["file-1"]);
    assert!(restaged.attachments_expired_at.is_none());
}
#[test]
fn expiry_cleans_an_unreceipted_crash_orphan_too() {
    let (app, _dir) = app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    app.db
        .lock()
        .execute("DELETE FROM conversation_submission_attachments", [])
        .unwrap();
    let location = file(&app, "draft-1");
    let dir = location.parent().unwrap();
    fs::write(
        dir.join(".file-1.01234567-89ab-cdef-0123-456789abcdef.part"),
        b"partial",
    )
    .unwrap();
    let deadline = lookup(&app.db.lock(), "alice", "draft-1")
        .unwrap()
        .attachments_expires_at
        .unwrap();
    assert_eq!(sweep(&app, deadline).unwrap(), 1);
    assert!(!dir.exists());
}
#[test]
fn cleanup_refuses_unknown_files_and_symlinked_directories() {
    use std::os::unix::fs::symlink;
    let (app, dir) = app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    let location = file(&app, "draft-1");
    let unknown = location.parent().unwrap().join("user.txt");
    fs::write(&unknown, b"user data").unwrap();
    cancel(&app.db.lock(), "alice", "draft-1").unwrap();
    assert_eq!(sweep(&app, now_ms()).unwrap(), 0);
    assert!(location.exists());
    assert_eq!(fs::read(&unknown).unwrap(), b"user data");
    fs::remove_file(&unknown).unwrap();
    fs::remove_file(&location).unwrap();
    fs::remove_dir(location.parent().unwrap()).unwrap();
    let outside = dir.path().join("outside");
    fs::create_dir(&outside).unwrap();
    fs::write(outside.join("file-1.bin"), b"user data").unwrap();
    symlink(&outside, location.parent().unwrap()).unwrap();
    assert_eq!(sweep(&app, now_ms()).unwrap(), 0);
    assert_eq!(fs::read(outside.join("file-1.bin")).unwrap(), b"user data");
}
#[test]
fn deleted_workspaces_queue_bytes_without_touching_other_operations() {
    let (app, _dir) = app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    let first = file(&app, "draft-1");
    let mut other = input();
    other.operation_id = "other".into();
    other.submission.workspace_id = "node:other".into();
    other.submission.attachments[0].sha256 = sha256_hex(b"test");
    reserve(&mut app.db.lock(), "alice", &other).unwrap();
    stage(&app, "alice", "other", "file-1", b"test").unwrap();
    let kept = file(&app, "other");
    app.db
        .lock()
        .begin_workspace_deletion("node:repo", "alice")
        .unwrap();
    sweep(&app, now_ms()).unwrap();
    assert!(!first.exists());
    assert_eq!(fs::read(&kept).unwrap(), b"test");
}

fn separate_connection(app: &AppState) -> AppState {
    crate::app::App::new(
        app.config.clone(),
        Arc::new(Db::open(&app.config.database_path).unwrap()),
        app.backends.clone(),
        crate::app::test_modes(),
    )
}
#[test]
fn independent_connections_upload_once_and_cancellation_wins_without_revival() {
    let (app, _dir) = disk_app();
    prepared(&app);
    let apps = (0..4)
        .map(|_| separate_connection(&app))
        .collect::<Vec<_>>();
    let barrier = std::sync::Barrier::new(4);
    std::thread::scope(|scope| {
        let handles = apps
            .iter()
            .map(|app| {
                scope.spawn(|| {
                    barrier.wait();
                    stage(app, "alice", "draft-1", "file-1", b"test").unwrap();
                })
            })
            .collect::<Vec<_>>();
        for handle in handles {
            handle.join().unwrap();
        }
    });
    let location = file(&app, "draft-1");
    assert_eq!(fs::read_dir(location.parent().unwrap()).unwrap().count(), 1);
    assert_eq!(
        count(&app.db.lock(), "conversation_submission_attachments"),
        1
    );
    let barrier = std::sync::Barrier::new(2);
    std::thread::scope(|scope| {
        let upload = scope.spawn(|| {
            barrier.wait();
            let result = stage(&apps[0], "alice", "draft-1", "file-1", b"test");
            if let Err(error) = result {
                assert_eq!(error.code, "submission_cancelled");
            }
        });
        let discard = scope.spawn(|| {
            barrier.wait();
            cancel(&apps[1].db.lock(), "alice", "draft-1").unwrap();
        });
        upload.join().unwrap();
        discard.join().unwrap();
    });
    assert_eq!(
        lookup(&app.db.lock(), "alice", "draft-1").unwrap().state,
        Phase::Cancelled
    );
    sweep(&app, now_ms()).unwrap();
    assert!(!location.exists());
    assert_eq!(
        count(&app.db.lock(), "conversation_submission_attachments"),
        0
    );
}

#[tokio::test]
async fn startup_worker_recovers_cancelled_files_after_database_reopen() {
    let (app, _dir) = disk_app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    let location = file(&app, "draft-1");
    cancel(&app.db.lock(), "alice", "draft-1").unwrap();
    let restarted = separate_connection(&app);
    start_cleanup(&restarted);
    tokio::time::timeout(Duration::from_secs(2), async {
        loop {
            if !lookup(&restarted.db.lock(), "alice", "draft-1")
                .unwrap()
                .cleanup_pending
            {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    })
    .await
    .unwrap();
    assert!(!location.exists());
}

#[tokio::test]
async fn raw_json_attachment_round_trips_through_paired_device_http() {
    use tower::ServiceExt;
    let (app, _dir) = app();
    let (_, token) = app.devices.create("alice", "Android").unwrap();
    let mut input = input();
    let bytes = b"{\"draft\":true}";
    input.submission.attachments[0].name = "data.json".into();
    input.submission.attachments[0].mime_type = "application/json".into();
    input.submission.attachments[0].byte_size = bytes.len() as u64;
    input.submission.attachments[0].sha256 = sha256_hex(bytes);
    reserve(&mut app.db.lock(), "alice", &input).unwrap();
    for (user, content_type, content, expected) in [
        ("bob", "application/octet-stream", bytes.as_slice(), 404),
        ("alice", "application/json", bytes.as_slice(), 400),
        ("alice", "application/octet-stream", b"bad".as_slice(), 409),
        ("native", "application/octet-stream", bytes.as_slice(), 200),
        ("alice", "application/octet-stream", bytes.as_slice(), 200),
    ] {
        let mut request = axum::http::Request::builder()
            .header(crate::capabilities::HEADER, "test/2")
            .method("PUT")
            .uri("/api/conversation-submissions/draft-1/attachments/file-1")
            .header("host", "a.example")
            .header(
                crate::request_shape::REQUEST_HEADER,
                crate::request_shape::REQUEST_VALUE,
            )
            .header("content-type", content_type)
            .extension(axum::extract::ConnectInfo(
                "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
            ));
        request = if user == "native" {
            request.header("authorization", format!("Bearer {token}"))
        } else {
            request
                .header("x-pirc-user", user)
                .header("origin", "https://a.example")
        };
        let response = crate::app::router(app.clone())
            .oneshot(
                request
                    .body(axum::body::Body::from(content.to_vec()))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(
            response.status().as_u16(),
            expected,
            "{user} {content_type}"
        );
        if expected == 200 {
            let body = axum::body::to_bytes(response.into_body(), 1024 * 1024)
                .await
                .unwrap();
            let body: Value = serde_json::from_slice(&body).unwrap();
            assert_eq!(
                body["preparation"]["stagedAttachmentIds"],
                json!(["file-1"])
            );
            assert_eq!(body["preparation"]["accepted"], false);
        }
    }
    assert_eq!(fs::read(file(&app, "draft-1")).unwrap(), bytes);
    assert_eq!(count(&app.db.lock(), "sessions"), 0);
}

#[test]
fn failed_cleanup_page_does_not_starve_later_owned_files() {
    let (app, _dir) = app();
    let mut last = None;
    for i in 0..33 {
        let mut input = input();
        input.operation_id = format!("batch-{i}");
        input.submission.attachments[0].sha256 = sha256_hex(b"test");
        reserve(&mut app.db.lock(), "alice", &input).unwrap();
        stage(&app, "alice", &input.operation_id, "file-1", b"test").unwrap();
        let location = file(&app, &input.operation_id);
        if i < 32 {
            fs::write(location.parent().unwrap().join("user.txt"), b"preserve").unwrap();
        } else {
            last = Some(location);
        }
        cancel(&app.db.lock(), "alice", &input.operation_id).unwrap();
        app.db
            .lock()
            .execute(
                "UPDATE conversation_submission_cleanup SET created_at=?1 WHERE operation_id=?2",
                params![i, input.operation_id],
            )
            .unwrap();
    }
    assert_eq!(sweep(&app, 1000).unwrap(), 0);
    assert_eq!(sweep(&app, 1001).unwrap(), 1);
    assert!(!last.unwrap().exists());
    assert_eq!(count(&app.db.lock(), "conversation_submission_cleanup"), 32);
}

#[test]
fn staging_refuses_symlinked_files_and_does_not_modify_their_target() {
    use std::os::unix::fs::symlink;
    let (app, dir) = app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    let location = file(&app, "draft-1");
    fs::remove_file(&location).unwrap();
    let outside = dir.path().join("user-file");
    fs::write(&outside, b"test").unwrap();
    symlink(&outside, &location).unwrap();
    assert_eq!(
        stage(&app, "alice", "draft-1", "file-1", b"test")
            .unwrap_err()
            .status,
        503
    );
    assert_eq!(fs::read(&outside).unwrap(), b"test");
    assert!(
        fs::symlink_metadata(&location)
            .unwrap()
            .file_type()
            .is_symlink()
    );
}

#[test]
fn slow_cleanup_allows_unrelated_database_writes() {
    use std::sync::mpsc::channel;

    let (app, _dir) = disk_app();
    prepared(&app);
    stage(&app, "alice", "draft-1", "file-1", b"test").unwrap();
    cancel(&app.db.lock(), "alice", "draft-1").unwrap();
    let (start, started) = channel();
    let (release, released) = channel();
    slow_disk::HOLD
        .lock()
        .unwrap()
        .push((root(&app), start, released));
    let (send, recv) = channel();
    std::thread::scope(|scope| {
        let cleanup = scope.spawn(|| sweep(&app, now_ms()).unwrap());
        started.recv_timeout(Duration::from_secs(10)).unwrap();
        scope.spawn(|| {
            let mut other = input();
            other.operation_id = "other".into();
            reserve(&mut app.db.lock(), "alice", &other).unwrap();
            send.send(()).unwrap();
        });
        let result = recv.recv_timeout(Duration::from_secs(3));
        release.send(()).unwrap();
        assert_eq!(cleanup.join().unwrap(), 1);
        result.expect("an unrelated draft can be reserved during cleanup");
    });
}

/// Writing to a slow disk holds up neither the database nor its readers, and
/// an upload cancelled meanwhile leaves nothing behind.
#[test]
fn a_slow_file_write_holds_no_database_lock() {
    use std::sync::mpsc::channel;
    use std::time::Duration;

    let (app, _dir) = app();
    prepared(&app);
    let (started, has_started) = channel();
    let (release, released) = channel();
    slow_disk::HOLD
        .lock()
        .unwrap()
        .push((root(&app), started, released));
    let upload = {
        let app = app.clone();
        std::thread::spawn(move || stage(&app, "alice", "draft-1", "file-1", b"test"))
    };
    has_started.recv_timeout(Duration::from_secs(10)).unwrap();

    let (read, was_read) = channel();
    let reader = app.clone();
    std::thread::spawn(move || {
        let db = reader.db.lock();
        let threads = crate::pots::threads::list(&db, "alice").map(|all| all.len());
        let cancelled = cancel(&db, "alice", "draft-1").map(|row| row.cleanup_pending);
        read.send((threads, cancelled)).unwrap();
    });
    let (threads, cancelled) = was_read
        .recv_timeout(Duration::from_secs(10))
        .expect("a list is read while the file is written");
    assert_eq!((threads.unwrap(), cancelled.unwrap()), (0, true));

    release.send(()).unwrap();
    assert_eq!(
        upload.join().unwrap().unwrap_err().code,
        "submission_cancelled"
    );
    assert!(
        !root(&app).exists() || fs::read_dir(root(&app)).unwrap().next().is_none(),
        "nothing is left of the upload"
    );
}

#[tokio::test]
async fn a_file_in_pieces_goes_on_after_a_break_and_is_checked_whole() {
    let (app, _dir) = app();
    let bytes: Vec<u8> = (0..pirc_protocol::FILE_PIECE_BYTES + 9)
        .map(|at| (at % 253) as u8)
        .collect();
    let half = pirc_protocol::FILE_PIECE_BYTES;
    let mut input = input();
    input.submission.attachments[0].byte_size = bytes.len() as u64;
    input.submission.attachments[0].sha256 = sha256_hex(&bytes);
    reserve(&mut app.db.lock(), "alice", &input).unwrap();
    let send = async |offset: usize, bytes: &[u8]| {
        let path =
            format!("/api/conversation-submissions/draft-1/attachments/file-1?offset={offset}");
        let binary = [("content-type", "application/octet-stream")];
        let (status, _, body) =
            crate::test_support::raw(&app, "PUT", &path, "alice", &binary, bytes.to_vec()).await;
        (
            status,
            serde_json::from_slice::<Value>(&body.unwrap()).unwrap(),
        )
    };
    assert_eq!(
        send(0, &bytes[..half]).await,
        (200, json!({ "received": half }))
    );
    let (status, again) = send(0, &bytes[..half]).await;
    assert_eq!(
        (status, &again["error"]["code"]),
        (409, &json!("transfer_offset"))
    );
    assert_eq!(again["error"]["details"]["received"], half);
    // Damaged on the way: it starts over.
    let (status, damaged) = send(half, &[0; 9]).await;
    assert_eq!(
        (status, &damaged["error"]["code"]),
        (409, &json!("transfer_damaged"))
    );
    assert_eq!(send(0, &bytes[..half]).await.0, 200);
    assert_eq!(send(half, &[0; 10]).await.0, 400, "more than was announced");
    let (status, done) = send(half, &bytes[half..]).await;
    assert_eq!(status, 200, "{done}");
    assert_eq!(
        done["preparation"]["stagedAttachmentIds"],
        json!(["file-1"])
    );
    let location = file(&app, "draft-1");
    assert_eq!(fs::read(&location).unwrap(), bytes);
    assert_eq!(fs::read_dir(location.parent().unwrap()).unwrap().count(), 1);
    // Its last answer was lost.
    assert_eq!(send(half, &bytes[half..]).await, (200, done));
}

#[test]
fn a_cancelled_message_leaves_no_part_of_its_file() {
    let (app, _dir) = app();
    let mut input = prepared(&app);
    input.operation_id = "draft-2".into();
    input.submission.attachments[0].byte_size = 10;
    reserve(&mut app.db.lock(), "alice", &input).unwrap();
    assert!(matches!(
        stage_piece(&app, "alice", "draft-2", "file-1", 0, b"test").unwrap(),
        Staged::Part(4)
    ));
    let folder = file(&app, "draft-2").parent().unwrap().to_owned();
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 1);
    cancel(&app.db.lock(), "alice", "draft-2").unwrap();
    assert!(stage_piece(&app, "alice", "draft-2", "file-1", 4, b"rest").is_err());
    sweep(&app, now_ms()).unwrap();
    assert!(!folder.exists());
}
