//! Writing a bundle directory.

use std::collections::{BTreeMap, BTreeSet};
use std::ffi::{CString, OsStr};
use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::Duration;

use rusqlite::backup::{Backup, StepResult};
use rusqlite::{Connection, OpenFlags};
use rustix::fs::{Dir, Mode, OFlags};
use sha2::{Digest, Sha256};

use crate::{
    Error, FORMAT, Kind, MANIFEST, Manifest, PARTIAL_MANIFEST, Part, Result, Role,
    check_export_part, check_part_path, check_product_version, check_schema_name, io,
};

/// The deepest a tree is walked: one open directory per level.
const MAX_TREE_DEPTH: usize = 64;

/// How long a database copy waits for a writer that holds the lock.
const BUSY_TIMEOUT: Duration = if cfg!(test) {
    Duration::from_millis(200)
} else {
    Duration::from_secs(5)
};

/// Writes a bundle directory: create it, add parts, then [`finish`] writes
/// `bundle.json`. A directory without `bundle.json` is not a bundle, so one
/// left by a failed write is never read as one. Directories are created
/// `0700` and files `0600`. Once an add fails, its file is removed and
/// [`finish`] refuses: the caller removes the directory.
///
/// Sources are read without following links: a part's source is a regular
/// file with one link, and a tree is walked through the directories it
/// opened, so a link, or a hard link to a file elsewhere, never carries
/// another file into the bundle.
///
/// An add refused before it writes anything (a bad path, a secret in an
/// export, a source that is not a regular file) leaves the writer usable.
///
/// [`finish`]: BundleWriter::finish
pub struct BundleWriter {
    root: PathBuf,
    kind: Kind,
    role: Role,
    product_version: String,
    schemas: BTreeMap<String, i64>,
    parts: Vec<Part>,
    paths: BTreeSet<String>,
    directories: BTreeSet<PathBuf>,
    failed: bool,
}

impl BundleWriter {
    /// Start a bundle at `root`, which must not exist yet.
    pub fn create(root: &Path, kind: Kind, role: Role, product_version: &str) -> Result<Self> {
        check_product_version(product_version)?;
        std::fs::DirBuilder::new()
            .mode(0o700)
            .create(root)
            .map_err(io(root))?;
        Ok(Self {
            root: root.to_owned(),
            kind,
            role,
            product_version: product_version.to_owned(),
            schemas: BTreeMap::new(),
            parts: Vec::new(),
            paths: BTreeSet::new(),
            directories: BTreeSet::new(),
            failed: false,
        })
    }

    /// The bundle's directory.
    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Check a new part's path and flag, and create its directories.
    fn check_new(&mut self, path: &str, secret: bool) -> Result<PathBuf> {
        check_part_path(path)?;
        if self.kind == Kind::Export {
            check_export_part(path, secret)?;
        }
        if self.paths.contains(path) {
            return Err(Error::Invalid(format!("{path} is added twice")));
        }
        let mut directory = self.root.clone();
        let mut names = path.split('/').peekable();
        while let Some(name) = names.next() {
            if names.peek().is_none() {
                break;
            }
            directory.push(name);
            if !self.directories.contains(&directory) {
                std::fs::DirBuilder::new()
                    .mode(0o700)
                    .create(&directory)
                    .map_err(io(&directory))?;
                self.directories.insert(directory.clone());
            }
        }
        Ok(self.root.join(path))
    }

    /// Run one add; on failure remove its file and refuse to finish.
    fn adding(&mut self, target: &Path, add: impl FnOnce(&mut Self) -> Result<()>) -> Result<()> {
        let result = add(self);
        if result.is_err() {
            self.failed = true;
            let _ = std::fs::remove_file(target);
        }
        result
    }

    fn push(&mut self, path: &str, sha256: String, size: u64, secret: bool) {
        self.paths.insert(path.to_owned());
        self.parts.push(Part {
            path: path.to_owned(),
            sha256,
            size,
            secret,
        });
    }

    /// Copy the SQLite database at `source` through SQLite's backup API, so a
    /// process may keep it open (WAL) while the copy is made, and record its
    /// `user_version` as schema `schema` (`gateway` or `node`).
    pub fn add_database(
        &mut self,
        path: &str,
        source: &Path,
        schema: &str,
        secret: bool,
    ) -> Result<()> {
        check_schema_name(schema)?;
        if self.schemas.contains_key(schema) {
            return Err(Error::Invalid(format!("schema {schema} is added twice")));
        }
        let target = self.check_new(path, secret)?;
        self.adding(&target.clone(), |writer| {
            let (version, sha256, size) = copy_database(source, &target)?;
            writer.schemas.insert(schema.to_owned(), version);
            writer.push(path, sha256, size, secret);
            Ok(())
        })
    }

