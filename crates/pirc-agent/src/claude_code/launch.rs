//! Claude Code's command line, its environment, and its process with
//! everything it starts.

use std::collections::VecDeque;
use std::ffi::OsString;
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixStream as StdUnixStream;
use std::path::Path;
use std::process::Stdio;
use std::rc::Rc;
use std::time::Duration;

use nix::sys::signal::{Signal, killpg};
use nix::unistd::Pid;
use serde_json::Value;
use tokio::io::{AsyncBufRead, AsyncBufReadExt as _, AsyncReadExt as _, AsyncWriteExt as _};
use tokio::sync::mpsc;

use crate::child_signals::DefaultSignals as _;

/// Variables Claude Code gets from the adapter's environment besides the
/// operator's `env` entries: who it runs as, and what the sandbox set for
/// the network and its temporary files.
const KEPT: &[&str] = &[
    "HOME",
    "USER",
    "LOGNAME",
    "PATH",
    "LANG",
    "TMPDIR",
    "CLAUDE_CODE_TMPDIR",
    "SANDBOX_RUNTIME",
    // The sandbox's proxy.
    "NO_PROXY",
    "no_proxy",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "http_proxy",
    "https_proxy",
    "ALL_PROXY",
    "all_proxy",
    "GRPC_PROXY",
    "grpc_proxy",
    "FTP_PROXY",
    "ftp_proxy",
    "RSYNC_PROXY",
    "DOCKER_HTTP_PROXY",
    "DOCKER_HTTPS_PROXY",
    "CLOUDSDK_PROXY_TYPE",
    "CLOUDSDK_PROXY_ADDRESS",
    "CLOUDSDK_PROXY_PORT",
    "CLOUDSDK_PROXY_USERNAME",
    "CLOUDSDK_PROXY_PASSWORD",
    "GIT_CONFIG_PARAMETERS",
    "GIT_SSH_COMMAND",
    // The sandbox's private caches.
    "XDG_CACHE_HOME",
    "CARGO_HOME",
    "BUN_INSTALL_CACHE_DIR",
    "npm_config_cache",
    "NPM_CONFIG_CACHE",
    "YARN_CACHE_FOLDER",
    "PIP_CACHE_DIR",
    "GOCACHE",
    "GOMODCACHE",
    "GRADLE_USER_HOME",
    // Claude Code's own, as the operator set them.
    "CLAUDE_CONFIG_DIR",
    "CLAUDE_CODE_OAUTH_TOKEN",
];
/// Prefixes of the operator's model provider settings.
pub const OPERATOR_PREFIXES: &[&str] = &["ANTHROPIC_", "CLAUDE_CODE_USE_"];

/// Set for every run: nothing kept between conversations, no connectors of
/// the signed-in account, no self-update, and no background work that would
/// outlive a turn. A permission card waits for the user as long as any other
/// card does (the per-server timeout of [`super::mcp_config`]).
const SET: &[(&str, &str)] = &[
    ("CLAUDE_CODE_DISABLE_AUTO_MEMORY", "1"),
    ("ENABLE_CLAUDEAI_MCP_SERVERS", "false"),
    ("DISABLE_AUTOUPDATER", "1"),
    ("CLAUDE_CODE_DISABLE_BACKGROUND_TASKS", "1"),
];

/// Whether a variable never reaches Claude Code: pirc's own, and what marks
/// a process as running inside another Claude Code.
fn removed(name: &str) -> bool {
    name.starts_with("PIRC_")
        || name.starts_with("CLAUDE_CODE_MESSAGING_")
        || name == "CLAUDECODE"
        || name == "CLAUDE_CODE_SESSION_ID"
}

/// Claude Code's environment from the adapter's and the operator's `env`
/// entries of the node's `config.json`, which win.
pub fn environment(
    inherited: impl IntoIterator<Item = (String, String)>,
    configured: &[(String, String)],
) -> Vec<(String, String)> {
    let mut env: Vec<(String, String)> = inherited
        .into_iter()
        .filter(|(name, _)| {
            KEPT.contains(&name.as_str())
                || OPERATOR_PREFIXES
                    .iter()
                    .any(|prefix| name.starts_with(prefix))
        })
        .collect();
    let forced = SET
        .iter()
        .map(|(name, value)| ((*name).to_owned(), (*value).to_owned()));
    for (name, value) in configured.iter().cloned().chain(forced) {
        env.retain(|(kept, _)| *kept != name);
        env.push((name, value));
    }
    env.retain(|(name, _)| !removed(name));
    env
}

/// Which Claude Code session a process continues.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SessionArg {
    New(String),
    Resume(String),
}

impl SessionArg {
    pub fn id(&self) -> &str {
        match self {
            Self::New(id) | Self::Resume(id) => id,
        }
    }
}

