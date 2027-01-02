//! Replies (P76, `pots/replies.rs`): the phases of a round, what the stream
//! of a pot's session proves, the stop, and who may read them. A fake chat
//! node plays the pots' sessions.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use pirc_protocol::{HttpMethod, ModeId, NodeHttpRequest, NodeHttpResponse};
use serde_json::{Value, json};

use super::super::replies::{self, Reply};
use super::super::runtime;
use super::super::threads::{self, GroupInput, Target};
use super::input;
use crate::app::AppState;
use crate::db::Store;
use crate::events::GatewayEvent;
use crate::nodes::ConnectedNode;
use crate::test_support::{app_with_models, call};
use crate::util::now_ms;

/// How a fake session's round ended.
#[derive(Clone)]
enum End {
    /// The run finished with this text as its answer (empty: no output).
    Answer(String),
    /// The run failed without an answer.
    Failed(String),
    /// A stop aborted the run after this partial text.
    Aborted(String),
}

struct Taken {
    /// It joined a run and waits for the agent's next step.
    waits: bool,
    content: String,
    details: Value,
    end: Option<End>,
}

#[derive(Default)]
struct Session {
    taken: Vec<Taken>,
}

impl Session {
    fn running(&mut self) -> Option<&mut Taken> {
        self.taken
            .iter_mut()
            .rfind(|taken| !taken.waits && taken.end.is_none())
    }
}

struct Fake {
    requests: Mutex<Vec<NodeHttpRequest>>,
    sessions: Mutex<HashMap<String, Session>>,
    /// The HTTP status a session `stop` gets: 202 takes it, anything else
    /// refuses.
    stop_status: Mutex<u16>,
}

impl Fake {
    /// The session `remote` finishes the round it is running.
    fn finish(&self, remote: &str, end: End) {
        let mut sessions = self.sessions.lock().unwrap();
        let taken = sessions
            .get_mut(remote)
            .and_then(|session| session.running())
            .expect("a round in flight");
        taken.end = Some(end);
    }

    /// The session's agent comes to its next step and takes what joined.
    fn step(&self, remote: &str) {
        for taken in &mut self.sessions.lock().unwrap().get_mut(remote).unwrap().taken {
            taken.waits = false;
        }
    }

    /// The run ended without a next step: what joined it is gone.
    fn no_step(&self, remote: &str) {
        let mut sessions = self.sessions.lock().unwrap();
        let session = sessions.get_mut(remote).unwrap();
        session.taken.retain(|taken| !taken.waits);
    }

    fn stops(&self) -> usize {
        self.requests
            .lock()
            .unwrap()
            .iter()
            .filter(|request| request.url.ends_with("/commands"))
            .count()
    }

    fn deliveries(&self) -> Vec<String> {
        self.requests
            .lock()
            .unwrap()
            .iter()
            .filter(|request| request.url.ends_with("/deliver"))
            .map(|request| {
                request.payload.as_ref().unwrap()["details"]["wakeId"]
                    .as_str()
                    .unwrap()
                    .to_owned()
            })
            .collect()
    }
}

fn chat_node() -> ConnectedNode {
    ConnectedNode {
        updater: None,
        host: None,
        id: "chat".into(),
        role: pirc_protocol::NodeRole::Chat,
        modes: vec![ModeId::new("pot").unwrap()],
        workspaces: vec![pirc_protocol::RegisteredWorkspace {
            checkpoint_private: false,
            id: "pots".into(),
            display_name: "Pots".into(),
            mode: ModeId::new("pot").unwrap(),
            roles: None,
            repo: None,
            ledger_key: None,
        }],
        connected_at: now_ms(),
        last_seen_at: now_ms(),
        added: Default::default(),
    }
}

fn respond(fake: &Fake, request: &NodeHttpRequest) -> NodeHttpResponse {
    let ok = |status, body: Value| NodeHttpResponse {
        status,
        body: Some(body),
    };
    let url = request.url.as_str();
    if request.method == HttpMethod::Post && url.starts_with("/api/session-creations/internal") {
        let mut sessions = fake.sessions.lock().unwrap();
        let remote = format!("remote-{}", sessions.len() + 1);
        sessions.insert(remote.clone(), Session::default());
        return ok(201, json!({ "session": { "id": remote } }));
    }
    let Some(rest) = url.strip_prefix("/api/sessions/") else {
        panic!("unexpected Node request {:?} {url}", request.method);
    };
    let (remote, action) = rest.split_once('/').unwrap_or((rest, ""));
    match (request.method, action) {
        (HttpMethod::Patch, "") => ok(200, json!({})),
        // The session took what it was sent.
        (HttpMethod::Get, action) if action.starts_with("deliveries/") => {
            let wake = action.trim_start_matches("deliveries/");
            let held = fake.sessions.lock().unwrap()[remote]
                .taken
                .iter()
                .any(|taken| taken.details["wakeId"] == wake);
            ok(200, json!({ "held": held }))
        }
        (HttpMethod::Post, "deliver") => {
            let message = request.payload.clone().unwrap();
            let mut sessions = fake.sessions.lock().unwrap();
            let session = sessions.get_mut(remote).unwrap();
            let waits = message["details"]["joins"].is_string() && session.running().is_some();
            session.taken.push(Taken {
                waits,
                content: message["content"].as_str().unwrap().to_owned(),
                details: message["details"].clone(),
                end: None,
            });
            ok(202, json!({ "delivered": true }))
        }
        (HttpMethod::Post, "commands") => {
            assert_eq!(
                request.payload.as_ref().unwrap()["payload"],
                json!({ "type": "stop" })
            );
            let status = *fake.stop_status.lock().unwrap();
            if status != 202 {
                return ok(
                    status,
                    json!({ "error": { "code": "runner_unavailable", "message": "No live runner to stop" } }),
                );
            }
            // The run in flight is aborted, with whatever it had written.
            let mut sessions = fake.sessions.lock().unwrap();
            let session = sessions.get_mut(remote).unwrap();
            if let Some(taken) = session.running() {
                taken.end = Some(End::Aborted("Half an ans".into()));
            }
            session.taken.retain(|taken| !taken.waits);
            ok(202, json!({ "command": { "status": "accepted" } }))
        }
        (HttpMethod::Get, "snapshot") => {
            let sessions = fake.sessions.lock().unwrap();
            let session = &sessions[remote];
            let mut history = Vec::new();
            let mut run = Value::Null;
            for taken in session.taken.iter().filter(|taken| !taken.waits) {
                history.push(json!({ "role": "custom", "customType": "pot-wake",
                    "content": taken.content, "details": taken.details }));
                run = match &taken.end {
                    None => json!({ "status": "running", "createdAt": 1 }),
                    Some(End::Answer(text)) => {
                        if !text.is_empty() {
                            history.push(json!({ "role": "assistant",
                                "content": [{ "type": "text", "text": text }] }));
                        }
                        json!({ "status": "succeeded", "createdAt": 1 })
                    }
                    Some(End::Failed(reason)) => {
                        history.push(json!({ "role": "assistant", "content": [],
                            "stopReason": "error", "errorMessage": reason }));
                        json!({ "status": "failed", "createdAt": 1, "failureReason": reason })
                    }
                    Some(End::Aborted(partial)) => {
                        history.push(json!({ "role": "assistant", "stopReason": "aborted",
                            "content": [{ "type": "text", "text": partial }] }));
                        json!({ "status": "cancelled", "createdAt": 1 })
                    }
                };
            }
            ok(
                200,
                json!({ "history": history, "interactions": [], "run": run }),
            )
        }
        _ => panic!("unexpected Node request {:?} {url}", request.method),
    }
}

