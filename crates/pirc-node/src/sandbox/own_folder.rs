//! What Work without a project can read (P90): its own folder, the folders
//! the user added to the conversation, the system's programs and libraries,
//! the usual developer tools, and temporary folders. Everything else on the
//! host is closed, the rest of the home folder above all.
//!
//! It is said with the same rules as any other session's: what is closed is
//! denied, what is needed inside it is opened again, and the innermost rule
//! decides. So credential stores inside an opened folder stay closed, as
//! does what the owner's settings deny.
//!
//! The lists are documented in `docs/deploy/sandbox-and-browser.md`.

use std::path::{Path, PathBuf};

use pirc_config::{Env, NodeConfig};
use pirc_policy::session::{SessionPolicy, SessionPolicyInput, walk_links};
use pirc_policy::{is_inside, real_resolve, resolve_path};

use super::claude::ClaudeAccess;

/// Folders right below `/` that hold the system. Any other one is closed.
const SYSTEM: &[&str] = &[
    "/bin",
    "/dev",
    "/etc",
    "/gnu",
    "/lib",
    "/lib32",
    "/lib64",
    "/libx32",
    "/nix",
    "/opt",
    "/proc",
    "/run",
    "/sbin",
    "/snap",
    "/sys",
    "/tmp",
    "/usr",
    "/var",
    // macOS
    "/Applications",
    "/Library",
    "/System",
    "/cores",
    "/private",
];

/// System folders that hold people's files too, and what of them is open.
const MIXED: &[(&str, &[&str])] = &[
    (
        "/var",
        &[
            "cache", "db", "empty", "folders", "lib", "lock", "run", "select", "tmp",
        ],
    ),
    (
        "/var/lib",
        &[
            "alternatives",
            "ca-certificates",
            "dpkg",
            "flatpak",
            "nixos",
            "pacman",
            "rpm",
            "snapd",
        ],
    ),
];

/// Removable disks and what a desktop session mounts.
const CLOSED: &[&str] = &["/run/media", "/run/user"];

/// Developer tools below the home folder. Settings that often hold a
/// password (Gradle's, Maven's, NuGet's) are left out on purpose.
pub const TOOLS: &[&str] = &[
    // Programs
    ".local/bin",
    ".local/lib",
    "bin",
    // Git's settings
    ".gitconfig",
    ".config/git/config",
    ".config/git/ignore",
    ".config/git/attributes",
    // Rust
    ".cargo",
    ".rustup",
    // JavaScript
    ".bun",
    ".deno",
    ".fnm",
    ".local/share/fnm",
    ".local/share/pnpm",
    ".npm",
    ".nvm",
    ".volta",
    "Library/pnpm",
    // Python
    ".local/share/pipx",
    ".local/share/uv",
    ".pyenv",
    ".cache/pip",
    ".cache/uv",
    "Library/Caches/pip",
    "Library/Caches/uv",
    "Library/Python",
    // Go
    "go",
    ".cache/go-build",
    "Library/Caches/go-build",
    // JVM and Android
    ".gradle/caches",
    ".gradle/jdks",
    ".gradle/native",
    ".gradle/wrapper",
    ".m2/repository",
    ".m2/wrapper",
    ".sdkman",
    "Android/Sdk",
    "Library/Android/sdk",
    // Others
    ".asdf",
    ".dotnet",
    ".elan",
    ".gem/ruby",
    ".ghcup",
    ".juliaup",
    ".linuxbrew",
    ".local/share/mise",
    ".nuget/packages",
    ".opam",
    ".pub-cache/bin",
    ".pub-cache/global_packages",
    ".pub-cache/hosted",
    ".rbenv",
    ".cache/ms-playwright",
    "Library/Caches/ms-playwright",
    // Nix
    ".local/state/nix",
    ".nix-profile",
    // The user's skills for agents
    ".agents/skills",
    // The installed Claude Code
    ".claude/local",
    ".local/share/claude",
];

/// What the installed Claude Code reads of its own settings. Its records of
/// other conversations stay closed.
const CLAUDE: &[&str] = &[
    "CLAUDE.md",
    "agents",
    "commands",
    "plugins",
    "settings.json",
    "settings.local.json",
    "skills",
];

fn text(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}

