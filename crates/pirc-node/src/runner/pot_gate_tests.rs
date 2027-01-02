//! A pot's work and a pot's own session reach only the sandbox's configured
//! domain allowlist (`crate::pot_gate`): domains the session was allowed
//! before are withdrawn, and a `network` request outside the allowlist is
//! refused without asking anyone.
use super::*;
use crate::sandbox::NetworkControl;
use crate::workspace_memory::tests::Fixture;
use pirc_policy::session::SessionPolicy;

struct Recorder(Arc<Mutex<Vec<String>>>, Arc<AtomicBool>);

impl NetworkControl for Recorder {
    fn prepare_command(&self, _command: &mut tokio::process::Command) -> std::io::Result<()> {
        Ok(())
    }
    fn is_open(&self) -> bool {
        true
    }
    fn approve(&self, approved: &[String]) -> Result<(), String> {
        if self.1.load(Ordering::SeqCst) {
            return Err("the sandbox did not take the change".into());
        }
        *self.0.lock().unwrap() = approved.to_vec();
        Ok(())
    }
    /// A narrowed sandbox: the approvals are gone, and the list it keeps is
    /// recorded as `narrowed:` entries.
    fn confine(&self, allowed: &[String]) -> Result<(), String> {
        if self.1.load(Ordering::SeqCst) {
            return Err("the sandbox did not take the change".into());
        }
        *self.0.lock().unwrap() = allowed.iter().map(|d| format!("narrowed:{d}")).collect();
        Ok(())
    }
}

struct Started {
    runner: Arc<Runner>,
    lines: mpsc::UnboundedReceiver<Outbound>,
    applied: Arc<Mutex<Vec<String>>>,
    failing: Arc<AtomicBool>,
}

/// A runner on a sandbox with the default network: `allowed.example` and
/// `build.example`, of which a pot's work keeps `allowed.example` on 443.
fn start(f: &Fixture, mode: pirc_protocol::Mode) -> Started {
    let mut policy = SessionPolicy::default();
    policy.network.allowed_domains = vec!["allowed.example".into(), "build.example".into()];
    policy.network.pot_work_domains = vec!["allowed.example:443".into()];
    start_with(f, mode, policy)
}

fn start_with(f: &Fixture, mode: pirc_protocol::Mode, policy: SessionPolicy) -> Started {
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let applied = Arc::new(Mutex::new(Vec::new()));
    let failing = Arc::new(AtomicBool::new(false));
    let (stdin, lines) = mpsc::unbounded_channel();
    let runner = Arc::new(Runner {
        node: Arc::downgrade(&f.node),
        session_id: row.id.clone(),
        workspace: f.node.db.lock().session_workspace(&row).unwrap(),
        mode,
        epoch: row.runner_epoch,
        pid: None,
        prepared: Prepared::new(
            PathBuf::new(),
            vec![],
            vec![],
            policy,
            vec![],
            Some(Box::new(Recorder(applied.clone(), failing.clone()))),
            || {},
        ),
        persistence: None,
        inference: None,
        launch: None,
        stdin,
        inner: Mutex::default(),
        view: Mutex::default(),
        reaped: AtomicBool::new(true),
        ended: AtomicBool::new(false),
        exited: watch::channel(false).0,
        life: Default::default(),
    });
    Started {
        runner,
        lines,
        applied,
        failing,
    }
}

/// Ask for `domain` and read the immediate answer.
fn ask(started: &mut Started, id: &str, domain: &str) -> Value {
    let message = json!({ "type": "sandbox_request", "id": id, "op": "network",
        "args": { "domains": [domain], "reason": "fetch the docs" } });
    started
        .runner
        .handle_sandbox(message.as_object().unwrap())
        .unwrap();
    let line = started.lines.try_recv().expect("an immediate answer").line;
    serde_json::from_str(&line).unwrap()
}

