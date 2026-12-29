//! What must hold when something happens in the middle of a copy.
use super::*;
use crate::checkpoints::Limits;
use crate::sandbox::unavailable::UnavailableSandbox;
use std::io::Write;
use std::process::{Child, Command, Stdio};

struct Fixture {
    dir: tempfile::TempDir,
    scope: Scope,
    journal: Arc<Journal>,
    factory: RecoveryFactory,
    operation: String,
}

impl Fixture {
    /// The user's `baseline`, which one recorded write made `agent`.
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let base = dir.path().canonicalize().unwrap();
        let root = base.join("source");
        fs::create_dir(&root).unwrap();
        fs::write(root.join("main"), "baseline").unwrap();
        let scope = Scope {
            node: "n".into(),
            owner: "o".into(),
            workspace: "w".into(),
            session: "s".into(),
            epoch: 1,
            run: "r".into(),
            root,
            device: 0,
            inode: 0,
            policy: Default::default(),
        }
        .bind_root()
        .unwrap();
        let journal = Arc::new(Journal::open(&base.join("state"), Limits::default()).unwrap());
        let operation = journal
            .begin(&scope, &scope.root.join("main"), "write", None)
            .unwrap();
        fs::write(scope.root.join("main"), "agent").unwrap();
        journal.finish(&scope, &operation, true).unwrap();
        journal.seal("s", 1, Some("r"), false).unwrap();
        let factory = RecoveryFactory::new(
            journal.clone(),
            CopyLimits {
                free_reserve: 0,
                ..CopyLimits::default()
            },
        )
        .unwrap();
        Self {
            dir,
            scope,
            journal,
            factory,
            operation,
        }
    }

    async fn request(&self, key: &str) -> PrepareRequest {
        let selection = Selection {
            operations: vec![self.operation.clone()],
            review_observational: true,
        };
        let sandbox = UnavailableSandbox::new("not used");
        let preview = self
            .factory
            .preview(
                self.scope.clone(),
                selection.clone(),
                &sandbox,
                &ChildEnv::new(),
            )
            .await
            .unwrap();
        PrepareRequest {
            version: 1,
            key: key.into(),
            preview_revision: preview.revision,
            selection,
        }
    }

    async fn prepare(&self, request: PrepareRequest) -> Result<Job> {
        let sandbox = UnavailableSandbox::new("not used");
        self.factory
            .prepare(self.scope.clone(), request, &sandbox, &ChildEnv::new())
            .await
    }

    fn copy(&self, job: &Job) -> PathBuf {
        self.journal
            .root
            .join("workspaces")
            .join(&job.id)
            .join("root")
    }
}

#[tokio::test]
async fn external_write_at_the_old_check_then_rename_race_point_survives() {
    let mut f = Fixture::new();
    let request = f.request("race").await;
    let main = f.scope.root.join("main");
    let written = main.clone();
    f.factory.after_copy = Some(Arc::new(move || {
        fs::write(&written, "user typed while recovery was preparing").map_err(err)
    }));
    let job = f.prepare(request).await.unwrap();
    assert_eq!(job.state, "stale");
    assert!(job.output.is_none(), "a stale copy is not offered");
    assert_eq!(
        fs::read(&main).unwrap(),
        b"user typed while recovery was preparing"
    );
    assert_eq!(fs::read(f.copy(&job).join("main")).unwrap(), b"baseline");
}

#[tokio::test]
async fn failed_copy_cleans_only_its_own_unpublished_destination() {
    let mut f = Fixture::new();
    let kept = f.prepare(f.request("kept").await).await.unwrap();
    let request = f.request("failed").await;
    f.factory.after_copy = Some(Arc::new(|| Err(err("injected preparation failure"))));
    assert!(f.prepare(request.clone()).await.is_err());
    let failed = f.prepare(request).await.unwrap();
    assert_eq!(failed.state, "failed");
    assert!(failed.output.is_none(), "a failed copy is not offered");
    f.journal
        .release_recovery(&f.scope.owner, &f.scope.session, &failed.id)
        .unwrap();
    assert!(!f.copy(&failed).exists());
    assert_eq!(fs::read(f.copy(&kept).join("main")).unwrap(), b"baseline");
    assert_eq!(fs::read(f.scope.root.join("main")).unwrap(), b"agent");
}

#[tokio::test]
async fn independent_process_writing_during_copy_invalidates_the_candidate() {
    // The only child is a fixture shell waiting on a pipe. Reap it even if an
    // assertion fails.
    struct Reap(Child);
    impl Drop for Reap {
        fn drop(&mut self) {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }
    let mut f = Fixture::new();
    let request = f.request("process").await;
    let child = Command::new("sh")
        .current_dir(&f.scope.root)
        .args([
            "-c",
            "IFS= read -r gate; printf '%s' 'external writer' > main",
        ])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let child = Arc::new(std::sync::Mutex::new(Reap(child)));
    let waiting = child.clone();
    f.factory.after_copy = Some(Arc::new(move || {
        let mut child = waiting.lock().map_err(err)?;
        child
            .0
            .stdin
            .take()
            .ok_or_else(|| err("writer already released"))?
            .write_all(b"go\n")
            .map_err(err)?;
        if !child.0.wait().map_err(err)?.success() {
            return Err(err("fixture external writer failed"));
        }
        Ok(())
    }));
    assert!(child.lock().unwrap().0.try_wait().unwrap().is_none());
    let job = f.prepare(request).await.unwrap();
    assert_eq!(job.state, "stale");
    assert_eq!(
        fs::read(f.scope.root.join("main")).unwrap(),
        b"external writer"
    );
    assert_eq!(fs::read(f.copy(&job).join("main")).unwrap(), b"baseline");
}

#[tokio::test]
async fn replacing_root_with_identical_bytes_still_invalidates_observation() {
    let mut f = Fixture::new();
    let request = f.request("root").await;
    let source = f.scope.root.clone();
    let moved = f.dir.path().join("external-root-move");
    let (root, old) = (source.clone(), moved.clone());
    f.factory.after_copy = Some(Arc::new(move || {
        fs::rename(&root, &old).map_err(err)?;
        fs::create_dir(&root).map_err(err)?;
        fs::write(root.join("main"), "agent").map_err(err)
    }));
    let job = f.prepare(request).await.unwrap();
    assert_eq!(job.state, "stale");
    assert!(job.output.is_none());
    assert_eq!(fs::read(source.join("main")).unwrap(), b"agent");
    assert_eq!(fs::read(moved.join("main")).unwrap(), b"agent");
}
