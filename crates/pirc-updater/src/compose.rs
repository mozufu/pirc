//! Updating a Compose install (step 5d, first part): run by the owner from
//! the install directory, so starting it is the owner's consent. The plan
//! API, the consent token and the coordinated drain and backup come with
//! step 6; until then this does what a careful manual update does, with
//! the release checks of step 0 and an automatic return to the previous
//! images when a service does not come up.

use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{MetadataExt, PermissionsExt, chown};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use pirc_release_fetch::Github;
use pirc_release_info::{ReleaseFacts, Timestamp, Version, parse_index};

use crate::docker;
use crate::images::{FILE, Images, PREVIOUS};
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

fn now() -> Timestamp {
    let seconds = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |elapsed| elapsed.as_secs());
    Timestamp::from_unix(i64::try_from(seconds).unwrap_or(i64::MAX))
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
    images.check_names(&options.registry)
}

/// `pirc-updater compose update <version>`.
pub async fn update(github: &Github, wanted: &Version, options: &Options) -> Result<(), String> {
    let install = Install::open()?;
    let current = install.read(FILE)?;
    current.check_names(&options.registry)?;
    let installed = install.installed(&current)?;
    // Kept as it is if the update has to be undone, so that a later
    // rollback never returns to the release that failed.
    let before = install.read(PREVIOUS).ok();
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
    println!(
        "updating {} from {installed} to {} (published {}{})",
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
    let next = Images {
        gateway: target.gateway.clone(),
        node: target.node.clone(),
        updater: current.updater.clone(),
    };
    for image in [&next.gateway, &next.node] {
        docker::pull(&image.to_string())?;
        let pulled = docker::image(&image.to_string())?;
        if pulled.version.as_deref() != Some(&target.version.to_string()) {
            return Err(format!(
                "{image} is labelled {}, not {}: nothing was changed",
                pulled.version.as_deref().unwrap_or("without a version"),
                target.version
            ));
        }
    }
    install.swap_files(
        &next,
        Some(&current),
        &format!("Written by pirc-updater for {}.", target.version),
    )?;
    if let Err(problem) = install.start(&next, options.settle) {
        eprintln!("{problem}; returning to {installed}");
        let restored = install
            .swap_files(&current, before.as_ref(), "Restored by pirc-updater.")
            .and_then(|()| install.start(&current, options.settle));
        return Err(match restored {
            Ok(()) => format!("{problem}; the install runs {installed} again"),
            Err(second) => format!(
                "{problem}; returning to {installed} failed too: {second}. See \
                 pirc-updater compose status for the images {FILE} names"
            ),
        });
    }
    println!("updated to {}", target.version);
    Ok(())
}

/// `pirc-updater compose rollback`: back to the images in the previous file.
pub fn rollback(options: &Options) -> Result<(), String> {
    let install = Install::open()?;
    let current = install.read(FILE)?;
    let previous = install
        .read(PREVIOUS)
        .map_err(|error| format!("nothing to return to: {error}"))?;
    previous.check_names(&options.registry)?;
    for image in [&previous.gateway, &previous.node] {
        if docker::image(&image.to_string()).is_err() {
            docker::pull(&image.to_string())?;
        }
    }
    println!(
        "returning {} to {}, {}",
        install.project, previous.gateway, previous.node
    );
    install.swap_files(&previous, Some(&current), "Restored by pirc-updater.")?;
    install.start(&previous, options.settle)?;
    match install.installed(&previous) {
        Ok(version) => println!("the install runs {version}"),
        Err(problem) => println!("the previous images run ({problem})"),
    }
    Ok(())
}
