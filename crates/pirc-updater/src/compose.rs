//! Updating a Compose install (step 5d, first part): run by the owner from
//! the install directory, so starting it is the owner's consent, or by the
//! updater's service for a plan the owner approved through the Gateway (step
//! 6a). Each update or rollback is a plan recorded in the journal (step 6),
//! so an interrupted run is finished or rolled back by the next one. Before
//! swapping, the Gateway's and the chat node's state is backed up
//! ([`crate::backup`]); when a service does not come up, the previous images
//! and that state are put back. A run by hand does not drain: replies in
//! progress end.

use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{MetadataExt, PermissionsExt, chown};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use pirc_release_fetch::Github;
use pirc_release_info::{ReleaseFacts, Timestamp, Version, parse_index};
use pirc_update_plan::{
    Action, Change, Consent, FORMAT as PLAN_FORMAT, Install as InstallKind, Plan, Release, State,
};

use crate::backup::{Hosts, Snapshots};
use crate::cross::{Alone, CANCELLED, Cross};
use crate::docker;
use crate::images::{FILE, ImageRef, Images, PREVIOUS, WEB_VAR};
use crate::journal::{DEFAULT_STATE_DIR, Entry, Journal, new_id, now};
use crate::target::{self, Request};

/// The services every install has. An update recreates them and, where the
/// install has it, [`WEB`] ([`Images::services`]); `net` holds the network
/// namespace and is never part of an update.
const SERVICES: [&str; 2] = ["gateway", "chat"];
const WEB: &str = "web";
pub const LOCK: &str = "pirc-updater.lock";

pub struct Options {
    pub allow_prereleases: bool,
    pub inside_waiting_period: bool,
    /// How long a recreated service must keep running unchanged.
    pub settle: Duration,
    /// Back up before swapping and restore on a rollback (all but a run by
    /// hand with `--no-backup`, the way back when a backup cannot be
    /// taken or restored).
    pub backup: bool,
    /// Where the release images come from.
    pub registry: String,
}

/// The install in the current directory.
pub struct Install {
    pub dir: PathBuf,
    pub project: String,
    /// Held while the updater works, so two runs never overlap.
    _lock: File,
}

impl Install {
    pub fn open() -> Result<Self, String> {
        let dir =
            std::env::current_dir().map_err(|error| format!("no working directory: {error}"))?;
        Self::open_in(dir)
    }

    fn open_in(dir: PathBuf) -> Result<Self, String> {
        if !dir.join(FILE).is_file() {
            return Err(format!(
                "no {FILE} in {}: run the updater from the install directory",
                dir.display()
            ));
        }
        let lock = OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(dir.join(LOCK))
            .map_err(|error| format!("cannot open {LOCK}: {error}"))?;
        if !crate::install_lock::take(&lock) {
            return Err("another pirc-updater is working on this install".to_owned());
        }
        // Compose records the directory it ran in on every container; the
        // updater must see the install at that same path (P46), or the
        // relative paths in compose.yaml would name other files.
        let text = dir
            .to_str()
            .ok_or("the install directory's path is not UTF-8")?;
        let project = match docker::projects_in(text)?.as_slice() {
            [project] => project.clone(),
            [] => {
                return Err(format!(
                    "no Compose project with a gateway was started from {text}; start the \
                     install there first (docker compose --env-file {FILE} up -d), and run \
                     the updater with the install directory at the same path"
                ));
            }
            projects => {
                return Err(format!(
                    "more than one Compose project was started from {text}: {}",
                    projects.join(", ")
                ));
            }
        };
        let services = docker::services(&project)?;
        for service in SERVICES {
            if !services.iter().any(|known| known == service) {
                return Err(format!("compose.yaml has no {service} service"));
            }
        }
        let install = Self {
            dir,
            project,
            _lock: lock,
        };
        install.check_web(&services)?;
        Ok(install)
    }

