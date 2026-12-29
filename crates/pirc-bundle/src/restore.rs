//! Restoring a host's `snapshot` (plans/updates.md step 6 item 8): the
//! state goes back to what it was before the update, with the host's
//! services stopped. Only a bundle the host wrote itself is restored, read
//! from its own snapshot directory and checked by [`Bundle::open`]; never an
//! unpacked archive.
//!
//! Each database is written beside its file and renamed over it, after its
//! WAL and shared-memory files are removed, so a WAL left by the version
//! being rolled back is never replayed onto the restored copy. Each tree is
//! built beside its directory and swapped in by renaming. A state file the
//! snapshot does not hold did not exist before the update and is removed.
//! An interrupted restore can be run again.
//!
//! The restore may run as root into directories the service owns, so it
//! never follows a link: a directory on the way that is a link is refused,
//! new files are created exclusively, and owners are set without following
//! links.
//!
//! A restore that may not give its files to the service's user (the native
//! updater in system mode runs as `pirc-updater`, beside the `pirc` account
//! of the services, P46) gives them to the service's group instead, which it
//! is a member of: group read and write, directories setgid.

use std::fs::{File, OpenOptions};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt, lchown};
use std::path::{Path, PathBuf};

use crate::{Bundle, Error, GatewayState, Kind, NodeState, Result, Role, io};

/// Who owns what a restore writes: the service's user, when the restore
/// runs as another one (the updater runs as root).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Owner {
    pub uid: u32,
    pub gid: u32,
}

impl GatewayState {
    /// Put the Gateway's state back from its snapshot. The Gateway must be
    /// stopped.
    pub fn restore_snapshot(&self, bundle: &Bundle, owner: Option<Owner>) -> Result<()> {
        expect(bundle, Role::Gateway)?;
        restore_database(bundle, Self::DATABASE, &self.database_path, owner)?;
        for name in Self::FILES {
            let target = self.state_dir.join(name);
            match bundle.part_path(name) {
                Some(source) => restore_file(&source, &target, owner)?,
                None if name == Self::PREFERENCES => {}
                None => remove_file_if_present(&target)?,
            }
        }
        Ok(())
    }
}

impl NodeState {
    /// Put the node's state back from its snapshot: the database and the
    /// workspace memory, and the transcripts and uploads when the snapshot
    /// was written `with_transcripts_and_uploads`. The node must be stopped.
    pub fn restore_snapshot(
        &self,
        bundle: &Bundle,
        with_transcripts_and_uploads: bool,
        owner: Option<Owner>,
    ) -> Result<()> {
        expect(bundle, self.role)?;
        restore_database(bundle, "node.sqlite", &self.database_path, owner)?;
        restore_tree(
            bundle,
            "workspace-memory",
            &self.workspace_memory_dir,
            owner,
        )?;
        if with_transcripts_and_uploads {
            restore_tree(bundle, "sessions", &self.sessions_dir, owner)?;
            restore_tree(bundle, "uploads", &self.uploads_dir, owner)?;
        }
        Ok(())
    }
}

fn expect(bundle: &Bundle, role: Role) -> Result<()> {
    let manifest = bundle.manifest();
    if manifest.kind != Kind::Snapshot || manifest.role != role {
        return Err(Error::Invalid(format!(
            "the bundle is not a {role:?} snapshot"
        )));
    }
    Ok(())
}

/// The name `path` has while it is written (`.<name>.<what>`), beside it.
fn beside(path: &Path, what: &str) -> Result<PathBuf> {
    let name = path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or_else(|| Error::Invalid(format!("{} has no file name", path.display())))?;
    Ok(path.with_file_name(format!(".{name}.{what}")))
}

fn give(path: &Path, owner: Option<Owner>) -> Result<()> {
    let Some(owner) = owner else {
        return Ok(());
    };
    match lchown(path, Some(owner.uid), Some(owner.gid)) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == std::io::ErrorKind::PermissionDenied => {
            share(path, owner.gid)
        }
        Err(error) => Err(io(path)(error)),
    }
}

/// Gives `path` to the group `gid` with group read and write, for a
/// restore that may not give it to the service's user (see above). Never
/// through a link.
pub fn share(path: &Path, gid: u32) -> Result<()> {
    let metadata = std::fs::symlink_metadata(path).map_err(io(path))?;
    let mode = if metadata.is_dir() {
        0o2770
    } else if metadata.is_file() {
        0o660
    } else {
        return Err(Error::Invalid(format!(
            "{} is not a file or a directory (a link is not followed)",
            path.display()
        )));
    };
    lchown(path, None, Some(gid)).map_err(io(path))?;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).map_err(io(path))
}

fn sync_parent(path: &Path) -> Result<()> {
    if let Some(parent) = path.parent() {
        File::open(parent)
            .and_then(|directory| directory.sync_all())
            .map_err(io(parent))?;
    }
    Ok(())
}

