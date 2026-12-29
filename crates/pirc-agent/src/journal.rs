//! Synchronized append-only journals. Recovery and compatibility fencing occur at open.
//! The same descriptor-based writer is used by standalone agents and node persistence.
use nix::errno::Errno;
use nix::fcntl::{Flock, FlockArg, OFlag, openat};
use nix::sys::stat::{Mode, mkdirat};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::cell::RefCell;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::unix::fs::{FileExt, MetadataExt};
use std::path::Path;

pub const MAX_BYTES: u64 = 64 * 1024 * 1024;
pub fn digest(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
fn open(parent: &File, name: &str, flags: OFlag) -> Result<File, String> {
    openat(
        parent,
        name,
        flags | OFlag::O_CLOEXEC | OFlag::O_NOFOLLOW | OFlag::O_NONBLOCK,
        Mode::from_bits_truncate(0o600),
    )
    .map(File::from)
    .map_err(|e| format!("journal_io:{e:?}"))
}
fn identity(file: &File) -> Result<(u64, u64), String> {
    let m = file.metadata().map_err(|_| "journal_metadata")?;
    Ok((m.dev(), m.ino()))
}
#[cfg(test)]
thread_local! {static FAIL_DIRECTORY_SYNC:std::cell::Cell<bool>=const {std::cell::Cell::new(false)};}
#[cfg(test)]
pub(crate) fn fail_directory_sync_once() {
    FAIL_DIRECTORY_SYNC.set(true);
}
fn sync_dir(parent: &File) -> Result<(), String> {
    #[cfg(test)]
    if FAIL_DIRECTORY_SYNC.replace(false) {
        return Err("journal_directory_sync_failed".into());
    }

    parent
        .sync_all()
        .map_err(|_| "journal_directory_sync_failed".into())
}
fn lock(file: File) -> Result<Flock<File>, String> {
    let metadata = file.metadata().map_err(|_| "writer_lock_unavailable")?;
    if !metadata.is_file()
        || metadata.nlink() != 1
        || metadata.uid() != nix::unistd::geteuid().as_raw()
        || metadata.mode() & 0o022 != 0
    {
        return Err("writer_lock_unavailable".into());
    }
    let mut file = file;
    for attempt in 0..3 {
        match Flock::lock(file, FlockArg::LockExclusiveNonblock) {
            Ok(guard) => return Ok(guard),
            Err((returned, error)) => {
                file = returned;
                match error {
                    Errno::EAGAIN => return Err("writer_busy".into()),
                    Errno::EINTR if attempt < 2 => continue,
                    Errno::ENOSYS | Errno::EOPNOTSUPP => {
                        return Err(format!("writer_lock_unsupported:{error}"));
                    }
                    _ => return Err(format!("writer_lock_unavailable:{error}")),
                }
            }
        }
    }
    Err("writer_lock_unavailable:EINTR".into())
}
fn legacy(parent: &File, name: &str, allow_directory: bool) -> Result<(), String> {
    let file = match open(parent, name, OFlag::O_RDONLY) {
        Ok(f) => f,
        Err(e) if e.ends_with("ENOENT") => return Ok(()),
        Err(_) => return Err("writer_lock_unavailable".into()),
    };
    if file
        .metadata()
        .map_err(|_| "writer_lock_unavailable")?
        .is_dir()
    {
        if !allow_directory {
            return Err("writer_lock_unavailable".into());
        }
        let mut dir = nix::dir::Dir::from_fd(file.into()).map_err(|_| "writer_lock_unavailable")?;
        for entry in dir.iter() {
            let entry = entry.map_err(|_| "writer_lock_unavailable")?;
            if !matches!(entry.file_name().to_bytes(), b"." | b"..") {
                return Err("writer_lock_unavailable".into());
            }
        }
        return Ok(());
    }
    let mut text = String::new();
    file.take(4096)
        .read_to_string(&mut text)
        .map_err(|_| "writer_lock_unavailable")?;
    let value: Value = serde_json::from_str(&text).map_err(|_| "writer_lock_unavailable")?;
    let pid = value
        .get("pid")
        .and_then(Value::as_i64)
        .and_then(|p| i32::try_from(p).ok())
        .filter(|p| *p > 0)
        .ok_or("writer_lock_unavailable")?;
    match nix::sys::signal::kill(nix::unistd::Pid::from_raw(pid), None) {
        Ok(()) | Err(Errno::EPERM) => Err("writer_busy".into()),
        Err(Errno::ESRCH) => Err("writer_cold_cutover_required".into()),
        _ => Err("writer_lock_unavailable".into()),
    }
}
fn parent_of(path: &Path) -> Result<File, String> {
    use std::os::unix::fs::OpenOptionsExt;
    std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(nix::libc::O_DIRECTORY | nix::libc::O_NOFOLLOW)
        .open(path.parent().ok_or("unsafe_journal_path")?)
        .map_err(|_| "unsafe_journal_path".into())
}
/// A parsed prefix plus exact byte boundary; a read never repairs an incomplete tail.
pub struct Prefix {
    pub values: Vec<Value>,
    pub valid_bytes: usize,
    pub incomplete: bool,
    pub needs_newline: bool,
}
pub fn parse(raw: &[u8]) -> Result<Prefix, String> {
    if raw.len() as u64 > MAX_BYTES {
        return Err("journal_capacity".into());
    }
    let mut values = Vec::new();
    let mut offset = 0;
    for line in raw.split_inclusive(|b| *b == b'\n') {
        let complete = line.ends_with(b"\n");
        let text = match std::str::from_utf8(line) {
            Ok(s) => s,
            Err(e) if !complete && e.error_len().is_none() => {
                return Ok(Prefix {
                    values,
                    valid_bytes: offset,
                    incomplete: true,
                    needs_newline: false,
                });
            }
            Err(_) => return Err("invalid_utf8".into()),
        };
        if !text.trim().is_empty() {
            match serde_json::from_str(text) {
                Ok(value) => values.push(value),
                Err(_) if !complete => {
                    return Ok(Prefix {
                        values,
                        valid_bytes: offset,
                        incomplete: true,
                        needs_newline: false,
                    });
                }
                Err(_) => return Err("invalid_journal_jsonl".into()),
            }
        }
        offset += line.len();
    }
    Ok(Prefix {
        values,
        valid_bytes: offset,
        incomplete: false,
        needs_newline: !raw.is_empty() && !raw.ends_with(b"\n"),
    })
}
pub fn read(parent: &File, name: &str) -> Result<Vec<u8>, String> {
    read_identified(parent, name).map(|(bytes, _)| bytes)
}
/// The content with the identity of the file it came from, `None` for none.
fn read_identified(parent: &File, name: &str) -> Result<(Vec<u8>, Option<Identity>), String> {
    let mut file = match open(parent, name, OFlag::O_RDONLY) {
        Ok(f) => f,
        Err(e) if e.ends_with("ENOENT") => return Ok((Vec::new(), None)),
        Err(e) => return Err(e),
    };
    let metadata = file.metadata().map_err(|_| "journal_metadata")?;
    if !metadata.is_file()
        || metadata.nlink() != 1
        || metadata.uid() != nix::unistd::geteuid().as_raw()
    {
        return Err("unsafe_journal_path".into());
    }
    let mut bytes = Vec::new();
    (&mut file)
        .take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "journal_read")?;
    count_read(bytes.len());
    if bytes.len() as u64 > MAX_BYTES {
        return Err("journal_capacity".into());
    }
    Ok((bytes, Some((metadata.dev(), metadata.ino()))))
}
pub struct Journal {
    parent: File,
    name: String,
    mutex: File,
    fence: File,
    /// The content as of the last [`Journal::append_after`], so the next one
    /// reads no more than its end.
    seen: RefCell<Option<Seen>>,
}

