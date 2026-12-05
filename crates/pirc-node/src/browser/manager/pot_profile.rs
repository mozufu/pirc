//! Browser profiles of pots (P49), removed here.
//!
//! - A *temporary* profile ([`ProfileKey::Temporary`], `<profiles>/pots.d/<name>`)
//!   lasts as long as its Chromium: [`Inner::end_profile`] removes the
//!   directory once the browser has exited (idle close, session end,
//!   shutdown, or a browser that ended on its own). At start, [`sweep_temporary`]
//!   removes what a stopped or crashed node left, before any browser runs.
//! - A pot's *kept* profile (`<profiles>/pots.kept.d/<pot>`, with the
//!   setting "Keep browser logins") goes when the pot is deleted or turns the
//!   setting off ([`Inner::remove_kept_profile`]).
//!
//! Workspace profiles, and the old shared `<profiles>/pots` profile, are
//! never touched here.
//!
//! As for a page read's profile ([`super::read`]), a directory is removed
//! only once the browser on it has exited. A browser that does not exit in
//! time leaves the directory in place (logged; a temporary one goes at the
//! next start). Only a real directory of this user inside a real group
//! directory of this user is removed; links are never followed. Problems
//! are logged; they never fail the caller.

use std::ffi::OsStr;
use std::path::{Component, Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use super::{
    Inner, Launch, POT_KEPT_PROFILES_DIR, POT_PROFILES_DIR, Profile, ProfileKey, wait_launch,
};
use crate::browser::engine::context::CLOSE_GRACE;
use crate::error::ApiResult;

/// How long a profile's browser may take to close: longer than
/// [`CLOSE_GRACE`], after which closing kills the browser.
const PROFILE_CLOSE_TIMEOUT: Duration = Duration::from_secs(CLOSE_GRACE.as_secs() + 10);
/// How long a browser that did not close in time may take to exit once it
/// is dropped.
const PROFILE_EXIT_TIMEOUT: Duration = Duration::from_secs(5);

/// The name of a pot's kept profile: one plain path component under
/// `pots.kept.d` (an empty pot id would name the directory itself).
pub(super) fn kept_profile_name(pot: &str) -> Option<String> {
    let dir = ProfileKey::Kept(pot.to_owned()).dir(Path::new("/"));
    let kept = Path::new("/").join(POT_KEPT_PROFILES_DIR);
    let mut parts = dir.strip_prefix(&kept).ok()?.components();
    match (parts.next(), parts.next()) {
        (Some(Component::Normal(part)), None) => Some(part.to_str()?.to_owned()),
        _ => None,
    }
}

/// Where `dir` is a profile directory of this module's: its group directory
/// name (`pots.d` or `pots.kept.d`) and its name in it.
fn split(profiles: &Path, dir: &Path) -> Option<(&'static str, String)> {
    [POT_PROFILES_DIR, POT_KEPT_PROFILES_DIR]
        .into_iter()
        .find_map(|group| {
            let mut parts = dir.strip_prefix(profiles.join(group)).ok()?.components();
            match (parts.next(), parts.next()) {
                (Some(Component::Normal(name)), None) => Some((group, name.to_str()?.to_owned())),
                _ => None,
            }
        })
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

/// At start, before any browser: remove every temporary profile directory
/// (`pots.d/*`) a stopped or crashed run left. A pot's kept profiles are not
/// under `pots.d`.
pub(super) fn sweep_temporary(profiles: &Path) {
    let group = profiles.join(POT_PROFILES_DIR);
    let Ok(entries) = std::fs::read_dir(&group) else {
        return;
    };
    for entry in entries.flatten() {
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            crate::log::warn(&format!(
                "browser profile {:?} has no plain name; it stays",
                entry.path()
            ));
            continue;
        };
        if let Err(error) = remove_profile_dir(profiles, POT_PROFILES_DIR, &name) {
            crate::log::warn(&format!(
                "not removing the leftover browser profile {}: {error}",
                entry.path().display()
            ));
        }
    }
}

impl Inner {
    /// Ends a profile that left the state: closes its browser and, for a
    /// temporary profile, waits for the process to exit and removes the
    /// directory. `Err` when the browser's end is not confirmed.
    pub(super) async fn end_profile(self: &Arc<Self>, profile: Profile) -> ApiResult<()> {
        if !profile.temporary {
            return super::close_context(profile.launch).await;
        }
        if !stop(profile.launch).await {
            crate::log::warn(&format!(
                "a pot's browser did not exit; {} stays until the node starts",
                profile.dir.display()
            ));
            return Err(crate::browser::journal::unresolved());
        }
        self.remove_temporary_dir(profile.dir).await;
        Ok(())
    }

    /// Removes a temporary profile's directory; its browser has exited (or
    /// never started). A problem is logged.
    pub(super) async fn remove_temporary_dir(self: &Arc<Self>, dir: PathBuf) {
        let profiles = self.settings.profiles_dir.clone();
        let Some((group, name)) = split(&profiles, &dir) else {
            crate::log::warn(&format!(
                "{} is no pot browser profile; nothing removed",
                dir.display()
            ));
            return;
        };
        let removed =
            tokio::task::spawn_blocking(move || remove_profile_dir(&profiles, group, &name)).await;
        match removed {
            Ok(Ok(())) => {}
            Ok(Err(error)) => crate::log::warn(&format!(
                "not removing {}: {error}; it goes when the node starts",
                dir.display()
            )),
            Err(_) => crate::log::warn(&format!("removing {} failed", dir.display())),
        }
    }

    /// [`crate::browser::BrowserService::remove_kept_profile`].
    pub(super) async fn remove_kept_profile(self: &Arc<Self>, pot: &str) {
        let profiles = self.settings.profiles_dir.clone();
        let key = ProfileKey::Kept(pot.to_owned());
        let dir = key.dir(&profiles);
        let Some(name) = kept_profile_name(pot) else {
            crate::log::warn(&format!(
                "pot {pot:?}: no valid kept browser profile name; nothing removed"
            ));
            return;
        };
        // Fence first: from here on no browser starts on the directory.
        // Then note the browser already on it, to wait for its exit.
        let (_fence, launch, sessions) = {
            let mut state = self.lock();
            if !state.removing_profiles.insert(dir.clone()) {
                // Another removal of the same directory is running.
                return;
            }
            let running = state.profiles.get(&key);
            let launch: Option<Launch> = running.map(|profile| profile.launch.clone());
            let sessions: Vec<String> = running
                .map(|profile| profile.sessions.iter().cloned().collect())
                .unwrap_or_default();
            let fence = Fence {
                inner: self.clone(),
                dir: dir.clone(),
            };
            (fence, launch, sessions)
        };
        for session in sessions {
            if let Err(error) = self.close_session(&session).await {
                crate::log::warn(&format!(
                    "pot {pot}: a browser session did not close ({}); {} stays",
                    error.code,
                    dir.display()
                ));
                return;
            }
        }
        // A session may have started a browser between the note and the
        // fence; it keeps the directory.
        if self.lock().profiles.contains_key(&key) {
            crate::log::warn(&format!(
                "pot {pot}: its browser is still in use; {} stays",
                dir.display()
            ));
            return;
        }
        if let Some(launch) = launch
            && !stop(launch).await
        {
            crate::log::warn(&format!(
                "pot {pot}: its browser did not exit; {} stays",
                dir.display()
            ));
            return;
        }
        let removed = tokio::task::spawn_blocking(move || {
            remove_profile_dir(&profiles, POT_KEPT_PROFILES_DIR, &name)
        })
        .await;
        match removed {
            Ok(Ok(())) => {}
            Ok(Err(error)) => crate::log::warn(&format!(
                "pot {pot}: not removing {}: {error}",
                dir.display()
            )),
            Err(_) => crate::log::warn(&format!("pot {pot}: removing {} failed", dir.display())),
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

/// Remove `<profiles>/<group>/<name>`: only a real directory (not a link) of
/// this user, inside a real group directory of this user. Links inside it
/// are removed, never followed. A missing directory is fine.
fn remove_profile_dir(profiles: &Path, group: &str, name: &str) -> std::io::Result<()> {
    use std::io::{Error, ErrorKind};
    use std::os::unix::fs::MetadataExt as _;
    let parent = profiles.join(group);
    let dir = parent.join(name);
    if dir.parent() != Some(parent.as_path()) || dir.file_name() != Some(OsStr::new(name)) {
        return Err(Error::other("not a single directory name"));
    }
    let user = nix::unistd::geteuid().as_raw();
    for path in [&parent, &dir] {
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
