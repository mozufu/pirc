//! A recovery reads the whole current workspace, so the letter case of
//! a directory name must not decide whether recovery is available.
//!
//! Every case drives the product's `Journal` and `RecoveryFactory`; only the
//! name of one unrelated directory differs between the cases.
use std::collections::BTreeMap;
use std::fs;
use std::path::PathBuf;
use std::sync::Arc;

use pirc_node::checkpoints::recovery::{CopyLimits, PrepareRequest, RecoveryFactory, Selection};
use pirc_node::checkpoints::{Journal, Limits, Scope};
use pirc_node::sandbox::unavailable::UnavailableSandbox;
use pirc_policy::PathPolicy;

/// Record one agent write to `captured`, then recover it in a workspace that
/// also holds `extra` files. Returns every file of the recovery workspace.
async fn recover(
    captured: &str,
    extra: &[&str],
) -> Result<(String, BTreeMap<String, Vec<u8>>), String> {
    let dir = tempfile::tempdir().unwrap();
    let base = dir.path().canonicalize().unwrap();
    let root = base.join("source");
    let write = |path: &str, bytes: &[u8]| {
        let path = root.join(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, bytes).unwrap();
    };
    for path in extra {
        write(path, b"user file\n");
    }
    write(captured, b"before\n");
    let scope = Scope {
        node: "n".into(),
        owner: "o".into(),
        workspace: "w".into(),
        session: "s".into(),
        epoch: 1,
        run: "r".into(),
        root: root.clone(),
        device: 0,
        inode: 0,
        policy: PathPolicy {
            allow_write: vec![root.to_string_lossy().into_owned()],
            ..Default::default()
        },
    }
    .bind_root()
    .unwrap();
    let journal = Arc::new(Journal::open(&base.join("state"), Limits::default()).unwrap());
    let operation = journal
        .begin(&scope, &root.join(captured), "write", None)
        .unwrap();
    write(captured, b"agent\n");
    journal.finish(&scope, &operation, true).unwrap();
    journal.seal("s", 1, Some("r"), false).unwrap();
    // The evidence itself is complete whatever the directory is called.
    let info = journal.info(&scope).unwrap().unwrap();
    assert_eq!(info.state, "observational");
    assert_eq!(journal.operations(&scope).unwrap()[0].state, "observed");

    let factory = RecoveryFactory::new(
        journal,
        CopyLimits {
            free_reserve: 0,
            ..CopyLimits::default()
        },
    )
    .unwrap();
    let sandbox = UnavailableSandbox::new("not used: the source is not a Git repository");
    let env = BTreeMap::new();
    let selection = Selection {
        operations: vec![operation],
        review_observational: true,
    };
    let preview = factory
        .preview(scope.clone(), selection.clone(), &sandbox, &env)
        .await
        .map_err(|error| format!("preview: {error}"))?;
    let job = factory
        .prepare(
            scope,
            PrepareRequest {
                version: 1,
                key: "k1".into(),
                preview_revision: preview.revision,
                selection,
            },
            &sandbox,
            &env,
        )
        .await
        .map_err(|error| format!("prepare: {error}"))?;
    let mut files = BTreeMap::new();
    if let Some(output) = &job.output {
        let mut pending = vec![PathBuf::new()];
        while let Some(at) = pending.pop() {
            for entry in fs::read_dir(output.join(&at)).unwrap() {
                let entry = entry.unwrap();
                let path = at.join(entry.file_name());
                if entry.file_type().unwrap().is_dir() {
                    pending.push(path);
                } else {
                    files.insert(
                        path.to_string_lossy().into_owned(),
                        fs::read(entry.path()).unwrap(),
                    );
                }
            }
        }
    }
    Ok((job.state, files))
}

fn expected(captured: &str, extra: &[&str]) -> (String, BTreeMap<String, Vec<u8>>) {
    let mut files: BTreeMap<_, _> = extra
        .iter()
        .map(|path| (path.to_string(), b"user file\n".to_vec()))
        .collect();
    files.insert(captured.into(), b"before\n".to_vec());
    ("ready".into(), files)
}

/// Control: the same workspace with a lowercase directory name.
#[tokio::test]
async fn control_lowercase_directory_is_recovered() {
    let extra = ["docs/notes.txt"];
    assert_eq!(
        recover("main.txt", &extra).await,
        Ok(expected("main.txt", &extra))
    );
}

/// Control: an uppercase letter in a file name only.
#[tokio::test]
async fn control_uppercase_file_name_is_recovered() {
    let extra = ["docs/README.txt"];
    assert_eq!(
        recover("main.txt", &extra).await,
        Ok(expected("main.txt", &extra))
    );
}

#[tokio::test]
async fn uppercase_directory_is_recovered() {
    let extra = ["Docs/notes.txt"];
    assert_eq!(
        recover("main.txt", &extra).await,
        Ok(expected("main.txt", &extra))
    );
}

/// The agent's own change sits below the uppercase directory: capture accepted
/// it as evidence, so recovery has to be able to use it.
#[tokio::test]
async fn change_below_an_uppercase_directory_is_recovered() {
    assert_eq!(
        recover("src/Components/button.txt", &[]).await,
        Ok(expected("src/Components/button.txt", &[]))
    );
}

fn file_system_ignores_case() -> bool {
    let dir = tempfile::tempdir().unwrap();
    fs::create_dir(dir.path().join("Docs")).unwrap();
    dir.path().join("docs").exists()
}

/// Both spellings exist (valid on a case-sensitive file system).
#[tokio::test]
async fn directories_that_differ_only_in_case_are_recovered() {
    let extra = ["Docs/notes.txt", "docs/notes.txt"];
    // Exercise both writes even when the OS aliases the second to the first.
    let on_disk = if file_system_ignores_case() {
        &extra[..1]
    } else {
        &extra[..]
    };
    assert_eq!(
        recover("main.txt", &extra).await,
        Ok(expected("main.txt", on_disk))
    );
}

/// Two files written under the two spellings. Where the file system ignores
/// case they share the directory which was made first.
#[tokio::test]
async fn files_written_under_either_spelling_are_recovered() {
    let extra = ["Docs/notes.txt", "docs/more.txt"];
    let on_disk = if file_system_ignores_case() {
        ["Docs/notes.txt", "Docs/more.txt"]
    } else {
        extra
    };
    assert_eq!(
        recover("main.txt", &extra).await,
        Ok(expected("main.txt", &on_disk))
    );
}
