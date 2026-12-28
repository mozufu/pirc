//! The coordinator's side of participants (plans/updates.md step 6a, P48,
//! P66; docs/architecture/contracts.md section 20): the updater on the
//! Gateway host answers the messages of the updaters on node hosts, and
//! waits for them at the points of a plan where every host must have done
//! its part before the next may start.
//!
//! The coordinator never opens a connection, so every answer is computed
//! from the plan's journal and the participant's own report, never from what
//! it was sent before: a message that is lost, repeated or late changes
//! nothing. What the coordinator holds in memory is only who was heard from
//! lately, what each said last, and, while a plan is applied, which hosts
//! are its members and which step they are asked for. A coordinator that
//! restarts finds the plan under way, rolls it back as on one host, and the
//! journal tells every member so.
//!
//! Order within a plan: every present participant prepares before the
//! Gateway drains ([`Cross::await_prepared`]); once drained, the prepared
//! ones are the members: all back up ([`Cross::backup`]), all swap
//! ([`Cross::swap`]), the Gateway host swaps, all are healthy
//! ([`Cross::healthy`]) and only then does the plan commit.

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;
use std::sync::{Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use pirc_release_info::{Timestamp, Version};
use pirc_update_plan::participant::{CATCH_UP_SECONDS, Link, Message, Phase, Step, StepKind};
use pirc_update_plan::socket::{Failure, HostState};
use pirc_update_plan::{Action, Plan, State};
use serde_json::{Value, json};

use crate::journal::{Entry, Journal, now};

/// The envelope version this coordinator speaks.
const ENVELOPE: u64 = 1;
/// The largest envelope frame (`pirc_protocol::updater::ENVELOPE_MAX_BYTES`).
const FRAME_MAX_BYTES: usize = 64 * 1024;

/// The file in the coordinator's state directory that keeps what it must not
/// forget over a restart about the node hosts.
const HOSTS_FILE: &str = "participants.json";
/// How long catching a node up waits for its answers to finish.
const CATCH_UP_ANSWERS: Duration = Duration::from_secs(10 * 60);
/// Why a cancelled plan ended.
pub const CANCELLED: &str = "cancelled by the owner";

/// How long each part of a plan waits for the participants.
#[derive(Clone, Debug)]
pub struct Limits {
    /// A participant is present while it was heard from this recently.
    pub present: Duration,
    pub prepare: Duration,
    pub backup: Duration,
    pub swap: Duration,
    pub health: Duration,
    /// After the coordinator started, how long the node hosts it knows are
    /// waited for before one counts as absent.
    pub settle: Duration,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            present: Duration::from_secs(90),
            prepare: Duration::from_secs(5 * 60),
            backup: Duration::from_secs(15 * 60),
            swap: Duration::from_secs(10 * 60),
            health: Duration::from_secs(5 * 60),
            settle: Duration::from_secs(45),
        }
    }
}

impl Limits {
    /// `PIRC_UPDATER_PARTICIPANT_SECONDS=present,prepare,backup,swap,health`,
    /// for tests on this host only (read where the GitHub stand-in is).
    pub fn from_env(test_host: bool) -> Result<Self, String> {
        let Some(text) = std::env::var("PIRC_UPDATER_PARTICIPANT_SECONDS")
            .ok()
            .filter(|text| !text.trim().is_empty())
        else {
            return Ok(Self::default());
        };
        if !test_host {
            return Err(
                "PIRC_UPDATER_PARTICIPANT_SECONDS may only be set together with \
                        PIRC_UPDATES_GITHUB_BASE (tests)"
                    .to_owned(),
            );
        }
        let seconds: Vec<u64> = text
            .split(',')
            .map(|part| part.trim().parse())
            .collect::<Result<_, _>>()
            .map_err(|_| "PIRC_UPDATER_PARTICIPANT_SECONDS takes five whole numbers".to_owned())?;
        let [present, prepare, backup, swap, health] = seconds[..] else {
            return Err("PIRC_UPDATER_PARTICIPANT_SECONDS takes five numbers".to_owned());
        };
        Ok(Self {
            present: Duration::from_secs(present),
            prepare: Duration::from_secs(prepare),
            backup: Duration::from_secs(backup),
            swap: Duration::from_secs(swap),
            health: Duration::from_secs(health),
            settle: Duration::from_secs(present.min(45)),
        })
    }
}

