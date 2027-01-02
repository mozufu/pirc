use super::*;

#[test]
fn wal_mode_retries_until_a_concurrent_write_transaction_finishes() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    let blocker = Connection::open(&path).unwrap();
    let connection = Connection::open(&path).unwrap();
    blocker.execute_batch("BEGIN IMMEDIATE").unwrap();

    let (busy_tx, busy_rx) = std::sync::mpsc::channel();
    let release = std::thread::spawn(move || {
        busy_rx
            .recv()
            .expect("WAL switch attempted while the write lock is held");
        blocker.execute_batch("ROLLBACK").unwrap();
    });
    let mut busy_seen = false;
    let result = enable_wal_mode_with_retry(&connection, &path, || {
        busy_seen = true;
        let _ = busy_tx.send(());
    });
    // Unblock the holder if initialization failed before reaching its retry
    // callback.
    let _ = busy_tx.send(());
    release.join().unwrap();
    result.unwrap();
    assert!(
        busy_seen,
        "the held SQLite write lock must trigger the bounded retry"
    );

    let mode: String = connection
        .pragma_query_value(None, "journal_mode", |row| row.get(0))
        .unwrap();
    assert_eq!(mode, "wal");

    let busy_timeout: i64 = connection
        .pragma_query_value(None, "busy_timeout", |row| row.get(0))
        .unwrap();
    assert_eq!(busy_timeout, SQLITE_BUSY_TIMEOUT.as_millis() as i64);
}

#[test]
fn concurrent_opens_create_the_schema_once() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    let barrier = std::sync::Barrier::new(8);
    std::thread::scope(|scope| {
        let opens: Vec<_> = (0..8)
            .map(|_| {
                scope.spawn(|| {
                    barrier.wait();
                    Db::open(&path).map(drop)
                })
            })
            .collect();
        for open in opens {
            open.join().unwrap().unwrap();
        }
    });
    let db = Db::open(&path).unwrap();
    let version: i64 = db
        .lock()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let fresh = Db::memory();
    let tables = |db: &Db| -> Vec<String> {
        let connection = db.lock();
        let mut statement = connection
            .prepare("SELECT name FROM sqlite_master ORDER BY name")
            .unwrap();
        statement
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    assert_eq!(tables(&db), tables(&fresh));
}

/// A development store from before pot work sessions were kept is stepped
/// up in place to the same tables as a fresh one.
#[test]
fn the_pot_gate_step_up_keeps_the_store() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(&format!(
                "{}\nPRAGMA user_version = {POT_GATE_STEP_FROM};",
                SCHEMA
                    .replace(POT_GATE, "")
                    .replace(POT_BROWSER, "")
                    .replace(QUEUED_MESSAGES, "")
                    .replace(STANDALONE, "")
            ))
            .unwrap();
    }
    let db = Db::open(&path).unwrap();
    let version: i64 = db
        .lock()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let tables = |db: &Db| -> Vec<String> {
        let connection = db.lock();
        let mut statement = connection
            .prepare("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name")
            .unwrap();
        statement
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    assert_eq!(tables(&db), tables(&Db::memory()));
}

/// A development store from before pots' browser profiles is stepped up in
/// place to the same tables as a fresh one.
#[test]
fn the_pot_browser_step_up_keeps_the_store() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(&format!(
                "{}\nPRAGMA user_version = {POT_BROWSER_STEP_FROM};",
                SCHEMA
                    .replace(POT_BROWSER, "")
                    .replace(QUEUED_MESSAGES, "")
                    .replace(STANDALONE, "")
            ))
            .unwrap();
    }
    let db = Db::open(&path).unwrap();
    let version: i64 = db
        .lock()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let tables = |db: &Db| -> Vec<String> {
        let connection = db.lock();
        let mut statement = connection
            .prepare("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name")
            .unwrap();
        statement
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    assert_eq!(tables(&db), tables(&Db::memory()));
}

/// A store from before queued messages were kept is stepped up in place to
/// the same tables as a fresh one.
#[test]
fn the_queued_messages_step_up_keeps_the_store() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(&format!(
                "{}\nPRAGMA user_version = {QUEUED_MESSAGES_STEP_FROM};",
                SCHEMA.replace(QUEUED_MESSAGES, "").replace(STANDALONE, "")
            ))
            .unwrap();
    }
    let db = Db::open(&path).unwrap();
    let version: i64 = db
        .lock()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let tables = |db: &Db| -> Vec<String> {
        let connection = db.lock();
        let mut statement = connection
            .prepare("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name")
            .unwrap();
        statement
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    assert_eq!(tables(&db), tables(&Db::memory()));
}

/// A store from before Work without a project is stepped up in place to the
/// same tables as a fresh one.
#[test]
fn the_standalone_step_up_keeps_the_store() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(&format!(
                "{}\nPRAGMA user_version = {STANDALONE_STEP_FROM};",
                SCHEMA.replace(STANDALONE, "")
            ))
            .unwrap();
    }
    let db = Db::open(&path).unwrap();
    let version: i64 = db
        .lock()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let tables = |db: &Db| -> Vec<String> {
        let connection = db.lock();
        let mut statement = connection
            .prepare("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name")
            .unwrap();
        statement
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    assert_eq!(tables(&db), tables(&Db::memory()));
}

