//! Pairing v2 (plans/roadmap.md M8 step 0.1): the app asks first, bound to a
//! challenge only it can answer. A browser approves the request, which binds
//! it to that user and shows a 6-digit confirmation code; the app claims a
//! device token with its verifier and that code.
//!
//! Requests live in the management request store, in memory: a restart ends
//! every open pairing request. The token is a `pirc_dev_` device token
//! (`devices.rs`), with its limits.
//!
//! The open requests are shared fairly between the sources they come from,
//! as the proxy states them (`PIRC_CLIENT_ADDRESS_HEADER`); see
//! [`make_room`].

use std::cmp::Reverse;
use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr};

use axum::Router;
use axum::extract::{Extension, Path, State};
use axum::response::Response;
use axum::routing::{get, post};
use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use serde::{Deserialize, Serialize};
use serde_json::json;
use subtle::ConstantTimeEq;

use super::{
    GrantState, ManagementRequest, ManagementRequestStatus, NativeManagementGrants, PairingTerms,
    RequestKind, TERMINAL_RETENTION_MS, body_value, valid_hex_sha256, valid_verifier,
};
use crate::app::{AppState, ReqBody};
use crate::auth::{ClientAddress, Identity};
use crate::devices::{DeviceSummary, token_from};
use crate::error::{ApiError, ApiResult, json_response};
use crate::http::ok;
use crate::util::{random_bytes, sha256_hex};

/// How long a pairing request waits for its approval and claim.
pub const PAIRING_REQUEST_TTL_MS: i64 = 10 * 60_000;
/// Open (pending or approved) pairing requests at one time.
pub const MAX_OPEN_PAIRING_REQUESTS: usize = 20;
/// Of those, at most this many from one source: an IPv4 address or an IPv6
/// /64. Requests of unknown source have no limit of their own.
pub const MAX_OPEN_PAIRING_REQUESTS_PER_SOURCE: usize = 8;
/// Ended pairing requests that are kept, so that their app or page learns how
/// they ended; past this the oldest are forgotten early.
const MAX_ENDED_PAIRING_REQUESTS: usize = 100;
/// Wrong confirmation codes that end a request.
pub const MAX_WRONG_CODES: u32 = 5;
/// How long after a claim the same claim is answered again, for an app whose
/// answer was lost on the way.
pub const PAIRING_REPEAT_MS: i64 = 60_000;
const MAX_PLATFORM: usize = 20;

/// The pairing part of a stored request.
#[derive(Clone)]
pub(super) struct Pairing {
    /// The browser user who approved or denied it; none while it waits.
    owner: Option<String>,
    platform: String,
    /// The confirmation code, set by the approval and cleared when the
    /// request ends.
    pub(super) code: String,
    wrong_codes: u32,
    /// Where the request came from, when the proxy told it. Kept in memory
    /// with the request only, and never logged.
    address: Option<IpAddr>,
    /// The order of creation.
    sequence: u64,
    /// A signed-in browser read it while it waited: it keeps its place.
    viewed: bool,
    /// Its place went to a newer request.
    replaced: bool,
    /// Set by the claim that paired, for [`PAIRING_REPEAT_MS`].
    claimed: Option<Box<Claimed>>,
}

/// What it takes to answer a claim a second time. Neither the token nor the
/// verifier is kept: the token is made again from the verifier the repeat
/// brings and the salt.
#[derive(Clone)]
struct Claimed {
    at: i64,
    owner: String,
    device: DeviceSummary,
    salt: [u8; 32],
    challenge: String,
    code_hash: String,
}

/// What the open requests are shared between.
#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum Source {
    Unknown,
    V4(Ipv4Addr),
    /// The /64 prefix of an IPv6 address.
    V6(u64),
}

impl Source {
    fn of(address: Option<IpAddr>) -> Self {
        match address.map(pirc_config::canonical_address) {
            None => Self::Unknown,
            Some(IpAddr::V4(address)) => Self::V4(address),
            Some(IpAddr::V6(address)) => Self::V6((u128::from(address) >> 64) as u64),
        }
    }
}

