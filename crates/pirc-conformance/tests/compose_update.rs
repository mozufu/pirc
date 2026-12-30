//! An update through the Gateway between two different builds on a Docker
//! Compose install, with the real updater (plans/updates.md step 6, the
//! Compose half of the done-when). The scenario of `update_drain.rs` (a reply
//! in progress, a pot wake queued and a schedule due while the Gateway drains,
//! each done once after the update), against the install
//! `deploy/docker/compose-test.sh` runs, which also builds the two releases and
//! starts these tests one at a time.
//!
//! The Gateway's model provider is the fake model of this crate, listening on
//! the host where the Gateway's container reaches it. The owner's consent is
//! sent to the updater by a script the shell gives (the Gateway's own route
//! needs a paired device and a browser, which the Gateway's tests cover). A
//! second script kills the host: every container of the stack, then Docker.
//!
//! After each update or rollback the four images of `pirc-images.env` are
//! checked: a plan that commits leaves the release's Gateway, Node and Web
//! images, one that rolls back the ones from before, and neither changes the
//! updater's. (That the services run them is the script's check.)
//!
//! The tests are ignored without that stack; the script runs them with
//! `--ignored`, one at a time:
//!
//! - `compose_update_between_two_builds`: the plan commits; the new Gateway
//!   and chat node run; the work is done once; and after a kill of the host
//!   following the commit, what was written since is still there.
//! - `compose_update_with_a_failing_migration`: the new build's migration
//!   fails on a database that holds one marker row; the plan rolls back to the
//!   first build with its state restored, and the work is done once there.
//! - `compose_update_with_the_host_killed_after_the_swap`: the host dies while
//!   the new Gateway settles, after the drain, the backup, the swap and the
//!   migration; the updater that comes back with Docker finishes the same plan
//!   by rolling it back.

use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use pirc_conformance::update_scenario::{
    REPLY, SCHEDULED, SLOW_ANSWER, WAKE, asked, draining, eventually, iso, now_ms, pot,
};
use pirc_conformance::{Api, FakeLlm, FirstSend, Gate, Reply};
use serde_json::{Value, json};

const USER: &str = "test-user";
const HOST: &str = "pirc.test";
const ORIGIN: &str = "https://pirc.test";
/// The chat node's ID in compose.yaml.
const NODE: &str = "chat";
/// A workspace with this name makes the next build's migration fail
/// (`deploy/docker/next-build.py`).
const POISON: &str = "MIGRATION-FAILS";
/// Plan states in which the services are being replaced: no work may run.
const CHANGING: [&str; 5] = [
    "backing_up",
    "swapping",
    "restarting",
    "all_healthy",
    "rolling_back",
];

/// The image variables of `pirc-images.env`; an update changes all but the
/// last, the updater's own.
const IMAGE_VARS: [&str; 4] = [
    "PIRC_GATEWAY_IMAGE",
    "PIRC_NODE_IMAGE",
    "PIRC_WEB_IMAGE",
    "PIRC_UPDATER_IMAGE",
];