/// What a plan's apply waits for. [`Alone`] is a host with no participants.
pub trait Cross: Sync {
    /// Before the Gateway drains: every present participant has prepared.
    fn await_prepared(&self, plan: &str) -> Result<(), String>;
    /// Every member has backed up. An error means nothing was swapped.
    fn backup(&self, plan: &str) -> Result<(), String>;
    /// Every member runs the new release (before the Gateway host swaps).
    fn swap(&self, plan: &str) -> Result<(), String>;
    /// Every member runs it and is registered with the Gateway.
    fn healthy(&self, plan: &str) -> Result<(), String>;
    /// The last point at which the owner can cancel: an error when they
    /// have, and no later cancel is taken.
    fn begin_swap(&self, _plan: &str) -> Result<(), String> {
        Ok(())
    }
    /// The plan is over for this apply: members are answered from the
    /// journal alone.
    fn end(&self, plan: &str);
}

/// No participants: a run by hand, or a host of a plan that has none.
pub struct Alone;

impl Cross for Alone {
    fn await_prepared(&self, _: &str) -> Result<(), String> {
        Ok(())
    }
    fn backup(&self, _: &str) -> Result<(), String> {
        Ok(())
    }
    fn swap(&self, _: &str) -> Result<(), String> {
        Ok(())
    }
    fn healthy(&self, _: &str) -> Result<(), String> {
        Ok(())
    }
    fn end(&self, _: &str) {}
}

#[derive(Clone, Debug)]
struct Reported {
    plan: String,
    phase: Phase,
    error: Option<String>,
    /// When it arrived, and whether over an ordinary link (the node is
    /// registered with the Gateway).
    at: Instant,
    registered: bool,
}

#[derive(Debug)]
struct Seen {
    at: Instant,
    installed: Option<String>,
    report: Option<Reported>,
}

/// What the members of the plan being applied are asked for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum RunStep {
    Backup,
    Swap,
    /// The Gateway host swaps; members wait and report health.
    Hold,
}

#[derive(Debug)]
struct Run {
    plan: String,
    step: RunStep,
    members: BTreeSet<String>,
}

/// A node host that was backed up for a plan, until its plan commits or
/// the next one starts.
#[derive(Clone, Debug)]
struct Member {
    plan: String,
    /// It has said that it runs the release from before the plan again.
    confirmed: bool,
}

#[derive(Default)]
struct Kept {
    /// Every node host heard from.
    known: BTreeSet<String>,
    members: BTreeMap<String, Member>,
}

impl Kept {
    fn read(value: &Value) -> Self {
        let known = value["known"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|node| node.as_str().map(str::to_owned))
            .collect();
        let members = value["members"]
            .as_object()
            .into_iter()
            .flatten()
            .filter_map(|(node, member)| {
                let plan = member["plan"].as_str()?.to_owned();
                let confirmed = member["confirmed"] == json!(true);
                Some((node.clone(), Member { plan, confirmed }))
            })
            .collect();
        Self { known, members }
    }

    fn to_json(&self) -> Value {
        let members: serde_json::Map<String, Value> = self
            .members
            .iter()
            .map(|(node, member)| {
                let member = json!({"plan": member.plan, "confirmed": member.confirmed});
                (node.clone(), member)
            })
            .collect();
        json!({"known": self.known, "members": members})
    }
}

#[derive(Default)]
struct Inner {
    seen: BTreeMap<String, Seen>,
    run: Option<Run>,
    kept: Kept,
    /// The nodes asked to prepare a plan that have not answered it: a
    /// download sends nothing while it runs.
    preparing: BTreeMap<String, (String, Instant)>,
    /// The nodes with a run in progress, once the Gateway has said.
    busy: Option<BTreeSet<String>>,
    /// Since when a catch-up has been held back for a node's answers.
    deferred: BTreeMap<String, Instant>,
    cancelled: Option<String>,
    swapping: Option<String>,
}

fn rolls_back(state: State) -> bool {
    matches!(
        state,
        State::RollingBack | State::RolledBack | State::RecoveryRequired
    )
}

pub struct Roster {
    state_dir: PathBuf,
    limits: Limits,
    inner: Mutex<Inner>,
    changed: Condvar,
    started: Instant,
}

fn log(message: &str) {
    report!(Info, "pirc-updater: {message}");
}

fn invalid(message: &str) -> Failure {
    Failure::new(Failure::INVALID, message)
}