    /// The image file and `compose.yaml` must agree on the `web` service: an
    /// update would otherwise leave the Web client on the old release, or name
    /// an image nothing runs. A `web` service that does not run a `pirc-web`
    /// image is the owner's own and is left alone.
    fn check_web(&self, services: &[String]) -> Result<(), String> {
        let listed = self.read(FILE)?.web.is_some();
        let defined = services.iter().any(|service| service == WEB);
        if listed && !defined {
            return Err(format!(
                "{FILE} has {WEB_VAR} but compose.yaml has no {WEB} service; take the release's \
                 compose.yaml, or remove the line"
            ));
        }
        if !listed && defined {
            let runs = docker::container(&self.project, WEB)?.map(|web| web.reference);
            if runs.is_some_and(|reference| is_web_image(&reference)) {
                return Err(format!(
                    "the {WEB} service runs a pirc-web image that {FILE} does not name; add \
                     {WEB_VAR} and use it in compose.yaml"
                ));
            }
        }
        Ok(())
    }

    pub fn read(&self, name: &str) -> Result<Images, String> {
        let text = fs::read_to_string(self.dir.join(name))
            .map_err(|error| format!("cannot read {name}: {error}"))?;
        Images::parse(&text).map_err(|error| format!("{name}: {error}"))
    }

    /// The version the services run; they must run the images of the image
    /// file and agree.
    pub fn installed(&self, images: &Images) -> Result<Version, String> {
        let mut versions: Vec<(&str, Version)> = Vec::new();
        for (service, image) in images.services() {
            let container = docker::container(&self.project, service)?
                .ok_or_else(|| format!("{service} has no container; start the install first"))?;
            if container.reference != image.to_string() {
                return Err(format!(
                    "{service} runs {}, not the {FILE} image {image}: run docker compose \
                     --env-file {FILE} up -d first",
                    container.reference
                ));
            }
            let version = container
                .version
                .ok_or_else(|| format!("{service}'s image has no version label"))?;
            let version = Version::parse(&version)
                .map_err(|_| format!("{service}'s image has the version label `{version}`"))?;
            versions.push((service, version));
        }
        let (first, version) = versions.swap_remove(0);
        if let Some((other, different)) = versions.iter().find(|(_, other)| *other != version) {
            return Err(format!(
                "{first} runs {version} and {other} runs {different}: one version per install"
            ));
        }
        Ok(version)
    }

    /// Makes `images` current and `previous` the file to return to (none:
    /// no file). Each file is written to a temporary name, flushed and
    /// renamed, so a crash leaves either the old or the new file, never a
    /// partial one.
    fn swap_files(
        &self,
        images: &Images,
        previous: Option<&Images>,
        comment: &str,
    ) -> Result<(), String> {
        let current = self.dir.join(FILE);
        let kept = self.dir.join(PREVIOUS);
        match previous {
            Some(previous) => write_like(
                &kept,
                &previous.render("The images before the last pirc-updater run."),
                &current,
            )?,
            None => match fs::remove_file(&kept) {
                Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                    return Err(format!("cannot remove {PREVIOUS}: {error}"));
                }
                _ => {}
            },
        }
        write_like(&current, &images.render(comment), &current)
    }

    /// Recreates each service and waits until it keeps running the image.
    fn start(&self, images: &Images, settle: Duration) -> Result<(), String> {
        for (service, image) in images.services() {
            let expected = docker::image(&image.to_string())?.id;
            docker::up(&self.project, service)?;
            self.settle(service, &expected, settle)?;
            progress!(Info, "{service} is running {image}");
        }
        Ok(())
    }

    fn settle(&self, service: &str, image_id: &str, settle: Duration) -> Result<(), String> {
        let start = Instant::now();
        loop {
            let container = docker::container(&self.project, service)?
                .ok_or_else(|| format!("{service} has no container after it was recreated"))?;
            let problem = if container.image_id != image_id {
                Some("runs another image")
            } else if container.restarting || container.restart_count > 0 {
                Some("restarted")
            } else if !container.running {
                Some("stopped")
            } else {
                None
            };
            if let Some(problem) = problem {
                return Err(format!(
                    "{service} {problem} (see docker compose --env-file {FILE} logs {service})"
                ));
            }
            if start.elapsed() >= settle {
                return Ok(());
            }
            std::thread::sleep(Duration::from_secs(1));
        }
    }
}

