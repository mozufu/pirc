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
}

struct Started {
    runner: Arc<Runner>,
    lines: mpsc::UnboundedReceiver<Outbound>,
    applied: Arc<Mutex<Vec<String>>>,
    failing: Arc<AtomicBool>,
}

fn start(f: &Fixture, mode: pirc_protocol::Mode) -> Started {
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let applied = Arc::new(Mutex::new(Vec::new()));
    let failing = Arc::new(AtomicBool::new(false));
    let mut policy = SessionPolicy::default();
    policy.network.allowed_domains = vec!["allowed.example".into()];
    let (stdin, lines) = mpsc::unbounded_channel();
    let runner = Arc::new(Runner {
        node: Arc::downgrade(&f.node),
        session_id: row.id.clone(),
        workspace: f.node.db.lock().get_workspace(&row.workspace_id).unwrap(),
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
        exited: watch::channel(false).0,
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
    assert!(started.applied.lock().unwrap().is_empty());
    assert!(started.runner.lock().approved_domains.is_empty());
    assert!(started.runner.network_confined());
    // A further request is refused without asking the user; the allowlist
    // itself still answers.
    let answer = ask(&mut started, "r1", "wide.example");
    assert_eq!(answer["ok"], json!(false), "{answer}");
    assert_eq!(answer["error"]["code"], "network_confined");
    assert!(started.runner.lock().sandbox_requests.is_empty());
    let answer = ask(&mut started, "r2", "allowed.example");
    assert_eq!(answer["result"]["granted"], json!(["allowed.example"]));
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
    assert!(started.applied.lock().unwrap().is_empty());
}
