//! Update checks (plans/updates.md, M10 step 1). Every 12 hours, and on
//! **Check now**, the Gateway reads the release index from GitHub and, for
//! each newer version, the Releases API answer and that version's
//! `pirc-release.json`; it keeps what passes the checks of
//! `pirc-release-info` and serves it on `GET /api/updates` with its own
//! versions and those its nodes reported. Nothing here can install anything.

pub mod activity;
pub mod drain;
mod fetch;
pub mod holding;
mod nodes_left;
mod plan;
pub mod relay;
mod store;
#[cfg(test)]
mod tests;

use std::sync::{Arc, Mutex, Weak};
use std::time::{Duration, Instant};

use axum::Router;
use axum::extract::{Extension, State};
use axum::routing::{get, patch, post};
use pirc_release_info::{
    Component, GithubRelease, IndexAcceptance, ReleaseFacts, Timestamp, Version, accept_index,
    evaluate_offers, parse_index, parse_release_file, staleness, updater_components,
};
use serde_json::{Value, json};
use tokio::sync::Notify;

use crate::app::{App, AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::http::ok;
use crate::routes::Handled;
use crate::util::now_ms;

use fetch::{Failure, Github};
use store::{Checked, KeptRelease, SettingsPatch};

/// Checks run this long after the last good one started.
const INTERVAL_MS: i64 = 12 * 3600 * 1000;
/// A check that failed is tried again after this long.
const RETRY_MS: i64 = 3600 * 1000;
/// The timer looks at the wall clock at least this often, so a host that
/// slept or whose clock moved does not delay a check by hours.
const TICK: Duration = Duration::from_secs(15 * 60);
/// An index dated further ahead of this Gateway's clock is refused, so one
/// mistaken `updatedAt` cannot hold every later index back as older.
const FUTURE_ALLOWANCE_SECONDS: i64 = 24 * 3600;
/// **Check now** at most once a minute.
const CHECK_NOW_EVERY: Duration = Duration::from_secs(60);
/// What unit tests use instead of GitHub: a closed local port, so no test
/// ever reaches the network.
#[cfg(test)]
const TEST_BASE: &str = "http://127.0.0.1:9";

/// The checker's state in `App::slots`.
pub struct Updater {
    github: Github,
    /// One check at a time (the timer and **Check now**).
    running: tokio::sync::Mutex<()>,
    /// Wakes the timer when the settings change.
    wake: Notify,
    last_check_now: Mutex<Option<Instant>>,
}

impl Updater {
    fn new(app: &App) -> Self {
        let base = app.config.updates_github_base.clone();
        #[cfg(test)]
        let base = base.or_else(|| Some(TEST_BASE.to_owned()));
        Self {
            github: Github::new(base),
            running: tokio::sync::Mutex::new(()),
            wake: Notify::new(),
            last_check_now: Mutex::new(None),
        }
    }
}

#[cfg(test)]
impl Updater {
    /// A checker that reads from a local stand-in at `base`.
    fn with_base(base: String) -> Self {
        Self {
            github: Github::new(Some(base)),
            running: tokio::sync::Mutex::new(()),
            wake: Notify::new(),
            last_check_now: Mutex::new(None),
        }
    }
}

fn updater(app: &App) -> Arc<Updater> {
    app.slots.get_or_init(|| Updater::new(app))
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/updates", get(read))
        .route("/api/updates/settings", patch(update_settings))
        .route("/api/updates/check", post(check_now))
        .merge(plan::routes())
}

impl App {
    /// What the update checks found, or their settings, changed (`updates=1`).
    pub fn updates_changed(&self) {
        self.hints.updates.notify(&());
    }
}

/// The version of every part of this build.
fn installed() -> Version {
    Version::parse(pirc_protocol::host::PRODUCT_VERSION)
        .expect("the product version is a release version")
}

/// Whether `pirc-updater` carries out this installation's updates: the Gateway
/// has one to ask (`updater_socket`), or the install is of a kind that one run
/// by hand updates (release archives and images; Nix updates its own).
fn updated_by_pirc_updater(updater_socket: bool, install_kind: &str) -> bool {
    updater_socket || matches!(install_kind, "archive" | "docker")
}

/// The components whose security advisories shorten an offer's waiting period
/// (P28). Where `pirc-updater` carries out the update, those it counts
/// (`updater_components`), connected or not, so its plan agrees with the
/// offer. Elsewhere the owner updates what runs: the Gateway, the Web app
/// where the Compose `web` service serves it, and a node or a chat node for
/// each kind connected.
/// The advisories that apply to the install are matched by the clients, against
/// every connected node either way.
fn components(app: &App) -> Vec<Component> {
    if updated_by_pirc_updater(
        plan::socket_path(app).is_some(),
        pirc_protocol::host::install_kind(),
    ) {
        return updater_components(app.config.web_service).to_vec();
    }
    let mut components = vec![Component::Gateway];
    if app.config.web_service {
        components.push(Component::AppWeb);
    }
    for node in app.nodes.list() {
        let component = match node.role {
            pirc_protocol::NodeRole::Node => Component::Node,
            pirc_protocol::NodeRole::Chat => Component::Chat,
        };
        if !components.contains(&component) {
            components.push(component);
        }
    }
    components
}

/// Fetch, check and keep the release information once. A check whose index
/// cannot be used changes nothing kept but the time and result.
pub async fn check(app: &App) -> ApiResult<()> {
    let updater = updater(app);
    let _running = updater.running.lock().await;
    let started = now_ms();
    let kept = store::checked(&app.db.lock())?;
    let outcome = fetch_and_accept(&updater.github, &kept, started).await;
    {
        let conn = app.db.lock();
        match &outcome {
            Ok((index, releases, looked_up)) => {
                store::record_good(&conn, index, releases, looked_up, started)?;
            }
            Err(failure) => store::record_failed(&conn, failure.as_str(), started)?,
        }
    }
    app.updates_changed();
    Ok(())
}

async fn fetch_and_accept(
    github: &Github,
    kept: &Checked,
    now: i64,
) -> Result<(Value, Vec<KeptRelease>, Vec<String>), Failure> {
    let fetched = github.index().await?;
    let index = accept(fetched, kept.index.as_ref(), now)?;
    let parsed = parse_index(&index.to_string()).map_err(|_| Failure::InvalidIndex)?;
    let installed = installed();
    let looked_up = fetch::newer_tags(&parsed.index, &installed);
    // The Gateway's own release file too (P71). It is not "looked up": it is
    // no candidate for an update, and `looked_up` lists the versions checked.
    let own = fetch::own_tag(&parsed.index, &installed);
    let mut releases = Vec::new();
    for tag in looked_up.iter().chain(own.as_ref()) {
        // One release that cannot be read does not hold back the index (a
        // withdrawal, a new advisory): its facts from an earlier check stay,
        // as a release cannot change once published, or it is refused.
        match github.release(tag).await {
            Ok(Some(release)) => releases.push(release),
            Ok(None) => {}
            Err(_) => releases.extend(
                kept.releases
                    .iter()
                    .find(|release| &release.tag == tag)
                    .cloned(),
            ),
        }
    }
    Ok((index, releases, looked_up))
}

/// Index rollback (`accept_index`): an index older than the one kept is
/// refused; an advisory kept earlier that the new index no longer lists
/// stays until an index marks it `retracted`. An index dated more than a day
/// ahead of `now` is refused.
fn accept(fetched: Value, kept: Option<&Value>, now: i64) -> Result<Value, Failure> {
    let parsed = parse_index(&fetched.to_string()).map_err(|_| Failure::InvalidIndex)?;
    if parsed
        .index
        .updated_at
        .seconds_since(Timestamp::from_unix(now.div_euclid(1000)))
        > FUTURE_ALLOWANCE_SECONDS
    {
        return Err(Failure::FutureIndex);
    }
    let kept_parsed = kept.and_then(|kept| parse_index(&kept.to_string()).ok());
    match accept_index(kept_parsed.as_ref().map(|kept| &kept.index), parsed.index) {
        IndexAcceptance::IgnoredOlder => Err(Failure::OlderIndex),
        IndexAcceptance::Accepted(_) => {
            let mut merged = fetched;
            let listed: Vec<Value> = merged
                .get("advisories")
                .and_then(Value::as_array)
                .map(|advisories| {
                    advisories
                        .iter()
                        .filter_map(|advisory| advisory.get("id").cloned())
                        .collect()
                })
                .unwrap_or_default();
            let earlier: Vec<Value> = kept_parsed
                .is_some()
                .then(|| kept.and_then(|kept| kept.get("advisories")))
                .flatten()
                .and_then(Value::as_array)
                .map(|advisories| {
                    advisories
                        .iter()
                        .filter(|advisory| {
                            advisory.get("id").is_some_and(|id| !listed.contains(id))
                        })
                        .cloned()
                        .collect()
                })
                .unwrap_or_default();
            if let Some(advisories) = merged.get_mut("advisories").and_then(Value::as_array_mut) {
                advisories.extend(earlier);
            }
            Ok(merged)
        }
    }
}

/// The `GET /api/updates` document.
fn document(app: &App, now: i64) -> ApiResult<Value> {
    let (settings, checked) = {
        let conn = app.db.lock();
        (store::settings(&conn)?, store::checked(&conn)?)
    };
    let next_check_at = settings
        .check_for_updates
        .then(|| next_check(&checked, now));
    let Checked {
        index,
        releases,
        looked_up,
        last_attempt_at,
        last_good_at,
        last_result,
    } = checked;
    let parsed = index
        .as_ref()
        .and_then(|index| parse_index(&index.to_string()).ok());
    let installed = installed();
    // Only the releases of this Gateway's version or newer (it may have been
    // updated since the check). Its own release file stays for the app, which
    // learns from it the API version this Gateway serves (P71).
    let releases: Vec<KeptRelease> = releases
        .into_iter()
        .filter(|release| facts(release).is_some_and(|facts| facts.file.version >= installed))
        .collect();
    // The Gateway never offers itself: offers are for newer versions only.
    let facts: Vec<ReleaseFacts> = releases
        .iter()
        .filter_map(facts)
        .filter(|facts| facts.file.version > installed)
        .collect();
    let now_ts = Timestamp::from_unix(now.div_euclid(1000));
    let last_good = last_good_at.map(|at| Timestamp::from_unix(at.div_euclid(1000)));
    let freshness = staleness(last_good, now_ts);
    let components = components(app);
    let (offers, refused) = match &parsed {
        Some(parsed) => {
            // Versions the check did not look up (beyond its limit) are
            // neither offered nor refused.
            let mut index = parsed.index.clone();
            index
                .releases
                .retain(|entry| entry.version <= installed || looked_up.contains(&entry.tag));
            let offers = evaluate_offers(
                &index,
                &facts,
                &pirc_release_info::OfferContext {
                    installed: &installed,
                    components: &components,
                    allow_prereleases: settings.also_offer_prereleases,
                    now: now_ts,
                    last_good_check: last_good,
                },
            );
            // A release that cannot upgrade this database is listed with
            // that, not offered.
            let upgradable = |tag: &str| {
                facts
                    .iter()
                    .find(|facts| facts.tag == tag)
                    .is_none_or(|facts| {
                        facts
                            .file
                            .gateway_schema
                            .from
                            .iter()
                            .any(|from| i64::from(*from) == crate::db::SCHEMA_VERSION)
                    })
            };
            let (offered, stuck): (Vec<_>, Vec<_>) = offers
                .versions
                .iter()
                .partition(|offer| upgradable(&offer.tag));
            // A pre-release is not listed at all while they are not offered.
            let mut refused: Vec<Value> = offers
                .refused
                .iter()
                .filter(|refused| {
                    // By the index's flag, as P52 offers them.
                    settings.also_offer_prereleases
                        || !parsed
                            .index
                            .releases
                            .iter()
                            .any(|entry| entry.version == refused.version && entry.prerelease)
                })
                .map(|refused| {
                    json!({
                        "version": refused.version.to_string(),
                        "reason": refused.reason.as_str(),
                    })
                })
                .collect();
            refused.extend(stuck.iter().map(|offer| {
                json!({
                    "version": offer.version.to_string(),
                    "reason": "no_upgrade_path",
                })
            }));
            let versions: Vec<Value> = offered
                .into_iter()
                .map(|offer| {
                    json!({
                        "version": offer.version.to_string(),
                        "tag": offer.tag,
                        "deprecated": offer.deprecated,
                        "prerelease": offer.prerelease,
                        "publishedAt": offer.published_at.to_rfc3339(),
                        "waitHours": offer.wait_hours,
                        "readyAt": offer.ready_at.to_rfc3339(),
                        "ready": offer.ready,
                    })
                })
                .collect();
            (versions, refused)
        }
        None => (Vec::new(), Vec::new()),
    };
    let nodes = nodes_document(app);
    let mut gateway = json!({
        "version": pirc_protocol::host::PRODUCT_VERSION,
        "apiVersion": crate::capabilities::API_VERSION,
        "nodeProtocol": pirc_protocol::NODE_PROTOCOL_VERSION,
        "schema": crate::db::SCHEMA_VERSION,
        "platform": pirc_protocol::host::platform(),
        "installKind": pirc_protocol::host::install_kind(),
    });
    // Present only where it holds: every client then matches `app-web`
    // advisories against the Web app this install serves.
    if app.config.web_service {
        gateway["webService"] = true.into();
    }
    Ok(json!({
        "gateway": gateway,
        "nodes": nodes,
        "settings": settings,
        "check": {
            "lastAttemptAt": last_attempt_at,
            "lastGoodAt": last_good_at,
            "result": last_result,
            "nextCheckAt": next_check_at,
            "freshness": match freshness.freshness {
                pirc_release_info::Freshness::NoData => "no_data",
                pirc_release_info::Freshness::Current => "current",
                pirc_release_info::Freshness::Stale => "stale",
            },
            "installAllowed": freshness.install_allowed,
        },
        "index": parsed.as_ref().and(index),
        "needsNewerVersion": parsed.as_ref().is_some_and(|parsed| parsed.needs_newer_version),
        "releases": releases,
        "offers": offers,
        "refused": refused,
    }))
}

/// What one node of the page says about itself and its updater link.
struct NodeEntry<'a> {
    id: &'a str,
    role: Option<pirc_protocol::NodeRole>,
    host: Option<&'a pirc_protocol::HostReport>,
    /// `work`: the ordinary link; `update_only`: the node protocols differ and
    /// the link carries updater messages alone (P69); `refused`: the node is
    /// not connected, its last attempt was closed for its node protocol.
    link: &'static str,
    protocol: Option<i64>,
    updater: Option<&'a pirc_protocol::UpdaterSupport>,
    /// When the Gateway last heard from it (ms).
    seen_at: i64,
    /// An updater on the node's host takes part in plans: the coordinator
    /// answered it recently (P66).
    participant: bool,
}

