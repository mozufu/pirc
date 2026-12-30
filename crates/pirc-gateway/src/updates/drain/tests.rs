use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use pirc_update_plan::socket::{ConsentRecord, Overrun, PlanView, Request, Status};
use pirc_update_plan::{Action, Change, FORMAT, Install, Release};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixListener;

use super::*;
use crate::node_events::LiveActivity;
use crate::test_support::app_with_models;
use crate::updates::plan::UpdaterSocket;
use crate::util::{random_bytes, sha256_hex};

/// A stand-in for the coordinator: the active plan, and the requests sent.
#[derive(Default)]
struct Fake {
    active: Option<PlanView>,
    last: Option<PlanView>,
    requests: Vec<Value>,
}

fn plan(consent: Consent) -> Plan {
    Plan {
        format: FORMAT,
        id: "upd_0123456789abcdef0123456789abcdef".to_owned(),
        action: Action::Update,
        consent,
        install: Install::Compose {
            project: "pirc".to_owned(),
            dir: "/srv/pirc".to_owned(),
        },
        from_version: "0.11.0".to_owned(),
        to_version: "0.11.1".to_owned(),
        release: Some(Release {
            tag: "v0.11.1".to_owned(),
            published_at: "2026-12-01T00:00:00Z".to_owned(),
        }),
        changes: vec![Change {
            component: "gateway".to_owned(),
            from: "a".to_owned(),
            to: "b".to_owned(),
        }],
        created_at: "2026-12-04T00:00:00Z".to_owned(),
    }
}

fn view(plan: &Plan, state: PlanState) -> PlanView {
    PlanView {
        plan: serde_json::to_value(plan).unwrap(),
        digest: plan.digest().0,
        state,
        updated_at: "2026-12-04T00:00:00Z".to_owned(),
        note: String::new(),
        waiting_until: None,
        expires_at: None,
        consent: None,
        drain: None,
    }
}

struct Fixture {
    app: AppState,
    fake: Arc<Mutex<Fake>>,
    socket: PathBuf,
    _dir: tempfile::TempDir,
}

impl Drop for Fixture {
    fn drop(&mut self) {
        if let Some(dir) = self.socket.parent() {
            let _ = std::fs::remove_dir_all(dir);
        }
    }
}

impl Fixture {
    fn set(&self, consent: Consent, state: Option<PlanState>) {
        self.fake.lock().unwrap().active = state.map(|state| view(&plan(consent), state));
    }

    /// The reports sent (every request but `status`).
    fn reports(&self) -> Vec<String> {
        self.fake
            .lock()
            .unwrap()
            .requests
            .iter()
            .map(|request| request["op"].as_str().unwrap().to_owned())
            .filter(|op| op != "status")
            .collect()
    }

    fn fence(&self) -> Option<(String, i64)> {
        fence(&self.app.db.lock()).unwrap()
    }

    fn running(&self, run: Option<SessionRun>) {
        let mut sessions = HashMap::new();
        sessions.insert(
            "s1".to_owned(),
            LiveActivity {
                run,
                write_lease: false,
            },
        );
        self.app
            .activity
            .lock()
            .unwrap()
            .insert("node".to_owned(), sessions);
    }
}

