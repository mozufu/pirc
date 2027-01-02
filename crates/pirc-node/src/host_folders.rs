//! The folders of this host, for choosing one instead of typing its path
//! (P90).
//!
//! - `GET /api/host-folders?path=&search=&hidden=1&after=`: the folders right
//!   below `path` (the home folder without it), a page at a time.
//! - `POST /api/host-folders` `{ parent, name }`: a new folder there.
//!
//! Only the home folder of the node's user and what lies in it is shown.
//! Files are never listed. Credential stores and pirc's own folders are never
//! named, hidden folders only with `hidden=1`. A link is listed when it leads
//! to a folder that could be listed itself. The Gateway that asks an older
//! node gets the router's answer for an unknown route.

use std::cmp::Ordering;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};

use serde_json::{Value, json};

use crate::app::{object, strict};
use crate::error::{ApiError, ApiResult};
use crate::router::{Request, Response};
use crate::services::Node;

/// The folders of one answer.
const PAGE: usize = 200;
/// The entries of a folder that are looked at, files too: a folder with more
/// says that it was cut.
const MAX_ENTRIES: usize = 100_000;
const MAX_PATH: usize = 4096;
/// A file name on the systems a node runs on.
const MAX_NAME_BYTES: usize = 255;
/// Where "Let pirc create it" puts projects, below the home folder.
const PROJECTS: [&str; 2] = ["pirc", "projects"];
/// The longest name made of a project's name, in bytes: room for a number.
const MAX_PROJECT_NAME_BYTES: usize = 120;
const MAX_NUMBER: usize = 1000;

/// The home folder of the node's user, resolved.
pub(crate) fn home(node: &Node) -> ApiResult<PathBuf> {
    node.env
        .get("HOME")
        .map(PathBuf::from)
        .or_else(std::env::home_dir)
        .unwrap_or_else(|| PathBuf::from("/"))
        .canonicalize()
        .map_err(|error| failure("resolving", &error))
}

/// The credential stores below `home` and the folders pirc keeps its own
/// state in, resolved.
pub(crate) fn private_paths(node: &Node, home: &Path) -> Vec<String> {
    let config = &node.config;
    let database_dir = config
        .database_path
        .parent()
        .map(Path::to_path_buf)
        .unwrap_or_default();
    let home = home.to_string_lossy();
    [
        &config.state_dir,
        &config.sessions_dir,
        &config.uploads_dir,
        &database_dir,
        &config.browser.profiles_dir,
        &config.workspace_memory_dir,
    ]
    .iter()
    .map(|dir| dir.to_string_lossy().into_owned())
    .chain(
        pirc_policy::SENSITIVE_HOME_PATHS
            .iter()
            .map(|item| pirc_policy::resolve_path(&home, item)),
    )
    .map(|item| pirc_policy::real_resolve(&item))
    .collect()
}

/// What may be shown: inside `home`, and not inside a private path.
#[derive(Clone)]
pub(crate) struct Scope {
    pub(crate) home: PathBuf,
    private: Vec<String>,
}

impl Scope {
    pub(crate) fn of(node: &Node) -> ApiResult<Self> {
        let home = home(node)?;
        let mut private = private_paths(node, &home);
        private.push(pirc_policy::real_resolve(
            &node.config.config_dir.to_string_lossy(),
        ));
        Ok(Self { home, private })
    }

    fn is_private(&self, real: &Path) -> bool {
        let real = real.to_string_lossy();
        self.private
            .iter()
            .any(|item| pirc_policy::is_inside(&real, item))
    }

    fn shows(&self, real: &Path) -> bool {
        real.starts_with(&self.home) && !self.is_private(real)
    }

    /// Whether a project can be there: below the home folder, and holding
    /// nothing private.
    fn takes_project(&self, real: &Path) -> bool {
        let text = real.to_string_lossy();
        real != self.home
            && self.shows(real)
            && !self
                .private
                .iter()
                .any(|item| pirc_policy::is_inside(item, &text))
    }