#[tokio::test]
async fn a_pots_work_ignores_session_widening_and_cannot_widen_its_network() {
    let f = Fixture::new().await;
    let mut started = start(&f, f.mode.clone());
    // Before any pot instruction: the session was allowed one more domain.
    started
        .runner
        .lock()
        .approved_domains
        .insert("wide.example".into());
    started
        .runner
        .prepared
        .approve_domains(&["wide.example".into()])
        .unwrap();
    assert!(!started.runner.network_confined());
    let answer = ask(&mut started, "r0", "wide.example");
    assert_eq!(answer["result"]["granted"], json!(["wide.example"]));
    // A pot's instruction arrives: the widening is withdrawn.
    crate::pot_gate::record_instruction(
        &f.node.db.lock(),
        &f.current,
        json!({ "trust": "external", "trustPreset": "trusted" }).as_object(),
    )
    .unwrap();
    started.runner.confine_network().unwrap();
    // The sandbox now has only a pot work's list, without the approval.
    assert_eq!(
        *started.applied.lock().unwrap(),
        ["narrowed:allowed.example:443"]
    );
    assert!(started.runner.lock().approved_domains.is_empty());
    assert!(started.runner.network_confined());
    // Once is enough.
    started.applied.lock().unwrap().clear();
    started.runner.confine_network().unwrap();
    assert!(started.applied.lock().unwrap().is_empty());
    // A further request is refused without asking the user, also for a
    // host only the default list had; what a pot work's list covers is
    // granted as it is.
    for (id, domain) in [("r1", "wide.example"), ("r2", "build.example")] {
        let answer = ask(&mut started, id, domain);
        assert_eq!(answer["ok"], json!(false), "{answer}");
        assert_eq!(answer["error"]["code"], "network_confined");
    }
    assert!(started.runner.lock().sandbox_requests.is_empty());
    let answer = ask(&mut started, "r3", "allowed.example");
    assert_eq!(answer["result"]["granted"], json!(["allowed.example:443"]));
    let answer = ask(&mut started, "r4", "allowed.example:80");
    assert_eq!(answer["error"]["code"], "network_confined");
}

/// A sandbox prepared for a pot's work already has its list: confining it
/// changes nothing, even when the control channel could not take it.
#[tokio::test]
async fn a_sandbox_prepared_for_pot_work_is_not_narrowed_again() {
    let f = Fixture::new().await;
    let mut policy = SessionPolicy::default();
    policy.network.allowed_domains = vec!["allowed.example:443".into()];
    policy.network.pot_work_domains = vec!["allowed.example:443".into()];
    let mut started = start_with(&f, f.mode.clone(), policy);
    started.failing.store(true, Ordering::SeqCst);
    started.runner.confine_network().unwrap();
    assert!(started.applied.lock().unwrap().is_empty());
    let answer = ask(&mut started, "r1", "build.example");
    assert_eq!(answer["error"]["code"], "network_confined");
}

#[tokio::test]
async fn a_pots_own_session_cannot_widen_its_network() {
    let f = Fixture::new().await;
    let mut mode = f.mode.clone();
    mode.pot = true;
    f.node.modes.write().unwrap().insert(
        pirc_protocol::mode::ModeId::new("directory").unwrap(),
        mode.clone(),
    );
    let mut started = start(&f, mode);
    assert!(started.runner.network_confined());
    let answer = ask(&mut started, "r1", "wide.example");
    assert_eq!(answer["error"]["code"], "network_confined");
    assert!(started.applied.lock().unwrap().is_empty());
}

/// A failed confinement keeps the approved set, so a retried delivery tries
/// again; meanwhile no approval widens the network.
#[tokio::test]
async fn a_failed_confinement_is_tried_again() {
    let f = Fixture::new().await;
    let mut started = start(&f, f.mode.clone());
    started
        .runner
        .lock()
        .approved_domains
        .insert("wide.example".into());
    started.failing.store(true, Ordering::SeqCst);
    assert!(started.runner.confine_network().is_err());
    assert!(
        started
            .runner
            .lock()
            .approved_domains
            .contains("wide.example")
    );
    assert_eq!(
        ask(&mut started, "r1", "other.example")["error"]["code"],
        "network_confined"
    );
    started.failing.store(false, Ordering::SeqCst);
    started.runner.confine_network().unwrap();
    assert!(started.runner.lock().approved_domains.is_empty());
}