/// `installed` may take part in `plan`: the release is newer than the one it
/// runs and it does not run one newer than the plan's `fromVersion`.
pub fn eligible(installed: &str, plan: &Plan) -> bool {
    let parse = |text: &str| Version::parse(text).ok();
    match (
        parse(installed),
        parse(&plan.from_version),
        parse(&plan.to_version),
    ) {
        (Some(installed), Some(from), Some(to)) => installed <= from && installed < to,
        _ => false,
    }
}

impl Roster {
    pub fn new(state_dir: PathBuf, limits: Limits) -> Self {
        let kept = std::fs::read(state_dir.join(HOSTS_FILE))
            .ok()
            .and_then(|text| serde_json::from_slice(&text).ok())
            .map(|value| Kept::read(&value))
            .unwrap_or_default();
        Self {
            state_dir,
            limits,
            inner: Mutex::new(Inner {
                kept,
                ..Inner::default()
            }),
            changed: Condvar::new(),
            started: Instant::now(),
        }
    }

    /// Writes what must survive a restart, in one rename.
    fn keep(&self, kept: &Kept) -> Result<(), String> {
        let path = self.state_dir.join(HOSTS_FILE);
        let next = self.state_dir.join(format!("{HOSTS_FILE}.new"));
        crate::native::write_private(&next, &kept.to_json().to_string())?;
        std::fs::rename(&next, &path)
            .map_err(|error| format!("cannot write {}: {error}", path.display()))
    }

    /// The nodes whose plan was rolled back and that have not confirmed it.
    fn held(&self, inner: &Inner) -> BTreeSet<String> {
        let Ok(journal) = Journal::open(&self.state_dir) else {
            return BTreeSet::new();
        };
        inner
            .kept
            .members
            .iter()
            .filter(|(_, member)| !member.confirmed)
            .filter(|(_, member)| {
                journal
                    .find(&member.plan)
                    .ok()
                    .flatten()
                    .is_some_and(|entry| rolls_back(entry.state))
            })
            .map(|(node, _)| node.clone())
            .collect()
    }

    /// Each member of the plan under way or rolled back, and how it is.
    pub fn hosts(&self) -> Vec<HostState> {
        let Ok(journal) = Journal::open(&self.state_dir) else {
            return Vec::new();
        };
        let inner = self.lock();
        inner
            .kept
            .members
            .iter()
            .filter_map(|(node, member)| {
                let entry = journal.find(&member.plan).ok().flatten()?;
                let seen = inner.seen.get(node);
                let report = seen
                    .and_then(|seen| seen.report.as_ref())
                    .filter(|report| report.plan == member.plan);
                let held = rolls_back(entry.state) && !member.confirmed;
                let state = match (rolls_back(entry.state), member.confirmed) {
                    (true, true) => "rolled_back",
                    (true, false) => match report {
                        _ if seen.is_none_or(|seen| seen.at.elapsed() > self.limits.present) => {
                            "away"
                        }
                        Some(report) if report.phase == Phase::Restoring => match report.error {
                            Some(_) => "failed",
                            None => "restoring",
                        },
                        _ => "waiting",
                    },
                    (false, _) => match report.map(|report| report.phase) {
                        Some(Phase::Swapped | Phase::Healthy | Phase::Done) => "updated",
                        _ => "updating",
                    },
                };
                Some(HostState {
                    node: node.clone(),
                    state: state.to_owned(),
                    held,
                    error: report.and_then(|report| report.error.clone()),
                })
            })
            .collect()
    }

    /// The nodes with a run in progress, as the Gateway reports them.
    pub fn activity(&self, busy: Vec<String>) {
        self.lock().busy = Some(busy.into_iter().collect());
    }

    /// Takes the owner's cancel of `plan` while it backs up: false once its
    /// swap has begun.
    pub fn cancel(&self, plan: &str) -> bool {
        let mut inner = self.lock();
        if inner.swapping.as_deref() == Some(plan) {
            return false;
        }
        inner.cancelled = Some(plan.to_owned());
        drop(inner);
        self.changed.notify_all();
        true
    }

    fn lock(&self) -> MutexGuard<'_, Inner> {
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn present(&self, inner: &Inner) -> Vec<String> {
        inner
            .seen
            .iter()
            .filter(|(node, seen)| {
                seen.at.elapsed() <= self.limits.present
                    || inner
                        .preparing
                        .get(*node)
                        .is_some_and(|(_, since)| since.elapsed() <= self.limits.prepare)
            })
            .map(|(node, _)| node.clone())
            .collect()
    }

