use std::io::Write as _;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use rusqlite::Connection;

use super::*;

/// Limits no test bundle comes near.
const ROOMY: Limits = Limits {
    bytes: 1 << 30,
    parts: 1000,
};

/// A database in WAL mode, as the Gateway and nodes keep theirs, with a
/// writer holding an uncommitted change while the snapshot is taken.
fn database(path: &Path, version: i64) -> Connection {
    let connection = Connection::open(path).unwrap();
    connection
        .execute_batch(&format!(
            "PRAGMA journal_mode = WAL;
             CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL);
             INSERT INTO notes (body) VALUES ('kept'), ('also kept');
             PRAGMA user_version = {version};"
        ))
        .unwrap();
    connection
}

fn write(path: &Path, text: &str) {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, text).unwrap();
}

fn mode(path: &Path) -> u32 {
    std::fs::metadata(path).unwrap().permissions().mode() & 0o777
}

/// Every file under `root`, relative, with its bytes.
fn files(root: &Path) -> Vec<(String, Vec<u8>)> {
    fn walk(root: &Path, directory: &Path, out: &mut Vec<(String, Vec<u8>)>) {
        for entry in std::fs::read_dir(directory).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                walk(root, &path, out);
            } else {
                let relative = path
                    .strip_prefix(root)
                    .unwrap()
                    .to_str()
                    .unwrap()
                    .to_owned();
                out.push((relative, std::fs::read(&path).unwrap()));
            }
        }
    }
    let mut out = Vec::new();
    walk(root, root, &mut out);
    out.sort();
    out
}

struct Gateway {
    _dir: tempfile::TempDir,
    state: GatewayState,
    out: PathBuf,
    writer: Connection,
}

fn gateway() -> Gateway {
    let dir = tempfile::tempdir().unwrap();
    let state_dir = dir.path().join("state");
    std::fs::create_dir(&state_dir).unwrap();
    let database_path = state_dir.join("gateway.sqlite");
    let writer = database(&database_path, 1135);
    write(
        &state_dir.join("backends/settings.json"),
        "{\"backends\":[]}",
    );
    write(&state_dir.join("vapid.json"), "{\"key\":\"made-up\"}");
    let out = dir.path().join("out");
    std::fs::create_dir(&out).unwrap();
    Gateway {
        state: GatewayState {
            state_dir,
            database_path,
        },
        out,
        writer,
        _dir: dir,
    }
}

#[test]
fn a_gateway_snapshot_round_trips_as_a_directory_and_an_archive() {
    let gateway = gateway();
    // A change in flight is not in the snapshot; committed rows are.
    gateway
        .writer
        .execute_batch("BEGIN IMMEDIATE; INSERT INTO notes (body) VALUES ('in flight');")
        .unwrap();
    let root = gateway.out.join("snapshot");
    let manifest = gateway.state.write_snapshot(&root, "0.10.0").unwrap();
    gateway.writer.execute_batch("COMMIT").unwrap();

    assert_eq!(manifest.kind, Kind::Snapshot);
    assert_eq!(manifest.role, Role::Gateway);
    assert_eq!(manifest.product_version, "0.10.0");
    assert_eq!(manifest.schemas, BTreeMap::from([("gateway".into(), 1135)]));
    let paths: Vec<(&str, bool)> = manifest
        .parts
        .iter()
        .map(|part| (part.path.as_str(), part.secret))
        .collect();
    assert_eq!(
        paths,
        [
            ("gateway.sqlite", true),
            ("backends/settings.json", true),
            ("vapid.json", true)
        ]
    );

    // Owner-only, and the database copy is one file with the committed rows.
    assert_eq!(mode(&root), 0o700);
    assert_eq!(mode(&root.join("backends")), 0o700);
    for part in &manifest.parts {
        assert_eq!(mode(&root.join(&part.path)), 0o600, "{}", part.path);
    }
    assert_eq!(mode(&root.join(MANIFEST)), 0o600);
    let bundle = Bundle::open(&root).unwrap();
    assert_eq!(bundle.manifest(), &manifest);
    let copy = Connection::open_with_flags(
        bundle.part_path("gateway.sqlite").unwrap(),
        rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY,
    )
    .unwrap();
    let bodies: Vec<String> = copy
        .prepare("SELECT body FROM notes ORDER BY id")
        .unwrap()
        .query_map([], |row| row.get(0))
        .unwrap()
        .collect::<std::result::Result<_, _>>()
        .unwrap();
    assert_eq!(bodies, ["kept", "also kept"]);
    let journal: String = copy
        .pragma_query_value(None, "journal_mode", |row| row.get(0))
        .unwrap();
    assert_eq!(journal, "delete");
    drop(copy);
    assert_eq!(
        std::fs::read(root.join("vapid.json")).unwrap(),
        b"{\"key\":\"made-up\"}"
    );
    // Opening the copy left nothing beside it.
    Bundle::open(&root).unwrap();

    let archive = gateway.out.join("snapshot.pirc-bundle");
    pack(&root, &archive).unwrap();
    assert_eq!(mode(&archive), 0o600);
    let unpacked = unpack(&archive, &gateway.out.join("unpacked"), ROOMY).unwrap();
    assert_eq!(unpacked.manifest(), &manifest);
    assert_eq!(files(unpacked.root()), files(&root));
    assert_eq!(mode(unpacked.root()), 0o700);
}