/// Nor is a folder of the host: no card, and nothing recorded.
#[tokio::test]
async fn pot_work_cannot_ask_for_a_folder() {
    let f = Fixture::new().await;
    let mut started = start(&f, f.mode.clone());
    started.runner.confine_network().unwrap();
    let message = json!({ "type": "sandbox_request", "id": "r1", "op": "folder",
        "args": { "path": "~", "reason": "look around" } });
    started
        .runner
        .handle_sandbox(message.as_object().unwrap())
        .unwrap();
    let line = started.lines.recv().await.unwrap().line;
    let reply: Value = serde_json::from_str(&line).unwrap();
    assert_eq!(reply["error"]["code"], "folder_confined", "{reply}");
    assert!(started.runner.lock().node_dialogs.is_empty());
}

/// A request the user is asked about when the session becomes a pot's work
/// is not applied, even if the user then allows it.
#[tokio::test]
async fn an_approval_pending_at_confinement_is_not_applied() {
    let f = Fixture::new().await;
    let mut started = start(&f, f.mode.clone());
    let message = json!({ "type": "sandbox_request", "id": "r1", "op": "network",
        "args": { "domains": ["wide.example"], "reason": "fetch the docs" } });
    started
        .runner
        .handle_sandbox(message.as_object().unwrap())
        .unwrap();
    let dialog = loop {
        let id = started.runner.lock().node_dialogs.keys().next().cloned();
        if let Some(id) = id {
            break id;
        }
        tokio::time::sleep(Duration::from_millis(5)).await;
    };
    started.runner.confine_network().unwrap();
    let answer = started.runner.lock().node_dialogs.remove(&dialog).unwrap();
    answer.send(true).unwrap();
    let reply = loop {
        let line = tokio::time::timeout(Duration::from_secs(5), started.lines.recv())
            .await
            .expect("an answer")
            .unwrap()
            .line;
        let value: Value = serde_json::from_str(&line).unwrap();
        if value["type"] == "sandbox_response" {
            break value;
        }
    };
    assert_eq!(reply["error"]["code"], "network_confined", "{reply}");
    assert!(started.runner.lock().approved_domains.is_empty());
    assert_eq!(
        *started.applied.lock().unwrap(),
        ["narrowed:allowed.example:443"]
    );
}

/// A session recorded as a pot's work while its runner started (with the
/// default network) is narrowed once the runner is registered; a plain
/// session is not.
#[tokio::test]
async fn a_runner_started_before_its_record_is_narrowed_when_registered() {
    let f = Fixture::new().await;
    let started = start(&f, f.mode.clone());
    started.runner.confine_if_pot_work();
    assert!(started.applied.lock().unwrap().is_empty());
    crate::pot_gate::record_instruction(&f.node.db.lock(), &f.current, None).unwrap();
    started.runner.confine_if_pot_work();
    assert_eq!(
        *started.applied.lock().unwrap(),
        ["narrowed:allowed.example:443"]
    );
}

/// When the sandbox cannot take the narrower network, the agent is
/// stopped (fail closed) instead of going on with the wider one.
#[tokio::test]
async fn an_agent_whose_network_cannot_be_narrowed_is_stopped() {
    let f = Fixture::new().await;
    let started = start(&f, f.mode.clone());
    let errors = Arc::new(Mutex::new(Vec::new()));
    let seen = errors.clone();
    let _subscription = f.node.events.subscribe_all(Arc::new(move |event| {
        if event.kind == "runner_error" {
            seen.lock().unwrap().push(event.data.clone());
        }
    }));
    crate::pot_gate::record_instruction(&f.node.db.lock(), &f.current, None).unwrap();
    started.failing.store(true, Ordering::SeqCst);
    started.runner.confine_if_pot_work();
    let errors = errors.lock().unwrap();
    assert_eq!(errors.len(), 1, "{errors:?}");
    assert!(
        errors[0].to_string().contains("could not be narrowed"),
        "{errors:?}"
    );
}

/// A request to the command domain route, as the Gateway sends it for `user`.
async fn put_domains(f: &Fixture, user: &str, body: Value) -> u16 {
    let request = pirc_protocol::NodeHttpRequest {
        method: pirc_protocol::HttpMethod::Put,
        url: "/api/pot-command-domains".into(),
        user: user.into(),
        payload: Some(body),
        body_base64: None,
        content_type: None,
    };
    f.node.router.handle(&f.node, request).await.status
}

/// The Gateway telling the node `user`'s list.
async fn tell(f: &Fixture, user: &str, revision: i64, domains: &[&str]) -> u16 {
    put_domains(f, user, json!({ "revision": revision, "domains": domains })).await
}

