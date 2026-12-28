//! Repository memory goes on learning after the user edits a message it has
//! already processed, beside conversations that never started, and past an
//! exchange the model cannot answer. Real gateway, node and agent processes; a
//! stand-in model.
mod node_sessions_support;

use node_sessions_support::{HeldLlm, Session, Step, held_cluster};
use pirc_conformance::{Cluster, FirstSend, GatewayOptions};
use serde_json::{Value, json};
use std::time::{Duration, Instant};

/// Every model reply here: an extraction reads it as "nothing to record" and a
/// conversation as any other text, so the order of the requests does not matter.
const REPLY: &str = r#"{"retire":[],"items":[]}"#;

fn text(message: &Value) -> String {
    match &message["content"] {
        Value::String(text) => text.clone(),
        Value::Array(blocks) => blocks
            .iter()
            .filter_map(|block| block["text"].as_str())
            .collect(),
        _ => String::new(),
    }
}
/// The entry id of `question` once it is the last message and was answered.
fn answered(snapshot: &Value, question: &str) -> Option<String> {
    let history = snapshot["history"].as_array()?;
    let [.., user, reply] = history.as_slice() else {
        return None;
    };
    (text(user) == question && text(reply) == REPLY && snapshot["run"]["status"] == "succeeded")
        .then(|| user["entryId"].as_str().map(str::to_owned))?
}
/// Frames of the repository's ledger.
fn ledger(cluster: &Cluster) -> Vec<Value> {
    let dir = cluster.dir.path().join("node-state/workspace-memory");
    std::fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|e| e == "jsonl"))
        .flat_map(|p| {
            let raw = std::fs::read_to_string(p).unwrap_or_default();
            raw.lines()
                .filter_map(|l| serde_json::from_str(l).ok())
                .collect::<Vec<Value>>()
        })
        .collect()
}
fn processed(cluster: &Cluster) -> usize {
    let frames = ledger(cluster);
    frames.iter().filter(|c| !c["receipt"].is_null()).count()
}
/// Tries at learning that brought nothing usable, as the Node counted them.
fn failures(cluster: &Cluster) -> u64 {
    std::fs::read_dir(cluster.dir.path().join("node-state/workspace-memory"))
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().ends_with(".learning.json"))
        .filter_map(|e| serde_json::from_slice::<Value>(&std::fs::read(e.path()).ok()?).ok())
        .filter_map(|file| {
            let counts = file["failures"].as_object()?.values();
            Some(counts.filter_map(Value::as_u64).sum::<u64>())
        })
        .sum()
}
/// Processed interactions once there are `expected` of them, or after ten seconds.
async fn learned(cluster: &Cluster, expected: usize) -> usize {
    let deadline = Instant::now() + Duration::from_secs(10);
    while processed(cluster) < expected && Instant::now() < deadline {
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    processed(cluster)
}
fn find<'a>(value: &'a Value, key: &str) -> Option<&'a Value> {
    match value {
        Value::Object(map) => map
            .get(key)
            .or_else(|| map.values().find_map(|v| find(v, key))),
        Value::Array(list) => list.iter().find_map(|v| find(v, key)),
        _ => None,
    }
}
/// Send a command to an idle session; it may still be finishing its last turn.
async fn accepted(session: &mut Session, payload: Value) {
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        let sent = session.command(payload.clone()).await;
        if sent.body["command"]["status"] == "accepted" {
            return;
        }
        assert!(Instant::now() < deadline, "{payload}: {}", sent.body);
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
}