fn setup() -> (AppState, tempfile::TempDir, Arc<Fake>) {
    let (app, dir) = app_with_models(json!({}));
    {
        let db = app.db.lock();
        db.sync_remote_workspaces(
            "chat",
            &[("pots".into(), "Pots".into(), ModeId::new("pot").unwrap())],
        )
        .unwrap();
        db.claim_assistant_node("chat").unwrap();
    }
    let fake = Arc::new(Fake {
        requests: Mutex::new(Vec::new()),
        sessions: Mutex::new(HashMap::new()),
        stop_status: Mutex::new(202),
    });
    let handler = fake.clone();
    app.nodes.set_test_node(chat_node(), move |request| {
        handler.requests.lock().unwrap().push(request.clone());
        Ok(respond(&handler, &request))
    });
    (app, dir, fake)
}

fn new_pot(app: &AppState, name: &str) -> String {
    let mut input = input(name);
    input.permissions.work_locations.clear();
    input.models.work_models.clear();
    input.permissions.reach = super::Reach::Observe;
    super::create(&mut app.db.lock(), "alice", input)
        .unwrap()
        .id
}

fn direct(app: &AppState, pot: &str) -> String {
    threads::direct(&app.db.lock(), "alice", pot).unwrap().id
}

/// The user writes in `thread`; the pot it wakes has a reply `received`.
fn say(app: &AppState, thread: &str, text: &str) -> Vec<String> {
    threads::post_user(&app.db.lock(), "alice", thread, text, vec![], false, "UTC")
        .unwrap()
        .woken
}

fn list(app: &AppState, thread: &str) -> Vec<Reply> {
    replies::list(&app.db.lock(), "alice", thread, now_ms()).unwrap()
}

fn only(app: &AppState, thread: &str) -> Reply {
    let mut replies = list(app, thread);
    assert_eq!(replies.len(), 1, "{replies:?}");
    replies.remove(0)
}

fn remote(app: &AppState, pot: &str) -> String {
    let session = super::read(&app.db.lock(), "alice", pot)
        .unwrap()
        .session_id
        .expect("the pot has a session");
    app.db
        .lock()
        .get_session(&session)
        .unwrap()
        .pi_session_id
        .unwrap()
}

fn gateway_session(app: &AppState, pot: &str) -> String {
    super::read(&app.db.lock(), "alice", pot)
        .unwrap()
        .session_id
        .expect("the pot has a session")
}

async fn check(app: &AppState, pot: &str) {
    runtime::check(app, "alice", pot).await.unwrap();
}

fn event(session: &str, data: Value, at: i64) -> GatewayEvent {
    GatewayEvent {
        session_id: session.to_owned(),
        epoch: 1,
        sequence: 1,
        kind: "pi_event".into(),
        data: Some(data),
        timestamp: at,
        origin: None,
    }
}

/// The session took `wake` into its run.
fn took(app: &AppState, pot: &str, wake: &str, at: i64) {
    let session = gateway_session(app, pot);
    replies::observe(
        app,
        &event(
            &session,
            json!({ "type": "message_start", "message": { "role": "custom",
                "customType": "pot-wake", "content": "x", "details": { "wakeId": wake } } }),
            at,
        ),
    )
    .unwrap();
}

fn delta(app: &AppState, pot: &str, kind: &str, text: &str, at: i64) {
    let session = gateway_session(app, pot);
    replies::observe(
        app,
        &event(
            &session,
            json!({ "type": "message_update", "assistantMessageEvent":
                { "type": kind, "contentIndex": 0, "delta": text } }),
            at,
        ),
    )
    .unwrap();
}

/// Records the thread IDs the owner's `thread_replies_changed` hints name.
fn hints(app: &AppState) -> (Arc<Mutex<Vec<String>>>, crate::hints::HintGuard) {
    let seen = Arc::new(Mutex::new(Vec::new()));
    let log = seen.clone();
    let guard = app.hints.thread_replies.add(
        "alice".to_owned(),
        Arc::new(move |thread: &str| log.lock().unwrap().push(thread.to_owned())),
    );
    (seen, guard)
}

fn bodies(app: &AppState, thread: &str) -> Vec<(String, String, Option<String>)> {
    threads::messages(&app.db.lock(), "alice", thread, None)
        .unwrap()
        .into_iter()
        .map(|m| (m.author_kind, m.body, m.wake_id))
        .collect()
}

