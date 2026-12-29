//! The update plan (M10 step 6a), through the coordinator's control socket.
//! The coordinator (the updater on the Gateway host) prepares and owns the
//! plan; the Gateway shows it, opens the bound grant for it (6b) and, once
//! the owner's grant is spent, passes the consent on (P37). The Gateway
//! never holds the Docker socket and sends the updater nothing but a
//! version to prepare and the plan it approves.
//!
//! The Gateway parses every plan the updater sends and computes its digest
//! itself: the summary the owner approves is written from that parsed plan,
//! and a plan whose digest does not match what the updater sent is refused.
//!
//! Once consented, the plan drains through the Gateway's fence
//! ([`super::drain`]); the Gateway swaps nothing itself.

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use axum::Router;
use axum::extract::{Extension, State};
use axum::response::Response as HttpResponse;
use axum::routing::{get, post};
use pirc_release_info::Timestamp;
use pirc_update_plan::socket::{
    Choice, ConsentRequest, Failure, MAX_EXTRA_MINUTES, MAX_LINE_BYTES, Op, Overrun, PlanView,
    Request, Response, Status, WHEN_IDLE_MAX_SECONDS,
};
use pirc_update_plan::{Action, Consent, Install, NativeMode, Plan, State as PlanState};
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixStream;

use crate::app::{App, AppState, ReqBody};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult, json_response};
use crate::http::ok;
use crate::management::{BindingKind, BoundObject, ObjectDigest};

#[cfg(test)]
mod tests;

/// Connecting, and a request other than **prepare**, take at most this long.
const SHORT: Duration = Duration::from_secs(10);
/// **Prepare** reads the release on GitHub before it answers.
const PREPARE: Duration = Duration::from_secs(120);
/// A consent the updater answered `busy` to (the install lock was held a
/// moment) is sent again this often, after the grant was spent.
const BUSY_RETRIES: u32 = 5;
const BUSY_PAUSE: Duration = Duration::from_secs(1);

/// Where the coordinator listens (`App::slots`; tests replace it).
pub struct UpdaterSocket {
    pub path: Option<PathBuf>,
}

fn socket(app: &App) -> Arc<UpdaterSocket> {
    app.slots.get_or_init(|| UpdaterSocket {
        path: app.config.updater_socket.clone(),
    })
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/updates/plan", get(read).post(prepare))
        .route("/api/updates/plan/approval", post(approval))
        .route("/api/updates/plan/consent", post(consent))
        .route("/api/updates/plan/browser-consent", post(browser_consent))
        .route("/api/updates/plan/cancel", post(cancel))
        .route("/api/updates/plan/renew", post(renew))
}

fn unavailable() -> ApiError {
    ApiError::new(
        503,
        "updater_unavailable",
        "The updater cannot be reached; updates are manual on this installation",
    )
}

fn bad_answer(problem: &str) -> ApiError {
    crate::log::error_event(
        "updater_failed",
        format!("the updater's answer was refused: {problem}"),
    )
    .emit();
    ApiError::new(
        502,
        "updater_error",
        "The updater sent an answer that is not valid",
    )
}

/// One request over the socket and the answer's line; none when the
/// updater cannot be reached in time.
pub(super) async fn exchange(path: &Path, op: Op, limit: Duration) -> Option<Vec<u8>> {
    let exchange = async {
        let mut stream = UnixStream::connect(path).await.ok()?;
        let mut line = serde_json::to_vec(&Request::new(op)).ok()?;
        line.push(b'\n');
        stream.write_all(&line).await.ok()?;
        let mut answer = Vec::new();
        BufReader::new(stream)
            .take(MAX_LINE_BYTES as u64 + 1)
            .read_until(b'\n', &mut answer)
            .await
            .ok()?;
        Some(answer)
    };
    tokio::time::timeout(limit, exchange).await.ok().flatten()
}

/// The answer's line read, or why not.
pub(super) fn answer_of(answer: &[u8]) -> Result<Response, String> {
    if answer.len() > MAX_LINE_BYTES {
        return Err("too long".to_owned());
    }
    serde_json::from_slice(answer).map_err(|error| error.to_string())
}

/// One request over the socket and its answer.
async fn ask(path: &Path, op: Op, limit: Duration) -> ApiResult<Response> {
    let answer = exchange(path, op, limit).await.ok_or_else(unavailable)?;
    let response = answer_of(&answer).map_err(|problem| bad_answer(&problem))?;
    match response.error {
        Some(failure) => Err(refusal(failure)),
        None => Ok(response),
    }
}

