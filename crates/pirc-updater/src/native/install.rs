//! `pirc-updater install` and `uninstall` for a native install (P46).
//!
//! `install` registers one service: what it runs (`--service gateway|chat|
//! node`), its systemd unit or launchd label (`--name`) and, for the
//! Gateway and the chat node, the state directory the backup copies
//! (`--state`). It checks that the service starts from `<root>/current/bin/`
//! and that its manager knows it, records it in the updater's owner-only
//! state directory, and writes the updater's own unit or LaunchAgent; in
//! system mode also the polkit rule that lets the `pirc-updater` account
//! start, stop and restart the registered units, and restart the one-shot
//! unit that backs their state up, and nothing else (that unit and what it
//! does are in statejob.rs). It never starts or enables anything: it prints
//! the command that does.
//!
//! Same-user mode runs as the user who runs pirc and refuses an install
//! root it cannot write. System mode runs as root, once, as the
//! administrator's step: the accounts must exist; the root and the updater's
//! state directory are given to `pirc-updater`. The services' state stays
//! theirs: the updater never reads it.

use std::fs;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, chown};
use std::path::{Path, PathBuf};

use pirc_update_plan::{NativeMode, Role};

use super::releases::Releases;
use super::service::{Manager, Runner};
use super::statejob;
use super::{Registered, Registration, parse_role, role_name};

/// The updater's own systemd unit.
pub const UPDATER_UNIT: &str = "pirc-updater.service";
/// The updater's own LaunchAgent label.
pub const UPDATER_LABEL: &str = "dev.pirc.updater";
/// The account that runs the updater in system mode.
pub const UPDATER_ACCOUNT: &str = "pirc-updater";
/// The account that runs the pirc services in system mode.
pub const SERVICE_ACCOUNT: &str = "pirc";
/// The state job's unit, in the system units.
const STATE_UNIT: &str = statejob::UNIT;
/// The polkit rule, under the prefix.
const POLKIT_RULE: &str = "etc/polkit-1/rules.d/50-pirc-updater.rules";
/// System units, under the prefix.
const SYSTEM_UNITS: &str = "etc/systemd/system";

/// What `install` was asked.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Request {
    pub mode: NativeMode,
    pub root: PathBuf,
    pub role: Role,
    pub name: String,
    pub state: Option<PathBuf>,
    /// An archive to unpack as the first release, when the root has none.
    pub archive: Option<PathBuf>,
}

impl Request {
    pub fn parse(args: &[String]) -> Result<Self, String> {
        let mut words = args.iter().map(String::as_str);
        let mut mode = None;
        let mut root = None;
        let mut role = None;
        let mut name = None;
        let mut state = None;
        let mut archive = None;
        let absolute = |flag: &str, path: Option<&str>| -> Result<PathBuf, String> {
            let path = path.ok_or_else(|| format!("{flag} takes a path"))?;
            if !path.starts_with('/') {
                return Err(format!("{flag} takes an absolute path"));
            }
            Ok(PathBuf::from(path))
        };
        while let Some(word) = words.next() {
            match word {
                "--mode" => {
                    mode = Some(match words.next() {
                        Some("user") => NativeMode::User,
                        Some("system") => NativeMode::System,
                        _ => return Err("--mode takes user or system".to_owned()),
                    });
                }
                "--root" => root = Some(absolute("--root", words.next())?),
                "--service" => {
                    role = Some(parse_role(words.next().ok_or("--service takes a role")?)?);
                }
                "--name" => {
                    let unit = words.next().ok_or("--name takes a unit or label")?;
                    if unit.is_empty()
                        || !unit.chars().all(|c| {
                            c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_' | '@')
                        })
                    {
                        return Err(format!("`{unit}` is not a unit or label"));
                    }
                    name = Some(unit.to_owned());
                }
                "--state" => state = Some(absolute("--state", words.next())?),
                "--archive" => archive = Some(absolute("--archive", words.next())?),
                other => return Err(format!("unknown argument `{other}`")),
            }
        }
        Ok(Self {
            mode: mode.ok_or("install needs --mode user or system")?,
            root: root.ok_or("install needs --root <install directory>")?,
            role: role.ok_or("install needs --service gateway, chat or node")?,
            name: name.ok_or("install needs --name <unit or label>")?,
            state,
            archive,
        })
    }
}

/// Where `install` writes, so tests write under a temporary directory.
pub struct Paths {
    /// The updater's state directory.
    pub state_dir: PathBuf,
    /// `/` in system mode; files under `etc/` go here.
    pub prefix: PathBuf,
    /// The user's home (same-user mode).
    pub home: PathBuf,
    pub uid: u32,
    /// macOS: launchd and LaunchAgents; otherwise systemd.
    pub launchd: bool,
}

impl Paths {
    fn manager(&self, mode: NativeMode) -> Manager {
        match (mode, self.launchd) {
            (NativeMode::User, true) => Manager::Launchd {
                uid: self.uid,
                agents: self.agents().to_string_lossy().into_owned(),
            },
            (NativeMode::User, false) => Manager::SystemdUser,
            (NativeMode::System, _) => Manager::SystemdSystem,
        }
    }

    fn agents(&self) -> PathBuf {
        self.home.join("Library/LaunchAgents")
    }

    fn user_units(&self) -> PathBuf {
        self.home.join(".config/systemd/user")
    }

