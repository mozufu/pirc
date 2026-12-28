//! Bounded descriptor traversal. No source filesystem mutation or Git checkout.
use super::{FileVersion, Result, Scope, digest, err, files};
use pirc_policy::PathGuard;
use rustix::fs::{AtFlags, Dir, Mode, OFlags, open, openat, statat};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
use std::fs::File;
use std::os::unix::fs::MetadataExt;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(super) struct Content {
    pub bytes: Vec<u8>,
    pub executable: bool,
}
#[derive(Default)]
pub(super) struct Snapshot {
    pub files: BTreeMap<String, Content>,
    pub directories: BTreeSet<String>,
    pub excluded: BTreeMap<String, String>,
    pub fingerprint: String,
    pub bytes: u64,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CopyLimits {
    pub bytes: u64,
    pub entries: usize,
    pub node_bytes: u64,
    pub free_reserve: u64,
}
impl Default for CopyLimits {
    fn default() -> Self {
        Self {
            bytes: 256 * 1024 * 1024,
            entries: 20_000,
            node_bytes: 1024 * 1024 * 1024,
            free_reserve: 64 * 1024 * 1024,
        }
    }
}
impl CopyLimits {
    pub(super) fn validate(&self) -> Result<()> {
        if self.bytes == 0
            || self.bytes > 1024 * 1024 * 1024
            || self.entries == 0
            || self.entries > 100_000
            || self.node_bytes > i64::MAX as u64
            || self.bytes > self.node_bytes
        {
            return Err(err("invalid recovery copy limits"));
        }
        Ok(())
    }
}

/// Ignored files named one by one among the exclusions; the rest are counted.
const IGNORED_LISTED: usize = 1000;
const IGNORED: &str = "git_ignored_or_unlisted";
const UNREADABLE: &str = "unreadable";

/// The folders which hold one of `paths`, and the paths themselves: a path
/// names a file, or a repository of its own.
fn folders<'a>(paths: impl Iterator<Item = &'a String>) -> BTreeSet<String> {
    let mut folders = BTreeSet::new();
    for path in paths {
        let mut path = path.trim_end_matches('/');
        while folders.insert(path.to_owned()) {
            let Some((parent, _)) = path.rsplit_once('/') else {
                break;
            };
            path = parent;
        }
    }
    folders
}

/// `keep` are paths which the caller changes: their folders are read even
/// when the repository lists nothing in them any more.
pub(super) fn scan(
    scope: &Scope,
    limits: &CopyLimits,
    file_limit: u64,
    git: Option<&BTreeSet<String>>,
    keep: &BTreeSet<String>,
) -> Result<Snapshot> {
    let root = File::from(
        open(
            &scope.root,
            OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC,
            Mode::empty(),
        )
        .map_err(err)?,
    );
    let m = root.metadata().map_err(err)?;
    if (m.dev(), m.ino()) != (scope.device, scope.inode) {
        return Err(err("workspace identity changed"));
    }
    let mut walker = Walker {
        scope,
        limits,
        file_limit,
        git,
        folders: git.map(|git| folders(git.iter().chain(keep))),
        out: Snapshot::default(),
        count: 0,
        ignored: 0,
        hashes: Vec::new(),
    };
    walker.walk(&root, "", 0)?;
    let named = std::fs::symlink_metadata(&scope.root).map_err(err)?;
    if !named.is_dir() || (named.dev(), named.ino()) != (scope.device, scope.inode) {
        return Err(err("workspace identity changed"));
    }
    if walker.ignored > IGNORED_LISTED {
        let more = walker.ignored - IGNORED_LISTED;
        walker
            .out
            .excluded
            .insert("*".into(), format!("{IGNORED} ({more} more)"));
    }
    // What the copy holds, and nothing else: a log which grows, the
    // repository's own files and what the sandbox makes beside them do not
    // change it.
    walker.out.fingerprint = digest(
        &serde_json::to_vec(&(scope.device, scope.inode, &scope.policy, &walker.hashes))
            .map_err(err)?,
    );
    Ok(walker.out)
}
/// A placeholder of a running sandbox which is still empty, or a folder which
/// holds nothing else.
fn only_placeholders(path: &std::path::Path) -> bool {
    if !crate::sandbox::linux::plan::is_placeholder(path) {
        return false;
    }
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.is_file() => meta.len() == 0,
        Ok(meta) if meta.is_dir() => std::fs::read_dir(path).is_ok_and(|mut entries| {
            entries.all(|entry| entry.is_ok_and(|e| only_placeholders(&e.path())))
        }),
        _ => false,
    }
}

