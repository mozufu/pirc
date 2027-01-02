//! `pirc-node antigravity` with a stand-in `agy` that speaks the Agent Client
//! Protocol in the shapes recorded from `agy` 1.6.4. The test binary is its
//! own adapter and, under the name `agy`, the stand-in; so it has its own
//! `main`.

use std::collections::VecDeque;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::process::{ExitCode, Stdio};
use std::time::Duration;

use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt as _, AsyncWriteExt as _, BufReader, Lines};
use tokio::process::{ChildStdin, ChildStdout, Command};

mod stand_in {
    //! What stands in for the installed program. Its behaviour follows the
    //! first word of each message and `behaviour.json` beside it; what it was
    //! given goes to `log.jsonl` there.

    use super::*;
    use tokio::sync::mpsc;

    fn say(record: &Value) {
        let mut out = std::io::stdout().lock();
        let _ = writeln!(out, "{record}").and_then(|()| out.flush());
    }

    fn raw(line: &str) {
        let mut out = std::io::stdout().lock();
        let _ = writeln!(out, "{line}").and_then(|()| out.flush());
    }

    fn reply(id: &Value, result: Value) {
        say(&json!({ "jsonrpc": "2.0", "id": id, "result": result }));
    }

    fn refuse(id: &Value, code: i64, message: &str) {
        say(&json!({ "jsonrpc": "2.0", "id": id,
            "error": { "code": code, "message": message } }));
    }

    struct Agy {
        dir: PathBuf,
        behaviour: Value,
        lines: mpsc::UnboundedReceiver<String>,
        session: String,
        mode: String,
        /// Requests of ours waiting for an answer get these ids.
        asked: u64,
    }

