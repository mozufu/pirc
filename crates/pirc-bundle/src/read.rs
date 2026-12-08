//! Reading a bundle directory.

use std::collections::BTreeSet;
use std::io::Read;
use std::path::{Path, PathBuf};

use crate::write::{hash, open_no_follow};
use crate::{Error, MANIFEST, MAX_MANIFEST_BYTES, Manifest, Part, Result, io};

/// A bundle directory whose manifest and parts were checked.
#[derive(Debug)]
pub struct Bundle {
    root: PathBuf,
    manifest: Manifest,
}

impl Bundle {
    /// Read the bundle at `root`. It is refused when its format is unknown,
    /// its manifest breaks the rules, a part is missing, is not a regular
    /// file or has another size or SHA-256, or a file is there that the
    /// manifest does not list.
    pub fn open(root: &Path) -> Result<Self> {
        let manifest = read_manifest(&root.join(MANIFEST))?;
        for part in &manifest.parts {
            check_part(root, part)?;
        }
        let listed: BTreeSet<&str> = manifest
            .parts
            .iter()
            .map(|part| part.path.as_str())
            .collect();
        check_nothing_else(root, root, &listed)?;
        Ok(Self {
            root: root.to_owned(),
            manifest,
        })
    }

    pub fn manifest(&self) -> &Manifest {
        &self.manifest
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Where the part listed as `path` is on disk.
    pub fn part_path(&self, path: &str) -> Option<PathBuf> {
        self.manifest
            .parts
            .iter()
            .any(|part| part.path == path)
            .then(|| self.root.join(path))
    }
}

/// Parse and check a manifest file. An unknown format is refused before
/// anything else in it is looked at.
pub(crate) fn read_manifest(path: &Path) -> Result<Manifest> {
    let file = open_no_follow(path)?;
    let metadata = file.metadata().map_err(io(path))?;
    if !metadata.file_type().is_file() {
        return Err(Error::Invalid(format!("{MANIFEST} is not a regular file")));
    }
    if metadata.len() > MAX_MANIFEST_BYTES {
        return Err(Error::Invalid(format!("{MANIFEST} is too large")));
    }
    let mut text = Vec::new();
    file.take(MAX_MANIFEST_BYTES + 1)
        .read_to_end(&mut text)
        .map_err(io(path))?;
    parse_manifest(&text)
}

pub(crate) fn parse_manifest(text: &[u8]) -> Result<Manifest> {
    #[derive(serde::Deserialize)]
    struct Format {
        format: Option<serde_json::Value>,
    }
    let format = serde_json::from_slice::<Format>(text)
        .map_err(|error| Error::Invalid(format!("{MANIFEST}: {error}")))?
        .format;
    match format.as_ref().and_then(serde_json::Value::as_u64) {
        Some(crate::FORMAT) => {}
        Some(format) => return Err(Error::UnknownFormat { format }),
        None => {
            return Err(Error::Invalid(format!("{MANIFEST} has no format version")));
        }
    }
    let manifest: Manifest = serde_json::from_slice(text)
        .map_err(|error| Error::Invalid(format!("{MANIFEST}: {error}")))?;
    manifest.check()?;
    Ok(manifest)
}

fn check_part(root: &Path, part: &Part) -> Result<()> {
    let corrupt = |reason: String| Error::Corrupt {
        path: part.path.clone(),
        reason,
    };
    let path = root.join(&part.path);
    // No link anywhere on the way: each directory and the file itself.
    let mut walked = root.to_owned();
    for name in part.path.split('/') {
        walked.push(name);
        match std::fs::symlink_metadata(&walked) {
            Ok(metadata) if metadata.file_type().is_symlink() => {
                return Err(corrupt("is reached through a link".into()));
            }
            Ok(_) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                return Err(corrupt("is missing".into()));
            }
            Err(error) => return Err(io(&walked)(error)),
        }
    }
    // Checked and hashed through one handle opened without following a link.
    let file = open_no_follow(&path).map_err(|error| match error {
        Error::Invalid(_) => corrupt("is reached through a link".into()),
        other => other,
    })?;
    let metadata = file.metadata().map_err(io(&path))?;
    if !metadata.file_type().is_file() {
        return Err(corrupt("is not a regular file".into()));
    }
    if metadata.len() != part.size {
        return Err(corrupt(format!(
            "has {} bytes, not {}",
            metadata.len(),
            part.size
        )));
    }
    let (sha256, size) = hash(file).map_err(io(&path))?;
    if size != part.size || sha256 != part.sha256 {
        return Err(corrupt("does not match its SHA-256".into()));
    }
    Ok(())
}

/// Refuse any file under `directory` that is not the manifest or a listed
/// part.
fn check_nothing_else(root: &Path, directory: &Path, listed: &BTreeSet<&str>) -> Result<()> {
    for entry in std::fs::read_dir(directory).map_err(io(directory))? {
        let entry = entry.map_err(io(directory))?;
        let path = entry.path();
        let relative = path
            .strip_prefix(root)
            .ok()
            .and_then(Path::to_str)
            .map(str::to_owned)
            .unwrap_or_else(|| path.display().to_string())
            // A name made by hand may hold control characters.
            .escape_debug()
            .to_string();
        let file_type = entry.file_type().map_err(io(&path))?;
        if file_type.is_dir() {
            check_nothing_else(root, &path, listed)?;
        } else if relative != MANIFEST && !listed.contains(relative.as_str()) {
            return Err(Error::Corrupt {
                path: relative,
                reason: "is not listed in the manifest".into(),
            });
        }
    }
    Ok(())
}
