//! The log file of `PIRC_LOG_DIR`, rotated at 10 MiB into five files in all
//! (`name`, `name.1` to `name.4`). Several processes may share a file (a
//! coding node and a chat node of one machine, the updater's processes): each
//! line is written, and the file rotated, under the file's lock. The Gateway
//! and the node append from one thread, so that a slow disk holds no caller;
//! the updater appends with [`FileLog`] as it goes.

use std::fs::{File, OpenOptions};
use std::io::{self, Write as _};
use std::os::unix::fs::{
    DirBuilderExt as _, MetadataExt as _, OpenOptionsExt as _, PermissionsExt as _,
};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, SyncSender, sync_channel};
use std::time::Duration;

/// A file past this size is rotated before the next line.
const MAX_BYTES: u64 = 10 * 1024 * 1024;
/// The files kept, the current one included.
const FILES: usize = 5;
/// Lines waiting for the writer; more are counted and left out.
const QUEUE: usize = 4096;
/// How long the end of the program waits for the writer.
const FLUSH_WAIT: Duration = Duration::from_secs(2);
/// The name of the thread that appends the lines.
pub(super) const WRITER: &str = "log-file";

enum Message {
    Line(String),
    Flush(SyncSender<()>),
}

static QUEUED: OnceLock<SyncSender<Message>> = OnceLock::new();
static DROPPED: AtomicU64 = AtomicU64::new(0);

/// One warning on stderr, in the lines' own form.
fn report(problem: &str) {
    let line = serde_json::json!({
        "level": 40,
        "time": super::now_ms(),
        "msg": format!("cannot write the log file, stderr only: {problem}"),
        "event": "log_file_unavailable",
    });
    let _ = writeln!(io::stderr().lock(), "{line}");
}

pub(super) fn init(dir: &Path, name: &str) {
    if QUEUED.get().is_some() {
        return;
    }
    let mut sink = match FileLog::open(dir, name) {
        Ok(sink) => sink,
        // The path is not repeated: it is the owner's own setting.
        Err(error) => return report(&error.kind().to_string()),
    };
    let (send, receive) = sync_channel(QUEUE);
    if QUEUED.set(send).is_err() {
        return;
    }
    let writer = std::thread::Builder::new()
        .name(WRITER.to_owned())
        .spawn(move || write_lines(&mut sink, &receive));
    if let Err(error) = writer {
        report(&error.kind().to_string());
    }
}

fn write_lines(sink: &mut FileLog, receive: &Receiver<Message>) {
    let mut reported = false;
    for message in receive {
        match message {
            Message::Line(line) => {
                if let Err(error) = sink.append(&line)
                    && !reported
                {
                    reported = true;
                    report(&error.kind().to_string());
                }
            }
            Message::Flush(done) => {
                let _ = done.send(());
            }
        }
    }
}

pub(super) fn append(line: String) {
    let Some(queue) = QUEUED.get() else {
        return;
    };
    let dropped = DROPPED.load(Ordering::Relaxed);
    if dropped > 0 {
        let notice = serde_json::json!({
            "level": 40,
            "time": super::now_ms(),
            "msg": "log lines were left out of this file: the disk was too slow",
            "event": "log_lines_dropped",
            "count": dropped,
        });
        if queue.try_send(Message::Line(notice.to_string())).is_ok() {
            DROPPED.fetch_sub(dropped, Ordering::Relaxed);
        }
    }
    if queue.try_send(Message::Line(line)).is_err() {
        DROPPED.fetch_add(1, Ordering::Relaxed);
    }
}

pub(super) fn flush() {
    let Some(queue) = QUEUED.get() else {
        return;
    };
    let (done, wait) = sync_channel(1);
    let deadline = std::time::Instant::now() + FLUSH_WAIT;
    let mut message = Message::Flush(done);
    while let Err(std::sync::mpsc::TrySendError::Full(back)) = queue.try_send(message) {
        if std::time::Instant::now() >= deadline {
            return;
        }
        std::thread::sleep(Duration::from_millis(5));
        message = back;
    }
    let _ = wait.recv_timeout(deadline.saturating_duration_since(std::time::Instant::now()));
}

/// One log file, appended to by the caller's thread.
pub struct FileLog {
    path: PathBuf,
    max_bytes: u64,
    file: Option<File>,
}

impl FileLog {
    /// `name` in `dir`: the directory is created mode 0700 if it is missing,
    /// the file is mode 0600. A link or anything but a file is refused.
    pub fn open(dir: &Path, name: &str) -> io::Result<Self> {
        Self::with_limit(dir, name, MAX_BYTES)
    }

    fn with_limit(dir: &Path, name: &str, max_bytes: u64) -> io::Result<Self> {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(dir)?;
        let mut log = Self {
            path: dir.join(name),
            max_bytes,
            file: None,
        };
        log.file = Some(log.open_file()?);
        Ok(log)
    }

    fn open_file(&self) -> io::Result<File> {
        // Looked at first: opening a FIFO would block, and a link would be
        // followed.
        match std::fs::symlink_metadata(&self.path) {
            Ok(at) if !at.is_file() => return Err(io::Error::from(io::ErrorKind::InvalidInput)),
            Err(error) if error.kind() != io::ErrorKind::NotFound => return Err(error),
            _ => {}
        }
        let file = OpenOptions::new()
            .append(true)
            .create(true)
            .mode(0o600)
            .open(&self.path)?;
        if file.metadata()?.mode() & 0o777 != 0o600 {
            file.set_permissions(std::fs::Permissions::from_mode(0o600))?;
        }
        Ok(file)
    }