    /// The updater's own unit or LaunchAgent file.
    fn updater_file(&self, mode: NativeMode) -> PathBuf {
        match (mode, self.launchd) {
            (NativeMode::User, true) => self.agents().join(format!("{UPDATER_LABEL}.plist")),
            (NativeMode::User, false) => self.user_units().join(UPDATER_UNIT),
            (NativeMode::System, _) => self.prefix.join(SYSTEM_UNITS).join(UPDATER_UNIT),
        }
    }

    /// The state job's unit (system mode).
    fn state_unit(&self) -> PathBuf {
        self.prefix.join(SYSTEM_UNITS).join(STATE_UNIT)
    }

    fn polkit_rule(&self) -> PathBuf {
        self.prefix.join(POLKIT_RULE)
    }
}

/// The platform of this build, as the release file names it.
pub fn this_platform() -> Result<&'static str, String> {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("linux", "x86_64") => Ok("linux-x86_64"),
        ("linux", "aarch64") => Ok("linux-arm64"),
        ("macos", "aarch64") => Ok("macos-arm64"),
        (os, arch) => Err(format!("pirc publishes no archive for {os} on {arch}")),
    }
}

/// The updater's own systemd unit: it runs from the release `current`
/// names and keeps its socket where only its user (same-user mode) or the
/// `pirc-updater` account (system mode) can reach it.
///
/// In system mode the unit sees the file system read-only but for the
/// install root and the updater's own state and runtime directories. It does
/// not see the services' state (private to `pirc`): the backup and the
/// restore are the state job's (`render_state_unit`).
pub fn render_unit(mode: NativeMode, root: &Path) -> String {
    render_unit_for(mode, root, false)
}

/// [`render_unit`]; `participant`: the host runs a node and no Gateway, so
/// the updater takes part in the Gateway host's plans through the node's
/// participant socket (`native participate`, same-user mode) instead of
/// serving a control socket nobody on this host asks.
pub fn render_unit_for(mode: NativeMode, root: &Path, participant: bool) -> String {
    let exec = root.join("updater/bin/pirc-updater");
    let exec = exec.display();
    let (command, description) = match (mode, participant) {
        (NativeMode::User, true) => (
            "native participate".to_owned(),
            "pirc updater (takes part in the Gateway host's updates)",
        ),
        _ => (
            "native serve --socket %t/pirc-updater/control.sock".to_owned(),
            "pirc updater",
        ),
    };
    match mode {
        NativeMode::User => format!(
            "# Written by pirc-updater install (same-user mode, P46): the updater runs as the\n\
             # user who runs pirc, with no privilege separation.\n\
             [Unit]\n\
             Description={description}\n\
             \n\
             [Service]\n\
             ExecStart={exec} {command}\n\
             RuntimeDirectory=pirc-updater\n\
             RuntimeDirectoryMode=0700\n\
             Restart=on-failure\n\
             UMask=0077\n\
             \n\
             [Install]\n\
             WantedBy=default.target\n"
        ),
        NativeMode::System => format!(
            "# Written by pirc-updater install (system mode, P46): the updater runs as\n\
             # {UPDATER_ACCOUNT}, which owns the install; the pirc services run as {SERVICE_ACCOUNT}.\n\
             [Unit]\n\
             Description=pirc updater\n\
             After=network-online.target\n\
             Wants=network-online.target\n\
             \n\
             [Service]\n\
             User={UPDATER_ACCOUNT}\n\
             # The pirc group: the control socket (the Gateway) and the state job's request.\n\
             Group={SERVICE_ACCOUNT}\n\
             ExecStart={exec} native serve --system --socket /run/pirc-updater/control.sock\n\
             StateDirectory=pirc-updater\n\
             StateDirectoryMode=0700\n\
             RuntimeDirectory=pirc-updater\n\
             RuntimeDirectoryMode=0750\n\
             Restart=on-failure\n\
             UMask=0077\n\
             NoNewPrivileges=yes\n\
             ProtectSystem=strict\n\
             ReadWritePaths={}\n\
             ProtectHome=yes\n\
             PrivateTmp=yes\n\
             \n\
             [Install]\n\
             WantedBy=multi-user.target\n",
            root.display()
        ),
    }
}

/// The updater's own LaunchAgent (same-user mode on macOS); `participant`
/// as for [`render_unit_for`].
pub fn render_plist_for(root: &Path, home: &Path, participant: bool) -> String {
    let exec = root.join("updater/bin/pirc-updater");
    let socket = home.join("Library/Application Support/pirc-updater/control.sock");
    let log = home.join("Library/Logs/pirc-updater.log");
    let argument = |text: &str| format!("\t\t<string>{}</string>\n", xml(text));
    let arguments = if participant {
        argument("participate")
    } else {
        [
            argument("serve"),
            argument("--socket"),
            argument(&socket.display().to_string()),
        ]
        .concat()
    };
    format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
         <!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n\
         <!-- Written by pirc-updater install (same-user mode, P46). -->\n\
         <plist version=\"1.0\">\n\
         <dict>\n\
         \t<key>Label</key>\n\
         \t<string>{UPDATER_LABEL}</string>\n\
         \t<key>ProgramArguments</key>\n\
         \t<array>\n\
         \t\t<string>{}</string>\n\
         \t\t<string>native</string>\n\
         {}\
         \t</array>\n\
         \t<key>RunAtLoad</key>\n\
         \t<true/>\n\
         \t<key>AbandonProcessGroup</key>\n\
         \t<true/>\n\
         \t<key>KeepAlive</key>\n\
         \t<dict>\n\
         \t\t<key>SuccessfulExit</key>\n\
         \t\t<false/>\n\
         \t</dict>\n\
         \t<key>Umask</key>\n\
         \t<integer>63</integer>\n\
         \t<key>StandardErrorPath</key>\n\
         \t<string>{}</string>\n\
         </dict>\n\
         </plist>\n",
        xml(&exec.display().to_string()),
        arguments,
        xml(&log.display().to_string()),
    )
}

