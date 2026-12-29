//! `pirc-updater native participate`: the updater of a node host takes part
//! in the plans of the coordinator on the Gateway host (plans/updates.md
//! step 6a, P48, P66; docs/architecture/contracts.md section 20).
//!
//! It talks to its node over the node's owner-only participant socket; the
//! node relays each message over its link to the Gateway, which hands it to
//! the coordinator. The coordinator never opens a connection, so the
//! participant asks: every round it sends what it holds (a `hello`, or a
//! `report` on the plan in its journal), hears the step the coordinator's
//! journal says it is at, and does that step. Nothing depends on a message
//! arriving once: the participant's state is its own journal (the
//! coordinator's format, `consent: participant`, the coordinator's plan ID),
//! so a restart, a lost link or a Gateway that restarts mid-plan only delays
//! the next round.
//!
//! Each participant checks the release against GitHub itself, as the
//! coordinator does, before it downloads anything; the coordinator's plan
//! names the release, never an artifact. It never rolls back by itself once
//! it has swapped, except on its own failed health check: after that the
//! coordinator decides (commit or rollback), also when it returns late.
//!
//! A node that was away is caught up on its own (`catch_up`): the same
//! steps, driven here, with the previous release put back by this updater if
//! the node does not come up registered.

use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, RecvTimeoutError, channel};
use std::time::{Duration, Instant};

use pirc_release_fetch::Github;
use pirc_release_info::{Timestamp, Version};
use pirc_update_plan::participant::{Link, Message, Phase, Step, StepKind};
use pirc_update_plan::{Action, Consent, FORMAT as PLAN_FORMAT, Plan, State};
use serde_json::{Value, json};

use crate::cross::eligible;
use crate::journal::{Entry, Journal, new_id, now};
use crate::native::service::Runner;
use crate::native::{self, Checked, Native, Options, PAUSE, PREVIOUS, Registration};

/// A message of the participant is unanswered after this long and asked
/// again, as a new message.
const REPLY_WAIT: Duration = Duration::from_secs(10);
/// How often an idle participant says hello.
const IDLE_POLL: Duration = Duration::from_secs(20);
/// How often one that holds a plan reports.
const ACTIVE_POLL: Duration = Duration::from_secs(5);
/// A catch-up that is not registered with the Gateway this long after the
/// service came up is put back.
const CATCH_UP_HEALTH: Duration = Duration::from_secs(5 * 60);
/// The file in the state directory with the ID of the last plan the
/// coordinator has answered a final report of.
const ACK: &str = "participant-ack";
/// The file in the state directory with the ID of the catch-up under way.
const CATCH_UP: &str = "participant-catch-up";
/// The file in the state directory with the ID of the plan whose new
/// release the node's service has been restarted on.
const RESTARTED: &str = "participant-restarted";
/// The file in the state directory that says when the version a catch-up
/// failed on may be tried again.
const BACKOFF: &str = "participant-backoff";
/// The first wait after a catch-up that failed; it doubles up to a day.
const CATCH_UP_BACKOFF: Duration = Duration::from_secs(60);
const CATCH_UP_BACKOFF_MAX: i64 = 24 * 3600;
/// How long a rollback that failed waits before it is tried again.
const RECOVERY_RETRY: Duration = Duration::from_secs(60);
/// Prefix of a note that marks a plan this host could not carry out.
const FAILED: &str = "failed: ";

fn log(message: &str) {
    report!(Info, "pirc-updater: {message}");
}

/// How the participant exchanges messages with the coordinator.
pub trait Line {
    /// Sends `message` about `plan` and returns the coordinator's step:
    /// `None` when nothing came back (refused, or no answer in time), an
    /// error when the line to the node is gone.
    fn ask(&mut self, plan: Option<&str>, message: &Message) -> Result<Option<Step>, String>;
}

/// What the participant needs from GitHub: the release's check and the
/// archive for this host. A stand-in in tests.
pub trait Source {
    /// Reads the release of `offered` on GitHub, checks it for this host
    /// and returns the participant's own plan for it, `id` as its ID.
    fn check(&self, native: &Native, offered: &Plan, id: &str) -> Result<Checked, String>;
    /// Downloads and unpacks the archive of a checked release.
    fn fetch(&self, native: &Native, checked: &Checked) -> Result<(), String>;
}

/// The real source: GitHub, or the stand-in a test names.
pub struct FromGithub {
    pub base: Option<String>,
}