/// A file's device and inode.
type Identity = (u64, u64);
/// What a file was when its content was last known.
struct Seen {
    stamp: Stamp,
    hasher: Sha256,
    /// The last bytes, read again before they are built on.
    tail: Vec<u8>,
}

const TAIL: usize = 4096;

/// A file's identity, size and times: while they are the same, what was read
/// of it still stands.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Stamp {
    identity: (u64, u64),
    length: u64,
    modified: (i64, i64),
    changed: (i64, i64),
}

impl Stamp {
    pub fn length(&self) -> u64 {
        self.length
    }
    pub fn identity(&self) -> (u64, u64) {
        self.identity
    }
}

pub fn stamp(file: &File) -> Result<Stamp, String> {
    let m = file.metadata().map_err(|_| "journal_metadata")?;
    Ok(Stamp {
        identity: (m.dev(), m.ino()),
        length: m.len(),
        modified: (m.mtime(), m.mtime_nsec()),
        changed: (m.ctime(), m.ctime_nsec()),
    })
}

/// Whether the bytes of `file` at `offset` are `expected`.
pub fn holds_at(file: &File, offset: u64, expected: &[u8]) -> bool {
    let mut bytes = vec![0; expected.len()];
    if file.read_exact_at(&mut bytes, offset).is_err() {
        return false;
    }
    count_read(bytes.len());
    bytes == expected
}

