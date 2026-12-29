//! The scheduler's logic without nodes (`schedules.integration.test.ts`,
//! the parts that need no agent): validation, missed, skipped and failed
//! runs, proposals and their expiry, result paging and agents' scope. The
//! black-box scenario with a node is `crates/pirc-conformance/tests/schedules.rs`.

use std::sync::Arc;

use pirc_config::{Env, GatewayConfig};
use pirc_providers::backends::BackendService;
use serde_json::{Value, json};

use super::fields::object;
use super::{Ctx, Input, RunStatus, ScheduleStatus, Spec, with};
use crate::agent_ops::OpContext;
use crate::app::{App, AppState};
use crate::db::{Db, ModeId, Store};
use crate::error::{ApiError, ApiResult};
use crate::util::now_ms;

const USER: &str = "u@example.com";
/// Another allowed identity, who owns none of `USER`'s schedules.
const OTHER: &str = "v@example.com";

struct Fixture {
    app: AppState,
    _dir: tempfile::TempDir,
}

fn fixture() -> Fixture {
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().join("state");
    let env = Env::new(
        [
            (
                "PIRC_NODE_TOKENS",
                r#"{"work":"0123456789abcdef0123456789abcdef"}"#,
            ),
            ("PIRC_TRUSTED_PROXIES", "127.0.0.1"),
            ("PIRC_PROXY_SECRET_REQUIRED", "false"),
            ("PIRC_ALLOWED_ORIGINS", "https://a.example"),
            ("PIRC_ALLOWED_HOSTS", "a.example"),
            ("PIRC_ALLOWED_USERS", "u@example.com,v@example.com"),
            ("PIRC_STATE_DIR", state.to_str().unwrap()),
            ("PIRC_CONFIG_DIR", dir.path().to_str().unwrap()),
            ("PIRC_TIMEZONE", "UTC"),
            ("PIRC_PROPOSAL_TTL_MS", "60000"),
            ("HOME", "/home/test"),
        ],
        "/work",
    );
    let config = GatewayConfig::load(&env).unwrap();
    let models = serde_json::from_value(json!({ "providers": { "gw": {
        "api": "openai-completions", "baseUrl": "http://127.0.0.1:9/v1",
        "models": [{ "id": "model-a" }] } } }))
    .unwrap();
    let backends = BackendService::open(&state, models).unwrap();
    let app = App::new(
        config,
        Arc::new(Db::memory()),
        backends,
        crate::app::test_modes(),
    );
    {
        let conn = app.db.lock();
        for (node, id, name, kind) in [
            ("work", "test", "Test", ModeId::new("directory").unwrap()),
            ("lab", "test", "Lab", ModeId::new("directory").unwrap()),
            ("home", "pots", "Pots", ModeId::new("assistant").unwrap()),
        ] {
            conn.sync_remote_workspaces(node, &[(id.into(), name.into(), kind)])
                .unwrap();
        }
    }
    Fixture { app, _dir: dir }
}

#[test]
fn reload_keeps_valid_edits_and_skips_invalid_files() {
    let f = fixture();
    std::fs::create_dir_all(&f.app.config.modes_dir).unwrap();
    for (name, text) in pirc_config::modes::DEFAULT_MODE_FILES {
        std::fs::write(f.app.config.modes_dir.join(name), text).unwrap();
    }
    let pot_file = f.app.config.modes_dir.join("pot.md");
    let text = std::fs::read_to_string(&pot_file).unwrap();
    std::fs::write(&pot_file, text.replace("label: Pot", "label: Edited Pot")).unwrap();
    std::fs::write(
        f.app.config.modes_dir.join("broken.md"),
        "---\nunknown: true\n---\n",
    )
    .unwrap();
    f.app.reload_modes();
    let catalog = f.app.catalog();
    assert_eq!(catalog.warnings.len(), 1);
    assert_eq!(
        catalog.modes[&ModeId::new("pot").unwrap()].label,
        "Edited Pot"
    );
    assert_eq!(catalog.modes.len(), 2);
    std::fs::remove_file(pot_file).unwrap();
    f.app.reload_modes();
    assert!(f.app.mode(&ModeId::new("pot").unwrap()).is_none());
}

#[test]
fn missing_and_custom_modes_never_fall_back() {
    let f = fixture();
    let mode_id = ModeId::new("research").unwrap();
    f.app
        .db
        .lock()
        .sync_remote_workspaces(
            "work",
            &[("custom".into(), "Custom".into(), mode_id.clone())],
        )
        .unwrap();
    let workspace = f.app.db.lock().get_workspace("work:custom").unwrap();
    assert_eq!(workspace.mode, mode_id);
    assert_eq!(
        f.app.require_mode(&workspace).unwrap_err().code,
        "mode_unavailable"
    );
    let mut catalog = crate::app::test_modes();
    let mut mode = pirc_protocol::mode::default_work();
    mode.id = mode_id.clone();
    catalog.modes.insert(mode_id.clone(), mode);
    *f.app.modes.write().unwrap() = Arc::new(catalog);
    assert_eq!(f.app.require_mode(&workspace).unwrap().id, mode_id);
    let session = f
        .app
        .db
        .lock()
        .create_session(&workspace.id, "node://work/custom", "work", "custom", USER)
        .unwrap();
    assert!(f.app.require_writable(&session).is_ok());
    *f.app.modes.write().unwrap() = Arc::new(crate::app::test_modes());
    assert_eq!(
        f.app.require_writable(&session).unwrap_err().code,
        "mode_unavailable"
    );
    assert!(f.app.db.lock().get_session(&session.id).is_ok());
}

fn route(conn: &rusqlite::Connection, reference: &str) -> ApiResult<crate::db::Workspace> {
    conn.get_workspace(reference)
}

fn input(value: Value) -> Input {
    let Ok(body) = object(
        &value,
        &[
            "workspace",
            "title",
            "prompt",
            "cron",
            "at",
            "timezone",
            "model",
            "thinking",
            "notify",
        ],
    ) else {
        panic!("not an input: {value}");
    };
    let Ok(mut input) = super::fields::route_input(&body, false) else {
        panic!("not an input: {value}");
    };
    input.workspace = body.string("workspace", 1, 300).ok().flatten();
    input
}

fn create(app: &AppState, value: Value) -> ApiResult<super::Schedule> {
    with(app, |ctx| ctx.create(USER, &input(value), &route))
}

fn message<T: std::fmt::Debug>(result: ApiResult<T>) -> (u16, String) {
    let error: ApiError = result.unwrap_err();
    (error.status, error.message)
}

fn sql(app: &App, statement: &str, values: impl rusqlite::Params) {
    app.db.lock().execute(statement, values).unwrap();
}

fn runs(app: &AppState, id: &str) -> Vec<super::Run> {
    with(app, |ctx| ctx.runs(USER, id)).unwrap()
}