    fn rotated(&self, index: usize) -> PathBuf {
        let mut name = self.path.clone().into_os_string();
        name.push(format!(".{index}"));
        PathBuf::from(name)
    }

    /// Append `line` and a newline in one write.
    pub fn append(&mut self, line: &str) -> io::Result<()> {
        let line = format!("{line}\n");
        // Again after a rotation, by this process or another.
        for _ in 0..8 {
            let file = match self.file.take() {
                Some(file) => file,
                None => self.open_file()?,
            };
            file.lock()?;
            let open = file.metadata()?;
            // Rotated or removed by another process meanwhile.
            let current = std::fs::symlink_metadata(&self.path)
                .is_ok_and(|at| at.ino() == open.ino() && at.dev() == open.dev());
            if !current {
                continue;
            }
            if open.len() > 0 && open.len() + line.len() as u64 > self.max_bytes {
                self.rotate()?;
                continue;
            }
            let written = (&file).write_all(line.as_bytes());
            let _ = file.unlock();
            self.file = Some(file);
            return written;
        }
        Err(io::Error::from(io::ErrorKind::Other))
    }

    fn rotate(&self) -> io::Result<()> {
        for index in (1..FILES - 1).rev() {
            match std::fs::rename(self.rotated(index), self.rotated(index + 1)) {
                Err(error) if error.kind() != io::ErrorKind::NotFound => return Err(error),
                _ => {}
            }
        }
        std::fs::rename(&self.path, self.rotated(1))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("pirc-log-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        dir
    }

    fn mode(path: &Path) -> u32 {
        std::fs::metadata(path).unwrap().mode() & 0o777
    }

    #[test]
    fn files_are_private_and_five_are_kept() {
        let root = temp("rotate");
        let dir = root.join("logs");
        let mut sink = FileLog::with_limit(&dir, "gateway.jsonl", 32).unwrap();
        for index in 0..20 {
            sink.append(&format!("line number {index:02}")).unwrap();
        }
        assert_eq!(mode(&dir), 0o700);
        let mut names: Vec<String> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().into_string().unwrap())
            .collect();
        names.sort();
        assert_eq!(
            names,
            [
                "gateway.jsonl",
                "gateway.jsonl.1",
                "gateway.jsonl.2",
                "gateway.jsonl.3",
                "gateway.jsonl.4"
            ]
        );
        for name in &names {
            assert_eq!(mode(&dir.join(name)), 0o600, "{name}");
        }
        // Two lines of 15 bytes fit in 32: the newest are in the current file.
        let read = |name: &str| std::fs::read_to_string(dir.join(name)).unwrap();
        assert_eq!(read("gateway.jsonl"), "line number 18\nline number 19\n");
        assert_eq!(read("gateway.jsonl.1"), "line number 16\nline number 17\n");
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn a_second_writer_follows_the_rotation() {
        let dir = temp("shared");
        let mut first = FileLog::with_limit(&dir, "node.jsonl", 32).unwrap();
        let mut second = FileLog::with_limit(&dir, "node.jsonl", 32).unwrap();
        first.append("first line..").unwrap();
        second.append("second line.").unwrap();
        first.append("third line..").unwrap();
        second.append("fourth line.").unwrap();
        let read = |name: &str| std::fs::read_to_string(dir.join(name)).unwrap();
        assert_eq!(read("node.jsonl"), "third line..\nfourth line.\n");
        assert_eq!(read("node.jsonl.1"), "first line..\nsecond line.\n");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn two_writers_at_once_keep_every_line_whole() {
        let dir = temp("concurrent");
        // 2 x 200 lines of 20 bytes fit in five files of 2 KiB.
        let writers: Vec<_> = ["one", "two"]
            .into_iter()
            .map(|writer| {
                let mut log = FileLog::with_limit(&dir, "updater.jsonl", 2048).unwrap();
                std::thread::spawn(move || {
                    for index in 0..200 {
                        log.append(&format!("writer {writer} line {index:03}"))
                            .unwrap();
                    }
                })
            })
            .collect();
        for writer in writers {
            writer.join().unwrap();
        }
        let mut lines: Vec<String> = std::fs::read_dir(&dir)
            .unwrap()
            .flat_map(|entry| {
                let text = std::fs::read_to_string(entry.unwrap().path()).unwrap();
                assert!(text.len() <= 2048);
                text.lines().map(str::to_owned).collect::<Vec<_>>()
            })
            .collect();
        lines.sort();
        let mut expected: Vec<String> = ["one", "two"]
            .iter()
            .flat_map(|writer| {
                (0..200).map(move |index| format!("writer {writer} line {index:03}"))
            })
            .collect();
        expected.sort();
        assert_eq!(lines, expected);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn what_cannot_be_used_is_an_error() {
        let root = temp("unusable");
        std::fs::create_dir_all(&root).unwrap();
        std::fs::write(root.join("not-a-directory"), "").unwrap();
        assert!(FileLog::open(&root.join("not-a-directory"), "a.jsonl").is_err());
        std::os::unix::fs::symlink(root.join("elsewhere"), root.join("a.jsonl")).unwrap();
        assert!(FileLog::open(&root, "a.jsonl").is_err());
        assert!(!root.join("elsewhere").exists());
        std::fs::remove_dir_all(&root).unwrap();
    }
}