impl Install {
    /// Writes `PIRC_UPDATER_IMAGE` and nothing else in the image file.
    pub fn write_updater(&self, updater: &ImageRef) -> Result<(), String> {
        let images = Images {
            updater: updater.clone(),
            ..self.read(FILE)?
        };
        let current = self.dir.join(FILE);
        write_like(
            &current,
            &images.render("The updater was updated by pirc-updater."),
            &current,
        )
    }
}

/// `pirc-updater compose update-updater --to <image>`: run in a one-off
/// container of the `updater` service from the new image, started by the
/// updater once a plan is done (compose_self.rs).
pub fn update_updater(args: &[String]) -> Result<(), String> {
    let to = match args {
        [flag, image] if flag == "--to" => ImageRef::parse(image)?,
        _ => return Err("update-updater takes --to <image>@<digest>".to_owned()),
    };
    let (_, registry) = crate::stand_ins()?;
    if to.name != crate::images::updater_name(&registry) {
        return Err(format!("{to} is not a {registry}/pirc-updater image"));
    }
    let install = Install::open()?;
    let current = install.read(FILE)?;
    current.check_names(&registry)?;
    let state = state_dir();
    let journal = Journal::open(&state)?;
    let socket = std::path::PathBuf::from(pirc_update_plan::socket::DEFAULT_SOCKET);
    let write = |image: &ImageRef| install.write_updater(image);
    let recreate = || docker::up(&install.project, "updater");
    let healthy = || crate::native::selfupdate::answers(&socket);
    let swap = crate::compose_self::Swap {
        state_dir: &state,
        write: &write,
        recreate: &recreate,
        healthy: &healthy,
        within: crate::compose_self::HEALTHY_WITHIN,
        pause: Duration::from_secs(1),
    };
    println!("{}", swap.run(&journal, &current.updater, &to)?);
    Ok(())
}

/// Writes `path` atomically with the mode and owner of `like`.
fn write_like(path: &Path, text: &str, like: &Path) -> Result<(), String> {
    let name = path
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or(FILE);
    let failed = |error: std::io::Error| format!("cannot write {name}: {error}");
    let metadata = fs::metadata(like).map_err(failed)?;
    let temporary = path.with_file_name(format!(".{name}.tmp"));
    let mut file = File::create(&temporary).map_err(failed)?;
    file.write_all(text.as_bytes()).map_err(failed)?;
    file.sync_all().map_err(failed)?;
    drop(file);
    fs::set_permissions(
        &temporary,
        fs::Permissions::from_mode(metadata.mode() & 0o777),
    )
    .map_err(failed)?;
    // The owner keeps editing rights on files the updater rewrites as root.
    if let Err(error) = chown(&temporary, Some(metadata.uid()), Some(metadata.gid())) {
        report!(
            Warn,
            "warning: {name} could not keep its owner {}:{} ({error}); give it back with chown",
            metadata.uid(),
            metadata.gid()
        );
    }
    fs::rename(&temporary, path).map_err(failed)?;
    if let Some(dir) = path.parent() {
        File::open(dir)
            .and_then(|dir| dir.sync_all())
            .map_err(failed)?;
    }
    Ok(())
}

/// What a run of the updater reads on GitHub for `wanted`.
pub async fn read_release(
    github: &Github,
    wanted: &Version,
) -> Result<(pirc_release_info::ReleaseIndex, Option<ReleaseFacts>), String> {
    let failed = |failure: pirc_release_fetch::Failure| {
        format!("cannot read the release information: {}", failure.as_str())
    };
    let value = github.index().await.map_err(failed)?;
    let index = parse_index(&value.to_string())
        .map_err(|error| format!("the release index: {error}"))?
        .index;
    let tag = target::tag_of(&index, wanted)?.to_owned();
    let facts = github
        .release(&tag)
        .await
        .map_err(failed)?
        .map(|release| ReleaseFacts {
            tag: release.tag,
            file: release.parsed,
            github: release.github,
        });
    Ok((index, facts))
}

pub fn state_dir() -> PathBuf {
    std::env::var_os("PIRC_UPDATER_STATE_DIR")
        .filter(|dir| !dir.is_empty())
        .map_or_else(|| PathBuf::from(DEFAULT_STATE_DIR), PathBuf::from)
}

