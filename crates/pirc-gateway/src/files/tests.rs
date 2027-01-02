use std::sync::{Arc, Mutex};

use pirc_protocol::NodeHttpRequest;

use super::*;
use crate::db::Store as _;
use crate::test_support::{call, raw};

/// An app with a conversation on a node whose file is `file`; the requests
/// that reached the node.
struct Host {
    app: AppState,
    _dir: tempfile::TempDir,
    session: String,
    file: Arc<Mutex<Vec<u8>>>,
    asked: Arc<Mutex<Vec<NodeHttpRequest>>>,
}

fn refusal(status: u16, code: &str) -> NodeHttpResponse {
    NodeHttpResponse {
        status,
        body: Some(json!({ "error": { "code": code, "message": "refused" } })),
    }
}

fn give(file: &[u8], request: &NodeHttpRequest) -> NodeHttpResponse {
    let url = url::Url::parse(&format!("https://node.invalid{}", request.url)).unwrap();
    let query: std::collections::HashMap<_, _> = url.query_pairs().into_owned().collect();
    let version = crate::util::sha256_hex(file)[..32].to_owned();
    if query.get("version").is_some_and(|known| *known != version) {
        return refusal(409, "file_changed");
    }
    let from = query["offset"].parse::<usize>().unwrap().min(file.len());
    let to = (from + FILE_PIECE_BYTES).min(file.len());
    NodeHttpResponse {
        status: 200,
        body: Some(json!({
            "name": "報告 \"1\".html",
            "size": file.len(),
            "version": version,
            "offset": from,
            "dataBase64": STANDARD.encode(&file[from..to]),
        })),
    }
}

fn host(file: Vec<u8>) -> Host {
    let (app, dir) = crate::test_support::app_with_models(json!({}));
    let mode = pirc_protocol::ModeId::new("directory").unwrap();
    let session = {
        let conn = app.db.lock();
        conn.sync_remote_workspaces("node", &[("repo".into(), "Repo".into(), mode)])
            .unwrap();
        conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
            .unwrap()
            .id
    };
    let file = Arc::new(Mutex::new(file));
    let asked = Arc::new(Mutex::new(Vec::new()));
    let (held, record) = (file.clone(), asked.clone());
    app.nodes.set_test_node(
        crate::conversation_submissions::acceptance::tests::connected(),
        move |request| {
            record.lock().unwrap().push(request.clone());
            Ok(match request.method {
                HttpMethod::Get => give(&held.lock().unwrap(), &request),
                _ => NodeHttpResponse {
                    status: 200,
                    body: Some(json!({ "transfer": { "received": 3 } })),
                },
            })
        },
    );
    Host {
        app,
        _dir: dir,
        session,
        file,
        asked,
    }
}

impl Host {
    fn path(&self, rest: &str) -> String {
        format!("/api/sessions/{}{rest}", self.session)
    }

    async fn get(&self, headers: &[(&str, &str)]) -> (u16, HeaderMap, Option<axum::body::Bytes>) {
        let path = self.path("/files/download?path=out%2Freport.html");
        raw(&self.app, "GET", &path, "alice", headers, Vec::new()).await
    }
}

fn content(length: usize) -> Vec<u8> {
    (0..length).map(|at| (at % 251) as u8).collect()
}

#[tokio::test]
async fn a_download_is_an_attachment_read_piece_by_piece() {
    let bytes = content(FILE_PIECE_BYTES * 2 + 77);
    let host = host(bytes.clone());
    let (status, headers, body) = host.get(&[]).await;
    assert_eq!(status, 200, "{body:?}");
    assert_eq!(body.unwrap(), bytes);
    for (name, value) in [
        ("content-type", "application/octet-stream"),
        ("x-content-type-options", "nosniff"),
        ("accept-ranges", "bytes"),
        ("content-length", &bytes.len().to_string()),
        (
            "content-disposition",
            "attachment; filename=\"__ _1_.html\"; \
             filename*=UTF-8''%E5%A0%B1%E5%91%8A%20%221%22.html",
        ),
    ] {
        assert_eq!(headers[name], value, "{name}");
    }
    {
        let asked = host.asked.lock().unwrap();
        assert_eq!(asked.len(), 3);
        assert!(asked[0].url.starts_with("/api/sessions/r1/files/download?"));
        assert!(asked.iter().all(|request| request.user == "alice"));
    }
    *host.file.lock().unwrap() = Vec::new();
    let (status, headers, body) = host.get(&[]).await;
    assert_eq!((status, body.unwrap().len()), (200, 0));
    assert_eq!(headers["content-length"], "0");
}

