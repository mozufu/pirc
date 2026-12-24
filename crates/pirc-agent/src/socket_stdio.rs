//! stdin and stdout of an agent, or of a process an agent talks to, as Unix
//! socket pairs on Linux. A socket has no file that can be opened again, so
//! its two ends stay the only holders. stderr is a log and stays as the
//! caller set it. Elsewhere there is no `/proc`, and the command keeps the
//! stdio it had.

use std::io;
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixStream;
use std::process::Stdio;

use tokio::process::{Child, ChildStdin, ChildStdout, Command};

/// The caller's ends, until the child is spawned.
pub struct SocketStdio(Option<(ChildStdin, ChildStdout)>);

impl SocketStdio {
    /// Give `command` a socket pair for its stdin and one for its stdout.
    /// Call within a tokio runtime. `command` holds the child's ends until it
    /// is dropped, and until then the reads here do not end.
    pub fn open(command: &mut Command) -> io::Result<Self> {
        if !cfg!(target_os = "linux") {
            return Ok(Self(None));
        }
        let (stdin, child_stdin) = UnixStream::pair()?;
        let (stdout, child_stdout) = UnixStream::pair()?;
        command
            .stdin(Stdio::from(OwnedFd::from(child_stdin)))
            .stdout(Stdio::from(OwnedFd::from(child_stdout)));
        // tokio's child pipe types only read and write their descriptor, so
        // they carry a socket as well, and callers handle one kind of child.
        let stdin = std::process::ChildStdin::from(OwnedFd::from(stdin));
        let stdout = std::process::ChildStdout::from(OwnedFd::from(stdout));
        Ok(Self(Some((
            ChildStdin::from_std(stdin)?,
            ChildStdout::from_std(stdout)?,
        ))))
    }

    /// Set `child.stdin` and `child.stdout`, as a spawn with pipes leaves
    /// them.
    pub fn attach(self, child: &mut Child) {
        if let Some((stdin, stdout)) = self.0 {
            child.stdin = Some(stdin);
            child.stdout = Some(stdout);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};

    use super::*;

    fn cat() -> (Child, Command) {
        let mut command = Command::new("/bin/cat");
        command
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .kill_on_drop(true);
        let channel = SocketStdio::open(&mut command).unwrap();
        let mut child = command.spawn().unwrap();
        channel.attach(&mut child);
        (child, command)
    }

    /// More than the socket buffers hold, written and read at once, and end
    /// of file on each side when the other closes.
    #[tokio::test]
    async fn carries_large_messages_both_ways_and_ends_with_the_writer() {
        let (mut child, command) = cat();
        drop(command);
        let mut stdin = child.stdin.take().unwrap();
        let mut stdout = child.stdout.take().unwrap();
        let sent: Vec<u8> = (0..8 * 1024 * 1024u32).map(|i| (i % 251) as u8).collect();
        let writing = {
            let sent = sent.clone();
            tokio::spawn(async move { stdin.write_all(&sent).await })
        };
        let mut received = Vec::new();
        tokio::time::timeout(Duration::from_secs(30), stdout.read_to_end(&mut received))
            .await
            .unwrap()
            .unwrap();
        writing.await.unwrap().unwrap();
        assert!(received == sent);
        assert!(child.wait().await.unwrap().success());
    }

    /// Another test that starts a process holds a copy of every descriptor
    /// from its fork to its exec, so for that moment the child's end can
    /// outlive the child and a write still finds a reader.
    #[tokio::test]
    async fn a_write_fails_once_the_reader_is_gone() {
        let (mut child, command) = cat();
        drop(command);
        let mut stdin = child.stdin.take().unwrap();
        child.kill().await.unwrap();
        tokio::time::timeout(Duration::from_secs(30), async {
            while stdin.write_all(b"late\n").await.is_ok() {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .expect("writes still succeed with the reader gone");
    }

    /// Neither end of either channel can be opened by its name in `/proc`,
    /// not even by the process that holds it.
    #[cfg(target_os = "linux")]
    #[tokio::test]
    async fn the_ends_cannot_be_opened_again() {
        let (mut child, command) = cat();
        drop(command);
        let pid = child.id().unwrap();
        for fd in [0, 1] {
            let path = format!("/proc/{pid}/fd/{fd}");
            let target = std::fs::read_link(&path).unwrap();
            assert!(
                target.to_string_lossy().starts_with("socket:"),
                "{target:?}"
            );
            for write in [false, true] {
                let opened = std::fs::OpenOptions::new()
                    .read(!write)
                    .write(write)
                    .open(&path);
                assert!(opened.is_err(), "{path} opened, write: {write}");
            }
        }
        child.kill().await.unwrap();
    }
}
