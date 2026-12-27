//! Shared by the question tests: a real Gateway, Node and agent on a scripted
//! local model whose requests are counted, so a run that goes on twice shows as
//! one model request too many.

#![allow(dead_code, unused_imports)]

#[path = "../node_sessions_support/mod.rs"]
pub mod node_sessions_support;

use std::time::{Duration, Instant};

pub use node_sessions_support::{HeldLlm, Session, Step, held_cluster};
use pirc_conformance::{Cluster, GatewayOptions, Response, WebSocket, browser_headers};
use serde_json::{Value, json};

/// How long something that must happen may take on a busy machine.
pub const PATIENCE: Duration = Duration::from_secs(60);

/// A line for the run's log. The test harness hides what a passing test prints
/// with `println!`; this shows it for passing tests too.
pub fn note(line: &str) {
    use std::io::Write as _;
    let _ = writeln!(std::io::stderr().lock(), "{line}");
}

pub struct World {
    pub llm: HeldLlm,
    pub cluster: Cluster,
    _models: tempfile::TempDir,
}

pub async fn world_with(options: GatewayOptions) -> Option<World> {
    // With the workspace's features unified, reqwest needs a TLS provider to be
    // installed even for plain HTTP.
    let _ = rustls::crypto::ring::default_provider().install_default();
    let llm = HeldLlm::start().await;
    let models = tempfile::tempdir().unwrap();
    // Without the built binaries nothing would be tested: fail, do not pass.
    let cluster = held_cluster(&llm, models.path(), options)
        .await
        .expect("fixture: PIRC_CONFORMANCE_BIN_DIR names the built binaries");
    Some(World {
        llm,
        cluster,
        _models: models,
    })
}

pub async fn world(node_env: Vec<(&'static str, String)>) -> Option<World> {
    world_with(GatewayOptions {
        node_env,
        ..Default::default()
    })
    .await
}

/// The node's question lifetime (`PIRC_INTERACTION_TTL_MS`, one hour by default).
pub fn ttl(ms: u64) -> Vec<(&'static str, String)> {
    vec![("PIRC_INTERACTION_TTL_MS", ms.to_string())]
}

/// Poll `probe` until it yields a value; `None` once `within` has passed.
pub async fn within<T>(limit: Duration, mut probe: impl AsyncFnMut() -> Option<T>) -> Option<T> {
    let until = Instant::now() + limit;
    loop {
        if let Some(value) = probe().await {
            return Some(value);
        }
        if Instant::now() >= until {
            return None;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

pub async fn eventually<T>(what: &str, probe: impl AsyncFnMut() -> Option<T>) -> T {
    within(PATIENCE, probe)
        .await
        .unwrap_or_else(|| panic!("fixture: timed out waiting for {what}"))
}

/// A script that asks the user one typed question.
pub fn ask(id: &str, question: &str) -> Step {
    Step::ptc(
        id,
        "ask_user_question",
        json!({ "questions": [{ "question": question }] }),
    )
}

/// The ids of the questions the snapshot lists as open, oldest first.
pub fn open_questions(snapshot: &Value) -> Vec<String> {
    snapshot["interactions"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|item| item["status"] == "pending")
        .filter_map(|item| item["id"].as_str().map(str::to_owned))
        .collect()
}

/// How the snapshot says the question `id` stands.
pub fn status_of(snapshot: &Value, id: &str) -> String {
    snapshot["interactions"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|item| item["id"] == id)
        .and_then(|item| item["status"].as_str())
        .unwrap_or("(not listed)")
        .to_owned()
}

pub fn run_status(snapshot: &Value) -> String {
    snapshot["run"]["status"]
        .as_str()
        .unwrap_or("(none)")
        .to_owned()
}

pub fn over(snapshot: &Value) -> bool {
    ["succeeded", "failed", "cancelled", "interrupted"].contains(&run_status(snapshot).as_str())
}

pub async fn one_open_question(s: &Session) -> String {
    eventually("an open question", async || {
        open_questions(&s.snapshot().await.body).first().cloned()
    })
    .await
}

/// A new session under control whose model asks `question` and then says "Done."
/// Returns it with the open question's id.
pub async fn asked(w: &World, question: &str) -> (Session, String) {
    let api = w.cluster.api();
    let (mut s, _) = Session::create(&api).await;
    assert_eq!(s.acquire().await.status, 200);
    w.llm.push([ask("q1", question), Step::text("Done.")]);
    let sent = s
        .command(json!({ "type": "prompt", "message": "ask me" }))
        .await;
    assert_eq!(sent.status, 202, "{}", sent.body);
    let id = one_open_question(&s).await;
    (s, id)
}

pub async fn answer(s: &Session, client: &str, id: &str, value: &str) -> Response {
    s.post_answer(
        id,
        json!({ "clientId": client, "answer": { "value": value } }),
    )
    .await
}

pub async fn settled(s: &Session) -> Value {
    eventually("the run to end", async || {
        let snapshot = s.snapshot().await.body;
        over(&snapshot).then_some(snapshot)
    })
    .await
}

/// `GET path` as the browser.
pub async fn get(w: &World, path: &str) -> Response {
    w.cluster
        .api()
        .send("GET", path, &browser_headers(), None)
        .await
}

pub async fn send(w: &World, method: &str, path: &str, body: Value) -> Response {
    w.cluster
        .api()
        .send(method, path, &browser_headers(), Some(body))
        .await
}

/// Every frame a socket brings within `limit`.
pub async fn frames_for(socket: &mut WebSocket, limit: Duration) -> Vec<Value> {
    let until = Instant::now() + limit;
    let mut frames = Vec::new();
    loop {
        // The pong shows that the socket works, so silence means no event.
        frames.extend(socket.ping().await);
        if Instant::now() >= until {
            return frames;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
}

/// A pot that only answers, on the fake model (as in `update_drain.rs`), in a
/// world whose Node hosts pots. Returns the pot's id and its direct thread's.
pub async fn pot_world(
    mut node_env: Vec<(&'static str, String)>,
) -> Option<(World, String, String)> {
    node_env.push(("PIRC_MODES", "pot,directory".into()));
    let w = world_with(GatewayOptions {
        chat_node: true,
        node_env,
        ..Default::default()
    })
    .await?;
    let created = send(
        &w,
        "POST",
        "/api/pots",
        json!({
            "profile": { "name": "Tester", "avatarColor": 2, "personality": "Calm and exact." },
            "work": { "intro": "Tests things", "description": "Answers about the nightly tests.",
                      "responsibilities": [{ "title": "Nightly tests" }] },
            "permissions": { "reach": "answer", "observe": [],
                "dm": { "send": "all", "receive": "all" },
                "maxConcurrentWorks": 1, "budgetMoneyMonthMicros": null, "budgetTokensDay": 500_000 },
            "models": { "main": { "provider": "fake", "model": "fake-model" }, "thinking": "low" },
            "confirmCombination": true,
        }),
    )
    .await;
    assert_eq!(created.status, 201, "{}", created.body);
    let pot = created.body["pot"]["id"].as_str().unwrap().to_owned();
    let thread = get(&w, &format!("/api/pots/{pot}/thread")).await;
    let thread = thread.body["thread"]["id"].as_str().unwrap().to_owned();
    Some((w, pot, thread))
}

/// The session a pot works in, once it has one.
pub async fn pot_session(w: &World, pot: &str) -> Session {
    let session = eventually("the pot's session", async || {
        get(w, &format!("/api/pots/{pot}")).await.body["pot"]["sessionId"]
            .as_str()
            .map(str::to_owned)
    })
    .await;
    Session::existing(&w.cluster.api(), &session)
}
