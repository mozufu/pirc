//! The same without a node: `SessionStore` owns the journal writer. A file of
//! its own, because the hosted side is configured for a whole process.
#![cfg(target_os = "linux")]
use pirc_agent::session_store::SessionStore;
mod append_support;
use append_support::{LINE, io, io_probe_cost, median, message, prefill};

#[test]
fn a_standalone_append_does_not_read_the_record_back() {
    let scratch = tempfile::tempdir().unwrap();
    for entries in [256usize, 4096] {
        let dir = scratch.path().join(format!("s-{entries}"));
        prefill(&dir, entries);
        let mut store = SessionStore::open(dir, "/workspace").expect("setup: open");
        store.append(message()).expect("setup: warm-up append");
        let probe = io_probe_cost();
        let mut read = Vec::new();
        for _ in 0..5 {
            let before = io();
            store.append(message()).expect("setup: append");
            read.push(io().since(before).rchar - probe.rchar);
        }
        let read = median(read);
        assert!(
            read <= 16 * LINE as u64,
            "{entries} records: {read} bytes read for one append"
        );
    }
}
