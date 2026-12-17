//! Update participants on node hosts (plans/updates.md step 6a, P48, P66;
//! docs/architecture/contracts.md section 20), with the real executables:
//! the Gateway and a node from `PIRC_CONFORMANCE_BIN_DIR`, the coordinator
//! (`pirc-updater native serve`) of a Gateway host and the participant
//! (`pirc-updater native participate`) of a node host, two updater state
//! directories and two install roots on this machine.
//!
//! No service manager is involved: each host has a `systemctl` of its own
//! on its `PATH` that records what the updater asks and answers `show`; this
//! test is the service manager, and restarts the real Gateway or node when
//! the request comes. GitHub is the stand-in of `FakeGithub`. The releases
//! are two versions of the same build, so what the plan moves is the
//! `current` link of each install root and the state; what the test checks
//! is the order, the plan IDs, the journals and the outcome on both hosts.
//! Not recorded in snapshots.

use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use pirc_conformance::update_scenario::eventually;
use pirc_conformance::{
    Cluster, FakeGithub, GatewayOptions, NODE_ID, bin_dir, browser_headers, github_time,
    write_executable,
};
use pirc_update_plan::socket::{
    Choice, ConsentRequest, Op, Overrun, PlanView, Request, Response, Status,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

const FROM: &str = "0.11.0";
const TO: &str = "0.11.1";
const PLATFORM: &str = "linux-x86_64";
const GATEWAY_UNIT: &str = "pirc-gateway.service";
const NODE_UNIT: &str = "pirc-node.service";

/// The service manager of a host: it records the requests and answers
/// `show` with an active service whose process changes with each start.
const SYSTEMCTL: &str = r#"#!/bin/sh
dir=$(dirname "$0")/services
mkdir -p "$dir"
if [ "$1" = --user ]; then shift; fi
verb=$1
unit=$2
count() { cat "$dir/$unit.count" 2>/dev/null || echo 100; }
case "$verb" in
  restart|start)
    echo $(( $(count) + 1 )) > "$dir/$unit.count"
    echo "$verb" >> "$dir/$unit.requests" ;;
  stop) echo stop >> "$dir/$unit.requests" ;;
  show) echo ActiveState=active; echo MainPID=$(count) ;;
esac
"#;

/// An updater process of a host.
struct Daemon {
    child: Child,
    log: PathBuf,
}

impl Daemon {
    fn log(&self) -> String {
        fs::read_to_string(&self.log).unwrap_or_default()
    }