fn xml(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
}

/// The one-shot unit of system mode that backs the state up and restores it
/// (statejob.rs): it runs as `pirc`, which owns the state, sees the file
/// system read-only but for the two state directories, its own snapshot
/// directory (`/var/lib/pirc-snapshots`, mode 0700: only `pirc` reads what a
/// snapshot holds) and its result directory (written by the job, read by the
/// `pirc` group, which the updater runs with), and has no network and no
/// capabilities. Nothing enables it; the updater restarts it.
pub fn render_state_unit(root: &Path, gateway: Option<&Path>, chat: Option<&Path>) -> String {
    let exec = root.join("updater/bin/pirc-updater");
    let mut arguments = String::new();
    let mut writable = Vec::new();
    for (flag, state) in [("--gateway", gateway), ("--chat", chat)] {
        if let Some(state) = state {
            arguments.push_str(&format!(" {flag} {}", state.display()));
            writable.push(state.display().to_string());
        }
    }
    format!(
        "# Written by pirc-updater install (system mode, P68): the updater restarts this unit to\n\
         # back the services' state up and to restore it, as {SERVICE_ACCOUNT}, the account that\n\
         # owns the state. The snapshots stay in a directory only {SERVICE_ACCOUNT} reads.\n\
         [Unit]\n\
         Description=pirc state backup and restore (run by the updater)\n\
         \n\
         [Service]\n\
         Type=oneshot\n\
         User={SERVICE_ACCOUNT}\n\
         ExecStart={} native state-job{arguments}\n\
         StateDirectory={}\n\
         StateDirectoryMode=0700\n\
         RuntimeDirectory={}\n\
         RuntimeDirectoryMode=0750\n\
         RuntimeDirectoryPreserve=yes\n\
         UMask=0077\n\
         TimeoutStartSec=1h\n\
         NoNewPrivileges=yes\n\
         CapabilityBoundingSet=\n\
         ProtectSystem=strict\n\
         ReadWritePaths={}\n\
         ProtectHome=yes\n\
         PrivateTmp=yes\n\
         PrivateNetwork=yes\n",
        exec.display(),
        statejob::SNAPSHOT_DIRECTORY,
        statejob::RESULT_DIRECTORY,
        writable.join(" ")
    )
}

/// The polkit rule of system mode: `pirc-updater` may start, stop and
/// restart exactly the registered units, and restart the state job's unit
/// (no other verb on it). Reading a unit's state needs no rule.
pub fn render_polkit(units: &[&str]) -> String {
    let list = units
        .iter()
        .map(|unit| format!("\"{unit}\""))
        .collect::<Vec<_>>()
        .join(", ");
    format!(
        "// Written by pirc-updater install (system mode, P46). The {UPDATER_ACCOUNT} account\n\
         // may start, stop and restart these pirc units, restart the unit that backs their\n\
         // state up, and nothing else.\n\
         polkit.addRule(function(action, subject) {{\n\
         \x20   if (action.id !== \"org.freedesktop.systemd1.manage-units\" ||\n\
         \x20       subject.user !== \"{UPDATER_ACCOUNT}\") {{\n\
         \x20       return polkit.Result.NOT_HANDLED;\n\
         \x20   }}\n\
         \x20   var units = [{list}];\n\
         \x20   var verbs = [\"start\", \"stop\", \"restart\"];\n\
         \x20   var unit = action.lookup(\"unit\");\n\
         \x20   var verb = action.lookup(\"verb\");\n\
         \x20   if (units.indexOf(unit) >= 0 && verbs.indexOf(verb) >= 0) {{\n\
         \x20       return polkit.Result.YES;\n\
         \x20   }}\n\
         \x20   if (unit === \"{STATE_UNIT}\" && verb === \"restart\") {{\n\
         \x20       return polkit.Result.YES;\n\
         \x20   }}\n\
         \x20   return polkit.Result.NOT_HANDLED;\n\
         }});\n"
    )
}

/// Checks that `name` starts from `<root>/current/bin/` and that its
/// manager knows it.
fn check_service(
    runner: &dyn Runner,
    manager: &Manager,
    root: &Path,
    name: &str,
) -> Result<(), String> {
    let wanted = root.join("current/bin/").display().to_string();
    let starts = match manager {
        Manager::Launchd { uid, agents } => {
            runner
                .run(
                    "launchctl",
                    &["print".to_owned(), format!("gui/{uid}/{name}")],
                )
                .map_err(|problem| format!("launchd does not know {name}: {problem}"))?;
            let plist = Path::new(agents).join(format!("{name}.plist"));
            fs::read_to_string(&plist)
                .map_err(|error| format!("cannot read {}: {error}", plist.display()))?
        }
        _ => {
            let mut args = Vec::new();
            if *manager == Manager::SystemdUser {
                args.push("--user".to_owned());
            }
            args.extend([
                "show".to_owned(),
                name.to_owned(),
                "--property=LoadState,ExecStart,User".to_owned(),
            ]);
            let text = runner.run("systemctl", &args)?;
            if !text.lines().any(|line| line == "LoadState=loaded") {
                return Err(format!("systemd has no unit {name}"));
            }
            if *manager == Manager::SystemdSystem {
                check_system_unit(name, &text)?;
            }
            text
        }
    };
    if !starts.contains(&wanted) {
        return Err(format!(
            "{name} does not start from {wanted}: point it at the current release first \
             (docs/deploy/upgrades.md, Native installs)"
        ));
    }
    Ok(())
}

