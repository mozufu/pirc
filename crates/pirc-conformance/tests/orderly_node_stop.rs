//! What an orderly stop of the Node (`SIGTERM`) leaves of a run in progress.
//!
//! docs/deploy/node.md: "`SIGTERM`: closes the link, gives agents
//! `PIRC_SHUTDOWN_GRACE_MS` to exit, then exits. Runs in progress become
//! `interrupted` on the next start." An orderly stop also must not lose more
//! than a stop by the user does: the agent has the same abort and more time.
//!
//! Real Gateway, Node and agent; only the model is a fixture.
use std::time::{Duration, Instant};

use pirc_conformance::{Api, Cluster, FirstSend, Gate, GatewayOptions, Reply, browser_headers};
use serde_json::{Value, json};

const CLIENT: &str = "browser";
const OPEN: [&str; 4] = ["queued", "running", "waiting_input", "stopping"];
const PATIENCE: Duration = Duration::from_secs(60);
const SHOWN: &str = "Half of it, and";

struct Fixture {
    cluster: Cluster,
    api: Api,
    base: String,
    sent: usize,
}

#[derive(Debug)]
#[allow(dead_code)] // Printed with a failure.
struct Seen {
    status: String,
    reason: Value,
    /// Every assistant message of the conversation, as text.
    replies: String,
    /// The results of its tool calls, as text.
    results: String,
}

impl Fixture {
    async fn start() -> Option<Self> {
        let _ = rustls::crypto::ring::default_provider().install_default();
        let cluster = Cluster::start_with(GatewayOptions {
            // The product's default; the harness shortens it.
            node_env: vec![("PIRC_SHUTDOWN_GRACE_MS", "5000".into())],
            ..Default::default()
        })
        .await?;
        let api = cluster.api();
        let base = FirstSend::browser(&api).start_idle().await.base;
        Some(Self {
            cluster,
            api,
            base,
            sent: 0,
        })
    }

    async fn ok(&self, method: &str, path: &str, body: Option<Value>) -> Value {
        let answer = self.api.send(method, path, &browser_headers(), body).await;
        assert!(
            (200..300).contains(&answer.status),
            "{method} {path}: {} {}",
            answer.status,
            answer.body
        );
        answer.body
    }

    async fn command(&mut self, payload: Value) -> Value {
        let base = self.base.clone();
        let control = json!({ "clientId": CLIENT, "force": true });
        let lease = self
            .ok("POST", &format!("{base}/control/acquire"), Some(control))
            .await;
        let environment = self.ok("GET", &format!("{base}/environment"), None).await;
        self.sent += 1;
        let body = json!({ "commandId": format!("command-{}", self.sent), "clientId": CLIENT,
            "generation": lease["lease"]["generation"], "payload": payload,
            "expectedBinding": environment["binding"] });
        self.ok("POST", &format!("{base}/commands"), Some(body))
            .await
    }

    async fn snapshot(&self) -> Value {
        self.ok("GET", &format!("{}/snapshot", self.base), None)
            .await
    }

