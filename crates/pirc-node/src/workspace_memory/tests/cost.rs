//! What repository memory reads and parses, counted: it does not grow with
//! the size of the ledger or of the conversations.

use super::*;

/// Bytes this thread has read: the kernel's count where there is one (every
/// file), else the journals' own (ledgers).
fn read_so_far() -> usize {
    std::fs::read_to_string("/proc/thread-self/io").map_or_else(
        |_| pirc_agent::journal::read_bytes(),
        |io| {
            io.lines()
                .find_map(|line| line.strip_prefix("rchar:"))
                .and_then(|count| count.trim().parse().ok())
                .unwrap()
        },
    )
}
fn read_by<T>(work: impl FnOnce() -> T) -> (usize, T) {
    let before = read_so_far();
    let value = work();
    (read_so_far() - before, value)
}

/// The arguments of a commit of one note of about 4,000 bytes on a new turn.
fn job(f: &Fixture, i: usize) -> Value {
    f.turn(&format!("Decision {i}"));
    let job = execute(&f.view(), "workspace.next", &json!({})).unwrap();
    let mut args = job.as_object().unwrap().clone();
    args.remove("control");
    args.remove("sources");
    for k in ["epoch", "generation", "revision"] {
        args.insert(k.into(), job["control"][k].clone());
    }
    let note = format!(
        "Convention {i}: {}",
        "checks run before a merge ".repeat(150)
    );
    args.insert(
        "items".into(),
        json!([{"content":note,"sources":[{"sessionId":job["sessionId"],
            "entryId":job["sources"][0]["entryId"]}]}]),
    );
    Value::Object(args)
}

/// The steps `Runner::memory_operation` takes for a `workspace.*` request.
fn request(f: &Fixture, op: &str, args: &Value) {
    let remote = mirrored(f);
    if op == "workspace.commit" {
        open_writer(&f.node, &f.scope, args, false).unwrap();
    }
    let check = || {
        let state = snapshot(&f.node, &f.scope).unwrap();
        mirror_check(&state, &remote, &path(&f.node, &f.scope)).unwrap();
    };
    check();
    let mut view = f.view();
    execute(&view, op, args).unwrap();
    // The Gateway has not stored the new frame yet.
    check();
    view.revalidate(true).unwrap();
}

async fn ledger_of(entries: usize) -> Fixture {
    let f = Fixture::new().await;
    f.mutate("workspace.cold", json!({})).unwrap();
    for i in 0..entries {
        let args = job(&f, i);
        execute(&f.view(), "workspace.commit", &args).unwrap();
    }
    f
}

#[tokio::test]
async fn one_commit_reads_the_ledger_at_most_once() {
    let f = ledger_of(128).await;
    let args = job(&f, 128);
    let ledger_bytes = std::fs::metadata(path(&f.node, &f.scope)).unwrap().len() as usize;
    let (read, ()) = read_by(|| request(&f, "workspace.commit", &args));
    assert!(
        read <= ledger_bytes * 3 / 2,
        "{read} of {ledger_bytes} ledger bytes"
    );
    let (read, ()) = read_by(|| request(&f, "workspace.context", &json!({})));
    assert!(
        read <= ledger_bytes * 3 / 2,
        "{read} of {ledger_bytes} ledger bytes"
    );
    f.node.close().await;
}

#[tokio::test]
async fn an_unchanged_ledger_is_not_read_again() {
    let f = ledger_of(8).await;
    request(&f, "workspace.context", &json!({}));
    let before = pirc_agent::journal::read_bytes();
    request(&f, "workspace.context", &json!({}));
    assert_eq!(pirc_agent::journal::read_bytes(), before);
    // A shortened one is still noticed and refused.
    let file = path(&f.node, &f.scope);
    let remote = mirrored(&f);
    let whole = std::fs::read(&file).unwrap();
    let cut = whole[..whole.len() - 1]
        .iter()
        .rposition(|b| *b == b'\n')
        .unwrap()
        + 1;
    std::fs::write(&file, &whole[..cut]).unwrap();
    let state = snapshot(&f.node, &f.scope).unwrap();
    assert_eq!(
        mirror_check(&state, &remote, &file).unwrap_err().code,
        "mirror_rollback"
    );
    f.node.close().await;
}

#[tokio::test]
async fn a_conversation_is_parsed_once_however_often_it_is_read() {
    let f = ledger_of(1).await;
    let log = f.dir.join(session_store::SESSION_FILE);
    let size = || std::fs::metadata(&log).unwrap().len() as usize;
    execute(&f.view(), "workspace.next", &json!({})).unwrap();
    let (start, start_size) = (transcripts::parsed_bytes(), size());
    for i in 0..3 {
        f.turn(&format!("Request {i}"));
        execute(&f.view(), "workspace.next", &json!({})).unwrap();
        execute(&f.view(), "workspace.context", &json!({})).unwrap();
    }
    assert_eq!(transcripts::parsed_bytes() - start, size() - start_size);
    f.node.close().await;
}
