//! `pirc-node claude` with a fake `claude` that writes hand-written stream
//! records. The test binary is its own adapter, permission server and, under
//! the name `claude`, the fake; so it has its own `main`.

use std::collections::VecDeque;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::process::{ExitCode, Stdio};
use std::time::Duration;

use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt as _, AsyncWriteExt as _, BufReader, Lines};
use tokio::process::{ChildStdin, ChildStdout, Command};

mod fake {
    //! What stands in for the installed program. Its behaviour follows the
    //! first word of each message; what it was given goes to `log.jsonl`
    //! beside it.

    use super::*;
    use tokio::sync::mpsc;

    struct Fake {
        dir: PathBuf,
        args: Vec<String>,
        lines: mpsc::UnboundedReceiver<String>,
        server: Option<Server>,
        session: String,
    }

    struct Server {
        _child: tokio::process::Child,
        stdin: ChildStdin,
        lines: Lines<BufReader<ChildStdout>>,
        next: u64,
    }

    impl Server {
        async fn request(&mut self, method: &str, params: Value) -> Value {
            let id = self.next;
            self.next += 1;
            let line = format!(
                "{}\n",
                json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })
            );
            self.stdin.write_all(line.as_bytes()).await.unwrap();
            let answer = self.lines.next_line().await.unwrap().unwrap();
            let answer: Value = serde_json::from_str(&answer).unwrap();
            assert_eq!(answer["id"], id);
            answer
        }
    }

    fn argument<'a>(args: &'a [String], flag: &str) -> Option<&'a str> {
        let at = args.iter().position(|arg| arg == flag)?;
        args.get(at + 1).map(String::as_str)
    }

    fn say(record: &Value) {
        let mut out = std::io::stdout().lock();
        let _ = writeln!(out, "{record}").and_then(|()| out.flush());
    }

    fn event(event: Value) {
        say(&json!({ "type": "stream_event", "event": event, "parent_tool_use_id": null }));
    }

    /// A streamed assistant message of one text block.
    fn speak(id: &str, text: &str) {
        event(json!({ "type": "message_start",
            "message": { "id": id, "model": "claude-test", "usage": { "input_tokens": 10 } } }));
        event(json!({ "type": "content_block_start", "index": 0,
            "content_block": { "type": "text", "text": "" } }));
        let (first, rest) = text.split_at(text.len() / 2);
        for part in [first, rest] {
            event(json!({ "type": "content_block_delta", "index": 0,
                "delta": { "type": "text_delta", "text": part } }));
        }
        event(json!({ "type": "content_block_stop", "index": 0 }));
        event(
            json!({ "type": "message_delta", "delta": { "stop_reason": "end_turn" },
            "usage": { "output_tokens": 3 } }),
        );
        event(json!({ "type": "message_stop" }));
    }

    /// A streamed assistant message of one tool call.
    fn call(id: &str, name: &str, input: &Value) {
        event(json!({ "type": "message_start",
            "message": { "id": format!("msg_{id}"), "model": "claude-test" } }));
        event(json!({ "type": "content_block_start", "index": 0,
            "content_block": { "type": "tool_use", "id": id, "name": name, "input": {} } }));
        let text = input.to_string();
        let (first, rest) = text.split_at(text.len() / 2);
        for part in [first, rest] {
            event(json!({ "type": "content_block_delta", "index": 0,
                "delta": { "type": "input_json_delta", "partial_json": part } }));
        }
        event(json!({ "type": "content_block_stop", "index": 0 }));
        event(json!({ "type": "message_stop" }));
    }

    fn tool_result(id: &str, content: &str, failed: bool) {
        say(
            &json!({ "type": "user", "parent_tool_use_id": null, "message": { "role": "user",
            "content": [{ "type": "tool_result", "tool_use_id": id, "content": content,
                "is_error": failed }] } }),
        );
    }

    fn done() {
        say(
            &json!({ "type": "result", "subtype": "success", "is_error": false,
            "result": "done", "total_cost_usd": 0.01,
            "usage": { "input_tokens": 10, "output_tokens": 3 } }),
        );
    }

    fn failed(subtype: &str, text: &str) {
        say(
            &json!({ "type": "result", "subtype": subtype, "is_error": true,
            "result": text, "errors": [text] }),
        );
    }

    impl Fake {
        fn log(&self, entry: Value) {
            let file = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(self.dir.join("log.jsonl"));
            let _ = file.and_then(|mut file| writeln!(file, "{entry}"));
        }

        /// The next record from the adapter; `None` at the end of input.
        async fn record(&mut self) -> Option<Value> {
            let line = self.lines.recv().await?;
            let record: Value = serde_json::from_str(&line).unwrap();
            self.log(json!({ "stdin": record }));
            Some(record)
        }

        /// The permission server of `--mcp-config`, as Claude Code runs it.
        async fn server(&mut self) -> &mut Server {
            if self.server.is_none() {
                let file = argument(&self.args, "--mcp-config").unwrap();
                let config: Value =
                    serde_json::from_str(&std::fs::read_to_string(file).unwrap()).unwrap();
                let server = &config["mcpServers"]["pirc"];
                let args: Vec<&str> = server["args"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|arg| arg.as_str().unwrap())
                    .collect();
                let mut child = Command::new(server["command"].as_str().unwrap())
                    .args(args)
                    .stdin(Stdio::piped())
                    .stdout(Stdio::piped())
                    .kill_on_drop(true)
                    .spawn()
                    .unwrap();
                let stdin = child.stdin.take().unwrap();
                let lines = BufReader::new(child.stdout.take().unwrap()).lines();
                let mut server = Server {
                    _child: child,
                    stdin,
                    lines,
                    next: 1,
                };
                let hello = server
                    .request("initialize", json!({ "protocolVersion": "2025-06-18" }))
                    .await;
                assert_eq!(hello["result"]["serverInfo"]["name"], "pirc");
                let tools = server.request("tools/list", json!({})).await;
                assert_eq!(tools["result"]["tools"][0]["name"], "approve");
                self.server = Some(server);
            }
            self.server.as_mut().unwrap()
        }

        /// Ask to run a tool; an interrupt meanwhile gives `None`.
        async fn permission(&mut self, id: &str, name: &str, input: &Value) -> Option<Value> {
            self.server().await;
            let mut server = self.server.take().unwrap();
            let answer = {
                let ask = server.request(
                    "tools/call",
                    json!({ "name": "approve",
                        "arguments": { "tool_name": name, "input": input, "tool_use_id": id } }),
                );
                tokio::pin!(ask);
                loop {
                    tokio::select! {
                        answer = &mut ask => break Some(answer),
                        record = self.record() => match record {
                            Some(record) if record["type"] == "control_request" => break None,
                            Some(_) => {}
                            None => std::process::exit(0),
                        },
                    }
                }
            };
            self.server = Some(server);
            let text = answer?["result"]["content"][0]["text"].as_str()?.to_owned();
            let answer: Value = serde_json::from_str(&text).unwrap();
            self.log(json!({ "permission": answer }));
            Some(answer)
        }

        /// Wait for the interrupt, then end the turn as Claude Code does.
        async fn interrupted(&mut self) {
            while let Some(record) = self.record().await {
                if record["type"] == "control_request" {
                    say(&json!({ "type": "control_response", "response": {
                        "subtype": "success", "request_id": record["request_id"] } }));
                    failed("error_during_execution", "Request was aborted");
                    return;
                }
            }
            std::process::exit(0);
        }

        /// A tool that asks first: its call, the answer, its result.
        async fn tool(&mut self, id: &str, name: &str, input: Value) {
            call(id, name, &input);
            let Some(answer) = self.permission(id, name, &input).await else {
                failed("error_during_execution", "Request was aborted");
                return;
            };
            if answer["behavior"] == "allow" {
                tool_result(id, "ran", false);
            } else {
                tool_result(id, answer["message"].as_str().unwrap_or(""), true);
            }
            speak(&format!("after_{id}"), "Finished");
            done();
        }

        fn init(&self, scenario: &str) {
            let capabilities = if scenario == "old" {
                json!([])
            } else {
                json!(["interrupt_receipt_v1"])
            };
            let source = if scenario == "key" {
                "ANTHROPIC_API_KEY"
            } else {
                "none"
            };
            say(
                &json!({ "type": "system", "subtype": "init", "session_id": self.session,
                "model": "claude-test", "apiKeySource": source,
                "capabilities": capabilities }),
            );
        }

        async fn turn(&mut self, text: &str, turn: u32) {
            let (scenario, rest) = text.split_once(' ').unwrap_or((text, ""));
            let id = format!("toolu_{}_{turn}", std::process::id());
            self.init(scenario);
            match scenario {
                "bash" => self.tool(&id, "Bash", json!({ "command": rest })).await,
                "write" => {
                    self.tool(&id, "Write", json!({ "file_path": rest, "content": "x" }))
                        .await;
                }
                "ask" => {
                    let input = json!({ "questions": [{ "question": "Which color?",
                        "header": "Color", "multiSelect": false,
                        "options": [{ "label": "Red" }, { "label": "Blue" }] }] });
                    self.tool(&id, "AskUserQuestion", input).await;
                }
                "twice" => {
                    let input = json!({ "command": "ls" });
                    call(&id, "Bash", &input);
                    self.permission(&id, "Bash", &input).await;
                    self.permission(&id, "Bash", &input).await;
                    // A tool the stream did not show under that id.
                    let other = format!("{id}b");
                    call(&other, "Bash", &input);
                    self.permission(&other, "Write", &input).await;
                    tool_result(&id, "ran", false);
                    tool_result(&other, "no", true);
                    done();
                }
                "forge" => {
                    self.permission("toolu_never", "Bash", &json!({ "command": "ls" }))
                        .await;
                    done();
                }
                "hang" => {
                    call(&id, "Bash", &json!({ "command": "sleep 100" }));
                    self.interrupted().await;
                }
                "read" => {
                    // A call Claude Code runs without asking.
                    call(&id, "Read", &json!({ "file_path": "a" }));
                    tokio::time::sleep(Duration::from_millis(600)).await;
                    tool_result(&id, "text", false);
                    self.interrupted().await;
                }
                "hang-hard" => {
                    use tokio::signal::unix::{SignalKind, signal};
                    let mut int = signal(SignalKind::interrupt()).unwrap();
                    let mut term = signal(SignalKind::terminate()).unwrap();
                    speak("msg_hard", "Working");
                    loop {
                        tokio::select! {
                            _ = int.recv() => self.log(json!({ "signal": "INT" })),
                            _ = term.recv() => self.log(json!({ "signal": "TERM" })),
                        }
                    }
                }
                "child" => {
                    // A shell of its own group, as Claude Code's shells are.
                    let child = Command::new("sleep")
                        .arg("300")
                        .process_group(0)
                        .spawn()
                        .unwrap();
                    self.log(json!({ "child": child.id() }));
                    speak("msg_child", "Started");
                    if rest == "exit" {
                        std::process::exit(3);
                    }
                    self.interrupted().await;
                }
                "exit-held" => {
                    // Something that keeps the output open after it.
                    let child = Command::new("sleep").arg("60").spawn().unwrap();
                    self.log(json!({ "held": child.id() }));
                    std::process::exit(3);
                }
                "exit" => {
                    event(json!({ "type": "message_start",
                        "message": { "id": "msg_exit", "model": "claude-test" } }));
                    event(json!({ "type": "content_block_start", "index": 0,
                        "content_block": { "type": "text", "text": "" } }));
                    event(json!({ "type": "content_block_delta", "index": 0,
                        "delta": { "type": "text_delta", "text": "Half" } }));
                    eprintln!("boom");
                    std::process::exit(3);
                }
                "retry" => {
                    say(
                        &json!({ "type": "system", "subtype": "api_retry", "attempt": 1,
                        "max_retries": 10, "retry_delay_ms": 5, "error": "overloaded" }),
                    );
                    speak("msg_retry", "Hi");
                    done();
                }
                "limit" => {
                    say(&json!({ "type": "rate_limit_event", "rate_limit_info": {
                        "status": "rejected", "resetsAt": 1_800_000_000u64 } }));
                    failed("success", "limit");
                }
                "auth" => {
                    say(&json!({ "type": "assistant", "parent_tool_use_id": null,
                        "error": "authentication_failed", "message": { "id": "msg_auth",
                            "model": "claude-test",
                            "content": [{ "type": "text", "text": "Invalid API key" }] } }));
                    failed("success", "Invalid API key");
                }
                "plain" => {
                    // Without partial messages: whole records only.
                    say(&json!({ "type": "assistant", "parent_tool_use_id": null,
                        "message": { "id": "msg_plain", "model": "claude-test",
                            "content": [{ "type": "text", "text": "Whole" }] } }));
                    done();
                }
                _ => {
                    speak(&format!("msg_{turn}"), "Hi there");
                    done();
                }
            }
        }
    }

    async fn serve(mut fake: Fake) {
        let transcripts = fake.dir.join("transcripts");
        let _ = std::fs::create_dir_all(&transcripts);
        let mut turn = 0;
        while let Some(record) = fake.record().await {
            if record["type"] != "user" {
                continue;
            }
            turn += 1;
            let text = record["message"]["content"]
                .as_array()
                .unwrap()
                .iter()
                .rev()
                .find_map(|block| block["text"].as_str())
                .unwrap()
                .to_owned();
            let _ = std::fs::write(transcripts.join(format!("{}.jsonl", fake.session)), "{}");
            let mut replay = record.clone();
            replay["isReplay"] = json!(true);
            say(&replay);
            // What pirc put before the message is not the scenario.
            let text = text.rsplit("\n\n").next().unwrap().to_owned();
            fake.turn(&text, turn).await;
        }
    }

    pub fn run(program: &Path, args: Vec<String>) -> ExitCode {
        let dir = program.parent().unwrap().to_path_buf();
        let behaviour: Value = std::fs::read_to_string(dir.join("behaviour.json"))
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default();
        match args.first().map(String::as_str) {
            Some("--version") => {
                println!(
                    "{} (Claude Code)",
                    behaviour["version"].as_str().unwrap_or("2.1.354")
                );
                return ExitCode::SUCCESS;
            }
            Some("auth") => {
                // Fields pirc must never repeat.
                println!(
                    "{}",
                    json!({ "loggedIn": behaviour["loggedIn"].as_bool().unwrap_or(true),
                        "email": "someone@example.com", "token": "secret-value" })
                );
                return ExitCode::from(behaviour["authExit"].as_u64().unwrap_or(0) as u8);
            }
            _ => {}
        }
        let session = argument(&args, "--session-id")
            .or_else(|| argument(&args, "--resume"))
            .unwrap()
            .to_owned();
        let (sender, lines) = mpsc::unbounded_channel();
        std::thread::spawn(move || {
            for line in std::io::stdin().lines().map_while(Result::ok) {
                if sender.send(line).is_err() {
                    break;
                }
            }
        });
        let fake = Fake {
            dir,
            args: args.clone(),
            lines,
            server: None,
            session,
        };
        let env: std::collections::BTreeMap<String, String> = std::env::vars().collect();
        fake.log(json!({ "args": args, "env": env, "pid": std::process::id() }));
        runtime().block_on(serve(fake));
        ExitCode::SUCCESS
    }
}

