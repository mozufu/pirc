//! `/api/pots`: create, read, update and pause pots, the owner's pot
//! settings, threads, model approvals, effect approvals and trust resets
//! (plans/pots.md, API sketch; plans/security.md, Step 3). Device
//! tokens may use these like a browser; every query is scoped to the signed-in
//! owner.

use axum::Router;
use axum::extract::{Extension, Path, State};
use axum::routing::{get, post};
use pirc_protocol::REMOVED_SIGN_IN_MESSAGE;
use rusqlite::{Connection, Transaction, TransactionBehavior};
use serde::Deserialize;
use serde_json::{Value, json};

use super::approvals::{self, Answer, ApprovalState};
use super::budget::{self, RequestState};
use super::combination::{self, Combination, Fixed};
use super::creations;
use super::store::{self, Pot, PotInput, PotPatch, PotState, ScopeKind, Settings};
use super::threads;
use crate::app::{AppState, ReqBody};
use crate::auth::Identity;
use crate::db::Store;
use crate::error::{ApiError, ApiResult};

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/pots", get(list).post(create))
        .route("/api/pots/settings", get(settings).patch(update_settings))
        .route(
            "/api/pots/settings/reader-model",
            get(reader_model).put(update_reader_model),
        )
        .route("/api/pots/{id}", get(read).patch(update))
        .route("/api/pots/{id}/pause", post(pause))
        .route("/api/pots/{id}/resume", post(resume))
        .route("/api/pots/{id}/restore", post(restore))
        .route("/api/pots/{id}/thread", get(direct_thread))
        .route("/api/pots/{id}/reset-trust", post(reset_trust))
        .route("/api/effect-approvals", get(list_effect_approvals))
        .route("/api/effect-approvals/{id}", get(read_effect_approval))
        .route(
            "/api/effect-approvals/{id}/answer",
            post(answer_effect_approval),
        )
        .route("/api/threads", get(list_threads).post(create_group))
        .route(
            "/api/threads/{id}",
            get(read_thread).patch(update_thread).delete(delete_thread),
        )
        .route("/api/threads/{id}/read", post(read_thread_now))
        .route("/api/threads/{id}/replies", get(list_replies))
        .route("/api/threads/{id}/replies/{reply}/stop", post(stop_reply))
        .route(
            "/api/threads/{id}/messages/{message}/take-back",
            post(take_back),
        )
        .route(
            "/api/threads/{id}/messages",
            get(list_messages).post(post_message),
        )
        .route(
            "/api/threads/{id}/messages/{message}/full",
            get(read_full_message),
        )
        .route("/api/activity", get(list_activity))
        .route("/api/pots/{id}/held", get(held_items))
        .route("/api/pots/{id}/memory", get(pot_memory))
        .route(
            "/api/pots/{id}/memory/{entry}",
            axum::routing::put(edit_pot_memory).delete(forget_pot_memory),
        )
        .route(
            "/api/pots/{id}/memory/{entry}/promote",
            post(promote_pot_memory),
        )
        .route("/api/pots/{id}/retire/preview", post(retire_preview))
        .route("/api/pots/{id}/retire", post(retire_pot))
        .route("/api/handovers", get(list_handovers).post(create_handover))
        .route("/api/handovers/{id}", get(read_handover))
        .route("/api/handovers/{id}/confirm", post(confirm_handover))
        .route("/api/handovers/{id}/reject", post(reject_handover))
        .route("/api/observation-notifications", get(list_notifications))
        .route(
            "/api/observation-notifications/{id}/read",
            post(read_notification),
        )
        .route("/api/pot-works", get(list_works))
        .route("/api/pot-works/{id}", get(read_work))
        .route("/api/pot-works/{id}/take-over", post(take_over_work))
        .route("/api/pots/{id}/view", get(pot_view))
        .route("/api/model-approvals", get(list_approvals))
        .route("/api/model-approvals/{id}", get(read_approval))
        .route("/api/model-approvals/{id}/answer", post(answer_approval))
        .route("/api/budget-requests", get(list_budget_requests))
        .route("/api/budget-requests/{id}", get(read_budget_request))
        .route(
            "/api/budget-requests/{id}/answer",
            post(answer_budget_request),
        )
        .route("/api/causal-roots/{id}", get(read_causal_root))
        .route("/api/causal-roots/{id}/resume", post(resume_causal_root))
        .route("/api/causal-roots/{id}/stop", post(stop_causal_root))
}

