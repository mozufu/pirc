//! What the gateway does when its nodes report something
//! (`apps/gateway/src/daemon/app.ts`, "node link"): registration,
//! disconnection, session events and live activity.

use std::collections::{HashMap, HashSet};
use std::sync::Mutex;

use pirc_protocol::{NodeRole, SessionActivity, SessionRun};
use serde_json::{Map, Value, json};

use crate::app::App;
use crate::db::Store;
use crate::error::ApiResult;
use crate::events::Cursor;
use crate::nodes::ConnectedNode;

/// Nodes that registered and have not yet sent their first report of open
/// runs, which lists the runs that were going on while the Gateway could not
/// hear them.
#[derive(Default)]
struct Unreported(Mutex<HashSet<String>>);

impl Unreported {
    fn nodes(&self) -> std::sync::MutexGuard<'_, HashSet<String>> {
        self.0
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// The runs each node had when its link dropped: its first report afterwards
/// says which of them ended meanwhile.
#[derive(Default)]
struct LostRuns(Mutex<HashMap<String, Vec<String>>>);

impl LostRuns {
    fn nodes(&self) -> std::sync::MutexGuard<'_, HashMap<String, Vec<String>>> {
        self.0
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// A session's open run and write lease, as its node reported them.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct LiveActivity {
    pub run: Option<SessionRun>,
    pub write_lease: bool,
}

pub fn run_name(run: SessionRun) -> &'static str {
    match run {
        SessionRun::Queued => "queued",
        SessionRun::Running => "running",
        SessionRun::WaitingInput => "waiting_input",
        SessionRun::Stopping => "stopping",
    }
}

impl App {
    /// Browsers refresh their node and workspace lists (`directory=1`).
    pub fn directory_changed(&self) {
        self.hints.directory.notify(&());
    }

    /// The user's session list changed (`sessions=1`).
    pub fn sessions_changed(&self, user: Option<&str>) {
        if let Some(user) = user {
            self.hints.sessions.notify(&user.to_owned());
        }
    }

    pub fn pots_changed(&self, user: &str) {
        self.hints.pots.notify(&user.to_owned());
    }

    pub fn threads_changed(&self, user: &str) {
        self.hints.threads.notify(&user.to_owned());
    }

    /// A reply in `thread_id` changed phase or was created (`threadReplies=1`).
    pub fn thread_replies_changed(&self, user: &str, thread_id: &str) {
        self.hints.thread_replies.notify(user, thread_id);
    }

    /// A round of checks of `session_id` started or ended (`runChecks=1`).
    pub fn run_checks_changed(&self, user: &str, session_id: &str) {
        self.hints.run_checks.notify(user, session_id);
    }

    pub fn approvals_changed(&self, user: &str) {
        self.hints.approvals.notify(&user.to_owned());
    }

    pub fn activity_changed(&self, user: &str) {
        self.hints.activity.notify(&user.to_owned());
    }

    pub fn notifications_changed(&self, user: &str) {
        self.hints.notifications.notify(&user.to_owned());
    }

    pub fn budget_requests_changed(&self, user: &str) {
        self.hints.budget_requests.notify(&user.to_owned());
    }

    /// A confirmation the Gateway asks for was opened or closed
    /// (`proposals=1`).
    pub fn proposals_changed(&self, user: &str) {
        self.hints.proposals.notify(&user.to_owned());
    }

    pub fn causal_roots_changed(&self, user: &str) {
        self.hints.causal_roots.notify(&user.to_owned());
    }

    pub fn schedules_changed(&self, user: &str) {
        self.hints.schedules.notify(&user.to_owned());
    }

    /// The live activity of a session, if its node reported any.
    pub fn activity_of(&self, node_id: Option<&str>, session_id: &str) -> Option<LiveActivity> {
        let activity = self.activity.lock().unwrap_or_else(|p| p.into_inner());
        activity.get(node_id?)?.get(session_id).copied()
    }

    /// A chat node binds the gateway's assistant; a chat node's id cannot
    /// come back as a plain node.
    pub fn accept_node_role(&self, node_id: &str, role: NodeRole) -> bool {
        let conn = self.db.lock();
        let accepted = match role {
            NodeRole::Chat => conn.claim_assistant_node(node_id),
            NodeRole::Node => conn
                .assistant_node()
                .map(|bound| bound.as_deref() != Some(node_id)),
        };
        accepted.unwrap_or(false)
    }