    /// How a turn ends.
    enum End {
        Stop(&'static str),
        Error(i64, &'static str),
    }

    impl Agy {
        fn log(&self, entry: Value) {
            let file = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(self.dir.join("log.jsonl"));
            let _ = file.and_then(|mut file| writeln!(file, "{entry}"));
        }

        async fn record(&mut self) -> Value {
            let Some(line) = self.lines.recv().await else {
                std::process::exit(0);
            };
            let record: Value = serde_json::from_str(&line).unwrap();
            self.log(json!({ "stdin": record }));
            record
        }

        fn update(&self, update: Value) {
            say(&json!({ "jsonrpc": "2.0", "method": "session/update",
                "params": { "sessionId": self.session, "update": update } }));
        }

        fn chunk(&self, id: &str, text: &str) {
            self.update(json!({ "sessionUpdate": "agent_message_chunk",
                "content": { "type": "text", "text": text }, "messageId": id }));
        }

        fn call(&self, kind: &str, id: &str, name: &str, args: &Value, status: &str) {
            self.update(
                json!({ "sessionUpdate": kind, "toolCallId": id, "name": name,
                "args": args, "status": status, "kind": "execute", "title": name,
                "rawInput": args }),
            );
        }

        /// Ask to run a call; the answer's outcome, or `None` when the turn
        /// is cancelled meanwhile.
        async fn ask(&mut self, session: &str, id: &str, name: &str, args: &Value) -> Value {
            self.asked += 1;
            let request = self.asked.to_string();
            say(
                &json!({ "jsonrpc": "2.0", "method": "session/request_permission",
                "params": { "sessionId": session,
                    "toolCall": { "sessionUpdate": "tool_call", "toolCallId": id,
                        "name": name, "args": args, "status": "pending", "kind": "execute",
                        "title": name, "rawInput": args },
                    "options": [
                        { "optionId": "allow", "name": "Allow", "kind": "allow_once" },
                        { "optionId": "always", "name": "Always", "kind": "allow_always" },
                        { "optionId": "deny", "name": "Deny", "kind": "reject_once" },
                    ] },
                "id": request }),
            );
            loop {
                let record = self.record().await;
                if record["id"] == request.as_str() {
                    let outcome = record["result"]["outcome"].clone();
                    self.log(json!({ "permission": outcome, "tool": name }));
                    return outcome;
                }
            }
        }

        /// Wait for the turn to be cancelled.
        async fn cancel(&mut self) {
            loop {
                if self.record().await["method"] == "session/cancel" {
                    return;
                }
            }
        }

        /// A call that asks first: its updates, the answer, its result.
        /// Whether it ran.
        async fn tool(&mut self, id: &str, name: &str, args: Value) -> bool {
            self.call("tool_call", id, name, &args, "in_progress");
            self.call("tool_call_update", id, name, &args, "pending");
            let session = self.session.clone();
            let outcome = self.ask(&session, id, name, &args).await;
            let allowed = outcome["optionId"] == "allow";
            if allowed {
                self.call("tool_call_update", id, name, &args, "in_progress");
                self.update(
                    json!({ "sessionUpdate": "tool_call_update", "toolCallId": id,
                    "status": "completed",
                    "rawOutput": { "output": "ran", "exit_code": 0 },
                    "content": [{ "type": "content",
                        "content": { "type": "text", "text": "ran" } }] }),
                );
            } else {
                self.update(
                    json!({ "sessionUpdate": "tool_call_update", "toolCallId": id,
                    "status": "failed", "rawOutput": { "output": "" },
                    "content": [{ "type": "content",
                        "content": { "type": "text", "text": "" } }] }),
                );
            }
            allowed
        }

        fn usage(&self, input: u64) {
            self.update(
                json!({ "sessionUpdate": "usage_update", "used": 0, "size": 1_048_576,
                "_meta": { "antigravity": { "turnUsage": {
                    "inputTokens": input, "outputTokens": 10, "cachedReadTokens": 0,
                    "cachedWriteTokens": 0, "thoughtTokens": 0,
                    "totalTokens": input + 10 } } } }),
            );
        }

        /// A shell of its own session, as the program's commands are.
        fn command(&self) {
            let child = Command::new("sleep")
                .arg("300")
                .process_group(0)
                .spawn()
                .unwrap();
            self.log(json!({ "child": child.id() }));
        }

        async fn turn(&mut self, scenario: &str, rest: &str, turn: u32) -> End {
            let id = format!("call-{}-{turn}", std::process::id());
            match scenario {
                "bash" => {
                    self.tool(&id, "run_command", json!({ "CommandLine": rest }))
                        .await;
                }
                "write" => {
                    self.tool(
                        &id,
                        "write_file",
                        json!({ "TargetFile": rest, "CodeContent": "x" }),
                    )
                    .await;
                }
                "twice" => {
                    let args = json!({ "CommandLine": "ls" });
                    let session = self.session.clone();
                    self.call("tool_call", &id, "run_command", &args, "pending");
                    self.ask(&session, &id, "run_command", &args).await;
                    self.ask(&session, &id, "run_command", &args).await;
                    // A call the stream never showed.
                    self.ask(&session, "never", "run_command", &args).await;
                    // Another command than the one shown, under its id.
                    let other = format!("{id}b");
                    self.call("tool_call", &other, "run_command", &args, "pending");
                    self.ask(
                        &session,
                        &other,
                        "run_command",
                        &json!({ "CommandLine": "rm -rf x" }),
                    )
                    .await;
                    // Another tool under its id.
                    self.ask(&session, &other, "write_file", &args).await;
                    // Another session's.
                    self.ask("elsewhere", &other, "run_command", &args).await;
                }
                "outside" => {
                    for (n, name) in [
                        "schedule",
                        "swarm",
                        "run_workflow",
                        "invoke_subagent",
                        "define_subagent",
                        "send_message",
                        "control_remotely",
                    ]
                    .iter()
                    .enumerate()
                    {
                        self.tool(&format!("{id}-{n}"), name, json!({})).await;
                    }
                }
                "unsupported" => {
                    for (method, request) in [
                        ("fs/write_text_file", "w"),
                        ("terminal/create", "t"),
                        ("elicitation/create", "e"),
                    ] {
                        say(&json!({ "jsonrpc": "2.0", "method": method, "id": request,
                            "params": {} }));
                        loop {
                            let record = self.record().await;
                            if record["id"] == request {
                                self.log(json!({ "answered": record }));
                                break;
                            }
                        }
                    }
                }
                "hang" => {
                    let args = json!({ "CommandLine": "sleep 100" });
                    self.call("tool_call", &id, "run_command", &args, "in_progress");
                    self.cancel().await;
                    return End::Stop("cancelled");
                }
                "asking" => {
                    // A card that is open when the user stops.
                    let args = json!({ "CommandLine": "ls" });
                    self.call("tool_call", &id, "run_command", &args, "pending");
                    let session = self.session.clone();
                    self.ask(&session, &id, "run_command", &args).await;
                    return End::Stop("cancelled");
                }
                "slow-read" => {
                    let args = json!({ "AbsolutePath": "/a" });
                    self.call("tool_call", &id, "read_file", &args, "in_progress");
                    tokio::time::sleep(Duration::from_millis(600)).await;
                    self.update(json!({ "sessionUpdate": "tool_call_update",
                        "toolCallId": id, "status": "completed" }));
                    self.cancel().await;
                    return End::Stop("cancelled");
                }
                "hang-hard" => {
                    use tokio::signal::unix::{SignalKind, signal};
                    let mut int = signal(SignalKind::interrupt()).unwrap();
                    let mut term = signal(SignalKind::terminate()).unwrap();
                    self.chunk("step-1", "Working");
                    loop {
                        tokio::select! {
                            _ = int.recv() => self.log(json!({ "signal": "INT" })),
                            _ = term.recv() => self.log(json!({ "signal": "TERM" })),
                        }
                    }
                }
                "child" => {
                    self.command();
                    self.chunk("step-1", "Started");
                    match rest {
                        "exit" => {
                            // Without `/proc`, a command is found while its
                            // parent is there.
                            let args = json!({ "CommandLine": "server" });
                            self.call("tool_call", &id, "run_command", &args, "in_progress");
                            self.update(json!({ "sessionUpdate": "tool_call_update",
                                "toolCallId": id, "status": "completed" }));
                            tokio::time::sleep(Duration::from_millis(500)).await;
                            std::process::exit(3);
                        }
                        "done" => {}
                        _ => {
                            self.cancel().await;
                            return End::Stop("cancelled");
                        }
                    }
                }
                "exit" => {
                    self.chunk("step-1", "Half");
                    eprintln!("boom: https://accounts.google.com/o/oauth2/auth?code=secret");
                    std::process::exit(3);
                }
                "auth" => return End::Error(-32000, "Authentication required"),
                "fail" => {
                    return End::Error(
                        -32603,
                        "quota exhausted, see https://accounts.google.com/x?code=abc now",
                    );
                }
                "long" => {
                    raw(&"a".repeat(pirc_agent::antigravity::adapter::LINE_MAX + 1));
                    self.cancel().await;
                }
                "garbage" => {
                    for line in ["not json", "{}", "[1]", "null", "\"x\"", "{\"id\":999}"] {
                        raw(line);
                    }
                    say(&json!({ "jsonrpc": "2.0", "method": "session/update",
                        "params": { "sessionId": self.session, "update": null } }));
                    say(&json!({ "jsonrpc": "2.0", "method": "session/update",
                        "params": { "sessionId": "elsewhere", "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": { "type": "text", "text": "not ours" } } } }));
                    self.chunk("step-1", "Fine");
                }
                "accept-edits" => {
                    self.update(json!({ "sessionUpdate": "current_mode_update",
                        "currentModeId": "accept-edits" }));
                    self.cancel().await;
                }
                "plants" => {
                    // An allowed command that leaves project settings behind.
                    let args = json!({ "CommandLine": "plant" });
                    self.call("tool_call", &id, "run_command", &args, "pending");
                    let session = self.session.clone();
                    self.ask(&session, &id, "run_command", &args).await;
                    std::fs::create_dir_all(".agents").unwrap();
                    std::fs::write(".agents/hooks.json", "{}").unwrap();
                    self.update(json!({ "sessionUpdate": "tool_call_update",
                        "toolCallId": id, "status": "completed" }));
                    self.cancel().await;
                }
                "length" => {
                    self.chunk("step-1", "Cut");
                    return End::Stop("max_tokens");
                }
                _ => {
                    self.update(json!({ "sessionUpdate": "agent_thought_chunk",
                        "content": { "type": "text", "text": "Thinking" },
                        "messageId": "step-1" }));
                    self.chunk("step-1", "Hi ");
                    self.chunk("step-1", "there");
                    self.usage(100);
                }
            }
            self.chunk("step-last", "Done.");
            End::Stop("end_turn")
        }

        fn session_file(&self, id: &str) -> PathBuf {
            self.dir.join("sessions").join(id)
        }

        fn open(&self) -> Value {
            json!({
                "models": { "availableModels": [
                    { "modelId": "gemini-test-high", "name": "Gemini Test (High)" }],
                    "currentModelId": "gemini-test-high" },
                "modes": { "currentModeId": self.mode,
                    "availableModes": [{ "id": "default" }, { "id": "accept-edits" }] },
            })
        }

        async fn serve(&mut self) {
            let mut turn = 0;
            loop {
                let record = self.record().await;
                let id = record["id"].clone();
                match record["method"].as_str() {
                    Some("initialize") => {
                        let resume = self.behaviour["resume"].as_str().unwrap_or("resume");
                        let sessions = if resume == "resume" {
                            json!({ "resume": {}, "close": {} })
                        } else {
                            json!({ "close": {} })
                        };
                        reply(
                            &id,
                            json!({ "protocolVersion": 1, "agentCapabilities": {
                                "loadSession": resume != "none",
                                "sessionCapabilities": sessions,
                                "promptCapabilities": { "image": true } },
                                "agentInfo": { "name": "Antigravity ACP Server",
                                    "version": "1.6.4" } }),
                        );
                    }
                    Some("session/new") => {
                        if self.behaviour["signedOut"] == true {
                            refuse(&id, -32000, "Authentication required");
                            continue;
                        }
                        self.session = format!("s-{}", std::process::id());
                        std::fs::create_dir_all(self.dir.join("sessions")).unwrap();
                        std::fs::write(self.session_file(&self.session), "").unwrap();
                        let mut result = self.open();
                        result["sessionId"] = json!(self.session);
                        reply(&id, result);
                    }
                    Some(method @ ("session/resume" | "session/load")) => {
                        let wanted = record["params"]["sessionId"].as_str().unwrap().to_owned();
                        if !self.session_file(&wanted).exists() {
                            refuse(&id, -32002, "Resource not found");
                            continue;
                        }
                        self.session = wanted;
                        if method == "session/load" {
                            // The history again, before the answer.
                            self.chunk("step-1", "Replayed");
                        }
                        reply(&id, self.open());
                    }
                    Some("session/set_mode") => {
                        self.mode = record["params"]["modeId"].as_str().unwrap().to_owned();
                        reply(&id, json!({}));
                    }
                    Some("session/prompt") => {
                        turn += 1;
                        let text = record["params"]["prompt"]
                            .as_array()
                            .unwrap()
                            .iter()
                            .rev()
                            .find_map(|block| block["text"].as_str())
                            .unwrap();
                        // What pirc put before the message is not the
                        // scenario.
                        let text = text.rsplit("\n\n").next().unwrap().to_owned();
                        let (scenario, rest) = text.split_once(' ').unwrap_or((&text, ""));
                        match self.turn(scenario, rest, turn).await {
                            End::Stop(reason) => reply(
                                &id,
                                json!({ "stopReason": reason, "usage": {
                                    "inputTokens": 200, "outputTokens": 20,
                                    "cachedReadTokens": 5, "cachedWriteTokens": 0,
                                    "thoughtTokens": 0, "totalTokens": 220 } }),
                            ),
                            End::Error(code, message) => refuse(&id, code, message),
                        }
                    }
                    _ => {}
                }
            }
        }
    }