fn tick(app: &AppState) {
    with(app, |ctx: &mut Ctx<'_>| ctx.tick(super::DEFAULT_GRACE_MS)).unwrap();
}

/// Hourly, half an hour away from now: its latest fire time is always long past.
fn hourly() -> String {
    let minute = (now_ms() / 60_000 + 30) % 60;
    format!("{minute} * * * *")
}

#[tokio::test]
async fn validates_input() {
    let f = fixture();
    let soon = chrono::DateTime::from_timestamp_millis(now_ms() + 60_000)
        .unwrap()
        .format("%Y-%m-%dT%H:%M:%S")
        .to_string();
    for (payload, expected) in [
        (
            json!({ "cron": "0 9 * *" }),
            "cron needs 5 fields: minute hour day-of-month month day-of-week",
        ),
        (
            json!({ "cron": "0 9 * * * *" }),
            "cron needs 5 fields: minute hour day-of-month month day-of-week",
        ),
        (
            json!({ "cron": "61 9 * * *" }),
            "Invalid cron \"61 9 * * *\": CronPattern: Invalid value for minute: 61",
        ),
        (
            json!({ "cron": "0 9 30 2 *" }),
            "cron \"0 9 30 2 *\" never fires",
        ),
        (
            json!({ "cron": "0 9 * * *", "timezone": "Mars/Base" }),
            "Unknown time zone Mars/Base",
        ),
        (
            json!({ "at": "2020-01-01T00:00" }),
            "2020-01-01 00:00 (UTC) is in the past",
        ),
        (
            json!({ "at": "tomorrow" }),
            "at must be an ISO 8601 time like 2026-10-01T09:00, not tomorrow",
        ),
        (
            json!({ "cron": "0 9 * * *", "at": soon }),
            "Give either cron or at, not both",
        ),
        (
            json!({ "cron": "0 9 * * *", "model": { "provider": "gw", "id": "nope" } }),
            "Unknown model gw/nope",
        ),
        // Claude Code runs only conversations the owner starts.
        (
            json!({ "cron": "0 9 * * *", "model": { "provider": "claude-code", "id": "default" } }),
            "Unknown model claude-code/default",
        ),
        // Nor does Antigravity.
        (
            json!({ "cron": "0 9 * * *", "model": { "provider": "antigravity", "id": "default" } }),
            "Unknown model antigravity/default",
        ),
        (json!({}), "Give cron (repeating) or at (once)"),
        (json!({ "prompt": "  " }), "prompt is required"),
    ] {
        let mut value = json!({ "workspace": "work:test", "prompt": "x" });
        for (key, item) in payload.as_object().unwrap() {
            value[key] = item.clone();
        }
        assert_eq!(message(create(&f.app, value)), (400, expected.to_owned()));
    }
    assert_eq!(
        message(create(
            &f.app,
            json!({ "workspace": "work:test", "prompt": "x".repeat(20_001), "cron": "0 9 * * *" })
        )),
        (413, "A prompt holds at most 20000 characters".to_owned())
    );
    assert_eq!(
        message(create(
            &f.app,
            json!({ "workspace": "nope", "prompt": "x", "cron": "0 9 * * *" })
        )),
        (404, "Workspace not found".to_owned())
    );

    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Check it.\nThoroughly.", "cron": "30 9 * * 1-5",
            "timezone": " asia/taipei ", "model": { "provider": "gw", "id": "model-a" },
            "thinking": "high", "notify": "problems" }),
    )
    .unwrap();
    assert_eq!(schedule.spec.title, "Check it.");
    assert_eq!(schedule.spec.timezone, "asia/taipei");
    assert_eq!(schedule.status, ScheduleStatus::Active);
    assert!(schedule.next_run_at.unwrap() > now_ms());
    // A one-shot's zone cannot change without its time.
    let once = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Once.", "at": "2040-01-01T09:00+08:00" }),
    )
    .unwrap();
    assert_eq!(once.spec.run_at, Some(2_208_992_400_000));
    assert_eq!(
        message(with(&f.app, |ctx| ctx.update(
            USER,
            &once.id,
            &input(json!({ "timezone": "Asia/Taipei" })),
            &route
        ))),
        (
            400,
            "Changing the time zone of a one-shot needs its time (at) again".to_owned()
        )
    );
    let brief = with(&f.app, |ctx| ctx.brief(&schedule, true)).unwrap();
    assert_eq!(brief["when"], "cron \"30 9 * * 1-5\" (asia/taipei)");
    assert_eq!(brief["workspace"], "Test on work");
    assert_eq!(brief["model"], "gw/model-a");
    assert_eq!(brief["notify"], "problems");
    assert!(
        brief["nextRun"]
            .as_str()
            .unwrap()
            .ends_with(" 09:30 (asia/taipei)")
    );
}

#[tokio::test]
async fn a_schedule_on_the_removed_sign_in_fails_without_a_session() {
    let f = fixture();
    let chosen = json!({ "provider": "oauth:anthropic", "id": "claude-opus-5" });
    assert_eq!(
        message(create(
            &f.app,
            json!({ "workspace": "work:test", "prompt": "Check.", "cron": hourly(),
                "model": chosen }),
        )),
        (400, pirc_protocol::REMOVED_SIGN_IN_MESSAGE.to_owned())
    );
    // One saved before the removal fails each run before anything starts.
    let mut schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Check.", "cron": hourly() }),
    )
    .unwrap();
    schedule.spec.model = Some(serde_json::from_value(chosen).unwrap());
    let workspace = f.app.db.lock().get_workspace("work:test").unwrap();
    let run = with(&f.app, |ctx| {
        ctx.insert_run(&schedule, now_ms(), RunStatus::Running, None, None, None)
    })
    .unwrap();
    // No Node is connected: asking it for anything would fail differently.
    super::timer::dispatch(f.app.clone(), schedule.clone(), run, workspace).await;
    let failed = runs(&f.app, &schedule.id).remove(0);
    assert_eq!(failed.status, RunStatus::Failed);
    assert_eq!(
        failed.result,
        Some(format!(
            "Could not start the run: {}",
            pirc_protocol::REMOVED_SIGN_IN_MESSAGE
        ))
    );
    assert!(failed.session_id.is_none());
}

#[tokio::test]
async fn records_missed_runs_after_downtime() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Summarize.", "cron": hourly() }),
    )
    .unwrap();
    sql(
        &f.app,
        "UPDATE schedules SET next_run_at=? WHERE id=?",
        rusqlite::params![now_ms() - 3_600_000, schedule.id],
    );
    tick(&f.app);
    let listed = runs(&f.app, &schedule.id);
    assert_eq!(
        listed.len(),
        1,
        "several slept-through fire times count once"
    );
    let missed = &listed[0];
    assert_eq!(missed.status, RunStatus::Missed);
    assert_eq!(missed.session_id, None);
    assert!(now_ms() - missed.due_at < 3_600_000);
    assert!(now_ms() - missed.due_at > 20 * 60_000);
    let current = with(&f.app, |ctx| ctx.get(USER, &schedule.id)).unwrap();
    assert!(current.next_run_at.unwrap() > now_ms());
    let view = with(&f.app, |ctx| ctx.view(&current)).unwrap();
    assert_eq!(view["attention"], 1);
    assert_eq!(view["lastRun"]["status"], "missed");
    // The node is offline: allowing it fails loudly.
    assert_eq!(
        message(with(&f.app, |ctx| ctx.run_now(
            USER,
            &schedule.id,
            Some(&missed.id)
        ))),
        (503, "work is offline".to_owned())
    );
    assert_eq!(
        message(with(&f.app, |ctx| ctx.run_now(
            USER,
            &schedule.id,
            Some("rnope")
        ))),
        (
            404,
            format!("No missed run rnope of schedule {}", schedule.id)
        )
    );
    let dismissed = with(&f.app, |ctx| ctx.dismiss(USER, &schedule.id, &missed.id)).unwrap();
    assert_eq!(dismissed.status, RunStatus::Dismissed);
    assert!(
        with(&f.app, |ctx| ctx.dismiss(USER, &schedule.id, &missed.id)).is_err(),
        "a run is dismissed once"
    );
}

#[tokio::test]
async fn records_offline_skipped_and_failed_runs() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Check.", "cron": hourly() }),
    )
    .unwrap();
    let due = |app: &AppState| {
        sql(
            app,
            "UPDATE schedules SET next_run_at=? WHERE id=?",
            rusqlite::params![now_ms(), schedule.id],
        );
        tick(app);
    };
    // Its node is offline at the fire time: missed.
    due(&f.app);
    let offline = runs(&f.app, &schedule.id).remove(0);
    assert_eq!(offline.status, RunStatus::Missed);
    assert_eq!(
        offline.result.as_deref(),
        Some("work was offline. Allow the run to start it now.")
    );
    // A run that still goes blocks the next fire time, which is skipped.
    sql(
        &f.app,
        "UPDATE schedule_runs SET status='waiting_input' WHERE id=?",
        [&offline.id],
    );
    due(&f.app);
    let skipped = runs(&f.app, &schedule.id).remove(0);
    assert_eq!(skipped.status, RunStatus::Skipped);
    assert_eq!(
        skipped.result,
        Some(format!(
            "The previous run ({}) was still going.",
            offline.id
        ))
    );
    assert_eq!(
        message(with(&f.app, |ctx| ctx.run_now(USER, &schedule.id, None))),
        (409, format!("Its run {} is still going", offline.id))
    );
    // A finished one-shot cannot resume without a new time.
    sql(
        &f.app,
        "UPDATE schedules SET cron=NULL, run_at=?, status='paused' WHERE id=?",
        rusqlite::params![now_ms() - 1000, schedule.id],
    );
    assert_eq!(
        message(with(&f.app, |ctx| ctx.resume(USER, &schedule.id))),
        (
            409,
            "Its one-shot time has passed: give it a new time (at) instead".to_owned()
        )
    );
    // Its workspace is gone: failed, and the schedule is paused.
    sql(
        &f.app,
        "UPDATE schedules SET cron=?, run_at=NULL, status='active' WHERE id=?",
        rusqlite::params![hourly(), schedule.id],
    );
    sql(&f.app, "DELETE FROM workspaces WHERE id='work:test'", []);
    due(&f.app);
    let failed = runs(&f.app, &schedule.id).remove(0);
    assert_eq!(failed.status, RunStatus::Failed);
    assert_eq!(
        failed.result.as_deref(),
        Some("Its workspace no longer exists; the schedule is paused.")
    );
    assert_eq!(
        with(&f.app, |ctx| ctx.get(USER, &schedule.id))
            .unwrap()
            .status,
        ScheduleStatus::Paused
    );
}