    pub fn on_node_register(&self, node: &ConnectedNode) {
        self.slots
            .get_or_init(Unreported::default)
            .nodes()
            .insert(node.id.clone());
        let workspaces: Vec<_> = node
            .workspaces
            .iter()
            .map(|workspace| {
                (
                    workspace.id.clone(),
                    workspace.display_name.clone(),
                    workspace.mode.clone(),
                )
            })
            .collect();
        let repos: Vec<_> = node
            .workspaces
            .iter()
            .map(|workspace| {
                (
                    workspace.id.clone(),
                    workspace.repo.clone().filter(|_| {
                        self.mode(&workspace.mode)
                            .is_some_and(|mode| mode.repository)
                    }),
                )
            })
            .collect();
        let synced = {
            let conn = self.db.lock();
            conn.sync_remote_workspaces(&node.id, &workspaces)
                .and_then(|()| conn.set_workspace_repos(&node.id, &repos))
                .and_then(|()| {
                    for workspace in node
                        .workspaces
                        .iter()
                        .filter(|item| item.checkpoint_private)
                    {
                        conn.mark_checkpoint_workspace_private(&format!(
                            "{}:{}",
                            node.id, workspace.id
                        ))?;
                    }
                    Ok(())
                })
        };
        if let Err(error) = synced {
            crate::log::error_event(
                "workspace_sync_failed",
                format!("workspace sync of {} failed", node.id),
            )
            .id("node", &node.id)
            .code(error.code)
            .emit();
        }
        self.directory_changed();
        // `/api/updates` lists the nodes and the versions they reported.
        self.updates_changed();
        // One write for all of them: the node's next answer is read after it.
        let sessions = self
            .db
            .lock()
            .increment_node_epochs(&node.id)
            .unwrap_or_default();
        for (session_id, epoch) in sessions {
            self.events.publish(
                &session_id,
                epoch,
                "node_reconnected",
                json!({ "nodeId": node.id }),
            );
        }
    }

    pub fn on_node_disconnect(&self, node_id: &str) {
        // A node that is back already may hand out control while this goes on.
        let lost_at = crate::util::now_ms();
        // The tool events of runs in flight may be lost with the link: their
        // pot contexts and pot work fail closed (plans/security.md, Step 3).
        let running: Vec<String> = {
            let activity = self.activity.lock().unwrap_or_else(|p| p.into_inner());
            activity
                .get(node_id)
                .map(|sessions| {
                    sessions
                        .iter()
                        .filter(|(_, live)| live.run.is_some())
                        .map(|(session, _)| session.clone())
                        .collect()
                })
                .unwrap_or_default()
        };
        let lowered = crate::pots::trust::events_lost(&self.db.lock(), node_id, &running);
        self.tell_lowered(node_id, "the link dropped", lowered);
        self.slots
            .get_or_init(LostRuns::default)
            .nodes()
            .entry(node_id.to_owned())
            .or_default()
            .extend(running);
        self.replace_activity(node_id, HashMap::new(), false);
        crate::run_checks::node_lost(self, node_id);
        let sessions = self
            .db
            .lock()
            .remote_session_ids(node_id)
            .unwrap_or_default();
        for session_id in sessions {
            let epoch = {
                let conn = self.db.lock();
                let _ = conn.interrupt_remote_session(&session_id, lost_at);
                let _ = conn.set_runner_state(&session_id, "failed");
                conn.get_session(&session_id)
                    .map(|session| session.runner_epoch)
            };
            if let Ok(epoch) = epoch {
                self.events.publish(
                    &session_id,
                    epoch,
                    "node_offline",
                    json!({ "nodeId": node_id }),
                );
            }
        }
        self.directory_changed();
        self.updates_changed();
        crate::pots::replies::waiting_changed(self);
    }

