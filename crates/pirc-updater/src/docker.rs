//! The Docker CLI and its Compose plugin, as a manual update would use them
//! (P46): the updater never talks to the Docker API itself and never
//! reimplements Compose. Every call is a fixed argument list; nothing is
//! passed through a shell.

use std::process::{Command, Stdio};

use serde_json::Value;

use crate::images::FILE;

const SERVICE_LABEL: &str = "com.docker.compose.service";
const PROJECT_LABEL: &str = "com.docker.compose.project";
const WORKING_DIR_LABEL: &str = "com.docker.compose.project.working_dir";
const VERSION_LABEL: &str = "org.opencontainers.image.version";

/// `docker <args>` in the install directory. `PWD` is set to it as a shell
/// would: compose.yaml mounts the install at that same path for the updater
/// (`${PWD}`), and inside the updater's container no shell sets it.
fn docker(args: &[&str]) -> Command {
    let mut command = Command::new("docker");
    command.args(args);
    if let Ok(dir) = std::env::current_dir() {
        command.env("PWD", dir);
    }
    command
}

/// Runs `docker <args>` and returns its standard output.
fn output(args: &[&str]) -> Result<String, String> {
    #[cfg(test)]
    if let Some(answer) = stand_in::answer(args) {
        return answer;
    }
    let result = docker(args)
        .stdin(Stdio::null())
        .output()
        .map_err(|error| format!("cannot run docker: {error}"))?;
    if result.status.success() {
        Ok(String::from_utf8_lossy(&result.stdout).into_owned())
    } else {
        Err(format!(
            "docker {} failed: {}",
            args.first().copied().unwrap_or_default(),
            String::from_utf8_lossy(&result.stderr).trim()
        ))
    }
}

/// Runs `docker <args>` with its output shown to the owner.
fn visible(args: &[&str]) -> Result<(), String> {
    #[cfg(test)]
    if let Some(answer) = stand_in::answer(args) {
        return answer.map(drop);
    }
    let status = docker(args)
        .stdin(Stdio::null())
        .status()
        .map_err(|error| format!("cannot run docker: {error}"))?;
    if status.success() {
        Ok(())
    } else {
        Err(format!("docker {} failed ({status})", args.join(" ")))
    }
}

fn inspect(args: &[&str]) -> Result<Value, String> {
    let text = output(args)?;
    let value: Value =
        serde_json::from_str(&text).map_err(|_| "docker inspect gave no JSON".to_owned())?;
    value
        .as_array()
        .and_then(|items| items.first())
        .cloned()
        .ok_or_else(|| "docker inspect found nothing".to_owned())
}

/// The Compose projects whose `gateway` service was started from `dir`.
pub fn projects_in(dir: &str) -> Result<Vec<String>, String> {
    let text = output(&[
        "ps",
        "--all",
        "--filter",
        &format!("label={SERVICE_LABEL}=gateway"),
        "--filter",
        &format!("label={WORKING_DIR_LABEL}={dir}"),
        "--format",
        &format!("{{{{.Label \"{PROJECT_LABEL}\"}}}}"),
    ])?;
    let mut projects: Vec<String> = text.lines().map(str::to_owned).collect();
    projects.sort();
    projects.dedup();
    Ok(projects)
}

/// The `docker compose` arguments for this install: always the project
/// and the image file, never `.env` (P46).
fn compose<'a>(project: &'a str, rest: &[&'a str]) -> Vec<&'a str> {
    let mut args = vec!["compose", "--project-name", project, "--env-file", FILE];
    args.extend_from_slice(rest);
    args
}

/// The services `compose.yaml` defines.
pub fn services(project: &str) -> Result<Vec<String>, String> {
    Ok(output(&compose(project, &["config", "--services"]))?
        .lines()
        .map(str::to_owned)
        .collect())
}

/// Recreates `service` alone from the images in the image file, without
/// pulling (the updater has pulled them by digest).
pub fn up(project: &str, service: &str) -> Result<(), String> {
    visible(&compose(
        project,
        &["up", "--detach", "--no-deps", "--pull", "never", service],
    ))
}

/// Starts a one-off container of the `updater` service from `image`, in the
/// background, running `args`: the helper that updates the updater
/// (compose_self.rs). It is not part of the service, so recreating the
/// service does not stop it.
pub fn run_helper(project: &str, image: &str, name: &str, args: &[&str]) -> Result<(), String> {
    let mut rest = vec![
        "run",
        "--detach",
        "--rm",
        "--no-deps",
        // No `--pull never`: Debian's Compose 2.26 has none for `run`. The
        // caller pulled the image first, so `run` finds it and pulls nothing.
        "--name",
        name,
        "updater",
    ];
    rest.extend_from_slice(args);
    let compose_args = compose(project, &rest);
    let status = docker(&compose_args)
        // The shell's value wins over the image file's.
        .env("PIRC_UPDATER_IMAGE", image)
        .stdin(Stdio::null())
        .status()
        .map_err(|error| format!("cannot run docker: {error}"))?;
    if status.success() {
        Ok(())
    } else {
        Err(format!("docker compose run {name} failed ({status})"))
    }
}

/// Stops `services` (their containers stay, to be recreated by [`up`]).
pub fn stop(project: &str, services: &[&str]) -> Result<(), String> {
    let mut rest = vec!["stop"];
    rest.extend_from_slice(services);
    visible(&compose(project, &rest))
}

pub fn pull(reference: &str) -> Result<(), String> {
    visible(&["pull", "--quiet", reference])
}

/// `docker pull`, stopped when it takes longer than `limit` (a registry that
/// stops answering must not hold the install lock for ever).
pub fn pull_within(reference: &str, limit: std::time::Duration) -> Result<(), String> {
    #[cfg(test)]
    if let Some(answer) = stand_in::answer(&["pull", "--quiet", reference]) {
        return answer.map(drop);
    }
    let mut child = docker(&["pull", "--quiet", reference])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        // Docker's reason for a failure goes to the service's log.
        .stderr(Stdio::inherit())
        .spawn()
        .map_err(|error| format!("cannot run docker: {error}"))?;
    let start = std::time::Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(status)) if status.success() => return Ok(()),
            Ok(Some(status)) => return Err(format!("docker pull {reference} failed ({status})")),
            Ok(None) if start.elapsed() >= limit => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(format!(
                    "docker pull {reference} took longer than {} minutes",
                    limit.as_secs() / 60
                ));
            }
            Ok(None) => std::thread::sleep(std::time::Duration::from_millis(500)),
            Err(error) => return Err(format!("cannot wait for docker pull: {error}")),
        }
    }
}