#[test]
fn a_node_snapshot_holds_the_database_and_memory_and_transcripts_only_when_asked() {
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().join("state");
    let database_path = state.join("gateway.sqlite");
    std::fs::create_dir_all(&state).unwrap();
    let _writer = database(&database_path, 2104);
    write(
        &state.join("workspace-memory/repo-a/ledger.jsonl"),
        "{\"n\":1}\n",
    );
    write(
        &state.join("workspace-memory/repo-b/deep/notes.md"),
        "# notes\n",
    );
    write(
        &state.join("sessions/s1/session.jsonl"),
        "{\"type\":\"message\"}\n",
    );
    write(&state.join("uploads/u1.png"), "not really a png");
    write(&state.join("chat/pots/file.txt"), "a pot's working file");
    write(&state.join("browser/Default/Cookies"), "logins");
    let node = NodeState {
        role: Role::Chat,
        database_path,
        workspace_memory_dir: state.join("workspace-memory"),
        sessions_dir: state.join("sessions"),
        uploads_dir: state.join("uploads"),
    };

    let plain = node
        .write_snapshot(&dir.path().join("plain"), "0.10.0", false)
        .unwrap();
    assert_eq!(plain.role, Role::Chat);
    assert_eq!(plain.schemas, BTreeMap::from([("node".into(), 2104)]));
    let paths: Vec<&str> = plain.parts.iter().map(|part| part.path.as_str()).collect();
    assert_eq!(
        paths,
        [
            "node.sqlite",
            "workspace-memory/repo-a/ledger.jsonl",
            "workspace-memory/repo-b/deep/notes.md"
        ]
    );
    assert!(plain.parts.iter().all(|part| !part.secret));

    let full = node
        .write_snapshot(&dir.path().join("full"), "0.10.0", true)
        .unwrap();
    let paths: Vec<&str> = full.parts.iter().map(|part| part.path.as_str()).collect();
    assert_eq!(&paths[3..], ["sessions/s1/session.jsonl", "uploads/u1.png"]);

    let archive = dir.path().join("full.pirc-bundle");
    pack(&dir.path().join("full"), &archive).unwrap();
    let unpacked = unpack(&archive, &dir.path().join("unpacked"), ROOMY).unwrap();
    assert_eq!(unpacked.manifest(), &full);
    assert_eq!(files(unpacked.root()), files(&dir.path().join("full")));

    // A node's state never has the Gateway role.
    let wrong = NodeState {
        role: Role::Gateway,
        ..node
    };
    assert!(
        wrong
            .write_snapshot(&dir.path().join("wrong"), "0.10.0", false)
            .is_err()
    );
}

#[test]
fn a_corrupted_missing_or_extra_part_is_refused() {
    let gateway = gateway();
    let root = gateway.out.join("snapshot");
    gateway.state.write_snapshot(&root, "0.10.0").unwrap();
    let corrupt = |path: &str| -> String {
        match Bundle::open(&root).unwrap_err() {
            Error::Corrupt { path: bad, reason } => {
                assert_eq!(bad, path);
                reason
            }
            other => panic!("{other}"),
        }
    };

    // One byte changed, same size.
    let vapid = root.join("vapid.json");
    let original = std::fs::read(&vapid).unwrap();
    let mut changed = original.clone();
    changed[3] ^= 1;
    std::fs::write(&vapid, &changed).unwrap();
    assert!(corrupt("vapid.json").contains("SHA-256"));
    // Another size.
    std::fs::write(&vapid, b"{}").unwrap();
    assert!(corrupt("vapid.json").contains("bytes"));
    // Missing.
    std::fs::remove_file(&vapid).unwrap();
    assert!(corrupt("vapid.json").contains("missing"));
    // Replaced by a link to the right content.
    let elsewhere = gateway.out.join("vapid-copy.json");
    std::fs::write(&elsewhere, &original).unwrap();
    std::os::unix::fs::symlink(&elsewhere, &vapid).unwrap();
    assert!(corrupt("vapid.json").contains("link"));
    std::fs::remove_file(&vapid).unwrap();
    std::fs::write(&vapid, &original).unwrap();
    Bundle::open(&root).unwrap();
    // A file the manifest does not list.
    std::fs::write(root.join("backends/extra.json"), b"{}").unwrap();
    assert!(corrupt("backends/extra.json").contains("not listed"));
    std::fs::remove_file(root.join("backends/extra.json")).unwrap();
    // A database left beside its WAL.
    std::fs::write(root.join("gateway.sqlite-wal"), b"").unwrap();
    assert!(corrupt("gateway.sqlite-wal").contains("not listed"));
    std::fs::remove_file(root.join("gateway.sqlite-wal")).unwrap();
    Bundle::open(&root).unwrap();

    // A packed archive whose part changed after it was checked.
    let archive = gateway.out.join("a.pirc-bundle");
    std::fs::write(&vapid, &changed).unwrap();
    assert!(matches!(pack(&root, &archive), Err(Error::Corrupt { .. })));
    assert!(!archive.exists());
}

