//! Exercise command locking and persisted outcomes through the real manager.
//! The fake process answers RPC lines; no sandbox or external provider runs.
use super::super::{CommandPayload, Delivery, DeliveryModel, InitialSettings};
use super::*;
use crate::store::{CommandStatus, RunStatus, Store};
use crate::workspace_memory::tests::Fixture;

fn register(f: &Fixture) -> (Arc<Runner>, mpsc::UnboundedReceiver<Outbound>) {
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let (stdin, lines) = mpsc::unbounded_channel();
    let runner = Arc::new(Runner {
        node: Arc::downgrade(&f.node),
        session_id: row.id.clone(),
        workspace: f.node.db.lock().session_workspace(&row).unwrap(),
        mode: f.mode.clone(),
        epoch: row.runner_epoch,
        pid: None,
        prepared: Prepared::new(
            PathBuf::new(),
            vec![],
            vec![],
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
    f.node.runners.lock().runners.insert(row.id, runner.clone());
    (runner, lines)
}

/// Registers a runner whose agent is the real process `pid` (a process-group
/// leader); the caller answers or leaves its RPC lines unanswered.
fn register_process(f: &Fixture, pid: u32) -> (Arc<Runner>, mpsc::UnboundedReceiver<Outbound>) {
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let (stdin, lines) = mpsc::unbounded_channel();
    let runner = Arc::new(Runner {
        node: Arc::downgrade(&f.node),
        session_id: row.id.clone(),
        workspace: f.node.db.lock().session_workspace(&row).unwrap(),
        mode: f.mode.clone(),
        epoch: row.runner_epoch,
        pid: Some(pid),
        prepared: Prepared::new(
            PathBuf::new(),
            vec![],
            vec![],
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
        reaped: AtomicBool::new(false),
        ended: AtomicBool::new(false),
        exited: watch::channel(false).0,
        life: Default::default(),
    });
    f.node.runners.lock().runners.insert(row.id, runner.clone());
    (runner, lines)
}

fn receive(f: &Fixture, id: &str, payload: &CommandPayload) {
    let json = serde_json::to_value(payload).unwrap();
    f.node
        .db
        .lock()
        .receive_command(id, &f.current, &crate::util::payload_hash(&json), &json)
        .unwrap();
}
async fn next(lines: &mut mpsc::UnboundedReceiver<Outbound>) -> Value {
    let line = tokio::time::timeout(Duration::from_secs(2), lines.recv())
        .await
        .unwrap()
        .unwrap();
    serde_json::from_str(&line.line).unwrap()
}
fn answer(runner: &Arc<Runner>, request: &Value, body: Value) {
    let mut reply = body;
    reply["type"] = json!("response");
    reply["id"] = request["id"].clone();
    runner.handle_value(reply).unwrap();
}

/// A conversation that is opened is read once for each change of its record.
#[tokio::test]
async fn opening_a_conversation_reads_its_record_once_for_each_change() {
    use pirc_agent::session_store::{SessionStore, record_reads};
    let f = Fixture::new().await;
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let dir = PathBuf::from(&row.private_session_path);
    let mut store = SessionStore::open(dir, "/w").unwrap();
    let mut say = |text: &str| {
        store
            .append(pirc_agent::session_store::EntryData::Message(
                pirc_protocol::Message::User {
                    content: pirc_protocol::UserContent::Text(text.into()),
                    timestamp: 1,
                },
            ))
            .unwrap();
    };
    let open = |lines: Option<(Arc<Runner>, mpsc::UnboundedReceiver<Outbound>)>| {
        let node = f.node.clone();
        let request = crate::router::Request {
            method: pirc_protocol::HttpMethod::Get,
            path: String::new(),
            query: Vec::new(),
            params: vec![("id".into(), f.current.clone())],
            user: "alice".into(),
            body: crate::router::Body::Json(json!({})),
        };
        async move {
            let before = record_reads();
            let snapshot = crate::app::snapshot(node, request);
            let answered = async {
                match lines {
                    Some((runner, mut lines)) => {
                        let asked = next(&mut lines).await;
                        assert_eq!(asked["type"], "get_state");
                        answer(&runner, &asked, json!({"success": true, "data": {}}));
                        Some(runner)
                    }
                    None => None,
                }
            };
            let (response, runner) = tokio::join!(snapshot, answered);
            let body = response.unwrap().body.unwrap();
            let history = body["history"].as_array().unwrap().len();
            (history, record_reads() - before, runner)
        }
    };

    say("one");
    let (history, reads, _) = open(None).await;
    assert_eq!((history, reads), (1, 1));
    assert_eq!(open(None).await.1, 0, "unchanged: nothing is read");

    say("two");
    let (history, reads, runner) = open(Some(register(&f))).await;
    assert_eq!((history, reads), (2, 1));
    runner.unwrap().exit(Some(0), None);
    f.node.close().await;
}

/// A request to the agent takes the store to check admission, but it must not
/// wait for the lifecycle lock while holding the store: a memory operation
/// holds the lifecycle lock and then takes the store. The probe locks the
/// store while the request is held on the lifecycle lock; the test releases
/// the lock and finishes the request before asserting.
#[tokio::test]
async fn request_does_not_hold_the_store_while_waiting_for_the_lifecycle_lock() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lifecycle = runner.lock();
    let (started, started_rx) = std::sync::mpsc::channel();
    let (finished, finished_rx) = std::sync::mpsc::channel();
    let worker = runner.clone();
    let thread = std::thread::spawn(move || {
        let rt = tokio::runtime::Builder::new_current_thread()
            .build()
            .expect("setup: a runtime");
        let _ = started.send(());
        let mut command = Map::new();
        command.insert("type".into(), json!("set_thinking_level"));
        command.insert("level".into(), json!("low"));
        let answer = rt.block_on(worker.request(command));
        let _ = finished.send(answer.is_ok());
    });
    started_rx
        .recv_timeout(Duration::from_secs(2))
        .expect("setup: the request thread starts");
    std::thread::sleep(Duration::from_millis(100));
    let (probe, probe_rx) = std::sync::mpsc::channel();
    let node = f.node.clone();
    let probe_thread = std::thread::spawn(move || {
        let _store = node.db.lock();
        let _ = probe.send(());
    });
    let store_free = probe_rx.recv_timeout(Duration::from_secs(2)).is_ok();
    drop(lifecycle);
    let request = next(&mut lines).await;
    assert_eq!(request["type"], "set_thinking_level");
    answer(&runner, &request, json!({"success": true}));
    let request_finished = finished_rx
        .recv_timeout(Duration::from_secs(2))
        .unwrap_or(false);
    thread.join().unwrap();
    probe_thread.join().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
    assert!(
        store_free,
        "a request to the agent waits for the lifecycle lock while holding the store"
    );
    assert!(request_finished, "setup: the request did not finish");
}

/// Whether an agent runs is asked by callers that hold the store, so the answer
/// must not wait for the lifecycle lock: its holder may be waiting for the
/// store, and both would wait for each other forever.
#[tokio::test]
async fn whether_an_agent_runs_is_answered_under_the_store_lock() {
    let f = Fixture::new().await;
    let (runner, _lines) = register(&f);
    let lifecycle = runner.lock();
    let (answered, answered_rx) = std::sync::mpsc::channel();
    let (node, asked) = (f.node.clone(), runner.clone());
    let thread = std::thread::spawn(move || {
        let _store = node.db.lock();
        let _ = answered.send(asked.alive());
    });
    let answer = answered_rx.recv_timeout(Duration::from_secs(2));
    drop(lifecycle);
    thread.join().unwrap();
    runner.exit(Some(0), None);
    assert!(!runner.alive());
    f.node.close().await;
    assert_eq!(
        answer,
        Ok(true),
        "the question waits for the lifecycle lock"
    );
}

/// A request waiting for the store must not hold the lifecycle lock: a
/// forwarded operation or teardown that only needs the lifecycle lock stays
/// reachable while the store is busy.
#[tokio::test]
async fn request_waiting_for_the_store_does_not_hold_the_lifecycle_lock() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let store = f.node.db.lock();
    let (started, started_rx) = std::sync::mpsc::channel();
    let (finished, finished_rx) = std::sync::mpsc::channel();
    let worker = runner.clone();
    let thread = std::thread::spawn(move || {
        let rt = tokio::runtime::Builder::new_current_thread()
            .build()
            .expect("setup: a runtime");
        let _ = started.send(());
        let mut command = Map::new();
        command.insert("type".into(), json!("set_thinking_level"));
        command.insert("level".into(), json!("low"));
        let answer = rt.block_on(worker.request(command));
        let _ = finished.send(answer.is_ok());
    });
    started_rx
        .recv_timeout(Duration::from_secs(2))
        .expect("setup: the request thread starts");
    std::thread::sleep(Duration::from_millis(100));
    let lifecycle_free = match runner.inner.try_lock() {
        Ok(guard) => {
            drop(guard);
            true
        }
        Err(std::sync::TryLockError::Poisoned(guard)) => {
            drop(guard);
            true
        }
        Err(std::sync::TryLockError::WouldBlock) => false,
    };
    drop(store);
    let request = next(&mut lines).await;
    assert_eq!(request["type"], "set_thinking_level");
    answer(&runner, &request, json!({"success": true}));
    let request_finished = finished_rx
        .recv_timeout(Duration::from_secs(2))
        .unwrap_or(false);
    thread.join().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
    assert!(
        lifecycle_free,
        "a request waiting for the store holds the runner's lifecycle lock"
    );
    assert!(request_finished, "setup: the request did not finish");
}

/// A command that queues its RPC directly follows the same invariant: it does
/// not wait for the lifecycle lock while holding the store, and its admission
/// check and enqueue share the store lock. The test holds the lifecycle lock
/// after the command's authority check and probes the store; it releases the
/// lock and finishes the command before asserting.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn command_dispatch_does_not_hold_the_store_while_waiting_for_the_lifecycle_lock() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::Steer {
        message: "next".into(),
        upload_ids: None,
    };
    receive(&f, "steer", &payload);
    let binding = json!({"version":1,"execution":{"generation":7}});
    crate::command_environment::record(&f.node.db.lock(), "steer", Some(&binding), false).unwrap();
    let mut link = f.node.link.open();
    f.node.link.set_registered(link.id);
    f.node.agent_gateway.connect();
    let dispatch = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "steer",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let answer_authority = |request: &Value| {
        f.node.agent_gateway.receive(
            request["requestId"].as_str().unwrap(),
            200,
            Some(json!({"result":{"commandId":"steer","binding":binding}})),
        );
    };
    let first = tokio::time::timeout(Duration::from_secs(2), link.recv())
        .await
        .unwrap()
        .unwrap();
    link.written(&first);
    let first: Value = serde_json::from_str(&first).unwrap();
    assert_eq!(first["type"], "agent_request");
    assert_eq!(first["op"], "command.authority");
    answer_authority(&first);
    let second = tokio::time::timeout(Duration::from_secs(2), link.recv())
        .await
        .unwrap()
        .unwrap();
    link.written(&second);
    let second: Value = serde_json::from_str(&second).unwrap();
    assert_eq!(second["type"], "agent_request");
    assert_eq!(second["op"], "command.authority");
    // The dispatch has passed ensure and is waiting for this answer before it
    // reaches admission and enqueue.
    let lifecycle = runner.lock();
    answer_authority(&second);
    std::thread::sleep(Duration::from_millis(100));
    let (probe, probe_rx) = std::sync::mpsc::channel();
    let node = f.node.clone();
    let probe_thread = std::thread::spawn(move || {
        let _store = node.db.lock();
        let _ = probe.send(());
    });
    let store_free = probe_rx.recv_timeout(Duration::from_secs(2)).is_ok();
    drop(lifecycle);
    let request = next(&mut lines).await;
    assert_eq!(request["type"], "steer");
    answer(&runner, &request, json!({"success": true}));
    dispatch.await.unwrap().unwrap();
    probe_thread.join().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
    assert!(
        store_free,
        "a command waits for the lifecycle lock while holding the store"
    );
}

