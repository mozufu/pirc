//! The owner's command domains: the hosts the owner lets the shell commands
//! of pots and their work reach, besides what a Node's own configuration
//! allows ([`pirc_policy::command_domains`] for what an entry is). One list
//! per owner, shared by all their pots.
//!
//! Only the owner changes it, with `PUT
//! /api/pots/settings/command-domains`; no pot tool, agent operation or Node
//! message reaches this module's store.
//!
//! The Gateway tells Nodes with `PUT /api/pot-command-domains`, the whole
//! list with its revision: every connected Node when it changes, and, when a
//! Node registers, every allowed user's and every stored owner's list (empty
//! for one without), which also catches a change made while it was away. No
//! client request is relayed to that route. A Node that did not take a list
//! is shown to the owner: offline (it is told when it returns), outdated (a
//! Node without the route) or unconfirmed (no answer, or an error; tried
//! again a few times).

use std::collections::{BTreeSet, HashMap};
use std::sync::Mutex;
use std::time::Duration;

use axum::Router;
use axum::extract::{Extension, State};
use axum::routing::get;
use pirc_policy::command_domains::{MAX_COMMAND_DOMAINS, Refusal, built_in_hosts, command_domain};
use pirc_protocol::{HttpMethod, NodeHttpRequest};
use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use serde::Deserialize;
use serde_json::{Value, json};

use crate::app::{AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::util::now_ms;

/// How long a change waits for the connected Nodes before it answers.
const ANSWER_WITHIN: Duration = Duration::from_secs(10);

/// The waits before a Node that did not confirm is told again.
const RETRIES: [Duration; 3] = [
    Duration::from_secs(2),
    Duration::from_secs(10),
    Duration::from_secs(60),
];

/// An owner's list and its revision: 1 and empty before the first change.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Setting {
    pub domains: Vec<String>,
    pub revision: i64,
}

pub fn read(conn: &Connection, owner: &str) -> ApiResult<Setting> {
    let row: Option<(String, i64)> = conn
        .query_row(
            "SELECT domains_json,revision FROM pot_command_domains WHERE owner_user=?1",
            [owner],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    Ok(match row {
        Some((domains, revision)) => Setting {
            // Not readable as a list: none, never more.
            domains: serde_json::from_str(&domains).unwrap_or_default(),
            revision,
        },
        None => Setting {
            domains: Vec::new(),
            revision: 1,
        },
    })
}

/// The canonical spelling of `text`; an internationalized name in the `xn--`
/// form the sandbox's proxy compares.
fn canonical(text: &str) -> Result<String, Refusal> {
    match command_domain(text) {
        Err(Refusal::Invalid) if !text.is_ascii() => {
            let trimmed = text.trim();
            let (wildcard, host) = match trimmed.strip_prefix("*.") {
                Some(host) => ("*.", host),
                None => ("", trimmed),
            };
            match url::Host::parse(host) {
                Ok(url::Host::Domain(ascii)) => command_domain(&format!("{wildcard}{ascii}")),
                Ok(_) => Err(Refusal::Address),
                Err(_) => Err(Refusal::Invalid),
            }
        }
        other => other,
    }
}

fn refused(text: &str, why: Refusal) -> ApiError {
    let (code, message) = match why {
        Refusal::Url => (
            "domain_url",
            "give the domain name only, without a scheme or a path",
        ),
        Refusal::Port => (
            "domain_port",
            "give no port: a domain is reached on port 443",
        ),
        Refusal::Address => ("domain_address", "an IP address cannot be added"),
        Refusal::Local => ("domain_local", "a local name cannot be added"),
        Refusal::SingleLabel => ("domain_single_label", "a name needs at least two parts"),
        Refusal::Wildcard => (
            "domain_wildcard",
            "`*.` goes only in front of a name with at least two parts",
        ),
        Refusal::Invalid => ("domain_invalid", "not a domain name"),
    };
    let shown: String = text.chars().take(100).collect();
    ApiError::new(400, code, format!("{shown}: {message}"))
}

/// The list to store for `input`, given what is stored: a stored entry stays
/// as it is, so that it can always be kept or removed; a new one must be a
/// public domain that is not listed already. A built-in host of pot work may
/// be listed too: a pot's own commands reach only what is listed.
fn checked(input: &[String], stored: &[String]) -> ApiResult<Vec<String>> {
    if input.len() > MAX_COMMAND_DOMAINS {
        return Err(ApiError::new(
            400,
            "domain_limit",
            format!("At most {MAX_COMMAND_DOMAINS} domains can be added"),
        ));
    }
    let mut out: Vec<String> = Vec::new();
    for text in input {
        let domain = if stored.contains(text) {
            text.clone()
        } else {
            canonical(text).map_err(|why| refused(text, why))?
        };
        if out.contains(&domain) {
            return Err(ApiError::new(
                400,
                "domain_duplicate",
                format!("{domain} is listed already"),
            ));
        }
        out.push(domain);
    }
    Ok(out)
}

/// Replace the owner's list at `revision`; a stale revision is a conflict.
pub fn save(
    conn: &mut Connection,
    owner: &str,
    domains: &[String],
    revision: i64,
) -> ApiResult<Setting> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let current = read(&tx, owner)?;
    if current.revision != revision {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            "The domain list changed; reload it and try again",
        ));
    }
    let next = Setting {
        domains: checked(domains, &current.domains)?,
        revision: revision + 1,
    };
    tx.execute(
        "INSERT INTO pot_command_domains(owner_user,domains_json,revision,updated_at)
         VALUES(?1,?2,?3,?4)
         ON CONFLICT(owner_user) DO UPDATE SET
          domains_json=excluded.domains_json,revision=excluded.revision,
          updated_at=excluded.updated_at",
        params![
            owner,
            json!(next.domains).to_string(),
            next.revision,
            now_ms()
        ],
    )?;
    tx.commit()?;
    Ok(next)
}