impl FromGithub {
    fn github(&self) -> Github {
        Github::new(self.base.clone(), crate::USER_AGENT, |builder| builder)
    }
}

impl Source for FromGithub {
    fn check(&self, native: &Native, offered: &Plan, id: &str) -> Result<Checked, String> {
        let wanted = Version::parse(&offered.to_version)
            .map_err(|_| format!("`{}` is not a version", offered.to_version))?;
        let options = Options {
            // The owner approved this release; its staging is theirs to say.
            allow_prereleases: offered.to_version.contains('-'),
            inside_waiting_period: true,
            settle: Duration::ZERO,
            backup: true,
        };
        let mut checked = crate::serve::runtime()?.block_on(native.check_update(
            &self.github(),
            &wanted,
            &options,
            Consent::Participant,
        ))?;
        // The release this host read is the release the plan names.
        if checked.plan.release != offered.release {
            return Err(format!(
                "the release of {} on GitHub is not the one the plan names",
                offered.to_version
            ));
        }
        checked.plan.id = id.to_owned();
        Ok(checked)
    }

    fn fetch(&self, native: &Native, checked: &Checked) -> Result<(), String> {
        crate::serve::runtime()?.block_on(native.fetch(
            &self.github(),
            &checked.plan,
            &checked.archive,
        ))
    }
}

/// What a participant is set up with.
pub struct Setup {
    pub state_dir: PathBuf,
    /// How the service manager is reached (a stand-in in tests).
    pub runner: Box<dyn Fn() -> Box<dyn Runner + Send> + Send>,
    pub source: Box<dyn Source + Send>,
    pub settle: Duration,
    pub pause: Duration,
    pub idle_poll: Duration,
    pub active_poll: Duration,
    pub catch_up_health: Duration,
    pub catch_up_backoff: Duration,
    pub reply_wait: Duration,
}

impl Setup {
    pub fn new(state_dir: PathBuf, github_base: Option<String>, settle: Duration) -> Self {
        Self {
            state_dir,
            runner: Box::new(|| Box::new(native::service::System)),
            source: Box::new(FromGithub { base: github_base }),
            settle,
            pause: PAUSE,
            idle_poll: IDLE_POLL,
            active_poll: ACTIVE_POLL,
            catch_up_health: CATCH_UP_HEALTH,
            catch_up_backoff: CATCH_UP_BACKOFF,
            reply_wait: REPLY_WAIT,
        }
    }
}

pub struct Participant {
    setup: Setup,
    /// How the node's link to the Gateway was in the last answer.
    link: Link,
    /// A lapsed approval is logged once.
    lapsed: Option<String>,
    /// When a rollback that needs recovery was last tried.
    retried: Option<Instant>,
}

/// This host was returned to an earlier release by hand after the update
/// offered in `step` was approved: nothing installs that again until the
/// owner approves a new update (P87).
fn returned_since(journal: &Journal, step: &Step) -> Result<bool, String> {
    let Some(returned) = journal
        .last_done()?
        .filter(|entry| entry.plan.action == Action::Rollback)
    else {
        return Ok(false);
    };
    let time = |text: &str| Timestamp::parse(text).ok().map(Timestamp::unix);
    let approved = step.approved_at.as_deref().and_then(time);
    Ok(approved
        .is_none_or(|approved| time(&returned.plan.created_at).is_none_or(|at| approved <= at)))
}

/// The node still runs the release the plan starts from.
fn not_switched(native: &Native, entry: &Entry) -> Result<bool, String> {
    Ok(native.releases.current()? == entry.plan.from_version)
}

/// The phase a journal entry is at, and the reason of a failure.
fn phase_of(entry: &Entry) -> (Phase, Option<String>) {
    let failed = || entry.note.strip_prefix(FAILED).map(Message::error_text);
    match entry.state {
        State::Preparing | State::Ready | State::BackingUp => (Phase::Prepared, None),
        State::Swapping => (Phase::BackedUp, None),
        State::Restarting | State::Migrating => (Phase::Swapped, None),
        State::AllHealthy | State::Committed | State::Resuming => (Phase::Healthy, None),
        State::Done => (Phase::Done, None),
        State::RolledBack => match failed() {
            Some(reason) => (Phase::Failed, Some(reason)),
            None => (Phase::RolledBack, None),
        },
        State::Aborted | State::Expired => match failed() {
            Some(reason) => (Phase::Failed, Some(reason)),
            None => (Phase::Discarded, Some(Message::error_text(&entry.note))),
        },
        State::RollingBack => (Phase::Restoring, None),
        State::RecoveryRequired => (Phase::Restoring, Some(Message::error_text(&entry.note))),
        State::Consented | State::WaitingIdle | State::Draining => (Phase::Prepared, None),
    }
}

