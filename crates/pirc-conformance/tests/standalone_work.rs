//! Work without a project (P90), through a real gateway and node: what "+"
//! on the Work page opens, from nothing to the first answer, and what a page
//! that is left without a message leaves behind.
use std::path::{Path, PathBuf};

use pirc_conformance::{Cluster, FirstSend, NODE_ID, Reply, browser_headers};
use serde_json::{Value, json};

fn folders(home: &Path) -> Vec<PathBuf> {
    std::fs::read_dir(home.join("pirc/work"))
        .map(|entries| entries.map(|entry| entry.unwrap().path()).collect())
        .unwrap_or_default()
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_first_message_makes_the_work_and_its_folder() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let headers = browser_headers();
    let home = cluster.dir.path().join("node-home");
    let get = async |path: &str| api.send("GET", path, &headers, None).await.body;

    let listed = get("/api/workspaces").await;
    let workspace = listed["workspaces"]
        .as_array()
        .unwrap()
        .iter()
        .find(|workspace| workspace["standalone"] == true)
        .unwrap_or_else(|| panic!("no standalone Work in {listed}"))
        .clone();
    let id = workspace["id"].as_str().unwrap().to_owned();
    assert_eq!(id, format!("{NODE_ID}:standalone-work"));
    let place = get(&format!("/api/nodes/{NODE_ID}/standalone-work")).await;
    assert_eq!(place["display"], "~/pirc/work");

    // The page is opened, a file is added to the message, and it is left.
    let prepared = api
        .send(
            "POST",
            "/api/conversation-submissions/prepare",
            &headers,
            Some(json!({ "operationId": "left", "submission": {
                "workspaceId": id, "message": "Never sent.", "attachments": [],
            } })),
        )
        .await;
    assert_eq!(prepared.status, 200, "{}", prepared.body);
    let sessions = get("/api/sessions").await;
    assert_eq!(sessions["sessions"], json!([]), "{sessions}");
    assert_eq!(folders(&home), Vec::<PathBuf>::new());

    cluster.llm.push([Reply::Text("Here you are.".to_owned())]);
    let started = FirstSend::new(&api, &headers)
        .workspace(&id)
        .operation("sent")
        .message("Write a poem.")
        .start()
        .await;
    let sessions = get("/api/sessions").await;
    let rows = sessions["sessions"].as_array().unwrap();
    assert_eq!(rows.len(), 1, "{sessions}");
    assert_eq!(rows[0]["workspaceId"], json!(id));
    let snapshot = get(&format!("{}/snapshot", started.base)).await;
    assert!(
        snapshot["history"].to_string().contains("Here you are."),
        "{snapshot}"
    );
    assert_eq!(snapshot["workFolderMissing"], Value::Null);
    let made = folders(&home);
    assert_eq!(made.len(), 1, "{made:?}");
    // The agent works in that folder and knows that it sees no more.
    let asked = json!(cluster.llm.requests()).to_string();
    for told in [
        made[0].file_name().unwrap().to_str().unwrap(),
        "Reads work only in this conversation's own folder",
    ] {
        assert!(asked.contains(told), "{told} is not in {asked}");
    }

    // Removed by hand: the conversation says so, and only the user's word
    // makes an empty one.
    std::fs::remove_dir_all(&made[0]).unwrap();
    let snapshot = get(&format!("{}/snapshot", started.base)).await;
    let name = made[0].file_name().unwrap().to_string_lossy();
    assert_eq!(
        snapshot["workFolderMissing"],
        format!("~/pirc/work/{name}"),
        "{snapshot}"
    );
    assert!(folders(&home).is_empty());
    let again = api
        .send(
            "POST",
            &format!("{}/work-folder", started.base),
            &headers,
            Some(json!({})),
        )
        .await;
    assert_eq!(again.status, 201, "{}", again.body);
    assert_eq!(folders(&home), made);
}
