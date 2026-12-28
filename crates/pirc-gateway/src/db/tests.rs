use super::*;

fn with_workspace(db: &Db) {
    db.lock()
        .sync_remote_workspaces(
            "n1",
            &[("w".into(), "W".into(), ModeId::new("chat").unwrap())],
        )
        .unwrap();
}

#[test]
fn wal_mode_retries_until_a_concurrent_write_transaction_finishes() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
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
    let path = dir.path().join("gateway.sqlite");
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

#[test]
fn upgrades_m8_state_without_carrying_unscoped_approvals_forward() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}
         PRAGMA user_version = {M8_DEV_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p','alice','Pot',1,1);
         INSERT INTO model_approvals
           (id,owner_user,pot_id,work_title,workspace_id,provider,model,state,created_at)
         VALUES ('pending','alice','p','Review','n:w','provider','model','pending',1),
                ('allowed','alice','p','Review','n:w','provider','model','allowed_once',1),
                ('used','alice','p','Review','n:w','provider','model','used',1);"
    ))
    .unwrap();
    // Keep the old grants young, so their missing scope is why they expire.
    old.execute(
        "UPDATE model_approvals SET created_at=?1",
        [crate::util::now_ms()],
    )
    .unwrap();
    drop(old);
    refuse_earlier_database(&path).unwrap();

    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    for (id, state) in [
        ("pending", "expired"),
        ("allowed", "expired"),
        ("used", "used"),
    ] {
        let actual: String = conn
            .query_row(
                "SELECT effective_state FROM model_approval_states WHERE id=?1",
                [id],
                |row| row.get(0),
            )
            .unwrap();
        assert_eq!(actual, state);
    }
}

/// Every table, index, view and trigger, with its SQL.
fn schema_objects(conn: &Connection) -> Vec<(String, String, Option<String>)> {
    pirc_migrations::fixture::schema_objects(conn).unwrap()
}

#[test]
fn development_databases_step_up_to_the_same_schema_as_a_new_one() {
    let fresh = Db::memory();
    let expected = schema_objects(&fresh.lock());
    let answers = format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}\n{POT_MESSAGE_HANDOVERS}\n{RUN_CHECKS}\n{COMMAND_DOMAINS}\n{INTERACTION_ANSWERS}"
    );
    let later = [
        (USAGE_ESTIMATED_SCHEMA_VERSION, USAGE_ESTIMATED),
        (
            HANDOVER_RECEIVER_NAME_SCHEMA_VERSION,
            HANDOVER_RECEIVER_NAME,
        ),
        (SESSION_CLEANUPS_SCHEMA_VERSION, SESSION_CLEANUPS),
        (DELETED_NOTERS_SCHEMA_VERSION, DELETED_NOTERS),
        (OPEN_ROOTS_INDEX_SCHEMA_VERSION, OPEN_ROOTS_INDEX),
        (
            OPEN_RESERVATIONS_INDEX_SCHEMA_VERSION,
            OPEN_RESERVATIONS_INDEX,
        ),
    ];
    for (version, steps) in [
        (M8_DEV_SCHEMA_VERSION, SCHEMA.to_owned()),
        (
            M9_STEP2_SCHEMA_VERSION,
            format!("{SCHEMA}\n{MODEL_APPROVAL_SCOPE}"),
        ),
        (
            M9_STEP3_SCHEMA_VERSION,
            format!("{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}"),
        ),
        (
            M9_STEP3_GATE_SCHEMA_VERSION,
            format!("{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}"),
        ),
        (
            M9_STEP3B_SCHEMA_VERSION,
            format!("{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}"),
        ),
        (
            M9_STEP4_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}"
            ),
        ),
        (
            M9_STEP5_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}"
            ),
        ),
        (
            M9_STEP6_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}"
            ),
        ),
        (
            M9_CLAIMS_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}"
            ),
        ),
        (
            M9_APPROVAL_LOGINS_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}"
            ),
        ),
        (
            M9_TOMBSTONES_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}"
            ),
        ),
        (
            M9_THINKING_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}"
            ),
        ),
        (
            M9_ORIGIN_RECORDS_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}"
            ),
        ),
        (
            M9_DEVICE_REVOCATIONS_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}"
            ),
        ),
        (
            M10_UPDATES_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}"
            ),
        ),
        (
            M10_DRAIN_FENCE_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}"
            ),
        ),
        (
            POT_APPEARANCE_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}"
            ),
        ),
        (
            POT_REPLIES_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}"
            ),
        ),
        (
            POT_MESSAGE_HANDOVERS_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}\n{POT_MESSAGE_HANDOVERS}"
            ),
        ),
        (
            RUN_CHECKS_SCHEMA_VERSION,
            format!(
                "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}\n{POT_MESSAGE_HANDOVERS}\n{RUN_CHECKS}"
            ),
        ),
        (INTERACTION_ANSWERS_SCHEMA_VERSION, answers.clone()),
    ]
    .into_iter()
    .chain((1..=later.len()).map(|count| {
        let steps: Vec<&str> = later[..count].iter().map(|(_, sql)| *sql).collect();
        let all = format!("{answers}\n{}", steps.join("\n"));
        (later[count - 1].0, all)
    })) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("gateway.sqlite");
        let old = Connection::open(&path).unwrap();
        old.execute_batch(&format!("{steps}\nPRAGMA user_version = {version};"))
            .unwrap();
        drop(old);
        refuse_earlier_database(&path).unwrap();
        let db = Db::open(&path).unwrap();
        let conn = db.lock();
        assert_eq!(schema_objects(&conn), expected, "from {version}");
        let check: String = conn
            .query_row("PRAGMA integrity_check", [], |row| row.get(0))
            .unwrap();
        assert_eq!(check, "ok");
    }
}

/// An approval card made before cards recorded the kept profile reads as not
/// keeping browser logins; a new one may record either.
#[test]
fn upgrades_cards_made_before_they_recorded_the_kept_profile() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}
         PRAGMA user_version = {M9_CLAIMS_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p','alice','Pot',1,1);
         INSERT INTO effect_approvals (id,owner_user,pot_id,op,args_digest,args_preview,args_json,
          target,effect_class,trust,origin,pot_revision,created_at)
         VALUES ('old','alice','p','web_fetch','{digest}','{{}}','{{}}','example.com','read',
          'clean','user',1,1);",
        digest = "0".repeat(64)
    ))
    .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let kept: i64 = conn
        .query_row(
            "SELECT keeps_browser_logins FROM effect_approval_states WHERE id='old'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(kept, 0);
    assert!(
        conn.execute("UPDATE effect_approvals SET keeps_browser_logins=2", [])
            .is_err()
    );
}