/// A local image: its ID and its version label.
pub struct Image {
    pub id: String,
    pub version: Option<String>,
}

pub fn image(reference: &str) -> Result<Image, String> {
    let value = inspect(&["image", "inspect", reference])?;
    Ok(Image {
        id: string(&value, &["Id"]),
        version: label(&value, VERSION_LABEL),
    })
}

/// A service's container as Docker reports it.
pub struct Container {
    /// The reference it was created from (`Config.Image`).
    pub reference: String,
    pub image_id: String,
    /// The image's version label (containers carry their image's labels).
    pub version: Option<String>,
    pub running: bool,
    pub restarting: bool,
    pub restart_count: u64,
    /// Its environment, `NAME=value` (`Config.Env`).
    pub env: Vec<String>,
}

/// The container of `service` in `project`; `None` when there is none.
pub fn container(project: &str, service: &str) -> Result<Option<Container>, String> {
    let ids = output(&[
        "ps",
        "--all",
        "--quiet",
        "--filter",
        &format!("label={PROJECT_LABEL}={project}"),
        "--filter",
        &format!("label={SERVICE_LABEL}={service}"),
    ])?;
    let ids: Vec<&str> = ids.lines().collect();
    match ids.as_slice() {
        [] => Ok(None),
        [id] => {
            let value = inspect(&["container", "inspect", id])?;
            Ok(Some(Container {
                reference: string(&value, &["Config", "Image"]),
                image_id: string(&value, &["Image"]),
                version: label(&value, VERSION_LABEL),
                running: value.pointer("/State/Running") == Some(&Value::Bool(true)),
                restarting: value.pointer("/State/Restarting") == Some(&Value::Bool(true)),
                restart_count: value
                    .get("RestartCount")
                    .and_then(Value::as_u64)
                    .unwrap_or(0),
                env: value
                    .pointer("/Config/Env")
                    .and_then(Value::as_array)
                    .map(|items| {
                        items
                            .iter()
                            .filter_map(Value::as_str)
                            .map(str::to_owned)
                            .collect()
                    })
                    .unwrap_or_default(),
            }))
        }
        _ => Err(format!(
            "{project} has more than one {service} container; remove the extra ones first"
        )),
    }
}

fn string(value: &Value, path: &[&str]) -> String {
    path.iter()
        .try_fold(value, |value, key| value.get(key))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_owned()
}

fn label(value: &Value, name: &str) -> Option<String> {
    value
        .pointer("/Config/Labels")
        .and_then(|labels| labels.get(name))
        .and_then(Value::as_str)
        .map(str::to_owned)
}

/// Unit tests answer the Docker CLI themselves, so that none of them runs
/// Docker: one stand-in per test thread.
#[cfg(test)]
pub mod stand_in {
    use std::cell::RefCell;

    type Answer = Box<dyn FnMut(&[&str]) -> Result<String, String>>;

    thread_local! {
        static STAND_IN: RefCell<Option<Answer>> = const { RefCell::new(None) };
    }

    pub fn set(answer: impl FnMut(&[&str]) -> Result<String, String> + 'static) {
        STAND_IN.with(|stand_in| *stand_in.borrow_mut() = Some(Box::new(answer)));
    }

    pub(super) fn answer(args: &[&str]) -> Option<Result<String, String>> {
        STAND_IN.with(|stand_in| stand_in.borrow_mut().as_mut().map(|answer| answer(args)))
    }
}
