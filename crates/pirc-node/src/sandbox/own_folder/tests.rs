use super::*;
use crate::sandbox::common::test_support;

#[test]
fn the_host_is_closed_but_for_the_system_and_the_tools() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    let (config, env) = test_support::node(&root, &[]);
    let home = text(&root.join("home"));
    for path in ["home/.cargo/bin", "home/.gradle/caches", "work/a", "work/b"] {
        std::fs::create_dir_all(root.join(path)).unwrap();
    }
    let workspace = root.join("work/a");

    let closed = closed(&home, &workspace);
    assert!(closed.contains(&home));
    assert!(closed.contains(&text(&root.join("work"))));
    assert!(!closed.iter().any(|path| path == "/"));
    for system in SYSTEM {
        assert!(!closed.contains(&(*system).to_owned()), "{system}");
    }
    #[cfg(target_os = "macos")]
    for path in ["/Users", "/Volumes"] {
        assert!(closed.contains(&path.to_owned()), "{path}");
    }
    #[cfg(target_os = "linux")]
    for path in ["/home", "/root", "/srv", "/mnt", "/media"] {
        assert!(
            closed.contains(&path.to_owned()) || !Path::new(path).exists(),
            "{path}"
        );
    }

    let open = open(&config, &env, &home);
    assert!(open.contains(&format!("{home}/.cargo")));
    assert!(open.contains(&format!("{home}/.gradle/caches")));
    assert!(!open.contains(&format!("{home}/.gradle")));
    assert!(open.contains(&text(&config.config_dir)));
    // Only what is there.
    assert!(!open.contains(&format!("{home}/.rustup")));
}

/// A program folder in the home folder is opened, the home folder never.
#[test]
fn the_folders_of_path_are_open_unless_they_hold_the_home_folder() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    std::fs::create_dir_all(root.join("home/tools")).unwrap();
    let home = text(&root.join("home"));
    let path = format!("{home}/tools:{home}:{}:relative", text(&root));
    let (config, env) = test_support::node(&root, &[("PATH", &path)]);
    let open = open(&config, &env, &home);
    assert!(open.contains(&format!("{home}/tools")));
    assert!(!open.contains(&home));
    assert!(!open.contains(&text(&root)));
    assert!(!open.contains(&"relative".to_owned()));
}