#[tokio::test]
async fn a_reply_goes_through_its_phases_and_each_change_raises_the_version() {
    let (app, _dir, fake) = setup();
    let (seen, _guard) = hints(&app);
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "How did the nightly go?");

    let reply = only(&app, &thread);
    assert_eq!(
        (reply.phase.as_str(), reply.version, reply.pot_id.as_str()),
        ("received", 1, pot.as_str())
    );
    assert!(reply.trigger_message_id.is_some());
    assert!(reply.expires_at.unwrap() > now_ms());
    assert!(reply.message_ids.is_empty() && reply.started_at.is_none());

    // The session has it: thinking. Nothing is written yet.
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    assert_eq!((reply.phase.as_str(), reply.version), ("thinking", 2));
    assert!(reply.started_at.is_some());
    assert!(!seen.lock().unwrap().is_empty());
    assert!(seen.lock().unwrap().iter().all(|id| *id == thread));

    // Thinking is not output; the first text is.
    took(&app, &pot, &reply.id, 1_000);
    delta(&app, &pot, "thinking_delta", "Let me look", 1_001);
    assert_eq!(only(&app, &thread).phase, "thinking");
    delta(&app, &pot, "text_delta", "   ", 1_002);
    assert_eq!(
        only(&app, &thread).phase,
        "thinking",
        "blank text is no output"
    );
    let before = seen.lock().unwrap().len();
    delta(&app, &pot, "text_delta", "All green", 1_003);
    let reply = only(&app, &thread);
    assert_eq!((reply.phase.as_str(), reply.version), ("replying", 3));
    assert!(seen.lock().unwrap().len() > before);
    // More text and more events change nothing.
    delta(&app, &pot, "text_delta", " today.", 1_004);
    assert_eq!(only(&app, &thread).version, 3);

    // Still replying while the run goes on; the reply is posted at its end.
    check(&app, &pot).await;
    assert_eq!(only(&app, &thread).phase, "replying");
    assert_eq!(bodies(&app, &thread).len(), 1);
    fake.finish(&remote(&app, &pot), End::Answer("All green today.".into()));
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    assert_eq!((reply.phase.as_str(), reply.version), ("done", 4));
    assert!(reply.expires_at.is_none() && reply.settled_at.is_some());
    let messages = threads::messages(&app.db.lock(), "alice", &thread, None).unwrap();
    assert_eq!(messages.len(), 2);
    assert_eq!(messages[1].body, "All green today.");
    assert_eq!(messages[1].wake_id.as_deref(), Some(reply.id.as_str()));
    assert_eq!(reply.message_ids, [messages[1].id.clone()]);
}

#[tokio::test]
async fn two_pots_in_two_threads_reply_at_the_same_time_independently() {
    let (app, _dir, fake) = setup();
    let (seen, _guard) = hints(&app);
    let (a, b) = (new_pot(&app, "Alpha"), new_pot(&app, "Beta"));
    let (ta, tb) = (direct(&app, &a), direct(&app, &b));
    say(&app, &ta, "Hello A");
    say(&app, &tb, "Hello B");
    check(&app, &a).await;
    check(&app, &b).await;
    let (ra, rb) = (only(&app, &ta), only(&app, &tb));
    assert_eq!(
        (ra.phase.as_str(), rb.phase.as_str()),
        ("thinking", "thinking")
    );
    assert_ne!(ra.id, rb.id);

    took(&app, &a, &ra.id, 10);
    took(&app, &b, &rb.id, 10);
    delta(&app, &a, "text_delta", "A here", 11);
    assert_eq!(only(&app, &ta).phase, "replying");
    assert_eq!(only(&app, &tb).phase, "thinking", "B's thread is untouched");

    fake.finish(&remote(&app, &b), End::Answer("B answers".into()));
    check(&app, &b).await;
    assert_eq!(only(&app, &tb).phase, "done");
    assert_eq!(only(&app, &ta).phase, "replying");
    fake.finish(&remote(&app, &a), End::Answer("A answers".into()));
    check(&app, &a).await;
    assert_eq!(
        (only(&app, &ta).phase, only(&app, &tb).phase),
        ("done".to_owned(), "done".to_owned())
    );
    // Each hint names a thread of its own pot, and only those.
    let seen = seen.lock().unwrap();
    assert!(seen.iter().all(|id| *id == ta || *id == tb));
    assert!(seen.contains(&ta) && seen.contains(&tb));
}

#[tokio::test]
async fn two_threads_of_one_pot_reply_one_after_the_other() {
    let (app, _dir, fake) = setup();
    let host = new_pot(&app, "Host");
    let extra = new_pot(&app, "Extra");
    let group = threads::create_group(
        &app.db.lock(),
        "alice",
        GroupInput {
            name: "Team".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: host.clone(),
            member_pot_ids: vec![extra],
            project_id: None,
        },
    )
    .unwrap()
    .id;
    let dm = direct(&app, &host);
    say(&app, &dm, "In the DM");
    say(&app, &group, "In the group");
    check(&app, &host).await;
    let (in_dm, in_group) = (only(&app, &dm), only(&app, &group));
    assert_eq!(
        (in_dm.phase.as_str(), in_group.phase.as_str()),
        ("thinking", "received")
    );

    // The pot's text belongs to the round it took, never to the one waiting.
    took(&app, &host, &in_dm.id, 10);
    delta(&app, &host, "text_delta", "DM answer", 11);
    assert_eq!(only(&app, &dm).phase, "replying");
    assert_eq!(only(&app, &group).phase, "received");

    fake.finish(&remote(&app, &host), End::Answer("DM answer".into()));
    check(&app, &host).await;
    assert_eq!(only(&app, &dm).phase, "done");
    assert_eq!(only(&app, &group).phase, "thinking");
    assert_eq!(fake.deliveries(), [in_dm.id.clone(), in_group.id.clone()]);
    // The answer went to the thread it was for.
    assert_eq!(bodies(&app, &group).len(), 1);
    assert_eq!(bodies(&app, &dm).len(), 2);
}

#[tokio::test]
async fn output_of_a_late_earlier_round_does_not_start_the_next_one() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "first");
    say(&app, &thread, "second");
    check(&app, &pot).await;
    let first = list(&app, &thread)[0].clone();
    took(&app, &pot, &first.id, 10);
    fake.finish(&remote(&app, &pot), End::Answer("one".into()));
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(
        (replies[0].phase.as_str(), replies[1].phase.as_str()),
        ("done", "thinking")
    );
    // The first round's text arrives only now.
    delta(&app, &pot, "text_delta", "late words", 20);
    let replies = list(&app, &thread);
    assert_eq!(
        (
            replies[0].phase.as_str(),
            replies[0].version,
            replies[1].phase.as_str()
        ),
        ("done", 3, "thinking")
    );
    // The second round's own message start, then its text.
    took(&app, &pot, &replies[1].id, 30);
    delta(&app, &pot, "text_delta", "two", 31);
    assert_eq!(list(&app, &thread)[1].phase, "replying");
}