/// The folders right in `dir` that `keep` does not name, resolved.
fn others(dir: &str, keep: impl Fn(&Path) -> bool) -> Vec<String> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    entries
        .flatten()
        .map(|entry| Path::new(dir).join(entry.file_name()))
        .filter(|path| !keep(path))
        // A link leads somewhere that has a rule of its own.
        .filter(|path| std::fs::symlink_metadata(path).is_ok_and(|meta| !meta.is_symlink()))
        .map(|path| real_resolve(&text(&path)))
        .collect()
}

/// Everything on this host that is closed.
fn closed(home: &str, workspace: &Path) -> Vec<String> {
    let mut closed = others("/", |path| {
        SYSTEM.iter().any(|known| path == Path::new(known))
    });
    for (dir, open) in MIXED {
        let dir = real_resolve(dir);
        closed.extend(others(&dir, |path| {
            path.file_name()
                .is_some_and(|name| open.iter().any(|known| name == *known))
        }));
    }
    closed.extend(CLOSED.iter().map(|path| real_resolve(path)));
    // Wherever they are: the home folder, and the folders of the others.
    closed.push(real_resolve(home));
    closed.extend(workspace.parent().map(|place| real_resolve(&text(place))));
    closed.retain(|path| path != "/" && Path::new(path).exists());
    closed.sort();
    closed.dedup();
    closed
}

/// What of it is open again.
fn open(config: &NodeConfig, env: &Env, home: &str) -> Vec<String> {
    let mut open: Vec<String> = TOOLS.iter().map(|tool| resolve_path(home, tool)).collect();
    // Where the node finds its programs is where the agent does.
    let real_home = real_resolve(home);
    open.extend(
        env.get("PATH")
            .unwrap_or_default()
            .split(':')
            .filter(|dir| dir.starts_with('/'))
            .filter(|dir| !is_inside(&real_home, &real_resolve(dir)))
            .map(str::to_owned),
    );
    open.push(text(&config.config_dir));
    // The agent's own program.
    open.extend(
        [
            Some(PathBuf::from(&config.agent_command)),
            std::env::current_exe().ok(),
        ]
        .into_iter()
        .flatten()
        .filter(|program| program.is_absolute())
        .map(|program| text(&program)),
    );
    open.retain(|path| Path::new(path).exists());
    open
}

/// Limit the session of `input`. Called before its grants are added, which
/// open more.
pub(super) fn restrict(
    input: &mut SessionPolicyInput,
    config: &NodeConfig,
    env: &Env,
    workspace: &Path,
) {
    // Folders the owner opened for all of this host's projects.
    input.allowed_paths.clear();
    let rules = &mut input.config.filesystem;
    rules.allow_write.clear();
    rules.deny_read.extend(closed(&input.home, workspace));
    rules.allow_read.extend(open(config, env, &input.home));
}

/// Keep the links on the way to what `opened` names: a tool folder moved to
/// another disk is still found by its usual name.
pub(super) fn follow_links<'a>(
    policy: &mut SessionPolicy,
    opened: impl Iterator<Item = &'a String>,
) {
    for path in opened {
        for link in walk_links(path).links {
            if !policy.opened_links.contains(&link) {
                policy.opened_links.push(link);
            }
        }
    }
}

/// A program that the sandbox itself starts, for a limited session.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
pub(super) fn open_program(policy: &mut SessionPolicy, program: &Path) {
    let path = text(program);
    let real = real_resolve(&path);
    if !policy.paths.allow_read.contains(&real) {
        policy.paths.allow_read.push(real);
    }
    follow_links(policy, [&path].into_iter());
}

/// The settings Claude Code needs to start, for a limited session.
pub(super) fn open_claude(policy: &mut SessionPolicy, access: &ClaudeAccess, home: &str) {
    let Some(settings) = access.credentials.parent() else {
        return;
    };
    let paths = CLAUDE
        .iter()
        .map(|name| settings.join(name))
        .chain([
            access.credentials.clone(),
            Path::new(home).join(".claude.json"),
        ])
        .chain(access.transcripts.clone());
    for path in paths {
        let path = text(&path);
        let real = real_resolve(&path);
        // A denial of exactly this path is the owner's or the user's.
        if Path::new(&real).exists() && !policy.paths.deny_read.contains(&real) {
            policy.paths.allow_read.push(real);
            follow_links(policy, [&path].into_iter());
        }
    }
}

#[cfg(test)]
mod tests;