/// `pirc-updater compose status`.
pub fn status(options: &Options) -> Result<(), String> {
    let install = Install::open()?;
    let images = install.read(FILE)?;
    println!(
        "install: {} (project {})",
        install.dir.display(),
        install.project
    );
    println!("gateway image: {}", images.gateway);
    println!("node image: {}", images.node);
    match &images.web {
        Some(web) => println!("web image: {web}"),
        None => println!("web image: none (this install has no web service)"),
    }
    match install.installed(&images) {
        Ok(version) => println!("version: {version}"),
        Err(problem) => println!("version: unknown ({problem})"),
    }
    match install.read(PREVIOUS) {
        Ok(previous) => println!(
            "previous images: {} (pirc-updater compose rollback returns to them)",
            list(&previous)
        ),
        Err(_) => println!("previous images: none"),
    }
    let journal = Journal::open(&state_dir())?;
    match journal.active()? {
        Some(entry) => println!(
            "unfinished plan: {} ({} {} → {}), {}; the next update or rollback finishes it first",
            entry.plan.id,
            action_name(&entry.plan),
            entry.plan.from_version,
            entry.plan.to_version,
            entry.state
        ),
        None => match journal.last()? {
            Some(entry) => println!(
                "last plan: {} ({} {} → {}), {}",
                entry.plan.id,
                action_name(&entry.plan),
                entry.plan.from_version,
                entry.plan.to_version,
                entry.state
            ),
            None => println!("last plan: none"),
        },
    }
    images.check_names(&options.registry)
}

fn action_name(plan: &Plan) -> &'static str {
    match plan.action {
        Action::Update => "update",
        Action::Rollback => "rollback",
    }
}

fn list(images: &Images) -> String {
    let images: Vec<String> = images
        .services()
        .iter()
        .map(|(_, image)| image.to_string())
        .collect();
    images.join(", ")
}

/// Whether `reference` is a release's Web image, by its name.
fn is_web_image(reference: &str) -> bool {
    let name = reference.split('@').next().unwrap_or_default();
    let name = name.rsplit('/').next().unwrap_or_default();
    name.split(':').next() == Some("pirc-web")
}

fn has_web(plan: &Plan) -> bool {
    plan.changes.iter().any(|change| change.component == WEB)
}

/// The images a plan changes from (`from`) or to (`to`), with the updater's
/// own image as the image file names it now. The same holds for the Web image
/// of a plan that does not change it; an install that has no `web` service
/// any more gets none.
fn plan_images(plan: &Plan, to: bool, current: &Images) -> Result<Images, String> {
    let image = |component: &str| -> Result<ImageRef, String> {
        let change = plan
            .changes
            .iter()
            .find(|change| change.component == component)
            .ok_or_else(|| format!("plan {} has no {component}", plan.id))?;
        ImageRef::parse(if to { &change.to } else { &change.from })
    };
    let web = match &current.web {
        Some(_) if has_web(plan) => Some(image(WEB)?),
        web => web.clone(),
    };
    Ok(Images {
        gateway: image("gateway")?,
        node: image("chat")?,
        web,
        updater: current.updater.clone(),
    })
}

/// The images a prepared plan pulled are still here, labelled with its
/// version: a renewed plan downloads nothing (P37).
pub fn still_pulled(plan: &Plan) -> Result<(), String> {
    for change in &plan.changes {
        let gone = || {
            format!(
                "{} is no longer on this host; prepare the update again",
                change.to
            )
        };
        let image = docker::image(&change.to).map_err(|_| gone())?;
        if image.version.as_deref() != Some(plan.to_version.as_str()) {
            return Err(gone());
        }
    }
    Ok(())
}