impl NodeEntry<'_> {
    fn json(&self) -> Value {
        let host = self.host;
        // The chat node is updated with the Gateway by the coordinator. Any
        // other node is updated by the updater on its host, which takes part
        // through an envelope version the Gateway accepts (P69) once it is
        // running; a node without one is updated by hand, with the release's
        // own instructions, and blocks an update that changes the node
        // protocol or schema (P38, P66).
        let reachable = self.participant
            && self.updater.is_some_and(|updater| {
                updater
                    .common(&pirc_protocol::updater::ACCEPTED_ENVELOPE_VERSIONS)
                    .is_some()
            });
        let covered = self.role == Some(pirc_protocol::NodeRole::Chat);
        json!({
            "id": self.id,
            "role": self.role,
            "version": host.map(|host| &host.version),
            "platform": host.map(|host| &host.platform),
            "schema": host.map(|host| host.schema),
            "installKind": host.map(|host| &host.install_kind),
            // The node's host Chromium against its release's minimum
            // (P53); `null` from a node that does not report it.
            "chromium": host.and_then(|host| host.chromium.as_ref()),
            "link": self.link,
            "lastSeenAt": self.seen_at,
            "nodeProtocol": self.protocol,
            // The updater envelope versions it announced; `null` from a node
            // before 0.11.0.
            "envelope": self.updater.map(|updater| &updater.envelope),
            // An updater on the node's host takes part in plans.
            "participant": reachable,
            "manualUpdate": !reachable && !covered,
        })
    }
}