/// A step that fails leaves the store as it was before that step: still at
/// its version, so the next start tries that step again.
#[test]
fn a_failed_pot_gate_step_up_leaves_the_store_as_it_was() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(&format!(
                "{}\nCREATE TABLE pot_work_sessions (x TEXT);\nPRAGMA user_version = {POT_GATE_STEP_FROM};",
                SCHEMA
                    .replace(POT_GATE, "")
                    .replace(POT_BROWSER, "")
                    .replace(QUEUED_MESSAGES, "").replace(STANDALONE, "")
            ))
            .unwrap();
    }
    assert!(Db::open(&path).is_err());
    let connection = Connection::open(&path).unwrap();
    let version: i64 = connection
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, POT_GATE_STEP_FROM);
    let columns: i64 = connection
        .query_row(
            "SELECT COUNT(*) FROM pragma_table_info('pot_work_sessions')",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(columns, 1);
}

#[test]
fn deleted_content_is_zeroed() {
    let dir = tempfile::tempdir().unwrap();
    let sentinel = "forgotten-memory-sentinel-7f3a";
    let written = |db: &Connection, path: &Path| {
        db.execute_batch("CREATE TABLE scratch (x TEXT);").unwrap();
        db.execute("INSERT INTO scratch VALUES (?)", [sentinel.repeat(20)])
            .unwrap();
        db.execute("DELETE FROM scratch", []).unwrap();
        db.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()))
            .unwrap();
        let bytes = std::fs::read(path).unwrap();
        bytes
            .windows(sentinel.len())
            .any(|window| window == sentinel.as_bytes())
    };
    let path = dir.path().join("db.sqlite");
    let db = Db::open(&path).unwrap();
    let on: i64 = db
        .lock()
        .pragma_query_value(None, "secure_delete", |row| row.get(0))
        .unwrap();
    assert_eq!(on, 1);
    assert!(!written(&db.lock(), &path));
    // Without the pragma the text would stay in the file.
    let plain_path = dir.path().join("plain.sqlite");
    let plain = Connection::open(&plain_path).unwrap();
    plain.pragma_update(None, "journal_mode", "WAL").unwrap();
    plain.pragma_update(None, "secure_delete", "OFF").unwrap();
    assert!(written(&plain, &plain_path));
}

#[test]
fn opens_private_and_refuses_other_databases() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let db = Db::open(&path).unwrap();
    let version: i64 = db
        .lock()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let journal: String = db
        .lock()
        .pragma_query_value(None, "journal_mode", |row| row.get(0))
        .unwrap();
    assert_eq!(journal, "wal");
    drop(db);
    use std::os::unix::fs::PermissionsExt;
    let mode = std::fs::metadata(&path).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o600);
    // Opening again keeps it.
    Db::open(&path).unwrap();
    refuse_earlier_database(&path).unwrap();

    for (version, message) in [
        (19, "earlier pirc"),
        (1000, "earlier pirc"),
        (2040, "earlier pirc"),
        (1100, "pirc-gateway database"),
        (1149, "pirc-gateway database"),
        (5000, "does not know"),
    ] {
        let other = dir.path().join(format!("{version}.sqlite"));
        let connection = Connection::open(&other).unwrap();
        connection
            .execute_batch(&format!(
                "CREATE TABLE t (x); PRAGMA user_version = {version};"
            ))
            .unwrap();
        drop(connection);
        let error = Db::open(&other).err().unwrap();
        assert!(error.contains(message), "{error}");
    }
    // Beside a database elsewhere too: an earlier node's is refused, and a
    // Gateway's folder is named without a word about removing it.
    for version in [19, 2040] {
        assert!(
            refuse_earlier_database(&dir.path().join(format!("{version}.sqlite")))
                .unwrap_err()
                .contains("upgrades.md")
        );
    }
    for version in [1100, 1149] {
        let error =
            refuse_earlier_database(&dir.path().join(format!("{version}.sqlite"))).unwrap_err();
        assert!(error.contains("Gateway's state folder"), "{error}");
        assert!(!error.contains("delete"), "{error}");
    }
    let unversioned = dir.path().join("unversioned.sqlite");
    Connection::open(&unversioned)
        .unwrap()
        .execute_batch("CREATE TABLE t (x);")
        .unwrap();
    assert!(
        Db::open(&unversioned)
            .err()
            .unwrap()
            .contains("no pirc schema version")
    );
}

