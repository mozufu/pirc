//! The state bundle (plans/updates.md step 4): one format for the
//! pre-update snapshot (M10) and for export (M13). Import is later (P32).
//!
//! A bundle is a directory, or a `.pirc-bundle` archive of that directory (tar
//! compressed with zstd), with `bundle.json` at its root. The manifest names
//! the format version, the product version, the schema of each database, the
//! creation time, the kind (`snapshot` or `export`), the host role and one
//! entry per part: its path, SHA-256, size, and whether it holds secrets.
//! Databases are SQLite backup copies; other state is copied as files.
//!
//! - [`BundleWriter`] writes a bundle directory with owner-only permissions.
//! - [`Bundle::open`] reads one and refuses it unless its format is known and
//!   every part, and nothing else, is there with its size and hash.
//! - [`pack`] and [`unpack`] turn a bundle directory into an archive and back.
//! - [`GatewayState`] and [`NodeState`] write a host's snapshot and restore
//!   it.
//!
//! A `snapshot` may hold secrets and never leaves the host. An `export` never
//! holds a part marked secret, nor a part named like one of the Gateway
//! snapshot's credential parts: the writer and the reader both refuse one.
//!
//! The writer reads its sources without following links, and takes only
//! regular files with one link, so a file an agent links into its session
//! directory cannot carry another file into a bundle. An archive may come
//! from elsewhere: [`unpack`] reads only regular entries, within [`Limits`].

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

use serde::{Deserialize, Serialize};

mod archive;
mod read;
mod restore;
mod state;
mod time;
mod write;

pub use archive::{Limits, pack, unpack};
pub use read::Bundle;
pub use restore::{Owner, share};
pub use state::{GatewayState, NodeState};
pub use write::BundleWriter;

/// The `format` this build writes and the only one it reads.
pub const FORMAT: u64 = 1;
/// The manifest's file name at the bundle's root.
pub const MANIFEST: &str = "bundle.json";
/// The usual extension of a bundle archive.
pub const ARCHIVE_EXTENSION: &str = "pirc-bundle";

/// The manifest's name while the writer writes it; no part may have it.
const PARTIAL_MANIFEST: &str = ".bundle.json.partial";
/// The largest manifest a reader accepts.
const MAX_MANIFEST_BYTES: u64 = 16 * 1024 * 1024;
/// The most parts a reader accepts.
const MAX_PARTS: usize = 1_000_000;
const MAX_PATH_BYTES: usize = 4096;
const MAX_NAME_BYTES: usize = 255;

/// What a bundle is for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    /// The state before an update, to restore if it fails. May hold secrets.
    Snapshot,
    /// The owner's data to take elsewhere (M13). Never holds secrets.
    Export,
}

/// The host whose state a bundle holds.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    Gateway,
    /// The chat node (`pirc-node chat`).
    Chat,
    Node,
}

/// One file of a bundle.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Part {
    /// Relative to the bundle's root, `/` between names.
    pub path: String,
    /// Lowercase hex SHA-256 of the file.
    pub sha256: String,
    pub size: u64,
    /// Whether it holds secrets (credentials, keys, tokens).
    pub secret: bool,
}

/// `bundle.json`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Manifest {
    pub format: u64,
    pub kind: Kind,
    pub role: Role,
    /// The pirc version that wrote the bundle.
    pub product_version: String,
    /// The `user_version` of each database, by schema name (`gateway`, `node`).
    pub schemas: BTreeMap<String, i64>,
    /// When the bundle was written, RFC 3339 in UTC.
    pub created_at: String,
    pub parts: Vec<Part>,
}

/// Why a bundle cannot be written or read.
#[derive(Debug)]
pub enum Error {
    /// The manifest's `format` is one this build does not know.
    UnknownFormat { format: u64 },
    /// A part is missing, has another size or hash, or a file is not listed.
    Corrupt { path: String, reason: String },
    /// The manifest or the archive breaks the format's rules.
    Invalid(String),
    /// A file could not be read or written.
    Io { path: String, error: std::io::Error },
    /// A database could not be copied.
    Sqlite {
        path: String,
        error: rusqlite::Error,
    },
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::UnknownFormat { format } => write!(
                f,
                "the bundle has format {format}; this pirc reads format {FORMAT} only"
            ),
            Self::Corrupt { path, reason } => write!(f, "{path}: {reason}"),
            Self::Invalid(reason) => write!(f, "invalid bundle: {reason}"),
            Self::Io { path, error } => write!(f, "{path}: {error}"),
            Self::Sqlite { path, error } => write!(f, "{path}: {error}"),
        }
    }
}