impl Participant {
    pub fn new(setup: Setup) -> Self {
        Self {
            setup,
            link: Link::UpdateOnly,
            lapsed: None,
            retried: None,
        }
    }

    fn open(&self) -> Result<Native, String> {
        let native = Native::open_with(
            (self.setup.state_dir).as_path(),
            (self.setup.runner)(),
            self.setup.pause,
        )?;
        if !native.registration.is_node_host() {
            return Err(
                "this host registers no node, or registers a Gateway: it takes no part \
                        as a participant"
                    .to_owned(),
            );
        }
        Ok(native)
    }

    /// At start: a plan left while preparing is over (the next offer is the
    /// coordinator's to make); everything else continues from its state.
    pub fn recover(&mut self) -> Result<(), String> {
        let native = self.open()?;
        let journal = native.journal()?;
        if let Some(mut entry) = journal.active()?
            && entry.state == State::Preparing
        {
            entry.record(
                State::Aborted,
                &format!("{FAILED}the updater stopped while preparing"),
            )?;
        }
        drop(native);
        self.resume()?;
        Ok(())
    }

    /// Goes on with a step this host had begun when it was interrupted,
    /// without the coordinator: the node the coordinator is reached through
    /// may be the service that is stopped. True when something was done.
    pub fn resume(&mut self) -> Result<bool, String> {
        let native = match self.open() {
            Ok(native) => native,
            Err(problem) if problem.starts_with("another pirc-updater") => return Ok(false),
            Err(problem) => return Err(problem),
        };
        let Some(mut entry) = native.journal()?.active()? else {
            return Ok(false);
        };
        match entry.state {
            // The release was switched and the journal does not say so.
            State::Swapping if !not_switched(&native, &entry)? => self.swap(&native, &mut entry),
            State::Restarting => self.swap(&native, &mut entry),
            State::RollingBack => self.roll_back(&native, &mut entry),
            State::RecoveryRequired => {
                if self.retried.is_some_and(|at| at.elapsed() < RECOVERY_RETRY) {
                    return Ok(false);
                }
                self.retried = Some(Instant::now());
                self.roll_back(&native, &mut entry)
            }
            State::Committed => self.commit(&native, &mut entry),
            _ => Ok(false),
        }
    }

    /// The catch-ups tried for the version offered, if it is the one last
    /// tried and approved as then: a new approval starts afresh.
    fn attempts(&self, offered: &Plan, step: &Step) -> Option<Value> {
        let text = std::fs::read(self.setup.state_dir.join(BACKOFF)).ok()?;
        serde_json::from_slice::<Value>(&text).ok().filter(|kept| {
            kept["version"] == json!(offered.to_version)
                && kept["approvedAt"] == json!(step.approved_at)
        })
    }

    /// The version offered failed here and is not due yet, or was withdrawn.
    fn backing_off(&self, offered: &Plan, step: &Step) -> bool {
        self.attempts(offered, step).is_some_and(|kept| {
            kept["withdrawn"] == json!(true)
                || kept["notBefore"]
                    .as_i64()
                    .is_some_and(|at| now().unix() < at)
        })
    }

    /// Counts a try before it starts, so one that is cut short counts too.
    /// A catch-up that commits forgets the count.
    fn tried(&self, offered: &Plan, step: &Step) -> Result<(), String> {
        let tries = self
            .attempts(offered, step)
            .and_then(|kept| kept["tries"].as_u64())
            .unwrap_or(0);
        let wait = i64::try_from(self.setup.catch_up_backoff.as_secs())
            .unwrap_or(CATCH_UP_BACKOFF_MAX)
            .saturating_mul(1 << tries.min(30))
            .min(CATCH_UP_BACKOFF_MAX);
        let kept = json!({
            "version": offered.to_version,
            "approvedAt": step.approved_at,
            "tries": tries + 1,
            "notBefore": now().unix() + wait,
        });
        native::write_private(&self.setup.state_dir.join(BACKOFF), &kept.to_string())
    }

