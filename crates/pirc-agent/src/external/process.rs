//! A program the adapter runs and speaks JSON lines with, and everything it
//! starts.

use std::cell::{Cell, RefCell};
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

/// The longest record read from a program.
const RECORD_MAX: usize = 32 * 1024 * 1024;
/// How much of a program's error output an error message may quote.
const STDERR_TAIL: usize = 600;

/// What a program's output is allowed to be.
#[derive(Clone, Copy, Debug)]
pub struct Limits {
    /// The longest line read.
    pub line: usize,
    /// A longer line ends the reading, rather than being dropped.
    pub end_on_longer: bool,
    /// Whether [`Program::ended`] quotes the end of the error output.
    pub quote_errors: bool,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            line: RECORD_MAX,
            end_on_longer: false,
            quote_errors: true,
        }
    }
}

/// One line of at most `limit` bytes; a longer one comes back empty.
async fn read_record(
    input: &mut (impl AsyncBufRead + Unpin),
    limit: usize,
) -> std::io::Result<Option<(Vec<u8>, bool)>> {
    let mut line = Vec::new();
    let mut oversized = false;
    loop {
        let chunk = input.fill_buf().await?;
        if chunk.is_empty() {
            return Ok((!line.is_empty()).then_some((line, oversized)));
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
            return Ok(Some((line, oversized)));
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

/// A running program.
pub struct Program {
    pub pid: Pid,
    stdin: Option<tokio::net::unix::OwnedWriteHalf>,
    /// Its records; closed when its output ends.
    pub records: mpsc::UnboundedReceiver<Value>,
    /// The process, to see it end: what it started may keep its output
    /// open.
    pub child: tokio::process::Child,
    stderr: Rc<RefCell<VecDeque<u8>>>,
    longer: Rc<Cell<bool>>,
    quote_errors: bool,
}

impl Program {
    pub fn spawn(
        program: &Path,
        args: &[OsString],
        env: &[(String, String)],
        cwd: &Path,
    ) -> std::io::Result<Self> {
        Self::spawn_with(program, args, env, cwd, Limits::default())
    }

    pub fn spawn_with(
        program: &Path,
        args: &[OsString],
        env: &[(String, String)],
        cwd: &Path,
        limits: Limits,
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
        let longer = Rc::new(Cell::new(false));
        let seen = longer.clone();
        tokio::task::spawn_local(async move {
            let mut input = tokio::io::BufReader::new(stdout);
            while let Ok(Some((line, oversized))) = read_record(&mut input, limits.line).await {
                if oversized && limits.end_on_longer {
                    seen.set(true);
                    break;
                }
                // A line that is not a record is ignored.
                if let Ok(record) = serde_json::from_slice::<Value>(&line)
                    && sender.send(record).is_err()
                {
                    break;
                }
            }
        });
        let tail = Rc::new(RefCell::new(VecDeque::new()));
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
            stdin: Some(stdin),
            records,
            child,
            stderr: tail,
            longer,
            quote_errors: limits.quote_errors,
        })
    }

    /// Write one record to its input.
    pub async fn send(&mut self, record: &Value) -> std::io::Result<()> {
        let mut line = serde_json::to_vec(record)?;
        line.push(b'\n');
        match self.stdin.as_mut() {
            Some(stdin) => stdin.write_all(&line).await,
            None => Err(std::io::ErrorKind::BrokenPipe.into()),
        }
    }

    /// Its input as a queue a task writes from, so that nobody waits for it
    /// to read. [`Program::send`] does not work afterwards.
    pub fn writer(&mut self) -> mpsc::UnboundedSender<Value> {
        let (sender, mut records) = mpsc::unbounded_channel::<Value>();
        if let Some(mut stdin) = self.stdin.take() {
            tokio::task::spawn_local(async move {
                while let Some(record) = records.recv().await {
                    let Ok(mut line) = serde_json::to_vec(&record) else {
                        continue;
                    };
                    line.push(b'\n');
                    if stdin.write_all(&line).await.is_err() {
                        break;
                    }
                }
            });
        }
        sender
    }

    /// Whether it wrote a line longer than [`Limits::line`] and reading
    /// stopped there.
    pub fn wrote_too_long_a_line(&self) -> bool {
        self.longer.get()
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
        if tail.is_empty() || !self.quote_errors {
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

pub mod tree {
    /// One descendant of this process.
    pub struct Process {
        pub pid: i32,
        pub parent: i32,
        pub group: i32,
        pub zombie: bool,
    }

    /// Every descendant of this process.
    #[cfg(target_os = "linux")]
    pub fn descendants() -> Vec<Process> {
        use std::collections::HashMap;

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

    /// Every descendant of this process that still has its parent: without
    /// `/proc`, what was left behind cannot be found. `pgrep` asks the
    /// system, and the sandbox allows it where it refuses `ps`.
    #[cfg(not(target_os = "linux"))]
    pub fn descendants() -> Vec<Process> {
        use nix::unistd::{Pid, getpgid};

        let own = i32::try_from(std::process::id()).unwrap_or(0);
        let mut found = Vec::new();
        let mut next = vec![own];
        while let Some(parent) = next.pop() {
            let Ok(output) = std::process::Command::new("/usr/bin/pgrep")
                .args(["-P", &parent.to_string()])
                .stdin(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .output()
            else {
                break;
            };
            for pid in String::from_utf8_lossy(&output.stdout)
                .lines()
                .filter_map(|line| line.trim().parse::<i32>().ok())
            {
                let Ok(group) = getpgid(Some(Pid::from_raw(pid))) else {
                    continue;
                };
                next.push(pid);
                found.push(Process {
                    pid,
                    parent,
                    group: group.as_raw(),
                    zombie: false,
                });
            }
        }
        found
    }
}

/// End the process groups a program's shells started, and what they left.
/// With `keep`, that process (the program itself) and its group stay, and so
/// does a helper told apart by its argument `keep.1`.
#[cfg(target_os = "linux")]
pub fn end_descendants(keep: Option<(Pid, &str)>) {
    let found = tree::descendants();
    let own = nix::unistd::getpgrp().as_raw();
    let mut spared = vec![own];
    if let Some((program, argument)) = keep {
        spared.push(program.as_raw());
        for process in &found {
            let command = std::fs::read(format!("/proc/{}/cmdline", process.pid));
            if command.is_ok_and(|command| {
                command
                    .split(|byte| *byte == 0)
                    .any(|arg| arg == argument.as_bytes())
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
    reap(keep.map(|(program, _)| program));
}

#[cfg(not(target_os = "linux"))]
pub fn end_descendants(_keep: Option<(Pid, &str)>) {}

/// Collect the adopted processes that have ended. The program itself is left
/// to whoever waits for it.
#[cfg(target_os = "linux")]
pub fn reap(program: Option<Pid>) {
    use nix::sys::wait::{WaitPidFlag, waitpid};
    let own = i32::try_from(std::process::id()).unwrap_or(0);
    for process in tree::descendants() {
        let pid = Pid::from_raw(process.pid);
        if process.zombie && process.parent == own && Some(pid) != program {
            let _ = waitpid(pid, Some(WaitPidFlag::WNOHANG));
        }
    }
}
