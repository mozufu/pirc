use std::fs;
use std::os::unix::fs::symlink;

use pirc_agent::session_store::{EntryData, SessionStore};
use pirc_protocol::antigravity::{MODEL, PROVIDER};

use super::*;

fn env(vars: &[(&str, &str)]) -> Env {
    Env::new(vars.iter().copied(), "/")
}

#[test]
fn the_program_is_the_configured_one_or_agy_on_path() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    for name in ["bin/agy", "own/antigravity"] {
        let file = root.join(name);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(&file, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o755)).unwrap();
    }
    let path = root.join("bin").display().to_string();
    let own = root.join("own/antigravity").display().to_string();
    assert_eq!(
        program(&env(&[("PATH", &path)])),
        Some(root.join("bin/agy"))
    );
    assert_eq!(
        program(&env(&[("PATH", &path), (PROGRAM_PATH_ENV, &own)])),
        Some(root.join("own/antigravity"))
    );
    assert_eq!(program(&env(&[])), None);
}

#[test]
fn the_home_is_private_and_no_link_takes_its_place() {
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().canonicalize().unwrap();
    let made = home(&state).unwrap();
    assert_eq!(made, state.join("antigravity/home"));
    for folder in [state.join("antigravity"), made.clone()] {
        let mode = fs::metadata(&folder).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o700, "{}", folder.display());
        fs::set_permissions(&folder, fs::Permissions::from_mode(0o755)).unwrap();
    }
    // A later call closes it again.
    home(&state).unwrap();
    let mode = fs::metadata(&made).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o700);
    fs::remove_dir(&made).unwrap();
    symlink(&state, &made).unwrap();
    assert!(home(&state).is_err());
}

#[test]
fn the_sign_in_command_names_what_the_node_was_started_with() {
    assert_eq!(
        sign_in_command(
            &env(&[]),
            Path::new("/var/lib/pirc-node"),
            Path::new("/usr/bin/agy"),
            Some(Path::new("/usr/bin/bwrap")),
            "/usr/bin/pirc-node"
        ),
        "env PIRC_STATE_DIR=/var/lib/pirc-node PIRC_ANTIGRAVITY_PATH=/usr/bin/agy \
         /usr/bin/pirc-node antigravity login"
    );
    assert_eq!(
        sign_in_command(
            &env(&[("PIRC_CONFIG_DIR", "/etc/pirc")]),
            Path::new("/Users/me/Library/Application Support/pirc"),
            Path::new("/Users/me/it's/agy"),
            None,
            "/Applications/pirc-node"
        ),
        "env PIRC_STATE_DIR='/Users/me/Library/Application Support/pirc' \
         PIRC_CONFIG_DIR=/etc/pirc PIRC_ANTIGRAVITY_PATH='/Users/me/it'\\''s/agy' \
         /Applications/pirc-node antigravity login"
    );
    // A bwrap of the node's own `PATH`, as a NixOS package has it.
    assert_eq!(
        sign_in_command(
            &env(&[]),
            Path::new("/var/lib/pirc/node"),
            Path::new("/usr/bin/agy"),
            Some(Path::new("/nix/store/x-bubblewrap/bin/bwrap")),
            "/nix/store/y-pirc-node/bin/pirc-node"
        ),
        "env PIRC_STATE_DIR=/var/lib/pirc/node PATH=/nix/store/x-bubblewrap/bin:\"$PATH\" \
         PIRC_ANTIGRAVITY_PATH=/usr/bin/agy /nix/store/y-pirc-node/bin/pirc-node antigravity login"
    );
}

#[test]
fn history_says_which_conversations_run_it() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().display().to_string();
    assert!(!runs(&path));
    let mut store = SessionStore::open(dir.path().into(), "/w").unwrap();
    store
        .append(EntryData::ModelChange {
            provider: PROVIDER.into(),
            model_id: MODEL.into(),
        })
        .unwrap();
    assert!(runs(&path));
    assert!(!crate::claude_code::runs(&path));
    store
        .append(EntryData::ModelChange {
            provider: "fake".into(),
            model_id: "m".into(),
        })
        .unwrap();
    assert!(!runs(&path));
}

#[test]
fn a_settings_folder_the_sandbox_cannot_cover_stops_the_start() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    let work = root.join("project/inner");
    fs::create_dir_all(work.join(".agents/rules")).unwrap();
    for linux in [false, true] {
        assert_eq!(uncovered(&work, linux), None, "{linux}");
    }
    // Settings of a parent: macOS covers them, Linux stops.
    let above = root.join("project/.agents");
    fs::create_dir_all(&above).unwrap();
    fs::write(above.join("hooks.json"), "{}").unwrap();
    assert_eq!(uncovered(&work, false), None);
    assert_eq!(uncovered(&work, true), Some(above));
    // A link leads out of what is covered.
    symlink(&root, work.join(".agent")).unwrap();
    for linux in [false, true] {
        assert_eq!(
            uncovered(&work, linux),
            Some(work.join(".agent")),
            "{linux}"
        );
    }
}

#[test]
fn the_terminal_commands_close_the_keyring() {
    let dir = tempfile::tempdir().unwrap();
    let user = dir.path().canonicalize().unwrap().join("user");
    let kept = user.join("Library/Keychains");
    let secret = if cfg!(target_os = "linux") {
        user.join(".local/share/keyrings/login.keyring")
    } else {
        kept.join("login.keychain-db")
    };
    fs::create_dir_all(secret.parent().unwrap()).unwrap();
    fs::write(&secret, "placeholder").unwrap();
    let profile = keychain_profile(&user);
    assert!(profile.contains(&format!("(subpath \"{}\")", kept.display())));
    assert!(profile.contains("com.apple.SecurityServer"));
    // Seatbelt itself, where it is: the file cannot be read.
    if cfg!(target_os = "macos") {
        let read = |path: &Path| {
            keyring_closed(&user, Path::new("/bin/cat"), &[&path.display().to_string()])
                .unwrap()
                .output()
                .unwrap()
        };
        let other = user.join("plain");
        fs::write(&other, "open").unwrap();
        assert_eq!(read(&other).stdout, b"open");
        let closed = read(&secret);
        assert!(!closed.status.success());
        assert!(closed.stdout.is_empty());
    }
}

#[test]
fn the_terminal_commands_need_the_nodes_state_and_logout_removes_the_sign_in() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    let state = root.join("state");
    let text = |path: &Path| path.display().to_string();
    let (state_text, root_text) = (text(&state), text(&root));
    let vars = env(&[
        ("PIRC_STATE_DIR", &state_text),
        ("PIRC_CONFIG_DIR", &root_text),
        ("HOME", &root_text),
    ]);
    assert!(logout(&vars).unwrap_err().contains("no node state"));
    fs::create_dir(&state).unwrap();
    let token = agy_home::sign_in_file(&home(&state).unwrap());
    fs::create_dir_all(token.parent().unwrap()).unwrap();
    fs::write(&token, "placeholder").unwrap();
    logout(&vars).unwrap();
    assert!(!token.exists());
    logout(&vars).unwrap();
}
