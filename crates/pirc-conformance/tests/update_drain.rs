//! An update approved through the Gateway, end to end (plans/updates.md step
//! 6's done-when): a reply in progress, a pot wake queued and a schedule due
//! while the Gateway drains, and all three done exactly once after the
//! Gateway and the chat node restart as a swap restarts them.
//!
//! A stand-in coordinator answers on the updater's control socket
//! (`PIRC_UPDATER_SOCKET`) as the real one does: the plan drains, the
//! Gateway reports `drained` once nothing runs, the services restart, and
//! the plan is done. The restart starts the same build again; the updater's
//! own tests and `deploy/docker/compose-test.sh` cover swapping releases.

use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use pirc_conformance::{
    Api, Cluster, FirstSend, Gate, GatewayOptions, NODE_ID, Reply, browser_headers,
};
use pirc_update_plan::socket::{
    Choice, ConsentRecord, Drain, Failure, Op, Overrun, PlanView, Request, Response, Status,
};
use pirc_update_plan::{
    Action, Change, Consent, FORMAT, Install, Plan, Release, State as PlanState,
};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixListener;

const REPLY: &str = "REPLY-MARKER: answer slowly";
const WAKE: &str = "WAKE-MARKER: are the nightly tests green?";
const SCHEDULED: &str = "SCHEDULE-MARKER: check the backups";

/// The coordinator's side: the plan it reports and what the Gateway asked.
#[derive(Default)]
struct Coordinator {
    active: Option<PlanView>,
    last: Option<PlanView>,
    drained: usize,
}

type Shared = Arc<Mutex<Coordinator>>;

fn plan() -> Plan {
    Plan {
        format: FORMAT,
        id: "upd_00112233445566778899aabbccddeeff".to_owned(),
        action: Action::Update,
        consent: Consent::BoundGrant,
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
            from: "ghcr.io/mozufu/pirc-gateway@sha256:11".to_owned(),
            to: "ghcr.io/mozufu/pirc-gateway@sha256:22".to_owned(),
        }],
        created_at: "2026-12-01T00:00:00Z".to_owned(),
    }
}

fn view(state: PlanState) -> PlanView {
    let plan = plan();
    PlanView {
        plan: serde_json::to_value(&plan).unwrap(),
        digest: plan.digest().0,
        state,
        updated_at: "2026-12-01T00:00:00Z".to_owned(),
        note: String::new(),
        waiting_until: None,
        expires_at: None,
        consent: Some(ConsentRecord {
            choice: Choice::Now,
            deadline: "2099-01-01T00:00:00Z".to_owned(),
            overrun: Overrun::Cancel,
            at: "2026-12-01T00:00:00Z".to_owned(),
        }),
        drain: Some(Drain {
            since: "2026-12-01T00:00:00Z".to_owned(),
            limit: "2099-01-01T00:00:00Z".to_owned(),
            until: "2099-01-01T00:00:00Z".to_owned(),
        }),
    }
}

impl Coordinator {
    fn answer(&mut self, request: Request) -> Response {
        match request.request {
            Op::Status {} => Response::status(Status {
                version: "0.11.0".to_owned(),
                active: self.active.clone(),
                last: self.last.clone(),
                ..Status::default()
            }),
            Op::Drained { plan } => match self.active.as_mut() {
                Some(active)
                    if active.plan["id"] == plan.as_str()
                        && active.state == PlanState::Draining =>
                {
                    self.drained += 1;
                    // Backing up and swapping start; the fence stays up.
                    active.state = PlanState::BackingUp;
                    Response::plan(active.clone())
                }
                _ => Response::failure(Failure::new(Failure::CONFLICT, "not draining")),
            },
            _ => Response::failure(Failure::new(Failure::CONFLICT, "not in this test")),
        }
    }
}