/// The command line (`plans/claude-code.md`). `files` holds what the node
/// wrote ([`super::write_files`]); `tools` are Claude Code's tool names.
/// Never `--bare`, and never a mode that skips permissions.
pub fn arguments(files: &Path, tools: &str, session: &SessionArg) -> Vec<OsString> {
    let file = |name: &str| files.join(name).into_os_string();
    let mut args: Vec<OsString> = [
        "-p",
        "--input-format",
        "stream-json",
        "--output-format",
        "stream-json",
        "--verbose",
        "--include-partial-messages",
        "--replay-user-messages",
        "--setting-sources",
        "",
        "--strict-mcp-config",
        "--permission-prompt-tool",
        super::permission::PROMPT_TOOL,
        "--permission-mode",
        "default",
        "--tools",
        tools,
    ]
    .iter()
    .map(OsString::from)
    .collect();
    args.extend(["--mcp-config".into(), file(super::MCP_FILE)]);
    args.extend(["--settings".into(), file(super::SETTINGS_FILE)]);
    if files.join(super::INSTRUCTIONS_FILE).is_file() {
        args.extend([
            "--append-system-prompt-file".into(),
            file(super::INSTRUCTIONS_FILE),
        ]);
    }
    let flag = match session {
        SessionArg::New(_) => "--session-id",
        SessionArg::Resume(_) => "--resume",
    };
    args.extend([flag.into(), session.id().into()]);
    args
}

/// The longest record read from Claude Code; a longer one is dropped.
const RECORD_MAX: usize = 32 * 1024 * 1024;
/// How much of Claude Code's error output an error message may quote.
const STDERR_TAIL: usize = 600;

/// One line of at most `limit` bytes; a longer one comes back empty.
async fn read_record(
    input: &mut (impl AsyncBufRead + Unpin),
    limit: usize,
) -> std::io::Result<Option<Vec<u8>>> {
    let mut line = Vec::new();
    let mut oversized = false;
    loop {
        let chunk = input.fill_buf().await?;
        if chunk.is_empty() {
            return Ok((!line.is_empty()).then_some(line));
        }
        let newline = chunk.iter().position(|byte| *byte == b'\n');
        let end = newline.map_or(chunk.len(), |at| at + 1);
        oversized = oversized || line.len() + end > limit;
        if oversized {
            line.clear();
        } else {
            line.extend_from_slice(&chunk[..end]);
        }
        input.consume(end);
        if newline.is_some() {
            return Ok(Some(line));
        }
    }
}

/// A socket pair with our end on the runtime. Sockets, not pipes: a process
/// of the same sandbox cannot reopen one through `/proc`.
fn channel() -> std::io::Result<(tokio::net::UnixStream, Stdio)> {
    let (ours, theirs) = StdUnixStream::pair()?;
    ours.set_nonblocking(true)?;
    Ok((
        tokio::net::UnixStream::from_std(ours)?,
        Stdio::from(OwnedFd::from(theirs)),
    ))
}

/// A running Claude Code.
pub struct Claude {
    pub pid: Pid,
    stdin: tokio::net::unix::OwnedWriteHalf,
    /// Its records; closed when its output ends.
    pub records: mpsc::UnboundedReceiver<Value>,
    /// The process, to see it end: what it started may keep its output
    /// open.
    pub child: tokio::process::Child,
    stderr: Rc<std::cell::RefCell<VecDeque<u8>>>,
}

impl Claude {
    pub fn spawn(
        program: &Path,
        args: &[OsString],
        env: &[(String, String)],
        cwd: &Path,
    ) -> std::io::Result<Self> {
        let (stdin, stdin_theirs) = channel()?;
        let (stdout, stdout_theirs) = channel()?;
        let (stderr, stderr_theirs) = channel()?;
        // The command keeps the other ends until it is dropped, at the end
        // of this statement: without that our reads would never end.
        let child = tokio::process::Command::new(program)
            .args(args)
            .env_clear()
            .envs(env.iter().map(|(name, value)| (name, value)))
            .current_dir(cwd)
            .stdin(stdin_theirs)
            .stdout(stdout_theirs)
            .stderr(stderr_theirs)
            // Its own group, apart from the adapter's, so it can be ended.
            .process_group(0)
            .default_signals()
            .kill_on_drop(true)
            .spawn()?;
        let pid = child
            .id()
            .and_then(|id| i32::try_from(id).ok())
            .map(Pid::from_raw)
            .ok_or_else(|| std::io::Error::other("the process has no id"))?;
        let (_, stdin) = stdin.into_split();
        let (sender, records) = mpsc::unbounded_channel();
        tokio::task::spawn_local(async move {
            let mut input = tokio::io::BufReader::new(stdout);
            while let Ok(Some(line)) = read_record(&mut input, RECORD_MAX).await {
                // A line that is not a record is ignored.
                if let Ok(record) = serde_json::from_slice::<Value>(&line)
                    && sender.send(record).is_err()
                {
                    break;
                }
            }
        });
        let tail = Rc::new(std::cell::RefCell::new(VecDeque::new()));
        let kept = tail.clone();
        tokio::task::spawn_local(async move {
            let mut stderr = stderr;
            let mut buffer = [0u8; 4096];
            while let Ok(read @ 1..) = stderr.read(&mut buffer).await {
                let mut tail = kept.borrow_mut();
                tail.extend(&buffer[..read]);
                let excess = tail.len().saturating_sub(STDERR_TAIL);
                tail.drain(..excess);
            }
        });
        Ok(Self {
            pid,
            stdin,
            records,
            child,
            stderr: tail,
        })
    }