struct Walker<'a> {
    scope: &'a Scope,
    limits: &'a CopyLimits,
    file_limit: u64,
    git: Option<&'a BTreeSet<String>>,
    /// [`folders`] of what `git` lists, to leave the others whole.
    folders: Option<BTreeSet<String>>,
    out: Snapshot,
    count: usize,
    ignored: usize,
    hashes: Vec<(String, String, bool)>,
}
impl Walker<'_> {
    fn count(&mut self) -> Result<()> {
        self.count += 1;
        if self.count > self.limits.entries {
            return Err(err("recovery entry limit exceeded"));
        }
        Ok(())
    }
    fn exclude(&mut self, path: String, reason: &str) -> Result<()> {
        self.count()?;
        self.out.excluded.insert(path, reason.into());
        Ok(())
    }
    /// Ignored files are not the user's work: they count towards no limit.
    fn ignore(&mut self, path: String) {
        self.ignored += 1;
        if self.ignored <= IGNORED_LISTED {
            self.out.excluded.insert(path, IGNORED.into());
        }
    }
    fn walk(&mut self, dir: &File, prefix: &str, depth: usize) -> Result<()> {
        if depth > 64 {
            return Err(err("recovery directory depth limit exceeded"));
        }
        let mut names = Vec::new();
        for entry in Dir::read_from(dir).map_err(err)? {
            let entry = entry.map_err(err)?;
            let bytes = entry.file_name().to_bytes();
            if bytes == b"." || bytes == b".." {
                continue;
            }
            names.push(bytes.to_vec());
        }
        names.sort();
        for name in names {
            let join = |name: &str| {
                if prefix.is_empty() {
                    name.to_owned()
                } else {
                    format!("{prefix}/{name}")
                }
            };
            let Ok(name) = std::str::from_utf8(&name) else {
                self.exclude(join(&String::from_utf8_lossy(&name)), "non_utf8_name")?;
                continue;
            };
            let path = join(name);
            if path.len() > 4096 {
                return Err(err("recovery path limit exceeded"));
            }
            let stat = match statat(dir, name, AtFlags::SYMLINK_NOFOLLOW) {
                Ok(stat) => stat,
                // Gone since the folder was listed.
                Err(rustix::io::Errno::NOENT) => continue,
                Err(_) => {
                    self.exclude(path, UNREADABLE)?;
                    continue;
                }
            };
            // Not the user's: what a running sandbox mounts on.
            if only_placeholders(&self.scope.root.join(&path)) {
                continue;
            }
            if matches!(
                name.to_ascii_lowercase().as_str(),
                ".git" | ".pirc" | ".state" | "node_modules" | "target" | "build" | ".dart_tool"
            ) {
                self.exclude(path, "excluded_directory")?;
                continue;
            }
            let kind = rustix::fs::FileType::from_raw_mode(stat.st_mode);
            let directory = kind == rustix::fs::FileType::Directory;
            if !directory && self.git.is_some_and(|set| !set.contains(&path)) {
                self.ignore(path);
                continue;
            }
            let guard = PathGuard::new(&self.scope.root.to_string_lossy(), &self.scope.policy, &[]);
            if guard
                .resolve(&self.scope.root.join(&path).to_string_lossy(), false)
                .is_err()
            {
                self.exclude(path, "deny_read")?;
                continue;
            }
            if directory {
                #[allow(clippy::unnecessary_cast)]
                let identity = (stat.st_dev as u64, stat.st_ino as u64);
                self.directory(dir, name, path, identity, depth)?;
            } else if kind == rustix::fs::FileType::RegularFile {
                self.file(path)?;
            } else {
                self.exclude(path, "link_or_special_file")?;
            }
        }
        Ok(())
    }
    fn directory(
        &mut self,
        parent: &File,
        name: &str,
        path: String,
        identity: (u64, u64),
        depth: usize,
    ) -> Result<()> {
        let child = match openat(
            parent,
            name,
            OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC,
            Mode::empty(),
        ) {
            Ok(child) => File::from(child),
            Err(rustix::io::Errno::ACCESS | rustix::io::Errno::PERM) => {
                return self.exclude(path, UNREADABLE);
            }
            Err(e) => return Err(err(e)),
        };
        let m = child.metadata().map_err(err)?;
        if (m.dev(), m.ino()) != identity {
            return Err(err("directory changed during recovery scan"));
        }
        if m.dev() != self.scope.device {
            return self.exclude(path, "mount_crossing");
        }
        // An empty folder is kept; one with only ignored files is left whole,
        // without reading what may be a very large cache.
        if self.folders.as_ref().is_some_and(|f| !f.contains(&path))
            && Dir::read_from(&child)
                .map_err(err)?
                .any(|entry| entry.is_ok_and(|e| !matches!(e.file_name().to_bytes(), b"." | b"..")))
        {
            self.ignore(path);
            return Ok(());
        }
        match statat(&child, ".git", AtFlags::SYMLINK_NOFOLLOW) {
            Ok(_) => return self.exclude(path, "nested_repository"),
            Err(rustix::io::Errno::NOENT) => {}
            Err(_) => return self.exclude(path, UNREADABLE),
        }
        self.count()?;
        self.out.directories.insert(path.clone());
        self.walk(&child, &path, depth + 1)
    }
    fn file(&mut self, path: String) -> Result<()> {
        let Ok(observation) = files::observe(self.scope, &path, self.file_limit) else {
            return self.exclude(path, UNREADABLE);
        };
        match observation.version {
            FileVersion::File {
                hash, executable, ..
            } => {
                self.count()?;
                let bytes = observation
                    .bytes
                    .ok_or_else(|| err("missing file observation"))?;
                self.out.bytes = self
                    .out
                    .bytes
                    .checked_add(bytes.len() as u64)
                    .ok_or_else(|| err("recovery byte overflow"))?;
                if self.out.bytes > self.limits.bytes {
                    return Err(err("recovery copy byte limit exceeded"));
                }
                self.hashes.push((path.clone(), hash, executable));
                self.out.files.insert(path, Content { bytes, executable });
            }
            FileVersion::Excluded { reason }
                if !matches!(
                    reason.as_str(),
                    "changed_during_read" | "workspace_identity_changed"
                ) =>
            {
                self.exclude(path, &reason)?;
            }
            _ => return Err(err("source changed during recovery scan")),
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