/// Approval cards and grants made before a deleted pot's work kept a record
/// survive the step to 1131 as they were, and the tables then allow a card
/// that has no pot.
#[test]
fn the_step_to_1131_keeps_cards_and_grants_and_allows_cards_without_a_pot() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}
         PRAGMA user_version = {M9_APPROVAL_LOGINS_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p','alice','Pot',1,1);
         INSERT INTO effect_approvals (id,owner_user,pot_id,session_id,op,args_digest,args_preview,
          args_json,target,effect_class,trust,origin,pot_revision,created_at,reason,
          keeps_browser_logins)
         VALUES ('old','alice','p','s1','web_fetch','{digest}','{{}}','{{}}','page:https://a.test',
          'raw_page_access','external','pot',1,1,'why',1);
         INSERT INTO effect_grants (id,owner_user,pot_id,scope_kind,scope_id,effect_class,target,
          pot_revision,approval_id,created_at,expires_at,reason)
         VALUES ('g1','alice','p','work_session','s1','raw_page_access','page:https://a.test',1,
          'old',1,9,'why');",
        digest = "0".repeat(64)
    ))
    .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let card: (String, String, i64, String) = conn
        .query_row(
            "SELECT pot_id,reason,keeps_browser_logins,effective_state
             FROM effect_approval_states WHERE id='old'",
            [],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?)),
        )
        .unwrap();
    assert_eq!(
        card,
        ("p".to_owned(), "why".to_owned(), 1, "expired".to_owned())
    );
    let grants: i64 = conn
        .query_row(
            "SELECT count(*) FROM effect_grants WHERE pot_id='p'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(grants, 1);
    // (Made at time 1, so the view reads it as past its 24 hours.)
    // A card of a deleted pot's work has no pot, and still belongs to its
    // work session.
    conn.execute(
        "INSERT INTO pot_work_tombstones (session_id,owner_user,trust,title,deleted_pot_name,created_at)
         VALUES ('s2','alice','external','Fix','Gone',1)",
        [],
    )
    .unwrap();
    let insert = |session: Option<&str>| {
        conn.execute(
            "INSERT INTO effect_approvals (id,owner_user,pot_id,session_id,op,args_digest,
              args_preview,args_json,target,effect_class,trust,origin,pot_revision,created_at)
             VALUES (?1,'alice',NULL,?2,'write','0000000000000000000000000000000000000000000000000000000000000000',
              '{}','{}','tool:write','reversible_effect','external','user',0,?3)",
            rusqlite::params![format!("c-{session:?}"), session, crate::util::now_ms()],
        )
    };
    insert(Some("s2")).unwrap();
    assert!(
        insert(None).is_err(),
        "a card names a pot or a work session"
    );
    let (name, state): (String, String) = conn
        .query_row(
            "SELECT deleted_pot_name,effective_state FROM effect_approval_states
             WHERE pot_id IS NULL",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .unwrap();
    assert_eq!((name.as_str(), state.as_str()), ("Gone", "pending"));
    // A pot's card still ends with the pot.
    conn.execute("DELETE FROM pots WHERE id='p'", []).unwrap();
    let left: i64 = conn
        .query_row("SELECT count(*) FROM effect_approvals", [], |row| {
            row.get(0)
        })
        .unwrap();
    assert_eq!(left, 1);
    let check: String = conn
        .query_row("PRAGMA integrity_check", [], |row| row.get(0))
        .unwrap();
    assert_eq!(check, "ok");
}