/// Why a Node may not hold an owner's current list.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Behind {
    Outdated,
    Unconfirmed,
}

/// What each `(node, owner)` last answered: the revision sent and why the
/// Node is behind, `None` once it took it.
type Answers = HashMap<(String, String), (i64, Option<Behind>)>;

/// [`Answers`], kept in memory: every Node is told again when it registers.
#[derive(Default)]
struct Told(Mutex<Answers>);

impl Told {
    fn lock(&self) -> std::sync::MutexGuard<'_, Answers> {
        self.0
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// Record an answer about `revision`, unless one about a newer revision
    /// is recorded; whether the Node caught up.
    fn record(&self, node: &str, owner: &str, revision: i64, behind: Option<Behind>) -> bool {
        let mut told = self.lock();
        let key = (node.to_owned(), owner.to_owned());
        let before = told.get(&key).copied();
        if before.is_some_and(|(newer, _)| newer > revision) {
            return false;
        }
        told.insert(key, (revision, behind));
        behind.is_none() && before.is_some_and(|(_, was)| was.is_some())
    }

    fn get(&self, node: &str, owner: &str) -> Option<Behind> {
        self.lock()
            .get(&(node.to_owned(), owner.to_owned()))
            .and_then(|(_, behind)| *behind)
    }
}

/// Send `node_id` the owner's list as it is now; why it is behind, if it is.
async fn tell(app: &AppState, node_id: &str, owner: &str) -> Option<Behind> {
    let setting = read(&app.db.lock(), owner);
    let setting = match setting {
        Ok(setting) => setting,
        Err(error) => {
            crate::log::warn_event(
                "node_not_told",
                format!("command domains not told to {node_id}"),
            )
            .id("node", node_id)
            .code(error.code)
            .emit();
            return Some(Behind::Unconfirmed);
        }
    };
    let told = app.slots.get_or_init(Told::default);
    let answer = app
        .nodes
        .request(
            node_id,
            NodeHttpRequest {
                method: HttpMethod::Put,
                url: "/api/pot-command-domains".into(),
                user: owner.to_owned(),
                payload: Some(json!({
                    "revision": setting.revision,
                    "domains": setting.domains,
                })),
                body_base64: None,
                content_type: None,
            },
        )
        .await;
    let behind = match answer {
        // 403: the Node does not serve this user, so it runs nothing of
        // theirs.
        Ok(response) if response.status < 300 || response.status == 403 => None,
        // A Node from before the list: it applies only its configuration.
        Ok(response) if response.status == 404 => Some(Behind::Outdated),
        Ok(response) => {
            crate::log::warn_event(
                "node_not_told",
                format!(
                    "command domains not told to {node_id}: it answered {}",
                    response.status
                ),
            )
            .id("node", node_id)
            .field("status", response.status)
            .emit();
            Some(Behind::Unconfirmed)
        }
        Err(error) => {
            crate::log::warn_event(
                "node_not_told",
                format!("command domains not told to {node_id}"),
            )
            .id("node", node_id)
            .code(error.code)
            .emit();
            Some(Behind::Unconfirmed)
        }
    };
    if told.record(node_id, owner, setting.revision, behind) {
        app.pots_changed(owner);
    }
    behind
}

