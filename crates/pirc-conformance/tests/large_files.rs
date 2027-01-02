//! Files over what one request carries travel in pieces (P91): the executables hold no
//! more of them at once, whatever their size, and a break costs one piece at most.

use std::process::Command;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::{Duration, Instant};

use pirc_conformance::{Api, Cluster, GatewayOptions, Reply, WORKSPACE_ID, browser_headers};
use serde_json::{Value, json};
use sha2::{Digest as _, Sha256};

const SIZE: usize = 100 * 1024 * 1024;
const PIECE: usize = pirc_protocol::FILE_PIECE_BYTES;
/// How much more memory a large file may take (M13, ticket 14), in KiB.
const MORE: u64 = 32 * 1024;

/// Bytes that do not compress and do not repeat.
fn content() -> Vec<u8> {
    let mut state = 0x9e37_79b9_7f4a_7c15_u64;
    let mut bytes = Vec::with_capacity(SIZE);
    while bytes.len() < SIZE {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        bytes.extend_from_slice(&state.to_le_bytes());
    }
    bytes
}

fn hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// The resident memory of a process, in KiB.
fn resident(pid: u32) -> u64 {
    let output = Command::new("ps")
        .args(["-o", "rss=", "-p", &pid.to_string()])
        .output()
        .expect("ps");
    String::from_utf8_lossy(&output.stdout)
        .trim()
        .parse()
        .unwrap_or_default()
}

/// Watches how much memory two processes take.
struct Watch {
    pids: [u32; 2],
    before: [u64; 2],
    most: Arc<[AtomicU64; 2]>,
    ended: Arc<AtomicBool>,
}

impl Watch {
    fn start(cluster: &Cluster) -> Self {
        let (gateway, node) = cluster.pids();
        let pids = [gateway, node.expect("a node")];
        let before = pids.map(resident);
        let most = Arc::new(before.map(AtomicU64::new));
        let ended = Arc::new(AtomicBool::new(false));
        let (seen, stop) = (most.clone(), ended.clone());
        std::thread::spawn(move || {
            while !stop.load(Ordering::Relaxed) {
                for (pid, most) in pids.iter().zip(seen.iter()) {
                    most.fetch_max(resident(*pid), Ordering::Relaxed);
                }
                std::thread::sleep(Duration::from_millis(20));
            }
        });
        Self {
            pids,
            before,
            most,
            ended,
        }
    }

    fn end(self, what: &str) {
        self.ended.store(true, Ordering::Relaxed);
        for (at, name) in ["gateway", "node"].into_iter().enumerate() {
            let most = self.most[at].load(Ordering::Relaxed);
            let more = most.saturating_sub(self.before[at]);
            println!(
                "{what}: {name} ({}) {} KiB, {more} KiB more",
                self.pids[at], self.before[at]
            );
            assert!(more < MORE, "{what}: the {name} took {more} KiB more");
        }
    }
}

async fn send(api: &Api, method: &str, path: &str, body: Option<Value>) -> Value {
    let answer = api.send(method, path, &browser_headers(), body).await;
    assert!(
        (200..300).contains(&answer.status),
        "{method} {path}: {} {}",
        answer.status,
        answer.body
    );
    answer.body
}

/// Sends the pieces from `from` on; where the receiver is after each.
async fn pieces(api: &Api, path: &str, bytes: &[u8], from: usize, to: usize) -> Value {
    let mut last = Value::Null;
    let mut at = from;
    while at < to {
        let end = (at + PIECE).min(bytes.len());
        let answer = api
            .send_bytes(
                "PUT",
                &format!("{path}?offset={at}"),
                &browser_headers(),
                Some("application/octet-stream"),
                bytes[at..end].to_vec(),
            )
            .await;
        assert_eq!(answer.status, 200, "{}", answer.body);
        last = answer.body;
        at = end;
    }
    last
}