/// A bundle directory with this manifest text and one part, `a.txt`.
fn bundle_with(dir: &Path, manifest: &str) -> PathBuf {
    let root = dir.join(format!("b{}", std::fs::read_dir(dir).unwrap().count()));
    std::fs::create_dir(&root).unwrap();
    std::fs::write(root.join("a.txt"), b"hello").unwrap();
    std::fs::write(root.join(MANIFEST), manifest).unwrap();
    root
}

const HELLO_SHA256: &str = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824";

fn manifest_json(format: &str, kind: &str, path: &str, secret: bool) -> String {
    format!(
        r#"{{"format":{format},"kind":"{kind}","role":"node","productVersion":"0.10.0",
            "schemas":{{"node":2104}},"createdAt":"2026-12-09T08:00:00Z",
            "parts":[{{"path":"{path}","sha256":"{HELLO_SHA256}","size":5,"secret":{secret}}}]}}"#
    )
}

#[test]
fn an_unknown_format_or_a_broken_manifest_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    Bundle::open(&bundle_with(
        dir.path(),
        &manifest_json("1", "snapshot", "a.txt", true),
    ))
    .unwrap();
    Bundle::open(&bundle_with(
        dir.path(),
        &manifest_json("1", "export", "a.txt", false),
    ))
    .unwrap();

    // A newer format is refused as such, even when the rest would not parse.
    for text in [
        manifest_json("2", "snapshot", "a.txt", false),
        r#"{"format":2,"somethingNew":true}"#.to_owned(),
    ] {
        let error = Bundle::open(&bundle_with(dir.path(), &text)).unwrap_err();
        assert!(
            matches!(error, Error::UnknownFormat { format: 2 }),
            "{error}"
        );
        assert!(error.to_string().contains("format 2"));
    }
    for text in [
        manifest_json("0", "snapshot", "a.txt", false),
        manifest_json("\"1\"", "snapshot", "a.txt", false),
        r#"{"kind":"snapshot"}"#.to_owned(),
        "not json".to_owned(),
        // An unknown field, kind or schema; a secret in an export.
        manifest_json("1", "snapshot", "a.txt", false).replace("\"role\"", "\"extra\":1,\"role\""),
        manifest_json("1", "backup", "a.txt", false),
        manifest_json("1", "snapshot", "a.txt", false).replace("\"node\":2104", "\"other\":1"),
        manifest_json("1", "export", "a.txt", true),
        // Paths that leave the bundle or are not plain.
        manifest_json("1", "snapshot", "../a.txt", false),
        manifest_json("1", "snapshot", "/a.txt", false),
        manifest_json("1", "snapshot", "x//a.txt", false),
        manifest_json("1", "snapshot", "bundle.json", false),
        // A time that is not RFC 3339 UTC.
        manifest_json("1", "snapshot", "a.txt", false).replace("08:00:00Z", "08:00:00+08:00"),
    ] {
        let error = Bundle::open(&bundle_with(dir.path(), &text)).unwrap_err();
        let unknown_format = matches!(error, Error::UnknownFormat { .. });
        let format_zero = text.starts_with(r#"{"format":0"#);
        assert!(
            matches!(error, Error::Invalid(_)) || (unknown_format && format_zero),
            "{text}: {error}"
        );
    }
}

#[test]
fn the_writer_refuses_secrets_in_an_export_links_and_reused_directories() {
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("source");
    write(&source.join("token"), "secret");
    write(&source.join("plain.txt"), "data");
    let mut export = BundleWriter::create(
        &dir.path().join("export"),
        Kind::Export,
        Role::Node,
        "0.10.0",
    )
    .unwrap();
    assert!(matches!(
        export.add_file("token", &source.join("token"), true),
        Err(Error::Invalid(_))
    ));
    export
        .add_file("plain.txt", &source.join("plain.txt"), false)
        .unwrap();
    assert!(
        export
            .add_file("plain.txt", &source.join("plain.txt"), false)
            .is_err()
    );
    assert!(
        export
            .add_file("../x", &source.join("plain.txt"), false)
            .is_err()
    );
    let manifest = export.finish().unwrap();
    assert_eq!(manifest.parts.len(), 1);
    assert!(manifest.schemas.is_empty());

    std::os::unix::fs::symlink(source.join("plain.txt"), source.join("link")).unwrap();
    let mut snapshot = BundleWriter::create(
        &dir.path().join("snapshot"),
        Kind::Snapshot,
        Role::Node,
        "0.10.0",
    )
    .unwrap();
    assert!(
        snapshot
            .add_file("link", &source.join("link"), false)
            .is_err()
    );
    assert!(snapshot.add_tree("source", &source, false).is_err());
    // A missing directory adds nothing.
    snapshot
        .add_tree("missing", &dir.path().join("missing"), false)
        .unwrap();
    assert!(
        BundleWriter::create(
            &dir.path().join("export"),
            Kind::Export,
            Role::Node,
            "0.10.0"
        )
        .is_err()
    );
    // A bundle that was never finished is not a bundle.
    drop(snapshot);
    assert!(Bundle::open(&dir.path().join("snapshot")).is_err());
}

