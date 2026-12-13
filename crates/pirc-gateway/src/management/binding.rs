//! Bound management grants (P48). A grant may be bound to one stored object:
//! its kind, the digest of its canonical form and a display summary the
//! Gateway wrote from that object. The browser approval shows the summary;
//! the grant is claimed once and is redeemed once, for a request whose object
//! has the same kind and digest. A grant without a binding is unchanged.
//!
//! Nothing in a request body can create or shape a binding: the only way in is
//! [`NativeManagementGrants::create_bound`], which a Gateway feature calls with
//! an object it holds (an update plan, an export selection). The summary is
//! taken from that object, never from a client.

use serde::Serialize;
use serde_json::Value;
use subtle::ConstantTimeEq;

use super::{
    ManagementCapability, ManagementRequestCreated, ManagementRequestStatus,
    NativeManagementGrants, valid_grant_token,
};
use crate::error::{ApiError, ApiResult};
use crate::util::{payload_hash, sha256_hex};

#[cfg(test)]
mod tests;

/// The longest summary, in characters.
pub const MAX_SUMMARY_CHARS: usize = 1000;
/// The most lines a summary may have.
pub const MAX_SUMMARY_LINES: usize = 16;

/// What a bound grant approves.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub enum BindingKind {
    /// One prepared update plan (updates.md step 6).
    #[serde(rename = "update_plan")]
    UpdatePlan,
    /// One export selection (plans/polish.md, M13).
    #[allow(dead_code)] // Its producer, M13's export, comes later.
    #[serde(rename = "export_selection")]
    ExportSelection,
}

impl BindingKind {
    /// The one capability a grant of this kind carries. A bound capability can
    /// only be asked for through a binding (see
    /// [`ManagementCapability::requires_binding`]).
    pub fn capability(self) -> ManagementCapability {
        match self {
            Self::UpdatePlan => ManagementCapability::UpdatesApply,
            Self::ExportSelection => ManagementCapability::ExportsCreate,
        }
    }
}

/// The SHA-256 of an object's canonical form, in lower-case hex.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ObjectDigest(String);

impl ObjectDigest {
    /// The digest of a JSON object in the Gateway's canonical form (keys
    /// sorted, integral numbers as integers; the same form as a command's
    /// identity, [`payload_hash`]).
    pub fn of_json(value: &Value) -> Self {
        Self(payload_hash(value))
    }

    /// A digest that another component computed (for example an update plan's
    /// digest); only its shape is checked.
    #[allow(dead_code)] // The update plan's digest is computed here instead.
    pub fn parse(hex: &str) -> Option<Self> {
        super::valid_hex_sha256(hex).then(|| Self(hex.to_owned()))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

/// A stored object a grant can be bound to. The Gateway feature that owns the
/// object implements this over what it stored, never over client text.
pub trait BoundObject {
    fn binding_kind(&self) -> BindingKind;
    /// The digest of the object's canonical form.
    fn digest(&self) -> ObjectDigest;
    /// What the approval screen shows, written by the Gateway from the stored
    /// object: plain text only, at most [`MAX_SUMMARY_LINES`] lines and
    /// [`MAX_SUMMARY_CHARS`] characters, with no control, direction or
    /// invisible characters. A summary that breaks these rules is refused, not
    /// shortened, so a producer cannot approve text the owner never saw.
    fn display_summary(&self) -> String;
}

/// The binding of a stored request.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Binding {
    kind: BindingKind,
    digest: ObjectDigest,
    summary: String,
}

impl Binding {
    pub(super) fn from_object(object: &dyn BoundObject) -> ApiResult<Self> {
        let summary = object.display_summary();
        if !plain_summary(&summary) {
            crate::log::error(&format!(
                "a bound grant summary for {:?} was refused: it is empty, too long or not plain text",
                object.binding_kind()
            ));
            return Err(ApiError::internal());
        }
        Ok(Self {
            kind: object.binding_kind(),
            digest: object.digest(),
            summary,
        })
    }

    pub(super) fn view(&self) -> BindingView {
        BindingView {
            kind: self.kind,
            digest: self.digest.0.clone(),
            summary: self.summary.clone(),
        }
    }

    pub(super) fn matches_digest(&self, digest: &str) -> bool {
        bool::from(self.digest.0.as_bytes().ct_eq(digest.as_bytes()))
    }
}

/// What a client sees of a binding (`binding` on a request and on its grant).
#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BindingView {
    pub kind: BindingKind,
    pub digest: String,
    pub summary: String,
}