#[tokio::test]
async fn a_message_the_pot_sends_before_the_end_belongs_to_the_reply() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "Tell me as you go");
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    let early = threads::post_pot(
        &app.db.lock(),
        "alice",
        &pot,
        Target::Thread(&thread),
        "Looking now.",
        vec![],
        None,
    )
    .unwrap()
    .message;
    assert_eq!(early.wake_id.as_deref(), Some(reply.id.as_str()));
    // Another thread's message is not part of this reply.
    let friend = new_pot(&app, "Friend");
    let team = threads::create_group(
        &app.db.lock(),
        "alice",
        GroupInput {
            name: "Team".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: pot.clone(),
            member_pot_ids: vec![friend],
            project_id: None,
        },
    )
    .unwrap()
    .id;
    let other = threads::post_pot(
        &app.db.lock(),
        "alice",
        &pot,
        Target::Thread(&team),
        "Hello team",
        vec![],
        None,
    )
    .unwrap()
    .message;
    assert_eq!(other.wake_id, None);
    assert_eq!(
        only(&app, &thread).message_ids,
        std::slice::from_ref(&early.id)
    );

    fake.finish(&remote(&app, &pot), End::Answer("Done.".into()));
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    assert_eq!(reply.phase, "done");
    assert_eq!(reply.message_ids.len(), 2);
    assert_eq!(reply.message_ids[0], early.id);
    let wake_ids: Vec<Option<String>> = bodies(&app, &thread)
        .into_iter()
        .map(|(_, _, wake)| wake)
        .collect();
    assert_eq!(
        wake_ids,
        [None, Some(reply.id.clone()), Some(reply.id.clone())]
    );
}

#[tokio::test]
async fn a_wake_with_no_output_is_done_without_messages() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "Anything?");
    check(&app, &pot).await;
    fake.finish(&remote(&app, &pot), End::Answer(String::new()));
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    assert_eq!((reply.phase.as_str(), reply.version), ("done", 3));
    assert!(reply.message_ids.is_empty() && reply.reason.is_none());
    assert_eq!(bodies(&app, &thread).len(), 1, "nothing was posted");
}

#[tokio::test]
async fn a_run_that_fails_without_an_answer_is_failed_and_says_why() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "Try this");
    check(&app, &pot).await;
    fake.finish(
        &remote(&app, &pot),
        End::Failed("The model was refused".into()),
    );
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    assert_eq!(reply.phase, "failed");
    assert_eq!(reply.reason.as_deref(), Some("The model was refused"));
    let messages = bodies(&app, &thread);
    assert_eq!(messages[1].0, "system");
    assert!(messages[1].1.contains("The model was refused"));
}

#[tokio::test]
async fn a_wake_the_gateway_refuses_to_deliver_is_refused() {
    let (app, _dir, fake) = setup();
    let host = new_pot(&app, "Host");
    let member = new_pot(&app, "Member");
    let group = threads::create_group(
        &app.db.lock(),
        "alice",
        GroupInput {
            name: "Team".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: host.clone(),
            member_pot_ids: vec![member.clone()],
            project_id: None,
        },
    )
    .unwrap()
    .id;
    let woken = threads::post_user(
        &app.db.lock(),
        "alice",
        &group,
        "Member, please look",
        vec![member.clone()],
        false,
        "UTC",
    )
    .unwrap()
    .woken;
    assert_eq!(woken, std::slice::from_ref(&member));
    app.db
        .lock()
        .execute(
            "DELETE FROM thread_members WHERE thread_id=?1 AND pot_id=?2",
            [&group, &member],
        )
        .unwrap();
    check(&app, &member).await;
    let reply = only(&app, &group);
    assert_eq!((reply.phase.as_str(), reply.version), ("refused", 2));
    assert_eq!(
        reply.reason.as_deref(),
        Some("You are no longer a member of that group")
    );
    assert!(fake.deliveries().is_empty());
}

#[tokio::test]
async fn an_open_reply_lapses_unless_the_session_shows_signs_of_life() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "Take your time");
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    took(&app, &pot, &reply.id, 1_000);
    let past = |app: &AppState| {
        app.db
            .lock()
            .execute("UPDATE pot_wakes SET expires_at=5", [])
            .unwrap();
    };

    // The expiry passed: the phase stays what it was, only `expiresAt` is
    // old (the app clears the dots and reads again).
    past(&app);
    let lapsed = only(&app, &thread);
    assert_eq!((lapsed.phase.as_str(), lapsed.version), ("thinking", 2));
    assert_eq!(lapsed.expires_at, Some(5));

    // A sign of life in the stream renews it, at most once in a step.
    let session = gateway_session(&app, &pot);
    let thinking = json!({ "type": "message_update", "assistantMessageEvent":
        { "type": "thinking_delta", "delta": "..." } });
    replies::observe(&app, &event(&session, thinking.clone(), 1_000 + 5_000)).unwrap();
    assert_eq!(
        only(&app, &thread).expires_at,
        Some(5),
        "too soon after the last"
    );
    replies::observe(
        &app,
        &event(&session, thinking, 1_000 + replies::RENEW_STEP_MS),
    )
    .unwrap();
    let renewed = only(&app, &thread);
    assert!(renewed.expires_at.unwrap() > now_ms());
    assert_eq!(renewed.version, 2, "a renewal is no phase change");

    // Looking at a run that is still going renews it too.
    past(&app);
    check(&app, &pot).await;
    assert!(only(&app, &thread).expires_at.unwrap() > now_ms());

    // A settled reply is listed for a while, then no longer.
    fake.finish(&remote(&app, &pot), End::Answer("ok".into()));
    check(&app, &pot).await;
    assert_eq!(list(&app, &thread).len(), 1);
    app.db
        .lock()
        .execute(
            "UPDATE pot_wakes SET settled_at=?1",
            [now_ms() - replies::SETTLED_WINDOW_MS - 1],
        )
        .unwrap();
    assert!(list(&app, &thread).is_empty());
}

async fn stop(app: &AppState, user: &str, thread: &str, reply: &str, body: Value) -> (u16, Value) {
    call(
        app,
        "POST",
        &format!("/api/threads/{thread}/replies/{reply}/stop"),
        Some(user),
        None,
        Some(body),
    )
    .await
}

