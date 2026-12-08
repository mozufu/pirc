//! The `.pirc-bundle` archive: the bundle directory as a tar stream
//! compressed with zstd, `bundle.json` first, then the parts in manifest
//! order. Entries carry no owner, time or mode of the host that wrote them.
//!
//! An archive may come from elsewhere. [`unpack`] reads only regular entries
//! and GNU long names, each listed part once with its size and SHA-256, and
//! refuses a bundle larger than the caller's [`Limits`] before it writes a
//! part.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::Path;

use crate::read::parse_manifest;
use crate::write::{HashingReader, open_no_follow};
use crate::{
    Bundle, Error, MANIFEST, MAX_MANIFEST_BYTES, MAX_PATH_BYTES, Part, Result, check_part_path, io,
};

/// zstd's default level: a good ratio at a speed that does not stretch the
/// update's downtime.
const LEVEL: i32 = 3;

/// The most an archive may unpack to: its parts' total size and number.
/// Leave room on the destination's file system: the archive is refused
/// before anything is written when its manifest asks for more.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Limits {
    pub bytes: u64,
    pub parts: usize,
}

/// Write the bundle directory `bundle` (checked first) to a new archive file
/// at `archive`, readable by the owner only. A part that changes while it is
/// written fails the pack, and the archive is removed.
pub fn pack(bundle: &Path, archive: &Path) -> Result<()> {
    let bundle = Bundle::open(bundle)?;
    let file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(archive)
        .map_err(io(archive))?;
    let result = write_archive(&bundle, file, archive);
    if result.is_err() {
        let _ = std::fs::remove_file(archive);
    }
    result
}

fn write_archive(bundle: &Bundle, file: File, archive: &Path) -> Result<()> {
    let encoder = zstd::Encoder::new(file, LEVEL).map_err(io(archive))?;
    let mut builder = tar::Builder::new(encoder);
    // The manifest that was checked, not the file read again.
    let manifest = serde_json::to_vec_pretty(bundle.manifest())
        .map_err(|error| Error::Invalid(error.to_string()))?;
    append(
        &mut builder,
        MANIFEST,
        manifest.len() as u64,
        manifest.as_slice(),
    )
    .map_err(io(archive))?;
    for part in &bundle.manifest().parts {
        let path = bundle.root().join(&part.path);
        let mut source = HashingReader::new(open_no_follow(&path)?.take(part.size));
        append(&mut builder, &part.path, part.size, &mut source).map_err(io(&path))?;
        let (sha256, size) = source.finish();
        if size != part.size || sha256 != part.sha256 {
            return Err(Error::Corrupt {
                path: part.path.clone(),
                reason: "changed while it was packed".into(),
            });
        }
    }
    let encoder = builder.into_inner().map_err(io(archive))?;
    let file = encoder.finish().map_err(io(archive))?;
    file.sync_all().map_err(io(archive))
}

fn append<W: Write>(
    builder: &mut tar::Builder<W>,
    path: &str,
    size: u64,
    data: impl Read,
) -> std::io::Result<()> {
    let mut header = tar::Header::new_gnu();
    header.set_entry_type(tar::EntryType::Regular);
    header.set_size(size);
    header.set_mode(0o600);
    header.set_mtime(0);
    header.set_uid(0);
    header.set_gid(0);
    builder.append_data(&mut header, path, data)
}

/// Unpack the archive at `archive` into a new directory `destination` and
/// return the bundle, checked. The archive is refused, and `destination`
/// removed, when its format is unknown, `bundle.json` is not its first entry,
/// its parts are more or larger than `limits`, an entry is not a regular file
/// or not listed in the manifest, or a part is missing or has another size or
/// SHA-256.
pub fn unpack(archive: &Path, destination: &Path, limits: Limits) -> Result<Bundle> {
    let file = File::open(archive).map_err(io(archive))?;
    std::fs::DirBuilder::new()
        .mode(0o700)
        .create(destination)
        .map_err(io(destination))?;
    let result =
        read_archive(file, archive, destination, limits).and_then(|()| Bundle::open(destination));
    if result.is_err() {
        let _ = std::fs::remove_dir_all(destination);
    }
    result
}