    /// The nodes whose participant was heard from lately.
    #[cfg(test)]
    pub fn present_nodes(&self) -> Vec<String> {
        self.present(&self.lock())
    }

    /// One relayed message of `node`'s participant: records it and answers it
    /// (an `updater` frame), or nothing. `registered`: the node's link is an
    /// ordinary one.
    pub fn relay(
        &self,
        node: &str,
        frame: &Value,
        registered: bool,
    ) -> Result<Option<Value>, Failure> {
        let object = frame
            .as_object()
            .filter(|object| object.get("type").and_then(Value::as_str) == Some("updater"))
            .ok_or_else(|| invalid("not an updater message"))?;
        if object.get("envelope").and_then(Value::as_u64) != Some(ENVELOPE) {
            return Err(invalid("not an envelope this coordinator speaks"));
        }
        let id = object
            .get("id")
            .and_then(Value::as_str)
            .ok_or_else(|| invalid("the message has no id"))?;
        let plan = object.get("plan").and_then(Value::as_str);
        let body = object.get("body").cloned().unwrap_or(Value::Null);
        let link = if registered {
            Link::Work
        } else {
            Link::UpdateOnly
        };
        let step = match serde_json::from_value::<Message>(body) {
            Ok(message) => self
                .answer(node, plan, &message, link)
                .unwrap_or_else(|problem| {
                    log(&format!("participant {node:?}: {problem}"));
                    Step::new(StepKind::Wait, link)
                }),
            // A message of a later participant: it is told to wait.
            Err(_) => Step::new(StepKind::Wait, link),
        };
        Ok(Some(reply(id, plan, &step)))
    }

    /// Records `message` and decides the step it is answered with.
    fn answer(
        &self,
        node: &str,
        plan: Option<&str>,
        message: &Message,
        link: Link,
    ) -> Result<Step, String> {
        let journal = Journal::open(&self.state_dir)?;
        let step = {
            let mut inner = self.lock();
            let seen = inner.seen.entry(node.to_owned()).or_insert(Seen {
                at: Instant::now(),
                installed: None,
                report: None,
            });
            seen.at = Instant::now();
            match message {
                Message::Hello { installed, .. } => seen.installed = Some(installed.clone()),
                Message::Report {
                    phase,
                    installed,
                    error,
                } => {
                    if let Some(installed) = installed {
                        seen.installed = Some(installed.clone());
                    }
                    if let Some(plan) = plan {
                        seen.report = Some(Reported {
                            plan: plan.to_owned(),
                            phase: *phase,
                            error: error.clone(),
                            at: Instant::now(),
                            registered: link == Link::Work,
                        });
                    }
                }
            }
            self.note(&mut inner, node, plan, message)?;
            let run = inner.run.as_ref();
            let mut step = match (message, plan) {
                (Message::Report { phase, .. }, Some(plan)) => {
                    decide_report(&journal, run, node, plan, *phase, link)?
                }
                (Message::Hello { installed, .. }, _) => decide_hello(&journal, installed, link)?,
                // A report that names no plan.
                (Message::Report { .. }, None) => Step::new(StepKind::Idle, link),
            };
            if step.step == StepKind::CatchUp && self.answering(&mut inner, node) {
                step = Step::new(StepKind::Idle, link);
            }
            if step.step == StepKind::Prepare
                && let Some(offered) = &step.plan
            {
                inner
                    .preparing
                    .entry(node.to_owned())
                    .and_modify(|(plan, since)| {
                        if *plan != offered.id {
                            (*plan, *since) = (offered.id.clone(), Instant::now());
                        }
                    })
                    .or_insert_with(|| (offered.id.clone(), Instant::now()));
            }
            step
        };
        self.changed.notify_all();
        Ok(step)
    }

    /// What a message settles beyond the step it is answered with.
    fn note(
        &self,
        inner: &mut Inner,
        node: &str,
        plan: Option<&str>,
        message: &Message,
    ) -> Result<(), String> {
        let mut changed = inner.kept.known.insert(node.to_owned());
        // A node that holds no plan, or has ended this one, runs what it
        // ran before the plan: nothing of it is left to put back.
        let ended = match message {
            Message::Hello { .. } => {
                inner.preparing.remove(node);
                None
            }
            Message::Report { phase, .. } => {
                if !matches!(phase, Phase::Other) {
                    inner.preparing.remove(node);
                }
                Some(matches!(
                    phase,
                    Phase::RolledBack | Phase::Failed | Phase::Discarded
                ))
            }
        };
        if let Some(member) = inner.kept.members.get_mut(node)
            && !member.confirmed
            && (ended.is_none() || (ended == Some(true) && plan == Some(member.plan.as_str())))
        {
            member.confirmed = true;
            changed = true;
        }
        if changed {
            self.keep(&inner.kept)?;
        }
        Ok(())
    }

