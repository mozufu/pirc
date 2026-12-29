//! Whether there is room on the disk for what an update writes: the
//! download, the backup, and putting the backup back. Where the room cannot
//! be read (no `df`), nothing is refused.

use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::Command;

/// Kept free beside what is counted.
const MARGIN: u64 = 64 << 20;
const SHORT: &str = "not enough disk space";

/// The free bytes of the file system `path` is on.
pub type Free = fn(&Path) -> Option<u64>;

pub fn free(path: &Path) -> Option<u64> {
    let output = Command::new("df").arg("-Pk").arg(path).output().ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8(output.stdout).ok()?;
    // The fourth field of the only data line: available KiB.
    let available = text.lines().nth(1)?.split_whitespace().nth(3)?;
    available.parse::<u64>().ok()?.checked_mul(1024)
}

/// The bytes of the files under `path`; links are not followed, and what
/// cannot be read counts as nothing.
pub fn size(path: &Path) -> u64 {
    let Ok(metadata) = fs::symlink_metadata(path) else {
        return 0;
    };
    if metadata.is_file() {
        return metadata.len();
    }
    if !metadata.is_dir() {
        return 0;
    }
    fs::read_dir(path).map_or(0, |items| {
        items.flatten().map(|item| size(&item.path())).sum()
    })
}

/// Refuses unless each file system has room for all that `needs` writes to
/// it, saying how much is missing.
pub fn require(needs: &[(PathBuf, u64)], free: Free) -> Result<(), String> {
    let mut volumes: Vec<(u64, &Path, u64)> = Vec::new();
    for (path, bytes) in needs {
        // The directory may not exist yet.
        let Some((there, metadata)) = path
            .ancestors()
            .find_map(|at| Some((at, fs::metadata(at).ok()?)))
        else {
            continue;
        };
        match volumes.iter_mut().find(|(dev, ..)| *dev == metadata.dev()) {
            Some((_, _, total)) => *total += bytes,
            None => volumes.push((metadata.dev(), there, *bytes)),
        }
    }
    for (_, path, bytes) in volumes {
        let Some(available) = free(path) else {
            continue;
        };
        let missing = (bytes + MARGIN).saturating_sub(available);
        if missing > 0 {
            return Err(format!(
                "{SHORT}: {} MB more is needed where {} is",
                missing.div_ceil(1 << 20),
                path.display()
            ));
        }
    }
    Ok(())
}

/// Whether a step failed only for lack of space, so that it is worth trying
/// again.
pub fn ran_short(problem: &str) -> bool {
    problem.contains(SHORT) || problem.contains("No space left on device")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_is_missing_is_added_up_per_file_system() {
        let dir = std::env::temp_dir();
        let needs = [(dir.join("a"), 100 << 20), (dir.join("b/c"), 50 << 20)];
        let error = require(&needs, |_| Some(100 << 20)).unwrap_err();
        assert!(error.contains("114 MB more"), "{error}");
        assert!(ran_short(&error));
        require(&needs, |_| Some(214 << 20)).unwrap();
        require(&needs, |_| None).unwrap();
    }

    #[test]
    fn the_free_space_of_this_disk_is_read() {
        assert!(free(&std::env::temp_dir()).unwrap() > 0);
    }
}
