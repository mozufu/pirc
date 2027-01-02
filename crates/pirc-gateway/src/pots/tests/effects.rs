//! Authorization at the point of effect (plans/security.md, Step 2): every
//! effect point of a pot, decided again after each kind of revocation. Each
//! cell checks the effect succeeds before the revocation, gives the expected
//! outcome after it, and that a refusal is recorded.

use super::super::handover::{self, Fit, ItemKind, ItemRef, NewHandover, ProposedBy, To};
use super::super::threads::{self, GroupInput, Target};
use super::super::{observe, ops, runtime, work};
use super::*;
use crate::agent_ops::OpContext;
use crate::app::AppState;
use crate::error::ApiResult;
use rusqlite::{Connection, params};
use serde_json::{Value, json};

/// Every place a pot's effect is admitted.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Point {
    /// `pot.work.open`.
    OpenWork,
    /// `pot.work.send` into work the pot opened before the revocation.
    Instruct,
    /// `pot.work.open` for an observed event.
    EventDispatch,
    /// `pot.message.send` into the pot's direct thread.
    Post,
    /// `pot.message.send` to another pot.
    DmToPot,
    /// `pot.message.send` into a DM thread that already exists.
    DmInThread,
    /// A group mention that wakes another pot.
    Mention,
    /// Delivery of a wake the pot's DM queued for another pot.
    WakePot,
    /// Delivery of a wake the pot's group mention queued for another pot.
    GroupWake,
    /// Delivery of an observed event's wake.
    ObserveEvent,
    /// `pot.handover.propose`.
    ProposeHandover,
    /// The user confirms a handover of work to the pot.
    ApplyHandover,
}

const POINTS: [Point; 12] = [
    Point::OpenWork,
    Point::Instruct,
    Point::EventDispatch,
    Point::Post,
    Point::DmToPot,
    Point::DmInThread,
    Point::Mention,
    Point::WakePot,
    Point::GroupWake,
    Point::ObserveEvent,
    Point::ProposeHandover,
    Point::ApplyHandover,
];

/// What the user changes between the two attempts: on the acting pot, or
/// on the peer it messages (the `Receiver…` kinds).
#[derive(Clone, Copy, Debug)]
enum Revoke {
    /// Reach narrowed to answering: no work, no observing.
    Reach,
    /// Observe scopes removed; the pot may still work.
    Scopes,
    Paused,
    Archived,
    /// The DM peer removed from the pot's selected send list.
    Peer,
    /// The work location made read-only.
    ReadOnly,
    /// The peer's receive rule no longer names the acting pot.
    ReceiverRule,
    /// The peer is archived.
    ReceiverArchived,
    /// The peer is removed from the group the acting pot is in.
    ReceiverRemovedFromGroup,
}