#[tokio::test]
async fn a_stopped_round_posts_no_partial_answer_and_what_waited_is_not_sent() {
    let (app, _dir, fake) = setup();
    let (seen, _guard) = hints(&app);
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "Write the long report");
    say(&app, &thread, "And a second thing");
    check(&app, &pot).await;
    let first = list(&app, &thread)[0].clone();
    took(&app, &pot, &first.id, 10);
    delta(&app, &pot, "text_delta", "Half an ans", 11);
    // The pot said something on the way before the stop: it stays.
    let early = threads::post_pot(
        &app.db.lock(),
        "alice",
        &pot,
        Target::Thread(&thread),
        "Started.",
        vec![],
        None,
    )
    .unwrap()
    .message;
    let current = list(&app, &thread)[0].clone();
    assert_eq!(current.phase, "replying");
    let before = seen.lock().unwrap().len();

    let (status, body) = stop(
        &app,
        "alice",
        &thread,
        &first.id,
        json!({ "version": current.version }),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["result"], "stopped");
    assert_eq!(body["reply"]["phase"], "stopped");
    assert_eq!(body["reply"]["messageIds"], json!([early.id]));
    assert_eq!(fake.stops(), 1);
    assert!(seen.lock().unwrap().len() > before);

    // Nothing starts by itself after a stop: the second message is not sent.
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["stopped", "stopped"]);
    assert_eq!([replies[0].not_sent, replies[1].not_sent], [false, true]);
    assert_eq!(fake.deliveries().len(), 1);
    // No partial answer; one line of notice; what came before stays.
    let messages = bodies(&app, &thread);
    let kinds: Vec<&str> = messages.iter().map(|(kind, _, _)| kind.as_str()).collect();
    assert_eq!(kinds, ["user", "user", "pot", "system"]);
    assert_eq!(messages[3].1, "You stopped Tester's reply.");
    let notice = threads::messages(&app.db.lock(), "alice", &thread, None).unwrap()[3]
        .card
        .clone();
    assert_eq!(
        serde_json::to_value(notice).unwrap(),
        json!({ "kind": "notice", "code": "reply_stopped", "potId": pot,
            "values": { "name": "Tester" } })
    );
    assert!(
        messages
            .iter()
            .all(|(_, body, _)| !body.contains("Half an ans"))
    );
    let stopped_reply = replies[0].clone();

    // The next message starts a round.
    say(&app, &thread, "And a third");
    check(&app, &pot).await;
    assert_eq!(fake.deliveries().len(), 2);

    // A repeated stop, with the old or the new version, answers the same and
    // never reaches the next round.
    for version in [current.version, stopped_reply.version, 1] {
        let (status, again) = stop(
            &app,
            "alice",
            &thread,
            &first.id,
            json!({ "version": version }),
        )
        .await;
        assert_eq!(status, 200);
        assert_eq!(again["result"], "stopped");
        assert_eq!(again["reply"]["version"], stopped_reply.version);
    }
    assert_eq!(fake.stops(), 1, "no second stop reached the session");
    assert_eq!(list(&app, &thread)[2].phase, "thinking");
    assert_eq!(bodies(&app, &thread).len(), 5, "no second notice");
}

#[tokio::test]
async fn while_the_stop_is_not_through_the_round_stays_in_flight_and_holds_the_next_wake() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "one");
    say(&app, &thread, "two");
    check(&app, &pot).await;
    let first = only_first(&app, &thread);
    // The node cannot take the stop yet.
    *fake.stop_status.lock().unwrap() = 503;
    let (status, body) = stop(
        &app,
        "alice",
        &thread,
        &first.id,
        json!({ "version": first.version }),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["result"], "stopping");
    assert_eq!(body["reply"]["phase"], "stopping");
    assert_eq!(body["reply"]["version"], first.version + 1);
    // Written after the stop, so it is meant to be sent.
    say(&app, &thread, "three");
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["stopping", "stopped", "received"]);
    assert_eq!(fake.deliveries().len(), 1, "the next wake is held");

    // A repeated stop while stopping is the same answer, not a second stop.
    let stops = fake.stops();
    let (_, again) = stop(&app, "alice", &thread, &first.id, json!({ "version": 1 })).await;
    assert_eq!(
        (again["result"].as_str(), again["reply"]["phase"].as_str()),
        (Some("stopping"), Some("stopping"))
    );
    assert_eq!(fake.stops(), stops, "a stop is retried only after a pause");

    // The run ends on its own, answer and all: the stop never landed, so the
    // round keeps its own result, and the next wake goes out.
    fake.finish(&remote(&app, &pot), End::Answer("Finished anyway".into()));
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["done", "stopped", "thinking"]);
    assert!(replies[1].not_sent);
    assert_eq!(bodies(&app, &thread)[3].1, "Finished anyway");
    // A stop now is late, and says so without touching the next round.
    let before = fake.stops();
    let (status, late) = stop(&app, "alice", &thread, &first.id, json!({ "version": 1 })).await;
    assert_eq!((status, late["result"].as_str()), (200, Some("too_late")));
    assert_eq!(late["reply"]["phase"], "done");
    assert_eq!(fake.stops(), before);
    assert_eq!(list(&app, &thread)[2].phase, "thinking");
}

fn only_first(app: &AppState, thread: &str) -> Reply {
    list(app, thread).remove(0)
}

#[tokio::test]
async fn a_run_that_ended_before_the_stop_was_applied_keeps_its_own_result() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "one");
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    // The run finishes; the Gateway has not looked yet when the stop comes.
    fake.finish(&remote(&app, &pot), End::Answer("Complete answer".into()));
    let (status, body) = stop(
        &app,
        "alice",
        &thread,
        &reply.id,
        json!({ "version": reply.version }),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["result"], "too_late");
    assert_eq!(body["reply"]["phase"], "done");
    assert_eq!(fake.stops(), 0, "nothing was left to stop");
    assert_eq!(bodies(&app, &thread)[1].1, "Complete answer");
}

#[tokio::test]
async fn a_reply_waiting_in_the_queue_is_stopped_without_touching_the_session() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "one");
    say(&app, &thread, "two");
    check(&app, &pot).await;
    let second = list(&app, &thread)[1].clone();
    assert_eq!(second.phase, "received");
    let (status, body) = stop(
        &app,
        "alice",
        &thread,
        &second.id,
        json!({ "version": second.version }),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["result"], "stopped");
    assert_eq!(
        fake.stops(),
        0,
        "the round in flight is not the one stopped"
    );
    assert_eq!(list(&app, &thread)[0].phase, "thinking");
    fake.finish(&remote(&app, &pot), End::Answer("one done".into()));
    check(&app, &pot).await;
    assert_eq!(
        fake.deliveries().len(),
        1,
        "the stopped round was never delivered"
    );
    let second = list(&app, &thread)[1].clone();
    assert_eq!((second.phase.as_str(), second.not_sent), ("stopped", true));
    assert_eq!(said(&app, &thread), ["one", "two", "one done"]);

    // It stays listed until the user takes it back.
    app.db
        .lock()
        .execute("UPDATE pot_wakes SET settled_at=1", [])
        .unwrap();
    assert_eq!(only(&app, &thread).id, second.id);
    let message = second.trigger_message_id.unwrap();
    assert!(threads::take_back(&app.db.lock(), "alice", &thread, &message).unwrap());
    assert!(list(&app, &thread).is_empty());
    assert_eq!(said(&app, &thread), ["one", "one done"]);
}