    /// Whether catching `node` up waits for the answers it is giving.
    fn answering(&self, inner: &mut Inner, node: &str) -> bool {
        let busy = match &inner.busy {
            Some(busy) => busy.contains(node),
            // The Gateway has not had the time to say.
            None => self.started.elapsed() < self.limits.settle,
        };
        if !busy {
            inner.deferred.remove(node);
            return false;
        }
        let since = *inner
            .deferred
            .entry(node.to_owned())
            .or_insert_with(Instant::now);
        since.elapsed() < CATCH_UP_ANSWERS
    }

    fn plan_of(&self, id: &str) -> Result<Plan, String> {
        Journal::open(&self.state_dir)?
            .find(id)?
            .map(|entry| entry.plan)
            .ok_or_else(|| format!("plan {id} is not in the journal"))
    }

    /// Waits until `verdict` is satisfied for the nodes it is given, fails
    /// when it says so, or gives up at `limit`.
    fn wait(
        &self,
        what: &str,
        limit: Duration,
        verdict: impl Fn(&Inner) -> Verdict,
    ) -> Result<(), String> {
        let until = Instant::now() + limit;
        let mut inner = self.lock();
        loop {
            match verdict(&inner) {
                Verdict::Done => return Ok(()),
                Verdict::Failed(problem) => return Err(problem),
                Verdict::Waiting(nodes) => {
                    let now = Instant::now();
                    if now >= until {
                        return Err(format!(
                            "{what} did not finish in {} seconds: waiting for {}",
                            limit.as_secs(),
                            nodes.join(", ")
                        ));
                    }
                    let pause = (until - now).min(Duration::from_millis(500));
                    inner = self
                        .changed
                        .wait_timeout(inner, pause)
                        .unwrap_or_else(|poisoned| poisoned.into_inner())
                        .0;
                }
            }
        }
    }
}

enum Verdict {
    Done,
    /// The nodes still to report.
    Waiting(Vec<String>),
    Failed(String),
}

/// What the members' reports say, for `plan`: `reached` says whether a phase
/// is the one waited for.
fn members_reached(
    inner: &Inner,
    plan: &str,
    nodes: &BTreeSet<String>,
    reached: impl Fn(Phase) -> bool,
) -> Verdict {
    let mut waiting = Vec::new();
    for node in nodes {
        let report = inner
            .seen
            .get(node)
            .and_then(|seen| seen.report.as_ref())
            .filter(|report| report.plan == plan);
        match report {
            Some(report) if reached(report.phase) => {}
            Some(report) if report.phase == Phase::Failed => {
                return Verdict::Failed(format!(
                    "node {node:?} cannot go on: {}",
                    report.error.as_deref().unwrap_or("no reason given")
                ));
            }
            Some(report)
                if matches!(
                    report.phase,
                    Phase::RolledBack | Phase::Restoring | Phase::Discarded
                ) =>
            {
                return Verdict::Failed(format!(
                    "node {node:?} dropped out of the plan ({})",
                    report.error.as_deref().unwrap_or("it put its release back")
                ));
            }
            _ => waiting.push(node.clone()),
        }
    }
    if waiting.is_empty() {
        Verdict::Done
    } else {
        Verdict::Waiting(waiting)
    }
}

