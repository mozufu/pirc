//! The pre-update snapshot of a Compose install (plans/updates.md step 6
//! items 5 and 8): before swapping, the updater copies the Gateway's and the
//! chat node's state into `snapshot` bundles (step 4) in its own state
//! directory, checks them, and restores them if the plan rolls back before
//! its commit. The services' volumes are mounted into the updater at the
//! paths the services use (compose.yaml), so the updater reads and writes
//! them directly; what it writes back is owned by the service's user.
//!
//! The services own everything in their volumes, and the updater is root,
//! so it never follows a link there: each state path is a name directly in
//! the volume (the volume's root is a mount point the services cannot
//! replace), the bundle reads it without following a link, and a restore,
//! with the services stopped, refuses a link on its way.
//!
//! Snapshots live in `<state>/snapshots/<plan ID>/{gateway,chat}`, which
//! only the updater mounts, with `hosts.json`: where the state was taken
//! from and its owners, so a restore puts it back there whatever the
//! containers left by the failed update say. The last three are kept; a
//! restore reads only this directory, never an unpacked archive.
//!
//! A native install in system mode keeps its snapshots elsewhere and takes
//! them as the state's owner (native/statejob.rs): the same code, run by the
//! account that can read the state, in a directory only that account reads.

use std::fs;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, lchown};
use std::path::{Path, PathBuf};

use pirc_bundle::{Bundle, GatewayState, Kind, NodeState, Owner, Role};
use serde_json::{Value, json};

use crate::{docker, space};

/// Where the Gateway keeps its state, in its container and in the updater's.
pub const GATEWAY_ROOT: &str = "/var/lib/pirc/gateway";
/// Where the chat node keeps its state.
pub const CHAT_ROOT: &str = "/var/lib/pirc/chat";
/// Snapshots kept after their plans ended.
const KEEP: usize = 3;
/// Where a snapshot's state was taken from, beside its bundles.
const HOSTS_FILE: &str = "hosts.json";
/// Where a node host's snapshot was taken from, beside its bundle.
const NODE_FILE: &str = "node.json";

/// The state of the install's two services, at the paths the updater sees.
pub struct Hosts {
    gateway: GatewayState,
    gateway_owner: Owner,
    chat: NodeState,
    chat_owner: Owner,
}

impl Hosts {
    /// From the install's containers: their state is under the volumes
    /// mounted at [`GATEWAY_ROOT`] and [`CHAT_ROOT`].
    pub fn of(project: &str) -> Result<Self, String> {
        for (service, root) in [("gateway", GATEWAY_ROOT), ("chat", CHAT_ROOT)] {
            mounted(service, Path::new(root))?;
        }
        let env = |service: &str| -> Result<Vec<String>, String> {
            Ok(docker::container(project, service)?
                .ok_or_else(|| format!("{service} has no container"))?
                .env)
        };
        Self::at(
            Path::new(GATEWAY_ROOT),
            &env("gateway")?,
            Path::new(CHAT_ROOT),
            &env("chat")?,
        )
    }

    /// With the Gateway's volume at `gateway_root` and the chat node's at
    /// `chat_root` in the updater, and each service's environment.
    pub fn at(
        gateway_root: &Path,
        gateway_env: &[String],
        chat_root: &Path,
        chat_env: &[String],
    ) -> Result<Self, String> {
        let gateway = Volume::new("gateway", GATEWAY_ROOT, gateway_root, gateway_env)?;
        let chat = Volume::new("chat", CHAT_ROOT, chat_root, chat_env)?;
        Ok(Self {
            gateway: GatewayState {
                state_dir: gateway.root.clone(),
                database_path: gateway.path("PIRC_DATABASE_PATH", "gateway.sqlite")?,
            },
            gateway_owner: gateway.owner,
            chat: NodeState {
                role: Role::Chat,
                // The node's database has the same default name.
                database_path: chat.path("PIRC_DATABASE_PATH", "gateway.sqlite")?,
                workspace_memory_dir: chat.path("PIRC_WORKSPACE_MEMORY_DIR", "workspace-memory")?,
                sessions_dir: chat.path("PIRC_SESSIONS_DIR", "sessions")?,
                uploads_dir: chat.path("PIRC_UPLOADS_DIR", "uploads")?,
            },
            chat_owner: chat.owner,
        })
    }

