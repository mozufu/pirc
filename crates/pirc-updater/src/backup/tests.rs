use std::os::unix::fs::MetadataExt;

use rusqlite::Connection;

use super::*;
use crate::journal::new_id;

fn scratch() -> PathBuf {
    let dir = std::env::temp_dir().join(new_id().unwrap());
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn write(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
}

/// A service's database in WAL mode with two rows, kept open as the service
/// keeps it.
fn database(path: &Path) -> Connection {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    let connection = Connection::open(path).unwrap();
    connection
        .execute_batch(
            "PRAGMA journal_mode = WAL;
             CREATE TABLE notes (body TEXT NOT NULL);
             INSERT INTO notes VALUES ('one'), ('two');
             PRAGMA user_version = 7;",
        )
        .unwrap();
    connection
}

fn rows(path: &Path) -> i64 {
    Connection::open(path)
        .unwrap()
        .query_row("SELECT count(*) FROM notes", [], |row| row.get(0))
        .unwrap()
}

#[test]
fn a_snapshot_is_taken_checked_and_restored_over_the_update_s_writes() {
    let dir = scratch();
    let gateway = dir.join("gateway");
    let chat = dir.join("chat");
    let gateway_db = database(&gateway.join("gateway.sqlite"));
    // The chat node keeps its database where its environment says.
    let chat_db = database(&chat.join("node.sqlite"));
    write(&gateway.join("vapid.json"), "key");
    write(&chat.join("workspace-memory/a/ledger.jsonl"), "before\n");
    write(&chat.join("sessions/s/session.jsonl"), "before\n");
    let hosts = Hosts::at(
        &gateway,
        &["PIRC_STATE_DIR=/var/lib/pirc/gateway".to_owned()],
        &chat,
        &[
            "PIRC_STATE_DIR=/var/lib/pirc/chat".to_owned(),
            "PIRC_DATABASE_PATH=/var/lib/pirc/chat/node.sqlite".to_owned(),
        ],
    )
    .unwrap();
    let snapshots = Snapshots::new(&dir.join("updater"));
    // With no room nothing is written, and it says how much is missing.
    let mut full = Snapshots::new(&dir.join("updater"));
    full.free = |_| Some(0);
    let short = full.take(&hosts, "upd_1", "1.0.0", false).unwrap_err();
    assert!(short.contains("MB more is needed"), "{short}");
    assert!(!dir.join("updater/snapshots/upd_1").exists());
    snapshots.take(&hosts, "upd_1", "1.0.0", false).unwrap();
    let root = dir.join("updater/snapshots/upd_1");
    assert_eq!(fs::metadata(&root).unwrap().mode() & 0o777, 0o700);
    assert!(root.join("gateway/bundle.json").is_file());
    assert!(root.join("chat/bundle.json").is_file());

    // The new version writes, then fails.
    gateway_db
        .execute("INSERT INTO notes VALUES ('new')", [])
        .unwrap();
    chat_db
        .execute("INSERT INTO notes VALUES ('new')", [])
        .unwrap();
    drop((gateway_db, chat_db));
    write(&gateway.join("vapid.json"), "changed");
    write(&chat.join("workspace-memory/a/ledger.jsonl"), "after\n");
    write(&chat.join("sessions/s/session.jsonl"), "after\n");

    assert!(snapshots.restore("upd_1", true, false).unwrap());
    assert_eq!(rows(&gateway.join("gateway.sqlite")), 2);
    assert_eq!(rows(&chat.join("node.sqlite")), 2);
    assert_eq!(
        fs::read_to_string(gateway.join("vapid.json")).unwrap(),
        "key"
    );
    assert_eq!(
        fs::read_to_string(chat.join("workspace-memory/a/ledger.jsonl")).unwrap(),
        "before\n"
    );
    // Not in the snapshot: the release does not rewrite transcripts.
    assert_eq!(
        fs::read_to_string(chat.join("sessions/s/session.jsonl")).unwrap(),
        "after\n"
    );
    // Nor is the Web Push key lost with a new version that left none.
    fs::remove_file(gateway.join("vapid.json")).unwrap();
    assert!(snapshots.restore("upd_1", true, false).unwrap());
    assert_eq!(
        fs::read_to_string(gateway.join("vapid.json")).unwrap(),
        "key"
    );
    // A plan that was not backed up restores nothing; one that was must
    // still have its snapshot.
    assert!(!snapshots.restore("upd_none", false, false).unwrap());
    let lost = snapshots.restore("upd_none", true, false).unwrap_err();
    assert!(lost.contains("missing"), "{lost}");

    // A damaged snapshot is refused, not restored.
    write(&root.join("gateway/vapid.json"), "tampered");
    let refused = snapshots.restore("upd_1", true, false).unwrap_err();
    assert!(refused.contains("vapid.json"), "{refused}");

    // A link the chat node planted where its state is: refused, both when
    // backing up and when restoring.
    fs::remove_dir_all(chat.join("workspace-memory")).unwrap();
    std::os::unix::fs::symlink(&gateway, chat.join("workspace-memory")).unwrap();
    let planted = snapshots.take(&hosts, "upd_3", "1.0.0", false).unwrap_err();
    assert!(planted.contains("is a link"), "{planted}");
    assert!(!dir.join("updater/snapshots/upd_3").exists());
    fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn state_outside_the_volume_or_a_missing_volume_is_refused() {
    let dir = scratch();
    let gateway = dir.join("gateway");
    let chat = dir.join("chat");
    fs::create_dir_all(&gateway).unwrap();
    let missing = Hosts::at(&gateway, &[], &chat, &[]).err().unwrap();
    assert!(
        missing.contains("does not see the chat volume"),
        "{missing}"
    );
    fs::create_dir_all(&chat).unwrap();
    for env in [
        "PIRC_STATE_DIR=/srv/pirc",
        "PIRC_STATE_DIR=sub",
        "PIRC_DATABASE_PATH=/srv/gateway.sqlite",
        "PIRC_DATABASE_PATH=/var/lib/pirc/gateway/../chat/x.sqlite",
        // A directory the service owns on the way could be a link.
        "PIRC_DATABASE_PATH=/var/lib/pirc/gateway/data/g.sqlite",
        "PIRC_DATABASE_PATH=",
    ] {
        assert!(
            Hosts::at(&gateway, &[env.to_owned()], &chat, &[]).is_err(),
            "{env}"
        );
    }
    let hosts = Hosts::at(
        &gateway,
        &[
            "PIRC_STATE_DIR=".to_owned(),
            "PIRC_DATABASE_PATH=g.sqlite".to_owned(),
        ],
        &chat,
        &[],
    )
    .unwrap();
    assert_eq!(hosts.gateway.database_path, gateway.join("g.sqlite"));
    assert_eq!(hosts.chat.database_path, chat.join("gateway.sqlite"));
    // A failed snapshot leaves nothing: the Gateway has no database here.
    let snapshots = Snapshots::new(&dir.join("updater"));
    assert!(snapshots.take(&hosts, "upd_2", "1.0.0", false).is_err());
    assert!(!dir.join("updater/snapshots/upd_2").exists());
    fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn the_newest_three_and_the_open_plan_s_snapshot_are_kept() {
    let dir = scratch();
    let snapshots = Snapshots::new(&dir);
    for (n, id) in ["upd_a", "upd_b", "upd_c", "upd_d", "upd_e"]
        .iter()
        .enumerate()
    {
        fs::create_dir_all(dir.join("snapshots").join(id)).unwrap();
        let time = std::time::SystemTime::UNIX_EPOCH
            + std::time::Duration::from_secs(1_000_000 + n as u64);
        fs::File::open(dir.join("snapshots").join(id))
            .unwrap()
            .set_modified(time)
            .unwrap();
    }
    snapshots.prune(Some("upd_a"));
    let mut left: Vec<String> = fs::read_dir(dir.join("snapshots"))
        .unwrap()
        .map(|item| item.unwrap().file_name().into_string().unwrap())
        .collect();
    left.sort();
    assert_eq!(left, ["upd_a", "upd_c", "upd_d", "upd_e"]);
    fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn a_node_host_s_snapshot_is_taken_checked_and_restored() {
    let dir = scratch();
    let node = dir.join("node");
    let db = database(&node.join("gateway.sqlite"));
    write(&node.join("workspace-memory/a/ledger.jsonl"), "before\n");
    let host = NodeHost::at(&node).unwrap();
    let snapshots = Snapshots::new(&dir.join("updater"));
    snapshots.take_node(&host, "upd_n", "1.0.0", false).unwrap();
    let root = dir.join("updater/snapshots/upd_n");
    assert!(root.join("node/bundle.json").is_file());
    assert!(root.join("node.json").is_file());
    db.execute("INSERT INTO notes VALUES ('new')", []).unwrap();
    drop(db);
    write(&node.join("workspace-memory/a/ledger.jsonl"), "after\n");
    // A plan that was not backed up has nothing to restore.
    assert!(!snapshots.restore_node("upd_n", false, false).unwrap());
    assert!(snapshots.restore_node("upd_n", true, false).unwrap());
    assert_eq!(rows(&node.join("gateway.sqlite")), 2);
    assert_eq!(
        fs::read_to_string(node.join("workspace-memory/a/ledger.jsonl")).unwrap(),
        "before\n"
    );
    // Without its snapshot it says so rather than restoring nothing.
    snapshots.discard("upd_n");
    assert!(snapshots.restore_node("upd_n", true, false).is_err());
    // A link in the state is refused, as for the other hosts.
    let linked = dir.join("linked");
    fs::create_dir_all(&linked).unwrap();
    std::os::unix::fs::symlink(node.join("gateway.sqlite"), linked.join("gateway.sqlite")).unwrap();
    let host = NodeHost::at(&linked).unwrap();
    let error = snapshots
        .take_node(&host, "upd_l", "1.0.0", false)
        .unwrap_err();
    assert!(error.contains("is a link"), "{error}");
}
