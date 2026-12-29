use super::*;
use crate::services::Services;
use pirc_agent::session_store::SessionStore;
use pirc_config::{Env, NodeConfig};
use pirc_protocol::{AssistantMessage, NodeRole, UserContent};
pub(crate) struct Fixture {
    _dir: tempfile::TempDir,
    pub(crate) node: Node,
    pub(crate) current: String,
    pub(crate) mode: pirc_protocol::Mode,
    pub(crate) scope: Scope,
    pub(crate) dir: PathBuf,
    /// What the Gateway names as the caller's notes of deleted conversations.
    own: HashSet<String>,
}
impl Fixture {
    pub(crate) async fn new() -> Self {
        Self::with_env(&[]).await
    }
    /// With more node environment variables (`extra`).
    pub(crate) async fn with_env(extra: &[(&str, &str)]) -> Self {
        Self::build(extra, None).await
    }
    /// With `sandbox` in place of the configured backend.
    pub(crate) async fn with_sandbox(sandbox: std::sync::Arc<dyn crate::sandbox::Sandbox>) -> Self {
        Self::build(&[], Some(sandbox)).await
    }
    /// With `sandbox` and extra node environment variables.
    pub(crate) async fn with_env_and_sandbox(
        extra: &[(&str, &str)],
        sandbox: std::sync::Arc<dyn crate::sandbox::Sandbox>,
    ) -> Self {
        Self::build(extra, Some(sandbox)).await
    }
    async fn build(
        extra: &[(&str, &str)],
        sandbox: Option<std::sync::Arc<dyn crate::sandbox::Sandbox>>,
    ) -> Self {
        let temp = tempfile::Builder::new()
            .prefix("pirc-w-")
            .tempdir_in("/tmp")
            .unwrap();
        let root = temp.path().canonicalize().unwrap();
        for d in ["repo", "state", "config", "home"] {
            std::fs::create_dir(root.join(d)).unwrap();
        }
        let mut vars: Vec<(String, String)> = vec![
            ("PATH".into(), std::env::var("PATH").unwrap_or_default()),
            ("PIRC_NODE_ID".into(), "memory-test".into()),
            (
                "PIRC_NODE_TOKEN".into(),
                "0123456789abcdef0123456789abcdef".into(),
            ),
            ("PIRC_DAEMON_URL".into(), "ws://127.0.0.1:8787".into()),
            (
                "PIRC_STATE_DIR".into(),
                root.join("state").to_string_lossy().into_owned(),
            ),
            (
                "PIRC_CONFIG_DIR".into(),
                root.join("config").to_string_lossy().into_owned(),
            ),
            (
                "HOME".into(),
                root.join("home").to_string_lossy().into_owned(),
            ),
            ("PIRC_BROWSER".into(), "false".into()),
            ("PIRC_ALLOWED_USERS".into(), "alice".into()),
            (
                "PIRC_SANDBOX_SRT".into(),
                "/missing-memory-test-sandbox".into(),
            ),
            (
                "PIRC_WORKSPACES".into(),
                json!([{"id":"repo","path":root.join("repo")}]).to_string(),
            ),
        ];
        vars.extend(
            extra
                .iter()
                .map(|(k, v)| ((*k).to_owned(), (*v).to_owned())),
        );
        let env = Env::new(vars.iter().map(|(k, v)| (k.as_str(), v.as_str())), &root);
        let config = NodeConfig::load(&env, NodeRole::Node).unwrap();
        let node = match sandbox {
            Some(sandbox) => Services::start_with_sandbox(config, env, sandbox).await,
            None => Services::start(config, env).await,
        }
        .unwrap();
        let mode = pirc_protocol::mode::default_work();
        node.modes.write().unwrap().insert(
            pirc_protocol::mode::ModeId::new("directory").unwrap(),
            mode.clone(),
        );
        let dir = root.join("source");
        std::fs::create_dir(&dir).unwrap();
        SessionStore::open(dir.clone(), root.join("repo").to_str().unwrap()).unwrap();
        let row = node
            .db
            .lock()
            .create_session("repo", dir.to_str().unwrap(), "alice")
            .unwrap();
        let scope = scope(&node, &row.id, &mode, 0, true).unwrap();
        Self {
            _dir: temp,
            node,
            current: row.id,
            mode,
            scope,
            own: HashSet::new(),
            dir,
        }
    }
    fn view(&self) -> View {
        let mut view = View::new(&self.node, &self.scope, true).unwrap();
        view.own.clone_from(&self.own);
        view
    }
    fn context(&self) -> Value {
        execute(
            &self.view(),
            "workspace.context",
            &json!({"includeBoundaries":true}),
        )
        .unwrap()
    }
    fn mutate(&self, op: &str, extra: Value) -> ApiResult<Value> {
        let context = self.context();
        let mut args = json!({"jobId":format!("job_{}",crate::util::uuid()),"epoch":context["control"]["epoch"],"generation":context["control"]["generation"],"revision":context["control"]["revision"].as_u64().unwrap_or(0),"boundaries":context["boundaries"],"writersStopped":true});
        args.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        execute(&self.view(), op, &args)
    }
    fn turn(&self, text: &str) {
        let mut store = SessionStore::open(self.dir.clone(), "/").unwrap();
        store
            .append(EntryData::Message(Message::User {
                content: UserContent::Text(text.into()),
                timestamp: 1,
            }))
            .unwrap();
        let a:AssistantMessage=serde_json::from_value(json!({"role":"assistant","content":[{"type":"text","text":"Verified"}],"api":"openai-completions","provider":"fake","model":"m","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":"stop","timestamp":1})).unwrap();
        store
            .append(EntryData::Message(Message::Assistant(a)))
            .unwrap();
    }
    fn commit(&self, empty: bool) -> Value {
        let job = execute(&self.view(), "workspace.next", &json!({})).unwrap();
        assert!(!job.is_null());
        let source = &job["sources"][0];
        let mut args = job.as_object().unwrap().clone();
        args.remove("control");
        args.remove("sources");
        for k in ["epoch", "generation", "revision"] {
            args.insert(k.into(), job["control"][k].clone());
        }
        args.insert("items".into(),if empty{json!([])}else{json!([{"content":"Use SQLite for repository state","sources":[{"sessionId":source["sessionId"],"entryId":source["entryId"]}]}])});
        let args = Value::Object(args);
        execute(&self.view(), "workspace.commit", &args).unwrap();
        args
    }
}
#[tokio::test]
async fn cold_cutover_empty_receipt_clear_and_ack_proof_do_not_claim_unprocessed_sources() {
    let f = Fixture::new().await;
    f.turn("Old backlog");
    assert!(f.context()["legacy"].as_bool().unwrap());
    assert_eq!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap_err()
            .code,
        "workspace_cold_cutover_required"
    );
    f.mutate("workspace.cold", json!({})).unwrap();
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    f.turn("New empty interaction");
    f.commit(true);
    assert!(f.context()["items"].as_array().unwrap().is_empty());
    assert_eq!(f.context()["control"]["receipts"][0]["outcome"], "empty");
    f.turn("We use SQLite");
    f.commit(false);
    let c = f.context();
    assert_eq!(c["items"].as_array().unwrap().len(), 1);
    let args = json!({"jobId":"clear_ack","epoch":c["control"]["epoch"],"generation":c["control"]["generation"],"revision":c["control"]["revision"],"boundaries":c["boundaries"]});
    execute(&f.view(), "workspace.clear", &args).unwrap();
    let proof = execute(
        &f.view(),
        "workspace.context",
        &json!({"pendingJobs":[args]}),
    )
    .unwrap();
    assert_eq!(proof["jobs"][0]["proof"]["status"], "committed");
    assert!(proof["items"].as_array().unwrap().is_empty());
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    f.node.close().await;
}
#[tokio::test]
async fn source_permission_and_deletion_changes_invalidate_captured_views() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("Source");
    let mut view = f.view();
    execute(&view, "workspace.next", &json!({})).unwrap();
    f.node
        .db
        .lock()
        .execute(
            "UPDATE sessions SET owner_user='bob' WHERE id=?",
            [&f.current],
        )
        .unwrap();
    assert_eq!(view.revalidate(true).unwrap_err().code, "forbidden");
    assert!(scope(&f.node, &f.current, &f.mode, 1, true).is_err());
    let mut chat = f.mode.clone();
    chat.workspace_memory = false;
    assert!(scope(&f.node, &f.current, &chat, 0, true).is_err());
    f.node.close().await;
}
#[tokio::test]
async fn view_pages_survive_empty_receipts_but_not_inventory_changes() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("Original");
    f.commit(false);
    let v = execute(&f.view(), "workspace.context", &json!({"view":true})).unwrap();
    let fingerprint =
        pirc_agent::journal::digest(serde_json::to_string(&v["items"]).unwrap().as_bytes());
    f.turn("Nothing durable");
    f.commit(true);
    let next = execute(
        &f.view(),
        "workspace.context",
        &json!({"view":true,"cursor":{"fingerprint":fingerprint,"offset":0}}),
    )
    .unwrap();
    assert_eq!(next["items"], v["items"]);
    let id = next["items"][0]["id"].clone();
    f.mutate("workspace.forget", json!({"id":id})).unwrap();
    assert_eq!(
        execute(
            &f.view(),
            "workspace.context",
            &json!({"view":true,"cursor":{"fingerprint":fingerprint,"offset":0}})
        )
        .unwrap_err()
        .code,
        "workspace_view_changed"
    );
    f.node.close().await;
}
#[test]
fn restored_or_equal_length_ledgers_cannot_cross_an_acknowledged_hash() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("ledger");
    let raw = b"{\"type\":\"cleared\",\"at\":1}\n";
    std::fs::write(&path, raw).unwrap();
    let state = journal::parse(raw).unwrap();
    let remote =
        json!({"version":2,"watermark":raw.len(),"digest":pirc_agent::journal::digest(raw)});
    assert!(mirror_check(&state, &remote, &path).is_ok());
    let replacement = b"{\"type\":\"cleared\",\"at\":2}\n";
    std::fs::write(&path, replacement).unwrap();
    assert_eq!(
        mirror_check(&journal::parse(replacement).unwrap(), &remote, &path)
            .unwrap_err()
            .code,
        "mirror_rollback"
    );
    assert_eq!(
        mirror_check(&journal::parse(&[]).unwrap(), &remote, &path)
            .unwrap_err()
            .code,
        "mirror_rollback"
    );
}

#[tokio::test]
async fn cold_marker_blocks_restored_legacy_before_any_mirror_ack() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    let path = ledger(&f.node, &f.scope);
    assert!(path.with_extension("lock").is_dir());
    std::fs::write(&path, b"{\"type\":\"cleared\",\"at\":1}\n").unwrap();
    assert_eq!(
        execute(&f.view(), "workspace.context", &json!({}))
            .unwrap_err()
            .code,
        "workspace_versioned_ledger_missing"
    );
    let c = execute(
        &f.view(),
        "workspace.context",
        &json!({"preparingCutover":true}),
    )
    .unwrap();
    assert!(c["items"].as_array().unwrap().is_empty());
    let args = json!({"jobId":"retry_cold","writersStopped":true});
    execute(&f.view(), "workspace.cold", &args).unwrap();
    assert!(!f.context()["legacy"].as_bool().unwrap());
    f.node.close().await;
}

#[tokio::test]
async fn another_session_reads_committed_work_and_clear_rejects_invented_cutoffs() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("Use SQLite for repository state");
    f.commit(false);
    let second = f._dir.path().join("second");
    std::fs::create_dir(&second).unwrap();
    SessionStore::open(second.clone(), "/").unwrap();
    let row = f
        .node
        .db
        .lock()
        .create_session("repo", second.to_str().unwrap(), "alice")
        .unwrap();
    f.scope = scope(&f.node, &row.id, &f.mode, 0, true).unwrap();
    assert_eq!(f.context()["items"].as_array().unwrap().len(), 1);
    // B processes A's next raw interaction without starting A's runner.
    assert!(f.node.runners.get(&f.current).is_none());
    f.turn("A complete later interaction from the original session");
    f.commit(true);
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    assert_eq!(
        f.mutate("workspace.clear", json!({"boundaries":[]}))
            .unwrap_err()
            .code,
        "workspace_source_changed"
    );
    let mut invalid = f.context()["boundaries"].clone();
    invalid[0]["afterEntryId"] = json!("not-an-original-source");
    assert_eq!(
        f.mutate("workspace.clear", json!({"boundaries":invalid}))
            .unwrap_err()
            .code,
        "workspace_source_changed"
    );
    assert_eq!(f.context()["items"].as_array().unwrap().len(), 1);
    let mut ack_view = f.view();
    public_control(&ack_view, &ack_view.state).unwrap();
    f.node
        .db
        .lock()
        .execute(
            "UPDATE sessions SET owner_user='bob' WHERE id=?",
            [&f.current],
        )
        .unwrap();
    assert!(ack_view.revalidate(true).is_err());
    assert!(f.context()["items"].as_array().unwrap().is_empty());
    f.node.close().await;
}