#[test]
fn a_project_being_deleted_is_fenced() {
    let db = Db::memory();
    let connection = db.lock();
    connection
        .add_workspace(
            "p",
            "node",
            "P",
            "/state/chat/p",
            ModeId::new("pot").unwrap(),
        )
        .unwrap();
    let session = connection.create_session("p", "/private/1", "u").unwrap();
    let upload = UploadRow {
        id: "upload_1".into(),
        owner_user: "u".into(),
        mime_type: "image/png".into(),
        byte_size: 1,
        storage_name: "a.bin".into(),
        sha256: "s".into(),
        kind: UploadKind::Image,
        filename: None,
        workspace_id: Some("p".into()),
        session_id: Some(session.id.clone()),
    };
    connection.create_upload(&upload).unwrap();
    assert_eq!(
        connection
            .begin_workspace_deletion("p", "v")
            .unwrap_err()
            .status,
        403
    );
    connection.begin_workspace_deletion("p", "u").unwrap();
    connection.begin_workspace_deletion("p", "u").unwrap();
    assert!(connection.list_workspaces().unwrap().is_empty());
    assert_eq!(connection.get_workspace("p").unwrap_err().status, 409);
    assert_eq!(
        connection
            .create_session("p", "/private/2", "u")
            .unwrap_err()
            .status,
        409
    );
    assert_eq!(
        connection
            .claim_session(&session.id, "u", false)
            .unwrap_err()
            .status,
        409
    );
    assert_eq!(connection.workspace_uploads("p").unwrap(), [upload]);
    // Not before its chats are gone.
    assert_eq!(
        connection
            .finish_workspace_deletion("p")
            .unwrap_err()
            .status,
        500
    );
    connection.finish_session_deletion(&session.id).unwrap();
    connection.finish_workspace_deletion("p").unwrap();
    assert!(connection.find_workspace("p").unwrap().is_none());
    assert_eq!(connection.get_upload("upload_1").unwrap_err().status, 404);
    assert_eq!(
        connection.workspace_deletion("p").unwrap().unwrap().status,
        DeletionStatus::Deleted
    );
}

fn store_with_session() -> (Db, String) {
    let db = Db::memory();
    let connection = db.lock();
    connection
        .add_workspace("w", "node", "W", "/w", ModeId::new("directory").unwrap())
        .unwrap();
    let session = connection.create_session("w", "/private/1", "u").unwrap();
    drop(connection);
    (db, session.id)
}

#[test]
fn stored_mode_ids_never_widen_to_directory() {
    let db = Db::memory();
    let db = db.lock();
    let custom = ModeId::new("research").unwrap();
    db.add_workspace("custom", "node", "Custom", "/custom", custom.clone())
        .unwrap();
    assert_eq!(db.list_workspaces().unwrap()[0].mode, custom);
    check_role(&db.list_workspaces().unwrap(), &[custom]).unwrap();
    assert!(
        check_role(
            &db.list_workspaces().unwrap(),
            &[ModeId::new("directory").unwrap()]
        )
        .is_err()
    );
    db.execute("UPDATE workspaces SET kind='INVALID' WHERE id='custom'", [])
        .unwrap();
    assert!(db.get_workspace("custom").is_err());
}

#[test]
fn workspaces_and_role_pin() {
    let db = Db::memory();
    let db = db.lock();
    db.add_workspace("b", "node", "B", "/b", ModeId::new("directory").unwrap())
        .unwrap();
    assert_eq!(
        db.add_workspace(
            "b",
            "node",
            "Other",
            "/c",
            ModeId::new("directory").unwrap()
        )
        .unwrap_err()
        .message,
        "Workspace ID or path is already registered"
    );
    assert_eq!(
        db.add_workspace("c", "node", "C", "/b", ModeId::new("directory").unwrap())
            .unwrap_err()
            .status,
        409
    );
    db.sync_workspaces(
        "node",
        &[pirc_config::ConfigWorkspace {
            mode: ModeId::new("directory").unwrap(),
            id: "a".into(),
            id_explicit: true,
            path: "/a".into(),
            display_name: "A".into(),
            defaults: serde_json::json!({ "x": 1 }).as_object().unwrap().clone(),
        }],
    )
    .unwrap();
    let listed = db.list_workspaces().unwrap();
    assert_eq!(
        listed.iter().map(|w| w.id.as_str()).collect::<Vec<_>>(),
        ["a", "b"]
    );
    assert_eq!(listed[0].defaults["x"], 1);
    check_role(&listed, &[ModeId::new("directory").unwrap()]).unwrap();
    assert!(
        check_role(&listed, &[ModeId::new("pot").unwrap()])
            .unwrap_err()
            .contains("incompatible with configured accepted modes")
    );
    let pots = db
        .ensure_chat_workspace("pots", "node", "Pots", "/s/chat/pots", "pot")
        .unwrap();
    assert_eq!(pots.mode, ModeId::new("pot").unwrap());
    assert_eq!(
        db.get_workspace("nope").unwrap_err().message,
        "Workspace not found"
    );
    // Capability authorization belongs to the catalog-aware route, not SQL storage.
    db.set_workspace_trust("pots", Some("h"), "u").unwrap();
    db.set_workspace_trust("a", Some("h"), "u").unwrap();
    assert_eq!(db.get_workspace_trust("a").unwrap().as_deref(), Some("h"));
    db.set_workspace_trust("a", None, "u").unwrap();
    assert_eq!(db.get_workspace_trust("a").unwrap(), None);
}