thread_local! {static READ_BYTES: std::cell::Cell<usize> = const {std::cell::Cell::new(0)};}
pub(crate) fn count_read(bytes: usize) {
    READ_BYTES.set(READ_BYTES.get() + bytes);
}
/// Bytes of journals this thread has read, for tests that count.
pub fn read_bytes() -> usize {
    READ_BYTES.get()
}
impl Journal {
    pub fn at_path(
        path: &Path,
        validate: impl Fn(&[Value]) -> Result<(), String>,
    ) -> Result<Self, String> {
        Self::at_path_mode(path, validate, true)
    }
    /// Open for a checked append without silently repairing someone else's tail.
    /// Repair remains a separate, explicitly authorized writer-open operation.
    pub fn at_path_without_repair(
        path: &Path,
        validate: impl Fn(&[Value]) -> Result<(), String>,
    ) -> Result<Self, String> {
        Self::at_path_mode(path, validate, false)
    }
    fn at_path_mode(
        path: &Path,
        validate: impl Fn(&[Value]) -> Result<(), String>,
        repair: bool,
    ) -> Result<Self, String> {
        Self::open_mode(
            parent_of(path)?,
            path.file_name()
                .and_then(|n| n.to_str())
                .ok_or("unsafe_journal_path")?,
            validate,
            repair,
        )
    }
    /// [`Journal::at_path_without_repair`] for a journal whose whole content
    /// the caller holds, clean, as of `stamp`: nothing is read to open it, and
    /// [`Journal::append_after`] reads only its end.
    pub fn at_path_known(path: &Path, content: &[u8], stamp: Stamp) -> Result<Self, String> {
        let parent = parent_of(path)?;
        let name = path
            .file_name()
            .and_then(|n| n.to_str())
            .ok_or("unsafe_journal_path")?;
        let journal = Self::guards(parent, name)?.0;
        *journal.seen.borrow_mut() = Some(Seen {
            stamp,
            hasher: Sha256::new_with_prefix(content),
            tail: content[content.len().saturating_sub(TAIL)..].to_vec(),
        });
        Ok(journal)
    }
    /// The stamp after the last append, unless someone else wrote meanwhile.
    pub fn written(&self) -> Option<Stamp> {
        self.seen.borrow().as_ref().map(|seen| seen.stamp.clone())
    }
    /// The journal's lock and fence, taken and verified; returns the lock too.
    fn guards(parent: File, name: &str) -> Result<(Self, Flock<File>), String> {
        if name.contains('/') || name == "." || name == ".." || name.is_empty() {
            return Err("unsafe_journal_path".into());
        }
        let mutex_name = format!("{name}.writer-mutex");
        let guard = lock(open(&parent, &mutex_name, OFlag::O_RDWR | OFlag::O_CREAT)?)?;
        let mutex = guard.try_clone().map_err(|_| "writer_lock_unavailable")?;
        let fence_name = format!("{name}.writer-lock");
        legacy(&parent, &format!("{fence_name}.recovery"), false)?;
        match mkdirat(
            &parent,
            fence_name.as_str(),
            Mode::from_bits_truncate(0o700),
        ) {
            Ok(()) | Err(Errno::EEXIST) => {}
            Err(_) => return Err("writer_lock_unavailable".into()),
        }
        legacy(&parent, &fence_name, true)?;
        let fence = open(&parent, &fence_name, OFlag::O_RDONLY | OFlag::O_DIRECTORY)?;
        legacy(&parent, &format!("{fence_name}.recovery"), false)?;
        Ok((
            Self {
                parent,
                name: name.into(),
                mutex,
                fence,
                seen: RefCell::new(None),
            },
            guard,
        ))
    }
    pub fn open(
        parent: File,
        name: &str,
        validate: impl Fn(&[Value]) -> Result<(), String>,
    ) -> Result<Self, String> {
        Self::open_mode(parent, name, validate, true)
    }
    fn open_mode(
        parent: File,
        name: &str,
        validate: impl Fn(&[Value]) -> Result<(), String>,
        repair: bool,
    ) -> Result<Self, String> {
        let (journal, guard) = Self::guards(parent, name)?;
        let parent = &journal.parent;
        let raw = read(parent, name)?;
        let parsed = parse(&raw)?;
        if !repair && (parsed.incomplete || parsed.needs_newline) {
            return Err("journal_repair_required".into());
        }
        validate(&parsed.values)?;
        if parsed.incomplete {
            let evidence = format!("{name}.incomplete-{}", crate::random_hex(8));
            let mut backup = open(
                parent,
                &evidence,
                OFlag::O_WRONLY | OFlag::O_CREAT | OFlag::O_EXCL,
            )?;
            backup
                .write_all(&raw[parsed.valid_bytes..])
                .and_then(|()| backup.sync_all())
                .map_err(|_| "journal_evidence_sync_failed")?;
            sync_dir(parent)?;
        }
        if !raw.is_empty() {
            let mut file = open(parent, name, OFlag::O_RDWR)?;
            if parsed.incomplete {
                file.set_len(parsed.valid_bytes as u64)
                    .map_err(|_| "journal_repair_failed")?;
            } else if parsed.needs_newline {
                file.seek(SeekFrom::End(0))
                    .and_then(|_| file.write_all(b"\n"))
                    .map_err(|_| "journal_repair_failed")?;
            }
            file.sync_all().map_err(|_| "journal_sync_failed")?;
        }
        sync_dir(parent)?;
        drop(guard);
        Ok(journal)
    }
    /// The writer lock, while the writer this journal opened still holds it.
    fn exclusive(&self) -> Result<Flock<File>, String> {
        let guard = lock(open(
            &self.parent,
            &format!("{}.writer-mutex", self.name),
            OFlag::O_RDWR,
        )?)?;
        if identity(&guard)? != identity(&self.mutex)?
            || identity(&open(
                &self.parent,
                &format!("{}.writer-lock", self.name),
                OFlag::O_RDONLY | OFlag::O_DIRECTORY,
            )?)? != identity(&self.fence)?
        {
            return Err("writer_identity_changed_reopen".into());
        }
        Ok(guard)
    }
    /// The file to append to, if it is still the one that was `read`. A
    /// program that ignores the lock may have replaced it since, and nothing
    /// is known of what the replacement holds.
    fn append_target(&self, read: Option<(u64, u64)>, access: OFlag) -> Result<File, String> {
        let flags = access
            | OFlag::O_APPEND
            | match read {
                Some(_) => OFlag::empty(),
                None => OFlag::O_CREAT | OFlag::O_EXCL,
            };
        let file = match open(&self.parent, &self.name, flags) {
            Err(e) if e.ends_with("ENOENT") || e.ends_with("EEXIST") => {
                return Err("writer_identity_changed_reopen".into());
            }
            file => file?,
        };
        if read.is_some_and(|read| identity(&file).ok() != Some(read)) {
            return Err("writer_identity_changed_reopen".into());
        }
        Ok(file)
    }
    /// Whether what was written to `file` is what the journal's name leads to.
    fn still_named(&self, file: &File) -> Result<(), String> {
        let named = open(&self.parent, &self.name, OFlag::O_RDONLY)
            .and_then(|named| identity(&named))
            .map_err(|_| "commit_outcome_unknown_reopen")?;
        if identity(file).ok() != Some(named) {
            return Err("commit_outcome_unknown_reopen".into());
        }
        Ok(())
    }
    pub fn transaction<T>(
        &self,
        work: impl FnOnce(&[u8]) -> Result<(T, Vec<u8>), String>,
    ) -> Result<T, String> {
        let _guard = self.exclusive()?;
        let (raw, read) = read_identified(&self.parent, &self.name)?;
        let (result, delta) = work(&raw)?;
        if !delta.is_empty() {
            if raw.len() + delta.len() > MAX_BYTES as usize {
                return Err("journal_capacity".into());
            }
            let mut file = self.append_target(read, OFlag::O_WRONLY)?;
            file.write_all(&delta)
                .and_then(|()| file.sync_all())
                .map_err(|_| "commit_outcome_unknown_reopen")?;
            sync_dir(&self.parent).map_err(|_| "commit_outcome_unknown_reopen")?;
            self.still_named(&file)?;
        } else if !raw.is_empty() {
            open(&self.parent, &self.name, OFlag::O_RDONLY)?
                .sync_all()
                .map_err(|_| "journal_sync_failed")?;
            sync_dir(&self.parent)?;
        }
        Ok(result)
    }
    /// Append `delta` to the content whose digest is `expected`, and return
    /// the digest after it. While the file is as this journal left it, only
    /// its end is read. `check` gets the whole content when it had to be read
    /// again, else `None`, and may refuse the append.
    pub fn append_after(
        &self,
        expected: &str,
        delta: &[u8],
        check: impl FnOnce(Option<&[u8]>) -> Result<(), String>,
    ) -> Result<String, String> {
        let _guard = self.exclusive()?;
        let current = match open(&self.parent, &self.name, OFlag::O_RDONLY) {
            Ok(file) => Some(file),
            Err(error) if error.ends_with("ENOENT") => None,
            Err(error) => return Err(error),
        };
        let unchanged = self.seen.borrow_mut().take().filter(|seen| {
            current.as_ref().is_some_and(|file| {
                stamp(file).is_ok_and(|now| now == seen.stamp)
                    && holds_at(file, seen.stamp.length - seen.tail.len() as u64, &seen.tail)
            })
        });
        let (mut hasher, length, mut tail, raw, read) = match unchanged {
            Some(seen) => (
                seen.hasher,
                seen.stamp.length,
                seen.tail,
                None,
                Some(seen.stamp.identity),
            ),
            None => {
                let (raw, read) = read_identified(&self.parent, &self.name)?;
                let tail = raw[raw.len().saturating_sub(TAIL)..].to_vec();
                (
                    Sha256::new_with_prefix(&raw),
                    raw.len() as u64,
                    tail,
                    Some(raw),
                    read,
                )
            }
        };
        if format!("{:x}", hasher.clone().finalize()) != expected {
            return Err("writer_stale_reopen".into());
        }
        if raw
            .as_ref()
            .is_some_and(|raw| !raw.is_empty() && !raw.ends_with(b"\n"))
        {
            return Err("journal_repair_required".into());
        }
        if length + delta.len() as u64 > MAX_BYTES {
            return Err("journal_capacity".into());
        }
        check(raw.as_deref())?;
        let mut file = self.append_target(read, OFlag::O_RDWR)?;
        file.write_all(delta)
            .and_then(|()| file.sync_all())
            .map_err(|_| "commit_outcome_unknown_reopen")?;
        sync_dir(&self.parent).map_err(|_| "commit_outcome_unknown_reopen")?;
        // The end read back is what was meant to be written.
        if !holds_at(&file, length, delta) {
            return Err("commit_outcome_unknown_reopen".into());
        }
        self.still_named(&file)?;
        hasher.update(delta);
        let digest = format!("{:x}", hasher.clone().finalize());
        tail.extend_from_slice(delta);
        tail.drain(..tail.len().saturating_sub(TAIL));
        let stamp = stamp(&file)?;
        if stamp.length == length + delta.len() as u64 {
            *self.seen.borrow_mut() = Some(Seen {
                stamp,
                hasher,
                tail,
            });
        }
        Ok(digest)
    }
    pub fn snapshot(&self) -> Result<Vec<u8>, String> {
        self.transaction(|raw| Ok((raw.to_vec(), Vec::new())))
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn recovery_preserves_evidence_and_rejects_middle_corruption() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("session.jsonl");
        std::fs::write(&p, b"{\"a\":1}\n{\"torn\":").unwrap();
        let j = Journal::at_path(&p, |_| Ok(())).unwrap();
        assert_eq!(j.snapshot().unwrap(), b"{\"a\":1}\n");
        assert!(std::fs::read_dir(d.path()).unwrap().any(|e| {
            e.unwrap()
                .file_name()
                .to_string_lossy()
                .contains("incomplete-")
        }));
        std::fs::write(&p, b"{\"a\":1}\ninvalid\n{}").unwrap();
        assert!(Journal::at_path(&p, |_| Ok(())).is_err());
    }
    #[test]
    fn an_append_reads_only_the_end_of_an_unchanged_file() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("s.jsonl");
        let j = Journal::at_path(&p, |_| Ok(())).unwrap();
        let mut content = vec![b'x'; 100_000];
        content.push(b'\n');
        let mut hash = j.append_after(&digest(b""), &content, |_| Ok(())).unwrap();
        let before = READ_BYTES.get();
        for n in 0..10 {
            let line = format!("{{\"n\":{n}}}\n");
            hash = j
                .append_after(&hash, line.as_bytes(), |reloaded| {
                    assert!(reloaded.is_none());
                    Ok(())
                })
                .unwrap();
            content.extend_from_slice(line.as_bytes());
        }
        assert!(READ_BYTES.get() - before <= 10 * (TAIL + 16));
        assert_eq!(std::fs::read(&p).unwrap(), content);
        assert_eq!(hash, digest(&content));
    }
    #[test]
    fn an_append_notices_a_file_changed_underneath() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("s.jsonl");
        let j = Journal::at_path(&p, |_| Ok(())).unwrap();
        let first = j.append_after(&digest(b""), b"{}\n", |_| Ok(())).unwrap();
        // A lost write: the file is shorter than what was appended.
        File::options()
            .write(true)
            .open(&p)
            .unwrap()
            .set_len(1)
            .unwrap();
        assert_eq!(
            j.append_after(&first, b"{}\n", |_| Ok(())).unwrap_err(),
            "writer_stale_reopen"
        );
        // The same length with other bytes.
        std::fs::write(&p, b"[]\n").unwrap();
        assert_eq!(
            j.append_after(&first, b"{}\n", |_| Ok(())).unwrap_err(),
            "writer_stale_reopen"
        );
        assert_eq!(std::fs::read(&p).unwrap(), b"[]\n");
    }
    #[test]
    fn an_append_refuses_a_file_replaced_before_the_write() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("s.jsonl");
        let replace = || {
            std::fs::write(d.path().join("other"), b"unchecked\n").unwrap();
            std::fs::rename(d.path().join("other"), &p).unwrap();
        };
        let j = Journal::at_path(&p, |_| Ok(())).unwrap();
        let refused = |result: Result<(), String>| {
            assert_eq!(result.unwrap_err(), "writer_identity_changed_reopen");
            assert_eq!(std::fs::read(&p).unwrap(), b"unchecked\n");
        };
        // One that appeared where there was none.
        refused(j.transaction(|_| {
            replace();
            Ok(((), b"{}\n".to_vec()))
        }));
        std::fs::write(&p, b"{}\n").unwrap();
        refused(j.transaction(|_| {
            replace();
            Ok(((), b"{}\n".to_vec()))
        }));
        // Both when the whole file is read and when only its end is.
        std::fs::write(&p, b"").unwrap();
        let first = j.append_after(&digest(b""), b"{}\n", |_| Ok(())).unwrap();
        refused(
            j.append_after(&first, b"{}\n", |_| {
                replace();
                Ok(())
            })
            .map(drop),
        );
    }
    #[test]
    fn transaction_cas_and_identity_checks() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("s.jsonl");
        let j = Journal::at_path(&p, |_| Ok(())).unwrap();
        j.transaction(|raw| {
            assert!(raw.is_empty());
            Ok(((), b"{}\n".to_vec()))
        })
        .unwrap();
        std::fs::remove_file(d.path().join("s.jsonl.writer-mutex")).unwrap();
        assert!(j.snapshot().is_err());
    }
}