async fn fixture(listening: bool) -> Fixture {
    let (app, dir) = app_with_models(json!({}));
    // The registered node is the chat node, which the updater updates.
    assert!(crate::db::Store::claim_assistant_node(&*app.db.lock(), "node").unwrap());
    // A short path: a socket's must fit in about 100 bytes.
    let short = PathBuf::from("/tmp").join(format!("pd{}", &sha256_hex(random_bytes::<8>())[..10]));
    std::fs::create_dir_all(&short).unwrap();
    let socket = short.join("u.sock");
    app.slots.set(Arc::new(UpdaterSocket {
        path: Some(socket.clone()),
    }));
    let fake: Arc<Mutex<Fake>> = Arc::default();
    if listening {
        let listener = UnixListener::bind(&socket).unwrap();
        let state = fake.clone();
        tokio::spawn(async move {
            loop {
                let (stream, _) = listener.accept().await.unwrap();
                let mut reader = BufReader::new(stream);
                let mut line = String::new();
                reader.read_line(&mut line).await.unwrap();
                let request: Request = serde_json::from_str(&line).unwrap();
                let answer = {
                    let mut fake = state.lock().unwrap();
                    fake.requests
                        .push(serde_json::to_value(&request.request).unwrap());
                    match request.request {
                        Op::Status {} => Response::status(Status {
                            version: "0.11.0".to_owned(),
                            active: fake.active.clone(),
                            last: fake.last.clone(),
                            ..Status::default()
                        }),
                        _ => Response::plan(fake.active.clone().unwrap()),
                    }
                };
                let mut text = serde_json::to_string(&answer).unwrap();
                text.push('\n');
                reader.get_mut().write_all(text.as_bytes()).await.unwrap();
            }
        });
    }
    Fixture {
        app,
        fake,
        socket,
        _dir: dir,
    }
}

/// A watch past its first seconds, when it may report.
fn settled() -> Watch {
    Watch {
        started: Instant::now().checked_sub(STARTUP_SETTLE).unwrap(),
        ..Watch::default()
    }
}

#[tokio::test]
async fn the_fence_refuses_runs_with_a_retryable_conflict() {
    let f = fixture(false).await;
    let conn = f.app.db.lock();
    assert!(require_unfenced(&conn).is_ok());
    put_up(&conn, "upd_x").unwrap();
    let refused = require_unfenced(&conn).unwrap_err();
    assert_eq!((refused.status, refused.code), (409, "update_draining"));
    // Put up again for another plan: one row, the newer plan, the first
    // time kept.
    let since = fence(&conn).unwrap().unwrap().1;
    put_up(&conn, "upd_y").unwrap();
    assert_eq!(fence(&conn).unwrap().unwrap(), ("upd_y".to_owned(), since));
}

#[tokio::test]
async fn runs_and_recent_sends_are_in_progress_and_a_question_is_not() {
    let f = fixture(false).await;
    assert!(!in_progress(&f.app).unwrap());
    for (run, busy) in [
        (Some(SessionRun::Running), true),
        (Some(SessionRun::Queued), true),
        (Some(SessionRun::Stopping), true),
        (Some(SessionRun::WaitingInput), false),
        (None, false),
    ] {
        f.running(run);
        assert_eq!(in_progress(&f.app).unwrap(), busy, "{run:?}");
    }
    // A schedule run started a moment ago: its node may not show it yet.
    f.app
        .db
        .lock()
        .execute(
            "INSERT INTO schedule_runs(id,schedule_id,owner_user,due_at,status,created_at) VALUES('r1','s','alice',0,'running',?1)",
            [now_ms()],
        )
        .unwrap();
    assert!(in_progress(&f.app).unwrap());
    f.app
        .db
        .lock()
        .execute(
            "UPDATE schedule_runs SET created_at=?1",
            [now_ms() - 2 * RECENT_MS],
        )
        .unwrap();
    assert!(!in_progress(&f.app).unwrap());
}

#[tokio::test]
async fn a_round_of_checks_under_way_is_in_progress() {
    use crate::db::Store as _;
    let f = fixture(false).await;
    {
        let conn = f.app.db.lock();
        let mode = pirc_protocol::ModeId::new("directory").unwrap();
        conn.sync_remote_workspaces("node", &[("repo".into(), "Repo".into(), mode)])
            .unwrap();
        let session = conn
            .create_session("node:repo", "node://node/r1", "node", "r1", "alice")
            .unwrap()
            .id;
        conn.execute(
            "INSERT INTO run_check_rounds(id,session_id,run_id,seq,trigger,outcome,settings_revision,timeout_seconds,checks_json,started_at,deadline_at)
             VALUES('chk_1',?1,'run_1',1,'run_ended','checking',1,600,'[]',0,0)",
            [&session],
        )
        .unwrap();
    }
    assert!(in_progress(&f.app).unwrap());
    f.app
        .db
        .lock()
        .execute("UPDATE run_check_rounds SET outcome='verified'", [])
        .unwrap();
    assert!(!in_progress(&f.app).unwrap());
}