#[tokio::test]
async fn stop_overtakes_pending_admission_and_unknown_receipt_stays_deduplicated() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::Prompt {
        message: "first".into(),
        upload_ids: None,
    };
    receive(&f, "first-send", &payload);
    let send = {
        let node = f.node.clone();
        let session = f.current.clone();
        let payload = payload.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "first-send",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let prompt = next(&mut lines).await;
    assert_eq!(prompt["type"], "prompt");
    assert!(!send.is_finished());
    assert_eq!(
        f.node.db.lock().get_command("first-send").unwrap().status,
        CommandStatus::Dispatched
    );
    let settings = CommandPayload::SetThinking {
        level: "low".into(),
    };
    receive(&f, "settings", &settings);
    let change = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "settings",
                    &settings,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    receive(&f, "stop", &CommandPayload::Stop);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "stop",
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(&runner, &clear, json!({"success":true}));
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    answer(&runner, &abort, json!({"success":true}));
    stop.await.unwrap().unwrap();
    assert!(!send.is_finished());
    answer(
        &runner,
        &prompt,
        json!({"success":false,"errorCode":"admission_outcome_unknown","error":"inspect before retrying"}),
    );
    send.await.unwrap().unwrap();
    let settings = next(&mut lines).await;
    assert_eq!(settings["type"], "set_thinking_level");
    answer(&runner, &settings, json!({"success":true}));
    change.await.unwrap().unwrap();
    let json = serde_json::to_value(&payload).unwrap();
    let (row, duplicate) = f
        .node
        .db
        .lock()
        .receive_command(
            "first-send",
            &f.current,
            &crate::util::payload_hash(&json),
            &json,
        )
        .unwrap();
    assert!(duplicate);
    assert_eq!(row.status, CommandStatus::OutcomeUnknown);
    assert!(lines.try_recv().is_err());
    assert_eq!(
        f.node.db.lock().get_command("stop").unwrap().status,
        CommandStatus::Accepted
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn dropping_an_admission_answer_is_unknown_even_with_a_live_runner() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::Prompt {
        message: "first".into(),
        upload_ids: None,
    };
    receive(&f, "first-send", &payload);
    let send = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "first-send",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let prompt = next(&mut lines).await;
    runner.lock().pending.remove(prompt["id"].as_str().unwrap());
    assert!(runner.alive());
    send.await.unwrap().unwrap();
    assert_eq!(
        f.node.db.lock().get_command("first-send").unwrap().status,
        CommandStatus::OutcomeUnknown
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn runner_exit_during_admission_keeps_the_unknown_receipt() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::Prompt {
        message: "written before the runner died".into(),
        upload_ids: None,
    };
    receive(&f, "written-then-crash", &payload);
    let send = {
        let node = f.node.clone();
        let session = f.current.clone();
        let payload = payload.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "written-then-crash",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let prompt = next(&mut lines).await;
    assert_eq!(prompt["type"], "prompt");
    assert_eq!(
        f.node
            .db
            .lock()
            .get_command("written-then-crash")
            .unwrap()
            .status,
        CommandStatus::Dispatched
    );
    runner.exit(None, Some("SIGKILL".into()));
    // The caller reads the durable receipt rather than mistaking the dead
    // runner's error for a refusal.
    let answer = send.await.unwrap().unwrap();
    assert!(answer.is_empty());
    let row = f.node.db.lock().get_command("written-then-crash").unwrap();
    assert_eq!(row.status, CommandStatus::OutcomeUnknown);
    assert!(
        row.error
            .as_deref()
            .is_some_and(|error| error.contains("SIGKILL"))
    );
    let raw = serde_json::to_value(&payload).unwrap();
    let (duplicate, is_duplicate) = f
        .node
        .db
        .lock()
        .receive_command(
            "written-then-crash",
            &f.current,
            &crate::util::payload_hash(&raw),
            &raw,
        )
        .unwrap();
    assert!(is_duplicate);
    assert_eq!(duplicate.status, CommandStatus::OutcomeUnknown);
    assert!(lines.try_recv().is_err());
    f.node.close().await;
}

#[tokio::test]
async fn runner_exit_during_non_admission_command_keeps_the_explicit_api_error() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::SetThinking {
        level: "high".into(),
    };
    receive(&f, "thinking-then-crash", &payload);
    let send = {
        let node = f.node.clone();
        let session = f.current.clone();
        let payload = payload.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "thinking-then-crash",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let rpc = next(&mut lines).await;
    assert_eq!(rpc["type"], "set_thinking_level");
    runner.exit(None, Some("SIGKILL".into()));
    let error = send.await.unwrap().unwrap_err();
    assert_eq!(error.code, "runner_unavailable");
    assert!(error.message.contains("SIGKILL"));
    assert_eq!(
        f.node
            .db
            .lock()
            .get_command("thinking-then-crash")
            .unwrap()
            .status,
        CommandStatus::OutcomeUnknown
    );
    f.node.close().await;
}

#[tokio::test]
async fn uncertain_host_stop_keeps_the_explicit_api_error() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    f.node
        .db
        .lock()
        .execute(
            "INSERT INTO host_command_runs(id,session_id,workspace_id,runner_epoch,incarnation,request_id,state,created_at,updated_at) VALUES('old-host',?1,'repo',0,'previous-incarnation','request','running',1,1)",
            [&f.current],
        )
        .unwrap();
    receive(&f, "stop-with-host", &CommandPayload::Stop);
    let send = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "stop-with-host",
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", 1),
                )
                .await
        })
    };
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(&runner, &clear, json!({"success":true}));
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    answer(&runner, &abort, json!({"success":true}));
    let error = send.await.unwrap().unwrap_err();
    assert_eq!(error.code, "host_stop_unconfirmed");
    let row = f.node.db.lock().get_command("stop-with-host").unwrap();
    assert_eq!(row.status, CommandStatus::OutcomeUnknown);
    assert!(
        row.error
            .as_deref()
            .is_some_and(|error| error.contains("host command"))
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

fn initial(f: &Fixture) -> (CommandPayload, InitialSettings, i64) {
    let payload = CommandPayload::Prompt {
        message: "immutable first text".into(),
        upload_ids: Some(vec![]),
    };
    receive(f, "initial-send", &payload);
    let db = f.node.db.lock();
    db.execute("INSERT INTO session_creations(owner_user,operation_id,workspace_id,submission_hash,session_id,state,created_at) VALUES('alice','creation-1','repo',?1,?2,'ready',1)",rusqlite::params!["a".repeat(64),f.current]).unwrap();
    db.execute("INSERT INTO creation_initial_admissions(owner_user,operation_id,session_id,command_id,input_hash,created_at,updated_at) VALUES('alice','creation-1',?1,'initial-send','hash',1,1)",[&f.current]).unwrap();
    let lease = db
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    (
        payload,
        InitialSettings {
            provider: "fake".into(),
            model_id: "frozen-model".into(),
            thinking: pirc_protocol::ThinkingLevel::Low,
        },
        lease.generation,
    )
}
#[tokio::test]
async fn initial_settings_and_message_share_one_serialized_admission() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (payload, settings, generation) = initial(&f);
    let node = f.node.clone();
    let session = f.current.clone();
    let send = tokio::spawn(async move {
        node.runners
            .dispatch_initial(
                &session,
                "initial-send",
                &payload,
                "alice",
                ("phone", generation),
                &settings,
            )
            .await
    });
    let model = next(&mut lines).await;
    assert_eq!(model["type"], "set_model");
    assert_eq!(model["modelId"], "frozen-model");
    assert!(lines.try_recv().is_err());
    answer(&runner, &model, json!({"success":true}));
    let thinking = next(&mut lines).await;
    assert_eq!(thinking["type"], "set_thinking_level");
    assert_eq!(thinking["level"], "low");
    answer(&runner, &thinking, json!({"success":true}));
    let prompt = next(&mut lines).await;
    assert_eq!(prompt["type"], "prompt");
    assert_eq!(prompt["message"], "immutable first text");
    answer(&runner, &prompt, json!({"success":true}));
    send.await.unwrap().unwrap();
    assert_eq!(
        f.node.db.lock().get_command("initial-send").unwrap().status,
        CommandStatus::Accepted
    );
    assert!(
        crate::session_creation::admission::require_generic(&f.node.db.lock(), &f.current).is_ok()
    );
    assert!(lines.try_recv().is_err());
    runner.exit(Some(0), None);
    f.node.close().await;
}
#[tokio::test]
async fn stop_during_initial_configuration_permanently_prevents_the_prompt_from_being_queued() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (payload, settings, generation) = initial(&f);
    let node = f.node.clone();
    let session = f.current.clone();
    let send = tokio::spawn(async move {
        node.runners
            .dispatch_initial(
                &session,
                "initial-send",
                &payload,
                "alice",
                ("phone", generation),
                &settings,
            )
            .await
    });
    let model = next(&mut lines).await;
    assert_eq!(model["type"], "set_model");
    crate::session_creation::admission::request_stop(&f.node.db.lock(), &f.current, "alice")
        .unwrap();
    answer(&runner, &model, json!({"success":true}));
    assert!(send.await.unwrap().is_err());
    assert_eq!(
        f.node.db.lock().get_command("initial-send").unwrap().status,
        CommandStatus::Rejected
    );
    assert!(lines.try_recv().is_err());
    assert!(
        crate::session_creation::admission::require_sendable(
            &f.node.db.lock(),
            &f.current,
            "initial-send",
            "alice"
        )
        .is_err()
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn command_environment_is_rechecked_after_ensure_without_sending_stale_rpc() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::SetThinking {
        level: "high".into(),
    };
    receive(&f, "versioned", &payload);
    let binding = json!({"version":1,"execution":{"generation":7}});
    crate::command_environment::record(&f.node.db.lock(), "versioned", Some(&binding), false)
        .unwrap();
    let mut link = f.node.link.open();
    f.node.link.set_registered(link.id);
    f.node.agent_gateway.connect();
    let dispatch = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "versioned",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    for index in 0..2 {
        let text = tokio::time::timeout(Duration::from_secs(2), link.recv())
            .await
            .unwrap()
            .unwrap();
        link.written(&text);
        let request: Value = serde_json::from_str(&text).unwrap();
        assert_eq!(request["type"], "agent_request");
        assert_eq!(request["op"], "command.authority");
        assert_eq!(request["args"]["binding"], binding);
        let (status, body) = if index == 0 {
            (
                200,
                json!({"result":{"commandId":"versioned","binding":binding}}),
            )
        } else {
            (
                409,
                json!({"error":{"code":"stale_environment","message":"changed"}}),
            )
        };
        f.node
            .agent_gateway
            .receive(request["requestId"].as_str().unwrap(), status, Some(body));
    }
    assert_eq!(
        dispatch.await.unwrap().unwrap_err().code,
        "stale_environment"
    );
    assert!(lines.try_recv().is_err());
    assert_eq!(
        f.node.db.lock().get_command("versioned").unwrap().status,
        CommandStatus::Rejected
    );
    // Retrying the original receipt cannot turn it into newly admitted work.
    let raw = serde_json::to_value(CommandPayload::SetThinking {
        level: "high".into(),
    })
    .unwrap();
    assert!(
        f.node
            .db
            .lock()
            .receive_command(
                "versioned",
                &f.current,
                &crate::util::payload_hash(&raw),
                &raw
            )
            .unwrap()
            .1
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn unavailable_authority_rejects_before_start_without_sending_rpc() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::SetThinking {
        level: "high".into(),
    };
    receive(&f, "offline", &payload);
    crate::command_environment::record(
        &f.node.db.lock(),
        "offline",
        Some(&json!({"version":1})),
        false,
    )
    .unwrap();
    let error = f
        .node
        .runners
        .dispatch(
            &f.current,
            "offline",
            &payload,
            "alice",
            ("phone", lease.generation),
        )
        .await
        .unwrap_err();
    assert_eq!(error.code, "command_authority_unavailable");
    assert!(lines.try_recv().is_err());
    assert_eq!(
        f.node.db.lock().get_command("offline").unwrap().status,
        CommandStatus::Rejected
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn local_control_takeover_during_authority_roundtrip_never_sends_rpc() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::SetThinking {
        level: "high".into(),
    };
    receive(&f, "takeover", &payload);
    let binding = json!({"version":1,"execution":{"generation":7}});
    crate::command_environment::record(&f.node.db.lock(), "takeover", Some(&binding), false)
        .unwrap();
    let mut link = f.node.link.open();
    f.node.link.set_registered(link.id);
    f.node.agent_gateway.connect();
    let dispatch = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "takeover",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let text = tokio::time::timeout(Duration::from_secs(2), link.recv())
        .await
        .unwrap()
        .unwrap();
    link.written(&text);
    let request: Value = serde_json::from_str(&text).unwrap();
    assert_eq!(request["op"], "command.authority");
    // A takeover already reached Node, but the earlier Gateway reply is still in flight.
    let newer = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "web", true, 60_000)
        .unwrap();
    assert!(newer.generation > lease.generation);
    f.node.agent_gateway.receive(
        request["requestId"].as_str().unwrap(),
        200,
        Some(json!({"result":{"commandId":"takeover","binding":binding}})),
    );
    assert!(dispatch.await.unwrap().is_err());
    assert!(lines.try_recv().is_err());
    assert_eq!(
        f.node.db.lock().get_command("takeover").unwrap().status,
        CommandStatus::Rejected
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn corrupted_saved_attachment_is_rejected_before_admission_and_stays_deduplicated() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let upload = crate::store::UploadRow {
        id: "saved-image".into(),
        owner_user: "alice".into(),
        mime_type: "image/png".into(),
        byte_size: 4,
        storage_name: "saved-image.bin".into(),
        sha256: crate::util::sha256_hex(b"test"),
        kind: crate::store::UploadKind::Image,
        filename: Some("saved.png".into()),
        workspace_id: Some("repo".into()),
        session_id: Some(f.current.clone()),
    };
    f.node.db.lock().create_upload(&upload).unwrap();
    let source = f.node.config.uploads_dir.join(&upload.storage_name);
    std::fs::write(&source, b"evil").unwrap();
    for (id, payload) in [
        (
            "bad-prompt",
            CommandPayload::Prompt {
                message: "read image".into(),
                upload_ids: Some(vec![upload.id.clone()]),
            },
        ),
        (
            "bad-steer",
            CommandPayload::Steer {
                message: "read image".into(),
                upload_ids: Some(vec![upload.id.clone()]),
            },
        ),
        (
            "bad-follow-up",
            CommandPayload::FollowUp {
                message: "read image".into(),
                upload_ids: Some(vec![upload.id.clone()]),
            },
        ),
    ] {
        receive(&f, id, &payload);
        let error = f
            .node
            .runners
            .dispatch(
                &f.current,
                id,
                &payload,
                "alice",
                ("phone", lease.generation),
            )
            .await
            .unwrap_err();
        assert_eq!(error.code, "attachment_storage_unavailable");
        assert_eq!(
            f.node.db.lock().get_command(id).unwrap().status,
            CommandStatus::Rejected
        );
        assert!(lines.try_recv().is_err());
        // Repairing storage cannot turn a duplicate request into a new send.
        std::fs::write(&source, b"test").unwrap();
        let body = serde_json::to_value(&payload).unwrap();
        let (receipt, duplicate) = f
            .node
            .db
            .lock()
            .receive_command(id, &f.current, &crate::util::payload_hash(&body), &body)
            .unwrap();
        assert!(duplicate);
        assert_eq!(receipt.status, CommandStatus::Rejected);
        assert!(lines.try_recv().is_err());
        std::fs::write(&source, b"evil").unwrap();
    }
    let runs: i64 = f
        .node
        .db
        .lock()
        .query_row(
            "SELECT COUNT(*) FROM runs WHERE session_id=?",
            [&f.current],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(runs, 0);
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn transition_blocks_queued_input_and_late_approval_but_keeps_stop_available() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let first = CommandPayload::Prompt {
        message: "already sent".into(),
        upload_ids: None,
    };
    receive(&f, "before-transition", &first);
    let sending = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "before-transition",
                    &first,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let prompt = next(&mut lines).await;
    let queued = CommandPayload::Prompt {
        message: "must not execute".into(),
        upload_ids: None,
    };
    receive(&f, "queued-transition", &queued);
    let waiting = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "queued-transition",
                    &queued,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let interaction = {
        let db = f.node.db.lock();
        db.create_interaction(
            &f.current,
            runner.epoch(),
            "approve",
            "confirm",
            &Map::new(),
            crate::util::now_ms() + 60_000,
        )
        .unwrap()
    };
    let intent = crate::execution_fences::Intent {
        operation_id: "switch".into(),
        plan_hash: "a".repeat(64),
        expected_workspace_id: "repo".into(),
        expected_runner_epoch: runner.epoch(),
        preflight: None,
    };
    crate::execution_fences::accept(
        &f.node.db.lock(),
        "alice",
        &f.current,
        &intent,
        "phone",
        lease.generation,
    )
    .unwrap();
    assert_eq!(
        f.node
            .db
            .lock()
            .claim_interaction(
                &interaction.id,
                &f.current,
                runner.epoch(),
                &json!({"confirmed":true}),
                None
            )
            .unwrap_err()
            .code,
        "environment_transition_pending"
    );
    // Stop still overtakes the pending answer and can clear the old queue.
    receive(&f, "stop-transition", &CommandPayload::Stop);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "stop-transition",
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(&runner, &clear, json!({"success":true}));
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    answer(&runner, &abort, json!({"success":true}));
    stop.await.unwrap().unwrap();
    answer(&runner, &prompt, json!({"success":false,"error":"stopped"}));
    sending.await.unwrap().unwrap();
    assert_eq!(
        waiting.await.unwrap().unwrap_err().code,
        "environment_transition_pending"
    );
    assert_eq!(
        f.node
            .db
            .lock()
            .get_command("queued-transition")
            .unwrap()
            .status,
        CommandStatus::Rejected
    );
    assert!(lines.try_recv().is_err());
    // The final spawn boundary refuses even a direct stale prepared start.
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let error = spawn_child(
        &f.node,
        &row,
        &runner.workspace,
        &f.mode,
        &runner.prepared,
        None,
    )
    .unwrap_err();
    assert_eq!(error.code, "environment_transition_pending");
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn disconnected_drain_caller_does_not_abandon_or_duplicate_supervisor_shutdown() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let intent = crate::execution_fences::Intent {
        operation_id: "drain-reply-lost".into(),
        plan_hash: "a".repeat(64),
        expected_workspace_id: "repo".into(),
        expected_runner_epoch: runner.epoch(),
        preflight: None,
    };
    crate::execution_fences::accept(
        &f.node.db.lock(),
        "alice",
        &f.current,
        &intent,
        "phone",
        lease.generation,
    )
    .unwrap();
    let first = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            crate::execution_fences::drain(&node, "alice", &session, "drain-reply-lost").await
        })
    };
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    first.abort();
    assert!(first.await.unwrap_err().is_cancelled());
    let resumed = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            crate::execution_fences::drain(&node, "alice", &session, "drain-reply-lost").await
        })
    };
    // The join cannot finish until the original supervised stop finishes.
    tokio::task::yield_now().await;
    assert!(!resumed.is_finished());
    assert!(lines.try_recv().is_err());
    answer(&runner, &abort, json!({"success":true}));
    runner.exit(Some(0), None);
    let receipt = tokio::time::timeout(Duration::from_secs(2), resumed)
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    assert_eq!(receipt.state, "supervisor_drained");
    assert!(!receipt.revocation_confirmed && !receipt.target_installed);
    assert!(crate::execution_fences::require_open(&f.node.db.lock(), &f.current).is_err());
    f.node.close().await;
}