    pub fn on_node_event(&self, node_id: &str, remote_id: &str, event: Map<String, Value>) {
        let Ok(Some(session_id)) = self.db.lock().resolve_remote_session(node_id, remote_id) else {
            return;
        };
        let Ok(session) = self.db.lock().get_session(&session_id) else {
            return;
        };
        if session.node_id.as_deref() != Some(node_id) {
            return;
        }
        let kind = event.get("type").and_then(Value::as_str);
        let mut data = event.get("data").cloned();
        // Where the node's stream had it: a snapshot is matched against this.
        let origin = event
            .get("epoch")
            .and_then(Value::as_i64)
            .zip(event.get("sequence").and_then(Value::as_u64))
            .map(|(epoch, sequence)| Cursor { epoch, sequence });
        // `typeof data === 'object'`: arrays too (they carry no name).
        if kind == Some("session_renamed")
            && let Some(data @ (Value::Object(_) | Value::Array(_))) = &data
        {
            if let Value::Object(data) = data {
                self.apply_session_name(&session_id, session.runner_epoch, data, origin);
            }
            self.sessions_changed(session.owner_user.as_deref());
        } else if kind == Some(pirc_protocol::run_checks::EVENT) {
            // A round's end is the Gateway's to record, not a session event to
            // pass on: the clients are told that a round changed instead.
            crate::run_checks::on_report(self, &session, data);
        } else if kind == Some("checkpoints_changed") {
            self.events.publish_at(
                &session_id,
                session.runner_epoch,
                "checkpoints_changed",
                Some(json!({ "sessionId": session_id })),
                origin,
            );
        } else if let Some(kind) = kind {
            if kind == "interaction_created"
                && let Some(data) = &mut data
            {
                crate::util::adopt_time_left(data);
            }
            // A run too short for an activity report to show it still gets its
            // round of checks; the round is made once, whoever asks first.
            if kind == "pi_event"
                && data
                    .as_ref()
                    .and_then(|data| data.get("type"))
                    .and_then(Value::as_str)
                    == Some("agent_settled")
            {
                crate::run_checks::run_ended(self, &session_id);
            }
            let asked = data
                .as_ref()
                .and_then(|data| data.get("id"))
                .and_then(Value::as_str)
                .map(str::to_owned);
            // An absent `data` stays absent, as `undefined` did.
            self.events
                .publish_at(&session_id, session.runner_epoch, kind, data, origin);
            // The session may be waiting already, which no activity report
            // shows as a change: a client that reads the questions of the
            // waiting sessions reads them again.
            if matches!(kind, "interaction_created" | "interaction_answered") {
                self.sessions_changed(session.owner_user.as_deref());
            }
            // A further question of a session that waits already, too.
            if kind == "interaction_created"
                && let Some(id) = asked.as_deref()
            {
                crate::pots::observe::on_session(
                    self,
                    &session_id,
                    crate::pots::observe::SessionCondition::WaitingInput,
                    id,
                );
            }
        }
    }

    /// Persist a name reported by the agent (or set by the user) and tell
    /// clients. A generated (`auto`) title never replaces a user's name.
    pub fn apply_session_name(
        &self,
        session_id: &str,
        epoch: i64,
        data: &Map<String, Value>,
        origin: Option<Cursor>,
    ) {
        // `name.trim().slice(0, 200)`: JS whitespace, UTF-16 units.
        let trimmed = data
            .get("name")
            .and_then(Value::as_str)
            .map(|name| name.trim_matches(pirc_config::text::is_space))
            .unwrap_or_default();
        let units: Vec<u16> = trimmed.encode_utf16().take(200).collect();
        let name = String::from_utf16_lossy(&units);
        if name.is_empty() {
            return;
        }
        let auto = data.get("source").and_then(Value::as_str) == Some("auto");
        {
            let conn = self.db.lock();
            if auto {
                if !conn.auto_rename_session(session_id, &name).unwrap_or(false) {
                    return;
                }
            } else {
                let Ok(session) = conn.get_session(session_id) else {
                    return;
                };
                if session.name == name && session.name_source == "user" {
                    return;
                }
                if conn.rename_session(session_id, &name).is_err() {
                    return;
                }
            }
        }
        self.events.publish_at(
            session_id,
            epoch,
            "session_renamed",
            Some(json!({ "name": name, "source": if auto { "auto" } else { "user" } })),
            origin,
        );
    }

    pub fn on_node_activity(&self, node_id: &str, sessions: &[SessionActivity]) {
        let mut next = HashMap::new();
        for item in sessions {
            if let Ok(Some(session_id)) = self.db.lock().resolve_remote_session(node_id, &item.id) {
                next.insert(
                    session_id,
                    LiveActivity {
                        run: item.run,
                        write_lease: item.write_lease.unwrap_or(false),
                    },
                );
            }
        }
        let first = self
            .slots
            .get::<Unreported>()
            .is_some_and(|unreported| unreported.nodes().remove(node_id));
        let mut ended = Vec::new();
        if first {
            if let Some(lost) = self.slots.get::<LostRuns>() {
                ended = lost.nodes().remove(node_id).unwrap_or_default();
                ended.retain(|session| next.get(session).is_none_or(|live| live.run.is_none()));
                ended.sort();
                ended.dedup();
            }
            // The Node sends this report as soon as it has registered: what
            // runs in it was going on while the link or the Gateway was down.
            let running: Vec<String> = next
                .iter()
                .filter(|(_, live)| live.run.is_some())
                .map(|(session, _)| session.clone())
                .collect();
            let lowered = crate::pots::trust::running_at_register(&self.db.lock(), &running);
            self.tell_lowered(node_id, "it registered", lowered);
        }
        self.replace_activity(node_id, next, true);
        // Their end happened unheard; the pots observing them are told now.
        let occurrence = crate::util::now_ms().to_string();
        for session_id in ended {
            let condition = crate::pots::observe::SessionCondition::RunFinished;
            crate::pots::observe::on_session(self, &session_id, condition, &occurrence);
        }
    }

