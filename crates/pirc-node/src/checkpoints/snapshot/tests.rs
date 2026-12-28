//! What a recovery copy reads, and what makes it another copy.
use super::*;
use std::fs;
use std::os::unix::fs::PermissionsExt;

struct Fixture {
    _dir: tempfile::TempDir,
    scope: Scope,
}
impl Fixture {
    fn new(files: &[&str]) -> Self {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("work");
        fs::create_dir(&root).unwrap();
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
        let fixture = Self { _dir: dir, scope };
        for file in files {
            fixture.write(file, "user\n");
        }
        fixture
    }
    fn write(&self, path: &str, text: &str) {
        let path = self.scope.root.join(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    }
    fn scan(&self, entries: usize, git: Option<&[&str]>) -> Snapshot {
        let git = git.map(|git| git.iter().map(|path| path.to_string()).collect());
        let limits = CopyLimits {
            entries,
            ..Default::default()
        };
        scan(&self.scope, &limits, 1024, git.as_ref(), &BTreeSet::new()).unwrap()
    }
}

#[test]
fn an_ignored_log_and_the_repository_s_own_files_do_not_change_the_copy() {
    let f = Fixture::new(&["main", "run.log", ".git/index"]);
    let git: &[&str] = &["main"];
    let first = f.scan(100, Some(git));
    f.write("run.log", "it grows\n");
    f.write("cache/new.log", "another\n");
    // What `git add` does to the repository.
    f.write(".git/index", "staged\n");
    f.write(".git/objects/ab", "object\n");
    let second = f.scan(100, Some(git));
    assert_eq!(second.fingerprint, first.fingerprint);
    f.write("main", "the user's change\n");
    assert_ne!(f.scan(100, Some(git)).fingerprint, first.fingerprint);
}

#[test]
fn ignored_files_count_towards_no_limit() {
    let f = Fixture::new(&["src/main"]);
    for n in 0..1200 {
        f.write(&format!("src/{n}.o"), "object\n");
        f.write(&format!("cache/{n}"), "cached\n");
    }
    let found = f.scan(10, Some(&["src/main"]));
    assert_eq!(found.files.keys().collect::<Vec<_>>(), ["src/main"]);
    // The folder which holds only ignored files is left whole, and ignored
    // files past the first thousand are counted, not named.
    assert_eq!(found.excluded["cache"], IGNORED);
    assert_eq!(found.excluded["*"], format!("{IGNORED} (201 more)"));
    assert_eq!(found.excluded.len(), IGNORED_LISTED + 1);
}

#[test]
fn what_a_running_sandbox_mounts_on_is_not_part_of_the_copy() {
    let f = Fixture::new(&["main", "own_empty"]);
    f.write("own_empty", "");
    let before = f.scan(100, None);
    let root = &f.scope.root;
    fs::create_dir(root.join(".config_dir")).unwrap();
    fs::write(root.join(".config_dir/rc"), "").unwrap();
    fs::write(root.join(".rc"), "").unwrap();
    let points = [".config_dir", ".config_dir/rc", ".rc"];
    let mut claim = crate::sandbox::linux::plan::MountPoints::claim(
        points.iter().map(|p| root.join(p)).collect(),
        None,
    );
    let during = f.scan(100, None);
    claim.release();
    assert_eq!(
        during.files.keys().collect::<Vec<_>>(),
        ["main", "own_empty"]
    );
    assert!(during.directories.is_empty() && during.excluded.is_empty());
    assert_eq!(during.fingerprint, before.fingerprint);
    assert_eq!(f.scan(100, None).fingerprint, before.fingerprint);
}

#[test]
fn what_cannot_be_read_is_listed_and_left_out() {
    if nix::unistd::geteuid().is_root() {
        return;
    }
    let f = Fixture::new(&["main", "closed/inside", "secret"]);
    let mode = |path: &str, mode| {
        fs::set_permissions(f.scope.root.join(path), fs::Permissions::from_mode(mode)).unwrap()
    };
    mode("closed", 0o000);
    mode("secret", 0o000);
    let found = f.scan(100, None);
    mode("closed", 0o700);
    mode("secret", 0o600);
    assert_eq!(found.files.keys().collect::<Vec<_>>(), ["main"]);
    assert_eq!(found.excluded["closed"], UNREADABLE);
    assert_eq!(found.excluded["secret"], UNREADABLE);
}