#[test]
fn sessions_names_and_deletion() {
    let (db, id) = store_with_session();
    let db = db.lock();
    let session = db.get_session(&id).unwrap();
    assert_eq!(
        (session.name.as_str(), session.name_source),
        (PLACEHOLDER_SESSION_NAME, NameSource::Auto)
    );
    assert!(db.auto_rename_session(&id, "Title").unwrap());
    assert!(!db.auto_rename_session(&id, "Title").unwrap());
    db.rename_session(&id, "Mine").unwrap();
    assert!(!db.auto_rename_session(&id, "Other").unwrap());
    assert_eq!(db.get_session(&id).unwrap().name, "Mine");
    assert_eq!(
        db.claim_session(&id, "v", false).unwrap_err().message,
        "Session belongs to another user"
    );
    db.claim_session(&id, "u", false).unwrap();
    assert_eq!(db.increment_epoch(&id).unwrap(), 1);
    assert_eq!(db.finish_session_deletion(&id).unwrap_err().status, 500);
    db.begin_session_deletion(&id, "u").unwrap();
    assert_eq!(
        db.claim_session(&id, "u", false).unwrap_err().message,
        "This chat is being deleted. Retry Delete to finish cleanup."
    );
    db.claim_session(&id, "u", true).unwrap();
    db.create_run(&id).unwrap();
    db.finish_session_deletion(&id).unwrap();
    assert_eq!(db.get_session(&id).unwrap_err().status, 404);
    assert_eq!(
        db.session_deletion(&id).unwrap(),
        Some(SessionDeletion {
            owner_user: "u".into(),
            status: DeletionStatus::Deleted,
        })
    );
}

#[test]
fn only_a_session_whose_run_was_cut_has_lost_output() {
    let (db, idle) = store_with_session();
    let db = db.lock();
    let session = |path: &str| db.create_session("w", path, "u").unwrap().id;
    let (running, stopped_in_order) = (session("/private/2"), session("/private/3"));
    // Its agent ended with the Node, as an idle one does.
    let run = db.create_run(&idle).unwrap();
    db.update_run(&run, RunStatus::Succeeded, None).unwrap();
    db.set_runner_state(&idle, RunnerState::Failed).unwrap();
    // Still open: the Node was killed.
    let run = db.create_run(&running).unwrap();
    db.update_run(&run, RunStatus::Running, None).unwrap();
    db.set_runner_state(&running, RunnerState::Ready).unwrap();
    // Cut by the Node's own stop.
    let run = db.create_run(&stopped_in_order).unwrap();
    db.update_run(&run, RunStatus::Interrupted, Some(NODE_RESTARTED))
        .unwrap();
    db.set_runner_state(&stopped_in_order, RunnerState::Failed)
        .unwrap();

    db.recover_startup().unwrap();
    let lost = |id: &str| db.get_session(id).unwrap().partial_output_lost;
    assert!(!lost(&idle));
    assert!(lost(&running));
    assert!(lost(&stopped_in_order));
}

#[test]
fn runs_commands_and_recovery() {
    let (db, id) = store_with_session();
    let db = db.lock();
    let run = db.create_run(&id).unwrap();
    assert_eq!(
        db.create_run(&id).unwrap_err().message,
        "Session already has an active run"
    );
    db.update_run(&run, RunStatus::Running, None).unwrap();
    db.update_run(&run, RunStatus::Failed, Some("boom"))
        .unwrap();
    let latest = db.latest_run(&id).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Failed);
    assert_eq!(latest.failure_reason.as_deref(), Some("boom"));
    assert!(latest.started_at.is_some() && latest.ended_at.is_some());
    // An auto-retry runs again: the end and the failure go.
    db.update_run(&run, RunStatus::Running, None).unwrap();
    let latest = db.latest_run(&id).unwrap().unwrap();
    assert_eq!((latest.ended_at, latest.failure_reason), (None, None));
    assert_eq!(
        db.get_session(&id).unwrap().run_status,
        Some(RunStatus::Running)
    );
    assert_eq!(
        db.active_runs().unwrap(),
        [(id.clone(), RunStatus::Running)]
    );

    let payload = serde_json::json!({ "type": "stop" });
    let (row, duplicate) = db.receive_command("c", &id, "h", &payload).unwrap();
    assert!(!duplicate);
    assert_eq!(
        (row.status, &row.payload),
        (CommandStatus::Received, &payload)
    );
    assert!(db.receive_command("c", &id, "h", &payload).unwrap().1);
    assert_eq!(
        db.receive_command("c", &id, "other", &payload)
            .unwrap_err()
            .message,
        "commandId was already used with a different payload"
    );
    db.update_command("c", CommandStatus::Dispatched, None, None)
        .unwrap();
    let interaction = db
        .create_interaction(&id, 1, "rpc", "select", &Map::new(), now_ms() + 60_000)
        .unwrap();
    db.acquire_lease(&id, "browser", false, 60_000).unwrap();
    db.set_runner_state(&id, RunnerState::Ready).unwrap();

    let recovery = db.recover_startup().unwrap();
    assert_eq!(
        recovery,
        Recovery {
            interrupted_runs: 1,
            stale_interactions: 1,
            unknown_commands: 1
        }
    );
    let latest = db.latest_run(&id).unwrap().unwrap();
    assert_eq!(latest.status, RunStatus::Interrupted);
    assert_eq!(latest.failure_reason.as_deref(), Some("node restarted"));
    assert_eq!(
        db.get_interaction(&interaction.id).unwrap().status,
        InteractionStatus::Stale
    );
    let command = db.get_command("c").unwrap();
    assert_eq!(command.status, CommandStatus::OutcomeUnknown);
    assert_eq!(
        command.error.as_deref(),
        Some("node restarted before RPC acceptance was recorded")
    );
    assert_eq!(db.get_lease(&id).unwrap(), None);
    let session = db.get_session(&id).unwrap();
    assert!(session.partial_output_lost);
    assert_eq!(session.runner_state, RunnerState::Stopped);
    db.update_command(
        "c",
        CommandStatus::Accepted,
        Some(&serde_json::json!({ "ok": true })),
        None,
    )
    .unwrap();
    assert_eq!(
        db.get_command("c").unwrap().result,
        serde_json::json!({ "ok": true })
    );
    assert_eq!(
        db.get_command("nope").unwrap_err().message,
        "Command not found"
    );
}