fn session(app: &App, workspace: &str, remote: &str) -> crate::db::Session {
    let node = workspace.split(':').next().unwrap();
    app.db
        .lock()
        .create_session(
            workspace,
            &format!("node://{node}/{remote}"),
            node,
            remote,
            USER,
        )
        .unwrap()
}

fn context(app: &App, workspace: &str, remote: &str) -> OpContext {
    let session = session(app, workspace, remote);
    let workspace = app.db.lock().get_workspace(workspace).unwrap();
    OpContext {
        mode: app.require_mode(&workspace).unwrap(),
        session,
        workspace,
        user: USER.into(),
    }
}

async fn op(app: &AppState, context: &OpContext, name: &str, args: Value) -> ApiResult<Value> {
    let Some(Ok(parsed)) = super::parse_op(name, &args) else {
        panic!("{name} {args}: not a valid operation");
    };
    let call = crate::pots::gate::Call::new(name, &args);
    super::run_op(app, context, parsed, &call).await
}

#[tokio::test]
async fn agents_propose_within_their_scope() {
    let f = fixture();
    let app = &f.app;
    let chat = context(app, "home:pots", "c1");
    // The assistant names a directory workspace by id or by a unique name.
    assert_eq!(
        message(
            op(
                app,
                &chat,
                "schedule.create",
                json!({ "workspace": "nowhere", "prompt": "x", "cron": "0 9 * * *" }),
            )
            .await
        ),
        (
            404,
            "No workspace nowhere. Workspaces: Lab (lab:test), Test (work:test)".to_owned()
        )
    );
    let proposed = op(
        app,
        &chat,
        "schedule.create",
        json!({ "workspace": "test", "prompt": "Check the CI dashboard.", "title": "CI check",
            "cron": "0 9 * * 1-5", "timezone": "Asia/Taipei" }),
    )
    .await
    .unwrap();
    assert_eq!(proposed["status"], "pending_approval");
    assert_eq!(proposed["title"], "CI check");
    let proposal_id = proposed["proposalId"].as_str().unwrap().to_owned();
    assert!(with(app, |ctx| ctx.list(USER)).unwrap().is_empty());
    let pending = super::pending_interactions(app, &chat.session.id);
    assert_eq!(pending.len(), 1);
    let request = &pending[0]["request"];
    assert_eq!(request["title"], "Schedule this task?");
    assert_eq!(request["confirmLabel"], "Schedule");
    let text = request["message"].as_str().unwrap();
    assert!(text.starts_with("CI check\n\nWhere: Test on work (a new session each run)\n"));
    assert!(text.contains("When: cron \"0 9 * * 1-5\" (Asia/Taipei); next "));
    assert!(!text.contains("Model:"));
    assert!(text.ends_with("\n\nCheck the CI dashboard."));

    // Only the user picks a schedule's model; mistakes come back at once.
    assert!(matches!(
        super::parse_op(
            "schedule.create",
            &json!({ "prompt": "x", "cron": "0 9 * * *", "model": "gw/model-a" })
        ),
        Some(Err(()))
    ));
    assert_eq!(
        message(
            op(
                app,
                &chat,
                "schedule.create",
                json!({ "prompt": "x", "cron": "bad" })
            )
            .await
        )
        .0,
        400
    );

    let approved = super::answer(
        app,
        &chat.session.id,
        &proposal_id,
        USER,
        Some(&json!({ "confirmed": true })),
    )
    .unwrap()
    .unwrap();
    assert_eq!(approved["status"], "answered");
    let id = approved["scheduleId"].as_str().unwrap().to_owned();
    let saved = with(app, |ctx| ctx.get(USER, &id)).unwrap();
    assert_eq!(saved.spec.workspace_id, "work:test");
    assert_eq!(
        saved.created_by_session.as_deref(),
        Some(chat.session.id.as_str())
    );
    assert_eq!(
        message(super::answer(
            app,
            &chat.session.id,
            &proposal_id,
            USER,
            Some(&json!({ "confirmed": true }))
        )),
        (409, "This schedule can no longer be answered".to_owned())
    );
    assert!(
        super::answer(app, "other", &proposal_id, USER, None)
            .unwrap()
            .is_none()
    );

    // A change is a proposal too; declined, it leaves the schedule alone.
    let change = op(
        app,
        &chat,
        "schedule.update",
        json!({ "id": id, "cron": "0 10 * * *" }),
    )
    .await
    .unwrap();
    let pending = super::pending_interactions(app, &chat.session.id);
    assert_eq!(
        pending[0]["request"]["title"],
        "Change the schedule “CI check”?"
    );
    super::answer(
        app,
        &chat.session.id,
        change["proposalId"].as_str().unwrap(),
        USER,
        Some(&json!({ "confirmed": false })),
    )
    .unwrap();
    assert_eq!(
        with(app, |ctx| ctx.get(USER, &id))
            .unwrap()
            .spec
            .cron
            .as_deref(),
        Some("0 9 * * 1-5")
    );

    let paused = op(app, &chat, "schedule.pause", json!({ "id": id }))
        .await
        .unwrap();
    assert_eq!(paused["status"], "paused");
    let listed = op(app, &chat, "schedule.list", json!({})).await.unwrap();
    assert_eq!(listed["timezone"], "UTC");
    assert_eq!(listed["schedules"][0]["workspace"], "Test on work");

    // A coding session schedules only in its own workspace, and sees only those.
    let coding = context(app, "work:test", "w1");
    let lab = context(app, "lab:test", "l1");
    assert_eq!(
        op(app, &coding, "schedule.list", json!({})).await.unwrap()["schedules"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        message(
            op(
                app,
                &coding,
                "schedule.create",
                json!({ "workspace": "lab:test", "prompt": "x", "cron": "0 9 * * *" })
            )
            .await
        )
        .0,
        403
    );
    assert_eq!(
        op(app, &lab, "schedule.list", json!({})).await.unwrap()["schedules"],
        json!([])
    );
    assert_eq!(
        message(op(app, &lab, "schedule.delete", json!({ "id": id })).await),
        (404, format!("No schedule {id} in this workspace"))
    );
    let own = op(
        app,
        &coding,
        "schedule.create",
        json!({ "prompt": "Lint.", "cron": "0 9 * * *" }),
    )
    .await
    .unwrap();
    let dialog = super::pending_interactions(app, &coding.session.id);
    assert_eq!(dialog[0]["id"], own["proposalId"]);
    assert!(
        dialog[0]["request"]["message"]
            .as_str()
            .unwrap()
            .contains("Where: Test on work")
    );

    // A scheduled run's session cannot schedule more.
    let schedule = with(app, |ctx| ctx.get(USER, &id)).unwrap();
    with(app, |ctx| {
        ctx.insert_run(
            &schedule,
            now_ms(),
            RunStatus::Completed,
            Some("ok"),
            None,
            None,
        )?;
        Ok(())
    })
    .unwrap();
    sql(
        app,
        "UPDATE schedule_runs SET session_id=? WHERE schedule_id=?",
        rusqlite::params![coding.session.id, id],
    );
    for (name, args) in [
        (
            "schedule.create",
            json!({ "prompt": "Again.", "cron": "* * * * *" }),
        ),
        ("schedule.resume", json!({ "id": id })),
        ("schedule.run", json!({ "id": id })),
    ] {
        assert_eq!(
            message(op(app, &coding, name, args).await),
            (
                403,
                "A scheduled run cannot create, change, resume or start schedules".to_owned()
            )
        );
    }
    assert!(
        op(app, &coding, "schedule.pause", json!({ "id": id }))
            .await
            .is_ok()
    );
    // Nobody approves in a run's session, so it may not ask to delete.
    assert_eq!(
        message(op(app, &coding, "schedule.delete", json!({ "id": id })).await).0,
        403
    );

    // Deleting is a proposal the user approves (L10).
    let proposed = op(app, &chat, "schedule.delete", json!({ "id": id }))
        .await
        .unwrap();
    let proposal = proposed["proposalId"].as_str().unwrap().to_owned();
    assert_eq!(
        proposed,
        json!({ "id": id, "title": "CI check", "proposalId": proposal,
            "status": "pending_approval" })
    );
    assert!(with(app, |ctx| ctx.get(USER, &id)).is_ok());
    let dialog = super::pending_interactions(app, &chat.session.id);
    let request = &dialog.last().unwrap()["request"];
    assert_eq!(request["title"], "Delete the schedule “CI check”?");
    assert_eq!(request["confirmLabel"], "Delete");
    // Declined: it stays.
    super::answer(
        app,
        &chat.session.id,
        &proposal,
        USER,
        Some(&json!({ "confirmed": false })),
    )
    .unwrap();
    assert!(with(app, |ctx| ctx.get(USER, &id)).is_ok());
    // Approved: it is gone, with its runs.
    let proposal = op(app, &chat, "schedule.delete", json!({ "id": id }))
        .await
        .unwrap()["proposalId"]
        .as_str()
        .unwrap()
        .to_owned();
    let answered = super::answer(
        app,
        &chat.session.id,
        &proposal,
        USER,
        Some(&json!({ "confirmed": true })),
    )
    .unwrap();
    assert_eq!(answered.unwrap()["deleted"], true);
    assert_eq!(message(with(app, |ctx| ctx.get(USER, &id))).0, 404);
    let runs: i64 = app
        .db
        .lock()
        .query_row(
            "SELECT count(*) FROM schedule_runs WHERE schedule_id=?",
            [&id],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(runs, 0);
}

#[tokio::test]
async fn proposals_lapse() {
    let f = fixture();
    let chat = context(&f.app, "home:pots", "c1");
    let proposed = op(
        &f.app,
        &chat,
        "schedule.create",
        json!({ "prompt": "Later.", "cron": "0 9 * * *" }),
    )
    .await
    .unwrap();
    let id = proposed["proposalId"].as_str().unwrap();
    sql(
        &f.app,
        "UPDATE schedule_proposals SET expires_at=? WHERE id=?",
        rusqlite::params![now_ms() - 1, id],
    );
    assert!(super::pending_interactions(&f.app, &chat.session.id).is_empty());
    assert!(
        super::pending_interactions_of(&f.app, USER)
            .unwrap()
            .is_empty()
    );
    let hinted = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let seen = hinted.clone();
    let _guard = f.app.hints.proposals.add(
        USER.to_owned(),
        Arc::new(move || {
            seen.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        }),
    );
    with(&f.app, |ctx| ctx.sweep()).unwrap();
    assert_eq!(hinted.load(std::sync::atomic::Ordering::SeqCst), 1);
    let status: String = f
        .app
        .db
        .lock()
        .query_row(
            "SELECT status FROM schedule_proposals WHERE id=?",
            [id],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(status, "expired");
    assert_eq!(
        message(super::answer(
            &f.app,
            &chat.session.id,
            id,
            USER,
            Some(&json!({ "confirmed": true }))
        ))
        .0,
        409
    );
    assert!(with(&f.app, |ctx| ctx.list(USER)).unwrap().is_empty());
}

#[tokio::test]
async fn pages_through_long_results() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "title": "Report", "prompt": "Write a report.",
            "cron": hourly() }),
    )
    .unwrap();
    let long: String = (0..3000).map(|i| format!("line {i:04}\n")).collect();
    let run = with(&f.app, |ctx| {
        ctx.insert_run(
            &schedule,
            now_ms(),
            RunStatus::Running,
            None,
            Some(now_ms()),
            None,
        )
    })
    .unwrap();
    with(&f.app, |ctx| {
        ctx.finish(&run.id, RunStatus::Completed, &long)
    })
    .unwrap();
    let run = with(&f.app, |ctx| ctx.get_run(USER, &run.id)).unwrap();
    assert_eq!(run.result.as_deref(), Some(long.as_str()));
    let view = with(&f.app, |ctx| Ok(ctx.run_view(&run))).unwrap();
    assert!(view["result"].as_str().unwrap().encode_utf16().count() <= 4000);
    assert_eq!(view["resultChars"], 30_000);

    let chat = context(&f.app, "home:pots", "c1");
    let brief = op(&f.app, &chat, "schedule.list", json!({})).await.unwrap();
    assert_eq!(brief["schedules"][0]["lastRun"]["resultChars"], 30_000);
    let mut text = String::new();
    let mut offsets = Vec::new();
    let mut offset = Some(0);
    while let Some(at) = offset {
        let chunk = op(
            &f.app,
            &chat,
            "schedule.result",
            json!({ "id": run.id, "offset": at }),
        )
        .await
        .unwrap();
        text.push_str(chunk["result"].as_str().unwrap());
        offset = chunk["nextOffset"].as_u64();
        offsets.push((chunk["resultOffset"].as_u64().unwrap(), offset));
    }
    assert_eq!(text, long);
    assert_eq!(
        offsets,
        vec![(0, Some(12_000)), (12_000, Some(24_000)), (24_000, None)]
    );
    assert_eq!(
        message(
            op(
                &f.app,
                &chat,
                "schedule.result",
                json!({ "id": run.id, "offset": 30_001 })
            )
            .await
        ),
        (400, "offset exceeds result length 30000".to_owned())
    );
    let lab = context(&f.app, "lab:test", "l1");
    assert_eq!(
        message(op(&f.app, &lab, "schedule.result", json!({ "id": run.id })).await),
        (404, format!("No run {} in this workspace", run.id))
    );
}