/// [`ask`] for the drain's watch, which asks every few seconds: a problem
/// comes back as text for the caller to log once, never logged here.
pub(super) async fn ask_quietly(app: &App, op: Op) -> Result<Response, String> {
    let path = socket_path(app).ok_or("no updater is configured")?;
    let answer = exchange(&path, op, SHORT)
        .await
        .ok_or("the updater cannot be reached")?;
    let response =
        answer_of(&answer).map_err(|problem| format!("the updater's answer: {problem}"))?;
    match response.error {
        Some(failure) => Err(format!(
            "the updater refused ({}): {:?}",
            failure.code, failure.message
        )),
        None => Ok(response),
    }
}

/// The updater's refusal as an API error. The message is the updater's own
/// for a refusal the owner can act on; an internal failure is logged and
/// not shown, as its text can name paths on the host.
fn refusal(failure: Failure) -> ApiError {
    let (status, code) = match failure.code.as_str() {
        Failure::INVALID => (400, "invalid_input"),
        Failure::BUSY => (409, "updater_busy"),
        Failure::NOT_FOUND => (404, "not_found"),
        Failure::CONFLICT => (409, "conflict"),
        Failure::REFUSED => (422, "update_refused"),
        Failure::PROTOCOL => {
            crate::log::error_event(
                "updater_failed",
                format!("the updater speaks another protocol: {}", failure.message),
            )
            .code(&failure.code)
            .emit();
            (502, "updater_protocol")
        }
        _ => {
            crate::log::error_event(
                "updater_failed",
                format!("the updater failed ({})", failure.code),
            )
            .code(&failure.code)
            .emit();
            return ApiError::new(502, "updater_error", "The updater could not do this");
        }
    };
    ApiError::new(status, code, failure.message)
}

async fn ask_app(app: &App, op: Op, limit: Duration) -> ApiResult<Response> {
    let path = socket_path(app).ok_or_else(unavailable)?;
    ask(&path, op, limit).await
}

pub(super) fn socket_path(app: &App) -> Option<PathBuf> {
    socket(app).path.clone()
}

/// A plan the updater sent, parsed and digested by the Gateway.
pub struct CheckedPlan {
    pub plan: Plan,
    pub digest: ObjectDigest,
    view: PlanView,
}

impl CheckedPlan {
    fn from_view(view: PlanView) -> ApiResult<Self> {
        let plan = Plan::from_value(view.plan.clone()).map_err(|problem| bad_answer(&problem))?;
        let digest = ObjectDigest::of_json(
            &serde_json::to_value(&plan)
                .map_err(|error| bad_answer(&format!("the plan does not serialize: {error}")))?,
        );
        if digest.as_str() != plan.digest().0 || digest.as_str() != view.digest {
            return Err(bad_answer("the plan does not match its digest"));
        }
        Ok(Self { plan, digest, view })
    }

    /// What a client sees: the plan, its digest, its state and the summary
    /// the owner approves.
    fn document(&self) -> Value {
        let view = &self.view;
        json!({
            "plan": self.plan,
            "digest": self.digest.as_str(),
            "state": view.state,
            "updatedAt": view.updated_at,
            "note": view.note,
            "waitingUntil": view.waiting_until,
            "expiresAt": view.expires_at,
            "consent": view.consent,
            "drain": view.drain,
            "summary": summary(&self.plan),
        })
    }

    /// The plan is the active one, `ready`, with this ID and digest, and was
    /// prepared for a bound grant (a run by hand takes no consent).
    fn ready(&self, id: &str, digest: &str) -> ApiResult<()> {
        if self.plan.id != id || self.digest.as_str() != digest {
            return Err(ApiError::new(
                409,
                "conflict",
                "The update plan has changed; review it again",
            ));
        }
        if self.view.state != PlanState::Ready {
            return Err(ApiError::new(
                409,
                "conflict",
                format!("The update plan is {}, not ready", self.view.state),
            ));
        }
        if self.plan.consent != Consent::BoundGrant {
            return Err(ApiError::new(
                409,
                "conflict",
                "This update plan was started by hand and takes no approval",
            ));
        }
        Ok(())
    }