    /// A folder that a conversation may be given: one in the home folder,
    /// never that folder itself, nor one that holds something private.
    pub(crate) fn takes_grant(&self, path: &str) -> ApiResult<PathBuf> {
        let real = self.folder(path)?;
        if self.takes_project(&real) {
            return Ok(real);
        }
        Err(too_wide(
            "This folder holds more than can be given: choose one inside it",
        ))
    }

    /// The folder in which Work without a project gets its folders, resolved.
    /// Unlike a project, it may lie outside the home folder, on another disk.
    pub(crate) fn takes_work(&self, path: &Path) -> ApiResult<PathBuf> {
        let real = path.canonicalize().map_err(|_| missing())?;
        let text = real.to_string_lossy();
        if !real.is_dir() || self.is_private(&real) {
            return Err(missing());
        }
        if self.home.starts_with(&real)
            || self
                .private
                .iter()
                .any(|item| pirc_policy::is_inside(item, &text))
        {
            return Err(too_wide(
                "This folder holds more than work: choose one inside it",
            ));
        }
        Ok(real)
    }

    /// An absolute path, where `~` is the home folder.
    pub(crate) fn expand(&self, path: &str) -> ApiResult<PathBuf> {
        let expanded = PathBuf::from(pirc_policy::expand_home_path(
            path,
            &self.home.to_string_lossy(),
        ));
        if expanded.is_absolute() {
            Ok(expanded)
        } else {
            Err(ApiError::invalid_input())
        }
    }

    /// How a path is shown: with `~` for the home folder.
    pub(crate) fn display(&self, path: &Path) -> String {
        match path.strip_prefix(&self.home) {
            Ok(rest) if rest.as_os_str().is_empty() => "~".to_owned(),
            Ok(rest) => format!("~/{}", rest.display()),
            Err(_) => path.display().to_string(),
        }
    }

    /// The folder a request names, resolved: `~`, `~/rest` or an absolute
    /// path. A private one is answered like one that is not there.
    fn folder(&self, path: &str) -> ApiResult<PathBuf> {
        let expanded = self.expand(path)?;
        let real = expanded
            .canonicalize()
            .map_err(|error| match error.kind() {
                ErrorKind::PermissionDenied if !self.is_private(&expanded) => unreadable(),
                _ => missing(),
            })?;
        if !real.starts_with(&self.home) {
            return Err(ApiError::new(
                403,
                "folder_outside_home",
                "Only folders in the home folder of the node's user can be chosen",
            ));
        }
        if self.is_private(&real) || !real.is_dir() {
            return Err(missing());
        }
        Ok(real)
    }
}

fn missing() -> ApiError {
    ApiError::new(404, "folder_not_found", "The folder does not exist")
}

fn too_wide(message: &str) -> ApiError {
    ApiError::new(403, "folder_too_wide", message)
}

fn unreadable() -> ApiError {
    ApiError::new(
        403,
        "folder_unreadable",
        "The node is not allowed to open this folder",
    )
}

/// A file-system failure: its code is logged, never the path.
fn failure(what: &str, error: &std::io::Error) -> ApiError {
    match error.kind() {
        ErrorKind::NotFound => return missing(),
        ErrorKind::PermissionDenied | ErrorKind::ReadOnlyFilesystem => return unreadable(),
        _ => {}
    }
    crate::log::error_event("file_operation_failed", format!("{what} a folder failed"))
        .code(crate::log::io_code(error))
        .emit();
    ApiError::internal()
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> ApiResult<T> + Send + 'static,
) -> ApiResult<T> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|_| ApiError::internal())?
}

/// Alphabetical without regard to case; the exact name decides a tie.
fn order(a: &str, b: &str) -> Ordering {
    a.to_lowercase()
        .cmp(&b.to_lowercase())
        .then_with(|| a.cmp(b))
}

