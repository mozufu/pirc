//! What a Claude Code conversation's sandbox opens, under bubblewrap: a
//! shell stands in for the adapter and for an agent over the same node
//! layout. Skipped, with a message, where `bwrap` is not on `PATH`.

#![cfg(target_os = "linux")]

mod sandbox_linux_support;

use std::fs;
use std::os::unix::fs::PermissionsExt as _;

use pirc_node::sandbox::claude::ClaudeAccess;
use pirc_node::sandbox::{Prepared, Sandbox as _};

use sandbox_linux_support::{Fixture, fixture, path, run};

/// What a script tries in the configuration directory `$claude`: each line
/// of the report is something that worked. Its attempts on the sign-in are
/// judged by the file on the host: where the path is hidden, a write may
/// succeed into what hides it.
const PROBE: &str = r#"
if [ "$(cat "$claude/.credentials.json" 2>/dev/null)" = test-sign-in ]; then echo signin=read; fi
(echo changed >> "$claude/.credentials.json") 2>/dev/null
(rm "$claude/.credentials.json") 2>/dev/null
if (echo x > "$claude/projects/-workspace/t.jsonl") 2>/dev/null; then echo transcripts=written; fi
if (echo x > "$claude/projects/-other/t.jsonl") 2>/dev/null; then echo other-project=written; fi
if (echo x > "$claude/settings.json") 2>/dev/null; then echo settings=written; fi
"#;

/// The layout with a sign-in and two projects, and `agent_command` as a
/// shell that takes the subcommand the node passes.
fn signed_in(name: &str) -> Option<Fixture> {
    let mut f = fixture(name)?;
    for dir in [
        "home/.claude/projects/-workspace",
        "home/.claude/projects/-other",
        "bin",
    ] {
        fs::create_dir_all(f.root.join(dir)).unwrap();
    }
    fs::write(
        f.root.join("home/.claude/.credentials.json"),
        "test-sign-in",
    )
    .unwrap();
    let shell = f.root.join("bin/agent.sh");
    fs::write(&shell, "#!/bin/sh\nshift\nexec /bin/sh \"$@\"\n").unwrap();
    fs::set_permissions(&shell, fs::Permissions::from_mode(0o755)).unwrap();
    f.config.agent_command = shell.display().to_string();
    f.config.agent_args = vec!["agent".to_owned()];
    Some(f)
}

async fn report(f: &Fixture, prepared: Prepared) -> String {
    let workspace = f.root.join("workspace");
    // The shell has the environment of the test, so no `$HOME`.
    let claude = path(&f.root, "home/.claude");
    let script = format!("claude='{claude}'; ({PROBE}) > report");
    assert_eq!(run(&prepared, &["-c", &script], &workspace).await, 0);
    prepared.cleanup();
    assert_eq!(
        fs::read_to_string(path(&f.root, "home/.claude/.credentials.json")).unwrap(),
        "test-sign-in"
    );
    let report = fs::read_to_string(workspace.join("report")).unwrap();
    fs::remove_file(workspace.join("report")).unwrap();
    report
}

#[tokio::test]
async fn only_a_claude_code_conversation_reads_the_sign_in_and_writes_its_transcripts() {
    let Some(f) = signed_in("claude") else {
        return;
    };
    let sandbox = f.native(f.config.clone(), &std::env::var("PATH").unwrap());
    let access = ClaudeAccess {
        credentials: f.root.join("home/.claude/.credentials.json"),
        transcripts: Some(f.root.join("home/.claude/projects/-workspace")),
    };

    let agent = sandbox.prepare(f.input("pi_agent", None)).await.unwrap();
    assert_eq!(report(&f, agent).await, "");

    let claude = sandbox
        .prepare_claude(f.input("pi_claude", None), access, Vec::new())
        .await
        .unwrap();
    assert_eq!(
        report(&f, claude).await,
        "signin=read\ntranscripts=written\n"
    );

    // Preparing one conversation opened nothing for the next.
    let agent = sandbox.prepare(f.input("pi_after", None)).await.unwrap();
    assert_eq!(report(&f, agent).await, "");
}