fn runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
}

/// A node's side of one conversation: its files and the fake program.
struct Fixture {
    root: tempfile::TempDir,
    program: PathBuf,
    socket: String,
    env: Vec<(String, String)>,
}

impl Fixture {
    fn new() -> Self {
        // Short: a Unix socket path has little room.
        let root = tempfile::Builder::new()
            .prefix("pirc-cc")
            .tempdir_in("/tmp")
            .unwrap();
        let path = std::fs::canonicalize(root.path()).unwrap();
        for dir in ["bin", "files", "session", "work", "config", "home"] {
            std::fs::create_dir(path.join(dir)).unwrap();
        }
        let exe = std::env::current_exe().unwrap();
        let program = path.join("bin/claude");
        std::os::unix::fs::symlink(&exe, &program).unwrap();
        let socket = if cfg!(target_os = "linux") {
            format!("@pirc-test-{}", pirc_agent::random_hex(8))
        } else {
            path.join("s").display().to_string()
        };
        let fixture = Self {
            root,
            program,
            socket,
            env: Vec::new(),
        };
        let files = fixture.path("files");
        std::fs::write(
            files.join("mcp.json"),
            pirc_agent::claude_code::mcp_config(&exe.display().to_string(), &fixture.socket)
                .to_string(),
        )
        .unwrap();
        std::fs::write(
            files.join("settings.json"),
            pirc_agent::claude_code::settings(None).to_string(),
        )
        .unwrap();
        fixture
    }