/// Creates `directory` and the directories above it that are missing,
/// owner-only and given to `owner`, and flushes each new one into its
/// parent. A link on the way is refused.
fn create_dirs(directory: &Path, owner: Option<Owner>) -> Result<()> {
    match std::fs::symlink_metadata(directory) {
        Ok(metadata) if metadata.is_dir() => return Ok(()),
        Ok(_) => {
            return Err(Error::Invalid(format!(
                "{} is not a directory (a link is not followed)",
                directory.display()
            )));
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(io(directory)(error)),
    }
    if let Some(parent) = directory.parent() {
        create_dirs(parent, owner)?;
    }
    std::fs::DirBuilder::new()
        .mode(0o700)
        .create(directory)
        .map_err(io(directory))?;
    give(directory, owner)?;
    sync_parent(directory)
}

/// Copies `source` to the new file `target`, owner-only, flushed.
fn copy_new(source: &Path, target: &Path, owner: Option<Owner>) -> Result<()> {
    let mut input = File::open(source).map_err(io(source))?;
    let mut output = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(target)
        .map_err(io(target))?;
    std::io::copy(&mut input, &mut output).map_err(io(target))?;
    output.sync_all().map_err(io(target))?;
    give(target, owner)
}

/// Flushes `directory` and every directory under it.
fn sync_tree(directory: &Path) -> Result<()> {
    for entry in std::fs::read_dir(directory).map_err(io(directory))? {
        let entry = entry.map_err(io(directory))?;
        if entry.file_type().map_err(io(directory))?.is_dir() {
            sync_tree(&entry.path())?;
        }
    }
    File::open(directory)
        .and_then(|directory| directory.sync_all())
        .map_err(io(directory))
}

fn remove_file_if_present(path: &Path) -> Result<()> {
    match std::fs::remove_file(path) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(io(path)(error)),
        _ => Ok(()),
    }
}

fn remove_dir_if_present(path: &Path) -> Result<()> {
    match std::fs::remove_dir_all(path) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(io(path)(error)),
        _ => Ok(()),
    }
}

/// Replaces `target` with `source`: written beside it, then renamed.
fn restore_file(source: &Path, target: &Path, owner: Option<Owner>) -> Result<()> {
    if let Some(parent) = target.parent() {
        create_dirs(parent, owner)?;
    }
    let partial = beside(target, "restoring")?;
    remove_file_if_present(&partial)?;
    copy_new(source, &partial, owner)?;
    std::fs::rename(&partial, target).map_err(io(target))?;
    sync_parent(target)
}

fn restore_database(
    bundle: &Bundle,
    part: &str,
    target: &Path,
    owner: Option<Owner>,
) -> Result<()> {
    let source = bundle
        .part_path(part)
        .ok_or_else(|| Error::Invalid(format!("the snapshot has no {part}")))?;
    if let Some(parent) = target.parent() {
        create_dirs(parent, owner)?;
    }
    let partial = beside(target, "restoring")?;
    remove_file_if_present(&partial)?;
    copy_new(&source, &partial, owner)?;
    // The copy is a whole database (journal mode DELETE): a WAL or journal
    // left beside the file belongs to the state being replaced.
    for suffix in ["-wal", "-shm", "-journal"] {
        let mut sidecar = target.as_os_str().to_owned();
        sidecar.push(suffix);
        remove_file_if_present(Path::new(&sidecar))?;
    }
    // The old WAL is gone for good before the copy takes the file's name.
    sync_parent(target)?;
    std::fs::rename(&partial, target).map_err(io(target))?;
    sync_parent(target)
}

/// Replaces the directory `target` with the parts under `prefix/`: built
/// beside it, then swapped in.
fn restore_tree(bundle: &Bundle, prefix: &str, target: &Path, owner: Option<Owner>) -> Result<()> {
    if let Some(parent) = target.parent() {
        create_dirs(parent, owner)?;
    }
    let building = beside(target, "restoring")?;
    let replaced = beside(target, "replaced")?;
    remove_dir_if_present(&building)?;
    create_dirs(&building, owner)?;
    let start = format!("{prefix}/");
    for part in &bundle.manifest().parts {
        let Some(relative) = part.path.strip_prefix(&start) else {
            continue;
        };
        let file = building.join(relative);
        if let Some(parent) = file.parent() {
            create_dirs(parent, owner)?;
        }
        copy_new(&bundle.root().join(&part.path), &file, owner)?;
    }
    // Every file is in its directory before the tree takes the name.
    sync_tree(&building)?;
    remove_dir_if_present(&replaced)?;
    if std::fs::symlink_metadata(target).is_ok() {
        std::fs::rename(target, &replaced).map_err(io(target))?;
    }
    std::fs::rename(&building, target).map_err(io(target))?;
    sync_parent(target)?;
    remove_dir_if_present(&replaced)
}