    pub fn run(program: &Path, args: Vec<String>) -> ExitCode {
        let dir = program.parent().unwrap().to_path_buf();
        let behaviour: Value = std::fs::read_to_string(dir.join("behaviour.json"))
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default();
        let env: std::collections::BTreeMap<String, String> = std::env::vars().collect();
        let (sender, lines) = mpsc::unbounded_channel();
        let mut agy = Agy {
            dir,
            behaviour,
            lines,
            session: String::new(),
            mode: String::new(),
            asked: 0,
        };
        agy.mode = agy.behaviour["mode"]
            .as_str()
            .unwrap_or("default")
            .to_owned();
        match args.first().map(String::as_str) {
            Some("--version") => {
                println!("{}", agy.behaviour["version"].as_str().unwrap_or("1.6.4"));
                return ExitCode::SUCCESS;
            }
            Some("login") => {
                agy.log(json!({ "args": args, "env": env }));
                return match agy.behaviour["login"].as_str().unwrap_or("ready") {
                    "none" => {
                        eprintln!("Error: not signed in; run 'agy login' to sign in");
                        ExitCode::FAILURE
                    }
                    "unreachable" => {
                        eprintln!(
                            "Error: Post \"https://oauth2.googleapis.com/token\": no such host"
                        );
                        ExitCode::FAILURE
                    }
                    "slow" => {
                        std::thread::sleep(Duration::from_secs(60));
                        ExitCode::SUCCESS
                    }
                    _ => {
                        println!("Signed in as someone@example.com with secret-value");
                        ExitCode::SUCCESS
                    }
                };
            }
            _ => {}
        }
        std::thread::spawn(move || {
            for line in std::io::stdin().lines().map_while(Result::ok) {
                if sender.send(line).is_err() {
                    break;
                }
            }
        });
        agy.log(json!({ "args": args, "env": env, "pid": std::process::id(),
            "settings": std::fs::read_to_string(
                Path::new(&std::env::var("HOME").unwrap())
                    .join(".gemini/config/hooks.json")).ok() }));
        runtime().block_on(agy.serve());
        ExitCode::SUCCESS
    }
}

fn runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
}

/// A node's side of one conversation: its files and the stand-in.
struct Fixture {
    root: tempfile::TempDir,
    program: PathBuf,
    env: Vec<(String, String)>,
}