#[tokio::test]
async fn a_plan_waiting_for_idle_hears_once_nothing_runs() {
    let f = fixture(true).await;
    let mut watch = settled();
    // No plan: nothing happens, and the watch looks rarely.
    assert!(!poll(&f.app, &mut watch).await);
    f.set(Consent::BoundGrant, Some(PlanState::WaitingIdle));
    f.running(Some(SessionRun::Running));
    for _ in 0..3 {
        assert!(poll(&f.app, &mut watch).await);
    }
    assert!(f.reports().is_empty());
    f.running(Some(SessionRun::WaitingInput));
    poll(&f.app, &mut watch).await;
    assert!(f.reports().is_empty(), "idle is reported after two looks");
    poll(&f.app, &mut watch).await;
    assert_eq!(f.reports(), ["idle"]);
    // Not again at once.
    poll(&f.app, &mut watch).await;
    assert_eq!(f.reports(), ["idle"]);
    assert!(f.fence().is_none());
}

#[tokio::test]
async fn a_draining_plan_fences_the_gateway_until_it_ends() {
    let f = fixture(true).await;
    let mut watch = settled();
    f.set(Consent::BoundGrant, Some(PlanState::Draining));
    // Nothing ran before either, but only looks with the fence up count.
    assert!(poll(&f.app, &mut watch).await);
    assert_eq!(f.fence().unwrap().0, plan(Consent::BoundGrant).id);
    poll(&f.app, &mut watch).await;
    assert!(f.reports().is_empty());
    poll(&f.app, &mut watch).await;
    assert_eq!(f.reports(), ["drained"]);

    // While the updater cannot answer, the fence stays.
    f.app.slots.set(Arc::new(UpdaterSocket {
        path: Some(f.socket.with_file_name("none.sock")),
    }));
    assert!(poll(&f.app, &mut watch).await);
    assert!(f.fence().is_some());
    f.app.slots.set(Arc::new(UpdaterSocket {
        path: Some(f.socket.clone()),
    }));

    // Backing up and later states keep it; the plan's end lifts it.
    f.set(Consent::BoundGrant, Some(PlanState::Swapping));
    assert!(poll(&f.app, &mut watch).await);
    assert!(f.fence().is_some());
    f.set(Consent::BoundGrant, None);
    assert!(!poll(&f.app, &mut watch).await);
    assert!(f.fence().is_none());
}

#[tokio::test]
async fn a_run_in_progress_holds_the_drain_and_a_plan_run_by_hand_never_fences() {
    let f = fixture(true).await;
    let mut watch = settled();
    f.set(Consent::BoundGrant, Some(PlanState::Draining));
    f.running(Some(SessionRun::Running));
    for _ in 0..4 {
        poll(&f.app, &mut watch).await;
    }
    assert!(f.fence().is_some());
    assert!(f.reports().is_empty());
    f.running(None);
    poll(&f.app, &mut watch).await;
    poll(&f.app, &mut watch).await;
    assert_eq!(f.reports(), ["drained"]);

    let by_hand = fixture(true).await;
    let mut watch = settled();
    by_hand.set(Consent::OwnerCli, Some(PlanState::Swapping));
    poll(&by_hand.app, &mut watch).await;
    assert!(by_hand.fence().is_none());
}

#[tokio::test]
async fn nothing_is_reported_soon_after_start_or_after_a_node_lost_a_run() {
    let f = fixture(true).await;
    f.set(Consent::BoundGrant, Some(PlanState::Draining));
    // Just started: the nodes have not reported their runs yet.
    let mut watch = Watch::default();
    for _ in 0..3 {
        poll(&f.app, &mut watch).await;
    }
    assert!(f.fence().is_some());
    assert!(f.reports().is_empty());
    // A node's link dropped while it had a run: it may still be running.
    f.running(Some(SessionRun::Running));
    f.app.activity.lock().unwrap().clear();
    note_lost_runs(&f.app);
    assert!(in_progress(&f.app).unwrap());
    let mut watch = settled();
    for _ in 0..3 {
        poll(&f.app, &mut watch).await;
    }
    assert!(f.reports().is_empty());
    *f.app.slots.get::<LostRuns>().unwrap().0.lock().unwrap() = Some(now_ms() - LINK_LOSS_MS);
    poll(&f.app, &mut watch).await;
    poll(&f.app, &mut watch).await;
    assert_eq!(f.reports(), ["drained"]);
}