impl Cross for Roster {
    fn await_prepared(&self, plan: &str) -> Result<(), String> {
        let plan_doc = self.plan_of(plan)?;
        let cancelled = || {
            Journal::open(&self.state_dir)
                .ok()
                .and_then(|journal| journal.find(plan).ok().flatten())
                .is_some_and(|entry| entry.state == State::Aborted)
        };
        // A coordinator that has just started has not heard from hosts that
        // are there.
        if let Some(left) = self.limits.settle.checked_sub(self.started.elapsed()) {
            let until = Instant::now() + left;
            while Instant::now() < until && !cancelled() {
                let inner = self.lock();
                if inner
                    .kept
                    .known
                    .iter()
                    .all(|node| inner.seen.contains_key(node))
                {
                    break;
                }
                drop(
                    self.changed
                        .wait_timeout(inner, Duration::from_millis(200))
                        .unwrap_or_else(|poisoned| poisoned.into_inner()),
                );
            }
        }
        let need: BTreeSet<String> = {
            let inner = self.lock();
            let held = self.held(&inner);
            self.present(&inner)
                .into_iter()
                .filter(|node| !held.contains(node))
                .filter(|node| {
                    inner
                        .seen
                        .get(node)
                        .and_then(|seen| seen.installed.as_deref())
                        .is_some_and(|installed| eligible(installed, &plan_doc))
                })
                .collect()
        };
        if need.is_empty() {
            return Ok(());
        }
        log(&format!(
            "plan {plan}: waiting for {} to prepare",
            Vec::from_iter(&need)
                .iter()
                .map(|n| n.as_str())
                .collect::<Vec<_>>()
                .join(", ")
        ));
        self.wait("preparing the nodes", self.limits.prepare, |inner| {
            if cancelled() {
                return Verdict::Failed(CANCELLED.to_owned());
            }
            // A participant that finds itself ineligible reports `discarded`
            // and takes no part.
            let mut waiting = Vec::new();
            for node in &need {
                let report = inner
                    .seen
                    .get(node)
                    .and_then(|seen| seen.report.as_ref())
                    .filter(|report| report.plan == plan);
                match report.map(|report| report.phase) {
                    Some(Phase::Prepared | Phase::BackedUp | Phase::Discarded) => {}
                    Some(Phase::Failed) => {
                        return Verdict::Failed(format!(
                            "node {node:?} could not prepare: {}",
                            report
                                .and_then(|report| report.error.as_deref())
                                .unwrap_or("no reason given")
                        ));
                    }
                    _ => waiting.push(node.clone()),
                }
            }
            if waiting.is_empty() {
                Verdict::Done
            } else {
                Verdict::Waiting(waiting)
            }
        })
    }

    fn backup(&self, plan: &str) -> Result<(), String> {
        let members: BTreeSet<String> = {
            let mut inner = self.lock();
            let held = self.held(&inner);
            let members: BTreeSet<String> = self
                .present(&inner)
                .into_iter()
                .filter(|node| !held.contains(node))
                .filter(|node| {
                    inner
                        .seen
                        .get(node)
                        .and_then(|seen| seen.report.as_ref())
                        .is_some_and(|report| {
                            report.plan == plan
                                && matches!(report.phase, Phase::Prepared | Phase::BackedUp)
                        })
                })
                .collect();
            // Kept before any host swaps: a rollback must know whom to hold,
            // also after a restart.
            inner.kept.members.retain(|node, _| held.contains(node));
            for node in &members {
                inner.kept.members.insert(
                    node.clone(),
                    Member {
                        plan: plan.to_owned(),
                        confirmed: false,
                    },
                );
            }
            self.keep(&inner.kept)?;
            inner.run = Some(Run {
                plan: plan.to_owned(),
                step: RunStep::Backup,
                members: members.clone(),
            });
            members
        };
        self.changed.notify_all();
        if members.is_empty() {
            return Ok(());
        }
        log(&format!(
            "plan {plan}: the nodes {} take part",
            Vec::from_iter(&members)
                .iter()
                .map(|n| n.as_str())
                .collect::<Vec<_>>()
                .join(", ")
        ));
        self.wait("the nodes' backups", self.limits.backup, |inner| {
            if inner.cancelled.as_deref() == Some(plan) {
                return Verdict::Failed(CANCELLED.to_owned());
            }
            members_reached(inner, plan, &members, |phase| {
                matches!(
                    phase,
                    Phase::BackedUp | Phase::Swapping | Phase::Swapped | Phase::Healthy
                )
            })
        })
    }

    fn swap(&self, plan: &str) -> Result<(), String> {
        let members = self.set_step(plan, RunStep::Swap);
        let swapped = if members.is_empty() {
            Ok(())
        } else {
            self.wait("the nodes' swap", self.limits.swap, |inner| {
                members_reached(inner, plan, &members, |phase| {
                    matches!(phase, Phase::Swapped | Phase::Healthy)
                })
            })
        };
        // Whether or not they all swapped, the Gateway host's swap (or its
        // rollback) comes next: members wait.
        self.set_step(plan, RunStep::Hold);
        swapped
    }

