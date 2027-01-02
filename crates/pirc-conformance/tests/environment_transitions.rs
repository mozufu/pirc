//! Real Gateway persistence/Node capability evidence for review-only transitions.
use pirc_conformance::{Cluster, FirstSend, WORKSPACE_ID, browser_headers};
use serde_json::json;

static NEXT_OPERATION: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(1);

fn operation() -> String {
    format!(
        "first-{}",
        NEXT_OPERATION.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
    )
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn preview_survives_gateway_restart_and_node_offline_without_changing_binding() {
    let Some(mut cluster) = Cluster::start().await else {
        return;
    };
    let headers = browser_headers();
    let api = cluster.api();
    let started = FirstSend::new(&api, &headers)
        .workspace(WORKSPACE_ID)
        .operation(operation())
        .start_idle()
        .await;
    let base = started.base;
    let before = api
        .send("GET", &format!("{base}/environment"), &headers, None)
        .await;
    assert_eq!(before.status, 200, "{}", before.body);
    let binding = before.body["binding"].clone();
    let intent = json!({"operationId":"review-existing","targetWorkspaceId":WORKSPACE_ID,"expectedBinding":binding});
    let prepared = api
        .send(
            "POST",
            &format!("{base}/environment-transitions/previews"),
            &headers,
            Some(intent.clone()),
        )
        .await;
    assert_eq!(prepared.status, 200, "{}", prepared.body);
    assert_eq!(prepared.body["canConfirm"], false);
    assert_eq!(
        prepared.body["resourcePreflight"]["status"], "observed",
        "{}",
        prepared.body
    );
    assert!(
        prepared.body["resourcePreflight"]
            .get("observation")
            .is_some()
    );
    assert_eq!(
        prepared.body["nodeObservations"][0]["confirmsRevocation"],
        false
    );
    // Node can install (2032), but confirmation stays gated at the Gateway.
    assert_eq!(
        prepared.body["nodeObservations"][0]["installsEnvironment"],
        true
    );
    assert!(
        prepared.body["blockedBy"]
            .as_array()
            .unwrap()
            .contains(&json!("environment_unchanged"))
    );
    let path = format!("{base}/environment-transitions/previews/review-existing");
    let blocked = api
        .send(
            "POST",
            &format!("{path}/confirm"),
            &headers,
            Some(json!({
                "planHash":prepared.body["preview"]["planHash"],
                "observationHash":prepared.body["resourcePreflight"]["observationHash"],
                "clientId":"review-client","generation":1
            })),
        )
        .await;
    assert_eq!(blocked.status, 409, "{}", blocked.body);
    assert_eq!(
        blocked.body["error"]["code"],
        "transition_coordinator_unavailable"
    );

    let reconcile_path = format!("{path}/reconcile");
    let absent = api
        .send("POST", &reconcile_path, &headers, Some(json!({})))
        .await;
    assert_eq!(absent.status, 200, "{}", absent.body);
    assert_eq!(absent.body["state"], "receipt_unavailable");
    assert!(absent.body["transition"].is_null());
    let receipt = api
        .send(
            "GET",
            &format!("{base}/environment-transitions/receipts/review-existing"),
            &headers,
            None,
        )
        .await;
    assert_eq!(
        receipt.status, 404,
        "A preview must not invent Node acceptance"
    );
    cluster.restart_gateway(true).await;
    let api = cluster.api();
    let replay = api
        .send(
            "POST",
            &format!("{base}/environment-transitions/previews"),
            &headers,
            Some(intent),
        )
        .await;
    assert_eq!(replay.status, 200, "{}", replay.body);
    assert_eq!(replay.body["preview"], prepared.body["preview"]);
    cluster.stop_node(false).await;
    let offline = api.send("GET", &path, &headers, None).await;
    assert_eq!(offline.status, 200, "{}", offline.body);
    assert_eq!(offline.body["preview"], prepared.body["preview"]);
    assert_eq!(offline.body["canConfirm"], false);
    assert!(
        offline.body["resourcePreflight"]
            .get("observation")
            .is_none()
    );
    assert_eq!(offline.body["nodeObservations"][0]["status"], "offline");
    let missing = api
        .send("POST", &reconcile_path, &headers, Some(json!({})))
        .await;
    assert_eq!(missing.status, 200, "{}", missing.body);
    assert_eq!(missing.body["state"], "node_unavailable");
    assert!(missing.body["transition"].is_null());
    let after = api
        .send("GET", &format!("{base}/environment"), &headers, None)
        .await;
    assert_eq!(after.status, 200, "{}", after.body);
    assert_eq!(after.body["binding"], binding);
    cluster.resume_node().await;
    let resumed = api.send("GET", &path, &headers, None).await;
    assert_eq!(resumed.status, 200, "{}", resumed.body);
    assert_eq!(resumed.body["preview"], prepared.body["preview"]);
    assert_eq!(resumed.body["canConfirm"], false);
    // Recovery can change cached activity while retaining the same binding.
    if resumed.body["state"] == "stale" {
        assert_eq!(resumed.body["resourcePreflight"]["status"], "preview_stale");
        assert!(
            resumed.body["resourcePreflight"]
                .get("observation")
                .is_none()
        );
    } else {
        assert_eq!(resumed.body["resourcePreflight"]["status"], "observed");
    }
    let fresh=api.send("POST",&format!("{base}/environment-transitions/previews"),&headers,
        Some(json!({"operationId":"review-after-reconnect","targetWorkspaceId":WORKSPACE_ID,"expectedBinding":binding}))).await;
    assert_eq!(fresh.status, 200, "{}", fresh.body);
    assert_eq!(
        fresh.body["resourcePreflight"]["status"], "observed",
        "{}",
        fresh.body
    );
    assert_eq!(fresh.body["canConfirm"], false);
    let control = api
        .send(
            "POST",
            &format!("{base}/control/acquire"),
            &headers,
            Some(json!({"clientId":"phone"})),
        )
        .await;
    assert_eq!(control.status, 200, "{}", control.body);
    let snapshot = api
        .send("GET", &format!("{base}/snapshot"), &headers, None)
        .await;
    assert_eq!(snapshot.status, 200, "{}", snapshot.body);
    let final_environment = api
        .send("GET", &format!("{base}/environment"), &headers, None)
        .await;
    assert_eq!(final_environment.body["binding"], binding);
}

mod switching {
    use pirc_conformance::{
        Api, Cluster, FirstSend, GatewayOptions, NODE_ID, Reply, TARGET_WORKSPACE_ID, WORKSPACE_ID,
        browser_headers,
    };
    use serde_json::{Value, json};

    type Headers = Vec<(&'static str, String)>;
    async fn ok(api: &Api, headers: &Headers, method: &str, path: &str, body: Value) -> Value {
        let response = api.send(method, path, headers, Some(body)).await;
        assert!(
            response.status < 300,
            "{method} {path}: {} {}",
            response.status,
            response.body
        );
        response.body
    }
    async fn get(api: &Api, headers: &Headers, path: &str) -> Value {
        let response = api.send("GET", path, headers, None).await;
        assert_eq!(response.status, 200, "{path}: {}", response.body);
        response.body
    }
    /// An idle conversation on `test:test` with current control: created
    /// through first-send, with its first message fenced by a Stop.
    async fn conversation(api: &Api, headers: &Headers) -> (String, Value) {
        let started = FirstSend::new(api, headers)
            .workspace(WORKSPACE_ID)
            .operation(super::operation())
            .start_idle()
            .await;
        let generation = ok(
            api,
            headers,
            "POST",
            &format!("/api/sessions/{}/control/acquire", started.id),
            json!({"clientId":"web","force":true}),
        )
        .await["lease"]["generation"]
            .clone();
        (started.id, generation)
    }
    async fn settle_prompt(
        api: &Api,
        headers: &Headers,
        id: &str,
        generation: &Value,
        command: &str,
    ) {
        // Clients send the binding they show; a changed environment needs a refresh.
        let binding =
            get(api, headers, &format!("/api/sessions/{id}/environment")).await["binding"].clone();
        ok(
            api,
            headers,
            "POST",
            &format!("/api/sessions/{id}/commands"),
            json!({"commandId":command,"clientId":"web","generation":generation,"expectedBinding":binding,
                "payload":{"type":"prompt","message":command}}),
        )
        .await;
        for _ in 0..200 {
            let snapshot = get(api, headers, &format!("/api/sessions/{id}/snapshot")).await;
            if snapshot.to_string().contains("Replied.")
                && snapshot["session"]["status"] != "running"
            {
                return;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        panic!("the prompt never settled");
    }
    /// Review and confirm a move to `test:target`; returns the accepted status.
    async fn confirm(
        api: &Api,
        headers: &Headers,
        id: &str,
        generation: &Value,
        op: &str,
    ) -> Value {
        confirm_to(api, headers, id, generation, op, TARGET_WORKSPACE_ID).await
    }
    async fn confirm_to(
        api: &Api,
        headers: &Headers,
        id: &str,
        generation: &Value,
        op: &str,
        target: &str,
    ) -> Value {
        let binding =
            get(api, headers, &format!("/api/sessions/{id}/environment")).await["binding"].clone();
        let preview = ok(
            api,
            headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/previews"),
            json!({"operationId":op,"targetWorkspaceId":target,"expectedBinding":binding}),
        )
        .await;
        assert_eq!(preview["canConfirm"], true, "{preview}");
        ok(
            api,
            headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/previews/{op}/confirm"),
            json!({"planHash":preview["preview"]["planHash"],
                "observationHash":preview["resourcePreflight"]["observationHash"],
                "clientId":"web","generation":generation}),
        )
        .await
    }

    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn an_enabled_switch_installs_after_confirmed_or_acknowledged_revocation() {
        let Some(cluster) = Cluster::start_with(GatewayOptions {
            env: vec![("PIRC_ENVIRONMENT_SWITCHING", "1".to_owned())],
            second_workspace: true,
            ..GatewayOptions::default()
        })
        .await
        else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();

        // A conversation that never ran: nothing needs to be contained.
        let (idle, generation) = conversation(&api, &headers).await;
        let accepted = confirm(&api, &headers, &idle, &generation, "move-idle").await;
        assert_eq!(accepted["transition"]["state"], "node_fenced", "{accepted}");
        let installed = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{idle}/environment-transitions/move-idle/advance"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(installed["transition"]["state"], "installed", "{installed}");
        assert_eq!(installed["transition"]["revocationConfirmed"], true);
        let environment = get(&api, &headers, &format!("/api/sessions/{idle}/environment")).await;
        assert_eq!(
            environment["binding"]["execution"]["workspaceId"], TARGET_WORKSPACE_ID,
            "{environment}"
        );
        assert!(environment["activeTransition"].is_null());
        // The next prompt runs in the new environment, after its notice.
        cluster.llm.push([Reply::Text("Replied.".into())]);
        settle_prompt(&api, &headers, &idle, &generation, "after-move").await;
        let snapshot = get(&api, &headers, &format!("/api/sessions/{idle}/snapshot")).await;
        assert!(
            snapshot.to_string().contains("environment-change"),
            "{snapshot}"
        );

        // A conversation whose Agent ran cannot prove containment on this host.
        let (busy, generation) = conversation(&api, &headers).await;
        cluster.llm.push([Reply::Text("Replied.".into())]);
        settle_prompt(&api, &headers, &busy, &generation, "before-move").await;
        confirm(&api, &headers, &busy, &generation, "move-busy").await;
        let waiting = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{busy}/environment-transitions/move-busy/advance"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(waiting["transition"]["state"], "node_fenced", "{waiting}");
        let revocation = &waiting["progress"]["revocation"];
        assert_eq!(revocation["status"], "unproven", "{waiting}");
        assert!(
            revocation["items"]
                .as_array()
                .unwrap()
                .iter()
                .any(|item| item["kind"] == "platform_containment")
        );
        assert!(!waiting.to_string().contains("/private"));
        let binding =
            get(&api, &headers, &format!("/api/sessions/{busy}/environment")).await["binding"]
                .clone();
        let blocked = api
            .send(
                "POST",
                &format!("/api/sessions/{busy}/commands"),
                &headers,
                Some(
                    json!({"commandId":"during","clientId":"web","generation":generation,
                    "expectedBinding":binding,
                    "payload":{"type":"prompt","message":"during"}}),
                ),
            )
            .await;
        assert_eq!(blocked.status, 409, "{}", blocked.body);
        let acknowledged = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{busy}/environment-transitions/move-busy/acknowledge"),
            json!({"digest":revocation["digest"],"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(
            acknowledged["transition"]["state"], "installed",
            "{acknowledged}"
        );
        assert_eq!(acknowledged["transition"]["revocationConfirmed"], false);
        assert_eq!(
            acknowledged["progress"]["installation"]["revocation"],
            "unproven"
        );
        let environment = get(&api, &headers, &format!("/api/sessions/{busy}/environment")).await;
        assert_eq!(
            environment["binding"]["execution"]["workspaceId"],
            TARGET_WORKSPACE_ID
        );
    }

    async fn acquire(api: &Api, headers: &Headers, id: &str, client: &str) -> Value {
        ok(
            api,
            headers,
            "POST",
            &format!("/api/sessions/{id}/control/acquire"),
            json!({"clientId":client,"force":true}),
        )
        .await["lease"]["generation"]
            .clone()
    }
    fn switching() -> GatewayOptions {
        GatewayOptions {
            env: vec![("PIRC_ENVIRONMENT_SWITCHING", "1".to_owned())],
            second_workspace: true,
            ..GatewayOptions::default()
        }
    }
    async fn receipt(api: &Api, headers: &Headers, id: &str, op: &str) -> Value {
        get(
            api,
            headers,
            &format!("/api/sessions/{id}/environment-transitions/receipts/{op}"),
        )
        .await
    }
    async fn advance(
        api: &Api,
        headers: &Headers,
        id: &str,
        op: &str,
        generation: &Value,
    ) -> Value {
        ok(
            api,
            headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/{op}/advance"),
            json!({"clientId":"web","generation":generation}),
        )
        .await
    }
    async fn workspace(api: &Api, headers: &Headers, id: &str) -> Value {
        get(api, headers, &format!("/api/sessions/{id}/environment")).await["binding"]["execution"]
            .clone()
    }

    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn a_gateway_crash_after_confirmation_is_finished_by_the_recovery_sweep() {
        let Some(mut cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let (id, generation) = conversation(&cluster.api(), &headers).await;
        confirm(&cluster.api(), &headers, &id, &generation, "move-crash").await;
        // No client calls advance: the restarted Gateway resumes on its own.
        cluster.restart_gateway(true).await;
        let api = cluster.api();
        let mut state = Value::Null;
        for _ in 0..200 {
            state = receipt(&api, &headers, &id, "move-crash").await["transition"]["state"].clone();
            if state == "installed" {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        assert_eq!(state, "installed");
        let execution = workspace(&api, &headers, &id).await;
        assert_eq!(execution["workspaceId"], TARGET_WORKSPACE_ID);
        assert_eq!(execution["generation"], 2);
        let _ = generation;
    }

    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn an_offline_node_keeps_the_switch_pending_and_a_restarted_node_finishes_it() {
        let Some(mut cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        confirm(&api, &headers, &id, &generation, "move-offline").await;
        cluster.stop_node(false).await;
        // Control is mirrored from the Node, so it lapses while the Node is
        // away; the read-only status keeps the fenced stage and the binding.
        let refused = api
            .send(
                "POST",
                &format!("/api/sessions/{id}/environment-transitions/move-offline/advance"),
                &headers,
                Some(json!({"clientId":"web","generation":generation})),
            )
            .await;
        assert_eq!(refused.status, 409, "{}", refused.body);
        assert_eq!(
            receipt(&api, &headers, &id, "move-offline").await["transition"]["state"],
            "node_fenced"
        );
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            WORKSPACE_ID
        );
        // The restarted Node keeps its retained fence; nothing is lost or replayed.
        // Its controller reconnects and takes control again before continuing.
        cluster.resume_node().await;
        let generation = acquire(&api, &headers, &id, "web").await;
        let mut installed = Value::Null;
        for _ in 0..100 {
            let response = api
                .send(
                    "POST",
                    &format!("/api/sessions/{id}/environment-transitions/move-offline/advance"),
                    &headers,
                    Some(json!({"clientId":"web","generation":generation})),
                )
                .await;
            if response.status == 200 && response.body["transition"]["state"] == "installed" {
                installed = response.body;
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        }
        assert_eq!(installed["transition"]["state"], "installed", "{installed}");
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            TARGET_WORKSPACE_ID
        );
    }

    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn concurrent_steps_install_once_and_a_takeover_moves_control() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        confirm(&api, &headers, &id, &generation, "move-twice").await;
        let (a, b) = tokio::join!(
            advance(&api, &headers, &id, "move-twice", &generation),
            advance(&api, &headers, &id, "move-twice", &generation)
        );
        for result in [&a, &b] {
            assert_eq!(result["transition"]["state"], "installed", "{result}");
        }
        // One installation: the binding advanced by exactly one generation.
        assert_eq!(workspace(&api, &headers, &id).await["generation"], 2);

        // Another device takes control: the first device's steps are refused
        // and only the new controller can continue the switch.
        let (other, generation) = conversation(&api, &headers).await;
        confirm(&api, &headers, &other, &generation, "move-takeover").await;
        let tablet = acquire(&api, &headers, &other, "tablet").await;
        let stale = api
            .send(
                "POST",
                &format!("/api/sessions/{other}/environment-transitions/move-takeover/advance"),
                &headers,
                Some(json!({"clientId":"web","generation":generation})),
            )
            .await;
        assert_eq!(stale.status, 409, "{}", stale.body);
        assert_eq!(
            workspace(&api, &headers, &other).await["workspaceId"],
            WORKSPACE_ID
        );
        let continued = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{other}/environment-transitions/move-takeover/advance"),
            json!({"clientId":"tablet","generation":tablet}),
        )
        .await;
        assert_eq!(continued["transition"]["state"], "installed", "{continued}");
    }

    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn cancel_after_the_drain_keeps_the_original_workspace_and_reopens_work() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        cluster.llm.push([Reply::Text("Replied.".into())]);
        settle_prompt(&api, &headers, &id, &generation, "before-cancel").await;
        confirm(&api, &headers, &id, &generation, "move-cancel").await;
        let waiting = advance(&api, &headers, &id, "move-cancel", &generation).await;
        assert_eq!(
            waiting["progress"]["revocation"]["status"], "unproven",
            "{waiting}"
        );
        let released = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-cancel/cancel"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(released["transition"]["state"], "released", "{released}");
        let execution = workspace(&api, &headers, &id).await;
        assert_eq!(execution["workspaceId"], WORKSPACE_ID);
        assert_eq!(execution["generation"], 1);
        // Work resumes on the original binding; stopped work is not restarted.
        cluster.llm.push([Reply::Text("Replied.".into())]);
        settle_prompt(&api, &headers, &id, &generation, "after-cancel").await;
        let late = api
            .send(
                "POST",
                &format!("/api/sessions/{id}/environment-transitions/move-cancel/acknowledge"),
                &headers,
                Some(json!({"digest":waiting["progress"]["revocation"]["digest"],"clientId":"web","generation":generation})),
            )
            .await;
        assert_eq!(late.status, 409, "{}", late.body);
    }

    /// The Agent is alive when the switch is confirmed and cancelled before
    /// any drain: the next message still reaches the model.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn an_immediate_cancel_leaves_the_conversation_answering() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        cluster.llm.push([Reply::Text("Replied.".into())]);
        settle_prompt(&api, &headers, &id, &generation, "before-cancel").await;
        confirm(&api, &headers, &id, &generation, "move-undo").await;
        let released = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-undo/cancel"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(released["transition"]["state"], "released", "{released}");
        cluster.llm.push([Reply::Text("Still here.".into())]);
        let binding =
            get(&api, &headers, &format!("/api/sessions/{id}/environment")).await["binding"]
                .clone();
        ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/commands"),
            json!({"commandId":"after-undo","clientId":"web","generation":generation,
                "expectedBinding":binding,"payload":{"type":"prompt","message":"after"}}),
        )
        .await;
        let mut snapshot = Value::Null;
        for _ in 0..200 {
            snapshot = get(&api, &headers, &format!("/api/sessions/{id}/snapshot")).await;
            if snapshot.to_string().contains("Still here.") {
                return;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        panic!("the message after the cancel got no answer: {snapshot}");
    }

    /// The Node's session id of the only conversation, and records a crashed
    /// Node process left behind: an open browser group and a running approved
    /// host command.
    fn leave_crash_records(root: &std::path::Path) {
        let db = rusqlite::Connection::open(root.join("node-state/gateway.sqlite")).unwrap();
        let session: String = db
            .query_row("SELECT id FROM sessions", [], |r| r.get(0))
            .unwrap();
        let workspace = root.join("workspace").display().to_string();
        db.execute(
            "INSERT INTO browser_groups(id,session_id,workspace_id,root,incarnation,state,created_at,updated_at) VALUES('pages',?1,'test',?2,'gone','active',1,1)",
            [&session, &workspace],
        )
        .unwrap();
        db.execute(
            "INSERT INTO host_command_runs(id,session_id,workspace_id,runner_epoch,incarnation,request_id,state,created_at,updated_at) VALUES('command',?1,'test',1,'gone','request','running',1,1)",
            [&session],
        )
        .unwrap();
        db.execute(
            "INSERT INTO host_command_resources(run_id,paths_json) VALUES('command',?1)",
            [json!([workspace]).to_string()],
        )
        .unwrap();
    }

    /// The Node crashed while the conversation used a browser and an approved
    /// host command: the preview says so, and the owner ends the switch by
    /// confirming what nothing watches any more.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn a_switch_after_a_node_crash_ends_with_the_owners_confirmation() {
        let Some(mut cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, _) = conversation(&api, &headers).await;
        cluster.stop_node(true).await;
        leave_crash_records(&cluster.dir.path().canonicalize().unwrap());
        cluster.resume_node().await;
        let generation = acquire(&api, &headers, &id, "web").await;
        let binding =
            get(&api, &headers, &format!("/api/sessions/{id}/environment")).await["binding"]
                .clone();
        let preview = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/previews"),
            json!({"operationId":"move-crashed","targetWorkspaceId":TARGET_WORKSPACE_ID,"expectedBinding":binding}),
        )
        .await;
        assert_eq!(preview["canConfirm"], true, "{preview}");
        assert_eq!(
            preview["resourcePreflight"]["observation"]["unobservedRecords"], 2,
            "{preview}"
        );
        confirm(&api, &headers, &id, &generation, "move-crashed").await;
        let waiting = advance(&api, &headers, &id, "move-crashed", &generation).await;
        let revocation = &waiting["progress"]["revocation"];
        assert_eq!(revocation["status"], "unproven", "{waiting}");
        let lost = revocation["items"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|item| item["reason"] == "observer_lost")
            .count();
        assert_eq!(lost, 2, "{waiting}");
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            WORKSPACE_ID,
            "nothing is installed before the owner confirms"
        );
        let installed = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-crashed/acknowledge"),
            json!({"digest":revocation["digest"],"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(installed["transition"]["state"], "installed", "{installed}");
    }

    /// Switching is turned off while a switch waits: it can still be ended.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn a_switch_under_way_can_be_cancelled_while_the_feature_is_off() {
        let Some(mut cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let (id, generation) = conversation(&cluster.api(), &headers).await;
        confirm(&cluster.api(), &headers, &id, &generation, "move-off").await;
        cluster
            .restart_gateway_with(vec![("PIRC_ENVIRONMENT_SWITCHING", "0".to_owned())])
            .await;
        let api = cluster.api();
        let generation = acquire(&api, &headers, &id, "web").await;
        let released = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-off/cancel"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(released["transition"]["state"], "released", "{released}");
        assert!(
            get(&api, &headers, &format!("/api/sessions/{id}/environment")).await
                ["activeTransition"]
                .is_null()
        );
    }

    /// A project a switch leads to stays until that switch ends; a removed
    /// project is no target.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn a_switch_target_cannot_be_removed() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        // Added in the app: one that PIRC_WORKSPACES names cannot be removed here.
        let folder = cluster.dir.path().join("node-home/other");
        std::fs::create_dir_all(&folder).unwrap();
        let added = ok(
            &api,
            &headers,
            "POST",
            "/api/workspaces",
            json!({"nodeId":NODE_ID,"mode":"directory","path":folder,"displayName":"Other"}),
        )
        .await;
        let project = added["workspace"]["id"].as_str().unwrap();
        confirm_to(&api, &headers, &id, &generation, "move-kept", project).await;
        let target = format!("/api/workspaces/{project}");
        let refused = api.send("DELETE", &target, &headers, None).await;
        assert_eq!(refused.status, 409, "{}", refused.body);
        assert_eq!(refused.body["error"]["code"], "workspace_switch_target");
        ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-kept/cancel"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        let removed = api.send("DELETE", &target, &headers, None).await;
        assert_eq!(removed.status, 204, "{}", removed.body);
        let binding =
            get(&api, &headers, &format!("/api/sessions/{id}/environment")).await["binding"]
                .clone();
        let preview = api
            .send(
                "POST",
                &format!("/api/sessions/{id}/environment-transitions/previews"),
                &headers,
                Some(json!({"operationId":"move-gone","targetWorkspaceId":project,"expectedBinding":binding})),
            )
            .await;
        assert_eq!(preview.status, 404, "{}", preview.body);
    }

    /// A first message accepted but not yet sent follows the switch.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn an_unsent_first_message_goes_to_the_installed_workspace() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let path = "/api/conversation-submissions/unsent-first";
        let prepared = ok(
            &api,
            &headers,
            "POST",
            "/api/conversation-submissions/prepare",
            json!({"operationId":"unsent-first","submission":{"workspaceId":WORKSPACE_ID,
                "message":"Held back.","attachments":[]}}),
        )
        .await;
        let id = prepared["preparation"]["sessionId"]
            .as_str()
            .unwrap()
            .to_owned();
        for step in ["accept", "materialize"] {
            ok(
                &api,
                &headers,
                "POST",
                &format!("{path}/{step}"),
                Value::Null,
            )
            .await;
        }
        let generation = acquire(&api, &headers, &id, "web").await;
        confirm(&api, &headers, &id, &generation, "move-unsent").await;
        let installed = advance(&api, &headers, &id, "move-unsent", &generation).await;
        assert_eq!(installed["transition"]["state"], "installed", "{installed}");
        cluster.llm.push([Reply::Text("Replied.".into())]);
        let generation = acquire(&api, &headers, &id, "web").await;
        ok(
            &api,
            &headers,
            "POST",
            &format!("{path}/dispatch"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        let mut snapshot = Value::Null;
        for _ in 0..200 {
            snapshot = get(&api, &headers, &format!("/api/sessions/{id}/snapshot")).await;
            if snapshot.to_string().contains("Replied.") {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        assert!(snapshot.to_string().contains("Replied."), "{snapshot}");
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            TARGET_WORKSPACE_ID
        );
    }

    /// Two switches without a message between them: the model is told the
    /// folder it is in now, not the one it passed through.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn the_model_hears_only_about_the_latest_switch() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, mut generation) = conversation(&api, &headers).await;
        for (operation, target) in [
            ("move-there", TARGET_WORKSPACE_ID),
            ("move-home", WORKSPACE_ID),
        ] {
            confirm_to(&api, &headers, &id, &generation, operation, target).await;
            let installed = advance(&api, &headers, &id, operation, &generation).await;
            assert_eq!(installed["transition"]["state"], "installed", "{installed}");
            generation = acquire(&api, &headers, &id, "web").await;
        }
        cluster.llm.push([Reply::Text("Replied.".into())]);
        settle_prompt(&api, &headers, &id, &generation, "where-am-i").await;
        // The notice is JSON inside JSON: compare without the escaping.
        let seen = cluster
            .llm
            .requests()
            .last()
            .unwrap()
            .to_string()
            .replace('\\', "");
        assert!(
            seen.contains(r#"workspace "Test" replaced "Target""#),
            "{seen}"
        );
        assert!(
            !seen.contains(r#"workspace "Target" replaced "Test""#),
            "{seen}"
        );
    }

    async fn until_released(api: &Api, headers: &Headers, id: &str, op: &str) -> Value {
        let mut last = Value::Null;
        for _ in 0..200 {
            last = receipt(api, headers, id, op).await;
            if last["transition"]["state"] == "released" {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        last
    }

    /// The host is away when Cancel is pressed: the cancellation is recorded at
    /// once, without the control nobody can hold, and ends by itself when the
    /// host returns. Cancelling after the host returned works as before.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn a_cancel_while_the_host_is_away_is_recorded_and_finished_on_its_return() {
        let Some(mut cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        confirm(&api, &headers, &id, &generation, "move-away").await;
        cluster.stop_node(false).await;
        let recorded = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-away/cancel"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(recorded["transition"]["state"], "node_fenced", "{recorded}");
        assert!(
            recorded["cancellation"]["requestedAt"].is_i64(),
            "{recorded}"
        );
        assert_eq!(recorded["reconciliationState"], "node_unavailable");
        let read = receipt(&api, &headers, &id, "move-away").await;
        assert_eq!(read["reconciliationState"], "node_unavailable", "{read}");
        assert!(read["cancellation"].is_object(), "{read}");
        // No client asks again.
        cluster.resume_node().await;
        let finished = until_released(&api, &headers, &id, "move-away").await;
        assert_eq!(finished["transition"]["state"], "released", "{finished}");
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            WORKSPACE_ID
        );

        // After the host returned, a Cancel works as before. (An Agent that
        // ran makes the sweep wait for a confirmation, not install.)
        let generation = acquire(&api, &headers, &id, "web").await;
        cluster.llm.push([Reply::Text("Replied.".into())]);
        settle_prompt(&api, &headers, &id, &generation, "between").await;
        confirm(&api, &headers, &id, &generation, "move-back").await;
        cluster.restart_node(false).await;
        let generation = acquire(&api, &headers, &id, "web").await;
        let released = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-back/cancel"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(released["transition"]["state"], "released", "{released}");
    }

    /// Switching with C1 operation authority and a short device lease.
    fn with_authority(secs: &str, lease_ms: &str) -> GatewayOptions {
        GatewayOptions {
            env: vec![
                ("PIRC_ENVIRONMENT_SWITCHING", "1".to_owned()),
                ("PIRC_TRANSITION_AUTHORITY_SECONDS", secs.to_owned()),
            ],
            node_env: vec![("PIRC_LEASE_TTL_MS", lease_ms.to_owned())],
            second_workspace: true,
            ..GatewayOptions::default()
        }
    }
    async fn until_installed(api: &Api, headers: &Headers, id: &str, op: &str) -> Value {
        let mut last = Value::Null;
        for _ in 0..200 {
            last = receipt(api, headers, id, op).await;
            if last["transition"]["state"] == "installed" {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        last
    }

    /// O1: confirm, then every client goes away and control expires. The
    /// backend finishes exactly one binding update with operation authority.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn o1_a_confirmed_switch_finishes_after_control_expires_and_clients_close() {
        let Some(mut cluster) = Cluster::start_with(with_authority("60", "1500")).await else {
            return;
        };
        let headers = browser_headers();
        let (id, generation) = conversation(&cluster.api(), &headers).await;
        let accepted = confirm(&cluster.api(), &headers, &id, &generation, "move-o1").await;
        assert_eq!(accepted["authority"]["revision"], 1, "{accepted}");
        assert_eq!(accepted["authority"]["state"], "active");
        // No renewal: the device lease lapses; then the Gateway restarts.
        tokio::time::sleep(std::time::Duration::from_millis(2_000)).await;
        cluster.restart_gateway(true).await;
        let api = cluster.api();
        let finished = until_installed(&api, &headers, &id, "move-o1").await;
        assert_eq!(finished["transition"]["state"], "installed", "{finished}");
        let environment = get(&api, &headers, &format!("/api/sessions/{id}/environment")).await;
        assert_eq!(
            environment["binding"]["execution"]["workspaceId"],
            TARGET_WORKSPACE_ID
        );
        assert_eq!(environment["binding"]["execution"]["generation"], 2);
        assert_eq!(
            environment["lastFinishedTransition"]["operationId"],
            "move-o1"
        );
        assert!(!finished.to_string().contains("token\""));
    }

    /// O2 and O6: the Node is away past the lease and the authority deadline.
    /// Nothing installs; the current controller must reauthorize to continue.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn o2_o6_expired_authority_needs_reauthorization_before_installing() {
        let Some(mut cluster) = Cluster::start_with(with_authority("3", "1500")).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        confirm(&api, &headers, &id, &generation, "move-o6").await;
        cluster.stop_node(false).await;
        tokio::time::sleep(std::time::Duration::from_millis(3_500)).await;
        cluster.resume_node().await;
        // Give the reconnect pass time to run; it may drain but cannot install.
        tokio::time::sleep(std::time::Duration::from_millis(1_500)).await;
        let waiting = receipt(&api, &headers, &id, "move-o6").await;
        assert_eq!(waiting["transition"]["state"], "node_fenced", "{waiting}");
        assert_eq!(waiting["authority"]["state"], "expired");
        assert_eq!(waiting["authority"]["reauthorizationRequired"], true);
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            WORKSPACE_ID
        );
        let generation = acquire(&api, &headers, &id, "web").await;
        let renewed = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-o6/reauthorize"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(renewed["authority"]["revision"], 2, "{renewed}");
        let finished = if renewed["transition"]["state"] == "installed" {
            renewed
        } else {
            until_installed(&api, &headers, &id, "move-o6").await
        };
        assert_eq!(finished["transition"]["state"], "installed", "{finished}");
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            TARGET_WORKSPACE_ID
        );
    }

    /// X2: advance and cancel race on two requests; exactly one result commits
    /// and the binding matches it.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn x2_racing_install_and_cancel_commit_exactly_one_result() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        confirm(&api, &headers, &id, &generation, "move-x2").await;
        let body = json!({"clientId":"web","generation":generation});
        let base = format!("/api/sessions/{id}/environment-transitions/move-x2");
        let (advance_path, cancel_path) = (format!("{base}/advance"), format!("{base}/cancel"));
        let (a, b) = tokio::join!(
            api.send("POST", &advance_path, &headers, Some(body.clone())),
            api.send("POST", &cancel_path, &headers, Some(body.clone()))
        );
        assert!(a.status < 500 && b.status < 500, "{} {}", a.body, b.body);
        // Let either side finish, then read the single committed outcome.
        let _ = api
            .send("POST", &format!("{base}/advance"), &headers, Some(body))
            .await;
        let finished = receipt(&api, &headers, &id, "move-x2").await;
        let state = finished["transition"]["state"].as_str().unwrap().to_owned();
        let execution = workspace(&api, &headers, &id).await;
        match state.as_str() {
            "installed" => assert_eq!(execution["workspaceId"], TARGET_WORKSPACE_ID),
            "released" => {
                assert_eq!(execution["workspaceId"], WORKSPACE_ID);
                assert_eq!(execution["generation"], 1);
            }
            other => panic!("no single committed result: {other} {finished}"),
        }
    }

    /// X5: the binding commits, then the first runtime launch fails because the
    /// target vanished. Readiness reports it; the binding is not reverted.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn x5_a_failed_first_launch_keeps_the_committed_binding() {
        let Some(cluster) = Cluster::start_with(switching()).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let (id, generation) = conversation(&api, &headers).await;
        confirm(&api, &headers, &id, &generation, "move-x5").await;
        let installed = advance(&api, &headers, &id, "move-x5", &generation).await;
        assert_eq!(installed["transition"]["state"], "installed", "{installed}");
        assert_eq!(
            installed["progress"]["installation"]["runtimeReady"],
            "not_started"
        );
        assert_eq!(
            installed["progress"]["installation"]["bindingCommitted"],
            true
        );
        let root = cluster.dir.path().canonicalize().unwrap();
        std::fs::rename(root.join("workspace-target"), root.join("target-gone")).unwrap();
        let binding =
            get(&api, &headers, &format!("/api/sessions/{id}/environment")).await["binding"]
                .clone();
        let prompt = api
            .send(
                "POST",
                &format!("/api/sessions/{id}/commands"),
                &headers,
                Some(json!({"commandId":"after-x5","clientId":"web","generation":generation,"expectedBinding":binding,
                    "payload":{"type":"prompt","message":"after"}})),
            )
            .await;
        assert!(prompt.status >= 400, "{} {}", prompt.status, prompt.body);
        let refreshed = advance(&api, &headers, &id, "move-x5", &generation).await;
        assert_eq!(
            refreshed["progress"]["installation"]["runtimeReady"], "failed",
            "{refreshed}"
        );
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            TARGET_WORKSPACE_ID
        );
    }

    /// C6a-2 (C1 O5, C3 X3): a grant revoked while a confirmed switch waits makes
    /// the reviewed plan stale. No step installs it, cancelling returns to the
    /// source without the grant, and widening waits for the transition.
    #[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
    #[tokio::test(flavor = "multi_thread")]
    async fn o5_x3_a_grant_revoked_between_phases_is_never_installed_or_restored() {
        let mut options = switching();
        options.node_env = vec![("PIRC_GRANT_ROOTS", r#"["{run_dir}/grants"]"#.to_owned())];
        let Some(cluster) = Cluster::start_with(options).await else {
            return;
        };
        let headers = browser_headers();
        let api = cluster.api();
        let shared = cluster.dir.path().join("grants/shared");
        let other = cluster.dir.path().join("grants/other");
        for path in [&shared, &other] {
            std::fs::create_dir_all(path).unwrap();
        }
        let (id, generation) = conversation(&api, &headers).await;
        let listed = get(&api, &headers, &format!("/api/sessions/{id}/grants")).await;
        assert_eq!(listed["grantsEnabled"], true, "{listed}");
        let granted = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/grants"),
            json!({"clientId":"web","generation":generation,"path":shared,"access":"write"}),
        )
        .await;
        let grant = granted["grant"]["grantId"].as_str().unwrap().to_owned();
        assert_eq!(
            granted["effectiveAccess"]["grants"][0]["effective"],
            "write"
        );

        let accepted = confirm(&api, &headers, &id, &generation, "move-grant").await;
        assert_eq!(accepted["transition"]["state"], "node_fenced", "{accepted}");
        // Widening waits for the transition; narrowing never does.
        let widen = api
            .send(
                "POST",
                &format!("/api/sessions/{id}/grants"),
                &headers,
                Some(
                    json!({"clientId":"web","generation":generation,"path":other,"access":"write"}),
                ),
            )
            .await;
        assert_eq!(
            (widen.status, widen.body["error"]["code"].clone()),
            (409, json!("environment_transition_pending")),
            "{}",
            widen.body
        );
        let revoked = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/grants/{grant}/revoke"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(revoked["grant"]["revoked"], true, "{revoked}");
        let stale = api
            .send(
                "POST",
                &format!("/api/sessions/{id}/environment-transitions/move-grant/advance"),
                &headers,
                Some(json!({"clientId":"web","generation":generation})),
            )
            .await;
        assert_eq!(
            (stale.status, stale.body["error"]["code"].clone()),
            (409, json!("stale_transition_target")),
            "{}",
            stale.body
        );
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            WORKSPACE_ID
        );
        let released = ok(
            &api,
            &headers,
            "POST",
            &format!("/api/sessions/{id}/environment-transitions/move-grant/cancel"),
            json!({"clientId":"web","generation":generation}),
        )
        .await;
        assert_eq!(released["transition"]["state"], "released", "{released}");
        let after = get(&api, &headers, &format!("/api/sessions/{id}/grants")).await;
        assert_eq!(after["effectiveAccess"]["grants"], json!([]), "{after}");
        assert_eq!(
            workspace(&api, &headers, &id).await["workspaceId"],
            WORKSPACE_ID
        );
    }
}