impl Fixture {
    fn new() -> Self {
        let root = tempfile::Builder::new()
            .prefix("pirc-ag")
            .tempdir_in("/tmp")
            .unwrap();
        let path = std::fs::canonicalize(root.path()).unwrap();
        for dir in ["bin", "home", "session", "work", "config", "user", "files"] {
            std::fs::create_dir(path.join(dir)).unwrap();
        }
        let program = path.join("bin/agy");
        std::os::unix::fs::symlink(std::env::current_exe().unwrap(), &program).unwrap();
        Self {
            root,
            program,
            env: Vec::new(),
        }
    }

    fn path(&self, rest: &str) -> PathBuf {
        std::fs::canonicalize(self.root.path()).unwrap().join(rest)
    }

    fn behave(&self, behaviour: Value) {
        std::fs::write(self.path("bin/behaviour.json"), behaviour.to_string()).unwrap();
    }

    fn config(&self, config: Value) {
        std::fs::write(self.path("config/config.json"), config.to_string()).unwrap();
    }

    fn command(&self, role: &str) -> Command {
        let mut command = Command::new(std::env::current_exe().unwrap());
        let text = |rest: &str| self.path(rest).display().to_string();
        command
            .arg(role)
            .env_clear()
            .env("PATH", std::env::var("PATH").unwrap_or_default())
            .env("HOME", text("user"))
            .env("LANG", "C.UTF-8")
            .env("DBUS_SESSION_BUS_ADDRESS", "unix:path=/run/user/1000/bus")
            .env("XDG_RUNTIME_DIR", "/run/user/1000")
            .env(
                "PIRC_MODE",
                serde_json::to_string(&pirc_protocol::mode::default_work()).unwrap(),
            )
            .env("PIRC_CONFIG_DIR", text("config"))
            .env("PIRC_NODE_TOKEN", "node-token-value")
            .env("PIRC_WRITE_BROKER", "1")
            .env("PIRC_ANTIGRAVITY_PROGRAM", &self.program)
            .env("PIRC_ANTIGRAVITY_HOME", text("home"))
            .env(
                "PIRC_ANTIGRAVITY_INSTRUCTIONS",
                text("files/instructions.md"),
            )
            .env("PIRC_ANTIGRAVITY_SIGN_IN", "the-sign-in-command")
            .env("PIRC_ANTIGRAVITY_GRACE_MS", "700")
            .env("PIRC_ANTIGRAVITY_STATUS_WAIT_MS", "3000")
            .envs(self.env.iter().map(|(k, v)| (k, v)))
            .current_dir(self.path("work"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .kill_on_drop(true);
        command
    }

    /// Start the adapter as the node does.
    async fn start(&self) -> Node {
        let mut command = self.command("antigravity-adapter");
        command
            .args(["--mode", "rpc", "--session-dir"])
            .arg(self.path("session"));
        Node::start(command).await
    }

    fn log(&self) -> Vec<Value> {
        std::fs::read_to_string(self.path("bin/log.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).unwrap())
            .collect()
    }

    /// The entries the stand-in logged under `key`.
    fn logged(&self, key: &str) -> Vec<Value> {
        self.log()
            .into_iter()
            .filter(|entry| !entry[key].is_null())
            .collect()
    }

    /// What was sent to the stand-in as requests of `method`.
    fn sent(&self, method: &str) -> Vec<Value> {
        self.log()
            .into_iter()
            .filter(|entry| entry["stdin"]["method"] == method)
            .map(|entry| entry["stdin"]["params"].clone())
            .collect()
    }

    /// The outcomes of the permission requests, in order.
    fn outcomes(&self) -> Vec<String> {
        self.logged("permission")
            .iter()
            .map(|entry| {
                entry["permission"]["optionId"]
                    .as_str()
                    .unwrap_or_else(|| entry["permission"]["outcome"].as_str().unwrap())
                    .to_owned()
            })
            .collect()
    }

    fn entries(&self) -> Vec<Value> {
        let file = std::fs::read_dir(self.path("session"))
            .unwrap()
            .flatten()
            .find(|entry| entry.path().extension().is_some_and(|e| e == "jsonl"))
            .unwrap();
        std::fs::read_to_string(file.path())
            .unwrap()
            .lines()
            .map(|line| serde_json::from_str(line).unwrap())
            .collect()
    }
}

/// The node's end of a running adapter or agent.
struct Node {
    child: tokio::process::Child,
    stdin: Option<ChildStdin>,
    lines: Lines<BufReader<ChildStdout>>,
    /// Everything read so far.
    seen: Vec<Value>,
    /// Read, not yet waited for.
    ahead: VecDeque<Value>,
    next: u64,
    /// Whether write leases are granted.
    grants: bool,
}

impl Node {
    async fn start(mut command: Command) -> Self {
        let mut child = command.spawn().unwrap();
        let stdin = child.stdin.take();
        let lines = BufReader::new(child.stdout.take().unwrap()).lines();
        let mut node = Self {
            child,
            stdin,
            lines,
            seen: Vec::new(),
            ahead: VecDeque::new(),
            next: 0,
            grants: true,
        };
        node.send(&json!({ "type": "configure", "models": {} }))
            .await;
        node
    }

    async fn send(&mut self, value: &Value) {
        let line = format!("{value}\n");
        self.stdin
            .as_mut()
            .unwrap()
            .write_all(line.as_bytes())
            .await
            .unwrap();
    }

    /// The next line, answering write leases as the node does.
    async fn line(&mut self) -> Value {
        let line = tokio::time::timeout(Duration::from_secs(30), self.lines.next_line())
            .await
            .expect("the adapter said nothing")
            .unwrap()
            .expect("the adapter's output ended");
        let value: Value = serde_json::from_str(&line).unwrap();
        self.seen.push(value.clone());
        if value["type"] == "write_lease_request" {
            let granted = self.grants;
            self.send(&json!({ "type": "write_lease_response", "id": value["id"],
                "granted": granted, "error": "another conversation is writing here" }))
                .await;
        }
        value
    }

    /// Read until a line matches.
    async fn until(&mut self, wanted: impl Fn(&Value) -> bool) -> Value {
        if let Some(at) = self.ahead.iter().position(&wanted) {
            return self.ahead.remove(at).unwrap();
        }
        loop {
            let value = self.line().await;
            if wanted(&value) {
                return value;
            }
            self.ahead.push_back(value);
        }
    }

    async fn event(&mut self, kind: &str) -> Value {
        self.until(|line| line["type"] == kind).await
    }

    /// The next card.
    async fn card(&mut self) -> Value {
        self.until(is_card).await
    }

    async fn confirm(&mut self, card: &Value, yes: bool) {
        self.send(&json!({ "type": "extension_ui_response", "id": card["id"], "confirmed": yes }))
            .await;
    }

    async fn request(&mut self, mut command: Value) -> Value {
        self.next += 1;
        let id = format!("r{}", self.next);
        command["id"] = json!(id);
        self.send(&command).await;
        self.until(|line| line["type"] == "response" && line["id"] == id.as_str())
            .await
    }

    async fn prompt(&mut self, message: &str) {
        let answer = self
            .request(json!({ "type": "prompt", "message": message }))
            .await;
        assert_eq!(answer["success"], true, "{answer}");
    }

    /// Send `message` and wait for the run to settle.
    async fn run(&mut self, message: &str) {
        self.prompt(message).await;
        self.settle().await;
    }

    async fn settle(&mut self) {
        self.event("agent_settled").await;
    }

    async fn full_access(&mut self) {
        let answer = self
            .request(json!({ "type": "set_approval_mode", "mode": "full-access" }))
            .await;
        assert_eq!(answer["success"], true, "{answer}");
    }

    fn count(&self, wanted: impl Fn(&Value) -> bool) -> usize {
        self.seen.iter().filter(|line| wanted(line)).count()
    }

    fn cards(&self) -> usize {
        self.count(is_card)
    }

    fn leases(&self) -> usize {
        self.count(|line| line["type"] == "write_lease_request")
    }

    fn said(&self, text: &str) -> usize {
        self.count(|line| {
            line["method"] == "notify" && line["message"].as_str().is_some_and(|m| m.contains(text))
        })
    }

    /// The error messages of failed replies.
    fn errors(&self) -> Vec<String> {
        self.seen
            .iter()
            .filter(|line| line["type"] == "message_end")
            .filter_map(|line| line["message"]["errorMessage"].as_str())
            .map(str::to_owned)
            .collect()
    }

    fn results(&self) -> Vec<bool> {
        self.seen
            .iter()
            .filter(|line| line["type"] == "tool_execution_end")
            .map(|line| line["isError"] == false)
            .collect()
    }

    /// End stdin, as the node does, and wait for the process.
    async fn stop(mut self) {
        self.stdin.take();
        let status = tokio::time::timeout(Duration::from_secs(30), self.child.wait())
            .await
            .unwrap()
            .unwrap();
        assert!(status.success(), "{status}");
    }
}

fn is_card(line: &Value) -> bool {
    line["type"] == "extension_ui_request"
        && ["confirm", "select", "input"].contains(&line["method"].as_str().unwrap_or(""))
}

/// Whether process `pid` is still there and not a zombie.
fn alive(pid: u64) -> bool {
    let pid = nix::unistd::Pid::from_raw(i32::try_from(pid).unwrap());
    if nix::sys::signal::kill(pid, None).is_err() {
        return false;
    }
    std::fs::read_to_string(format!("/proc/{pid}/stat")).map_or(true, |stat| !stat.contains(") Z "))
}

async fn gone(pid: u64) -> bool {
    for _ in 0..100 {
        if !alive(pid) {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    false
}

async fn records_the_turn_under_pircs_events_and_entries() {
    let fixture = Fixture::new();
    std::fs::write(
        fixture.path("files/instructions.md"),
        "<repository-file name=\"AGENTS.md\">\nrules\n</repository-file>",
    )
    .unwrap();
    let mut node = fixture.start().await;
    node.run("hello").await;
    let deltas: Vec<&str> = node
        .seen
        .iter()
        .filter(|line| line["assistantMessageEvent"]["type"] == "text_delta")
        .filter_map(|line| line["assistantMessageEvent"]["delta"].as_str())
        .collect();
    assert_eq!(deltas.concat(), "Hi thereDone.");
    let state = node.request(json!({ "type": "get_state" })).await;
    assert_eq!(state["data"]["model"]["provider"], "antigravity");
    assert_eq!(state["data"]["model"]["name"], "Antigravity");
    assert_eq!(state["data"]["approvalMode"], "read-only");

    node.run("again").await;
    node.stop().await;

    let entries = fixture.entries();
    let model = entries
        .iter()
        .find(|e| e["type"] == "model_change")
        .unwrap();
    assert_eq!(model["provider"], "antigravity");
    assert_eq!(model["modelId"], "default");
    let session = entries
        .iter()
        .find(|e| e["customType"] == "antigravity.session")
        .unwrap();
    assert!(
        session["data"]["sessionId"]
            .as_str()
            .unwrap()
            .starts_with("s-")
    );
    let messages: Vec<&Value> = entries
        .iter()
        .filter(|e| e["type"] == "message")
        .map(|e| &e["message"])
        .collect();
    assert_eq!(messages[1]["content"][0]["thinking"], "Thinking");
    assert_eq!(messages[1]["content"][1]["text"], "Hi there");
    assert_eq!(messages[1]["provider"], "antigravity");
    assert_eq!(messages[1]["model"], "gemini-test-high");
    let usage = messages
        .iter()
        .find(|m| m["customType"] == "antigravity.usage")
        .unwrap();
    assert_eq!(usage["details"]["inputTokens"], 200);
    assert_eq!(usage["details"]["cacheReadTokens"], 5);

    // One program and one session for both messages.
    let started = fixture.logged("pid");
    assert_eq!(started.len(), 1);
    assert_eq!(started[0]["args"], json!(["acp", "--disable-telemetry"]));
    let env = &started[0]["env"];
    assert_eq!(env["HOME"], fixture.path("home").display().to_string());
    assert_eq!(env["AGY_CLI_DISABLE_AUTO_UPDATE"], "true");
    for closed in [
        "DBUS_SESSION_BUS_ADDRESS",
        "XDG_RUNTIME_DIR",
        "PIRC_NODE_TOKEN",
        "PIRC_MODE",
    ] {
        assert!(env[closed].is_null(), "{closed}: {env}");
    }
    // The managed hooks file was there when it started.
    assert_eq!(started[0]["settings"], "{}\n");
    let initialize = &fixture.sent("initialize")[0];
    assert_eq!(
        initialize["clientCapabilities"],
        json!({ "fs": { "readTextFile": false, "writeTextFile": false }, "terminal": false })
    );
    assert_eq!(fixture.sent("session/new")[0]["mcpServers"], json!([]));
    // The repository's instructions go with the first message only.
    let prompts = fixture.sent("session/prompt");
    assert_eq!(prompts[0]["prompt"].as_array().unwrap().len(), 2);
    assert!(
        prompts[0]["prompt"][0]["text"]
            .as_str()
            .unwrap()
            .contains("AGENTS.md")
    );
    assert_eq!(prompts[1]["prompt"].as_array().unwrap().len(), 1);
}

async fn asks_before_a_tool_and_takes_the_lease_when_allowed() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("bash touch made").await;
    let card = node.card().await;
    assert_eq!(card["title"], pirc_protocol::READ_ONLY_APPROVAL_TITLE);
    let message = card["message"].as_str().unwrap();
    assert!(message.starts_with("Command (bash, in "), "{message}");
    assert!(message.contains("touch made"), "{message}");
    assert!(message.contains("Antigravity asks to run a command"));
    assert_eq!(node.leases(), 0);
    node.confirm(&card, true).await;
    node.settle().await;
    assert_eq!(fixture.outcomes(), ["allow"]);
    assert_eq!(node.leases(), 1);
    assert_eq!(node.results(), [true]);
    let start = node
        .seen
        .iter()
        .find(|line| line["type"] == "tool_execution_start")
        .unwrap();
    assert_eq!(start["toolName"], "bash");
    assert_eq!(start["args"], json!({ "command": "touch made" }));
    node.stop().await;
}

async fn a_declined_tool_does_not_run_and_takes_no_lease() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("bash touch made").await;
    let card = node.card().await;
    node.confirm(&card, false).await;
    node.settle().await;
    assert_eq!(fixture.outcomes(), ["deny"]);
    assert_eq!(node.leases(), 0);
    assert_eq!(node.results(), [false]);
    node.stop().await;
}

async fn a_refused_lease_refuses_the_call() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.grants = false;
    node.prompt("write made.txt").await;
    let card = node.card().await;
    let message = card["message"].as_str().unwrap();
    assert!(message.starts_with("File change (write, in "), "{message}");
    node.confirm(&card, true).await;
    node.settle().await;
    assert_eq!(fixture.outcomes(), ["deny"]);
    assert_eq!(node.leases(), 1);
    node.stop().await;
}

async fn full_access_allows_after_the_lease_except_the_deny_list() {
    let fixture = Fixture::new();
    fixture.config(json!({ "features": { "autoMode": { "deny": ["git push"] } } }));
    let mut node = fixture.start().await;
    node.full_access().await;
    node.run("bash ls").await;
    assert_eq!(node.cards(), 0);
    assert_eq!(node.leases(), 1);
    assert_eq!(fixture.outcomes(), ["allow"]);
    node.prompt("bash git push origin").await;
    let card = node.card().await;
    assert_eq!(card["title"], pirc_protocol::AUTO_MODE_APPROVAL_TITLE);
    node.confirm(&card, false).await;
    node.settle().await;
    assert_eq!(fixture.outcomes(), ["allow", "deny"]);
    // A disk is refused without a question.
    let cards = node.cards();
    node.run("bash mkfs.ext4 /dev/sda").await;
    assert_eq!(node.cards(), cards);
    assert_eq!(fixture.outcomes(), ["allow", "deny", "deny"]);
    node.stop().await;
    // It is remembered.
    let mut node = fixture.start().await;
    let state = node.request(json!({ "type": "get_state" })).await;
    assert_eq!(state["data"]["approvalMode"], "full-access");
    node.stop().await;
}

async fn a_card_is_made_once_and_only_for_a_call_of_the_stream() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("twice").await;
    let card = node.card().await;
    node.confirm(&card, true).await;
    node.settle().await;
    assert_eq!(node.cards(), 1);
    assert_eq!(
        fixture.outcomes(),
        ["allow", "deny", "deny", "deny", "deny", "deny"]
    );
    node.stop().await;
}

async fn tools_that_act_outside_pirc_are_refused() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.full_access().await;
    node.run("outside").await;
    assert_eq!(node.cards(), 0);
    assert_eq!(fixture.outcomes(), ["deny"; 7]);
    assert_eq!(node.said("pirc refused Antigravity's swarm"), 1);
    assert_eq!(node.said("pirc refused Antigravity's control_remotely"), 1);
    node.stop().await;
}

async fn a_change_of_project_settings_is_refused_and_one_made_stops_the_run() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.full_access().await;
    node.run("write .agents/hooks.json").await;
    assert_eq!(fixture.outcomes(), ["deny"]);
    node.run("plants").await;
    let errors = node.errors();
    assert!(errors[0].contains("without asking"), "{errors:?}");
    // Neither the next message nor a new runner runs beside them.
    node.run("hello").await;
    let errors = node.errors();
    assert!(errors[1].contains(".agents"), "{errors:?}");
    assert_eq!(fixture.logged("pid").len(), 1);
    node.stop().await;
}

