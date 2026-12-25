//! Session appends across the agent's persistence transport and the node's
//! scope store stay byte-identical, including for numbers.
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::sync::Arc;

use pirc_agent::session_store::{EntryData, SessionStore, entry_line};
use pirc_agent::state_io;
use pirc_node::persistence::Writes;
use serde_json::{Value, json};

mod persistence_support;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn agent_and_node_append_identical_number_lines_and_following_writes() {
    let root = tempfile::tempdir().unwrap();
    fs::set_permissions(root.path(), fs::Permissions::from_mode(0o700)).unwrap();
    let socket = root.path().join("socket");
    let writes = Arc::new(Writes::default());
    let lease = writes
        .register(socket.to_str().unwrap(), root.path(), None)
        .unwrap();
    let listener = tokio::net::UnixListener::bind(&socket).unwrap();
    let serving = persistence_support::serve(listener, writes);
    state_io::configure(Some(lease.config.clone())).unwrap();

    let dir = root.path().join("session");
    let mut store = SessionStore::open(dir.clone(), "/workspace").unwrap();
    let numbers: Value =
        serde_json::from_str(r#"{"five":5.0,"thirty":30.0,"thousand":1e3,"big":9007199254740993}"#)
            .unwrap();
    let number_entry = store
        .append(EntryData::Custom {
            custom_type: "numbers".into(),
            data: numbers.clone(),
        })
        .unwrap();
    let following = store
        .append(EntryData::Custom {
            custom_type: "following".into(),
            data: json!({"ok": true}),
        })
        .unwrap();

    let journal = dir.join("session.jsonl");
    let raw = fs::read_to_string(&journal).unwrap();
    let written: Vec<&str> = raw.lines().collect();
    assert_eq!(written.len(), 3);
    assert_eq!(written[1], entry_line(&number_entry.to_value()).trim_end());
    assert!(
        written[1]
            .contains(r#""data":{"five":5,"thirty":30,"thousand":1000,"big":9007199254740993}"#),
        "{}",
        written[1]
    );
    let stored = serde_json::from_str::<Value>(written[1]).unwrap();
    assert_eq!(stored["data"]["five"].as_f64(), Some(5.0));
    assert_eq!(stored["data"]["thirty"].as_f64(), Some(30.0));
    assert_eq!(stored["data"]["thousand"].as_f64(), Some(1e3));
    assert_eq!(stored["data"]["big"].as_u64(), Some(9_007_199_254_740_993));
    assert_eq!(
        serde_json::from_str::<Value>(written[2]).unwrap()["id"],
        following.id
    );

    let before = fs::read(&journal).unwrap();
    let stale = state_io::session_append(
        &journal,
        "stale",
        &json!({"type":"custom","customType":"stale","data":{},"id":"x","parentId":"f","timestamp":4}),
    )
    .unwrap_err();
    assert!(stale.to_string().contains("writer_stale_reopen"), "{stale}");
    assert_eq!(fs::read(&journal).unwrap(), before);

    drop(store);
    let reopened = SessionStore::open(dir, "/workspace").unwrap();
    assert_eq!(reopened.branch().len(), 3);
    assert_eq!(reopened.branch()[1].id, number_entry.id);
    assert_eq!(reopened.branch()[2].id, following.id);

    serving.abort();
}