/// Binds the stand-in coordinator in a short directory (a socket path must
/// fit in about 100 bytes).
fn coordinator() -> (tempfile::TempDir, PathBuf, Shared) {
    let dir = tempfile::Builder::new()
        .prefix("pu-")
        .tempdir_in("/tmp")
        .unwrap();
    let socket = dir.path().join("u.sock");
    let listener = UnixListener::bind(&socket).unwrap();
    let shared: Shared = Arc::default();
    let state = shared.clone();
    tokio::spawn(async move {
        loop {
            let Ok((stream, _)) = listener.accept().await else {
                return;
            };
            let state = state.clone();
            tokio::spawn(async move {
                let mut reader = BufReader::new(stream);
                let mut line = String::new();
                if reader.read_line(&mut line).await.is_err() {
                    return;
                }
                let answer = match serde_json::from_str::<Request>(&line) {
                    Ok(request) => state.lock().unwrap().answer(request),
                    Err(error) => Response::failure(Failure::new("invalid", error.to_string())),
                };
                let mut text = serde_json::to_string(&answer).unwrap();
                text.push('\n');
                let _ = reader.get_mut().write_all(text.as_bytes()).await;
            });
        }
    });
    (dir, socket, shared)
}

fn now_ms() -> i64 {
    i64::try_from(
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_millis(),
    )
    .unwrap()
}

/// (year, month, day) of days since 1970-01-01.
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

/// `YYYY-MM-DDTHH:MM:SS` in UTC, without an offset.
fn iso(ms: i64) -> String {
    let (y, m, d) = civil(ms.div_euclid(86_400_000));
    let s = ms.rem_euclid(86_400_000) / 1000;
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}",
        s / 3600,
        s / 60 % 60,
        s % 60
    )
}

/// The model requests whose newest message carries `marker`.
fn asked(cluster: &Cluster, marker: &str) -> usize {
    cluster
        .llm
        .requests()
        .iter()
        .filter(|request| {
            request["messages"]
                .as_array()
                .and_then(|messages| messages.last())
                .is_some_and(|last| last.to_string().contains(marker))
        })
        .count()
}