    /// A release that was withdrawn is not tried again.
    fn give_up_on_withdrawn(&self, problem: &str) -> Result<(), String> {
        if !problem.ends_with("was withdrawn") {
            return Ok(());
        }
        let path = self.setup.state_dir.join(BACKOFF);
        let Ok(mut kept) = std::fs::read(&path)
            .map_err(|_| ())
            .and_then(|text| serde_json::from_slice::<Value>(&text).map_err(|_| ()))
        else {
            return Ok(());
        };
        kept["withdrawn"] = json!(true);
        native::write_private(&path, &kept.to_string())
    }

    /// The node's service was restarted on the new release of plan `id`.
    fn restarted(&self, id: &str) -> bool {
        std::fs::read_to_string(self.setup.state_dir.join(RESTARTED)).is_ok_and(|plan| plan == id)
    }

    fn ack_path(&self) -> PathBuf {
        self.setup.state_dir.join(ACK)
    }

    fn acked(&self) -> Option<String> {
        std::fs::read_to_string(self.ack_path())
            .ok()
            .map(|text| text.trim().to_owned())
    }

    fn catch_up_id(&self) -> Option<String> {
        std::fs::read_to_string(self.setup.state_dir.join(CATCH_UP))
            .ok()
            .map(|text| text.trim().to_owned())
            .filter(|id| !id.is_empty())
    }

    /// One round: say what this host holds, hear the step, do it. Returns
    /// how long to wait before the next round.
    pub fn round(&mut self, line: &mut dyn Line) -> Result<Duration, String> {
        let (plan, message, outbox) = {
            let native = match self.open() {
                Ok(native) => native,
                // A run by hand holds the install: this round is skipped.
                Err(problem) if problem.starts_with("another pirc-updater") => {
                    return Ok(self.setup.active_poll);
                }
                Err(problem) => return Err(problem),
            };
            self.what_to_say(&native)?
        };
        let held = plan.is_some();
        let answer = line.ask(plan.as_deref(), &message)?;
        // What this host had begun goes on whatever the answer says; the
        // coordinator has just heard what that is.
        if self.resume()? {
            return Ok(Duration::ZERO);
        }
        let Some(step) = answer else {
            return Ok(self.setup.active_poll.min(self.setup.idle_poll));
        };
        self.link = step.link;
        if let Some(id) = outbox {
            // The coordinator has heard the end of this plan.
            native::write_private(&self.ack_path(), &id)?;
        }
        let acted = self.act(&step, line)?;
        Ok(if acted {
            Duration::ZERO
        } else if held {
            self.setup.active_poll
        } else {
            self.setup.idle_poll
        })
    }

    /// The message of this round: a `report` on the plan the journal holds,
    /// the end of the last plan if the coordinator has not heard it, or a
    /// `hello`. The last is the plan ID to acknowledge, if any.
    fn what_to_say(
        &self,
        native: &Native,
    ) -> Result<(Option<String>, Message, Option<String>), String> {
        let journal = native.journal()?;
        let installed = native.installed()?.to_string();
        let report = |entry: &Entry, outbox: bool| {
            let (phase, error) = phase_of(entry);
            (
                Some(entry.plan.id.clone()),
                Message::Report {
                    phase,
                    installed: Some(installed.clone()),
                    error,
                },
                outbox.then(|| entry.plan.id.clone()),
            )
        };
        if let Some(entry) = journal.active()? {
            return Ok(report(&entry, false));
        }
        if let Some(last) = journal.last()?
            && last.plan.consent == Consent::Participant
            && self.acked().as_deref() != Some(last.plan.id.as_str())
        {
            return Ok(report(&last, true));
        }
        Ok((
            None,
            Message::Hello {
                updater: env!("CARGO_PKG_VERSION").to_owned(),
                installed,
                platform: native.registration.platform.clone(),
                role: Some("node".to_owned()),
            },
            None,
        ))
    }