/// Finishes an unfinished plan from its journal: before anything was
/// swapped it is aborted; after the commit it is done; in between, the
/// images it replaced, the previous-images file it found and, when
/// `restore`, the state from its snapshot are put back. Returns what
/// happened.
pub fn reconcile(
    install: &Install,
    mut entry: Entry,
    current: &Images,
    settle: Duration,
    restore: bool,
) -> Result<String, String> {
    let id = entry.plan.id.clone();
    let state = entry.state;
    let snapshots = Snapshots::new(&state_dir());
    if matches!(state, State::Committed | State::Resuming) {
        if state == State::Committed && entry.plan.consent == Consent::BoundGrant {
            entry.record(State::Resuming, "the Gateway resumes its queued work")?;
        }
        entry.record(State::Done, "finished after an interruption")?;
        snapshots.prune(None);
        return Ok(format!(
            "plan {id} was interrupted after its commit and is now done"
        ));
    }
    if state == State::BackingUp {
        snapshots.discard(&id);
        entry.record(
            State::Aborted,
            "interrupted while backing up; nothing was changed",
        )?;
        return Ok(format!(
            "plan {id} was interrupted while backing up, before anything was swapped; it is \
             aborted"
        ));
    }
    if !state.is_changing() {
        if entry.plan.consent == Consent::BoundGrant {
            // Prepared through the Gateway and not started: a run by hand
            // replaces it.
            entry.record(State::Aborted, "ended by a run of the updater by hand")?;
            return Ok(format!(
                "plan {id}, prepared through the Gateway, was {state}; it is aborted"
            ));
        }
        entry.record(State::Aborted, "interrupted before anything was swapped")?;
        return Ok(format!(
            "plan {id} was interrupted while {state}, before anything was swapped; it is aborted"
        ));
    }
    if !matches!(state, State::RollingBack | State::RecoveryRequired) {
        entry.record(State::RollingBack, "interrupted while changing the install")?;
    }
    let from = plan_images(&entry.plan, false, current)?;
    match put_back(install, &entry, &from, settle, &snapshots, restore) {
        Ok(()) => {
            entry.record(State::RolledBack, "restored after an interruption")?;
            Ok(format!(
                "plan {id} was interrupted while {state}; the install runs {} again",
                entry.plan.from_version
            ))
        }
        Err(problem) => {
            if entry.state != State::RecoveryRequired {
                entry.record(State::RecoveryRequired, &problem)?;
            }
            Err(format!(
                "plan {id} was interrupted while {state} and could not be restored: {problem}"
            ))
        }
    }
}

/// Opens the journal and finishes any unfinished plan first: a run that
/// finds one does only that, so a second plan never starts beside it.
fn open_journal(install: &Install, current: &Images, options: &Options) -> Result<Journal, String> {
    let journal = Journal::open(&state_dir())?;
    if let Some(entry) = journal.active()? {
        let done = reconcile(install, entry, current, options.settle, options.backup)?;
        return Err(format!(
            "{done}. Nothing else was done: run the command again"
        ));
    }
    Ok(journal)
}

/// Puts the install back as it was before the plan: the images and the
/// previous-images file it found, and, for a plan that was backed up and
/// when `restore`, the state from its snapshot, with both services stopped
/// while it is restored. The snapshot records where the state was taken
/// from, so nothing is read from the containers the failed update left.
fn put_back(
    install: &Install,
    entry: &Entry,
    images: &Images,
    settle: Duration,
    snapshots: &Snapshots,
    restore: bool,
) -> Result<(), String> {
    let keep = entry
        .keep
        .as_deref()
        .and_then(|text| Images::parse(text).ok());
    install.swap_files(images, keep.as_ref(), "Restored by pirc-updater.")?;
    if entry.backed_up && !restore {
        report!(
            Warn,
            "warning: --no-backup: the state from before plan {} is not restored; a service \
             that migrated its database may not start on the old images",
            entry.plan.id
        );
    }
    if entry.backed_up && restore {
        docker::stop(&install.project, &["chat", "gateway"])?;
        snapshots.restore(&entry.plan.id, true, entry.snapshot_transcripts)?;
        progress!(
            Info,
            "the gateway's and the chat node's state from before plan {} is restored",
            entry.plan.id
        );
    }
    install.start(images, settle)
}

/// Runs a plan from `ready` (by hand) or `backing_up` (approved through the
/// Gateway, which has drained): backs up, swaps, restarts, and commits when
/// every service stays up; otherwise puts back the images and the state it
/// replaced.
pub fn apply(
    install: &Install,
    entry: &mut Entry,
    current: &Images,
    next: &Images,
    settle: Duration,
    backup: bool,
) -> Result<(), String> {
    apply_with(install, entry, current, next, settle, backup, &Alone)
}

