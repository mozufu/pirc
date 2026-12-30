//! A native install updated by the real `pirc-updater` under the real service
//! manager (systemd or launchd), between two local builds (plans/updates.md,
//! step 6's done-when).
//!
//! The test does not start any process of the installation: `scripts/native-update/
//! linux.sh` and `macos.sh` install the archives, register the services with
//! `pirc-updater install`, start them, and then run this test with
//! `PIRC_NATIVE_UPDATE_CONFIG` naming a JSON file. The fake model server runs
//! here, on the port the installation's models file names, so it counts every
//! request across the Gateway's restarts.
//!
//! What it checks, in one installation, in order:
//! 1. An update through the Gateway with a reply in progress, a pot wake queued
//!    and a schedule due during the drain: each is done once after the swap.
//! 2. A release whose Gateway corrupts its database and then fails: the
//!    updater puts back the previous release and the state from its snapshot.
//! 3. The updater killed while the new release settles: the next updater
//!    rolls the same plan back.
//! 4. The updater killed after the commit, with a message written meanwhile:
//!    the next updater finishes the same plan and keeps the message.
//!
//! `ctl` (the script that started this) answers what only the service
//! manager can: the executable a service runs, killing the updater, and so on.

use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::process::Command;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use pirc_conformance::{Api, FakeLlm, FirstSend, Gate, NODE_ID, Reply, browser_headers};
use pirc_update_plan::socket::{
    Choice, ConsentRequest, Op, Overrun, PROTOCOL, PlanView, Request, Response, Status,
};
use serde_json::{Value, json};

const REPLY: &str = "REPLY-MARKER: answer slowly";
const WAKE: &str = "WAKE-MARKER: are the nightly tests green?";
const SCHEDULED: &str = "SCHEDULE-MARKER: check the backups";
const LATE: &str = "LATE-MARKER: written after the commit";

