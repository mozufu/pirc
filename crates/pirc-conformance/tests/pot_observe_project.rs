//! A pot that watches a project whose conversations each have a folder of
//! their own hears of them (P85). The Gateway, the chat node and the agent are
//! the real executables; only the model is scripted.

use std::time::Duration;

use pirc_conformance::{Cluster, FirstSend, Gate, GatewayOptions, NODE_ID, Reply, browser_headers};
use serde_json::{Value, json};

const RESEARCH: &str = "---\nlabel: Research\nui:\n  noun: research session\nworkdir: per-session\n\
     prompt: [base]\nassistant: user\nschedule_scope: own\nproject_config: false\n\
     workspace_memory: false\nrepository: false\n---\n";

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_watched_project_of_per_conversation_folders_reports_a_finished_run() {
    let Some(cluster) = Cluster::start_with(GatewayOptions {
        chat_node: true,
        node_env: vec![("PIRC_MODES", "pot,research".into())],
        ..Default::default()
    })
    .await
    else {
        return;
    };
    let api = cluster.api();
    let headers = browser_headers();
    let modes = cluster.dir.path().join("gateway-config/modes");
    std::fs::create_dir_all(&modes).unwrap();
    std::fs::write(modes.join("research.md"), RESEARCH).unwrap();
    cluster.reload_gateway();
    tokio::time::timeout(Duration::from_secs(15), async {
        while !api
            .send("GET", "/api/modes", &headers, None)
            .await
            .body
            .to_string()
            .contains("Research")
        {
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    })
    .await
    .expect("catalog reload");
    let project = api
        .send(
            "POST",
            "/api/workspaces",
            &headers,
            Some(json!({ "nodeId": NODE_ID, "mode": "research", "displayName": "Research" })),
        )
        .await;
    assert_eq!(project.status, 201, "{}", project.body);
    let project = &project.body["workspace"];
    // The app lists such a workspace under "Chat projects".
    assert_eq!(project["kind"], "chat", "{project}");
    let project = project["id"].as_str().unwrap().to_owned();
    let pot = api
        .send(
            "POST",
            "/api/pots",
            &headers,
            Some(json!({
                "profile": { "name": "Watcher", "avatarColor": 2, "personality": "Calm." },
                "work": { "intro": "Watches", "description": "Watches research.",
                          "responsibilities": [{ "title": "Research" }] },
                "permissions": { "reach": "observe",
                    "observe": [{ "kind": "project", "ref": project, "lead": true }],
                    "dm": { "send": "off", "receive": "off" },
                    "maxConcurrentWorks": 1, "budgetMoneyMonthMicros": 20_000_000,
                    "budgetTokensDay": 500_000 },
                "models": { "main": { "provider": "fake", "model": "fake-model" },
                            "thinking": "low" },
                "confirmCombination": true,
            })),
        )
        .await;
    assert_eq!(pot.status, 201, "{}", pot.body);

    let answer = Gate::new();
    cluster.llm.push([
        Reply::Held(
            answer.clone(),
            Box::new(Reply::Text("The sources agree.".into())),
        ),
        Reply::Text("Noted.".into()),
    ]);
    // The node reports what runs 100 ms after a change: a run has to last
    // longer than that to be seen to end.
    let let_go = async {
        while cluster.llm.requests().is_empty() {
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
        answer.open();
    };
    let send = FirstSend::new(&api, &headers).workspace(&project).start();
    tokio::join!(send, let_go);
    let heard = |request: &Value| {
        let text = request.to_string();
        text.contains("Observed (eventId") && text.contains("finished its run")
    };
    tokio::time::timeout(Duration::from_secs(30), async {
        while !cluster.llm.requests().iter().any(heard) {
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    })
    .await
    .expect("the pot is told that the run finished");
}