#[test]
fn every_device_sees_how_each_question_ended() {
    let (db, id) = store_with_session();
    let db = db.lock();
    let later = now_ms() + 60_000;
    let answered = db
        .create_interaction(&id, 1, "r1", "confirm", &Map::new(), later)
        .unwrap();
    db.create_interaction(&id, 1, "r2", "input", &Map::new(), later)
        .unwrap();
    db.create_interaction(&id, 1, "r3", "input", &Map::new(), now_ms() - 1)
        .unwrap();
    let open = db
        .create_interaction(&id, 1, "r4", "input", &Map::new(), later)
        .unwrap();
    // The first answer is kept and names its client; a second is refused.
    let ended = db
        .claim_interaction(
            &answered.id,
            &id,
            1,
            &serde_json::json!({ "confirmed": true }),
            Some("phone"),
        )
        .unwrap();
    assert_eq!(ended.answered_by.as_deref(), Some("phone"));
    assert!(ended.resolved_at.is_some());
    assert!(
        db.claim_interaction(
            &answered.id,
            &id,
            1,
            &serde_json::json!({ "confirmed": false }),
            Some("laptop")
        )
        .is_err()
    );
    db.cancel_interaction_by_rpc_id(&id, 1, "r2").unwrap();
    let recent = db.recent_interactions(&id).unwrap();
    let seen: Vec<(&str, InteractionStatus, Option<&str>)> = recent
        .iter()
        .map(|i| (i.rpc_id.as_str(), i.status, i.answered_by.as_deref()))
        .collect();
    assert_eq!(
        seen,
        [
            ("r1", InteractionStatus::Answered, Some("phone")),
            ("r2", InteractionStatus::Cancelled, None),
            ("r3", InteractionStatus::Expired, None),
            ("r4", InteractionStatus::Pending, None),
        ]
    );
    // A runner restart makes the open one stale, and it says so.
    db.stale_epoch_interactions(&id, 2).unwrap();
    let after = db.get_interaction(&open.id).unwrap();
    assert_eq!(after.status, InteractionStatus::Stale);
    assert!(after.resolved_at.is_some());
    // Ended questions drop out of snapshots after a while.
    db.execute(
        "UPDATE interactions SET resolved_at=?1, answered_at=?1, expires_at=?1",
        [now_ms() - RECENTLY_ENDED_MS - 1_000],
    )
    .unwrap();
    assert!(db.recent_interactions(&id).unwrap().is_empty());
}

