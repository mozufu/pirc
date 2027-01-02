use super::*;
use crate::router::Body;
use crate::session_creation::uploads::tests::node;
use crate::store::UploadKind;
use pirc_protocol::HttpMethod;
use std::os::unix::fs::{PermissionsExt as _, symlink};

fn request(session: &str, more: &[(&str, &str)], query: &[(&str, String)], body: Body) -> Request {
    Request {
        method: HttpMethod::Get,
        path: String::new(),
        query: query
            .iter()
            .map(|(key, value)| ((*key).to_owned(), value.clone()))
            .collect(),
        params: std::iter::once(("id", session))
            .chain(more.iter().copied())
            .map(|(key, value)| (key.to_owned(), value.to_owned()))
            .collect(),
        user: "test-user".into(),
        body,
    }
}

async fn reads(node: &Node, session: &str, query: &[(&str, String)]) -> ApiResult<Value> {
    file(node.clone(), request(session, &[], query, Body::None))
        .await
        .map(|response| response.body.unwrap())
}

fn bytes(piece: &Value) -> Vec<u8> {
    base64::engine::general_purpose::STANDARD
        .decode(piece["dataBase64"].as_str().unwrap())
        .unwrap()
}

#[tokio::test]
async fn a_file_is_read_in_pieces_of_one_state() {
    let (dir, node, session) = node().await;
    let work = dir.path().join("repository");
    let content: Vec<u8> = (0..FILE_PIECE_BYTES + 5).map(|at| at as u8).collect();
    fs::write(work.join("große Datei.bin"), &content).unwrap();
    let path = ("path", "große Datei.bin".to_owned());
    let first = reads(&node, &session, std::slice::from_ref(&path))
        .await
        .unwrap();
    assert_eq!(first["size"], content.len());
    assert_eq!(first["name"], "große Datei.bin");
    assert_eq!(bytes(&first), content[..FILE_PIECE_BYTES]);
    let version = first["version"].as_str().unwrap().to_owned();
    let rest = [
        path.clone(),
        ("offset", FILE_PIECE_BYTES.to_string()),
        ("version", version),
    ];
    let last = reads(&node, &session, &rest).await.unwrap();
    assert_eq!(bytes(&last), content[FILE_PIECE_BYTES..]);

    fs::write(work.join("große Datei.bin"), b"another").unwrap();
    let changed = reads(&node, &session, &rest).await.unwrap_err();
    assert_eq!((changed.status, &*changed.code), (409, "file_changed"));
    fs::create_dir(work.join("folder")).unwrap();
    fs::write(dir.path().join("outside.txt"), "private").unwrap();
    for (path, status) in [("folder", 400), ("none", 404), ("../outside.txt", 403)] {
        let refused = reads(&node, &session, &[("path", path.to_owned())])
            .await
            .unwrap_err();
        assert_eq!(refused.status, status, "{path}");
    }
    node.close().await;
}

#[tokio::test]
async fn a_file_sent_in_the_conversation_is_read_under_its_name() {
    let (_dir, node, session) = node().await;
    let sent = crate::store::UploadRow {
        id: "upload-1".into(),
        owner_user: "test-user".into(),
        mime_type: "image/jpeg".into(),
        byte_size: 5,
        storage_name: "saved.bin".into(),
        sha256: sha256_hex(b"photo"),
        kind: UploadKind::Image,
        filename: None,
        workspace_id: Some("repo".into()),
        session_id: Some(session.clone()),
    };
    node.db.lock().create_upload(&sent).unwrap();
    fs::write(node.config.uploads_dir.join("saved.bin"), b"photo").unwrap();
    let asks = |id: &str| request(&session, &[("upload", id)], &[], Body::None);
    // The page for all files finds it, and only its owner does.
    let listed = |query: &[(&str, String)], user: &str| {
        let mut asked = request(&session, &[], query, Body::None);
        asked.user = user.into();
        list(node.clone(), asked)
    };
    let all = listed(&[], "test-user").await.unwrap().body.unwrap();
    assert_eq!(all["files"][0]["name"], "file.jpg");
    assert_eq!(all["files"][0]["sessionId"], *session);
    assert!(all.get("next").is_none());
    for (query, user) in [
        (vec![], "another"),
        (vec![("kind", "other".to_owned())], "test-user"),
        (vec![("search", "report".to_owned())], "test-user"),
    ] {
        let none = listed(&query, user).await.unwrap().body.unwrap();
        assert_eq!(none["files"], json!([]), "{query:?}");
    }
    let bad = [("order", "oldest".to_owned())];
    assert_eq!(listed(&bad, "test-user").await.unwrap_err().status, 400);
    let read = upload(node.clone(), asks("upload-1")).await.unwrap();
    let read = read.body.unwrap();
    assert_eq!(read["name"], "file.jpg");
    assert_eq!(bytes(&read), b"photo");
    assert_eq!(
        upload(node.clone(), asks("another"))
            .await
            .unwrap_err()
            .status,
        404
    );
    node.close().await;
}

async fn starts(node: &Node, session: &str, path: &str) -> ApiResult<Value> {
    let body = Body::Json(json!({ "path": path }));
    begin(node.clone(), request(session, &[], &[], body))
        .await
        .map(|response| response.body.unwrap()["archive"].clone())
}