#[tokio::test]
async fn forgotten_interaction_stays_suppressed_after_assistant_continuation_and_catchup() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("Use SQLite for repository state");
    f.commit(false);
    let id = f.context()["items"][0]["id"].clone();
    f.mutate("workspace.forget", json!({"id":id})).unwrap();
    let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
    let continued = store.branch().last().unwrap().data.clone();
    assert!(matches!(
        continued,
        EntryData::Message(Message::Assistant(_))
    ));
    store.append(continued).unwrap();
    drop(store);
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    f.mutate("workspace.clear", json!({})).unwrap();
    assert!(
        execute(&f.view(), "workspace.next", &json!({"catchup":true}))
            .unwrap()
            .is_null()
    );
    assert!(f.context()["items"].as_array().unwrap().is_empty());
    f.node.close().await;
}

#[tokio::test]
async fn deleting_source_is_excluded_and_invalidates_another_callers_captured_job() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("Never extract deleted evidence");
    let caller_dir = f.dir.parent().unwrap().join("caller_b");
    SessionStore::open(caller_dir.clone(), "/").unwrap();
    let caller = f
        .node
        .db
        .lock()
        .create_session("repo", caller_dir.to_str().unwrap(), "alice")
        .unwrap();
    let caller_scope = scope(&f.node, &caller.id, &f.mode, 0, true).unwrap();
    let mut captured = View::new(&f.node, &caller_scope, true).unwrap();
    let job = execute(&captured, "workspace.next", &json!({})).unwrap();
    assert!(!job.is_null());
    let revision = captured.state.control.as_ref().unwrap().revision;
    f.node
        .db
        .lock()
        .begin_session_deletion(&f.current, "alice")
        .unwrap();
    assert!(f.dir.join(session_store::SESSION_FILE).exists());
    assert!(captured.revalidate(true).is_err());
    let fresh = View::new(&f.node, &caller_scope, true).unwrap();
    assert!(
        execute(&fresh, "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    let mut args = job.as_object().unwrap().clone();
    for key in ["epoch", "generation", "revision"] {
        args.insert(key.into(), job["control"][key].clone());
    }
    args.insert("items".into(), json!([]));
    args.insert("retire".into(), json!([]));
    assert!(execute(&captured, "workspace.commit", &Value::Object(args)).is_err());
    assert_eq!(
        snapshot(&f.node, &caller_scope)
            .unwrap()
            .control
            .unwrap()
            .revision,
        revision
    );
    f.node.close().await;
}

/// `cargo test -p pirc-node` builds the executable alongside `deps/` for
/// integration tests. An isolated `--lib` run must build it first.
fn test_node() -> std::path::PathBuf {
    let exe = std::env::current_exe().unwrap();
    let node = exe.parent().unwrap().parent().unwrap().join("pirc-node");
    assert!(node.is_file(), "build pirc-node before running --lib alone");
    node
}

/// An actual agent speaks RPC to the actual host journal. Only transport delivery
/// is controlled here: the first successful durable ACK is never delivered.
#[tokio::test(flavor = "multi_thread")]
async fn committed_clear_and_forget_survive_lost_ack_resend_and_confirmation() {
    use pirc_conformance::{AgentOptions, AgentRun};
    use std::time::Duration;
    for action in ["clear", "forget"] {
        let options = AgentOptions {
            env: vec![("PIRC_GATEWAY".into(), "1".into())],
            config: json!({"features":{"workspaceMemory":{"passive":true}}}),
            ..Default::default()
        }
        .features("workspace-memory");
        let mut agent = AgentRun::start_with_node(options, test_node())
            .await
            .expect("cannot start an agent");
        let mut f = Fixture::new().await;
        f.mutate("workspace.cold", json!({})).unwrap();
        f.turn("Original repository knowledge");
        f.commit(false);
        let note = f.context()["items"][0]["id"].as_str().unwrap().to_owned();
        let caller = f
            .node
            .db
            .lock()
            .create_session("repo", agent.session_dir.to_str().unwrap(), "alice")
            .unwrap();
        f.scope = scope(&f.node, &caller.id, &f.mode, 0, true).unwrap();
        for op in [
            "workspace.open",
            "workspace.context",
            "workspace.clear",
            "workspace.forget",
        ] {
            agent
                .answers
                .lock()
                .unwrap()
                .gateway
                .insert(op.into(), json!({"hold":true}));
        }
        let command = format!(
            "/om:workspace {action}{}",
            if action == "forget" {
                format!(" {note}")
            } else {
                String::new()
            }
        );
        let op = format!("workspace.{action}");
        let first = host_command(&f, &mut agent, &command, Some((&op, true))).await;
        let original = first
            .iter()
            .find(|e| e["type"] == "gateway_request" && e["op"] == op)
            .unwrap()["args"]
            .clone();
        assert!(first.iter().any(|e| {
            e["method"] == "notify"
                && e["message"]
                    .as_str()
                    .is_some_and(|s| s.contains("outcome may be unknown"))
        }));
        let pending = agent.call(json!({"type":"get_panel_state"})).await;
        assert_eq!(pending["data"]["workspaceMemory"]["pendingMutations"], 1);
        let path = ledger(&f.node, &f.scope);
        let committed = std::fs::read(&path).unwrap();
        let revision = f.context()["control"]["revision"].clone();
        let cutoffs = f.context()["control"]["clearCutoffs"].clone();
        assert!(f.context()["items"].as_array().unwrap().is_empty());
        // Sources advance after the transaction: a retry must not recapture them.
        f.turn("A new interaction after the durable mutation");
        let retry = host_command(&f, &mut agent, &command, Some((&op, false))).await;
        let resent = retry
            .iter()
            .find(|e| e["type"] == "gateway_request" && e["op"] == op)
            .unwrap()["args"]
            .clone();
        assert_eq!(resent, original);
        assert_eq!(std::fs::read(&path).unwrap(), committed);
        assert_eq!(f.context()["control"]["revision"], revision);
        assert_eq!(f.context()["control"]["clearCutoffs"], cutoffs);
        // Losing authority while an ACK is unknown must not expose notes or confirm a job.
        f.node
            .db
            .lock()
            .execute(
                "UPDATE sessions SET owner_user='bob' WHERE id=?",
                [&caller.id],
            )
            .unwrap();
        let denied = host_command(&f, &mut agent, "/om:workspace view", None).await;
        assert!(denied.iter().any(|e| {
            e["method"] == "notify"
                && e["message"]
                    .as_str()
                    .is_some_and(|s| s.contains("authority changed"))
        }));
        assert_eq!(
            agent.call(json!({"type":"get_panel_state"})).await["data"]["workspaceMemory"]["pendingMutations"],
            1
        );
        assert_eq!(std::fs::read(&path).unwrap(), committed);
        f.node
            .db
            .lock()
            .execute(
                "UPDATE sessions SET owner_user='alice' WHERE id=?",
                [&caller.id],
            )
            .unwrap();
        let confirmation = host_command(&f, &mut agent, "/om:workspace view", None).await;
        let query = confirmation
            .iter()
            .find(|e| e["type"] == "gateway_request" && e["op"] == "workspace.context")
            .unwrap();
        assert_eq!(
            query["args"]["pendingJobs"][0],
            json!({"jobId":original["jobId"],"epoch":original["epoch"],"generation":original["generation"],"revision":original["revision"]})
        );
        let proof = execute(&f.view(), "workspace.context", &query["args"]).unwrap();
        assert_eq!(proof["jobs"][0]["proof"]["status"], "committed");
        let pending = agent.call(json!({"type":"get_panel_state"})).await;
        assert_eq!(pending["data"]["workspaceMemory"]["pendingMutations"], 0);
        assert_eq!(std::fs::read(&path).unwrap(), committed);
        // Confirmed retries are still idempotent at the host, even after reopening.
        open_writer(&f.node, &f.scope, &json!({}), true).unwrap();
        execute(&f.view(), &op, &original).unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), committed);
        agent.finish().await;
        f.node.close().await;
    }

    async fn host_command(
        f: &Fixture,
        agent: &mut AgentRun,
        text: &str,
        lost: Option<(&str, bool)>,
    ) -> Vec<Value> {
        agent.command(json!({"type":"prompt","message":text})).await;
        let mut events = Vec::new();
        loop {
            let e = agent.next().await.expect("agent exited");
            if e["type"] == "gateway_request" {
                let op = e["op"].as_str().unwrap();
                let result = host_result(f, &e);
                let result = match result {
                    Ok(result) => result,
                    Err(error) => {
                        agent.send(json!({"type":"gateway_response","id":e["id"],"ok":false,"error":{"code":error.code,"message":error.message,"status":error.status}})).await;
                        events.push(e);
                        continue;
                    }
                };
                if lost.is_some_and(|(target, _)| target == op) {
                    assert_eq!(result["committed"], true);
                    if lost.unwrap().1 {
                        // Let the real production 20s timeout run. No ACK/error is sent.
                        tokio::time::sleep(Duration::from_secs(21)).await;
                    } else {
                        // A repeated durable result is again lost with a transport failure.
                        agent.send(json!({"type":"gateway_response","id":e["id"],"ok":false,"error":{"code":"transport_closed","message":"ACK delivery failed after durable commit","status":503}})).await;
                    }
                } else {
                    agent.send(json!({"type":"gateway_response","id":e["id"],"ok":true,"result":result})).await;
                }
            }
            let done = e["type"] == "extension_ui_request" && e["method"] == "notify";
            events.push(e);
            if done {
                return events;
            }
        }
    }
}

