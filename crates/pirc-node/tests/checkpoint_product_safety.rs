//! The safety rules of checkpoint recovery, held against the product's
//! `Journal` and `RecoveryFactory`. All source edits and Git operations below
//! target disposable fixtures only. The rules which need a writer in the middle
//! of a copy are in `src/checkpoints/recovery/safety_tests.rs`.

use std::collections::BTreeMap;
use std::fs;
use std::os::unix::fs::{MetadataExt, PermissionsExt, symlink};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Arc;

use pirc_node::checkpoints::recovery::{
    CopyLimits, Job, PrepareRequest, Preview, RecoveryFactory, Selection,
};
use pirc_node::checkpoints::{Journal, Limits, Scope};
use pirc_node::error::ApiResult;
use pirc_node::sandbox::{
    BoxFuture, PrepareInput, Prepared, ReadonlyInput, Sandbox, SandboxStatus,
};
use pirc_policy::PathPolicy;
use tempfile::TempDir;

// Forwards the read-only eligibility listing of owned Git fixtures; nothing
// else may be launched.
struct FixtureSandbox;
impl Sandbox for FixtureSandbox {
    fn check(&self) -> BoxFuture<'_, SandboxStatus> {
        Box::pin(async {
            SandboxStatus::Active {
                description: "fixture".into(),
            }
        })
    }
    fn prepare(&self, _: PrepareInput) -> BoxFuture<'_, ApiResult<Prepared>> {
        panic!("no live agent launch authorized by preparation")
    }
    fn prepare_readonly(&self, input: ReadonlyInput) -> BoxFuture<'_, ApiResult<Prepared>> {
        Box::pin(async move {
            Ok(Prepared::new(
                PathBuf::from(&input.command[0]),
                input.command[1..].to_vec(),
                vec![],
                Default::default(),
                vec![],
                None,
                || {},
            ))
        })
    }
}

struct Fixture {
    dir: TempDir,
    state: PathBuf,
    scope: Scope,
    journal: Arc<Journal>,
    factory: RecoveryFactory,
}

fn copy_limits() -> CopyLimits {
    CopyLimits {
        bytes: 1024 * 1024,
        node_bytes: 8 * 1024 * 1024,
        entries: 1000,
        free_reserve: 0,
    }
}

impl Fixture {
    fn new() -> Self {
        Self::with_limits(Limits::default())
    }

    fn with_limits(limits: Limits) -> Self {
        let dir = tempfile::tempdir().unwrap();
        let base = dir.path().canonicalize().unwrap();
        let state = base.join("state");
        let root = base.join("source");
        fs::create_dir(&root).unwrap();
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
        let journal = Arc::new(Journal::open(&state, limits).unwrap());
        let factory = RecoveryFactory::new(journal.clone(), copy_limits()).unwrap();
        Self {
            dir,
            state,
            scope,
            journal,
            factory,
        }
    }

    fn path(&self, path: &str) -> PathBuf {
        self.scope.root.join(path)
    }

    fn write(&self, path: &str, bytes: impl AsRef<[u8]>) {
        let path = self.path(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, bytes).unwrap();
    }

    fn mode(&self, path: &str, mode: u32) {
        fs::set_permissions(self.path(path), fs::Permissions::from_mode(mode)).unwrap();
    }

    /// One recorded agent write: whatever `change` does between the journal's
    /// two observations of `path`.
    fn record(&self, path: &str, change: impl FnOnce()) -> String {
        let id = self
            .journal
            .begin(&self.scope, &self.path(path), "write", None)
            .unwrap();
        change();
        self.journal.finish(&self.scope, &id, true).unwrap();
        id
    }

    fn agent_writes(&self, path: &str, bytes: impl AsRef<[u8]>) -> String {
        self.record(path, || self.write(path, bytes))
    }

    fn seal(&self) {
        self.journal.seal("s", 1, Some("r"), false).unwrap();
    }