struct Install {
    api: Api,
    headers: Vec<(&'static str, String)>,
    llm: FakeLlm,
    socket: PathBuf,
    ctl: PathBuf,
    from: String,
    to: String,
    broken: String,
    again: String,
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

async fn eventually<T>(what: &str, seconds: u64, mut probe: impl AsyncFnMut() -> Option<T>) -> T {
    let until = Instant::now() + Duration::from_secs(seconds);
    loop {
        if let Some(value) = probe().await {
            return value;
        }
        assert!(Instant::now() < until, "timed out waiting for {what}");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

fn state_of(view: &PlanView) -> String {
    serde_json::to_value(view.state)
        .unwrap()
        .as_str()
        .unwrap()
        .to_owned()
}

fn plan_id(view: &PlanView) -> String {
    view.plan["id"].as_str().unwrap().to_owned()
}

/// Everything a scenario needs to find again after the updates.
struct Seeded {
    session: String,
    pot_id: String,
    thread_id: String,
    workspace_id: String,
    schedule_id: String,
}

impl Install {
    /// One line to the updater's socket; the answer. `None` while it does
    /// not answer (it restarts, or the plan is being swapped).
    fn ask(&self, op: Op) -> Option<Response> {
        let mut stream = UnixStream::connect(&self.socket).ok()?;
        stream
            .set_read_timeout(Some(Duration::from_secs(10)))
            .ok()?;
        stream
            .set_write_timeout(Some(Duration::from_secs(5)))
            .ok()?;
        let mut line = serde_json::to_string(&Request::new(op)).unwrap();
        line.push('\n');
        stream.write_all(line.as_bytes()).ok()?;
        let mut answer = String::new();
        BufReader::new(stream).read_line(&mut answer).ok()?;
        serde_json::from_str(&answer).ok()
    }

    fn status(&self) -> Option<Status> {
        self.ask(Op::Status {})?.status
    }

    /// `ctl <args>`: its output, trimmed. Panics when it fails.
    fn ctl(&self, args: &[&str]) -> String {
        let output = Command::new(&self.ctl)
            .args(args)
            .output()
            .unwrap_or_else(|error| panic!("cannot run {}: {error}", self.ctl.display()));
        assert!(
            output.status.success(),
            "ctl {args:?} failed: {}{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
        String::from_utf8_lossy(&output.stdout).trim().to_owned()
    }

    fn asked(&self, marker: &str) -> usize {
        self.llm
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

    /// The Gateway's drain fence; `None` while it does not answer.
    async fn draining(&self) -> Option<bool> {
        let seen = self
            .api
            .try_send("GET", "/api/updates/plan", &self.headers, None)
            .await
            .ok()?;
        (seen.status == 200).then(|| seen.body["draining"] == true)
    }

    async fn wait_fence(&self, up: bool, seconds: u64) {
        let what = if up {
            "the fence to go up"
        } else {
            "the fence to be lifted"
        };
        eventually(what, seconds, async || {
            (self.draining().await == Some(up)).then_some(())
        })
        .await;
    }

    /// The Gateway reports the version it runs, and the executable of each
    /// service is from that release.
    async fn assert_running(&self, version: &str, release: &str) {
        eventually("the Gateway to answer", 90, async || {
            let capabilities = self
                .api
                .try_send("GET", "/api/capabilities", &self.headers, None)
                .await
                .ok()?;
            (capabilities.status == 200).then_some(())
        })
        .await;
        let capabilities = self
            .api
            .send("GET", "/api/capabilities", &self.headers, None)
            .await;
        if !version.is_empty() {
            assert_eq!(
                capabilities.body["server"]["version"], version,
                "the Gateway's own version"
            );
        }
        for role in ["gateway", "chat"] {
            let exe = self.ctl(&["exe", role]);
            assert!(
                exe.contains(&format!("/releases/{release}/bin/")),
                "{role} runs {exe}, not release {release}"
            );
        }
    }

    /// Prepares a plan to `version` through the Gateway and waits for it to
    /// be ready: the plan's ID and digest.
    async fn prepare(&self, version: &str) -> (String, String) {
        let prepared = self
            .api
            .send(
                "POST",
                "/api/updates/plan",
                &self.headers,
                Some(json!({ "version": version })),
            )
            .await;
        assert_eq!(prepared.status, 202, "{}", prepared.body);
        let view = eventually("the plan to be ready", 180, async || {
            let active = self.status()?.active?;
            match state_of(&active).as_str() {
                "ready" => Some(active),
                "aborted" | "expired" => panic!("the plan ended: {}", active.note),
                _ => None,
            }
        })
        .await;
        (plan_id(&view), view.digest)
    }

    /// The consent the Gateway sends once the owner's grant is spent (the
    /// grant itself needs a paired device and the browser, which the
    /// Gateway's own tests cover).
    fn consent(&self, id: &str, digest: &str) {
        let answer = self
            .ask(Op::Consent(ConsentRequest {
                plan: id.to_owned(),
                digest: digest.to_owned(),
                choice: Choice::Now,
                deadline: None,
                overrun: Overrun::Cancel,
            }))
            .expect("the updater answers the consent");
        assert!(
            answer.error.is_none(),
            "consent refused: {:?}",
            answer.error
        );
        assert_eq!(protocol_of(&answer), PROTOCOL);
    }

    /// The plan `id` is over (no active plan): its last view.
    async fn finished(&self, id: &str, seconds: u64) -> PlanView {
        eventually("the plan to end", seconds, async || {
            let status = self.status()?;
            if status.active.is_some() {
                return None;
            }
            status.last.filter(|last| plan_id(last) == id)
        })
        .await
    }

    /// The data every scenario must find again.
    async fn assert_data(&self, seeded: &Seeded) {
        let pot = self
            .api
            .send(
                "GET",
                &format!("/api/pots/{}", seeded.pot_id),
                &self.headers,
                None,
            )
            .await;
        assert_eq!(pot.status, 200, "the pot is gone: {}", pot.body);
        let messages = self
            .api
            .send(
                "GET",
                &format!("/api/threads/{}/messages", seeded.thread_id),
                &self.headers,
                None,
            )
            .await;
        assert_eq!(messages.status, 200, "{}", messages.body);
        assert!(
            messages.body.to_string().contains(WAKE),
            "the wake message is gone from the thread"
        );
        let schedule = self
            .api
            .send(
                "GET",
                &format!("/api/schedules/{}", seeded.schedule_id),
                &self.headers,
                None,
            )
            .await;
        assert_eq!(schedule.status, 200, "{}", schedule.body);
        let snapshot = self
            .api
            .send(
                "GET",
                &format!("{}/snapshot", seeded.session),
                &self.headers,
                None,
            )
            .await;
        assert_eq!(snapshot.status, 200, "{}", snapshot.body);
        assert_eq!(
            snapshot
                .body
                .to_string()
                .matches("The slow answer, in full.")
                .count(),
            1,
            "the reply is in the history once"
        );
        let workspaces = self
            .api
            .send("GET", "/api/workspaces", &self.headers, None)
            .await;
        assert_eq!(workspaces.status, 200, "{}", workspaces.body);
        assert!(
            workspaces.body.to_string().contains(&seeded.workspace_id),
            "the workspace is gone: {}",
            workspaces.body
        );
    }

    fn assert_each_once(&self) {
        assert_eq!(self.asked(REPLY), 1, "the reply ran once");
        assert_eq!(self.asked(WAKE), 1, "the wake ran once");
        assert_eq!(self.asked(SCHEDULED), 1, "the schedule fired once");
    }
}

fn protocol_of(response: &Response) -> u32 {
    response.protocol
}

fn pass(what: &str) {
    eprintln!("ok   {what}");
}

#[ignore = "needs a native install: scripts/native-update/linux.sh or macos.sh run it"]
#[tokio::test(flavor = "multi_thread")]
async fn a_native_install_is_updated_by_the_real_updater() {
    let path = std::env::var("PIRC_NATIVE_UPDATE_CONFIG")
        .expect("PIRC_NATIVE_UPDATE_CONFIG names the install's JSON description");
    let config: Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
    let text = |key: &str| config[key].as_str().unwrap().to_owned();
    let port = u16::try_from(config["gatewayPort"].as_u64().unwrap()).unwrap();
    let llm = FakeLlm::start_on(u16::try_from(config["llmPort"].as_u64().unwrap()).unwrap())
        .await
        .expect("fake model server");
    let install = Install {
        api: Api::new(format!("http://127.0.0.1:{port}")),
        headers: browser_headers(),
        llm,
        socket: PathBuf::from(text("socket")),
        ctl: PathBuf::from(text("ctl")),
        from: text("from"),
        to: text("to"),
        broken: text("broken"),
        again: text("again"),
    };
    let workspace_path = text("workspacePath");
    let (from, to, broken, again) = (
        install.from.clone(),
        install.to.clone(),
        install.broken.clone(),
        install.again.clone(),
    );
    let (api, headers) = (&install.api, &install.headers);

    // -- The installation as the administrator left it -----------------------
    eventually("the Gateway and the chat node", 120, async || {
        let health = api
            .try_send("GET", "/api/health", headers, None)
            .await
            .ok()?;
        (health.status == 200 && health.body["nodes"] == 1).then_some(())
    })
    .await;
    install.assert_running(&from, &from).await;
    let status = install.status().expect("the updater answers on its socket");
    assert!(status.active.is_none(), "{:?}", status.active);
    let available = api.send("GET", "/api/updates/plan", headers, None).await;
    assert_eq!(available.body["available"], true, "{}", available.body);
    pass(&format!(
        "{from} installed: the Gateway, the chat node and the updater answer"
    ));

    // Before the update: a workspace with a conversation, and a pot with its
    // direct thread.
    let workspace = api
        .send(
            "POST",
            "/api/workspaces",
            headers,
            Some(json!({ "nodeId": NODE_ID, "mode": "directory",
                "path": workspace_path, "displayName": "Work" })),
        )
        .await;
    assert_eq!(workspace.status, 201, "{}", workspace.body);
    let workspace_id = workspace.body["workspace"]["id"]
        .as_str()
        .unwrap_or_else(|| panic!("no workspace id in {}", workspace.body))
        .to_owned();
    let started = FirstSend::new(api, headers)
        .workspace(workspace_id.clone())
        .operation("native-update-reply")
        .start_idle()
        .await;
    let created = api.send("POST", "/api/pots", headers, Some(pot())).await;
    assert_eq!(created.status, 201, "{}", created.body);
    let pot_id = created.body["pot"]["id"]
        .as_str()
        .or_else(|| created.body["id"].as_str())
        .unwrap_or_else(|| panic!("no pot id in {}", created.body))
        .to_owned();
    let thread = api
        .send("GET", &format!("/api/pots/{pot_id}/thread"), headers, None)
        .await;
    assert_eq!(thread.status, 200, "{}", thread.body);
    let thread_id = thread.body["thread"]["id"].as_str().unwrap().to_owned();

    // A reply in progress: its first words are out, the rest held.
    let gate = Gate::new();
    install.llm.push([Reply::Held(
        gate.clone(),
        Box::new(Reply::Text("The slow answer, in full.".to_owned())),
    )]);
    let acquired = api
        .send(
            "POST",
            &format!("{}/control/acquire", started.base),
            headers,
            Some(json!({ "clientId": "browser" })),
        )
        .await;
    assert_eq!(acquired.status, 200, "{}", acquired.body);
    let generation = acquired.body["lease"]["generation"].clone();
    let environment = api
        .send(
            "GET",
            &format!("{}/environment", started.base),
            headers,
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
            headers,
            Some(prompt("command-reply", REPLY)),
        )
        .await;
    assert!(sent.status < 300, "{}", sent.body);
    eventually("the reply's model request", 30, async || {
        (install.asked(REPLY) == 1).then_some(())
    })
    .await;

    // -- 1. The update, with the reply in progress ----------------------------
    let (id, digest) = install.prepare(&to).await;
    install.consent(&id, &digest);
    install.wait_fence(true, 90).await;
    let draining = install.status().and_then(|status| status.active).unwrap();
    assert_eq!(state_of(&draining), "draining", "{}", draining.note);

    // While the fence is up: a message to the pot queues a wake, a schedule
    // falls due, and a new prompt is refused.
    let posted = api
        .send(
            "POST",
            &format!("/api/threads/{thread_id}/messages"),
            headers,
            Some(json!({ "body": WAKE })),
        )
        .await;
    assert_eq!(posted.status, 201, "{}", posted.body);
    let schedule = api
        .send(
            "POST",
            "/api/schedules",
            headers,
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
            headers,
            Some(prompt("command-refused", "This waits for the update.")),
        )
        .await;
    assert_eq!(refused.status, 409, "{}", refused.body);
    tokio::time::sleep(Duration::from_secs(6)).await;
    assert_eq!(install.asked(WAKE), 0, "the wake waits behind the fence");
    assert_eq!(install.asked(SCHEDULED), 0, "the schedule waits too");
    let waiting = install.status().and_then(|status| status.active).unwrap();
    assert_eq!(
        state_of(&waiting),
        "draining",
        "not drained while the reply runs"
    );
    assert!(
        install
            .ctl(&["exe", "gateway"])
            .contains(&format!("/releases/{from}/")),
        "the old Gateway still runs while it drains"
    );
    pass("the reply holds the drain; the wake and the schedule wait behind the fence");

    // The reply finishes; the Gateway reports drained, and the updater backs
    // up, swaps, restarts both services and commits.
    gate.open();
    let done = install.finished(&id, 300).await;
    assert_eq!(state_of(&done), "done", "{}", done.note);
    install.assert_running(&to, &to).await;
    install.wait_fence(false, 60).await;
    pass(&format!(
        "plan {id}: {from} to {to} done, new Gateway and chat node running, fence lifted"
    ));

    // Each piece of work, once.
    eventually("the wake's model request", 90, async || {
        (install.asked(WAKE) >= 1).then_some(())
    })
    .await;
    let runs = eventually("the scheduled run to complete", 90, async || {
        let seen = api
            .send(
                "GET",
                &format!("/api/schedules/{schedule_id}"),
                headers,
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
    install.assert_each_once();
    assert_eq!(runs.len(), 1, "one scheduled run: {runs:?}");
    let seeded = Seeded {
        session: started.base.clone(),
        pot_id,
        thread_id,
        workspace_id,
        schedule_id,
    };
    install.assert_data(&seeded).await;
    pass("the reply in progress, the queued wake and the due schedule each completed once");

    // The updater moves to the new release by itself (same-user mode) or after
    // the administrator's restart (system mode); the ctl script does either.
    install.ctl(&["update-updater", &to]);
    eventually("the updater to run the new release", 120, async || {
        let exe = install.ctl(&["exe", "updater"]);
        (exe.contains(&format!("/releases/{to}/bin/")) && install.status().is_some()).then_some(())
    })
    .await;
    pass(&format!("the updater runs release {to} and answers"));

    // -- 2. A release whose Gateway corrupts its database and fails -----------
    let (id, digest) = install.prepare(&broken).await;
    install.consent(&id, &digest);
    install.wait_fence(true, 90).await;
    let ended = install.finished(&id, 300).await;
    assert_eq!(state_of(&ended), "rolled_back", "{}", ended.note);
    install.assert_running(&to, &to).await;
    install.wait_fence(false, 60).await;
    assert_eq!(
        install.ctl(&["broken-gateway-ran"]),
        "yes",
        "the broken Gateway of {broken} never ran, so nothing was rolled back from"
    );
    install.assert_data(&seeded).await;
    install.assert_each_once();
    pass(&format!(
        "pre-commit rollback: {broken} did not start, {to} and the state from before are back"
    ));

    // -- 3. The updater killed while the new release settles ------------------
    let (id, digest) = install.prepare(&again).await;
    install.consent(&id, &digest);
    eventually("the plan to be restarting", 120, async || {
        let active = install.status()?.active?;
        (state_of(&active) == "restarting").then_some(())
    })
    .await;
    install.ctl(&["kill-updater"]);
    let ended = install.finished(&id, 180).await;
    assert_eq!(state_of(&ended), "rolled_back", "{}", ended.note);
    install.assert_running(&to, &to).await;
    install.wait_fence(false, 60).await;
    install.assert_data(&seeded).await;
    install.assert_each_once();
    pass(&format!(
        "killed updater: the next one rolled plan {id} back to {to} and kept the data"
    ));

    // -- 4. The updater killed after the commit -------------------------------
    // The commit is written and the updater cannot finish (its record of the
    // previous release cannot be written); then it is killed.
    install.ctl(&["fault-previous", "on"]);
    let (id, digest) = install.prepare(&again).await;
    install.consent(&id, &digest);
    eventually("the plan to be committed", 180, async || {
        let active = install.status()?.active?;
        (state_of(&active) == "committed").then_some(())
    })
    .await;
    install.ctl(&["kill-updater"]);
    install.ctl(&["fault-previous", "off"]);
    // The fence is still up: the new Gateway runs, but does no work until
    // the plan is done. A message written now is new state after the commit.
    install.assert_running("", &again).await;
    let late = eventually("a message written after the commit", 60, async || {
        let posted = api
            .try_send(
                "POST",
                &format!("/api/threads/{}/messages", seeded.thread_id),
                headers,
                Some(json!({ "body": LATE })),
            )
            .await
            .ok()?;
        (posted.status == 201).then_some(posted)
    })
    .await;
    assert_eq!(late.status, 201);
    let ended = install.finished(&id, 180).await;
    assert_eq!(state_of(&ended), "done", "{}", ended.note);
    install.assert_running("", &again).await;
    install.wait_fence(false, 60).await;
    install.assert_data(&seeded).await;
    eventually("the late message's model request", 90, async || {
        (install.asked(LATE) >= 1).then_some(())
    })
    .await;
    tokio::time::sleep(Duration::from_secs(5)).await;
    assert_eq!(install.asked(LATE), 1, "the late message ran once");
    install.assert_each_once();
    let messages = api
        .send(
            "GET",
            &format!("/api/threads/{}/messages", seeded.thread_id),
            headers,
            None,
        )
        .await;
    assert!(
        messages.body.to_string().contains(LATE),
        "the message written after the commit was discarded"
    );
    pass(&format!(
        "killed after the commit: the next updater finished plan {id}, keeping what was written since"
    ));
}