#[test]
fn leases_and_interactions() {
    let (db, id) = store_with_session();
    let db = db.lock();
    let lease = db.acquire_lease(&id, "a", false, 60_000).unwrap();
    assert_eq!(lease.generation, 1);
    assert_eq!(
        db.acquire_lease(&id, "b", false, 60_000)
            .unwrap_err()
            .message,
        "Another client holds control"
    );
    assert_eq!(
        db.acquire_lease(&id, "a", false, 60_000)
            .unwrap()
            .generation,
        2
    );
    let forced = db.acquire_lease(&id, "b", true, 60_000).unwrap();
    assert_eq!(forced.generation, 3);
    assert_eq!(
        db.validate_lease(&id, "a", 2).unwrap_err().code,
        "lost_control"
    );
    db.heartbeat_lease(&id, "b", 3, 1_000).unwrap();
    let view = db.get_lease(&id).unwrap().unwrap();
    assert!(!view.expired);
    db.release_lease(&id, "b", 3).unwrap();
    assert_eq!(db.get_lease(&id).unwrap(), None);
    assert_eq!(
        db.acquire_lease("nope", "a", false, 1).unwrap_err().status,
        404
    );

    let later = now_ms() + 60_000;
    let first = db
        .create_interaction(&id, 1, "r1", "confirm", &Map::new(), later)
        .unwrap();
    db.create_interaction(&id, 1, "r2", "input", &Map::new(), later)
        .unwrap();
    db.create_interaction(&id, 1, "r3", "input", &Map::new(), now_ms() - 1)
        .unwrap();
    let pending = db.pending_interactions(&id).unwrap();
    assert_eq!(
        pending
            .iter()
            .map(|i| i.rpc_id.as_str())
            .collect::<Vec<_>>(),
        ["r1", "r2"]
    );
    assert_eq!(
        db.claim_interaction(&first.id, &id, 2, &Value::Null, None)
            .unwrap_err()
            .message,
        "Interaction is no longer answerable"
    );
    db.claim_interaction(
        &first.id,
        &id,
        1,
        &serde_json::json!({ "confirmed": true }),
        None,
    )
    .unwrap();
    assert_eq!(
        db.claim_interaction(&first.id, &id, 1, &Value::Null, None)
            .unwrap_err()
            .code,
        "stale_interaction"
    );
    assert!(
        db.cancel_interaction_by_rpc_id(&id, 1, "r2")
            .unwrap()
            .is_some()
    );
    assert_eq!(db.cancel_interaction_by_rpc_id(&id, 1, "r2").unwrap(), None);
    db.create_interaction(&id, 1, "r4", "input", &Map::new(), later)
        .unwrap();
    db.stale_epoch_interactions(&id, 2).unwrap();
    assert!(db.pending_interactions(&id).unwrap().is_empty());
    assert_eq!(db.get_interaction("nope").unwrap_err().status, 404);

    let upload = UploadRow {
        id: "upload_1".into(),
        owner_user: "u".into(),
        mime_type: "text/plain".into(),
        byte_size: 3,
        storage_name: "x.bin".into(),
        sha256: "s".into(),
        kind: UploadKind::File,
        filename: Some("a.txt".into()),
        workspace_id: None,
        session_id: None,
    };
    db.create_upload(&upload).unwrap();
    assert_eq!(db.get_upload("upload_1").unwrap(), upload);
    assert_eq!(
        db.get_upload("nope").unwrap_err().message,
        "Upload not found"
    );
}

#[test]
fn sessions_serialize_as_the_public_row() {
    let row = SessionRow {
        id: "session_1".into(),
        workspace_id: "w".into(),
        node_id: None,
        owner_user: Some("u".into()),
        name: PLACEHOLDER_SESSION_NAME.into(),
        name_source: NameSource::Auto,
        runner_state: RunnerState::Stopped,
        run_status: Some(RunStatus::WaitingInput),
        runner_epoch: 0,
        pinned_at: None,
        settled_at: None,
        unread: false,
        created_at: 1,
        updated_at: 2,
        private_session_path: "/secret".into(),
        pi_session_id: Some("pi".into()),
        partial_output_lost: true,
    };
    assert_eq!(
        serde_json::to_value(&row).unwrap(),
        serde_json::json!({ "id": "session_1", "workspaceId": "w", "nodeId": null,
                "name": "New session", "nameSource": "auto", "runnerState": "stopped",
                "runStatus": "waiting_input", "runnerEpoch": 0, "pinnedAt": null,
                "settledAt": null, "unread": false, "createdAt": 1, "updatedAt": 2 })
    );
    Db::memory();
}

#[test]
fn a_database_from_a_newer_node_is_refused_and_left_untouched() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("node.sqlite");
    drop(Db::open(&path).unwrap());
    let newer = SCHEMA_VERSION + 1;
    let connection = Connection::open(&path).unwrap();
    connection
        .execute_batch(&format!("PRAGMA user_version = {newer};"))
        .unwrap();
    drop(connection);
    let error = Db::open(&path).err().unwrap();
    assert!(error.contains("does not know"), "{error}");
    let connection = Connection::open(&path).unwrap();
    let version: i64 = connection
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, newer);
}

fn configured_workspace(id: &str, path: &str) -> pirc_config::ConfigWorkspace {
    pirc_config::ConfigWorkspace {
        mode: ModeId::new("directory").unwrap(),
        id: id.into(),
        id_explicit: false,
        path: path.into(),
        display_name: path.rsplit('/').next().unwrap_or(path).to_owned(),
        defaults: Map::new(),
    }
}

fn explicit_configured_workspace(id: &str, path: &str) -> pirc_config::ConfigWorkspace {
    pirc_config::ConfigWorkspace {
        id_explicit: true,
        ..configured_workspace(id, path)
    }
}

fn listed_at(db: &Connection) -> Vec<(String, String)> {
    let mut listed: Vec<(String, String)> = db
        .list_workspaces()
        .unwrap()
        .into_iter()
        .map(|workspace| (workspace.canonical_path, workspace.id))
        .collect();
    listed.sort();
    listed
}