/// [`tell`], and again a few times while the Node does not confirm. The
/// returned receiver resolves once the first answer is in.
fn deliver(app: &AppState, node_id: String, owner: String) -> tokio::sync::oneshot::Receiver<()> {
    let (answered, first) = tokio::sync::oneshot::channel();
    let app = app.clone();
    tokio::spawn(async move {
        let mut behind = tell(&app, &node_id, &owner).await;
        let _ = answered.send(());
        for wait in RETRIES {
            if behind != Some(Behind::Unconfirmed) {
                break;
            }
            tokio::time::sleep(wait).await;
            // Gone: it is told when it registers again.
            if !app.nodes.list().iter().any(|node| node.id == node_id) {
                break;
            }
            behind = tell(&app, &node_id, &owner).await;
        }
    });
    first
}

/// The owner's list changed: tell every connected Node, waiting a while for
/// their answers.
async fn changed(app: &AppState, owner: &str, revision: i64) {
    let told = app.slots.get_or_init(Told::default);
    let answers: Vec<_> = app
        .nodes
        .list()
        .into_iter()
        .map(|node| {
            // Unconfirmed until it says otherwise.
            told.record(&node.id, owner, revision, Some(Behind::Unconfirmed));
            deliver(app, node.id, owner.to_owned())
        })
        .collect();
    let _ = tokio::time::timeout(ANSWER_WITHIN, async {
        for answer in answers {
            let _ = answer.await;
        }
    })
    .await;
}

/// Every allowed user and every owner of a stored list.
fn owners(app: &AppState) -> rusqlite::Result<BTreeSet<String>> {
    let mut owners: BTreeSet<String> = app.config.auth.allowed_users.iter().cloned().collect();
    let conn = app.db.lock();
    let mut statement = conn.prepare("SELECT owner_user FROM pot_command_domains")?;
    for owner in statement.query_map([], |r| r.get::<_, String>(0))? {
        owners.insert(owner?);
    }
    Ok(owners)
}

/// Tell a Node that just registered every owner's list.
pub async fn tell_node(app: &AppState, node_id: &str) {
    let owners = match owners(app) {
        Ok(owners) => owners,
        Err(error) => {
            crate::log::warn_event(
                "node_not_told",
                format!("command domains not told to {node_id}: {error}"),
            )
            .id("node", node_id)
            .emit();
            return;
        }
    };
    for owner in owners {
        let _ = deliver(app, node_id.to_owned(), owner).await;
    }
}

/// The list, the built-in hosts of a pot's work, and the Nodes that may not
/// hold the list.
fn shown(app: &AppState, owner: &str, setting: &Setting) -> Value {
    let told = app.slots.get_or_init(Told::default);
    let mut nodes: Vec<(String, &str)> = app
        .nodes
        .list()
        .into_iter()
        .filter_map(|node| {
            let reason = match told.get(&node.id, owner)? {
                Behind::Outdated => "outdated",
                Behind::Unconfirmed => "unconfirmed",
            };
            Some((node.id, reason))
        })
        .collect();
    // A list never changed is nothing an offline Node can miss.
    if setting.revision > 1 {
        nodes.extend(
            app.nodes
                .offline_list(|id| app.config.node_tokens.contains_key(id))
                .into_iter()
                .map(|node| (node.id, "offline")),
        );
    }
    nodes.sort();
    json!({
        "domains": setting.domains,
        "revision": setting.revision,
        "builtIn": built_in_hosts().collect::<Vec<_>>(),
        "maximum": MAX_COMMAND_DOMAINS,
        "nodes": nodes
            .into_iter()
            .map(|(id, reason)| json!({ "id": id, "reason": reason }))
            .collect::<Vec<_>>(),
    })
}

async fn show(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<axum::Json<Value>> {
    let setting = read(&app.db.lock(), &identity.user)?;
    Ok(axum::Json(shown(&app, &identity.user, &setting)))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Input {
    domains: Vec<String>,
    revision: i64,
}

async fn replace(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let input: Input = body.parse()?;
    let setting = save(
        &mut app.db.lock(),
        &identity.user,
        &input.domains,
        input.revision,
    )?;
    changed(&app, &identity.user, setting.revision).await;
    app.pots_changed(&identity.user);
    Ok(axum::Json(shown(&app, &identity.user, &setting)))
}

pub fn routes() -> Router<AppState> {
    Router::new().route("/api/pots/settings/command-domains", get(show).put(replace))
}