    fn healthy(&self, plan: &str) -> Result<(), String> {
        let members = self.set_step(plan, RunStep::Hold);
        if members.is_empty() {
            return Ok(());
        }
        // Health is judged now, after the Gateway host swapped: a node that
        // reported healthy to the old Gateway is not enough; it must say so
        // again over a registered link to this one.
        let since = Instant::now();
        self.wait("the nodes' health", self.limits.health, |inner| {
            let mut waiting = Vec::new();
            for node in &members {
                let report = inner
                    .seen
                    .get(node)
                    .and_then(|seen| seen.report.as_ref())
                    .filter(|report| report.plan == plan);
                match report {
                    Some(report) if matches!(report.phase, Phase::Failed | Phase::Restoring) => {
                        return Verdict::Failed(format!(
                            "node {node:?} cannot go on: {}",
                            report.error.as_deref().unwrap_or("no reason given")
                        ));
                    }
                    Some(report)
                        if report.phase == Phase::Healthy
                            && report.registered
                            && report.at >= since => {}
                    _ => waiting.push(node.clone()),
                }
            }
            if waiting.is_empty() {
                Verdict::Done
            } else {
                Verdict::Waiting(waiting)
            }
        })
    }

    fn begin_swap(&self, plan: &str) -> Result<(), String> {
        let mut inner = self.lock();
        if inner.cancelled.as_deref() == Some(plan) {
            return Err(CANCELLED.to_owned());
        }
        inner.swapping = Some(plan.to_owned());
        Ok(())
    }

    fn end(&self, plan: &str) {
        let committed = Journal::open(&self.state_dir)
            .ok()
            .and_then(|journal| journal.find(plan).ok().flatten())
            .is_some_and(|entry| !rolls_back(entry.state));
        let mut inner = self.lock();
        if committed {
            inner.kept.members.retain(|_, member| member.plan != plan);
            if let Err(problem) = self.keep(&inner.kept) {
                log(&problem);
            }
        }
        if inner.run.as_ref().is_some_and(|run| run.plan == plan) {
            inner.run = None;
        }
    }
}

impl Roster {
    fn set_step(&self, plan: &str, step: RunStep) -> BTreeSet<String> {
        let mut inner = self.lock();
        let members = match inner.run.as_mut().filter(|run| run.plan == plan) {
            Some(run) => {
                run.step = step;
                run.members.clone()
            }
            None => BTreeSet::new(),
        };
        drop(inner);
        self.changed.notify_all();
        members
    }
}

/// The `updater` frame answering message `id`.
fn reply(id: &str, plan: Option<&str>, step: &Step) -> Value {
    let build = |step: &Step| {
        json!({
            "type": "updater",
            "envelope": ENVELOPE,
            "id": id,
            "plan": plan,
            "body": step,
        })
    };
    let frame = build(step);
    if frame.to_string().len() <= FRAME_MAX_BYTES {
        return frame;
    }
    // The plan is not worth refusing the answer for.
    build(&Step::new(step.step, step.link))
}

fn about(step: StepKind, link: Link, entry: &Entry) -> Step {
    Step::about(step, link, &entry.plan)
}

/// The answer to a participant that holds no plan.
fn decide_hello(journal: &Journal, installed: &str, link: Link) -> Result<Step, String> {
    if let Some(active) = journal.active()? {
        // A plan that has not started backing up is offered; a later one
        // has its members already, and this node is caught up after it.
        let offered = active.plan.action == Action::Update
            && matches!(
                active.state,
                State::Ready | State::Consented | State::WaitingIdle | State::Draining
            )
            && eligible(installed, &active.plan);
        return Ok(if offered {
            about(StepKind::Prepare, link, &active)
        } else {
            Step::new(StepKind::Idle, link)
        });
    }
    // A return by hand is the last word (P87): no node is caught up to what
    // was taken back.
    if journal
        .last_done()?
        .is_some_and(|last| last.plan.action == Action::Rollback)
    {
        return Ok(Step::new(StepKind::Idle, link));
    }
    let Some(done) = journal.last_done_update()? else {
        return Ok(Step::new(StepKind::Idle, link));
    };
    let (Ok(installed), Ok(to)) = (
        Version::parse(installed),
        Version::parse(&done.plan.to_version),
    ) else {
        return Ok(Step::new(StepKind::Idle, link));
    };
    if installed >= to {
        return Ok(Step::new(StepKind::Idle, link));
    }
    // The approval (shown for information): the owner's consent, or for a
    // plan run by hand its start.
    let approved = done
        .consent
        .as_ref()
        .map(|consent| consent.at.as_str())
        .unwrap_or(done.plan.created_at.as_str());
    let Ok(approved_at) = Timestamp::parse(approved) else {
        return Ok(Step::new(StepKind::Idle, link));
    };
    // The window starts when the plan was committed on this host (P44).
    let committed = done
        .committed_at
        .as_deref()
        .unwrap_or(done.updated_at.as_str());
    let Ok(committed_at) = Timestamp::parse(committed) else {
        return Ok(Step::new(StepKind::Idle, link));
    };
    let until = Timestamp::from_unix(committed_at.unix() + CATCH_UP_SECONDS);
    let kind = if now().unix() <= until.unix() {
        StepKind::CatchUp
    } else {
        StepKind::Lapsed
    };
    let mut step = about(kind, link, &done);
    step.approved_at = Some(approved_at.to_rfc3339());
    step.until = Some(until.to_rfc3339());
    Ok(step)
}