/// What the browser's approval page shows.
#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingApprovalView {
    pub id: String,
    pub status: ManagementRequestStatus,
    pub expires_at: i64,
    pub server_now: i64,
    pub device_name: String,
    pub platform: String,
    /// How long the paired device lives.
    pub pairing: PairingTerms,
    /// When the app asked.
    pub created_at: i64,
    /// The address it asked from; absent when the proxy did not tell it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source_address: Option<String>,
    /// Its place went to a newer request (`status` is `expired`).
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub replaced: bool,
    /// The confirmation code, only for the user who approved it and only
    /// while the app can still claim.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub code: Option<String>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingCreated {
    pub id: String,
    pub expires_at: i64,
    pub server_now: i64,
    /// Where a browser opens the approval page.
    pub approve_path: String,
}

/// The outcome of a claim that did not fail.
#[derive(Debug)]
pub enum PairingClaim {
    /// Not approved yet, or approved and waiting for the code.
    Waiting {
        status: ManagementRequestStatus,
        expires_at: i64,
        server_now: i64,
    },
    /// The new device and its token. Shown once, and again only to the same
    /// claim within [`PAIRING_REPEAT_MS`].
    Paired {
        owner: String,
        device: DeviceSummary,
        token: String,
    },
}

fn ended() -> ApiError {
    ApiError::new(
        410,
        "pairing_ended",
        "This pairing request was denied, expired or ended",
    )
}

fn pairing_not_found() -> ApiError {
    ApiError::not_found("Pairing request not found")
}

/// `404`, which an app that does not know the code takes for a request that is
/// over, and offers to start again.
fn replaced() -> ApiError {
    ApiError::new(
        404,
        "pairing_replaced",
        "A newer pairing request took this one's place; start again",
    )
}

fn too_many() -> ApiError {
    ApiError::new(
        429,
        "too_many_requests",
        "Too many pairing requests are open; try again in a few minutes",
    )
}

/// Makes sure a new request from `source` has a place. A known source has a
/// limit of its own. When all places are taken, the new request takes the
/// place of the oldest waiting one of the source that holds most, if its own
/// source holds none or at least two fewer. An approved request and one that a
/// browser has read keep their places, and a request of unknown source takes
/// nobody's.
fn make_room(state: &mut GrantState, source: Source, stamp: i64) -> ApiResult<()> {
    let open: Vec<(&str, Source, &Pairing, ManagementRequestStatus)> = state
        .requests
        .values()
        .filter(|request| request.is_open())
        .filter_map(|request| {
            let pairing = request.pairing()?;
            let source = Source::of(pairing.address);
            Some((request.id.as_str(), source, pairing, request.status))
        })
        .collect();
    let mut held: HashMap<Source, usize> = HashMap::new();
    for (_, holder, _, _) in &open {
        *held.entry(*holder).or_default() += 1;
    }
    let own = held.get(&source).copied().unwrap_or(0);
    if source != Source::Unknown && own >= MAX_OPEN_PAIRING_REQUESTS_PER_SOURCE {
        return Err(too_many());
    }
    if open.len() < MAX_OPEN_PAIRING_REQUESTS {
        return Ok(());
    }
    if source == Source::Unknown {
        return Err(too_many());
    }
    let oldest_of_largest = open
        .iter()
        .filter(|(_, _, pairing, status)| {
            *status == ManagementRequestStatus::Pending && !pairing.viewed
        })
        .max_by_key(|(_, holder, pairing, _)| (held[holder], Reverse(pairing.sequence)));
    let id = match oldest_of_largest {
        Some((id, holder, _, _)) if own == 0 || held[holder] >= own + 2 => (*id).to_owned(),
        _ => return Err(too_many()),
    };
    NativeManagementGrants::finish(state, &id, ManagementRequestStatus::Expired, stamp);
    if let Some(pairing) = state
        .requests
        .get_mut(&id)
        .and_then(ManagementRequest::pairing_mut)
    {
        pairing.replaced = true;
    }
    Ok(())
}

/// Bounds the ended pairing requests: with the open ones, pairing holds a
/// fixed number of records however often it is asked.
fn forget_ended(state: &mut GrantState) {
    let mut ended: Vec<(i64, u64, String)> = state
        .requests
        .values()
        .filter(|request| !request.is_open())
        .filter_map(|request| {
            let sequence = request.pairing()?.sequence;
            Some((request.cleanup_at, sequence, request.id.clone()))
        })
        .collect();
    let excess = ended.len().saturating_sub(MAX_ENDED_PAIRING_REQUESTS);
    ended.sort_unstable();
    for (_, _, id) in ended.into_iter().take(excess) {
        state.requests.remove(&id);
    }
}

