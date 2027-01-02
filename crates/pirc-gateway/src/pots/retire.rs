//! Archive and delete (plans/pots.md, Handover, pause, archive, delete).
//!
//! First each item the pot holds gets a target (another pot, the user, or
//! none) and the preview shows what moves, what stops and what is kept. What a
//! receiver cannot take is listed there and refuses the retirement until the
//! user ends it or picks another, and a group gets a new host first. Then,
//! in order: hand over, drop what has no target, fail the queued wakes, and
//! archive, or put the pot in the trash (`trash.rs`). Restoring it does not
//! take handed-over items back.
//!
//! A pot that is removed for good takes its conversation with the user with
//! it. Its activity, its messages in groups and its threads with other pots
//! keep its name and its look (a creature or solid colour; a picture falls
//! back to the default creature, and its pictures are released) until the
//! owner's activity retention removes them.

use super::activity_text::Text;
use std::collections::BTreeMap;

use rusqlite::{Connection, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::activity::{self, Counterpart, Entry, Kind};
use super::handover::{self, Held, ItemKind, ItemRef, NewHandover, ProposedBy, To};
use super::store::{self, PotState};
use crate::error::{ApiError, ApiResult};
use crate::util::now_ms;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Mode {
    Archive,
    Delete,
}

/// Where one held item goes.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(
    tag = "kind",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum Target {
    Pot { pot_id: String },
    User,
    None,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ItemTarget {
    pub kind: ItemKind,
    pub r#ref: String,
    pub to: Target,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Plan {
    pub mode: Mode,
    /// Items without a target go nowhere.
    #[serde(default)]
    pub targets: Vec<ItemTarget>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Retire {
    pub mode: Mode,
    pub revision: i64,
    /// Names every reminder, work and hosted group the pot holds.
    #[serde(default)]
    pub targets: Vec<ItemTarget>,
}

fn target_of<'a>(targets: &'a [ItemTarget], item: &Held) -> &'a Target {
    targets
        .iter()
        .find(|t| t.kind == item.kind && t.r#ref == item.r#ref)
        .map_or(&Target::None, |t| &t.to)
}

fn check_targets(held: &[Held], targets: &[ItemTarget]) -> ApiResult<()> {
    for target in targets {
        if !held
            .iter()
            .any(|h| h.kind == target.kind && h.r#ref == target.r#ref)
        {
            return Err(ApiError::new(
                400,
                "invalid_input",
                "Targets must name what the pot holds",
            ));
        }
    }
    Ok(())
}

/// Whether an item goes to nobody: it has no target, or the user is its
/// target and only a work can go to the user.
fn ends(item: &Held, target: &Target) -> bool {
    match target {
        Target::None => true,
        Target::User => item.kind != ItemKind::Work,
        Target::Pot { .. } => false,
    }
}

/// Whether the group has a pot that could host it instead of `pot_id`.
fn another_member(conn: &Connection, thread_id: &str, pot_id: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM thread_members m JOIN pots p ON p.id=m.pot_id
          WHERE m.thread_id=?1 AND m.pot_id<>?2 AND p.state<>'archived')",
        params![thread_id, pot_id],
        |r| r.get(0),
    )?)
}

/// Why a group cannot lose its host with nobody taking over.
const NEEDS_HOST: &str = "Choose a new host for the group first";

/// The refusal of a retirement that would leave items behind.
fn cannot_hand_over(items: &[(String, String)]) -> ApiError {
    let lines: Vec<String> = items
        .iter()
        .map(|(label, reason)| format!("{label}: {reason}"))
        .collect();
    ApiError::new(
        409,
        "cannot_hand_over",
        format!("Not everything can be handed over. {}", lines.join("; ")),
    )
}

/// The request names everything it retires the pot with. A reminder, a work or
/// a group can appear without the pot's revision changing, so one the user has
/// not seen is shown first. A responsibility cannot.
fn check_seen(held: &[Held], targets: &[ItemTarget]) -> ApiResult<()> {
    let unseen = held.iter().any(|item| {
        item.kind != ItemKind::Responsibility
            && !targets
                .iter()
                .any(|t| t.kind == item.kind && t.r#ref == item.r#ref)
    });
    if unseen {
        return Err(ApiError::new(
            409,
            "held_changed",
            "What the pot holds has changed; check the list again",
        ));
    }
    Ok(())
}

/// What happens to an item that goes nowhere.
fn dropped(item: &Held, mode: Mode) -> &'static str {
    match (item.kind, mode) {
        (ItemKind::Responsibility, Mode::Archive) => "stays with the archived pot",
        (ItemKind::Responsibility | ItemKind::Reminder, Mode::Delete) => {
            "goes to the trash with it"
        }
        (ItemKind::Reminder, Mode::Archive) => "is cancelled",
        (ItemKind::Work, _) => "goes on without a pot; you take it over",
        (ItemKind::GroupHost, _) => "the group has no host",
    }
}

/// The preview: each item's fit at its target, what stops, what is kept.
pub fn preview(conn: &Connection, owner: &str, pot_id: &str, plan: &Plan) -> ApiResult<Value> {
    let pot = store::read(conn, owner, pot_id)?;
    let held = handover::held(conn, owner, pot_id)?;
    check_targets(&held, &plan.targets)?;
    let mut items = Vec::new();
    let mut blocked = Vec::new();
    let mut groups: BTreeMap<String, (To, Vec<ItemRef>)> = BTreeMap::new();
    for item in &held {
        let target = target_of(&plan.targets, item);
        if ends(item, target) {
            let mut reason = dropped(item, plan.mode);
            if item.kind == ItemKind::GroupHost && another_member(conn, &item.r#ref, pot_id)? {
                reason = NEEDS_HOST;
                blocked.push(json!({
                    "kind": item.kind, "ref": item.r#ref, "label": item.label, "reason": reason,
                }));
            }
            items.push(json!({
                "kind": item.kind, "ref": item.r#ref, "label": item.label,
                "to": target, "fit": "stop", "reason": reason,
            }));
        } else {
            let to = match target {
                Target::Pot { pot_id } => To::Pot {
                    pot_id: pot_id.clone(),
                },
                _ => To::User,
            };
            let key = serde_json::to_string(&to).expect("targets serialize");
            groups
                .entry(key)
                .or_insert_with(|| (to, Vec::new()))
                .1
                .push(ItemRef {
                    kind: item.kind,
                    r#ref: item.r#ref.clone(),
                });
        }
    }
    // Retiring ends every consent of the pot, and a responsibility changes its
    // receiver enough to end the receiver's too.
    let mut consents = super::consents::open(conn, pot_id)?;
    // Fits come from a handover proposal that is never saved.
    let sp = conn.unchecked_transaction()?;
    for (to, refs) in groups.into_values() {
        let proposed = handover::propose(
            &sp,
            owner,
            NewHandover {
                from_pot_id: pot_id.to_owned(),
                to: to.clone(),
                items: Some(refs),
                reason: String::new(),
            },
            ProposedBy::User,
        )?;
        consents.extend(proposed.consents.into_iter().filter(|c| c.pot_id != pot_id));
        for item in proposed.items {
            if item.fit == handover::Fit::Stop {
                blocked.push(json!({
                    "kind": item.kind, "ref": item.r#ref, "label": item.label,
                    "reason": item.reason,
                }));
            }
            items.push(json!({
                "kind": item.kind, "ref": item.r#ref, "label": item.label,
                "to": to, "fit": item.fit, "reason": item.reason,
            }));
        }
    }
    sp.rollback()?;
    let queued: i64 = conn.query_row(
        "SELECT count(*) FROM pot_wakes WHERE pot_id=?1 AND state='queued'",
        [pot_id],
        |r| r.get(0),
    )?;
    let mut stops = vec![format!("{queued} waiting messages and events are dropped")];
    let mut kept = Vec::new();
    match plan.mode {
        Mode::Archive => {
            kept.push("Its activity and its messages in threads, with its name and look, until your retention removes them".to_owned());
            stops.push(format!(
                "{} takes no wakes and does nothing until restored",
                pot.input.profile.name
            ));
            kept.push("Its personality, settings and memory; restoring does not take handed-over items back".to_owned());
        }
        Mode::Delete => {
            stops.push(format!(
                "{} stops at once and goes to the trash",
                pot.input.profile.name
            ));
            kept.push(format!(
                "Its conversation, memory, personality and settings, for {} days in the trash",
                crate::trash::KEEP_DAYS
            ));
            kept.push("Its activity and its messages in groups, with its name and look, until your retention removes them".to_owned());
        }
    }
    Ok(
        json!({ "mode": plan.mode, "revision": pot.revision, "items": items, "stops": stops,
            "kept": kept, "blocked": blocked, "consents": consents }),
    )
}

/// What retiring did, and what to do once the transaction is committed.
#[derive(Debug)]
pub struct Retired {
    pub result: Value,
    /// Pots that received items, to kick.
    pub woken: Vec<String>,
}

/// Apply a retire plan in one transaction. A deleted pot goes to the trash,
/// from where it comes back paused, or is removed for good ([`remove`]).
pub fn retire(
    conn: &mut Connection,
    owner: &str,
    pot_id: &str,
    input: Retire,
    device: Option<&str>,
) -> ApiResult<Retired> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let pot = store::read(&tx, owner, pot_id)?;
    if pot.revision != input.revision {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            "The pot changed; read it again",
        ));
    }
    if pot.state == PotState::Archived && input.mode == Mode::Archive {
        return Err(ApiError::new(
            409,
            "invalid_transition",
            "The pot is already archived",
        ));
    }
    let held = handover::held(&tx, owner, pot_id)?;
    check_targets(&held, &input.targets)?;
    check_seen(&held, &input.targets)?;
    // 1. Hand over, one handover per receiver.
    let mut groups: BTreeMap<String, (To, Vec<ItemRef>)> = BTreeMap::new();
    let mut nowhere = Vec::new();
    for item in &held {
        match target_of(&input.targets, item) {
            target if ends(item, target) => {
                if item.kind == ItemKind::GroupHost && another_member(&tx, &item.r#ref, pot_id)? {
                    return Err(cannot_hand_over(&[(
                        item.label.clone(),
                        NEEDS_HOST.to_owned(),
                    )]));
                }
                nowhere.push(item.clone());
            }
            target => {
                let to = match target {
                    Target::Pot { pot_id } => To::Pot {
                        pot_id: pot_id.clone(),
                    },
                    _ => To::User,
                };
                let key = serde_json::to_string(&to).expect("targets serialize");
                groups
                    .entry(key)
                    .or_insert_with(|| (to, Vec::new()))
                    .1
                    .push(ItemRef {
                        kind: item.kind,
                        r#ref: item.r#ref.clone(),
                    });
            }
        }
    }
    let mut handovers = Vec::new();
    let mut woken = Vec::new();
    for (to, refs) in groups.into_values() {
        let proposed = handover::propose(
            &tx,
            owner,
            NewHandover {
                from_pot_id: pot_id.to_owned(),
                to,
                items: Some(refs),
                reason: String::new(),
            },
            ProposedBy::User,
        )?;
        let (applied, kick) = handover::apply(&tx, owner, &proposed.id, proposed.revision)?;
        // Nothing stays behind unseen: the whole retirement is undone.
        let left: Vec<(String, String)> = applied
            .items
            .iter()
            .filter(|item| item.fit == handover::Fit::Stop)
            .map(|item| (item.label.clone(), item.reason.clone().unwrap_or_default()))
            .collect();
        if !left.is_empty() {
            return Err(cannot_hand_over(&left));
        }
        handovers.push(applied);
        woken.extend(kick);
    }
    // 2. What has no target.
    for item in &nowhere {
        match item.kind {
            ItemKind::Responsibility => {}
            // It comes back with the pot; none is delivered meanwhile.
            ItemKind::Reminder if input.mode == Mode::Delete => {}
            ItemKind::Reminder => {
                tx.execute(
                    "DELETE FROM pot_reminders WHERE id=?1 AND pot_id=?2",
                    params![item.r#ref, pot_id],
                )?;
            }
            ItemKind::Work => {
                tx.execute(
                    "UPDATE pot_works SET state='taken_over', updated_at=?2 WHERE id=?1",
                    params![item.r#ref, now_ms()],
                )?;
                super::observe::release_work(&tx, &item.r#ref)?;
            }
            ItemKind::GroupHost => {
                tx.execute(
                    "UPDATE threads SET host_pot_id=NULL WHERE id=?1 AND host_pot_id=?2",
                    params![item.r#ref, pot_id],
                )?;
            }
        }
    }
    // 3. Nothing more reaches it.
    let why = match input.mode {
        Mode::Archive => "The pot was archived",
        Mode::Delete => "The pot was deleted",
    };
    tx.execute(
        "UPDATE pot_wakes SET state='failed', error=?2, settled_at=?3 WHERE pot_id=?1 AND state='queued'",
        params![pot_id, why, now_ms()],
    )?;
    let name = pot.input.profile.name.clone();
    let result = match input.mode {
        Mode::Archive => {
            tx.execute(
                "UPDATE pots SET state='archived', revision=revision+1, updated_at=?2 WHERE id=?1",
                params![pot_id, now_ms()],
            )?;
            activity::log(
                &tx,
                owner,
                pot_id,
                Entry::new(Kind::Archived, Text::Archived { name: name.clone() })
                    .toward(Counterpart::User),
            )?;
            json!({ "pot": store::read(&tx, owner, pot_id)?, "handovers": handovers })
        }
        Mode::Delete => {
            // What it is doing ends here, whatever still comes of it.
            tx.execute(
                "UPDATE pot_wakes SET state='settled',stop_state='stopped',reply=NULL,error=NULL,
                   settled_at=?2,stop_requested_at=COALESCE(stop_requested_at,?2)
                 WHERE pot_id=?1 AND state IN ('delivering','delivered')",
                params![pot_id, now_ms()],
            )?;
            // Its approvals end with the revision, as an archived pot's do.
            tx.execute(
                "UPDATE pots SET state='archived', revision=revision+1, updated_at=?2 WHERE id=?1",
                params![pot_id, now_ms()],
            )?;
            crate::trash::put(
                &tx,
                crate::trash::By { owner, device },
                crate::trash::Kind::Pot,
                pot_id,
                false,
            )?;
            json!({ "deleted": true, "handovers": handovers })
        }
    };
    tx.commit()?;
    Ok(Retired { result, woken })
}

/// What is left to do once a pot is gone.
#[derive(Debug)]
pub struct Removed {
    /// Its sessions, to delete on their nodes.
    pub sessions: Vec<String>,
    /// The pot kept its browser logins: its Nodes remove the kept profile.
    pub kept_browser_logins: bool,
}

/// Remove a pot for good. What outlives it keeps its name and its look.
pub fn remove(conn: &mut Connection, owner: &str, pot_id: &str) -> ApiResult<Removed> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let pot = store::read_any(&tx, owner, pot_id)?;
    let past_sessions = super::trust::past_sessions(&tx, pot_id)?;
    let name = pot.input.profile.name.clone();
    // Its files are removed by their Node, which is asked until it confirms.
    for session in pot.session_id.iter().chain(&past_sessions) {
        super::cleanup::queue(&tx, owner, session, None)?;
    }
    tx.execute(
        "DELETE FROM threads WHERE owner_user=?2 AND kind='direct' AND pot_a=?1",
        params![pot_id, owner],
    )?;
    // What outlives the pot keeps its name.
    tx.execute(
        "UPDATE messages SET author_name=?2 WHERE author_kind='pot' AND author_id=?1",
        params![pot_id, name],
    )?;
    tx.execute(
        "UPDATE threads SET name=COALESCE(NULLIF(name,''), ?2) WHERE kind='pot_dm' AND (pot_a=?1 OR pot_b=?1)",
        params![pot_id, format!("{name} (deleted)")],
    )?;
    // Work that is still open stays open for the user (P25), under
    // the gate: its record outlives the pot's rows.
    super::tombstone::keep_works_of(&tx, owner, pot_id, &name)?;
    // Handovers to it keep saying who received, or would have.
    tx.execute(
        "UPDATE pot_handovers SET to_name=?2 WHERE to_pot_id=?1",
        params![pot_id, name],
    )?;
    // A notification it wrote in keeps its name, not its note.
    super::observe::keep_noter_name(&tx, pot_id, &name)?;
    // The history keeps its look (a picture as the default creature)
    // beside its name; the pictures go with the pot.
    super::appearance::retain(&tx, owner, pot_id)?;
    // Other pots still waiting under a root this pot started keep it:
    // it passes to one of them instead of going with the pot.
    tx.execute(
        "UPDATE causal_roots SET initiator_pot=(
             SELECT w.pot_id FROM pot_wakes w
             WHERE w.causal_root=causal_roots.id AND w.pot_id<>?1
               AND w.state IN ('queued','delivering','delivered')
             ORDER BY w.created_at, w.rowid LIMIT 1)
         WHERE initiator_pot=?1 AND EXISTS(
             SELECT 1 FROM pot_wakes w
             WHERE w.causal_root=causal_roots.id AND w.pot_id<>?1
               AND w.state IN ('queued','delivering','delivered'))",
        [pot_id],
    )?;
    tx.execute(
        "DELETE FROM pots WHERE id=?1 AND owner_user=?2",
        params![pot_id, owner],
    )?;
    for image in pot
        .input
        .profile
        .appearance
        .iter()
        .flat_map(super::appearance::Appearance::images)
    {
        crate::images::release(&tx, Some(image))?;
    }
    tx.commit()?;
    Ok(Removed {
        sessions: pot.session_id.into_iter().chain(past_sessions).collect(),
        kept_browser_logins: pot.input.trust.keep_browser_logins,
    })
}

/// [`retire`], where a deletion goes all the way at once.
#[cfg(test)]
pub fn retire_for_good(
    conn: &mut Connection,
    owner: &str,
    pot_id: &str,
    input: Retire,
) -> ApiResult<(Retired, Option<Removed>)> {
    let deletes = input.mode == Mode::Delete;
    let retired = retire(conn, owner, pot_id, input, None)?;
    let removed = deletes.then(|| remove(conn, owner, pot_id)).transpose()?;
    Ok((retired, removed))
}

/// Threads left by deleted pots, older than the owner's retention.
pub fn sweep(conn: &Connection, now: i64) -> rusqlite::Result<usize> {
    let threads = conn.execute(
        "DELETE FROM threads
         WHERE ((kind='direct' AND pot_a IS NULL) OR (kind='pot_dm' AND (pot_a IS NULL OR pot_b IS NULL)))
           AND NOT EXISTS(SELECT 1 FROM pot_session_cleanups c WHERE c.thread_id=threads.id)
           AND updated_at < ?1 - 86400000 * COALESCE(
             (SELECT activity_retention_days FROM pot_settings s WHERE s.owner_user=threads.owner_user), 90)",
        [now],
    )?;
    // The looks of deleted pots that no message names any more go with them.
    super::appearance::sweep_retained(conn)?;
    Ok(threads)
}

/// Every item the pot holds, given to nobody.
#[cfg(test)]
pub(super) fn to_nobody(conn: &Connection, owner: &str, pot_id: &str) -> Vec<ItemTarget> {
    handover::held(conn, owner, pot_id)
        .unwrap()
        .into_iter()
        .map(|item| ItemTarget {
            kind: item.kind,
            r#ref: item.r#ref,
            to: Target::None,
        })
        .collect()
}