    fn to_json(&self) -> Value {
        let text = |path: &Path| path.to_string_lossy().into_owned();
        json!({
            "gateway": {
                "stateDir": text(&self.gateway.state_dir),
                "databasePath": text(&self.gateway.database_path),
                "uid": self.gateway_owner.uid,
                "gid": self.gateway_owner.gid,
            },
            "chat": {
                "databasePath": text(&self.chat.database_path),
                "workspaceMemoryDir": text(&self.chat.workspace_memory_dir),
                "sessionsDir": text(&self.chat.sessions_dir),
                "uploadsDir": text(&self.chat.uploads_dir),
                "uid": self.chat_owner.uid,
                "gid": self.chat_owner.gid,
            },
        })
    }

    fn from_json(value: &Value) -> Option<Self> {
        let path = |host: &str, key: &str| -> Option<PathBuf> {
            value.get(host)?.get(key)?.as_str().map(PathBuf::from)
        };
        let owner = |host: &str| -> Option<Owner> {
            let id = |key: &str| u32::try_from(value.get(host)?.get(key)?.as_u64()?).ok();
            Some(Owner {
                uid: id("uid")?,
                gid: id("gid")?,
            })
        };
        Some(Self {
            gateway: GatewayState {
                state_dir: path("gateway", "stateDir")?,
                database_path: path("gateway", "databasePath")?,
            },
            gateway_owner: owner("gateway")?,
            chat: NodeState {
                role: Role::Chat,
                database_path: path("chat", "databasePath")?,
                workspace_memory_dir: path("chat", "workspaceMemoryDir")?,
                sessions_dir: path("chat", "sessionsDir")?,
                uploads_dir: path("chat", "uploadsDir")?,
            },
            chat_owner: owner("chat")?,
        })
    }

    /// What a backup copies.
    fn paths(&self, transcripts: bool) -> Vec<PathBuf> {
        let mut paths = vec![
            self.gateway.database_path.clone(),
            self.chat.database_path.clone(),
            self.chat.workspace_memory_dir.clone(),
        ];
        if transcripts {
            paths.push(self.chat.sessions_dir.clone());
            paths.push(self.chat.uploads_dir.clone());
        }
        paths
    }

    /// Refuses a link where the state is, or on the way to a Gateway state
    /// file: the services own their volumes, the updater is root.
    fn check_links(&self) -> Result<(), String> {
        let mut paths = vec![
            self.gateway.database_path.clone(),
            self.chat.database_path.clone(),
            self.chat.workspace_memory_dir.clone(),
            self.chat.sessions_dir.clone(),
            self.chat.uploads_dir.clone(),
        ];
        for name in GatewayState::FILES {
            let mut path = self.gateway.state_dir.clone();
            for part in name.split('/') {
                path.push(part);
                paths.push(path.clone());
            }
        }
        refuse_links(paths)
    }
}

/// Refuses a link at any of `paths`: the services own their state, the
/// updater may be root.
fn refuse_links(paths: impl IntoIterator<Item = PathBuf>) -> Result<(), String> {
    for path in paths {
        if fs::symlink_metadata(&path).is_ok_and(|metadata| metadata.file_type().is_symlink()) {
            return Err(format!(
                "{} is a link: the updater does not follow links in the services' volumes",
                path.display()
            ));
        }
    }
    Ok(())
}

/// The state of a node host (a remote node, step 6a participants), as the
/// updater sees it: the node's state directory with the names the node
/// gives its files by default. Its snapshot is `<plan>/node` with
/// `node.json`, beside the Gateway host's.
pub struct NodeHost {
    node: NodeState,
    owner: Owner,
}

impl NodeHost {
    /// The node whose state directory is `state_dir`.
    pub fn at(state_dir: &Path) -> Result<Self, String> {
        let inside = state_dir.to_string_lossy().into_owned();
        let volume = Volume::new("node", &inside, state_dir, &[])?;
        Ok(Self {
            node: NodeState {
                role: Role::Node,
                database_path: volume.path("PIRC_DATABASE_PATH", "gateway.sqlite")?,
                workspace_memory_dir: volume
                    .path("PIRC_WORKSPACE_MEMORY_DIR", "workspace-memory")?,
                sessions_dir: volume.path("PIRC_SESSIONS_DIR", "sessions")?,
                uploads_dir: volume.path("PIRC_UPLOADS_DIR", "uploads")?,
            },
            owner: volume.owner,
        })
    }