#[tokio::test]
async fn a_plan_the_gateway_cannot_read_keeps_the_fence() {
    let f = fixture(true).await;
    let mut watch = settled();
    f.set(Consent::BoundGrant, Some(PlanState::Draining));
    poll(&f.app, &mut watch).await;
    assert!(f.fence().is_some());
    f.fake.lock().unwrap().active.as_mut().unwrap().plan["later"] = json!(true);
    assert!(poll(&f.app, &mut watch).await);
    assert!(f.fence().is_some());
    assert!(f.reports().is_empty());
}

#[tokio::test]
async fn a_consented_plan_for_when_idle_hears_idle_too() {
    let f = fixture(true).await;
    let mut watch = settled();
    let mut waiting = view(&plan(Consent::BoundGrant), PlanState::Consented);
    waiting.consent = Some(ConsentRecord {
        choice: Choice::WhenIdle,
        deadline: "2026-12-05T00:00:00Z".to_owned(),
        overrun: Overrun::Cancel,
        at: "2026-12-04T00:00:00Z".to_owned(),
    });
    f.fake.lock().unwrap().active = Some(waiting);
    poll(&f.app, &mut watch).await;
    poll(&f.app, &mut watch).await;
    assert_eq!(f.reports(), ["idle"]);
}

#[tokio::test]
async fn without_an_updater_a_fence_left_over_is_lifted() {
    let f = fixture(false).await;
    put_up(&f.app.db.lock(), "upd_x").unwrap();
    f.app.slots.set(Arc::new(UpdaterSocket { path: None }));
    start(&f.app);
    assert!(f.fence().is_none());
}

/// A node that records the requests the Gateway sends it.
fn record_node(f: &Fixture) -> Arc<Mutex<Vec<pirc_protocol::NodeHttpRequest>>> {
    let requests: Arc<Mutex<Vec<pirc_protocol::NodeHttpRequest>>> = Arc::default();
    let recorded = requests.clone();
    f.app.nodes.set_test_node(
        crate::nodes::ConnectedNode {
            updater: None,
            host: None,
            id: "node".into(),
            role: pirc_protocol::NodeRole::Chat,
            modes: vec![],
            workspaces: vec![],
            connected_at: crate::util::now_ms(),
            last_seen_at: crate::util::now_ms(),
            added: Default::default(),
        },
        move |request| {
            recorded.lock().unwrap().push(request);
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(json!({ "stopping": true })),
            })
        },
    );
    f.app.db.lock().execute_batch(
        "INSERT INTO workspaces(id,host_id,display_name,canonical_path,defaults_json,created_at)
           VALUES('w1','node','W','/w','{}',1);
         INSERT INTO sessions(id,workspace_id,pi_session_id,private_session_path,name,node_id,owner_user,created_at,updated_at)
           VALUES('s1','w1','pi-1','/w/s1','S','node','alice',1,1);",
    )
    .unwrap();
    requests
}

/// A draining plan whose owner chose to stop runs at their next tool
/// boundary, with its limit `limit_ago` seconds ago.
fn overrun(f: &Fixture, overrun: Overrun, limit_ago: i64) {
    let mut view = view(&plan(Consent::BoundGrant), PlanState::Draining);
    let at = |seconds: i64| {
        pirc_release_info::Timestamp::from_unix(crate::util::now_ms() / 1000 + seconds).to_rfc3339()
    };
    view.consent = Some(ConsentRecord {
        choice: Choice::Now,
        deadline: at(900),
        overrun,
        at: at(-1200),
    });
    view.drain = Some(pirc_update_plan::socket::Drain {
        since: at(-600 - limit_ago),
        limit: at(-limit_ago),
        until: at(300 - limit_ago),
    });
    f.fake.lock().unwrap().active = Some(view);
}