    /// Tell the owners whose pot or work trust the loss of a node's events
    /// lowered; `when` names the moment in a warning when it failed.
    fn tell_lowered(&self, node_id: &str, when: &str, lowered: ApiResult<Vec<String>>) {
        match lowered {
            Ok(owners) => {
                for owner in owners {
                    self.pots_changed(&owner);
                    self.activity_changed(&owner);
                }
            }
            Err(error) => crate::log::warn_event(
                "node_trust_failed",
                format!("node {node_id} trust after {when} failed"),
            )
            .id("node", node_id)
            .code(error.code)
            .emit(),
        }
    }

    /// `settled`: the node reported its runs, so a run it no longer lists
    /// has finished; a disconnect only forgets them (interrupted, not done).
    fn replace_activity(&self, node_id: &str, next: HashMap<String, LiveActivity>, settled: bool) {
        let before = {
            let mut activity = self.activity.lock().unwrap_or_else(|p| p.into_inner());
            let before = activity.remove(node_id).unwrap_or_default();
            if !next.is_empty() {
                activity.insert(node_id.to_owned(), next.clone());
            }
            before
        };
        // A run the link took away may go on at the node: an update's drain
        // waits for it to show again or end.
        if !settled
            && before
                .values()
                .any(|activity| crate::updates::drain::running(activity.run))
        {
            crate::updates::drain::note_lost_runs(self);
        }
        let mut sessions: Vec<&String> = before.keys().chain(next.keys()).collect();
        sessions.sort();
        sessions.dedup();
        let mut owners = Vec::new();
        let mut pot_owners = Vec::new();
        let mut observed = Vec::new();
        for session_id in sessions {
            let a = before.get(session_id).copied().unwrap_or_default();
            let b = next.get(session_id).copied().unwrap_or_default();
            if a == b {
                continue;
            }
            // Something for the user to read: the run finished, or it asks a question.
            let finished = settled && a.run.is_some() && b.run.is_none();
            let asks =
                b.run == Some(SessionRun::WaitingInput) && a.run != Some(SessionRun::WaitingInput);
            let conn = self.db.lock();
            if finished || asks {
                let _ = conn.mark_session_activity(session_id);
                observed.push((session_id.clone(), finished));
            }
            if finished {
                crate::run_checks::run_ended(self, session_id);
            }
            if finished && let Err(error) = crate::pots::roots::work_run_finished(&conn, session_id)
            {
                crate::log::warn_event(
                    "loop_guard_failed",
                    format!("loop guard work progress for {session_id} failed"),
                )
                .id("session", session_id)
                .code(error.code)
                .emit();
            }
            // Whether a pot works is read from its session's run.
            if let Some((owner, _)) = crate::pots::runtime::pot_of(&conn, session_id)
                && !pot_owners.contains(&owner)
            {
                pot_owners.push(owner);
            }
            if let Ok(session) = conn.get_session(session_id)
                && let Some(owner) = session.owner_user
                && !owners.contains(&owner)
            {
                owners.push(owner);
            }
        }
        for owner in owners {
            self.sessions_changed(Some(&owner));
            self.causal_roots_changed(&owner);
        }
        for owner in pot_owners {
            self.pots_changed(&owner);
        }
        let occurrence = crate::util::now_ms().to_string();
        for (session_id, finished) in observed {
            if finished {
                crate::pots::observe::on_session(
                    self,
                    &session_id,
                    crate::pots::observe::SessionCondition::RunFinished,
                    &occurrence,
                );
            } else {
                crate::pots::observe::on_waiting(self, &session_id);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicUsize, Ordering};

    use pirc_protocol::{SessionActivity, SessionRun};
    use serde_json::json;

    use crate::db::{ModeId, Store as _};
    use crate::nodes::ConnectedNode;
    use crate::test_support::app_with_env;
    use pirc_protocol::NodeRole;

    #[tokio::test]
    async fn a_registration_writes_once_however_many_conversations_the_node_has() {
        let (app, _dir) = app_with_env(json!({ "providers": {} }), &[]);
        {
            let conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    ModeId::new("assistant").unwrap(),
                )],
            )
            .unwrap();
            for n in 0..500 {
                let remote = format!("r{n}");
                let path = format!("node://node/{remote}");
                conn.create_session("node:repo", &path, "node", &remote, "alice")
                    .unwrap();
            }
        }
        let register = || {
            app.on_node_register(&ConnectedNode {
                updater: None,
                host: None,
                id: "node".into(),
                role: NodeRole::Node,
                modes: Vec::new(),
                workspaces: Vec::new(),
                connected_at: 1,
                last_seen_at: 1,
                added: Default::default(),
            });
        };
        let commits = Arc::new(AtomicUsize::new(0));
        let counted = commits.clone();
        app.db
            .lock()
            .commit_hook(Some(move || {
                counted.fetch_add(1, Ordering::SeqCst);
                false
            }))
            .unwrap();
        register();
        // As many writes as a registration of a node without any.
        let with_conversations = commits.swap(0, Ordering::SeqCst);
        app.db.lock().execute("DELETE FROM sessions", []).unwrap();
        commits.store(0, Ordering::SeqCst);
        register();
        assert_eq!(with_conversations, commits.load(Ordering::SeqCst));
        assert!(with_conversations < 5, "{with_conversations}");
    }

    #[tokio::test]
    async fn a_question_in_a_session_that_already_waits_is_hinted() {
        let (app, _dir) = app_with_env(json!({ "providers": {} }), &[]);
        {
            let conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    ModeId::new("assistant").unwrap(),
                )],
            )
            .unwrap();
            conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap();
        }
        let count = |user: &str| {
            let count = Arc::new(AtomicUsize::new(0));
            let seen = count.clone();
            let guard = app.hints.sessions.add(
                user.to_owned(),
                Arc::new(move || {
                    seen.fetch_add(1, Ordering::SeqCst);
                }),
            );
            (count, guard)
        };
        let (hints, _guard) = count("alice");
        let (others, _other_guard) = count("bob");
        let waits = || {
            app.on_node_activity(
                "node",
                &[SessionActivity {
                    id: "r1".into(),
                    run: Some(SessionRun::WaitingInput),
                    write_lease: None,
                }],
            );
        };
        let event = |kind: &str| {
            let event = json!({ "type": kind, "data": { "id": "q2" } });
            app.on_node_event("node", "r1", event.as_object().unwrap().clone());
            hints.swap(0, Ordering::SeqCst)
        };

        waits();
        assert_eq!(hints.swap(0, Ordering::SeqCst), 1, "it starts to wait");
        // The report of its second question says nothing new.
        waits();
        assert_eq!(hints.swap(0, Ordering::SeqCst), 0);
        assert_eq!(event("interaction_created"), 1);
        assert_eq!(event("interaction_answered"), 1);
        assert_eq!(event("pi_event"), 0, "not each event of a run");
        assert_eq!(others.load(Ordering::SeqCst), 0);
    }

    /// The Node's clock is an hour behind: the time it says is left counts,
    /// its own `expiresAt` does not.
    #[tokio::test]
    async fn a_questions_deadline_is_rebuilt_from_the_time_the_node_says_is_left() {
        let (app, _dir) = app_with_env(json!({ "providers": {} }), &[]);
        {
            let conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    ModeId::new("assistant").unwrap(),
                )],
            )
            .unwrap();
            conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap();
        }
        let published = Arc::new(std::sync::Mutex::new(Vec::new()));
        let seen = published.clone();
        let _events = app.events.subscribe_all(Arc::new(move |event| {
            seen.lock().unwrap().extend(event.data.clone());
        }));
        let before = crate::util::now_ms();
        let event = json!({ "type": "interaction_created", "data": {
            "id": "q1", "expiresAt": before - 3_540_000, "expiresInMs": 60_000 } });
        app.on_node_event("node", "r1", event.as_object().unwrap().clone());
        let data = published.lock().unwrap()[0].clone();
        let expires_at = data["expiresAt"].as_i64().unwrap();
        assert!(
            (before + 60_000..=crate::util::now_ms() + 60_000).contains(&expires_at),
            "{data}"
        );
        assert_eq!(data.get("expiresInMs"), None);
    }
}