    /// Does what `step` asks. True when something was done, so the next
    /// round follows at once.
    fn act(&mut self, step: &Step, line: &mut dyn Line) -> Result<bool, String> {
        let native = self.open()?;
        let journal = native.journal()?;
        let active = journal.active()?;
        let Some(mut entry) = active else {
            return match (step.step, &step.plan) {
                (StepKind::Prepare, Some(plan)) => {
                    self.prepare(&native, plan, step.digest.as_deref(), None, line)
                }
                (StepKind::CatchUp, Some(_)) if returned_since(&journal, step)? => Ok(false),
                (StepKind::CatchUp, Some(plan)) if self.backing_off(plan, step) => Ok(false),
                (StepKind::CatchUp, Some(plan)) => {
                    self.tried(plan, step)?;
                    self.prepare(&native, plan, step.digest.as_deref(), Some(()), line)
                }
                (StepKind::Lapsed, _) => {
                    let until = step
                        .until
                        .clone()
                        .or_else(|| step.approved_at.clone())
                        .unwrap_or_default();
                    if self.lapsed.as_deref() != Some(until.as_str()) {
                        log(&format!(
                            "this node was away and the update that it missed was committed \
                             more than 14 days ago (the last day to catch up was {until}): \
                             update it by hand, or it takes part in the next update that is \
                             approved"
                        ));
                        self.lapsed = Some(until);
                    }
                    Ok(false)
                }
                _ => Ok(false),
            };
        };
        if self.catch_up_id().as_deref() == Some(entry.plan.id.as_str()) {
            return self.drive_catch_up(&native, &mut entry);
        }
        if step
            .plan
            .as_ref()
            .is_some_and(|plan| plan.id != entry.plan.id)
        {
            // An answer about another plan than the one held.
            return Ok(false);
        }
        match step.step {
            StepKind::Backup => self.backup(&native, &mut entry),
            // After a swap the answer's link is from before the node came
            // back: health is judged on the next one.
            StepKind::Swap => Ok(self.swap(&native, &mut entry)? || self.watch_health(&mut entry)?),
            StepKind::Commit => self.commit(&native, &mut entry),
            StepKind::Rollback => self.roll_back(&native, &mut entry),
            StepKind::Discard => self.discard(&native, &mut entry),
            StepKind::Wait | StepKind::Idle => self.watch_health(&mut entry),
            _ => Ok(false),
        }
    }

    /// Checks the release, downloads and unpacks this host's archive, and
    /// records the plan `ready`: the preflight. Nothing the node runs is
    /// changed. `catch_up`: a plan of this host's own for a release the
    /// Gateway host already runs.
    fn prepare(
        &self,
        native: &Native,
        offered: &Plan,
        digest: Option<&str>,
        catch_up: Option<()>,
        line: &mut dyn Line,
    ) -> Result<bool, String> {
        let journal = native.journal()?;
        let installed = native.installed()?.to_string();
        if digest != Some(offered.digest().0.as_str()) {
            log(&format!(
                "plan {}: its digest does not match; ignored",
                offered.id
            ));
            return Ok(false);
        }
        if offered.action != Action::Update {
            return Ok(false);
        }
        let catching = catch_up.is_some();
        // A plan this host has handled (and failed) is not started again
        // under the same ID. One it only dropped, before any backup, is:
        // the coordinator asks again once the owner approves it anew.
        if !catching && let Some(handled) = journal.find(&offered.id)? {
            let dropped = matches!(handled.state, State::Aborted | State::Expired)
                && !handled.backed_up
                && !handled.note.starts_with(FAILED);
            if !dropped {
                return Ok(false);
            }
            journal.forget(&offered.id)?;
        }
        let id = if catching {
            new_id()?
        } else {
            offered.id.clone()
        };
        let ours = |plan: Plan| Plan {
            consent: Consent::Participant,
            ..plan
        };
        let eligible_here = if catching {
            Version::parse(&installed)
                .ok()
                .zip(Version::parse(&offered.to_version).ok())
                .is_some_and(|(installed, to)| installed < to)
        } else {
            eligible(&installed, offered)
        };
        if !eligible_here {
            // It takes no part: the coordinator is told, and does not wait.
            let error = format!(
                "this host runs {installed}, which cannot take part in an update from {} to {}",
                offered.from_version, offered.to_version
            );
            line.ask(
                Some(&offered.id),
                &Message::Report {
                    phase: Phase::Discarded,
                    installed: Some(installed),
                    error: Some(Message::error_text(&error)),
                },
            )?;
            return Ok(false);
        }
        let checked = self.setup.source.check(native, offered, &id);
        let (plan, waiting, rewrites) = match &checked {
            Ok(checked) => (
                ours(checked.plan.clone()),
                Some(checked.waiting_until),
                checked.snapshot_transcripts,
            ),
            Err(_) => (
                ours(Plan {
                    format: PLAN_FORMAT,
                    id: id.clone(),
                    install: native.registration.plan_install(),
                    from_version: installed.clone(),
                    changes: Vec::new(),
                    created_at: now().to_rfc3339(),
                    ..offered.clone()
                }),
                None,
                false,
            ),
        };
        let mut entry = journal.begin(plan, None, waiting, rewrites)?;
        if catching {
            native::write_private(&self.setup.state_dir.join(CATCH_UP), &id)?;
        }
        let prepared = checked.and_then(|checked| {
            self.setup.source.fetch(native, &checked)?;
            Ok(())
        });
        match prepared {
            Ok(()) => {
                entry.record(State::Ready, "downloaded and checked")?;
                log(&format!(
                    "plan {}: prepared {} for {}",
                    entry.plan.id, installed, offered.to_version
                ));
            }
            Err(problem) => {
                log(&format!(
                    "plan {}: cannot prepare: {problem}",
                    entry.plan.id
                ));
                entry.record(State::Aborted, &format!("{FAILED}{problem}"))?;
                if catching {
                    self.give_up_on_withdrawn(&problem)?;
                }
            }
        }
        Ok(true)
    }