/// [`apply`] for a plan with participants on node hosts (P48): every host
/// backs up before any swaps, the nodes swap before this host, and the plan
/// commits only when every host is healthy.
pub fn apply_with(
    install: &Install,
    entry: &mut Entry,
    current: &Images,
    next: &Images,
    settle: Duration,
    backup: bool,
    cross: &dyn Cross,
) -> Result<(), String> {
    let id = entry.plan.id.clone();
    let snapshots = Snapshots::new(&state_dir());
    if backup || entry.plan.consent == Consent::BoundGrant {
        if entry.state != State::BackingUp {
            entry.record(State::BackingUp, "")?;
        }
        let backed_up = Hosts::of(&install.project)
            .and_then(|hosts| {
                snapshots.take(
                    &hosts,
                    &id,
                    &entry.plan.from_version,
                    entry.snapshot_transcripts,
                )
            })
            .and_then(|()| {
                cross
                    .backup(&id)
                    .and_then(|()| cross.begin_swap(&id))
                    .inspect_err(|_| snapshots.discard(&id))
            });
        if let Err(problem) = backed_up {
            cross.end(&id);
            let problem = match problem == CANCELLED {
                true => format!("{CANCELLED}; nothing was changed"),
                false => format!("the backup failed: {problem}; nothing was changed"),
            };
            entry.record(State::Aborted, &problem)?;
            return Err(problem);
        }
        progress!(Info, "the gateway's and the chat node's state is backed up");
        entry.record_backed_up()?;
    } else {
        report!(
            Warn,
            "warning: --no-backup: nothing is backed up, and a rollback restores no state"
        );
        entry.record(State::Swapping, "not backed up (--no-backup)")?;
    }
    let outcome = match cross.swap(&id) {
        Ok(()) => {
            install.swap_files(
                next,
                Some(current),
                &format!(
                    "Written by pirc-updater for {} (plan {}).",
                    entry.plan.to_version, entry.plan.id
                ),
            )?;
            entry.record(State::Restarting, "")?;
            install.start(next, settle).and_then(|()| {
                cross
                    .healthy(&id)
                    .map_err(|problem| format!("a node is not healthy: {problem}"))
            })
        }
        Err(problem) => Err(format!("a node did not swap: {problem}")),
    };
    match outcome {
        Ok(()) => {
            entry.record(State::AllHealthy, "")?;
            entry.record(State::Committed, "")?;
            if entry.plan.consent == Consent::BoundGrant {
                entry.record(State::Resuming, "the Gateway resumes its queued work")?;
            }
            entry.record(State::Done, "")?;
            cross.end(&id);
            snapshots.prune(None);
            Ok(())
        }
        Err(problem) => {
            report!(Error, "{problem}; returning to {}", entry.plan.from_version);
            entry.record(State::RollingBack, &problem)?;
            let put_back = put_back(install, entry, current, settle, &snapshots, true);
            cross.end(&id);
            match put_back {
                Ok(()) => {
                    entry.record(State::RolledBack, "")?;
                    snapshots.prune(None);
                    Err(format!(
                        "{problem}; the install runs {} again",
                        entry.plan.from_version
                    ))
                }
                Err(second) => {
                    entry.record(State::RecoveryRequired, &second)?;
                    Err(format!(
                        "{problem}; returning to {} failed too: {second}. The next update or \
                         rollback tries again (plan {})",
                        entry.plan.from_version, entry.plan.id
                    ))
                }
            }
        }
    }
}

/// Runs a plan approved through the Gateway once it has drained (`backing_up`):
/// the install must still run the images the plan changes from, and the
/// images it changes to must still be here, as prepared.
pub fn apply_granted(
    install: &Install,
    entry: &mut Entry,
    settle: Duration,
    cross: &dyn Cross,
) -> Result<(), String> {
    let checked = (|| {
        let current = install.read(FILE)?;
        let from = plan_images(&entry.plan, false, &current)?;
        // A plan prepared before the `web` service was added or removed
        // would leave it behind.
        if current != from || has_web(&entry.plan) != current.web.is_some() {
            return Err("the install's images changed after the plan was prepared".to_owned());
        }
        let next = plan_images(&entry.plan, true, &current)?;
        for (_, image) in next.services() {
            let pulled = docker::image(&image.to_string())
                .map_err(|_| format!("{image} is no longer here"))?;
            if pulled.version.as_deref() != Some(entry.plan.to_version.as_str()) {
                return Err(format!("{image} is not labelled {}", entry.plan.to_version));
            }
        }
        Ok((current, next))
    })();
    match checked {
        Ok((current, next)) => apply_with(install, entry, &current, &next, settle, true, cross),
        Err(problem) => {
            let problem = format!("{problem}; nothing was changed");
            entry.record(State::Aborted, &problem)?;
            Err(problem)
        }
    }
}

