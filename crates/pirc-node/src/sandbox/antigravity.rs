//! What an Antigravity conversation's sandbox changes against an ordinary
//! session's (`plans/antigravity.md`). Only
//! [`super::Sandbox::prepare_antigravity`] takes an [`AntigravityAccess`], so
//! no other sandbox changes.
//!
//! - Read and write of the program's home folder, which is closed to every
//!   other session.
//! - The network hosts of its requests and its sign-in.
//! - The system keyring stays closed, whatever the node's settings open.
//! - The user's own `~/.gemini` is neither read nor written.
//! - The project's settings folders are hidden and cannot be made.

use std::path::{Path, PathBuf};

use pirc_policy::session::{SessionPolicy, deny_write_around};
use pirc_policy::{is_inside, real_resolve, resolve_path};

use crate::error::ApiError;

/// This node cannot run Antigravity conversations.
pub fn unsupported() -> ApiError {
    ApiError::new(
        503,
        "antigravity_unsupported",
        "Antigravity conversations are not supported on this node yet",
    )
}

/// The hosts Antigravity's sign-in and model requests go to.
pub const HOSTS: [&str; 4] = [
    "oauth2.googleapis.com:443",
    "cloudcode-pa.googleapis.com:443",
    "daily-cloudcode-pa.googleapis.com:443",
    "generativelanguage.googleapis.com:443",
];

/// Added at the end of a macOS profile, where a later rule wins: no lookup of
/// the services that answer for the keychain.
pub(super) const KEYCHAIN_CLOSED: &str = "(deny mach-lookup \
     (global-name \"com.apple.SecurityServer\") \
     (global-name \"com.apple.securityd.xpc\"))\n";

/// Where keyrings are kept, under the user's home.
const KEYRINGS: [&str; 2] = ["Library/Keychains", ".local/share/keyrings"];
/// The program's own folder of the user's, which pirc leaves alone.
const USERS_OWN: &str = ".gemini";

/// The paths of one conversation's changes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AntigravityAccess {
    /// `<state>/antigravity/home`, which exists.
    pub home: PathBuf,
    /// The settings folders the program would read: the working folder's and
    /// its parents'; none for the status probe.
    pub covered: Vec<PathBuf>,
    /// The installed program, when it was found.
    pub program: Option<PathBuf>,
}

/// The settings folders of `workspace` and of each of its parents.
pub fn settings_folders(workspace: &Path) -> Vec<PathBuf> {
    workspace
        .ancestors()
        .flat_map(|parent| {
            pirc_agent::antigravity::project::FOLDERS
                .iter()
                .map(move |name| parent.join(name))
        })
        .collect()
}

fn push(list: &mut Vec<String>, item: String) {
    if !list.contains(&item) {
        list.push(item);
    }
}

impl AntigravityAccess {
    /// Change `policy`. `user_home` is the node's own `HOME` and `uid` its
    /// account. With `missing`, the platform can deny a path that is not
    /// there without making it (macOS); without it (Linux) only what exists
    /// is named, since a mount needs its place.
    pub(super) fn apply(
        &self,
        policy: &mut SessionPolicy,
        user_home: &str,
        uid: u32,
        missing: bool,
    ) {
        let paths = &mut policy.paths;
        let home = real_resolve(&self.home.display().to_string());
        // A write root around the node's state denies writing the private
        // folders in it; its own home is excepted.
        let keep = vec![home.clone()];
        paths.deny_write = std::mem::take(&mut paths.deny_write)
            .into_iter()
            .flat_map(|denied| {
                if is_inside(&home, &denied) {
                    deny_write_around(&denied, &keep)
                } else {
                    vec![denied]
                }
            })
            .collect();
        push(&mut paths.allow_read, home.clone());
        push(&mut paths.allow_write, home);

        // The keyring: neither its files nor its sockets, even where the
        // node's settings would open them.
        let user = |name: &str| real_resolve(&resolve_path(user_home, name));
        let keyrings: Vec<String> = KEYRINGS.iter().map(|name| user(name)).collect();
        let runtime = "/run/user".to_owned();
        let own_runtime = format!("{runtime}/{uid}");
        let opens_keyring = |path: &str| {
            keyrings.iter().any(|closed| is_inside(path, closed))
                || is_inside(&own_runtime, path) && path != "/"
                || is_inside(path, &format!("{own_runtime}/keyring"))
                || path == format!("{own_runtime}/bus")
        };
        paths.allow_read.retain(|path| !opens_keyring(path));
        paths.allow_write.retain(|path| !opens_keyring(path));
        policy
            .network
            .allow_unix_sockets
            .retain(|socket| !is_inside(socket, &runtime) && !socket.ends_with("/bus"));
        let exists = |path: &str| missing || std::fs::symlink_metadata(path).is_ok();
        for closed in keyrings.iter().chain([&runtime]) {
            if exists(closed) {
                push(&mut paths.deny_read, closed.clone());
            }
        }

        let own = user(USERS_OWN);
        if exists(&own) {
            push(&mut paths.deny_read, own.clone());
            push(&mut paths.deny_write, own.clone());
            // A program installed there still has to run.
            if let Some(program) = &self.program {
                let program = real_resolve(&program.display().to_string());
                if is_inside(&program, &own) {
                    push(&mut paths.allow_read, program);
                }
            }
        }

        for folder in &self.covered {
            let folder = folder.display().to_string();
            if exists(&folder) {
                push(&mut paths.deny_read, folder.clone());
                push(&mut paths.deny_write, folder);
            }
        }

        for host in HOSTS {
            push(&mut policy.network.allowed_domains, host.to_owned());
        }
    }