/// Six digits, uniform: values at or above the largest multiple of 10^6
/// below 2^32 are drawn again.
fn new_code() -> String {
    const LIMIT: u32 = 4_294_000_000;
    loop {
        let value = u32::from_le_bytes(random_bytes::<4>());
        if value < LIMIT {
            return format!("{:06}", value % 1_000_000);
        }
    }
}

fn valid_code(code: &str) -> bool {
    code.len() == 6 && code.bytes().all(|byte| byte.is_ascii_digit())
}

/// Unicode format characters (category Cf): soft hyphen, bidi marks and
/// overrides, zero-width characters, invisible operators, tags and the like.
fn is_format(c: char) -> bool {
    matches!(
        u32::from(c),
        0x00AD
            | 0x0600..=0x0605
            | 0x061C
            | 0x06DD
            | 0x070F
            | 0x0890..=0x0891
            | 0x08E2
            | 0x180E
            | 0x200B..=0x200F
            | 0x202A..=0x202E
            | 0x2060..=0x2064
            | 0x2066..=0x206F
            | 0xFEFF
            | 0xFFF9..=0xFFFB
            | 0x110BD
            | 0x110CD
            | 0x13430..=0x1343F
            | 0x1BCA0..=0x1BCA3
            | 0x1D173..=0x1D17A
            | 0xE0001
            | 0xE0020..=0xE007F
    )
}

/// A device name from a caller with no identity: 1 to 100 UTF-16 units after
/// trimming, with no control or format characters (the browser shows it on
/// the approval page, and a bidi override could disguise it).
pub(super) fn checked_device_name(name: &str) -> Option<&str> {
    let name = name.trim_matches(pirc_config::text::is_space);
    ((1..=100).contains(&name.encode_utf16().count())
        && !name.chars().any(|c| c.is_control() || is_format(c)))
    .then_some(name)
}

fn valid_platform(platform: &str) -> bool {
    (1..=MAX_PLATFORM).contains(&platform.len())
        && platform
            .bytes()
            .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'-')
}

fn browser_only(device_id: Option<&str>) -> ApiResult<()> {
    if device_id.is_some() {
        return Err(ApiError::new(
            403,
            "forbidden",
            "A browser identity is required",
        ));
    }
    Ok(())
}

impl ManagementRequest {
    fn pairing(&self) -> Option<&Pairing> {
        match &self.kind {
            RequestKind::Pairing(pairing) => Some(pairing),
            RequestKind::Management => None,
        }
    }

    fn pairing_mut(&mut self) -> Option<&mut Pairing> {
        match &mut self.kind {
            RequestKind::Pairing(pairing) => Some(pairing),
            RequestKind::Management => None,
        }
    }

    /// Pending or approved.
    fn is_open(&self) -> bool {
        matches!(
            self.status,
            ManagementRequestStatus::Pending | ManagementRequestStatus::Approved
        )
    }

    fn approval_view(&self, stamp: i64, terms: PairingTerms, user: &str) -> PairingApprovalView {
        let pairing = self.pairing();
        let code = pairing
            .filter(|pairing| {
                self.status == ManagementRequestStatus::Approved
                    && pairing.owner.as_deref() == Some(user)
                    && !pairing.code.is_empty()
            })
            .map(|pairing| pairing.code.clone());
        PairingApprovalView {
            id: self.id.clone(),
            status: self.status,
            expires_at: self.request_expires_at,
            server_now: stamp,
            device_name: self.device_name.clone(),
            platform: pairing
                .map(|pairing| pairing.platform.clone())
                .unwrap_or_default(),
            pairing: terms,
            created_at: self.created_at,
            source_address: pairing
                .and_then(|pairing| pairing.address)
                .map(|address| address.to_string()),
            replaced: pairing.is_some_and(|pairing| pairing.replaced),
            code,
        }
    }
}

