//! Offline hosts stay pending: a deleted pot's transcript goes once its Node is back (contracts.md section 13).

use pirc_conformance::{Api, Cluster, GatewayOptions, Reply, Response, browser_headers};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

/// A cluster for one test. This builds with the features of the whole
/// workspace, where reqwest brings no TLS provider of its own (see the
/// dev-dependencies in Cargo.toml).
async fn start(options: GatewayOptions) -> Option<Cluster> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    Cluster::start_with(options).await
}

#[track_caller]
fn ok(response: Response, status: u16) -> Value {
    assert_eq!(response.status, status, "{}", response.body);
    response.body
}

async fn get(api: &Api, path: &str) -> Response {
    api.send("GET", path, &browser_headers(), None).await
}

/// Poll `done` for up to `seconds`.
async fn within(seconds: u64, mut done: impl AsyncFnMut() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_secs(seconds);
    loop {
        if done().await {
            return true;
        }
        if Instant::now() >= deadline {
            return false;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
}

/// Every regular file under `root`, relative, without the databases.
fn files(root: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
    fn walk(root: &Path, path: &Path, out: &mut BTreeMap<PathBuf, Vec<u8>>) {
        let Ok(entries) = fs::read_dir(path) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            let Ok(meta) = fs::symlink_metadata(&path) else {
                continue;
            };
            if meta.is_dir() {
                walk(root, &path, out);
            } else if meta.is_file()
                && !path.to_string_lossy().contains(".sqlite")
                && let Ok(bytes) = fs::read(&path)
            {
                out.insert(path.strip_prefix(root).unwrap().to_owned(), bytes);
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(root, root, &mut out);
    out
}

/// The files under `root` that contain `marker`.
fn holding(root: &Path, marker: &str) -> BTreeSet<PathBuf> {
    files(root)
        .into_iter()
        .filter(|(_, bytes)| {
            bytes
                .windows(marker.len())
                .any(|part| part == marker.as_bytes())
        })
        .map(|(path, _)| path)
        .collect()
}

fn pot(name: &str) -> Value {
    json!({
        "profile": { "name": name, "avatarColor": 1, "personality": "Brief." },
        "work": { "intro": "Answers", "description": "Answers the user.", "responsibilities": [] },
        "permissions": { "reach": "answer", "observe": [],
            "dm": { "send": "all", "receive": "all" },
            "maxConcurrentWorks": 1, "budgetMoneyMonthMicros": null,
            "budgetTokensDay": 500_000 },
        "models": { "main": { "provider": "fake", "model": "fake-model" }, "thinking": "low" },
        "confirmCombination": true,
    })
}

/// A pot that has answered one message of the user's.
async fn talked(cluster: &Cluster, name: &str, mark: &str) -> String {
    let (api, web) = (cluster.api(), browser_headers());
    let made = ok(
        api.send("POST", "/api/pots", &web, Some(pot(name))).await,
        201,
    );
    let id = made["pot"]["id"].as_str().unwrap().to_owned();
    let thread = ok(get(&api, &format!("/api/pots/{id}/thread")).await, 200)["thread"]["id"]
        .as_str()
        .unwrap()
        .to_owned();
    cluster
        .llm
        .push([Reply::Text(format!("{mark}-ANSWER for you."))]);
    let messages = format!("/api/threads/{thread}/messages");
    ok(
        api.send(
            "POST",
            &messages,
            &web,
            Some(json!({ "body": format!("{mark}-MESSAGE hello.") })),
        )
        .await,
        201,
    );
    assert!(
        within(60, async || get(&api, &messages)
            .await
            .body
            .to_string()
            .contains(&format!("{mark}-ANSWER")))
        .await,
        "{name} never answered"
    );
    id
}

/// contracts.md section 13: "Offline hosts stay pending; offline files are
/// not claimed deleted", and deleting a pot removes its session. The pot
/// is deleted while its chat Node is `offline`, or while it is there.
async fn a_deleted_pots_transcript_goes(offline: bool) {
    let Some(mut cluster) = start(GatewayOptions {
        chat_node: true,
        agent_core_only: true,
        node_env: vec![("TMPDIR", "{run_dir}".into()), ("PIRC_MODES", "pot".into())],
        ..Default::default()
    })
    .await
    else {
        return;
    };
    let node = cluster.dir.path().join("node-state");
    let a = talked(&cluster, "Ada", "C06A").await;
    let b = talked(&cluster, "Ben", "C06B").await;
    let (before, files_b) = (holding(&node, "C06A"), holding(&node, "C06B"));
    assert!(!before.is_empty() && !files_b.is_empty());
    let api = cluster.api();
    let web = browser_headers();
    let revision = ok(get(&api, &format!("/api/pots/{a}")).await, 200)["pot"]["revision"].clone();
    if offline {
        cluster.stop_node(false).await;
    }
    ok(
        api.send(
            "POST",
            &format!("/api/pots/{a}/retire"),
            &web,
            Some(json!({ "mode": "delete", "revision": revision })),
        )
        .await,
        200,
    );
    // It stops and can be brought back; the user removes it for good.
    let removed = ok(
        api.send("DELETE", &format!("/api/trash/pot/{a}"), &web, None)
            .await,
        200,
    );
    assert_eq!(removed["removed"], !offline);
    if offline {
        cluster.resume_node().await;
    }
    // Longer than every sweep of the Gateway (30 s), then a new start.
    let mut gone = within(45, async || holding(&node, "C06A").is_empty()).await;
    if !gone {
        cluster.restart_gateway(true).await;
        gone = within(45, async || holding(&node, "C06A").is_empty()).await;
    }
    assert_eq!(holding(&node, "C06B"), files_b, "Ben lost a file");
    ok(get(&api, &format!("/api/pots/{b}")).await, 200);
    let left = holding(&node, "C06A");
    assert!(
        gone,
        "offline={offline}: the deleted pot's transcript is still on the Node: {left:?}"
    );
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_pot_deleted_while_its_node_is_offline_goes_once_it_is_back() {
    a_deleted_pots_transcript_goes(true).await;
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn control_a_pot_deleted_while_its_node_is_online_goes() {
    a_deleted_pots_transcript_goes(false).await;
}