    /// What the updater would refuse in a consent, checked before the grant
    /// is spent, so a choice the owner cannot make does not cost an
    /// approval. The updater checks all of it again on its own clock.
    fn check_consent(&self, choices: &Choices, now: i64) -> ApiResult<()> {
        let body = choices;
        let refused = |message: &str| Err(ApiError::new(422, "update_refused", message));
        let time = |text: &Option<String>| {
            text.as_deref()
                .and_then(|text| Timestamp::parse(text).ok())
                .map(Timestamp::unix)
        };
        if time(&self.view.expires_at).is_some_and(|expires| now > expires) {
            return refused("The update plan expired; prepare it again");
        }
        if let Overrun::Wait { extra_minutes } = body.overrun
            && !(1..=MAX_EXTRA_MINUTES).contains(&extra_minutes)
        {
            return Err(ApiError::invalid_input());
        }
        match body.choice {
            Choice::Now if body.deadline.is_some() => Err(ApiError::invalid_input()),
            Choice::Now => Ok(()),
            Choice::WhenIdle => {
                match time(&self.view.waiting_until) {
                    Some(until) if now >= until => {}
                    _ => {
                        return refused(
                            "The release is in its waiting period: only Update now is possible",
                        );
                    }
                }
                match &body.deadline {
                    None => Ok(()),
                    Some(text) => match Timestamp::parse(text) {
                        Ok(deadline)
                            if deadline.unix() > now
                                && deadline.unix() <= now + WHEN_IDLE_MAX_SECONDS =>
                        {
                            Ok(())
                        }
                        _ => Err(ApiError::invalid_input()),
                    },
                }
            }
        }
    }
}

/// A plan ID as the updater makes them: `upd_` and 32 lower-case hex digits.
fn valid_plan_id(id: &str) -> bool {
    id.strip_prefix("upd_").is_some_and(|hex| {
        hex.len() == 32
            && hex
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    })
}

impl BoundObject for CheckedPlan {
    fn binding_kind(&self) -> BindingKind {
        BindingKind::UpdatePlan
    }

    fn digest(&self) -> ObjectDigest {
        self.digest.clone()
    }

    fn display_summary(&self) -> String {
        summary(&self.plan)
    }
}

/// The text the approval screen shows, written from the parsed plan.
fn summary(plan: &Plan) -> String {
    let mut lines = vec![match plan.action {
        Action::Update => format!(
            "Update pirc from {} to {}.",
            plan.from_version, plan.to_version
        ),
        Action::Rollback => format!(
            "Return pirc from {} to {}.",
            plan.from_version, plan.to_version
        ),
    }];
    match &plan.install {
        Install::Compose { project, dir } => {
            lines.push(format!("Docker Compose project {project} in {dir}."));
        }
        Install::Native {
            mode,
            root,
            platform,
            services,
        } => {
            let who = match mode {
                NativeMode::User => "run by the user who runs pirc",
                NativeMode::System => "run by the pirc-updater account",
            };
            lines.push(format!("Native install in {root} ({platform}), {who}."));
            let names: Vec<&str> = services
                .iter()
                .map(|service| service.name.as_str())
                .collect();
            lines.push(format!("Services restarted: {}.", names.join(", ")));
        }
    }
    if let Some(release) = &plan.release {
        lines.push(format!(
            "Release {}, published {}.",
            release.tag, release.published_at
        ));
    }
    for change in &plan.changes {
        lines.push(format!("{}: {}", change.component, change.to));
    }
    lines.push(format!("Plan {}", plan.id));
    lines.join("\n")
}

fn checked(view: Option<PlanView>) -> ApiResult<Option<CheckedPlan>> {
    view.map(CheckedPlan::from_view).transpose()
}

/// The active plan, which must exist.
async fn active(app: &App) -> ApiResult<CheckedPlan> {
    let status = ask_app(app, Op::Status {}, SHORT)
        .await?
        .status
        .ok_or_else(|| bad_answer("no status"))?;
    checked(status.active)?.ok_or_else(|| ApiError::not_found("No update plan is active"))
}

fn plan_answer(response: Response) -> ApiResult<Value> {
    let view = response.plan.ok_or_else(|| bad_answer("no plan"))?;
    Ok(json!({ "plan": CheckedPlan::from_view(view)?.document() }))
}

fn device_of(identity: &Identity) -> ApiResult<&str> {
    identity
        .device_id
        .as_deref()
        .ok_or_else(|| ApiError::new(403, "forbidden", "A paired device is required"))
}