#[test]
fn specs_round_trip_as_the_ts_gateway_stored_them() {
    let spec: Spec = serde_json::from_value(json!({
        "workspaceId": "work:test", "title": "T", "prompt": "P", "cron": null,
        "runAt": 1, "timezone": "UTC", "model": { "provider": "gw", "id": "m" },
        "thinking": null, "notify": "all" }))
    .unwrap();
    assert_eq!(
        serde_json::to_value(&spec).unwrap(),
        json!({ "workspaceId": "work:test", "title": "T", "prompt": "P", "cron": null,
            "runAt": 1, "timezone": "UTC", "model": { "provider": "gw", "id": "m" },
            "thinking": null, "notify": "all" })
    );
}

#[tokio::test]
async fn pending_workspace_removal_does_not_advance_pause_or_fail_due_schedules() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({"workspace":"work:test", "prompt":"Summarize.", "cron":hourly()}),
    )
    .unwrap();
    let due = now_ms() - 3_600_000;
    sql(
        &f.app,
        "UPDATE schedules SET next_run_at=? WHERE id=?",
        rusqlite::params![due, schedule.id],
    );
    let before = with(&f.app, |ctx| ctx.get(USER, &schedule.id)).unwrap();
    sql(
        &f.app,
        "INSERT INTO workspace_removals (workspace_id,owner_user,removed_at,status,token) VALUES ('work:test',?,0,'checking','probe')",
        [USER],
    );
    assert_eq!(super::timer::next_due(&f.app).unwrap(), None);
    tick(&f.app);
    let checking = with(&f.app, |ctx| ctx.get(USER, &schedule.id)).unwrap();
    assert_eq!(checking.status, ScheduleStatus::Active);
    assert_eq!(checking.next_run_at, Some(due));
    assert_eq!(checking.updated_at, before.updated_at);
    assert!(runs(&f.app, &schedule.id).is_empty());
    sql(
        &f.app,
        "DELETE FROM workspace_removals WHERE token='probe'",
        [],
    );
    assert_eq!(super::timer::next_due(&f.app).unwrap(), Some(due));
    tick(&f.app);
    assert_eq!(runs(&f.app, &schedule.id).len(), 1);
    let after = with(&f.app, |ctx| ctx.get(USER, &schedule.id)).unwrap();
    assert_eq!(after.status, ScheduleStatus::Active);
    assert!(after.next_run_at.unwrap() > now_ms());
}

/// While an update drains, a due schedule waits and a run by hand is
/// refused; once the fence is lifted, a fire time that fell during it runs
/// as if it were on time instead of being missed.
#[tokio::test]
async fn the_update_drain_fence_holds_due_schedules_until_it_is_lifted() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({"workspace":"work:test", "prompt":"Summarize.", "cron":hourly()}),
    )
    .unwrap();
    let since = now_ms() - 10 * 60_000;
    let due = now_ms() - 5 * 60_000;
    sql(
        &f.app,
        "UPDATE schedules SET next_run_at=? WHERE id=?",
        rusqlite::params![due, schedule.id],
    );
    sql(
        &f.app,
        "INSERT INTO update_drain_fence(singleton,plan_id,since) VALUES(1,'upd_x',?)",
        [since],
    );
    assert_eq!(super::timer::next_due(&f.app).unwrap(), None);
    tick(&f.app);
    assert!(runs(&f.app, &schedule.id).is_empty());
    let held = with(&f.app, |ctx| ctx.get(USER, &schedule.id)).unwrap();
    assert_eq!(held.next_run_at, Some(due));
    let refused = with(&f.app, |ctx| ctx.run_now(USER, &schedule.id, None)).unwrap_err();
    assert_eq!((refused.status, refused.code), (409, "update_draining"));

    sql(&f.app, "DELETE FROM update_drain_fence", []);
    super::release_held(&f.app, since);
    let listed = runs(&f.app, &schedule.id);
    assert_eq!(listed.len(), 1);
    // Started (its node is offline here), never missed for the time.
    assert_ne!(
        listed[0].result.as_deref(),
        Some("The gateway was not running at this time. Allow the run to start it now.")
    );
    assert_eq!(listed[0].due_at, due);
}