async fn ready(node: &Node, session: &str, id: &str) -> ApiResult<Value> {
    for _ in 0..500 {
        let asks = request(session, &[("archive", id)], &[], Body::None);
        let archive = status(node.clone(), asks).await?.body.unwrap()["archive"].clone();
        if archive["ready"] == true {
            return Ok(archive);
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    panic!("the zip was not made");
}

fn zips(node: &Node) -> usize {
    fs::read_dir(node.config.state_dir.join("saved-folders")).map_or(0, Iterator::count)
}

#[tokio::test]
async fn a_folder_is_one_zip_without_links_git_and_what_cannot_be_read() {
    let (dir, node, session) = node().await;
    let work = dir.path().join("repository/site");
    fs::create_dir_all(work.join("empty")).unwrap();
    fs::create_dir_all(work.join(".git")).unwrap();
    fs::create_dir_all(work.join("深い")).unwrap();
    fs::write(work.join(".git/config"), "x").unwrap();
    let text = "the same words again and again\n".repeat(20_000);
    fs::write(work.join("深い/words.txt"), &text).unwrap();
    fs::write(work.join("run.sh"), "#!/bin/sh\n").unwrap();
    fs::set_permissions(work.join("run.sh"), fs::Permissions::from_mode(0o755)).unwrap();
    fs::write(dir.path().join("outside.txt"), "private").unwrap();
    symlink(dir.path().join("outside.txt"), work.join("link.txt")).unwrap();
    fs::write(work.join("closed.txt"), "x").unwrap();
    fs::set_permissions(work.join("closed.txt"), fs::Permissions::from_mode(0o000)).unwrap();

    let begun = starts(&node, &session, "site").await.unwrap();
    assert_eq!(begun["name"], "site.zip");
    let id = begun["id"].as_str().unwrap();
    let made = ready(&node, &session, id).await.unwrap();
    assert_eq!(made["leftOut"], 2);
    assert_eq!(made["doneBytes"], made["totalBytes"]);
    assert!(made["size"].as_u64().unwrap() < text.len() as u64 / 10);
    let asks = request(&session, &[("archive", id)], &[], Body::None);
    let read = content(node.clone(), asks).await.unwrap().body.unwrap();
    assert_eq!(read["size"], made["size"]);
    // What other programs make of it.
    let out = tempfile::tempdir().unwrap();
    let file = out.path().join("site.zip");
    fs::write(&file, bytes(&read)).unwrap();
    let opened = std::process::Command::new("python3")
        .args(["-I", "-c"])
        .arg(
            "import sys,zipfile\nz=zipfile.ZipFile(sys.argv[1])\nassert z.testzip() is None\n\
             for i in z.infolist(): print(i.filename, oct(i.external_attr>>16)[-3:])\n\
             sys.stdout.write(str(len(z.read('site/深い/words.txt'))))",
        )
        .arg(&file)
        .env("PYTHONIOENCODING", "utf-8")
        .output();
    if let Ok(opened) = opened {
        assert!(opened.status.success(), "{opened:?}");
        assert_eq!(
            String::from_utf8(opened.stdout).unwrap(),
            format!(
                "site/ 755\nsite/empty/ 755\nsite/run.sh 755\nsite/深い/ 755\n\
                 site/深い/words.txt 644\n{}",
                text.len()
            )
        );
    }

    // Saving another folder ends the one before; an end is an end.
    assert_eq!(zips(&node), 1);
    let whole = starts(&node, &session, "").await.unwrap();
    assert_eq!(whole["name"], "repository.zip");
    let gone = ready(&node, &session, id).await.unwrap_err();
    assert_eq!((gone.status, &*gone.code), (404, "archive_gone"));
    let id = whole["id"].as_str().unwrap();
    ready(&node, &session, id).await.unwrap();
    let asks = request(&session, &[("archive", id)], &[], Body::None);
    assert_eq!(end(node.clone(), asks).await.unwrap().status, 204);
    assert_eq!(zips(&node), 0);
    node.close().await;
}

#[tokio::test]
async fn a_folder_that_cannot_be_saved_says_so_at_once() {
    let (dir, node, session) = node().await;
    let work = dir.path().join("repository/large");
    fs::create_dir_all(&work).unwrap();
    let sparse = File::create(work.join("disk.img")).unwrap();
    sparse.set_len(FOLDER_MAX_BYTES + 1).unwrap();
    let refused = starts(&node, &session, "large").await.unwrap_err();
    assert_eq!((refused.status, &*refused.code), (413, "folder_too_large"));
    assert_eq!(refused.details.unwrap()["maxBytes"], FOLDER_MAX_BYTES);

    sparse.set_len(1000).unwrap();
    let state = node.config.state_dir.clone();
    crate::incoming::disk::FREE
        .lock()
        .unwrap()
        .push((state.clone(), 1000));
    let refused = starts(&node, &session, "large").await.unwrap_err();
    assert_eq!((refused.status, &*refused.code), (507, "no_space"));
    crate::incoming::disk::FREE
        .lock()
        .unwrap()
        .retain(|(dir, _)| *dir != state);
    assert_eq!(
        starts(&node, &session, "large/disk.img")
            .await
            .unwrap_err()
            .status,
        400
    );
    let kept = starts(&node, &session, "large").await.unwrap();
    ready(&node, &session, kept["id"].as_str().unwrap())
        .await
        .unwrap();
    node.archives.sweep(KEPT);
    assert_eq!(zips(&node), 1);
    node.archives.sweep(Duration::ZERO);
    assert_eq!(zips(&node), 0);
    node.close().await;
}
