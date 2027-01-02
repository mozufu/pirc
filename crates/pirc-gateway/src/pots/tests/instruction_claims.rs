//! Claiming a pot's instruction at the last point before it takes effect
//! (plans/security.md, Step 2): the work's agent asks `gate.instruction`
//! before it runs an instruction a pot sent, and the Gateway decides again
//! from the pot's current state.

use super::super::{instruction_claim, retire, work};
use super::*;
use crate::app::AppState;
use pirc_protocol::effect::{CLAIM_INSTRUCTION_OP, INSTRUCTION_REFUSED};
use rusqlite::params;
use serde_json::{Value, json};

/// What the user changes between the instruction's admission and its claim.
#[derive(Clone, Copy, Debug)]
enum Change {
    Nothing,
    TakeOver,
    Pause,
    Archive,
    DeletePot,
    ReachLowered,
    LocationRemoved,
    ReadOnly,
    /// A settings update that narrows nothing: the revision still moves.
    SettingsUpdate,
}

const CHANGES: [Change; 8] = [
    Change::TakeOver,
    Change::Pause,
    Change::Archive,
    Change::DeletePot,
    Change::ReachLowered,
    Change::LocationRemoved,
    Change::ReadOnly,
    Change::SettingsUpdate,
];

struct World {
    app: AppState,
    _dir: tempfile::TempDir,
    pot: String,
    /// The Node's id of the work session, as its agent asks with it.
    remote: String,
    session: String,
    work_id: String,
    /// The first instruction of the start, and a later one.
    first: String,
    later: String,
}

fn opening(thinking: Option<&str>) -> work::Open {
    serde_json::from_value(json!({
        "workspaceId": "node:repo", "title": "Fix CI", "instruction": "Make the build green.",
        "thinking": thinking,
    }))
    .unwrap()
}

async fn world() -> World {
    let (app, dir, _fake) = super::work::setup_for_dispatch();
    let pot = super::work::pot_for_dispatch(&app, "Tester");
    let opened = work::open(&app, "alice", &pot, opening(Some("high")))
        .await
        .unwrap();
    assert_eq!(opened["instruction"]["delivery"], "delivered");
    let session = opened["work"]["sessionId"].as_str().unwrap().to_owned();
    let sent = work::send(&app, "alice", &pot, &session, "Check the result.")
        .await
        .unwrap();
    World {
        pot,
        remote: "remote-1".into(),
        work_id: opened["work"]["id"].as_str().unwrap().to_owned(),
        first: opened["instruction"]["instructionId"]
            .as_str()
            .unwrap()
            .to_owned(),
        later: sent["instructionId"].as_str().unwrap().to_owned(),
        session,
        app,
        _dir: dir,
    }
}

impl World {
    /// The work's agent claims `instruction` with its own session.
    async fn claim(&self, instruction: &str) -> (u16, Value) {
        self.claim_as(&self.remote, instruction).await
    }

    async fn claim_as(&self, remote: &str, instruction: &str) -> (u16, Value) {
        crate::agent_ops::run(
            &self.app,
            "node",
            remote,
            CLAIM_INSTRUCTION_OP,
            json!({ "instructionId": instruction }),
        )
        .await
    }

    fn refusals(&self) -> i64 {
        self.app
            .db
            .lock()
            .query_row(
                "SELECT count(*) FROM pot_activity WHERE kind='refused'",
                [],
                |r| r.get(0),
            )
            .unwrap()
    }