#[tokio::test]
async fn a_stop_is_refused_in_a_group_for_a_stale_version_and_across_accounts() {
    let (app, _dir, _fake) = setup();
    let host = new_pot(&app, "Host");
    let extra = new_pot(&app, "Extra");
    let group = threads::create_group(
        &app.db.lock(),
        "alice",
        GroupInput {
            name: "Team".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: host.clone(),
            member_pot_ids: vec![extra],
            project_id: None,
        },
    )
    .unwrap()
    .id;
    say(&app, &group, "hello group");
    let in_group = only(&app, &group);
    let (status, body) = stop(&app, "alice", &group, &in_group.id, json!({ "version": 1 })).await;
    assert_eq!(
        (status, body["error"]["code"].as_str()),
        (409, Some("stop_unsupported"))
    );
    assert_eq!(only(&app, &group).phase, "received", "nothing changed");

    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "hello");
    let reply = only(&app, &thread);
    let (status, body) = stop(&app, "alice", &thread, &reply.id, json!({ "version": 7 })).await;
    assert_eq!(
        (status, body["error"]["code"].as_str()),
        (409, Some("stale_reply"))
    );
    assert_eq!(body["error"]["details"]["reply"]["id"], reply.id.as_str());
    assert_eq!(only(&app, &thread).phase, "received");
    let (status, _) = stop(&app, "alice", &thread, &reply.id, json!({})).await;
    assert_eq!(status, 400);

    // Another account finds neither the thread's replies nor the reply.
    let (status, _) = stop(&app, "bob", &thread, &reply.id, json!({ "version": 1 })).await;
    assert_eq!(status, 404);
    let (status, _) = call(
        &app,
        "GET",
        &format!("/api/threads/{thread}/replies"),
        Some("bob"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 404);
    let (status, _) = stop(
        &app,
        "alice",
        &thread,
        "wake_missing",
        json!({ "version": 1 }),
    )
    .await;
    assert_eq!(status, 404);
    assert_eq!(only(&app, &thread).phase, "received");
}