/// Models must be ones the Gateway serves; locations workspaces the owner sees.
/// A source or location of `stored` that was deleted since is not checked again,
/// so it does not block saving the rest.
fn check(
    app: &AppState,
    identity: &Identity,
    input: &PotInput,
    stored: Option<&PotInput>,
) -> ApiResult<()> {
    let deleted = |kind: ScopeKind, id: &str| -> ApiResult<bool> {
        let had = stored.is_some_and(|stored| {
            let permissions = &stored.permissions;
            permissions
                .observe
                .iter()
                .any(|s| s.kind == kind && s.r#ref == id)
                || (kind == ScopeKind::Workspace
                    && permissions
                        .work_locations
                        .iter()
                        .any(|l| l.workspace_id == id))
        });
        Ok(had && super::store::gone(&app.db.lock(), kind, id)?)
    };
    let config = app.backends.merged();
    let served = |provider: &str, model: &str| {
        config
            .providers
            .get(provider)
            .is_some_and(|p| p.models.iter().any(|m| m.id == model))
    };
    let m = &input.models;
    let all = std::iter::once((&m.main.provider, &m.main.model))
        .chain(m.fallbacks.iter().map(|c| (&c.provider, &c.model)))
        .chain(m.work_models.iter().map(|w| (&w.provider, &w.model)));
    for (provider, model) in all {
        if config.removed_sign_in(provider) {
            return Err(ApiError::new(400, "unknown_model", REMOVED_SIGN_IN_MESSAGE));
        }
        if !served(provider, model) {
            return Err(ApiError::new(
                400,
                "unknown_model",
                format!("{provider}/{model} is not a model this Gateway serves"),
            ));
        }
    }
    for location in &input.permissions.work_locations {
        if !deleted(ScopeKind::Workspace, &location.workspace_id)? {
            crate::routes::require_workspace_visible(app, identity, &location.workspace_id)?;
        }
    }
    for scope in &input.permissions.observe {
        if deleted(scope.kind, &scope.r#ref)? {
            continue;
        }
        match scope.kind {
            ScopeKind::Workspace | ScopeKind::Project if !scope.r#ref.is_empty() => {
                app.db.lock().get_workspace(&scope.r#ref)?;
                crate::routes::require_workspace_visible(app, identity, &scope.r#ref)?;
            }
            ScopeKind::Session => {
                let owned = app
                    .db
                    .lock()
                    .get_session(&scope.r#ref)
                    .ok()
                    .is_some_and(|s| s.owner_user.as_deref() == Some(identity.user.as_str()));
                if !owned {
                    return Err(ApiError::new(
                        400,
                        "invalid_input",
                        "An observed session must be one of yours",
                    ));
                }
            }
            _ => {}
        }
    }
    Ok(())
}

/// The capability combination of `input`; see [`combination::combination`].
fn combination_of(app: &AppState, input: &PotInput) -> Combination {
    combination::combination(input, &Fixed::pots(app))
}

/// A confirmation (`confirmCombination`, `confirmNoLimits`) from a create
/// body, removed so the rest parses as a [`PotInput`]. It must be a boolean
/// when present.
fn take_confirmation(body: &mut Value, name: &str) -> ApiResult<bool> {
    match body.as_object_mut().and_then(|fields| fields.remove(name)) {
        None => Ok(false),
        Some(Value::Bool(confirm)) => Ok(confirm),
        Some(_) => Err(ApiError::invalid_input()),
    }
}

/// Whether a request writes both of a pot's limits as `null`. A limit it
/// only leaves out is not one the user turned off, so a confirmation that
/// comes with it confirms nothing.
fn writes_no_limits(body: Option<&Value>) -> bool {
    let permissions = body.and_then(|body| body.get("permissions"));
    ["budgetMoneyMonthMicros", "budgetTokensDay"]
        .iter()
        .all(|limit| permissions.and_then(|p| p.get(limit)) == Some(&Value::Null))
}

/// Pots as lists and screens read them: the stored input plus what each is
/// doing now, what waits for the user, what is left of its budget and its
/// capability combination.
fn public_all(
    app: &AppState,
    conn: &rusqlite::Connection,
    owner: &str,
    pots: &[Pot],
) -> ApiResult<Vec<Value>> {
    let mut standing = super::listing::read(conn, owner, pots, app.config.timezone.as_str())?;
    pots.iter()
        .map(|pot| {
            let mut value = serde_json::to_value(pot).unwrap_or_default();
            let Some(now) = standing.remove(&pot.id) else {
                return Ok(value);
            };
            value["combination"] = combination_of(app, &pot.input).json(now.confirmed);
            // Its session's own questions and proposals (pots/questions.rs).
            let asked = now.session.as_ref().map_or(0, |(_, session)| {
                i64::try_from(super::questions::waiting(app, session)).unwrap_or(i64::MAX)
            });
            let running = now.session.is_some_and(|(node, session)| {
                app.activity_of(node.as_deref(), &session)
                    .is_some_and(|activity| activity.run.is_some())
            });
            value["status"] = json!(if pot.state != PotState::Active {
                "unavailable"
            } else if running || now.delivering {
                "working"
            } else {
                "idle"
            });
            value["needsYou"] = json!(now.needs_you.saturating_add(asked));
            // The trust of the pot's session context (plans/security.md, Step 3).
            value["contextTrust"] = json!(now.context.trust);
            value["contextExternalSince"] = json!(now.context.external_since);
            value["contextStartedAt"] = json!(now.context.started_at);
            value["budgetLeft"] = json!({
                "moneyMicros": now.money_left,
                "tokens": now.tokens_left,
            });
            Ok(value)
        })
        .collect()
}

fn public(app: &AppState, conn: &rusqlite::Connection, owner: &str, pot: &Pot) -> ApiResult<Value> {
    Ok(public_all(app, conn, owner, std::slice::from_ref(pot))?.remove(0))
}

fn ok(
    app: &AppState,
    conn: &rusqlite::Connection,
    owner: &str,
    pot: &Pot,
) -> ApiResult<axum::Json<Value>> {
    Ok(axum::Json(json!({ "pot": public(app, conn, owner, pot)? })))
}

async fn list(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<axum::Json<Value>> {
    let conn = app.db.lock();
    let pots = store::list(&conn, &identity.user)?;
    let pots = public_all(&app, &conn, &identity.user, &pots)?;
    Ok(axum::Json(json!({ "pots": pots })))
}

async fn create(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<(axum::http::StatusCode, axum::Json<Value>)> {
    let mut body: Value = body.parse()?;
    let creation = creations::take(&mut body)?;
    let confirm = take_confirmation(&mut body, "confirmCombination")?;
    let confirm_no_limits =
        take_confirmation(&mut body, "confirmNoLimits")? && writes_no_limits(Some(&body));
    let input: PotInput = serde_json::from_value(body).map_err(|_| ApiError::invalid_input())?;
    check(&app, &identity, &input, None)?;
    // Step 5: all three legs and unattended action need the user's
    // confirmation; the store checks it after its own refusals and stores
    // it with the revision the create made.
    let fixed = Fixed::pots(&app);
    let check = combination::Check {
        fixed: &fixed,
        confirmed: confirm,
    };
    let (pot, shown) = {
        let mut conn = app.db.lock();
        let pot = store::create_once(
            &mut conn,
            &identity.user,
            input,
            Some(&check),
            confirm_no_limits,
            creation.as_deref(),
        )?;
        let shown = public(&app, &conn, &identity.user, &pot)?;
        (pot, shown)
    };
    if pot.input.trust.keep_browser_logins {
        super::browser_profiles::kept_changed(&app, &identity.user, &pot.id, true).await;
    }
    app.pots_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok((
        axum::http::StatusCode::CREATED,
        axum::Json(json!({ "pot": shown })),
    ))
}

async fn read(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let conn = app.db.lock();
    let pot = store::read(&conn, &identity.user, &id)?;
    ok(&app, &conn, &identity.user, &pot)
}

async fn update(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let mut patch: PotPatch = body.parse()?;
    patch.confirm_no_limits &= writes_no_limits(body.json());
    // Check against the current pot without holding the lock (the visibility
    // check takes it); the store's revision check covers a change in between.
    let stored = store::read(&app.db.lock(), &identity.user, &id)?.input;
    let mut next = stored.clone();
    let kept_before = next.trust.keep_browser_logins;
    if let Some(models) = &patch.models {
        next.models = models.clone();
    }
    if let Some(permissions) = &patch.permissions {
        next.permissions = permissions.clone();
    }
    check(&app, &identity, &next, Some(&stored))?;
    // Step 5: a save of the sections the combination comes from needs the
    // user's confirmation when the result holds all three legs and acts
    // unattended. The store checks it after its own refusals (a stale
    // revision, an archived pot, invalid input or references) and stores
    // or clears the confirmation in the same transaction.
    let fixed = Fixed::pots(&app);
    let (pot, shown) = {
        let mut conn = app.db.lock();
        let pot = store::update_checked(&mut conn, &identity.user, &id, patch, Some(&fixed))?;
        let shown = public(&app, &conn, &identity.user, &pot)?;
        (pot, shown)
    };
    // A raised limit or another model lets what waits go.
    super::runtime::kick(&app, &identity.user, &id);
    // The Nodes learn that the pot keeps its browser logins, or no longer
    // does (they then remove its kept profile).
    if pot.input.trust.keep_browser_logins != kept_before {
        super::browser_profiles::kept_changed(
            &app,
            &identity.user,
            &pot.id,
            pot.input.trust.keep_browser_logins,
        )
        .await;
    }
    app.pots_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok(axum::Json(json!({ "pot": shown })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Revision {
    revision: i64,
}

async fn transition(
    app: &AppState,
    identity: &Identity,
    id: &str,
    body: ReqBody,
    to: PotState,
) -> ApiResult<axum::Json<Value>> {
    let Revision { revision } = body.0.parse()?;
    let pot = store::set_state(&mut app.db.lock(), &identity.user, id, revision, to)?;
    let shown = public(app, &app.db.lock(), &identity.user, &pot)?;
    app.pots_changed(&identity.user);
    app.activity_changed(&identity.user);
    let open = super::replies::open_threads(&app.db.lock(), "pot_id", id);
    super::replies::changed_in(app, &identity.user, &open);
    if pot.state == PotState::Active {
        super::runtime::kick(app, &identity.user, id);
    }
    Ok(axum::Json(json!({ "pot": shown })))
}

/// The user resets the pot's trust: a fresh context with no summary of the
/// old one.
async fn reset_trust(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    body: ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let Revision { revision } = body.0.parse()?;
    let pot = super::trust::reset(&mut app.db.lock(), &identity.user, &id, revision)?;
    let shown = public(&app, &app.db.lock(), &identity.user, &pot)?;
    app.pots_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok(axum::Json(json!({ "pot": shown })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct EffectApprovalFilter {
    state: Option<String>,
}

async fn list_effect_approvals(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    axum::extract::Query(filter): axum::extract::Query<EffectApprovalFilter>,
) -> ApiResult<axum::Json<Value>> {
    let state = match filter.state.as_deref() {
        None => None,
        Some(value) => Some(super::gate::ApprovalState::parse(value).ok_or_else(|| {
            ApiError::new(
                400,
                "invalid_input",
                "state is pending, allowed_once, allowed_for, denied, used or expired",
            )
        })?),
    };
    let approvals = super::gate::list(&app.db.lock(), &identity.user, state)?;
    Ok(axum::Json(json!({ "effectApprovals": approvals })))
}

async fn read_effect_approval(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let approval = super::gate::detail(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "effectApproval": approval })))
}

async fn answer_effect_approval(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let input: super::gate::Answer = body.parse()?;
    let approval = super::gate::answer(&mut app.db.lock(), &identity.user, &id, input)?;
    app.approvals_changed(&identity.user);
    app.threads_changed(&identity.user);
    app.activity_changed(&identity.user);
    app.causal_roots_changed(&identity.user);
    if let Some(pot_id) = &approval.pot_id {
        super::runtime::kick(&app, &identity.user, pot_id);
    }
    // A work session's call: the work session is told too.
    super::tool_gate::tell_work(&app, &identity.user, &approval).await;
    Ok(axum::Json(json!({ "effectApproval": approval })))
}

async fn pause(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    body: ReqBody,
) -> ApiResult<axum::Json<Value>> {
    transition(&app, &identity, &id, body, PotState::Paused).await
}

async fn resume(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    body: ReqBody,
) -> ApiResult<axum::Json<Value>> {
    transition(&app, &identity, &id, body, PotState::Active).await
}

async fn restore(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    body: ReqBody,
) -> ApiResult<axum::Json<Value>> {
    transition(&app, &identity, &id, body, PotState::Paused).await
}

async fn settings(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<axum::Json<Value>> {
    let settings = store::settings(&app.db.lock(), &identity.user)?;
    Ok(axum::Json(json!({ "settings": settings })))
}

async fn update_settings(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let next: Settings = body.parse()?;
    if !matches!(next.on_exhausted.as_str(), "pause_all" | "ask") {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "onExhausted is pause_all or ask",
        ));
    }
    let settings = store::update_settings(&mut app.db.lock(), &identity.user, next)?;
    app.pots_changed(&identity.user);
    // A raised limit lets what waits for it go.
    super::runtime::release_held(&app);
    Ok(axum::Json(json!({ "settings": settings })))
}

/// The reader model setting: the chosen model (`null`: the default), the
/// model the reader uses now (`null`: none is usable) and the revision.
fn reader_model_json(app: &AppState, setting: &store::ReaderSetting) -> Value {
    let effective = crate::reader::effective(setting.reader_model.as_ref(), &app.models());
    json!({
        "readerModel": setting.reader_model,
        "effective": effective,
        "revision": setting.revision,
    })
}

async fn reader_model(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<axum::Json<Value>> {
    let setting = store::reader_setting(&app.db.lock(), &identity.user)?;
    Ok(axum::Json(reader_model_json(&app, &setting)))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct ReaderModelInput {
    reader_model: Option<crate::reader::ReaderModel>,
    revision: i64,
}

async fn update_reader_model(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let input: ReaderModelInput = body.parse()?;
    if let Some(chosen) = &input.reader_model
        && !crate::reader::served(&app.models(), &chosen.provider, &chosen.model)
    {
        return Err(ApiError::new(
            400,
            "unknown_model",
            format!(
                "{}/{} is not a model this Gateway serves",
                chosen.provider, chosen.model
            ),
        ));
    }
    let setting = store::update_reader_setting(
        &mut app.db.lock(),
        &identity.user,
        input.reader_model.as_ref(),
        input.revision,
    )?;
    app.pots_changed(&identity.user);
    Ok(axum::Json(reader_model_json(&app, &setting)))
}

async fn direct_thread(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let thread = threads::direct(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "thread": thread })))
}

async fn list_threads(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> ApiResult<axum::Json<Value>> {
    let threads = threads::list(&app.db.lock(), &identity.user)?;
    Ok(axum::Json(json!({ "threads": threads })))
}

async fn create_group(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<(axum::http::StatusCode, axum::Json<Value>)> {
    let mut body: Value = body.parse()?;
    let creation = creations::take(&mut body)?;
    let input: threads::GroupInput =
        serde_json::from_value(body).map_err(|_| ApiError::invalid_input())?;
    let thread = {
        let conn = app.db.lock();
        create_group_once(&conn, &identity.user, input, creation.as_deref())?
    };
    app.threads_changed(&identity.user);
    Ok((
        axum::http::StatusCode::CREATED,
        axum::Json(json!({ "thread": thread })),
    ))
}

/// The group, or the one the form made before.
fn create_group_once(
    conn: &Connection,
    owner: &str,
    input: threads::GroupInput,
    creation: Option<&str>,
) -> ApiResult<threads::Thread> {
    let tx = Transaction::new_unchecked(conn, TransactionBehavior::Immediate)?;
    let thread = match creation {
        Some(creation) => match creations::id(&tx, owner, creations::Kind::Group, creation)? {
            creations::Id::Made(id) => return threads::get(&tx, owner, &id),
            creations::Id::New(id) => threads::create_group_as(&tx, owner, input, id)?,
        },
        None => threads::create_group(&tx, owner, input)?,
    };
    tx.commit()?;
    Ok(thread)
}

async fn read_thread(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let thread = threads::get(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "thread": thread })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Page {
    before: Option<i64>,
}

async fn list_messages(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    axum::extract::Query(page): axum::extract::Query<Page>,
) -> ApiResult<axum::Json<Value>> {
    let messages = threads::messages(&app.db.lock(), &identity.user, &id, page.before)?;
    Ok(axum::Json(json!({ "messages": messages })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct NewMessage {
    body: String,
    #[serde(default)]
    mentions: Vec<String>,
    #[serde(default)]
    all: bool,
}

async fn post_message(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<(axum::http::StatusCode, axum::Json<Value>)> {
    let input: NewMessage = body.parse()?;
    let posted = threads::post_user(
        &app.db.lock(),
        &identity.user,
        &id,
        &input.body,
        input.mentions,
        input.all,
        &app.config.timezone,
    )?;
    for pot in &posted.woken {
        super::runtime::kick(&app, &identity.user, pot);
    }
    if !posted.woken.is_empty() {
        app.thread_replies_changed(&identity.user, &posted.message.thread_id);
    }
    app.threads_changed(&identity.user);
    app.causal_roots_changed(&identity.user);
    Ok((
        axum::http::StatusCode::CREATED,
        axum::Json(json!({
            "message": posted.message,
            "woken": posted.woken,
            "refused": posted.refused,
        })),
    ))
}

#[derive(Deserialize)]
struct ApprovalFilter {
    state: Option<String>,
}

async fn list_approvals(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    axum::extract::Query(filter): axum::extract::Query<ApprovalFilter>,
) -> ApiResult<axum::Json<Value>> {
    let state = match filter.state.as_deref() {
        None => None,
        Some(value) => Some(ApprovalState::parse(value).ok_or_else(|| {
            ApiError::new(
                400,
                "invalid_input",
                "state is pending, allowed_once, denied, used or expired",
            )
        })?),
    };
    let approvals = approvals::list(&app.db.lock(), &identity.user, state)?;
    Ok(axum::Json(json!({ "approvals": approvals })))
}

async fn answer_approval(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let input: Answer = body.parse()?;
    let approval = approvals::answer(&mut app.db.lock(), &identity.user, &id, input)?;
    app.approvals_changed(&identity.user);
    app.activity_changed(&identity.user);
    app.causal_roots_changed(&identity.user);
    super::runtime::kick(&app, &identity.user, &approval.pot_id);
    Ok(axum::Json(json!({ "approval": approval })))
}

async fn read_full_message(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((id, message)): Path<(String, String)>,
) -> ApiResult<axum::Json<Value>> {
    let body = threads::full_body(&app.db.lock(), &identity.user, &id, &message)?;
    Ok(axum::Json(json!({ "body": body })))
}

async fn list_activity(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    axum::extract::Query(query): axum::extract::Query<super::activity::Query>,
) -> ApiResult<axum::Json<super::activity::Page>> {
    Ok(axum::Json(super::activity::list(
        &app.db.lock(),
        &identity.user,
        &query,
    )?))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ViewPage {
    before: Option<String>,
}

async fn pot_view(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    axum::extract::Query(page): axum::extract::Query<ViewPage>,
) -> ApiResult<axum::Json<super::view::View>> {
    Ok(axum::Json(super::view::view(
        &app.db.lock(),
        &identity.user,
        &id,
        page.before.as_deref(),
    )?))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct WorkFilter {
    pot_id: Option<String>,
}

async fn list_works(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    axum::extract::Query(filter): axum::extract::Query<WorkFilter>,
) -> ApiResult<axum::Json<Value>> {
    let works = super::work::list(&app.db.lock(), &identity.user, filter.pot_id.as_deref())?;
    Ok(axum::Json(json!({ "works": works })))
}

async fn take_over_work(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let work = super::work::take_over(&app.db.lock(), &identity.user, &id)?;
    app.pots_changed(&identity.user);
    super::runtime::kick(&app, &identity.user, &work.pot_id);
    Ok(axum::Json(json!({ "work": work })))
}

#[derive(Deserialize)]
struct BudgetFilter {
    state: Option<String>,
}

async fn list_budget_requests(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    axum::extract::Query(filter): axum::extract::Query<BudgetFilter>,
) -> ApiResult<axum::Json<Value>> {
    let state = match filter.state.as_deref() {
        None => None,
        Some(value) => Some(RequestState::parse(value).ok_or_else(|| {
            ApiError::new(
                400,
                "invalid_input",
                "state is pending, approved, approved_amount or denied",
            )
        })?),
    };
    let requests = budget::list(&app.db.lock(), &identity.user, state)?;
    Ok(axum::Json(json!({ "budgetRequests": requests })))
}

async fn answer_budget_request(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let input: budget::Answer = body.parse()?;
    let request = budget::answer(&mut app.db.lock(), &identity.user, &id, input)?;
    app.budget_requests_changed(&identity.user);
    app.threads_changed(&identity.user);
    app.activity_changed(&identity.user);
    app.causal_roots_changed(&identity.user);
    super::runtime::kick(&app, &identity.user, &request.pot_id);
    Ok(axum::Json(json!({ "budgetRequest": request })))
}

async fn read_work(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let work = super::work::read(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "work": work })))
}

async fn read_approval(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let approval = approvals::detail(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "approval": approval })))
}

async fn read_budget_request(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let request = budget::read(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "budgetRequest": request })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct NotificationFilter {
    state: Option<String>,
}

async fn list_notifications(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    axum::extract::Query(filter): axum::extract::Query<NotificationFilter>,
) -> ApiResult<axum::Json<Value>> {
    let notifications =
        super::observe::notifications(&app.db.lock(), &identity.user, filter.state.as_deref())?;
    Ok(axum::Json(json!({ "notifications": notifications })))
}

async fn read_notification(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let notification = super::observe::mark_read(&app.db.lock(), &identity.user, &id)?;
    app.notifications_changed(&identity.user);
    Ok(axum::Json(json!({ "notification": notification })))
}

async fn held_items(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let items = super::handover::held(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "items": items })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct HandoverFilter {
    state: Option<String>,
}

async fn list_handovers(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    axum::extract::Query(filter): axum::extract::Query<HandoverFilter>,
) -> ApiResult<axum::Json<Value>> {
    let handovers = super::handover::list(&app.db.lock(), &identity.user, filter.state.as_deref())?;
    Ok(axum::Json(json!({ "handovers": handovers })))
}

async fn create_handover(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<(axum::http::StatusCode, axum::Json<Value>)> {
    let input: super::handover::UserHandover = body.parse()?;
    let (input, origin) = input.split();
    let handover = super::handover::propose_from(
        &app.db.lock(),
        &identity.user,
        input,
        super::handover::ProposedBy::User,
        origin,
    )?;
    app.pots_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok((
        axum::http::StatusCode::CREATED,
        axum::Json(json!({ "handover": handover })),
    ))
}

async fn read_handover(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let handover = super::handover::get(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "handover": handover })))
}

async fn confirm_handover(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    body: ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let Revision { revision } = body.0.parse()?;
    let (handover, kick) =
        super::handover::confirm(&mut app.db.lock(), &identity.user, &id, revision)?;
    app.pots_changed(&identity.user);
    app.activity_changed(&identity.user);
    if handover.thread_id.is_some() {
        app.threads_changed(&identity.user);
    }
    if let Some(pot) = kick {
        super::runtime::kick(&app, &identity.user, &pot);
    }
    Ok(axum::Json(json!({ "handover": handover })))
}

async fn reject_handover(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let handover = super::handover::reject(&app.db.lock(), &identity.user, &id)?;
    app.pots_changed(&identity.user);
    if handover.thread_id.is_some() {
        app.threads_changed(&identity.user);
    }
    Ok(axum::Json(json!({ "handover": handover })))
}

async fn retire_preview(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let plan: super::retire::Plan = body.parse()?;
    Ok(axum::Json(super::retire::preview(
        &app.db.lock(),
        &identity.user,
        &id,
        &plan,
    )?))
}

async fn retire_pot(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let input: super::retire::Retire = body.parse()?;
    let open = super::replies::open_threads(&app.db.lock(), "pot_id", &id);
    let deletes = input.mode == super::retire::Mode::Delete;
    let retired = super::retire::retire(
        &mut app.db.lock(),
        &identity.user,
        &id,
        input,
        identity.device_id.as_deref(),
    )?;
    if deletes {
        let app = app.clone();
        tokio::spawn(async move { crate::trash::halt_waiting(&app).await });
    }
    super::replies::changed_in(&app, &identity.user, &open);
    for pot in &retired.woken {
        super::runtime::kick(&app, &identity.user, pot);
    }
    app.pots_changed(&identity.user);
    app.threads_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok(axum::Json(retired.result))
}

/// What a pot that was removed for good leaves on its nodes goes too.
pub(crate) async fn pot_removed(
    app: &AppState,
    owner: &str,
    pot_id: &str,
    removed: &super::retire::Removed,
) {
    for session in &removed.sessions {
        delete_pot_session(app, owner, session).await;
    }
    if removed.kept_browser_logins {
        super::browser_profiles::kept_changed(app, owner, pot_id, false).await;
    }
    app.pots_changed(owner);
    app.threads_changed(owner);
    app.activity_changed(owner);
}

/// A deleted pot's session goes too; while its Node cannot be reached it stays
/// recorded ([`super::cleanup`]) and is asked for again.
pub(super) async fn delete_pot_session(app: &AppState, owner: &str, session_id: &str) {
    let session = match app.db.lock().get_session(session_id) {
        Ok(session) => session,
        Err(_) => return,
    };
    if let Err(error) = super::cleanup::queue(&app.db.lock(), owner, session_id, None) {
        crate::log::warn_event(
            "pot_session_delete_failed",
            format!("pot session {session_id} was not deleted"),
        )
        .id("session", session_id)
        .code(error.code)
        .emit();
        return;
    }
    // A session no Node made has no files to remove.
    if let (Some(node), Some(remote)) = (&session.node_id, &session.pi_session_id) {
        let answer = app
            .nodes
            .request(
                node,
                pirc_protocol::NodeHttpRequest {
                    method: pirc_protocol::HttpMethod::Delete,
                    url: format!(
                        "/api/sessions/{}",
                        crate::routes::urlencoding_component(remote)
                    ),
                    user: owner.to_owned(),
                    payload: None,
                    body_base64: None,
                    content_type: None,
                },
            )
            .await;
        // Removed now, or the Node has no such session.
        if !answer.is_ok_and(|answer| answer.status < 400 || answer.status == 404) {
            crate::log::warn_event(
                "pot_session_delete_failed",
                format!("pot session {session_id} was not deleted on its node"),
            )
            .id("session", session_id)
            .id("node", node)
            .code("node_request_failed")
            .emit();
            return;
        }
    }
    {
        let conn = app.db.lock();
        let finished = crate::db::atomic(&conn, |conn| {
            app.forget_session_memory(conn, owner, session_id)?;
            conn.finish_session_deletion(session_id)?;
            super::cleanup::forget(conn, session_id)
        });
        if let Err(error) = finished {
            crate::log::warn_event(
                "pot_session_delete_failed",
                format!("pot session {session_id} was not deleted"),
            )
            .id("session", session_id)
            .code(error.code)
            .emit();
        }
    }
    app.events.forget(session_id);
    app.sessions_changed(Some(owner));
    app.threads_changed(owner);
}

async fn read_causal_root(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let root = super::roots::read(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(json!({ "causalRoot": root })))
}

/// The user resumes a suspended root; its queued wakes may deliver again.
async fn resume_causal_root(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let (root, pots) = {
        let conn = app.db.lock();
        let root = super::roots::resume(&conn, &identity.user, &id)?;
        let pots = super::roots::queued_pots(&conn, &id)?;
        (root, pots)
    };
    for pot in &pots {
        super::runtime::kick(&app, &identity.user, pot);
    }
    app.causal_roots_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok(axum::Json(json!({ "causalRoot": root, "kicked": pots })))
}

/// The user stops a root; its queued wakes fail. A pot cannot do either.
async fn stop_causal_root(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let open = super::replies::open_threads(&app.db.lock(), "causal_root", &id);
    let root = super::roots::stop(&app.db.lock(), &identity.user, &id)?;
    super::replies::changed_in(&app, &identity.user, &open);
    app.causal_roots_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok(axum::Json(json!({ "causalRoot": root })))
}

async fn pot_memory(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let notes = super::memory::list(&app.db.lock(), &identity.user, &id)?;
    Ok(axum::Json(
        json!({ "notes": notes, "budget": super::memory::BUDGET }),
    ))
}

/// The user edits a note at the revision they saw; its provenance stays.
async fn edit_pot_memory(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((id, entry)): Path<(String, String)>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let edit: super::memory::Edit = body.parse()?;
    let note = super::memory::edit(&app.db.lock(), &identity.user, &id, &entry, edit)?;
    app.pots_changed(&identity.user);
    Ok(axum::Json(json!({ "note": note })))
}

/// The user promotes a note into the pot's prompt, or ends its promotion
/// (plans/security.md, Step 4). Nothing else promotes a note.
async fn promote_pot_memory(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((id, entry)): Path<(String, String)>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let promotion: super::memory::Promotion = body.parse()?;
    let note = super::memory::promote(&app.db.lock(), &identity.user, &id, &entry, promotion)?;
    app.pots_changed(&identity.user);
    Ok(axum::Json(json!({ "note": note })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ForgetQuery {
    /// The revision the user saw; without it the note is forgotten as it is.
    base_revision: Option<i64>,
}

async fn forget_pot_memory(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((id, entry)): Path<(String, String)>,
    query: Result<axum::extract::Query<ForgetQuery>, axum::extract::rejection::QueryRejection>,
) -> ApiResult<axum::http::StatusCode> {
    let axum::extract::Query(query) = query.map_err(|_| ApiError::invalid_input())?;
    super::memory::forget(
        &app.db.lock(),
        &identity.user,
        &id,
        &entry,
        query.base_revision,
    )?;
    app.pots_changed(&identity.user);
    Ok(axum::http::StatusCode::NO_CONTENT)
}

async fn update_thread(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let patch: threads::GroupPatch = body.parse()?;
    let thread = threads::update_group(&app.db.lock(), &identity.user, &id, patch)?;
    app.threads_changed(&identity.user);
    Ok(axum::Json(json!({ "thread": thread })))
}

async fn delete_thread(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::http::StatusCode> {
    let writing = threads::trash_group(&app.db.lock(), (&identity).into(), &id)?;
    for pot in &writing {
        super::runtime::kick(&app, &identity.user, pot);
    }
    app.threads_changed(&identity.user);
    app.activity_changed(&identity.user);
    Ok(axum::http::StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ReadPosition {
    seq: i64,
}

/// The thread's open and recently settled replies (`pots/replies.rs`).
async fn list_replies(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<axum::Json<Value>> {
    let now = crate::util::now_ms();
    let away = super::runtime::host_away(&app);
    let replies = {
        let conn = app.db.lock();
        let mut replies = super::replies::list(&conn, &identity.user, &id, now)?;
        let models = app.models();
        let zone = app.config.timezone.as_str();
        super::replies::explain_waiting(&conn, &mut replies, away, now, |pot| {
            Ok(
                super::runtime::short_of_budget(&conn, &identity.user, pot, zone, Some(&models))?
                    .is_some(),
            )
        })?;
        super::replies::explain_asking(&conn, &mut replies, |session| {
            super::questions::waiting(&app, session) > 0
        })?;
        replies
    };
    Ok(axum::Json(json!({ "replies": replies, "now": now })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct StopReply {
    version: i64,
}

/// Take back a message that still waits for a pot.
async fn take_back(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((thread, message)): Path<(String, String)>,
) -> ApiResult<axum::Json<Value>> {
    let removed = super::threads::take_back(&app.db.lock(), &identity.user, &thread, &message)?;
    app.thread_replies_changed(&identity.user, &thread);
    app.threads_changed(&identity.user);
    Ok(axum::Json(json!({ "removed": removed })))
}

/// Stop one reply of a direct thread (`pots/replies.rs`, `stop`).
async fn stop_reply(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((thread, reply)): Path<(String, String)>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let StopReply { version } = body.parse()?;
    let (found, result, send) =
        super::replies::stop(&app.db.lock(), &identity.user, &thread, &reply, version)?;
    app.thread_replies_changed(&identity.user, &thread);
    if result == super::replies::StopResult::Stopped {
        app.threads_changed(&identity.user);
    }
    // The session's stop is sent, and the round settled, by the one look at
    // the pot that decides a round's end.
    let reply = if send {
        if let Err(error) = super::runtime::check(&app, &identity.user, &found.pot_id).await {
            crate::log::warn_event("pot_failed", format!("pot {}: a step failed", found.pot_id))
                .id("pot", &found.pot_id)
                .code(error.code)
                .emit();
        }
        super::replies::get(&app.db.lock(), &identity.user, &thread, &reply)?
    } else {
        found
    };
    let result = match reply.phase.as_str() {
        "stopping" => super::replies::StopResult::Stopping,
        "stopped" => super::replies::StopResult::Stopped,
        // It joined the round in flight and is stopped once the session has it.
        "received" => result,
        _ => super::replies::StopResult::TooLate,
    };
    Ok(axum::Json(
        json!({ "reply": reply, "result": result, "now": crate::util::now_ms() }),
    ))
}

async fn read_thread_now(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<axum::Json<Value>> {
    let ReadPosition { seq } = body.parse()?;
    let (moved, thread) = {
        let conn = app.db.lock();
        let before = threads::get(&conn, &identity.user, &id)?.unread;
        let thread = threads::mark_read(&conn, &identity.user, &id, seq)?;
        (thread.unread != before, thread)
    };
    // The owner's other devices show the thread as read.
    if moved {
        app.threads_changed(&identity.user);
    }
    Ok(axum::Json(json!({ "thread": thread })))
}
