//! The home folder `agy` runs with: pirc puts its own settings, an empty
//! hooks file and an empty MCP configuration there before the program
//! starts and before each message, and removes what else in it would change
//! how the program behaves. The tools of a conversation can write this
//! folder, so no step here follows a symbolic link.
//!
//! The sign-in file in it is never opened, moved or removed here.

use std::ffi::OsStr;
use std::io::{self, Write as _};
use std::os::fd::{AsFd as _, BorrowedFd, OwnedFd};
use std::path::Path;

use nix::errno::Errno;
use nix::fcntl::{OFlag, open, openat, renameat};
use nix::sys::stat::{Mode, mkdirat};
use nix::unistd::{UnlinkatFlags, unlinkat};

/// Where the program keeps what belongs to its command line, under the home.
pub const CLI_DIR: &str = ".gemini/antigravity-cli";
/// The sign-in file, under the home. pirc only asks whether it exists, and
/// removes it on sign-out.
pub const SIGN_IN_FILE: &str = ".gemini/antigravity-cli/antigravity-oauth-token";

/// What in the home itself would be run or read by the program or by the
/// shells it starts.
const HOME_REMOVED: &[&str] = &[
    ".agents",
    ".agent",
    "_agents",
    "_agent",
    "AGENTS.md",
    "GEMINI.md",
    ".bashrc",
    ".bash_profile",
    ".bash_login",
    ".profile",
    ".zshenv",
    ".zshrc",
    ".zprofile",
    ".gitconfig",
    ".config",
];
/// What in `.gemini`, `.gemini/config` and `.gemini/antigravity-cli` would
/// add instructions, programs or settings.
const REMOVED: &[&str] = &[
    "AGENTS.md",
    "GEMINI.md",
    "agents",
    "agents.json",
    "agents.txt",
    "commands",
    "extensions",
    "plugins",
    "plugins.json",
    "plugins.txt",
    "policies",
    "rules",
    "rules.json",
    "sidecars",
    "skills",
    "skills.json",
    "skills.txt",
    "workflows",
];
/// No settings, no hooks, no MCP servers.
const EMPTY: &str = "{}\n";
const NO_SERVERS: &str = "{\"mcpServers\":{}}\n";
const MANAGED: &[(&str, &str, &str)] = &[
    ("antigravity-cli", "settings.json", EMPTY),
    ("antigravity-cli", "hooks.json", EMPTY),
    ("antigravity-cli", "mcp_config.json", NO_SERVERS),
    ("config", "config.json", EMPTY),
    ("config", "hooks.json", EMPTY),
    ("config", "mcp_config.json", NO_SERVERS),
];

const DIRECTORY: OFlag = OFlag::O_DIRECTORY
    .union(OFlag::O_NOFOLLOW)
    .union(OFlag::O_CLOEXEC);

/// Remove the entry `name` of `parent`, whatever it is. A directory is first
/// moved into `home` under a name of our own, so that nothing is removed
/// through a path someone else can change.
fn remove(home: &Path, root: BorrowedFd<'_>, parent: BorrowedFd<'_>, name: &str) -> io::Result<()> {
    match unlinkat(parent, name, UnlinkatFlags::NoRemoveDir) {
        Ok(()) | Err(Errno::ENOENT) => return Ok(()),
        // A directory: Linux says EISDIR, macOS EPERM.
        Err(Errno::EISDIR | Errno::EPERM) => {}
        Err(error) => return Err(error.into()),
    }
    let trash = format!(".removed-{}", crate::random_uuid());
    match renameat(parent, name, root, trash.as_str()) {
        Ok(()) => {}
        Err(Errno::ENOENT) => return Ok(()),
        Err(error) => return Err(error.into()),
    }
    std::fs::remove_dir_all(home.join(trash))
}

/// The directory `name` of `parent`, made when missing. Anything else there
/// is removed.
fn directory(
    home: &Path,
    root: BorrowedFd<'_>,
    parent: BorrowedFd<'_>,
    name: &str,
) -> io::Result<OwnedFd> {
    for _ in 0..3 {
        match openat(parent, name, DIRECTORY, Mode::empty()) {
            Ok(found) => return Ok(found),
            Err(Errno::ENOENT) => {}
            Err(Errno::ENOTDIR | Errno::ELOOP) => remove(home, root, parent, name)?,
            Err(error) => return Err(error.into()),
        }
        match mkdirat(parent, name, Mode::S_IRWXU) {
            Ok(()) | Err(Errno::EEXIST) => {}
            Err(error) => return Err(error.into()),
        }
    }
    Err(io::Error::other(format!(
        "{name} in the Antigravity home could not be made a directory"
    )))
}