    /// Write one record to its input.
    pub async fn send(&mut self, record: &Value) -> std::io::Result<()> {
        let mut line = serde_json::to_vec(record)?;
        line.push(b'\n');
        self.stdin.write_all(&line).await
    }

    /// Send `signal` to its process group.
    pub fn signal(&self, signal: Signal) {
        // It has not been waited for while `child.id()` answers, so the id
        // cannot name another group.
        if self.child.id().is_some() {
            let _ = killpg(self.pid, signal);
        }
    }

    /// Wait for it to end, for how it ended and the end of its error output.
    /// What it left behind is ended first, so nothing keeps its output open.
    pub async fn ended(mut self) -> String {
        let status = tokio::time::timeout(Duration::from_secs(5), self.child.wait()).await;
        if status.is_err() {
            self.signal(Signal::SIGKILL);
            let _ = self.child.wait().await;
        }
        let status = match status {
            Ok(Ok(status)) => status.to_string(),
            _ => "it did not exit".to_owned(),
        };
        let tail: Vec<u8> = self.stderr.borrow().iter().copied().collect();
        let tail = crate::redact::redact_secrets(String::from_utf8_lossy(&tail).trim());
        if tail.is_empty() {
            status
        } else {
            format!("{status}: {tail}")
        }
    }
}

/// Make this process the parent of whatever its descendants leave behind, so
/// that it can still be found and ended (Linux). The sandbox's own process
/// namespace ends everything when the conversation's runner stops.
pub fn adopt_orphans() {
    #[cfg(target_os = "linux")]
    let _ = nix::sys::prctl::set_child_subreaper(true);
}

#[cfg(target_os = "linux")]
mod tree {
    use std::collections::HashMap;

    pub struct Process {
        pub pid: i32,
        pub parent: i32,
        pub group: i32,
        pub zombie: bool,
    }

    /// Every descendant of this process.
    pub fn descendants() -> Vec<Process> {
        let mut all: HashMap<i32, Vec<Process>> = HashMap::new();
        let Ok(entries) = std::fs::read_dir("/proc") else {
            return Vec::new();
        };
        for entry in entries.flatten() {
            let Some(pid) = entry.file_name().to_str().and_then(|n| n.parse().ok()) else {
                continue;
            };
            let Ok(stat) = std::fs::read_to_string(entry.path().join("stat")) else {
                continue;
            };
            // `pid (name) state ppid pgrp …`; the name may hold anything.
            let Some((_, rest)) = stat.rsplit_once(") ") else {
                continue;
            };
            let mut fields = rest.split(' ');
            let state = fields.next().unwrap_or("");
            let (Some(Ok(parent)), Some(Ok(group))) = (
                fields.next().map(str::parse::<i32>),
                fields.next().map(str::parse::<i32>),
            ) else {
                continue;
            };
            all.entry(parent).or_default().push(Process {
                pid,
                parent,
                group,
                zombie: state == "Z",
            });
        }
        let own = i32::try_from(std::process::id()).unwrap_or(0);
        let mut found = Vec::new();
        let mut next = vec![own];
        while let Some(parent) = next.pop() {
            for process in all.remove(&parent).unwrap_or_default() {
                next.push(process.pid);
                found.push(process);
            }
        }
        found
    }
}

/// End the process groups Claude Code's shells started, and what they left.
/// With `keep`, that process (Claude Code itself) and its group stay, and so
/// does the permission server, told apart by its argument `keep.1`.
#[cfg(target_os = "linux")]
pub fn end_descendants(keep: Option<(Pid, &str)>) {
    let found = tree::descendants();
    let own = nix::unistd::getpgrp().as_raw();
    let mut spared = vec![own];
    if let Some((claude, socket)) = keep {
        spared.push(claude.as_raw());
        for process in &found {
            let command = std::fs::read(format!("/proc/{}/cmdline", process.pid));
            if command.is_ok_and(|command| {
                command
                    .split(|byte| *byte == 0)
                    .any(|arg| arg == socket.as_bytes())
            }) {
                spared.push(process.group);
            }
        }
    }
    for process in &found {
        if process.group > 1 && !spared.contains(&process.group) {
            let _ = killpg(Pid::from_raw(process.group), Signal::SIGKILL);
        }
    }
    reap(keep.map(|(claude, _)| claude));
}

#[cfg(not(target_os = "linux"))]
pub fn end_descendants(_keep: Option<(Pid, &str)>) {}

/// Collect the adopted processes that have ended. Claude Code itself is left
/// to whoever waits for it.
#[cfg(target_os = "linux")]
pub fn reap(claude: Option<Pid>) {
    use nix::sys::wait::{WaitPidFlag, waitpid};
    let own = i32::try_from(std::process::id()).unwrap_or(0);
    for process in tree::descendants() {
        let pid = Pid::from_raw(process.pid);
        if process.zombie && process.parent == own && Some(pid) != claude {
            let _ = waitpid(pid, Some(WaitPidFlag::WNOHANG));
        }
    }
}