/// What the agent is sent for `delivery`, until the message itself.
async fn delivery_lines(f: &Fixture, delivery: Delivery) -> Vec<Value> {
    let (runner, mut lines) = register(f);
    let node = f.node.clone();
    let session = f.current.clone();
    let send = tokio::spawn(async move {
        node.runners
            .deliver_checked(&session, &delivery, || Ok(true))
            .await
    });
    let mut seen = Vec::new();
    loop {
        let line = next(&mut lines).await;
        let done = line["type"] == "deliver";
        answer(&runner, &line, json!({"success":true}));
        seen.push(line);
        if done {
            break;
        }
    }
    assert!(send.await.unwrap().unwrap());
    assert!(lines.try_recv().is_err());
    runner.exit(Some(0), None);
    seen
}

/// A file that was sent to the fixture's conversation before.
fn sent_file(f: &Fixture, name: Option<&str>, mime_type: &str, content: &[u8]) -> String {
    use std::os::unix::fs::OpenOptionsExt as _;
    let db = f.node.db.lock();
    let session = db.get_session(&f.current).unwrap();
    let upload = crate::store::UploadRow {
        id: crate::util::prefix_uuid("upload"),
        owner_user: session.owner_user.clone().unwrap(),
        mime_type: mime_type.into(),
        byte_size: content.len() as i64,
        storage_name: format!(
            "{}.bin",
            crate::util::hex(&crate::util::random_bytes::<24>())
        ),
        sha256: crate::util::sha256_hex(content),
        kind: if name.is_some() {
            crate::store::UploadKind::File
        } else {
            crate::store::UploadKind::Image
        },
        filename: name.map(str::to_owned),
        workspace_id: Some(session.workspace_id.clone()),
        session_id: Some(session.id.clone()),
    };
    db.create_upload(&upload).unwrap();
    let uploads = &f.node.config.uploads_dir;
    std::fs::create_dir_all(uploads).unwrap();
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(uploads.join(&upload.storage_name))
        .unwrap();
    std::io::Write::write_all(&mut file, content).unwrap();
    upload.id
}