/// The install under test, as `compose-test.sh` describes it.
struct Stack {
    api: Api,
    headers: Vec<(&'static str, String)>,
    llm: FakeLlm,
    /// `<script> <plan> <digest>`: sends the owner's consent to the updater.
    consent: PathBuf,
    /// `<script>`: kills the containers and restarts Docker, and returns once
    /// the daemon answers again. Only where the host may be restarted.
    kill: Option<PathBuf>,
    /// The version to update to (a release of the test's index).
    target: String,
    /// The Gateway's version before the update, and the new build's.
    versions: (String, String),
    /// `pirc-images.env`, which the updater rewrites.
    images_file: PathBuf,
    /// The Gateway, Node and Web images of the release updated to.
    target_images: [String; 3],
}

fn env(name: &str) -> String {
    std::env::var(name)
        .unwrap_or_else(|_| panic!("{name} is not set: run deploy/docker/compose-test.sh"))
}

impl Stack {
    async fn open() -> Self {
        let secret = std::fs::read_to_string(env("PIRC_STACK_SECRET_FILE")).unwrap();
        let llm = FakeLlm::start_on_addr(&env("PIRC_STACK_LLM_ADDR"))
            .await
            .expect("the fake model's address");
        let versions = env("PIRC_STACK_VERSIONS");
        let (from, to) = versions.split_once(',').expect("PIRC_STACK_VERSIONS");
        let target_images: Vec<String> = env("PIRC_STACK_TARGET_IMAGES")
            .split_whitespace()
            .map(str::to_owned)
            .collect();
        Self {
            api: Api::new(env("PIRC_STACK_URL")),
            headers: vec![
                ("host", HOST.to_owned()),
                ("origin", ORIGIN.to_owned()),
                ("x-pirc-user", USER.to_owned()),
                ("x-pirc-client", "web/2".to_owned()),
                ("x-pirc-proxy-secret", secret.trim().to_owned()),
            ],
            llm,
            consent: env("PIRC_STACK_CONSENT").into(),
            kill: std::env::var_os("PIRC_STACK_KILL")
                .filter(|script| !script.is_empty())
                .map(PathBuf::from),
            target: env("PIRC_STACK_TARGET"),
            versions: (from.to_owned(), to.to_owned()),
            images_file: env("PIRC_STACK_IMAGES_FILE").into(),
            target_images: target_images.try_into().expect("PIRC_STACK_TARGET_IMAGES"),
        }
    }

    /// The images `pirc-images.env` names, in the order of [`IMAGE_VARS`].
    fn images(&self) -> [String; 4] {
        let text = std::fs::read_to_string(&self.images_file).unwrap();
        IMAGE_VARS.map(|name| {
            text.lines()
                .find_map(|line| line.strip_prefix(name)?.strip_prefix('='))
                .unwrap_or_else(|| panic!("no {name} in pirc-images.env: {text}"))
                .to_owned()
        })
    }

    /// A request that may fail while the Gateway is being replaced.
    async fn try_get(&self, path: &str) -> Option<(u16, Value)> {
        let seen = self
            .api
            .try_send("GET", path, &self.headers, None)
            .await
            .ok()?;
        Some((seen.status, seen.body))
    }

    async fn send(&self, method: &str, path: &str, body: Option<Value>) -> (u16, Value) {
        let seen = self.api.send(method, path, &self.headers, body).await;
        (seen.status, seen.body)
    }

    /// The Gateway's version and schema, and the chat node's version, once
    /// the node is linked.
    async fn build(&self) -> (String, i64, String) {
        eventually("the chat node to be linked", 120, async || {
            let (code, seen) = self.try_get("/api/updates").await?;
            let node = seen["nodes"]
                .as_array()
                .and_then(|nodes| nodes.iter().find(|node| node["id"] == NODE))?;
            (code == 200).then(|| {
                (
                    seen["gateway"]["version"].as_str().unwrap().to_owned(),
                    seen["gateway"]["schema"].as_i64().unwrap(),
                    node["version"].as_str().unwrap_or_default().to_owned(),
                )
            })
        })
        .await
    }