/// The nodes the page lists: the connected ones, those on an update-only
/// link and those whose last attempt was refused for their node protocol.
pub(crate) fn nodes_document(app: &App) -> Vec<Value> {
    let connected = app.nodes.list();
    let update_only = app.nodes.update_only_list();
    let refused = app.nodes.refused_list();
    let present = app.nodes.participants_present(now_ms());
    let mut entries: Vec<NodeEntry> = connected
        .iter()
        .map(|node| NodeEntry {
            id: &node.id,
            role: Some(node.role),
            host: node.host.as_ref(),
            link: "work",
            protocol: Some(i64::from(pirc_protocol::NODE_PROTOCOL_VERSION)),
            updater: node.updater.as_ref(),
            seen_at: node.last_seen_at,
            participant: present.contains(&node.id),
        })
        .collect();
    entries.extend(update_only.iter().map(|node| NodeEntry {
        id: &node.id,
        role: node.role,
        host: node.host.as_ref(),
        link: "update_only",
        protocol: node.protocol.or(Some(1)),
        updater: Some(&node.updater),
        seen_at: node.last_seen_at,
        participant: present.contains(&node.id),
    }));
    // A refused node is named only while the Gateway still has a token for it.
    entries.extend(
        refused
            .iter()
            .filter(|node| app.config.node_tokens.contains_key(&node.id))
            .map(|node| NodeEntry {
                id: &node.id,
                role: node.role,
                host: node.host.as_ref(),
                link: "refused",
                protocol: node.protocol.or(Some(1)),
                updater: node.updater.as_ref(),
                seen_at: node.refused_at,
                participant: false,
            }),
    );
    entries.iter().map(NodeEntry::json).collect()
}