/// A system-mode service runs as `pirc`, the account that owns its state and
/// that the state job runs as (P68).
fn check_system_unit(name: &str, show: &str) -> Result<(), String> {
    let user = show
        .lines()
        .find_map(|line| line.strip_prefix("User="))
        .unwrap_or_default();
    if user != SERVICE_ACCOUNT {
        return Err(format!(
            "{name} does not run as {SERVICE_ACCOUNT}: set User={SERVICE_ACCOUNT} in its unit"
        ));
    }
    Ok(())
}

/// The uid of a local account, from `/etc/passwd` under the prefix.
fn account(prefix: &Path, name: &str) -> Result<(u32, u32), String> {
    let passwd = fs::read_to_string(prefix.join("etc/passwd"))
        .map_err(|error| format!("cannot read /etc/passwd: {error}"))?;
    passwd
        .lines()
        .find_map(|line| {
            let fields: Vec<&str> = line.split(':').collect();
            (fields.first() == Some(&name) && fields.len() > 3)
                .then(|| Some((fields[2].parse().ok()?, fields[3].parse().ok()?)))
                .flatten()
        })
        .ok_or_else(|| {
            format!(
                "there is no {name} account: create {UPDATER_ACCOUNT} and {SERVICE_ACCOUNT} first \
                 (useradd --system --user-group --home-dir /var/lib/{name} --shell \
                 /usr/sbin/nologin {name})"
            )
        })
}

fn write_file(path: &Path, text: &str, mode: u32) -> Result<(), String> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    if let Some(parent) = path.parent() {
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o755)
            .create(parent)
            .map_err(|error| format!("cannot create {}: {error}", parent.display()))?;
    }
    let temporary = path.with_extension("pirc-updater-new");
    let _ = fs::remove_file(&temporary);
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(mode)
        .open(&temporary)
        .map_err(|error| format!("cannot write {}: {error}", temporary.display()))?;
    file.write_all(text.as_bytes())
        .and_then(|()| file.sync_all())
        .map_err(|error| format!("cannot write {}: {error}", path.display()))?;
    fs::rename(&temporary, path)
        .map_err(|error| format!("cannot write {}: {error}", path.display()))
}

/// The root must be writable by whoever runs the updater: in same-user
/// mode this user (a root-owned path is refused, not taken over).
fn check_writable(root: &Path, uid: u32) -> Result<(), String> {
    let metadata =
        fs::metadata(root).map_err(|error| format!("cannot read {}: {error}", root.display()))?;
    if !metadata.is_dir() {
        return Err(format!("{} is not a directory", root.display()));
    }
    if metadata.uid() != uid {
        return Err(format!(
            "{} belongs to uid {}, not to the user who runs pirc (uid {uid}): the updater does \
             not write a path it does not own",
            root.display(),
            metadata.uid()
        ));
    }
    Ok(())
}