    /// Copy the regular file at `source`. A link, a file with more than one
    /// link, or anything else that is not a regular file is refused.
    pub fn add_file(&mut self, path: &str, source: &Path, secret: bool) -> Result<()> {
        let file = open_no_follow(source)?;
        self.add_open_file(path, file, source, secret)
    }

    /// Copy the file `relative` (names separated by `/`) under the directory
    /// `root` as the part `path`, opening every directory on the way and the
    /// file itself without following a link; `root` is followed (it is the
    /// configured directory). Returns false, adding nothing, if a name on the
    /// way is missing.
    pub(crate) fn add_file_beneath(
        &mut self,
        path: &str,
        root: &Path,
        relative: &str,
        secret: bool,
    ) -> Result<bool> {
        let shown = root.join(relative);
        let missing = |error: rustix::io::Errno| error == rustix::io::Errno::NOENT;
        let mut directory = match rustix::fs::open(
            root,
            OFlags::RDONLY | OFlags::DIRECTORY | OFlags::CLOEXEC,
            Mode::empty(),
        ) {
            Ok(directory) => directory,
            Err(error) if missing(error) => return Ok(false),
            Err(error) => return Err(io(root)(error.into())),
        };
        let mut names = relative.split('/').peekable();
        while let Some(name) = names.next() {
            let last = names.peek().is_none();
            let flags = if last {
                OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC
            } else {
                OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC
            };
            let opened = match rustix::fs::openat(&directory, name, flags, Mode::empty()) {
                Ok(opened) => opened,
                Err(error) if missing(error) => return Ok(false),
                // A link where a directory is expected reads as "not a
                // directory" on some systems.
                Err(rustix::io::Errno::NOTDIR) if !last => {
                    return Err(Error::Invalid(format!(
                        "{} is not a directory on the way to {} (a link is not followed)",
                        name,
                        shown.display()
                    )));
                }
                Err(error) => return Err(refused(&shown, error.into())),
            };
            if last {
                self.add_open_file(path, File::from(opened), &shown, secret)?;
                return Ok(true);
            }
            directory = opened;
        }
        Ok(false)
    }

    fn add_open_file(&mut self, path: &str, file: File, shown: &Path, secret: bool) -> Result<()> {
        check_single_link_file(&file, shown)?;
        let target = self.check_new(path, secret)?;
        self.adding(&target.clone(), |writer| {
            let mut output = OpenOptions::new()
                .write(true)
                .create_new(true)
                .mode(0o600)
                .open(&target)
                .map_err(io(&target))?;
            let mut input = HashingReader::new(file);
            std::io::copy(&mut input, &mut output).map_err(|error| io(shown)(error))?;
            output.sync_all().map_err(io(&target))?;
            let (sha256, size) = input.finish();
            writer.push(path, sha256, size, secret);
            Ok(())
        })
    }

    /// Copy every regular file under the directory `source` as parts under
    /// `prefix`, in name order. Inside it, a link, a file with more than one link,
    /// anything else that is not a regular file or a directory, and a name
    /// that is not UTF-8 are refused. A missing directory adds nothing.
    ///
    /// Any failure in the tree makes [`finish`] refuse, as the parts already
    /// added are only some of the tree.
    ///
    /// [`finish`]: BundleWriter::finish
    pub fn add_tree(&mut self, prefix: &str, source: &Path, secret: bool) -> Result<()> {
        self.add_tree_following(prefix, source, secret, true)
    }

    /// [`add_tree`](BundleWriter::add_tree), but a link at the root is
    /// refused too: for a snapshot, whose directories the service owns
    /// while the writer may run as another user.
    pub(crate) fn add_tree_following(
        &mut self,
        prefix: &str,
        source: &Path,
        secret: bool,
        follow_root: bool,
    ) -> Result<()> {
        let result = self.add_tree_root(prefix, source, secret, follow_root);
        if result.is_err() {
            self.failed = true;
        }
        result
    }

    fn add_tree_root(
        &mut self,
        prefix: &str,
        source: &Path,
        secret: bool,
        follow_root: bool,
    ) -> Result<()> {
        check_part_path(prefix)?;
        // The root is the configured directory and may be a link to another
        // disk, unless `follow_root` is false; inside it, nothing is
        // followed.
        let flags = if follow_root {
            OFlags::DIRECTORY | OFlags::NONBLOCK
        } else {
            OFlags::DIRECTORY | OFlags::NONBLOCK | OFlags::NOFOLLOW
        };
        let directory = match OpenOptions::new()
            .read(true)
            .custom_flags(flag(flags))
            .open(source)
        {
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(error) => return Err(refused(source, error)),
            Ok(directory) => directory,
        };
        self.add_directory(prefix, &directory, source, secret, 0)
    }