#[tokio::test]
async fn past_the_limit_runs_are_asked_to_stop_at_their_next_tool_boundary() {
    let f = fixture(true).await;
    let requests = record_node(&f);
    f.running(Some(SessionRun::Running));
    let mut watch = settled();

    // Before the limit, nothing is asked.
    overrun(&f, Overrun::ToolBoundary, -60);
    poll(&f.app, &mut watch).await;
    poll(&f.app, &mut watch).await;
    assert!(requests.lock().unwrap().is_empty());

    // Past it, the run's node is asked in the owner's name, once per 30 s.
    overrun(&f, Overrun::ToolBoundary, 5);
    poll(&f.app, &mut watch).await;
    poll(&f.app, &mut watch).await;
    {
        let requests = requests.lock().unwrap();
        assert_eq!(requests.len(), 1);
        assert_eq!(requests[0].url, "/api/sessions/pi-1/stop-at-tool-boundary");
        assert_eq!(requests[0].user, "alice");
        assert_eq!(requests[0].method, HttpMethod::Post);
    }
    watch.boundary_asked = Some((
        plan(Consent::BoundGrant).id,
        Instant::now().checked_sub(BOUNDARY_AGAIN).unwrap(),
    ));
    poll(&f.app, &mut watch).await;
    assert_eq!(requests.lock().unwrap().len(), 2);

    // Another overrun choice never asks.
    let other = fixture(true).await;
    let requests = record_node(&other);
    other.running(Some(SessionRun::Running));
    let mut watch = settled();
    overrun(&other, Overrun::Cancel, 5);
    poll(&other.app, &mut watch).await;
    poll(&other.app, &mut watch).await;
    assert!(requests.lock().unwrap().is_empty());
}

/// From the backup to the end of a plan the Gateway takes no writes, the
/// cancel aside, and nothing is accepted in a phase that a rollback undoes.
#[tokio::test]
async fn nothing_is_written_between_the_backup_and_the_end() {
    let f = fixture(true).await;
    let mut watch = settled();
    let write = || async {
        crate::test_support::call(
            &f.app,
            "PATCH",
            "/api/updates/settings",
            Some("alice"),
            None,
            Some(json!({ "revision": 1, "checkForUpdates": false })),
        )
        .await
    };
    use PlanState::*;
    for (state, refused) in [
        (Draining, false),
        (BackingUp, true),
        (Swapping, true),
        (Restarting, true),
        (Migrating, true),
        (AllHealthy, true),
        (RollingBack, true),
        (RecoveryRequired, true),
        (Committed, false),
        (Resuming, false),
    ] {
        f.set(Consent::BoundGrant, Some(state));
        poll(&f.app, &mut watch).await;
        assert_eq!(holding::sealed(&f.app), refused, "{state:?}");
        let (status, body) = write().await;
        assert_eq!(
            body["error"]["code"] == "update_draining",
            refused,
            "{state:?}: {status} {body}"
        );
    }
    f.set(Consent::BoundGrant, Some(BackingUp));
    poll(&f.app, &mut watch).await;
    // Reading goes on, and the owner can still end the update.
    let get = |path: &'static str| {
        let app = f.app.clone();
        async move { crate::test_support::call(&app, "GET", path, Some("alice"), None, None).await }
    };
    assert_eq!(get("/api/updates").await.0, 200);
    let (_, cancel) = crate::test_support::call(
        &f.app,
        "POST",
        "/api/updates/plan/cancel",
        Some("alice"),
        None,
        Some(json!({ "planId": plan(Consent::BoundGrant).id })),
    )
    .await;
    assert_ne!(cancel["error"]["code"], "update_draining", "{cancel}");
    f.set(Consent::BoundGrant, None);
    poll(&f.app, &mut watch).await;
    assert!(!holding::sealed(&f.app));
}