impl NativeManagementGrants {
    /// Start a pairing request. Needs no identity: the caller has no token yet.
    /// `address` is where the proxy says it came from.
    pub fn create_pairing(
        &self,
        device_name: &str,
        platform: &str,
        challenge: &str,
        address: Option<IpAddr>,
    ) -> ApiResult<PairingCreated> {
        if !valid_hex_sha256(challenge) || !valid_platform(platform) {
            return Err(ApiError::invalid_input());
        }
        let stamp = self.stamp();
        let mut state = self.lock();
        self.sweep_locked(&mut state, stamp)?;
        make_room(&mut state, Source::of(address), stamp)?;
        forget_ended(&mut state);
        state.pairing_sequence += 1;
        let sequence = state.pairing_sequence;
        let id = URL_SAFE_NO_PAD.encode(random_bytes::<24>());
        let request_expires_at = stamp.saturating_add(PAIRING_REQUEST_TTL_MS);
        state.requests.insert(
            id.clone(),
            ManagementRequest {
                id: id.clone(),
                kind: RequestKind::Pairing(Pairing {
                    owner: None,
                    platform: platform.to_owned(),
                    code: String::new(),
                    wrong_codes: 0,
                    address,
                    sequence,
                    viewed: false,
                    replaced: false,
                    claimed: None,
                }),
                owner: String::new(),
                device_id: String::new(),
                device_name: device_name.to_owned(),
                challenge: challenge.to_owned(),
                capabilities: Vec::new(),
                binding: None,
                status: ManagementRequestStatus::Pending,
                created_at: stamp,
                request_expires_at,
                grant_expires_at: None,
                grant_token_hash: None,
                cleanup_at: request_expires_at.saturating_add(TERMINAL_RETENTION_MS),
            },
        );
        Ok(PairingCreated {
            approve_path: format!("/?pair={id}"),
            id,
            expires_at: request_expires_at,
            server_now: stamp,
        })
    }

