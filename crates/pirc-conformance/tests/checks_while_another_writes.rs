//! A round of checks during which a second conversation changes the
//! workspace does not verify the run.
use std::time::{Duration, Instant};

use pirc_conformance::{Api, Cluster, FirstSend, Reply, browser_headers};
use serde_json::{Value, json};

async fn get(api: &Api, path: &str) -> Value {
    api.send("GET", path, &browser_headers(), None).await.body
}

async fn prompt(api: &Api, base: &str, id: &str) {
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
    let environment = get(api, &format!("{base}/environment")).await;
    let body = json!({ "commandId": id, "clientId": "browser",
        "generation": lease.body["lease"]["generation"],
        "payload": { "type": "prompt", "message": "Go on" },
        "expectedBinding": environment["binding"] });
    let answer = api
        .send("POST", &format!("{base}/commands"), &headers, Some(body))
        .await;
    assert!(answer.status < 300, "{}", answer.body);
}

async fn until(what: &str, mut ready: impl AsyncFnMut() -> bool) {
    let deadline = Instant::now() + Duration::from_secs(60);
    while !ready().await {
        assert!(Instant::now() < deadline, "no {what}");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_write_from_a_second_conversation_during_a_check_leaves_the_run_unverified() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let workspace = cluster.dir.path().join("workspace");
    let declared = api
        .send(
            "PUT",
            "/api/workspaces/test:test/checks",
            &browser_headers(),
            Some(json!({ "checks": [{ "name": "Wait",
                "command": "touch started; while [ ! -e finish ]; do sleep 0.05; done" }] })),
        )
        .await;
    assert_eq!(declared.status, 200, "{}", declared.body);
    let first = FirstSend::browser(&api).start_idle().await.base;
    let second = FirstSend::browser(&api)
        .operation("second-conversation")
        .start_idle()
        .await
        .base;

    cluster.llm.push([Reply::Text("Done.".into())]);
    prompt(&api, &first, "first").await;
    until("running check", async || workspace.join("started").exists()).await;

    cluster.llm.push([
        Reply::Tool {
            id: "w1".into(),
            name: "write".into(),
            args: json!({ "path": "other.txt", "content": "changed\n" }),
        },
        Reply::Text("Written.".into()),
    ]);
    prompt(&api, &second, "second").await;
    until("written file", async || {
        workspace.join("other.txt").exists()
    })
    .await;
    std::fs::write(workspace.join("finish"), "").unwrap();

    let mut round = Value::Null;
    until("round's end", async || {
        round = get(&api, &format!("{first}/checks")).await["rounds"][0].clone();
        round["outcome"].is_string() && round["outcome"] != "checking"
    })
    .await;
    assert_eq!(round["outcome"], "unverified", "{round}");
    assert_eq!(round["reason"], "workspace_changed", "{round}");
}