    fn paths(&self) -> Vec<PathBuf> {
        vec![
            self.node.database_path.clone(),
            self.node.workspace_memory_dir.clone(),
            self.node.sessions_dir.clone(),
            self.node.uploads_dir.clone(),
        ]
    }

    fn to_json(&self) -> Value {
        let text = |path: &Path| path.to_string_lossy().into_owned();
        json!({
            "node": {
                "databasePath": text(&self.node.database_path),
                "workspaceMemoryDir": text(&self.node.workspace_memory_dir),
                "sessionsDir": text(&self.node.sessions_dir),
                "uploadsDir": text(&self.node.uploads_dir),
                "uid": self.owner.uid,
                "gid": self.owner.gid,
            },
        })
    }

    fn from_json(value: &Value) -> Option<Self> {
        let node = value.get("node")?;
        let path = |key: &str| node.get(key)?.as_str().map(PathBuf::from);
        let id = |key: &str| u32::try_from(node.get(key)?.as_u64()?).ok();
        Some(Self {
            node: NodeState {
                role: Role::Node,
                database_path: path("databasePath")?,
                workspace_memory_dir: path("workspaceMemoryDir")?,
                sessions_dir: path("sessionsDir")?,
                uploads_dir: path("uploadsDir")?,
            },
            owner: Owner {
                uid: id("uid")?,
                gid: id("gid")?,
            },
        })
    }
}

/// Checks that `root` is a volume mounted into the updater, not the empty
/// directory of its image (a compose.yaml from before the backup): by the
/// container's mount table, or where it cannot be read, by the device.
fn mounted(service: &str, root: &Path) -> Result<(), String> {
    let found = match fs::read_to_string("/proc/self/mountinfo") {
        // The fifth field is the mount point; these paths need no escapes.
        Ok(table) => table
            .lines()
            .any(|line| line.split(' ').nth(4).map(Path::new) == Some(root)),
        Err(_) => {
            let device = |path: &Path| fs::metadata(path).map(|metadata| metadata.dev()).ok();
            matches!(
                (device(root), root.parent().and_then(device)),
                (Some(volume), Some(parent)) if volume != parent
            )
        }
    };
    match found {
        true => Ok(()),
        false => Err(format!(
            "the updater does not see the {service} volume at {}: the updater service in \
             compose.yaml mounts it since 0.11.0 (see docs/deploy/docker.md, Updating)",
            root.display()
        )),
    }
}

/// A service's state volume as the updater sees it.
struct Volume<'a> {
    service: &'a str,
    /// Where the service mounts it.
    inside: &'a str,
    /// Where the updater sees it.
    root: PathBuf,
    owner: Owner,
    env: &'a [String],
}

impl<'a> Volume<'a> {
    fn new(
        service: &'a str,
        inside: &'a str,
        root: &Path,
        env: &'a [String],
    ) -> Result<Self, String> {
        let metadata = fs::metadata(root)
            .ok()
            .filter(fs::Metadata::is_dir)
            .ok_or_else(|| {
                format!(
                    "the updater does not see the {service} volume at {}",
                    root.display()
                )
            })?;
        let volume = Self {
            service,
            inside,
            root: root.to_owned(),
            owner: Owner {
                uid: metadata.uid(),
                gid: metadata.gid(),
            },
            env,
        };
        // The service resolves a relative or empty value against its
        // working directory, the volume's root.
        if let Some(dir) = volume.value("PIRC_STATE_DIR")
            && Path::new(inside).join(dir) != Path::new(inside)
        {
            return Err(format!(
                "{service} keeps its state in {dir}, not {inside}: the updater backs up only \
                 the volume at {inside}"
            ));
        }
        Ok(volume)
    }