    fn row(&self, instruction: &str) -> (Option<i64>, Option<String>) {
        self.app
            .db
            .lock()
            .query_row(
                "SELECT claimed_at, claim_refusal FROM pot_work_instructions WHERE id=?1",
                [instruction],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap()
    }

    fn apply(&self, change: Change) {
        let mut conn = self.app.db.lock();
        let pot = read(&conn, "alice", &self.pot).unwrap();
        match change {
            Change::Nothing => {}
            Change::TakeOver => {
                work::take_over(&conn, "alice", &self.work_id).unwrap();
            }
            Change::Pause => {
                set_state(
                    &mut conn,
                    "alice",
                    &self.pot,
                    pot.revision,
                    PotState::Paused,
                )
                .unwrap();
            }
            Change::Archive => {
                set_state(
                    &mut conn,
                    "alice",
                    &self.pot,
                    pot.revision,
                    PotState::Archived,
                )
                .unwrap();
            }
            Change::DeletePot => {
                let targets = retire::to_nobody(&conn, "alice", &self.pot);
                retire::retire_for_good(
                    &mut conn,
                    "alice",
                    &self.pot,
                    retire::Retire {
                        mode: retire::Mode::Delete,
                        revision: pot.revision,
                        targets,
                    },
                )
                .unwrap();
            }
            Change::ReachLowered | Change::LocationRemoved | Change::ReadOnly => {
                let mut permissions = pot.input.permissions;
                let mut models = None;
                match change {
                    Change::ReachLowered => {
                        permissions.reach = Reach::Observe;
                        permissions.work_locations.clear();
                        let mut narrowed = pot.input.models;
                        narrowed.work_models.clear();
                        models = Some(narrowed);
                    }
                    Change::LocationRemoved => permissions.work_locations.clear(),
                    _ => permissions.work_locations[0].access = Access::Read,
                }
                update(
                    &mut conn,
                    "alice",
                    &self.pot,
                    PotPatch {
                        revision: pot.revision,
                        permissions: Some(permissions),
                        models,
                        ..Default::default()
                    },
                )
                .unwrap();
            }
            Change::SettingsUpdate => {
                let mut profile = pot.input.profile;
                profile.personality = "Calm, exact and brief.".into();
                update(
                    &mut conn,
                    "alice",
                    &self.pot,
                    PotPatch {
                        revision: pot.revision,
                        profile: Some(profile),
                        ..Default::default()
                    },
                )
                .unwrap();
            }
        }
    }
}

fn refused(answer: &(u16, Value)) -> bool {
    answer.0 == 403 && answer.1["error"]["code"] == INSTRUCTION_REFUSED
}

#[tokio::test]
async fn an_untouched_instruction_is_claimed_once_with_its_admitted_settings() {
    let w = world().await;
    let (status, answer) = w.claim(&w.first).await;
    assert_eq!(status, 200, "{answer}");
    assert_eq!(
        answer["result"],
        json!({
            "claimed": true,
            "model": { "provider": "oauth:openai-codex", "id": "claude-fable-5" },
            "thinking": "high",
        })
    );
    assert!(w.row(&w.first).0.is_some());
    // The same instruction is never claimed twice: a lost answer is not
    // retried as a new effect.
    let again = w.claim(&w.first).await;
    assert!(refused(&again), "{again:?}");
    // A later instruction is its own claim and brings no settings.
    let (status, answer) = w.claim(&w.later).await;
    assert_eq!(status, 200);
    assert_eq!(answer["result"], json!({ "claimed": true }));
    // A claim that wins does not stand for the next one: the work is taken
    // over after the first claim, and the later instruction is refused.
    let w = world().await;
    assert_eq!(w.claim(&w.first).await.0, 200);
    w.apply(Change::TakeOver);
    assert!(refused(&w.claim(&w.later).await));
}

#[tokio::test]
async fn a_claim_after_each_kind_of_revocation_is_refused_and_recorded() {
    for change in CHANGES {
        let w = world().await;
        let before = w.refusals();
        w.apply(change);
        for instruction in [&w.first, &w.later] {
            let answer = w.claim(instruction).await;
            assert!(refused(&answer), "{change:?}: {answer:?}");
        }
        let deleted = matches!(change, Change::DeletePot);
        if deleted {
            // The instruction left with its pot; nothing is left to record.
            let rows: i64 = w
                .app
                .db
                .lock()
                .query_row("SELECT count(*) FROM pot_work_instructions", [], |r| {
                    r.get(0)
                })
                .unwrap();
            assert_eq!(rows, 0, "a deleted pot's instructions are gone");
            continue;
        }
        let (claimed, why) = w.row(&w.first);
        assert!(claimed.is_none(), "{change:?}");
        assert!(why.is_some(), "{change:?}: the refusal is recorded");
        assert_eq!(w.refusals(), before + 2, "{change:?}: one record each");
        // A refusal is final, and a second one records nothing more.
        assert!(refused(&w.claim(&w.first).await));
        assert_eq!(w.refusals(), before + 2, "{change:?}");
    }
}

/// The pot's own thinking level and review interval are settings of its
/// runtime, not of its permissions: an instruction admitted before the pot
/// changed them is still claimed, and a settings update by the user ends it.
#[tokio::test]
async fn an_admitted_instruction_is_claimed_after_the_pot_changes_its_own_settings() {
    let w = world().await;
    let revision = read(&w.app.db.lock(), "alice", &w.pot).unwrap().revision;
    {
        let conn = w.app.db.lock();
        super::super::autonomy::set_thinking(&conn, "alice", &w.pot, "low", "a quick task")
            .unwrap();
        super::super::autonomy::set_autonomy(
            &conn,
            "alice",
            &w.pot,
            None,
            "quiet",
            &super::super::combination::Fixed::of(None),
        )
        .unwrap();
    }
    assert_eq!(
        read(&w.app.db.lock(), "alice", &w.pot).unwrap().revision,
        revision
    );
    let (status, answer) = w.claim(&w.first).await;
    assert_eq!(status, 200, "{answer}");
    assert_eq!(answer["result"]["claimed"], true);
    assert_eq!(w.claim(&w.later).await.0, 200);

    // The same instructions, with a settings update by the user instead.
    let w = world().await;
    w.apply(Change::SettingsUpdate);
    assert!(refused(&w.claim(&w.first).await));
    assert!(refused(&w.claim(&w.later).await));
}

/// An instruction is claimed only for the pot that sent it: work handed over
/// to another pot at the very same revision is no longer the sender's, and
/// what the new pot sends into it is its own to claim.
#[tokio::test]
async fn an_instruction_is_claimed_only_while_the_work_is_still_the_senders() {
    use super::super::handover::{self, ItemKind, ItemRef, NewHandover, ProposedBy, To};
    let w = world().await;
    let helper = super::work::pot_for_dispatch(&w.app, "Helper");
    {
        let conn = w.app.db.lock();
        let sender = read(&conn, "alice", &w.pot).unwrap();
        assert_eq!(
            sender.revision,
            read(&conn, "alice", &helper).unwrap().revision,
            "both pots are at the same revision"
        );
        let sent: Option<String> = conn
            .query_row(
                "SELECT sender_pot_id FROM pot_work_instructions WHERE id=?1",
                [&w.first],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(sent.as_deref(), Some(w.pot.as_str()));
    }
    // A work-only handover moves no revision.
    {
        let mut conn = w.app.db.lock();
        let proposed = handover::propose(
            &conn,
            "alice",
            NewHandover {
                from_pot_id: w.pot.clone(),
                to: To::Pot {
                    pot_id: helper.clone(),
                },
                items: Some(vec![ItemRef {
                    kind: ItemKind::Work,
                    r#ref: w.work_id.clone(),
                }]),
                reason: String::new(),
            },
            ProposedBy::User,
        )
        .unwrap();
        handover::confirm(&mut conn, "alice", &proposed.id, proposed.revision).unwrap();
        let owner: String = conn
            .query_row(
                "SELECT pot_id FROM pot_works WHERE id=?1",
                [&w.work_id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(owner, helper, "the work is the helper's now");
        assert_eq!(
            read(&conn, "alice", &w.pot).unwrap().revision,
            read(&conn, "alice", &helper).unwrap().revision,
            "the revisions still agree"
        );
    }
    // The sender's queued instructions are refused, and the sender is told.
    for instruction in [&w.first, &w.later] {
        let answer = w.claim(instruction).await;
        assert!(refused(&answer), "{answer:?}");
        assert!(answer.1.to_string().contains("no longer that pot's"));
        assert!(w.row(instruction).0.is_none());
    }
    let told: i64 = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT count(*) FROM pot_activity WHERE kind='refused' AND pot_id=?1",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(told, 2);
    // What the helper sends into the work is claimed.
    let sent = work::send(&w.app, "alice", &helper, &w.session, "Take it from here.")
        .await
        .unwrap();
    assert_eq!(sent["delivery"], "delivered", "{sent}");
    let own = sent["instructionId"].as_str().unwrap();
    let (status, answer) = w.claim(own).await;
    assert_eq!(status, 200, "{answer}");
    assert_eq!(answer["result"]["claimed"], true);
}

/// An instruction with no recorded sender (admitted before senders were
/// recorded) is never claimed, at any revision.
#[tokio::test]
async fn an_instruction_without_a_recorded_sender_is_never_claimed() {
    let w = world().await;
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_work_instructions SET sender_pot_id=NULL WHERE id=?1",
            params![w.later],
        )
        .unwrap();
    let answer = w.claim(&w.later).await;
    assert!(refused(&answer), "{answer:?}");
    assert!(answer.1.to_string().contains("no record of the pot"));
    // Another instruction of the work, which has its sender, is unaffected.
    assert_eq!(w.claim(&w.first).await.0, 200);
}

/// The work of a deleted pot stays open and under the gate, but nothing the
/// pot sent into it can be claimed any more: its instructions left with it.
#[tokio::test]
async fn a_deleted_pots_work_is_kept_under_the_gate_and_its_instructions_are_not_claimed() {
    let w = world().await;
    w.apply(Change::DeletePot);
    for instruction in [&w.first, &w.later] {
        let answer = w.claim(instruction).await;
        assert!(refused(&answer), "{answer:?}");
    }
    let conn = w.app.db.lock();
    let kept: i64 = conn
        .query_row(
            "SELECT count(*) FROM pot_work_tombstones WHERE session_id=?1",
            [&w.session],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(kept, 1);
    let instructions: i64 = conn
        .query_row("SELECT count(*) FROM pot_work_instructions", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(instructions, 0);
}

#[tokio::test]
async fn a_refusal_names_why_in_the_pots_activity() {
    let w = world().await;
    w.apply(Change::TakeOver);
    assert!(refused(&w.claim(&w.first).await));
    let summary: String = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT summary FROM pot_activity WHERE kind='refused' ORDER BY rowid DESC LIMIT 1",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert!(
        summary.contains("was not run") && summary.contains("took this work over"),
        "{summary}"
    );
}

#[tokio::test]
async fn only_the_asking_work_session_of_the_owner_can_claim() {
    let w = world().await;
    // Another work session of the same pot.
    let other = work::open(&w.app, "alice", &w.pot, opening(None))
        .await
        .unwrap();
    assert_eq!(other["state"], "started");
    let answer = w.claim_as("remote-2", &w.first).await;
    assert!(refused(&answer), "{answer:?}");
    // That asks nothing of the instruction: its own session can still claim.
    assert!(w.row(&w.first).1.is_none());
    assert_eq!(w.claim(&w.first).await.0, 200);
    // Another owner's session may not use it either.
    let foreign = {
        let conn = w.app.db.lock();
        instruction_claim::claim(&conn, "bob", &w.session, &w.later).unwrap_err()
    };
    assert_eq!(foreign.code, INSTRUCTION_REFUSED);
    // Unknown and malformed claims are refused.
    assert!(refused(&w.claim("instr_missing").await));
    let (status, answer) = crate::agent_ops::run(
        &w.app,
        "node",
        &w.remote,
        CLAIM_INSTRUCTION_OP,
        json!({ "instructionId": "" }),
    )
    .await;
    assert_eq!(
        (status, &answer["error"]["code"]),
        (400, &json!("invalid_input"))
    );
    let (status, _) = crate::agent_ops::run(
        &w.app,
        "node",
        &w.remote,
        CLAIM_INSTRUCTION_OP,
        json!({ "instructionId": &w.later, "extra": 1 }),
    )
    .await;
    assert_eq!(status, 400);
    assert!(w.row(&w.later).0.is_none());
}

#[tokio::test]
async fn an_instruction_without_a_revision_can_never_be_claimed() {
    let w = world().await;
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_work_instructions SET pot_revision=NULL WHERE id=?1",
            params![w.first],
        )
        .unwrap();
    assert!(refused(&w.claim(&w.first).await));
    assert!(w.row(&w.first).1.is_some());
}

#[tokio::test]
async fn a_model_the_pot_no_longer_has_is_refused_at_the_same_revision() {
    let w = world().await;
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_work_instructions SET model='claude-unlisted' WHERE id=?1",
            params![w.first],
        )
        .unwrap();
    assert!(refused(&w.claim(&w.first).await));
}

/// The model of a first instruction is checked at its claim against what the
/// pot holds then, even at the revision it was admitted at.
#[tokio::test]
async fn a_first_instruction_runs_only_on_a_model_the_pot_still_starts_directly() {
    for (cell, edit) in [
        (
            "removed",
            "DELETE FROM pot_work_models WHERE pot_id=?1 AND model='claude-fable-5'",
        ),
        (
            "changed to ask",
            "UPDATE pot_work_models SET mode='ask' WHERE pot_id=?1 AND model='claude-fable-5'",
        ),
    ] {
        let w = world().await;
        let revision = read(&w.app.db.lock(), "alice", &w.pot).unwrap().revision;
        let changed = w.app.db.lock().execute(edit, params![w.pot]).unwrap();
        assert_eq!(changed, 1, "{cell}");
        assert_eq!(
            read(&w.app.db.lock(), "alice", &w.pot).unwrap().revision,
            revision
        );
        let answer = w.claim(&w.first).await;
        assert!(refused(&answer), "{cell}: {answer:?}");
        assert!(answer.1.to_string().contains("starts directly"), "{cell}");
        assert!(w.row(&w.first).0.is_none(), "{cell}");
        assert_eq!(w.refusals(), 1, "{cell}: the pot is told");
        // A later instruction brings no model: it is decided on the pot's
        // permissions as before.
        assert_eq!(w.claim(&w.later).await.0, 200, "{cell}");
    }
}

#[tokio::test]
async fn a_first_instruction_of_an_approved_ask_start_is_claimed_and_ends_with_the_model() {
    use super::super::approvals;
    let (app, _dir, _fake) = super::work::setup_for_dispatch();
    let pot = super::work::pot_for_dispatch(&app, "Tester");
    let mut ask = opening(None);
    ask.provider = Some("oauth:openai-codex".into());
    ask.model = Some("claude-opus-5".into());
    let asked = work::open(&app, "alice", &pot, ask.clone()).await.unwrap();
    let approval = asked["approvalId"].as_str().unwrap().to_owned();
    approvals::answer(
        &mut app.db.lock(),
        "alice",
        &approval,
        approvals::Answer {
            answer: approvals::Decision::AllowOnce,
            reason: None,
            instruction_digest: Some(crate::util::sha256_hex("Make the build green.")),
        },
    )
    .unwrap();
    ask.approval_id = Some(approval);
    let opened = work::open(&app, "alice", &pot, ask).await.unwrap();
    assert_eq!(opened["instruction"]["delivery"], "delivered");
    let first = opened["instruction"]["instructionId"].as_str().unwrap();
    let claim = |instruction: &str| {
        crate::agent_ops::run(
            &app,
            "node",
            "remote-1",
            CLAIM_INSTRUCTION_OP,
            json!({ "instructionId": instruction }),
        )
    };
    let (status, answer) = claim(first).await;
    assert_eq!(status, 200, "{answer}");
    assert_eq!(answer["result"]["model"]["id"], "claude-opus-5");
}

#[tokio::test]
async fn an_instruction_the_node_never_accepted_is_not_claimed() {
    let w = world().await;
    w.app
        .db
        .lock()
        .execute(
            "UPDATE pot_work_instructions SET state='refused' WHERE id=?1",
            params![w.first],
        )
        .unwrap();
    assert!(refused(&w.claim(&w.first).await));
}

#[tokio::test]
async fn the_untouched_case_is_the_baseline_of_the_table() {
    let w = world().await;
    w.apply(Change::Nothing);
    assert_eq!(w.claim(&w.later).await.0, 200);
    assert_eq!(w.refusals(), 0);
}

#[tokio::test]
async fn an_admitted_instruction_records_the_revision_and_the_model_it_was_admitted_with() {
    let w = world().await;
    let conn = w.app.db.lock();
    let revision = read(&conn, "alice", &w.pot).unwrap().revision;
    let (recorded, provider, model, thinking): (
        i64,
        Option<String>,
        Option<String>,
        Option<String>,
    ) = conn
        .query_row(
            "SELECT pot_revision, provider, model, thinking FROM pot_work_instructions WHERE id=?1",
            [&w.first],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .unwrap();
    assert_eq!(recorded, revision);
    assert_eq!(
        (provider.as_deref(), model.as_deref(), thinking.as_deref()),
        (
            Some("oauth:openai-codex"),
            Some("claude-fable-5"),
            Some("high")
        )
    );
    let (provider, model): (Option<String>, Option<String>) = conn
        .query_row(
            "SELECT provider, model FROM pot_work_instructions WHERE id=?1",
            [&w.later],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!((provider, model), (None, None));
}
