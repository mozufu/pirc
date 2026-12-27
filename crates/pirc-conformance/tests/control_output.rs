//! A command whose output is all control characters: each is six bytes in
//! JSON, on every line the agent writes about it.
use std::time::{Duration, Instant};

use pirc_conformance::{Cluster, FirstSend, GatewayOptions, Reply, browser_headers};
use serde_json::{Value, json};

/// The result of one `bash` call that prints a mebibyte of NUL, on a Node
/// that accepts lines of `line_limit` bytes from its agent.
async fn printed(line_limit: Option<usize>) -> Option<(Value, Value)> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let node_env = line_limit
        .map(|limit| vec![("PIRC_RPC_MAX_LINE_BYTES", limit.to_string())])
        .unwrap_or_default();
    let cluster = Cluster::start_with(GatewayOptions {
        node_env,
        ..Default::default()
    })
    .await?;
    let api = cluster.api();
    let base = FirstSend::browser(&api).start_idle().await.base;
    cluster.llm.push([
        Reply::Tool {
            id: "zeros".into(),
            name: "bash".into(),
            args: json!({ "command": "head -c 1048576 /dev/zero; echo end" }),
        },
        Reply::Text("Done.".into()),
    ]);
    let headers = browser_headers();
    let lease = api
        .send(
            "POST",
            &format!("{base}/control/acquire"),
            &headers,
            Some(json!({ "clientId": "browser", "force": true })),
        )
        .await;
    let environment = api
        .send("GET", &format!("{base}/environment"), &headers, None)
        .await;
    let body = json!({ "commandId": "command-1", "clientId": "browser",
        "generation": lease.body["lease"]["generation"],
        "payload": { "type": "prompt", "message": "Print it" },
        "expectedBinding": environment.body["binding"] });
    let sent = api
        .send("POST", &format!("{base}/commands"), &headers, Some(body))
        .await;
    assert!(sent.status < 300, "{} {}", sent.status, sent.body);

    let deadline = Instant::now() + Duration::from_secs(60);
    let path = format!("{base}/snapshot");
    loop {
        let snapshot = api.send("GET", &path, &headers, None).await.body;
        let status = snapshot["run"]["status"].as_str().unwrap_or_default();
        if !["", "queued", "running", "stopping"].contains(&status) {
            let result = snapshot["history"]
                .as_array()
                .into_iter()
                .flatten()
                .find(|entry| entry["role"] == "toolResult")
                .cloned()
                .unwrap_or_default();
            return Some((snapshot["run"].clone(), result));
        }
        assert!(Instant::now() < deadline, "the run never ended");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

fn shortened((run, result): (Value, Value)) {
    assert_eq!(run["status"], "succeeded", "{run}");
    let text = result["content"][0]["text"].as_str().unwrap_or_default();
    assert!(text.contains("end\n"), "the tail is kept");
    assert!(text.len() < 64 * 1024, "{}", text.len());
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_mebibyte_of_nul_is_a_shortened_result() {
    if let Some(seen) = printed(None).await {
        shortened(seen);
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_mebibyte_of_nul_fits_a_small_line_limit() {
    if let Some(seen) = printed(Some(1024 * 1024)).await {
        shortened(seen);
    }
}