#[tokio::test]
async fn a_broken_download_goes_on_unless_the_file_changed() {
    let bytes = content(FILE_PIECE_BYTES + 1000);
    let host = host(bytes.clone());
    let etag = host.get(&[]).await.1["etag"].to_str().unwrap().to_owned();
    let (status, headers, body) = host
        .get(&[("range", "bytes=500-"), ("if-range", &etag)])
        .await;
    assert_eq!(status, 206);
    assert_eq!(body.unwrap(), bytes[500..]);
    assert_eq!(
        headers["content-range"],
        format!("bytes 500-{}/{}", bytes.len() - 1, bytes.len())
    );
    let (status, _, body) = host.get(&[("range", "bytes=0-0")]).await;
    assert_eq!((status, body.unwrap().len()), (206, 1));
    let (status, headers, _) = host.get(&[("range", "bytes=99999999-")]).await;
    assert_eq!(status, 416);
    assert_eq!(headers["content-range"], format!("bytes */{}", bytes.len()));

    let changed = content(900);
    *host.file.lock().unwrap() = changed.clone();
    let (status, _, body) = host
        .get(&[("range", "bytes=500-"), ("if-range", &etag)])
        .await;
    assert_eq!((status, body.unwrap().as_ref()), (200, &*changed));
}

#[tokio::test]
async fn a_file_that_changes_on_the_way_breaks_the_download() {
    let bytes = content(FILE_PIECE_BYTES * 2);
    let host = host(bytes.clone());
    let calls = Arc::new(Mutex::new(0));
    host.app.nodes.set_test_node(
        crate::conversation_submissions::acceptance::tests::connected(),
        move |request| {
            let mut calls = calls.lock().unwrap();
            *calls += 1;
            Ok(if *calls == 1 {
                give(&bytes, &request)
            } else {
                refusal(409, "file_changed")
            })
        },
    );
    let (status, _, body) = host.get(&[]).await;
    assert_eq!(status, 200);
    assert!(body.is_none(), "the connection breaks; nothing is joined");
}

#[tokio::test]
async fn pieces_reach_the_node_within_their_limits() {
    let host = host(Vec::new());
    let piece = vec![7; FILE_PIECE_BYTES];
    let binary = [("content-type", "application/octet-stream")];
    let path = host.path("/transfers/file-1?offset=4");
    let (status, _, _) = raw(&host.app, "PUT", &path, "alice", &binary, piece.clone()).await;
    assert_eq!(status, 200);
    {
        let asked = host.asked.lock().unwrap();
        assert_eq!(asked[0].url, "/api/sessions/r1/transfers/file-1?offset=4");
        assert_eq!(
            STANDARD
                .decode(asked[0].body_base64.as_ref().unwrap())
                .unwrap(),
            piece
        );
    }
    let over = vec![7; FILE_PIECE_BYTES + 1];
    let (status, _, _) = raw(&host.app, "PUT", &path, "alice", &binary, over).await;
    assert_eq!(status, 413);
    let (status, _, _) = raw(&host.app, "PUT", &path, "bob", &binary, vec![1]).await;
    assert_eq!(status, 403);
    for rest in ["/transfers/file-1", "/transfers/a%2Fb?offset=0"] {
        let (status, _, _) = raw(
            &host.app,
            "PUT",
            &host.path(rest),
            "alice",
            &binary,
            vec![1],
        )
        .await;
        assert_eq!(status, 400, "{rest}");
    }
    let body = json!({ "transferId": "file-2", "byteSize": 101 * 1024 * 1024 });
    let (status, answer) = call(
        &host.app,
        "POST",
        &host.path("/transfers"),
        Some("alice"),
        None,
        Some(body),
    )
    .await;
    assert_eq!(
        (status, &answer["error"]["code"]),
        (413, &json!("file_too_large"))
    );
    assert_eq!(answer["error"]["details"]["maxBytes"], 100 * 1024 * 1024);
    assert_eq!(host.asked.lock().unwrap().len(), 1);
}

#[tokio::test]
async fn an_older_node_is_told_apart_from_a_file_that_is_gone() {
    let host = host(Vec::new());
    let old = Arc::new(Mutex::new(true));
    let known = old.clone();
    host.app.nodes.set_test_node(
        crate::conversation_submissions::acceptance::tests::connected(),
        move |_| {
            Ok(if *known.lock().unwrap() {
                // The router's answer for a route it does not have.
                NodeHttpResponse {
                    status: 404,
                    body: Some(json!({ "message": "Route not found" })),
                }
            } else {
                refusal(404, "not_found")
            })
        },
    );
    let calls = [
        ("GET", "/files/download?path=a", None),
        ("GET", "/uploads/upload-1/content", None),
        ("POST", "/archives", Some(json!({ "path": "" }))),
        ("GET", "/archives/archive-1", None),
        ("POST", "/transfers", Some(json!({ "byteSize": 1 }))),
    ];
    for (method, rest, body) in &calls {
        let path = host.path(rest);
        let (status, answer) =
            call(&host.app, method, &path, Some("alice"), None, body.clone()).await;
        assert_eq!(status, 409, "{rest}");
        assert_eq!(answer["error"]["code"], "large_files_unsupported", "{rest}");
    }
    *old.lock().unwrap() = false;
    for (method, rest, body) in &calls {
        let path = host.path(rest);
        let (status, answer) =
            call(&host.app, method, &path, Some("alice"), None, body.clone()).await;
        assert_eq!(
            (status, &answer["error"]["code"]),
            (404, &json!("not_found")),
            "{rest}"
        );
    }
}
