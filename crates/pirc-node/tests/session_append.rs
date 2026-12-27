//! An append reads back only what it needs to verify its own end, however much
//! the session already holds, on the path through the node and without one.
//!
//! The kernel counts the bytes, so this is for Linux, and the tests take turns:
//! the counters are the process's.
#![cfg(target_os = "linux")]
use pirc_agent::session_store::SessionStore;
use std::sync::Mutex;
mod append_support;
use append_support::{LINE, hosted, io, io_probe_cost, median, message, prefill};

static TURN: Mutex<()> = Mutex::new(());

/// What one append reads and writes, the middle of five.
fn measure(store: &mut SessionStore) -> (u64, u64) {
    store.append(message()).expect("setup: warm-up append");
    let probe = io_probe_cost();
    let (mut read, mut written) = (Vec::new(), Vec::new());
    for _ in 0..5 {
        let before = io();
        store.append(message()).expect("setup: append");
        let used = io().since(before);
        read.push(used.rchar - probe.rchar);
        written.push(used.wchar - probe.wchar);
    }
    (median(read), median(written))
}

/// A few records' worth, whatever the session holds: the node reads the end it
/// built on and the line it wrote, the agent the line.
const READ_LIMIT: u64 = 16 * LINE as u64;

#[test]
fn an_append_through_the_node_does_not_read_the_record_back() {
    let _turn = TURN.lock().unwrap_or_else(|error| error.into_inner());
    let root = &hosted().root;
    for entries in [256usize, 4096] {
        let dir = root.join(format!("hosted-{entries}"));
        prefill(&dir, entries);
        let mut store = SessionStore::open(dir, "/workspace").expect("setup: open");
        let (read, written) = measure(&mut store);
        assert!(written >= LINE as u64, "setup: the new line was written");
        assert!(
            read <= READ_LIMIT,
            "{entries} records: {read} bytes read for one append"
        );
    }
}