fn host_result(f: &Fixture, event: &Value) -> ApiResult<Value> {
    let op = event["op"].as_str().unwrap();
    let args = &event["args"];
    let current = scope(&f.node, &f.scope.caller, &f.mode, 0, true)?;
    if current != f.scope {
        return Err(ApiError::forbidden("Memory authority changed"));
    }
    if matches!(
        op,
        "workspace.open" | "workspace.clear" | "workspace.forget"
    ) {
        open_writer(&f.node, &f.scope, args, op == "workspace.open")?;
    }
    let mut view = f.view();
    let result = execute(&view, op, args)?;
    view.revalidate(true)?;
    Ok(result)
}
async fn host_answer(
    agent: &mut pirc_conformance::AgentRun,
    event: &Value,
    result: ApiResult<Value>,
) {
    match result {
        Ok(value)=>agent.send(json!({"type":"gateway_response","id":event["id"],"ok":true,"result":value})).await,
        Err(error)=>agent.send(json!({"type":"gateway_response","id":event["id"],"ok":false,"error":{"code":error.code,"message":error.message,"status":error.status}})).await,
    }
}
/// Hold a real request before its host transaction, reject a simultaneous resend,
/// then prove that rejection of a retry cannot settle the original unknown job.
#[tokio::test(flavor = "multi_thread")]
async fn parallel_resend_and_reversible_retry_rejection_preserve_unknown_original() {
    use pirc_conformance::{AgentOptions, AgentRun};
    for action in ["clear", "forget"] {
        let options = AgentOptions {
            env: vec![("PIRC_GATEWAY".into(), "1".into())],
            config: json!({"features":{"workspaceMemory":{"passive":true}}}),
            ..Default::default()
        }
        .features("workspace-memory");
        let mut agent = AgentRun::start_with_node(options, test_node())
            .await
            .expect("cannot start an agent");
        let mut f = Fixture::new().await;
        f.mutate("workspace.cold", json!({})).unwrap();
        f.turn("Original knowledge");
        f.commit(false);
        let note = f.context()["items"][0]["id"].as_str().unwrap().to_owned();
        let caller = f
            .node
            .db
            .lock()
            .create_session("repo", agent.session_dir.to_str().unwrap(), "alice")
            .unwrap();
        f.scope = scope(&f.node, &caller.id, &f.mode, 0, true).unwrap();
        for op in [
            "workspace.open",
            "workspace.context",
            "workspace.clear",
            "workspace.forget",
        ] {
            agent
                .answers
                .lock()
                .unwrap()
                .gateway
                .insert(op.into(), json!({"hold":true}));
        }
        let text = format!(
            "/om:workspace {action}{}",
            if action == "forget" {
                format!(" {note}")
            } else {
                String::new()
            }
        );
        let op = format!("workspace.{action}");
        let path = ledger(&f.node, &f.scope);
        let before = std::fs::read(&path).unwrap();
        agent.command(json!({"type":"prompt","message":text})).await;
        let held = loop {
            let event = agent.next().await.unwrap();
            if event["type"] != "gateway_request" {
                continue;
            }
            if event["op"] == op {
                break event;
            }
            host_answer(&mut agent, &event, host_result(&f, &event)).await;
        };
        agent.command(json!({"type":"prompt","message":text})).await;
        loop {
            let event = agent.next().await.unwrap();
            if event["type"] == "gateway_request" {
                assert_ne!(event["op"], op, "overlapping resend reached host");
                host_answer(&mut agent, &event, host_result(&f, &event)).await;
            }
            if event["method"] == "notify" {
                assert!(
                    event["message"]
                        .as_str()
                        .unwrap()
                        .contains("already running"),
                    "{event}"
                );
                break;
            }
        }
        assert_eq!(std::fs::read(&path).unwrap(), before);
        assert_eq!(
            agent.call(json!({"type":"get_panel_state"})).await["data"]["workspaceMemory"]["pendingMutations"],
            1
        );
        // The original production RPC expires without reaching the host transaction.
        tokio::time::sleep(std::time::Duration::from_secs(21)).await;
        let timeout = agent.until(|e| e["method"] == "notify").await;
        assert!(
            timeout.last().unwrap()["message"]
                .as_str()
                .unwrap()
                .contains("outcome may be unknown")
        );
        let extra = if action == "clear" {
            let dir = f._dir.path().join("temporary-source");
            std::fs::create_dir(&dir).unwrap();
            SessionStore::open(dir.clone(), f._dir.path().join("repo").to_str().unwrap()).unwrap();
            Some(
                f.node
                    .db
                    .lock()
                    .create_session("repo", dir.to_str().unwrap(), "alice")
                    .unwrap(),
            )
        } else {
            None
        };
        // Retry has the original immutable identity, but this attempt cannot commit.
        agent.command(json!({"type":"prompt","message":text})).await;
        loop {
            let event = agent.next().await.unwrap();
            if event["type"] == "gateway_request" {
                if event["op"] == op {
                    assert_eq!(event["args"], held["args"]);
                    let rejected = if action == "clear" {
                        host_result(&f, &event)
                    } else {
                        Err(ApiError::forbidden("Authority temporarily unavailable"))
                    };
                    if action == "clear" {
                        assert_eq!(
                            rejected.as_ref().unwrap_err().code,
                            "workspace_source_changed"
                        );
                    }
                    host_answer(&mut agent, &event, rejected).await;
                } else {
                    host_answer(&mut agent, &event, host_result(&f, &event)).await;
                }
            }
            if event["method"] == "notify" {
                break;
            }
        }
        assert_eq!(std::fs::read(&path).unwrap(), before);
        assert_eq!(
            agent.call(json!({"type":"get_panel_state"})).await["data"]["workspaceMemory"]["pendingMutations"],
            1
        );
        // Same CAS and no durable job is still pending, never evidence of failure.
        agent
            .command(json!({"type":"prompt","message":"/om:workspace view"}))
            .await;
        loop {
            let event = agent.next().await.unwrap();
            if event["type"] == "gateway_request" {
                let result = host_result(&f, &event);
                if event["op"] == "workspace.context" {
                    assert_eq!(
                        result.as_ref().unwrap()["jobs"][0]["proof"]["status"],
                        "pending"
                    );
                }
                host_answer(&mut agent, &event, result).await;
            }
            if event["method"] == "notify" {
                assert!(event["message"].as_str().unwrap().contains("still unknown"));
                break;
            }
        }
        if let Some(row) = extra {
            f.node
                .db
                .lock()
                .execute("DELETE FROM sessions WHERE id=?", [row.id])
                .unwrap();
        }
        // Restore the original source set, then the timed-out original actually commits late.
        let committed = host_result(&f, &held).unwrap();
        assert_eq!(committed["committed"], true);
        // A delayed response for the expired request is ignored; only a new proof settles it.
        host_answer(&mut agent, &held, Ok(committed)).await;
        assert_eq!(
            agent.call(json!({"type":"get_panel_state"})).await["data"]["workspaceMemory"]["pendingMutations"],
            1
        );
        let bytes = std::fs::read(&path).unwrap();
        agent
            .command(json!({"type":"prompt","message":"/om:workspace view"}))
            .await;
        loop {
            let event = agent.next().await.unwrap();
            if event["type"] == "gateway_request" {
                let result = host_result(&f, &event);
                if event["op"] == "workspace.context" {
                    assert_eq!(
                        result.as_ref().unwrap()["jobs"][0]["proof"]["status"],
                        "committed"
                    );
                }
                host_answer(&mut agent, &event, result).await;
            }
            if event["method"] == "notify" {
                assert_eq!(event["message"], "[]");
                break;
            }
        }
        assert_eq!(
            agent.call(json!({"type":"get_panel_state"})).await["data"]["workspaceMemory"]["pendingMutations"],
            0
        );
        host_result(&f, &held).unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        agent.finish().await;
        f.node.close().await;
    }
}

async fn memory_request(
    f: &Fixture,
    agent: &mut pirc_conformance::AgentRun,
    target: &str,
) -> Value {
    loop {
        let event = agent.next().await.expect("agent exited before request");
        if event["type"] == "gateway_request" {
            if event["op"] == target {
                return event;
            }
            host_answer(agent, &event, host_result(f, &event)).await;
        }
        assert_ne!(
            event["method"], "notify",
            "unexpected notice before {target}: {event}"
        );
    }
}
async fn memory_notice(f: &Fixture, agent: &mut pirc_conformance::AgentRun) -> String {
    loop {
        let event = agent.next().await.expect("agent exited before notice");
        if event["type"] == "gateway_request" {
            host_answer(agent, &event, host_result(f, &event)).await;
        }
        if event["method"] == "notify" {
            return event["message"].as_str().unwrap().into();
        }
    }
}
#[tokio::test(flavor = "multi_thread")]
async fn late_views_after_clear_forget_and_newer_unknown_ack_proofs_never_show_old_notes() {
    use pirc_conformance::{AgentOptions, AgentRun};
    for action in ["clear", "forget"] {
        for late_commit in [false, true] {
            let options = AgentOptions {
                env: vec![("PIRC_GATEWAY".into(), "1".into())],
                config: json!({"features":{"workspaceMemory":{"passive":true}}}),
                ..Default::default()
            }
            .features("workspace-memory");
            let mut agent = AgentRun::start_with_node(options, test_node())
                .await
                .expect("cannot start an agent");
            let mut f = Fixture::new().await;
            f.mutate("workspace.cold", json!({})).unwrap();
            f.turn("Original fact");
            f.commit(false);
            let note = f.context()["items"][0]["id"].as_str().unwrap().to_owned();
            let caller = f
                .node
                .db
                .lock()
                .create_session("repo", agent.session_dir.to_str().unwrap(), "alice")
                .unwrap();
            f.scope = scope(&f.node, &caller.id, &f.mode, 0, true).unwrap();
            for op in [
                "workspace.open",
                "workspace.context",
                "workspace.clear",
                "workspace.forget",
            ] {
                agent
                    .answers
                    .lock()
                    .unwrap()
                    .gateway
                    .insert(op.into(), json!({"hold":true}));
            }
            let command = format!(
                "/om:workspace {action}{}",
                if action == "forget" {
                    format!(" {note}")
                } else {
                    String::new()
                }
            );
            let delayed = if late_commit {
                agent
                    .command(json!({"type":"prompt","message":command}))
                    .await;
                let request = memory_request(&f, &mut agent, &format!("workspace.{action}")).await;
                host_answer(
                    &mut agent,
                    &request,
                    Err(ApiError::new(503, "transport_closed", "ACK unavailable")),
                )
                .await;
                assert!(memory_notice(&f, &mut agent).await.contains("original job"));
                Some(request)
            } else {
                None
            };
            agent
                .command(json!({"type":"prompt","message":"/om:workspace view"}))
                .await;
            let held = memory_request(&f, &mut agent, "workspace.context").await;
            let old = host_result(&f, &held).unwrap();
            assert!(!old["items"].as_array().unwrap().is_empty());
            if let Some(request) = delayed {
                assert_eq!(old["jobs"][0]["proof"]["status"], "pending");
                assert_eq!(host_result(&f, &request).unwrap()["committed"], true);
                // No client RPC finishes now: a newer proof is the only local invalidation.
                agent
                    .command(json!({"type":"prompt","message":"/om:workspace view"}))
                    .await;
                assert_eq!(memory_notice(&f, &mut agent).await, "[]");
            } else {
                agent
                    .command(json!({"type":"prompt","message":command}))
                    .await;
                assert!(
                    memory_notice(&f, &mut agent)
                        .await
                        .contains("transaction committed")
                );
            }
            let after = std::fs::read(ledger(&f.node, &f.scope)).unwrap();
            host_answer(&mut agent, &held, Ok(old)).await;
            let notice = memory_notice(&f, &mut agent).await;
            assert!(notice.contains("changed while reading"), "{notice}");
            assert!(!notice.contains("Use SQLite"));
            assert_eq!(
                agent.call(json!({"type":"get_panel_state"})).await["data"]["workspaceMemory"]["pendingMutations"],
                0
            );
            agent
                .command(json!({"type":"prompt","message":"/om:workspace view"}))
                .await;
            assert_eq!(memory_notice(&f, &mut agent).await, "[]");
            assert_eq!(std::fs::read(ledger(&f.node, &f.scope)).unwrap(), after);
            agent.finish().await;
            f.node.close().await;
        }
    }
}
#[tokio::test(flavor = "multi_thread")]
async fn a_real_late_ptc_hook_keeps_its_execution_across_reused_parent_ids_and_restart() {
    use pirc_agent::{handoff, session_store::SessionEntry};
    use pirc_conformance::{AgentOptions, AgentRun, ModelReply};
    let options = AgentOptions {
        config: json!({"hooks":{"beforeTool":[{"matcher":"read","timeoutMs":20000,"command":"if [ ! -f first-started ]; then touch first-started; while [ ! -f release-old ]; do sleep 0.05; done; else touch second-started; while [ ! -f release-new ]; do sleep 0.05; done; fi"}]}}),
        files: vec![("a.txt".into(), "evidence".into())],
        ..Default::default()
    };
    let mut agent = AgentRun::start_with_node(options, test_node())
        .await
        .expect("cannot start an agent");
    let tools = |timeout: f64| {
        ModelReply::Tools(vec![(
            "same".into(),
            "ptc".into(),
            json!({"code":"return await tools.read({path:'a.txt'});","timeout":timeout}),
        )])
    };
    agent.push([tools(0.5), ModelReply::Text("First script ended".into())]);
    agent
        .call(json!({"type":"prompt","message":"first interaction"}))
        .await;
    let first_events = agent.settle().await;
    assert!(agent.workspace.join("first-started").exists());
    let raw = agent.session_entries();
    let outer = raw
        .iter()
        .find(|e| e["message"]["role"] == "toolResult" && e["message"]["toolCallId"] == "same")
        .unwrap();
    let execution = outer["message"]["details"]["executionId"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(first_events.iter().any(|e| {
        e["type"] == "tool_execution_end"
            && e["parentToolCallId"] == "same"
            && e["toolCallId"]
                .as_str()
                .is_some_and(|id| id.starts_with(&execution))
    }));
    // The time limit ends the script's waiting hook, so its read is recorded
    // as cancelled before the script's result.
    let cancelled = raw
        .iter()
        .find(|e| e["customType"] == "ptc.operation")
        .unwrap();
    assert_eq!(
        cancelled["data"]["content"][0]["text"],
        "Cancelled before it started"
    );
    assert_eq!(outer["parentId"], cancelled["id"]);
    agent.push([tools(15.0), ModelReply::Text("Second script ended".into())]);
    agent
        .call(json!({"type":"prompt","message":"second interaction"}))
        .await;
    agent
        .until(|e| {
            e["type"] == "tool_execution_start"
                && e["toolName"] == "read"
                && e["parentToolCallId"] == "same"
        })
        .await;
    std::fs::write(agent.workspace.join("release-new"), "").unwrap();
    agent.settle().await;
    // An operation that outlives its script's grace is recorded after later
    // calls. No tool here ignores a cancel, so move the first one to the end.
    let mut raw = agent.session_entries();
    let first = raw
        .iter()
        .position(|e| {
            e["data"]["toolCallId"]
                .as_str()
                .is_some_and(|id| id.starts_with(&execution))
        })
        .unwrap();
    let mut moved = raw.remove(first);
    assert_eq!(moved["customType"], "ptc.operation");
    assert!(!raw.iter().any(|entry| entry["id"] == moved["id"]));
    raw[first]["parentId"] = moved["parentId"].clone();
    moved["parentId"] = raw.last().unwrap()["id"].clone();
    raw.push(moved);
    std::fs::write(
        agent.session_dir.join("session.jsonl"),
        raw.iter().map(|e| format!("{e}\n")).collect::<String>(),
    )
    .unwrap();
    let late = raw
        .iter()
        .position(|e| {
            e["customType"] == "ptc.operation"
                && e["data"]["toolCallId"]
                    .as_str()
                    .is_some_and(|id| id.starts_with(&execution))
        })
        .unwrap();
    let calls: Vec<_> = raw
        .iter()
        .enumerate()
        .filter_map(|(i, e)| {
            (e["message"]["content"][0]["type"] == "toolCall"
                && e["message"]["content"][0]["id"] == "same")
                .then_some(i)
        })
        .collect();
    assert_eq!(calls.len(), 2);
    assert!(late > calls[1]);
    let branch: Vec<SessionEntry> = raw
        .into_iter()
        .map(|e| serde_json::from_value(e).unwrap())
        .collect();
    assert!(handoff::boundaries(&branch).is_ok());
    assert!(handoff::boundaries_before(&branch[..late], &branch[late..]).is_err());
    assert!(
        handoff::sources(&branch)
            .iter()
            .any(|s| s.entry_id == branch[late].id && s.role == "operation:read")
    );
    let Some(mut agent) = agent.restart(AgentOptions::default()).await else {
        panic!("agent failed to restart")
    };
    let reopened: Vec<SessionEntry> = agent
        .session_entries()
        .into_iter()
        .map(|e| serde_json::from_value(e).unwrap())
        .collect();
    assert!(handoff::boundaries(&reopened).is_ok());
    assert!(handoff::boundaries_before(&reopened[..late], &reopened[late..]).is_err());
    agent.push([ModelReply::Text("Resumed".into())]);
    agent
        .call(json!({"type":"prompt","message":"Continue after restart"}))
        .await;
    agent.settle().await;
    let requests = agent.take_requests();
    let messages = requests.last().unwrap()["messages"].as_array().unwrap();
    assert_eq!(
        messages
            .iter()
            .filter(|m| m["role"] == "toolResult" && m["toolCallId"] == "same")
            .count(),
        2
    );
    agent.finish().await;
}
#[tokio::test]
async fn work_extraction_keeps_late_ptc_evidence_in_a_complete_range_and_respects_clear() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
    let user = |text: &str| {
        EntryData::Message(Message::User {
            content: UserContent::Text(text.into()),
            timestamp: 1,
        })
    };
    let assistant = |content: Value, reason: &str| {
        EntryData::Message(serde_json::from_value(json!({"role":"assistant","content":content,"api":"x","provider":"x","model":"x","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":reason,"timestamp":1})).unwrap())
    };
    let first = store.append(user("first")).unwrap();
    store
        .append(assistant(
            json!([{"type":"toolCall","id":"same","name":"ptc","arguments":{}}]),
            "toolUse",
        ))
        .unwrap();
    store
        .append(EntryData::Message(Message::ToolResult {
            tool_call_id: "same".into(),
            tool_name: "ptc".into(),
            content: vec![],
            details: Some(json!({"executionId":"old"})),
            is_error: true,
            timestamp: 1,
        }))
        .unwrap();
    store
        .append(assistant(
            json!([{"type":"text","text":"first completed"}]),
            "stop",
        ))
        .unwrap();
    store.append(user("second")).unwrap();
    store.append(EntryData::Custom{custom_type:"ptc.operation".into(),data:json!({"parentToolCallId":"same","toolCallId":"old:op1","toolName":"read","content":[{"type":"text","text":"late evidence"}]})}).unwrap();
    let last = store
        .append(assistant(
            json!([{"type":"text","text":"second completed"}]),
            "stop",
        ))
        .unwrap();
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    assert_eq!(job["fromEntryId"], first.id);
    assert_eq!(job["throughEntryId"], last.id);
    assert!(
        job["sources"]
            .as_array()
            .unwrap()
            .iter()
            .any(|e| e["role"] == "operation:read")
    );
    f.commit(true);
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    f.mutate(
        "workspace.clear",
        json!({"boundaries":f.context()["boundaries"]}),
    )
    .unwrap();
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    f.node.close().await;
}

