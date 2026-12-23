//! A conversation that runs Claude Code, over real HTTP, Gateway, Node,
//! adapter, permission server and bubblewrap. A script stands in for the
//! installed program; the real one is never run. Linux only, and like the
//! native checkpoint suite it has no recorded transcript.
use std::fs;
use std::path::Path;
use std::process::Command;
use std::time::{Duration, Instant};

use pirc_conformance::{
    Api, Cluster, FirstSend, GatewayOptions, browser_headers, write_executable,
};
use serde_json::{Value, json};

/// The stand-in: the two probes, then one turn for each user message. It
/// says in its reply what its sandbox let it do.
const PROGRAM: &str = r#"#!/usr/bin/python3
import json, os, re, subprocess, sys

CLAUDE = os.path.join(os.environ["HOME"], ".claude")
CREDENTIALS = os.path.join(CLAUDE, ".credentials.json")
args = sys.argv[1:]

def signed_in():
    try:
        with open(CREDENTIALS) as file:
            return file.read() == "test-sign-in"
    except OSError:
        return False

if args == ["--version"]:
    print("2.1.400 (Claude Code)")
    sys.exit(0)
if args[:2] == ["auth", "status"]:
    print(json.dumps({"loggedIn": signed_in()}))
    sys.exit(0 if signed_in() else 1)

def argument(name):
    return args[args.index(name) + 1] if name in args else None

def say(record):
    print(json.dumps(record), flush=True)

def event(value):
    say({"type": "stream_event", "event": value, "parent_tool_use_id": None})

def message(identity, block, deltas, reason):
    event({"type": "message_start", "message": {"id": identity, "model": "claude-test"}})
    event({"type": "content_block_start", "index": 0, "content_block": block})
    for delta in deltas:
        event({"type": "content_block_delta", "index": 0, "delta": delta})
    event({"type": "content_block_stop", "index": 0})
    event({"type": "message_delta", "delta": {"stop_reason": reason}})
    event({"type": "message_stop"})

def writes(path, mode="w"):
    try:
        with open(path, mode) as file:
            file.write("x")
        return "yes"
    except OSError:
        return "no"

def approve(identity, name, value):
    with open(argument("--mcp-config")) as file:
        server = json.load(file)["mcpServers"]["pirc"]
    process = subprocess.Popen([server["command"], *server["args"]], text=True,
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def request(number, method, params):
        line = {"jsonrpc": "2.0", "id": number, "method": method, "params": params}
        process.stdin.write(json.dumps(line) + "\n")
        process.stdin.flush()
        return json.loads(process.stdout.readline())["result"]

    request(1, "initialize", {"protocolVersion": "2025-06-18"})
    answer = request(2, "tools/call", {"name": "approve", "arguments": {
        "tool_name": name, "input": value, "tool_use_id": identity}})
    process.stdin.close()
    process.wait()
    return json.loads(answer["content"][0]["text"])

session = argument("--session-id") or argument("--resume")
project = os.path.join(CLAUDE, "projects", re.sub("[^A-Za-z0-9]", "-", os.getcwd()))
transcript = os.path.join(project, session + ".jsonl")
resumed = "yes" if argument("--resume") and os.path.exists(transcript) else "no"
turns = 0

for line in sys.stdin:
    record = json.loads(line)
    if record.get("type") != "user":
        continue
    turns += 1
    text = json.dumps(record["message"]["content"])
    say({"type": "system", "subtype": "init", "session_id": session, "model": "claude-test",
         "apiKeySource": "none", "capabilities": ["interrupt_receipt_v1"]})
    saved = writes(transcript, "a")
    if "write-a-file" in text:
        identity = "toolu_%d_%d" % (os.getpid(), turns)
        value = {"file_path": os.path.join(os.getcwd(), "claude.txt"), "content": "x"}
        message("msg_call_%d" % turns,
                {"type": "tool_use", "id": identity, "name": "Write", "input": {}},
                [{"type": "input_json_delta", "partial_json": json.dumps(value)}], "tool_use")
        allowed = approve(identity, "Write", value)["behavior"] == "allow"
        outcome = writes(value["file_path"]) if allowed else "refused"
        say({"type": "user", "parent_tool_use_id": None, "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": identity, "content": outcome,
             "is_error": not allowed}]}})
        reply = "file=%s resumed=%s" % (outcome, resumed)
    else:
        reply = "signin=%s change=%s elsewhere=%s transcript=%s" % (
            "yes" if signed_in() else "no", writes(CREDENTIALS, "a"),
            writes(os.path.join(CLAUDE, "elsewhere")), saved)
    message("msg_reply_%d_%d" % (os.getpid(), turns), {"type": "text", "text": ""},
            [{"type": "text_delta", "text": reply}], "end_turn")
    say({"type": "result", "subtype": "success", "is_error": False, "result": reply,
         "total_cost_usd": 0.01, "usage": {"input_tokens": 1, "output_tokens": 1}})
"#;

/// Whether this machine runs the native sandbox and the stand-in.
fn available() -> bool {
    let available = cfg!(target_os = "linux")
        && Path::new("/usr/bin/python3").exists()
        && Command::new("bwrap")
            .args(["--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc"])
            .args(["--unshare-pid", "--", "/bin/true"])
            .output()
            .is_ok_and(|output| output.status.success());
    assert!(
        available || std::env::var_os("PIRC_CHECKPOINT_NATIVE_REQUIRED").is_none(),
        "native acceptance requires bubblewrap and python3"
    );
    if !available {
        eprintln!("Claude Code acceptance skipped: a usable bubblewrap is unavailable");
    }
    available
}