#[cfg(test)]
mod recovery_fault_tests {
    use super::*;
    #[test]
    fn directory_sync_failure_keeps_outcome_unknown_until_synchronized_reopen() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("journal.jsonl");
        let writer = Journal::at_path(&path, |_| Ok(())).unwrap();
        FAIL_DIRECTORY_SYNC.set(true);
        let result = writer.transaction(|_| Ok(((), b"{\"value\":1}\n".to_vec())));
        assert_eq!(result.unwrap_err(), "commit_outcome_unknown_reopen");
        let recovered = Journal::at_path(&path, |_| Ok(())).unwrap();
        assert_eq!(recovered.snapshot().unwrap(), b"{\"value\":1}\n");
    }
    #[test]
    fn old_pid_locks_are_never_automatically_stolen() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("journal.jsonl");
        std::fs::write(
            dir.path().join("journal.jsonl.writer-lock"),
            format!("{{\"pid\":{}}}", std::process::id()),
        )
        .unwrap();
        assert_eq!(
            Journal::at_path(&path, |_| Ok(())).err().unwrap(),
            "writer_busy"
        );
        assert!(dir.path().join("journal.jsonl.writer-lock").is_file());
    }
}

#[cfg(test)]
mod lock_path_tests {
    use super::*;
    #[test]
    fn independent_descriptors_exclude_concurrent_opens_and_transactions() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("s.jsonl");
        let writer = Journal::at_path(&path, |_| Ok(())).unwrap();
        let held =
            lock(open(&writer.parent, "s.jsonl.writer-mutex", OFlag::O_RDWR).unwrap()).unwrap();
        assert_eq!(writer.snapshot().unwrap_err(), "writer_busy");
        assert_eq!(
            Journal::at_path(&path, |_| Ok(())).err().unwrap(),
            "writer_busy"
        );
        drop(held);
        writer.transaction(|_| Ok(((), b"{}\n".to_vec()))).unwrap();
        assert_eq!(writer.snapshot().unwrap(), b"{}\n");
    }
    #[test]
    fn hardlinked_mutex_is_refused_without_touching_its_target() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("session.jsonl");
        let target = dir.path().join("other");
        std::fs::write(&target, "keep").unwrap();
        std::fs::hard_link(&target, dir.path().join("session.jsonl.writer-mutex")).unwrap();
        assert_eq!(
            Journal::at_path(&path, |_| Ok(())).err().unwrap(),
            "writer_lock_unavailable"
        );
        assert_eq!(std::fs::read_to_string(target).unwrap(), "keep");
    }
}