    fn kill(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl Drop for Daemon {
    fn drop(&mut self) {
        self.kill();
        if std::thread::panicking() {
            eprintln!("---- {} ----\n{}", self.log.display(), self.log());
        }
    }
}

/// One host: an install root with its releases, an updater state directory
/// and the service manager's directory.
struct Host {
    dir: PathBuf,
    root: PathBuf,
    state: PathBuf,
    /// Requests of the unit already acted on.
    seen: std::collections::HashMap<&'static str, usize>,
}

impl Host {
    fn new(dir: PathBuf) -> Self {
        let root = dir.join("pirc");
        for version in [FROM] {
            let bin = root.join("releases").join(version).join("bin");
            fs::create_dir_all(&bin).unwrap();
            for name in ["pirc-gateway", "pirc-node", "pirc-updater"] {
                fs::write(bin.join(name), format!("{version}\n")).unwrap();
            }
        }
        std::os::unix::fs::symlink(format!("releases/{FROM}"), root.join("current")).unwrap();
        std::os::unix::fs::symlink(format!("releases/{FROM}"), root.join("updater")).unwrap();
        fs::create_dir_all(dir.join("bin")).unwrap();
        write_executable(&dir.join("bin/systemctl"), SYSTEMCTL);
        fs::create_dir_all(dir.join("home")).unwrap();
        Self {
            state: dir.join("updater-state"),
            dir,
            root,
            seen: Default::default(),
        }
    }

    fn register(&self, services: &[(&str, &str, &Path)]) {
        fs::create_dir_all(&self.state).unwrap();
        fs::write(
            self.state.join("native.json"),
            json!({
                "format": 1, "mode": "user", "root": self.root, "platform": PLATFORM,
                "manager": { "kind": "systemd-user" },
                "services": services.iter().map(|(role, name, state)| json!(
                    { "role": role, "name": name, "state": state })).collect::<Vec<_>>(),
            })
            .to_string(),
        )
        .unwrap();
    }

    fn current(&self) -> String {
        fs::read_link(self.root.join("current"))
            .unwrap()
            .display()
            .to_string()
    }

    /// New requests of `unit` since the last call.
    fn requests(&mut self, unit: &'static str) -> Vec<String> {
        let text = fs::read_to_string(
            self.dir
                .join("bin/services")
                .join(format!("{unit}.requests")),
        )
        .unwrap_or_default();
        let lines: Vec<String> = text.lines().map(str::to_owned).collect();
        let seen = self.seen.entry(unit).or_default();
        let fresh = lines[(*seen).min(lines.len())..].to_vec();
        *seen = lines.len();
        fresh
    }

    /// The journal files of this host's updater: plan ID and last state.
    fn journal(&self) -> Vec<(String, String)> {
        Self::journal_at(&self.state)
    }

    fn journal_at(state: &Path) -> Vec<(String, String)> {
        let mut plans = Vec::new();
        let Ok(listing) = fs::read_dir(state.join("journal")) else {
            return plans;
        };
        for file in listing.flatten() {
            let path = file.path();
            let Some(id) = path
                .file_name()
                .and_then(|name| name.to_str())
                .and_then(|name| name.strip_suffix(".jsonl"))
            else {
                continue;
            };
            let text = fs::read_to_string(&path).unwrap_or_default();
            let state = text
                .lines()
                .rev()
                .filter_map(|line| serde_json::from_str::<Value>(line).ok())
                .find_map(|record| record["state"].as_str().map(str::to_owned))
                .unwrap_or_default();
            plans.push((id.to_owned(), state));
        }
        plans
    }

    fn spawn(&self, args: &[&str], env: &[(&str, String)], log: &str) -> Daemon {
        let bin = bin_dir().expect("the executables under test");
        let program = bin.join("pirc-updater");
        assert!(
            program.exists(),
            "{} is missing: build it (cargo build -p pirc-updater)",
            program.display()
        );
        let log = self.dir.join(log);
        let file = fs::File::create(&log).unwrap();
        let path = format!(
            "{}:{}",
            self.dir.join("bin").display(),
            std::env::var("PATH").unwrap_or_default()
        );
        let child = Command::new(program)
            .args(args)
            .env_clear()
            .env("PATH", path)
            .env("HOME", self.dir.join("home"))
            .env("PIRC_UPDATER_STATE_DIR", &self.state)
            .envs(env.iter().map(|(name, value)| (*name, value)))
            .stdin(Stdio::null())
            .stdout(file.try_clone().unwrap())
            .stderr(file)
            .spawn()
            .expect("the updater starts");
        Daemon { child, log }
    }
}

/// The release 0.11.1 as GitHub would serve it: the archive and the file.
fn publish(github: &FakeGithub, dir: &Path) {
    let name = format!("pirc-v{TO}-{PLATFORM}");
    let stage = dir.join("stage");
    let bin = stage.join(&name).join("bin");
    fs::create_dir_all(&bin).unwrap();
    for executable in ["pirc-gateway", "pirc-node", "pirc-updater"] {
        fs::write(bin.join(executable), format!("{TO}\n")).unwrap();
    }
    let archive = dir.join(format!("{name}.tar.gz"));
    let made = Command::new("tar")
        .env("COPYFILE_DISABLE", "1")
        .arg("-czf")
        .arg(&archive)
        .arg("-C")
        .arg(&stage)
        .arg(&name)
        .status()
        .unwrap();
    assert!(made.success());
    let data = fs::read(&archive).unwrap();
    let digest: String = Sha256::digest(&data)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect();
    let file = json!({
        "format": 1, "version": TO, "tag": format!("v{TO}"),
        "commit": "0123456789abcdef0123456789abcdef01234567",
        "url": format!("https://github.com/mozufu/pirc/releases/tag/v{TO}"),
        "apiVersion": 2, "nodeProtocol": pirc_protocol::NODE_PROTOCOL_VERSION,
        "schema": { "gateway": { "target": 1135, "from": [1135] },
                    "node": { "target": 2104, "from": [2104] } },
        "rewrites": [], "chromiumMinimum": "131.0.6778.0",
        "assets": [{ "name": format!("{name}.tar.gz"), "platform": PLATFORM,
                     "sha256": digest, "size": data.len() }],
        "images": [],
    });
    let published = github_time(3 * 86_400);
    let entry = |version: &str| {
        json!({ "version": version, "tag": format!("v{version}"), "publishedAt": published,
            "status": "supported", "prerelease": false, "summary": { "en": version } })
    };
    github.index(&json!({ "format": 1, "updatedAt": github_time(60),
        "releases": [entry(FROM), entry(TO)], "advisories": [] }));
    github.publish(TO, &published, true, false, &file);
    github.answer(
        &format!("/mozufu/pirc/releases/download/v{TO}/{name}.tar.gz"),
        200,
        data,
    );
}

/// The state a chat node leaves: a node started once, alone, and stopped.
async fn chat_node_state(into: &Path) {
    let lone = pirc_conformance::LoneNode::start_with(
        9,
        pirc_conformance::NodeOptions {
            chat_node: true,
            ..Default::default()
        },
    )
    .expect("the executables under test");
    let state = lone.dir.path().canonicalize().unwrap().join("node-state");
    eventually("the chat node's database", 30, async || {
        state.join("gateway.sqlite").exists().then_some(())
    })
    .await;
    tokio::time::sleep(Duration::from_secs(1)).await;
    // Stopped (and its database written out) before it is copied.
    let mut lone = lone;
    lone.stop();
    let copied = Command::new("cp")
        .arg("-R")
        .arg(&state)
        .arg(into)
        .status()
        .unwrap();
    assert!(copied.success());
}

/// The two hosts, the Gateway and its node, and the updaters.
struct World {
    _tmp: tempfile::TempDir,
    github: FakeGithub,
    cluster: Cluster,
    gateway_host: Host,
    node_host: Host,
    socket: PathBuf,
    coordinator: Option<Daemon>,
    participant: Option<Daemon>,
    limits: String,
}

impl World {
    async fn start(limits: &str) -> Option<Self> {
        bin_dir()?;
        let tmp = tempfile::Builder::new()
            .prefix("pp-")
            .tempdir_in("/tmp")
            .unwrap();
        let tmp_dir = tmp.path().canonicalize().unwrap();
        let github = FakeGithub::start().await.expect("the GitHub stand-in");
        publish(&github, &tmp_dir);
        let socket = tmp_dir.join("u.sock");
        let cluster = Cluster::start_with(GatewayOptions {
            env: vec![
                ("PIRC_UPDATER_SOCKET", socket.display().to_string()),
                ("PIRC_UPDATES_GITHUB_BASE", github.url().to_owned()),
            ],
            ..Default::default()
        })
        .await?;
        let run = cluster.dir.path().canonicalize().unwrap();
        let gateway_host = Host::new(tmp_dir.join("gateway-host"));
        // The Gateway host also runs a chat node, as an install does; the
        // backup copies its state with the Gateway's.
        let chat_state = tmp_dir.join("chat-state");
        chat_node_state(&chat_state).await;
        gateway_host.register(&[
            ("gateway", GATEWAY_UNIT, &run.join("gateway-state")),
            ("chat", "pirc-chat.service", &chat_state),
        ]);
        let node_host = Host::new(tmp_dir.join("node-host"));
        node_host.register(&[("node", NODE_UNIT, &run.join("node-state"))]);
        Some(Self {
            _tmp: tmp,
            github,
            cluster,
            gateway_host,
            node_host,
            socket,
            coordinator: None,
            participant: None,
            limits: limits.to_owned(),
        })
    }

    fn env(&self) -> Vec<(&'static str, String)> {
        vec![
            ("PIRC_UPDATES_GITHUB_BASE", self.github.url().to_owned()),
            ("PIRC_UPDATER_PARTICIPANT_SECONDS", self.limits.clone()),
            // idle, active, reply, health (milliseconds)
            (
                "PIRC_UPDATER_PARTICIPANT_POLL_MILLIS",
                "300,150,5000,60000".to_owned(),
            ),
        ]
    }

    async fn start_coordinator(&mut self) {
        let socket = self.socket.display().to_string();
        self.coordinator = Some(self.gateway_host.spawn(
            &["native", "serve", "--socket", &socket, "--settle", "1"],
            &self.env(),
            "coordinator.log",
        ));
        let socket = self.socket.clone();
        eventually("the coordinator's socket", 30, async || {
            Self::ask_at(&socket, Op::Status {}).map(|_| ())
        })
        .await;
    }

    fn start_participant(&mut self) {
        self.participant = Some(self.node_host.spawn(
            &["native", "participate", "--settle", "1"],
            &self.env(),
            "participant.log",
        ));
    }

    fn kill_participant(&mut self) {
        if let Some(mut participant) = self.participant.take() {
            participant.kill();
            // Keep the log for the assertions of the next one.
            let log = participant.log();
            let _ = fs::write(self.node_host.dir.join("participant-before.log"), log);
        }
    }

    fn ask_at(socket: &Path, op: Op) -> Option<Response> {
        let mut stream = UnixStream::connect(socket).ok()?;
        stream
            .set_read_timeout(Some(Duration::from_secs(10)))
            .ok()?;
        let mut line = serde_json::to_string(&Request::new(op)).unwrap();
        line.push('\n');
        stream.write_all(line.as_bytes()).ok()?;
        let mut answer = String::new();
        BufReader::new(stream).read_line(&mut answer).ok()?;
        serde_json::from_str(&answer).ok()
    }

    fn status(&self) -> Option<Status> {
        Self::ask_at(&self.socket, Op::Status {})?.status
    }

    /// What the service managers were asked: the real Gateway and node are
    /// stopped, started and restarted as the updaters ask.
    async fn pump(&mut self) {
        for request in self.gateway_host.requests(GATEWAY_UNIT) {
            match request.as_str() {
                "restart" => self.cluster.restart_gateway(false).await,
                "stop" => self.cluster.stop_gateway(false),
                "start" => self.cluster.start_gateway().await,
                other => panic!("the Gateway's service was asked to {other}"),
            }
        }
        for request in self.node_host.requests(NODE_UNIT) {
            match request.as_str() {
                "restart" => self.cluster.restart_node(false).await,
                "stop" => self.cluster.stop_node(false).await,
                "start" => self.cluster.resume_node().await,
                other => panic!("the node's service was asked to {other}"),
            }
        }
    }

    /// Waits for `probe`, acting on the service managers meanwhile.
    async fn until<T>(
        &mut self,
        what: &str,
        seconds: u64,
        mut probe: impl FnMut(&mut Self) -> Option<T>,
    ) -> T {
        let until = Instant::now() + Duration::from_secs(seconds);
        loop {
            self.pump().await;
            if let Some(value) = probe(self) {
                return value;
            }
            if Instant::now() > until {
                if let Some(coordinator) = &self.coordinator {
                    eprintln!("coordinator:\n{}", coordinator.log());
                }
                if let Some(participant) = &self.participant {
                    eprintln!("participant:\n{}", participant.log());
                }
                panic!("timed out waiting for {what}");
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }

    /// The node as `GET /api/updates` lists it.
    async fn listed(&self) -> Value {
        let updates = self
            .cluster
            .api()
            .send("GET", "/api/updates", &browser_headers(), None)
            .await;
        assert_eq!(updates.status, 200, "{}", updates.body);
        updates.body["nodes"]
            .as_array()
            .unwrap()
            .iter()
            .find(|node| node["id"] == NODE_ID)
            .cloned()
            .expect("the node is listed")
    }

    /// Prepares a plan to `TO` through the Gateway and consents to it as the
    /// Gateway does once the owner's grant is spent. The plan's ID.
    async fn update(&mut self) -> String {
        let prepared = self
            .cluster
            .api()
            .send(
                "POST",
                "/api/updates/plan",
                &browser_headers(),
                Some(json!({ "version": TO })),
            )
            .await;
        assert_eq!(prepared.status, 202, "{}", prepared.body);
        let view = self
            .until("the plan to be ready", 60, |world| {
                let status = world.status()?;
                if status.active.is_none()
                    && let Some(last) = &status.last
                    && matches!(state_of(last).as_str(), "aborted" | "expired")
                {
                    panic!("the plan ended: {}", last.note);
                }
                let active = status.active?;
                match state_of(&active).as_str() {
                    "ready" => Some(active),
                    "aborted" | "expired" => panic!("the plan ended: {}", active.note),
                    _ => None,
                }
            })
            .await;
        let id = view.plan["id"].as_str().unwrap().to_owned();
        let answer = Self::ask_at(
            &self.socket,
            Op::Consent(ConsentRequest {
                plan: id.clone(),
                digest: view.digest,
                choice: Choice::Now,
                deadline: None,
                overrun: Overrun::Cancel,
            }),
        )
        .expect("the coordinator answers the consent");
        assert!(answer.error.is_none(), "{:?}", answer.error);
        id
    }

    /// The plan `id` has ended: its last view.
    async fn ended(&mut self, id: &str, seconds: u64) -> PlanView {
        let id = id.to_owned();
        self.until("the plan to end", seconds, move |world| {
            let status = world.status()?;
            if status.active.is_some() {
                return None;
            }
            status
                .last
                .filter(|last| last.plan["id"].as_str() == Some(id.as_str()))
        })
        .await
    }
}

fn state_of(view: &PlanView) -> String {
    serde_json::to_value(view.state)
        .unwrap()
        .as_str()
        .unwrap()
        .to_owned()
}

/// Seconds since 1970 of an RFC 3339 time in UTC (`2026-12-16T10:00:00Z`).
fn unix_of(text: &str) -> i64 {
    let number = |range: std::ops::Range<usize>| text[range].parse::<i64>().unwrap();
    let (year, month, day) = (number(0..4), number(5..7), number(8..10));
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let yoe = year - era * 400;
    let doy = (153 * (month + if month > 2 { -3 } else { 9 }) + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    days * 86_400 + number(11..13) * 3600 + number(14..16) * 60 + number(17..19)
}

/// Makes every record of the coordinator's journal `days` days older: the
/// update was approved and committed that long ago. The plan itself, and its digest,
/// stay as they are.
fn age_journal(state: &Path, days: i64) {
    for file in fs::read_dir(state.join("journal")).unwrap().flatten() {
        let text = fs::read_to_string(file.path()).unwrap();
        let mut aged = String::new();
        for line in text.lines() {
            let mut record: Value = serde_json::from_str(line).unwrap();
            let older = |at: &Value| {
                at.as_str()
                    .map(|at| json!(update_time(unix_of(at) - days * 86_400)))
            };
            if let Some(at) = older(&record["at"]) {
                record["at"] = at;
            }
            // When the updater accepted the owner's consent.
            if let Some(at) = older(&record["consent"]["at"]) {
                record["consent"]["at"] = at;
            }
            aged.push_str(&record.to_string());
            aged.push('\n');
        }
        fs::write(file.path(), aged).unwrap();
    }
}

fn update_time(seconds: i64) -> String {
    // `iso` is in milliseconds and has no zone: the journal's times end in Z.
    format!(
        "{}Z",
        pirc_conformance::update_scenario::iso(seconds * 1000)
    )
}

/// The coordinator and the participant of a plan that ran with both.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_plan_across_a_gateway_host_and_a_node_host_updates_both_in_one_plan() {
    let Some(mut world) = World::start("60,120,120,120,120").await else {
        return;
    };
    world.start_coordinator().await;
    // Before its participant runs, the node is updated by hand. Checked
    // before the participant starts: its first hello can arrive at once.
    let listed = world.listed().await;
    assert_eq!(listed["manualUpdate"], true, "{listed}");
    world.start_participant();
    // The participant's hello is relayed and answered: the Gateway knows
    // that this node's updater is there.
    for _ in 0..100 {
        let node = world.listed().await;
        if node["participant"] == true {
            assert_eq!(node["manualUpdate"], false, "{node}");
            break;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    assert_eq!(world.listed().await["participant"], true);

    let id = world.update().await;
    // The participant loses its process while the plan is under way: its
    // journal carries it on.
    let node_journal = world.node_host.state.clone();
    world
        .until("the node host to have prepared", 60, |_| {
            Host::journal_at(&node_journal)
                .iter()
                .any(|(plan, state)| *plan == id && state != "preparing")
                .then_some(())
        })
        .await;
    world.kill_participant();
    tokio::time::sleep(Duration::from_secs(1)).await;
    world.start_participant();

    let last = world.ended(&id, 180).await;
    assert_eq!(state_of(&last), "done", "{}", last.note);
    // Both hosts run the new release under the one plan.
    assert_eq!(world.gateway_host.current(), format!("releases/{TO}"));
    assert_eq!(world.node_host.current(), format!("releases/{TO}"));
    world
        .until("the node host to be done", 60, |world| {
            world
                .node_host
                .journal()
                .iter()
                .any(|(plan, state)| *plan == id && state == "done")
                .then_some(())
        })
        .await;
    assert!(
        world
            .gateway_host
            .journal()
            .iter()
            .any(|(plan, state)| *plan == id && state == "done")
    );
    // The node host backed up, swapped and restarted its node once.
    let log = world.participant.as_ref().unwrap().log();
    assert!(
        log.contains(&format!("plan {id}")),
        "the participant names the plan: {log}"
    );
    assert_eq!(world.listed().await["participant"], true);
    // The Gateway came back with its work: the node is registered.
    let health = world
        .cluster
        .api()
        .send("GET", "/api/health", &browser_headers(), None)
        .await;
    assert_eq!(health.body["nodes"], 1, "{}", health.body);
}

/// A participant lost after it swapped: the plan rolls back, and the node
/// host puts its release and state back under the same plan when it returns.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_participant_lost_after_swapping_rolls_back_under_the_same_plan() {
    let Some(mut world) = World::start("60,120,120,120,20").await else {
        return;
    };
    world.start_coordinator().await;
    world.start_participant();
    for _ in 0..100 {
        if world.listed().await["participant"] == true {
            break;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    let id = world.update().await;
    // Lost as soon as its node runs the new release.
    world
        .until("the node host to have swapped", 120, |world| {
            (world.node_host.current() == format!("releases/{TO}")
                && world
                    .node_host
                    .journal()
                    .iter()
                    .any(|(plan, state)| *plan == id && state == "restarting"))
            .then_some(())
        })
        .await;
    world.kill_participant();
    // The coordinator waits for it to be healthy, then rolls the plan back.
    let last = world.ended(&id, 180).await;
    assert_eq!(state_of(&last), "rolled_back", "{}", last.note);
    assert_eq!(world.gateway_host.current(), format!("releases/{FROM}"));
    // No mixed-version work: the node host is still on the new release until
    // its updater returns, and then it is put back, under the same plan.
    assert_eq!(world.node_host.current(), format!("releases/{TO}"));
    world.start_participant();
    world
        .until("the node host to be rolled back", 120, |world| {
            (world.node_host.current() == format!("releases/{FROM}")
                && world
                    .node_host
                    .journal()
                    .iter()
                    .any(|(plan, state)| *plan == id && state == "rolled_back"))
            .then_some(())
        })
        .await;
    assert_eq!(world.node_host.journal().len(), 1);
}

/// A plan that ran while the node host's updater was away: the node is
/// updated on reconnect, on the node host's own plan.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn an_offline_node_is_updated_when_its_participant_returns() {
    let Some(mut world) = World::start("60,120,120,120,120").await else {
        return;
    };
    world.start_coordinator().await;
    let id = world.update().await;
    let last = world.ended(&id, 180).await;
    assert_eq!(state_of(&last), "done", "{}", last.note);
    assert_eq!(world.gateway_host.current(), format!("releases/{TO}"));
    // The node's own updater was not there: nothing moved on its host.
    assert_eq!(world.node_host.current(), format!("releases/{FROM}"));
    assert_eq!(world.listed().await["manualUpdate"], true);

    world.start_participant();
    world
        .until("the node host to be caught up", 120, |world| {
            (world.node_host.current() == format!("releases/{TO}")
                && world
                    .node_host
                    .journal()
                    .iter()
                    .any(|(_, state)| state == "done"))
            .then_some(())
        })
        .await;
    let journal = world.node_host.journal();
    assert_eq!(journal.len(), 1, "{journal:?}");
    assert_ne!(journal[0].0, id, "the node host's own plan");
    assert_eq!(world.listed().await["manualUpdate"], false);
}

/// The same, after more than 14 days since the commit: the catch-up has lapsed, and the
/// node is not updated until a new plan is approved.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_node_away_for_more_than_fourteen_days_is_refused_without_a_new_approval() {
    let Some(mut world) = World::start("60,120,120,120,120").await else {
        return;
    };
    world.start_coordinator().await;
    let id = world.update().await;
    let last = world.ended(&id, 180).await;
    assert_eq!(state_of(&last), "done", "{}", last.note);
    // The coordinator is restarted over a journal in which the update was
    // committed fifteen days ago.
    world.coordinator.take().unwrap().kill();
    age_journal(&world.gateway_host.state, 15);
    world.start_coordinator().await;

    world.start_participant();
    world
        .until("the participant to say that it lapsed", 60, |world| {
            world
                .participant
                .as_ref()
                .unwrap()
                .log()
                .contains("committed more than 14 days ago")
                .then_some(())
        })
        .await;
    // Nothing was changed on the node host, and the Gateway knows it is
    // there (it was answered).
    tokio::time::sleep(Duration::from_secs(2)).await;
    assert_eq!(world.node_host.current(), format!("releases/{FROM}"));
    assert!(world.node_host.journal().is_empty());
    assert_eq!(world.listed().await["participant"], true);
}
