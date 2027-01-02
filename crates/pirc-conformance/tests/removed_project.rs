//! A project that is removed frees its place on the host, and its folder
//! brings the same one back, through a real gateway, node and agent.
use std::time::Duration;

use pirc_conformance::{Api, Cluster, FirstSend, NODE_ID, Reply, WORKSPACE_ID, browser_headers};
use serde_json::{Value, json};

async fn get(api: &Api, path: &str) -> Value {
    api.send("GET", path, &browser_headers(), None).await.body
}

/// How many projects the host still has to put away.
async fn waiting(api: &Api) -> Value {
    let nodes = get(api, "/api/nodes").await;
    nodes["nodes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|node| node["id"] == NODE_ID)
        .map_or(Value::Null, |node| node["waitingRemovals"].clone())
}

async fn projects(api: &Api) -> Vec<String> {
    get(api, "/api/workspaces").await["workspaces"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|workspace| workspace["standalone"] != true)
        .map(|workspace| workspace["id"].as_str().unwrap().to_owned())
        .collect()
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_removed_project_is_put_away_and_its_folder_brings_it_back() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(mut cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let web = browser_headers();
    let folder = cluster.dir.path().join("node-home/garden");
    std::fs::create_dir_all(&folder).unwrap();
    std::fs::write(folder.join("plan.txt"), "tulips").unwrap();
    let list = cluster
        .dir
        .path()
        .join("node-state/archived-workspaces.json");
    let archived = |id: &str| {
        std::fs::read_to_string(&list).is_ok_and(|list| list.contains(&format!("\"{id}\"")))
    };
    let add = async || {
        api.send(
            "POST",
            "/api/workspaces",
            &web,
            Some(json!({ "nodeId": NODE_ID, "mode": "directory",
                "path": folder, "displayName": "Garden" })),
        )
        .await
    };
    let made = add().await;
    assert_eq!(made.status, 201, "{}", made.body);
    let id = made.body["workspace"]["id"].as_str().unwrap().to_owned();
    let local = id.split_once(':').unwrap().1.to_owned();
    let path = format!("/api/workspaces/{id}");

    // Its agent has answered and waits for the next message.
    cluster
        .llm
        .push([Reply::Text("Plant them in autumn.".to_owned())]);
    let started = FirstSend::new(&api, &web)
        .workspace(&id)
        .operation("sent")
        .message("When do I plant?")
        .start()
        .await;
    // The Gateway hears a moment later that the answer has ended.
    let mut removed = api.send("DELETE", &path, &web, None).await;
    for _ in 0..50 {
        if removed.status != 409 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
        removed = api.send("DELETE", &path, &web, None).await;
    }
    assert_eq!(removed.status, 204, "{}", removed.body);
    assert!(!projects(&api).await.contains(&id));
    assert!(archived(&local));
    assert_eq!(
        api.send("GET", &format!("{}/snapshot", started.base), &web, None)
            .await
            .status,
        404
    );

    let back = add().await;
    assert_eq!(back.status, 201, "{}", back.body);
    assert_eq!(back.body["workspace"]["id"], json!(id));
    assert!(!archived(&local));
    let snapshot = get(&api, &format!("{}/snapshot", started.base)).await;
    assert!(
        snapshot["history"]
            .to_string()
            .contains("Plant them in autumn."),
        "{snapshot}"
    );

    // The host is away: hidden at once, put away when it is back.
    cluster.stop_node(false).await;
    let removed = api.send("DELETE", &path, &web, None).await;
    assert_eq!(removed.status, 202, "{}", removed.body);
    assert!(!projects(&api).await.contains(&id));
    assert!(!archived(&local));
    cluster.resume_node().await;
    for _ in 0..200 {
        if archived(&local) && waiting(&api).await.is_null() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    assert!(archived(&local), "the host never put it away");
    assert_eq!(waiting(&api).await, Value::Null);
    assert_eq!(
        std::fs::read_to_string(folder.join("plan.txt")).unwrap(),
        "tulips"
    );

    // Named in the host's own setting: that is where it is removed.
    let kept = api
        .send(
            "DELETE",
            &format!("/api/workspaces/{WORKSPACE_ID}"),
            &web,
            None,
        )
        .await;
    assert_eq!(kept.status, 409, "{}", kept.body);
    assert_eq!(kept.body["error"]["code"], "workspace_configured");
    assert!(projects(&api).await.contains(&WORKSPACE_ID.to_owned()));
}