#[test]
fn a_failed_snapshot_leaves_no_directory() {
    let dir = tempfile::tempdir().unwrap();
    let state = GatewayState {
        state_dir: dir.path().to_owned(),
        database_path: dir.path().join("missing.sqlite"),
    };
    let root = dir.path().join("snapshot");
    assert!(state.write_snapshot(&root, "0.10.0").is_err());
    assert!(!root.exists());
}

/// A tar.zst archive with these entries, written by hand.
/// One archive entry: its path, type and data.
type Entry<'a> = (&'a str, tar::EntryType, &'a [u8]);

fn archive_of(path: &Path, entries: &[Entry<'_>]) {
    let file = std::fs::File::create(path).unwrap();
    let mut builder = tar::Builder::new(zstd::Encoder::new(file, 3).unwrap());
    for (name, kind, data) in entries {
        let mut header = tar::Header::new_gnu();
        header.set_entry_type(*kind);
        header.set_size(data.len() as u64);
        header.set_mode(0o600);
        if *kind == tar::EntryType::Symlink {
            header.set_size(0);
            builder
                .append_link(&mut header, name, "/etc/passwd")
                .unwrap();
        } else {
            builder.append_data(&mut header, name, *data).unwrap();
        }
    }
    builder.into_inner().unwrap().finish().unwrap();
}

#[test]
fn a_bad_archive_is_refused_and_leaves_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let good = manifest_json("1", "snapshot", "a.txt", false);
    let newer = manifest_json("2", "snapshot", "a.txt", false);
    let regular = tar::EntryType::Regular;
    let cases: Vec<(&str, Vec<Entry<'_>>)> = vec![
        (
            "ok",
            vec![
                (MANIFEST, regular, good.as_bytes()),
                ("a.txt", regular, b"hello"),
            ],
        ),
        (
            "unknown format",
            vec![
                (MANIFEST, regular, newer.as_bytes()),
                ("a.txt", regular, b"hello"),
            ],
        ),
        (
            "corrupted part",
            vec![
                (MANIFEST, regular, good.as_bytes()),
                ("a.txt", regular, b"jello"),
            ],
        ),
        (
            "short part",
            vec![
                (MANIFEST, regular, good.as_bytes()),
                ("a.txt", regular, b"hell"),
            ],
        ),
        ("missing part", vec![(MANIFEST, regular, good.as_bytes())]),
        (
            "extra entry",
            vec![
                (MANIFEST, regular, good.as_bytes()),
                ("a.txt", regular, b"hello"),
                ("b.txt", regular, b"more"),
            ],
        ),
        (
            "twice",
            vec![
                (MANIFEST, regular, good.as_bytes()),
                ("a.txt", regular, b"hello"),
                ("a.txt", regular, b"hello"),
            ],
        ),
        (
            "manifest not first",
            vec![
                ("a.txt", regular, b"hello"),
                (MANIFEST, regular, good.as_bytes()),
            ],
        ),
        (
            "link",
            vec![
                (MANIFEST, regular, good.as_bytes()),
                ("a.txt", tar::EntryType::Symlink, b""),
            ],
        ),
        ("empty", vec![]),
    ];
    for (name, entries) in cases {
        let archive = dir.path().join(format!("{name}.pirc-bundle"));
        archive_of(&archive, &entries);
        let destination = dir.path().join(format!("{name}.out"));
        let result = unpack(&archive, &destination, ROOMY);
        if name == "ok" {
            assert_eq!(result.unwrap().manifest().parts.len(), 1);
            continue;
        }
        let error = result.unwrap_err();
        match name {
            "unknown format" => assert!(matches!(error, Error::UnknownFormat { format: 2 })),
            "corrupted part" | "short part" | "missing part" | "extra entry" | "twice" => {
                assert!(matches!(error, Error::Corrupt { .. }), "{name}: {error}")
            }
            _ => assert!(
                matches!(error, Error::Invalid(_) | Error::Io { .. }),
                "{name}: {error}"
            ),
        }
        assert!(!destination.exists(), "{name}");
    }

    // Not zstd at all, and an archive cut short.
    let junk = dir.path().join("junk.pirc-bundle");
    std::fs::write(&junk, b"not an archive").unwrap();
    assert!(unpack(&junk, &dir.path().join("junk.out"), ROOMY).is_err());
    assert!(!dir.path().join("junk.out").exists());
    let whole = std::fs::read(dir.path().join("ok.pirc-bundle")).unwrap();
    let cut = dir.path().join("cut.pirc-bundle");
    std::fs::File::create(&cut)
        .unwrap()
        .write_all(&whole[..whole.len() / 2])
        .unwrap();
    assert!(unpack(&cut, &dir.path().join("cut.out"), ROOMY).is_err());
    assert!(!dir.path().join("cut.out").exists());
}