    fn backup(&self, native: &Native, entry: &mut Entry) -> Result<bool, String> {
        match entry.state {
            State::Ready | State::BackingUp => {}
            // Backed up already.
            _ => return Ok(false),
        }
        if entry.state == State::Ready {
            entry.record(State::BackingUp, "")?;
        }
        let id = entry.plan.id.clone();
        match native.take_snapshot(&id, &entry.plan.from_version, entry.snapshot_transcripts) {
            Ok(()) => {
                entry.record_backed_up()?;
                log(&format!("plan {id}: the node's state is backed up"));
            }
            Err(problem) => {
                native.discard_snapshot(&id);
                let problem = format!("the backup failed: {problem}; nothing was changed");
                log(&format!("plan {id}: {problem}"));
                entry.record(State::Aborted, &format!("{FAILED}{problem}"))?;
            }
        }
        Ok(true)
    }

    /// Switches the release and restarts the node's service. When it does
    /// not stay up, this host puts its previous release back at once: it
    /// cannot go on, and the coordinator is told.
    fn swap(&mut self, native: &Native, entry: &mut Entry) -> Result<bool, String> {
        match entry.state {
            State::Swapping | State::Restarting => {}
            _ => return Ok(false),
        }
        let id = entry.plan.id.clone();
        let (from, to) = (
            entry.plan.from_version.clone(),
            entry.plan.to_version.clone(),
        );
        // Asked again after it swapped: nothing to do while it runs. A cut
        // between the record and the restart leaves the old release running,
        // so the restart itself is recorded too.
        if entry.state == State::Restarting && self.restarted(&id) && native.services_running() {
            return Ok(false);
        }
        native.releases.switch(&to)?;
        if entry.state == State::Swapping {
            entry.record(State::Restarting, "")?;
        }
        if let Err(problem) = native.start(self.setup.settle) {
            return self.fail_after_swap(native, entry, &from, &problem);
        }
        native::write_private(&self.setup.state_dir.join(RESTARTED), &id)?;
        log(&format!("plan {id}: the node runs {to}"));
        Ok(true)
    }

    /// The node came up registered with the Gateway (the link is an
    /// ordinary one): it is healthy.
    fn watch_health(&self, entry: &mut Entry) -> Result<bool, String> {
        if entry.state == State::Restarting
            && self.link == Link::Work
            && self.restarted(&entry.plan.id)
        {
            entry.record(State::AllHealthy, "registered with the Gateway")?;
            log(&format!("plan {}: the node is registered", entry.plan.id));
            return Ok(true);
        }
        Ok(false)
    }

    fn fail_after_swap(
        &mut self,
        native: &Native,
        entry: &mut Entry,
        from: &str,
        problem: &str,
    ) -> Result<bool, String> {
        log(&format!(
            "plan {}: {problem}; returning to {from}",
            entry.plan.id
        ));
        entry.record(State::RollingBack, &format!("{FAILED}{problem}"))?;
        self.retried = Some(Instant::now());
        match native.put_back(entry, from, self.setup.settle, true) {
            Ok(()) => {
                entry.record(State::RolledBack, &format!("{FAILED}{problem}"))?;
                native.prune_snapshots();
            }
            Err(second) => {
                entry.record(State::RecoveryRequired, &second)?;
                log(&format!("returning to {from} failed too: {second}"));
            }
        }
        Ok(true)
    }