    fn path(&self, rest: &str) -> PathBuf {
        std::fs::canonicalize(self.root.path()).unwrap().join(rest)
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
            .env("HOME", text("home"))
            .env("LANG", "C.UTF-8")
            .env(
                "PIRC_MODE",
                serde_json::to_string(&pirc_protocol::mode::default_work()).unwrap(),
            )
            .env("PIRC_CONFIG_DIR", text("config"))
            .env("PIRC_NODE_TOKEN", "node-token-value")
            .env("CLAUDECODE", "1")
            .env("ANTHROPIC_MODEL", "from-operator")
            .env("PIRC_WRITE_BROKER", "1")
            .env("PIRC_CLAUDE_CODE_PROGRAM", &self.program)
            .env("PIRC_CLAUDE_CODE_FILES", text("files"))
            .env("PIRC_CLAUDE_CODE_SOCKET", &self.socket)
            .env("PIRC_CLAUDE_CODE_TRANSCRIPTS", text("bin/transcripts"))
            .env("PIRC_CLAUDE_CODE_GRACE_MS", "700")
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
        let mut command = self.command("claude-adapter");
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

    /// The entries the fake logged under `key`.
    fn logged(&self, key: &str) -> Vec<Value> {
        self.log()
            .into_iter()
            .filter(|entry| !entry[key].is_null())
            .collect()
    }

    /// The command lines the fake was started with.
    fn runs(&self) -> Vec<Vec<String>> {
        self.logged("args")
            .iter()
            .map(|entry| serde_json::from_value(entry["args"].clone()).unwrap())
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

    /// The next line, answering write leases as a node that grants them.
    async fn line(&mut self) -> Value {
        let line = tokio::time::timeout(Duration::from_secs(30), self.lines.next_line())
            .await
            .expect("the adapter said nothing")
            .unwrap()
            .expect("the adapter's output ended");
        let value: Value = serde_json::from_str(&line).unwrap();
        self.seen.push(value.clone());
        if value["type"] == "write_lease_request" {
            self.send(
                &json!({ "type": "write_lease_response", "id": value["id"], "granted": true }),
            )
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
        self.until(|line| {
            line["type"] == "extension_ui_request"
                && ["confirm", "select", "input"].contains(&line["method"].as_str().unwrap_or(""))
        })
        .await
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

    fn count(&self, wanted: impl Fn(&Value) -> bool) -> usize {
        self.seen.iter().filter(|line| wanted(line)).count()
    }

    fn cards(&self) -> usize {
        self.count(|line| {
            line["type"] == "extension_ui_request"
                && ["confirm", "select", "input"].contains(&line["method"].as_str().unwrap_or(""))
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

fn types(node: &Node) -> Vec<String> {
    node.seen
        .iter()
        .filter_map(|line| line["type"].as_str())
        .filter(|kind| !["response", "session_name_changed", "message_update"].contains(kind))
        .map(str::to_owned)
        .collect()
}

async fn records_the_turn_under_pircs_events_and_entries() {
    let fixture = Fixture::new();
    fixture.config(json!({ "env": { "ANTHROPIC_BASE_URL": "https://example.invalid" } }));
    let mut node = fixture.start().await;
    node.run("hello").await;
    assert_eq!(
        types(&node),
        [
            "agent_start",
            "turn_start",
            "message_start",
            "message_end",
            "message_start",
            "message_end",
            "message_start",
            "message_end",
            "turn_end",
            "agent_settled",
        ]
    );
    let deltas: Vec<&str> = node
        .seen
        .iter()
        .filter(|line| line["assistantMessageEvent"]["type"] == "text_delta")
        .filter_map(|line| line["assistantMessageEvent"]["delta"].as_str())
        .collect();
    assert_eq!(deltas.concat(), "Hi there");
    let entries = fixture.entries();
    let model = entries
        .iter()
        .find(|e| e["type"] == "model_change")
        .unwrap();
    assert_eq!(model["provider"], "claude-code");
    assert_eq!(model["modelId"], "default");
    let session = entries
        .iter()
        .find(|e| e["customType"] == "claude-code.session")
        .unwrap();
    let run = &fixture.runs()[0];
    assert!(run.contains(&session["data"]["sessionId"].as_str().unwrap().to_owned()));
    let messages: Vec<&Value> = entries
        .iter()
        .filter(|e| e["type"] == "message")
        .map(|e| &e["message"])
        .collect();
    assert_eq!(messages[0]["role"], "user");
    assert_eq!(messages[1]["content"][0]["text"], "Hi there");
    assert_eq!(messages[1]["provider"], "claude-code");
    assert_eq!(messages[1]["model"], "claude-test");
    assert_eq!(messages[1]["usage"]["output"], 3);
    assert_eq!(messages[2]["customType"], "claude-code.usage");
    assert!(
        messages[2]["content"]
            .as_str()
            .unwrap()
            .contains("estimate")
    );

    // The plan's command line, and nothing that skips permissions.
    for flag in [
        "-p",
        "--include-partial-messages",
        "--replay-user-messages",
        "--strict-mcp-config",
        "--permission-prompt-tool",
        "--session-id",
        "--settings",
    ] {
        assert!(run.iter().any(|arg| arg == flag), "{flag} in {run:?}");
    }
    assert!(!run.iter().any(|arg| {
        arg == "--bare" || arg.contains("skip-permissions") || arg == "bypassPermissions"
    }));
    let after = |flag: &str| {
        let at = run.iter().position(|arg| arg == flag).unwrap();
        run[at + 1].clone()
    };
    assert_eq!(after("--setting-sources"), "");
    assert_eq!(after("--permission-mode"), "default");
    assert_eq!(
        after("--tools"),
        "Bash,Read,Edit,Write,NotebookEdit,AskUserQuestion"
    );
    // Without repository instructions there is no file to pass.
    assert!(!run.iter().any(|arg| arg == "--append-system-prompt-file"));

    let env = fixture.logged("env")[0]["env"].clone();
    let names: Vec<&String> = env.as_object().unwrap().keys().collect();
    assert!(
        !names.iter().any(|name| name.starts_with("PIRC_")),
        "{names:?}"
    );
    assert!(env["CLAUDECODE"].is_null());
    assert_eq!(env["ANTHROPIC_MODEL"], "from-operator");
    assert_eq!(env["ANTHROPIC_BASE_URL"], "https://example.invalid");
    assert_eq!(env["CLAUDE_CODE_DISABLE_AUTO_MEMORY"], "1");
    assert_eq!(env["ENABLE_CLAUDEAI_MCP_SERVERS"], "false");
    assert_eq!(env["DISABLE_AUTOUPDATER"], "1");

    let state = node.request(json!({ "type": "get_state" })).await;
    assert_eq!(state["data"]["model"]["provider"], "claude-code");
    assert_eq!(state["data"]["approvalMode"], "read-only");
    assert_eq!(state["data"]["sessionName"], "hello");
    // The choice is fixed; what does not apply says so.
    for command in [
        json!({ "type": "set_model", "provider": "fake", "modelId": "m" }),
        json!({ "type": "set_thinking_level", "level": "high" }),
        json!({ "type": "set_approval_mode", "mode": "auto" }),
        json!({ "type": "compact" }),
        json!({ "type": "deliver", "message": { "customType": "scheduled-run", "content": "x" } }),
    ] {
        let answer = node.request(command).await;
        assert_eq!(answer["success"], false, "{answer}");
    }
    // Context without a turn goes before the next message.
    let answer = node
        .request(json!({ "type": "deliver", "wake": false,
            "message": { "customType": "environment-change", "content": "moved" } }))
        .await;
    assert_eq!(answer["success"], true, "{answer}");
    node.run("plain").await;
    let sent = fixture.logged("stdin");
    let last = sent.last().unwrap()["stdin"]["message"]["content"][0]["text"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(last.contains("moved") && last.ends_with("plain"), "{last}");
    assert!(
        node.seen
            .iter()
            .any(|line| line["message"]["content"][0]["text"] == "Whole")
    );
    // One process served both turns.
    assert_eq!(fixture.runs().len(), 1);
    node.stop().await;
}

async fn asks_before_a_tool_and_takes_the_lease_when_allowed() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("bash make test").await;
    let card = node.card().await;
    assert_eq!(card["method"], "confirm");
    assert_eq!(card["title"], pirc_protocol::READ_ONLY_APPROVAL_TITLE);
    let message = card["message"].as_str().unwrap();
    assert!(message.starts_with("Command (bash, in "), "{message}");
    assert!(message.contains("make test"));
    // Nothing is leased before the user answers.
    assert_eq!(node.count(|line| line["type"] == "write_lease_request"), 0);
    node.confirm(&card, true).await;
    node.settle().await;
    let lease = node
        .seen
        .iter()
        .find(|line| line["type"] == "write_lease_request")
        .unwrap();
    assert_eq!(lease["path"], fixture.path("work").display().to_string());
    assert_eq!(
        fixture.logged("permission")[0]["permission"],
        json!({ "behavior": "allow", "updatedInput": { "command": "make test" } })
    );
    let start = node
        .seen
        .iter()
        .find(|line| line["type"] == "tool_execution_start")
        .unwrap();
    assert_eq!(start["toolName"], "bash");
    assert_eq!(start["args"], json!({ "command": "make test" }));
    let end = node
        .seen
        .iter()
        .find(|line| line["type"] == "tool_execution_end")
        .unwrap();
    assert_eq!(end["isError"], false);
    assert_eq!(end["toolCallId"], start["toolCallId"]);
    let result = fixture
        .entries()
        .into_iter()
        .find(|e| e["message"]["role"] == "toolResult")
        .unwrap();
    assert_eq!(result["message"]["toolName"], "bash");
    node.stop().await;
}

async fn a_declined_tool_does_not_run_and_takes_no_lease() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("write /etc/hosts").await;
    let card = node.card().await;
    assert!(
        card["message"]
            .as_str()
            .unwrap()
            .starts_with("File change (write, in ")
    );
    node.confirm(&card, false).await;
    node.settle().await;
    assert_eq!(
        fixture.logged("permission")[0]["permission"]["behavior"],
        "deny"
    );
    assert_eq!(node.count(|line| line["type"] == "write_lease_request"), 0);
    assert_eq!(
        node.count(|line| line["type"] == "tool_execution_end" && line["isError"] == true),
        1
    );
    node.stop().await;
}

async fn full_access_allows_after_the_lease_except_the_deny_list() {
    let fixture = Fixture::new();
    fixture.config(json!({ "features": { "autoMode": { "deny": ["forbidden"] } } }));
    let mut node = fixture.start().await;
    let answer = node
        .request(json!({ "type": "set_approval_mode", "mode": "full-access" }))
        .await;
    assert_eq!(answer["success"], true, "{answer}");
    node.run("write notes.txt").await;
    assert_eq!(node.cards(), 0);
    let lease = node
        .seen
        .iter()
        .find(|line| line["type"] == "write_lease_request")
        .unwrap();
    assert_eq!(
        lease["path"],
        fixture.path("work/notes.txt").display().to_string()
    );
    node.prompt("bash forbidden thing").await;
    let card = node.card().await;
    assert_eq!(card["title"], pirc_protocol::AUTO_MODE_APPROVAL_TITLE);
    node.confirm(&card, false).await;
    node.settle().await;
    assert_eq!(
        fixture.logged("permission")[1]["permission"]["behavior"],
        "deny"
    );
    // A whole project asks too; a disk is refused without a question.
    node.prompt("bash rm -rf ./*").await;
    let card = node.card().await;
    assert_eq!(card["title"], pirc_protocol::AUTO_MODE_APPROVAL_TITLE);
    node.confirm(&card, false).await;
    node.settle().await;
    let cards = node.cards();
    node.run("bash mkfs.ext4 /dev/sda").await;
    assert_eq!(node.cards(), cards);
    let refused = &fixture.logged("permission")[3]["permission"];
    assert_eq!(refused["behavior"], "deny");
    assert!(
        refused.to_string().contains("the disk /dev/sda"),
        "{refused}"
    );
    node.stop().await;
    // The mode is the conversation's.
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
    let answers = fixture.logged("permission");
    assert_eq!(answers[0]["permission"]["behavior"], "allow");
    assert_eq!(answers[1]["permission"]["behavior"], "deny");
    // Another tool than the stream showed under that id.
    assert_eq!(answers[2]["permission"]["behavior"], "deny");
    assert_eq!(node.cards(), 1);
    // An id the stream never showed.
    node.run("forge").await;
    assert_eq!(
        fixture.logged("permission")[3]["permission"]["behavior"],
        "deny"
    );
    assert_eq!(node.cards(), 1);
    // Whatever connects to the socket when no message is being answered.
    let answer = {
        use std::io::{BufRead as _, Write as _};
        #[cfg(target_os = "linux")]
        let mut stream = {
            use std::os::linux::net::SocketAddrExt as _;
            let name = fixture.socket.strip_prefix('@').unwrap();
            let address = std::os::unix::net::SocketAddr::from_abstract_name(name).unwrap();
            std::os::unix::net::UnixStream::connect_addr(&address).unwrap()
        };
        #[cfg(not(target_os = "linux"))]
        let mut stream = std::os::unix::net::UnixStream::connect(&fixture.socket).unwrap();
        writeln!(
            stream,
            "{}",
            json!({ "toolUseId": "x", "toolName": "Bash" })
        )
        .unwrap();
        tokio::task::spawn_blocking(move || {
            let mut line = String::new();
            std::io::BufReader::new(stream)
                .read_line(&mut line)
                .unwrap();
            serde_json::from_str::<Value>(&line).unwrap()
        })
        .await
        .unwrap()
    };
    assert_eq!(answer["behavior"], "deny");
    node.stop().await;
}

async fn asks_claudes_questions_on_question_cards() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("ask").await;
    let card = node.card().await;
    assert_eq!(card["method"], "select");
    assert_eq!(card["title"], "Color: Which color?");
    node.send(&json!({ "type": "extension_ui_response", "id": card["id"], "value": "Blue" }))
        .await;
    node.settle().await;
    let answer = fixture.logged("permission")[0]["permission"].clone();
    assert_eq!(answer["behavior"], "allow");
    assert_eq!(
        answer["updatedInput"]["answers"],
        json!({ "Which color?": "Blue" })
    );
    assert_eq!(answer["updatedInput"]["questions"][0]["header"], "Color");
    node.stop().await;
}

async fn a_message_sent_during_a_turn_follows_it() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("bash ls").await;
    let card = node.card().await;
    let answer = node
        .request(json!({ "type": "steer", "message": "hello again" }))
        .await;
    assert_eq!(answer["success"], true);
    let queued = node.event("queue_update").await;
    assert_eq!(queued["followUp"], json!(["hello again"]));
    node.confirm(&card, true).await;
    node.settle().await;
    assert_eq!(node.count(|line| line["type"] == "agent_start"), 1);
    assert_eq!(node.count(|line| line["type"] == "turn_start"), 2);
    let sent = fixture.logged("stdin");
    assert_eq!(
        sent.last().unwrap()["stdin"]["message"]["content"][0]["text"],
        "hello again"
    );
    node.stop().await;
}

/// Whether a process is there and not a zombie.
#[cfg(target_os = "linux")]
fn alive(pid: u64) -> bool {
    std::fs::read_to_string(format!("/proc/{pid}/stat")).is_ok_and(|stat| {
        !stat
            .rsplit_once(") ")
            .is_some_and(|(_, rest)| rest.starts_with('Z'))
    })
}

async fn stop_interrupts_and_keeps_claude_for_the_next_turn() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("hang").await;
    node.event("tool_execution_start").await;
    let answer = node.request(json!({ "type": "abort" })).await;
    assert_eq!(answer["success"], true);
    node.settle().await;
    assert_eq!(node.errors(), Vec::<String>::new());
    assert!(
        fixture
            .logged("stdin")
            .iter()
            .any(|e| e["stdin"]["request"]["subtype"] == "interrupt")
    );
    // The unfinished call is closed in the history.
    assert_eq!(
        node.count(|line| line["type"] == "tool_execution_end" && line["isError"] == true),
        1
    );
    node.run("hello").await;
    assert_eq!(fixture.runs().len(), 1);
    node.stop().await;
}

async fn stop_at_a_tool_boundary_waits_for_the_running_call() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.prompt("read").await;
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
    node.event("message_update").await;
    node.request(json!({ "type": "abort" })).await;
    node.settle().await;
    let signals: Vec<String> = fixture
        .logged("signal")
        .iter()
        .map(|e| e["signal"].as_str().unwrap().to_owned())
        .collect();
    assert_eq!(signals, ["INT", "TERM"]);
    assert_eq!(node.errors(), Vec::<String>::new());
    let id = fixture.runs()[0].last().unwrap().clone();
    node.run("hello").await;
    let run = fixture.runs()[1].clone();
    assert_eq!(&run[run.len() - 2..], ["--resume".to_owned(), id]);
    node.stop().await;
}

async fn a_new_runner_resumes_and_a_lost_transcript_needs_the_users_word() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("hello").await;
    node.stop().await;
    let id = fixture.runs()[0].last().unwrap().clone();

    let mut node = fixture.start().await;
    node.run("hello").await;
    let run = fixture.runs()[1].clone();
    assert_eq!(&run[run.len() - 2..], ["--resume".to_owned(), id.clone()]);
    assert_eq!(node.cards(), 0);
    node.stop().await;

    std::fs::remove_file(fixture.path(&format!("bin/transcripts/{id}.jsonl"))).unwrap();
    let mut node = fixture.start().await;
    node.prompt("hello").await;
    let card = node.card().await;
    assert_eq!(card["title"], "Start a new Claude Code session?");
    node.confirm(&card, false).await;
    node.settle().await;
    assert_eq!(fixture.runs().len(), 2);
    assert!(node.errors()[0].contains("no new session was started"));

    node.prompt("hello").await;
    let card = node.card().await;
    node.confirm(&card, true).await;
    node.settle().await;
    let run = fixture.runs()[2].clone();
    assert_eq!(run[run.len() - 2], "--session-id");
    assert_ne!(run[run.len() - 1], id);
    // pirc's history stays.
    assert!(
        fixture
            .entries()
            .iter()
            .filter(|e| e["message"]["role"] == "user")
            .count()
            >= 4
    );
    node.stop().await;
}

async fn a_killed_claude_fails_the_run_and_the_next_one_resumes() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("exit").await;
    let errors = node.errors();
    assert!(errors[0].contains("stopped unexpectedly"), "{errors:?}");
    assert!(errors[0].contains("boom"), "{errors:?}");
    // What it had said stays.
    assert!(
        fixture
            .entries()
            .iter()
            .any(|e| e["message"]["content"][0]["text"] == "Half")
    );
    node.run("hello").await;
    let runs = fixture.runs();
    assert_eq!(runs.len(), 2);
    assert_eq!(runs[1][runs[1].len() - 2], "--resume");
    // Its end is seen even while something else holds its output.
    let started = std::time::Instant::now();
    node.run("exit-held").await;
    assert!(started.elapsed() < Duration::from_secs(20));
    assert!(node.errors()[1].contains("stopped unexpectedly"));
    let held = fixture.logged("held")[0]["held"].as_i64().unwrap();
    // Linux ends it; elsewhere the test does.
    let held = nix::unistd::Pid::from_raw(held.try_into().unwrap());
    let _ = nix::sys::signal::kill(held, nix::sys::signal::Signal::SIGKILL);
    node.stop().await;
}

async fn what_its_shells_left_is_ended_on_stop_and_on_exit() {
    #[cfg(not(target_os = "linux"))]
    println!("  skipped: needs Linux's /proc and child subreaper");
    #[cfg(target_os = "linux")]
    {
        let fixture = Fixture::new();
        let mut node = fixture.start().await;
        node.prompt("child").await;
        node.event("message_end").await;
        node.event("message_update").await;
        let child = fixture.logged("child")[0]["child"].as_u64().unwrap();
        assert!(alive(child));
        node.request(json!({ "type": "abort" })).await;
        node.settle().await;
        assert!(!alive(child));
        // Claude Code itself stays.
        node.run("child exit").await;
        let child = fixture.logged("child")[1]["child"].as_u64().unwrap();
        assert!(!alive(child));
        assert_eq!(fixture.runs().len(), 1);
        node.stop().await;
    }
}

async fn failures_say_what_to_do() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("retry").await;
    let retry = node
        .seen
        .iter()
        .find(|line| line["type"] == "auto_retry_start")
        .unwrap();
    assert_eq!(retry["attempt"], 1);
    assert_eq!(retry["maxAttempts"], 10);
    node.run("limit").await;
    node.run("auth").await;
    node.run("key").await;
    let errors = node.errors();
    assert!(
        errors[0].contains("usage limit") && errors[0].contains("2027-01-15T"),
        "{errors:?}"
    );
    assert!(errors[1].contains("not signed in"), "{errors:?}");
    assert!(node.seen.iter().any(|line| {
        line["method"] == "notify"
            && line["message"]
                .as_str()
                .unwrap()
                .contains("ANTHROPIC_API_KEY")
    }));
    node.run("old").await;
    let errors = node.errors();
    assert!(errors[2].contains("Update Claude Code"), "{errors:?}");
    node.stop().await;
}

