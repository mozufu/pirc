//! Work without a project (P90), through a real gateway and node: what "+"
//! on the Work page opens, from nothing to the first answer, and what a page
//! that is left without a message leaves behind. And a folder of the host
//! that is added while it goes on.
use std::path::{Path, PathBuf};

use pirc_conformance::{Api, Cluster, FirstSend, NODE_ID, Reply, browser_headers};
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

/// Send `text` and wait for the answer, saying yes to what is asked.
async fn turn(
    api: &Api,
    headers: &[(&'static str, String)],
    base: &str,
    lease: &Value,
    text: &str,
) {
    let environment = api
        .send("GET", &format!("{base}/environment"), headers, None)
        .await
        .body;
    let sent = api
        .send(
            "POST",
            &format!("{base}/commands"),
            headers,
            Some(json!({ "commandId": text, "expectedBinding": environment["binding"], "clientId": lease["clientId"],
                "generation": lease["generation"],
                "payload": { "type": "prompt", "message": text } })),
        )
        .await;
    assert_eq!(sent.status, 202, "{}", sent.body);
    let mut last = Value::Null;
    for _ in 0..600 {
        let snapshot = api
            .send("GET", &format!("{base}/snapshot"), headers, None)
            .await
            .body;
        let asked = snapshot["interactions"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|one| one["status"] == "pending");
        if let Some(asked) = asked {
            assert_eq!(
                asked["request"]["title"],
                "Add this folder to the conversation?"
            );
            let answer = api
                .send(
                    "POST",
                    &format!(
                        "{base}/interactions/{}/answer",
                        asked["id"].as_str().unwrap()
                    ),
                    headers,
                    Some(json!({ "clientId": lease["clientId"],
                        "generation": lease["generation"], "answer": { "confirmed": true } })),
                )
                .await;
            assert_eq!(answer.status, 200, "{}", answer.body);
        } else if snapshot["run"]["status"] == "succeeded"
            && snapshot["history"]
                .to_string()
                .contains(&format!("Done: {text}"))
        {
            return;
        }
        last = snapshot;
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    panic!("no answer to {text}: {last}");
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_folder_the_user_gives_opens_with_the_next_message() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let headers = browser_headers();
    let photos = cluster.dir.path().join("node-home/photos");
    std::fs::create_dir_all(&photos).unwrap();
    std::fs::write(photos.join("list.txt"), "a picture of the sea").unwrap();
    let file = photos.join("list.txt").to_string_lossy().into_owned();

    cluster.llm.push([Reply::Text("Hello.".to_owned())]);
    let started = FirstSend::new(&api, &headers)
        .workspace(format!("{NODE_ID}:standalone-work"))
        .operation("sent")
        .message("Hi.")
        .start()
        .await;
    let held = api
        .send(
            "POST",
            &format!("{}/control/acquire", started.base),
            &headers,
            Some(json!({ "clientId": "phone", "force": true })),
        )
        .await;
    assert_eq!(held.status, 200, "{}", held.body);
    let lease = json!({ "clientId": "phone", "generation": held.body["lease"]["generation"] });
    let tool = |id: &str, name: &str, args: Value| Reply::Tool {
        id: id.to_owned(),
        name: name.to_owned(),
        args,
    };
    let results = || {
        let asked = cluster.llm.requests();
        asked.last().unwrap()["messages"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|message| message["role"] == "tool")
            .map(|message| message["content"].to_string())
            .collect::<Vec<_>>()
    };

    let ask = tool(
        "f1",
        "ptc",
        json!({ "code": "return (await tools.sandbox_add_folder({ path: '~/photos', \
            reason: 'sort them' })).text;" }),
    );
    // Closed; asked for; and still closed in the same turn.
    cluster.llm.push([
        tool("r1", "read", json!({ "path": file })),
        ask,
        tool("r2", "read", json!({ "path": file })),
        Reply::Text("Done: first".to_owned()),
    ]);
    turn(&api, &headers, &started.base, &lease, "first").await;
    let told = results();
    assert_eq!(told.len(), 3, "{told:?}");
    assert!(told[0].contains("`sandbox_add_folder` asks"), "{told:?}");
    assert!(
        told[1].contains("opens with their next message"),
        "{told:?}"
    );
    for closed in [&told[0], &told[2]] {
        assert!(!closed.contains("the sea"), "{told:?}");
    }
    let grants = async || {
        api.send("GET", &format!("{}/grants", started.base), &headers, None)
            .await
            .body
    };
    let listed = grants().await;
    let access = &listed["effectiveAccess"];
    assert_eq!(access["grants"][0]["effective"], "read", "{listed}");
    assert_eq!(access["appliesNextMessage"], true, "{listed}");

    cluster.llm.push([
        tool("r3", "read", json!({ "path": file })),
        tool(
            "w3",
            "write",
            json!({ "path": format!("{file}.new"), "content": "x" }),
        ),
        Reply::Text("Done: second".to_owned()),
    ]);
    turn(&api, &headers, &started.base, &lease, "second").await;
    let told = results();
    assert!(told[3].contains("a picture of the sea"), "{told:?}");
    // Given for reading only.
    assert!(!photos.join("list.txt.new").exists());
    let listed = grants().await;
    assert_eq!(listed["effectiveAccess"]["appliesNextMessage"], false);

    // Taken back: closed again with the next message.
    let id = listed["effectiveAccess"]["grants"][0]["grantId"]
        .as_str()
        .unwrap();
    let revoked = api
        .send(
            "POST",
            &format!("{}/grants/{id}/revoke", started.base),
            &headers,
            Some(lease.clone()),
        )
        .await;
    assert_eq!(revoked.status, 200, "{}", revoked.body);
    cluster.llm.push([
        tool("r4", "read", json!({ "path": file })),
        Reply::Text("Done: third".to_owned()),
    ]);
    turn(&api, &headers, &started.base, &lease, "third").await;
    let told = results();
    assert!(!told[5].contains("the sea"), "{told:?}");
}