/// A pot's thinking level may be `max` from 1132. The step keeps every row of
/// the two tables that hold a level, in the same order, and what hangs on
/// them: the indexes, the view over the approvals, the cascade from the pot.
#[test]
fn the_step_to_1132_keeps_pot_runtime_and_approvals_and_allows_max() {
    // The 1131 tables did not allow `max`.
    let before_max = SCHEMA.replace("'xhigh','max'", "'xhigh'");
    assert_ne!(before_max, SCHEMA);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{before_max}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}
         PRAGMA user_version = {M9_TOMBSTONES_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p1','alice','One',1,1), ('p2','alice','Two',2,2);
         INSERT INTO pot_runtime (pot_id,thinking,thinking_auto,session_id,autonomy_interval_s,
          next_review_at,last_engaged_at,active_fallback,context_trust,context_external_since,
          context_started_at)
         VALUES ('p1','xhigh',1,'s1',7200,50,40,1,'clean',NULL,30),
                ('p2','off',0,NULL,NULL,NULL,NULL,0,'external',20,10);
         INSERT INTO model_approvals (id,owner_user,pot_id,work_title,workspace_id,provider,model,
          thinking,causal_root,depth,reason,estimate_micros,remaining_micros,state,deny_reason,
          created_at,answered_at,used_at,instruction,instruction_digest,pot_revision,context_trust)
         VALUES ('a1','alice','p1','Work','node:repo','oauth:anthropic','m','xhigh','root',2,'why',5,9,
          'pending',NULL,100,NULL,NULL,'Do it.','{digest}',1,'clean'),
                ('a2','alice','p2','Other','node:repo','oauth:anthropic','m',NULL,NULL,0,'',0,NULL,
          'denied','no',90,95,NULL,NULL,NULL,NULL,'external'),
                ('a3','alice','p1','Third','node:repo','oauth:anthropic','m','low',NULL,0,'',0,NULL,
          'pending',NULL,110,NULL,NULL,'Do.','{digest}',1,'external');
         DELETE FROM model_approvals WHERE id='a3';",
        digest = "0".repeat(64)
    ))
    .unwrap();
    let rows = |conn: &Connection, table: &str| -> Vec<Vec<rusqlite::types::Value>> {
        let mut statement = conn
            .prepare(&format!("SELECT rowid, * FROM {table} ORDER BY rowid"))
            .unwrap();
        let columns = statement.column_count();
        statement
            .query_map([], |row| {
                (0..columns).map(|i| row.get(i)).collect::<Result<_, _>>()
            })
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    let names = |conn: &Connection, table: &str| -> Vec<String> {
        conn.prepare(&format!("SELECT name FROM pragma_table_info('{table}')"))
            .unwrap()
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    assert!(
        old.execute(
            "UPDATE pot_runtime SET thinking='max' WHERE pot_id='p1'",
            []
        )
        .is_err(),
        "1131 does not allow max"
    );
    let runtime_before = rows(&old, "pot_runtime");
    let approvals_before = rows(&old, "model_approvals");
    let runtime_columns = names(&old, "pot_runtime");
    let approval_columns = names(&old, "model_approvals");
    drop(old);

    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    // Later steps add columns after these; the ones of 1131 are as they were.
    let width = runtime_before[0].len();
    let runtime_now: Vec<_> = rows(&conn, "pot_runtime")
        .into_iter()
        .map(|mut row| {
            row.truncate(width);
            row
        })
        .collect();
    assert_eq!(runtime_now, runtime_before);
    assert_eq!(rows(&conn, "model_approvals"), approvals_before);
    assert_eq!(
        names(&conn, "pot_runtime")[..runtime_columns.len()],
        runtime_columns[..]
    );
    assert_eq!(names(&conn, "model_approvals"), approval_columns);
    assert_eq!(runtime_before.len(), 2);
    assert_eq!(approvals_before.len(), 2);
    let fresh = Db::memory();
    assert_eq!(schema_objects(&conn), schema_objects(&fresh.lock()));

    // The view over the approvals still reads them; the first is past its day.
    let states: Vec<(String, String)> = conn
        .prepare("SELECT id,effective_state FROM model_approval_states ORDER BY approval_order")
        .unwrap()
        .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(
        states,
        [
            ("a1".to_owned(), "expired".to_owned()),
            ("a2".to_owned(), "denied".to_owned())
        ]
    );
    // `max` is allowed now, and the other levels and bounds still hold.
    conn.execute(
        "UPDATE pot_runtime SET thinking='max' WHERE pot_id='p1'",
        [],
    )
    .unwrap();
    conn.execute(
        "UPDATE model_approvals SET thinking='max' WHERE id='a1'",
        [],
    )
    .unwrap();
    assert!(
        conn.execute(
            "UPDATE pot_runtime SET thinking='beyond' WHERE pot_id='p1'",
            []
        )
        .is_err()
    );
    assert!(
        conn.execute(
            "UPDATE model_approvals SET thinking='beyond' WHERE id='a1'",
            []
        )
        .is_err()
    );
    // The pot still owns both: deleting it deletes them.
    conn.execute("DELETE FROM pots WHERE id='p1'", []).unwrap();
    let left: (i64, i64) = conn
        .query_row(
            "SELECT (SELECT count(*) FROM pot_runtime),(SELECT count(*) FROM model_approvals)",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .unwrap();
    assert_eq!(left, (1, 1));
    let check: String = conn
        .query_row("PRAGMA integrity_check", [], |row| row.get(0))
        .unwrap();
    assert_eq!(check, "ok");
    let keys: i64 = conn
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |row| {
            row.get(0)
        })
        .unwrap();
    assert_eq!(keys, 0);
}

/// From 1133 an instruction records the pot that sent it, a schedule who
/// proposed it, and a pot's runtime the trust its review interval and thinking
/// level were set at. The step keeps every row of the tables it adds columns
/// to, and says what it cannot know: an old instruction has no sender, an old
/// schedule is the user's unless an agent session of a pot saved it, an old
/// setting is not known to be clean.
#[test]
fn the_step_to_1133_keeps_rows_and_records_who_made_what() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}
         PRAGMA user_version = {M9_THINKING_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p1','alice','One',1,1), ('p2','alice','Two',2,2);
         INSERT INTO pot_runtime (pot_id,thinking,session_id,autonomy_interval_s,context_trust)
         VALUES ('p1','high','pot-session',7200,'clean'), ('p2','low',NULL,NULL,'external');
         INSERT INTO pot_past_sessions (session_id,pot_id,ended_at) VALUES ('old-pot-session','p2',3);
         INSERT INTO pot_works (id,owner_user,pot_id,session_id,workspace_id,title,provider,model,
          created_at,updated_at)
         VALUES ('w1','alice','p1','work-session','node:repo','Work','p','m',1,1);
         INSERT INTO pot_work_instructions (id,work_id,causal_root,body,state,created_at,pot_revision)
         VALUES ('i1','w1',NULL,'Do it.','delivered',5,1), ('i2','w1','root','Again.','sending',6,NULL);
         INSERT INTO pot_work_tombstones (session_id,owner_user,trust,title,deleted_pot_name,created_at)
         VALUES ('gone-work','alice','clean','Gone','Old pot',1);
         INSERT INTO schedules (id,owner_user,workspace_id,title,prompt,cron,timezone,status,
          created_by_session,created_at,updated_at)
         VALUES ('by-user','alice','w','A','Do A','0 9 * * *','UTC','active',NULL,1,1),
                ('by-chat','alice','w','B','Do B','0 9 * * *','UTC','active','chat-session',2,2),
                ('by-pot','alice','w','C','Do C','0 9 * * *','UTC','active','pot-session',3,3),
                ('by-old-pot','alice','w','D','Do D','0 9 * * *','UTC','active','old-pot-session',4,4),
                ('by-work','alice','w','E','Do E','0 9 * * *','UTC','active','work-session',5,5),
                ('by-gone','alice','w','F','Do F','0 9 * * *','UTC','paused','gone-work',6,6);
         INSERT INTO schedule_proposals (id,owner_user,session_id,schedule_id,spec_json,status,
          expires_at,created_at,operation,context_trust)
         VALUES ('sp1','alice','pot-session',NULL,'{{}}','pending',9,1,'save','external');"
    ))
    .unwrap();
    // `pots` is not compared: the step to 1137 gives it new columns (see
    // `the_step_to_1137_...`).
    let tables = [
        "pot_runtime",
        "pot_works",
        "pot_work_instructions",
        "schedules",
        "schedule_proposals",
    ];
    let rows =
        |conn: &Connection, table: &str, columns: &[String]| -> Vec<Vec<rusqlite::types::Value>> {
            let mut statement = conn
                .prepare(&format!(
                    "SELECT rowid, {} FROM {table} ORDER BY rowid",
                    columns.join(",")
                ))
                .unwrap();
            let width = columns.len() + 1;
            statement
                .query_map([], |row| {
                    (0..width).map(|i| row.get(i)).collect::<Result<_, _>>()
                })
                .unwrap()
                .collect::<Result<_, _>>()
                .unwrap()
        };
    let names = |conn: &Connection, table: &str| -> Vec<String> {
        conn.prepare(&format!("SELECT name FROM pragma_table_info('{table}')"))
            .unwrap()
            .query_map([], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    let before: Vec<_> = tables
        .iter()
        .map(|table| {
            let columns = names(&old, table);
            (rows(&old, table, &columns), columns)
        })
        .collect();
    drop(old);

    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    for (table, (data, columns)) in tables.iter().zip(&before) {
        assert_eq!(&rows(&conn, table, columns), data, "{table}");
        assert!(!data.is_empty(), "{table}");
    }
    let fresh = Db::memory();
    assert_eq!(schema_objects(&conn), schema_objects(&fresh.lock()));

    // No sender for what was admitted before.
    let senders: Vec<Option<String>> = conn
        .prepare("SELECT sender_pot_id FROM pot_work_instructions ORDER BY rowid")
        .unwrap()
        .query_map([], |row| row.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(senders, [None, None]);
    // A schedule is the user's unless an agent session of a pot, of a pot's
    // earlier context or of a pot's work saved it.
    let proposers: Vec<(String, String, Option<String>, String)> = conn
        .prepare(
            "SELECT id,proposer_kind,proposer_pot,proposer_trust FROM schedules ORDER BY rowid",
        )
        .unwrap()
        .query_map([], |row| {
            Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?))
        })
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    let pot = |id: &str, pot: Option<&str>| {
        (
            id.to_owned(),
            "pot".to_owned(),
            pot.map(str::to_owned),
            "external".to_owned(),
        )
    };
    assert_eq!(
        proposers,
        [
            (
                "by-user".to_owned(),
                "user".to_owned(),
                None,
                "clean".to_owned()
            ),
            (
                "by-chat".to_owned(),
                "user".to_owned(),
                None,
                "clean".to_owned()
            ),
            pot("by-pot", Some("p1")),
            pot("by-old-pot", Some("p2")),
            pot("by-work", Some("p1")),
            pot("by-gone", None),
        ]
    );
    let proposal: Option<String> = conn
        .query_row(
            "SELECT proposer_pot FROM schedule_proposals WHERE id='sp1'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(proposal, None);
    // A setting of unknown trust is not clean; the columns only allow the two.
    let settings: Vec<(String, String)> = conn
        .prepare("SELECT autonomy_trust,thinking_trust FROM pot_runtime ORDER BY rowid")
        .unwrap()
        .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(
        settings,
        vec![("external".to_owned(), "external".to_owned()); 2]
    );
    for statement in [
        "UPDATE pot_runtime SET autonomy_trust='trusted'",
        "UPDATE pot_runtime SET thinking_trust='trusted'",
        "UPDATE schedules SET proposer_trust='trusted'",
        "UPDATE schedules SET proposer_kind='agent'",
    ] {
        assert!(conn.execute(statement, []).is_err(), "{statement}");
    }
    // The pot still owns its runtime, work and instructions.
    conn.execute("DELETE FROM pots WHERE id='p1'", []).unwrap();
    let left: (i64, i64, i64) = conn
        .query_row(
            "SELECT (SELECT count(*) FROM pot_runtime),(SELECT count(*) FROM pot_works),
                    (SELECT count(*) FROM pot_work_instructions)",
            [],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .unwrap();
    assert_eq!(left, (1, 0, 0));
    let check: String = conn
        .query_row("PRAGMA integrity_check", [], |row| row.get(0))
        .unwrap();
    assert_eq!(check, "ok");
    let keys: i64 = conn
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |row| {
            row.get(0)
        })
        .unwrap();
    assert_eq!(keys, 0);
}

/// Each step runs in a transaction of its own: when one of a step's
/// statements fails, none of that step's changes stays and the database
/// stays at the version before that step (here the first step it tries).
#[test]
fn a_failed_step_up_leaves_the_database_as_it_was() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    // The second change of the step-up cannot apply: its column exists.
    old.execute_batch(&format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}
         ALTER TABLE effect_grants ADD COLUMN reason TEXT;
         PRAGMA user_version = {M9_STEP3_SCHEMA_VERSION};"
    ))
    .unwrap();
    drop(old);
    assert!(Db::open(&path).is_err());
    let conn = Connection::open(&path).unwrap();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, M9_STEP3_SCHEMA_VERSION);
    let approval_reason: i64 = conn
        .query_row(
            "SELECT count(*) FROM pragma_table_info('effect_approvals') WHERE name='reason'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(approval_reason, 0);
}