#[tokio::test]
async fn clear_and_forget_keep_new_admissions_while_fencing_late_revoked_operations() {
    for action in ["clear", "forget"] {
        let f = Fixture::new().await;
        f.mutate("workspace.cold", json!({})).unwrap();
        let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
        let user = |text: &str| {
            EntryData::Message(Message::User {
                content: UserContent::Text(text.into()),
                timestamp: 1,
            })
        };
        let assistant = |content: Value, reason: &str| {
            EntryData::Message(serde_json::from_value(json!({"role":"assistant","content":content,"api":"x","provider":"x","model":"x","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":reason,"timestamp":1})).unwrap())
        };
        let old_source = store.append(user("old source")).unwrap();
        store
            .append(assistant(
                json!([{"type":"toolCall","id":"same","name":"ptc","arguments":{}}]),
                "toolUse",
            ))
            .unwrap();
        store
            .append(EntryData::Message(Message::ToolResult {
                tool_call_id: "same".into(),
                tool_name: "ptc".into(),
                content: vec![],
                details: Some(json!({"executionId":"old"})),
                is_error: true,
                timestamp: 1,
            }))
            .unwrap();
        store
            .append(assistant(
                json!([{"type":"text","text":"old range completed"}]),
                "stop",
            ))
            .unwrap();
        f.commit(false);
        let c = f.context();
        let id = c["items"][0]["id"].clone();
        f.mutate(
            &format!("workspace.{action}"),
            json!({"id":id,"boundaries":c["boundaries"]}),
        )
        .unwrap();
        let fresh_source = store
            .append(user("New repository convention: use PostgreSQL"))
            .unwrap();
        store.append(EntryData::Custom{custom_type:"ptc.operation".into(),data:json!({"parentToolCallId":"same","toolCallId":"old:op1","toolName":"read","content":[{"type":"text","text":"revoked old evidence"}]})}).unwrap();
        store
            .append(assistant(
                json!([{"type":"text","text":"interleaved completed"}]),
                "stop",
            ))
            .unwrap();
        let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
        assert_eq!(job["fromEntryId"], fresh_source.id);
        let sources = job["sources"].to_string();
        assert!(sources.contains("New repository convention"));
        assert!(!sources.contains("old source"));
        assert!(!sources.contains("revoked old evidence"));
        assert!(!sources.contains("operation:read"));
        let mut args = job.as_object().unwrap().clone();
        args.remove("control");
        args.remove("sources");
        for key in ["epoch", "generation", "revision"] {
            args.insert(key.into(), job["control"][key].clone());
        }
        let candidate = |id: &str| json!([{"content":"Use PostgreSQL for new repository work","sources":[{"sessionId":job["sessionId"],"entryId":id}]}]);
        args.insert("items".into(), candidate(&old_source.id));
        let before = std::fs::read(ledger(&f.node, &f.scope)).unwrap();
        assert!(execute(&f.view(), "workspace.commit", &Value::Object(args.clone())).is_err());
        assert_eq!(std::fs::read(ledger(&f.node, &f.scope)).unwrap(), before);
        args.insert("items".into(), candidate(&fresh_source.id));
        execute(&f.view(), "workspace.commit", &Value::Object(args)).unwrap();
        assert_eq!(
            f.context()["items"][0]["content"],
            "Use PostgreSQL for new repository work"
        );
        drop(store);
        SessionStore::open(f.dir.clone(), "/").unwrap();
        assert!(
            execute(&f.view(), "workspace.next", &json!({}))
                .unwrap()
                .is_null()
        );
        f.turn("independent fresh source");
        let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
        assert!(!job.is_null());
        assert!(!job["sources"].to_string().contains("revoked old evidence"));
        f.node.close().await;
    }
}

#[tokio::test]
async fn cold_and_clear_filter_late_results_and_operations_by_original_admission() {
    for action in ["cold", "clear"] {
        let f = Fixture::new().await;
        if action == "clear" {
            f.mutate("workspace.cold", json!({})).unwrap();
        }
        let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
        store
            .append(EntryData::Message(Message::User {
                content: UserContent::Text("pre-boundary evidence".into()),
                timestamp: 1,
            }))
            .unwrap();
        let call = serde_json::from_value(json!({"role":"assistant","content":[{"type":"toolCall","id":"old","name":"ptc","arguments":{}}],"api":"x","provider":"x","model":"x","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":"toolUse","timestamp":1})).unwrap();
        store.append(EntryData::Message(call)).unwrap();
        f.mutate(&format!("workspace.{action}"), json!({})).unwrap();
        let fresh = store
            .append(EntryData::Message(Message::User {
                content: UserContent::Text("New independent repository evidence".into()),
                timestamp: 1,
            }))
            .unwrap();
        let done = serde_json::from_value(json!({"role":"assistant","content":[{"type":"text","text":"New interaction completed"}],"api":"x","provider":"x","model":"x","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":"stop","timestamp":1})).unwrap();
        store.append(EntryData::Message(done)).unwrap();
        store
            .append(EntryData::Message(Message::ToolResult {
                tool_call_id: "old".into(),
                tool_name: "ptc".into(),
                content: vec![pirc_protocol::UserBlock::Text {
                    text: "late old result".into(),
                    text_signature: None,
                }],
                details: Some(json!({"executionId":"old"})),
                is_error: true,
                timestamp: 1,
            }))
            .unwrap();
        let late = store.append(EntryData::Custom {custom_type:"ptc.operation".into(),data:json!({"parentToolCallId":"old","toolCallId":"old:op1","toolName":"read","content":[{"type":"text","text":"late old operation"}]})}).unwrap();
        let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
        assert_eq!(job["fromEntryId"], fresh.id);
        let sources = job["sources"].to_string();
        assert!(sources.contains("New independent"));
        assert!(!sources.contains("pre-boundary"));
        assert!(!sources.contains("late old"));
        assert!(!sources.contains(&late.id));
        f.commit(true);
        assert!(
            execute(&f.view(), "workspace.next", &json!({}))
                .unwrap()
                .is_null()
        );
        f.node.close().await;
    }
}

fn ambiguous_legacy_ptc(store: &mut SessionStore, completed: bool) -> (String, String) {
    let user = |text: &str| {
        EntryData::Message(Message::User {
            content: UserContent::Text(text.into()),
            timestamp: 1,
        })
    };
    let call = || {
        EntryData::Message(serde_json::from_value(json!({"role":"assistant","content":[{"type":"toolCall","id":"reused","name":"ptc","arguments":{}}],"api":"x","provider":"x","model":"x","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":"toolUse","timestamp":1})).unwrap())
    };
    let result = || {
        EntryData::Message(Message::ToolResult {
            tool_call_id: "reused".into(),
            tool_name: "ptc".into(),
            content: vec![],
            details: None,
            is_error: true,
            timestamp: 1,
        })
    };
    let first = store
        .append(user("Legacy source that must not be guessed"))
        .unwrap();
    store.append(call()).unwrap();
    store.append(result()).unwrap();
    store
        .append(user("Second legacy source without execution metadata"))
        .unwrap();
    store.append(call()).unwrap();
    let operation = store.append(EntryData::Custom {custom_type:"ptc.operation".into(),data:json!({"parentToolCallId":"reused","toolCallId":"missing:op1","toolName":"read","content":[{"type":"text","text":"Ambiguous legacy evidence"}]})}).unwrap();
    if completed {
        store.append(result()).unwrap();
    }
    (first.id, operation.id)
}

