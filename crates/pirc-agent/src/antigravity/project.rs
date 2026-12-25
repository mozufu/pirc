//! The settings a repository keeps for Antigravity, which the program would
//! load without asking: hooks, MCP servers and plugins in `.agents` of the
//! working folder and of its parents. A sandbox that cannot cover them stops
//! the conversation instead.

use std::path::{Path, PathBuf};

/// The folders a project's settings are kept in.
pub const FOLDERS: &[&str] = &[".agents", ".agent"];
/// The entries of such a folder that run or add programs.
const LOADED: &[&str] = &[
    "hooks.json",
    "mcp_config.json",
    "mcp.json",
    "plugins",
    "sidecars",
];

/// Whether `folder`, one of [`FOLDERS`], holds settings the program would
/// load. A symbolic link counts: what it leads to is not what pirc covers.
pub fn has_settings(folder: &Path) -> bool {
    std::fs::symlink_metadata(folder).is_ok_and(|found| found.is_symlink())
        || LOADED
            .iter()
            .any(|name| std::fs::symlink_metadata(folder.join(name)).is_ok())
}

/// The first folder of `cwd` and its parents with settings the program would
/// load.
pub fn found(cwd: &Path) -> Option<PathBuf> {
    cwd.ancestors()
        .flat_map(|parent| FOLDERS.iter().map(move |name| parent.join(name)))
        .find(|folder| has_settings(folder))
}

/// Why a conversation does not run beside `folder`.
pub fn refusal(folder: &Path) -> String {
    format!(
        "Antigravity would load hooks, MCP servers or plugins from {} without asking, so pirc \
         does not run it here. Move them away, or use pirc's own agent in this folder.",
        folder.display()
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn settings_are_found_in_the_folder_and_its_parents() {
        let root = tempfile::tempdir().unwrap();
        let cwd = root.path().join("project/inner");
        std::fs::create_dir_all(cwd.join(".agents/rules")).unwrap();
        assert_eq!(found(&cwd), None);
        let above = root.path().join("project/.agents");
        std::fs::create_dir_all(&above).unwrap();
        std::fs::write(above.join("hooks.json"), "{}").unwrap();
        assert_eq!(found(&cwd), Some(above));
        std::os::unix::fs::symlink("elsewhere", cwd.join(".agent")).unwrap();
        assert_eq!(found(&cwd), Some(cwd.join(".agent")));
    }
}
