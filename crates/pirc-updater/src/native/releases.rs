//! The releases of a native install (plans/updates.md step 6a): each
//! release is unpacked into `<root>/releases/<version>/` from the archive the
//! checked release file lists, and the services start from the link
//! `<root>/current`, which names `releases/<version>`. Switching releases
//! replaces that link in one rename, so a crash leaves the old or the new
//! one; the previous release stays beside the new one for a rollback.
//!
//! An archive is unpacked only after its size and SHA-256 matched the
//! release file. Even so, unpacking takes nothing but directories and
//! regular files under the archive's one top directory: no links, no
//! absolute paths, no `..`, and no more than [`MAX_BYTES`] in
//! [`MAX_ENTRIES`] entries.

use std::fs::{self, DirBuilder, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, symlink};
use std::path::{Component, Path, PathBuf};

/// The executables every release must have.
pub const EXECUTABLES: [&str; 3] = ["pirc-gateway", "pirc-node", "pirc-updater"];
/// The link the services start from.
pub const CURRENT: &str = "current";
/// The link the updater starts from, moved only when the updater updates
/// itself, after a plan is done (plans/updates.md, updating the updater).
pub const UPDATER: &str = "updater";
/// The most an archive may unpack to.
const MAX_BYTES: u64 = 4 * 1024 * 1024 * 1024;
/// The most entries an archive may have.
const MAX_ENTRIES: usize = 100_000;
/// Releases kept besides the current one and those a plan still needs.
const KEEP: usize = 2;

/// The install root and its releases.
pub struct Releases {
    root: PathBuf,
}

impl Releases {
    pub fn new(root: &Path) -> Self {
        Self {
            root: root.to_owned(),
        }
    }

    fn dir(&self) -> PathBuf {
        self.root.join("releases")
    }

    /// Where `version` is unpacked.
    pub fn path(&self, version: &str) -> PathBuf {
        self.dir().join(version)
    }

    /// The version `current` names: the release the services run.
    pub fn current(&self) -> Result<String, String> {
        self.named(CURRENT)
    }

    /// The version the link `name` (`current` or `updater`) names.
    pub fn named(&self, name: &str) -> Result<String, String> {
        let link = self.root.join(name);
        let target = fs::read_link(&link)
            .map_err(|error| format!("cannot read {}: {error}", link.display()))?;
        let mut parts = target.components();
        match (parts.next(), parts.next(), parts.next()) {
            (Some(Component::Normal(dir)), Some(Component::Normal(version)), None)
                if dir == "releases" =>
            {
                let version = version
                    .to_str()
                    .ok_or_else(|| format!("{} names no version", link.display()))?;
                if !self.has(version) {
                    return Err(format!(
                        "{} names {version}, which is not unpacked",
                        link.display()
                    ));
                }
                Ok(version.to_owned())
            }
            _ => Err(format!(
                "{} must name releases/<version>, not {}",
                link.display(),
                target.display()
            )),
        }
    }

    /// `version` is unpacked and has every executable.
    pub fn has(&self, version: &str) -> bool {
        let dir = self.path(version);
        EXECUTABLES.iter().all(|name| {
            fs::symlink_metadata(dir.join("bin").join(name))
                .is_ok_and(|metadata| metadata.file_type().is_file())
        })
    }