async fn an_agent_that_predates_this_refuses_the_session() {
    let fixture = Fixture::new();
    let mut node = fixture.start().await;
    node.run("hello").await;
    node.stop().await;
    let before = fixture.entries();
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
    assert!(said.contains("Unknown model claude-code/default"), "{said}");
    let changes = |entries: &[Value]| {
        entries
            .iter()
            .filter(|e| e["type"] == "model_change")
            .count()
    };
    assert_eq!(changes(&fixture.entries()), changes(&before));
    agent.stop().await;
}

async fn the_status_reads_the_version_and_whether_it_is_signed_in() {
    let fixture = Fixture::new();
    let status = async |behaviour: Value| {
        std::fs::write(fixture.path("bin/behaviour.json"), behaviour.to_string()).unwrap();
        let mut command = fixture.command("claude-adapter");
        let output = command.arg("--status").output().await.unwrap();
        assert!(output.status.success());
        let said = String::from_utf8(output.stdout).unwrap();
        // Nothing else of `auth status` is repeated.
        assert!(!said.contains("example.com") && !said.contains("secret-value"));
        serde_json::from_str::<Value>(&said).unwrap()
    };
    assert_eq!(
        status(json!({})).await,
        json!({ "state": "ready", "version": "2.1.354" })
    );
    assert_eq!(
        status(json!({ "version": "2.1.353" })).await,
        json!({ "state": "too_old", "version": "2.1.353" })
    );
    assert_eq!(
        status(json!({ "loggedIn": false })).await["state"],
        "not_signed_in"
    );
    assert_eq!(
        status(json!({ "authExit": 1 })).await["state"],
        "not_signed_in"
    );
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
    if program.file_name().is_some_and(|name| name == "claude") {
        return fake::run(&program, rest);
    }
    match rest.first().map(String::as_str) {
        Some("claude-adapter") => return pirc_agent::claude_code::run(rest[1..].to_vec()),
        Some("claude-permission") => {
            return pirc_agent::claude_code::permission::run(rest[1..].to_vec());
        }
        Some("agent") => return pirc_agent::run_agent(rest[1..].to_vec()),
        _ => {}
    }
    let filter: Vec<String> = rest.into_iter().filter(|a| !a.starts_with('-')).collect();
    let tests: [Test; 15] = tests![
        records_the_turn_under_pircs_events_and_entries,
        asks_before_a_tool_and_takes_the_lease_when_allowed,
        a_declined_tool_does_not_run_and_takes_no_lease,
        full_access_allows_after_the_lease_except_the_deny_list,
        a_card_is_made_once_and_only_for_a_call_of_the_stream,
        asks_claudes_questions_on_question_cards,
        a_message_sent_during_a_turn_follows_it,
        stop_interrupts_and_keeps_claude_for_the_next_turn,
        stop_at_a_tool_boundary_waits_for_the_running_call,
        stop_escalates_to_signals_and_the_next_turn_resumes,
        a_new_runner_resumes_and_a_lost_transcript_needs_the_users_word,
        a_killed_claude_fails_the_run_and_the_next_one_resumes,
        what_its_shells_left_is_ended_on_stop_and_on_exit,
        failures_say_what_to_do,
        an_agent_that_predates_this_refuses_the_session,
    ];
    let extra: [Test; 1] = tests![the_status_reads_the_version_and_whether_it_is_signed_in,];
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