#[tokio::test]
async fn the_replies_route_lists_a_thread_with_the_server_clock_and_the_capability_says_so() {
    let (app, _dir, _fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "hello");
    let (status, body) = call(
        &app,
        "GET",
        &format!("/api/threads/{thread}/replies"),
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200, "{body}");
    let reply = &body["replies"][0];
    assert_eq!(reply["threadId"], thread.as_str());
    assert_eq!(reply["potId"], pot.as_str());
    assert_eq!(
        (reply["phase"].as_str(), reply["version"].as_i64()),
        (Some("received"), Some(1))
    );
    assert!(reply["expiresAt"].as_i64().unwrap() > body["now"].as_i64().unwrap());
    assert_eq!(reply["messageIds"], json!([]));
    let (_, capabilities) = call(&app, "GET", "/api/capabilities", Some("alice"), None, None).await;
    assert_eq!(
        capabilities["features"]["threadReplies"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
    assert!(
        capabilities["hintKinds"]
            .as_array()
            .unwrap()
            .contains(&json!("threadReplies"))
    );
    // Replies are a pot's answers to messages: reminders and the like are not.
    app.db
        .lock()
        .execute(
            "INSERT INTO pot_wakes(id,pot_id,owner_user,source,thread_id,content,created_at)
             VALUES('w-approval',?1,'alice','approval',?2,'approved',1)",
            [&pot, &thread],
        )
        .unwrap();
    assert_eq!(list(&app, &thread).len(), 1);
}

#[tokio::test]
async fn writing_to_a_pot_tells_the_apps_a_reply_began() {
    let (app, _dir, _fake) = setup();
    let (seen, _guard) = hints(&app);
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    let (status, body) = call(
        &app,
        "POST",
        &format!("/api/threads/{thread}/messages"),
        Some("alice"),
        None,
        Some(json!({ "body": "Hello" })),
    )
    .await;
    assert_eq!(status, 201, "{body}");
    assert_eq!(seen.lock().unwrap().first(), Some(&thread));
    assert_eq!(list(&app, &thread).len(), 1);
}

fn propose_to_user(app: &AppState, pot: &str, by: super::super::handover::ProposedBy) -> Value {
    let handover = super::super::handover::propose(
        &app.db.lock(),
        "alice",
        serde_json::from_value(json!({ "fromPotId": pot, "to": { "kind": "user" } })).unwrap(),
        by,
    )
    .unwrap();
    serde_json::to_value(handover).unwrap()
}

#[tokio::test]
async fn a_pots_handover_remembers_the_message_its_round_answers_and_never_guesses() {
    use super::super::handover::ProposedBy;
    let (app, _dir, _fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    // Outside any round, nothing is recorded.
    let alone = propose_to_user(&app, &pot, ProposedBy::Pot);
    assert_eq!(
        (&alone["threadId"], &alone["messageId"]),
        (&Value::Null, &Value::Null)
    );

    say(&app, &thread, "Please hand your things over");
    check(&app, &pot).await;
    let reply = only(&app, &thread);
    let asked = reply.trigger_message_id.clone().unwrap();
    let answering = propose_to_user(&app, &pot, ProposedBy::Pot);
    assert_eq!(answering["threadId"], thread.as_str());
    assert_eq!(answering["messageId"], asked.as_str());
    let (_, read) = call(
        &app,
        "GET",
        &format!("/api/handovers/{}", answering["id"].as_str().unwrap()),
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(read["handover"]["messageId"], asked.as_str());

    // A round that no message caused (here an approval's) names no source.
    app.db
        .lock()
        .execute(
            "UPDATE pot_wakes SET source='approval' WHERE id=?1",
            [&reply.id],
        )
        .unwrap();
    let approval = propose_to_user(&app, &pot, ProposedBy::Pot);
    assert_eq!(approval["messageId"], Value::Null);
    assert_eq!(approval["threadId"], Value::Null);
}

#[tokio::test]
async fn a_users_handover_names_its_source_only_when_it_is_theirs_and_consistent() {
    let (app, _dir, _fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    let other = direct(&app, &new_pot(&app, "Other"));
    say(&app, &thread, "Hello");
    let asked = only(&app, &thread).trigger_message_id.unwrap();
    let post = |body: Value, user: &'static str| {
        let app = app.clone();
        async move { call(&app, "POST", "/api/handovers", Some(user), None, Some(body)).await }
    };
    let base = |extra: Value| {
        let mut body = json!({ "fromPotId": pot, "to": { "kind": "user" } });
        body.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        body
    };
    let (status, body) = post(
        base(json!({ "threadId": thread, "messageId": asked })),
        "alice",
    )
    .await;
    assert_eq!(status, 201, "{body}");
    assert_eq!(body["handover"]["threadId"], thread.as_str());
    assert_eq!(body["handover"]["messageId"], asked.as_str());
    // The thread alone is a source too; neither is none, as before.
    let (_, body) = post(base(json!({ "threadId": thread })), "alice").await;
    assert_eq!(
        (
            &body["handover"]["threadId"],
            &body["handover"]["messageId"]
        ),
        (&json!(thread), &Value::Null)
    );
    let (_, body) = post(base(json!({})), "alice").await;
    assert_eq!(body["handover"]["threadId"], Value::Null);
    // A message in another thread, one without its thread, and a thread of
    // someone else are refused.
    for (extra, status) in [
        (json!({ "threadId": other, "messageId": asked }), 400),
        (json!({ "messageId": asked }), 400),
        (json!({ "threadId": "thread_missing" }), 404),
    ] {
        let (found, body) = post(base(extra.clone()), "alice").await;
        assert_eq!(found, status, "{extra}: {body}");
    }
    let (found, _) = post(base(json!({ "threadId": thread })), "bob").await;
    assert_eq!(found, 404);
    // The list carries the source too.
    let (_, listed) = call(&app, "GET", "/api/handovers", Some("alice"), None, None).await;
    assert_eq!(listed["handovers"].as_array().unwrap().len(), 3);
}

#[tokio::test]
async fn a_lost_session_is_told_as_a_typed_notice() {
    let (app, _dir, _fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    app.db
        .lock()
        .execute(
            "INSERT OR REPLACE INTO pot_runtime(pot_id,session_id) VALUES(?1,'gone')",
            [&pot],
        )
        .unwrap();
    crate::pots::runtime::forget_session(&app, "alice", &pot, "gone").unwrap();
    let message = threads::messages(&app.db.lock(), "alice", &thread, None)
        .unwrap()
        .pop()
        .unwrap();
    assert!(
        message
            .body
            .starts_with("The pot's earlier session is gone")
    );
    assert_eq!(
        serde_json::to_value(message.card).unwrap(),
        json!({ "kind": "notice", "code": "session_restarted", "potId": pot, "values": {} })
    );
}

// ---- a message during a reply (P101) ---------------------------------------------

/// The pot works on "one"; the user writes "two" there, and it is sent along.
async fn joined(app: &AppState, fake: &Fake) -> (String, String, String) {
    let pot = new_pot(app, "Tester");
    let thread = direct(app, &pot);
    say(app, &thread, "one");
    check(app, &pot).await;
    say(app, &thread, "two");
    check(app, &pot).await;
    let replies = list(app, &thread);
    assert_eq!(
        fake.deliveries(),
        [replies[0].id.clone(), replies[1].id.clone()]
    );
    let sent = fake.sessions.lock().unwrap()[&remote(app, &pot)].taken[1]
        .details
        .clone();
    assert_eq!(sent["joins"], replies[0].id.as_str());
    assert_eq!(phases(&replies), ["thinking", "received"]);
    assert_eq!([replies[0].joined, replies[1].joined], [false, true]);
    (pot, thread, replies[1].id.clone())
}

fn phases(replies: &[Reply]) -> Vec<&str> {
    replies.iter().map(|reply| reply.phase.as_str()).collect()
}

fn said(app: &AppState, thread: &str) -> Vec<String> {
    bodies(app, thread)
        .into_iter()
        .map(|(_, body, _)| body)
        .collect()
}

#[tokio::test]
async fn a_message_during_a_tool_call_gets_one_answer_with_the_one_before() {
    let (app, _dir, fake) = setup();
    let (pot, thread, second) = joined(&app, &fake).await;
    // Another one waits until the session has taken this one.
    say(&app, &thread, "three");
    check(&app, &pot).await;
    assert_eq!(fake.deliveries().len(), 2);

    fake.step(&remote(&app, &pot));
    took(&app, &pot, &second, 10);
    delta(&app, &pot, "text_delta", "Both", 11);
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["done", "replying", "received"]);
    assert!(replies[0].message_ids.is_empty());
    assert!(replies[1].joined && replies[2].joined);
    assert_eq!(fake.deliveries().len(), 3);

    fake.step(&remote(&app, &pot));
    check(&app, &pot).await;
    fake.finish(&remote(&app, &pot), End::Answer("All three".into()));
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["done", "done", "done"]);
    assert!(replies.iter().all(|reply| !reply.joined));
    assert_eq!(said(&app, &thread), ["one", "two", "three", "All three"]);
    assert_eq!(replies[2].message_ids.len(), 1);
}

#[tokio::test]
async fn a_message_during_the_answer_gets_its_own() {
    let (app, _dir, fake) = setup();
    let (pot, thread, _) = joined(&app, &fake).await;
    let remote = remote(&app, &pot);
    fake.finish(&remote, End::Answer("To one".into()));
    fake.step(&remote);
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["done", "thinking"]);
    assert_eq!(replies[0].message_ids.len(), 1);
    fake.finish(&remote, End::Answer("To two".into()));
    check(&app, &pot).await;
    assert_eq!(said(&app, &thread), ["one", "two", "To one", "To two"]);
    assert_eq!(fake.deliveries().len(), 2);
}

#[tokio::test]
async fn a_message_at_the_very_end_is_a_new_round() {
    let (app, _dir, fake) = setup();
    let (pot, thread, second) = joined(&app, &fake).await;
    let remote = remote(&app, &pot);
    fake.finish(&remote, End::Answer("To one".into()));
    fake.no_step(&remote);
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["done", "thinking"]);
    assert!(!replies[1].joined);
    assert_eq!(fake.deliveries()[1..], [second.clone(), second]);
    let again = fake.sessions.lock().unwrap()[&remote].taken[1]
        .details
        .clone();
    assert!(again["joins"].is_null(), "{again}");
    fake.finish(&remote, End::Answer("To two".into()));
    check(&app, &pot).await;
    assert_eq!(said(&app, &thread), ["one", "two", "To one", "To two"]);
}

#[tokio::test]
async fn a_failed_round_says_so_and_the_message_that_came_after_it_is_answered() {
    let (app, _dir, fake) = setup();
    let (pot, thread, _) = joined(&app, &fake).await;
    let remote = remote(&app, &pot);
    fake.finish(&remote, End::Failed("No credit".into()));
    fake.step(&remote);
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["failed", "thinking"]);
    assert!(!replies[1].joined, "a run of its own");
    assert_eq!(bodies(&app, &thread).len(), 3, "the notice");
}