#[test]
fn long_and_unicode_part_paths_survive_the_archive() {
    let dir = tempfile::tempdir().unwrap();
    let long = format!("{}/筆記.md", "a".repeat(120));
    let source = dir.path().join("source.md");
    std::fs::write(&source, "內容").unwrap();
    let root = dir.path().join("bundle");
    let mut writer = BundleWriter::create(&root, Kind::Export, Role::Node, "0.10.0").unwrap();
    writer.add_file(&long, &source, false).unwrap();
    writer.finish().unwrap();
    let archive = dir.path().join("b.pirc-bundle");
    pack(&root, &archive).unwrap();
    let unpacked = unpack(&archive, &dir.path().join("out"), ROOMY).unwrap();
    assert_eq!(
        std::fs::read_to_string(unpacked.part_path(&long).unwrap()).unwrap(),
        "內容"
    );
}

#[test]
fn a_busy_database_is_an_error_not_an_empty_copy() {
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("busy.sqlite");
    let holder = Connection::open(&source).unwrap();
    holder
        .execute_batch(
            "CREATE TABLE notes (body TEXT);
             BEGIN EXCLUSIVE; INSERT INTO notes VALUES ('held');",
        )
        .unwrap();
    let root = dir.path().join("bundle");
    let mut writer = BundleWriter::create(&root, Kind::Snapshot, Role::Node, "0.10.0").unwrap();
    let error = writer
        .add_database("node.sqlite", &source, "node", false)
        .unwrap_err();
    assert!(matches!(error, Error::Sqlite { .. }), "{error}");
    // No copy is left, and the writer will not finish.
    assert!(!root.join("node.sqlite").exists());
    assert!(writer.finish().is_err());
    holder.execute_batch("COMMIT").unwrap();

    let mut writer = BundleWriter::create(
        &dir.path().join("again"),
        Kind::Snapshot,
        Role::Node,
        "0.10.0",
    )
    .unwrap();
    writer
        .add_database("node.sqlite", &source, "node", false)
        .unwrap();
    assert!(matches!(
        writer.add_database("second.sqlite", &source, "node", false),
        Err(Error::Invalid(_))
    ));
    assert!(matches!(
        writer.add_database("other.sqlite", &source, "other", false),
        Err(Error::Invalid(_))
    ));
    assert_eq!(writer.finish().unwrap().parts.len(), 1);
}

#[test]
fn a_tree_never_carries_another_file_in() {
    let dir = tempfile::tempdir().unwrap();
    let secret = dir.path().join("vapid.json");
    write(&secret, "the host's key");
    let try_tree = |name: &str, plant: &dyn Fn(&Path)| -> Result<Manifest> {
        let sessions = dir.path().join(format!("{name}-sessions"));
        write(&sessions.join("s1/session.jsonl"), "{}\n");
        plant(&sessions.join("s1"));
        let root = dir.path().join(format!("{name}-bundle"));
        let mut writer = BundleWriter::create(&root, Kind::Export, Role::Chat, "0.10.0")?;
        writer.add_tree("sessions", &sessions, false)?;
        writer.finish()
    };
    // As a control, the plain tree is fine.
    try_tree("plain", &|_| {}).unwrap();
    // A hard link to a file elsewhere.
    let error = try_tree("hard", &|session| {
        std::fs::hard_link(&secret, session.join("x")).unwrap();
    })
    .unwrap_err();
    assert!(error.to_string().contains("one link"), "{error}");
    // A link to a file, and a link to a directory.
    let error = try_tree("file-link", &|session| {
        std::os::unix::fs::symlink(&secret, session.join("x")).unwrap();
    })
    .unwrap_err();
    assert!(error.to_string().contains("is a link"), "{error}");
    let error = try_tree("dir-link", &|session| {
        std::os::unix::fs::symlink(dir.path(), session.join("x")).unwrap();
    })
    .unwrap_err();
    assert!(error.to_string().contains("is a link"), "{error}");
    // Deeper than any state tree.
    let error = try_tree("deep", &|session| {
        write(&session.join("d/".repeat(70)).join("f"), "x");
    })
    .unwrap_err();
    assert!(error.to_string().contains("deep"), "{error}");
    // A FIFO is refused at once, not waited on.
    let error = try_tree("fifo", &|session| {
        let status = std::process::Command::new("mkfifo")
            .arg(session.join("x"))
            .status()
            .unwrap();
        assert!(status.success());
    })
    .unwrap_err();
    assert!(error.to_string().contains("one link"), "{error}");
    // A tree root that links to another disk is the configured directory.
    let linked = dir.path().join("linked-sessions");
    std::os::unix::fs::symlink(dir.path().join("plain-sessions"), &linked).unwrap();
    let mut writer = BundleWriter::create(
        &dir.path().join("linked"),
        Kind::Export,
        Role::Chat,
        "0.10.0",
    )
    .unwrap();
    writer.add_tree("sessions", &linked, false).unwrap();
    assert_eq!(writer.finish().unwrap().parts.len(), 1);
    // A tree that fails part way leaves the writer unable to finish.
    let mut writer = BundleWriter::create(
        &dir.path().join("partial"),
        Kind::Export,
        Role::Chat,
        "0.10.0",
    )
    .unwrap();
    let hard = dir.path().join("hard-sessions");
    write(&hard.join("s0/first.jsonl"), "{}\n");
    assert!(writer.add_tree("sessions", &hard, false).is_err());
    assert!(writer.finish().is_err());
}