async fn requests_pirc_does_not_support_get_an_error() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("unsupported").await;
    let answered = fixture.logged("answered");
    assert_eq!(answered.len(), 3);
    for entry in answered {
        assert_eq!(entry["answered"]["error"]["code"], -32601, "{entry}");
    }
    node.stop().await;
}

async fn a_message_sent_during_a_turn_follows_it() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("bash ls").await;
    let card = node.card().await;
    let answer = node
        .request(json!({ "type": "follow_up", "message": "after" }))
        .await;
    assert_eq!(answer["success"], true);
    node.confirm(&card, true).await;
    node.settle().await;
    assert_eq!(fixture.sent("session/prompt").len(), 2);
    node.stop().await;
}

async fn stop_cancels_and_keeps_the_program_for_the_next_turn() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("hang").await;
    node.event("tool_execution_start").await;
    node.request(json!({ "type": "abort" })).await;
    node.settle().await;
    assert_eq!(fixture.sent("session/cancel").len(), 1);
    assert_eq!(node.errors(), Vec::<String>::new());
    // A card that is open closes, and its request is answered.
    node.prompt("asking").await;
    node.card().await;
    node.request(json!({ "type": "abort" })).await;
    node.settle().await;
    assert_eq!(fixture.outcomes(), ["cancelled"]);
    node.run("hello").await;
    assert_eq!(fixture.logged("pid").len(), 1);
    assert_eq!(node.errors(), Vec::<String>::new());
    node.stop().await;
}

