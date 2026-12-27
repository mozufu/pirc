//! A conversation whose transcript is gone says so, and nothing is written
//! until the user goes on.
use std::path::PathBuf;
use std::time::{Duration, Instant};

use pirc_conformance::{Api, Cluster, FirstSend, Reply, browser_headers};
use serde_json::{Value, json};

async fn snapshot(api: &Api, base: &str) -> Value {
    api.send("GET", &format!("{base}/snapshot"), &browser_headers(), None)
        .await
        .body
}

async fn prompt(api: &Api, base: &str, id: &str) -> (u16, Value) {
    let headers = browser_headers();
    let control = json!({ "clientId": "browser", "force": true });
    let lease = api
        .send(
            "POST",
            &format!("{base}/control/acquire"),
            &headers,
            Some(control),
        )
        .await;
    let environment = api
        .send("GET", &format!("{base}/environment"), &headers, None)
        .await;
    let body = json!({ "commandId": id, "clientId": "browser",
        "generation": lease.body["lease"]["generation"],
        "payload": { "type": "prompt", "message": "Go on" },
        "expectedBinding": environment.body["binding"] });
    let answer = api
        .send("POST", &format!("{base}/commands"), &headers, Some(body))
        .await;
    (answer.status, answer.body)
}

async fn replied(api: &Api, base: &str, text: &str) {
    let deadline = Instant::now() + Duration::from_secs(60);
    loop {
        let seen = snapshot(api, base).await;
        if seen["run"]["status"] == "succeeded" && seen["history"].to_string().contains(text) {
            return;
        }
        assert!(Instant::now() < deadline, "no reply: {}", seen["run"]);
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_missing_transcript_is_reported_and_not_replaced_unasked() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(mut cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let base = FirstSend::browser(&api).start_idle().await.base;
    cluster.llm.push([Reply::Text("The first answer.".into())]);
    assert!(prompt(&api, &base, "first").await.0 < 300);
    replied(&api, &base, "The first answer.").await;
    assert_eq!(snapshot(&api, &base).await.get("transcriptMissing"), None);

    cluster.stop_node(false).await;
    let sessions = cluster.dir.path().join("node-state/sessions");
    let transcripts: Vec<PathBuf> = std::fs::read_dir(sessions)
        .unwrap()
        .map(|entry| entry.unwrap().path().join("session.jsonl"))
        .filter(|file| file.exists())
        .collect();
    let [transcript] = transcripts.as_slice() else {
        panic!("one transcript: {transcripts:?}");
    };
    std::fs::remove_file(transcript).unwrap();
    cluster.resume_node().await;

    let seen = snapshot(&api, &base).await;
    let named = seen["transcriptMissing"].as_str().unwrap_or_default();
    assert!(named.ends_with("/session.jsonl"), "{seen}");
    let (status, refused) = prompt(&api, &base, "second").await;
    assert_eq!(status, 409, "{refused}");
    assert_eq!(refused["error"]["code"], "transcript_missing", "{refused}");
    assert!(!transcript.exists(), "nothing is written unasked");

    let chosen = api
        .send(
            "POST",
            &format!("{base}/transcript"),
            &browser_headers(),
            None,
        )
        .await;
    assert_eq!(chosen.status, 200, "{}", chosen.body);
    assert_eq!(snapshot(&api, &base).await.get("transcriptMissing"), None);
    cluster.llm.push([Reply::Text("The next answer.".into())]);
    assert!(prompt(&api, &base, "third").await.0 < 300);
    replied(&api, &base, "The next answer.").await;
}