/// One change per service both hold, `current` and `next` naming the same ones.
pub fn changes(current: &Images, next: &Images) -> Vec<Change> {
    current
        .services()
        .into_iter()
        .zip(next.services())
        .map(|((service, from), (_, to))| Change {
            component: service.to_owned(),
            from: from.to_string(),
            to: to.to_string(),
        })
        .collect()
}

pub fn compose_install(install: &Install) -> InstallKind {
    InstallKind::Compose {
        project: install.project.clone(),
        dir: install.dir.display().to_string(),
    }
}

/// The previous-images file as it is now, kept in the journal.
pub fn kept(install: &Install) -> Option<String> {
    fs::read_to_string(install.dir.join(PREVIOUS)).ok()
}

/// An update the updater has checked: the plan to record and the images it
/// leads to.
pub struct Checked {
    pub plan: Plan,
    pub next: Images,
    /// The release's updater, installed after the plan is done.
    pub updater: Option<ImageRef>,
    /// When the release's waiting period ends.
    pub waiting_until: Timestamp,
    /// The waiting period is not over.
    pub early: bool,
    /// The snapshot copies the node's transcripts and uploads (P51).
    pub snapshot_transcripts: bool,
}

/// Reads the release of `wanted` on GitHub and checks it as step 0 says,
/// for the install running `current`; the plan is approved by `consent`.
pub async fn check_update(
    install: &Install,
    current: &Images,
    github: &Github,
    wanted: &Version,
    options: &Options,
    consent: Consent,
) -> Result<Checked, String> {
    let installed = install.installed(current)?;
    let (index, facts) = read_release(github, wanted).await?;
    let target = target::choose(
        &index,
        facts,
        &Request {
            installed: &installed,
            wanted,
            allow_prereleases: options.allow_prereleases,
            inside_waiting_period: options.inside_waiting_period,
            now: now(),
            registry: &options.registry,
        },
        current.web.is_some(),
    )?;
    let next = Images {
        gateway: target.gateway.clone(),
        node: target.node.clone(),
        web: target.web.clone(),
        updater: current.updater.clone(),
    };
    let plan = Plan {
        format: PLAN_FORMAT,
        id: new_id()?,
        action: Action::Update,
        consent,
        install: compose_install(install),
        from_version: installed.to_string(),
        to_version: target.version.to_string(),
        release: Some(Release {
            tag: format!("v{}", target.version),
            published_at: target.published_at.to_rfc3339(),
        }),
        changes: changes(current, &next),
        created_at: now().to_rfc3339(),
    };
    Ok(Checked {
        plan,
        next,
        updater: target.updater,
        waiting_until: Timestamp::from_unix(target.published_at.unix() + target.wait_hours * 3600),
        early: target.early,
        snapshot_transcripts: target.rewrites,
    })
}

/// Pulls the images of `next` by digest and checks that each is labelled
/// `version`; each pull is stopped after `limit`, when one is given. Nothing
/// is started or changed.
pub fn pull(next: &Images, version: &str, limit: Option<Duration>) -> Result<(), String> {
    for (_, image) in next.services() {
        match limit {
            Some(limit) => docker::pull_within(&image.to_string(), limit)?,
            None => docker::pull(&image.to_string())?,
        }
        let pulled = docker::image(&image.to_string())?;
        if pulled.version.as_deref() != Some(version) {
            return Err(format!(
                "{image} is labelled {}, not {version}",
                pulled.version.as_deref().unwrap_or("without a version"),
            ));
        }
    }
    Ok(())
}