/// What the manager does once a start finished.
fn register(f: &Fixture, started: &Started) {
    f.node
        .runners
        .lock()
        .runners
        .insert(f.current.clone(), started.runner.clone());
}

/// A pot's sandbox, prepared with the owner's `docs.example.com` beside the
/// configured `kept.example.com`.
fn start_pot(f: &Fixture, mode: pirc_protocol::Mode) -> Started {
    let mut policy = SessionPolicy::default();
    let domains: Vec<String> = vec!["kept.example.com:443".into(), "docs.example.com:443".into()];
    policy.network.allowed_domains = domains.clone();
    policy.network.pot_work_domains = domains;
    policy.network.command.added = vec!["docs.example.com:443".into()];
    policy.network.command.listed = true;
    start_with(f, mode, policy)
}

/// The fixture session's user, whose list its sandbox follows.
const OWNER: &str = "alice";

/// Keeps what each agent start asked to be prepared, and prepares nothing.
struct Asked(Arc<Mutex<Vec<crate::sandbox::PrepareInput>>>);

impl crate::sandbox::Sandbox for Asked {
    fn check(&self) -> crate::sandbox::BoxFuture<'_, crate::sandbox::SandboxStatus> {
        Box::pin(async {
            crate::sandbox::SandboxStatus::Active {
                description: "records".into(),
            }
        })
    }
    fn prepare(
        &self,
        input: crate::sandbox::PrepareInput,
    ) -> crate::sandbox::BoxFuture<'_, ApiResult<Prepared>> {
        self.0.lock().unwrap().push(input);
        Box::pin(async { Err(ApiError::internal()) })
    }
    fn prepare_readonly(
        &self,
        _: crate::sandbox::ReadonlyInput,
    ) -> crate::sandbox::BoxFuture<'_, ApiResult<Prepared>> {
        Box::pin(async { Err(ApiError::internal()) })
    }
}

/// An agent's sandbox is prepared with its session owner's list as it is when
/// it starts.
#[tokio::test]
async fn an_agent_starts_with_its_owners_command_domains() {
    let asked = Arc::new(Mutex::new(Vec::new()));
    let f = Fixture::with_sandbox(Arc::new(Asked(asked.clone()))).await;
    for (revision, domains) in [
        (1, vec!["docs.example.com"]),
        (2, vec!["docs.example.com", "*.example.org"]),
    ] {
        assert_eq!(tell(&f, OWNER, revision, &domains).await, 200);
        assert!(f.node.runners.ensure(&f.current).await.is_err());
        assert_eq!(
            asked.lock().unwrap().pop().unwrap().command_domains,
            domains
        );
    }
}

/// Removing a domain reaches the running agent: its sandbox keeps the rest,
/// and a `network` request for the removed one is refused. Adding it back
/// takes effect only when an agent starts.
#[tokio::test]
async fn a_removed_command_domain_is_taken_from_a_running_agent() {
    let f = Fixture::new().await;
    assert_eq!(tell(&f, OWNER, 1, &["docs.example.com"]).await, 200);
    // A pot's own session: its network is confined from the start.
    let mut mode = f.mode.clone();
    mode.pot = true;
    f.node.modes.write().unwrap().insert(
        pirc_protocol::mode::ModeId::new("directory").unwrap(),
        mode.clone(),
    );
    let mut started = start_pot(&f, mode);
    register(&f, &started);

    // Still listed: nothing changes, and no connection is closed.
    assert_eq!(tell(&f, OWNER, 2, &["docs.example.com"]).await, 200);
    assert!(started.applied.lock().unwrap().is_empty());
    let answer = ask(&mut started, "r1", "docs.example.com");
    assert_eq!(answer["result"]["granted"], json!(["docs.example.com:443"]));

    assert_eq!(tell(&f, OWNER, 3, &["new.example.com"]).await, 200);
    assert_eq!(
        *started.applied.lock().unwrap(),
        ["narrowed:kept.example.com:443"]
    );
    for (id, domain) in [("r2", "docs.example.com"), ("r3", "new.example.com")] {
        assert_eq!(
            ask(&mut started, id, domain)["error"]["code"],
            "network_confined"
        );
    }

    started.applied.lock().unwrap().clear();
    assert_eq!(tell(&f, OWNER, 4, &["docs.example.com"]).await, 200);
    assert!(started.applied.lock().unwrap().is_empty());
    assert_eq!(
        ask(&mut started, "r4", "docs.example.com")["error"]["code"],
        "network_confined"
    );
    // The configured domain was never the owner's to remove.
    assert_eq!(
        ask(&mut started, "r5", "kept.example.com")["result"]["granted"],
        json!(["kept.example.com:443"])
    );
}