struct Setup {
    llm: HeldLlm,
    cluster: Cluster,
    first: Session,
    /// The entry id of the first session's processed message, "We use SQLite".
    entry: String,
    _models: tempfile::TempDir,
}
/// A repository whose memory was activated in its first session, which then had one
/// interaction processed.
async fn setup() -> Setup {
    let llm = HeldLlm::start().await;
    llm.push((0..60).map(|_| Step::text(REPLY)));
    let models = tempfile::tempdir().unwrap();
    let cluster = held_cluster(&llm, models.path(), GatewayOptions::default())
        .await
        .expect("needs PIRC_CONFORMANCE_BIN_DIR");
    let (mut first, _) = Session::start(&cluster.api(), "Hello").await;
    first.acquire().await;
    accepted(
        &mut first,
        json!({"type":"prompt","message":"/om:workspace cold --writers-stopped"}),
    )
    .await;
    let deadline = Instant::now() + Duration::from_secs(20);
    while ledger(&cluster).is_empty() {
        assert!(Instant::now() < deadline, "the cutover was not written");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    let question = "We use SQLite";
    // The node keeps the run of a slash command open and refuses a prompt meanwhile.
    // A steering message takes that run over and ends it.
    accepted(&mut first, json!({"type":"steer","message":question})).await;
    let snapshot = first
        .snapshot_until("first answer", |s| answered(s, question).is_some())
        .await;
    assert_eq!(learned(&cluster, 1).await, 1, "the first interaction");
    Setup {
        entry: answered(&snapshot.body, question).unwrap(),
        llm,
        cluster,
        first,
        _models: models,
    }
}
/// What the session's panel says about repository memory.
async fn panel(session: &Session) -> Value {
    let body = session.get("/panel/state").await.body;
    find(&body, "workspaceMemory").cloned().unwrap_or(body)
}

/// The user edits the processed message (`edit`) or sends another one; then a newer
/// session gets a message. Returns the processed interactions after each of the two steps
/// and the newer session's panel.
async fn after_a_change(edit: bool) -> (usize, usize, Value) {
    let mut s = setup().await;
    let next = "We use SQLite with WAL";
    let payload = if edit {
        json!({"type":"edit_message","entryId":s.entry,"message":next})
    } else {
        json!({"type":"prompt","message":next})
    };
    accepted(&mut s.first, payload).await;
    s.first
        .snapshot_until("second answer", |s| answered(s, next).is_some())
        .await;
    let after_change = learned(&s.cluster, 2).await;
    let started = FirstSend::browser(&s.cluster.api())
        .operation("second-session")
        .message("Tests run offline")
        .start()
        .await;
    let after_newer = learned(&s.cluster, after_change + 1).await;
    let second = Session::existing(&s.cluster.api(), &started.id);
    (after_change, after_newer, panel(&second).await)
}

/// A second session's first message is answered, or stopped before its agent starts; then
/// the first session gets another message. Returns how many further interactions were
/// processed, whether that message's prompt called repository memory unavailable, and the
/// first session's panel.
async fn beside_a_peer(stopped: bool) -> (usize, bool, Value) {
    let mut s = setup().await;
    let api = s.cluster.api();
    let peer = FirstSend::browser(&api)
        .operation("second-session")
        .message("Hello from a second session");
    if stopped {
        peer.start_idle().await;
    } else {
        peer.start().await;
    }
    let before = if stopped {
        processed(&s.cluster)
    } else {
        learned(&s.cluster, 2).await
    };
    let question = "Tests run offline";
    accepted(&mut s.first, json!({"type":"prompt","message":question})).await;
    s.first
        .snapshot_until("answer", |s| answered(s, question).is_some())
        .await;
    let further = learned(&s.cluster, before + 1).await - before;
    let told = s.llm.requests().iter().any(|r| {
        let r = r.to_string();
        r.contains(question) && r.contains("Repository memory unavailable")
    });
    (further, told, panel(&s.first).await)
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_newer_session_learns_after_a_further_message() {
    let (first, newer, panel) = after_a_change(false).await;
    println!("further message: processed {first}, then {newer}; panel {panel}");
    assert_eq!((first, newer), (2, 3), "{panel}");
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_newer_session_learns_after_an_edited_message() {
    let (first, newer, panel) = after_a_change(true).await;
    println!("edited message: processed {first}, then {newer}; panel {panel}");
    assert_eq!(
        (first, newer),
        (2, 3),
        "EDIT-STOPS-LEARNING in the real node: {panel}"
    );
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn memory_goes_on_beside_a_session_that_answered() {
    let (further, told, panel) = beside_a_peer(false).await;
    println!("peer answered: {further} further, called unavailable: {told}; panel {panel}");
    assert_eq!((further, told), (1, false), "{panel}");
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn memory_goes_on_beside_a_session_stopped_before_it_started() {
    let (further, told, panel) = beside_a_peer(true).await;
    println!("peer stopped: {further} further, called unavailable: {told}; panel {panel}");
    assert_eq!(
        (further, told),
        (1, false),
        "UNSTARTED-SESSION-STOPS-MEMORY in the real node: {panel}"
    );
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn an_exchange_without_a_usable_answer_is_skipped_after_three_tries() {
    let mut s = setup().await;
    // From here on the model never answers with JSON.
    s.llm.clear();
    let broken = "default reply";
    for (turn, question) in ["First", "Second", "Third"].into_iter().enumerate() {
        accepted(&mut s.first, json!({"type":"prompt","message":question})).await;
        s.first
            .snapshot_until("answer", |s| {
                s["run"]["status"] == "succeeded"
                    && s["history"].as_array().is_some_and(|history| {
                        matches!(history.as_slice(), [.., user, reply]
                            if text(user) == question && text(reply) == broken)
                    })
            })
            .await;
        // Each settled message tries the oldest exchange once; the third try
        // skips it. A message sent before a try is recorded would cut that
        // try short, and it would not count.
        if turn < 2 {
            let deadline = Instant::now() + Duration::from_secs(10);
            while failures(&s.cluster) <= turn as u64 && Instant::now() < deadline {
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
            assert_eq!(failures(&s.cluster), turn as u64 + 1);
        }
    }
    assert_eq!(learned(&s.cluster, 2).await, 2);
    let receipts: Vec<Value> = ledger(&s.cluster)
        .into_iter()
        .filter(|frame| !frame["receipt"].is_null())
        .collect();
    assert_eq!(receipts[1]["receipt"]["outcome"], "empty", "{receipts:?}");
}