/// The backup is taken as soon as the updater hears `drained`: the writes are
/// closed before it is told.
#[tokio::test]
async fn the_writes_are_closed_before_drained_is_reported() {
    let f = fixture(true).await;
    let mut watch = settled();
    f.set(Consent::BoundGrant, Some(PlanState::Draining));
    for _ in 0..=IDLE_POLLS {
        poll(&f.app, &mut watch).await;
    }
    assert!(f.reports().contains(&"drained".to_owned()));
    assert!(holding::sealed(&f.app));
}

/// A host that has not confirmed a rollback gets no work, over a restart of
/// the Gateway too; the others do, and it does again once it confirms.
#[tokio::test]
async fn a_held_host_takes_no_work() {
    let (app, _dir) = app_with_models(json!({}));
    let node = |id: &str| crate::nodes::ConnectedNode {
        updater: None,
        host: None,
        id: id.into(),
        role: pirc_protocol::NodeRole::Node,
        modes: vec![],
        workspaces: vec![],
        connected_at: now_ms(),
        last_seen_at: now_ms(),
        added: Default::default(),
    };
    let answer = |_| {
        Ok(pirc_protocol::NodeHttpResponse {
            status: 200,
            body: None,
        })
    };
    app.nodes.set_test_node(node("gpu"), answer);
    app.nodes.set_test_node(node("desk"), answer);
    let request = |method| NodeHttpRequest {
        method,
        url: "/api/sessions".to_owned(),
        user: "alice".to_owned(),
        payload: None,
        body_base64: None,
        content_type: None,
    };
    let held = |held| pirc_update_plan::socket::HostState {
        node: "gpu".to_owned(),
        state: "restoring".to_owned(),
        held,
        error: None,
    };
    holding::apply_hosts(&app, &[held(true)]).unwrap();
    let refused = app
        .nodes
        .request("gpu", request(HttpMethod::Post))
        .await
        .unwrap_err();
    assert_eq!((refused.status, refused.code), (503, "node_offline"));
    assert!(
        app.nodes
            .request("gpu", request(HttpMethod::Get))
            .await
            .is_ok()
    );
    assert!(
        app.nodes
            .request("desk", request(HttpMethod::Post))
            .await
            .is_ok()
    );
    app.nodes.set_held(Default::default());
    holding::restore(&app);
    assert!(
        app.nodes
            .request("gpu", request(HttpMethod::Post))
            .await
            .is_err()
    );
    holding::apply_hosts(&app, &[held(false)]).unwrap();
    assert!(
        app.nodes
            .request("gpu", request(HttpMethod::Post))
            .await
            .is_ok()
    );
}

/// A needed host that went away after the approval keeps the plan from
/// starting; the drain says which it waits for.
#[tokio::test]
async fn a_missing_host_keeps_the_update_from_starting() {
    let f = fixture(true).await;
    // No chat node is named: the registered node has no updater present.
    f.app
        .db
        .lock()
        .execute("DELETE FROM assistant_node WHERE singleton = 1", [])
        .unwrap();
    f.set(Consent::BoundGrant, Some(PlanState::Draining));
    let mut watch = settled();
    for _ in 0..=IDLE_POLLS {
        poll(&f.app, &mut watch).await;
    }
    assert!(f.reports().is_empty());
    assert_eq!(holding::seen(&f.app).waiting_for, ["node"]);
    assert!(!holding::sealed(&f.app));
    f.app.nodes.participant_seen("node", now_ms());
    for _ in 0..=IDLE_POLLS {
        poll(&f.app, &mut watch).await;
    }
    assert!(f.reports().contains(&"drained".to_owned()));
}

#[tokio::test]
async fn a_rollback_is_told_once() {
    let (app, _dir) = app_with_models(json!({}));
    let now = crate::util::now_ms() / 1000;
    let mut last = view(&plan(Consent::BoundGrant), PlanState::RolledBack);
    last.updated_at = pirc_release_info::Timestamp::from_unix(now).to_rfc3339();
    let told = |last: &PlanView| holding::rolled_back_news(&app, Some(last), now);
    assert_eq!(told(&last).as_deref(), Some("0.11.1"));
    assert_eq!(told(&last), None);
    let mut done = last.clone();
    done.state = PlanState::Done;
    assert_eq!(told(&done), None);
    assert_eq!(
        holding::rolled_back_news(&app, Some(&last), now + 90_000),
        None
    );
}

