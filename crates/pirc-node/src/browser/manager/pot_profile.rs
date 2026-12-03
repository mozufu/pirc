//! A deleted pot session's own profile ([`ProfileKey::Pot`],
//! `<profiles>/pots.d/<name>`) is removed with the session, so the pot's
//! cookies and logins do not stay on disk. Workspace profiles, and the old
//! shared `<profiles>/pots` profile, are never touched here.
//!
//! As for a page read's profile ([`super::read`]), the directory is removed
//! only once the browser on it has exited: no new browser may start on it
//! meanwhile (`State::removing_profiles`), the session is closed, every
//! context on the directory is closed and its process waited for (bounded).
//! A browser that does not exit in time leaves the directory in place (it
//! is logged, to remove by hand). Problems are logged; they never fail the
//! session's deletion.

use std::ffi::OsStr;
use std::path::{Component, Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use pirc_config::POTS_WORKSPACE_ID;

use super::{Inner, Launch, POT_PROFILES_DIR, ProfileKey, wait_launch};
use crate::browser::engine::context::CLOSE_GRACE;

/// How long a profile's browser may take to close: longer than
/// [`CLOSE_GRACE`], after which closing kills the browser.
const PROFILE_CLOSE_TIMEOUT: Duration = Duration::from_secs(CLOSE_GRACE.as_secs() + 10);
/// How long a browser that did not close in time may take to exit once it
/// is dropped.
const PROFILE_EXIT_TIMEOUT: Duration = Duration::from_secs(5);

/// The profile directory of a pot session: `<profiles>/pots.d/<name>`, where
/// `<name>` must be one plain path component (an empty session id would
/// name `pots.d` itself).
pub(super) fn pot_profile_dir(profiles: &Path, session: &str) -> Option<(PathBuf, String)> {
    let dir = ProfileKey::Pot(session.to_owned()).dir(profiles);
    let pots = profiles.join(POT_PROFILES_DIR);
    let name = dir.strip_prefix(&pots).ok()?;
    let mut parts = name.components();
    match (parts.next(), parts.next()) {
        (Some(Component::Normal(part)), None) => {
            let name = part.to_str()?.to_owned();
            Some((pots.join(&name), name))
        }
        _ => None,
    }
}

/// Clears the directory's fence when the removal ends, however it ends.
struct Fence {
    inner: Arc<Inner>,
    dir: PathBuf,
}

impl Drop for Fence {
    fn drop(&mut self) {
        self.inner.lock().removing_profiles.remove(&self.dir);
    }
}

impl Inner {
    /// [`crate::browser::BrowserService::remove_session_profile`].
    pub(super) async fn remove_pot_profile(self: &Arc<Self>, workspace: &str, session: &str) {
        if workspace != POTS_WORKSPACE_ID {
            return;
        }
        let profiles = self.settings.profiles_dir.clone();
        let Some((dir, name)) = pot_profile_dir(&profiles, session) else {
            crate::log::warn(&format!(
                "pot session {session:?}: no valid browser profile name; nothing removed"
            ));
            return;
        };
        // Fence first: from here on no browser starts on the directory.
        // Then note the browsers already on it, to wait for their exit.
        let (_fence, mut launches) = {
            let mut state = self.lock();
            if !state.removing_profiles.insert(dir.clone()) {
                // Another removal of the same directory is running.
                return;
            }
            let launches: Vec<Launch> = state
                .profiles
                .iter()
                .filter(|(key, _)| key.dir(&profiles) == dir)
                .map(|(_, profile)| profile.launch.clone())
                .collect();
            let fence = Fence {
                inner: self.clone(),
                dir: dir.clone(),
            };
            (fence, launches)
        };
        if let Err(error) = self.close_session(session).await {
            crate::log::warn(&format!(
                "pot session {session}: its browser did not close ({}); {} stays",
                error.code,
                dir.display()
            ));
            return;
        }
        // A context no session holds any more is not closed by the
        // session's close: close it here. One that another session holds
        // (another id with the same directory name) keeps the directory.
        {
            let mut state = self.lock();
            let keys: Vec<ProfileKey> = state
                .profiles
                .keys()
                .filter(|key| key.dir(&profiles) == dir)
                .cloned()
                .collect();
            if keys.iter().any(|key| {
                state.profiles[key]
                    .sessions
                    .iter()
                    .any(|other| other != session)
            }) {
                crate::log::warn(&format!(
                    "pot session {session}: another session uses {}; it stays",
                    dir.display()
                ));
                return;
            }
            for key in keys {
                if let Some(profile) = state.profiles.remove(&key) {
                    launches.push(profile.launch);
                }
            }
        }
        let mut exited = true;
        for launch in launches {
            exited &= stop(launch).await;
        }
        // Never while a browser may still write into it.
        if !exited {
            crate::log::warn(&format!(
                "pot session {session}: its browser did not exit; {} stays",
                dir.display()
            ));
            return;
        }
        let removed =
            tokio::task::spawn_blocking(move || remove_profile_dir(&profiles, &name)).await;
        match removed {
            Ok(Ok(())) => {}
            Ok(Err(error)) => crate::log::warn(&format!(
                "pot session {session}: not removing {}: {error}",
                dir.display()
            )),
            Err(_) => crate::log::warn(&format!(
                "pot session {session}: removing {} failed",
                dir.display()
            )),
        }
    }
}

/// Close the browser of `launch` and wait for its process to exit, both
/// bounded: whether no browser is left running on the profile.
async fn stop(launch: Launch) -> bool {
    let context = match tokio::time::timeout(PROFILE_CLOSE_TIMEOUT, wait_launch(launch)).await {
        Ok(Ok(context)) => context,
        // A launch that failed started no browser.
        Ok(Err(_)) => return true,
        Err(_) => return false,
    };
    let gone = context.exited();
    let _ = tokio::time::timeout(PROFILE_CLOSE_TIMEOUT, async {
        context.close().await;
        context.closed().await;
    })
    .await;
    // If this is the last reference, dropping it kills a browser that is
    // still running. Other holders (the launch's watcher) may keep it
    // alive; then the exit wait below fails and the directory stays.
    drop(context);
    tokio::time::timeout(PROFILE_EXIT_TIMEOUT, gone)
        .await
        .is_ok()
}

/// Remove `<profiles>/pots.d/<name>`: only a real directory (not a link) of
/// this user, inside a real `pots.d` directory of this user. Links inside
/// it are removed, never followed. A missing directory is fine.
fn remove_profile_dir(profiles: &Path, name: &str) -> std::io::Result<()> {
    use std::io::{Error, ErrorKind};
    use std::os::unix::fs::MetadataExt as _;
    let pots = profiles.join(POT_PROFILES_DIR);
    let dir = pots.join(name);
    if dir.parent() != Some(pots.as_path()) || dir.file_name() != Some(OsStr::new(name)) {
        return Err(Error::other("not a single directory name"));
    }
    let user = nix::unistd::geteuid().as_raw();
    for path in [&pots, &dir] {
        let meta = match std::fs::symlink_metadata(path) {
            Err(error) if error.kind() == ErrorKind::NotFound => return Ok(()),
            meta => meta?,
        };
        if !meta.file_type().is_dir() {
            return Err(Error::other(format!(
                "{} is not a directory",
                path.display()
            )));
        }
        if meta.uid() != user {
            return Err(Error::other(format!(
                "{} belongs to another user",
                path.display()
            )));
        }
    }
    match std::fs::remove_dir_all(&dir) {
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
        result => result,
    }
}