fn read_archive(file: File, archive: &Path, destination: &Path, limits: Limits) -> Result<()> {
    let decoder = zstd::Decoder::new(file).map_err(io(archive))?;
    let mut tar = tar::Archive::new(decoder);
    // Raw entries: tar's own handling would read a long name or a PAX
    // header of any size into memory before this code sees it.
    let mut entries = tar.entries().map_err(io(archive))?.raw(true);
    let invalid = |reason: String| Error::Invalid(format!("{}: {reason}", archive.display()));

    let Some(first) = entries.next() else {
        return Err(invalid("the archive is empty".into()));
    };
    let mut first = first.map_err(io(archive))?;
    if first.header().entry_type() != tar::EntryType::Regular
        || first.path_bytes().as_ref() != MANIFEST.as_bytes()
    {
        return Err(invalid(format!("the first entry is not {MANIFEST}")));
    }
    if first.size() > MAX_MANIFEST_BYTES {
        return Err(invalid(format!("{MANIFEST} is too large")));
    }
    let mut text = Vec::new();
    first
        .by_ref()
        .take(MAX_MANIFEST_BYTES)
        .read_to_end(&mut text)
        .map_err(io(archive))?;
    let manifest = parse_manifest(&text)?;
    let total = manifest
        .parts
        .iter()
        .try_fold(0u64, |total, part| total.checked_add(part.size));
    if manifest.parts.len() > limits.parts || total.is_none_or(|total| total > limits.bytes) {
        return Err(invalid(format!(
            "the bundle has {} parts and {} bytes, more than the {} parts and {} bytes allowed",
            manifest.parts.len(),
            total.map_or_else(|| "too many".to_owned(), |total| total.to_string()),
            limits.parts,
            limits.bytes
        )));
    }
    let mut waiting: BTreeMap<&str, &Part> = manifest
        .parts
        .iter()
        .map(|part| (part.path.as_str(), part))
        .collect();

    let mut long_name: Option<String> = None;
    for entry in entries {
        let mut entry = entry.map_err(io(archive))?;
        let kind = entry.header().entry_type();
        if kind == tar::EntryType::GNULongName && long_name.is_none() {
            if entry.size() > MAX_PATH_BYTES as u64 + 1 {
                return Err(invalid("a long name is too long".into()));
            }
            let mut name = Vec::new();
            entry.read_to_end(&mut name).map_err(io(archive))?;
            if name.last() == Some(&0) {
                name.pop();
            }
            long_name = Some(entry_path(name)?);
            continue;
        }
        let path = match long_name.take() {
            Some(path) => path,
            None => entry_path(entry.path_bytes().into_owned())?,
        };
        if kind != tar::EntryType::Regular {
            return Err(invalid(format!("{path} is not a regular file")));
        }
        let Some(part) = waiting.remove(path.as_str()) else {
            return Err(Error::Corrupt {
                path,
                reason: "is not listed in the manifest, or is there twice".into(),
            });
        };
        if entry.size() != part.size {
            return Err(Error::Corrupt {
                path,
                reason: format!("has {} bytes, not {}", entry.size(), part.size),
            });
        }
        let target = destination.join(&path);
        if let Some(parent) = target.parent() {
            std::fs::DirBuilder::new()
                .recursive(true)
                .mode(0o700)
                .create(parent)
                .map_err(io(parent))?;
        }
        let mut output = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&target)
            .map_err(io(&target))?;
        let mut input = HashingReader::new((&mut entry).take(part.size));
        std::io::copy(&mut input, &mut output).map_err(io(archive))?;
        output.sync_all().map_err(io(&target))?;
        let (sha256, size) = input.finish();
        if size != part.size || sha256 != part.sha256 {
            return Err(Error::Corrupt {
                path,
                reason: "does not match its SHA-256".into(),
            });
        }
    }
    if long_name.is_some() {
        return Err(invalid("the archive ends after a long name".into()));
    }
    if let Some(path) = waiting.keys().next() {
        return Err(Error::Corrupt {
            path: (*path).to_owned(),
            reason: "is missing".into(),
        });
    }
    let target = destination.join(MANIFEST);
    let mut output = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&target)
        .map_err(io(&target))?;
    output
        .write_all(&text)
        .and_then(|()| output.sync_all())
        .map_err(io(&target))
}

/// A part path from an entry's name bytes.
fn entry_path(bytes: Vec<u8>) -> Result<String> {
    let path = String::from_utf8(bytes)
        .map_err(|_| Error::Invalid("an entry's path is not UTF-8".into()))?;
    check_part_path(&path)?;
    Ok(path)
}