    fn value(&self, name: &str) -> Option<&'a str> {
        self.env
            .iter()
            .rev()
            .find_map(|item| item.strip_prefix(name)?.strip_prefix('='))
    }

    /// The path `name` sets (by default `default` in the volume), as the
    /// updater sees it. It must name a file or directory directly in the
    /// volume, so no directory the service owns lies on the way.
    fn path(&self, name: &str, default: &str) -> Result<PathBuf, String> {
        let Some(value) = self.value(name) else {
            return Ok(self.root.join(default));
        };
        let inside = Path::new(self.inside).join(value);
        let mut parts = inside
            .strip_prefix(self.inside)
            .map(|relative| relative.components().collect::<Vec<_>>())
            .unwrap_or_default();
        match (parts.pop(), parts.is_empty()) {
            (Some(std::path::Component::Normal(part)), true) => Ok(self.root.join(part)),
            _ => Err(format!(
                "{}'s {name} is {value}: the updater backs up only a name directly in its \
                 volume at {}",
                self.service, self.inside
            )),
        }
    }
}

/// The snapshots in the updater's state directory.
pub struct Snapshots {
    dir: PathBuf,
    free: space::Free,
}

impl Snapshots {
    pub fn new(state_dir: &Path) -> Self {
        Self::in_dir(&state_dir.join("snapshots"))
    }

    /// The snapshots in `dir`, wherever the updater or the state's owner
    /// keeps them.
    pub fn in_dir(dir: &Path) -> Self {
        Self {
            dir: dir.to_owned(),
            free: space::free,
        }
    }

    /// Room for the backup of `state` in this directory, and for putting it
    /// back where it was.
    fn require_room(&self, state: &[PathBuf]) -> Result<(), String> {
        let mut needs = Vec::new();
        for path in state {
            let bytes = space::size(path);
            needs.push((self.dir.clone(), bytes));
            needs.push((path.clone(), bytes));
        }
        space::require(&needs, self.free)
    }

    fn of(&self, plan: &str) -> PathBuf {
        self.dir.join(plan)
    }

    /// Writes the snapshot of both services for `plan`, taken from
    /// `version`, and reads it back to check it. A failure leaves nothing.
    pub fn take(
        &self,
        hosts: &Hosts,
        plan: &str,
        version: &str,
        transcripts: bool,
    ) -> Result<(), String> {
        let root = self.of(plan);
        let taken = self.write(hosts, &root, version, transcripts);
        if taken.is_err() {
            let _ = fs::remove_dir_all(&root);
        }
        taken
    }