#[test]
fn an_export_never_holds_a_credential_part_by_name() {
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("settings.json");
    write(&source, "{}");
    let mut writer = BundleWriter::create(
        &dir.path().join("export"),
        Kind::Export,
        Role::Gateway,
        "0.10.0",
    )
    .unwrap();
    for name in [
        "backends/settings.json",
        "vapid.json",
        "local-node-token",
        "gateway.sqlite",
        // The same names on a case-insensitive file system.
        "Backends/Settings.JSON",
        "VAPID.json",
        "local-node-to\u{212a}en",
        "backends/\u{17f}ettings.json",
    ] {
        assert!(matches!(
            writer.add_file(name, &source, false),
            Err(Error::Invalid(_))
        ));
    }
    // A refused path wrote nothing, so the export still finishes.
    writer
        .add_file("notes/settings.json", &source, false)
        .unwrap();
    writer.finish().unwrap();
    // The reader refuses the same names, whatever the secret flag says.
    let text = manifest_json("1", "export", "vapid.json", false);
    let root = bundle_with(dir.path(), &text);
    std::fs::rename(root.join("a.txt"), root.join("vapid.json")).unwrap();
    assert!(matches!(Bundle::open(&root), Err(Error::Invalid(_))));
    // Control characters are not part of a path.
    for path in ["a\nb", "a\u{1b}[0m", "a\rb"] {
        assert!(check_part_path(path).is_err(), "{path:?}");
    }
    assert!(check_part_path(".bundle.json.partial").is_err());
}

#[test]
fn an_archive_beyond_the_limits_or_with_other_headers_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let good = manifest_json("1", "snapshot", "a.txt", false);
    let archive = dir.path().join("ok.pirc-bundle");
    archive_of(
        &archive,
        &[
            (MANIFEST, tar::EntryType::Regular, good.as_bytes()),
            ("a.txt", tar::EntryType::Regular, b"hello"),
        ],
    );
    let exact = Limits { bytes: 5, parts: 1 };
    unpack(&archive, &dir.path().join("exact"), exact).unwrap();
    for (name, limits) in [
        ("bytes", Limits { bytes: 4, parts: 1 }),
        ("parts", Limits { bytes: 5, parts: 0 }),
    ] {
        let destination = dir.path().join(name);
        let error = unpack(&archive, &destination, limits).unwrap_err();
        assert!(matches!(error, Error::Invalid(_)), "{error}");
        assert!(!destination.exists());
    }

    // A long name past any part path's length, and a PAX header, are refused
    // without being read into memory.
    let huge = vec![b'a'; 64 * 1024];
    for (name, kind, data) in [
        ("long", tar::EntryType::GNULongName, huge.as_slice()),
        (
            "pax",
            tar::EntryType::XHeader,
            b"20 path=a.txt\n".as_slice(),
        ),
        (
            "global",
            tar::EntryType::XGlobalHeader,
            b"20 path=a.txt\n".as_slice(),
        ),
    ] {
        let archive = dir.path().join(format!("{name}.pirc-bundle"));
        let file = std::fs::File::create(&archive).unwrap();
        let mut builder = tar::Builder::new(zstd::Encoder::new(file, 3).unwrap());
        for (path, kind, data) in [
            (MANIFEST, tar::EntryType::Regular, good.as_bytes()),
            ("././@LongLink", kind, data),
            ("a.txt", tar::EntryType::Regular, b"hello".as_slice()),
        ] {
            let mut header = tar::Header::new_gnu();
            header.set_entry_type(kind);
            header.set_size(data.len() as u64);
            header.set_path(path).unwrap();
            header.set_cksum();
            builder.append(&header, data).unwrap();
        }
        builder.into_inner().unwrap().finish().unwrap();
        let destination = dir.path().join(format!("{name}.out"));
        let error = unpack(&archive, &destination, ROOMY).unwrap_err();
        assert!(matches!(error, Error::Invalid(_)), "{name}: {error}");
        assert!(!destination.exists());
    }
}