    async fn preview(
        &self,
        factory: &RecoveryFactory,
        operations: Vec<String>,
    ) -> Result<Preview, String> {
        let selection = Selection {
            operations,
            review_observational: true,
        };
        factory
            .preview(
                self.scope.clone(),
                selection,
                &FixtureSandbox,
                &BTreeMap::new(),
            )
            .await
    }

    /// A reviewed recovery, which never changes the source.
    async fn recover(&self, operations: &[&String]) -> Job {
        let operations: Vec<String> = operations.iter().map(|id| (*id).clone()).collect();
        let source = tree(&self.scope.root);
        let preview = self
            .preview(&self.factory, operations.clone())
            .await
            .unwrap();
        let request = PrepareRequest {
            version: 1,
            key: "one".into(),
            preview_revision: preview.revision,
            selection: Selection {
                operations,
                review_observational: true,
            },
        };
        let job = self
            .factory
            .prepare(
                self.scope.clone(),
                request,
                &FixtureSandbox,
                &BTreeMap::new(),
            )
            .await
            .unwrap();
        assert_eq!(
            tree(&self.scope.root),
            source,
            "preparation must not change source"
        );
        assert_eq!(job.state, "ready");
        job
    }

    fn copies(&self) -> usize {
        fs::read_dir(self.state.join("checkpoints/workspaces")).map_or(0, |entries| entries.count())
    }

    fn sql(&self, sql: &str) -> i64 {
        rusqlite::Connection::open(self.state.join("checkpoints/index.sqlite"))
            .unwrap()
            .query_row(sql, [], |row| row.get(0))
            .unwrap()
    }

    fn git(&self, args: &[&str]) {
        let output = Command::new("git")
            .current_dir(&self.scope.root)
            .env_remove("GIT_DIR")
            .env_remove("GIT_WORK_TREE")
            .env_remove("GIT_INDEX_FILE")
            .env("HOME", self.dir.path())
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .args([
                "-c",
                "core.hooksPath=/dev/null",
                "-c",
                "commit.gpgsign=false",
                "-c",
                "user.name=Checkpoint fixture",
                "-c",
                "user.email=test@example.invalid",
            ])
            .args(args)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "{}",
            String::from_utf8_lossy(&output.stderr)
        );
    }
}

