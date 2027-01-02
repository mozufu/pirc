use std::fs;
use std::os::unix::fs::symlink;

use super::*;

#[test]
fn the_program_is_the_configured_one_or_the_first_on_path() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    for (name, mode) in [("a/claude", 0o644), ("b/claude", 0o755), ("c/own", 0o755)] {
        let file = root.join(name);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(&file, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(mode)).unwrap();
    }
    let text = |rest: &str| root.join(rest).display().to_string();
    let path = format!("relative:{}:{}", text("a"), text("b"));
    let env = |vars: &[(&str, &str)]| Env::new(vars.iter().copied(), "/");
    assert_eq!(
        program(&env(&[("PATH", &path)])),
        Some(root.join("b/claude"))
    );
    assert_eq!(program(&env(&[("PATH", &text("a"))])), None);
    let own = text("c/own");
    assert_eq!(
        program(&env(&[("PATH", &path), (PROGRAM_PATH_ENV, &own)])),
        Some(root.join("c/own"))
    );
    // A configured path that is not there is not replaced by another.
    let gone = text("gone");
    assert_eq!(
        program(&env(&[("PATH", &path), (PROGRAM_PATH_ENV, &gone)])),
        None
    );
}

#[test]
fn only_the_operators_model_settings_join_the_environment() {
    let env = Env::new(
        [
            ("HOME", "/home/u"),
            ("ANTHROPIC_API_KEY", "key"),
            ("CLAUDE_CODE_OAUTH_TOKEN", "token"),
            ("CLAUDE_CODE_USE_BEDROCK", "1"),
            ("CLAUDE_CONFIG_DIR", "/c"),
            ("OPENAI_API_KEY", "other"),
            ("PIRC_NODE_TOKEN", "secret"),
        ],
        "/",
    );
    let got = environment(&env);
    for name in [
        "ANTHROPIC_API_KEY",
        "CLAUDE_CODE_OAUTH_TOKEN",
        "CLAUDE_CODE_USE_BEDROCK",
        "CLAUDE_CONFIG_DIR",
    ] {
        assert!(got.contains_key(name), "{name}");
    }
    assert!(!got.contains_key("OPENAI_API_KEY"));
    assert!(!got.contains_key("PIRC_NODE_TOKEN"));
}

#[test]
fn the_transcript_directory_is_claude_codes_name_for_the_folder() {
    assert_eq!(
        project_name("/Users/me/My Repo.v2/中_x").as_deref(),
        Some("-Users-me-My-Repo-v2---x")
    );
    assert_eq!(project_name(&"a".repeat(201)), None);

    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    let workspace = root.join("work");
    fs::create_dir(&workspace).unwrap();
    let config = root.join(".claude");
    let made = transcripts(&config, &workspace).unwrap();
    assert_eq!(
        made,
        config
            .join("projects")
            .join(project_name(&workspace.display().to_string()).unwrap())
    );
    assert_eq!(
        fs::metadata(&made).unwrap().permissions().mode() & 0o777,
        0o700
    );
    // A link in its place would open another directory to the sandbox.
    fs::remove_dir(&made).unwrap();
    fs::create_dir(root.join("elsewhere")).unwrap();
    symlink(root.join("elsewhere"), &made).unwrap();
    assert!(transcripts(&config, &workspace).is_err());
}

#[test]
fn repository_instructions_are_fenced_and_never_followed_elsewhere() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("work");
    fs::create_dir(&root).unwrap();
    assert_eq!(instructions(&root), None);
    let secret = dir.path().join("secret");
    fs::write(&secret, "private").unwrap();
    // A link or a second name planted by a session brings nothing in.
    symlink(&secret, root.join("AGENTS.md")).unwrap();
    fs::hard_link(&secret, root.join("CLAUDE.md")).unwrap();
    assert_eq!(instructions(&root), None);
    for name in ["AGENTS.md", "CLAUDE.md"] {
        fs::remove_file(root.join(name)).unwrap();
    }
    fs::write(root.join("AGENTS.md"), "Use tabs.").unwrap();
    fs::write(root.join("CLAUDE.md"), "x".repeat(70_000)).unwrap();
    let text = instructions(&root).unwrap();
    assert!(text.contains("repository's content"));
    assert!(text.contains("<repository-file name=\"AGENTS.md\">\nUse tabs.\n</repository-file>"));
    assert!(text.contains("[The rest of this file is left out.]"));
    assert!(text.len() < 70_000);
}

#[test]
fn the_language_of_the_user_comes_before_the_repository_and_is_not_part_of_it() {
    use crate::external::with_language;
    use pirc_protocol::ReplyLanguage::{Conversation, TraditionalChinese};
    let files = || Some("The following files are from the repository.".to_owned());
    assert_eq!(with_language(Conversation, None), None);
    assert_eq!(with_language(Conversation, files()), files());
    let alone = with_language(TraditionalChinese, None).unwrap();
    assert!(alone.starts_with("Write to the user in Traditional Chinese"));
    assert_eq!(
        with_language(TraditionalChinese, files()).unwrap(),
        format!("{alone}\n\n{}", files().unwrap())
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
    store
        .append(EntryData::ModelChange {
            provider: "fake".into(),
            model_id: "m".into(),
        })
        .unwrap();
    assert!(!runs(&path));
}
