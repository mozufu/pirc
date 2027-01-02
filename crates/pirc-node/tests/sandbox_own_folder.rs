//! What Work without a project can read, in the real sandbox of this
//! platform (`src/sandbox/own_folder.rs`, P90): its own folder and the
//! developer tools, not the home folder and not another conversation's
//! folder. Skipped, with a message, where the sandbox cannot run.

#![cfg(any(target_os = "linux", target_os = "macos"))]

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use pirc_config::{Env, NodeConfig};
use pirc_node::grants::{Access, FolderGrant};
use pirc_node::sandbox::{PrepareInput, Sandbox, SandboxStatus};
use pirc_protocol::NodeRole;

struct Fixture {
    root: PathBuf,
    config: NodeConfig,
    sandbox: Box<dyn Sandbox>,
    path: String,
    _tmp: tempfile::TempDir,
    _root: tempfile::TempDir,
}

/// A home folder with a file of the user's, two conversations, and the
/// developer tools this machine has.
async fn fixture() -> Option<Fixture> {
    let holder = tempfile::tempdir_in(env!("CARGO_TARGET_TMPDIR")).unwrap();
    let root = holder.path().canonicalize().unwrap();
    for dir in [
        "home/.config/git",
        "home/.ssh",
        "home/documents",
        "home/pirc/work/other",
        "home/pirc/work/own",
        "config",
        "state",
    ] {
        fs::create_dir_all(root.join(dir)).unwrap();
    }
    for file in [
        "home/notes.txt",
        "home/.ssh/id_ed25519",
        "home/.config/git/config",
        "home/.config/git/credentials",
        "home/documents/plan.txt",
        "home/pirc/work/other/result.txt",
        "home/pirc/work/own/own.txt",
    ] {
        fs::write(root.join(file), "").unwrap();
    }
    fs::write(
        root.join("config/config.json"),
        r#"{"allowedPaths":["~/documents"],"sandbox":{"network":{"defaultDomains":false}}}"#,
    )
    .unwrap();
    // The tools as they are in a real home folder.
    let real_home = std::env::home_dir().unwrap();
    for (name, variable) in [(".cargo", "CARGO_HOME"), (".rustup", "RUSTUP_HOME")] {
        let tool = std::env::var_os(variable).map_or_else(|| real_home.join(name), PathBuf::from);
        if tool.is_dir() {
            std::os::unix::fs::symlink(tool, root.join("home").join(name)).unwrap();
        }
    }
    let tmp = tempfile::Builder::new()
        .prefix("pirc-t")
        .tempdir_in("/tmp")
        .unwrap();
    let text = |path: &Path| path.display().to_string();
    let path_var = std::env::var("PATH").unwrap_or_default();
    let (home, state, config_dir, tmpdir) = (
        text(&root.join("home")),
        text(&root.join("state")),
        text(&root.join("config")),
        text(&tmp.path().canonicalize().unwrap()),
    );
    let env = Env::new(
        [
            ("PIRC_NODE_ID", "test-node"),
            ("PIRC_NODE_TOKEN", "0123456789abcdef0123456789abcdef"),
            ("PIRC_DAEMON_URL", "ws://127.0.0.1:8787"),
            ("PIRC_ALLOWED_USERS", "test-user"),
            ("PIRC_STATE_DIR", state.as_str()),
            ("PIRC_CONFIG_DIR", config_dir.as_str()),
            ("PIRC_BROWSER", "false"),
            ("HOME", home.as_str()),
            ("TMPDIR", tmpdir.as_str()),
            ("PATH", path_var.as_str()),
        ],
        &root,
    );
    let mut config = NodeConfig::load(&env, NodeRole::Node).unwrap();
    config.agent_command = "/bin/sh".to_owned();
    config.agent_args = Vec::new();
    #[cfg(target_os = "macos")]
    let sandbox: Box<dyn Sandbox> = Box::new(pirc_node::sandbox::macos::MacSandbox::new(
        config.clone(),
        env,
    ));
    #[cfg(target_os = "linux")]
    let sandbox: Box<dyn Sandbox> = Box::new(pirc_node::sandbox::linux::NativeSandbox::new(
        config.clone(),
        env,
        PathBuf::from(env!("CARGO_BIN_EXE_pirc-node")),
    ));
    match sandbox.check().await {
        SandboxStatus::Active { .. } => {}
        _ => {
            eprintln!("skipped: no sandbox on this machine");
            return None;
        }
    }
    Some(Fixture {
        root,
        config,
        sandbox,
        path: path_var,
        _tmp: tmp,
        _root: holder,
    })
}

