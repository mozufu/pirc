//! What an Antigravity conversation's sandbox changes, under bubblewrap: a
//! shell stands in for the adapter and for an agent over the same node
//! layout. Skipped, with a message, where `bwrap` is not on `PATH`.

#![cfg(target_os = "linux")]

mod sandbox_linux_support;

use std::fs;
use std::os::unix::fs::PermissionsExt as _;

use pirc_node::sandbox::antigravity::{AntigravityAccess, HOSTS, settings_folders};
use pirc_node::sandbox::{Prepared, Sandbox as _};

use sandbox_linux_support::{Fixture, fixture, path, run};

/// What a script tries in the layout at `$root`: each line of the report is
/// something that worked. Writes are judged on the host where the path is
/// hidden, since a write may succeed into what hides it.
const PROBE: &str = r#"
h="$root/state/antigravity/home"
if [ "$(cat "$h/kept" 2>/dev/null)" = mine ]; then echo home=read; fi
(echo new > "$h/written") 2>/dev/null
if [ "$(cat "$root/home/.local/share/keyrings/login.keyring" 2>/dev/null)" = secret ]; then echo keyring=read; fi
(echo x > "$root/home/.local/share/keyrings/login.keyring") 2>/dev/null
if [ "$(cat "$root/home/.gemini/settings.json" 2>/dev/null)" = mine ]; then echo gemini=read; fi
(echo x > "$root/home/.gemini/settings.json") 2>/dev/null
if [ "$(cat "$root/workspace/.agents/rules" 2>/dev/null)" = rules ]; then echo project=read; fi
(echo x > "$root/workspace/.agents/hooks.json") 2>/dev/null
if [ "$(cat "$root/workspace/_agents/rules" 2>/dev/null)" = rules ]; then echo other=read; fi
(echo x > "$root/workspace/_agents/hooks.json") 2>/dev/null
true
"#;

/// The layout with a home for the program, a keyring, the user's own
/// `~/.gemini` and a project settings folder without settings, and
/// `agent_command` as a shell that takes the subcommand the node passes.
fn laid_out(name: &str) -> Option<Fixture> {
    let mut f = fixture(name)?;
    for dir in [
        "home/.local/share/keyrings",
        "home/.gemini",
        "workspace/.agents",
        "workspace/_agents",
        "bin",
    ] {
        fs::create_dir_all(f.root.join(dir)).unwrap();
    }
    let home = pirc_node::antigravity::home(&f.config.state_dir).unwrap();
    fs::write(home.join("kept"), "mine").unwrap();
    fs::write(
        f.root.join("home/.local/share/keyrings/login.keyring"),
        "secret",
    )
    .unwrap();
    fs::write(f.root.join("home/.gemini/settings.json"), "mine").unwrap();
    fs::write(f.root.join("workspace/.agents/rules"), "rules").unwrap();
    fs::write(f.root.join("workspace/_agents/rules"), "rules").unwrap();
    let shell = f.root.join("bin/agent.sh");
    fs::write(&shell, "#!/bin/sh\nshift\nexec /bin/sh \"$@\"\n").unwrap();
    fs::set_permissions(&shell, fs::Permissions::from_mode(0o755)).unwrap();
    f.config.agent_command = shell.display().to_string();
    f.config.agent_args = vec!["agent".to_owned()];
    Some(f)
}

/// What the probe could do, and whether it left a new file in the home.
async fn report(f: &Fixture, prepared: Prepared) -> (String, bool) {
    let workspace = f.root.join("workspace");
    let root = f.root.display().to_string();
    let script = format!("root='{root}'; ({PROBE}) > report");
    assert_eq!(run(&prepared, &["-c", &script], &workspace).await, 0);
    prepared.cleanup();
    for (file, kept) in [
        ("home/.local/share/keyrings/login.keyring", "secret"),
        ("home/.gemini/settings.json", "mine"),
    ] {
        assert_eq!(fs::read_to_string(path(&f.root, file)).unwrap(), kept);
    }
    let report = fs::read_to_string(workspace.join("report")).unwrap();
    fs::remove_file(workspace.join("report")).unwrap();
    let written = f.root.join("state/antigravity/home/written");
    let wrote = written.exists();
    let _ = fs::remove_file(written);
    (report, wrote)
}

#[tokio::test]
async fn only_an_antigravity_conversation_has_its_home_and_no_keyring_or_project_settings() {
    let Some(f) = laid_out("antigravity") else {
        return;
    };
    let sandbox = f.native(f.config.clone(), &std::env::var("PATH").unwrap());
    let workspace = f.root.join("workspace").canonicalize().unwrap();
    let access = AntigravityAccess {
        home: f.root.join("state/antigravity/home"),
        covered: settings_folders(&workspace),
        program: None,
    };

    let agent = sandbox.prepare(f.input("pi_agent", None)).await.unwrap();
    let (said, wrote) = report(&f, agent).await;
    assert!(!said.contains("home=read") && !wrote, "{said}");
    // An ordinary agent may write in the project.
    let _ = fs::remove_file(f.root.join("workspace/.agents/hooks.json"));
    let _ = fs::remove_file(f.root.join("workspace/_agents/hooks.json"));

    let antigravity = sandbox
        .prepare_antigravity(f.input("pi_agy", None), access, Vec::new())
        .await
        .unwrap();
    for host in HOSTS {
        let allowed = &antigravity.policy.network.allowed_domains;
        assert!(allowed.iter().any(|domain| domain == host), "{host}");
    }
    assert_eq!(
        report(&f, antigravity).await,
        ("home=read\n".to_owned(), true)
    );
    // Nothing was added to the project, above it or in it.
    assert!(!f.root.join("workspace/.agent").exists());
    assert!(!f.root.join(".agents").exists());
    assert!(!f.root.join("workspace/.agents/hooks.json").exists());
    assert!(!f.root.join("workspace/_agents/hooks.json").exists());

    // Preparing one conversation opened nothing for the next.
    let agent = sandbox.prepare(f.input("pi_after", None)).await.unwrap();
    let (said, wrote) = report(&f, agent).await;
    assert!(!said.contains("home=read") && !wrote, "{said}");
}