/// A download, from `from` on, and its `ETag`.
async fn download(base: &str, path: &str, from: usize, etag: Option<&str>) -> (Vec<u8>, String) {
    let client = reqwest::Client::new();
    let mut request = client.get(format!("{base}{path}"));
    for (name, value) in browser_headers() {
        request = request.header(name, value);
    }
    if let Some(etag) = etag {
        request = request
            .header("range", format!("bytes={from}-"))
            .header("if-range", etag);
    }
    let mut response = request.send().await.unwrap();
    assert_eq!(
        response.status().as_u16(),
        if etag.is_some() { 206 } else { 200 }
    );
    let header = |name: &str| response.headers()[name].to_str().unwrap().to_owned();
    assert_eq!(header("content-type"), "application/octet-stream");
    assert!(header("content-disposition").starts_with("attachment;"));
    let etag = header("etag");
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.unwrap() {
        bytes.extend_from_slice(&chunk);
    }
    (bytes, etag)
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_file_of_100_mib_travels_without_being_held() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(mut cluster) = Cluster::start_with(GatewayOptions {
        agent_core_only: true,
        node_env: vec![("PIRC_SANDBOX_SRT", String::new())],
        ..Default::default()
    })
    .await
    else {
        return;
    };
    let bytes = content();
    let sha256 = hex(&bytes);
    let api = cluster.api();

    // With the first message: to the Gateway, then on to the node, then into the project.
    let first = "/api/conversation-submissions/large-first";
    let prepared = send(
        &api,
        "POST",
        "/api/conversation-submissions/prepare",
        Some(json!({ "operationId": "large-first", "submission": {
            "workspaceId": WORKSPACE_ID, "message": "Look at the file.",
            "attachments": [{ "id": "file-1", "name": "disk.img",
                "mimeType": "application/octet-stream", "byteSize": SIZE, "sha256": sha256 }],
        } })),
    )
    .await;
    let session = prepared["preparation"]["sessionId"]
        .as_str()
        .unwrap()
        .to_owned();
    let path = format!("{first}/attachments/file-1");
    pieces(&api, &path, &bytes, 0, PIECE * 2).await;
    let watch = Watch::start(&cluster);
    let staged = pieces(&api, &path, &bytes, PIECE * 2, SIZE).await;
    assert_eq!(
        staged["preparation"]["stagedAttachmentIds"],
        json!(["file-1"])
    );
    send(&api, "POST", &format!("{first}/accept"), None).await;
    let ready = send(&api, "POST", &format!("{first}/materialize"), None).await;
    assert_eq!(ready["preparation"]["state"], "ready", "{ready}");
    watch.end("first message");

    cluster.llm.push([Reply::Text("Seen.".into())]);
    let base = format!("/api/sessions/{session}");
    let lease = send(
        &api,
        "POST",
        &format!("{base}/control/acquire"),
        Some(json!({ "clientId": "browser" })),
    )
    .await;
    let watch = Watch::start(&cluster);
    send(
        &api,
        "POST",
        &format!("{first}/dispatch"),
        Some(json!({ "clientId": "browser", "generation": lease["lease"]["generation"] })),
    )
    .await;
    let folder = cluster.dir.path().join("workspace/.pirc/uploads");
    let deadline = Instant::now() + Duration::from_secs(60);
    while cluster.llm.requests().is_empty() {
        assert!(Instant::now() < deadline, "the agent was not asked");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    watch.end("into the project");
    let copies: Vec<_> = std::fs::read_dir(&folder)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .collect();
    assert_eq!(copies.len(), 1);
    assert!(std::fs::read(&copies[0]).unwrap() == bytes);

    // In the conversation, with the Gateway gone in the middle.
    let begun = send(
        &api,
        "POST",
        &format!("{base}/transfers"),
        Some(json!({ "transferId": "file-2", "name": "disk.img",
            "mimeType": "application/octet-stream", "byteSize": SIZE, "sha256": sha256 })),
    )
    .await;
    assert_eq!(begun["transfer"]["received"], 0, "{begun}");
    let path = format!("{base}/transfers/file-2");
    pieces(&api, &path, &bytes, 0, PIECE * 20).await;
    cluster.restart_gateway(true).await;
    let again = send(
        &api,
        "POST",
        &format!("{base}/transfers"),
        Some(json!({ "transferId": "file-2", "name": "disk.img",
            "mimeType": "application/octet-stream", "byteSize": SIZE, "sha256": sha256 })),
    )
    .await;
    assert_eq!(again["transfer"]["received"], PIECE * 20, "{again}");
    pieces(&api, &path, &bytes, PIECE * 20, PIECE * 22).await;
    let watch = Watch::start(&cluster);
    let done = pieces(&api, &path, &bytes, PIECE * 22, SIZE).await;
    let upload = done["transfer"]["upload"]["id"].as_str().unwrap();
    watch.end("upload");

    // And back.
    let watch = Watch::start(&cluster);
    let (read, etag) = download(
        &cluster.base_url(),
        &format!("{base}/uploads/{upload}/content"),
        0,
        None,
    )
    .await;
    assert!(read == bytes);
    let (rest, _) = download(
        &cluster.base_url(),
        &format!("{base}/uploads/{upload}/content"),
        PIECE * 30 + 11,
        Some(&etag),
    )
    .await;
    assert!(rest == bytes[PIECE * 30 + 11..]);
    watch.end("download");

    let watch = Watch::start(&cluster);
    let begun = send(
        &api,
        "POST",
        &format!("{base}/archives"),
        Some(json!({ "path": ".pirc" })),
    )
    .await;
    let archive = begun["archive"]["id"].as_str().unwrap();
    let deadline = Instant::now() + Duration::from_secs(60);
    loop {
        let state = send(&api, "GET", &format!("{base}/archives/{archive}"), None).await;
        if state["archive"]["ready"] == true {
            break;
        }
        assert!(Instant::now() < deadline, "the zip was not made: {state}");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    let (zip, _) = download(
        &cluster.base_url(),
        &format!("{base}/archives/{archive}/content"),
        0,
        None,
    )
    .await;
    assert!(zip.starts_with(b"PK") && zip.len() > SIZE);
    watch.end("folder");
}