#[test]
fn configured_workspace_reorder_keeps_ids_and_sessions_in_their_directory() {
    let db = Db::memory();
    let db = db.lock();
    db.sync_workspaces(
        "node",
        &[
            configured_workspace("workspace-1", "/alpha"),
            configured_workspace("workspace-2", "/beta"),
        ],
    )
    .unwrap();
    let session = db
        .create_session("workspace-1", "/sessions/alpha", "user")
        .unwrap();
    // As parsed again after gamma was inserted in front: the default ids
    // differ from the stored ones.
    let resolved = db
        .sync_workspaces(
            "node",
            &[
                configured_workspace("workspace-1", "/gamma"),
                configured_workspace("workspace-2", "/alpha"),
                configured_workspace("workspace-3", "/beta"),
            ],
        )
        .unwrap();
    assert_eq!(
        resolved
            .iter()
            .map(|workspace| (workspace.path.to_str().unwrap(), workspace.id.as_str()))
            .collect::<Vec<_>>(),
        [
            ("/gamma", "workspace-3"),
            ("/alpha", "workspace-1"),
            ("/beta", "workspace-2"),
        ]
    );
    assert_eq!(
        listed_at(&db),
        [
            ("/alpha".to_owned(), "workspace-1".to_owned()),
            ("/beta".to_owned(), "workspace-2".to_owned()),
            ("/gamma".to_owned(), "workspace-3".to_owned()),
        ]
    );
    let session = db.get_session(&session.id).unwrap();
    assert_eq!(session.workspace_id, "workspace-1");
    assert_eq!(
        db.session_workspace(&session).unwrap().canonical_path,
        "/alpha"
    );
}

#[test]
fn configured_workspace_removal_keeps_old_ids_and_sessions() {
    let db = Db::memory();
    let db = db.lock();
    db.sync_workspaces(
        "node",
        &[
            configured_workspace("workspace-1", "/alpha"),
            configured_workspace("workspace-2", "/beta"),
        ],
    )
    .unwrap();
    let session = db
        .create_session("workspace-1", "/sessions/alpha", "user")
        .unwrap();
    // Removing alpha shifts beta to index 0, where parsing gives it
    // workspace-1 again.
    db.sync_workspaces("node", &[configured_workspace("workspace-1", "/beta")])
        .unwrap();
    assert_eq!(
        listed_at(&db),
        [
            ("/alpha".to_owned(), "workspace-1".to_owned()),
            ("/beta".to_owned(), "workspace-2".to_owned()),
        ]
    );
    let session = db.get_session(&session.id).unwrap();
    assert_eq!(session.workspace_id, "workspace-1");
    assert_eq!(
        db.session_workspace(&session).unwrap().canonical_path,
        "/alpha"
    );
}

#[test]
fn configured_workspace_keeps_a_web_added_id_for_the_same_path() {
    let db = Db::memory();
    let db = db.lock();
    db.add_workspace(
        "workspace_web",
        "node",
        "Web",
        "/web",
        ModeId::new("directory").unwrap(),
    )
    .unwrap();
    db.sync_workspaces("node", &[configured_workspace("workspace-1", "/web")])
        .unwrap();
    assert_eq!(
        listed_at(&db),
        [("/web".to_owned(), "workspace_web".to_owned())]
    );
}

#[test]
fn explicit_id_conflicting_with_a_stored_path_is_rejected_without_redirecting() {
    let db = Db::memory();
    let db = db.lock();
    db.sync_workspaces(
        "node",
        &[
            configured_workspace("workspace-1", "/alpha"),
            configured_workspace("workspace-2", "/beta"),
        ],
    )
    .unwrap();
    let session = db
        .create_session("workspace-1", "/sessions/alpha", "user")
        .unwrap();
    let error = db
        .sync_workspaces(
            "node",
            &[explicit_configured_workspace("workspace-1", "/gamma")],
        )
        .unwrap_err();
    assert!(
        error.message.contains("PIRC_WORKSPACES[0]"),
        "{}",
        error.message
    );
    assert!(error.message.contains("workspace-1"), "{}", error.message);
    assert!(error.message.contains("/alpha"), "{}", error.message);
    assert!(error.message.contains("/gamma"), "{}", error.message);
    assert_eq!(
        listed_at(&db),
        [
            ("/alpha".to_owned(), "workspace-1".to_owned()),
            ("/beta".to_owned(), "workspace-2".to_owned()),
        ]
    );
    let session = db.get_session(&session.id).unwrap();
    assert_eq!(session.workspace_id, "workspace-1");
    assert_eq!(
        db.session_workspace(&session).unwrap().canonical_path,
        "/alpha"
    );

    let error = db
        .sync_workspaces("node", &[explicit_configured_workspace("alpha", "/alpha")])
        .unwrap_err();
    assert!(
        error.message.contains("PIRC_WORKSPACES[0]"),
        "{}",
        error.message
    );
    assert!(error.message.contains("alpha"), "{}", error.message);
    assert!(error.message.contains("workspace-1"), "{}", error.message);
    assert!(error.message.contains("/alpha"), "{}", error.message);
    assert_eq!(
        listed_at(&db),
        [
            ("/alpha".to_owned(), "workspace-1".to_owned()),
            ("/beta".to_owned(), "workspace-2".to_owned()),
        ]
    );
}