#[tokio::test]
async fn dismissing_a_missed_run_needs_the_request_shape() {
    use crate::request_shape::tests::{accepted_empty, identities, ok, prove_operation};
    let f = fixture();
    let who = identities(&f.app, USER);
    let seed = || {
        let schedule = create(
            &f.app,
            json!({ "workspace": "work:test", "prompt": "Summarize.", "cron": hourly() }),
        )
        .unwrap();
        sql(
            &f.app,
            "UPDATE schedules SET next_run_at=? WHERE id=?",
            rusqlite::params![now_ms() - 3_600_000, schedule.id],
        );
        tick(&f.app);
        let missed = runs(&f.app, &schedule.id).remove(0);
        assert_eq!(missed.status, RunStatus::Missed);
        format!("/api/schedules/{}/runs/{}/dismiss", schedule.id, missed.id)
    };
    let statuses = || {
        let conn = f.app.db.lock();
        let rows: Vec<(String, String)> = conn
            .prepare("SELECT id,status FROM schedule_runs ORDER BY id")
            .unwrap()
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
            .unwrap()
            .map(Result::unwrap)
            .collect();
        json!(rows)
    };
    prove_operation(
        &f.app,
        &who,
        "POST",
        &seed,
        &statuses,
        &accepted_empty(),
        &ok,
    )
    .await;
}

#[tokio::test]
async fn a_missed_run_reads_compactly_and_its_push_names_the_run() {
    use crate::push::tests::{Subscriber, input, push_service};
    let f = fixture();
    f.app.slots.set(Arc::new(crate::push::Push::new(
        f.app.db.clone(),
        crate::push::generate_vapid_keys(),
        "mailto:ops@example.com".into(),
        true,
    )));
    let (url, service) = push_service().await;
    let phone = Subscriber::new();
    f.app
        .slots
        .get::<crate::push::Push>()
        .unwrap()
        .subscribe(
            USER,
            &input(&format!("{url}/p"), phone.keys(), "unifiedpush", None),
            None,
        )
        .unwrap();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Summarize.", "cron": hourly(), "notify": "all" }),
    )
    .unwrap();
    sql(
        &f.app,
        "UPDATE schedules SET next_run_at=? WHERE id=?",
        rusqlite::params![now_ms() - 3_600_000, schedule.id],
    );
    tick(&f.app);
    let missed = runs(&f.app, &schedule.id).remove(0);
    let path = format!("/api/schedules/{}/runs/{}", schedule.id, missed.id);
    let (status, body) =
        crate::test_support::call(&f.app, "GET", &path, Some(USER), None, None).await;
    assert_eq!(status, 200, "{body}");
    let run = &body["run"];
    assert_eq!(run["state"], "missed");
    assert_eq!(run["title"], schedule.spec.title);
    assert_eq!(run["dueAt"], missed.due_at);
    assert!(run["reason"].as_str().unwrap().contains("not running"));
    assert_eq!(run.get("result"), None);
    let other = format!("/api/schedules/other/runs/{}", missed.id);
    assert_eq!(
        crate::test_support::call(&f.app, "GET", &other, Some(USER), None, None)
            .await
            .0,
        404
    );

    for _ in 0..100 {
        if !service.lock().unwrap().received.is_empty() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    let pushed = phone.read(&service.lock().unwrap().received[0].2);
    assert_eq!(pushed["category"], "needs_you");
    assert_eq!(
        pushed["target"],
        json!({ "schedules": true, "scheduleId": schedule.id, "runId": missed.id })
    );
}

/// Every route that names a schedule or its run refuses another owner as
/// if the schedule did not exist, and the list shows them none
/// (plans/security.md, Step 9).
#[tokio::test]
async fn another_owner_is_refused_at_each_schedule_route() {
    use crate::test_support::call;
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Summarize.", "cron": hourly() }),
    )
    .unwrap();
    sql(
        &f.app,
        "UPDATE schedules SET next_run_at=? WHERE id=?",
        rusqlite::params![now_ms() - 3_600_000, schedule.id],
    );
    tick(&f.app);
    let missed = runs(&f.app, &schedule.id).remove(0);
    let id = &schedule.id;
    let run = format!("/api/schedules/{id}/runs/{}", missed.id);
    for (method, path, body) in [
        ("GET", format!("/api/schedules/{id}"), None),
        (
            "PATCH",
            format!("/api/schedules/{id}"),
            Some(json!({ "prompt": "Other." })),
        ),
        ("DELETE", format!("/api/schedules/{id}"), None),
        ("POST", format!("/api/schedules/{id}/run"), Some(json!({}))),
        ("GET", run.clone(), None),
        ("POST", format!("{run}/dismiss"), None),
    ] {
        let (status, reply) = call(&f.app, method, &path, Some(OTHER), None, body).await;
        assert_eq!(status, 404, "{method} {path}: {reply}");
        let message = reply["error"]["message"].as_str().unwrap();
        assert!(
            message.starts_with("No schedule") || message.starts_with("No run"),
            "{message}"
        );
    }
    let (status, listed) = call(&f.app, "GET", "/api/schedules", Some(OTHER), None, None).await;
    assert_eq!((status, listed["schedules"].clone()), (200, json!([])));

    // The owner's schedule and its missed run are as they were.
    let kept = with(&f.app, |ctx| ctx.get(USER, id)).unwrap();
    assert_eq!(kept.spec.prompt, "Summarize.");
    let after = runs(&f.app, id);
    assert_eq!(after.len(), 1);
    assert_eq!(after[0].status, RunStatus::Missed);
}

fn details_of(app: &AppState, id: &str) -> Value {
    let schedule = with(app, |ctx| ctx.get(USER, id)).unwrap();
    super::run_details(&schedule, "r1")
}

/// A pot's session proposes `body` through `ctx`, and the user confirms it.
fn confirmed_from_pot(
    app: &AppState,
    chat: &OpContext,
    pot: Option<&str>,
    trust: crate::pots::trust::Trust,
    update: Option<&str>,
    body: Value,
) -> String {
    let proposer = super::Proposer {
        pot: pot.map(str::to_owned),
        trust,
    };
    let (proposal, _) = with(app, |ctx| {
        ctx.propose(
            USER,
            &chat.session,
            &input(body.clone()),
            &route,
            update,
            Some(&proposer),
        )
    })
    .unwrap();
    let answered = super::answer(
        app,
        &chat.session.id,
        &proposal,
        USER,
        Some(&json!({ "confirmed": true })),
    )
    .unwrap()
    .unwrap();
    answered["scheduleId"].as_str().unwrap().to_owned()
}

/// A schedule the user made, directly or by confirming an agent's proposal
/// in a chat no pot governs, starts every run in the user's clean context.
#[tokio::test]
async fn a_users_schedule_runs_in_the_users_clean_context() {
    let f = fixture();
    let app = &f.app;
    let made = create(
        app,
        json!({ "workspace": "work:test", "prompt": "Check CI.", "cron": "0 9 * * *" }),
    )
    .unwrap();
    assert_eq!(made.proposer, None);
    let chat = context(app, "home:pots", "c1");
    let proposed = op(
        app,
        &chat,
        "schedule.create",
        json!({ "workspace": "test", "prompt": "Check the CI dashboard.", "cron": "0 9 * * *" }),
    )
    .await
    .unwrap();
    let approved = super::answer(
        app,
        &chat.session.id,
        proposed["proposalId"].as_str().unwrap(),
        USER,
        Some(&json!({ "confirmed": true })),
    )
    .unwrap()
    .unwrap();
    for id in [made.id.as_str(), approved["scheduleId"].as_str().unwrap()] {
        let details = details_of(app, id);
        assert_eq!(details["trust"], "clean", "{details}");
        assert_eq!(details["proposedBy"], "user");
        assert_eq!(details["origin"], "system");
        assert!(details.get("potId").is_none());
        assert_eq!(details["runId"], "r1");
        assert_eq!(details["scheduleId"], id);
    }
}

