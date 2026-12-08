//! The `pirc-release-info check` command that `scripts/release-info.ts` runs.

use std::path::{Path, PathBuf};
use std::process::{Command, Output};

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/release-info")
}

fn run(args: &[&Path]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_pirc-release-info"))
        .arg("check")
        .args(args)
        .output()
        .unwrap()
}

fn scratch(file: &str, text: &str) -> PathBuf {
    let dir = PathBuf::from(env!("CARGO_TARGET_TMPDIR"));
    let path = dir.join(file);
    std::fs::write(&path, text).unwrap();
    path
}

#[test]
fn accepts_a_valid_index_and_its_release_file() {
    let index = fixtures().join("index/valid.json");
    let file = fixtures().join("release/valid.json");
    let output = run(&[&index, &file]);
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let stdout = String::from_utf8_lossy(&output.stdout);
    assert!(stdout.contains("2 releases, 2 advisories"), "{stdout}");
}

#[test]
fn refuses_a_release_file_the_index_does_not_list() {
    let index = scratch(
        "cli-empty.json",
        r#"{"format":1,"updatedAt":"2026-12-20T08:00:00Z","releases":[],"advisories":[]}"#,
    );
    let file = fixtures().join("release/valid.json");
    let output = run(&[&index, &file]);
    assert_eq!(output.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&output.stderr).contains("is not listed"));
}

#[test]
fn refuses_a_malformed_index_with_a_readable_reason() {
    let index = scratch("cli-bad.json", r#"{"format":2}"#);
    let output = run(&[&index]);
    assert_eq!(output.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&output.stderr).contains("unsupported_format"));
}

#[test]
fn flags_unknown_values_unless_told_to_allow_them() {
    let text = std::fs::read_to_string(fixtures().join("index/valid.json"))
        .unwrap()
        .replace("\"bug\"", "\"legal\"");
    let index = scratch("cli-unknown.json", &text);
    let refused = run(&[&index]);
    assert_eq!(refused.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&refused.stderr).contains("does not know"));
    let allowed = run(&[Path::new("--allow-unknown"), &index]);
    assert!(allowed.status.success());
}

#[test]
fn a_missing_file_and_a_missing_command_are_errors() {
    let missing = run(&[Path::new("/nonexistent/index.json")]);
    assert_eq!(missing.status.code(), Some(1));
    let usage = Command::new(env!("CARGO_BIN_EXE_pirc-release-info"))
        .output()
        .unwrap();
    assert_eq!(usage.status.code(), Some(2));
}