    fn add_directory(
        &mut self,
        prefix: &str,
        directory: &File,
        shown: &Path,
        secret: bool,
        depth: usize,
    ) -> Result<()> {
        if depth >= MAX_TREE_DEPTH {
            return Err(Error::Invalid(format!(
                "{} is more than {MAX_TREE_DEPTH} directories deep",
                shown.display()
            )));
        }
        let errno = |error: rustix::io::Errno| io(shown)(error.into());
        let mut names: Vec<CString> = Vec::new();
        for entry in Dir::read_from(directory).map_err(errno)? {
            let entry = entry.map_err(errno)?;
            let name = entry.file_name();
            if name.to_bytes() != b"." && name.to_bytes() != b".." {
                names.push(name.to_owned());
            }
        }
        names.sort();
        for name in names {
            let child = shown.join(OsStr::from_bytes(name.to_bytes()));
            let Ok(text) = name.to_str() else {
                return Err(Error::Invalid(format!(
                    "{} has a name that is not UTF-8",
                    child.display()
                )));
            };
            let path = format!("{prefix}/{text}");
            check_part_path(&path)?;
            let file = rustix::fs::openat(
                directory,
                name.as_c_str(),
                OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
                Mode::empty(),
            )
            .map(File::from)
            .map_err(|error| refused(&child, error.into()))?;
            if file.metadata().map_err(io(&child))?.is_dir() {
                self.add_directory(&path, &file, &child, secret, depth + 1)?;
            } else {
                self.add_open_file(&path, file, &child, secret)?;
            }
        }
        Ok(())
    }

    /// Write `bundle.json` and return the manifest. Until this succeeds the
    /// directory is not a bundle.
    pub fn finish(self) -> Result<Manifest> {
        if self.failed {
            return Err(Error::Invalid(
                "a part could not be added; the bundle is incomplete".into(),
            ));
        }
        let manifest = Manifest {
            format: FORMAT,
            kind: self.kind,
            role: self.role,
            product_version: self.product_version,
            schemas: self.schemas,
            created_at: crate::time::now(),
            parts: self.parts,
        };
        manifest.check()?;
        let text = serde_json::to_vec_pretty(&manifest)
            .map_err(|error| Error::Invalid(error.to_string()))?;
        let temporary = self.root.join(PARTIAL_MANIFEST);
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&temporary)
            .map_err(io(&temporary))?;
        file.write_all(&text)
            .and_then(|()| file.sync_all())
            .map_err(io(&temporary))?;
        let target = self.root.join(MANIFEST);
        std::fs::rename(&temporary, &target).map_err(io(&target))?;
        // Every directory's entries, deepest first, then the root's own.
        for directory in self.directories.iter().rev() {
            sync_directory(directory)?;
        }
        sync_directory(&self.root)?;
        if let Some(parent) = self
            .root
            .parent()
            .filter(|parent| !parent.as_os_str().is_empty())
        {
            sync_directory(parent)?;
        }
        Ok(manifest)
    }
}

/// Copy the database at `source` to the new file `target`; return its
/// `user_version`, SHA-256 and size.
/// The database file at `source` (device and inode): a regular file, not a
/// link.
fn database_file(source: &Path) -> Result<(u64, u64)> {
    let metadata = std::fs::symlink_metadata(source).map_err(io(source))?;
    if !metadata.file_type().is_file() {
        return Err(Error::Invalid(format!(
            "{} is not a regular file (a link is not followed)",
            source.display()
        )));
    }
    Ok((metadata.dev(), metadata.ino()))
}