fn is_hidden(name: &str, _entry: &std::fs::DirEntry) -> bool {
    if name.starts_with('.') {
        return true;
    }
    // What the Finder does not show either, such as ~/Library.
    #[cfg(target_os = "macos")]
    if let Ok(meta) = _entry.metadata() {
        use std::os::macos::fs::MetadataExt as _;
        const UF_HIDDEN: u32 = 0x8000;
        return meta.st_flags() & UF_HIDDEN != 0;
    }
    false
}

struct Listing {
    names: Vec<String>,
    /// The name the next page starts after.
    next: Option<String>,
    cut: bool,
}

fn list(
    scope: &Scope,
    folder: &Path,
    search: &str,
    hidden: bool,
    after: Option<&str>,
) -> ApiResult<Listing> {
    let entries = std::fs::read_dir(folder).map_err(|error| failure("listing", &error))?;
    let search = search.to_lowercase();
    let mut cut = false;
    let mut names = Vec::new();
    for (index, entry) in entries.enumerate() {
        if index == MAX_ENTRIES {
            cut = true;
            break;
        }
        let Ok(entry) = entry else { continue };
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if !kind.is_dir() && !kind.is_symlink() {
            continue;
        }
        // A name that is not text cannot be sent back to ask for it.
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        if name.chars().any(char::is_control)
            || !name.to_lowercase().contains(&search)
            || after.is_some_and(|after| order(&name, after) != Ordering::Greater)
            || (!hidden && is_hidden(&name, &entry))
        {
            continue;
        }
        names.push((name, kind.is_symlink()));
    }
    names.sort_by(|a, b| order(&a.0, &b.0));
    let mut page = Vec::new();
    for (name, link) in names {
        let path = folder.join(&name);
        let shown = if link {
            path.canonicalize()
                .is_ok_and(|real| real.is_dir() && scope.shows(&real))
        } else {
            scope.shows(&path)
        };
        if !shown {
            continue;
        }
        if page.len() == PAGE {
            return Ok(Listing {
                next: page.last().cloned(),
                names: page,
                cut,
            });
        }
        page.push(name);
    }
    Ok(Listing {
        names: page,
        next: None,
        cut,
    })
}

/// What a client needs to show where it is. `path` names the folder in the
/// next request; `display` has `~` for the home folder.
fn place(scope: &Scope, folder: &Path) -> Value {
    let mut place = json!({
        "path": folder,
        "display": scope.display(folder),
        "takesProject": scope.takes_project(folder),
    });
    if folder != scope.home
        && let Some(parent) = folder.parent()
    {
        place["parent"] = json!(parent);
    }
    place
}

/// `GET /api/host-folders`.
pub async fn get(node: Node, request: Request) -> ApiResult<Response> {
    let text = |name: &str, max: usize| -> ApiResult<Option<String>> {
        match request.single_query(name)? {
            Some(value) if value.len() > max || value.contains('\0') => {
                Err(ApiError::invalid_input())
            }
            value => Ok(value.map(str::to_owned)),
        }
    };
    let path = text("path", MAX_PATH)?.unwrap_or_else(|| "~".to_owned());
    let search = text("search", MAX_NAME_BYTES)?.unwrap_or_default();
    let after = text("after", MAX_NAME_BYTES)?;
    let hidden = match request.single_query("hidden")? {
        None => false,
        Some("1") => true,
        Some(_) => return Err(ApiError::invalid_input()),
    };
    blocking(move || {
        let scope = Scope::of(&node)?;
        let folder = scope.folder(&path)?;
        let listing = list(&scope, &folder, &search, hidden, after.as_deref())?;
        let mut body = place(&scope, &folder);
        body["folders"] = listing
            .names
            .into_iter()
            .map(|name| json!({ "name": name }))
            .collect();
        if let Some(next) = listing.next {
            body["next"] = json!(next);
        }
        if listing.cut {
            body["cut"] = json!(true);
        }
        Ok(Response::json(body))
    })
    .await
}