#[tokio::test]
async fn the_files_of_a_wake_go_into_the_folder_and_its_pictures_to_the_model() {
    let f = Fixture::new().await;
    let report = sent_file(&f, Some("report.pdf"), "application/pdf", b"%PDF-1.7");
    let small = sent_file(&f, None, "image/png", b"small");
    // No record an agent saves at once holds this one as a picture.
    let large = sent_file(&f, None, "image/jpeg", &vec![1; 5 * 1024 * 1024]);
    let mut wake = settings_delivery("pot-wake");
    (wake.role, wake.model, wake.thinking) = (None, None, None);
    wake.upload_ids = vec![report.clone(), small, large.clone()];
    let lines = delivery_lines(&f, wake).await;
    let message = &lines.last().unwrap()["message"];
    let images = message["details"]["images"].as_array().unwrap();
    assert_eq!(images.len(), 1);
    assert_eq!(images[0]["mimeType"], "image/png");
    let content = message["content"].as_str().unwrap();
    let paths: Vec<&str> = content
        .lines()
        .filter_map(|line| line.strip_prefix("- "))
        .collect();
    assert_eq!(
        paths,
        [
            format!(".pirc/uploads/{report}-report.pdf"),
            format!(".pirc/uploads/{large}-file.jpg"),
        ]
    );
    let workspace = {
        let db = f.node.db.lock();
        let session = db.get_session(&f.current).unwrap();
        db.session_workspace(&session).unwrap()
    };
    let root = crate::chat::session_root(&workspace, &f.current, &f.mode).unwrap();
    assert_eq!(std::fs::read(root.join(paths[0])).unwrap(), b"%PDF-1.7");
    f.node.close().await;
}

fn settings_delivery(custom_type: &str) -> Delivery {
    Delivery {
        custom_type: custom_type.into(),
        content: "Do it".into(),
        details: json!({ "instructionId": "instr_1" }).as_object().cloned(),
        upload_ids: Vec::new(),
        role: Some("reviewer".into()),
        model: Some(DeliveryModel {
            provider: "fake".into(),
            id: "frozen-model".into(),
        }),
        thinking: Some("low".into()),
    }
}

/// A pot's instruction changes none of the session's settings on its way:
/// the agent applies what the Gateway returns when it claims it.
#[tokio::test]
async fn a_pots_instruction_sets_no_role_model_or_thinking_before_the_agent_claims_it() {
    let f = Fixture::new().await;
    let seen = delivery_lines(&f, settings_delivery("pot-instruction")).await;
    let kinds: Vec<_> = seen.iter().map(|line| line["type"].clone()).collect();
    assert!(
        kinds
            .iter()
            .all(|kind| !kind.as_str().unwrap().starts_with("set_")),
        "{kinds:?}"
    );
    let deliver = seen.last().unwrap();
    assert_eq!(deliver["message"]["customType"], "pot-instruction");
    assert_eq!(deliver["message"]["details"]["instructionId"], "instr_1");
    f.node.close().await;
}

/// Other deliveries keep applying their settings first.
#[tokio::test]
async fn other_deliveries_still_set_their_role_model_and_thinking_first() {
    let f = Fixture::new().await;
    let seen = delivery_lines(&f, settings_delivery("scheduled-run")).await;
    let kinds: Vec<_> = seen
        .iter()
        .filter_map(|line| line["type"].as_str())
        .collect();
    let at = |kind: &str| kinds.iter().position(|k| *k == kind).unwrap();
    assert!(at("set_role") < at("set_model"));
    assert!(at("set_model") < at("set_thinking_level"));
    assert!(at("set_thinking_level") < at("deliver"));
    f.node.close().await;
}

/// An update's drain limit asks the live runner to stop at its next tool
/// boundary, past an execution fence; without a runner nothing is sent.
#[tokio::test]
async fn a_tool_boundary_stop_reaches_only_a_live_runner() {
    let f = Fixture::new().await;
    assert!(
        !f.node
            .runners
            .stop_at_tool_boundary(&f.current)
            .await
            .unwrap()
    );

    let (runner, mut lines) = register(&f);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move { node.runners.stop_at_tool_boundary(&session).await })
    };
    let request = next(&mut lines).await;
    assert_eq!(request["type"], "abort_at_tool_boundary");
    answer(&runner, &request, json!({"success":true}));
    assert!(stop.await.unwrap().unwrap());
}

#[tokio::test]
async fn a_prompt_stops_a_round_of_checks_before_the_agent_gets_it() {
    use pirc_protocol::run_checks::Cancelled;
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let round = f.node.runners.begin_checks(&f.current).unwrap();
    let payload = CommandPayload::Prompt {
        message: "next".into(),
        upload_ids: None,
    };
    receive(&f, "next-send", &payload);
    let send = {
        let node = f.node.clone();
        let session = f.current.clone();
        let payload = payload.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "next-send",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    // The round is told to stop, and the prompt waits for the commands to be gone.
    let cancel = next(&mut lines).await;
    assert_eq!(cancel["type"], "cancel_checks");
    assert!(lines.try_recv().is_err(), "the prompt is held back");
    assert_eq!(
        f.node.runners.checks_cancelled(&f.current),
        Some(Cancelled::Superseded)
    );
    answer(
        &runner,
        &cancel,
        json!({"success":true,"data":{"cancelled":true}}),
    );
    let prompt = next(&mut lines).await;
    assert_eq!(prompt["type"], "prompt");
    answer(&runner, &prompt, json!({"success":true}));
    send.await.unwrap().unwrap();
    drop(round);
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn an_edit_stops_a_round_of_checks_before_it_restarts_the_runner() {
    use pirc_protocol::run_checks::Cancelled;
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let _round = f.node.runners.begin_checks(&f.current).unwrap();
    let payload = CommandPayload::EditMessage {
        entry_id: "entry".into(),
        message: "again".into(),
    };
    receive(&f, "edit", &payload);
    let edit = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "edit",
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    assert_eq!(next(&mut lines).await["type"], "cancel_checks");
    assert_eq!(
        f.node.runners.checks_cancelled(&f.current),
        Some(Cancelled::Superseded)
    );
    edit.abort();
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_round_stopped_while_it_waits_for_the_command_lock_is_not_started() {
    use pirc_protocol::run_checks::Cancelled;
    for why in [Cancelled::Superseded, Cancelled::Stopped] {
        let f = Fixture::new().await;
        let (runner, mut lines) = register(&f);
        let _round = f.node.runners.begin_checks(&f.current).unwrap();
        let lock = f.node.runners.command_lock(&f.current);
        let held = lock.lock().await;
        let mut command = Map::new();
        command.insert("type".into(), json!("run_checks"));
        let round = {
            let node = f.node.clone();
            let session = f.current.clone();
            tokio::spawn(async move { node.runners.run_checks(&session, command).await })
        };
        tokio::task::yield_now().await;
        f.node.runners.cancel_checks_now(&f.current, why);
        assert_eq!(next(&mut lines).await["type"], "cancel_checks");
        drop(held);
        let ended = tokio::time::timeout(Duration::from_secs(5), round)
            .await
            .expect("no command was sent, so nothing waits for an answer")
            .unwrap();
        assert!(ended.is_err());
        assert!(lines.try_recv().is_err(), "no command starts");
        runner.exit(Some(0), None);
        f.node.close().await;
    }
}

#[tokio::test]
async fn a_stop_ends_a_round_of_checks_first_and_says_it_was_a_stop() {
    use pirc_protocol::run_checks::Cancelled;
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let _round = f.node.runners.begin_checks(&f.current).unwrap();
    receive(&f, "stop", &CommandPayload::Stop);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "stop",
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let cancel = next(&mut lines).await;
    assert_eq!(cancel["type"], "cancel_checks");
    assert_eq!(
        f.node.runners.checks_cancelled(&f.current),
        Some(Cancelled::Stopped)
    );
    answer(
        &runner,
        &cancel,
        json!({"success":true,"data":{"cancelled":true}}),
    );
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(&runner, &clear, json!({"success":true}));
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    answer(&runner, &abort, json!({"success":true}));
    stop.await.unwrap().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
}

fn start_run(f: &Fixture, runner: &Arc<Runner>) -> String {
    let run = f.node.db.lock().create_run(&f.current).unwrap();
    runner.set_run(&run);
    runner
        .handle_value(json!({ "type": "agent_start" }))
        .unwrap();
    run
}

fn finish_turn(runner: &Arc<Runner>, stop_reason: &str) {
    runner
        .handle_value(json!({
            "type": "message_end",
            "message": {
                "role": "assistant",
                "stopReason": stop_reason,
                "content": [{ "type": "text", "text": "Done." }],
            },
        }))
        .unwrap();
    runner
        .handle_value(json!({ "type": "agent_settled" }))
        .unwrap();
}

async fn dispatch_stop(
    f: &Fixture,
    lease_generation: i64,
    runner: &Arc<Runner>,
    lines: &mut mpsc::UnboundedReceiver<Outbound>,
    command_id: &str,
) {
    receive(f, command_id, &CommandPayload::Stop);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        let command_id = command_id.to_owned();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    &command_id,
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", lease_generation),
                )
                .await
        })
    };
    let clear = next(lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(runner, &clear, json!({"success": true}));
    let abort = next(lines).await;
    assert_eq!(abort["type"], "abort");
    answer(runner, &abort, json!({"success": true}));
    stop.await.unwrap().unwrap();
}

