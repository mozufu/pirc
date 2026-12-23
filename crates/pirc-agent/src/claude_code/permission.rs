//! `pirc-node claude-permission <socket>`: the MCP server Claude Code asks
//! before a tool call (`--permission-prompt-tool`). It holds no authority:
//! it passes the call's id to the adapter over a local socket and returns
//! the adapter's answer.
//!
//! Any process in the sandbox can connect to that socket, so the adapter
//! trusts nothing sent over it but the id, which must be one it saw on
//! Claude Code's own stream (see [`super::adapter`]).

use std::io::{self, BufRead, BufReader, Write as _};
use std::os::unix::net::{UnixListener, UnixStream};
use std::process::ExitCode;
use std::sync::{Arc, Mutex};

use serde_json::{Value, json};

/// The MCP server's and its tool's names; Claude Code calls the tool
/// `mcp__pirc__approve`.
pub const SERVER: &str = "pirc";
pub const TOOL: &str = "approve";
/// `--permission-prompt-tool`'s value.
pub const PROMPT_TOOL: &str = "mcp__pirc__approve";
/// The longest request or answer on the socket or from Claude Code.
pub const LINE_MAX: usize = 16 * 1024 * 1024;

/// A socket address: `@name` is a Linux abstract socket, which is private
/// to the sandbox's network namespace and cannot be replaced; anything else
/// is a path.
fn address(spec: &str) -> io::Result<std::os::unix::net::SocketAddr> {
    #[cfg(target_os = "linux")]
    if let Some(name) = spec.strip_prefix('@') {
        use std::os::linux::net::SocketAddrExt as _;
        return std::os::unix::net::SocketAddr::from_abstract_name(name.as_bytes());
    }
    std::os::unix::net::SocketAddr::from_pathname(spec)
}

/// The adapter's end. A path left by the runner before is replaced.
pub(super) fn bind(spec: &str) -> io::Result<UnixListener> {
    if !(cfg!(target_os = "linux") && spec.starts_with('@')) {
        let _ = std::fs::remove_file(spec);
    }
    UnixListener::bind_addr(&address(spec)?)
}

fn connect(spec: &str) -> io::Result<UnixStream> {
    UnixStream::connect_addr(&address(spec)?)
}

/// Read one line of at most [`LINE_MAX`] bytes; `None` at the end.
fn read_line(input: &mut impl BufRead) -> io::Result<Option<String>> {
    let mut line = Vec::new();
    loop {
        let chunk = input.fill_buf()?;
        if chunk.is_empty() {
            break;
        }
        let newline = chunk.iter().position(|byte| *byte == b'\n');
        let end = newline.map_or(chunk.len(), |at| at + 1);
        if line.len() + end > LINE_MAX {
            return Err(io::Error::other("line too long"));
        }
        line.extend_from_slice(&chunk[..end]);
        input.consume(end);
        if newline.is_some() {
            break;
        }
    }
    Ok((!line.is_empty()).then(|| String::from_utf8_lossy(&line).into_owned()))
}

fn deny(message: &str) -> Value {
    json!({ "behavior": "deny", "message": message })
}

/// Ask the adapter about one call.
fn ask(socket: &str, arguments: &Value) -> Value {
    let request = json!({
        "toolUseId": arguments.get("tool_use_id").and_then(Value::as_str).unwrap_or(""),
        "toolName": arguments.get("tool_name").and_then(Value::as_str).unwrap_or(""),
    });
    let answer = (|| -> io::Result<Value> {
        let mut stream = connect(socket)?;
        stream.write_all(format!("{request}\n").as_bytes())?;
        let line = read_line(&mut BufReader::new(stream))?.unwrap_or_default();
        serde_json::from_str(&line).map_err(io::Error::other)
    })();
    answer.unwrap_or_else(|_| deny("pirc could not be asked, so the call is refused"))
}

/// The answer to one JSON-RPC request, when it has one.
fn respond(socket: &str, request: &Value) -> Option<Value> {
    let id = request.get("id")?.clone();
    let method = request.get("method").and_then(Value::as_str).unwrap_or("");
    let params = request.get("params").cloned().unwrap_or(Value::Null);
    let result = match method {
        "initialize" => json!({
            "protocolVersion": params.get("protocolVersion").cloned()
                .unwrap_or_else(|| json!("2025-06-18")),
            "capabilities": { "tools": {} },
            "serverInfo": { "name": SERVER, "version": env!("CARGO_PKG_VERSION") },
        }),
        "ping" => json!({}),
        "tools/list" => json!({ "tools": [{
            "name": TOOL,
            "description": "Ask the user whether a tool call may run.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "tool_name": { "type": "string" },
                    "input": { "type": "object" },
                    "tool_use_id": { "type": "string" },
                },
                "required": ["tool_name", "input"],
            },
        }] }),
        "tools/call" if params["name"] == TOOL => {
            let answer = ask(socket, &params["arguments"]);
            json!({ "content": [{ "type": "text", "text": answer.to_string() }] })
        }
        _ => {
            return Some(json!({ "jsonrpc": "2.0", "id": id,
                "error": { "code": -32601, "message": "Method not found" } }));
        }
    };
    Some(json!({ "jsonrpc": "2.0", "id": id, "result": result }))
}

/// Serve MCP on stdin and stdout until stdin ends.
pub fn run(args: Vec<String>) -> ExitCode {
    let Some(socket) = args.into_iter().next() else {
        eprintln!("error: claude-permission needs a socket");
        return ExitCode::from(2);
    };
    // The pipes to Claude Code are not for its tools to reopen.
    #[cfg(target_os = "linux")]
    if let Err(error) = nix::sys::prctl::set_dumpable(false) {
        eprintln!("error: cannot protect the permission server: {error}");
        return ExitCode::FAILURE;
    }
    let socket = Arc::new(socket);
    let output = Arc::new(Mutex::new(io::stdout()));
    let mut input = io::stdin().lock();
    while let Ok(Some(line)) = read_line(&mut input) {
        let Ok(request) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        let socket = socket.clone();
        let output = output.clone();
        // A call waits for the user; the others are answered meanwhile.
        std::thread::spawn(move || {
            if let Some(answer) = respond(&socket, &request)
                && let Ok(mut output) = output.lock()
            {
                let _ = writeln!(output, "{answer}").and_then(|()| output.flush());
            }
        });
    }
    ExitCode::SUCCESS
}