#[test]
fn upgrades_step_2_state_keeping_activity_and_marking_old_provenance_external() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}
         {MODEL_APPROVAL_SCOPE}
         PRAGMA user_version = {M9_STEP2_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p','alice','Pot',1,1);
         INSERT INTO pot_permissions (pot_id) VALUES ('p');
         INSERT INTO pot_runtime (pot_id) VALUES ('p');
         INSERT INTO pot_reminders (id,pot_id,owner_user,note,due_at,created_at)
         VALUES ('r','p','alice','Check the build',9,1);
         INSERT INTO pot_activity (id,owner_user,pot_id,pot_name,pot_avatar_color,at,kind,summary)
         VALUES ('a1','alice','p','Pot',1,5,'created','Pot was created'),
                ('a2','alice','p','Pot',1,5,'loop_guard','Message refused');"
    ))
    .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let rows: Vec<(String, String, Option<String>)> = conn
        .prepare("SELECT id, kind, trust FROM pot_activity ORDER BY at, rowid")
        .unwrap()
        .query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(
        rows,
        [
            ("a1".to_owned(), "created".to_owned(), None),
            ("a2".to_owned(), "loop_guard".to_owned(), None),
        ]
    );
    // Unknown provenance is not clean; the preset is the default.
    let (context, preset, reminder): (String, String, String) = conn
        .query_row(
            "SELECT r.context_trust, m.trust_preset, x.trust FROM pot_runtime r
             JOIN pot_permissions m ON m.pot_id=r.pot_id
             JOIN pot_reminders x ON x.pot_id=r.pot_id",
            [],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .unwrap();
    assert_eq!(
        (context.as_str(), preset.as_str(), reminder.as_str()),
        ("external", "standard", "external")
    );
    conn.execute(
        "INSERT INTO pot_activity (id,owner_user,pot_id,pot_name,at,kind,summary,trust)
         VALUES ('a3','alice','p','Pot',6,'refused','Refused','external')",
        [],
    )
    .unwrap();
}

#[test]
fn upgrades_step_3_state_with_the_reader_tables() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}
         {MODEL_APPROVAL_SCOPE}
         {POT_TRUST}
         {TOOL_GATE}
         PRAGMA user_version = {M9_STEP3_GATE_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p','alice','Pot',1,1);"
    ))
    .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    conn.execute(
        "INSERT INTO pot_known_urls (pot_id,url,source,created_at)
         VALUES ('p','https://example.com/','user',1)",
        [],
    )
    .unwrap();
    let count: i64 = conn
        .query_row("SELECT count(*) FROM pot_known_urls", [], |row| row.get(0))
        .unwrap();
    assert_eq!(count, 1);
}