    /// A pairing request as `user` may see it: a waiting one is open to any
    /// allowed browser user; once decided, only to the user who decided.
    fn visible_pairing<'a>(
        &self,
        state: &'a mut GrantState,
        user: &str,
        id: &str,
        stamp: i64,
    ) -> ApiResult<&'a mut ManagementRequest> {
        Self::checked_id(id)?;
        self.sweep_locked(state, stamp)?;
        let request = state.requests.get_mut(id).ok_or_else(pairing_not_found)?;
        let visible = request
            .pairing()
            .is_some_and(|pairing| pairing.owner.as_deref().is_none_or(|owner| owner == user));
        if !visible {
            return Err(pairing_not_found());
        }
        Ok(request)
    }

    pub fn pairing_approval(
        &self,
        user: &str,
        device_id: Option<&str>,
        id: &str,
    ) -> ApiResult<PairingApprovalView> {
        browser_only(device_id)?;
        let stamp = self.stamp();
        let mut state = self.lock();
        let request = self.visible_pairing(&mut state, user, id, stamp)?;
        if request.status == ManagementRequestStatus::Pending
            && let Some(pairing) = request.pairing_mut()
        {
            pairing.viewed = true;
        }
        Ok(request.approval_view(stamp, self.devices.pairing_terms(), user))
    }

    /// Approve (binding the request to `user` and making its code) or deny.
    pub fn decide_pairing(
        &self,
        user: &str,
        device_id: Option<&str>,
        id: &str,
        approved: bool,
    ) -> ApiResult<PairingApprovalView> {
        browser_only(device_id)?;
        let stamp = self.stamp();
        let mut state = self.lock();
        let request = self.visible_pairing(&mut state, user, id, stamp)?;
        if request.status != ManagementRequestStatus::Pending {
            return Err(ApiError::new(
                409,
                "conflict",
                "Pairing request is no longer pending",
            ));
        }
        if approved {
            request.status = ManagementRequestStatus::Approved;
            if let Some(pairing) = request.pairing_mut() {
                pairing.owner = Some(user.to_owned());
                pairing.code = new_code();
            }
        } else {
            if let Some(pairing) = request.pairing_mut() {
                pairing.owner = Some(user.to_owned());
            }
            Self::finish(&mut state, id, ManagementRequestStatus::Denied, stamp);
        }
        let request = state.requests.get(id).ok_or_else(pairing_not_found)?;
        Ok(request.approval_view(stamp, self.devices.pairing_terms(), user))
    }

    /// The app asks whether it is paired. Everything happens under the store's
    /// lock, so concurrent claims cannot try more than [`MAX_WRONG_CODES`]
    /// codes or pair twice.
    pub fn claim_pairing(
        &self,
        id: &str,
        verifier: &str,
        code: Option<&str>,
    ) -> ApiResult<PairingClaim> {
        Self::checked_id(id)?;
        if !valid_verifier(verifier) || code.is_some_and(|code| !valid_code(code)) {
            return Err(ApiError::invalid_input());
        }
        let stamp = self.stamp();
        let mut state = self.lock();
        self.sweep_locked(&mut state, stamp)?;
        let request = state.requests.get_mut(id).ok_or_else(pairing_not_found)?;
        let Some(pairing) = request.pairing() else {
            return Err(pairing_not_found());
        };
        if pairing.replaced {
            return Err(replaced());
        }
        if request.status == ManagementRequestStatus::Claimed
            && let Some(code) = code
        {
            return self.claim_again(request, verifier, code, stamp);
        }
        if !request.is_open() {
            return Err(ended());
        }
        let supplied = sha256_hex(verifier);
        if !bool::from(supplied.as_bytes().ct_eq(request.challenge.as_bytes())) {
            return Err(ApiError::new(
                403,
                "forbidden",
                "Pairing verifier is invalid",
            ));
        }
        let waiting = |request: &ManagementRequest| PairingClaim::Waiting {
            status: request.status,
            expires_at: request.request_expires_at,
            server_now: stamp,
        };
        let Some(code) = code else {
            return Ok(waiting(request));
        };
        if request.status == ManagementRequestStatus::Pending {
            return Ok(waiting(request));
        }
        let (owner, matches) = {
            let pairing = request.pairing().ok_or_else(pairing_not_found)?;
            let matches = !pairing.code.is_empty()
                && bool::from(code.as_bytes().ct_eq(pairing.code.as_bytes()));
            (pairing.owner.clone(), matches)
        };
        if !matches {
            let wrong = request.pairing_mut().map_or(MAX_WRONG_CODES, |pairing| {
                pairing.wrong_codes += 1;
                pairing.wrong_codes
            });
            if wrong >= MAX_WRONG_CODES {
                Self::finish(&mut state, id, ManagementRequestStatus::Revoked, stamp);
                return Err(ApiError::new(
                    410,
                    "pairing_ended",
                    "Too many wrong codes ended this pairing request",
                ));
            }
            return Err(
                ApiError::new(403, "invalid_code", "The confirmation code is wrong")
                    .with_details(json!({ "attemptsLeft": MAX_WRONG_CODES - wrong })),
            );
        }
        let owner = owner.ok_or_else(ApiError::internal)?;
        let name = request.device_name.clone();
        // Pair while holding the lock: a second claim waits and then finds
        // the request ended. A refused pairing (10 phones) leaves it approved.
        let salt = random_bytes::<32>();
        let token = token_from(&salt, verifier);
        let device = self.devices.create_with(&owner, &name, &token)?;
        let claimed = Claimed {
            at: stamp,
            owner: owner.clone(),
            device: device.clone(),
            salt,
            challenge: request.challenge.clone(),
            code_hash: sha256_hex(code),
        };
        if let Some(pairing) = request.pairing_mut() {
            pairing.claimed = Some(Box::new(claimed));
        }
        Self::finish(&mut state, id, ManagementRequestStatus::Claimed, stamp);
        Ok(PairingClaim::Paired {
            owner,
            device,
            token,
        })
    }

    /// The same request, verifier and code within [`PAIRING_REPEAT_MS`] of the
    /// claim get the same token again. Nobody else learns anything but that the
    /// request has ended, and a wrong code counts with those before the claim.
    fn claim_again(
        &self,
        request: &mut ManagementRequest,
        verifier: &str,
        code: &str,
        stamp: i64,
    ) -> ApiResult<PairingClaim> {
        let Some(pairing) = request.pairing_mut() else {
            return Err(ended());
        };
        let Some(claimed) = pairing
            .claimed
            .clone()
            .filter(|claimed| stamp.saturating_sub(claimed.at) < PAIRING_REPEAT_MS)
        else {
            pairing.claimed = None;
            return Err(ended());
        };
        let same = |supplied: &str, kept: &str| {
            bool::from(sha256_hex(supplied).as_bytes().ct_eq(kept.as_bytes()))
        };
        if !same(verifier, &claimed.challenge) {
            return Err(ended());
        }
        if !same(code, &claimed.code_hash) {
            pairing.wrong_codes += 1;
            if pairing.wrong_codes >= MAX_WRONG_CODES {
                pairing.claimed = None;
                return Err(ended());
            }
            return Err(
                ApiError::new(403, "invalid_code", "The confirmation code is wrong")
                    .with_details(json!({ "attemptsLeft": MAX_WRONG_CODES - pairing.wrong_codes })),
            );
        }
        let token = token_from(&claimed.salt, verifier);
        // A device removed meanwhile stays removed.
        if !self.devices.still_live(&token)? {
            return Err(ended());
        }
        Ok(PairingClaim::Paired {
            owner: claimed.owner,
            device: claimed.device,
            token,
        })
    }
}