#[tokio::test]
async fn a_user_stop_records_interrupted_when_the_agent_settles_before_the_abort_answer() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let run = start_run(&f, &runner);
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Running
    );
    receive(&f, "stop", &CommandPayload::Stop);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "stop",
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(&runner, &clear, json!({"success": true}));
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    // The agent settles the aborted run before it answers the abort request.
    finish_turn(&runner, "aborted");
    let settled = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(
        (settled.id.as_str(), settled.status),
        (run.as_str(), RunStatus::Interrupted)
    );
    answer(&runner, &abort, json!({"success": true}));
    stop.await.unwrap().unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Interrupted);
    assert_eq!(
        f.node.db.lock().get_command("stop").unwrap().status,
        CommandStatus::Accepted
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_stopped_run_is_interrupted_in_either_order_of_the_agents_answers() {
    for settles_first in [true, false] {
        let f = Fixture::new().await;
        let (runner, mut lines) = register(&f);
        let lease = f
            .node
            .db
            .lock()
            .acquire_lease(&f.current, "phone", false, 60_000)
            .unwrap();
        start_run(&f, &runner);
        receive(&f, "stop", &CommandPayload::Stop);
        let stop = {
            let node = f.node.clone();
            let session = f.current.clone();
            tokio::spawn(async move {
                node.runners
                    .dispatch(
                        &session,
                        "stop",
                        &CommandPayload::Stop,
                        "alice",
                        ("phone", lease.generation),
                    )
                    .await
            })
        };
        let clear = next(&mut lines).await;
        if settles_first {
            finish_turn(&runner, "stop");
        }
        answer(&runner, &clear, json!({"success": true}));
        let abort = next(&mut lines).await;
        if !settles_first {
            finish_turn(&runner, "stop");
        }
        answer(&runner, &abort, json!({"success": true}));
        stop.await.unwrap().unwrap();
        let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
        assert_eq!(
            latest.status,
            RunStatus::Interrupted,
            "settles first: {settles_first}"
        );
        runner.exit(Some(0), None);
        f.node.close().await;
    }
}

#[tokio::test]
async fn a_message_waiting_behind_a_stop_is_not_sent() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let dispatch = |command_id: &'static str, payload: CommandPayload| {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    command_id,
                    &payload,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let prompt = |message: &str| CommandPayload::Prompt {
        message: message.into(),
        upload_ids: None,
    };
    receive(&f, "first", &prompt("first"));
    let first = dispatch("first", prompt("first"));
    let sent = next(&mut lines).await;
    assert_eq!(sent["type"], "prompt");
    // The second message waits for the first one's admission.
    receive(&f, "second", &prompt("second"));
    let second = dispatch("second", prompt("second"));
    tokio::task::yield_now().await;
    receive(&f, "stop", &CommandPayload::Stop);
    let stop = dispatch("stop", CommandPayload::Stop);
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(&runner, &clear, json!({"success": true}));
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    answer(&runner, &abort, json!({"success": true}));
    stop.await.unwrap().unwrap();
    answer(
        &runner,
        &sent,
        json!({"success": false, "error": "Stopped before the message was sent"}),
    );
    first.await.unwrap().unwrap();
    second.await.unwrap().unwrap();
    assert_eq!(
        f.node.db.lock().get_command("second").unwrap().status,
        CommandStatus::Rejected
    );
    assert!(lines.try_recv().is_err(), "the second message was sent");
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_run_that_settles_without_a_stop_still_succeeds() {
    let f = Fixture::new().await;
    let (runner, _lines) = register(&f);
    let run = start_run(&f, &runner);
    finish_turn(&runner, "stop");
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(
        (latest.id.as_str(), latest.status),
        (run.as_str(), RunStatus::Succeeded)
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn stop_after_a_finished_run_changes_nothing_and_does_not_leak_into_the_next_run() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let finished = start_run(&f, &runner);
    finish_turn(&runner, "stop");
    dispatch_stop(&f, lease.generation, &runner, &mut lines, "late-stop").await;
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(
        (latest.id.as_str(), latest.status),
        (finished.as_str(), RunStatus::Succeeded)
    );

    let next_run = start_run(&f, &runner);
    finish_turn(&runner, "stop");
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(
        (latest.id.as_str(), latest.status),
        (next_run.as_str(), RunStatus::Succeeded)
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_clean_run_after_a_stopped_run_still_succeeds() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let stopped = start_run(&f, &runner);
    dispatch_stop(&f, lease.generation, &runner, &mut lines, "stop").await;
    finish_turn(&runner, "aborted");
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(
        (latest.id.as_str(), latest.status),
        (stopped.as_str(), RunStatus::Interrupted)
    );

    let next_run = start_run(&f, &runner);
    finish_turn(&runner, "stop");
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(
        (latest.id.as_str(), latest.status),
        (next_run.as_str(), RunStatus::Succeeded)
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn stop_kills_an_unresponsive_runner_after_ten_seconds_without_replacing_it() {
    let f = Fixture::new().await;
    let mut child = tokio::process::Command::new("/bin/sh")
        .args(["-c", "sleep 60"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .process_group(0)
        .spawn()
        .unwrap();
    let pid = child.id().unwrap();
    let (runner, mut lines) = register_process(&f, pid);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let run = f.node.db.lock().create_run(&f.current).unwrap();
    f.node
        .db
        .lock()
        .update_run(&run, RunStatus::Running, None)
        .unwrap();
    runner.set_run(&run);
    let waiting = runner.clone();
    let waiter = tokio::spawn(async move {
        use std::os::unix::process::ExitStatusExt;
        let status = child.wait().await.ok();
        waiting.reaped.store(true, Ordering::Release);
        waiting.exit(
            status.and_then(|status| status.code()),
            status
                .and_then(|status| status.signal())
                .map(|signal| signal.to_string()),
        );
    });
    receive(&f, "stop-unresponsive", &CommandPayload::Stop);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "stop-unresponsive",
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(
        &runner,
        &clear,
        json!({"success": true, "data": {"steering": ["queued"], "followUp": []}}),
    );
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    tokio::time::pause();
    tokio::task::yield_now().await;
    assert!(!stop.is_finished());
    tokio::time::advance(Duration::from_secs(9)).await;
    assert!(
        !stop.is_finished(),
        "Stop ended before the ten-second limit"
    );
    tokio::time::advance(Duration::from_secs(2)).await;
    tokio::time::resume();
    let response = tokio::time::timeout(Duration::from_secs(5), stop)
        .await
        .expect("Stop ends a runner unresponsive for ten seconds")
        .unwrap()
        .unwrap();
    waiter.await.unwrap();
    assert_eq!(response.get("success"), Some(&json!(true)));
    assert_eq!(
        response.get("data"),
        Some(&json!({"cleared": {"steering": ["queued"], "followUp": []}}))
    );
    {
        let db = f.node.db.lock();
        assert_eq!(
            db.get_command("stop-unresponsive").unwrap().status,
            CommandStatus::Accepted
        );
        assert_eq!(
            db.latest_run(&f.current).unwrap().unwrap().status,
            RunStatus::Interrupted
        );
    }
    assert!(
        f.node.runners.get(&f.current).is_none(),
        "Stop must not start another runner"
    );
    assert!(!f.node.runners.may_be_alive(&f.current));
    assert!(!f.node.runners.is_starting(&f.current));
    f.node.runners.stop_session(&f.current).await.unwrap();
    f.node.close().await;
}

async fn start_prompt(
    f: &Fixture,
    _runner: &Arc<Runner>,
    lines: &mut mpsc::UnboundedReceiver<Outbound>,
    command_id: &str,
    message: &str,
) -> (
    tokio::task::JoinHandle<ApiResult<Map<String, Value>>>,
    Value,
    String,
) {
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::Prompt {
        message: message.into(),
        upload_ids: None,
    };
    receive(f, command_id, &payload);
    let node = f.node.clone();
    let session = f.current.clone();
    let command = command_id.to_owned();
    let send = tokio::spawn(async move {
        node.runners
            .dispatch(
                &session,
                &command,
                &payload,
                "alice",
                ("phone", lease.generation),
            )
            .await
    });
    let prompt = next(lines).await;
    assert_eq!(prompt["type"], "prompt");
    assert_eq!(prompt["message"].as_str(), Some(message));
    let run = f.node.db.lock().latest_run(&f.current).unwrap().unwrap().id;
    (send, prompt, run)
}

fn completion(prompt_id: &str, ok: bool, error: Option<&str>, continues: bool) -> Value {
    json!({
        "type": "slash_command_completion",
        "promptId": prompt_id,
        "ok": ok,
        "error": error,
        "continues": continues,
    })
}

async fn wait_run_status(
    f: &Fixture,
    run_id: &str,
    expected: RunStatus,
) -> (Option<i64>, Option<i64>) {
    for _ in 0..200 {
        let run = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
        if run.id == run_id && run.status == expected {
            return (run.started_at, run.ended_at);
        }
        tokio::task::yield_now().await;
    }
    panic!(
        "run {run_id} never reached {expected:?}: {:?}",
        f.node.db.lock().latest_run(&f.current).unwrap()
    );
}

/// A slash command has no agent run of its own: its private completion event
/// settles the exact queued run once, and a late duplicate changes nothing.
#[tokio::test]
async fn a_slash_command_settles_its_run_on_the_private_completion_event() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) = start_prompt(
        &f,
        &runner,
        &mut lines,
        "slash-ok",
        "/todo add write report",
    )
    .await;
    assert!(f.node.runners.command_run_hidden(&f.current, &run));
    assert_eq!(runner.lock().command_prompts.len(), 1);
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    answer(&runner, &prompt, json!({"success": true}));
    let response = send.await.unwrap().unwrap();
    assert_eq!(response["success"], json!(true));
    assert!(lines.try_recv().is_err(), "no extra polling RPC");
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, true, None, false))
        .unwrap();
    let (started, ended) = wait_run_status(&f, &run, RunStatus::Succeeded).await;
    assert!(ended.is_some());
    assert!(started.is_none(), "no agent run ever started");
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    runner
        .handle_value(completion(prompt_id, false, Some("late"), false))
        .unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Succeeded);
    assert_eq!(latest.failure_reason, None);
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_failing_slash_command_settles_its_run_as_failed_and_frees_the_next_prompt() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) = start_prompt(&f, &runner, &mut lines, "slash-fail", "/compact").await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(
            prompt_id,
            false,
            Some("Nothing to compact"),
            false,
        ))
        .unwrap();
    let (started, ended) = wait_run_status(&f, &run, RunStatus::Failed).await;
    assert!(ended.is_some());
    assert!(started.is_none());
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.failure_reason.as_deref(), Some("Nothing to compact"));
    // No open run keeps the session from taking the next prompt.
    let (next_send, next_prompt, next_run) =
        start_prompt(&f, &runner, &mut lines, "next-prompt", "next question").await;
    assert_ne!(next_run, run);
    assert!(!f.node.runners.command_run_hidden(&f.current, &next_run));
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    answer(&runner, &next_prompt, json!({"success": true}));
    next_send.await.unwrap().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_completion_before_the_prompt_ack_does_not_get_overwritten() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "early-ok", "/todo add before ack").await;
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, true, None, false))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Succeeded).await;
    assert!(
        !send.is_finished(),
        "the prompt acknowledgement is still pending"
    );
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    answer(&runner, &prompt, json!({"success": true}));
    let response = send.await.unwrap().unwrap();
    assert_eq!(response["success"], json!(true));
    assert_eq!(
        f.node.db.lock().get_command("early-ok").unwrap().status,
        CommandStatus::Accepted
    );
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Succeeded);
    assert!(runner.lock().command_prompts.is_empty());
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_failed_completion_before_the_prompt_ack_stays_failed() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) = start_prompt(&f, &runner, &mut lines, "early-fail", "/compact").await;
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(
            prompt_id,
            false,
            Some("Nothing to compact"),
            false,
        ))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Failed).await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Failed);
    assert_eq!(latest.failure_reason.as_deref(), Some("Nothing to compact"));
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_failed_completion_settles_even_when_it_claims_a_continuation() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "failed-continues", "/goal bogus").await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(
            prompt_id,
            false,
            Some("Unknown command (/goal help)"),
            true,
        ))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Failed).await;
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(
        latest.failure_reason.as_deref(),
        Some("Unknown command (/goal help)")
    );
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    runner.exit(Some(0), None);
    f.node.close().await;
}