/// A note written before memory provenance keeps its text and trust; its
/// origin is unknown, it names no run, it is not promoted, and the time it
/// was written is its last change time.
#[test]
fn upgrades_step_3b_notes_with_unknown_provenance() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}
         {MODEL_APPROVAL_SCOPE}
         {POT_TRUST}
         {TOOL_GATE}
         {READER}
         PRAGMA user_version = {M9_STEP3B_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p','alice','Pot',1,1);
         INSERT INTO pot_memory (id,pot_id,content,revision,created_at,updated_at,trust)
         VALUES ('m','p','CI runs at 2am',3,1,2,'clean');"
    ))
    .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    type Row = (
        String,
        i64,
        String,
        Option<String>,
        String,
        Option<i64>,
        Option<i64>,
    );
    let row: Row = conn
        .query_row(
            "SELECT content,revision,trust,wake_id,origin,promoted_revision,written_at
             FROM pot_memory",
            [],
            |row| {
                Ok((
                    row.get(0)?,
                    row.get(1)?,
                    row.get(2)?,
                    row.get(3)?,
                    row.get(4)?,
                    row.get(5)?,
                    row.get(6)?,
                ))
            },
        )
        .unwrap();
    assert_eq!(
        row,
        (
            "CI runs at 2am".to_owned(),
            3,
            "clean".to_owned(),
            None,
            "unknown".to_owned(),
            None,
            // Its last change time.
            Some(2)
        )
    );
    assert!(
        conn.execute("UPDATE pot_memory SET origin='trusted'", [])
            .is_err()
    );
}

/// A pot made before capability combinations keeps its settings and has no
/// stored confirmation.
#[test]
fn upgrades_step_4_pots_without_a_combination_confirmation() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}
         {MODEL_APPROVAL_SCOPE}
         {POT_TRUST}
         {TOOL_GATE}
         {READER}
         {PROVENANCE}
         PRAGMA user_version = {M9_STEP4_SCHEMA_VERSION};
         INSERT INTO pots (id,owner_user,name,revision,created_at,updated_at)
         VALUES ('p','alice','Pot',4,1,1);"
    ))
    .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let row: (String, i64, Option<i64>) = conn
        .query_row(
            "SELECT name,revision,combination_confirmed_revision FROM pots WHERE id='p'",
            [],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .unwrap();
    assert_eq!(row, ("Pot".to_owned(), 4, None));
    conn.execute(
        "UPDATE pots SET combination_confirmed_revision=4 WHERE id='p'",
        [],
    )
    .unwrap();
    assert!(
        conn.execute(
            "UPDATE pots SET combination_confirmed_revision=0 WHERE id='p'",
            []
        )
        .is_err()
    );
}

#[test]
fn known_urls_are_checked_capped_and_deleted_with_their_pot() {
    let db = Db::memory();
    let conn = db.lock();
    conn.execute_batch(
        "INSERT INTO pots (id,owner_user,name,created_at,updated_at)
         VALUES ('p','alice','Pot',1,1), ('q','alice','Other',1,1);",
    )
    .unwrap();
    let insert = |pot: &str, url: &str, source: &str, at: i64| {
        conn.execute(
            "INSERT INTO pot_known_urls (pot_id,url,source,created_at) VALUES (?1,?2,?3,?4)",
            params![pot, url, source, at],
        )
    };
    for (url, source) in [
        ("http://a", "user"),
        ("https://example.com/search?q=1", "search"),
        (
            &format!("https://example.com/{}", "x".repeat(2028)),
            "digest",
        ),
    ] {
        insert("p", url, source, 1).unwrap_or_else(|error| panic!("{url}: {error}"));
    }
    for (url, source) in [
        ("http://", "user"),
        ("ftp://example.com/", "user"),
        ("HTTPS://example.com/", "user"),
        ("javascript:alert(1)", "user"),
        (&format!("https://example.com/{}", "x".repeat(2029)), "user"),
        ("https://example.com/other", "page"),
    ] {
        assert!(insert("p", url, source, 1).is_err(), "{url} {source}");
    }
    assert!(insert("p", "http://a", "search", 2).is_err());
    assert!(insert("missing", "https://example.com/", "user", 1).is_err());
    // The newest `POT_KNOWN_URLS_MAX` stay; other pots keep theirs.
    let cap = i64::try_from(pirc_protocol::reader::POT_KNOWN_URLS_MAX).unwrap();
    insert("q", "https://example.com/q", "user", 0).unwrap();
    for at in 0..cap {
        insert("p", &format!("https://example.com/{at}"), "search", 10 + at).unwrap();
    }
    let urls = |pot: &str| -> Vec<String> {
        conn.prepare("SELECT url FROM pot_known_urls WHERE pot_id=?1 ORDER BY created_at")
            .unwrap()
            .query_map([pot], |row| row.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    let kept = urls("p");
    assert_eq!(kept.len(), pirc_protocol::reader::POT_KNOWN_URLS_MAX);
    assert_eq!(kept[0], "https://example.com/0");
    assert_eq!(urls("q"), ["https://example.com/q"]);
    conn.execute("DELETE FROM pots WHERE id='p'", []).unwrap();
    assert!(urls("p").is_empty());
    assert_eq!(urls("q").len(), 1);
}

#[test]
fn the_reader_model_setting_is_both_parts_or_neither() {
    let db = Db::memory();
    let conn = db.lock();
    let set = |owner: &str, provider: Option<&str>, model: Option<&str>| {
        conn.execute(
            "INSERT INTO pot_reader_settings (owner_user,provider,model,updated_at)
             VALUES (?1,?2,?3,1)",
            params![owner, provider, model],
        )
    };
    set("a", Some("anthropic"), Some("small")).unwrap();
    set("b", None, None).unwrap();
    assert!(set("c", Some("anthropic"), None).is_err());
    assert!(set("d", None, Some("small")).is_err());
    assert!(set("e", Some(""), Some("small")).is_err());
    assert!(set("f", Some("p"), Some(&"m".repeat(501))).is_err());
    assert!(set("a", None, None).is_err());
    let revision: i64 = conn
        .query_row(
            "SELECT revision FROM pot_reader_settings WHERE owner_user='b'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(revision, 1);
}

#[test]
fn refuses_databases_from_earlier_releases() {
    for version in [19, 1000, 1010, 1034] {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("gateway.sqlite");
        let old = Connection::open(&path).unwrap();
        old.execute_batch(&format!(
            "CREATE TABLE workspaces (id TEXT); PRAGMA user_version = {version};"
        ))
        .unwrap();
        drop(old);
        let error = Db::open(&path).err().unwrap();
        assert!(error.contains("earlier pirc"), "{error}");
        assert!(error.contains("upgrades.md"), "{error}");
        assert!(refuse_earlier_database(&path).is_err());
    }
}

#[test]
fn refuses_unversioned_databases() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("other.sqlite");
    Connection::open(&path)
        .unwrap()
        .execute_batch("CREATE TABLE x (y TEXT);")
        .unwrap();
    assert!(Db::open(&path).err().unwrap().contains("no pirc schema"));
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
fn creates_and_reopens() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    drop(Db::open(&path).unwrap());
    let db = Db::open(&path).unwrap();
    let version: i64 = db
        .lock()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let mode = std::fs::metadata(&path).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o600);
}

#[test]
fn startup_rejects_commands_that_were_received_but_never_dispatched() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let payload = json!({ "type": "prompt" });
    let session = {
        let db = Db::open(&path).unwrap();
        with_workspace(&db);
        let conn = db.lock();
        let session = conn
            .create_session("n1:w", "node://n1/r1", "n1", "r1", "u")
            .unwrap();
        for id in ["unsent", "sent", "answered", "refused"] {
            conn.receive_command(id, &session.id, "h", &payload)
                .unwrap();
        }
        conn.update_command("sent", "dispatched", None, None)
            .unwrap();
        conn.update_command("answered", "accepted", Some(&json!({ "ok": true })), None)
            .unwrap();
        conn.update_command("refused", "rejected", None, Some("Node is offline"))
            .unwrap();
        assert_eq!(conn.get_command("unsent").unwrap().status, "received");
        session
    };

    // The process "restarts": a new Db on the same file, then startup recovery.
    let db = Db::open(&path).unwrap();
    let recovered = db.lock().recover_startup().unwrap();
    assert_eq!(recovered.rejected_commands, 1);
    assert_eq!(recovered.unknown_commands, 1);
    let conn = db.lock();
    let unsent = conn.get_command("unsent").unwrap();
    assert_eq!(unsent.status, "rejected");
    assert_eq!(
        unsent.error.as_deref(),
        Some("gateway restarted before dispatch")
    );
    // Only the unsent command changed; everything that may have reached a Node
    // keeps its own recovery rule.
    assert_eq!(conn.get_command("sent").unwrap().status, "outcome_unknown");
    assert_eq!(conn.get_command("answered").unwrap().status, "accepted");
    let refused = conn.get_command("refused").unwrap();
    assert_eq!(refused.status, "rejected");
    assert_eq!(refused.error.as_deref(), Some("Node is offline"));

    // Sending the same commandId again is a duplicate that reports the rejection;
    // it neither re-executes nor changes the command, and a different payload
    // under that id is still a conflict.
    let (again, duplicate) = conn
        .receive_command("unsent", &session.id, "h", &payload)
        .unwrap();
    assert!(duplicate);
    assert_eq!(again.status, "rejected");
    assert_eq!(
        conn.receive_command("unsent", &session.id, "other", &payload)
            .unwrap_err()
            .code,
        "conflict"
    );

    // Every session's event stream starts over under a new epoch.
    assert_eq!(
        conn.get_session(&session.id).unwrap().runner_epoch,
        session.runner_epoch + 1
    );

    // A second recovery finds no command left to reject.
    let again = conn.recover_startup().unwrap();
    assert_eq!(again.rejected_commands, 0);
}