/// The decision inputs of a kept release; `None` if it no longer reads.
fn facts(release: &KeptRelease) -> Option<ReleaseFacts> {
    Some(ReleaseFacts {
        tag: release.tag.clone(),
        file: parse_release_file(&release.file.to_string()).ok()?,
        github: GithubRelease {
            immutable: release.github.immutable,
            prerelease: release.github.prerelease,
            published_at: Timestamp::parse(&release.github.published_at).ok()?,
        },
    })
}

async fn read(State(app): State<AppState>, Extension(_): Extension<Identity>) -> Handled {
    Ok(ok(document(&app, now_ms())?))
}

/// Gateway-wide settings: every allowed user is the installation's owner,
/// and a paired device may change them too, since neither can install
/// anything.
async fn update_settings(
    State(app): State<AppState>,
    Extension(_): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> Handled {
    let patch: SettingsPatch = body.parse()?;
    let settings = store::update_settings(&app.db.lock(), &patch)?;
    updater(&app).wake.notify_one();
    app.updates_changed();
    Ok(ok(json!({ "settings": settings })))
}

async fn check_now(State(app): State<AppState>, Extension(_): Extension<Identity>) -> Handled {
    let updater = updater(&app);
    {
        let mut last = updater
            .last_check_now
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if last.is_some_and(|at| at.elapsed() < CHECK_NOW_EVERY) {
            return Err(ApiError::new(
                429,
                "too_many_requests",
                "Updates were checked less than a minute ago",
            )
            .into());
        }
        *last = Some(Instant::now());
    }
    check(&app).await?;
    Ok(ok(document(&app, now_ms())?))
}

/// When the next check is due: 12 hours after the last attempt, or one hour
/// after a failed one; at once when there was none, or when its time lies
/// ahead of the clock (a clock that moved back).
fn next_check(checked: &Checked, now: i64) -> i64 {
    match checked.last_attempt_at {
        Some(at) if at <= now => {
            let ok = checked.last_result.as_deref() == Some("ok");
            at + if ok { INTERVAL_MS } else { RETRY_MS }
        }
        _ => now,
    }
}

/// Start the 12-hour checks. The first runs at once when none ran in the
/// last 12 hours; turning the setting on wakes the timer.
pub fn start(app: &AppState) {
    drain::start(app);
    let updater = updater(app);
    let weak: Weak<App> = Arc::downgrade(app);
    crate::sweeps::spawn("update checks", move || async move {
        loop {
            let Some(app) = weak.upgrade() else { return };
            let wait = match due(&app) {
                Ok(Some(wait)) if wait.is_zero() => match check(&app).await {
                    Ok(()) => continue,
                    Err(error) => {
                        crate::log::error_event("update_check_failed", "update check failed")
                            .code(error.code)
                            .emit();
                        TICK
                    }
                },
                Ok(Some(wait)) => wait.min(TICK),
                Ok(None) | Err(_) => TICK,
            };
            drop(app);
            tokio::select! {
                () = tokio::time::sleep(wait) => {}
                () = updater.wake.notified() => {}
            }
        }
    });
}

/// How long until the next check; `None` when checks are off.
fn due(app: &App) -> ApiResult<Option<Duration>> {
    let conn = app.db.lock();
    if !store::settings(&conn)?.check_for_updates {
        return Ok(None);
    }
    let now = now_ms();
    let wait = (next_check(&store::checked(&conn)?, now) - now).max(0);
    Ok(Some(Duration::from_millis(wait as u64)))
}