async fn eventually<T>(what: &str, seconds: u64, mut probe: impl AsyncFnMut() -> Option<T>) -> T {
    let until = Instant::now() + Duration::from_secs(seconds);
    loop {
        if let Some(value) = probe().await {
            return value;
        }
        assert!(Instant::now() < until, "timed out waiting for {what}");
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
}

async fn draining(api: &Api, headers: &[(&'static str, String)]) -> bool {
    let seen = api.send("GET", "/api/updates/plan", headers, None).await;
    seen.body["draining"] == true
}

/// A pot that only answers, on the fake model.
fn pot() -> Value {
    json!({
        "profile": { "name": "Tester", "avatarColor": 2, "personality": "Calm and exact." },
        "work": { "intro": "Tests things", "description": "Answers about the nightly tests.",
                  "responsibilities": [{ "title": "Nightly tests" }] },
        "permissions": { "reach": "answer", "observe": [],
            "dm": { "send": "all", "receive": "all" },
            "maxConcurrentWorks": 1, "budgetMoneyMonthMicros": null, "budgetTokensDay": 500_000 },
        "models": { "main": { "provider": "fake", "model": "fake-model" }, "thinking": "low" },
        "confirmCombination": true,
    })
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn an_update_finishes_the_reply_the_wake_and_the_schedule_once() {
    update_once(false).await;
}

/// The host dies after the drain: the Gateway and the node are killed, not
/// stopped, and the work still runs once when they come back.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn work_held_by_an_update_runs_once_after_the_host_is_killed() {
    update_once(true).await;
}

/// `crash`: the Gateway and the node are killed instead of restarted.
async fn update_once(crash: bool) {
    let (_dir, socket, coordinator) = coordinator();
    let Some(mut cluster) = Cluster::start_with(GatewayOptions {
        chat_node: true,
        env: vec![("PIRC_UPDATER_SOCKET", socket.display().to_string())],
        // Pots, and a directory workspace for the conversation and the
        // schedule.
        node_env: vec![
            ("TMPDIR", "{run_dir}".into()),
            ("PIRC_MODES", "pot,directory".into()),
        ],
        ..Default::default()
    })
    .await
    else {
        return;
    };
    let api = cluster.api();
    let headers = browser_headers();

    // Before the update: a workspace (inside the node's home, as a workspace
    // must be) with a conversation, and a pot with its direct thread.
    let folder_path = cluster.dir.path().join("node-home").join("work");
    std::fs::create_dir_all(&folder_path).unwrap();
    let folder_path = folder_path.canonicalize().unwrap();
    let workspace = api
        .send(
            "POST",
            "/api/workspaces",
            &headers,
            Some(json!({ "nodeId": NODE_ID, "mode": "directory",
                "path": folder_path.display().to_string(), "displayName": "Work" })),
        )
        .await;
    assert_eq!(workspace.status, 201, "{}", workspace.body);
    let workspace_id = workspace.body["workspace"]["id"]
        .as_str()
        .unwrap_or_else(|| panic!("no workspace id in {}", workspace.body))
        .to_owned();
    let started = FirstSend::new(&api, &headers)
        .workspace(workspace_id.clone())
        .operation("update-drain-reply")
        .start_idle()
        .await;
    let created = api.send("POST", "/api/pots", &headers, Some(pot())).await;
    assert_eq!(created.status, 201, "{}", created.body);
    let pot_id = created.body["pot"]["id"]
        .as_str()
        .or_else(|| created.body["id"].as_str())
        .unwrap_or_else(|| panic!("no pot id in {}", created.body))
        .to_owned();
    let thread = api
        .send("GET", &format!("/api/pots/{pot_id}/thread"), &headers, None)
        .await;
    assert_eq!(thread.status, 200, "{}", thread.body);
    let thread_id = thread.body["thread"]["id"].as_str().unwrap().to_owned();

    // A reply in progress: its first words are out, the rest held.
    let gate = Gate::new();
    cluster.llm.push([Reply::Held(
        gate.clone(),
        Box::new(Reply::Text("The slow answer, in full.".to_owned())),
    )]);
    let acquired = api
        .send(
            "POST",
            &format!("{}/control/acquire", started.base),
            &headers,
            Some(json!({ "clientId": "browser" })),
        )
        .await;
    assert_eq!(acquired.status, 200, "{}", acquired.body);
    let generation = acquired.body["lease"]["generation"].clone();
    let environment = api
        .send(
            "GET",
            &format!("{}/environment", started.base),
            &headers,
            None,
        )
        .await;
    let prompt = |id: &str, message: &str| {
        json!({
            "commandId": id,
            "clientId": "browser",
            "generation": generation,
            "expectedBinding": environment.body["binding"],
            "payload": { "type": "prompt", "message": message },
        })
    };
    let sent = api
        .send(
            "POST",
            &format!("{}/commands", started.base),
            &headers,
            Some(prompt("command-reply", REPLY)),
        )
        .await;
    assert!(sent.status < 300, "{}", sent.body);
    eventually("the reply's model request", 30, async || {
        (asked(&cluster, REPLY) == 1).then_some(())
    })
    .await;

    // The owner approved: the coordinator drains the Gateway.
    coordinator.lock().unwrap().active = Some(view(PlanState::Draining));
    eventually("the drain fence", 40, async || {
        draining(&api, &headers).await.then_some(())
    })
    .await;

    // While the fence is up: a message to the pot queues a wake, a
    // schedule falls due, and a new prompt is refused.
    let posted = api
        .send(
            "POST",
            &format!("/api/threads/{thread_id}/messages"),
            &headers,
            Some(json!({ "body": WAKE })),
        )
        .await;
    assert_eq!(posted.status, 201, "{}", posted.body);
    let schedule = api
        .send(
            "POST",
            "/api/schedules",
            &headers,
            Some(
                json!({ "workspaceId": workspace_id, "title": "During the update",
                         "prompt": SCHEDULED, "at": iso(now_ms() + 2_000), "timezone": "UTC" }),
            ),
        )
        .await;
    assert_eq!(schedule.status, 201, "{}", schedule.body);
    let schedule_id = schedule.body["schedule"]["id"]
        .as_str()
        .or_else(|| schedule.body["id"].as_str())
        .unwrap_or_else(|| panic!("no schedule id in {}", schedule.body))
        .to_owned();
    let refused = api
        .send(
            "POST",
            &format!("{}/commands", started.base),
            &headers,
            Some(prompt("command-refused", "This waits for the update.")),
        )
        .await;
    assert_eq!(refused.status, 409, "{}", refused.body);
    tokio::time::sleep(Duration::from_secs(6)).await;
    assert_eq!(asked(&cluster, WAKE), 0, "the wake waits behind the fence");
    assert_eq!(asked(&cluster, SCHEDULED), 0, "the schedule waits too");
    assert_eq!(
        coordinator.lock().unwrap().drained,
        0,
        "not drained while the reply runs"
    );

    // The reply finishes; the Gateway reports drained.
    gate.open();
    eventually("the Gateway to report drained", 120, async || {
        (coordinator.lock().unwrap().drained == 1).then_some(())
    })
    .await;
    assert!(draining(&api, &headers).await, "the fence stays up");

    // The swap restarts the Gateway and the chat node (or the host dies).
    coordinator.lock().unwrap().active = Some(view(PlanState::Restarting));
    cluster.restart_gateway(crash).await;
    cluster.restart_node(crash).await;
    // Until the plan commits, the new processes do no work: the fence is up
    // again, the wake and the schedule still wait, a prompt is refused.
    eventually("the fence after the restart", 40, async || {
        draining(&api, &headers).await.then_some(())
    })
    .await;
    tokio::time::sleep(Duration::from_secs(4)).await;
    assert_eq!(asked(&cluster, WAKE), 0, "no wake before the commit");
    assert_eq!(
        asked(&cluster, SCHEDULED),
        0,
        "no schedule before the commit"
    );
    let refused = api
        .send(
            "POST",
            &format!("{}/commands", started.base),
            &headers,
            Some(prompt("command-refused-again", "This waits too.")),
        )
        .await;
    assert_eq!(refused.status, 409, "{}", refused.body);
    // The plan commits and is done.
    {
        let mut coordinator = coordinator.lock().unwrap();
        let mut done = view(PlanState::Done);
        done.note = "the update is done".to_owned();
        coordinator.active = None;
        coordinator.last = Some(done);
    }
    eventually("the fence to be lifted", 60, async || {
        (!draining(&api, &headers).await).then_some(())
    })
    .await;

    // Each piece of work, once.
    eventually("the wake's model request", 90, async || {
        (asked(&cluster, WAKE) >= 1).then_some(())
    })
    .await;
    let runs = eventually("the scheduled run to complete", 90, async || {
        let seen = api
            .send(
                "GET",
                &format!("/api/schedules/{schedule_id}"),
                &headers,
                None,
            )
            .await;
        let runs = seen.body["runs"].as_array().cloned().unwrap_or_default();
        runs.iter()
            .any(|run| run["status"] == "completed")
            .then_some(runs)
    })
    .await;
    // Late duplicates would show by now.
    tokio::time::sleep(Duration::from_secs(5)).await;
    assert_eq!(asked(&cluster, REPLY), 1, "the reply ran once");
    assert_eq!(asked(&cluster, WAKE), 1, "the wake ran once");
    assert_eq!(asked(&cluster, SCHEDULED), 1, "the schedule fired once");
    assert_eq!(runs.len(), 1, "one scheduled run: {runs:?}");
    let snapshot = api
        .send("GET", &format!("{}/snapshot", started.base), &headers, None)
        .await;
    let history = snapshot.body.to_string();
    assert_eq!(
        history.matches("The slow answer, in full.").count(),
        1,
        "the reply is in the history once"
    );
}