#[test]
fn a_gateway_snapshot_is_restored_over_later_writes_and_a_stale_wal() {
    let g = gateway();
    let root = g.out.join("snapshot");
    g.state.write_snapshot(&root, "0.10.0").unwrap();
    // The update writes on: a row (left in the WAL), a changed file, a new
    // state file.
    g.writer
        .execute("INSERT INTO notes (body) VALUES ('after')", [])
        .unwrap();
    write(&g.state.state_dir.join("vapid.json"), "{\"key\":\"new\"}");
    write(&g.state.state_dir.join("local-node-token"), "new token");
    drop(g.writer);
    // A crash of the new version leaves its WAL beside the database.
    let wal = g.state.state_dir.join("gateway.sqlite-wal");
    write(&wal, "not a WAL of the snapshot");

    let bundle = Bundle::open(&root).unwrap();
    g.state.restore_snapshot(&bundle, None).unwrap();
    assert!(!wal.exists());
    let restored = Connection::open(&g.state.database_path).unwrap();
    let bodies: Vec<String> = restored
        .prepare("SELECT body FROM notes ORDER BY id")
        .unwrap()
        .query_map([], |row| row.get(0))
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap();
    assert_eq!(bodies, ["kept", "also kept"]);
    let version: i64 = restored
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, 1135);
    assert_eq!(
        std::fs::read_to_string(g.state.state_dir.join("vapid.json")).unwrap(),
        "{\"key\":\"made-up\"}"
    );
    assert!(!g.state.state_dir.join("local-node-token").exists());
    assert_eq!(mode(&g.state.database_path), 0o600);
    // Nothing is left beside the files.
    let names: Vec<String> = std::fs::read_dir(&g.state.state_dir)
        .unwrap()
        .map(|entry| entry.unwrap().file_name().into_string().unwrap())
        .filter(|name| name.starts_with('.'))
        .collect();
    assert!(names.is_empty(), "{names:?}");

    // A node's snapshot is not the Gateway's.
    let node = NodeState {
        role: Role::Chat,
        database_path: g.out.join("node.sqlite"),
        workspace_memory_dir: g.out.join("memory"),
        sessions_dir: g.out.join("sessions"),
        uploads_dir: g.out.join("uploads"),
    };
    assert!(node.restore_snapshot(&bundle, false, None).is_err());
}

#[test]
fn a_node_snapshot_is_restored_with_its_trees_and_leaves_transcripts_unless_asked() {
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().join("state");
    std::fs::create_dir_all(&state).unwrap();
    let database_path = state.join("gateway.sqlite");
    let writer = database(&database_path, 2104);
    write(
        &state.join("workspace-memory/repo-a/ledger.jsonl"),
        "{\"n\":1}\n",
    );
    write(&state.join("sessions/s1/session.jsonl"), "before\n");
    write(&state.join("uploads/u1.png"), "before");
    let node = NodeState {
        role: Role::Chat,
        database_path: database_path.clone(),
        workspace_memory_dir: state.join("workspace-memory"),
        sessions_dir: state.join("sessions"),
        uploads_dir: state.join("uploads"),
    };
    let plain = dir.path().join("plain");
    let full = dir.path().join("full");
    node.write_snapshot(&plain, "0.10.0", false).unwrap();
    node.write_snapshot(&full, "0.10.0", true).unwrap();
    let change = |writer: &Connection| {
        writer
            .execute("INSERT INTO notes (body) VALUES ('after')", [])
            .unwrap();
        write(
            &state.join("workspace-memory/repo-a/ledger.jsonl"),
            "{\"n\":2}\n",
        );
        write(&state.join("workspace-memory/repo-new/x.md"), "new");
        write(&state.join("sessions/s1/session.jsonl"), "after\n");
    };
    let rows = |path: &Path| -> i64 {
        Connection::open(path)
            .unwrap()
            .query_row("SELECT count(*) FROM notes", [], |row| row.get(0))
            .unwrap()
    };

    change(&writer);
    node.restore_snapshot(&Bundle::open(&plain).unwrap(), false, None)
        .unwrap();
    assert_eq!(rows(&database_path), 2);
    assert_eq!(
        files(&state.join("workspace-memory")),
        [("repo-a/ledger.jsonl".to_owned(), b"{\"n\":1}\n".to_vec())]
    );
    assert_eq!(mode(&state.join("workspace-memory")), 0o700);
    // Not in this snapshot: the transcripts stay as the update left them.
    assert_eq!(
        std::fs::read_to_string(state.join("sessions/s1/session.jsonl")).unwrap(),
        "after\n"
    );

    let writer = Connection::open(&database_path).unwrap();
    change(&writer);
    drop(writer);
    node.restore_snapshot(&Bundle::open(&full).unwrap(), true, None)
        .unwrap();
    assert_eq!(rows(&database_path), 2);
    assert_eq!(
        std::fs::read_to_string(state.join("sessions/s1/session.jsonl")).unwrap(),
        "before\n"
    );
    assert_eq!(
        std::fs::read_to_string(state.join("uploads/u1.png")).unwrap(),
        "before"
    );

    // A restore cut short leaves its directories beside the tree; the next
    // one replaces them.
    std::fs::create_dir(state.join(".workspace-memory.restoring")).unwrap();
    std::fs::create_dir(state.join(".workspace-memory.replaced")).unwrap();
    node.restore_snapshot(&Bundle::open(&plain).unwrap(), false, None)
        .unwrap();
    assert!(!state.join(".workspace-memory.restoring").exists());
    assert!(!state.join(".workspace-memory.replaced").exists());
}