    /// Unpacks `archive`, whose one top directory is
    /// `pirc-v<version>-<target>`, as `releases/<version>`: first into a
    /// partial directory, renamed when complete. A release already there is
    /// kept as it is.
    pub fn unpack(&self, archive: &Path, version: &str) -> Result<(), String> {
        check_name(version)?;
        if self.has(version) {
            return Ok(());
        }
        let dir = self.dir();
        DirBuilder::new()
            .recursive(true)
            .mode(0o755)
            .create(&dir)
            .map_err(|error| format!("cannot create {}: {error}", dir.display()))?;
        let partial = dir.join(format!(".{version}.partial"));
        let target = self.path(version);
        for leftover in [&partial, &target] {
            match fs::remove_dir_all(leftover) {
                Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                    return Err(format!("cannot remove {}: {error}", leftover.display()));
                }
                _ => {}
            }
        }
        let result = extract(archive, version, &partial).and_then(|()| {
            for name in EXECUTABLES {
                let path = partial.join("bin").join(name);
                if !fs::symlink_metadata(&path).is_ok_and(|metadata| metadata.file_type().is_file())
                {
                    return Err(format!("the archive of {version} has no bin/{name}"));
                }
            }
            fs::rename(&partial, &target)
                .map_err(|error| format!("cannot move {version} into place: {error}"))
        });
        if result.is_err() {
            let _ = fs::remove_dir_all(&partial);
        }
        result
    }

    /// Points `current` at `version`, which must be unpacked.
    pub fn switch(&self, version: &str) -> Result<(), String> {
        self.point(CURRENT, version)
    }

    /// Points the link `name` at `version`, which must be unpacked: a new
    /// link is written beside it and renamed over it.
    pub fn point(&self, name: &str, version: &str) -> Result<(), String> {
        check_name(version)?;
        if !self.has(version) {
            return Err(format!("{version} is not unpacked"));
        }
        let temporary = self.root.join(format!(".{name}.new"));
        match fs::remove_file(&temporary) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                return Err(format!("cannot remove {}: {error}", temporary.display()));
            }
            _ => {}
        }
        symlink(Path::new("releases").join(version), &temporary)
            .map_err(|error| format!("cannot write {}: {error}", temporary.display()))?;
        fs::rename(&temporary, self.root.join(name)).map_err(|error| {
            let _ = fs::remove_file(&temporary);
            format!("cannot switch to {version}: {error}")
        })?;
        if let Ok(root) = fs::File::open(&self.root) {
            let _ = root.sync_all();
        }
        Ok(())
    }

    /// Removes old releases: the ones `current` and `updater` name, those in
    /// `needed` and the [`KEEP`] newest others stay.
    pub fn prune(&self, needed: &[&str]) {
        let current = self.current().ok();
        let updater = self.named(UPDATER).ok();
        let Ok(entries) = fs::read_dir(self.dir()) else {
            return;
        };
        let mut others: Vec<(std::time::SystemTime, PathBuf)> = entries
            .filter_map(Result::ok)
            .filter(|entry| {
                let name = entry.file_name();
                let name = name.to_string_lossy();
                !name.starts_with('.')
                    && current.as_deref() != Some(&*name)
                    && updater.as_deref() != Some(&*name)
                    && !needed.contains(&&*name)
            })
            .filter_map(|entry| {
                let modified = entry.metadata().ok()?.modified().ok()?;
                Some((modified, entry.path()))
            })
            .collect();
        others.sort();
        let excess = others.len().saturating_sub(KEEP);
        for (_, path) in others.into_iter().take(excess) {
            let _ = fs::remove_dir_all(path);
        }
    }
}

/// A version names one directory.
fn check_name(version: &str) -> Result<(), String> {
    let plain = !version.is_empty()
        && !version.starts_with('.')
        && version
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '+'));
    match plain {
        true => Ok(()),
        false => Err(format!("`{version}` is not a version")),
    }
}