/// `pirc-updater compose update <version>`.
pub async fn update(github: &Github, wanted: &Version, options: &Options) -> Result<(), String> {
    let install = Install::open()?;
    let current = install.read(FILE)?;
    current.check_names(&options.registry)?;
    let journal = open_journal(&install, &current, options)?;
    let checked = check_update(
        &install,
        &current,
        github,
        wanted,
        options,
        Consent::OwnerCli,
    )
    .await?;
    if let Some(updater) = &checked.updater {
        crate::compose_self::record_next(&state_dir(), &checked.plan.to_version, updater)?;
    }
    let plan = &checked.plan;
    progress!(
        Info,
        "plan {}: update {} from {} to {} (published {}{})",
        plan.id,
        install.project,
        plan.from_version,
        plan.to_version,
        plan.release
            .as_ref()
            .map_or("", |release| release.published_at.as_str()),
        if checked.early {
            ", inside its waiting period"
        } else {
            ""
        }
    );
    println!(
        "a run by hand does not drain: replies in progress end, and if the update is rolled \
         back, what was written during it is lost (update from the App to drain first)"
    );
    let to_version = plan.to_version.clone();
    let mut entry = journal.begin(
        checked.plan,
        kept(&install),
        Some(checked.waiting_until),
        checked.snapshot_transcripts,
    )?;
    if let Err(problem) = pull(&checked.next, &to_version, None) {
        entry.record(State::Aborted, &problem)?;
        return Err(format!("{problem}: nothing was changed"));
    }
    entry.record(State::Ready, "")?;
    apply(
        &install,
        &mut entry,
        &current,
        &checked.next,
        options.settle,
        options.backup,
    )?;
    progress!(Info, "updated to {to_version}");
    Ok(())
}

/// The images a rollback returns to, from the previous-images file. The
/// updater never changes its own image. An install that has the `web` service
/// needs its image there too, or the Web client would stay on the newer
/// release; one that has none gets none.
fn rollback_target(current: &Images, mut previous: Images) -> Result<Images, String> {
    previous.updater = current.updater.clone();
    match (&current.web, &previous.web) {
        (Some(_), None) => Err(format!(
            "{PREVIOUS} has no {WEB_VAR}, so the {WEB} service would stay on the newer release; \
             add the Web image of the release it names to it (docs/deploy/docker.md). Nothing \
             was changed"
        )),
        (None, _) => {
            previous.web = None;
            Ok(previous)
        }
        (Some(_), Some(_)) => Ok(previous),
    }
}

/// `pirc-updater compose rollback`: back to the images in the previous file.
pub fn rollback(options: &Options) -> Result<(), String> {
    let install = Install::open()?;
    let current = install.read(FILE)?;
    let journal = open_journal(&install, &current, options)?;
    return_to_previous(&install, &current, &journal, options)
}

fn return_to_previous(
    install: &Install,
    current: &Images,
    journal: &Journal,
    options: &Options,
) -> Result<(), String> {
    let previous = install
        .read(PREVIOUS)
        .map_err(|error| format!("nothing to return to: {error}"))?;
    previous.check_names(&options.registry)?;
    let previous = rollback_target(current, previous)?;
    let installed = install
        .installed(current)
        .map_or_else(|_| "unknown".to_owned(), |version| version.to_string());
    for (_, image) in previous.services() {
        if docker::image(&image.to_string()).is_err() {
            docker::pull(&image.to_string())?;
        }
    }
    let to_version = docker::image(&previous.gateway.to_string())?
        .version
        .unwrap_or_else(|| "unknown".to_owned());
    let plan = Plan {
        format: PLAN_FORMAT,
        id: new_id()?,
        action: Action::Rollback,
        consent: Consent::OwnerCli,
        install: compose_install(install),
        from_version: installed,
        to_version,
        release: None,
        changes: changes(current, &previous),
        created_at: now().to_rfc3339(),
    };
    progress!(
        Info,
        "plan {}: return {} to {}",
        plan.id,
        install.project,
        list(&previous)
    );
    let mut entry = journal.begin(plan, kept(install), None, false)?;
    entry.record(State::Ready, "")?;
    apply(
        install,
        &mut entry,
        current,
        &previous,
        options.settle,
        options.backup,
    )?;
    progress!(Info, "the install runs {}", entry.plan.to_version);
    Ok(())
}

#[cfg(test)]
mod tests;
