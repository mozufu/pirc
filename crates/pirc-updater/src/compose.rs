//! Updating a Compose install (step 5d, first part): run by the owner from
//! the install directory, so starting it is the owner's consent. Each update
//! or rollback is a plan recorded in the journal (step 6), so an
//! interrupted run is finished or rolled back by the next one. The plan API,
//! the consent token and the coordinated drain and backup come with step 6;
//! until then this does what a careful manual update does, with the release
//! checks of step 0 and an automatic return to the previous images when a
//! service does not come up.

use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{MetadataExt, PermissionsExt, chown};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use pirc_release_fetch::Github;
use pirc_release_info::{ReleaseFacts, Version, parse_index};
use pirc_update_plan::{
    Action, Change, Consent, FORMAT as PLAN_FORMAT, Install as InstallKind, Plan, Release, State,
};

use crate::docker;
use crate::images::{FILE, ImageRef, Images, PREVIOUS};
use crate::journal::{DEFAULT_STATE_DIR, Entry, Journal, new_id, now};
use crate::target::{self, Request};

/// The services the updater recreates, in order; `net` holds the network
/// namespace and is never part of an update.
const SERVICES: [&str; 2] = ["gateway", "chat"];
const LOCK: &str = "pirc-updater.lock";

pub struct Options {
    pub allow_prereleases: bool,
    pub inside_waiting_period: bool,
    /// How long a recreated service must keep running unchanged.
    pub settle: Duration,
    /// Where the release images come from.
    pub registry: String,
}

/// The install in the current directory.
struct Install {
    dir: PathBuf,
    project: String,
    /// Held while the updater works, so two runs never overlap.
    _lock: File,
}

impl Install {
    fn open() -> Result<Self, String> {
        let dir =
            std::env::current_dir().map_err(|error| format!("no working directory: {error}"))?;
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
        lock.try_lock()
            .map_err(|_| "another pirc-updater is working on this install".to_owned())?;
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
        Ok(Self {
            dir,
            project,
            _lock: lock,
        })
    }

    fn read(&self, name: &str) -> Result<Images, String> {
        let text = fs::read_to_string(self.dir.join(name))
            .map_err(|error| format!("cannot read {name}: {error}"))?;
        Images::parse(&text).map_err(|error| format!("{name}: {error}"))
    }