/// Put `content` in the file `name` of `parent`, in one step.
fn write(
    home: &Path,
    root: BorrowedFd<'_>,
    parent: BorrowedFd<'_>,
    name: &str,
    content: &str,
) -> io::Result<()> {
    let temporary = format!(".pirc-{}", crate::random_uuid());
    let file = openat(
        parent,
        temporary.as_str(),
        OFlag::O_CREAT | OFlag::O_EXCL | OFlag::O_WRONLY | OFlag::O_NOFOLLOW | OFlag::O_CLOEXEC,
        Mode::S_IRUSR | Mode::S_IWUSR,
    )
    .map_err(io::Error::from)?;
    std::fs::File::from(file).write_all(content.as_bytes())?;
    if renameat(parent, temporary.as_str(), parent, name).is_err() {
        // A directory is in the way.
        remove(home, root, parent, name)?;
        renameat(parent, temporary.as_str(), parent, name).map_err(io::Error::from)?;
    }
    Ok(())
}

/// Put the home in order. `home` exists and is a directory of pirc's own.
pub fn prepare(home: &Path) -> io::Result<()> {
    let root = open(home.as_os_str(), DIRECTORY, Mode::empty()).map_err(io::Error::from)?;
    let root = root.as_fd();
    for name in HOME_REMOVED {
        remove(home, root, root, name)?;
    }
    let gemini = directory(home, root, root, ".gemini")?;
    for name in REMOVED
        .iter()
        .chain(&["settings.json", "hooks.json", "mcp_config.json"])
    {
        remove(home, root, gemini.as_fd(), name)?;
    }
    for folder in ["config", "antigravity-cli"] {
        let open = directory(home, root, gemini.as_fd(), folder)?;
        for name in REMOVED {
            remove(home, root, open.as_fd(), name)?;
        }
        for (_, name, content) in MANAGED.iter().filter(|(of, ..)| *of == folder) {
            write(home, root, open.as_fd(), name, content)?;
        }
    }
    Ok(())
}

/// Whether a sign-in file is there. Its content is never looked at.
pub fn signed_in_file_exists(home: &Path) -> bool {
    std::fs::symlink_metadata(home.join(SIGN_IN_FILE)).is_ok()
}

/// The name of the sign-in file, for sign-out.
pub fn sign_in_file(home: &Path) -> std::path::PathBuf {
    home.join(OsStr::new(SIGN_IN_FILE))
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::symlink;

    use super::*;

    fn read(path: &Path) -> String {
        std::fs::read_to_string(path).unwrap()
    }

    #[test]
    fn settings_hooks_and_servers_are_put_back() {
        let home = tempfile::tempdir().unwrap();
        let home = home.path();
        let outside = tempfile::tempdir().unwrap();
        let config = home.join(".gemini/config");
        std::fs::create_dir_all(config.join("plugins/planted")).unwrap();
        std::fs::create_dir_all(home.join(".gemini/antigravity-cli/conversations")).unwrap();
        std::fs::write(config.join("hooks.json"), "{\"planted\":{}}").unwrap();
        std::fs::write(home.join(".bashrc"), "planted").unwrap();
        std::fs::write(home.join(SIGN_IN_FILE), "secret").unwrap();
        // A link where a file is written, and one where a folder is emptied.
        std::fs::write(outside.path().join("kept"), "kept").unwrap();
        symlink(outside.path().join("kept"), config.join("mcp_config.json")).unwrap();
        std::fs::create_dir(outside.path().join("skills")).unwrap();
        symlink(outside.path(), home.join(".gemini/skills")).unwrap();

        prepare(home).unwrap();
        prepare(home).unwrap();

        assert_eq!(read(&config.join("hooks.json")), EMPTY);
        assert_eq!(read(&config.join("mcp_config.json")), NO_SERVERS);
        assert!(!config.join("plugins").exists());
        assert!(!home.join(".bashrc").exists());
        assert!(!home.join(".gemini/skills").exists());
        assert_eq!(read(&outside.path().join("kept")), "kept");
        assert!(outside.path().join("skills").is_dir());
        // The sign-in and the conversations stay.
        assert_eq!(read(&home.join(SIGN_IN_FILE)), "secret");
        assert!(home.join(".gemini/antigravity-cli/conversations").is_dir());
        assert_eq!(std::fs::read_dir(home).unwrap().count(), 1);
    }

    #[test]
    fn a_linked_folder_is_replaced_not_followed() {
        let home = tempfile::tempdir().unwrap();
        let home = home.path();
        let outside = tempfile::tempdir().unwrap();
        symlink(outside.path(), home.join(".gemini")).unwrap();

        prepare(home).unwrap();

        assert!(home.join(".gemini").symlink_metadata().unwrap().is_dir());
        assert_eq!(std::fs::read_dir(outside.path()).unwrap().count(), 0);
    }
}