#[tokio::test]
async fn permanent_ptc_ambiguity_blocks_only_related_sources_and_is_reported() {
    for completed in [true, false] {
        let f = Fixture::new().await;
        f.mutate("workspace.cold", json!({})).unwrap();
        let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
        let (old, operation) = ambiguous_legacy_ptc(&mut store, completed);
        drop(store);
        f.turn("Fresh independent fact: use SQLite for repository state");
        let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
        assert!(
            !job.is_null(),
            "independent sources must not disappear behind old ambiguity"
        );
        let sources = job["sources"].to_string();
        assert!(sources.contains("Fresh independent fact"));
        assert!(!sources.contains("Legacy source"));
        assert!(!sources.contains("Ambiguous legacy evidence"));
        assert!(!sources.contains(&old));
        assert!(!sources.contains(&operation));
        let mut invalid = job.as_object().unwrap().clone();
        invalid.remove("control");
        invalid.remove("sources");
        for key in ["epoch", "generation", "revision"] {
            invalid.insert(key.into(), job["control"][key].clone());
        }
        invalid.insert("items".into(),json!([{"content":"Must not promote ambiguous evidence","sources":[{"sessionId":job["sessionId"],"entryId":operation}]}]));
        let before = std::fs::read(ledger(&f.node, &f.scope)).unwrap();
        assert_eq!(
            execute(&f.view(), "workspace.commit", &Value::Object(invalid))
                .unwrap_err()
                .code,
            "invalid_input"
        );
        assert_eq!(std::fs::read(ledger(&f.node, &f.scope)).unwrap(), before);
        f.commit(false);
        let bytes = std::fs::read(ledger(&f.node, &f.scope)).unwrap();
        let blocked = execute(&f.view(), "workspace.next", &json!({})).unwrap_err();
        assert_eq!(blocked.code, "workspace_source_blocked");
        assert!(blocked.message.contains("blocked"));
        assert_eq!(std::fs::read(ledger(&f.node, &f.scope)).unwrap(), bytes);
        assert_eq!(
            f.context()["control"]["receipts"].as_array().unwrap().len(),
            1
        );
        assert_eq!(
            f.context()["control"]["receipts"][0]["fromEntryId"],
            job["fromEntryId"]
        );
        SessionStore::open(f.dir.clone(), "/").unwrap();
        f.turn("Another independent admission");
        f.commit(true);
        assert_eq!(
            execute(&f.view(), "workspace.next", &json!({}))
                .unwrap_err()
                .code,
            "workspace_source_blocked"
        );
        assert_eq!(f.context()["items"].as_array().unwrap().len(), 1);
        f.node.close().await;
    }
}

#[tokio::test]
async fn pre_cutover_ptc_ambiguity_does_not_block_new_work_but_catchup_reports_it() {
    let f = Fixture::new().await;
    let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
    let (_, operation) = ambiguous_legacy_ptc(&mut store, true);
    let before = std::fs::read(f.dir.join(session_store::SESSION_FILE)).unwrap();
    drop(store);
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("First post-cutover independent fact");
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    assert!(!job.is_null());
    assert!(job["sources"].to_string().contains("First post-cutover"));
    assert!(!job["sources"].to_string().contains(&operation));
    f.commit(false);
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    let blocked = execute(&f.view(), "workspace.next", &json!({"catchup":true})).unwrap_err();
    assert_eq!(blocked.code, "workspace_source_blocked");
    let after = std::fs::read(f.dir.join(session_store::SESSION_FILE)).unwrap();
    assert!(after.starts_with(&before));
    SessionStore::open(f.dir.clone(), "/").unwrap();
    f.turn("Second post-cutover independent fact");
    f.commit(true);
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    assert_eq!(
        execute(&f.view(), "workspace.next", &json!({"catchup":true}))
            .unwrap_err()
            .code,
        "workspace_source_blocked"
    );
    assert_eq!(
        f.context()["control"]["receipts"].as_array().unwrap().len(),
        2
    );
    f.node.close().await;
}

#[tokio::test]
async fn unbounded_ptc_ambiguity_reports_blocked_without_starving_other_authorized_sessions() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
    store.append(EntryData::Custom {custom_type:"ptc.operation".into(),data:json!({"parentToolCallId":"unknown","toolCallId":"foreign:op1","toolName":"read"})}).unwrap();
    drop(store);
    f.turn("Source with an unclassifiable earlier operation");
    assert_eq!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap_err()
            .code,
        "workspace_source_blocked"
    );
    let dir = f._dir.path().join("independent-source");
    let mut store = SessionStore::open(dir.clone(), "/").unwrap();
    store
        .append(EntryData::Message(Message::User {
            content: UserContent::Text("Another authorized session's independent source".into()),
            timestamp: 1,
        }))
        .unwrap();
    store.append(EntryData::Message(serde_json::from_value(json!({"role":"assistant","content":[{"type":"text","text":"Verified"}],"api":"x","provider":"x","model":"x","usage":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"totalTokens":0},"stopReason":"stop","timestamp":1})).unwrap())).unwrap();
    f.node
        .db
        .lock()
        .create_session("repo", dir.to_str().unwrap(), "alice")
        .unwrap();
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    assert!(!job.is_null());
    assert!(
        job["sources"]
            .to_string()
            .contains("Another authorized session")
    );
    f.commit(true);
    assert_eq!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap_err()
            .code,
        "workspace_source_blocked"
    );
    f.node.close().await;
}

#[tokio::test]
async fn large_repository_history_streams_across_sources_and_preserves_evicted_evidence() {
    let mut f = Fixture::new().await;
    let mut dirs = vec![f.dir.clone()];
    for i in 1..3 {
        let dir = f._dir.path().join(format!("large-source-{i}"));
        SessionStore::open(dir.clone(), "/").unwrap();
        f.node
            .db
            .lock()
            .create_session("repo", dir.to_str().unwrap(), "alice")
            .unwrap();
        dirs.push(dir);
    }
    // Three independently valid journals exceed the former 64 MiB request cap.
    // Custom archived payload is private state, never extraction evidence.
    for dir in &dirs {
        let mut store = SessionStore::open(dir.clone(), "/").unwrap();
        store
            .append(EntryData::Custom {
                custom_type: "archived-test-payload".into(),
                data: json!({"padding":"x".repeat(23 * 1024 * 1024)}),
            })
            .unwrap();
    }
    let total: u64 = dirs
        .iter()
        .map(|d| {
            std::fs::metadata(d.join(session_store::SESSION_FILE))
                .unwrap()
                .len()
        })
        .sum();
    assert!(total > pirc_agent::journal::MAX_BYTES);
    f.mutate("workspace.cold", json!({})).unwrap();
    // Routine refresh reads identities only, without parsing unrelated bodies.
    let lean = f.view();
    let context = execute(&lean, "workspace.context", &json!({})).unwrap();
    assert!(context["boundaries"].is_null());
    assert!(lean.cache.borrow().is_empty());
    for (i, dir) in dirs.iter().enumerate() {
        f.dir = dir.clone();
        f.turn(&format!("Durable repository convention {i}"));
        let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
        assert!(!job.is_null());
        let mut args = job.as_object().unwrap().clone();
        for k in ["epoch", "generation", "revision"] {
            args.insert(k.into(), job["control"][k].clone());
        }
        args.insert("items".into(), json!([{"content":format!("Convention {i}"),"sources":[{"sessionId":job["sessionId"],"entryId":job["sources"][0]["entryId"]}]}]));
        execute(&f.view(), "workspace.commit", &Value::Object(args)).unwrap();
    }
    let mut captured = f.view();
    let notes = execute(&captured, "workspace.context", &json!({})).unwrap();
    assert_eq!(notes["items"].as_array().unwrap().len(), 3);
    assert!(captured.bytes.get() <= pirc_agent::journal::MAX_BYTES);
    assert_eq!(captured.fingerprints.borrow().len(), 3);
    assert!(
        captured.cache.borrow().len() < 3,
        "parsed branches must be evicted"
    );
    captured.revalidate(true).unwrap();
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    let evicted = captured
        .rows
        .iter()
        .find(|row| !captured.cache.borrow().contains_key(&row.id))
        .unwrap()
        .clone();
    // A later append to an evicted source still invalidates the request.
    SessionStore::open(PathBuf::from(&evicted.private_session_path), "/")
        .unwrap()
        .append(EntryData::Custom {
            custom_type: "concurrent-change".into(),
            data: json!({}),
        })
        .unwrap();
    assert_eq!(
        captured.revalidate(true).unwrap_err().code,
        "source_changed"
    );
    assert_eq!(
        captured.source(&evicted).unwrap_err().code,
        "source_changed"
    );
    f.mutate("workspace.clear", json!({})).unwrap();
    assert!(f.context()["items"].as_array().unwrap().is_empty());
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    f.node.close().await;
}

#[tokio::test]
async fn control_identity_checks_reject_replaced_headers_and_source_symlinks() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let mut view = f.view();
    let id = view.source_id(&row).unwrap();
    f.node
        .db
        .lock()
        .execute(
            "UPDATE sessions SET pi_session_id=? WHERE id=?",
            [&id, &f.current],
        )
        .unwrap();
    let path = f.dir.join(session_store::SESSION_FILE);
    let mut header: Value = serde_json::from_str(
        std::fs::read_to_string(&path)
            .unwrap()
            .lines()
            .next()
            .unwrap(),
    )
    .unwrap();
    header["sessionId"] = json!("replacement-session");
    std::fs::write(&path, format!("{header}\n")).unwrap();
    assert!(view.revalidate(true).is_err());
    assert_eq!(
        execute(&f.view(), "workspace.context", &json!({}))
            .unwrap_err()
            .code,
        "source_identity_changed"
    );
    let moved = path.with_extension("original");
    std::fs::rename(&path, &moved).unwrap();
    std::os::unix::fs::symlink(&moved, &path).unwrap();
    assert_eq!(
        execute(&f.view(), "workspace.context", &json!({}))
            .unwrap_err()
            .code,
        "source_unavailable"
    );
    f.node.close().await;
}

fn pending_host(f: &Fixture, state: &str, owner: &str, path: Option<&Path>) {
    let db = f.node.db.lock();
    db.execute("INSERT INTO host_command_runs(id,session_id,workspace_id,runner_epoch,incarnation,request_id,state,created_at,updated_at) VALUES('host-cutover',?1,'original-workspace',0,'previous-node','request',?2,1,1)", rusqlite::params![owner,state]).unwrap();
    if let Some(path) = path {
        crate::host_commands::resources::record(
            &db,
            "host-cutover",
            &[path.to_string_lossy().into_owned()],
        )
        .unwrap();
    }
}
#[tokio::test]
async fn cold_cutover_refuses_own_or_orphan_host_ranges_without_altering_memory() {
    for (state, orphan, direct_ledger) in [
        ("launching", false, false),
        ("running", true, false),
        ("unconfirmed", true, true),
    ] {
        let f = Fixture::new().await;
        let path = ledger(&f.node, &f.scope);
        let root = Path::new(&f.scope.root);
        pending_host(
            &f,
            state,
            if orphan {
                "deleted-session"
            } else {
                &f.current
            },
            Some(if direct_ledger { &path } else { root }),
        );
        let before = std::fs::read(&path).ok();
        assert!(!f.node.runners.may_be_alive(&f.current));
        assert_eq!(
            f.mutate("workspace.cold", json!({})).unwrap_err().code,
            "host_write_pending"
        );
        assert_eq!(std::fs::read(&path).ok(), before);
        assert!(!path.with_extension("lock").exists());
        assert!(snapshot(&f.node, &f.scope).unwrap().control.is_none());
        f.node.close().await;
    }
}
#[tokio::test]
async fn cold_cutover_waits_for_settlement_and_keeps_idempotent_receipts() {
    let f = Fixture::new().await;
    pending_host(&f, "running", &f.current, Some(Path::new(&f.scope.root)));
    let args = json!({"jobId":"cold_host_retry","writersStopped":true});
    let captured = f.view();
    assert_eq!(
        execute(&captured, "workspace.cold", &args)
            .unwrap_err()
            .code,
        "host_write_pending"
    );
    f.node
        .db
        .lock()
        .execute(
            "UPDATE host_command_runs SET state='settled' WHERE id='host-cutover'",
            [],
        )
        .unwrap();
    let committed = execute(&captured, "workspace.cold", &args).unwrap();
    assert_eq!(committed["committed"], true);
    let before = std::fs::read(ledger(&f.node, &f.scope)).unwrap();
    // Another pending legacy effect after commit does not turn retry into a new
    // initialization or negate a previously committed immutable job.
    f.node.db.lock().execute("INSERT INTO host_command_runs(id,session_id,workspace_id,runner_epoch,incarnation,request_id,state,created_at,updated_at) VALUES('later','deleted-session','removed-workspace',0,'previous-node','later','running',1,1)",[]).unwrap();
    assert_eq!(
        execute(&f.view(), "workspace.cold", &args).unwrap()["committed"],
        true
    );
    assert_eq!(std::fs::read(ledger(&f.node, &f.scope)).unwrap(), before);
    f.node.close().await;
}
#[tokio::test]
async fn cold_cutover_allows_disjoint_known_hosts_but_not_missing_inventory() {
    let f = Fixture::new().await;
    pending_host(
        &f,
        "running",
        "unrelated-owner",
        Some(&f.dir.join("other-project")),
    );
    assert_eq!(
        f.mutate("workspace.cold", json!({})).unwrap()["committed"],
        true
    );
    f.node.close().await;
    let f = Fixture::new().await;
    pending_host(&f, "running", "legacy-owner", None);
    assert_eq!(
        f.mutate("workspace.cold", json!({})).unwrap_err().code,
        "host_write_pending"
    );
    assert!(snapshot(&f.node, &f.scope).unwrap().control.is_none());
    f.node.close().await;
    let f = Fixture::new().await;
    f.node
        .db
        .lock()
        .execute_batch("DROP TABLE host_command_resources")
        .unwrap();
    assert!(f.mutate("workspace.cold", json!({})).is_err());
    assert!(snapshot(&f.node, &f.scope).unwrap().control.is_none());
    f.node.close().await;
}