    /// The version both services run; they must run the images of the
    /// image file and agree.
    fn installed(&self, images: &Images) -> Result<Version, String> {
        let mut versions = Vec::new();
        for (service, image) in SERVICES.iter().zip([&images.gateway, &images.node]) {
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
            versions.push(
                Version::parse(&version)
                    .map_err(|_| format!("{service}'s image has the version label `{version}`"))?,
            );
        }
        if versions[0] != versions[1] {
            return Err(format!(
                "gateway runs {} and chat runs {}: one version per install",
                versions[0], versions[1]
            ));
        }
        Ok(versions.swap_remove(0))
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
        for (service, image) in SERVICES.iter().zip([&images.gateway, &images.node]) {
            let expected = docker::image(&image.to_string())?.id;
            docker::up(&self.project, service)?;
            self.settle(service, &expected, settle)?;
            println!("{service} is running {image}");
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
        eprintln!(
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
async fn read_release(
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

fn state_dir() -> PathBuf {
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
    match install.installed(&images) {
        Ok(version) => println!("version: {version}"),
        Err(problem) => println!("version: unknown ({problem})"),
    }
    match install.read(PREVIOUS) {
        Ok(previous) => println!(
            "previous images: {}, {} (pirc-updater compose rollback returns to them)",
            previous.gateway, previous.node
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

/// The images a plan changes from (`from`) or to (`to`), with the updater's
/// own image as the image file names it now.
fn plan_images(plan: &Plan, to: bool, updater: &ImageRef) -> Result<Images, String> {
    let image = |component: &str| -> Result<ImageRef, String> {
        let change = plan
            .changes
            .iter()
            .find(|change| change.component == component)
            .ok_or_else(|| format!("plan {} has no {component}", plan.id))?;
        ImageRef::parse(if to { &change.to } else { &change.from })
    };
    Ok(Images {
        gateway: image("gateway")?,
        node: image("chat")?,
        updater: updater.clone(),
    })
}

/// Finishes an unfinished plan from its journal: before anything was
/// swapped it is aborted; after the commit it is done; in between, the
/// images it replaced and the previous-images file it found are put back.
/// Returns what happened.
fn reconcile(
    install: &Install,
    mut entry: Entry,
    current: &Images,
    settle: Duration,
) -> Result<String, String> {
    let id = entry.plan.id.clone();
    let state = entry.state;
    if matches!(state, State::Committed | State::Resuming) {
        entry.record(State::Done, "finished after an interruption")?;
        return Ok(format!(
            "plan {id} was interrupted after its commit and is now done"
        ));
    }
    if !state.is_changing() {
        entry.record(State::Aborted, "interrupted before anything was swapped")?;
        return Ok(format!(
            "plan {id} was interrupted while {state}, before anything was swapped; it is aborted"
        ));
    }
    if !matches!(state, State::RollingBack | State::RecoveryRequired) {
        entry.record(State::RollingBack, "interrupted while changing the install")?;
    }
    let from = plan_images(&entry.plan, false, &current.updater)?;
    let keep = entry
        .keep
        .as_deref()
        .and_then(|text| Images::parse(text).ok());
    let restored = install
        .swap_files(&from, keep.as_ref(), "Restored by pirc-updater.")
        .and_then(|()| install.start(&from, settle));
    match restored {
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
fn open_journal(install: &Install, current: &Images, settle: Duration) -> Result<Journal, String> {
    let journal = Journal::open(&state_dir())?;
    if let Some(entry) = journal.active()? {
        let done = reconcile(install, entry, current, settle)?;
        return Err(format!(
            "{done}. Nothing else was done: run the command again"
        ));
    }
    Ok(journal)
}

/// Runs a plan from `ready`: swaps, restarts, and commits when every
/// service stays up; otherwise rolls back to the images it replaced.
fn apply(
    install: &Install,
    entry: &mut Entry,
    current: &Images,
    next: &Images,
    settle: Duration,
) -> Result<(), String> {
    entry.record(State::Swapping, "")?;
    install.swap_files(
        next,
        Some(current),
        &format!(
            "Written by pirc-updater for {} (plan {}).",
            entry.plan.to_version, entry.plan.id
        ),
    )?;
    entry.record(State::Restarting, "")?;
    match install.start(next, settle) {
        Ok(()) => {
            entry.record(State::AllHealthy, "")?;
            entry.record(State::Committed, "")?;
            entry.record(State::Done, "")
        }
        Err(problem) => {
            eprintln!("{problem}; returning to {}", entry.plan.from_version);
            entry.record(State::RollingBack, &problem)?;
            let keep = entry
                .keep
                .as_deref()
                .and_then(|text| Images::parse(text).ok());
            let restored = install
                .swap_files(current, keep.as_ref(), "Restored by pirc-updater.")
                .and_then(|()| install.start(current, settle));
            match restored {
                Ok(()) => {
                    entry.record(State::RolledBack, "")?;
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

fn changes(current: &Images, next: &Images) -> Vec<Change> {
    vec![
        Change {
            component: "gateway".to_owned(),
            from: current.gateway.to_string(),
            to: next.gateway.to_string(),
        },
        Change {
            component: "chat".to_owned(),
            from: current.node.to_string(),
            to: next.node.to_string(),
        },
    ]
}

fn compose_install(install: &Install) -> InstallKind {
    InstallKind::Compose {
        project: install.project.clone(),
        dir: install.dir.display().to_string(),
    }
}

/// The previous-images file as it is now, kept in the journal.
fn kept(install: &Install) -> Option<String> {
    fs::read_to_string(install.dir.join(PREVIOUS)).ok()
}

/// `pirc-updater compose update <version>`.
pub async fn update(github: &Github, wanted: &Version, options: &Options) -> Result<(), String> {
    let install = Install::open()?;
    let current = install.read(FILE)?;
    current.check_names(&options.registry)?;
    let journal = open_journal(&install, &current, options.settle)?;
    let installed = install.installed(&current)?;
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
    )?;
    let next = Images {
        gateway: target.gateway.clone(),
        node: target.node.clone(),
        updater: current.updater.clone(),
    };
    let plan = Plan {
        format: PLAN_FORMAT,
        id: new_id()?,
        action: Action::Update,
        consent: Consent::OwnerCli,
        install: compose_install(&install),
        from_version: installed.to_string(),
        to_version: target.version.to_string(),
        release: Some(Release {
            tag: format!("v{}", target.version),
            published_at: target.published_at.to_rfc3339(),
        }),
        changes: changes(&current, &next),
        created_at: now().to_rfc3339(),
    };
    println!(
        "plan {}: update {} from {installed} to {} (published {}{})",
        plan.id,
        install.project,
        target.version,
        target.published_at.to_rfc3339(),
        if target.early {
            ", inside its waiting period"
        } else {
            ""
        }
    );
    println!(
        "this updater does not drain or back up yet: replies in progress end, and returning \
         to {installed} keeps no data written after a migration (back up first, see \
         docs/deploy/docker.md)"
    );
    let mut entry = journal.begin(plan, kept(&install))?;
    for image in [&next.gateway, &next.node] {
        let checked = docker::pull(&image.to_string())
            .and_then(|()| docker::image(&image.to_string()))
            .and_then(|pulled| {
                if pulled.version.as_deref() == Some(&target.version.to_string()) {
                    Ok(())
                } else {
                    Err(format!(
                        "{image} is labelled {}, not {}",
                        pulled.version.as_deref().unwrap_or("without a version"),
                        target.version
                    ))
                }
            });
        if let Err(problem) = checked {
            entry.record(State::Aborted, &problem)?;
            return Err(format!("{problem}: nothing was changed"));
        }
    }
    entry.record(State::Ready, "")?;
    apply(&install, &mut entry, &current, &next, options.settle)?;
    println!("updated to {}", target.version);
    Ok(())
}

/// `pirc-updater compose rollback`: back to the images in the previous file.
pub fn rollback(options: &Options) -> Result<(), String> {
    let install = Install::open()?;
    let current = install.read(FILE)?;
    let journal = open_journal(&install, &current, options.settle)?;
    let mut previous = install
        .read(PREVIOUS)
        .map_err(|error| format!("nothing to return to: {error}"))?;
    previous.check_names(&options.registry)?;
    // The updater never changes its own image.
    previous.updater = current.updater.clone();
    let installed = install
        .installed(&current)
        .map_or_else(|_| "unknown".to_owned(), |version| version.to_string());
    for image in [&previous.gateway, &previous.node] {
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
        install: compose_install(&install),
        from_version: installed,
        to_version,
        release: None,
        changes: changes(&current, &previous),
        created_at: now().to_rfc3339(),
    };
    println!(
        "plan {}: return {} to {}, {}",
        plan.id, install.project, previous.gateway, previous.node
    );
    let mut entry = journal.begin(plan, kept(&install))?;
    entry.record(State::Ready, "")?;
    apply(&install, &mut entry, &current, &previous, options.settle)?;
    println!("the install runs {}", entry.plan.to_version);
    Ok(())
}