/// A command that starts or continues a real run (a goal continuation, a
/// loaded skill) leaves the prompt's run to that run's own lifecycle.
#[tokio::test]
async fn a_slash_command_that_continues_a_run_leaves_it_for_the_agent() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "slash-goal", "/goal set Finish it").await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, true, None, true))
        .unwrap();
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    assert!(f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    runner.handle_value(json!({"type": "agent_start"})).unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.id, run);
    assert_eq!(latest.status, RunStatus::Running);
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    runner
        .handle_value(json!({"type": "agent_settled"}))
        .unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.id, run);
    assert_eq!(latest.status, RunStatus::Succeeded);
    runner.exit(Some(0), None);
    f.node.close().await;
}

/// A malformed or unknown slash-looking prompt is a normal run: agent_start
/// clears its pending command mapping and exact hidden marker.
#[tokio::test]
async fn an_unknown_slash_message_falls_back_to_a_normal_run() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) = start_prompt(
        &f,
        &runner,
        &mut lines,
        "unknown-slash",
        "/not-a-command hello",
    )
    .await;
    assert!(f.node.runners.command_run_hidden(&f.current, &run));
    assert_eq!(runner.lock().command_prompts.len(), 1);
    runner.handle_value(json!({"type": "agent_start"})).unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.id, run);
    assert_eq!(latest.status, RunStatus::Running);
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    runner
        .handle_value(json!({"type": "agent_settled"}))
        .unwrap();
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Succeeded
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

/// An ordinary prompt still takes the agent's normal run path and registers
/// no command mapping or hidden marker.
#[tokio::test]
async fn a_plain_prompt_does_not_register_a_command_prompt() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "plain", "a plain message").await;
    assert!(runner.lock().command_prompts.is_empty());
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    assert!(lines.try_recv().is_err());
    runner.handle_value(json!({"type": "agent_start"})).unwrap();
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Running
    );
    runner
        .handle_value(json!({"type": "agent_settled"}))
        .unwrap();
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Succeeded
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_send_error_settles_and_unhides_the_queued_run() {
    let f = Fixture::new().await;
    let (runner, lines) = register(&f);
    drop(lines); // the agent's stdin is closed: sending the prompt fails
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::Prompt {
        message: "/todo add cannot send".into(),
        upload_ids: None,
    };
    receive(&f, "cannot-send", &payload);
    let result = f
        .node
        .runners
        .dispatch(
            &f.current,
            "cannot-send",
            &payload,
            "alice",
            ("phone", lease.generation),
        )
        .await;
    assert!(result.is_err(), "{result:?}");
    let run = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(run.status, RunStatus::Failed);
    assert!(
        run.failure_reason
            .as_deref()
            .is_some_and(|reason| reason.contains("Runner is not available"))
    );
    assert!(!f.node.runners.command_run_hidden(&f.current, &run.id));
    assert!(runner.lock().command_prompts.is_empty());
    assert_eq!(
        f.node.db.lock().get_command("cannot-send").unwrap().status,
        CommandStatus::Rejected
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn stop_during_a_slash_command_settles_interrupted_and_frees_the_session() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) = start_prompt(&f, &runner, &mut lines, "slash-recap", "/recap").await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    assert!(f.node.runners.command_run_hidden(&f.current, &run));
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let probe = f.dir.join("slash-stop-write");
    assert!(matches!(
        f.node.writes.acquire(&f.current, &probe),
        crate::write_broker::WriteGrant::Granted
    ));
    assert!(f.node.writes.holders().unwrap().contains(&f.current));
    dispatch_stop(&f, lease.generation, &runner, &mut lines, "stop").await;
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    assert_eq!(runner.lock().stopped_run.as_deref(), Some(run.as_str()));
    assert_eq!(runner.lock().current_run.as_deref(), Some(run.as_str()));
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, false, Some("cancelled"), false))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Interrupted).await;
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Interrupted);
    assert_eq!(latest.failure_reason, None);
    assert_eq!(runner.lock().stopped_run, None);
    assert_eq!(runner.lock().current_run, None);
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    assert!(!f.node.writes.holders().unwrap().contains(&f.current));
    // No verification checks are requested for the interrupted run.
    assert!(lines.try_recv().is_err());
    let (next_send, next_prompt, next_run) =
        start_prompt(&f, &runner, &mut lines, "after-stop", "next question").await;
    assert_ne!(next_run, run);
    assert!(!f.node.runners.command_run_hidden(&f.current, &next_run));
    answer(&runner, &next_prompt, json!({"success": true}));
    next_send.await.unwrap().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn stop_while_the_prompt_ack_is_pending_still_settles_on_completion() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (prompt_send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "pending-slash", "/recap").await;
    assert!(f.node.runners.command_run_hidden(&f.current, &run));
    // Stop overtakes the queued prompt before its acknowledgement arrives.
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    receive(&f, "stop", &CommandPayload::Stop);
    let node = f.node.clone();
    let session = f.current.clone();
    let stop = tokio::spawn(async move {
        node.runners
            .dispatch(
                &session,
                "stop",
                &CommandPayload::Stop,
                "alice",
                ("phone", lease.generation),
            )
            .await
    });
    let clear = next(&mut lines).await;
    assert_eq!(clear["type"], "clear_queue");
    answer(&runner, &clear, json!({"success": true}));
    let abort = next(&mut lines).await;
    assert_eq!(abort["type"], "abort");
    answer(&runner, &abort, json!({"success": true}));
    stop.await.unwrap().unwrap();
    assert_eq!(
        runner.lock().stopped_run.as_deref(),
        Some(run.as_str()),
        "a Stop before the prompt acknowledgement still marks the queued run"
    );
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    answer(&runner, &prompt, json!({"success": true}));
    prompt_send.await.unwrap().unwrap();
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, false, Some("cancelled"), false))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Interrupted).await;
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Interrupted);
    assert_eq!(latest.failure_reason, None);
    assert_eq!(runner.lock().stopped_run, None);
    assert_eq!(runner.lock().current_run, None);
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    assert!(lines.try_recv().is_err());
    let (next_send, next_prompt, next_run) = start_prompt(
        &f,
        &runner,
        &mut lines,
        "after-pending-stop",
        "next question",
    )
    .await;
    assert_ne!(next_run, run);
    answer(&runner, &next_prompt, json!({"success": true}));
    next_send.await.unwrap().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_slash_steer_during_a_real_run_does_not_touch_its_run() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "real-run", "a plain message").await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    runner.handle_value(json!({"type": "agent_start"})).unwrap();
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let steer = CommandPayload::Steer {
        message: "/compact".into(),
        upload_ids: None,
    };
    receive(&f, "slash-steer", &steer);
    let node = f.node.clone();
    let session = f.current.clone();
    let sending = tokio::spawn(async move {
        node.runners
            .dispatch(
                &session,
                "slash-steer",
                &steer,
                "alice",
                ("phone", lease.generation),
            )
            .await
    });
    let steer_line = next(&mut lines).await;
    assert_eq!(steer_line["type"], "steer");
    assert_eq!(steer_line["message"], "/compact");
    answer(&runner, &steer_line, json!({"success": true}));
    sending.await.unwrap().unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.id, run);
    assert_eq!(latest.status, RunStatus::Running);
    assert!(runner.lock().command_prompts.is_empty());
    runner
        .handle_value(json!({"type": "agent_settled"}))
        .unwrap();
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Succeeded
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn a_late_completion_cannot_change_a_newer_run() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "first-slash", "/compact").await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, true, None, false))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Succeeded).await;
    let (next_send, next_prompt, next_run) =
        start_prompt(&f, &runner, &mut lines, "second-prompt", "next question").await;
    assert_ne!(next_run, run);
    answer(&runner, &next_prompt, json!({"success": true}));
    next_send.await.unwrap().unwrap();
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    dispatch_stop(&f, lease.generation, &runner, &mut lines, "stop-newer").await;
    assert_eq!(
        runner.lock().stopped_run.as_deref(),
        Some(next_run.as_str())
    );
    runner
        .handle_value(completion(prompt_id, false, Some("late failure"), false))
        .unwrap();
    runner
        .finish_queued_command_run(&f.node, &run, RunStatus::Failed, Some("late"))
        .unwrap();
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.id, next_run);
    assert_eq!(latest.status, RunStatus::Queued);
    assert_eq!(latest.failure_reason, None);
    assert_eq!(
        runner.lock().current_run.as_deref(),
        Some(next_run.as_str())
    );
    assert_eq!(
        runner.lock().stopped_run.as_deref(),
        Some(next_run.as_str())
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

/// Stop during a queued slash command whose successful completion claims a
/// continuation still records that exact queued run interrupted and never
/// leaves it queued waiting for a run that may not start.
#[tokio::test]
async fn stop_during_queued_continues_slash_command_settles_interrupted() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) = start_prompt(
        &f,
        &runner,
        &mut lines,
        "slash-goal-stop",
        "/goal set Finish it",
    )
    .await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    assert!(f.node.runners.command_run_hidden(&f.current, &run));
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    dispatch_stop(&f, lease.generation, &runner, &mut lines, "stop-goal").await;
    assert_eq!(runner.lock().stopped_run.as_deref(), Some(run.as_str()));
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, true, None, true))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Interrupted).await;
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Interrupted);
    assert_eq!(runner.lock().stopped_run, None);
    assert_eq!(runner.lock().current_run, None);
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    assert!(lines.try_recv().is_err());
    let (next_send, next_prompt, next_run) =
        start_prompt(&f, &runner, &mut lines, "after-goal-stop", "next question").await;
    assert_ne!(next_run, run);
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    answer(&runner, &next_prompt, json!({"success": true}));
    next_send.await.unwrap().unwrap();
    runner.exit(Some(0), None);
    f.node.close().await;
}