#[test]
fn sessions() {
    let db = Db::memory();
    with_workspace(&db);
    let conn = db.lock();
    let session = conn
        .create_session("n1:w", "node://n1/r1", "n1", "r1", "u")
        .unwrap();
    let public = session.public();
    assert_eq!(public["name"], "New session");
    assert_eq!(public["nameSource"], "auto");
    assert_eq!(public["nodeId"], "n1");
    assert!(public.get("ownerUser").is_none());
    assert!(public.get("piSessionId").is_none());
    assert_eq!(
        conn.resolve_remote_session("n1", "r1").unwrap().as_deref(),
        Some(session.id.as_str())
    );
    assert!(conn.auto_rename_session(&session.id, "Title").unwrap());
    conn.rename_session(&session.id, "Mine").unwrap();
    assert!(!conn.auto_rename_session(&session.id, "Other").unwrap());
    assert_eq!(
        conn.claim_session(&session.id, "v", false)
            .unwrap_err()
            .code,
        "forbidden"
    );
    assert!(!conn.mark_session_read(&session.id).unwrap());
    conn.mark_session_activity(&session.id).unwrap();
    assert!(conn.get_session(&session.id).unwrap().unread);
    assert!(conn.mark_session_read(&session.id).unwrap());
    let flagged = conn
        .set_session_flags(&session.id, Some(true), None)
        .unwrap();
    assert!(flagged.pinned_at.is_some() && flagged.settled_at.is_none());
    assert_eq!(conn.increment_epoch(&session.id).unwrap(), 1);
    conn.begin_session_deletion(&session.id, "u").unwrap();
    assert_eq!(
        conn.claim_session(&session.id, "u", false)
            .unwrap_err()
            .code,
        "conflict"
    );
    assert_eq!(conn.resolve_remote_session("n1", "r1").unwrap(), None);
    conn.finish_session_deletion(&session.id).unwrap();
    assert_eq!(
        conn.session_deletion(&session.id).unwrap().unwrap().status,
        DeletionStatus::Deleted
    );
}