/// Every file and link below `root`; a link is not followed.
fn tree(root: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
    fn walk(root: &Path, dir: &Path, out: &mut BTreeMap<PathBuf, Vec<u8>>) {
        for entry in fs::read_dir(dir).unwrap() {
            let path = entry.unwrap().path();
            let kind = fs::symlink_metadata(&path).unwrap().file_type();
            let name = path.strip_prefix(root).unwrap().to_owned();
            if kind.is_dir() {
                walk(root, &path, out);
            } else if kind.is_symlink() {
                let target = fs::read_link(&path).unwrap();
                out.insert(name, target.into_os_string().into_encoded_bytes());
            } else {
                out.insert(name, fs::read(&path).unwrap());
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(root, root, &mut out);
    out
}

fn output(job: &Job, path: &str) -> PathBuf {
    job.output.as_ref().unwrap().join(path)
}

fn read(job: &Job, path: &str) -> Vec<u8> {
    fs::read(output(job, path)).unwrap()
}

fn status<'a>(job: &'a Job, path: &str) -> &'a str {
    let result = job.manifest.paths.iter().find(|result| result.path == path);
    &result.unwrap().status
}

// Separate hunks with enough stable context that the merge algorithm can
// distinguish them; adjacent/ambiguous changes must remain conflicts.
const BASE: &str =
    "user dirty baseline\nA = old\nkeep 1\nkeep 2\nkeep 3\nkeep 4\nkeep 5\nB = old\n";

#[tokio::test]
async fn dirty_staged_unstaged_and_untracked_user_bytes_survive() {
    let f = Fixture::new();
    f.git(&["init", "--quiet"]);
    f.write("main.txt", "committed\n");
    f.git(&["add", "main.txt"]);
    f.git(&["commit", "--quiet", "-m", "fixture"]);
    f.write("main.txt", "user staged\n");
    f.git(&["add", "main.txt"]);
    f.write("main.txt", BASE);
    f.write("user-untracked.txt", "my draft\r\n");
    let op = f.agent_writes("main.txt", BASE.replace("A = old", "A = agent"));
    f.seal();
    f.write(
        "main.txt",
        BASE.replace("A = old", "A = agent")
            .replace("B = old", "B = user later"),
    );
    f.write("later-untracked.txt", "later draft\n");
    let metadata = tree(&f.path(".git"));
    let job = f.recover(&[&op]).await;
    assert_eq!(
        read(&job, "main.txt"),
        BASE.replace("B = old", "B = user later").as_bytes()
    );
    assert_eq!(read(&job, "user-untracked.txt"), b"my draft\r\n");
    assert_eq!(read(&job, "later-untracked.txt"), b"later draft\n");
    assert_eq!(
        tree(&f.path(".git")),
        metadata,
        "index, refs, HEAD, objects and config stay unchanged"
    );
    assert!(!output(&job, ".git").exists());
}

#[tokio::test]
async fn inverse_of_a_retains_b_before_and_after_a() {
    for b_first in [false, true] {
        let f = Fixture::new();
        let baseline = if b_first {
            BASE.replace("B = old", "B = B")
        } else {
            BASE.into()
        };
        f.write("main", &baseline);
        let op = f.agent_writes("main", baseline.replace("A = old", "A = A"));
        f.seal();
        f.write(
            "main",
            BASE.replace("A = old", "A = A").replace("B = old", "B = B"),
        );
        let job = f.recover(&[&op]).await;
        assert_eq!(
            read(&job, "main"),
            BASE.replace("B = old", "B = B").as_bytes()
        );
        assert_eq!(status(&job, "main"), "inverse_reviewed_observation");
    }
}

#[tokio::test]
async fn same_hunk_user_edit_keeps_current_without_markers() {
    let f = Fixture::new();
    f.write("main", "value = baseline\n");
    let op = f.agent_writes("main", "value = A\n");
    f.seal();
    f.write("main", "value = user later\n");
    let job = f.recover(&[&op]).await;
    assert_eq!(status(&job, "main"), "conflict");
    assert_eq!(read(&job, "main"), b"value = user later\n");
}

#[tokio::test]
async fn b_editing_a_introduced_code_requires_review() {
    let f = Fixture::new();
    f.write("main", "start\nend\n");
    let op = f.agent_writes("main", "start\nnew_function(1);\nend\n");
    f.seal();
    f.write("main", "start\nnew_function(2);\nend\n");
    let job = f.recover(&[&op]).await;
    assert_eq!(status(&job, "main"), "conflict");
    assert_eq!(read(&job, "main"), b"start\nnew_function(2);\nend\n");
}

#[tokio::test]
async fn observed_shell_or_shared_child_changes_are_not_attributed() {
    let f = Fixture::new();
    f.write("main", BASE);
    f.journal.start(&f.scope).unwrap();
    f.journal.note_uncovered(&f.scope, "bash").unwrap();
    f.write("main", "unknown shared writer\n");
    f.write("child", "unknown child writer\n");
    f.seal();
    let info = f.journal.info(&f.scope).unwrap().unwrap();
    assert_eq!(info.state, "incomplete");
    assert!(info.gaps);
    let uncovered = f.journal.operations(&f.scope).unwrap().remove(0);
    assert_eq!(uncovered.state, "uncovered");
    assert!(f.preview(&f.factory, vec![uncovered.id]).await.is_err());
    let job = f.recover(&[]).await;
    assert!(job.manifest.paths.is_empty());
    assert_eq!(read(&job, "main"), b"unknown shared writer\n");
    assert_eq!(read(&job, "child"), b"unknown child writer\n");
}

#[tokio::test]
async fn creations_deletions_and_recreated_paths_use_exact_postimages() {
    const B: Option<&str> = Some("baseline\n");
    const A: Option<&str> = Some("agent\n");
    const LATER: Option<&str> = Some("later\n");
    for (before, after, current, expected_status, expected) in [
        (None, A, A, "inverse_reviewed_observation", None),
        (None, A, LATER, "conflict", LATER),
        (None, A, None, "inverse_reviewed_observation", None),
        (B, None, None, "inverse_reviewed_observation", B),
        (B, None, LATER, "conflict", LATER),
        (B, A, None, "conflict", None),
        (B, A, B, "inverse_reviewed_observation", B),
    ] {
        let f = Fixture::new();
        let set = |content: Option<&str>| match content {
            Some(content) => f.write("main", content),
            None if f.path("main").exists() => fs::remove_file(f.path("main")).unwrap(),
            None => {}
        };
        set(before);
        let op = f.record("main", || set(after));
        f.seal();
        set(current);
        let job = f.recover(&[&op]).await;
        let case = format!("{before:?} {after:?} {current:?}");
        assert_eq!(status(&job, "main"), expected_status, "{case}");
        assert_eq!(
            fs::read_to_string(output(&job, "main")).ok().as_deref(),
            expected,
            "{case}"
        );
    }
}

#[tokio::test]
async fn occupied_directory_is_not_a_deleted_file() {
    let f = Fixture::new();
    f.write("path", "baseline");
    let op = f.record("path", || fs::remove_file(f.path("path")).unwrap());
    f.seal();
    f.write("path/user.txt", "new directory contents");
    let job = f.recover(&[&op]).await;
    assert_eq!(status(&job, "path"), "excluded");
    assert_eq!(read(&job, "path/user.txt"), b"new directory contents");
}

#[tokio::test]
async fn binary_inverse_requires_exact_current_postimage() {
    for (current, expected_status, expected) in [
        ([0, 255, 2], "inverse_reviewed_observation", [0, 255, 1]),
        ([0, 255, 3], "conflict", [0, 255, 3]),
    ] {
        let f = Fixture::new();
        f.write("main", [0, 255, 1]);
        let op = f.agent_writes("main", [0, 255, 2]);
        f.seal();
        f.write("main", current);
        let job = f.recover(&[&op]).await;
        assert_eq!(status(&job, "main"), expected_status);
        assert_eq!(read(&job, "main"), expected);
    }
}

#[tokio::test]
async fn crlf_and_missing_final_newline_are_preserved() {
    for baseline in [BASE.replace('\n', "\r\n"), BASE.trim_end().to_owned()] {
        let f = Fixture::new();
        f.write("main", &baseline);
        let agent = baseline.replace("A = old", "A = A");
        let op = f.agent_writes("main", &agent);
        f.seal();
        f.write("main", agent.replace("B = old", "B = B"));
        let job = f.recover(&[&op]).await;
        assert_eq!(
            read(&job, "main"),
            baseline.replace("B = old", "B = B").as_bytes()
        );
    }
}

#[tokio::test]
async fn exact_noop_does_not_normalize_arbitrary_bytes() {
    let f = Fixture::new();
    let bytes = [0, 255, b'\r', b'\n'];
    f.write("main", bytes);
    f.mode("main", 0o700);
    let op = f.agent_writes("main", bytes);
    f.seal();
    let job = f.recover(&[&op]).await;
    assert_eq!(read(&job, "main"), bytes);
    let mode = fs::metadata(output(&job, "main")).unwrap().mode();
    assert_eq!(mode & 0o7777, 0o700);
}

#[tokio::test]
async fn executable_changes_are_separate_and_privileged_bits_never_copied() {
    let f = Fixture::new();
    f.write("script", "baseline\n");
    f.mode("script", 0o6755);
    let op = f.record("script", || {
        f.write("script", "agent\n");
        f.mode("script", 0o600);
    });
    f.seal();
    let job = f.recover(&[&op]).await;
    assert_eq!(read(&job, "script"), b"baseline\n");
    let mode = fs::metadata(output(&job, "script")).unwrap().mode();
    assert_eq!(mode & 0o7777, 0o700);

    // The user's later executable bit survives the undo of the content.
    let f = Fixture::new();
    f.write("script", "baseline\n");
    let op = f.agent_writes("script", "agent\n");
    f.seal();
    f.mode("script", 0o700);
    let job = f.recover(&[&op]).await;
    assert_eq!(read(&job, "script"), b"baseline\n");
    let mode = fs::metadata(output(&job, "script")).unwrap().mode();
    assert_eq!(mode & 0o7777, 0o700);
}

#[tokio::test]
async fn symlinks_hardlinks_sensitive_paths_and_large_files_are_explicit_exclusions() {
    let mut f = Fixture::with_limits(Limits {
        file_bytes: 100,
        ..Limits::default()
    });
    f.scope.policy.deny_read = vec![f.path("private").to_string_lossy().into_owned()];
    f.git(&["init", "--quiet"]);
    f.write(".gitignore", "ignored/\n");
    let outside = tempfile::tempdir().unwrap();
    fs::write(outside.path().join("secret"), "do not follow").unwrap();
    symlink(outside.path(), f.path("link")).unwrap();
    f.write("private/token", "sensitive");
    f.write("ignored/cache", "ignored by Git");
    f.write("target/cache", "build output");
    f.write("too-big", vec![b'x'; 101]);
    f.write("hard", "shared inode");
    fs::hard_link(f.path("hard"), f.path("hard-alias")).unwrap();
    let job = f.recover(&[]).await;
    for (path, reason) in [
        ("link", "link_or_special_file"),
        ("private", "deny_read"),
        ("ignored", "git_ignored_or_unlisted"),
        ("target", "excluded_directory"),
        ("too-big", "file_limit"),
        ("hard", "special_or_hardlinked_file"),
        ("hard-alias", "special_or_hardlinked_file"),
    ] {
        assert_eq!(
            job.manifest.exclusions.get(path).map(String::as_str),
            Some(reason),
            "{path}"
        );
        assert!(
            fs::symlink_metadata(output(&job, path)).is_err(),
            "{path} was copied"
        );
    }
    assert_eq!(
        fs::read(outside.path().join("secret")).unwrap(),
        b"do not follow"
    );
    assert_eq!(
        tree(job.output.as_ref().unwrap())
            .into_keys()
            .collect::<Vec<_>>(),
        [PathBuf::from(".gitignore")]
    );
}

#[tokio::test]
async fn newly_denied_paths_cannot_reappear_in_an_allowed_destination() {
    let mut f = Fixture::new();
    f.write("main", "baseline");
    let op = f.agent_writes("main", "agent");
    f.seal();
    f.scope.policy.deny_read = vec![f.path("main").to_string_lossy().into_owned()];
    let job = f.recover(&[&op]).await;
    assert_eq!(status(&job, "main"), "excluded");
    assert!(!output(&job, "main").exists());
}

#[tokio::test]
async fn type_change_to_symlink_never_recreates_its_old_file() {
    let f = Fixture::new();
    f.write("main", "baseline");
    let op = f.agent_writes("main", "agent");
    f.seal();
    fs::remove_file(f.path("main")).unwrap();
    symlink("outside", f.path("main")).unwrap();
    let job = f.recover(&[&op]).await;
    assert_eq!(status(&job, "main"), "excluded");
    assert!(fs::symlink_metadata(output(&job, "main")).is_err());
}

#[tokio::test]
async fn copies_have_independent_inodes_and_dont_execute_repo_hooks_or_filters() {
    let f = Fixture::new();
    f.git(&["init", "--quiet"]);
    f.write("main", "baseline");
    f.write(".gitattributes", "* filter=fixture\n");
    f.git(&["config", "filter.fixture.smudge", "touch SHOULD_NOT_RUN"]);
    f.git(&["config", "filter.fixture.clean", "touch SHOULD_NOT_RUN"]);
    f.write(
        ".git/hooks/post-checkout",
        "#!/bin/sh\ntouch SHOULD_NOT_RUN\n",
    );
    f.mode(".git/hooks/post-checkout", 0o700);
    let metadata = tree(&f.path(".git"));
    let job = f.recover(&[]).await;
    let original = fs::metadata(f.path("main")).unwrap();
    let copied = fs::metadata(output(&job, "main")).unwrap();
    assert_ne!(
        (original.dev(), original.ino()),
        (copied.dev(), copied.ino())
    );
    fs::write(output(&job, "main"), "edited recovery").unwrap();
    assert_eq!(fs::read(f.path("main")).unwrap(), b"baseline");
    assert_eq!(tree(&f.path(".git")), metadata);
    assert!(!f.path("SHOULD_NOT_RUN").exists());
    assert!(!output(&job, "SHOULD_NOT_RUN").exists());
}

#[tokio::test]
async fn candidate_copy_budget_is_checked_before_allocating_output() {
    let f = Fixture::new();
    f.write("main", "12345");
    let small = RecoveryFactory::new(
        f.journal.clone(),
        CopyLimits {
            bytes: 4,
            ..copy_limits()
        },
    )
    .unwrap();
    let refused = f.preview(&small, vec![]).await.unwrap_err();
    assert!(refused.contains("byte limit"), "{refused}");
    let request = PrepareRequest {
        version: 1,
        key: "small".into(),
        preview_revision: "0".repeat(64),
        selection: Selection {
            operations: vec![],
            review_observational: true,
        },
    };
    let refused = small
        .prepare(f.scope.clone(), request, &FixtureSandbox, &BTreeMap::new())
        .await
        .unwrap_err();
    assert!(refused.contains("byte limit"), "{refused}");
    assert_eq!(f.copies(), 0);
    assert_eq!(f.sql("SELECT COUNT(*) FROM recovery_jobs"), 0);
    let job = f.recover(&[]).await;
    assert_eq!(job.manifest.copied_bytes, 5);
}

#[tokio::test]
async fn active_descendants_and_background_jobs_prevent_stable_capture() {
    let f = Fixture::new();
    f.write("main", "baseline");
    let op = f.agent_writes("main", "agent");
    let refused = f.preview(&f.factory, vec![op.clone()]).await.unwrap_err();
    assert!(refused.contains("still capturing"), "{refused}");
    assert_eq!(f.copies(), 0);
    f.seal();
    f.preview(&f.factory, vec![op]).await.unwrap();
}

#[tokio::test]
async fn capture_limits_fail_closed_and_destination_cannot_be_inside_source() {
    let f = Fixture::new();
    f.write("one", "12345");
    f.write("two", "12345");
    for (limits, expected) in [
        (
            CopyLimits {
                bytes: 4,
                ..copy_limits()
            },
            "byte limit",
        ),
        (
            CopyLimits {
                entries: 1,
                ..copy_limits()
            },
            "entry limit",
        ),
    ] {
        let factory = RecoveryFactory::new(f.journal.clone(), limits).unwrap();
        let refused = f.preview(&factory, vec![]).await.unwrap_err();
        assert!(refused.contains(expected), "{refused}");
    }
    let inside = Arc::new(Journal::open(&f.path("state"), Limits::default()).unwrap());
    let factory = RecoveryFactory::new(inside, copy_limits()).unwrap();
    let refused = f.preview(&factory, vec![]).await.unwrap_err();
    assert!(refused.contains("overlaps source"), "{refused}");
    assert_eq!(f.copies(), 0);
    assert_eq!(fs::read(f.path("one")).unwrap(), b"12345");
}

#[tokio::test]
async fn logical_copy_and_blob_costs_are_separate() {
    let f = Fixture::new();
    let baseline = vec![b'b'; 4096];
    let agent = vec![b'a'; 4096];
    let user = vec![b'c'; 4096];
    for path in ["one", "two", "three"] {
        f.write(path, &baseline);
    }
    let op = f.agent_writes("one", &agent);
    f.seal();
    f.write("two", &user);
    let job = f.recover(&[&op]).await;
    // Three different contents are kept once each; the copy holds every file.
    assert_eq!(f.sql("SELECT COUNT(*) FROM blobs"), 3);
    assert_eq!(f.sql("SELECT SUM(size) FROM blobs"), 3 * 4096);
    assert_eq!(job.manifest.copied_bytes, 3 * 4096);
    assert_eq!(read(&job, "one"), baseline);
    assert_eq!(read(&job, "two"), user);
}