#[tokio::test]
async fn cold_writer_open_cannot_repair_a_tail_while_a_known_host_is_pending() {
    let f = Fixture::new().await;
    let path = ledger(&f.node, &f.scope);
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    let raw = b"{\"type\":\"cleared\",\"at\":1}\n{\"type\":";
    std::fs::write(&path, raw).unwrap();
    pending_host(&f, "running", &f.current, Some(Path::new(&f.scope.root)));
    // Ordinary legacy reads do not opt into repair or activation.
    open_writer(&f.node, &f.scope, &json!({}), true).unwrap();
    assert_eq!(std::fs::read(&path).unwrap(), raw);
    assert_eq!(
        open_writer(&f.node, &f.scope, &json!({"writersStopped":true}), false)
            .unwrap_err()
            .code,
        "host_write_pending"
    );
    assert_eq!(std::fs::read(&path).unwrap(), raw);
    f.node
        .db
        .lock()
        .execute(
            "UPDATE host_command_runs SET state='settled' WHERE id='host-cutover'",
            [],
        )
        .unwrap();
    open_writer(&f.node, &f.scope, &json!({"writersStopped":true}), false).unwrap();
    assert!(journal::read(&path).unwrap().control.is_none());
    assert_ne!(std::fs::read(&path).unwrap(), raw);
    f.mutate("workspace.cold", json!({})).unwrap();
    f.node.close().await;
}

/// Make the fixture's first session a pot's work, at the trust the Gateway
/// gave with its last instruction.
fn as_pot_work(f: &Fixture, trust: &str) {
    let details = json!({ "trust": trust, "trustPreset": "balanced" });
    crate::pot_gate::record_instruction(&f.node.db.lock(), &f.current, details.as_object())
        .unwrap();
}

/// What agents are given (the prompt block, recall) and what the user's view
/// lists, for the ledger's only item.
fn agents_and_user(f: &Fixture) -> (usize, ApiResult<Value>, usize) {
    let state = snapshot(&f.node, &f.scope).unwrap();
    let prompt = execute(&f.view(), "workspace.context", &json!({})).unwrap();
    let recall = execute(
        &f.view(),
        "workspace.recall",
        &json!({ "id": state.items[0]["id"] }),
    );
    let view = execute(&f.view(), "workspace.context", &json!({ "view": true })).unwrap();
    (
        prompt["items"].as_array().unwrap().len(),
        recall,
        view["items"].as_array().unwrap().len(),
    )
}

#[tokio::test]
async fn a_pot_work_the_node_last_knew_clean_writes_external_repository_memory() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    // The Gateway lowers a work's trust when it reads a page without telling
    // the node, so "clean" here may be stale by the end of the turn.
    as_pot_work(&f, "clean");
    f.turn("We use SQLite");
    f.commit(false);
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert_eq!(state.items[0]["trust"], "external");
    let (prompt, recall, view) = agents_and_user(&f);
    assert_eq!(prompt, 0, "an external entry is not placed in a prompt");
    assert_eq!(recall.unwrap_err().status, 404, "nor recalled by an agent");
    assert_eq!(view, 1, "the user still sees it, to forget it");
    f.node.close().await;
}

#[tokio::test]
async fn a_user_session_catching_up_on_a_pot_work_writes_external_repository_memory() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    as_pot_work(&f, "external");
    let second = f._dir.path().join("second");
    std::fs::create_dir(&second).unwrap();
    SessionStore::open(second.clone(), "/").unwrap();
    let row = f
        .node
        .db
        .lock()
        .create_session("repo", second.to_str().unwrap(), "alice")
        .unwrap();
    f.scope = scope(&f.node, &row.id, &f.mode, 0, true).unwrap();
    // The user's session extracts the pot work's interaction.
    f.turn("We use SQLite");
    f.commit(false);
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert_eq!(state.items[0]["trust"], "external");
    assert_eq!(agents_and_user(&f).0, 0);
    f.node.close().await;
}

#[tokio::test]
async fn a_user_session_writes_repository_memory_without_a_trust() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert!(state.items[0].get("trust").is_none());
    let (prompt, recall, view) = agents_and_user(&f);
    assert_eq!((prompt, view), (1, 1));
    assert!(recall.is_ok());
    f.node.close().await;
}

#[tokio::test]
async fn the_user_learning_a_fact_a_pot_work_wrote_records_it_again_for_agents() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    as_pot_work(&f, "external");
    f.turn("We use SQLite");
    f.commit(false);
    let second = f._dir.path().join("second");
    std::fs::create_dir(&second).unwrap();
    SessionStore::open(second.clone(), "/").unwrap();
    let row = f
        .node
        .db
        .lock()
        .create_session("repo", second.to_str().unwrap(), "alice")
        .unwrap();
    f.scope = scope(&f.node, &row.id, &f.mode, 0, true).unwrap();
    f.dir = second;
    f.turn("We use SQLite");
    f.commit(false);
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert_eq!(state.items.len(), 2);
    let prompt = execute(&f.view(), "workspace.context", &json!({})).unwrap();
    assert_eq!(prompt["items"].as_array().unwrap().len(), 1);
    assert!(prompt["items"][0].get("trust").is_none());
    f.node.close().await;
}

/// Commit the next job with one item of `content`, retiring `retire`.
fn commit_retiring(f: &Fixture, content: &str, retire: &[&Value]) {
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    let source = &job["sources"][0];
    let mut args = job.as_object().unwrap().clone();
    args.remove("control");
    args.remove("sources");
    for k in ["epoch", "generation", "revision"] {
        args.insert(k.into(), job["control"][k].clone());
    }
    args.insert(
        "items".into(),
        json!([{"content":content,"sources":[{"sessionId":source["sessionId"],"entryId":source["entryId"]}]}]),
    );
    args.insert("retire".into(), json!(retire));
    execute(&f.view(), "workspace.commit", &Value::Object(args)).unwrap();
}

/// Move the fixture to a new session of the same workspace.
fn next_session(f: &mut Fixture, name: &str) {
    let dir = f._dir.path().join(name);
    std::fs::create_dir(&dir).unwrap();
    SessionStore::open(dir.clone(), "/").unwrap();
    let row = f
        .node
        .db
        .lock()
        .create_session("repo", dir.to_str().unwrap(), "alice")
        .unwrap();
    f.scope = scope(&f.node, &row.id, &f.mode, 0, true).unwrap();
    f.current = row.id;
    f.dir = dir;
}

#[tokio::test]
async fn a_pot_work_retires_only_what_pots_taught() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    // The user's session teaches a fact.
    f.turn("We use SQLite");
    f.commit(false);
    let user = snapshot(&f.node, &f.scope).unwrap().items[0]["id"].clone();
    // A pot's work, misled, retires it and teaches the opposite.
    next_session(&mut f, "pot");
    as_pot_work(&f, "external");
    f.turn("We moved to Postgres");
    commit_retiring(&f, "Use Postgres for repository state", &[&user]);
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert_eq!(state.items.len(), 2, "the user's entry stays active");
    assert!(state.items.iter().any(|i| i["id"] == user));
    let prompt = execute(&f.view(), "workspace.context", &json!({})).unwrap();
    assert_eq!(prompt["items"].as_array().unwrap().len(), 1);
    assert_eq!(prompt["items"][0]["id"], user, "agents still get it");
    // What a pot taught, a pot may retire.
    let pot = state.items.iter().find(|i| external(i)).unwrap()["id"].clone();
    f.turn("We moved to MySQL");
    commit_retiring(&f, "Use MySQL for repository state", &[&pot, &user]);
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert!(state.items.iter().all(|i| i["id"] != pot));
    assert!(state.items.iter().any(|i| i["id"] == user));
    f.node.close().await;
}

#[tokio::test]
async fn the_user_session_still_retires_its_own_entries() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    let old = snapshot(&f.node, &f.scope).unwrap().items[0]["id"].clone();
    f.turn("We moved to Postgres");
    commit_retiring(&f, "Use Postgres for repository state", &[&old]);
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert_eq!(state.items.len(), 1);
    assert_ne!(state.items[0]["id"], old);
    f.node.close().await;
}

#[tokio::test]
async fn a_pot_work_whose_every_retirement_is_dropped_still_moves_on() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    let user = snapshot(&f.node, &f.scope).unwrap().items[0]["id"].clone();
    next_session(&mut f, "pot");
    as_pot_work(&f, "external");
    f.turn("We moved to Postgres");
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    let mut args = job.as_object().unwrap().clone();
    args.remove("control");
    args.remove("sources");
    for k in ["epoch", "generation", "revision"] {
        args.insert(k.into(), job["control"][k].clone());
    }
    args.insert("items".into(), json!([]));
    args.insert("retire".into(), json!([user]));
    execute(&f.view(), "workspace.commit", &Value::Object(args)).unwrap();
    let c = f.context();
    let receipts = c["control"]["receipts"].as_array().unwrap();
    assert_eq!(receipts.last().unwrap()["outcome"], "empty");
    assert_eq!(c["items"].as_array().unwrap().len(), 1);
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null(),
        "the job is not offered again"
    );
    f.node.close().await;
}

/// What the agent does after every settled message (`sync_inner`), with a model that finds
/// nothing worth a note: how many interactions were processed.
fn learn(f: &Fixture) -> Result<usize, String> {
    let mut learned = 0;
    while !execute(&f.view(), "workspace.next", &json!({}))
        .map_err(|e| e.code.into_owned())?
        .is_null()
    {
        f.commit(true);
        learned += 1;
    }
    Ok(learned)
}

/// A repository with one note gets a second session, and the first session goes on.
/// Returns what an agent is shown and how many interactions are processed.
async fn beside_a_peer(started: bool) -> (Result<usize, String>, Result<usize, String>) {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    let peer = f._dir.path().join("peer");
    std::fs::create_dir(&peer).unwrap();
    if started {
        SessionStore::open(peer.clone(), "/").unwrap();
    }
    f.node
        .db
        .lock()
        .create_session("repo", peer.to_str().unwrap(), "alice")
        .unwrap();
    f.turn("Tests run offline");
    let shown = execute(&f.view(), "workspace.context", &json!({}))
        .map(|v| v["items"].as_array().unwrap().len())
        .map_err(|e| e.code.into_owned());
    let learned = learn(&f);
    f.node.close().await;
    (shown, learned)
}
/// The control of the test below.
#[tokio::test]
async fn learning_goes_on_beside_a_session_that_started() {
    assert_eq!(beside_a_peer(true).await, (Ok(1), Ok(1)));
}
/// A first message stopped before its agent starts leaves a session with an empty
/// directory (`session_creation::initialize` makes the directory, the agent makes the log).
#[tokio::test]
async fn learning_goes_on_beside_a_session_that_never_started() {
    assert_eq!(
        beside_a_peer(false).await,
        (Ok(1), Ok(1)),
        "UNSTARTED-SESSION-STOPS-MEMORY: (notes shown, interactions processed)"
    );
}