#[test]
fn a_project_being_deleted_is_fenced_and_stays_deleted() {
    let db = Db::memory();
    with_workspace(&db);
    let conn = db.lock();
    let mine = conn
        .create_session("n1:w", "node://n1/r1", "n1", "r1", "u")
        .unwrap();
    assert_eq!(
        conn.workspace_session_ids("n1:w").unwrap(),
        std::slice::from_ref(&mine.id)
    );
    let theirs = conn
        .create_session("n1:w", "node://n1/r2", "n1", "r2", "v")
        .unwrap();
    assert_eq!(
        conn.begin_workspace_deletion("n1:w", "u").unwrap_err().code,
        "forbidden"
    );
    assert!(conn.workspace_deletion("n1:w").unwrap().is_none());
    conn.execute("DELETE FROM sessions WHERE id=?", [&theirs.id])
        .unwrap();
    conn.begin_workspace_deletion("n1:w", "u").unwrap();
    // Idempotent.
    conn.begin_workspace_deletion("n1:w", "u").unwrap();
    assert_eq!(conn.get_workspace("n1:w").unwrap_err().code, "conflict");
    assert!(conn.find_workspace("n1:w").unwrap().is_some());
    assert!(conn.list_workspaces().unwrap().is_empty());
    assert_eq!(
        conn.create_session("n1:w", "node://n1/r3", "n1", "r3", "u")
            .unwrap_err()
            .code,
        "conflict"
    );
    // Its chats are fenced too.
    assert_eq!(conn.resolve_remote_session("n1", "r1").unwrap(), None);
    assert_eq!(
        conn.claim_session(&mine.id, "u", false).unwrap_err().code,
        "conflict"
    );
    // Listed as unfinished, for its owner.
    let deleting: Vec<String> = conn
        .deleting_workspaces()
        .unwrap()
        .into_iter()
        .map(|workspace| workspace.id)
        .collect();
    assert_eq!(deleting, ["n1:w"]);
    // Once gone, the node announcing it again does not bring it back.
    conn.finish_session_deletion(&mine.id).unwrap();
    // Preserve historical deletion metadata; memory ownership now uses each
    // version's frozen origin rather than this session's last workspace.
    let deleted_workspace: String = conn
        .query_row(
            "SELECT workspace_id FROM session_deletions WHERE session_id=?",
            [&mine.id],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(deleted_workspace, "n1:w");
    conn.execute("DELETE FROM workspaces WHERE id='n1:w'", [])
        .unwrap();
    conn.sync_remote_workspaces(
        "n1",
        &[("w".into(), "W".into(), ModeId::new("chat").unwrap())],
    )
    .unwrap();
    assert!(conn.find_workspace("n1:w").unwrap().is_none());
    // Others still sync.
    conn.sync_remote_workspaces(
        "n1",
        &[("x".into(), "X".into(), ModeId::new("chat").unwrap())],
    )
    .unwrap();
    assert!(conn.find_workspace("n1:x").unwrap().is_some());
}

#[test]
fn commands_and_leases() {
    let db = Db::memory();
    with_workspace(&db);
    let conn = db.lock();
    let session = conn
        .create_session("n1:w", "node://n1/r1", "n1", "r1", "u")
        .unwrap();
    let payload = json!({ "type": "prompt" });
    let (_, duplicate) = conn
        .receive_command("c1", &session.id, "h", &payload)
        .unwrap();
    assert!(!duplicate);
    assert!(
        conn.receive_command("c1", &session.id, "h", &payload)
            .unwrap()
            .1
    );
    assert_eq!(
        conn.receive_command("c1", &session.id, "other", &payload)
            .unwrap_err()
            .code,
        "conflict"
    );
    conn.update_command("c1", "accepted", Some(&json!({ "ok": true })), None)
        .unwrap();
    assert_eq!(conn.get_command("c1").unwrap().result["ok"], true);

    let lease = Lease {
        client_id: "b".into(),
        generation: 1,
        expires_at: now_ms() + 60_000,
    };
    conn.mirror_lease(&session.id, &lease, "u", false).unwrap();
    conn.validate_lease(&session.id, "b", 1).unwrap();
    conn.validate_lease_user(&session.id, "u").unwrap();
    assert!(conn.validate_lease(&session.id, "b", 2).is_err());
    assert!(conn.mirror_lease(&session.id, &lease, "v", false).is_err());
    conn.mirror_lease(&session.id, &lease, "v", true).unwrap();
    assert_eq!(conn.get_lease(&session.id).unwrap()["expired"], false);
    assert!(
        conn.clear_released_lease(&session.id, &lease.client_id, lease.generation)
            .unwrap()
    );
    assert_eq!(conn.get_lease(&session.id).unwrap(), Value::Null);
}

#[test]
fn capabilities() {
    let db = Db::memory();
    with_workspace(&db);
    let conn = db.lock();
    assert_eq!(
        conn.get_workspace_capabilities("n1:w").unwrap(),
        Capabilities::default()
    );
    let patch: CapabilitiesPatch = serde_json::from_value(json!({ "web_search": false })).unwrap();
    let policy = conn.patch_workspace_capabilities("n1:w", &patch).unwrap();
    assert!(!policy.web_search);
    assert_eq!(
        conn.require_workspace_capability("n1:w", Capability::WebSearch)
            .unwrap_err()
            .code,
        "capability_disabled"
    );
    assert_eq!(
        json!(policy),
        json!({ "version": 1, "memory_search": true,
                "remote_recall": true, "schedules": true, "web_search": false })
    );
    assert!(serde_json::from_value::<CapabilitiesPatch>(json!({ "version": 2 })).is_err());
    assert!(serde_json::from_value::<CapabilitiesPatch>(json!({ "other": 1 })).is_err());
    assert!(serde_json::from_value::<CapabilitiesPatch>(json!({ "schedules": null })).is_err());
}

#[test]
fn atomic_write_reserves_before_reading_across_connections() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let first = Db::open(&path).unwrap();
    first
        .lock()
        .execute_batch(
            "CREATE TABLE atomic_probe(value INTEGER); INSERT INTO atomic_probe VALUES(0);",
        )
        .unwrap();
    let (ready_tx, ready_rx) = std::sync::mpsc::channel();
    let (start_tx, start_rx) = std::sync::mpsc::channel();
    let (done_tx, done_rx) = std::sync::mpsc::channel();
    std::thread::scope(|scope| {
        let path = &path;
        let second = scope.spawn(move || {
            let db = Db::open(path).unwrap();
            ready_tx.send(()).unwrap();
            start_rx.recv().unwrap();
            atomic(&db.lock(), |conn| {
                let value: i64 =
                    conn.query_row("SELECT value FROM atomic_probe", [], |r| r.get(0))?;
                conn.execute("UPDATE atomic_probe SET value=?1", [value + 1])?;
                Ok(())
            })
            .unwrap();
            done_tx.send(()).unwrap();
        });
        ready_rx.recv().unwrap();
        atomic(&first.lock(), |conn| {
            let value: i64 = conn.query_row("SELECT value FROM atomic_probe", [], |r| r.get(0))?;
            start_tx.send(()).unwrap();
            assert!(
                done_rx
                    .recv_timeout(std::time::Duration::from_millis(30))
                    .is_err(),
                "second writer must wait for this read/mutation transaction"
            );
            conn.execute("UPDATE atomic_probe SET value=?1", [value + 1])?;
            Ok(())
        })
        .unwrap();
        second.join().unwrap();
    });
    assert_eq!(
        first
            .lock()
            .query_row("SELECT value FROM atomic_probe", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        2
    );
}

#[test]
fn nested_atomic_failure_preserves_the_callers_transaction() {
    let mut conn = Connection::open_in_memory().unwrap();
    conn.execute_batch("CREATE TABLE atomic_probe(value INTEGER);")
        .unwrap();
    let outer = conn.transaction().unwrap();
    outer
        .execute("INSERT INTO atomic_probe VALUES(1)", [])
        .unwrap();
    let result: ApiResult<()> = atomic(&outer, |db| {
        db.execute("INSERT INTO atomic_probe VALUES(2)", [])?;
        Err(ApiError::invalid_input())
    });
    assert!(result.is_err());
    assert!(!outer.is_autocommit());
    assert_eq!(
        outer
            .query_row("SELECT sum(value) FROM atomic_probe", [], |r| r
                .get::<_, i64>(0))
            .unwrap(),
        1
    );
    outer.commit().unwrap();
    assert_eq!(
        conn.query_row("SELECT sum(value) FROM atomic_probe", [], |r| r
            .get::<_, i64>(0))
            .unwrap(),
        1
    );
}

#[test]
fn a_database_from_a_newer_gateway_is_refused_and_left_untouched() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    drop(Db::open(&path).unwrap());
    let newer = SCHEMA_VERSION + 1;
    let connection = Connection::open(&path).unwrap();
    connection
        .execute_batch(&format!("PRAGMA user_version = {newer};"))
        .unwrap();
    drop(connection);
    let error = Db::open(&path).err().unwrap();
    assert!(error.contains("newer than this gateway"), "{error}");
    let version: i64 = Connection::open(&path)
        .unwrap()
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, newer);
}