    fn write(
        &self,
        hosts: &Hosts,
        root: &Path,
        version: &str,
        transcripts: bool,
    ) -> Result<(), String> {
        hosts.check_links()?;
        self.require_room(&hosts.paths(transcripts))?;
        let failed = |error: std::io::Error| format!("cannot create {}: {error}", root.display());
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&self.dir)
            .map_err(failed)?;
        match fs::remove_dir_all(root) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                return Err(failed(error));
            }
            _ => {}
        }
        fs::DirBuilder::new()
            .mode(0o700)
            .create(root)
            .map_err(failed)?;
        sync_dir(&self.dir)?;
        let hosts_file = root.join(HOSTS_FILE);
        fs::write(&hosts_file, hosts.to_json().to_string())
            .and_then(|()| fs::File::open(&hosts_file)?.sync_all())
            .map_err(|error| format!("cannot write {}: {error}", hosts_file.display()))?;
        hosts
            .gateway
            .write_snapshot(&root.join("gateway"), version)
            .map_err(|error| format!("the gateway's snapshot: {error}"))?;
        keep_owner(&hosts.gateway.database_path, hosts.gateway_owner)?;
        hosts
            .chat
            .write_snapshot(&root.join("chat"), version, transcripts)
            .map_err(|error| format!("the chat node's snapshot: {error}"))?;
        keep_owner(&hosts.chat.database_path, hosts.chat_owner)?;
        for (name, role) in [("gateway", Role::Gateway), ("chat", Role::Chat)] {
            let bundle = Bundle::open(&root.join(name))
                .map_err(|error| format!("the {name} snapshot does not read back: {error}"))?;
            let manifest = bundle.manifest();
            if manifest.kind != Kind::Snapshot
                || manifest.role != role
                || manifest.product_version != version
            {
                return Err(format!("the {name} snapshot reads back as another bundle"));
            }
        }
        sync_dir(root)
    }

    /// Puts back the snapshot of `plan`, with both services stopped, where
    /// it was taken from. A plan that was not backed up (by hand with
    /// `--no-backup`, or by an updater before the backup) has none: false.
    /// A plan that was backed up must still have its snapshot.
    pub fn restore(&self, plan: &str, backed_up: bool, transcripts: bool) -> Result<bool, String> {
        if !backed_up {
            return Ok(false);
        }

        let root = self.of(plan);
        let hosts = fs::read(root.join(HOSTS_FILE))
            .ok()
            .and_then(|text| serde_json::from_slice::<Value>(&text).ok())
            .as_ref()
            .and_then(Hosts::from_json)
            .ok_or_else(|| {
                format!(
                    "the snapshot of plan {plan} is missing or has no {HOSTS_FILE}: put the \
                     state back by hand, or run the updater with --no-backup to put back only \
                     the images"
                )
            })?;
        hosts.check_links()?;
        // Before anything is replaced.
        let copied = |name: &str| space::size(&root.join(name));
        space::require(
            &[
                (hosts.gateway.database_path.clone(), copied("gateway")),
                (hosts.chat.database_path.clone(), copied("chat")),
            ],
            self.free,
        )?;
        let open = |name: &str| {
            Bundle::open(&root.join(name))
                .map_err(|error| format!("the {name} snapshot of plan {plan}: {error}"))
        };
        let gateway = open("gateway")?;
        let chat = open("chat")?;
        hosts
            .gateway
            .restore_snapshot(&gateway, Some(hosts.gateway_owner))
            .map_err(|error| format!("restoring the gateway's state: {error}"))?;
        hosts
            .chat
            .restore_snapshot(&chat, transcripts, Some(hosts.chat_owner))
            .map_err(|error| format!("restoring the chat node's state: {error}"))?;
        if root.join(NODE_FILE).exists() {
            self.restore_node(plan, true, transcripts)?;
        }
        Ok(true)
    }

    /// Writes the snapshot of a node host for `plan`, taken from `version`,
    /// and reads it back to check it. A failure leaves nothing.
    pub fn take_node(
        &self,
        host: &NodeHost,
        plan: &str,
        version: &str,
        transcripts: bool,
    ) -> Result<(), String> {
        let root = self.of(plan);
        let taken = self.write_node(host, &root, version, transcripts);
        if taken.is_err() {
            let _ = fs::remove_dir_all(&root);
        }
        taken
    }

    fn write_node(
        &self,
        host: &NodeHost,
        root: &Path,
        version: &str,
        transcripts: bool,
    ) -> Result<(), String> {
        refuse_links(host.paths())?;
        let mut copied = host.paths();
        if !transcripts {
            copied.truncate(2);
        }
        self.require_room(&copied)?;
        let failed = |error: std::io::Error| format!("cannot create {}: {error}", root.display());
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&self.dir)
            .map_err(failed)?;
        match fs::remove_dir_all(root) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                return Err(failed(error));
            }
            _ => {}
        }
        fs::DirBuilder::new()
            .mode(0o700)
            .create(root)
            .map_err(failed)?;
        sync_dir(&self.dir)?;
        write_node_into(host, root, version, transcripts)
    }

    /// Adds the state of a coding node on the Gateway's own host to the
    /// snapshot of `plan`; a failure removes the whole snapshot.
    pub fn add_node(
        &self,
        host: &NodeHost,
        plan: &str,
        version: &str,
        transcripts: bool,
    ) -> Result<(), String> {
        let root = self.of(plan);
        let mut copied = host.paths();
        if !transcripts {
            copied.truncate(2);
        }
        let added = refuse_links(host.paths())
            .and_then(|()| self.require_room(&copied))
            .and_then(|()| write_node_into(host, &root, version, transcripts));
        if added.is_err() {
            let _ = fs::remove_dir_all(&root);
        }
        added
    }

    /// Puts back the node host's snapshot of `plan`, with the node stopped.
    /// A plan that was not backed up has none: false.
    pub fn restore_node(
        &self,
        plan: &str,
        backed_up: bool,
        transcripts: bool,
    ) -> Result<bool, String> {
        if !backed_up {
            return Ok(false);
        }

        let root = self.of(plan);
        let host = fs::read(root.join(NODE_FILE))
            .ok()
            .and_then(|text| serde_json::from_slice::<Value>(&text).ok())
            .as_ref()
            .and_then(NodeHost::from_json)
            .ok_or_else(|| {
                format!(
                    "the snapshot of plan {plan} is missing or has no {NODE_FILE}: put the \
                     state back by hand"
                )
            })?;
        refuse_links(host.paths())?;
        space::require(
            &[(
                host.node.database_path.clone(),
                space::size(&root.join("node")),
            )],
            self.free,
        )?;
        let bundle = Bundle::open(&root.join("node"))
            .map_err(|error| format!("the node snapshot of plan {plan}: {error}"))?;
        host.node
            .restore_snapshot(&bundle, transcripts, Some(host.owner))
            .map_err(|error| format!("restoring the node's state: {error}"))?;
        Ok(true)
    }

    /// Removes the snapshot of `plan` (a backup that did not finish).
    pub fn discard(&self, plan: &str) {
        let _ = fs::remove_dir_all(self.of(plan));
    }

    /// Keeps the newest [`KEEP`] snapshots and the one of `open` (a plan
    /// still under way); removes the others.
    pub fn prune(&self, open: Option<&str>) {
        let Ok(listing) = fs::read_dir(&self.dir) else {
            return;
        };
        let mut found: Vec<(std::time::SystemTime, PathBuf)> = listing
            .filter_map(Result::ok)
            .filter(|item| {
                item.file_name()
                    .to_str()
                    .is_some_and(|name| name.starts_with("upd_") && Some(name) != open)
            })
            .filter_map(|item| {
                let modified = item.metadata().ok()?.modified().ok()?;
                Some((modified, item.path()))
            })
            .collect();
        found.sort_by_key(|item| std::cmp::Reverse(item.0));
        for (_, old) in found.into_iter().skip(KEEP) {
            let _ = fs::remove_dir_all(old);
        }
    }
}