const REVOCATIONS: [Revoke; 9] = [
    Revoke::Reach,
    Revoke::Scopes,
    Revoke::Paused,
    Revoke::Archived,
    Revoke::Peer,
    Revoke::ReadOnly,
    Revoke::ReceiverRule,
    Revoke::ReceiverArchived,
    Revoke::ReceiverRemovedFromGroup,
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Outcome {
    Allowed,
    /// Refused with this error code.
    Refused(&'static str),
    /// The message was posted; the mentioned pot was not woken.
    NotWoken,
    /// The queued wake was refused at delivery and left the queue.
    Failed,
    /// The queued wake waits: the pot is not active.
    Waits,
    /// The handed-over work stopped instead of moving.
    Stopped,
}

fn expected(point: Point, revoke: Revoke) -> Outcome {
    use Outcome::*;
    use Point::*;
    let inactive = matches!(revoke, Revoke::Paused | Revoke::Archived);
    // The message rules of either pot, or either pot's state.
    let dm_refused = matches!(
        revoke,
        Revoke::Peer
            | Revoke::Paused
            | Revoke::Archived
            | Revoke::ReceiverRule
            | Revoke::ReceiverArchived
    );
    match point {
        OpenWork | Instruct => match revoke {
            Revoke::Reach | Revoke::ReadOnly => Refused("forbidden"),
            _ if inactive => Refused("pot_inactive"),
            _ => Allowed,
        },
        EventDispatch => match revoke {
            Revoke::Reach | Revoke::Scopes | Revoke::ReadOnly => Refused("forbidden"),
            _ if inactive => Refused("pot_inactive"),
            _ => Allowed,
        },
        Post | ProposeHandover if inactive => Refused("pot_inactive"),
        // A handover is proposed to the peer, which must not be archived.
        ProposeHandover if matches!(revoke, Revoke::ReceiverArchived) => Refused("pot_archived"),
        Post | ProposeHandover => Allowed,
        DmToPot | DmInThread if dm_refused => Refused("dm_refused"),
        DmToPot | DmInThread => Allowed,
        // The post itself is refused first for an inactive pot.
        Mention if inactive => Refused("pot_inactive"),
        Mention if dm_refused => NotWoken,
        Mention => Allowed,
        // An archived receiver takes no wakes: they wait, as for a paused one.
        WakePot | GroupWake if matches!(revoke, Revoke::ReceiverArchived) => Waits,
        // A pot that left the group gets none of its queued wakes.
        GroupWake if matches!(revoke, Revoke::ReceiverRemovedFromGroup) => Failed,
        WakePot | GroupWake if dm_refused => Failed,
        WakePot | GroupWake => Allowed,
        ObserveEvent => match revoke {
            Revoke::Reach | Revoke::Scopes => Failed,
            _ if inactive => Waits,
            _ => Allowed,
        },
        ApplyHandover => match revoke {
            Revoke::Reach | Revoke::ReadOnly => Stopped,
            Revoke::Archived => Refused("pot_archived"),
            // Work handed to a paused pot waits for it to resume.
            _ => Allowed,
        },
    }
}

/// Whether the outcome leaves a refusal in the acting pot's activity.
fn recorded(point: Point, outcome: Outcome) -> bool {
    match outcome {
        Outcome::Allowed | Outcome::Waits => false,
        // An archived receiver of a handover is the user's error: nothing of
        // the request or the confirm is kept.
        Outcome::Refused(code) => code != "pot_archived",
        Outcome::NotWoken | Outcome::Stopped => true,
        // An event wake keeps its refusal on the wake.
        Outcome::Failed => matches!(point, Point::WakePot | Point::GroupWake),
    }
}

struct World {
    app: AppState,
    _dir: tempfile::TempDir,
    fake: std::sync::Arc<super::work::Fake>,
    /// The pot whose permissions are revoked.
    actor: String,
    /// Another pot the actor messages; it only answers.
    peer: String,
    context: OpContext,
    group: String,
    dm_thread: String,
    direct: String,
    events: [String; 2],
    /// Two handovers of the peer's work to the actor, proposed up front.
    handovers: [(String, i64); 2],
    /// Work the actor opened before the revocation.
    session: Option<String>,
}

fn world() -> World {
    let (app, dir, fake) = super::work::setup_for_dispatch();
    let mut conn = app.db.lock();
    let mut peer = input("Peer");
    peer.permissions.reach = Reach::Answer;
    peer.permissions.observe.clear();
    peer.permissions.work_locations.clear();
    peer.models.work_models.clear();
    peer.permissions.dm.send = DmRule::All;
    peer.permissions.dm.receive = DmRule::All;
    let peer = create(&mut conn, "alice", peer).unwrap().id;
    let mut actor = input("Actor");
    actor.permissions.dm.send = DmRule::Selected;
    actor.permissions.dm.send_to = vec![peer.clone()];
    actor.permissions.dm.receive = DmRule::All;
    let actor = create(&mut conn, "alice", actor).unwrap().id;
    let bystander = create(&mut conn, "alice", input("Bystander")).unwrap().id;

    let session = conn
        .create_session("node:repo", "node://node/pot", "node", "pot", "alice")
        .unwrap();
    conn.execute(
        "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
        params![session.id, actor],
    )
    .unwrap();
    let mut mode = pirc_protocol::mode::default_work();
    mode.pot = true;
    let context = OpContext {
        session,
        workspace: conn.get_workspace("node:repo").unwrap(),
        mode,
        user: "alice".to_owned(),
    };

    let group = threads::create_group(
        &conn,
        "alice",
        GroupInput {
            name: "Release".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: actor.clone(),
            member_pot_ids: vec![peer.clone(), bystander],
            project_id: None,
        },
    )
    .unwrap()
    .id;
    let dm_thread = threads::pot_dm(&conn, "alice", &actor, &peer).unwrap().id;
    let direct = threads::direct(&conn, "alice", &actor).unwrap().id;

    let observed = conn
        .create_session("node:repo", "node://node/o1", "node", "o1", "alice")
        .unwrap()
        .id;
    for occurrence in ["1", "2"] {
        observe::emit_session(
            &conn,
            &observed,
            observe::SessionCondition::RunFinished,
            occurrence,
            "UTC",
        )
        .unwrap();
    }
    let events: Vec<String> = conn
        .prepare("SELECT id FROM obs_events ORDER BY rowid")
        .unwrap()
        .query_map([], |r| r.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();

    let mut handovers = Vec::new();
    for work in ["w-1", "w-2"] {
        conn.execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at)
             VALUES(?1,'alice',?2,?1,'node:repo',?1,'p','m',0,0)",
            params![work, peer],
        )
        .unwrap();
        let proposed = handover::propose(
            &conn,
            "alice",
            NewHandover {
                from_pot_id: peer.clone(),
                to: To::Pot {
                    pot_id: actor.clone(),
                },
                items: Some(vec![ItemRef {
                    kind: ItemKind::Work,
                    r#ref: work.into(),
                }]),
                reason: String::new(),
            },
            ProposedBy::User,
        )
        .unwrap();
        handovers.push((proposed.id, proposed.revision));
    }
    drop(conn);
    World {
        app,
        _dir: dir,
        fake,
        actor,
        peer,
        context,
        group,
        dm_thread,
        direct,
        events: events.try_into().expect("two events"),
        handovers: handovers.try_into().expect("two handovers"),
        session: None,
    }
}

/// The user removes `pot_id` from the group.
fn remove_from_group(conn: &Connection, w: &World, pot_id: &str) {
    let group = threads::get(conn, "alice", &w.group).unwrap();
    let patch: threads::GroupPatch = serde_json::from_value(json!({
        "revision": group.revision,
        "memberPotIds": group.pots.iter().filter(|p| *p != pot_id).collect::<Vec<_>>(),
    }))
    .unwrap();
    threads::update_group(conn, "alice", &w.group, patch).unwrap();
}

fn revoke(conn: &mut Connection, w: &World, revoke: Revoke) {
    let pot_id = match revoke {
        Revoke::ReceiverRemovedFromGroup => return remove_from_group(conn, w, &w.peer),
        Revoke::ReceiverRule | Revoke::ReceiverArchived => &w.peer,
        _ => &w.actor,
    };
    let pot = read(conn, "alice", pot_id).unwrap();
    let state = match revoke {
        Revoke::Paused => Some(PotState::Paused),
        Revoke::Archived | Revoke::ReceiverArchived => Some(PotState::Archived),
        _ => None,
    };
    if let Some(state) = state {
        set_state(conn, "alice", pot_id, pot.revision, state).unwrap();
        return;
    }
    let mut permissions = pot.input.permissions;
    let mut models = None;
    match revoke {
        Revoke::Reach => {
            permissions.reach = Reach::Answer;
            permissions.observe.clear();
            permissions.work_locations.clear();
            let mut narrowed = pot.input.models;
            narrowed.work_models.clear();
            models = Some(narrowed);
        }
        Revoke::Scopes => permissions.observe.clear(),
        Revoke::Peer => permissions.dm.send_to.clear(),
        Revoke::ReadOnly => permissions.work_locations[0].access = Access::Read,
        Revoke::ReceiverRule => {
            permissions.dm.receive = DmRule::Selected;
            permissions.dm.receive_from.clear();
        }
        Revoke::Paused | Revoke::Archived | Revoke::ReceiverArchived => unreachable!(),
        Revoke::ReceiverRemovedFromGroup => unreachable!(),
    }
    update(
        conn,
        "alice",
        pot_id,
        PotPatch {
            revision: pot.revision,
            permissions: Some(permissions),
            models,
            ..Default::default()
        },
    )
    .unwrap();
}

fn opening(event: Option<&str>) -> work::Open {
    serde_json::from_value(json!({
        "workspaceId": "node:repo", "title": "Fix CI", "instruction": "Make the build green.",
        "eventId": event,
    }))
    .unwrap()
}

fn of<T>(result: ApiResult<T>) -> Outcome {
    match result {
        Ok(_) => Outcome::Allowed,
        Err(error) => Outcome::Refused(error.code),
    }
}

fn wake_state(conn: &Connection, id: &str) -> String {
    conn.query_row("SELECT state FROM pot_wakes WHERE id=?1", [id], |r| {
        r.get(0)
    })
    .unwrap()
}

fn newest_wake(conn: &Connection, pot: &str) -> String {
    conn.query_row(
        "SELECT id FROM pot_wakes WHERE pot_id=?1 ORDER BY rowid DESC LIMIT 1",
        [pot],
        |r| r.get(0),
    )
    .unwrap()
}

/// Claim the pot's next wake: delivered, refused (failed) or left waiting.
fn claim(conn: &Connection, pot: &str, wake: &str) -> Outcome {
    match runtime::claim_next(conn, "alice", pot, "UTC").unwrap() {
        Some(claimed) => {
            assert_eq!(claimed, wake);
            // Settle it so the next claim is not blocked by it.
            conn.execute(
                "UPDATE pot_wakes SET state='settled' WHERE id=?1",
                [&claimed],
            )
            .unwrap();
            Outcome::Allowed
        }
        None => match wake_state(conn, wake).as_str() {
            "failed" => Outcome::Failed,
            "queued" => Outcome::Waits,
            other => panic!("unexpected wake state {other}"),
        },
    }
}

fn send(w: &World, target: Target, mentions: Vec<String>) -> ApiResult<threads::Posted> {
    threads::post_pot(
        &w.app.db.lock(),
        "alice",
        &w.actor,
        target,
        "Ping",
        mentions,
        None,
    )
}

/// One attempt at the effect; `round` 0 is before the revocation, 1 after.
async fn attempt(w: &mut World, point: Point, round: usize) -> Outcome {
    match point {
        Point::OpenWork => of(work::open(&w.app, "alice", &w.actor, opening(None)).await),
        Point::EventDispatch => {
            let event = w.events[round].clone();
            of(work::open(&w.app, "alice", &w.actor, opening(Some(&event))).await)
        }
        Point::Instruct => {
            if round == 0 {
                let opened = work::open(&w.app, "alice", &w.actor, opening(None))
                    .await
                    .unwrap();
                w.session = Some(opened["work"]["sessionId"].as_str().unwrap().to_owned());
            }
            let session = w.session.clone().unwrap();
            match work::send(&w.app, "alice", &w.actor, &session, "Check again.").await {
                Ok(sent) => {
                    assert_eq!(sent["delivery"], "delivered");
                    Outcome::Allowed
                }
                Err(error) => Outcome::Refused(error.code),
            }
        }
        Point::Post => of(send(w, Target::Thread(&w.direct), vec![])),
        Point::DmToPot => of(send(w, Target::Pot(&w.peer), vec![])),
        Point::DmInThread => of(send(w, Target::Thread(&w.dm_thread), vec![])),
        Point::Mention => match send(w, Target::Thread(&w.group), vec![w.peer.clone()]) {
            Ok(posted) if posted.woken == [w.peer.clone()] => Outcome::Allowed,
            Ok(posted) => {
                assert!(posted.woken.is_empty() && posted.refused.is_empty());
                Outcome::NotWoken
            }
            Err(error) => Outcome::Refused(error.code),
        },
        Point::WakePot | Point::GroupWake => {
            let to_peer = |w: &World| {
                let posted = if point == Point::WakePot {
                    send(w, Target::Pot(&w.peer), vec![])
                } else {
                    send(w, Target::Thread(&w.group), vec![w.peer.clone()])
                };
                assert_eq!(posted.unwrap().woken, std::slice::from_ref(&w.peer));
            };
            if round == 0 {
                to_peer(w);
                let first = newest_wake(&w.app.db.lock(), &w.peer);
                assert_eq!(claim(&w.app.db.lock(), &w.peer, &first), Outcome::Allowed);
                // Queued while still allowed; delivered after the revocation.
                to_peer(w);
                return Outcome::Allowed;
            }
            let conn = w.app.db.lock();
            let queued = newest_wake(&conn, &w.peer);
            claim(&conn, &w.peer, &queued)
        }
        Point::ObserveEvent => {
            let conn = w.app.db.lock();
            let wake: String = conn
                .query_row(
                    "SELECT id FROM pot_wakes WHERE pot_id=?1 AND json_extract(details_json,'$.eventId')=?2",
                    params![w.actor, w.events[round]],
                    |r| r.get(0),
                )
                .unwrap();
            claim(&conn, &w.actor, &wake)
        }
        Point::ProposeHandover => {
            let parsed = ops::parse_op("pot.handover.propose", &json!({ "toPotId": w.peer }))
                .unwrap()
                .unwrap();
            of(ops::run_op(&w.app, &w.context, parsed).await)
        }
        Point::ApplyHandover => {
            let (id, revision) = w.handovers[round].clone();
            match handover::confirm(&mut w.app.db.lock(), "alice", &id, revision) {
                Ok((applied, _)) if applied.items[0].fit == Fit::Stop => Outcome::Stopped,
                Ok((applied, _)) => {
                    assert_eq!(applied.items[0].fit, Fit::Ok);
                    Outcome::Allowed
                }
                Err(error) => Outcome::Refused(error.code),
            }
        }
    }
}

fn refusals(conn: &Connection, pot: &str) -> i64 {
    conn.query_row(
        "SELECT count(*) FROM pot_activity WHERE pot_id=?1 AND kind='refused'",
        [pot],
        |r| r.get(0),
    )
    .unwrap()
}

/// What stays true after a refusal: work a pot opened stays open for the
/// user, a DM thread keeps its history, a refused wake does not block the
/// queue behind it.
fn after_refusal(w: &World, point: Point, outcome: Outcome) {
    let conn = w.app.db.lock();
    match point {
        // Refused before the Node was asked: only the first start reached it,
        // and the event's purpose is still free.
        Point::OpenWork | Point::EventDispatch => {
            assert_eq!(*w.fake.sessions_started(), 1);
            let claimed: i64 = conn
                .query_row(
                    "SELECT count(*) FROM obs_dispatches WHERE event_id=?1",
                    [&w.events[1]],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(claimed, 0);
        }
        Point::Instruct => {
            let session = w.session.as_deref().unwrap();
            let work_id: String = conn
                .query_row(
                    "SELECT id FROM pot_works WHERE session_id=?1 AND state='open'",
                    [session],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(
                work::take_over(&conn, "alice", &work_id)
                    .unwrap()
                    .session_id,
                session
            );
        }
        Point::DmInThread => {
            let history = threads::messages(&conn, "alice", &w.dm_thread, None).unwrap();
            assert_eq!(history.len(), 1, "the earlier message stays");
        }
        Point::WakePot | Point::GroupWake | Point::ObserveEvent if outcome == Outcome::Failed => {
            let pot = if point == Point::ObserveEvent {
                &w.actor
            } else {
                &w.peer
            };
            let thread = threads::direct(&conn, "alice", pot).unwrap();
            let next = runtime::enqueue(
                &conn,
                "alice",
                pot,
                runtime::NewWake {
                    source: runtime::Source::User,
                    thread_id: Some(&thread.id),
                    causal_root: None,
                    depth: 0,
                    from_pot: None,
                    caused_by: None,
                    purpose: Value::Null,
                    content: "Still there?",
                    details: json!({}),
                    trust: crate::pots::trust::Trust::Clean,
                },
            )
            .unwrap();
            assert_eq!(
                runtime::claim_next(&conn, "alice", pot, "UTC").unwrap(),
                Some(next)
            );
        }
        _ => {}
    }
}

#[tokio::test]
async fn every_effect_point_is_decided_on_the_current_permissions() {
    for point in POINTS {
        for revocation in REVOCATIONS {
            // A name that is not in the group is plain text: there is no
            // mention to decide.
            if point == Point::Mention && matches!(revocation, Revoke::ReceiverRemovedFromGroup) {
                continue;
            }
            let mut w = world();
            let cell = format!("{point:?} after {revocation:?}");
            assert_eq!(
                attempt(&mut w, point, 0).await,
                Outcome::Allowed,
                "{cell}: before"
            );
            revoke(&mut w.app.db.lock(), &w, revocation);
            let before = refusals(&w.app.db.lock(), &w.actor);
            let outcome = attempt(&mut w, point, 1).await;
            let want = expected(point, revocation);
            assert_eq!(outcome, want, "{cell}");
            let after = refusals(&w.app.db.lock(), &w.actor);
            assert_eq!(
                after - before,
                i64::from(recorded(point, outcome)),
                "{cell}: refusal recorded"
            );
            if want != Outcome::Allowed {
                after_refusal(&w, point, outcome);
            }
        }
    }
}

#[tokio::test]
async fn a_refused_event_wake_keeps_its_reason() {
    let w = world();
    revoke(&mut w.app.db.lock(), &w, Revoke::Scopes);
    let conn = w.app.db.lock();
    let wake = newest_wake(&conn, &w.actor);
    assert_eq!(claim(&conn, &w.actor, &wake), Outcome::Failed);
    let error: String = conn
        .query_row("SELECT error FROM pot_wakes WHERE id=?1", [&wake], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(error, "That event is no longer in your observe scopes");
}

#[tokio::test]
async fn a_refused_open_does_not_use_its_one_time_approval() {
    use super::super::approvals::{self, Answer, Decision as Choice};
    let w = world();
    let mut ask = opening(None);
    ask.provider = Some("oauth:openai-codex".into());
    ask.model = Some("claude-opus-5".into());
    let asked = work::open(&w.app, "alice", &w.actor, ask.clone())
        .await
        .unwrap();
    let approval = asked["approvalId"].as_str().unwrap().to_owned();
    approvals::answer(
        &mut w.app.db.lock(),
        "alice",
        &approval,
        Answer {
            answer: Choice::AllowOnce,
            reason: None,
            instruction_digest: Some(crate::util::sha256_hex("Make the build green.")),
        },
    )
    .unwrap();
    revoke(&mut w.app.db.lock(), &w, Revoke::ReadOnly);
    ask.approval_id = Some(approval.clone());
    let refused = work::open(&w.app, "alice", &w.actor, ask)
        .await
        .unwrap_err();
    assert_eq!(refused.code, "forbidden");
    let (state, used_at): (String, Option<i64>) = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT state, used_at FROM model_approvals WHERE id=?1",
            [&approval],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((state.as_str(), used_at), ("allowed_once", None));
    assert_eq!(*w.fake.sessions_started(), 0, "the Node was never asked");
}

/// What the user changes about a pot or its work before the pot reads the
/// work's status.
#[derive(Clone, Copy, Debug)]
enum Withdraw {
    TakeOver,
    Pause,
    Archive,
    ReachLowered,
    LocationRemoved,
    LocationReadOnly,
}

#[tokio::test]
async fn work_status_returns_only_the_run_state_once_the_pot_may_not_direct_that_work() {
    for withdrawn in [
        None,
        Some(Withdraw::TakeOver),
        Some(Withdraw::Pause),
        Some(Withdraw::Archive),
        Some(Withdraw::ReachLowered),
        Some(Withdraw::LocationRemoved),
        Some(Withdraw::LocationReadOnly),
    ] {
        let w = world();
        let opened = work::open(&w.app, "alice", &w.actor, opening(None))
            .await
            .unwrap();
        let session = opened["work"]["sessionId"].as_str().unwrap().to_owned();
        let work_id = opened["work"]["id"].as_str().unwrap().to_owned();
        w.fake.answer();
        if let Some(withdrawn) = withdrawn {
            let mut conn = w.app.db.lock();
            match withdrawn {
                Withdraw::TakeOver => {
                    work::take_over(&conn, "alice", &work_id).unwrap();
                }
                Withdraw::Pause => revoke(&mut conn, &w, Revoke::Paused),
                Withdraw::Archive => revoke(&mut conn, &w, Revoke::Archived),
                Withdraw::ReachLowered => revoke(&mut conn, &w, Revoke::Reach),
                Withdraw::LocationReadOnly => revoke(&mut conn, &w, Revoke::ReadOnly),
                Withdraw::LocationRemoved => {
                    let pot = read(&conn, "alice", &w.actor).unwrap();
                    let mut permissions = pot.input.permissions;
                    permissions.work_locations.clear();
                    update(
                        &mut conn,
                        "alice",
                        &w.actor,
                        PotPatch {
                            revision: pot.revision,
                            permissions: Some(permissions),
                            ..Default::default()
                        },
                    )
                    .unwrap();
                }
            }
        }
        let status = work::status(&w.app, "alice", &w.actor, &session, 0)
            .await
            .unwrap();
        let cell = format!("status after {withdrawn:?}");
        assert_eq!(status["run"], "over", "{cell}");
        assert_eq!(status["status"], "succeeded", "{cell}");
        if withdrawn.is_none() {
            assert_eq!(status["answer"], "Fixed the build.", "{cell}");
            assert_eq!(status["work"]["title"], "Fix CI", "{cell}");
        } else {
            assert!(status.get("answer").is_none(), "{cell}: {status}");
            assert!(status.get("failureReason").is_none(), "{cell}: {status}");
            assert!(!status.to_string().contains("Fixed the build."), "{cell}");
            assert!(status["work"].get("title").is_none(), "{cell}: {status}");
        }
    }
}

fn group_messages(w: &World) -> usize {
    threads::messages(&w.app.db.lock(), "alice", &w.group, None)
        .unwrap()
        .len()
}

#[tokio::test]
async fn a_pot_removed_from_a_group_posts_no_reply_into_it() {
    let w = world();
    let reply_to_mention = |text: &str| {
        let woken = send(&w, Target::Thread(&w.group), vec![w.peer.clone()])
            .unwrap()
            .woken;
        assert_eq!(woken, std::slice::from_ref(&w.peer));
        let conn = w.app.db.lock();
        let wake = newest_wake(&conn, &w.peer);
        assert_eq!(
            runtime::claim_next(&conn, "alice", &w.peer, "UTC").unwrap(),
            Some(wake.clone())
        );
        conn.execute(
            "UPDATE pot_wakes SET state='settled', reply=?2 WHERE id=?1",
            params![wake, text],
        )
        .unwrap();
        wake
    };
    // A member's reply is posted.
    let wake = reply_to_mention("Done.");
    let before = group_messages(&w);
    let posted = threads::post_reply(&w.app.db.lock(), &wake).unwrap();
    assert!(posted.is_some());
    assert_eq!(group_messages(&w), before + 1);

    // Claimed while a member, settled after the user removed the pot.
    let wake = reply_to_mention("Done again.");
    remove_from_group(&w.app.db.lock(), &w, &w.peer);
    let before = group_messages(&w);
    let refused = refusals(&w.app.db.lock(), &w.peer);
    assert!(
        threads::post_reply(&w.app.db.lock(), &wake)
            .unwrap()
            .is_none()
    );
    assert_eq!(group_messages(&w), before, "nothing is posted");
    assert_eq!(refusals(&w.app.db.lock(), &w.peer), refused + 1);
    // The reply stays on the wake for the user to see.
    let kept: String = w
        .app
        .db
        .lock()
        .query_row("SELECT reply FROM pot_wakes WHERE id=?1", [&wake], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(kept, "Done again.");
}

#[tokio::test]
async fn a_pot_removed_from_a_group_gets_none_of_the_users_queued_group_wakes() {
    let w = world();
    {
        let conn = w.app.db.lock();
        let posted = threads::post_user(
            &conn,
            "alice",
            &w.group,
            "Status?",
            vec![w.peer.clone()],
            false,
            "UTC",
        )
        .unwrap();
        assert_eq!(posted.woken, std::slice::from_ref(&w.peer));
    }
    let wake = newest_wake(&w.app.db.lock(), &w.peer);
    remove_from_group(&w.app.db.lock(), &w, &w.peer);
    assert_eq!(claim(&w.app.db.lock(), &w.peer, &wake), Outcome::Failed);
}