/// Stop after a successful continuation completion (queued for its real run,
/// before agent_start) settles the exact queued slash run interrupted without
/// waiting for an event that will not come again.
#[tokio::test]
async fn stop_after_queued_continuation_completion_settles_interrupted() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) = start_prompt(
        &f,
        &runner,
        &mut lines,
        "continued-then-stop",
        "/goal set Finish it",
    )
    .await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, true, None, true))
        .unwrap();
    assert_eq!(
        f.node
            .db
            .lock()
            .latest_run(&f.current)
            .unwrap()
            .unwrap()
            .status,
        RunStatus::Queued
    );
    assert!(f.node.runners.command_run_hidden(&f.current, &run));
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    dispatch_stop(&f, lease.generation, &runner, &mut lines, "stop-continued").await;
    wait_run_status(&f, &run, RunStatus::Interrupted).await;
    assert_eq!(runner.lock().stopped_run, None);
    assert_eq!(runner.lock().current_run, None);
    assert!(!f.node.runners.command_run_hidden(&f.current, &run));
    assert!(runner.lock().command_prompts.is_empty());
    assert!(lines.try_recv().is_err());
    runner.exit(Some(0), None);
    f.node.close().await;
}

#[tokio::test]
async fn stop_after_a_slash_command_succeeded_leaves_it_succeeded() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let (send, prompt, run) =
        start_prompt(&f, &runner, &mut lines, "slash-done", "/todo add done").await;
    answer(&runner, &prompt, json!({"success": true}));
    send.await.unwrap().unwrap();
    let prompt_id = prompt["id"].as_str().unwrap();
    runner
        .handle_value(completion(prompt_id, true, None, false))
        .unwrap();
    wait_run_status(&f, &run, RunStatus::Succeeded).await;
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    dispatch_stop(&f, lease.generation, &runner, &mut lines, "stop-done").await;
    let latest = f.node.db.lock().latest_run(&f.current).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Succeeded);
    assert_eq!(latest.failure_reason, None);
    assert_eq!(runner.lock().stopped_run, None);
    assert_eq!(runner.lock().current_run, None);
    runner.exit(Some(0), None);
    f.node.close().await;
}

/// Thirty minutes on a paused clock, then one look for idle agents; `state`
/// is what the agent says of itself. True when the node ended it.
async fn reaped_after_thirty_minutes(
    f: &Fixture,
    state: Value,
    before: impl FnOnce(&Arc<Runner>),
) -> bool {
    let (runner, mut lines) = register(f);
    before(&runner);
    // The first look starts the count.
    f.node.runners.reap_idle().await;
    tokio::time::pause();
    tokio::time::advance(Duration::from_secs(31 * 60)).await;
    tokio::time::resume();
    let sweep = f.node.runners.reap_idle();
    let agent = async {
        let mut ended = false;
        while let Ok(Some(line)) =
            tokio::time::timeout(Duration::from_millis(500), lines.recv()).await
        {
            let asked: Value = serde_json::from_str(&line.line).unwrap();
            match asked["type"].as_str() {
                Some("get_state") => answer(
                    &runner,
                    &asked,
                    json!({"success": true, "data": state.clone()}),
                ),
                Some("get_at_work") => answer(
                    &runner,
                    &asked,
                    json!({"success": true, "data": {"atWork": state["atWork"].clone()}}),
                ),
                Some("abort") => {
                    answer(&runner, &asked, json!({"success": true}));
                    runner.exit(Some(0), None);
                    ended = true;
                    break;
                }
                other => panic!("unexpected {other:?}"),
            }
        }
        ended
    };
    let (_, ended) = tokio::join!(sweep, agent);
    if !ended {
        runner.exit(Some(0), None);
    }
    ended
}

fn idle_state() -> Value {
    json!({"isStreaming": false, "isCompacting": false, "pendingMessageCount": 0,
        "completionWaiting": [], "atWork": false})
}

#[tokio::test]
async fn an_agent_idle_for_thirty_minutes_ends() {
    let f = Fixture::new().await;
    assert!(reaped_after_thirty_minutes(&f, idle_state(), |_| {}).await);
    assert!(f.node.runners.get(&f.current).is_none());
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    assert_eq!(row.runner_state, crate::store::RunnerState::Stopped);
    f.node.close().await;
}

#[tokio::test]
async fn an_agent_that_holds_something_is_kept() {
    // A background command, a subagent or an active goal, as the agent says.
    let f = Fixture::new().await;
    let mut at_work = idle_state();
    at_work["atWork"] = json!(true);
    assert!(!reaped_after_thirty_minutes(&f, at_work, |_| {}).await);
    f.node.close().await;

    // A question waiting for an answer.
    let f = Fixture::new().await;
    let asked = |runner: &Arc<Runner>| {
        let mut question = Map::new();
        question.insert("title".into(), json!("Which?"));
        f.node
            .db
            .lock()
            .create_interaction(
                &f.current,
                runner.epoch,
                "r1",
                "select",
                &question,
                crate::util::now_ms() + 3_600_000,
            )
            .unwrap();
    };
    assert!(!reaped_after_thirty_minutes(&f, idle_state(), asked).await);
    f.node.close().await;

    // A running terminal.
    let f = Fixture::new().await;
    let terminal = |_: &Arc<Runner>| {
        f.node.terminals.open_plain(&f.current).unwrap();
    };
    assert!(!reaped_after_thirty_minutes(&f, idle_state(), terminal).await);
    f.node.close().await;
}

/// Sends a follow-up and lets the agent answer it with `reply`, after the
/// queue it reports.
async fn follow_up(
    f: &Fixture,
    lease_generation: i64,
    runner: &Arc<Runner>,
    lines: &mut mpsc::UnboundedReceiver<Outbound>,
    command_id: &str,
    message: &str,
    reply: Value,
) {
    let payload = CommandPayload::FollowUp {
        message: message.into(),
        upload_ids: None,
    };
    receive(f, command_id, &payload);
    let sending = {
        let node = f.node.clone();
        let session = f.current.clone();
        let command_id = command_id.to_owned();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    &command_id,
                    &payload,
                    "alice",
                    ("phone", lease_generation),
                )
                .await
        })
    };
    let sent = next(lines).await;
    assert_eq!(sent["type"], "follow_up");
    // Kept before the agent has answered.
    assert!(
        not_sent_messages(f, None).contains(&message.to_owned()),
        "not stored"
    );
    if reply["success"] == true {
        runner
            .handle_value(json!({ "type": "queue_update", "steering": [], "followUp": [message] }))
            .unwrap();
    }
    answer(runner, &sent, reply);
    sending.await.unwrap().unwrap();
}