fn valid_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= MAX_NAME_BYTES
        && name != "."
        && name != ".."
        && !name.contains('/')
        && !name.chars().any(char::is_control)
}

/// `POST /api/host-folders`: the new folder, as `GET` shows it.
pub async fn create(node: Node, request: Request) -> ApiResult<Response> {
    let body = object(request.json())?;
    strict(body, &["parent", "name"])?;
    let text = |key: &str| {
        body.get(key)
            .and_then(Value::as_str)
            .map(str::to_owned)
            .ok_or_else(ApiError::invalid_input)
    };
    let parent = text("parent")?;
    let name = crate::chat::js_trim(&text("name")?).to_owned();
    if parent.len() > MAX_PATH || parent.contains('\0') {
        return Err(ApiError::invalid_input());
    }
    if !valid_name(&name) {
        return Err(ApiError::new(
            400,
            "folder_name_invalid",
            "A folder name is 1 to 255 bytes, without a slash",
        ));
    }
    blocking(move || {
        let scope = Scope::of(&node)?;
        let folder = scope.folder(&parent)?.join(&name);
        if scope.is_private(&folder) {
            return Err(ApiError::forbidden(
                "This name is kept for credentials or for pirc itself",
            ));
        }
        std::fs::create_dir(&folder).map_err(|error| match error.kind() {
            ErrorKind::AlreadyExists => ApiError::new(
                409,
                "folder_exists",
                "There is already a file or folder with this name",
            ),
            _ => failure("creating", &error),
        })?;
        let mut body = place(&scope, &folder);
        body["folders"] = json!([]);
        Ok(Response::status(201, body))
    })
    .await
}

/// The folder name for a project called `name`: no separator, nothing hidden,
/// no space (many build tools stop at one). Letters of every script stay.
fn project_folder_name(name: &str) -> String {
    let mut out = String::new();
    for c in name.chars() {
        let replaced = c.is_whitespace()
            || c.is_control()
            || matches!(
                c,
                '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' | '-' | '\'' | '`' | '$'
            );
        let c = if replaced { '-' } else { c };
        if c == '-' && out.ends_with('-') {
            continue;
        }
        if out.len() + c.len_utf8() > MAX_PROJECT_NAME_BYTES {
            break;
        }
        out.push(c);
    }
    let out = out.trim_matches(['-', '.']);
    if out.is_empty() {
        "project".to_owned()
    } else {
        out.to_owned()
    }
}

/// A new, empty folder for the project called `name`, in `~/pirc/projects`.
/// A name that is taken there, or that `known` says a project had, gets a
/// number.
pub(crate) fn create_for_project(
    node: &Node,
    name: &str,
    known: impl Fn(&str) -> ApiResult<bool>,
) -> ApiResult<PathBuf> {
    let scope = Scope::of(node)?;
    let mut parent = scope.home.clone();
    for part in PROJECTS {
        let next = parent.join(part);
        match std::fs::create_dir(&next) {
            Err(error) if error.kind() != ErrorKind::AlreadyExists => {
                return Err(failure("creating", &error));
            }
            _ => {}
        }
        // It may be a link of the user's: followed only to where a project
        // can be.
        parent = scope.folder(&next.to_string_lossy())?;
    }
    let name = project_folder_name(name);
    for number in 1..=MAX_NUMBER {
        let folder = parent.join(if number == 1 {
            name.clone()
        } else {
            format!("{name}-{number}")
        });
        if known(&folder.to_string_lossy())? {
            continue;
        }
        match std::fs::create_dir(&folder) {
            Ok(()) => return Ok(folder),
            Err(error) if error.kind() == ErrorKind::AlreadyExists => {}
            Err(error) => return Err(failure("creating", &error)),
        }
    }
    Err(ApiError::new(
        409,
        "folder_exists",
        "There are too many folders with this name",
    ))
}

#[cfg(test)]
mod tests;