/// Unpacks the gzip tar `archive` into the new directory `into`, without
/// its top directory, which must be `pirc-v<version>-<something>`.
fn extract(archive: &Path, version: &str, into: &Path) -> Result<(), String> {
    let file =
        fs::File::open(archive).map_err(|error| format!("cannot open the archive: {error}"))?;
    let mut tar = tar::Archive::new(flate2::read::GzDecoder::new(file));
    let invalid = |reason: String| format!("the archive of {version} is refused: {reason}");
    DirBuilder::new()
        .mode(0o755)
        .create(into)
        .map_err(|error| format!("cannot create {}: {error}", into.display()))?;
    let prefix = format!("pirc-v{version}-");
    let mut top: Option<String> = None;
    let mut total: u64 = 0;
    let entries = tar.entries().map_err(|error| invalid(error.to_string()))?;
    for (count, entry) in entries.enumerate() {
        if count >= MAX_ENTRIES {
            return Err(invalid(format!("more than {MAX_ENTRIES} entries")));
        }
        let mut entry = entry.map_err(|error| invalid(error.to_string()))?;
        let kind = entry.header().entry_type();
        if kind == tar::EntryType::XGlobalHeader {
            continue;
        }
        let path = entry
            .path()
            .map_err(|error| invalid(error.to_string()))?
            .into_owned();
        let mut parts = Vec::new();
        for part in path.components() {
            match part {
                Component::Normal(part) => parts.push(
                    part.to_str()
                        .ok_or_else(|| invalid(format!("{} is not UTF-8", path.display())))?
                        .to_owned(),
                ),
                Component::CurDir => {}
                _ => return Err(invalid(format!("{} leaves its directory", path.display()))),
            }
        }
        let Some((first, rest)) = parts.split_first() else {
            continue;
        };
        match &top {
            None if first.starts_with(&prefix) => top = Some(first.clone()),
            Some(top) if top == first => {}
            _ => {
                return Err(invalid(format!(
                    "{} is not under one pirc-v{version}-<target> directory",
                    path.display()
                )));
            }
        }
        let target = rest
            .iter()
            .fold(into.to_owned(), |path, part| path.join(part));
        match kind {
            tar::EntryType::Directory => {
                DirBuilder::new()
                    .recursive(true)
                    .mode(0o755)
                    .create(&target)
                    .map_err(|error| format!("cannot create {}: {error}", target.display()))?;
            }
            tar::EntryType::Regular | tar::EntryType::Continuous if !rest.is_empty() => {
                total = total.saturating_add(entry.size());
                if total > MAX_BYTES {
                    return Err(invalid(format!(
                        "it unpacks to more than {MAX_BYTES} bytes"
                    )));
                }
                if let Some(parent) = target.parent() {
                    DirBuilder::new()
                        .recursive(true)
                        .mode(0o755)
                        .create(parent)
                        .map_err(|error| format!("cannot create {}: {error}", parent.display()))?;
                }
                let executable = entry.header().mode().is_ok_and(|mode| mode & 0o111 != 0);
                let mut output = OpenOptions::new()
                    .write(true)
                    .create_new(true)
                    .mode(if executable { 0o755 } else { 0o644 })
                    .open(&target)
                    .map_err(|error| format!("cannot write {}: {error}", target.display()))?;
                let size = entry.size();
                let copied = std::io::copy(&mut (&mut entry).take(size), &mut output)
                    .map_err(|error| invalid(error.to_string()))?;
                if copied != size {
                    return Err(invalid(format!("{} is cut short", path.display())));
                }
                output
                    .flush()
                    .and_then(|()| output.sync_all())
                    .map_err(|error| format!("cannot write {}: {error}", target.display()))?;
            }
            _ => {
                return Err(invalid(format!(
                    "{} is not a regular file or directory",
                    path.display()
                )));
            }
        }
    }
    if top.is_none() {
        return Err(invalid("it is empty".to_owned()));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;

    use flate2::Compression;
    use flate2::write::GzEncoder;

    use super::*;

    /// An archive of `entries`: (path, type, contents).
    fn archive(dir: &Path, entries: &[(&str, tar::EntryType, &[u8])]) -> PathBuf {
        let path = dir.join("archive.tar.gz");
        let file = fs::File::create(&path).unwrap();
        let mut builder = tar::Builder::new(GzEncoder::new(file, Compression::fast()));
        for (name, kind, contents) in entries {
            let mut header = tar::Header::new_gnu();
            header.set_entry_type(*kind);
            header.set_size(contents.len() as u64);
            header.set_mode(if name.contains("/bin/") { 0o755 } else { 0o644 });
            if *kind == tar::EntryType::Symlink {
                header.set_link_name("/etc/passwd").unwrap();
            }
            // Raw names, so a test can write what a well-behaved builder refuses.
            let bytes = name.as_bytes();
            header.as_old_mut().name[..bytes.len()].copy_from_slice(bytes);
            header.set_cksum();
            builder.append(&header, *contents).unwrap();
        }
        builder.into_inner().unwrap().finish().unwrap();
        path
    }

    fn release(version: &str) -> Vec<(String, tar::EntryType, Vec<u8>)> {
        let top = format!("pirc-v{version}-linux-x86_64");
        let mut entries = vec![(format!("{top}/"), tar::EntryType::Directory, Vec::new())];
        for name in EXECUTABLES {
            entries.push((
                format!("{top}/bin/{name}"),
                tar::EntryType::Regular,
                format!("#!{name} {version}").into_bytes(),
            ));
        }
        entries.push((
            format!("{top}/share/pirc/web/index.html"),
            tar::EntryType::Regular,
            b"<html>".to_vec(),
        ));
        entries
    }

    fn write(dir: &Path, entries: &[(String, tar::EntryType, Vec<u8>)]) -> PathBuf {
        let borrowed: Vec<(&str, tar::EntryType, &[u8])> = entries
            .iter()
            .map(|(name, kind, contents)| (name.as_str(), *kind, contents.as_slice()))
            .collect();
        archive(dir, &borrowed)
    }

    #[test]
    fn a_release_is_unpacked_switched_to_and_back() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("pirc");
        fs::create_dir(&root).unwrap();
        let releases = Releases::new(&root);
        for version in ["0.11.0", "0.11.1"] {
            let archive = write(dir.path(), &release(version));
            releases.unpack(&archive, version).unwrap();
            fs::remove_file(archive).unwrap();
        }
        let gateway = releases.path("0.11.1").join("bin/pirc-gateway");
        assert_eq!(fs::read(&gateway).unwrap(), b"#!pirc-gateway 0.11.1");
        assert_eq!(
            fs::metadata(&gateway).unwrap().permissions().mode() & 0o777,
            0o755
        );
        assert!(
            releases
                .path("0.11.1")
                .join("share/pirc/web/index.html")
                .exists()
        );

        assert!(releases.current().is_err());
        releases.switch("0.11.0").unwrap();
        assert_eq!(releases.current().unwrap(), "0.11.0");
        releases.switch("0.11.1").unwrap();
        assert_eq!(releases.current().unwrap(), "0.11.1");
        assert_eq!(
            fs::read_link(root.join("current")).unwrap(),
            Path::new("releases/0.11.1")
        );
        assert!(releases.switch("0.12.0").is_err());
        releases.switch("0.11.0").unwrap();
        assert_eq!(releases.current().unwrap(), "0.11.0");
    }

    #[test]
    fn unsafe_or_incomplete_archives_are_refused() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("pirc");
        fs::create_dir(&root).unwrap();
        let releases = Releases::new(&root);
        let top = "pirc-v0.11.1-linux-x86_64";
        let refused = |extra: (String, tar::EntryType, Vec<u8>), expected: &str| {
            let mut entries = release("0.11.1");
            entries.push(extra);
            let archive = write(dir.path(), &entries);
            let error = releases.unpack(&archive, "0.11.1").unwrap_err();
            fs::remove_file(archive).unwrap();
            assert!(error.contains(expected), "{error} (expected {expected})");
            assert!(!releases.has("0.11.1"));
            assert!(!releases.dir().join(".0.11.1.partial").exists());
        };
        refused(
            (
                format!("{top}/bin/link"),
                tar::EntryType::Symlink,
                Vec::new(),
            ),
            "not a regular file",
        );
        refused(
            (
                format!("{top}/../escape"),
                tar::EntryType::Regular,
                b"x".to_vec(),
            ),
            "leaves its directory",
        );
        refused(
            (
                "/etc/escape".to_owned(),
                tar::EntryType::Regular,
                b"x".to_vec(),
            ),
            "leaves its directory",
        );
        refused(
            (
                "other/file".to_owned(),
                tar::EntryType::Regular,
                b"x".to_vec(),
            ),
            "not under one",
        );
        // A release without the updater.
        let entries: Vec<_> = release("0.11.1")
            .into_iter()
            .filter(|(name, ..)| !name.ends_with("pirc-updater"))
            .collect();
        let archive = write(dir.path(), &entries);
        let error = releases.unpack(&archive, "0.11.1").unwrap_err();
        assert!(error.contains("no bin/pirc-updater"), "{error}");
        assert!(releases.unpack(&archive, "../x").is_err());
    }

    #[test]
    fn old_releases_are_pruned() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("pirc");
        fs::create_dir(&root).unwrap();
        let releases = Releases::new(&root);
        for version in ["0.1.0", "0.2.0", "0.3.0", "0.4.0", "0.5.0"] {
            let archive = write(dir.path(), &release(version));
            releases.unpack(&archive, version).unwrap();
            fs::remove_file(archive).unwrap();
            // Distinct times, oldest first.
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        releases.switch("0.5.0").unwrap();
        // The updater still runs from 0.2.0: it stays.
        releases.point(UPDATER, "0.2.0").unwrap();
        assert_eq!(releases.named(UPDATER).unwrap(), "0.2.0");
        let left = || -> Vec<bool> {
            ["0.1.0", "0.2.0", "0.3.0", "0.4.0", "0.5.0"]
                .iter()
                .map(|version| releases.has(version))
                .collect()
        };
        // Neither the needed 0.1.0 nor the updater's 0.2.0 counts.
        releases.prune(&["0.1.0"]);
        assert_eq!(left(), [true; 5]);
        // The oldest other goes; the updater's stays, however old.
        releases.prune(&[]);
        assert_eq!(left(), [false, true, true, true, true]);
    }
}