    /// Ask, and wait until a client sees the first words of the reply.
    async fn replying(&mut self) {
        self.cluster.llm.push([Reply::Held(
            Gate::new(),
            Box::new(Reply::Text("Half of it, and the other half.".into())),
        )]);
        self.command(json!({ "type": "prompt", "message": "Do the work" }))
            .await;
        let deadline = Instant::now() + PATIENCE;
        while !self.snapshot().await["partialMessage"]
            .to_string()
            .contains(SHOWN)
        {
            assert!(Instant::now() < deadline, "the reply never started");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// Ask, and wait until the agent's shell command is running.
    async fn working(&mut self) {
        self.cluster.llm.push([
            Reply::Tool {
                id: "work".into(),
                name: "bash".into(),
                args: json!({ "command": "echo begun; touch started; until [ -e go ]; do sleep 0.02; done" }),
            },
            Reply::Text("All of the work is done.".into()),
        ]);
        self.command(json!({ "type": "prompt", "message": "Do the work" }))
            .await;
        let started = self.cluster.dir.path().join("workspace/started");
        let deadline = Instant::now() + PATIENCE;
        while !started.exists() {
            assert!(Instant::now() < deadline, "the shell command never started");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// The latest run and the conversation once the run has ended.
    async fn seen(&self, what: &str) -> Seen {
        let deadline = Instant::now() + PATIENCE;
        let path = format!("{}/snapshot", self.base);
        let snapshot = loop {
            let answer = self.api.send("GET", &path, &browser_headers(), None).await;
            let status = answer.body["run"]["status"].as_str().unwrap_or_default();
            if answer.status == 200 && !status.is_empty() && !OPEN.contains(&status) {
                break answer.body;
            }
            assert!(
                Instant::now() < deadline,
                "the run never ended: {} {}",
                answer.status,
                answer.body["run"]
            );
            tokio::time::sleep(Duration::from_millis(50)).await;
        };
        let texts = |role: &str| {
            let history = snapshot["history"].as_array().into_iter().flatten();
            history
                .filter(|entry| entry["role"] == role)
                .map(|entry| entry["content"].to_string())
                .collect::<Vec<_>>()
                .join("\n")
        };
        let seen = Seen {
            status: snapshot["run"]["status"].as_str().unwrap().into(),
            reason: snapshot["run"]["failureReason"].clone(),
            replies: texts("assistant"),
            results: texts("toolResult"),
        };
        eprintln!("{what}: {seen:?}");
        seen
    }
}

macro_rules! fixture {
    () => {
        match Fixture::start().await {
            Some(fixture) => fixture,
            None => return,
        }
    };
}

// ---- controls ----------------------------------------------------------------

/// The same words, then a stop by the user: they stay in the conversation.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn control_words_shown_before_a_user_stop_are_kept() {
    let mut f = fixture!();
    f.replying().await;
    f.command(json!({ "type": "stop" })).await;
    let seen = f.seen("user stop in a reply").await;
    assert!(seen.replies.contains(SHOWN), "{seen:?}");
    // Still there after the same orderly stop, once nothing is running.
    f.cluster.restart_node(false).await;
    let after = f.seen("then an orderly stop at rest").await;
    assert_eq!(after.replies, seen.replies);
    assert_eq!(after.status, seen.status);
}

/// The same work, and a Node that is killed: `interrupted` at its next start.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn control_a_run_whose_node_was_killed_is_interrupted() {
    let mut f = fixture!();
    f.working().await;
    f.cluster.restart_node(true).await;
    let seen = f.seen("kill in a tool").await;
    assert_eq!(seen.status, "interrupted", "{seen:?}");
}

// ---- an orderly stop -----------------------------------------------------------

/// The same work, and an orderly stop of the Node.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_tool_run_ended_by_an_orderly_stop_is_interrupted() {
    let mut f = fixture!();
    f.working().await;
    f.cluster.restart_node(false).await;
    let seen = f.seen("orderly stop in a tool").await;
    assert_eq!(seen.status, "interrupted", "{seen:?}");
}

/// The same words, and an orderly stop of the Node.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_reply_ended_by_an_orderly_stop_is_interrupted() {
    let mut f = fixture!();
    f.replying().await;
    f.cluster.restart_node(false).await;
    let seen = f.seen("orderly stop in a reply").await;
    assert_eq!(seen.status, "interrupted", "{seen:?}");
}

/// The agent is told to abort and has time to write: what a user stop keeps, an
/// orderly stop keeps.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn words_shown_before_an_orderly_stop_are_kept() {
    let mut f = fixture!();
    f.replying().await;
    f.cluster.restart_node(false).await;
    let seen = f.seen("orderly stop in a reply, words").await;
    assert!(seen.replies.contains(SHOWN), "{seen:?}");
}

/// A waiting message neither runs behind the stop nor turns the cut run into a
/// successful one.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_run_with_a_queued_message_ended_by_an_orderly_stop_is_interrupted() {
    for queue in ["steer", "follow_up"] {
        let mut f = fixture!();
        f.working().await;
        f.command(json!({ "type": queue, "message": "And then this" }))
            .await;
        f.cluster.restart_node(false).await;
        let seen = f.seen(queue).await;
        assert_eq!(seen.status, "interrupted", "{seen:?}");
        assert!(
            !seen.replies.contains("All of the work is done"),
            "{seen:?}"
        );
    }
}