    /// The program where a session reads little else
    /// ([`super::own_folder`]).
    pub(super) fn open_program(&self, policy: &mut SessionPolicy) {
        if let Some(program) = &self.program {
            let program = real_resolve(&program.display().to_string());
            push(&mut policy.paths.allow_read, program);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::super::PrepareInput;
    use super::super::common::{self, NodeTmp, test_support};
    use super::*;

    fn input(root: &Path, workspace: &Path) -> PrepareInput {
        PrepareInput {
            own_folder_only: false,
            grants: Vec::new(),
            session_id: "s".into(),
            workspace_root: workspace.to_path_buf(),
            session_dir: root.join("state/sessions/s"),
            inference_socket: None,
            protected_paths: Vec::new(),
            workspace_memory_file: None,
            recovery: None,
            network_scope: Default::default(),
            command_domains: Vec::new(),
        }
    }

    /// The home is this conversation's alone, even inside a write root, and
    /// nothing the node's settings open reaches the keyring.
    #[test]
    fn a_policy_gains_the_home_and_hosts_and_keeps_the_keyring_closed() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let (config, env) = test_support::node(&root, &[]);
        let home = config.state_dir.join("antigravity/home");
        fs::create_dir_all(&home).unwrap();
        let home = home.canonicalize().unwrap();
        let user = env.home().display().to_string();
        fs::create_dir_all(root.join("home/Library/Keychains")).unwrap();
        fs::create_dir_all(root.join("home/.gemini")).unwrap();
        fs::write(
            root.join("config/config.json"),
            r#"{"sandbox":{"filesystem":{"allowRead":["~/Library/Keychains/login.keychain-db"],
                "allowWrite":["~/.local/share/keyrings"]}}}"#,
        )
        .unwrap();
        // A working folder around the node's state.
        let workspace = root.clone();
        fs::create_dir_all(workspace.join(".agents")).unwrap();
        // Only what exists is denied inside a write root around the state.
        fs::write(&config.database_path, "").unwrap();
        let node_tmp = NodeTmp::new(&config, &env);
        let session = common::session(&config, &env, &node_tmp, &input(&root, &workspace)).unwrap();
        let text = |path: &Path| path.display().to_string();
        let usual = &session.policy;
        let secret = text(&home.join(".gemini/antigravity-cli/antigravity-oauth-token"));
        // Closed to every other session.
        assert!(!pirc_policy::read_allowed(&usual.paths, &secret));
        assert!(!pirc_policy::write_allowed(&usual.paths, &secret));
        assert!(!pirc_policy::write_allowed(
            &usual.paths,
            &text(&config.database_path)
        ));

        let access = AntigravityAccess {
            home: home.clone(),
            covered: settings_folders(&workspace),
            program: None,
        };
        for missing in [false, true] {
            let mut policy = usual.clone();
            access.apply(&mut policy, &user, 1000, missing);
            assert!(pirc_policy::read_allowed(&policy.paths, &secret));
            assert!(pirc_policy::write_allowed(&policy.paths, &secret));
            // The rest of the state stays closed.
            let database = text(&config.database_path);
            assert!(!pirc_policy::read_allowed(&policy.paths, &database));
            assert!(!pirc_policy::write_allowed(&policy.paths, &database));
            assert!(!pirc_policy::read_allowed(
                &policy.paths,
                &text(&root.join("home/Library/Keychains/login.keychain-db"))
            ));
            assert!(!pirc_policy::read_allowed(
                &policy.paths,
                &text(&root.join("home/.gemini/settings.json"))
            ));
            let hooks = text(&workspace.join(".agents/hooks.json"));
            assert!(!pirc_policy::read_allowed(&policy.paths, &hooks));
            assert!(!pirc_policy::write_allowed(&policy.paths, &hooks));
            // One that is not there is named only where that makes nothing.
            let absent = text(&workspace.join(".agent"));
            assert_eq!(policy.paths.deny_write.contains(&absent), missing);
            for host in HOSTS {
                assert!(policy.network.allowed_domains.iter().any(|h| h == host));
            }
        }
        drop(session);
    }

    #[test]
    fn the_folders_of_every_parent_are_named() {
        assert_eq!(
            settings_folders(Path::new("/a/b")),
            [
                "/a/b/.agents",
                "/a/b/.agent",
                "/a/b/_agents",
                "/a/b/_agent",
                "/a/.agents",
                "/a/.agent",
                "/a/_agents",
                "/a/_agent",
                "/.agents",
                "/.agent",
                "/_agents",
                "/_agent"
            ]
            .map(PathBuf::from)
        );
    }
}