/// The answer to a participant's report about plan `plan`.
fn decide_report(
    journal: &Journal,
    run: Option<&Run>,
    node: &str,
    plan: &str,
    phase: Phase,
    link: Link,
) -> Result<Step, String> {
    let Some(entry) = journal.find(plan)? else {
        // A plan this coordinator does not know: it changes nothing.
        return Ok(Step::new(StepKind::Wait, link));
    };
    let step = |kind| about(kind, link, &entry);
    let swapped = phase.is_swapped();
    let finished = matches!(
        phase,
        Phase::Done | Phase::RolledBack | Phase::Discarded | Phase::Failed
    );
    let run = run.filter(|run| run.plan == plan);
    let member = run.is_some_and(|run| run.members.contains(node));
    Ok(match entry.state {
        State::Preparing => step(StepKind::Wait),
        State::Ready | State::Consented | State::WaitingIdle | State::Draining => {
            if finished {
                // It dropped its plan: its next hello is answered afresh.
                Step::new(StepKind::Idle, link)
            } else {
                step(StepKind::Wait)
            }
        }
        State::BackingUp => match (run, member) {
            (None, _) => step(StepKind::Wait),
            (Some(_), _) if finished => Step::new(StepKind::Idle, link),
            (Some(_), true) => match phase {
                Phase::Prepared => step(StepKind::Backup),
                _ => step(StepKind::Wait),
            },
            (Some(_), false) if finished => Step::new(StepKind::Idle, link),
            (Some(_), false) => step(StepKind::Discard),
        },
        State::Swapping => match (run.map(|run| run.step), member) {
            (None, _) => step(StepKind::Wait),
            (Some(_), _) if finished => Step::new(StepKind::Idle, link),
            (Some(_), false) => step(StepKind::Discard),
            (Some(RunStep::Backup), true) => match phase {
                Phase::Prepared => step(StepKind::Backup),
                _ => step(StepKind::Wait),
            },
            (Some(RunStep::Swap), true) => step(StepKind::Swap),
            (Some(RunStep::Hold), true) => step(StepKind::Wait),
        },
        State::Restarting | State::Migrating | State::AllHealthy => {
            if swapped || phase == Phase::Restoring {
                step(StepKind::Wait)
            } else if finished {
                Step::new(StepKind::Idle, link)
            } else {
                step(StepKind::Discard)
            }
        }
        State::Committed | State::Resuming | State::Done => {
            if phase == Phase::Done {
                Step::new(StepKind::Idle, link)
            } else if swapped {
                step(StepKind::Commit)
            } else if finished {
                Step::new(StepKind::Idle, link)
            } else {
                step(StepKind::Discard)
            }
        }
        State::RollingBack | State::RolledBack => {
            if matches!(phase, Phase::RolledBack | Phase::Discarded | Phase::Done) {
                Step::new(StepKind::Idle, link)
            } else {
                step(StepKind::Rollback)
            }
        }
        // The coordinator is not sure of the outcome yet: nothing moves.
        State::RecoveryRequired => step(StepKind::Wait),
        State::Aborted | State::Expired => {
            if finished {
                Step::new(StepKind::Idle, link)
            } else {
                step(StepKind::Discard)
            }
        }
    })
}

#[cfg(test)]
pub(crate) mod tests;