/// S10 (plans/archive/m8-step8-acceptance.md): a Gateway restart, a Node going away and
/// coming back are runner bookkeeping. They must not move a session's last
/// activity, which the Work list shows and orders by; a finished run or a
/// question does.
#[test]
fn runner_bookkeeping_keeps_the_session_last_activity() {
    let db = Db::memory();
    with_workspace(&db);
    let conn = db.lock();
    let older = conn
        .create_session("n1:w", "node://n1/r1", "n1", "r1", "u")
        .unwrap();
    let newer = conn
        .create_session("n1:w", "node://n1/r2", "n1", "r2", "u")
        .unwrap();
    conn.execute(
        "UPDATE sessions SET updated_at=CASE id WHEN ?1 THEN 100 ELSE 200 END, runner_state='running'",
        [&older.id],
    )
    .unwrap();
    let last_activity = |id: &str| conn.get_session(id).unwrap().updated_at;

    conn.recover_startup().unwrap();
    conn.set_runner_state(&older.id, "failed").unwrap();
    conn.interrupt_remote_session(&older.id, now_ms()).unwrap();
    let epoch = conn.increment_epoch(&older.id).unwrap();

    let session = conn.get_session(&older.id).unwrap();
    assert_eq!(session.runner_state, "failed");
    // One for the start and one for the increment.
    assert_eq!(epoch, older.runner_epoch + 2);
    assert_eq!(last_activity(&older.id), 100);
    assert_eq!(last_activity(&newer.id), 200);
    let order: Vec<String> = conn
        .list_sessions()
        .unwrap()
        .into_iter()
        .map(|s| s.id)
        .collect();
    assert_eq!(order, [newer.id.clone(), older.id.clone()]);

    conn.mark_session_activity(&older.id).unwrap();
    assert!(last_activity(&older.id) > 200);
    assert_eq!(conn.list_sessions().unwrap()[0].id, older.id);
}

/// From 1134 a lease records which paired device's client holds it, and
/// revocations still to tell a node are kept. The step keeps every lease.
#[test]
fn the_step_to_1134_keeps_leases_and_records_device_revocations() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}
         PRAGMA user_version = {M9_ORIGIN_RECORDS_SCHEMA_VERSION};
         INSERT INTO workspaces (id,host_id,display_name,canonical_path,defaults_json,created_at)
         VALUES ('node:repo','node','Repo','node:repo','{{}}',1);
         INSERT INTO sessions (id,workspace_id,private_session_path,name,node_id,owner_user,
          pi_session_id,created_at,updated_at)
         VALUES ('s1','node:repo','node://node/r1','One','node','alice','r1',1,1);
         INSERT INTO leases (session_id,client_id,generation,expires_at,updated_at,owner_user)
         VALUES ('s1','phone',3,99,5,'alice');"
    ))
    .unwrap();
    drop(old);

    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let lease: (String, i64, Option<String>) = conn
        .query_row(
            "SELECT client_id, generation, device_id FROM leases WHERE session_id='s1'",
            [],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .unwrap();
    assert_eq!(lease, ("phone".to_owned(), 3, None));
    crate::device_revocations::record(&conn, "alice", "device-1").unwrap();
    let nodes: Vec<String> = conn
        .prepare("SELECT node_id FROM device_revocations WHERE device_id='device-1'")
        .unwrap()
        .query_map([], |row| row.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(nodes, ["node"]);
}

mod appearance;
mod command_domains;
mod fixtures;
mod message_handovers;
mod replies;
mod run_checks;
mod usage_estimated;

#[test]
fn a_lost_link_leaves_control_taken_after_it() {
    let db = Db::memory();
    let conn = db.lock();
    conn.sync_remote_workspaces(
        "node",
        &[(
            "repo".into(),
            "Repo".into(),
            ModeId::new("directory").unwrap(),
        )],
    )
    .unwrap();
    let session = conn
        .create_session("node:repo", "node://node/r1", "node", "r1", "u")
        .unwrap()
        .id;
    let lease = Lease {
        client_id: "c".into(),
        generation: 1,
        expires_at: now_ms() + 60_000,
    };
    conn.mirror_lease(&session, &lease, "u", false).unwrap();

    conn.interrupt_remote_session(&session, now_ms() - 1_000)
        .unwrap();
    assert!(!conn.get_lease(&session).unwrap().is_null());
    conn.interrupt_remote_session(&session, now_ms()).unwrap();
    assert!(conn.get_lease(&session).unwrap().is_null());
}

/// Requests that wait for the database must not take the runtime with them.
#[test]
fn health_answers_while_requests_wait_for_the_database() {
    use std::sync::mpsc::channel;
    use std::time::Duration;

    use crate::test_support::{app_with_models, call};

    let (app, _dir) = app_with_models(json!({}));
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    let held = app.db.lock();
    // More waiting requests than there are workers.
    let waiting: Vec<_> = (0..6)
        .map(|_| {
            let app = app.clone();
            runtime.spawn(async move {
                call(&app, "GET", "/api/threads", Some("alice"), None, None)
                    .await
                    .0
            })
        })
        .collect();
    std::thread::sleep(Duration::from_millis(100));
    let (answer, answered) = channel();
    let health = app.clone();
    runtime.spawn(async move {
        let status = call(&health, "GET", "/api/health", Some("alice"), None, None)
            .await
            .0;
        answer.send(status).unwrap();
    });
    let status = answered.recv_timeout(Duration::from_secs(10));
    drop(held);
    assert_eq!(status, Ok(200));
    for request in waiting {
        assert_eq!(runtime.block_on(request).unwrap(), 200);
    }
}