/// The stored messages no runner of epoch `live` holds.
fn not_sent_messages(f: &Fixture, live: Option<i64>) -> Vec<String> {
    crate::queued_messages::not_sent(&f.node.db.lock(), &f.current, live)
        .unwrap()
        .into_iter()
        .map(|row| row.message)
        .collect()
}

fn user_message(text: &str) -> Value {
    json!({ "type": "message_end", "message": { "role": "user",
        "content": [{ "type": "text", "text": text }] } })
}

#[tokio::test]
async fn a_waiting_message_is_kept_until_it_is_in_the_conversation() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let ok = || json!({"success": true});
    start_run(&f, &runner);
    for (id, message) in [("a", "one"), ("b", "two"), ("c", "one")] {
        follow_up(&f, lease.generation, &runner, &mut lines, id, message, ok()).await;
    }
    follow_up(
        &f,
        lease.generation,
        &runner,
        &mut lines,
        "d",
        "refused",
        json!({"success": false, "error": "no"}),
    )
    .await;
    // The runner that holds them is up: none of them is "not sent".
    assert!(not_sent_messages(&f, Some(runner.epoch())).is_empty());
    runner.handle_value(user_message("one")).unwrap();
    assert_eq!(not_sent_messages(&f, None), ["two", "one"]);
    // The runner is gone with the others still waiting.
    runner.exit(Some(1), None);
    assert_eq!(not_sent_messages(&f, None), ["two", "one"]);
    f.node.close().await;
}

#[tokio::test]
async fn a_stop_hands_waiting_messages_back_and_keeps_none() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    start_run(&f, &runner);
    let ok = json!({"success": true});
    follow_up(&f, lease.generation, &runner, &mut lines, "a", "one", ok).await;
    receive(&f, "stop", &CommandPayload::Stop);
    let stop = {
        let node = f.node.clone();
        let session = f.current.clone();
        tokio::spawn(async move {
            node.runners
                .dispatch(
                    &session,
                    "stop",
                    &CommandPayload::Stop,
                    "alice",
                    ("phone", lease.generation),
                )
                .await
        })
    };
    let clear = next(&mut lines).await;
    let cleared = json!({ "steering": [], "followUp": ["one"] });
    answer(&runner, &clear, json!({"success": true, "data": cleared}));
    let abort = next(&mut lines).await;
    answer(&runner, &abort, json!({"success": true}));
    stop.await.unwrap().unwrap();
    runner.exit(Some(0), None);
    assert!(not_sent_messages(&f, None).is_empty());
    f.node.close().await;
}

#[tokio::test]
async fn a_command_that_lost_control_before_dispatch_is_rejected() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::SetThinking {
        level: "high".into(),
    };
    receive(&f, "late", &payload);
    f.node
        .db
        .lock()
        .acquire_lease(&f.current, "web", true, 60_000)
        .unwrap();
    let error = f
        .node
        .runners
        .dispatch(
            &f.current,
            "late",
            &payload,
            "alice",
            ("phone", lease.generation),
        )
        .await
        .unwrap_err();
    assert_eq!(error.code, "lost_control");
    assert!(lines.try_recv().is_err());
    assert_eq!(
        f.node.db.lock().get_command("late").unwrap().status,
        CommandStatus::Rejected
    );
    runner.exit(Some(0), None);
    f.node.close().await;
}

/// Another device takes control while the agent restarts on the edited
/// history, and the restart fails.
struct TakenOverAtStart(Mutex<Option<(crate::services::Node, String)>>);

impl crate::sandbox::Sandbox for TakenOverAtStart {
    fn check(&self) -> futures_util::future::BoxFuture<'_, crate::sandbox::SandboxStatus> {
        Box::pin(async {
            crate::sandbox::SandboxStatus::Active {
                description: "test".into(),
            }
        })
    }
    fn prepare(
        &self,
        _: crate::sandbox::PrepareInput,
    ) -> futures_util::future::BoxFuture<'_, ApiResult<Prepared>> {
        if let Some((node, session)) = self.0.lock().unwrap().as_ref() {
            node.db
                .lock()
                .acquire_lease(session, "web", true, 60_000)
                .unwrap();
        }
        Box::pin(async { Err(ApiError::runner_unavailable("No agent in this test")) })
    }
    fn prepare_readonly(
        &self,
        _: crate::sandbox::ReadonlyInput,
    ) -> futures_util::future::BoxFuture<'_, ApiResult<Prepared>> {
        Box::pin(async { Err(ApiError::internal()) })
    }
}

#[tokio::test]
async fn an_edit_that_changed_the_history_is_not_reported_as_refused() {
    use pirc_agent::session_store::{EntryData, SessionStore};
    let sandbox = Arc::new(TakenOverAtStart(Mutex::new(None)));
    let f = Fixture::with_sandbox(sandbox.clone()).await;
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let dir = PathBuf::from(&row.private_session_path);
    let entry = SessionStore::open(dir.clone(), "/w")
        .unwrap()
        .append(EntryData::Message(pirc_protocol::Message::User {
            content: pirc_protocol::UserContent::Text("first".into()),
            timestamp: 1,
        }))
        .unwrap()
        .id;
    let (runner, mut lines) = register(&f);
    *sandbox.0.lock().unwrap() = Some((f.node.clone(), f.current.clone()));
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let payload = CommandPayload::EditMessage {
        entry_id: entry,
        message: "revised".into(),
    };
    receive(&f, "edit", &payload);
    let agent = async {
        for _ in 0..2 {
            let asked = next(&mut lines).await;
            let idle = json!({"isStreaming":false,"isCompacting":false,"pendingMessageCount":0});
            answer(&runner, &asked, json!({"success": true, "data": idle}));
        }
        runner.exit(Some(0), None);
    };
    let dispatch = f.node.runners.dispatch(
        &f.current,
        "edit",
        &payload,
        "alice",
        ("phone", lease.generation),
    );
    let (answered, ()) = tokio::join!(dispatch, agent);
    answered.unwrap();
    let command = f.node.db.lock().get_command("edit").unwrap();
    assert_eq!(command.status, CommandStatus::OutcomeUnknown);
    let error = command.error.unwrap();
    assert!(error.starts_with("The history was changed"), "{error}");
    let store = SessionStore::open(dir, "/w").unwrap();
    assert!(format!("{:?}", store.branch()).contains("revised"));
    *sandbox.0.lock().unwrap() = None;
    f.node.close().await;
}

#[tokio::test]
async fn removing_a_message_that_was_not_sent_starts_no_agent() {
    let f = Fixture::new().await;
    let lease = f
        .node
        .db
        .lock()
        .acquire_lease(&f.current, "phone", false, 60_000)
        .unwrap();
    let epoch = f
        .node
        .db
        .lock()
        .get_session(&f.current)
        .unwrap()
        .runner_epoch;
    for (id, message) in [("a", "one"), ("b", "two")] {
        crate::queued_messages::store(
            &f.node.db.lock(),
            &crate::queued_messages::Waiting {
                command_id: id,
                session_id: &f.current,
                epoch,
                kind: "follow_up",
                sent: message,
                message,
                upload_ids: &[],
            },
        )
        .unwrap();
    }
    let events = Arc::new(Mutex::new(Vec::new()));
    let sink = events.clone();
    let _listening = f.node.events.subscribe_all(Arc::new(move |event| {
        sink.lock().unwrap().push(event.data.clone());
    }));
    let remove = CommandPayload::RemoveQueued {
        queue: "notSent".into(),
        index: 0,
        message: "one".into(),
    };
    receive(&f, "remove", &remove);
    f.node
        .runners
        .dispatch(
            &f.current,
            "remove",
            &remove,
            "alice",
            ("phone", lease.generation),
        )
        .await
        .unwrap();
    assert!(f.node.runners.get(&f.current).is_none(), "an agent started");
    assert_eq!(not_sent_messages(&f, None), ["two"]);
    let command = f.node.db.lock().get_command("remove").unwrap();
    assert_eq!(command.status, CommandStatus::Accepted);
    {
        let events = events.lock().unwrap();
        let update = events
            .iter()
            .find(|data| data["type"] == "not_sent_update")
            .expect("the clients are told");
        assert_eq!(update["notSent"][0]["message"], "two");
    }
    f.node.close().await;
}

#[tokio::test]
async fn a_questions_expiry_wait_ends_with_the_question() {
    let f = Fixture::new().await;
    let (runner, mut lines) = register(&f);
    start_run(&f, &runner);
    let alive = || {
        tokio::runtime::Handle::current()
            .metrics()
            .num_alive_tasks()
    };
    // Lets aborted tasks leave the runtime.
    let settle = || async {
        for _ in 0..20 {
            tokio::task::yield_now().await;
        }
    };
    let ask = |id: &str| {
        runner
            .handle_value(json!({ "type": "extension_ui_request", "id": id,
                "method": "confirm", "title": "Go on?", "timeout": 86_400_000 }))
            .unwrap();
    };
    settle().await;
    let before = alive();

    // Answered (a dismissal is an answer too).
    ask("answered");
    settle().await;
    assert_eq!(alive(), before + 1);
    let pending = f
        .node
        .db
        .lock()
        .pending_interactions(&f.current)
        .unwrap()
        .remove(0);
    let answer = Map::from_iter([("cancelled".to_owned(), json!(true))]);
    runner
        .answer("answered", &pending.id, &answer, &pending)
        .await
        .unwrap();
    next(&mut lines).await;
    settle().await;
    assert_eq!(alive(), before, "after an answer");

    // Withdrawn by the agent.
    ask("withdrawn");
    runner
        .handle_value(json!({ "type": "extension_ui_request", "id": "c",
            "method": "cancel", "targetId": "withdrawn" }))
        .unwrap();
    settle().await;
    assert_eq!(alive(), before, "after the agent cancelled");

    // The runner ends.
    ask("open");
    settle().await;
    runner.exit(Some(0), None);
    settle().await;
    assert!(alive() <= before, "after the runner ended");
    f.node.close().await;
}
