//! What the node refuses a conversation that runs Antigravity
//! (`crate::antigravity`): pots, delivered work and branching; and what it is
//! started with and asked about.
use super::super::Delivery;
use super::*;
use crate::external::External;
use crate::store::Store;
use crate::workspace_memory::tests::Fixture;

fn session(f: &Fixture) -> String {
    let dir = f.node.config.sessions_dir.join("antigravity");
    std::fs::create_dir_all(&dir).unwrap();
    f.node
        .db
        .lock()
        .create_session("repo", dir.to_str().unwrap(), "alice")
        .unwrap()
        .id
}

fn runs(f: &Fixture, id: &str) -> bool {
    crate::antigravity::runs(
        &f.node
            .db
            .lock()
            .get_session(id)
            .unwrap()
            .private_session_path,
    )
}

#[tokio::test]
async fn it_is_chosen_only_for_new_work_conversations() {
    let f = Fixture::new().await;
    let id = session(&f);
    assert!(!runs(&f, &id));
    External::Antigravity.choose(&f.node, &id).unwrap();
    // A repeated first send changes nothing.
    External::Antigravity.choose(&f.node, &id).unwrap();
    assert!(runs(&f, &id));

    // The fixture's session already talks to another model.
    f.node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let mut store = pirc_agent::session_store::SessionStore::open(f.dir.clone(), "/").unwrap();
    store
        .append(pirc_agent::session_store::EntryData::Message(
            pirc_protocol::Message::User {
                content: pirc_protocol::UserContent::Text("hello".into()),
                timestamp: 1,
            },
        ))
        .unwrap();
    assert_eq!(
        External::Antigravity
            .choose(&f.node, &f.current)
            .unwrap_err()
            .code,
        "antigravity_unavailable"
    );

    // A pot's work never runs it.
    let pot = session_named(&f, "pot-work");
    let details = serde_json::json!({ "trust": "clean", "trustPreset": "standard" });
    crate::pot_gate::record_instruction(&f.node.db.lock(), &pot, details.as_object()).unwrap();
    assert!(External::Antigravity.choose(&f.node, &pot).is_err());
    assert!(!runs(&f, &pot));
}

fn session_named(f: &Fixture, name: &str) -> String {
    let dir = f.node.config.sessions_dir.join(name);
    std::fs::create_dir_all(&dir).unwrap();
    f.node
        .db
        .lock()
        .create_session("repo", dir.to_str().unwrap(), "alice")
        .unwrap()
        .id
}

#[tokio::test]
async fn nothing_is_delivered_to_it_and_it_is_not_branched() {
    let f = Fixture::new().await;
    let id = session(&f);
    External::Antigravity.choose(&f.node, &id).unwrap();
    let delivery = Delivery {
        custom_type: "scheduled".into(),
        content: "wake".into(),
        details: None,
        role: None,
        model: None,
        thinking: None,
        upload_ids: Vec::new(),
    };
    let error = f.node.runners.deliver(&id, &delivery).await.unwrap_err();
    assert_eq!(error.code, "antigravity_unsupported");
    assert!(f.node.runners.get(&id).is_none());

    let row = f.node.db.lock().get_session(&id).unwrap();
    let (stdin, mut lines) = mpsc::unbounded_channel();
    let runner = Arc::new(Runner {
        node: Arc::downgrade(&f.node),
        session_id: id.clone(),
        workspace: f.node.db.lock().get_workspace("repo").unwrap(),
        mode: f.mode.clone(),
        epoch: row.runner_epoch,
        pid: None,
        prepared: Prepared::new(
            PathBuf::new(),
            vec![],
            vec![(
                pirc_agent::antigravity::PROGRAM_ENV.to_owned(),
                "/agy".to_owned(),
            )],
            Default::default(),
            vec![],
            None,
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
    let error = f
        .node
        .runners
        .change_branch(&f.node, runner, "entry", None, ("phone", 1), "command")
        .await
        .err()
        .unwrap();
    assert_eq!(error.code, "antigravity_unsupported");
    assert!(lines.try_recv().is_err());
}

/// The sign-in is asked about only when no conversation of the node runs
/// Antigravity; meanwhile the last answer stands.
#[tokio::test]
async fn its_state_is_not_asked_beside_a_conversation_that_runs_it() {
    let f = Fixture::new().await;
    let id = session(&f);
    External::Antigravity.choose(&f.node, &id).unwrap();
    assert!(!crate::antigravity::busy(&f.node).unwrap());
    f.node.db.lock().create_run(&id).unwrap();
    assert!(crate::antigravity::busy(&f.node).unwrap());
}