#[test]
fn configured_workspace_sync_is_atomic_when_a_later_entry_conflicts() {
    let db = Db::memory();
    let db = db.lock();
    db.sync_workspaces(
        "node",
        &[
            configured_workspace("workspace-1", "/alpha"),
            configured_workspace("workspace-2", "/beta"),
        ],
    )
    .unwrap();
    let error = db
        .sync_workspaces(
            "node",
            &[
                configured_workspace("workspace-1", "/gamma"),
                explicit_configured_workspace("workspace-2", "/delta"),
            ],
        )
        .unwrap_err();
    assert!(
        error.message.contains("PIRC_WORKSPACES[1]"),
        "{}",
        error.message
    );
    assert_eq!(
        listed_at(&db),
        [
            ("/alpha".to_owned(), "workspace-1".to_owned()),
            ("/beta".to_owned(), "workspace-2".to_owned()),
        ]
    );
}

#[test]
fn configured_workspace_duplicate_paths_are_rejected_together() {
    let db = Db::memory();
    let db = db.lock();
    let error = db
        .sync_workspaces(
            "node",
            &[
                configured_workspace("workspace-1", "/alpha"),
                configured_workspace("workspace-2", "/alpha"),
            ],
        )
        .unwrap_err();
    assert!(
        error.message.contains("PIRC_WORKSPACES[1]"),
        "{}",
        error.message
    );
    assert!(error.message.contains("/alpha"), "{}", error.message);
    assert!(listed_at(&db).is_empty());
}

#[test]
fn generated_ids_from_fresh_installs_avoid_explicit_generated_looking_ids() {
    let db = Db::memory();
    let db = db.lock();
    db.sync_workspaces(
        "node",
        &[
            configured_workspace("workspace-1", "/alpha"),
            explicit_configured_workspace("workspace-1", "/beta"),
        ],
    )
    .unwrap();
    assert_eq!(
        listed_at(&db),
        [
            ("/alpha".to_owned(), "workspace-2".to_owned()),
            ("/beta".to_owned(), "workspace-1".to_owned()),
        ]
    );
}

#[test]
fn fresh_install_keeps_sequential_generated_ids() {
    let db = Db::memory();
    let db = db.lock();
    let resolved = db
        .sync_workspaces(
            "node",
            &[
                configured_workspace("workspace-1", "/alpha"),
                configured_workspace("workspace-2", "/beta"),
                configured_workspace("workspace-3", "/gamma"),
            ],
        )
        .unwrap();
    assert_eq!(
        resolved
            .iter()
            .map(|workspace| workspace.id.as_str())
            .collect::<Vec<_>>(),
        ["workspace-1", "workspace-2", "workspace-3"]
    );
    assert_eq!(
        listed_at(&db),
        [
            ("/alpha".to_owned(), "workspace-1".to_owned()),
            ("/beta".to_owned(), "workspace-2".to_owned()),
            ("/gamma".to_owned(), "workspace-3".to_owned()),
        ]
    );
}

#[test]
fn explicit_id_matching_the_stored_path_updates_in_place() {
    let db = Db::memory();
    let db = db.lock();
    db.sync_workspaces("node", &[configured_workspace("workspace-1", "/alpha")])
        .unwrap();
    let session = db
        .create_session("workspace-1", "/sessions/alpha", "user")
        .unwrap();
    let mut entry = explicit_configured_workspace("workspace-1", "/alpha");
    entry.display_name = "Renamed".into();
    db.sync_workspaces("node", &[entry]).unwrap();
    assert_eq!(
        db.get_workspace("workspace-1").unwrap().display_name,
        "Renamed"
    );
    assert_eq!(
        db.get_session(&session.id).unwrap().workspace_id,
        "workspace-1"
    );
    assert_eq!(
        listed_at(&db),
        [("/alpha".to_owned(), "workspace-1".to_owned())]
    );
}

#[test]
fn deleted_workspace_ids_are_not_reused_for_new_paths() {
    let db = Db::memory();
    let db = db.lock();
    db.add_workspace(
        "workspace-1",
        "node",
        "Old",
        "/old",
        ModeId::new("directory").unwrap(),
    )
    .unwrap();
    db.execute(
        "INSERT INTO workspace_deletions VALUES ('workspace-1', 'user', 'deleted', 1)",
        [],
    )
    .unwrap();
    db.execute("DELETE FROM workspaces WHERE id='workspace-1'", [])
        .unwrap();
    db.sync_workspaces("node", &[configured_workspace("workspace-1", "/new")])
        .unwrap();
    assert_eq!(
        listed_at(&db),
        [("/new".to_owned(), "workspace-2".to_owned())]
    );
}

mod fixtures;