    /// The plan committed: this host's part is done.
    fn commit(&self, native: &Native, entry: &mut Entry) -> Result<bool, String> {
        match entry.state {
            State::Restarting => {
                entry.record(State::AllHealthy, "the coordinator committed")?;
            }
            State::AllHealthy => {}
            State::Committed => {}
            _ => return Ok(false),
        }
        if entry.state == State::AllHealthy {
            entry.record(State::Committed, "")?;
        }
        native::write_private(&native.state_dir.join(PREVIOUS), &entry.plan.from_version)?;
        entry.record(State::Done, "")?;
        let _ = std::fs::remove_file(self.setup.state_dir.join(BACKOFF));
        native.prune_snapshots();
        native.releases.prune(&[entry.plan.from_version.as_str()]);
        log(&format!("plan {} is done on this host", entry.plan.id));
        Ok(true)
    }

    /// The plan rolled back before its commit: the previous release and the
    /// backup are put back, the same plan ID.
    fn roll_back(&self, native: &Native, entry: &mut Entry) -> Result<bool, String> {
        match entry.state {
            State::Ready | State::BackingUp | State::Preparing => self.discard(native, entry),
            // Backed up and not switched: the node has run on its own state
            // since, so nothing is restored over it.
            State::Swapping if not_switched(native, entry)? => self.discard(native, entry),
            State::Swapping
            | State::Restarting
            | State::AllHealthy
            | State::RecoveryRequired
            | State::RollingBack => {
                let from = entry.plan.from_version.clone();
                // Why this host gave up is kept through a retry.
                let note = match entry.note.starts_with(FAILED) {
                    true => entry.note.clone(),
                    false => "the plan was rolled back".to_owned(),
                };
                if !matches!(entry.state, State::RollingBack | State::RecoveryRequired) {
                    entry.record(State::RollingBack, "the coordinator rolled the plan back")?;
                }
                match native.put_back(entry, &from, self.setup.settle, true) {
                    Ok(()) => {
                        if entry.state == State::RecoveryRequired {
                            entry.record(State::RollingBack, "")?;
                        }
                        entry.record(State::RolledBack, &note)?;
                        native.prune_snapshots();
                        log(&format!(
                            "plan {} is rolled back on this host: it runs {from} again",
                            entry.plan.id
                        ));
                    }
                    Err(problem) => {
                        if entry.state != State::RecoveryRequired {
                            entry.record(State::RecoveryRequired, &problem)?;
                        }
                        log(&format!("returning to {from} failed: {problem}"));
                    }
                }
                Ok(true)
            }
            _ => Ok(false),
        }
    }

    /// The plan was ended before this host switched its release: the host
    /// stays as it was and the backup is dropped. A release that was switched
    /// without the journal saying so is put back.
    fn discard(&self, native: &Native, entry: &mut Entry) -> Result<bool, String> {
        match entry.state {
            State::Preparing | State::Ready | State::BackingUp => {}
            State::Swapping if not_switched(native, entry)? => {}
            State::Swapping => return self.roll_back(native, entry),
            _ => return Ok(false),
        }
        // Recorded first, so a cut here never leaves a plan without its
        // backup.
        entry.record(State::Aborted, "dropped: this host takes no part")?;
        native.discard_snapshot(&entry.plan.id);
        Ok(true)
    }

    /// A catch-up (a node that was away): the same steps in order, without
    /// the coordinator, and the previous release put back when the node
    /// does not come up registered.
    fn drive_catch_up(&mut self, native: &Native, entry: &mut Entry) -> Result<bool, String> {
        let from = entry.plan.from_version.clone();
        match entry.state {
            State::Ready | State::BackingUp => {
                self.backup(native, entry)?;
                Ok(true)
            }
            State::Swapping => self.swap(native, entry),
            State::Restarting => {
                if self.link == Link::Work {
                    entry.record(State::AllHealthy, "registered with the Gateway")?;
                    return self.commit(native, entry);
                }
                let up_since = Timestamp::parse(&entry.updated_at)
                    .map(|at| now().unix() - at.unix())
                    .unwrap_or(0);
                if up_since
                    > i64::try_from(self.setup.catch_up_health.as_secs()).unwrap_or(i64::MAX)
                {
                    return self.fail_after_swap(
                        native,
                        entry,
                        &from,
                        "the node did not register with the Gateway after the update",
                    );
                }
                Ok(false)
            }
            State::RollingBack | State::RecoveryRequired => self.roll_back(native, entry),
            _ => Ok(false),
        }
    }
}