impl std::error::Error for Error {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Io { error, .. } => Some(error),
            Self::Sqlite { error, .. } => Some(error),
            _ => None,
        }
    }
}

pub type Result<T> = std::result::Result<T, Error>;

fn io(path: &std::path::Path) -> impl FnOnce(std::io::Error) -> Error + '_ {
    move |error| Error::Io {
        path: path.display().to_string(),
        error,
    }
}

fn invalid<T>(reason: impl Into<String>) -> Result<T> {
    Err(Error::Invalid(reason.into()))
}

/// Whether `path` may name a part: relative, `/` between names, no empty,
/// `.` or `..` name, no `\` or control character, and not the manifest.
pub fn check_part_path(path: &str) -> Result<()> {
    if path.is_empty() || path.len() > MAX_PATH_BYTES {
        return invalid(format!("part path {path:?} is empty or too long"));
    }
    if path == MANIFEST || path == PARTIAL_MANIFEST {
        return invalid(format!("a part may not be named {path}"));
    }
    if path.contains(|c: char| c == '\\' || c.is_control()) {
        return invalid(format!(
            "part path {path:?} has a backslash or a control character"
        ));
    }
    for name in path.split('/') {
        if name.is_empty() || name == "." || name == ".." || name.len() > MAX_NAME_BYTES {
            return invalid(format!(
                "part path {path:?} is not a relative path of plain names"
            ));
        }
    }
    Ok(())
}

fn check_product_version(version: &str) -> Result<()> {
    if version.is_empty()
        || version.len() > 64
        || !version.bytes().all(|byte| byte.is_ascii_graphic())
    {
        return invalid("productVersion is empty, too long or not printable ASCII");
    }
    Ok(())
}

/// The databases a bundle may hold: `gateway` and `node`.
fn check_schema_name(name: &str) -> Result<()> {
    if name != "gateway" && name != "node" {
        return invalid(format!("unknown schema {name:?}"));
    }
    Ok(())
}

/// An export holds no part marked secret, and no part named like one of the
/// Gateway snapshot's credential parts, whatever its flag says. Names are
/// compared case-folded, as a case-insensitive file system (macOS) would
/// match them: `VAPID.json` or `ſ` for `s` name the same file there.
fn check_export_part(path: &str, secret: bool) -> Result<()> {
    let fold = |name: &str| name.to_uppercase().to_lowercase();
    let folded = fold(path);
    let credential = std::iter::once(GatewayState::DATABASE)
        .chain(GatewayState::FILES)
        .any(|name| fold(name) == folded);
    if secret || credential {
        return invalid(format!("{path}: an export holds no secret part"));
    }
    Ok(())
}

impl Manifest {
    /// Whether the manifest follows the format's rules. The format version is
    /// checked first, so an unknown format is refused as such.
    pub fn check(&self) -> Result<()> {
        if self.format != FORMAT {
            return Err(Error::UnknownFormat {
                format: self.format,
            });
        }
        check_product_version(&self.product_version)?;
        if !time::is_rfc3339_utc(&self.created_at) {
            return invalid("createdAt is not an RFC 3339 time in UTC");
        }
        for name in self.schemas.keys() {
            check_schema_name(name)?;
        }
        if self.parts.len() > MAX_PARTS {
            return invalid("too many parts");
        }
        let mut files = BTreeSet::new();
        let mut directories = BTreeSet::new();
        for part in &self.parts {
            check_part_path(&part.path)?;
            if part.sha256.len() != 64
                || !part
                    .sha256
                    .bytes()
                    .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
            {
                return invalid(format!("{}: sha256 is not lowercase hex", part.path));
            }
            if self.kind == Kind::Export {
                check_export_part(&part.path, part.secret)?;
            }
            if !files.insert(part.path.as_str()) {
                return invalid(format!("{} is listed twice", part.path));
            }
            let mut end = 0;
            while let Some(slash) = part.path[end..].find('/') {
                end += slash;
                directories.insert(&part.path[..end]);
                end += 1;
            }
        }
        if let Some(both) = files.intersection(&directories).next() {
            return invalid(format!("{both} is both a file and a directory"));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