/// Plain text a person can read as written: no control characters except line
/// breaks, no direction, zero-width or tag characters, a bounded size.
fn plain_summary(summary: &str) -> bool {
    !summary.trim().is_empty()
        && summary.chars().count() <= MAX_SUMMARY_CHARS
        && summary.split('\n').count() <= MAX_SUMMARY_LINES
        && !summary
            .chars()
            .any(|c| (c.is_control() && c != '\n') || hidden(c))
}

/// Format characters that can hide or reorder text (the same set the App
/// shows as escapes in an approval card).
fn hidden(c: char) -> bool {
    matches!(
        c,
        '\u{00ad}'
            | '\u{061c}'
            | '\u{180e}'
            | '\u{200b}'..='\u{200f}'
            | '\u{202a}'..='\u{202e}'
            | '\u{2060}'..='\u{2064}'
            | '\u{2066}'..='\u{206f}'
            | '\u{feff}'
            | '\u{e0000}'..='\u{e007f}'
    )
}

impl NativeManagementGrants {
    /// Opens a request for a grant bound to `object`. The capability follows
    /// from the kind, and the summary and digest come from the object, so the
    /// browser approves exactly what the Gateway stored. Everything else
    /// (verifier challenge, replacement, expiry, rate limit) is as for an
    /// unbound request.
    pub fn create_bound(
        &self,
        owner: &str,
        device_id: &str,
        challenge: &str,
        object: &dyn BoundObject,
        replace: bool,
    ) -> ApiResult<ManagementRequestCreated> {
        let binding = Binding::from_object(object)?;
        self.create_with(
            owner,
            device_id,
            challenge,
            vec![binding.kind.capability()],
            replace,
            Some(binding),
        )
    }

    /// Spends a bound grant on one object: the grant must be live and belong
    /// to this owner and device, and its binding must have this object's kind
    /// and digest. It works once; a refusal because the object differs leaves
    /// the grant as it was. `POST /api/updates/plan/consent` calls this before
    /// it passes the consent to the updater (P63); no route accepts a bound
    /// grant as `X-Pirc-Management`.
    pub fn redeem_bound(
        &self,
        owner: &str,
        device_id: &str,
        token: &str,
        object: &dyn BoundObject,
    ) -> ApiResult<()> {
        let refused = || ApiError::new(403, "forbidden", "The management grant is not valid");
        if !valid_grant_token(token) {
            return Err(refused());
        }
        let stamp = self.stamp();
        let mut state = self.lock();
        self.sweep_locked(&mut state, stamp)?;
        let token_hash = sha256_hex(token);
        let request_id = state
            .grant_index
            .get(&token_hash)
            .cloned()
            .ok_or_else(refused)?;
        self.refresh(&mut state, &request_id, stamp, true)?;
        let request = state.requests.get(&request_id).ok_or_else(refused)?;
        let live = request.is_management()
            && request.status == ManagementRequestStatus::Claimed
            && request.owner == owner
            && request.device_id == device_id
            && request
                .grant_token_hash
                .as_ref()
                .is_some_and(|stored| bool::from(token_hash.as_bytes().ct_eq(stored.as_bytes())));
        let binding = request
            .binding
            .as_ref()
            .filter(|_| live)
            .ok_or_else(refused)?;
        if binding.kind != object.binding_kind()
            || !binding.matches_digest(object.digest().as_str())
        {
            return Err(ApiError::new(
                409,
                "conflict",
                "The management grant was approved for a different object",
            ));
        }
        Self::finish(
            &mut state,
            &request_id,
            ManagementRequestStatus::Used,
            stamp,
        );
        Ok(())
    }
}

/// The binding check of a claim: a bound request is claimed only by a caller
/// that names its digest, an unbound one only without a digest.
pub(super) fn check_claim_digest(binding: Option<&Binding>, digest: Option<&str>) -> ApiResult<()> {
    match (binding, digest) {
        (None, None) => Ok(()),
        (None, Some(_)) | (Some(_), None) => Err(ApiError::invalid_input()),
        (Some(binding), Some(digest)) if binding.matches_digest(digest) => Ok(()),
        (Some(_), Some(_)) => Err(ApiError::new(
            409,
            "conflict",
            "Management request is bound to a different object",
        )),
    }
}