/// A control for a fix of the test above: the node knows that this session's agent ran, so
/// a log that is gone is damage and not a session that never started.
#[tokio::test]
async fn a_log_that_went_missing_after_a_start_is_still_an_error() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    let peer = f._dir.path().join("peer");
    SessionStore::open(peer.clone(), "/").unwrap();
    let row = f
        .node
        .db
        .lock()
        .create_session("repo", peer.to_str().unwrap(), "alice")
        .unwrap();
    let agent = f.view().source_id(&row).unwrap();
    f.node
        .db
        .lock()
        .set_pi_session(&row.id, Some(&agent))
        .unwrap();
    assert!(execute(&f.view(), "workspace.context", &json!({})).is_ok());
    std::fs::remove_file(peer.join(session_store::SESSION_FILE)).unwrap();
    let refused = execute(&f.view(), "workspace.context", &json!({}))
        .unwrap_err()
        .code;
    f.node.close().await;
    assert_eq!(refused, "source_unavailable");
}

/// A new interaction that records `notes`.
fn learn_notes(f: &Fixture, notes: &[String]) {
    f.turn("Decisions");
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    let source = &job["sources"][0];
    let mut args = job.as_object().unwrap().clone();
    args.remove("control");
    args.remove("sources");
    for k in ["epoch", "generation", "revision"] {
        args.insert(k.into(), job["control"][k].clone());
    }
    let refs = json!([{"sessionId":source["sessionId"],"entryId":source["entryId"]}]);
    let items: Vec<Value> = notes
        .iter()
        .map(|note| json!({"content":note,"sources":refs}))
        .collect();
    args.insert("items".into(), json!(items));
    execute(&f.view(), "workspace.commit", &Value::Object(args)).unwrap();
}
fn shown(f: &Fixture, args: Value) -> (Vec<String>, Value) {
    let answer = execute(&f.view(), "workspace.context", &args).unwrap();
    let notes = answer["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|item| item["content"].as_str().unwrap().to_owned())
        .collect();
    (notes, answer)
}

#[tokio::test]
async fn of_eighty_notes_the_newest_and_the_ones_about_the_message_are_given() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    for block in 0..4 {
        let notes: Vec<String> = (block * 20..block * 20 + 20)
            .map(|n| match n {
                3 => "The billing service stores invoices in Postgres".into(),
                4 => "資料庫遷移要先在測試環境執行".into(),
                _ => format!("Rule number {n}"),
            })
            .collect();
        learn_notes(&f, &notes);
    }
    let (notes, answer) = shown(
        &f,
        json!({"query":"Where are INVOICES kept? 如何做資料庫遷移"}),
    );
    assert_eq!((notes.len(), answer["omitted"].as_u64()), (50, Some(30)));
    assert!(notes.contains(&"Rule number 79".into()), "{notes:?}");
    assert!(notes.iter().any(|n| n.contains("invoices")), "{notes:?}");
    assert!(notes.iter().any(|n| n.contains("遷移")), "{notes:?}");
    assert!(!notes.contains(&"Rule number 5".into()));
    // In the order they were recorded.
    assert_eq!(notes.last().unwrap(), "Rule number 79");
    // The user's view lists every note and says how many a conversation misses.
    let (_, page) = shown(&f, json!({"view":true}));
    assert_eq!(
        (page["total"].as_u64(), page["omitted"].as_u64()),
        (Some(80), Some(30))
    );
    f.node.close().await;
}
#[tokio::test]
async fn one_oversized_note_is_shortened_and_leaves_room_for_the_others() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    learn_notes(&f, &["長".repeat(6000)]);
    learn_notes(&f, &["Use SQLite".into()]);
    let (notes, answer) = shown(&f, json!({"maxTokens":500}));
    assert_eq!((notes.len(), answer["omitted"].as_u64()), (2, Some(0)));
    assert_eq!(notes[0].chars().count(), 1000);
    assert!(notes[0].ends_with('…'));
    assert_eq!(answer["items"][0]["shortened"], true);
    f.node.close().await;
}

/// What the agent sends about the next exchange: the job without its sources.
fn job_args(f: &Fixture) -> Value {
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    let mut args = job.as_object().unwrap().clone();
    args.remove("control");
    args.remove("sources");
    for k in ["epoch", "generation", "revision"] {
        args.insert(k.into(), job["control"][k].clone());
    }
    Value::Object(args)
}
fn skipped_reasons(f: &Fixture) -> Vec<String> {
    learning::skipped(&path(&f.node, &f.scope))
        .into_iter()
        .map(|skipped| skipped.reason)
        .collect()
}

#[tokio::test]
async fn three_failures_skip_one_exchange_and_the_next_one_is_learned() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("First exchange");
    f.turn("Second exchange");
    let first = job_args(&f)["fromEntryId"].clone();
    for attempt in 1..=3 {
        let mut args = job_args(&f);
        assert_eq!(args["fromEntryId"], first, "attempt {attempt}");
        args["reason"] = json!("invalid_output");
        let answer = execute(&f.view(), "workspace.failed", &args).unwrap();
        assert_eq!(answer["skipped"], attempt == 3);
    }
    assert_ne!(job_args(&f)["fromEntryId"], first);
    assert_eq!(skipped_reasons(&f), ["invalid_output"]);
    f.commit(false);
    // A skipped exchange reads as processed to a version without the note.
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert_eq!(state.receipts[0].outcome, "empty");
    assert!(
        execute(&f.view(), "workspace.next", &json!({}))
            .unwrap()
            .is_null()
    );
    f.node.close().await;
}
#[tokio::test]
async fn an_oversized_exchange_is_skipped_and_noted() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn(&"x".repeat(200_000));
    f.turn("We use SQLite");
    assert_eq!(learn(&f), Ok(1));
    assert_eq!(skipped_reasons(&f), ["too_large"]);
    f.node.close().await;
}

/// How many interactions of the session that asks were processed.
fn learned_here(f: &Fixture) -> usize {
    let view = f.view();
    let row = view.rows.iter().find(|r| r.id == f.current).unwrap();
    let sid = view.source_id(row).unwrap();
    let of_this = |r: &&Receipt| r.session_id == sid;
    view.state.receipts.iter().filter(of_this).count()
}
/// The user edits the last message and the agent answers the new version. The node does the
/// first step (`Runners::change_branch`) once the runner has stopped.
fn edit_last_message(f: &Fixture, text: &str) {
    let store = SessionStore::open(f.dir.clone(), "/").unwrap();
    let branch = store.branch();
    drop(store);
    let last = |user: bool| {
        let is = |e: &&SessionEntry| match e.data {
            EntryData::Message(Message::User { .. }) => user,
            EntryData::Message(Message::Assistant(_)) => !user,
            _ => false,
        };
        branch.iter().rev().find(is).unwrap()
    };
    session_store::edit_session_message(&f.dir, &last(true).id, text, None).unwrap();
    let mut store = SessionStore::open(f.dir.clone(), "/").unwrap();
    store.append(last(false).data.clone()).unwrap();
}

/// The control of the two tests below: a further message instead of an edited one.
#[tokio::test]
async fn learning_goes_on_in_a_newer_session_after_a_further_message() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    assert_eq!(learn(&f), Ok(1));
    f.turn("We use SQLite with WAL");
    next_session(&mut f, "second");
    f.turn("Tests run offline");
    assert_eq!((learn(&f), learned_here(&f)), (Ok(2), 1));
    f.node.close().await;
}
#[tokio::test]
async fn learning_goes_on_in_a_newer_session_after_an_edited_message() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    assert_eq!(learn(&f), Ok(1));
    edit_last_message(&f, "We use SQLite with WAL");
    next_session(&mut f, "second");
    f.turn("Tests run offline");
    let outcome = (learn(&f), learned_here(&f));
    f.node.close().await;
    assert_eq!(
        outcome.1, 1,
        "EDIT-STOPS-LEARNING: {outcome:?} after editing a processed message of an older session"
    );
}
/// The same for a message from before the cutover, whose end is the session's boundary.
#[tokio::test]
async fn learning_goes_on_in_a_newer_session_after_an_edit_from_before_the_cutover() {
    let mut f = Fixture::new().await;
    f.turn("We use SQLite");
    f.mutate("workspace.cold", json!({})).unwrap();
    edit_last_message(&f, "We use SQLite with WAL");
    next_session(&mut f, "second");
    f.turn("Tests run offline");
    let outcome = (learn(&f), learned_here(&f));
    f.node.close().await;
    assert_eq!(
        outcome.1, 1,
        "EDIT-STOPS-LEARNING: {outcome:?} after editing the last message before the cutover"
    );
}

/// The control of the two tests below.
#[tokio::test]
async fn the_user_clears_notes_that_only_they_own() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    next_session(&mut f, "second");
    f.mutate("workspace.clear", json!({})).unwrap();
    assert!(snapshot(&f.node, &f.scope).unwrap().items.is_empty());
    f.node.close().await;
}
#[tokio::test]
async fn the_user_clears_a_note_whose_message_they_edited() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    edit_last_message(&f, "We use SQLite with WAL");
    next_session(&mut f, "second");
    let cleared = f.mutate("workspace.clear", json!({}));
    let left = snapshot(&f.node, &f.scope).unwrap().items.len();
    f.node.close().await;
    assert_eq!(
        left,
        0,
        "CLEAR-REFUSED: {:?}",
        cleared.map_err(|e| format!("{}: {}", e.code, e.message))
    );
}
#[tokio::test]
async fn the_user_clears_a_note_whose_session_they_deleted() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    let deleted = f.current.clone();
    next_session(&mut f, "second");
    {
        let db = f.node.db.lock();
        db.begin_session_deletion(&deleted, "alice").unwrap();
        db.finish_session_deletion(&deleted).unwrap();
    }
    f.own = snapshot(&f.node, &f.scope)
        .unwrap()
        .items
        .iter()
        .map(|item| item["id"].as_str().unwrap().to_owned())
        .collect();
    let cleared = f.mutate("workspace.clear", json!({}));
    let left = snapshot(&f.node, &f.scope).unwrap().items.len();
    f.node.close().await;
    assert_eq!(
        left,
        0,
        "CLEAR-REFUSED: {:?}",
        cleared.map_err(|e| format!("{}: {}", e.code, e.message))
    );
}

/// A note outlives its conversation: it stays listed, and can be removed
/// alone. So can a note a later one replaced.
#[tokio::test]
async fn notes_of_a_deleted_conversation_and_replaced_notes_are_listed_and_removable() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    let first = shown(&f, json!({})).1["items"][0].clone();
    f.turn("Move to Postgres");
    commit_retiring(&f, "We use Postgres", &[&first["id"]]);
    let deleted = f.current.clone();
    next_session(&mut f, "second");
    {
        let db = f.node.db.lock();
        db.begin_session_deletion(&deleted, "alice").unwrap();
        db.finish_session_deletion(&deleted).unwrap();
    }
    // Named by the Gateway as the caller's, as every note here is.
    let listed = |args: Value| {
        let mut view = f.view();
        let state = snapshot(&f.node, &f.scope).unwrap();
        view.own = state
            .items
            .iter()
            .chain(&state.superseded)
            .map(|item| item["id"].as_str().unwrap().to_owned())
            .collect();
        execute(&view, "workspace.context", &args).unwrap()["items"]
            .as_array()
            .unwrap()
            .clone()
    };
    let texts = |items: Vec<Value>| {
        items
            .iter()
            .map(|item| item["content"].as_str().unwrap().to_owned())
            .collect::<Vec<_>>()
    };
    assert_eq!(texts(listed(json!({}))), ["We use Postgres"]);
    let page = listed(json!({"view":true}));
    assert_eq!(page[1]["replaced"], true);
    assert_eq!(
        texts(page),
        ["We use Postgres", "Use SQLite for repository state"]
    );
    let control = snapshot(&f.node, &f.scope).unwrap().control.unwrap();
    let mut view = f.view();
    view.own.insert(first["id"].as_str().unwrap().to_owned());
    let args = json!({"id":first["id"],"jobId":"remove-first","epoch":control.epoch,
        "generation":control.generation,"revision":control.revision});
    execute(&view, "workspace.forget", &args).unwrap();
    assert_eq!(texts(listed(json!({"view":true}))), ["We use Postgres"]);
    f.node.close().await;
}

