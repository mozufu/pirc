//! The owners' command domains on this node: the hosts each user lets the
//! shell commands of their pots and the pots' work reach, besides what the
//! node's configuration allows ([`pirc_policy::command_domains`]).
//!
//! The Gateway keeps the list and tells the node with
//! `PUT /api/pot-command-domains`, the whole list each time: when the link
//! registers and when the owner changes it. No client request is relayed to
//! that route. The node keeps the last list in its private state directory,
//! which no agent can read or write, so that a restart without the Gateway
//! neither loses nor widens it. A file that cannot be read gives no domains.

use std::collections::BTreeMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};

use pirc_policy::command_domains::{MAX_COMMAND_DOMAINS, command_domain};
use serde_json::{Map, Value, json};

use crate::error::{ApiError, ApiResult};
use crate::router::{Request, Response};
use crate::services::Node;

/// In the node's state directory.
pub const FILE: &str = "pot-command-domains.json";

pub struct CommandDomains {
    path: PathBuf,
    state: Mutex<State>,
}

#[derive(Default)]
struct State {
    owners: BTreeMap<String, Kept>,
    /// The revisions taken over the current link: an older one that arrives
    /// late never replaces a newer one. A new link starts over, so the
    /// Gateway's list wins even when its revisions went back (a restored
    /// backup).
    linked: BTreeMap<String, i64>,
}

#[derive(Clone)]
struct Kept {
    revision: i64,
    domains: Vec<String>,
}

/// The entries of `values` this node accepts. One it refuses is left out,
/// never the whole list: a removal must always land.
fn accepted(values: &[Value]) -> Vec<String> {
    let mut domains: Vec<String> = Vec::new();
    for value in values {
        let Some(domain) = value.as_str() else {
            continue;
        };
        if command_domain(domain).as_deref() == Ok(domain)
            && !domains.iter().any(|kept| kept == domain)
            && domains.len() < MAX_COMMAND_DOMAINS
        {
            domains.push(domain.to_owned());
        }
    }
    domains
}

fn read(path: &Path) -> Option<BTreeMap<String, Kept>> {
    let text = match std::fs::read(path) {
        Ok(text) => text,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Some(BTreeMap::new()),
        Err(_) => return None,
    };
    let value: Value = serde_json::from_slice(&text).ok()?;
    value
        .get("owners")?
        .as_object()?
        .iter()
        .map(|(user, kept)| {
            Some((
                user.clone(),
                Kept {
                    revision: kept.get("revision")?.as_i64()?,
                    domains: accepted(kept.get("domains")?.as_array()?),
                },
            ))
        })
        .collect()
}

/// Replace the file, private from the start.
fn write(path: &Path, owners: &BTreeMap<String, Kept>) -> std::io::Result<()> {
    use std::os::unix::fs::OpenOptionsExt;
    let owners: Map<String, Value> = owners
        .iter()
        .map(|(user, kept)| {
            (
                user.clone(),
                json!({ "revision": kept.revision, "domains": kept.domains }),
            )
        })
        .collect();
    let temporary = path.with_extension(format!("{}.tmp", crate::util::uuid()));
    let written = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&temporary)
        .and_then(|mut file| {
            file.write_all(json!({ "owners": owners }).to_string().as_bytes())?;
            file.sync_all()
        })
        .and_then(|()| std::fs::rename(&temporary, path));
    if written.is_err() {
        let _ = std::fs::remove_file(&temporary);
    }
    written
}