/// The two routes that need no identity. They still need a trusted proxy peer
/// and an allowed `Host` (see `auth::validate_anonymous`).
pub fn is_anonymous_route(method: &axum::http::Method, path: &str) -> bool {
    if method != axum::http::Method::POST {
        return false;
    }
    if path == "/api/pairing/requests" {
        return true;
    }
    path.strip_prefix("/api/pairing/requests/")
        .and_then(|rest| rest.strip_suffix("/claim"))
        .is_some_and(|id| !id.is_empty() && !id.contains('/'))
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/pairing/requests", post(create))
        .route("/api/pairing/requests/{id}/claim", post(claim))
        .route("/api/pairing/approvals/{id}", get(view))
        .route("/api/pairing/approvals/{id}/approve", post(approve))
        .route("/api/pairing/approvals/{id}/deny", post(deny))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct CreateBody {
    device_name: String,
    platform: String,
    challenge: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ClaimBody {
    verifier: String,
    #[serde(default, deserialize_with = "crate::util::present")]
    code: Option<String>,
}

async fn create(
    State(app): State<AppState>,
    Extension(ClientAddress(address)): Extension<ClientAddress>,
    ReqBody(body): ReqBody,
) -> ApiResult<Response> {
    let body: CreateBody = body.parse()?;
    let name = checked_device_name(&body.device_name).ok_or_else(ApiError::invalid_input)?;
    let created = app
        .management
        .create_pairing(name, &body.platform, &body.challenge, address)?;
    Ok(json_response(201, &body_value(&created)))
}

async fn claim(
    State(app): State<AppState>,
    Path(id): Path<String>,
    ReqBody(body): ReqBody,
) -> ApiResult<Response> {
    let body: ClaimBody = body.parse()?;
    match app
        .management
        .claim_pairing(&id, &body.verifier, body.code.as_deref())?
    {
        PairingClaim::Waiting {
            status,
            expires_at,
            server_now,
        } => Ok(json_response(
            202,
            &json!({ "status": status, "expiresAt": expires_at, "serverNow": server_now }),
        )),
        // The same record as `GET /api/device`.
        PairingClaim::Paired {
            owner,
            device,
            token,
        } => {
            let device =
                crate::clients::device_json(&app.db.lock(), &owner, &device.id, &app.devices)?;
            Ok(ok(json!({ "device": device, "token": token })))
        }
    }
}

async fn view(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<Response> {
    let view =
        app.management
            .pairing_approval(&identity.user, identity.device_id.as_deref(), &id)?;
    Ok(ok(body_value(&view)))
}

async fn approve(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<Response> {
    let view =
        app.management
            .decide_pairing(&identity.user, identity.device_id.as_deref(), &id, true)?;
    Ok(ok(body_value(&view)))
}

async fn deny(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<Response> {
    let view =
        app.management
            .decide_pairing(&identity.user, identity.device_id.as_deref(), &id, false)?;
    Ok(ok(body_value(&view)))
}

#[cfg(test)]
mod fairness_tests;
#[cfg(test)]
mod tests;
