//! Node-backed session writes refuse an oversized record before I/O, keep the
//! conversation usable, and report a partial multi-entry admission as unknown.

use std::io::{Read, Write as _};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use base64::Engine as _;
use pirc_agent::LocalBoxFuture;
use pirc_agent::agent::{Agent, AgentOptions};
use pirc_agent::capabilities::Capabilities;
use pirc_agent::config::{AgentConfig, HooksConfig, Limits};
use pirc_agent::feature::{BeforeStart, Feature};
use pirc_agent::rpc::{RpcUi, Write as EmitWrite, handle_command};
use pirc_agent::session_store::{EntryData, SessionStore};
use pirc_agent::signal::AbortSignal;
use pirc_agent::state_io;
use pirc_agent::ui::Ui;
use pirc_policy::PathPolicy;
use pirc_protocol::{InferenceConfig, Message, UserBlock, UserContent};
use serde_json::{Value, json};

fn read_or_empty(path: &Path) -> Vec<u8> {
    std::fs::read(path).unwrap_or_default()
}

fn serve_persistence(stream: &mut UnixStream, appends: &AtomicUsize) -> std::io::Result<()> {
    let mut request = Vec::new();
    let mut buffer = [0u8; 8192];
    let head_end = loop {
        if let Some(position) = request.windows(4).position(|window| window == b"\r\n\r\n") {
            break position + 4;
        }
        let read = stream.read(&mut buffer)?;
        if read == 0 {
            return Ok(());
        }
        request.extend_from_slice(&buffer[..read]);
    };
    let head = String::from_utf8_lossy(&request[..head_end]).into_owned();
    let length: usize = head
        .lines()
        .find_map(|line| {
            let (name, value) = line.split_once(':')?;
            name.eq_ignore_ascii_case("content-length")
                .then(|| value.trim().parse().ok())
                .flatten()
        })
        .unwrap_or(0);
    while request.len() < head_end + length {
        let read = stream.read(&mut buffer)?;
        if read == 0 {
            return Ok(());
        }
        request.extend_from_slice(&buffer[..read]);
    }
    let value: Value = serde_json::from_slice(&request[head_end..head_end + length]).unwrap();
    let op = value["op"].as_str().unwrap_or("");
    let path = PathBuf::from(value["path"].as_str().unwrap_or(""));
    let (status, reply) = match op {
        "session_open" | "session_snapshot" => {
            let hash = pirc_agent::journal::digest(&read_or_empty(&path));
            ("200 OK", json!({"ok": true, "hash": hash}))
        }
        "session_append" => {
            let data = base64::engine::general_purpose::STANDARD
                .decode(value["data"].as_str().unwrap_or(""))
                .unwrap();
            let append: Value = serde_json::from_slice(&data).unwrap();
            let raw = read_or_empty(&path);
            let expected = pirc_agent::journal::digest(&raw);
            if append["expected"].as_str() != Some(expected.as_str()) {
                (
                    "400 Bad Request",
                    json!({"ok": false, "error": "writer_stale_reopen"}),
                )
            } else {
                let mut line = serde_json::to_vec(&append["entry"]).unwrap();
                line.push(b'\n');
                let mut next = raw;
                next.extend_from_slice(&line);
                std::fs::write(&path, next).unwrap();
                appends.fetch_add(1, Ordering::SeqCst);
                ("200 OK", json!({"ok": true}))
            }
        }
        _ => (
            "400 Bad Request",
            json!({"ok": false, "error": "persistence_refused"}),
        ),
    };
    let reply = serde_json::to_vec(&reply).unwrap();
    let head = format!(
        "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        reply.len()
    );
    stream.write_all(head.as_bytes())?;
    stream.write_all(&reply)?;
    stream.flush()
}

struct FakePersistence {
    socket: PathBuf,
    appends: Arc<AtomicUsize>,
    _dir: tempfile::TempDir,
}

impl FakePersistence {
    fn start() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let socket = dir.path().join("p.sock");
        let listener = UnixListener::bind(&socket).unwrap();
        let appends = Arc::new(AtomicUsize::new(0));
        let counter = appends.clone();
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(mut stream) = stream else { break };
                let _ = serve_persistence(&mut stream, &counter);
            }
        });
        Self {
            socket,
            appends,
            _dir: dir,
        }
    }

    fn appends(&self) -> usize {
        self.appends.load(Ordering::SeqCst)
    }
}

fn image_message(sizes: &[usize]) -> EntryData {
    let mut blocks = vec![UserBlock::Text {
        text: "look".into(),
        text_signature: None,
    }];
    for size in sizes {
        blocks.push(UserBlock::Image {
            data: base64::engine::general_purpose::STANDARD.encode(vec![0u8; *size]),
            mime_type: "image/png".into(),
        });
    }
    EntryData::Message(Message::User {
        content: UserContent::Blocks(blocks),
        timestamp: 1,
    })
}

fn plain_user(text: &str) -> EntryData {
    EntryData::Message(Message::User {
        content: UserContent::Text(text.into()),
        timestamp: 1,
    })
}