/// `pirc-updater install`: returns what to run next.
pub fn install(request: &Request, paths: &Paths, runner: &dyn Runner) -> Result<String, String> {
    let manager = paths.manager(request.mode);
    let mut owner = None;
    match request.mode {
        NativeMode::User => check_writable(&request.root, paths.uid)?,
        NativeMode::System => {
            if paths.uid != 0 {
                return Err(
                    "system mode is installed by the administrator: run it as root".to_owned(),
                );
            }
            let updater = account(&paths.prefix, UPDATER_ACCOUNT)?;
            let service = account(&paths.prefix, SERVICE_ACCOUNT)?;
            owner = Some((updater.0, service.1));
        }
    }
    // The paths go into a unit file: no spaces, quotes or `%` specifiers;
    // and the system unit hides /home, /root and /run/user.
    for path in std::iter::once(&request.root).chain(request.state.as_ref()) {
        let text = path.display().to_string();
        if text
            .chars()
            .any(|c| c.is_whitespace() || matches!(c, '"' | '\'' | '\\' | '%' | ';'))
        {
            return Err(format!(
                "{text}: the updater's unit cannot name a path with spaces, quotes or `%`"
            ));
        }
        if request.mode == NativeMode::System
            && ["/home", "/root", "/run/user"]
                .iter()
                .any(|hidden| path.starts_with(hidden))
        {
            return Err(format!(
                "{text}: in system mode the updater cannot reach /home, /root or /run/user; \
                 keep the install and the state under /opt, /srv or /var/lib"
            ));
        }
    }
    if matches!(request.role, Role::Gateway | Role::Chat) && request.state.is_none() {
        return Err(format!(
            "--service {} needs --state <its state directory>: the backup copies it",
            role_name(request.role)
        ));
    }
    let releases = Releases::new(&request.root);
    if let Some(archive) = &request.archive
        && releases.current().is_err()
    {
        let name = archive
            .file_name()
            .and_then(|name| name.to_str())
            .unwrap_or_default();
        let version = name
            .strip_prefix("pirc-v")
            .and_then(|rest| rest.strip_suffix(".tar.gz"))
            .and_then(|rest| rest.rsplit_once('-').map(|(head, _)| head))
            .and_then(|head| head.rsplit_once('-').map(|(version, _)| version))
            .ok_or_else(|| format!("{name} is not named pirc-v<version>-<target>.tar.gz"))?;
        releases.unpack(archive, version)?;
        releases.switch(version)?;
    }
    let version = releases.current().map_err(|problem| {
        format!(
            "{problem}: unpack a release first (pirc-updater install --archive \
             pirc-v<version>-<target>.tar.gz)"
        )
    })?;
    check_service(runner, &manager, &request.root, &request.name)?;
    super::selfupdate::ensure_link(&releases)?;

    let mut registration = match Registration::read(&paths.state_dir) {
        Ok(existing) => {
            if existing.mode != request.mode || existing.root != request.root {
                return Err(format!(
                    "the updater is registered for {} in {} mode: uninstall it first",
                    existing.root.display(),
                    match existing.mode {
                        NativeMode::User => "same-user",
                        NativeMode::System => "system",
                    }
                ));
            }
            existing
        }
        Err(_) => Registration {
            mode: request.mode,
            root: request.root.clone(),
            platform: this_platform()?.to_owned(),
            manager: manager.clone(),
            services: Vec::new(),
        },
    };
    registration
        .services
        .retain(|service| service.role != request.role && service.name != request.name);
    registration.services.push(Registered {
        role: request.role,
        name: request.name.clone(),
        state: request.state.clone(),
    });
    registration.write(&paths.state_dir)?;

    // A host with a node and no Gateway: its updater takes part in the
    // Gateway host's plans (same-user mode).
    let participant = registration.is_node_host() && request.mode == NativeMode::User;
    let updater_file = paths.updater_file(request.mode);
    let next = match (request.mode, paths.launchd) {
        (NativeMode::User, true) => {
            write_file(
                &updater_file,
                &render_plist_for(&request.root, &paths.home, participant),
                0o644,
            )?;
            format!(
                "launchctl bootstrap gui/{} {}",
                paths.uid,
                updater_file.display()
            )
        }
        (NativeMode::User, false) => {
            write_file(
                &updater_file,
                &render_unit_for(request.mode, &request.root, participant),
                0o644,
            )?;
            format!(
                "systemctl --user daemon-reload && systemctl --user enable --now {UPDATER_UNIT}"
            )
        }
        (NativeMode::System, _) => {
            write_file(
                &updater_file,
                &render_unit(request.mode, &request.root),
                0o644,
            )?;
            let state = |role| {
                registration
                    .services
                    .iter()
                    .find(|service| service.role == role)
                    .and_then(|service| service.state.as_deref())
            };
            write_file(
                &paths.state_unit(),
                &render_state_unit(&request.root, state(Role::Gateway), state(Role::Chat)),
                0o644,
            )?;
            let units: Vec<&str> = registration
                .services
                .iter()
                .map(|service| service.name.as_str())
                .collect();
            write_file(&paths.polkit_rule(), &render_polkit(&units), 0o644)?;
            if let Some((uid, gid)) = owner {
                give(&request.root, uid, gid)?;
                give(&paths.state_dir, uid, gid)?;
            }
            format!("systemctl daemon-reload && systemctl enable --now {UPDATER_UNIT}")
        }
    };
    Ok(format!(
        "registered {} ({}) of the install in {} (current: {version}); start the updater with: \
         {next}",
        request.name,
        role_name(request.role),
        request.root.display()
    ))
}

/// Gives `path` and what is under it to the updater account (system mode).
fn give(path: &Path, uid: u32, gid: u32) -> Result<(), String> {
    let metadata = fs::symlink_metadata(path)
        .map_err(|error| format!("cannot read {}: {error}", path.display()))?;
    if metadata.file_type().is_symlink() {
        // The link itself, never what it names.
        return std::os::unix::fs::lchown(path, Some(uid), Some(gid)).map_err(|error| {
            format!(
                "cannot give {} to {UPDATER_ACCOUNT}: {error}",
                path.display()
            )
        });
    }
    chown(path, Some(uid), Some(gid)).map_err(|error| {
        format!(
            "cannot give {} to {UPDATER_ACCOUNT}: {error}",
            path.display()
        )
    })?;
    if metadata.is_dir() {
        for entry in fs::read_dir(path)
            .map_err(|error| format!("cannot read {}: {error}", path.display()))?
        {
            let entry =
                entry.map_err(|error| format!("cannot read {}: {error}", path.display()))?;
            give(&entry.path(), uid, gid)?;
        }
    }
    Ok(())
}