/// The participant socket of the registered node: `<state>/participant.sock`
/// unless `--socket` says otherwise.
pub fn default_socket(registration: &Registration) -> Result<PathBuf, String> {
    registration
        .services
        .iter()
        .find(|service| service.role == pirc_update_plan::Role::Node)
        .and_then(|service| service.state.as_ref())
        .map(|state| state.join("participant.sock"))
        .ok_or_else(|| {
            "no node state directory is registered: pass --socket <the node's \
             PIRC_PARTICIPANT_SOCKET>, or register it (pirc-updater install --service node \
             --state <dir>)"
                .to_owned()
        })
}

/// The line to the node over its participant socket.
pub struct Socket {
    stream: UnixStream,
    frames: Receiver<Result<Value, String>>,
    count: u64,
    wait: Duration,
}

impl Socket {
    pub fn connect(path: &Path, wait: Duration) -> Result<Self, String> {
        let stream = UnixStream::connect(path)
            .map_err(|error| format!("cannot reach the node at {}: {error}", path.display()))?;
        let reader = stream
            .try_clone()
            .map_err(|error| format!("cannot read the participant socket: {error}"))?;
        let (send, frames) = channel();
        std::thread::spawn(move || {
            let mut reader = BufReader::new(reader);
            loop {
                let mut line = String::new();
                match reader.read_line(&mut line) {
                    Ok(0) | Err(_) => {
                        let _ = send.send(Err("the node closed the participant socket".to_owned()));
                        return;
                    }
                    Ok(_) => match serde_json::from_str::<Value>(&line) {
                        Ok(frame) => {
                            if send.send(Ok(frame)).is_err() {
                                return;
                            }
                        }
                        Err(_) => continue,
                    },
                }
            }
        });
        Ok(Self {
            stream,
            frames,
            count: 0,
            wait,
        })
    }
}

impl Line for Socket {
    fn ask(&mut self, plan: Option<&str>, message: &Message) -> Result<Option<Step>, String> {
        // Whatever arrived since the last question is stale.
        while let Ok(frame) = self.frames.try_recv() {
            frame?;
        }
        self.count += 1;
        let id = format!("p-{}-{}", std::process::id(), self.count);
        let frame = json!({
            "type": "updater",
            "envelope": 1,
            "id": id,
            "plan": plan,
            "body": message,
        });
        let mut text = frame.to_string();
        text.push('\n');
        self.stream
            .write_all(text.as_bytes())
            .map_err(|error| format!("cannot write to the node: {error}"))?;
        let until = Instant::now() + self.wait;
        loop {
            let left = until.saturating_duration_since(Instant::now());
            let frame = match self.frames.recv_timeout(left) {
                Ok(frame) => frame?,
                Err(RecvTimeoutError::Timeout) => return Ok(None),
                Err(RecvTimeoutError::Disconnected) => {
                    return Err("the node closed the participant socket".to_owned());
                }
            };
            let named = frame.get("id").and_then(Value::as_str);
            match (frame.get("type").and_then(Value::as_str), named) {
                (Some("updater"), Some(answered)) if answered == id => {
                    return Ok(frame
                        .get("body")
                        .and_then(|body| serde_json::from_value::<Step>(body.clone()).ok()));
                }
                (Some("updater_refused"), named)
                    if named.is_none() || named == Some(id.as_str()) =>
                {
                    return Ok(None);
                }
                _ => {}
            }
        }
    }
}

/// `pirc-updater native participate`: connects to the node's socket and
/// takes part, for as long as it runs. The node may be down or restarting
/// (it is, during a swap): the connection is made again, and the journal
/// carries the plan across.
pub fn run(participant: Participant, socket: &Path) -> Result<(), String> {
    let mut participant = participant;
    participant.recover()?;
    let reply_wait = participant.setup.reply_wait;
    log(&format!(
        "taking part in updates through {}",
        socket.display()
    ));
    let mut told = Instant::now() - Duration::from_secs(3600);
    loop {
        match Socket::connect(socket, reply_wait) {
            Ok(mut line) => loop {
                match participant.round(&mut line) {
                    Ok(wait) => std::thread::sleep(wait),
                    Err(problem) => {
                        log(&problem);
                        break;
                    }
                }
            },
            Err(problem) => {
                if told.elapsed() > Duration::from_secs(300) {
                    log(&format!("{problem}; trying again"));
                    told = Instant::now();
                }
                // The node may be down because a step stopped half-way.
                if let Err(problem) = participant.resume() {
                    log(&problem);
                }
            }
        }
        std::thread::sleep(Duration::from_secs(2));
    }
}

#[cfg(test)]
mod tests;