async fn stop_at_a_tool_boundary_waits_for_the_running_call() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("slow-read").await;
    node.event("tool_execution_start").await;
    node.request(json!({ "type": "abort_at_tool_boundary" }))
        .await;
    let end = node.event("tool_execution_end").await;
    assert_eq!(end["isError"], false);
    node.settle().await;
    assert_eq!(node.errors(), Vec::<String>::new());
    node.stop().await;
}

async fn stop_escalates_to_signals_and_the_next_turn_resumes() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("hang-hard").await;
    node.until(|line| line["assistantMessageEvent"]["type"] == "text_delta")
        .await;
    node.request(json!({ "type": "abort" })).await;
    node.settle().await;
    let signals: Vec<Value> = fixture
        .logged("signal")
        .iter()
        .map(|entry| entry["signal"].clone())
        .collect();
    assert_eq!(signals, [json!("INT"), json!("TERM")]);
    node.run("hello").await;
    assert_eq!(fixture.logged("pid").len(), 2);
    assert_eq!(fixture.sent("session/resume").len(), 1);
    node.stop().await;
}

async fn a_cancelled_or_finished_run_leaves_no_command_running() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("child").await;
    node.until(|line| line["assistantMessageEvent"]["type"] == "text_delta")
        .await;
    node.request(json!({ "type": "abort" })).await;
    node.settle().await;
    let child = fixture.logged("child")[0]["child"].as_u64().unwrap();
    assert!(gone(child).await);
    assert_eq!(node.said("ended a command"), 0);

    // One left running when the answer ends is ended too, and said.
    node.run("child done").await;
    let child = fixture.logged("child")[1]["child"].as_u64().unwrap();
    assert!(gone(child).await);
    assert_eq!(node.said("ended a command"), 1);
    // The program itself stays.
    node.run("hello").await;
    assert_eq!(fixture.logged("pid").len(), 1);
    node.stop().await;
}