impl CommandDomains {
    pub fn open(state_dir: &Path) -> Self {
        let path = state_dir.join(FILE);
        let owners = read(&path).unwrap_or_else(|| {
            crate::log::error(
                "the owners' command domains could not be read; none apply until the gateway sends them",
            );
            BTreeMap::new()
        });
        Self {
            path,
            state: Mutex::new(State {
                owners,
                linked: BTreeMap::new(),
            }),
        }
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// The link registered: the Gateway's next list is taken whatever its
    /// revision.
    pub fn new_link(&self) {
        self.state().linked.clear();
    }

    /// The domains of `user`'s sessions; none for a session without an
    /// owner.
    pub fn of(&self, user: Option<&str>) -> Vec<String> {
        user.and_then(|user| {
            self.state()
                .owners
                .get(user)
                .map(|kept| kept.domains.clone())
        })
        .unwrap_or_default()
    }

    /// Take `user`'s list at `revision`; the revision now held. The list
    /// applies even when it cannot be saved: the file is then removed, so
    /// that a restart never brings back a removed domain, and the error
    /// makes the Gateway send it again.
    fn take(&self, user: &str, revision: i64, domains: Vec<String>) -> std::io::Result<i64> {
        let mut state = self.state();
        if let Some(&newer) = state.linked.get(user)
            && newer > revision
        {
            return Ok(newer);
        }
        state
            .owners
            .insert(user.to_owned(), Kept { revision, domains });
        if let Err(error) = write(&self.path, &state.owners) {
            let _ = std::fs::remove_file(&self.path);
            return Err(error);
        }
        state.linked.insert(user.to_owned(), revision);
        Ok(revision)
    }
}

/// `PUT /api/pot-command-domains` `{ revision, domains }`: the request's
/// user's whole list. The removed ones are gone from that user's running
/// agents and terminals when it answers.
pub async fn keep_route(node: Node, request: Request) -> ApiResult<Response> {
    if !node.config.allowed_users.contains(&request.user) {
        return Err(ApiError::forbidden("User is not allowed on this node"));
    }
    let map = crate::app::object(request.json())?;
    crate::app::strict(map, &["revision", "domains"])?;
    let revision = map
        .get("revision")
        .and_then(Value::as_i64)
        .filter(|revision| *revision >= 1)
        .ok_or_else(ApiError::invalid_input)?;
    let domains = map
        .get("domains")
        .and_then(Value::as_array)
        .ok_or_else(ApiError::invalid_input)?;
    let taken = node
        .command_domains
        .take(&request.user, revision, accepted(domains));
    // Saved or not, the running sandboxes lose what was removed.
    node.runners.keep_command_domains();
    node.terminals.keep_command_domains();
    match taken {
        Ok(revision) => Ok(Response::status(200, json!({ "revision": revision }))),
        Err(error) => {
            crate::log::error(&format!("cannot keep the command domains: {error}"));
            Err(ApiError::internal())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn list(items: &[&str]) -> Vec<String> {
        items.iter().map(|item| (*item).to_owned()).collect()
    }

    #[test]
    fn keeps_each_owners_list_across_a_restart() {
        let dir = tempfile::tempdir().unwrap();
        let kept = CommandDomains::open(dir.path());
        assert!(kept.of(Some("ada")).is_empty());
        kept.take("ada", 3, list(&["a.example.com"])).unwrap();
        kept.take("bo", 1, list(&["b.example.com"])).unwrap();
        assert_eq!(kept.of(Some("ada")), ["a.example.com"]);
        assert_eq!(kept.of(Some("bo")), ["b.example.com"]);
        assert!(kept.of(None).is_empty() && kept.of(Some("cy")).is_empty());
        let mode = {
            use std::os::unix::fs::PermissionsExt;
            std::fs::metadata(dir.path().join(FILE))
                .unwrap()
                .permissions()
                .mode()
        };
        assert_eq!(mode & 0o777, 0o600);
        let again = CommandDomains::open(dir.path());
        assert_eq!(again.of(Some("ada")), ["a.example.com"]);
        assert_eq!(again.of(Some("bo")), ["b.example.com"]);
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }

    #[test]
    fn an_older_list_never_replaces_a_newer_one_over_one_link() {
        let dir = tempfile::tempdir().unwrap();
        let kept = CommandDomains::open(dir.path());
        kept.take("ada", 5, list(&["new.example.com"])).unwrap();
        assert_eq!(kept.take("ada", 4, list(&["old.example.com"])).unwrap(), 5);
        assert_eq!(kept.of(Some("ada")), ["new.example.com"]);
        // A restart, or a new link, takes the Gateway's list as it is.
        kept.new_link();
        assert_eq!(kept.take("ada", 2, list(&[])).unwrap(), 2);
        assert!(kept.of(Some("ada")).is_empty());
        let again = CommandDomains::open(dir.path());
        assert_eq!(again.take("ada", 1, list(&["c.example.com"])).unwrap(), 1);
    }

    #[test]
    fn a_damaged_file_gives_no_domains() {
        let dir = tempfile::tempdir().unwrap();
        for damaged in [
            "not json",
            "{}",
            "[]",
            r#"{"owners":{"ada":{"revision":1}}}"#,
            r#"{"owners":{"ada":{"domains":["a.example.com"]}}}"#,
        ] {
            std::fs::write(dir.path().join(FILE), damaged).unwrap();
            let kept = CommandDomains::open(dir.path());
            assert!(kept.of(Some("ada")).is_empty(), "{damaged}");
        }
        // Entries the node refuses are left out; the rest applies.
        std::fs::write(
            dir.path().join(FILE),
            r#"{"owners":{"ada":{"revision":1,"domains":["localhost","127.0.0.1","*.com","A.example.com","a.example.com:443",5,"ok.example.com","ok.example.com"]}}}"#,
        )
        .unwrap();
        let kept = CommandDomains::open(dir.path());
        assert_eq!(kept.of(Some("ada")), ["ok.example.com"]);
    }

    #[test]
    fn a_list_that_cannot_be_saved_applies_and_leaves_no_older_file() {
        let dir = tempfile::tempdir().unwrap();
        let kept = CommandDomains::open(dir.path());
        kept.take("ada", 1, list(&["a.example.com"])).unwrap();
        // A file cannot replace a directory with something in it.
        std::fs::remove_file(dir.path().join(FILE)).unwrap();
        std::fs::create_dir_all(dir.path().join(FILE).join("in the way")).unwrap();
        assert!(kept.take("ada", 2, list(&[])).is_err());
        assert!(kept.of(Some("ada")).is_empty());
        assert!(CommandDomains::open(dir.path()).of(Some("ada")).is_empty());
    }
}