/// The Activity of `user` as the app reads it.
async fn activity(app: &AppState, user: &str, query: &str) -> Value {
    let path = format!("/api/activity?{query}");
    let (status, page) = crate::test_support::call(app, "GET", &path, Some(user), None, None).await;
    assert_eq!(status, 200, "{page}");
    page
}

#[tokio::test]
async fn a_finished_and_an_undone_update_leave_one_entry_each() {
    let (app, _dir) = app_with_models(json!({}));
    let user = app.config.auth.allowed_users.iter().next().unwrap().clone();
    let now = crate::util::now_ms() / 1000;
    let ended = |state: PlanState, action: Action, id: u8, at: i64| {
        let mut plan = plan(Consent::BoundGrant);
        plan.id = format!("upd_{id:032x}");
        plan.action = action;
        let mut view = view(&plan, state);
        view.updated_at = pirc_release_info::Timestamp::from_unix(at).to_rfc3339();
        view
    };
    let done = ended(PlanState::Done, Action::Update, 1, now - 30);
    let undone = ended(PlanState::RolledBack, Action::Update, 2, now - 20);
    let returned = ended(PlanState::Done, Action::Rollback, 3, now - 10);
    for last in [&done, &done, &undone, &done, &returned, &undone] {
        crate::updates::activity::record(&app, Some(last), now);
    }
    // Nothing changed, and an old plan is no news.
    for (state, at) in [
        (PlanState::Aborted, now),
        (PlanState::Expired, now),
        (PlanState::Done, now - 25 * 3600),
    ] {
        crate::updates::activity::record(&app, Some(&ended(state, Action::Update, 4, at)), now);
    }
    crate::updates::activity::record(&app, None, now);

    let page = activity(&app, &user, "includeUpdates=1").await;
    let rows = page["activity"].as_array().unwrap();
    let said: Vec<&str> = rows
        .iter()
        .map(|r| r["summary"].as_str().unwrap())
        .collect();
    assert_eq!(
        said,
        [
            "pirc went back from 0.11.0 to 0.11.1",
            "The update to 0.11.1 was undone; pirc runs 0.11.0",
            "pirc was updated from 0.11.0 to 0.11.1",
        ]
    );
    assert_eq!(rows[2]["kind"], "update");
    assert_eq!(rows[2]["at"], (now - 30) * 1000);
    assert_eq!(rows[2]["potId"], Value::Null);
    assert!(rows[2].get("potAppearance").is_none());
    assert_eq!(
        rows[2]["text"],
        json!({ "key": "pirc_updated", "args": { "version": "0.11.1", "from": "0.11.0" } })
    );
    // An app that does not ask gets what pots did only.
    assert_eq!(activity(&app, &user, "").await["activity"], json!([]));
}

#[tokio::test]
async fn a_look_at_the_updater_records_the_plan_that_ended() {
    let f = fixture(true).await;
    let user = f
        .app
        .config
        .auth
        .allowed_users
        .iter()
        .next()
        .unwrap()
        .clone();
    let mut last = view(&plan(Consent::BoundGrant), PlanState::Done);
    last.updated_at =
        pirc_release_info::Timestamp::from_unix(crate::util::now_ms() / 1000).to_rfc3339();
    f.fake.lock().unwrap().last = Some(last);
    let mut watch = settled();
    for _ in 0..3 {
        poll(&f.app, &mut watch).await;
    }
    let page = activity(&f.app, &user, "includeUpdates=1").await;
    assert_eq!(page["activity"].as_array().unwrap().len(), 1);
    let (_, capabilities) =
        crate::test_support::call(&f.app, "GET", "/api/capabilities", Some(&user), None, None)
            .await;
    assert_eq!(
        capabilities["features"]["updateActivity"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
}