#[tokio::test]
async fn a_message_waits_while_the_pot_works_elsewhere_and_says_so() {
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let other = new_pot(&app, "Other");
    let thread = direct(&app, &pot);
    let group = threads::create_group(
        &app.db.lock(),
        "alice",
        GroupInput {
            name: "Team".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: pot.clone(),
            member_pot_ids: vec![other],
            project_id: None,
        },
    )
    .unwrap()
    .id;
    threads::post_user(
        &app.db.lock(),
        "alice",
        &group,
        "for the group",
        vec![pot.clone()],
        false,
        "UTC",
    )
    .unwrap();
    check(&app, &pot).await;
    say(&app, &thread, "one");
    threads::post_user(
        &app.db.lock(),
        "alice",
        &group,
        "and this",
        vec![pot.clone()],
        false,
        "UTC",
    )
    .unwrap();
    check(&app, &pot).await;
    // Neither goes into the group's round.
    assert_eq!(fake.deliveries().len(), 1);
    let explained = |thread: &str| {
        let mut replies = list(&app, thread);
        replies::explain_waiting(&app.db.lock(), &mut replies, false, now_ms(), |_| Ok(false))
            .unwrap();
        replies
    };
    let waiting = explained(&thread);
    assert!(waiting[0].busy_elsewhere && !waiting[0].joined);
    let in_group = explained(&group);
    assert!(
        in_group
            .iter()
            .all(|reply| !reply.busy_elsewhere && !reply.joined)
    );
}

#[tokio::test]
async fn a_message_that_joined_cannot_be_taken_back_and_a_stop_of_it_follows_it() {
    let (app, _dir, fake) = setup();
    let (pot, thread, second) = joined(&app, &fake).await;
    let reply = list(&app, &thread)[1].clone();
    let message = reply.trigger_message_id.clone().unwrap();
    let refused = threads::take_back(&app.db.lock(), "alice", &thread, &message).unwrap_err();
    assert_eq!(refused.code, "already_delivered");
    let (status, body) = stop(
        &app,
        "alice",
        &thread,
        &second,
        json!({ "version": reply.version }),
    )
    .await;
    assert_eq!((status, body["result"].as_str()), (200, Some("stopping")));
    assert_eq!(fake.stops(), 0, "the round in flight goes on");
    fake.step(&remote(&app, &pot));
    check(&app, &pot).await;
    assert_eq!(fake.stops(), 1);
    assert_eq!(phases(&list(&app, &thread)), ["done", "stopped"]);
}

#[tokio::test]
async fn a_stop_of_the_round_leaves_the_message_that_joined_it_not_sent() {
    let (app, _dir, fake) = setup();
    let (pot, thread, second) = joined(&app, &fake).await;
    let first = list(&app, &thread)[0].clone();
    let (_, body) = stop(
        &app,
        "alice",
        &thread,
        &first.id,
        json!({ "version": first.version }),
    )
    .await;
    assert_eq!(body["result"], "stopped");
    check(&app, &pot).await;
    let replies = list(&app, &thread);
    assert_eq!(phases(&replies), ["stopped", "stopped"]);
    assert_eq!([replies[0].not_sent, replies[1].not_sent], [false, true]);
    assert!(!replies[1].joined);
    assert_eq!(fake.deliveries()[1..], [second]);
    assert_eq!(
        said(&app, &thread),
        ["one", "two", "You stopped Tester's reply."]
    );
}

#[tokio::test]
async fn a_stop_that_finds_both_in_one_run_stops_both_with_one_notice() {
    let (app, _dir, fake) = setup();
    let (pot, thread, _) = joined(&app, &fake).await;
    let first = list(&app, &thread)[0].clone();
    // Taken, and the Gateway has not seen it yet.
    fake.step(&remote(&app, &pot));
    stop(
        &app,
        "alice",
        &thread,
        &first.id,
        json!({ "version": first.version }),
    )
    .await;
    check(&app, &pot).await;
    assert_eq!(phases(&list(&app, &thread)), ["stopped", "stopped"]);
    assert_eq!(
        said(&app, &thread),
        ["one", "two", "You stopped Tester's reply."]
    );
}

// ---- what the apps are told of a pot at work -------------------------------------

#[tokio::test]
async fn a_reply_says_that_the_pot_waits_for_an_answer_of_the_user() {
    let (app, _dir, _fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "one");
    check(&app, &pot).await;
    let session = gateway_session(&app, &pot);
    let (hinted, _guard) = hints(&app);
    let path = format!("/api/threads/{thread}/replies");
    let asking = async || {
        let (_, body) = call(&app, "GET", &path, Some("alice"), None, None).await;
        body["replies"][0]["asking"].as_bool().unwrap_or(false)
    };
    assert!(!asking().await);
    let question = json!({ "id": "q1", "status": "pending", "title": "Which one?" });
    super::super::questions::reconcile(&app, &session, &[question], now_ms());
    assert!(asking().await);
    assert_eq!(*hinted.lock().unwrap(), std::slice::from_ref(&thread));
    super::super::questions::reconcile(&app, &session, &[], now_ms() + 1_000);
    assert!(!asking().await);
    assert_eq!(hinted.lock().unwrap().len(), 2);
}

/// The end of a pot's run is told even when nothing else about it changes:
/// by the next report of its node, or by the loss of the node.
#[tokio::test]
async fn a_pot_stops_working_when_the_end_of_its_run_was_not_heard() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let (app, _dir, fake) = setup();
    let pot = new_pot(&app, "Tester");
    let thread = direct(&app, &pot);
    say(&app, &thread, "one");
    check(&app, &pot).await;
    let remote = remote(&app, &pot);
    let hinted = Arc::new(AtomicUsize::new(0));
    let counted = hinted.clone();
    let _guard = app.hints.pots.add(
        "alice".to_owned(),
        Arc::new(move || {
            counted.fetch_add(1, Ordering::SeqCst);
        }),
    );
    let works = || {
        app.on_node_activity(
            "chat",
            &[pirc_protocol::SessionActivity {
                id: remote.clone(),
                run: Some(pirc_protocol::SessionRun::Running),
                write_lease: None,
            }],
        );
    };
    let status = async || {
        let (_, body) = call(&app, "GET", "/api/pots", Some("alice"), None, None).await;
        body["pots"][0]["status"].as_str().unwrap().to_owned()
    };
    works();
    fake.finish(&remote, End::Answer("Done".into()));
    check(&app, &pot).await;
    // The round is over and its session is still said to run.
    assert_eq!(status().await, "working");
    for end in ["report", "disconnect"] {
        works();
        hinted.store(0, Ordering::SeqCst);
        match end {
            "report" => app.on_node_activity("chat", &[]),
            _ => app.on_node_disconnect("chat"),
        }
        assert!(hinted.load(Ordering::SeqCst) > 0, "{end}");
        assert_eq!(status().await, "idle", "{end}");
    }
}