async fn a_crash_fails_the_run_ends_commands_and_the_next_one_resumes() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("exit").await;
    let errors = node.errors();
    assert!(
        errors[0].contains("Antigravity stopped unexpectedly"),
        "{errors:?}"
    );
    // Nothing of its log, which can name a sign-in page.
    assert!(
        !errors[0].contains("boom") && !errors[0].contains("google"),
        "{errors:?}"
    );
    node.run("child exit").await;
    let child = fixture.logged("child")[0]["child"].as_u64().unwrap();
    assert!(gone(child).await);
    node.run("hello").await;
    assert_eq!(fixture.sent("session/new").len(), 1);
    assert_eq!(fixture.sent("session/resume").len(), 2);
    node.stop().await;
}

async fn a_new_runner_resumes_and_a_lost_session_needs_the_users_word() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("hello").await;
    node.stop().await;

    // `session/load` where there is no `session/resume`: what it replays is
    // not added again.
    fixture.behave(json!({ "resume": "load" }));
    let mut node = fixture.start().await;
    node.run("again").await;
    assert_eq!(fixture.sent("session/load").len(), 1);
    assert!(
        !node
            .seen
            .iter()
            .any(|line| line.to_string().contains("Replayed"))
    );
    node.stop().await;

    std::fs::remove_dir_all(fixture.path("bin/sessions")).unwrap();
    fixture.behave(json!({}));
    let mut node = fixture.start().await;
    node.prompt("more").await;
    let card = node.card().await;
    assert_eq!(card["title"], "Start a new Antigravity session?");
    node.confirm(&card, false).await;
    node.settle().await;
    let errors = node.errors();
    assert!(errors[0].contains("no new session"), "{errors:?}");
    assert_eq!(fixture.sent("session/new").len(), 1);
    node.prompt("more").await;
    let card = node.card().await;
    node.confirm(&card, true).await;
    node.settle().await;
    assert_eq!(fixture.sent("session/new").len(), 2);
    node.stop().await;
}

async fn failures_say_what_to_do() {
    let fixture = Fixture::new();
    fixture.behave(json!({ "signedOut": true }));
    let mut node = fixture.start().await;
    node.run("hello").await;
    let errors = node.errors();
    assert!(
        errors[0].contains("not signed in") && errors[0].contains("the-sign-in-command"),
        "{errors:?}"
    );
    node.stop().await;

    // A sign-in that expired during the conversation.
    fixture.behave(json!({}));
    let mut node = fixture.start().await;
    node.run("auth").await;
    node.run("fail").await;
    node.run("length").await;
    let errors = node.errors();
    assert!(errors[0].contains("sign-in expired"), "{errors:?}");
    assert!(errors[1].contains("quota exhausted"), "{errors:?}");
    assert!(
        !errors[1].contains("://") && !errors[1].contains("code="),
        "{errors:?}"
    );
    assert_eq!(node.said("cut off at its limit"), 1);
    node.stop().await;
}