#[test]
fn a_snapshot_or_a_restore_never_follows_a_link_the_service_planted() {
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().join("state");
    let elsewhere = dir.path().join("elsewhere");
    write(&elsewhere.join("secret.txt"), "not the node's");
    let _writer = database(&elsewhere.join("other.sqlite"), 1);
    std::fs::create_dir_all(&state).unwrap();
    let node = NodeState {
        role: Role::Chat,
        database_path: state.join("gateway.sqlite"),
        workspace_memory_dir: state.join("workspace-memory"),
        sessions_dir: state.join("sessions"),
        uploads_dir: state.join("uploads"),
    };
    // A database that is a link to another database.
    std::os::unix::fs::symlink(elsewhere.join("other.sqlite"), &node.database_path).unwrap();
    assert!(
        node.write_snapshot(&dir.path().join("a"), "0.10.0", false)
            .is_err()
    );
    std::fs::remove_file(&node.database_path).unwrap();
    let _own = database(&node.database_path, 2);
    // A tree whose root is a link.
    std::os::unix::fs::symlink(&elsewhere, &node.workspace_memory_dir).unwrap();
    assert!(
        node.write_snapshot(&dir.path().join("b"), "0.10.0", false)
            .is_err()
    );
    std::fs::remove_file(&node.workspace_memory_dir).unwrap();
    node.write_snapshot(&dir.path().join("c"), "0.10.0", false)
        .unwrap();
    let bundle = Bundle::open(&dir.path().join("c")).unwrap();

    // The Gateway's state directory holds a link where a parent is.
    let g = gateway();
    let root = g.out.join("snapshot");
    g.state.write_snapshot(&root, "0.10.0").unwrap();
    std::fs::remove_dir_all(g.state.state_dir.join("backends")).unwrap();
    std::os::unix::fs::symlink(&elsewhere, g.state.state_dir.join("backends")).unwrap();
    let refused = g
        .state
        .restore_snapshot(&Bundle::open(&root).unwrap(), None)
        .unwrap_err();
    assert!(refused.to_string().contains("not followed"), "{refused}");
    assert!(!elsewhere.join("settings.json").exists());
    assert!(!elsewhere.join(".settings.json.restoring").exists());
    drop(bundle);
}

#[test]
fn a_gateway_snapshot_does_not_follow_a_linked_directory_on_the_way() {
    let g = gateway();
    let elsewhere = g.out.join("elsewhere");
    write(
        &elsewhere.join("settings.json"),
        "{\"not\":\"the gateway's\"}",
    );
    std::fs::remove_dir_all(g.state.state_dir.join("backends")).unwrap();
    std::os::unix::fs::symlink(&elsewhere, g.state.state_dir.join("backends")).unwrap();
    let refused = g
        .state
        .write_snapshot(&g.out.join("snapshot"), "0.10.0")
        .unwrap_err();
    assert!(refused.to_string().contains("link"), "{refused}");
    // Without the directory, the snapshot holds the other files.
    std::fs::remove_file(g.state.state_dir.join("backends")).unwrap();
    let manifest = g
        .state
        .write_snapshot(&g.out.join("snapshot-2"), "0.10.0")
        .unwrap();
    assert!(
        manifest
            .parts
            .iter()
            .all(|part| part.path != "backends/settings.json")
    );
}

#[test]
fn a_restore_that_may_not_give_files_to_the_service_shares_its_group() {
    use std::os::unix::fs::MetadataExt;
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("gateway.sqlite");
    std::fs::write(&file, "x").unwrap();
    let tree = dir.path().join("sessions");
    std::fs::create_dir(&tree).unwrap();
    let gid = std::fs::metadata(dir.path()).unwrap().gid();
    share(&file, gid).unwrap();
    share(&tree, gid).unwrap();
    assert_eq!(std::fs::metadata(&file).unwrap().mode() & 0o7777, 0o660);
    // Directories are setgid. macOS drops the bit without an error when the
    // caller is not in the group, which the temporary directory decides here.
    let mode = std::fs::metadata(&tree).unwrap().mode();
    assert_eq!(mode & 0o777, 0o770);
    if cfg!(target_os = "linux") {
        assert_eq!(mode & 0o7000, 0o2000);
    }
    let link = dir.path().join("link");
    std::os::unix::fs::symlink(&file, &link).unwrap();
    assert!(share(&link, gid).is_err());
}

#[test]
fn the_agent_preferences_are_in_the_snapshot() {
    let g = gateway();
    let file = g.state.state_dir.join("agent-preferences.json");
    write(&file, "{\"before\":true}");
    let root = g.out.join("snapshot");
    g.state.write_snapshot(&root, "0.10.0").unwrap();
    write(&file, "{}");
    drop(g.writer);
    g.state
        .restore_snapshot(&Bundle::open(&root).unwrap(), None)
        .unwrap();
    assert_eq!(std::fs::read_to_string(&file).unwrap(), "{\"before\":true}");
}
