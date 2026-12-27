//! A folder path no file system takes is refused at once, and says so.
use std::time::{Duration, Instant};

use pirc_conformance::{Cluster, browser_headers};
use serde_json::json;

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_over_long_folder_path_is_refused_at_once() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let headers = browser_headers();
    let nodes = api.send("GET", "/api/nodes", &headers, None).await.body;
    let path = format!("~/{}", "長".repeat(900));
    let started = Instant::now();
    let answer = api
        .send(
            "POST",
            "/api/workspaces",
            &headers,
            Some(json!({ "nodeId": nodes["nodes"][0]["id"], "path": path, "displayName": "Long" })),
        )
        .await;
    assert!(started.elapsed() < Duration::from_secs(1));
    assert_eq!(answer.status, 400, "{}", answer.body);
    assert_eq!(
        answer.body["error"]["message"], "The path is too long",
        "{}",
        answer.body
    );
}