/// `pirc-updater uninstall`: removes the updater's unit or LaunchAgent,
/// the polkit rule and the registration. Releases, the journal and
/// snapshots stay.
pub fn uninstall(paths: &Paths) -> Result<String, String> {
    let registration = Registration::read(&paths.state_dir)?;
    let mut removed = Vec::new();
    let mut files = vec![paths.updater_file(registration.mode)];
    if registration.mode == NativeMode::System {
        files.push(paths.state_unit());
        files.push(paths.polkit_rule());
    }
    files.push(paths.state_dir.join(super::REGISTRATION));
    for file in files {
        match fs::remove_file(&file) {
            Ok(()) => removed.push(file.display().to_string()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => return Err(format!("cannot remove {}: {error}", file.display())),
        }
    }
    let stop = match (registration.mode, paths.launchd) {
        (NativeMode::User, true) => format!("launchctl bootout gui/{}/{UPDATER_LABEL}", paths.uid),
        (NativeMode::User, false) => format!("systemctl --user disable --now {UPDATER_UNIT}"),
        (NativeMode::System, _) => format!("systemctl disable --now {UPDATER_UNIT}"),
    };
    Ok(format!(
        "removed {}; stop the updater first if it runs: {stop}",
        if removed.is_empty() {
            "nothing".to_owned()
        } else {
            removed.join(", ")
        }
    ))
}

#[cfg(test)]
mod tests {
    use super::super::service::testing::Fake;
    use std::os::unix::fs::PermissionsExt;

    use super::*;

    struct Fixture {
        _dir: tempfile::TempDir,
        root: PathBuf,
        paths: Paths,
    }

    fn fixture(launchd: bool) -> Fixture {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("pirc");
        let releases = root.join("releases/0.11.0/bin");
        fs::create_dir_all(&releases).unwrap();
        for name in super::super::releases::EXECUTABLES {
            fs::write(releases.join(name), "").unwrap();
        }
        Releases::new(&root).switch("0.11.0").unwrap();
        let uid = fs::metadata(&root).unwrap().uid();
        let paths = Paths {
            state_dir: dir.path().join("state"),
            prefix: dir.path().join("prefix"),
            home: dir.path().join("home"),
            uid,
            launchd,
        };
        Fixture {
            root,
            paths,
            _dir: dir,
        }
    }

    fn request(f: &Fixture, role: Role, name: &str) -> Request {
        Request {
            mode: NativeMode::User,
            root: f.root.clone(),
            role,
            name: name.to_owned(),
            state: (role != Role::Node).then(|| PathBuf::from("/srv/state").join(name)),
            archive: None,
        }
    }

    fn loaded(f: &Fixture) -> String {
        format!(
            "LoadState=loaded\nExecStart={{ path={0}/current/bin/pirc-gateway ; argv[]={0}/current/bin/pirc-gateway ; }}\n",
            f.root.display()
        )
    }

    #[test]
    fn same_user_systemd_registers_services_and_writes_the_unit() {
        let f = fixture(false);
        let fake = Fake::default();
        fake.answer(Ok(&loaded(&f)));
        let next = install(
            &request(&f, Role::Gateway, "pirc-gateway.service"),
            &f.paths,
            &fake,
        )
        .unwrap();
        assert!(
            next.contains("systemctl --user enable --now pirc-updater.service"),
            "{next}"
        );
        fake.answer(Ok(&loaded(&f)));
        install(
            &request(&f, Role::Chat, "pirc-chat.service"),
            &f.paths,
            &fake,
        )
        .unwrap();
        assert_eq!(
            fake.commands.borrow()[0],
            "systemctl --user show pirc-gateway.service --property=LoadState,ExecStart,User"
        );

        let registration = Registration::read(&f.paths.state_dir).unwrap();
        assert_eq!(registration.manager, Manager::SystemdUser);
        assert_eq!(registration.services.len(), 2);
        assert_eq!(registration.root, f.root);
        let mode = fs::metadata(f.paths.state_dir.join("native.json"))
            .unwrap()
            .mode();
        assert_eq!(mode & 0o777, 0o600);
        let unit = fs::read_to_string(
            f.paths
                .home
                .join(".config/systemd/user/pirc-updater.service"),
        )
        .unwrap();
        assert!(unit.contains(&format!(
            "ExecStart={}/updater/bin/pirc-updater native serve",
            f.root.display()
        )));
        assert!(!f.paths.polkit_rule().exists());

        let removed = uninstall(&f.paths).unwrap();
        assert!(removed.contains("pirc-updater.service"), "{removed}");
        assert!(Registration::read(&f.paths.state_dir).is_err());
    }

    #[test]
    fn a_node_host_s_updater_takes_part_in_the_gateway_host_s_plans() {
        let f = fixture(false);
        let fake = Fake::default();
        fake.answer(Ok(&loaded(&f)));
        let mut node = request(&f, Role::Node, "pirc-node.service");
        node.state = Some(PathBuf::from("/srv/node-state"));
        install(&node, &f.paths, &fake).unwrap();
        let file = f
            .paths
            .home
            .join(".config/systemd/user/pirc-updater.service");
        let unit = fs::read_to_string(&file).unwrap();
        assert!(unit.contains("pirc-updater native participate\n"), "{unit}");
        assert!(!unit.contains("control.sock"), "{unit}");
        // With a Gateway registered on the same host it serves instead.
        fake.answer(Ok(&loaded(&f)));
        install(
            &request(&f, Role::Gateway, "pirc-gateway.service"),
            &f.paths,
            &fake,
        )
        .unwrap();
        let unit = fs::read_to_string(&file).unwrap();
        assert!(unit.contains("native serve --socket"), "{unit}");
        // The LaunchAgent's arguments, for a node host.
        let plist = render_plist_for(&f.root, &f.paths.home, true);
        assert!(plist.contains("<string>participate</string>"), "{plist}");
        assert!(!plist.contains("control.sock"), "{plist}");
        let plist = render_plist_for(&f.root, &f.paths.home, false);
        assert!(plist.contains("<string>serve</string>"), "{plist}");
    }

    #[test]
    fn a_service_that_does_not_start_from_current_is_refused() {
        let f = fixture(false);
        let fake = Fake::default();
        fake.answer(Ok(
            "LoadState=loaded\nExecStart={ path=/opt/pirc/bin/pirc-gateway ; }\n",
        ));
        let error = install(
            &request(&f, Role::Gateway, "pirc-gateway.service"),
            &f.paths,
            &fake,
        )
        .unwrap_err();
        assert!(error.contains("does not start from"), "{error}");
        fake.answer(Ok("LoadState=not-found\n"));
        let error = install(
            &request(&f, Role::Gateway, "pirc-gateway.service"),
            &f.paths,
            &fake,
        )
        .unwrap_err();
        assert!(error.contains("no unit"), "{error}");
        // The Gateway's state must be named, for the backup.
        let mut without = request(&f, Role::Gateway, "pirc-gateway.service");
        without.state = None;
        assert!(
            install(&without, &f.paths, &fake)
                .unwrap_err()
                .contains("--state")
        );
        assert!(Registration::read(&f.paths.state_dir).is_err());
    }

    #[test]
    fn launchd_writes_a_launch_agent() {
        let f = fixture(true);
        let agents = f.paths.home.join("Library/LaunchAgents");
        fs::create_dir_all(&agents).unwrap();
        fs::write(
            agents.join("dev.pirc.gateway.plist"),
            format!(
                "<string>{}/current/bin/pirc-gateway</string>",
                f.root.display()
            ),
        )
        .unwrap();
        let fake = Fake::default();
        let next = install(
            &request(&f, Role::Gateway, "dev.pirc.gateway"),
            &f.paths,
            &fake,
        )
        .unwrap();
        assert!(next.contains("launchctl bootstrap gui/"), "{next}");
        let plist = fs::read_to_string(agents.join("dev.pirc.updater.plist")).unwrap();
        assert!(plist.contains("<string>native</string>"));
        assert!(plist.contains(&format!("{}/updater/bin/pirc-updater", f.root.display())));
        assert!(plist.contains("<key>AbandonProcessGroup</key>"));
        assert!(matches!(
            Registration::read(&f.paths.state_dir).unwrap().manager,
            Manager::Launchd { .. }
        ));
    }

    #[test]
    fn same_user_mode_refuses_a_root_it_does_not_own_and_system_mode_needs_root() {
        let f = fixture(false);
        let fake = Fake::default();
        let mut other = Paths {
            uid: f.paths.uid + 1,
            ..f.paths.clone_for_test()
        };
        other.launchd = false;
        let error =
            install(&request(&f, Role::Node, "pirc-node.service"), &other, &fake).unwrap_err();
        assert!(
            error.contains("does not write a path it does not own"),
            "{error}"
        );
        let mut system = request(&f, Role::Node, "pirc-node.service");
        system.mode = NativeMode::System;
        let error = install(&system, &f.paths, &fake).unwrap_err();
        assert!(error.contains("run it as root"), "{error}");
    }

    #[test]
    fn system_mode_leaves_the_state_to_pirc_and_writes_the_units_and_the_rule() {
        let f = fixture(false);
        let me = fs::metadata(&f.root).unwrap();
        // Both accounts are this user here: chown to oneself is allowed.
        let passwd = f.paths.prefix.join("etc/passwd");
        fs::create_dir_all(passwd.parent().unwrap()).unwrap();
        fs::write(
            &passwd,
            format!(
                "pirc-updater:x:{0}:{1}::/var/lib/pirc-updater:/usr/sbin/nologin\n\
                 pirc:x:{0}:{1}::/var/lib/pirc:/usr/sbin/nologin\n",
                me.uid(),
                me.gid()
            ),
        )
        .unwrap();
        let paths = Paths {
            uid: 0,
            ..f.paths.clone_for_test()
        };
        let state = f.root.parent().unwrap().join("gateway-state");
        let chat = f.root.parent().unwrap().join("chat-state");
        for dir in [&state, &chat] {
            fs::create_dir_all(dir.join("sessions")).unwrap();
            fs::write(dir.join("gateway.sqlite"), "").unwrap();
            fs::set_permissions(
                dir.join("gateway.sqlite"),
                fs::Permissions::from_mode(0o600),
            )
            .unwrap();
            fs::set_permissions(dir.join("sessions"), fs::Permissions::from_mode(0o700)).unwrap();
        }
        let mut system = request(&f, Role::Gateway, "pirc-gateway.service");
        system.mode = NativeMode::System;
        system.state = Some(state.clone());
        let show = |user: &str| {
            format!(
                "LoadState=loaded\nExecStart={{ path={}/current/bin/pirc-gateway ; }}\nUser={user}\nUMask=0077\n",
                f.root.display()
            )
        };
        let fake = Fake::default();
        let mut hidden = system.clone();
        hidden.state = Some(PathBuf::from("/home/pirc/state"));
        let error = install(&hidden, &paths, &fake).unwrap_err();
        assert!(error.contains("cannot reach /home"), "{error}");
        hidden.state = Some(PathBuf::from("/srv/pirc state"));
        let error = install(&hidden, &paths, &fake).unwrap_err();
        assert!(error.contains("spaces"), "{error}");
        fake.answer(Ok(&show("root")));
        let error = install(&system, &paths, &fake).unwrap_err();
        assert!(error.contains("set User=pirc"), "{error}");

        // The services' own umask does not matter: nobody else reads their state.
        fake.answer(Ok(&show("pirc")));
        let next = install(&system, &paths, &fake).unwrap();
        assert!(
            next.contains("systemctl enable --now pirc-updater.service"),
            "{next}"
        );
        assert_eq!(
            fake.commands.borrow().last().unwrap(),
            "systemctl show pirc-gateway.service --property=LoadState,ExecStart,User"
        );
        let mut chat_request = request(&f, Role::Chat, "pirc-chat.service");
        chat_request.mode = NativeMode::System;
        chat_request.state = Some(chat.clone());
        fake.answer(Ok(&show("pirc")));
        install(&chat_request, &paths, &fake).unwrap();

        let units = paths.prefix.join(SYSTEM_UNITS);
        let unit = fs::read_to_string(units.join(UPDATER_UNIT)).unwrap();
        assert!(unit.contains("User=pirc-updater\n"));
        assert!(unit.contains("Group=pirc\n"));
        assert!(
            unit.contains(&format!("ReadWritePaths={}\n", f.root.display())),
            "the updater does not write the services' state: {unit}"
        );
        assert!(!unit.contains(&state.display().to_string()), "{unit}");
        let job = fs::read_to_string(units.join(STATE_UNIT)).unwrap();
        assert!(job.contains("User=pirc\n"), "{job}");
        assert!(job.contains("Type=oneshot\n"));
        assert!(
            job.contains(&format!(
                "ExecStart={}/updater/bin/pirc-updater native state-job --gateway {} --chat {}\n",
                f.root.display(),
                state.display(),
                chat.display()
            )),
            "{job}"
        );
        assert!(job.contains("StateDirectory=pirc-snapshots\nStateDirectoryMode=0700\n"));
        assert!(job.contains(&format!(
            "ReadWritePaths={} {}\n",
            state.display(),
            chat.display()
        )));
        assert!(job.contains("PrivateNetwork=yes\n"));
        assert!(!job.contains("[Install]"), "nothing enables the job");
        let rule = fs::read_to_string(paths.polkit_rule()).unwrap();
        assert!(rule.contains("var units = [\"pirc-gateway.service\", \"pirc-chat.service\"];"));
        // The services' state keeps the modes they gave it.
        let mode = |path: &Path| fs::metadata(path).unwrap().mode() & 0o7777;
        assert_eq!(mode(&state.join("gateway.sqlite")), 0o600);
        assert_eq!(mode(&state.join("sessions")), 0o700);
        assert_eq!(
            Registration::read(&paths.state_dir).unwrap().manager,
            Manager::SystemdSystem
        );
        let removed = uninstall(&paths).unwrap();
        assert!(removed.contains("50-pirc-updater.rules"), "{removed}");
        assert!(removed.contains("pirc-updater-state.service"), "{removed}");
        assert!(!units.join(STATE_UNIT).exists());
    }

    #[test]
    fn the_polkit_rule_allows_only_the_registered_units_and_a_restart_of_the_state_job() {
        let rule = render_polkit(&["pirc-gateway.service", "pirc-chat.service"]);
        assert!(rule.contains("subject.user !== \"pirc-updater\""));
        assert!(rule.contains("\"org.freedesktop.systemd1.manage-units\""));
        assert!(rule.contains("var units = [\"pirc-gateway.service\", \"pirc-chat.service\"];"));
        assert!(rule.contains("var verbs = [\"start\", \"stop\", \"restart\"];"));
        // The job's unit by its exact name, and only the restart.
        assert!(rule.contains("unit === \"pirc-updater-state.service\" && verb === \"restart\""));
        assert_eq!(rule.matches("polkit.Result.YES").count(), 2);
        assert!(!rule.contains("enable"));
        let unit = render_unit(NativeMode::System, Path::new("/opt/pirc"));
        assert!(unit.contains("User=pirc-updater"));
        assert!(unit.contains("ReadWritePaths=/opt/pirc\n"));
        assert!(unit.contains("native serve --system"));
    }

    #[test]
    fn requests_parse() {
        let words = |text: &str| text.split(' ').map(str::to_owned).collect::<Vec<_>>();
        let request = Request::parse(&words(
            "--mode user --root /home/a/pirc --service gateway --name pirc-gateway.service --state /home/a/state",
        ))
        .unwrap();
        assert_eq!(request.role, Role::Gateway);
        assert!(
            Request::parse(&words(
                "--mode user --root relative --service gateway --name x"
            ))
            .is_err()
        );
        assert!(
            Request::parse(&words("--mode user --root /a --service gateway --name a;b")).is_err()
        );
        assert!(Request::parse(&words("--mode other")).is_err());
    }

    impl Paths {
        fn clone_for_test(&self) -> Self {
            Self {
                state_dir: self.state_dir.clone(),
                prefix: self.prefix.clone(),
                home: self.home.clone(),
                uid: self.uid,
                launchd: self.launchd,
            }
        }
    }
}