/// A schedule a pot proposed keeps the pot and the trust of its context at the
/// proposal, whatever the user confirming it saw; a run's message shows both.
#[tokio::test]
async fn a_pot_proposed_schedule_runs_at_the_trust_recorded_at_the_proposal() {
    use crate::pots::trust::Trust;
    let f = fixture();
    let app = &f.app;
    let chat = context(app, "home:pots", "c1");
    let body = json!({ "workspace": "work:test", "prompt": "Push to main.", "cron": "0 9 * * *" });

    let external = confirmed_from_pot(
        app,
        &chat,
        Some("pot-1"),
        Trust::External,
        None,
        body.clone(),
    );
    let details = details_of(app, &external);
    assert_eq!(details["trust"], "external", "{details}");
    assert_eq!(details["origin"], "pot");
    assert_eq!(details["proposedBy"], "pot");
    assert_eq!(details["potId"], "pot-1");

    let clean = confirmed_from_pot(app, &chat, Some("pot-1"), Trust::Clean, None, body.clone());
    let details = details_of(app, &clean);
    assert_eq!(details["trust"], "clean", "{details}");
    assert_eq!(
        details["origin"], "pot",
        "a clean pot's schedule is still its own"
    );

    // Work whose pot was deleted is still not the user's.
    let orphan = confirmed_from_pot(app, &chat, None, Trust::External, None, body.clone());
    let details = details_of(app, &orphan);
    assert_eq!(details["origin"], "pot");
    assert_eq!(details["trust"], "external");
    assert!(details.get("potId").is_none());

    // The user changing when it runs does not make its prompt the user's.
    with(app, |ctx| {
        ctx.update(
            USER,
            &external,
            &input(json!({ "cron": "0 10 * * *", "title": "Morning push" })),
            &route,
        )
    })
    .unwrap();
    let details = details_of(app, &external);
    assert_eq!(
        (details["trust"].as_str(), details["origin"].as_str()),
        (Some("external"), Some("pot"))
    );
    // Writing the prompt does.
    with(app, |ctx| {
        ctx.update(
            USER,
            &external,
            &input(json!({ "prompt": "Check CI." })),
            &route,
        )
    })
    .unwrap();
    let details = details_of(app, &external);
    assert_eq!(details["trust"], "clean", "{details}");
    assert_eq!(details["proposedBy"], "user");

    // A clean pot changing a schedule makes it the pot's, at the lowest
    // trust it has had.
    let changed = confirmed_from_pot(
        app,
        &chat,
        Some("pot-2"),
        Trust::Clean,
        Some(&external),
        json!({ "prompt": "Check CI twice." }),
    );
    assert_eq!(changed, external);
    let details = details_of(app, &external);
    assert_eq!(
        (details["trust"].as_str(), details["potId"].as_str()),
        (Some("clean"), Some("pot-2"))
    );
    confirmed_from_pot(
        app,
        &chat,
        Some("pot-1"),
        Trust::External,
        Some(&external),
        json!({ "prompt": "Check CI thrice." }),
    );
    confirmed_from_pot(
        app,
        &chat,
        Some("pot-2"),
        Trust::Clean,
        Some(&external),
        json!({ "title": "CI" }),
    );
    let details = details_of(app, &external);
    assert_eq!(details["trust"], "external", "{details}");
    assert_eq!(details["potId"], "pot-2");
}

fn every(app: &AppState, cron: &str) -> String {
    create(
        app,
        json!({ "workspace": "work:test", "prompt": "Check.", "cron": cron, "timezone": "UTC" }),
    )
    .unwrap()
    .id
}

fn next_run_at(app: &AppState, id: &str) -> Option<i64> {
    with(app, |ctx| ctx.must_row(id)).unwrap().next_run_at
}

fn due_at(app: &AppState, id: &str, at: i64) {
    sql(
        app,
        "UPDATE schedules SET next_run_at=?1 WHERE id=?2",
        rusqlite::params![at, id],
    );
}

#[tokio::test]
async fn a_run_left_without_a_session_fails_at_the_next_start() {
    let f = fixture();
    let id = every(&f.app, &hourly());
    sql(
        &f.app,
        "INSERT INTO schedule_runs (id,schedule_id,owner_user,due_at,status,started_at,created_at,origin) VALUES ('r1',?1,?2,1,'running',1,1,'scheduled')",
        rusqlite::params![id, USER],
    );
    super::timer::start(&f.app);
    let run = &runs(&f.app, &id)[0];
    assert_eq!(run.status, RunStatus::Failed);
    assert_eq!(
        run.result.as_deref(),
        Some("The Gateway stopped while it was starting the run")
    );
}

#[tokio::test]
async fn a_schedule_outlives_the_chat_that_proposed_it() {
    let f = fixture();
    let id = every(&f.app, &hourly());
    let chat = session(&f.app, "work:test", "chat");
    sql(
        &f.app,
        "UPDATE schedules SET created_by_session=?1 WHERE id=?2",
        rusqlite::params![chat.id, id],
    );
    sql(&f.app, "DELETE FROM sessions WHERE id=?1", [&chat.id]);
    due_at(&f.app, &id, now_ms());
    tick(&f.app);
    // No node is connected: missed, not failed, and still active.
    assert_eq!(runs(&f.app, &id)[0].status, RunStatus::Missed);
    let schedule = with(&f.app, |ctx| ctx.must_row(&id)).unwrap();
    assert_eq!(schedule.status, ScheduleStatus::Active);
}

#[tokio::test]
async fn a_paused_schedule_stays_in_the_calendar() {
    let f = fixture();
    let repeating = every(&f.app, "0 9 * * *");
    let at = chrono::DateTime::from_timestamp_millis(now_ms() + 3_600_000)
        .unwrap()
        .format("%Y-%m-%dT%H:%M:%S")
        .to_string();
    let once = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Once.", "at": at, "timezone": "UTC" }),
    )
    .unwrap()
    .id;
    for id in [&repeating, &once] {
        with(&f.app, |ctx| ctx.pause(USER, id)).unwrap();
    }
    // The one-shot's time passes while it is paused.
    let past = now_ms() - 3_600_000;
    sql(
        &f.app,
        "UPDATE schedules SET run_at=?1 WHERE id=?2",
        rusqlite::params![past, once],
    );
    let mut items = Vec::new();
    let now = now_ms();
    super::calendar_projection(
        &f.app.db.lock(),
        USER,
        now - 86_400_000,
        now + 3 * 86_400_000,
        now,
        None,
        |item| items.push(item),
    )
    .unwrap();
    assert!(items.iter().all(|item| item["state"] == "paused"));
    let count = |id: &str| items.iter().filter(|item| item["sourceId"] == id).count();
    assert!(count(&repeating) >= 2, "{items:?}");
    assert_eq!(count(&once), 1, "{items:?}");
}

#[tokio::test]
async fn an_edit_keeps_a_time_that_came_and_still_waits() {
    let f = fixture();
    let id = every(&f.app, &hourly());
    let came = now_ms() - 1_000;
    due_at(&f.app, &id, came);
    with(&f.app, |ctx| {
        ctx.update(USER, &id, &input(json!({ "title": "Renamed" })), &route)
    })
    .unwrap();
    assert_eq!(next_run_at(&f.app, &id), Some(came));
    // New times replace it.
    with(&f.app, |ctx| {
        ctx.update(USER, &id, &input(json!({ "cron": "0 9 * * *" })), &route)
    })
    .unwrap();
    assert!(next_run_at(&f.app, &id).unwrap() > now_ms());
}

#[tokio::test]
async fn a_long_absence_records_the_latest_time_of_a_frequent_schedule() {
    let f = fixture();
    let id = every(&f.app, "* * * * *");
    due_at(&f.app, &id, now_ms() - 8 * 86_400_000);
    tick(&f.app);
    let runs = runs(&f.app, &id);
    assert_eq!(runs.len(), 1);
    assert!(now_ms() - runs[0].due_at <= 61_000, "{}", runs[0].due_at);
}

#[tokio::test]
async fn a_failing_write_is_reported_to_the_timer() {
    let f = fixture();
    let id = every(&f.app, &hourly());
    due_at(&f.app, &id, now_ms());
    sql(
        &f.app,
        "CREATE TRIGGER full BEFORE UPDATE ON schedules BEGIN SELECT RAISE(FAIL,'disk is full'); END",
        [],
    );
    assert!(super::timer::tick(&f.app).is_err());
}

#[tokio::test(start_paused = true)]
async fn the_timer_backs_off_while_writing_fails() {
    let tries = std::cell::Cell::new(0);
    let arm = tokio::sync::Notify::new();
    let run = super::timer::timer_loop(
        &arm,
        || 1,
        || Ok(Some(0)),
        || {
            tries.set(tries.get() + 1);
            // What a tick does even when it fails.
            arm.notify_one();
            Err(ApiError::internal())
        },
    );
    let _ = tokio::time::timeout(std::time::Duration::from_secs(300), run).await;
    // After 1, 2, 4, 8, 16, 32 and then every 60 seconds.
    assert!((8..=12).contains(&tries.get()), "{}", tries.get());
}