/// A session not yet a pot's work has no owner domain open: a removal closes
/// nothing, and the list it is narrowed to later leaves it out.
#[tokio::test]
async fn a_domain_removed_before_a_session_becomes_pot_work_stays_out() {
    let f = Fixture::new().await;
    assert_eq!(tell(&f, OWNER, 1, &["docs.example.com"]).await, 200);
    let mut policy = SessionPolicy::default();
    policy.network.allowed_domains = vec!["build.example.com".into()];
    policy.network.pot_work_domains = vec!["docs.example.com:443".into()];
    policy.network.command.added = vec!["docs.example.com:443".into()];
    let started = start_with(&f, f.mode.clone(), policy);
    register(&f, &started);
    assert_eq!(tell(&f, OWNER, 2, &[]).await, 200);
    assert!(started.applied.lock().unwrap().is_empty());
    started.runner.confine_network().unwrap();
    assert!(started.applied.lock().unwrap().is_empty());
    assert!(started.runner.network_confined());
    assert!(started.runner.prepared.pot_domains().is_empty());
}

/// A runner registered after the removal arrived (its sandbox was prepared
/// with the older list) loses the domain when it is registered.
#[tokio::test]
async fn a_domain_removed_while_an_agent_starts_is_taken_once_registered() {
    let f = Fixture::new().await;
    assert_eq!(tell(&f, OWNER, 1, &["docs.example.com"]).await, 200);
    let started = start_pot(&f, f.mode.clone());
    assert_eq!(tell(&f, OWNER, 2, &[]).await, 200);
    assert!(started.applied.lock().unwrap().is_empty());
    // What the start does once the runner is registered.
    started.runner.keep_command_domains();
    assert_eq!(
        *started.applied.lock().unwrap(),
        ["narrowed:kept.example.com:443"]
    );
}

/// When the sandbox cannot take a removal, the agent is stopped.
#[tokio::test]
async fn an_agent_that_keeps_a_removed_domain_is_stopped() {
    let f = Fixture::new().await;
    assert_eq!(tell(&f, OWNER, 1, &["docs.example.com"]).await, 200);
    let started = start_pot(&f, f.mode.clone());
    register(&f, &started);
    let errors = Arc::new(Mutex::new(Vec::new()));
    let seen = errors.clone();
    let _subscription = f.node.events.subscribe_all(Arc::new(move |event| {
        if event.kind == "runner_error" {
            seen.lock().unwrap().push(event.data.clone());
        }
    }));
    started.failing.store(true, Ordering::SeqCst);
    assert_eq!(tell(&f, OWNER, 2, &[]).await, 200);
    let errors = errors.lock().unwrap();
    assert_eq!(errors.len(), 1, "{errors:?}");
    assert!(
        errors[0]
            .to_string()
            .contains("could not be taken from this agent's network"),
        "{errors:?}"
    );
}

/// Only a user of the node has a list, and the request is exact.
#[tokio::test]
async fn the_command_domain_route_takes_only_a_users_whole_list() {
    let f = Fixture::new().await;
    assert_eq!(tell(&f, "stranger@example.com", 1, &[]).await, 403);
    assert_eq!(tell(&f, OWNER, 0, &[]).await, 400);
    for body in [
        json!({ "revision": 1 }),
        json!({ "domains": [] }),
        json!({ "revision": 1, "domains": "a.example.com" }),
        json!({ "revision": 1, "domains": [], "owner": "other" }),
    ] {
        assert_eq!(put_domains(&f, OWNER, body.clone()).await, 400, "{body}");
    }
    // What is not a public domain never reaches a sandbox.
    assert_eq!(
        tell(
            &f,
            OWNER,
            1,
            &["127.0.0.1", "localhost", "*.com", "ok.example.com"]
        )
        .await,
        200
    );
    assert_eq!(f.node.command_domains.of(Some(OWNER)), ["ok.example.com"]);
}