/// Another conversation writing its log, or starting, while a request is put
/// together does not cost the request its notes: the read is repeated.
#[tokio::test]
async fn notes_are_given_while_another_conversation_writes() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We use SQLite");
    f.commit(false);
    let writer = f.current.clone();
    next_session(&mut f, "second");
    let dir = PathBuf::from(
        f.node
            .db
            .lock()
            .get_session(&writer)
            .unwrap()
            .private_session_path,
    );
    let log = dir.join(session_store::SESSION_FILE);
    let mut attempts = 0;
    use std::io::Write as _;
    let answer = settled(|| {
        attempts += 1;
        let mut view = f.view();
        let answer = execute(&view, "workspace.context", &json!({}))?;
        match attempts {
            1 => {
                SessionStore::open(dir.clone(), "/")
                    .unwrap()
                    .append(EntryData::Custom {
                        custom_type: "concurrent-change".into(),
                        data: json!({}),
                    })
                    .unwrap();
            }
            // Half a line, as a writer leaves it for a moment.
            2 => std::fs::OpenOptions::new()
                .append(true)
                .open(&log)
                .unwrap()
                .write_all(b"{\"type\":\"message\"")
                .unwrap(),
            3 => {
                let whole = std::fs::read(&log).unwrap();
                let complete = whole.iter().rposition(|b| *b == b'\n').unwrap() + 1;
                std::fs::write(&log, &whole[..complete]).unwrap();
            }
            _ => {}
        }
        view.revalidate(true)?;
        Ok(answer)
    })
    .unwrap();
    assert!(attempts > 1, "{attempts}");
    assert_eq!(answer["items"].as_array().unwrap().len(), 1);
    f.node.close().await;
}

/// Recalling a note of a repository with memory on reaches the conversation
/// that taught it, for its owner only.
#[tokio::test]
async fn a_recalled_note_reaches_its_source_conversation() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("We keep repository state in SQLite");
    f.commit(false);
    let id = shown(&f, json!({})).1["items"][0]["id"].clone();
    let recall = async |user: &str| {
        let request = crate::router::Request {
            method: pirc_protocol::HttpMethod::Post,
            path: String::new(),
            query: Vec::new(),
            params: Vec::new(),
            user: user.into(),
            body: crate::router::Body::Json(json!({"ledgerKey":f.scope.key,"id":id})),
        };
        crate::app::recall_workspace_memory(f.node.clone(), request).await
    };
    let answer = recall("alice").await.unwrap();
    let body = format!("{:?}", answer.body);
    assert!(
        body.contains("We keep repository state in SQLite"),
        "{body}"
    );
    assert!(recall("bob").await.is_err());
    f.mutate("workspace.forget", json!({"id":id})).unwrap();
    let body = format!("{:?}", recall("alice").await.unwrap().body);
    assert!(body.contains("forgotten"), "{body}");
    f.node.close().await;
}

/// A ledger is shared by the owners of a repository. A note whose conversation
/// is gone is shown, recalled and removed only for the user the Gateway names
/// it as belonging to.
#[tokio::test]
async fn notes_of_deleted_conversations_stay_with_their_owner() {
    let mut f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    let alice = f.current.clone();
    f.turn("Alice keeps SQLite");
    commit_retiring(&f, "Alice keeps SQLite", &[]);
    next_session(&mut f, "bobs");
    let bob = f.current.clone();
    f.node
        .db
        .lock()
        .execute("UPDATE sessions SET owner_user='bob' WHERE id=?", [&bob])
        .unwrap();
    f.scope = scope(&f.node, &bob, &f.mode, 0, true).unwrap();
    f.turn("Bob keeps Postgres");
    commit_retiring(&f, "Bob keeps Postgres", &[]);
    next_session(&mut f, "third");
    let third = f.current.clone();
    {
        let db = f.node.db.lock();
        for gone in [&alice, &bob] {
            let owner = db.get_session(gone).unwrap().owner_user.unwrap();
            db.begin_session_deletion(gone, &owner).unwrap();
            db.finish_session_deletion(gone).unwrap();
        }
    }
    let ids: HashMap<String, String> = snapshot(&f.node, &f.scope)
        .unwrap()
        .items
        .iter()
        .map(|item| {
            (
                item["content"].as_str().unwrap().to_owned(),
                item["id"].as_str().unwrap().to_owned(),
            )
        })
        .collect();
    let (hers, his) = (&ids["Alice keeps SQLite"], &ids["Bob keeps Postgres"]);
    let view = |f: &mut Fixture, user: &str, own: &[&String]| {
        f.node
            .db
            .lock()
            .execute(
                "UPDATE sessions SET owner_user=? WHERE id=?",
                [user, &third],
            )
            .unwrap();
        f.scope = scope(&f.node, &third, &f.mode, 0, true).unwrap();
        let mut view = f.view();
        view.own = own.iter().map(|id| (*id).clone()).collect();
        view
    };
    let listed = |view: &View| {
        execute(view, "workspace.context", &json!({"view":true})).unwrap()["items"]
            .as_array()
            .unwrap()
            .iter()
            .map(|item| item["content"].as_str().unwrap().to_owned())
            .collect::<Vec<_>>()
    };
    // Named by nobody, as from a Gateway that does not say, or a record
    // without an owner: hidden.
    for user in ["alice", "bob"] {
        assert!(listed(&view(&mut f, user, &[])).is_empty());
    }
    for (user, mine, theirs, text) in [
        ("alice", hers, his, "Alice keeps SQLite"),
        ("bob", his, hers, "Bob keeps Postgres"),
    ] {
        let view = view(&mut f, user, &[mine]);
        assert_eq!(listed(&view), [text]);
        assert!(execute(&view, "workspace.recall", &json!({"id":mine})).is_ok());
        assert!(execute(&view, "workspace.recall", &json!({"id":theirs})).is_err());
        let state = snapshot(&f.node, &f.scope).unwrap();
        let mut args = json!({"id":theirs,"jobId":"not-mine"});
        for (key, value) in [
            ("epoch", json!(state.control.as_ref().unwrap().epoch)),
            (
                "generation",
                json!(state.control.as_ref().unwrap().generation),
            ),
            ("revision", json!(state.control.as_ref().unwrap().revision)),
        ] {
            args[key] = value;
        }
        assert!(execute(&view, "workspace.forget", &args).is_err());
    }
    // "Clear all" by one leaves the other's.
    let mine = view(&mut f, "alice", &[hers]);
    let bounds = execute(
        &mine,
        "workspace.context",
        &json!({"includeBoundaries":true}),
    )
    .unwrap()["boundaries"]
        .clone();
    let control = snapshot(&f.node, &f.scope).unwrap().control.unwrap();
    let args = json!({"jobId":"clear-hers","epoch":control.epoch,
        "generation":control.generation,"revision":control.revision,"boundaries":bounds});
    execute(&mine, "workspace.clear", &args)
        .map_err(|e| format!("{}: {}", e.code, e.message))
        .unwrap();
    assert!(listed(&view(&mut f, "alice", &[hers])).is_empty());
    assert_eq!(listed(&view(&mut f, "bob", &[his])), ["Bob keeps Postgres"]);
    f.node.close().await;
}

/// The memory page's request, as the Gateway sends it.
fn page(f: &Fixture, mirror: &Value, action: &str, extra: Value) -> ApiResult<Value> {
    let mut body = json!({"ledgerKey":f.scope.key,"action":action,"mirror":mirror});
    body.as_object_mut()
        .unwrap()
        .extend(extra.as_object().unwrap().clone());
    project::handle(
        &f.node,
        "alice",
        f.own.clone(),
        serde_json::from_value(body).unwrap(),
    )
}
/// What the Gateway holds of the ledger as it is now.
fn mirrored(f: &Fixture) -> Value {
    let state = snapshot(&f.node, &f.scope).unwrap();
    json!({"version":2,"watermark":state.bytes,"digest":state.hash})
}
fn texts(notes: &Value) -> Vec<String> {
    notes
        .as_array()
        .unwrap()
        .iter()
        .map(|note| note["content"].as_str().unwrap().to_owned())
        .collect()
}

#[tokio::test]
async fn a_project_lists_its_notes_and_removes_them_without_a_conversation() {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("First");
    commit_retiring(&f, "We use SQLite", &[]);
    f.turn("Second");
    commit_retiring(&f, "We deploy on Fridays", &[]);
    let shown = page(&f, &mirrored(&f), "view", json!({})).unwrap();
    assert_eq!(shown["state"], "active");
    assert_eq!(
        texts(&shown["notes"]),
        ["We use SQLite", "We deploy on Fridays"]
    );
    assert!(shown["notes"][0].get("sessionDir").is_none());
    let id = shown["notes"][0]["id"].clone();
    page(&f, &mirrored(&f), "forget", json!({"id":id})).unwrap();
    let shown = page(&f, &mirrored(&f), "view", json!({})).unwrap();
    assert_eq!(texts(&shown["notes"]), ["We deploy on Fridays"]);
    page(&f, &mirrored(&f), "clear", json!({})).unwrap();
    let shown = page(&f, &mirrored(&f), "view", json!({})).unwrap();
    assert_eq!(shown["total"], 0);
    f.node.close().await;
}

/// A Node restored from a backup: one note learned and one withdrawn since.
/// Returns the Gateway's state, the withdrawn id and the newer note's id.
async fn restored_from_backup() -> (Fixture, Value, String, String) {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    f.turn("First");
    commit_retiring(&f, "We use SQLite", &[]);
    let path = ledger(&f.node, &f.scope);
    let backup = std::fs::read(&path).unwrap();
    f.turn("Second");
    commit_retiring(&f, "We deploy on Fridays", &[]);
    let items = snapshot(&f.node, &f.scope).unwrap().items;
    let old = items[0]["id"].as_str().unwrap().to_owned();
    let new = items[1]["id"].as_str().unwrap().to_owned();
    f.mutate("workspace.forget", json!({"id":old})).unwrap();
    let gateway = mirrored(&f);
    std::fs::write(&path, backup).unwrap();
    let shown = page(&f, &gateway, "view", json!({})).unwrap();
    assert_eq!(shown["state"], "rolled_back");
    for action in ["clear", "forget"] {
        assert_eq!(
            page(&f, &gateway, action, json!({"id":old}))
                .unwrap_err()
                .code,
            "mirror_rollback"
        );
    }
    (f, gateway, old, new)
}

#[tokio::test]
async fn a_restored_node_starts_again_from_its_own_copy() {
    let (f, gateway, old, _) = restored_from_backup().await;
    let answer = page(
        &f,
        &gateway,
        "restore",
        json!({"from":"node","forgotten":[old]}),
    )
    .unwrap();
    // The withdrawn note stays withdrawn; the newer one is lost.
    assert_eq!(answer["notes"], json!([]));
    let taken = json!({"version":2,"watermark":answer["bytes"],"digest":answer["digest"]});
    let shown = page(&f, &taken, "view", json!({})).unwrap();
    assert_eq!(shown["state"], "active");
    assert_eq!(shown["total"], 0);
    f.node.close().await;
}

#[tokio::test]
async fn a_restored_node_starts_again_from_the_gateways_copy() {
    let (f, gateway, old, new) = restored_from_backup().await;
    let record = json!({"id":new,"content":"We deploy on Fridays","relevance":"high",
        "timestamp":"2026-12-01 10:00","superseded":false,"sessionId":f.current});
    let answer = page(
        &f,
        &gateway,
        "restore",
        json!({"from":"gateway","forgotten":[old],"records":[record]}),
    )
    .unwrap();
    assert_eq!(texts(&answer["notes"]), ["We deploy on Fridays"]);
    assert_eq!(answer["unplaced"], json!([]));
    let taken = json!({"version":2,"watermark":answer["bytes"],"digest":answer["digest"]});
    let shown = page(&f, &taken, "view", json!({})).unwrap();
    assert_eq!(shown["state"], "active");
    assert_eq!(texts(&shown["notes"]), ["We deploy on Fridays"]);
    assert_eq!(f.context()["items"].as_array().unwrap().len(), 1);
    f.node.close().await;
}
mod cost;