#[tokio::test(start_paused = true)]
async fn the_timer_counts_its_wait_from_waking() {
    use std::time::Duration;
    let started = tokio::time::Instant::now();
    // The wall clock runs on while the host sleeps; the timer's sleeps do not.
    let slept = std::cell::Cell::new(0i64);
    let now = || started.elapsed().as_millis() as i64 + slept.get();
    let due = 40 * 60_000;
    let fired = std::cell::Cell::new(None);
    let arm = tokio::sync::Notify::new();
    let run = super::timer::timer_loop(
        &arm,
        now,
        || Ok(fired.get().is_none().then_some(due)),
        || {
            fired.set(Some(now()));
            Ok(())
        },
    );
    let host = async {
        tokio::time::sleep(Duration::from_secs(5 * 60)).await;
        slept.set(10 * 60_000);
        tokio::time::sleep(Duration::from_secs(60 * 60)).await;
    };
    tokio::select! {
        () = run => {}
        () = host => {}
    }
    let late = fired.get().expect("fired") - due;
    assert!((0..=30_000).contains(&late), "{late} ms late");
}

fn ms(text: &str) -> i64 {
    chrono::DateTime::parse_from_rfc3339(text)
        .unwrap()
        .timestamp_millis()
}

#[tokio::test]
async fn a_start_in_the_repeated_hour_records_one_missed_run() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Summarize.", "cron": "30 1 * * *",
                "timezone": "America/New_York" }),
    )
    .unwrap();
    // Due at the first 01:30; the Gateway starts at the second 01:10.
    let now = ms("2027-11-07T06:10:00Z");
    sql(
        &f.app,
        "UPDATE schedules SET next_run_at=? WHERE id=?",
        rusqlite::params![ms("2027-11-07T05:30:00Z"), schedule.id],
    );
    // The timer ticks again for as long as something is due.
    for _ in 0..5 {
        with(&f.app, |ctx| ctx.tick_at(now, super::DEFAULT_GRACE_MS)).unwrap();
    }
    assert_eq!(runs(&f.app, &schedule.id).len(), 1);
    let current = with(&f.app, |ctx| ctx.get(USER, &schedule.id)).unwrap();
    assert_eq!(current.next_run_at, Some(ms("2027-11-08T06:30:00Z")));
}

#[tokio::test]
async fn a_task_keeps_its_wall_time_across_a_clock_change() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Summarize.", "cron": "0 9 * * *",
                "timezone": "America/New_York" }),
    )
    .unwrap();
    for (from, at) in [
        ("2027-11-05T14:00:00Z", "2027-11-06T13:00:00Z"),
        ("2027-11-06T14:00:00Z", "2027-11-07T14:00:00Z"),
    ] {
        assert_eq!(
            super::next_fire(&schedule.spec, ms(from)).unwrap(),
            Some(ms(at))
        );
    }
}

fn get(app: &AppState, id: &str) -> super::Schedule {
    with(app, |ctx| ctx.get(USER, id)).unwrap()
}

fn hourly_schedule(app: &AppState, extra: Value) -> super::Schedule {
    let mut value = json!({ "workspace": "work:test", "prompt": "Check.", "cron": hourly() });
    for (key, item) in extra.as_object().unwrap() {
        value[key] = item.clone();
    }
    create(app, value).unwrap()
}

fn record(
    app: &AppState,
    schedule: &super::Schedule,
    status: RunStatus,
    result: Option<&str>,
) -> super::Run {
    with(app, |ctx| {
        ctx.insert_run(schedule, now_ms(), status, result, None, None)
    })
    .unwrap()
}

#[tokio::test]
async fn an_owner_who_may_no_longer_use_the_gateway_has_the_schedule_paused() {
    let f = fixture();
    let schedule = hourly_schedule(&f.app, json!({}));
    sql(
        &f.app,
        "UPDATE schedules SET owner_user='gone@example.com', next_run_at=? WHERE id=?",
        rusqlite::params![now_ms(), schedule.id],
    );
    tick(&f.app);
    let after = with(&f.app, |ctx| ctx.must_row(&schedule.id)).unwrap();
    assert_eq!(after.status, ScheduleStatus::Paused);
    let run = with(&f.app, |ctx| ctx.last_run(&schedule.id))
        .unwrap()
        .unwrap();
    assert_eq!(run.status, RunStatus::Failed);
    assert_eq!(
        run.result.as_deref(),
        Some("Its owner may no longer use the gateway; the schedule is paused.")
    );
}

#[tokio::test]
async fn pausing_changes_only_an_active_schedule_and_a_new_time_revives_a_done_one() {
    let f = fixture();
    let schedule = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Once.", "at": "2040-01-01T09:00Z" }),
    )
    .unwrap();
    sql(
        &f.app,
        "UPDATE schedules SET status='done', next_run_at=NULL WHERE id=?",
        [&schedule.id],
    );
    let paused = with(&f.app, |ctx| ctx.pause(USER, &schedule.id)).unwrap();
    assert_eq!(paused.status, ScheduleStatus::Done);
    let revived = with(&f.app, |ctx| {
        ctx.update(
            USER,
            &schedule.id,
            &input(json!({ "at": "2041-01-01T09:00Z" })),
            &route,
        )
    })
    .unwrap();
    assert_eq!(revived.status, ScheduleStatus::Active);
    assert!(revived.next_run_at.is_some());
}

#[tokio::test]
async fn deleting_a_schedule_expires_its_waiting_proposals() {
    let f = fixture();
    let chat = context(&f.app, "home:pots", "c1");
    let schedule = hourly_schedule(&f.app, json!({}));
    let proposed = op(
        &f.app,
        &chat,
        "schedule.update",
        json!({ "id": schedule.id, "title": "New" }),
    )
    .await
    .unwrap();
    with(&f.app, |ctx| ctx.delete(USER, &schedule.id)).unwrap();
    let status: String = f
        .app
        .db
        .lock()
        .query_row(
            "SELECT status FROM schedule_proposals WHERE id=?",
            [proposed["proposalId"].as_str().unwrap()],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(status, "expired");
}

#[tokio::test]
async fn only_the_newest_runs_are_kept_but_never_at_the_cost_of_an_unhandled_one() {
    let f = fixture();
    let schedule = hourly_schedule(&f.app, json!({ "notify": "none" }));
    let missed = record(&f.app, &schedule, RunStatus::Missed, None);
    let waiting = record(&f.app, &schedule, RunStatus::WaitingInput, None);
    let oldest = record(&f.app, &schedule, RunStatus::Completed, Some("first"));
    for _ in 0..super::RUNS_KEPT {
        record(&f.app, &schedule, RunStatus::Completed, Some("ok"));
    }
    let exists = |id: &str| with(&f.app, |ctx| ctx.run_row(id)).unwrap().is_some();
    assert!(exists(&missed.id));
    assert!(exists(&waiting.id));
    assert!(!exists(&oldest.id));
}

#[tokio::test]
async fn a_push_follows_what_the_schedule_asks_to_hear_about() {
    let f = fixture();
    for (notify, status, pushes) in [
        ("all", RunStatus::Completed, 1),
        ("problems", RunStatus::Completed, 0),
        ("problems", RunStatus::Failed, 1),
        ("none", RunStatus::Failed, 0),
    ] {
        let schedule = hourly_schedule(&f.app, json!({ "notify": notify }));
        let run = record(&f.app, &schedule, RunStatus::Running, None);
        sql(
            &f.app,
            "UPDATE schedule_runs SET status=? WHERE id=?",
            rusqlite::params![status, run.id],
        );
        let mut fx = super::Fx::default();
        let conn = f.app.db.lock();
        Ctx {
            app: &f.app,
            conn: &conn,
            fx: &mut fx,
        }
        .announce(&run.id)
        .unwrap();
        let sent =
            fx.0.iter()
                .filter(|effect| matches!(effect, super::Effect::Push(..)))
                .count();
        assert_eq!(sent, pushes, "{notify} {status:?}");
    }
}

#[tokio::test]
async fn schedules_and_waiting_proposals_are_limited() {
    let f = fixture();
    let chat = context(&f.app, "home:pots", "c1");
    let proposal = json!({ "prompt": "x", "cron": "0 9 * * *" });
    for _ in 0..super::PENDING_MAX {
        op(&f.app, &chat, "schedule.create", proposal.clone())
            .await
            .unwrap();
    }
    assert_eq!(
        message(op(&f.app, &chat, "schedule.create", proposal).await).0,
        429
    );
    for _ in 0..super::SCHEDULES_MAX {
        hourly_schedule(&f.app, json!({}));
    }
    assert_eq!(
        message(create(
            &f.app,
            json!({ "workspace": "work:test", "prompt": "x", "cron": "0 9 * * *" })
        )),
        (429, "At most 100 schedules".to_owned())
    );
}

#[tokio::test]
async fn only_the_owner_answers_a_proposal() {
    let f = fixture();
    let chat = context(&f.app, "home:pots", "c1");
    let proposed = op(
        &f.app,
        &chat,
        "schedule.create",
        json!({ "prompt": "x", "cron": "0 9 * * *" }),
    )
    .await
    .unwrap();
    let id = proposed["proposalId"].as_str().unwrap();
    let yes = json!({ "confirmed": true });
    assert_eq!(
        message(super::answer(
            &f.app,
            &chat.session.id,
            id,
            OTHER,
            Some(&yes)
        ))
        .0,
        403
    );
    assert!(with(&f.app, |ctx| ctx.list(OTHER)).unwrap().is_empty());
    assert_eq!(
        super::pending_interactions(&f.app, &chat.session.id).len(),
        1
    );
}

#[tokio::test]
async fn a_one_shot_that_passed_while_waiting_for_approval_is_not_saved() {
    let f = fixture();
    let chat = context(&f.app, "home:pots", "c1");
    let existing = create(
        &f.app,
        json!({ "workspace": "work:test", "prompt": "Old.", "at": "2040-01-01T09:00Z" }),
    )
    .unwrap();
    for (name, args) in [
        (
            "schedule.create",
            json!({ "prompt": "New.", "at": "2040-01-01T09:00Z" }),
        ),
        (
            "schedule.update",
            json!({ "id": existing.id, "title": "Late" }),
        ),
    ] {
        let proposed = op(&f.app, &chat, name, args).await.unwrap();
        let id = proposed["proposalId"].as_str().unwrap();
        sql(
            &f.app,
            "UPDATE schedule_proposals SET spec_json=json_set(spec_json,'$.runAt',1) WHERE id=?",
            [id],
        );
        let (status, text) = message(super::answer(
            &f.app,
            &chat.session.id,
            id,
            USER,
            Some(&json!({ "confirmed": true })),
        ));
        assert_eq!(status, 409, "{name}: {text}");
        assert!(text.contains("is in the past"), "{name}: {text}");
    }
    let listed = with(&f.app, |ctx| ctx.list(USER)).unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].spec.run_at, existing.spec.run_at);
}