async fn get(api: &Api, path: &str) -> Value {
    let response = api.send("GET", path, &browser_headers(), None).await;
    assert_eq!(response.status, 200, "{path}: {}", response.body);
    response.body
}

async fn post(api: &Api, path: &str, body: Value) -> Value {
    let response = api.send("POST", path, &browser_headers(), Some(body)).await;
    assert!(
        (200..300).contains(&response.status),
        "{path}: {} {}",
        response.status,
        response.body
    );
    response.body
}

/// Poll the snapshot until `done` finds what it looks for.
async fn wait<T>(api: &Api, base: &str, mut done: impl FnMut(&Value) -> Option<T>) -> T {
    let deadline = Instant::now() + Duration::from_secs(60);
    loop {
        let snapshot = get(api, &format!("{base}/snapshot")).await;
        if let Some(found) = done(&snapshot) {
            return found;
        }
        assert!(Instant::now() < deadline, "timed out: {snapshot:#}");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

/// The run is over and an assistant message says `text`.
fn replied(snapshot: &Value, text: &str) -> Option<()> {
    let live = matches!(
        snapshot["run"]["status"].as_str(),
        Some("queued" | "running" | "waiting_input" | "stopping")
    );
    let said = snapshot["history"].as_array().is_some_and(|history| {
        history.iter().any(|entry| {
            entry["role"] == "assistant" && entry["content"].to_string().contains(text)
        })
    });
    (!live && said).then_some(())
}

async fn prompt(api: &Api, base: &str, command: &str, message: &str) {
    let lease = post(
        api,
        &format!("{base}/control/acquire"),
        json!({ "clientId": "web", "force": true }),
    )
    .await;
    let environment = get(api, &format!("{base}/environment")).await;
    post(
        api,
        &format!("{base}/commands"),
        json!({ "commandId": command, "clientId": "web",
            "generation": lease["lease"]["generation"],
            "expectedBinding": environment["binding"],
            "payload": { "type": "prompt", "message": message } }),
    )
    .await;
}

/// Allow the card of the run that waits for one.
async fn allow(api: &Api, base: &str) {
    let card = wait(api, base, |snapshot| {
        snapshot["interactions"]
            .as_array()?
            .iter()
            .find(|card| card["status"] == "pending")
            .cloned()
    })
    .await;
    assert!(card.to_string().contains("claude.txt"), "{card}");
    let id = card["id"].as_str().unwrap();
    post(
        api,
        &format!("{base}/interactions/{id}/answer"),
        json!({ "clientId": "web", "answer": { "confirmed": true } }),
    )
    .await;
}

#[tokio::test(flavor = "multi_thread")]
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
async fn a_claude_code_conversation_runs_in_the_native_sandbox() {
    if !available() {
        return;
    }
    let Some(mut cluster) = Cluster::start_with(GatewayOptions {
        node_env: vec![
            ("PIRC_SANDBOX_SRT", String::new()),
            (
                "PIRC_CLAUDE_CODE_PATH",
                "{run_dir}/claude-bin/claude".into(),
            ),
        ],
        ..Default::default()
    })
    .await
    else {
        return;
    };
    let api = cluster.api();
    let root = cluster.dir.path().canonicalize().unwrap();
    let claude = root.join("node-home/.claude");
    let state = "/api/claude-code/nodes/test";

    // Each state, read through the sandbox a conversation would get.
    assert_eq!(get(&api, state).await["state"], "not_installed");
    fs::create_dir_all(root.join("claude-bin")).unwrap();
    write_executable(&root.join("claude-bin/claude"), PROGRAM);
    assert_eq!(get(&api, state).await["state"], "not_signed_in");
    fs::create_dir_all(&claude).unwrap();
    fs::write(claude.join(".credentials.json"), "test-sign-in").unwrap();
    let ready = get(&api, state).await;
    assert_eq!(
        (&ready["state"], &ready["version"]),
        (&json!("ready"), &json!("2.1.400")),
        "{ready}"
    );

    let switched = api
        .send(
            "PUT",
            "/api/claude-code",
            &browser_headers(),
            Some(json!({ "enabled": true })),
        )
        .await;
    assert_eq!(switched.status, 200, "{}", switched.body);

    let started = FirstSend::new(&api, &browser_headers())
        .model("claude-code", "default")
        .message("Report.")
        .start()
        .await;
    wait(&api, &started.base, |snapshot| {
        replied(snapshot, "signin=yes change=no elsewhere=no transcript=yes")
    })
    .await;
    assert_eq!(
        fs::read_to_string(claude.join(".credentials.json")).unwrap(),
        "test-sign-in"
    );

    // A card, allowed, and the file it was for.
    let written = root.join("workspace/claude.txt");
    prompt(&api, &started.base, "write-1", "write-a-file").await;
    allow(&api, &started.base).await;
    wait(&api, &started.base, |snapshot| {
        replied(snapshot, "file=yes resumed=no")
    })
    .await;
    assert_eq!(fs::read_to_string(&written).unwrap(), "x");

    // A new runner resumes Claude Code's own session.
    cluster.restart_node(false).await;
    fs::remove_file(&written).unwrap();
    prompt(&api, &started.base, "write-2", "write-a-file").await;
    allow(&api, &started.base).await;
    wait(&api, &started.base, |snapshot| {
        replied(snapshot, "file=yes resumed=yes")
    })
    .await;
}