/// `GET /api/updates/plan`: whether an updater answers, its active plan and
/// the last one.
async fn read(
    State(app): State<AppState>,
    Extension(_): Extension<Identity>,
) -> ApiResult<HttpResponse> {
    // Whether the drain fence is up, which an unreachable updater leaves up.
    let fenced = super::drain::fenced(&app.db.lock())?;
    if socket(&app).path.is_none() {
        return Ok(ok(
            json!({ "available": false, "reason": "no_updater", "draining": fenced }),
        ));
    }
    let status: Status = match ask_app(&app, Op::Status {}, SHORT).await {
        Ok(response) => response.status.ok_or_else(|| bad_answer("no status"))?,
        Err(error) if error.code == "updater_unavailable" => {
            return Ok(ok(
                json!({ "available": false, "reason": "unreachable", "draining": fenced }),
            ));
        }
        Err(error) => return Err(error),
    };
    super::holding::apply_hosts(&app, &status.hosts).map_err(|problem| {
        crate::log::warn_event("update_drain_problem", problem).emit();
        ApiError::internal()
    })?;
    super::holding::note(&app, |seen| {
        seen.restarts_node = status.restarts.iter().any(|role| role == "node");
        seen.root = status.root.clone();
    });
    let active = checked(status.active)?;
    // An earlier plan this Gateway cannot read (a newer updater wrote it) is
    // not shown; it never holds up the active one.
    let last = checked(status.last).unwrap_or(None);
    Ok(ok(json!({
        "available": true,
        "updaterVersion": status.version,
        "active": active.as_ref().map(CheckedPlan::document),
        "last": last.as_ref().map(CheckedPlan::document),
        "draining": fenced,
        "hosts": status.hosts,
        "waitingFor": super::holding::seen(&app).waiting_for,
        "notBackedUp": status.unsaved,
    })))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PrepareBody {
    version: String,
}

/// `POST /api/updates/plan`: the coordinator checks the release itself and
/// downloads it; the plan is `ready` once that is done (P44). Pre-releases
/// follow the Gateway's **Also offer pre-releases** setting (P52).
async fn prepare(
    State(app): State<AppState>,
    Extension(_): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<HttpResponse> {
    let body: PrepareBody = body.parse()?;
    if body.version.is_empty() || body.version.len() > 64 {
        return Err(ApiError::invalid_input());
    }
    socket_path(&app).ok_or_else(unavailable)?;
    super::nodes_left::check(&app, &body.version)?;
    let prereleases = super::store::settings(&app.db.lock())?.also_offer_prereleases;
    let response = ask_app(
        &app,
        Op::Prepare {
            version: body.version,
            prereleases,
        },
        PREPARE,
    )
    .await?;
    app.updates_changed();
    Ok(json_response(202, &plan_answer(response)?))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct ApprovalBody {
    plan_id: String,
    digest: String,
    challenge: String,
    #[serde(default)]
    replace: bool,
}

/// `POST /api/updates/plan/approval`: opens the management request bound to
/// the ready plan, for the owner to approve in the browser (6b).
async fn approval(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<HttpResponse> {
    let device_id = device_of(&identity)?;
    let body: ApprovalBody = body.parse()?;
    let plan = active(&app).await?;
    plan.ready(&body.plan_id, &body.digest)?;
    let created = app.management.create_bound(
        &identity.user,
        device_id,
        &body.challenge,
        &plan,
        body.replace,
    )?;
    Ok(json_response(
        201,
        &serde_json::to_value(&created).map_err(|_| ApiError::internal())?,
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct ConsentBody {
    plan_id: String,
    digest: String,
    /// The bound grant the device claimed for this plan.
    grant: String,
    choice: Choice,
    #[serde(default)]
    deadline: Option<String>,
    overrun: Overrun,
}

/// What the owner chose for an approved plan.
struct Choices {
    choice: Choice,
    deadline: Option<String>,
    overrun: Overrun,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct BrowserConsentBody {
    plan_id: String,
    digest: String,
    /// The plan's target version, as the owner confirmed it.
    confirm_version: String,
    choice: Choice,
    #[serde(default)]
    deadline: Option<String>,
    overrun: Overrun,
}

/// `POST /api/updates/plan/consent`: spends the bound grant on the ready
/// plan and passes the owner's choice to the coordinator, which accepts it
/// once. A grant spent on a plan the updater then refuses (it expired in
/// between) is gone: the owner approves again.
async fn consent(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<HttpResponse> {
    let device_id = device_of(&identity)?;
    let body: ConsentBody = body.parse()?;
    let choices = Choices {
        choice: body.choice,
        deadline: body.deadline,
        overrun: body.overrun,
    };
    let plan = active(&app).await?;
    plan.ready(&body.plan_id, &body.digest)?;
    plan.check_consent(&choices, crate::util::now_ms().div_euclid(1000))?;
    // Nodes may have been registered since the plan was prepared; checked
    // before the grant is spent.
    super::nodes_left::check(&app, &plan.plan.to_version)?;
    app.management
        .redeem_bound(&identity.user, device_id, &body.grant, &plan)?;
    send_consent(&app, &plan, choices).await
}

/// `POST /api/updates/plan/browser-consent`: the owner's consent from the
/// browser itself, for an owner with no paired device (P37: "the equivalent
/// forward-auth confirmation"). Only a forward-auth identity, with the
/// allowed-Origin checks every browser change has, never a device. All names
/// in `PIRC_ALLOWED_USERS` are the one owner: while any of them has a paired
/// device it is refused, and the device's bound grant is the only way (the
/// owner's choice). The request names the plan's
/// digest and repeats its target version, which the Web app asks the owner
/// to confirm. The checks are those of [`consent`] but for the grant.
async fn browser_consent(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<HttpResponse> {
    if identity.device_id.is_some() {
        return Err(ApiError::new(
            403,
            "forbidden",
            "A browser identity is required",
        ));
    }
    if app.devices.any(&app.config.auth.allowed_users)? {
        return Err(ApiError::new(
            409,
            "conflict",
            "You have a paired device: approve the update there",
        ));
    }
    let body: BrowserConsentBody = body.parse()?;
    let choices = Choices {
        choice: body.choice,
        deadline: body.deadline,
        overrun: body.overrun,
    };
    let plan = active(&app).await?;
    plan.ready(&body.plan_id, &body.digest)?;
    if body.confirm_version != plan.plan.to_version {
        return Err(ApiError::new(
            409,
            "conflict",
            "The confirmed version is not the plan's",
        ));
    }
    plan.check_consent(&choices, crate::util::now_ms().div_euclid(1000))?;
    super::nodes_left::check(&app, &plan.plan.to_version)?;
    send_consent(&app, &plan, choices).await
}

/// Passes the owner's choice on, sending it again while the updater answers
/// busy.
async fn send_consent(app: &App, plan: &CheckedPlan, choices: Choices) -> ApiResult<HttpResponse> {
    let request = Op::Consent(ConsentRequest {
        plan: plan.plan.id.clone(),
        digest: plan.digest.as_str().to_owned(),
        choice: choices.choice,
        deadline: choices.deadline,
        overrun: choices.overrun,
    });
    let mut tries = 0;
    let response = loop {
        match ask_app(app, request.clone(), SHORT).await {
            Err(error) if error.code == "updater_busy" && tries < BUSY_RETRIES => {
                tries += 1;
                tokio::time::sleep(BUSY_PAUSE).await;
            }
            answer => break answer?,
        }
    };
    // **Update now** drains at once: the watch looks without waiting.
    super::drain::wake(app);
    app.updates_changed();
    Ok(ok(plan_answer(response)?))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct CancelBody {
    plan_id: String,
}

/// `POST /api/updates/plan/cancel`: **Not now**, or a cancel before backing
/// up (a draining plan too). Ending an update needs no grant.
async fn cancel(
    State(app): State<AppState>,
    Extension(_): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<HttpResponse> {
    let body: CancelBody = body.parse()?;
    if !valid_plan_id(&body.plan_id) {
        return Err(ApiError::invalid_input());
    }
    let response = ask_app(&app, Op::Cancel { plan: body.plan_id }, SHORT).await?;
    app.updates_changed();
    Ok(ok(plan_answer(response)?))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct RenewBody {
    plan_id: String,
    digest: String,
}

/// `POST /api/updates/plan/renew`: the last plan expired before it started,
/// and the owner approves the same plan again (P37). The updater checks the
/// release again and that the images are still pulled, then the plan is
/// `ready` and is approved and consented as a new one. Like preparing, this
/// needs no grant: it changes nothing until the owner consents.
async fn renew(
    State(app): State<AppState>,
    Extension(_): Extension<Identity>,
    ReqBody(body): ReqBody,
) -> ApiResult<HttpResponse> {
    let body: RenewBody = body.parse()?;
    if !valid_plan_id(&body.plan_id)
        || body.digest.len() != 64
        || !body.digest.bytes().all(|b| b.is_ascii_hexdigit())
    {
        return Err(ApiError::invalid_input());
    }
    let response = ask_app(
        &app,
        Op::Renew {
            plan: body.plan_id,
            digest: body.digest,
        },
        PREPARE,
    )
    .await?;
    app.updates_changed();
    Ok(ok(plan_answer(response)?))
}