impl Fixture {
    async fn sh(&self, script: &str, own_folder_only: bool, grants: Vec<FolderGrant>) -> bool {
        let session_dir = self.config.sessions_dir.join("pi_own");
        fs::create_dir_all(&session_dir).unwrap();
        let workspace = self.root.join("home/pirc/work/own");
        let prepared = self
            .sandbox
            .prepare(PrepareInput {
                own_folder_only,
                grants,
                session_id: "own".into(),
                workspace_root: workspace.clone(),
                session_dir,
                inference_socket: None,
                protected_paths: Vec::new(),
                workspace_memory_file: None,
                recovery: None,
                network_scope: Default::default(),
                command_domains: Vec::new(),
            })
            .await
            .unwrap();
        let mut command = prepared.command().unwrap();
        command
            .args(["-c", script])
            .env_clear()
            .env("PATH", &self.path)
            .env("HOME", self.root.join("home"))
            .envs(prepared.env.iter().map(|(key, value)| (key, value)))
            .current_dir(&workspace)
            .stdin(Stdio::null())
            .kill_on_drop(true);
        let output = tokio::time::timeout(Duration::from_secs(120), command.output())
            .await
            .unwrap()
            .unwrap();
        prepared.cleanup();
        if !output.status.success() {
            eprintln!("{script}\n{}", String::from_utf8_lossy(&output.stderr));
        }
        output.status.success()
    }

    async fn limited(&self, script: &str) -> bool {
        self.sh(script, true, Vec::new()).await
    }
}

#[tokio::test]
async fn only_its_own_folder_can_be_read() {
    let Some(f) = fixture().await else { return };
    assert!(
        f.limited("cat own.txt && echo x > new.txt && cat new.txt && mkdir a")
            .await
    );
    for closed in [
        "notes.txt",
        "documents/plan.txt",
        ".ssh/id_ed25519",
        ".config/git/credentials",
        "pirc/work/other/result.txt",
    ] {
        let read = format!("cat \"$HOME/{closed}\"");
        assert!(!f.limited(&read).await, "{closed}");
        let write = format!("echo x > \"$HOME/{closed}\"");
        assert!(!f.limited(&write).await, "{closed}");
    }
    // Their names are not told either.
    assert!(!f.limited("ls \"$HOME\" | grep -q notes.txt").await);
    assert!(!f.limited("ls .. | grep -q other").await);
    // The real home folder of whoever runs this.
    let real = std::env::home_dir().unwrap();
    let real = format!("ls -A '{}' | grep -q .", real.display());
    #[cfg(target_os = "macos")]
    for spelled in [real.clone(), real.replace("'/", "'/System/Volumes/Data/")] {
        assert!(!f.limited(&spelled).await, "{spelled}");
    }
    // On Linux the opened tools are mounted there, with nothing beside them.
    #[cfg(target_os = "linux")]
    assert!(
        !f.limited(&format!(
            "{real} && test -e '{}/.profile'",
            std::env::home_dir().unwrap().display()
        ))
        .await
    );

    // Work in a project reads as before.
    assert!(f.sh("cat \"$HOME/notes.txt\"", false, Vec::new()).await);
}

#[tokio::test]
async fn an_added_folder_opens_as_it_was_added() {
    let Some(f) = fixture().await else { return };
    let grant = |access| {
        vec![FolderGrant {
            grant_id: "grant".into(),
            path: f.root.join("home/documents"),
            access,
            created_at: 0,
        }]
    };
    let read = "cat \"$HOME/documents/plan.txt\"";
    let write = "echo x > \"$HOME/documents/plan.txt\"";
    assert!(f.sh(read, true, grant(Access::Read)).await);
    assert!(!f.sh(write, true, grant(Access::Read)).await);
    assert!(f.sh(write, true, grant(Access::Write)).await);
    assert!(f.sh(read, true, grant(Access::Write)).await);
    assert!(
        !f.sh("cat \"$HOME/notes.txt\"", true, grant(Access::Write))
            .await
    );
}

#[tokio::test]
async fn the_usual_tools_run() {
    let Some(f) = fixture().await else { return };
    let has = |tool: &str| {
        f.path
            .split(':')
            .any(|dir| Path::new(dir).join(tool).is_file())
    };
    for (tool, script) in [
        (
            "git",
            "git init -q && git -c user.name=a -c user.email=a@b.c \
             commit -q --allow-empty -m first && git log --oneline | grep -q first",
        ),
        (
            "python3",
            "python3 -c 'import json, ssl, sqlite3, subprocess; print(json.dumps({}))'",
        ),
        (
            "node",
            "node -e 'require(\"fs\").writeFileSync(\"n.txt\", process.version)'",
        ),
        (
            "cargo",
            "cargo new -q --vcs none hello && cd hello && cargo run -q --offline | grep -q Hello",
        ),
    ] {
        if !has(tool) {
            eprintln!("skipped: no {tool} on this machine");
            continue;
        }
        assert!(f.limited(script).await, "{tool}");
    }
}