#[cfg(test)]
mod cut_and_capacity_tests {
    use super::*;

    #[test]
    fn a_last_line_cut_inside_a_character_is_moved_aside() {
        let line = "{\"text\":\"\u{4e2d}\"}".as_bytes();
        // One and two bytes into the three of the character.
        for cut in [10, 11] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join("s.jsonl");
            let torn = &line[..cut];
            assert!(std::str::from_utf8(torn).is_err());
            std::fs::write(&path, [b"{}\n", torn].concat()).unwrap();
            let journal = Journal::at_path(&path, |_| Ok(())).unwrap();
            assert_eq!(journal.snapshot().unwrap(), b"{}\n");
            let kept = std::fs::read_dir(dir.path())
                .unwrap()
                .map(|entry| entry.unwrap().path())
                .find(|path| path.to_string_lossy().contains(".incomplete-"))
                .unwrap();
            assert_eq!(std::fs::read(kept).unwrap(), torn);
        }
    }

    #[test]
    fn bytes_that_no_cut_leaves_are_refused_and_kept() {
        // A character cut in a finished line, and a byte no character has.
        for raw in [&b"{}\n\"\xe4\n"[..], &b"{}\n\"\xff"[..]] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join("s.jsonl");
            std::fs::write(&path, raw).unwrap();
            assert_eq!(
                Journal::at_path(&path, |_| Ok(())).err().unwrap(),
                "invalid_utf8"
            );
            assert_eq!(std::fs::read(&path).unwrap(), raw);
        }
    }

    /// A journal of `length` bytes that holds no record.
    fn blank(path: &Path, length: u64) -> Vec<u8> {
        let mut raw = vec![b' '; length as usize];
        raw[length as usize - 1] = b'\n';
        std::fs::write(path, &raw).unwrap();
        raw
    }

    #[test]
    fn a_journal_holds_64_mib_and_no_byte_more() {
        assert_eq!(MAX_BYTES, 67_108_864);
        for appended in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join("s.jsonl");
            let raw = blank(&path, MAX_BYTES - 3);
            let journal = Journal::at_path(&path, |_| Ok(())).unwrap();
            let append = |expected: &str, delta: &[u8]| {
                if appended {
                    journal.append_after(expected, delta, |_| Ok(())).map(drop)
                } else {
                    journal.transaction(|_| Ok(((), delta.to_vec())))
                }
            };
            let length = || std::fs::metadata(&path).unwrap().len();
            let hash = digest(&raw);
            assert_eq!(append(&hash, b"{} \n").unwrap_err(), "journal_capacity");
            assert_eq!(length(), MAX_BYTES - 3);
            append(&hash, b"{}\n").unwrap();
            assert_eq!(length(), MAX_BYTES);
            let full = digest(&[&raw[..], b"{}\n"].concat());
            assert_eq!(append(&full, b"\n").unwrap_err(), "journal_capacity");
            assert_eq!(length(), MAX_BYTES);
        }
    }

    #[test]
    fn a_larger_journal_is_not_read() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("s.jsonl");
        let raw = blank(&path, MAX_BYTES + 1);
        assert_eq!(parse(&raw).err().unwrap(), "journal_capacity");
        assert!(parse(&raw[1..]).is_ok());
        let parent = parent_of(&path).unwrap();
        assert_eq!(read(&parent, "s.jsonl").unwrap_err(), "journal_capacity");
        assert_eq!(
            Journal::at_path(&path, |_| Ok(())).err().unwrap(),
            "journal_capacity"
        );
    }
}