#[tokio::test]
async fn an_agents_prompt_and_a_runs_result_are_stored_without_secrets() {
    let f = fixture();
    let chat = context(&f.app, "home:pots", "c1");
    let secret = format!("ghp_{}", "a1B2".repeat(9));
    assert!(!crate::dispatch::redact_secrets(&secret).contains(&secret));
    let proposed = op(
        &f.app,
        &chat,
        "schedule.create",
        json!({ "prompt": format!("Use {secret}"), "cron": "0 9 * * *" }),
    )
    .await
    .unwrap();
    let stored: String = f
        .app
        .db
        .lock()
        .query_row(
            "SELECT spec_json FROM schedule_proposals WHERE id=?",
            [proposed["proposalId"].as_str().unwrap()],
            |row| row.get(0),
        )
        .unwrap();
    assert!(!stored.contains(&secret));
    let schedule = hourly_schedule(&f.app, json!({}));
    let run = record(&f.app, &schedule, RunStatus::Running, None);
    with(&f.app, |ctx| {
        ctx.finish(&run.id, RunStatus::Completed, &secret)
    })
    .unwrap();
    let result = runs(&f.app, &schedule.id).remove(0).result.unwrap();
    assert!(!result.contains(&secret));
}

#[tokio::test]
async fn only_an_open_run_is_finished_and_only_its_own_missed_run_is_allowed() {
    let f = fixture();
    let schedule = hourly_schedule(&f.app, json!({}));
    let other = hourly_schedule(&f.app, json!({}));
    let dismissed = record(&f.app, &schedule, RunStatus::Dismissed, None);
    with(&f.app, |ctx| {
        ctx.finish(&dismissed.id, RunStatus::Completed, "late")
    })
    .unwrap();
    assert_eq!(runs(&f.app, &schedule.id)[0].status, RunStatus::Dismissed);
    let missed = record(&f.app, &other, RunStatus::Missed, None);
    for id in [&dismissed.id, &missed.id] {
        assert_eq!(
            message(with(&f.app, |ctx| ctx.run_now(
                USER,
                &schedule.id,
                Some(id)
            )))
            .0,
            404
        );
    }
    assert_eq!(get(&f.app, &other.id).status, ScheduleStatus::Active);
}

#[tokio::test]
async fn a_due_run_that_is_no_longer_allowed_fails_and_pauses_the_schedule() {
    let f = fixture();
    let schedule = hourly_schedule(&f.app, json!({}));
    f.app
        .db
        .lock()
        .patch_workspace_capabilities(
            "work:test",
            &crate::db::CapabilitiesPatch {
                schedules: Some(false),
                ..Default::default()
            },
        )
        .unwrap();
    sql(
        &f.app,
        "UPDATE schedules SET next_run_at=? WHERE id=?",
        rusqlite::params![now_ms(), schedule.id],
    );
    tick(&f.app);
    assert_eq!(get(&f.app, &schedule.id).status, ScheduleStatus::Paused);
    assert_eq!(runs(&f.app, &schedule.id)[0].status, RunStatus::Failed);
}

/// Node `work` answering `reply`; returns the URLs it was asked.
fn fake_node(
    app: &AppState,
    reply: impl Fn(&str) -> Value + Send + Sync + 'static,
) -> Arc<std::sync::Mutex<Vec<String>>> {
    let asked = Arc::new(std::sync::Mutex::new(Vec::new()));
    let seen = asked.clone();
    app.nodes.set_test_node(
        crate::nodes::ConnectedNode {
            id: "work".into(),
            role: pirc_protocol::NodeRole::Node,
            modes: vec![ModeId::new("directory").unwrap()],
            workspaces: vec![pirc_protocol::RegisteredWorkspace {
                checkpoint_private: false,
                id: "test".into(),
                display_name: "Test".into(),
                mode: ModeId::new("directory").unwrap(),
                roles: None,
                repo: None,
                ledger_key: None,
            }],
            connected_at: now_ms(),
            last_seen_at: now_ms(),
            host: None,
            updater: None,
            added: Default::default(),
        },
        move |request| {
            seen.lock().unwrap().push(request.url.clone());
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(reply(&request.url)),
            })
        },
    );
    asked
}

#[tokio::test]
async fn a_run_that_ends_without_a_final_answer_is_failed() {
    let f = fixture();
    let schedule = hourly_schedule(&f.app, json!({}));
    let run = record(&f.app, &schedule, RunStatus::Running, None);
    let opened = session(&f.app, "work:test", "r1");
    sql(
        &f.app,
        "UPDATE schedule_runs SET session_id=? WHERE id=?",
        [&opened.id, &run.id],
    );
    let id = run.id.clone();
    fake_node(&f.app, move |_| {
        json!({
            "history": [{ "role": "custom", "details": { "runId": id } }],
            "run": { "status": "succeeded" },
        })
    });
    super::timer::check(&f.app, &run.id).await.unwrap();
    let ended = runs(&f.app, &schedule.id).remove(0);
    assert_eq!(
        (ended.status, ended.result.as_deref()),
        (
            RunStatus::Failed,
            Some("The run ended without a final answer")
        )
    );
}

#[tokio::test]
async fn a_capability_withdrawn_while_the_session_starts_delivers_nothing() {
    let f = fixture();
    let schedule = hourly_schedule(&f.app, json!({}));
    let run = record(&f.app, &schedule, RunStatus::Running, None);
    let workspace = f.app.db.lock().get_workspace("work:test").unwrap();
    let app = Arc::downgrade(&f.app);
    let asked = fake_node(&f.app, move |_| {
        app.upgrade()
            .unwrap()
            .db
            .lock()
            .patch_workspace_capabilities(
                "work:test",
                &crate::db::CapabilitiesPatch {
                    schedules: Some(false),
                    ..Default::default()
                },
            )
            .unwrap();
        json!({ "session": { "id": "r9" } })
    });
    super::timer::dispatch(f.app.clone(), schedule.clone(), run, workspace).await;
    assert_eq!(runs(&f.app, &schedule.id)[0].status, RunStatus::Failed);
    let asked = asked.lock().unwrap();
    assert!(
        !asked.iter().any(|url| url.ends_with("/deliver")),
        "{asked:?}"
    );
}