fn config(workspace: &Path) -> AgentConfig {
    let workspace = workspace.canonicalize().unwrap().display().to_string();
    AgentConfig {
        config_dir: format!("{workspace}/../config"),
        workspace: workspace.clone(),
        models: serde_json::from_value(json!({
            "providers": {
                "fake": {
                    "api": "openai-completions",
                    "baseUrl": "https://example.test",
                    "models": [{"id": "main", "contextWindow": 8192, "maxTokens": 512}]
                }
            },
            "defaultModel": {"provider": "fake", "id": "main"}
        }))
        .unwrap(),
        default_model: None,
        allowed_paths: vec![workspace.clone()],
        protected_paths: Vec::new(),
        project_root: workspace.clone(),
        warnings: Vec::new(),
        path_policy: PathPolicy {
            allow_write: vec![workspace],
            ..PathPolicy::default()
        },
        sandboxed: false,
        own_folder_only: false,
        added_folders: Vec::new(),
        env: Vec::new(),
        hooks: HooksConfig::default(),
        limits: Limits::default(),
        features: Default::default(),
        role_dirs: Vec::new(),
        system_prompt: Vec::new(),
        mode: pirc_protocol::mode::default_work(),
    }
}

fn agent(dir: &Path, features: Vec<Rc<dyn Feature>>) -> Rc<Agent> {
    let workspace = dir.join("workspace");
    let session = dir.join("session");
    std::fs::create_dir_all(&workspace).unwrap();
    std::fs::create_dir_all(&session).unwrap();
    let config = config(&workspace);
    let store = SessionStore::open(session, &config.workspace).unwrap();
    let emit: EmitWrite = Rc::new(|_| {});
    let ui: Rc<dyn Ui> = RpcUi::new(emit.clone());
    Agent::new(AgentOptions {
        config,
        capabilities: Capabilities::default(),
        role: None,
        store,
        emit,
        ui,
        has_ui: false,
        tools: Vec::new(),
        features,
        acquire_write: None,
        allowed_tools: None,
        stream_override: None,
    })
}

struct HugeHidden;

impl Feature for HugeHidden {
    fn name(&self) -> &'static str {
        "huge-hidden"
    }
    fn before_model_start<'a>(
        &'a self,
        _agent: &'a Rc<Agent>,
        _signal: &'a AbortSignal,
    ) -> LocalBoxFuture<'a, Result<Option<BeforeStart>, String>> {
        Box::pin(async {
            Ok(Some(BeforeStart {
                system_prompt: None,
                messages: vec![Message::Custom {
                    custom_type: "huge-hidden".into(),
                    content: "x".repeat(6 * 1024 * 1024),
                    display: false,
                    details: None,
                    timestamp: 1,
                }],
            }))
        })
    }
}

#[tokio::test]
async fn node_backed_writes_refuse_oversized_records_before_io_without_poisoning_the_store() {
    let persistence = FakePersistence::start();
    state_io::configure(Some(InferenceConfig {
        socket_path: persistence.socket.display().to_string(),
        token: "test-token".into(),
    }))
    .unwrap();

    tokio::task::LocalSet::new()
        .run_until(async {
            for sizes in [vec![5_000_000], vec![700_000; 7]] {
                let dir = tempfile::tempdir().unwrap();
                let session = dir.path().join("session");
                std::fs::create_dir_all(&session).unwrap();
                let mut store = SessionStore::open(session.clone(), "/work").unwrap();
                let before = persistence.appends();
                let error = store.append(image_message(&sizes)).unwrap_err();
                assert_eq!(error, state_io::SESSION_RECORD_TOO_LARGE);
                assert!(error.contains("large"), "{error}");
                assert!(error.contains("limit"), "{error}");
                assert!(!store.write_failed());
                assert_eq!(persistence.appends(), before);

                store.append(plain_user("plain text")).unwrap();
                assert_eq!(persistence.appends(), before + 1);
                assert!(!store.write_failed());
                let reopened = SessionStore::open(session, "/work").unwrap();
                assert!(reopened.all_messages().iter().any(|message| {
                    matches!(message, Message::User { content: UserContent::Text(text), .. } if text == "plain text")
                }));
            }

            let dir = tempfile::tempdir().unwrap();
            let clean = agent(dir.path(), Vec::new());
            let before = persistence.appends();
            let image = base64::engine::general_purpose::STANDARD.encode(vec![0u8; 5_000_000]);
            let command = json!({
                "type": "prompt",
                "message": "look at this",
                "images": [{"type":"image","data":image,"mimeType":"image/png"}]
            });
            let error = handle_command(&clean, &command).await.unwrap_err();
            assert_eq!(error, state_io::SESSION_RECORD_TOO_LARGE);
            assert!(error.contains("limit"));
            assert_eq!(persistence.appends(), before);
            clean.idle().await;

            handle_command(&clean, &json!({"type":"prompt","message":"plain text"}))
                .await
                .unwrap();
            clean.abort();
            clean.idle().await;
            assert!(clean.all_messages().iter().any(|message| {
                matches!(message, Message::User { content: UserContent::Text(text), .. } if text == "plain text")
            }));

            let dir = tempfile::tempdir().unwrap();
            let partial = agent(dir.path(), vec![Rc::new(HugeHidden)]);
            let before = persistence.appends();
            let error = handle_command(&partial, &json!({"type":"prompt","message":"hello"}))
                .await
                .unwrap_err();
            assert!(error.contains("Message admission could not be confirmed"), "{error}");
            assert_ne!(error, state_io::SESSION_RECORD_TOO_LARGE);
            assert_eq!(persistence.appends(), before + 1);
            partial.idle().await;
            assert!(partial.all_messages().iter().any(|message| {
                matches!(message, Message::User { content: UserContent::Text(text), .. } if text == "hello")
            }));
        })
        .await;
}
