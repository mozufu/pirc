//! Writing a file so that its old content stays until the new one is
//! complete: the content goes to a file beside the target, which then takes
//! the target's place with its mode, owner and extended attributes. A file
//! that cannot be replaced that way is rewritten in place, and the caller is
//! told why.

use std::ffi::CString;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read as _, Seek as _, SeekFrom, Write as _};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};

use super::js::{self, fs_error};

/// Write `content` to `file`, never through a symlink in the last component.
/// `Ok(Some(..))` says what of the old file could not be kept by replacing
/// it, so that it was rewritten in place.
pub(super) fn replace_file(file: &str, content: &[u8]) -> Result<Option<String>, String> {
    let open_error = |error: &io::Error| fs_error(error, "open", Some(file));
    let existing = match fs::symlink_metadata(file) {
        Ok(info) if info.is_file() => Some(info),
        // A directory or a link fails below with the system's own words.
        Ok(info) if info.is_dir() || info.file_type().is_symlink() => {
            return OpenOptions::new()
                .write(true)
                .custom_flags(nix::libc::O_NOFOLLOW)
                .open(file)
                .map(|_| None)
                .map_err(|error| open_error(&error));
        }
        Ok(_) => return Err(format!("{file} is not a regular file; it was not written")),
        Err(error) if error.kind() == io::ErrorKind::NotFound => None,
        Err(error) => return Err(open_error(&error)),
    };
    // A file that may not be written is not replaced either.
    let mut target = match &existing {
        Some(_) => Some(
            OpenOptions::new()
                .read(true)
                .write(true)
                .custom_flags(nix::libc::O_NOFOLLOW | nix::libc::O_NONBLOCK)
                .open(file)
                .or_else(|_| {
                    OpenOptions::new()
                        .write(true)
                        .custom_flags(nix::libc::O_NOFOLLOW | nix::libc::O_NONBLOCK)
                        .open(file)
                })
                .map_err(|error| open_error(&error))?,
        ),
        None => None,
    };
    if let (Some(info), Some(target)) = (&existing, &mut target)
        && info.nlink() > 1
    {
        rewrite(target, content)?;
        return Ok(Some(
            "The file has other hard links, so it was rewritten in place.".to_owned(),
        ));
    }
    let mut random = [0u8; 8];
    getrandom::fill(&mut random).map_err(|error| error.to_string())?;
    let beside = js::join(
        &js::dirname(file),
        &format!(".pirc-write-{:016x}", u64::from_le_bytes(random)),
    );
    let mut create = OpenOptions::new();
    create.write(true).create_new(true);
    // Nobody else reads the new content before it has the old file's mode.
    if existing.is_some() {
        create.mode(0o600);
    }
    let mut fresh = match create.open(&beside) {
        Ok(fresh) => fresh,
        Err(error) => match &mut target {
            Some(target) if !out_of_space(&error) => {
                rewrite(target, content)?;
                return Ok(Some(
                    "No file could be created beside it, so it was rewritten in place.".to_owned(),
                ));
            }
            _ => return Err(open_error(&error)),
        },
    };
    let beside = Temporary(beside);
    fresh
        .write_all(content)
        .and_then(|()| fresh.sync_data())
        .map_err(|error| unchanged(&error))?;
    let kept = match (&existing, &target) {
        (Some(info), Some(target)) => keep(info, target, &fresh),
        _ => Ok(()),
    };
    let replaced = kept.and_then(|()| fs::rename(&beside.0, file));
    match (replaced, &mut target) {
        (Ok(()), _) => Ok(None),
        (Err(error), Some(target)) => {
            drop(beside);
            rewrite(target, content)?;
            Ok(Some(format!(
                "It could not be replaced with its owner and attributes kept ({error}), so it was rewritten in place."
            )))
        }
        (Err(error), None) => Err(unchanged(&error)),
    }
}

/// The file beside the target, removed unless it took the target's place.
struct Temporary(String);

impl Drop for Temporary {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn out_of_space(error: &io::Error) -> bool {
    matches!(
        error.kind(),
        io::ErrorKind::StorageFull | io::ErrorKind::QuotaExceeded | io::ErrorKind::FileTooLarge
    )
}

fn unchanged(error: &io::Error) -> String {
    format!(
        "{}. The file was not changed.",
        fs_error(error, "write", None)
    )
}

/// Give `fresh` the owner, attributes and mode of the old file.
fn keep(info: &fs::Metadata, old: &File, fresh: &File) -> io::Result<()> {
    let made = fresh.metadata()?;
    if (made.uid(), made.gid()) != (info.uid(), info.gid()) {
        std::os::unix::fs::fchown(fresh, Some(info.uid()), Some(info.gid()))?;
    }
    copy_attributes(old, fresh)?;
    // After the owner: changing it clears the set-ID bits.
    fresh.set_permissions(fs::Permissions::from_mode(info.mode() & 0o7777))
}

/// Extended attributes, which on Linux include the access list.
fn copy_attributes(old: &File, fresh: &File) -> io::Result<()> {
    use rustix::fs::{XattrFlags, fgetxattr, flistxattr, fsetxattr};
    use rustix::io::Errno;
    let mut names = vec![0u8; 64 * 1024];
    let length = match flistxattr(old, names.as_mut_slice()) {
        Ok(length) => length,
        Err(Errno::NOTSUP) => return Ok(()),
        Err(error) => return Err(error.into()),
    };
    let mut value = vec![0u8; 64 * 1024];
    for name in names[..length].split(|byte| *byte == 0) {
        // The system sets and protects its own.
        if name.is_empty() || name.starts_with(b"com.apple.") || name == b"security.selinux" {
            continue;
        }
        let name = CString::new(name)?;
        let length = fgetxattr(old, name.as_c_str(), value.as_mut_slice())?;
        fsetxattr(
            fresh,
            name.as_c_str(),
            &value[..length],
            XattrFlags::empty(),
        )?;
    }
    Ok(())
}

/// Rewrite an open file. The part past the old end is written first, so
/// that running out of space leaves the old content.
fn rewrite(file: &mut File, content: &[u8]) -> Result<(), String> {
    let old = file.metadata().map_err(|error| unchanged(&error))?.len();
    let kept = content
        .len()
        .min(usize::try_from(old).unwrap_or(usize::MAX));
    if let Err(error) = file
        .seek(SeekFrom::Start(old))
        .and_then(|_| file.write_all(&content[kept..]))
    {
        let _ = file.set_len(old);
        return Err(unchanged(&error));
    }
    let mut before = Vec::new();
    let readable = file
        .seek(SeekFrom::Start(0))
        .and_then(|_| (&mut *file).take(old).read_to_end(&mut before))
        .is_ok();
    let written = file
        .seek(SeekFrom::Start(0))
        .and_then(|_| file.write_all(&content[..kept]))
        .and_then(|()| file.set_len(content.len() as u64));
    written.map_err(|error| {
        let restored = readable
            && file
                .seek(SeekFrom::Start(0))
                .and_then(|_| file.write_all(&before))
                .and_then(|()| file.set_len(old))
                .is_ok();
        let now = if restored {
            "The old content was put back."
        } else {
            "The file may be damaged."
        };
        format!("{}. {now}", fs_error(&error, "write", None))
    })
}