fn copy_database(source: &Path, target: &Path) -> Result<(i64, String, u64)> {
    let sqlite = |error| Error::Sqlite {
        path: source.display().to_string(),
        error,
    };
    // Never through a link: the database's directory belongs to the
    // service, and the writer may run as another user. SQLite resolves the
    // name itself, so it is given the path with its directory resolved and
    // told to refuse a link anywhere on it; the file is also checked before
    // the copy and again after it.
    let before = database_file(source)?;
    let directory = match source.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent,
        _ => Path::new("."),
    };
    let resolved = directory
        .canonicalize()
        .map_err(io(directory))?
        .join(source.file_name().unwrap_or_default());
    let from = Connection::open_with_flags(
        &resolved,
        OpenFlags::SQLITE_OPEN_READ_ONLY
            | OpenFlags::SQLITE_OPEN_NO_MUTEX
            | OpenFlags::SQLITE_OPEN_NOFOLLOW,
    )
    .map_err(sqlite)?;
    from.busy_timeout(BUSY_TIMEOUT).map_err(sqlite)?;
    // An owner-only file before SQLite writes a page into it.
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(target)
        .map_err(io(target))?;
    let copy_error = |error| Error::Sqlite {
        path: target.display().to_string(),
        error,
    };
    let mut to = Connection::open(target).map_err(copy_error)?;
    {
        let backup = Backup::new(&from, &mut to).map_err(copy_error)?;
        // All pages in one step: one read transaction, one consistent copy.
        // Busy or locked after the busy timeout copied nothing: an error,
        // never an empty copy.
        match backup.step(-1).map_err(copy_error)? {
            StepResult::Done => {}
            other => {
                return Err(Error::Sqlite {
                    path: source.display().to_string(),
                    error: rusqlite::Error::SqliteFailure(
                        rusqlite::ffi::Error::new(rusqlite::ffi::SQLITE_BUSY),
                        Some(format!(
                            "the database stayed busy ({other:?}); nothing was copied"
                        )),
                    ),
                });
            }
        }
    }
    drop(from);
    if database_file(source)? != before {
        return Err(Error::Invalid(format!(
            "{} was replaced while it was copied",
            source.display()
        )));
    }
    // The copy is a single file: no WAL beside it.
    to.pragma_update(None, "journal_mode", "DELETE")
        .map_err(copy_error)?;
    let check: String = to
        .query_row("PRAGMA quick_check", [], |row| row.get(0))
        .map_err(copy_error)?;
    if check != "ok" {
        return Err(Error::Corrupt {
            path: source.display().to_string(),
            reason: format!("the copy fails SQLite's check: {check}"),
        });
    }
    let version: i64 = to
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .map_err(copy_error)?;
    to.close().map_err(|(_, error)| copy_error(error))?;
    let file = open_no_follow(target)?;
    file.sync_all().map_err(io(target))?;
    let (sha256, size) = hash(file).map_err(io(target))?;
    Ok((version, sha256, size))
}

fn flag(flags: OFlags) -> i32 {
    // Open flags fit in an i32 on every Unix.
    flags.bits() as i32
}

/// No link at the last name, no wait on a FIFO.
fn no_follow_flags() -> i32 {
    flag(OFlags::NOFOLLOW | OFlags::NONBLOCK)
}

/// Open the file at `path` for reading, refusing a link at its last name.
pub(crate) fn open_no_follow(path: &Path) -> Result<File> {
    OpenOptions::new()
        .read(true)
        .custom_flags(no_follow_flags())
        .open(path)
        .map_err(|error| refused(path, error))
}

/// A link met where none is followed reads as a refusal, not an I/O error.
fn refused(path: &Path, error: std::io::Error) -> Error {
    if error.raw_os_error() == Some(rustix::io::Errno::LOOP.raw_os_error()) {
        Error::Invalid(format!("{} is a link", path.display()))
    } else {
        io(path)(error)
    }
}

fn check_single_link_file(file: &File, shown: &Path) -> Result<()> {
    let metadata = file.metadata().map_err(io(shown))?;
    if !metadata.file_type().is_file() || metadata.nlink() != 1 {
        return Err(Error::Invalid(format!(
            "{} is not a regular file with one link",
            shown.display()
        )));
    }
    Ok(())
}

fn sync_directory(path: &Path) -> Result<()> {
    File::open(path)
        .and_then(|directory| directory.sync_all())
        .map_err(io(path))
}

/// The SHA-256 and size of everything `reader` yields.
pub(crate) fn hash(reader: impl Read) -> std::io::Result<(String, u64)> {
    let mut reader = HashingReader::new(reader);
    std::io::copy(&mut reader, &mut std::io::sink())?;
    Ok(reader.finish())
}

/// Passes bytes through, hashing and counting them.
pub(crate) struct HashingReader<R> {
    inner: R,
    hasher: Sha256,
    size: u64,
}

impl<R: Read> HashingReader<R> {
    pub(crate) fn new(inner: R) -> Self {
        Self {
            inner,
            hasher: Sha256::new(),
            size: 0,
        }
    }

    /// The lowercase hex SHA-256 and the number of bytes read.
    pub(crate) fn finish(self) -> (String, u64) {
        (hex(&self.hasher.finalize()), self.size)
    }
}

impl<R: Read> Read for HashingReader<R> {
    fn read(&mut self, buffer: &mut [u8]) -> std::io::Result<usize> {
        let read = self.inner.read(buffer)?;
        self.hasher.update(&buffer[..read]);
        self.size += read as u64;
        Ok(read)
    }
}

pub(crate) fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