/// Writes `host`'s bundle into the snapshot directory `root` and reads it
/// back.
fn write_node_into(
    host: &NodeHost,
    root: &Path,
    version: &str,
    transcripts: bool,
) -> Result<(), String> {
    let host_file = root.join(NODE_FILE);
    fs::write(&host_file, host.to_json().to_string())
        .and_then(|()| fs::File::open(&host_file)?.sync_all())
        .map_err(|error| format!("cannot write {}: {error}", host_file.display()))?;
    host.node
        .write_snapshot(&root.join("node"), version, transcripts)
        .map_err(|error| format!("the node's snapshot: {error}"))?;
    keep_owner(&host.node.database_path, host.owner)?;
    let bundle = Bundle::open(&root.join("node"))
        .map_err(|error| format!("the node's snapshot does not read back: {error}"))?;
    let manifest = bundle.manifest();
    if manifest.kind != Kind::Snapshot
        || manifest.role != Role::Node
        || manifest.product_version != version
    {
        return Err("the node's snapshot reads back as another bundle".to_owned());
    }
    sync_dir(root)
}

fn sync_dir(path: &Path) -> Result<(), String> {
    fs::File::open(path)
        .and_then(|directory| directory.sync_all())
        .map_err(|error| format!("cannot flush {}: {error}", path.display()))
}

/// Gives a database's WAL and shared-memory files back to the service's
/// user if the backup created them as the updater's (never through a link).
fn keep_owner(database: &Path, owner: Owner) -> Result<(), String> {
    for suffix in ["-wal", "-shm"] {
        let mut sidecar = database.as_os_str().to_owned();
        sidecar.push(suffix);
        let sidecar = PathBuf::from(sidecar);
        if let Ok(metadata) = fs::symlink_metadata(&sidecar)
            && metadata.is_file()
            && (metadata.uid() != owner.uid || metadata.gid() != owner.gid)
        {
            lchown(&sidecar, Some(owner.uid), Some(owner.gid)).map_err(|error| {
                format!(
                    "cannot give {} back to its owner: {error}",
                    sidecar.display()
                )
            })?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests;
