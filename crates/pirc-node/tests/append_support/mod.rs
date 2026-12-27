//! Shared fixture of the session-append tests. Synthetic data only.
//!
//! The persistence logic is the node's own (`Writes::apply_response`); the HTTP
//! transport in front of it is the existing test peer (`persistence_support`).
#![allow(dead_code)]
use pirc_agent::session_store::{EntryData, SessionEntry};
use pirc_protocol::{Message, UserContent};
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};

#[path = "../persistence_support/mod.rs"]
mod persistence_support;
#[path = "../scratch_support/mod.rs"]
mod scratch_support;

/// Bytes of every record line, newline included.
pub const LINE: usize = 1024;

pub struct Hosted {
    pub root: PathBuf,
    _scratch: tempfile::TempDir,
    _runtime: tokio::runtime::Runtime,
    _lease: pirc_node::persistence::Lease,
}

/// One node persistence scope for the whole test process, and the agent side
/// configured to use it (the setting is process-wide in the product).
pub fn hosted() -> &'static Hosted {
    static HOSTED: OnceLock<Hosted> = OnceLock::new();
    HOSTED.get_or_init(|| {
        let scratch = scratch_support::scratch_dir("cost-");
        let base = scratch.path().canonicalize().unwrap();
        let root = base.join("sessions");
        pirc_node::private_dir::create_private_dirs(&root).unwrap();
        let socket = base.join("s");
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .unwrap();
        let writes = Arc::new(pirc_node::persistence::Writes::default());
        let lease = writes
            .register(socket.to_str().unwrap(), &root, None)
            .expect("setup: persistence scope");
        {
            let _context = runtime.enter();
            let address = pirc_protocol::SocketPath::new(&socket).unwrap();
            let listener = tokio::net::UnixListener::bind(&address.path).expect("setup: socket");
            persistence_support::serve(listener, writes);
        }
        pirc_agent::state_io::configure(Some(lease.config.clone())).expect("setup: configure");
        Hosted {
            root,
            _scratch: scratch,
            _runtime: runtime,
            _lease: lease,
        }
    })
}

/// A user message entry whose JSON line is exactly `LINE` bytes.
pub fn record(index: usize, parent: Option<&str>) -> (String, String) {
    let id = format!("{index:08x}");
    let build = |text: String| {
        let entry = SessionEntry {
            id: id.clone(),
            parent_id: parent.map(str::to_owned),
            timestamp: 1_700_000_000_000 + index as u64,
            data: EntryData::Message(Message::User {
                content: UserContent::Text(text),
                timestamp: 1_700_000_000_000 + index as u64,
            }),
        };
        serde_json::to_string(&entry).unwrap()
    };
    let empty = build(String::new()).len() + 1;
    let filler: String = "synthetic words of a message "
        .chars()
        .cycle()
        .take(LINE - empty)
        .collect();
    let line = build(filler);
    assert_eq!(line.len() + 1, LINE, "setup: record size");
    (id, line)
}

/// The text of a message that makes `SessionStore::append` write `LINE` bytes.
pub fn message() -> EntryData {
    // The store picks the id (8 hex) and timestamp (13 digits) itself: same widths as `record`.
    let (_, line) = record(1, Some("00000000"));
    let value: serde_json::Value = serde_json::from_str(&line).unwrap();
    EntryData::Message(Message::User {
        content: UserContent::Text(value["message"]["content"].as_str().unwrap().to_owned()),
        timestamp: 1_700_000_000_001,
    })
}

/// Write a valid session with a header and `entries` records straight to disk.
pub fn prefill(dir: &Path, entries: usize) -> u64 {
    use std::os::unix::fs::OpenOptionsExt;
    pirc_node::private_dir::create_private_dirs(dir).unwrap();
    let header = SessionEntry {
        id: "00000000".into(),
        parent_id: None,
        timestamp: 1_700_000_000_000,
        data: EntryData::Session {
            session_id: "v21synthetic".into(),
            cwd: "/workspace".into(),
        },
    };
    let mut text = String::with_capacity((entries + 1) * LINE);
    text.push_str(&serde_json::to_string(&header).unwrap());
    text.push('\n');
    let mut parent = "00000000".to_owned();
    for index in 1..=entries {
        let (id, line) = record(index, Some(&parent));
        text.push_str(&line);
        text.push('\n');
        parent = id;
    }
    let path = dir.join(pirc_agent::session_store::SESSION_FILE);
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&path)
        .expect("setup: session file");
    std::io::Write::write_all(&mut file, text.as_bytes()).unwrap();
    file.sync_all().unwrap();
    text.len() as u64
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Io {
    pub rchar: u64,
    pub wchar: u64,
}
/// The kernel's I/O accounting of this process (all threads).
pub fn io() -> Io {
    let text = std::fs::read_to_string("/proc/self/io").expect("setup: /proc/self/io");
    let field = |name: &str| {
        text.lines()
            .find_map(|line| line.strip_prefix(name))
            .and_then(|rest| rest.trim_start_matches(':').trim().parse::<u64>().ok())
            .expect("setup: io field")
    };
    Io {
        rchar: field("rchar"),
        wchar: field("wchar"),
    }
}

impl Io {
    pub fn since(self, earlier: Io) -> Io {
        Io {
            rchar: self.rchar - earlier.rchar,
            wchar: self.wchar - earlier.wchar,
        }
    }
}

/// Reading /proc/self/io costs a fixed number of bytes itself; measure it once.
pub fn io_probe_cost() -> Io {
    let a = io();
    let b = io();
    b.since(a)
}

pub fn median(mut values: Vec<u64>) -> u64 {
    values.sort_unstable();
    values[values.len() / 2]
}
