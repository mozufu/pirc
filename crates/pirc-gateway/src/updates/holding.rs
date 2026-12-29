//! What an update holds back besides new runs (P87): between the backup and
//! the end of a plan the Gateway takes no writes, so a rollback loses
//! nothing it accepted; and a node host that has not confirmed a rollback
//! takes no work, so its restore destroys none. Which hosts are held is kept
//! in a file in the state directory, outside what a rollback restores.

use std::collections::BTreeSet;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};

use axum::extract::{Request, State};
use axum::http::Method;
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use pirc_update_plan::State as PlanState;
use pirc_update_plan::socket::HostState;

use crate::app::{App, AppState};
use crate::error::ApiError;

const FILE: &str = "update-held-nodes.json";

/// The one write the owner can still make: ending the update.
const CANCEL: &str = "/api/updates/plan/cancel";

#[derive(Default)]
pub struct Holding {
    sealed: AtomicBool,
    /// What the updater said last, and what the plan waits for.
    seen: Mutex<Seen>,
}

/// What the updates page shows beside the plan.
#[derive(Clone, Debug, Default)]
pub struct Seen {
    /// The needed hosts a plan about to start is waiting for.
    pub waiting_for: Vec<String>,
    /// Whether the updater restarts a coding node on this host, and where
    /// the install is.
    pub restarts_node: bool,
    pub root: Option<String>,
}

fn holding(app: &App) -> std::sync::Arc<Holding> {
    app.slots.get_or_init(Holding::default)
}

/// The states from which a rollback restores the backup.
pub fn takes_no_writes(state: PlanState) -> bool {
    use PlanState::*;
    matches!(
        state,
        BackingUp | Swapping | Restarting | Migrating | AllHealthy | RollingBack | RecoveryRequired
    )
}

pub fn seal(app: &App, sealed: bool) {
    holding(app).sealed.store(sealed, Ordering::SeqCst);
}

pub fn sealed(app: &App) -> bool {
    holding(app).sealed.load(Ordering::SeqCst)
}

pub fn seen(app: &App) -> Seen {
    holding(app)
        .seen
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .clone()
}

pub fn note(app: &App, change: impl FnOnce(&mut Seen)) {
    let holding = holding(app);
    let mut seen = holding
        .seen
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    change(&mut seen);
}

/// Holds back the hosts kept from before a restart.
pub fn restore(app: &App) {
    let held: BTreeSet<String> = std::fs::read(app.config.state_dir.join(FILE))
        .ok()
        .and_then(|text| serde_json::from_slice(&text).ok())
        .unwrap_or_default();
    app.nodes.set_held(held);
}

/// Holds back the hosts the updater says have not confirmed a rollback, and
/// lets the others work.
pub fn apply_hosts(app: &App, hosts: &[HostState]) -> Result<(), String> {
    let held: BTreeSet<String> = hosts
        .iter()
        .filter(|host| host.held)
        .map(|host| host.node.clone())
        .collect();
    if held == app.nodes.held() {
        return Ok(());
    }
    let path = app.config.state_dir.join(FILE);
    let next = path.with_extension("new");
    let text = serde_json::to_vec(&held).map_err(|error| error.to_string())?;
    // Held before it is written: a failed write only loses it over a
    // restart, and is tried again at the next look.
    app.nodes.set_held(held);
    app.updates_changed();
    std::fs::write(&next, text)
        .and_then(|()| std::fs::rename(&next, &path))
        .map_err(|error| format!("cannot keep the held hosts: {error}"))?;
    Ok(())
}

/// Refuses a change while the Gateway takes none: `409 update_draining`,
/// which clients send again after the update.
pub async fn refuse_writes(State(app): State<AppState>, request: Request, next: Next) -> Response {
    let reads = matches!(
        *request.method(),
        Method::GET | Method::HEAD | Method::OPTIONS
    );
    if !reads && request.uri().path() != CANCEL && sealed(&app) {
        return ApiError::new(
            409,
            "update_draining",
            "pirc is updating; send this again when the update is over",
        )
        .into_response();
    }
    next.run(request).await
}