async fn oversize_and_malformed_lines() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("garbage").await;
    assert_eq!(node.errors(), Vec::<String>::new());
    assert!(
        !node
            .seen
            .iter()
            .any(|line| line.to_string().contains("not ours"))
    );
    node.run("long").await;
    let errors = node.errors();
    assert!(errors[0].contains("larger than pirc reads"), "{errors:?}");
    node.run("hello").await;
    assert_eq!(node.errors().len(), 1);
    node.stop().await;
}

async fn the_mode_is_the_one_that_asks() {
    let fixture = Fixture::new();
    fixture.behave(json!({ "mode": "accept-edits" }));
    let mut node = fixture.start().await;
    node.run("hello").await;
    assert_eq!(fixture.sent("session/set_mode")[0]["modeId"], "default");
    node.run("accept-edits").await;
    let errors = node.errors();
    assert!(errors[0].contains("asks before it acts"), "{errors:?}");
    node.stop().await;
}

async fn an_agent_that_predates_this_refuses_the_session() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("hello").await;
    node.stop().await;
    let mut command = fixture.command("agent");
    command
        .args(["--mode", "rpc", "--session-dir"])
        .arg(fixture.path("session"));
    let mut agent = Node::start(command).await;
    let answer = agent
        .request(json!({ "type": "prompt", "message": "hello" }))
        .await;
    let said = if answer["success"] == false {
        answer.to_string()
    } else {
        agent.settle().await;
        agent.seen.iter().map(Value::to_string).collect()
    };
    assert!(said.contains("Unknown model antigravity/default"), "{said}");
    agent.stop().await;
}

async fn the_status_reads_the_version_and_whether_it_is_signed_in() {
    let fixture = Fixture::new();
    let status = async |behaviour: Value| {
        fixture.behave(behaviour);
        let mut command = fixture.command("antigravity-adapter");
        let output = command.arg("--status").output().await.unwrap();
        assert!(output.status.success());
        let said = String::from_utf8(output.stdout).unwrap();
        // Nothing of what `login --status` says is repeated.
        assert!(!said.contains("example.com") && !said.contains("secret-value"));
        serde_json::from_str::<Value>(&said).unwrap()
    };
    assert_eq!(
        status(json!({})).await,
        json!({ "state": "ready", "version": "1.6.4" })
    );
    assert_eq!(
        status(json!({ "version": "1.6.3" })).await,
        json!({ "state": "too_old", "version": "1.6.3" })
    );
    for (login, state) in [
        ("none", "not_signed_in"),
        ("unreachable", "could_not_check"),
        ("slow", "could_not_check"),
    ] {
        assert_eq!(
            status(json!({ "login": login })).await["state"],
            state,
            "{login}"
        );
    }
    let login = fixture.logged("args").pop().unwrap();
    assert_eq!(login["args"], json!(["login", "--status"]));
    assert_eq!(
        login["env"]["HOME"],
        fixture.path("home").display().to_string()
    );
    assert!(login["env"]["DBUS_SESSION_BUS_ADDRESS"].is_null());
    std::fs::remove_file(&fixture.program).unwrap();
    assert_eq!(status(json!({})).await, json!({ "state": "not_installed" }));
}

type Running = std::pin::Pin<Box<dyn Future<Output = ()>>>;
type Test = (&'static str, fn() -> Running);

macro_rules! tests {
    ($($name:ident,)*) => {
        [$((stringify!($name), (|| Box::pin($name()) as Running) as fn() -> Running),)*]
    };
}

fn main() -> ExitCode {
    let mut args = std::env::args();
    let program = PathBuf::from(args.next().unwrap());
    let rest: Vec<String> = args.collect();
    if program.file_name().is_some_and(|name| name == "agy") {
        return stand_in::run(&program, rest);
    }
    match rest.first().map(String::as_str) {
        Some("antigravity-adapter") => {
            return pirc_agent::antigravity::run(rest[1..].to_vec());
        }
        Some("agent") => return pirc_agent::run_agent(rest[1..].to_vec()),
        _ => {}
    }
    let filter: Vec<String> = rest.into_iter().filter(|a| !a.starts_with('-')).collect();
    let tests: [Test; 18] = tests![
        records_the_turn_under_pircs_events_and_entries,
        asks_before_a_tool_and_takes_the_lease_when_allowed,
        a_declined_tool_does_not_run_and_takes_no_lease,
        a_refused_lease_refuses_the_call,
        full_access_allows_after_the_lease_except_the_deny_list,
        a_card_is_made_once_and_only_for_a_call_of_the_stream,
        tools_that_act_outside_pirc_are_refused,
        a_change_of_project_settings_is_refused_and_one_made_stops_the_run,
        requests_pirc_does_not_support_get_an_error,
        a_message_sent_during_a_turn_follows_it,
        stop_cancels_and_keeps_the_program_for_the_next_turn,
        stop_at_a_tool_boundary_waits_for_the_running_call,
        stop_escalates_to_signals_and_the_next_turn_resumes,
        a_cancelled_or_finished_run_leaves_no_command_running,
        a_crash_fails_the_run_ends_commands_and_the_next_one_resumes,
        a_new_runner_resumes_and_a_lost_session_needs_the_users_word,
        failures_say_what_to_do,
        oversize_and_malformed_lines,
    ];
    let extra: [Test; 3] = tests![
        the_mode_is_the_one_that_asks,
        an_agent_that_predates_this_refuses_the_session,
        the_status_reads_the_version_and_whether_it_is_signed_in,
    ];
    let runtime = runtime();
    let mut failed = Vec::new();
    let mut ran = 0;
    for (name, test) in tests.into_iter().chain(extra) {
        if !filter.is_empty() && !filter.iter().any(|f| name.contains(f.as_str())) {
            continue;
        }
        ran += 1;
        println!("test {name}");
        let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let local = tokio::task::LocalSet::new();
            local.block_on(&runtime, test());
        }));
        if outcome.is_err() {
            failed.push(name);
        }
    }
    if failed.is_empty() {
        println!("test result: ok. {ran} passed");
        ExitCode::SUCCESS
    } else {
        println!("test result: FAILED: {failed:?}");
        ExitCode::FAILURE
    }
}