    /// Runs a script of the shell and fails if it does.
    fn run(script: &Path, args: &[&str]) -> String {
        let out = Command::new(script)
            .args(args)
            .output()
            .expect("the script runs");
        let text = format!(
            "{}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
        assert!(out.status.success(), "{} failed: {text}", script.display());
        text
    }

    async fn workspace(&self, name: &str, path: &str) -> String {
        let (code, created) = self
            .send(
                "POST",
                "/api/workspaces",
                Some(json!({ "nodeId": NODE, "mode": "directory", "path": path,
                    "displayName": name })),
            )
            .await;
        assert_eq!(code, 201, "{created}");
        created["workspace"]["id"]
            .as_str()
            .unwrap_or_else(|| panic!("no workspace id in {created}"))
            .to_owned()
    }

    async fn workspace_names(&self) -> Vec<String> {
        let (code, listed) = self.send("GET", "/api/workspaces", None).await;
        assert_eq!(code, 200, "{listed}");
        listed["workspaces"]
            .as_array()
            .unwrap_or_else(|| panic!("no workspaces in {listed}"))
            .iter()
            .filter_map(|workspace| workspace["displayName"].as_str().map(str::to_owned))
            .collect()
    }
}

/// How the update is expected to end.
#[derive(Clone, Copy, PartialEq)]
enum Outcome {
    Done,
    RolledBack,
}

/// What the scenario does on top of the update.
#[derive(Clone, Copy, Default)]
struct Options {
    /// A workspace that makes the new build's migration fail.
    poison: bool,
    /// Kill the host when the plan reaches this state.
    kill_at: Option<&'static str>,
    /// Kill the host once the update is done, after one more write.
    kill_after_commit: bool,
}

/// The plan as `GET /api/updates/plan` shows it: (active state, last state and
/// ID, fence up).
fn plan_of(seen: &Value) -> (Option<String>, Option<(String, String)>, bool) {
    let state = |plan: &Value| plan["state"].as_str().map(str::to_owned);
    let active = state(&seen["active"]);
    let last = state(&seen["last"]).zip(seen["last"]["plan"]["id"].as_str().map(str::to_owned));
    (active, last, seen["draining"] == true)
}

/// The poison workspace of a scenario. The scenarios after it run on the same
/// install, and a build's migration fails while it is there, so it is removed
/// however the scenario ends.
struct Poison {
    url: String,
    headers: Vec<(&'static str, String)>,
    id: Option<String>,
}

impl Drop for Poison {
    fn drop(&mut self) {
        let Some(id) = self.id.take() else {
            return;
        };
        let url = self.url.clone();
        let headers = std::mem::take(&mut self.headers);
        // Its own runtime on its own thread: `drop` cannot await, also while
        // the test is failing.
        let removal = std::thread::spawn(move || {
            let runtime = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .expect("a runtime");
            runtime.block_on(async {
                let api = Api::new(url);
                let path = format!("/api/workspaces/{id}");
                // The Gateway may be in the middle of being replaced.
                let deadline = Instant::now() + Duration::from_secs(180);
                loop {
                    let answer = api.try_send("DELETE", &path, &headers, None).await;
                    if matches!(&answer, Ok(seen) if [204, 404].contains(&seen.status)) {
                        break;
                    }
                    if Instant::now() > deadline {
                        println!("the poison workspace {id} could not be removed");
                        break;
                    }
                    tokio::time::sleep(Duration::from_secs(2)).await;
                }
            });
        });
        if removal.join().is_err() {
            println!("removing the poison workspace failed");
        }
    }
}

async fn scenario(name: &str, outcome: Outcome, options: Options) {
    let stack = Stack::open().await;
    if options.kill_at.is_some() && stack.kill.is_none() {
        println!("{name}: skipped, this host may not be restarted (PIRC_STACK_KILL)");
        return;
    }
    let before = stack.build().await;
    assert_eq!(
        before.0, stack.versions.0,
        "the install runs the first build"
    );
    let images_before = stack.images();
    let [gateway, node, web] = stack.target_images.clone();
    let images_after = match outcome {
        Outcome::Done => [gateway, node, web, images_before[3].clone()],
        Outcome::RolledBack => images_before.clone(),
    };
    assert!(
        stack
            .target_images
            .iter()
            .zip(&images_before)
            .all(|(target, now)| target != now),
        "the release has images of its own for all three: {images_before:?}"
    );

    // Before the update: a workspace with a conversation, and a pot with its
    // direct thread (as `update_drain.rs`). The poison workspace is another.
    // The chat node's home is /home/work in this install (compose-test.sh): a
    // workspace may not sit in the node's state directory.
    let base = format!("/home/work/work-{name}");
    let work_name = format!("Work {name}");
    let workspace_id = stack.workspace(&work_name, &base).await;
    let mut poison = Poison {
        url: env("PIRC_STACK_URL"),
        headers: stack.headers.clone(),
        id: None,
    };
    if options.poison {
        poison.id = Some(stack.workspace(POISON, &format!("{base}-poison")).await);
    }
    let started = FirstSend::new(&stack.api, &stack.headers)
        .workspace(workspace_id.clone())
        .operation(format!("compose-update-{name}"))
        .start_idle()
        .await;
    let (code, created) = stack.send("POST", "/api/pots", Some(pot())).await;
    assert_eq!(code, 201, "{created}");
    let pot_id = created["pot"]["id"]
        .as_str()
        .or_else(|| created["id"].as_str())
        .unwrap_or_else(|| panic!("no pot id in {created}"))
        .to_owned();
    let (code, thread) = stack
        .send("GET", &format!("/api/pots/{pot_id}/thread"), None)
        .await;
    assert_eq!(code, 200, "{thread}");
    let thread_id = thread["thread"]["id"].as_str().unwrap().to_owned();

    // A reply in progress: its first words are out, the rest held.
    let gate = Gate::new();
    stack.llm.push([Reply::Held(
        gate.clone(),
        Box::new(Reply::Text(SLOW_ANSWER.to_owned())),
    )]);
    let (code, acquired) = stack
        .send(
            "POST",
            &format!("{}/control/acquire", started.base),
            Some(json!({ "clientId": "browser" })),
        )
        .await;
    assert_eq!(code, 200, "{acquired}");
    let generation = acquired["lease"]["generation"].clone();
    let (_, environment) = stack
        .send("GET", &format!("{}/environment", started.base), None)
        .await;
    let prompt = |id: &str, message: &str| {
        json!({
            "commandId": id,
            "clientId": "browser",
            "generation": generation,
            "expectedBinding": environment["binding"],
            "payload": { "type": "prompt", "message": message },
        })
    };
    let (code, sent) = stack
        .send(
            "POST",
            &format!("{}/commands", started.base),
            Some(prompt(&format!("command-reply-{name}"), REPLY)),
        )
        .await;
    assert!(code < 300, "{sent}");
    eventually("the reply's model request", 60, async || {
        (asked(&stack.llm, REPLY) == 1).then_some(())
    })
    .await;

    // The owner approves a plan the updater prepared: ready, then consent.
    let (code, prepared) = stack
        .send(
            "POST",
            "/api/updates/plan",
            Some(json!({ "version": stack.target })),
        )
        .await;
    assert_eq!(code, 202, "{prepared}");
    let ready = eventually("the plan to be ready", 180, async || {
        let (_, seen) = stack.try_get("/api/updates/plan").await?;
        match seen["active"]["state"].as_str() {
            Some("ready") => Some(seen["active"].clone()),
            Some("aborted") => panic!("the plan was aborted: {seen}"),
            _ => None,
        }
    })
    .await;
    let plan_id = ready["plan"]["id"].as_str().unwrap().to_owned();
    let digest = ready["digest"].as_str().unwrap().to_owned();
    let consented = Stack::run(&stack.consent, &[&plan_id, &digest]);
    assert!(
        consented.contains("\"state\":\"consented\""),
        "the updater did not take the consent: {consented}"
    );

    // The updater drains the Gateway behind its fence.
    eventually("the drain fence", 90, async || {
        draining(&stack.api, &stack.headers).await.then_some(())
    })
    .await;

    // While the fence is up: a message to the pot queues a wake, a schedule
    // falls due, and a new prompt is refused.
    let (code, posted) = stack
        .send(
            "POST",
            &format!("/api/threads/{thread_id}/messages"),
            Some(json!({ "body": WAKE })),
        )
        .await;
    assert_eq!(code, 201, "{posted}");
    let (code, schedule) = stack
        .send(
            "POST",
            "/api/schedules",
            Some(
                json!({ "workspaceId": workspace_id, "title": "During the update",
                         "prompt": SCHEDULED, "at": iso(now_ms() + 2_000), "timezone": "UTC" }),
            ),
        )
        .await;
    assert_eq!(code, 201, "{schedule}");
    let schedule_id = schedule["schedule"]["id"]
        .as_str()
        .or_else(|| schedule["id"].as_str())
        .unwrap_or_else(|| panic!("no schedule id in {schedule}"))
        .to_owned();
    let (code, refused) = stack
        .send(
            "POST",
            &format!("{}/commands", started.base),
            Some(prompt(
                &format!("command-refused-{name}"),
                "This waits for the update.",
            )),
        )
        .await;
    assert_eq!(code, 409, "{refused}");
    tokio::time::sleep(Duration::from_secs(6)).await;
    assert_eq!(
        asked(&stack.llm, WAKE),
        0,
        "the wake waits behind the fence"
    );
    assert_eq!(asked(&stack.llm, SCHEDULED), 0, "the schedule waits too");
    let (_, seen) = stack.send("GET", "/api/updates/plan", None).await;
    assert_eq!(
        plan_of(&seen).0.as_deref(),
        Some("draining"),
        "not drained while the reply runs: {seen}"
    );

    // The reply finishes; the Gateway reports drained, and the updater backs
    // up, swaps, restarts and commits. Until the plan commits, whatever runs
    // does no work.
    gate.open();
    let started_at = Instant::now();
    let mut killed = false;
    let mut trail: Vec<String> = Vec::new();
    let ended = loop {
        assert!(
            started_at.elapsed() < Duration::from_secs(900),
            "the update did not end; states seen: {trail:?}"
        );
        tokio::time::sleep(Duration::from_millis(300)).await;
        let Some((200, seen)) = stack.try_get("/api/updates/plan").await else {
            continue;
        };
        let (active, last, fenced) = plan_of(&seen);
        if let Some(state) = &active
            && trail.last() != Some(state)
        {
            println!("{name}: plan {plan_id} is {state}");
            trail.push(state.clone());
        }
        if let Some(state) = active.as_deref() {
            if CHANGING.contains(&state) {
                assert_eq!(asked(&stack.llm, WAKE), 0, "no wake while {state}");
                assert_eq!(asked(&stack.llm, SCHEDULED), 0, "no schedule while {state}");
            }
            if options.kill_at == Some(state) && !killed {
                killed = true;
                println!("{name}: the host dies while the plan is {state}");
                let output = Stack::run(stack.kill.as_deref().expect("the kill script"), &[]);
                println!("the host was killed: {}", output.trim());
            }
        } else if let Some((state, id)) = last
            && id == plan_id
            && !fenced
        {
            break state;
        }
    };
    assert_eq!(
        ended,
        match outcome {
            Outcome::Done => "done",
            Outcome::RolledBack => "rolled_back",
        },
        "the plan ended {ended}; states seen: {trail:?}"
    );
    assert!(
        options.kill_at.is_none() || killed,
        "the plan never reached {:?}: {trail:?}",
        options.kill_at
    );
    assert_eq!(stack.images(), images_after, "pirc-images.env");

    // Each piece of work, once.
    eventually("the wake's model request", 150, async || {
        (asked(&stack.llm, WAKE) >= 1).then_some(())
    })
    .await;
    let runs = eventually("the scheduled run to complete", 150, async || {
        let (_, seen) = stack
            .try_get(&format!("/api/schedules/{schedule_id}"))
            .await?;
        let runs = seen["runs"].as_array().cloned().unwrap_or_default();
        runs.iter()
            .any(|run| run["status"] == "completed")
            .then_some(runs)
    })
    .await;
    // Late duplicates would show by now.
    tokio::time::sleep(Duration::from_secs(5)).await;
    assert_eq!(asked(&stack.llm, REPLY), 1, "the reply ran once");
    assert_eq!(asked(&stack.llm, WAKE), 1, "the wake ran once");
    assert_eq!(asked(&stack.llm, SCHEDULED), 1, "the schedule fired once");
    assert_eq!(runs.len(), 1, "one scheduled run: {runs:?}");
    let (code, snapshot) = stack
        .send("GET", &format!("{}/snapshot", started.base), None)
        .await;
    // Which request got which reply, when the history does not hold it.
    let asked_for: Vec<String> = stack
        .llm
        .requests()
        .iter()
        .map(|request| {
            let last = request["messages"].as_array().and_then(|all| all.last());
            let text = last.map(Value::to_string).unwrap_or_default();
            text.chars().take(160).collect()
        })
        .collect();
    assert_eq!(
        snapshot.to_string().matches(SLOW_ANSWER).count(),
        1,
        "the reply is in the history once; {code} {snapshot}; the model was asked {asked_for:#?}"
    );

    // The builds that run now.
    let after = stack.build().await;
    match outcome {
        Outcome::Done => {
            assert_eq!(after.0, stack.versions.1, "the Gateway runs the new build");
            assert_eq!(
                after.2, stack.versions.1,
                "the chat node runs the new build"
            );
            assert!(
                after.1 > before.1,
                "the schema moved on: {before:?} {after:?}"
            );
        }
        Outcome::RolledBack => {
            assert_eq!(
                after.0, stack.versions.0,
                "the Gateway runs the first build again"
            );
            assert_eq!(after.2, stack.versions.0, "the chat node too");
            assert_eq!(after.1, before.1, "the schema is the first build's again");
            let names = stack.workspace_names().await;
            assert!(
                names.contains(&work_name)
                    && (!options.poison || names.iter().any(|name| name == POISON)),
                "the state from before the update is back: {names:?}"
            );
            // The poison is part of the state that came back, and goes.
            if let Some(id) = &poison.id {
                let (code, body) = stack
                    .send("DELETE", &format!("/api/workspaces/{id}"), None)
                    .await;
                assert_eq!(code, 204, "the poison workspace is removed: {body}");
                assert!(
                    !stack
                        .workspace_names()
                        .await
                        .iter()
                        .any(|name| name == POISON),
                    "the poison workspace is gone"
                );
                poison.id = None;
            }
        }
    }

    if let Some(kill) = stack.kill.as_deref().filter(|_| options.kill_after_commit) {
        // A write after the commit; the host dies; the updater that comes back
        // with Docker leaves the committed install and its new write alone.
        stack
            .workspace("After the commit", &format!("{base}-after"))
            .await;
        let output = Stack::run(kill, &[]);
        println!("the host was killed: {}", output.trim());
        eventually(
            "the Gateway and the chat node after the kill",
            240,
            async || {
                let (code, health) = stack.try_get("/api/health").await?;
                (code == 200 && health["nodes"] == 1).then_some(())
            },
        )
        .await;
        // The updater had its time to reconcile (its settle time is 10 s a
        // service, and it does nothing for a plan that is done).
        tokio::time::sleep(Duration::from_secs(30)).await;
        let again = stack.build().await;
        assert_eq!(again.0, stack.versions.1, "still the new build");
        assert_eq!(again.1, after.1, "the schema was not restored");
        assert_eq!(stack.images(), images_after, "the images were not put back");
        assert!(
            stack
                .workspace_names()
                .await
                .iter()
                .any(|name| name == "After the commit"),
            "what was written after the commit survived the kill"
        );
        let (_, seen) = stack.send("GET", "/api/updates/plan", None).await;
        let (active, last, fenced) = plan_of(&seen);
        assert_eq!(active, None, "{seen}");
        assert_eq!(last, Some(("done".to_owned(), plan_id)));
        assert!(!fenced, "the fence stays down");
    }
}

#[ignore = "needs the install of deploy/docker/compose-test.sh"]
#[tokio::test(flavor = "multi_thread")]
async fn compose_update_between_two_builds() {
    scenario(
        "update",
        Outcome::Done,
        Options {
            kill_after_commit: true,
            ..Options::default()
        },
    )
    .await;
}

#[ignore = "needs the install of deploy/docker/compose-test.sh"]
#[tokio::test(flavor = "multi_thread")]
async fn compose_update_with_a_failing_migration() {
    scenario(
        "migration",
        Outcome::RolledBack,
        Options {
            poison: true,
            ..Options::default()
        },
    )
    .await;
}

#[ignore = "needs the install of deploy/docker/compose-test.sh"]
#[tokio::test(flavor = "multi_thread")]
async fn compose_update_with_the_host_killed_after_the_swap() {
    scenario(
        "killed",
        Outcome::RolledBack,
        Options {
            kill_at: Some("restarting"),
            ..Options::default()
        },
    )
    .await;
}
