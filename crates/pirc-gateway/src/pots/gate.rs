//! Effect approvals and grants: the cards the gate makes (plans/security.md,
//! Step 3).
//!
//! When the preset table ([`pirc_protocol::effect::gate`]) says an effect
//! needs the user, [`super::effects::decide_attempt`] asks here. An approval
//! binds one exact call: the operation or tool, a digest of its exact
//! arguments, its target, its effect class, the session it is made from and
//! the pot's revision. The user answers it with deny (optionally with a
//! reason), allow once, or allow for one of [`GRANT_DURATIONS_S`]:
//!
//! - **Allow once** covers that exact call once. A call that differs in any
//!   bound field is refused with `approval_mismatch` when it names the
//!   approval, and makes a new card when it does not; it is never covered.
//! - **Allow for** also covers that exact call once, and grants calls of the
//!   same effect class toward the same target, from the same work session
//!   (or the pot's own session), until the grant expires. A pot's raw page
//!   access (P40) is bound to the page and the reason it stated as well, and
//!   its grant is a short task grant: 30 minutes only.
//! - Every approval and grant ends when the pot's revision changes (any
//!   change to its settings or permissions); an unused approval also ends
//!   after 24 hours.
//!
//! Cards from one causal root carry that root, so clients can show them on
//! one sheet. A sheet is presentation only: each card is answered for its own
//! call, and nothing approves a call the user has not seen.
//!
//! A pot's call presents an approval with the [`APPROVAL_ARG`] argument
//! (stripped before the operation's own arguments are read); without it, an
//! allowed approval with exactly the same binding is used. A tool call from
//! the Node (`gate.tool`) never names one: making the same call again uses
//! it. Every answer wakes the pot with a `system`-origin result; an answer to
//! a work session's call is also delivered into that work session.

use super::activity_text::Text;
use rusqlite::{Connection, OptionalExtension, Row, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::quote::quoted;
use super::runtime::{self, NewWake, Source};
use super::store::Pot;
use super::threads;
use super::trust::{self, InputOrigin, Trust};
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms, sha256_hex};
use pirc_protocol::effect::EffectClass;

/// The argument a call names an effect approval with.
pub const APPROVAL_ARG: &str = "effectApprovalId";
/// The durations an "allow for" answer may choose: 30 minutes, 2 hours and
/// 8 hours.
pub const GRANT_DURATIONS_S: [i64; 3] = [1_800, 7_200, 28_800];
/// The only duration of a raw page access grant (P40): a short task grant.
pub const PAGE_GRANT_DURATIONS_S: [i64; 1] = [1_800];

/// Between what an outbound shell call does and where it sends to, in its
/// target (`bash:git push -> remote origin`).
pub const DESTINATION_SEPARATOR: &str = " -> ";
/// The tools that run shell commands.
const SHELL_TOOLS: [&str; 3] = ["bash", "unsandboxed_bash", "background_task"];

/// Between the origin and the digest of an address too long for a
/// `web_read` target ([`super::tool_gate::read_target`]).
pub const HASHED_TARGET_MARK: &str = "#sha256:";

/// Whether `target` is a `web_read` target that names its address by a
/// digest: `web_read:<http(s) origin>#sha256:<64 hex digits>`.
fn hashed_read_target(target: &str) -> bool {
    let Some(rest) = target.strip_prefix("web_read:") else {
        return false;
    };
    let Some((origin, digest)) = rest.rsplit_once(HASHED_TARGET_MARK) else {
        return false;
    };
    let host = origin
        .strip_prefix("https://")
        .or_else(|| origin.strip_prefix("http://"));
    host.is_some_and(|host| !host.is_empty() && !host.contains(['/', '?', '#']))
        && digest.len() == 64
        && digest.bytes().all(|b| b.is_ascii_hexdigit())
}

/// The durations an "allow for" answer may choose for an approval of
/// `class` toward `target`. A grant is bound to where the call goes: a raw
/// page call that names no site (the current tab, or no web address), an
/// irreversible or outbound shell call whose destination is not known, and
/// a `web_read` of an address too long to be its target, are allowed once
/// only.
pub fn grant_durations(class: &str, target: &str) -> &'static [i64] {
    if hashed_read_target(target) {
        return &[];
    }
    if class == EffectClass::RawPageAccess.as_str() {
        return if target.starts_with("page:(") || target.starts_with("read:(") {
            &[]
        } else {
            &PAGE_GRANT_DURATIONS_S
        };
    }
    let tool = match target.split_once(':') {
        Some(("tool", tool)) => tool,
        Some((tool, _)) => tool,
        None => target,
    };
    if class == EffectClass::IrreversibleOrOutbound.as_str()
        && SHELL_TOOLS.contains(&tool)
        && !target.contains(DESTINATION_SEPARATOR)
    {
        return &[];
    }
    &GRANT_DURATIONS_S
}
/// Pending effect approvals one pot may have at a time.
pub const MAX_PENDING: i64 = 20;
const MAX_PREVIEW: usize = 4000;
/// The longest arguments a card holds, in characters of canonical JSON. The
/// card shows all of them; a call with longer arguments is refused rather
/// than asked about in part.
pub const MAX_ARGS: usize = 256 * 1024;
const MAX_REASON: usize = 2000;
/// The longest target, in characters (the table's target column).
pub const MAX_TARGET: usize = 600;

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

/// One call of an operation or tool, as the gate binds it.
#[derive(Clone, Debug, PartialEq)]
pub struct Call {
    /// The pot operation (`pot.work.open`) or the tool (`unsandboxed_bash`).
    pub op: String,
    /// Its arguments, without [`APPROVAL_ARG`].
    pub args: Value,
    /// The approval the call presents, if any.
    pub approval_id: Option<String>,
}

/// JSON with object keys in order, so a digest does not depend on how the
/// caller ordered them.
fn canonical(value: &Value) -> String {
    match value {
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort();
            let fields: Vec<String> = keys
                .into_iter()
                .map(|key| format!("{}:{}", Value::String(key.clone()), canonical(&map[key])))
                .collect();
            format!("{{{}}}", fields.join(","))
        }
        Value::Array(items) => {
            let items: Vec<String> = items.iter().map(canonical).collect();
            format!("[{}]", items.join(","))
        }
        other => other.to_string(),
    }
}

impl Call {
    /// The call of `op` with `args`, taking out the approval it presents.
    pub fn new(op: &str, args: &Value) -> Self {
        let mut args = args.clone();
        let approval_id = match &mut args {
            Value::Object(map) => match map.remove(APPROVAL_ARG) {
                Some(Value::String(id)) => Some(id),
                // A present but malformed id names no approval: it still
                // must not reach the operation's own arguments.
                Some(_) => Some(String::new()),
                None => None,
            },
            _ => None,
        };
        Self {
            op: op.to_owned(),
            args,
            approval_id,
        }
    }

    /// The digest an approval binds: the operation and its exact arguments.
    pub fn digest(&self) -> String {
        sha256_hex(format!("{}\n{}", self.op, canonical(&self.args)))
    }

    /// The exact arguments the digest covers, as the card shows them.
    pub fn canonical_args(&self) -> String {
        canonical(&self.args)
    }

    /// The start of the arguments, for lists; the card's detail shows them
    /// all ([`detail`]).
    pub fn preview(&self) -> String {
        let text = canonical(&self.args);
        match text.char_indices().nth(MAX_PREVIEW) {
            Some((cut, _)) => text[..cut].to_owned(),
            None => text,
        }
    }
}

/// Whose session a call comes from: grants are bound to it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Scope {
    /// The pot's own session.
    Pot,
    /// A work session the pot opened or instructed: its tool calls reach
    /// the gate from the Node's tool path ([`super::tool_gate`]), and its
    /// schedule and calendar operations from the Gateway's.
    WorkSession(String),
}

/// One attempted effect, as the gate classifies it.
#[derive(Clone, Debug)]
pub struct Attempt<'a> {
    pub call: &'a Call,
    pub class: EffectClass,
    /// What the call reaches: `workspace:<id>`, `work:<session>`,
    /// `pot:<id>`, `thread:<id>`, `budget:<window>`, a tool's address.
    pub target: String,
    pub scope: Scope,
    /// The effect already has its own user confirmation card that binds the
    /// exact action (a handover, an `ask` model start, a budget request): that
    /// card is the gate's approval (P42).
    pub own_card: bool,
    /// The reason a pot stated for raw page access (P40): its approval and
    /// grant are bound to it as well as to the page.
    pub reason: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ApprovalState {
    Pending,
    AllowedOnce,
    AllowedFor,
    Denied,
    Used,
    Expired,
}

impl ApprovalState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Pending => "pending",
            Self::AllowedOnce => "allowed_once",
            Self::AllowedFor => "allowed_for",
            Self::Denied => "denied",
            Self::Used => "used",
            Self::Expired => "expired",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        [
            Self::Pending,
            Self::AllowedOnce,
            Self::AllowedFor,
            Self::Denied,
            Self::Used,
            Self::Expired,
        ]
        .into_iter()
        .find(|state| state.as_str() == value)
    }
}
crate::db::sql_text_enum!(ApprovalState);

/// An effect approval as clients read it.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EffectApproval {
    pub id: String,
    /// The pot whose call it is. Absent for work whose pot was deleted
    /// ([`super::tombstone`]): its card names that pot in [`Self::pot_name`].
    pub pot_id: Option<String>,
    /// What the deleted pot was called, as the card of its work shows it
    /// (`Butler (deleted)`); absent for a pot's own and its work's cards.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pot_name: Option<String>,
    /// The work session the call came from; absent for the pot's own.
    pub session_id: Option<String>,
    pub op: String,
    /// The exact arguments (cut to 4000 characters), shown on the card.
    pub args_preview: String,
    /// Echo it in an allow answer: the user saw these arguments.
    pub args_digest: String,
    pub target: String,
    pub effect_class: String,
    /// The effective trust the call was made at.
    pub trust: String,
    /// The origin of the run that made it.
    pub origin: String,
    /// A user-origin run in an external context asked for this in its
    /// message: the action may still have been changed by what the context
    /// holds ("you asked for this", one tap).
    pub user_asked: bool,
    /// Cards with the same root belong on one sheet.
    pub causal_root: Option<String>,
    /// The reason the pot stated for raw page access (P40).
    pub reason: Option<String>,
    /// The call uses a browser profile (`web_fetch` and the `browser_*`
    /// tools): the pot's kept one, with any site logged in there, or a
    /// temporary one.
    pub uses_browser_profile: bool,
    /// The pot kept its browser logins when the card was made, so the call
    /// would use its one kept profile (only when `uses_browser_profile`;
    /// otherwise false). A card made before this was recorded reads false.
    pub keeps_browser_logins: bool,
    pub state: ApprovalState,
    pub deny_reason: Option<String>,
    pub grant: Option<Grant>,
    pub created_at: i64,
    pub answered_at: Option<i64>,
    pub used_at: Option<i64>,
    #[serde(skip)]
    pot_revision: i64,
    #[serde(skip)]
    depth: i64,
}

/// A time-limited grant from an "allow for" answer.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Grant {
    pub id: String,
    /// `pot` or `work_session`.
    pub scope_kind: String,
    pub scope_id: String,
    pub effect_class: String,
    pub target: String,
    pub expires_at: i64,
    /// Whether it still applies: not expired and the pot's revision is the
    /// one it was given at.
    pub active: bool,
    /// A raw page access grant covers only calls that state this reason.
    pub reason: Option<String>,
}

const SELECT: &str = "SELECT id,pot_id,session_id,op,args_preview,args_digest,target,effect_class,
  trust,origin,user_asked,causal_root,effective_state,deny_reason,grant_id,created_at,answered_at,
  used_at,pot_revision,depth,reason,keeps_browser_logins,deleted_pot_name FROM effect_approval_states";

/// Whether a tool call uses the pot's browser and its profile.
fn uses_browser(op: &str) -> bool {
    op == "web_fetch" || op.starts_with("browser_")
}

fn row(r: &Row) -> rusqlite::Result<(EffectApproval, Option<String>)> {
    let op: String = r.get(3)?;
    Ok((
        EffectApproval {
            id: r.get(0)?,
            pot_id: r.get(1)?,
            pot_name: r
                .get::<_, Option<String>>(22)?
                .map(|name| format!("{name} (deleted)")),
            session_id: r.get(2)?,
            uses_browser_profile: uses_browser(&op),
            keeps_browser_logins: r.get::<_, bool>(21)? && uses_browser(&op),
            op,
            args_preview: r.get(4)?,
            args_digest: r.get(5)?,
            target: r.get(6)?,
            effect_class: r.get(7)?,
            trust: r.get(8)?,
            origin: r.get(9)?,
            user_asked: r.get(10)?,
            causal_root: r.get(11)?,
            reason: r.get(20)?,
            state: r.get(12)?,
            deny_reason: r.get(13)?,
            grant: None,
            created_at: r.get(15)?,
            answered_at: r.get(16)?,
            used_at: r.get(17)?,
            pot_revision: r.get(18)?,
            depth: r.get(19)?,
        },
        r.get(14)?,
    ))
}

fn grant(conn: &Connection, id: &str) -> ApiResult<Option<Grant>> {
    Ok(conn
        .query_row(
            "SELECT g.id,g.scope_kind,g.scope_id,g.effect_class,g.target,g.expires_at,
              g.expires_at>?2 AND (p.id IS NULL OR g.pot_revision=p.revision),g.reason
             FROM effect_grants g LEFT JOIN pots p ON p.id=g.pot_id WHERE g.id=?1",
            params![id, now_ms()],
            |r| {
                Ok(Grant {
                    id: r.get(0)?,
                    scope_kind: r.get(1)?,
                    scope_id: r.get(2)?,
                    effect_class: r.get(3)?,
                    target: r.get(4)?,
                    expires_at: r.get(5)?,
                    active: r.get(6)?,
                    reason: r.get(7)?,
                })
            },
        )
        .optional()?)
}

fn complete(
    conn: &Connection,
    found: (EffectApproval, Option<String>),
) -> ApiResult<EffectApproval> {
    let (mut approval, grant_id) = found;
    if let Some(id) = grant_id {
        approval.grant = grant(conn, &id)?;
    }
    Ok(approval)
}

pub fn read(conn: &Connection, owner: &str, id: &str) -> ApiResult<EffectApproval> {
    let found = conn
        .query_row(
            &format!("{SELECT} WHERE id=?1 AND owner_user=?2"),
            params![id, owner],
            row,
        )
        .optional()?
        .ok_or_else(|| ApiError::not_found("Approval not found"))?;
    complete(conn, found)
}

/// The owner's effect approvals, newest first, optionally only one state.
pub fn list(
    conn: &Connection,
    owner: &str,
    state: Option<ApprovalState>,
) -> ApiResult<Vec<EffectApproval>> {
    let rows: Vec<(EffectApproval, Option<String>)> = match state {
        Some(state) => conn
            .prepare(&format!(
                "{SELECT} WHERE owner_user=?1 AND effective_state=?2
                 ORDER BY created_at DESC, approval_order DESC LIMIT 200"
            ))?
            .query_map(params![owner, state], row)?
            .collect::<Result<_, _>>()?,
        None => conn
            .prepare(&format!(
                "{SELECT} WHERE owner_user=?1 ORDER BY created_at DESC, approval_order DESC LIMIT 200"
            ))?
            .query_map([owner], row)?
            .collect::<Result<_, _>>()?,
    };
    rows.into_iter()
        .map(|found| complete(conn, found))
        .collect()
}

fn session_of(scope: &Scope) -> Option<&str> {
    match scope {
        Scope::Pot => None,
        Scope::WorkSession(id) => Some(id),
    }
}

/// An allowed approval of exactly this call, used up by it. Run in the
/// caller's admission (under the Gateway lock).
fn take(conn: &Connection, id: &str) -> ApiResult<bool> {
    Ok(conn.execute(
        "UPDATE effect_approvals SET state='used',used_at=?2
         WHERE id=?1 AND EXISTS (
           SELECT 1 FROM effect_approval_states
           WHERE id=?1 AND effective_state IN ('allowed_once','allowed_for'))",
        params![id, now_ms()],
    )? == 1)
}

/// The approval the call names: it must bind exactly this call and be
/// allowed and current.
pub(super) fn consume_named(
    conn: &Connection,
    owner: &str,
    pot: &Pot,
    id: &str,
    attempt: &Attempt,
) -> ApiResult<String> {
    let approval = match read(conn, owner, id) {
        Ok(approval) => approval,
        Err(error) if error.status == 404 => return Err(super::approvals::mismatch()),
        Err(error) => return Err(error),
    };
    if approval.pot_id.as_deref() != Some(pot.id.as_str())
        || approval.op != attempt.call.op
        || approval.args_digest != attempt.call.digest()
        || approval.target != attempt.target
        || approval.effect_class != attempt.class.as_str()
        || approval.session_id.as_deref() != session_of(&attempt.scope)
        || approval.reason != attempt.reason
    {
        return Err(super::approvals::mismatch());
    }
    match approval.state {
        ApprovalState::AllowedOnce | ApprovalState::AllowedFor => {}
        ApprovalState::Expired => return Err(super::approvals::expired()),
        _ => {
            return Err(ApiError::new(
                409,
                "approval_unavailable",
                "This approval does not allow the call (pending, denied or used)",
            ));
        }
    }
    // The view already expires a stale revision; check against the pot that
    // was decided on too.
    if approval.pot_revision != pot.revision || !take(conn, id)? {
        return Err(super::approvals::expired());
    }
    Ok(approval.id)
}

/// Whom an approval or a grant is held for: a pot, or work whose pot was
/// deleted ([`super::tombstone`]), which has none and no revision.
#[derive(Clone, Copy, Debug)]
pub(super) struct Holder<'a> {
    pub pot_id: Option<&'a str>,
    pub revision: i64,
    pub keeps_browser_logins: bool,
}

impl<'a> From<&'a Pot> for Holder<'a> {
    fn from(pot: &'a Pot) -> Self {
        Self {
            pot_id: Some(&pot.id),
            revision: pot.revision,
            keeps_browser_logins: pot.input.trust.keep_browser_logins,
        }
    }
}

impl Holder<'static> {
    /// Work of a deleted pot: its kept browser profile is gone with it.
    pub const TOMBSTONED: Self = Self {
        pot_id: None,
        revision: 0,
        keeps_browser_logins: false,
    };
}

/// An allowed approval with exactly this binding, used up by the call.
pub(super) fn consume_matching(
    conn: &Connection,
    holder: &Holder,
    attempt: &Attempt,
) -> ApiResult<Option<String>> {
    let found: Option<String> = conn
        .query_row(
            "SELECT id FROM effect_approval_states
             WHERE pot_id IS ?1 AND op=?2 AND args_digest=?3 AND target=?4 AND effect_class=?5
               AND session_id IS ?6 AND pot_revision=?7 AND reason IS ?8
               AND effective_state IN ('allowed_once','allowed_for')
             ORDER BY created_at, approval_order LIMIT 1",
            params![
                holder.pot_id,
                attempt.call.op,
                attempt.call.digest(),
                attempt.target,
                attempt.class.as_str(),
                session_of(&attempt.scope),
                holder.revision,
                attempt.reason
            ],
            |r| r.get(0),
        )
        .optional()?;
    match found {
        Some(id) if take(conn, &id)? => Ok(Some(id)),
        _ => Ok(None),
    }
}

/// A current grant that covers the call: same class, target, session and
/// stated reason, not expired, given at the pot's current revision.
pub(super) fn covering_grant(
    conn: &Connection,
    holder: &Holder,
    attempt: &Attempt,
) -> ApiResult<Option<String>> {
    let (kind, scope_id) = match &attempt.scope {
        Scope::Pot => ("pot", holder.pot_id.unwrap_or_default()),
        Scope::WorkSession(id) => ("work_session", id.as_str()),
    };
    Ok(conn
        .query_row(
            "SELECT id FROM effect_grants
             WHERE pot_id IS ?1 AND scope_kind=?2 AND scope_id=?3 AND effect_class=?4
               AND target=?5 AND pot_revision=?6 AND expires_at>?7 AND reason IS ?8
             ORDER BY expires_at DESC LIMIT 1",
            params![
                holder.pot_id,
                kind,
                scope_id,
                attempt.class.as_str(),
                attempt.target,
                holder.revision,
                now_ms(),
                attempt.reason
            ],
            |r| r.get(0),
        )
        .optional()?)
}

/// What a call that waits for the user returns to the pot or work session
/// that made it.
pub fn awaiting(approval: &EffectApproval) -> Value {
    json!({
        "state": "awaiting_approval",
        "effectApprovalId": approval.id,
        "message": "The user is asked before this call. You are told the answer; \
                    if it is allowed, make exactly the same call again with the same arguments.",
    })
}

/// Tell the user's clients about a card the gate made, and answer the pot's
/// call with [`awaiting`].
pub fn announce(
    app: &crate::app::App,
    conn: &Connection,
    owner: &str,
    approval: &EffectApproval,
) -> Value {
    crate::push::notify(app, owner, super::notify::effect_approval(conn, approval));
    app.approvals_changed(owner);
    app.threads_changed(owner);
    app.activity_changed(owner);
    awaiting(approval)
}

pub(super) fn class_words(class: &str) -> &'static str {
    match EffectClass::parse(class) {
        Some(EffectClass::Read) => "a read",
        Some(EffectClass::Internal) => "a change to its own state",
        Some(EffectClass::ReversibleEffect) => "a reversible effect",
        Some(EffectClass::IrreversibleOrOutbound) => "an irreversible or outbound effect",
        Some(EffectClass::RawPageAccess) => "reading a web page itself",
        None => "an effect",
    }
}

/// Make the card for a call the preset sends to the user, or return the
/// pending card that binds exactly the same call.
pub(super) fn request(
    conn: &Connection,
    owner: &str,
    holder: &Holder,
    attempt: &Attempt,
    trust: Trust,
    run: &trust::Run,
) -> ApiResult<EffectApproval> {
    let digest = attempt.call.digest();
    let session = session_of(&attempt.scope);
    let pending: Option<String> = conn
        .query_row(
            "SELECT id FROM effect_approval_states
             WHERE pot_id IS ?1 AND op=?2 AND args_digest=?3 AND target=?4 AND effect_class=?5
               AND session_id IS ?6 AND reason IS ?7 AND effective_state='pending' LIMIT 1",
            params![
                holder.pot_id,
                attempt.call.op,
                digest,
                attempt.target,
                attempt.class.as_str(),
                session,
                attempt.reason
            ],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(id) = pending {
        return read(conn, owner, &id);
    }
    if attempt.target.is_empty() || attempt.target.chars().count() > MAX_TARGET {
        return Err(invalid("The call's target is too long"));
    }
    let args = attempt.call.canonical_args();
    if args.chars().count() > MAX_ARGS {
        return Err(ApiError::new(
            400,
            "arguments_too_large",
            "This call's arguments are too long for the user to review; make a smaller call",
        ));
    }
    let user_asked = run.origin == InputOrigin::User
        && trust == Trust::External
        && attempt.class == EffectClass::IrreversibleOrOutbound;
    let id = new_id("eappr");
    // The pot's setting now; a call that uses no browser profile records false.
    let keeps_logins = uses_browser(&attempt.call.op) && holder.keeps_browser_logins;
    // The limit is part of the one insert: no count-then-insert race.
    let inserted = conn.execute(
        "INSERT INTO effect_approvals(id,owner_user,pot_id,session_id,op,args_digest,args_preview,
          target,effect_class,trust,origin,user_asked,causal_root,depth,pot_revision,created_at,
          args_json,reason,keeps_browser_logins)
         SELECT ?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?18,?19,?20
         WHERE (SELECT count(*) FROM effect_approval_states
                WHERE pot_id IS ?3 AND (?3 IS NOT NULL OR session_id IS ?4)
                  AND effective_state='pending') < ?17",
        params![
            id,
            owner,
            holder.pot_id,
            session,
            attempt.call.op,
            digest,
            attempt.call.preview(),
            attempt.target,
            attempt.class.as_str(),
            trust.as_str(),
            trust::origin_str(run.origin),
            user_asked,
            run.causal_root,
            run.depth,
            holder.revision,
            now_ms(),
            MAX_PENDING,
            args,
            attempt.reason,
            keeps_logins,
        ],
    )?;
    if inserted != 1 {
        return Err(ApiError::new(
            409,
            "limit_reached",
            "This pot has the most pending approvals allowed",
        ));
    }
    let from = match session {
        Some(session) => format!(" in its work session {session}"),
        None => String::new(),
    };
    let what = format!(
        "{} ({}) toward {}{from}",
        attempt.call.op,
        class_words(attempt.class.as_str()),
        attempt.target
    );
    let mut body = format!("Asks before {what}.");
    if let Some(reason) = &attempt.reason {
        body.push_str(&format!("\n\nIts reason: {reason}"));
    }
    if uses_browser(&attempt.call.op) {
        body.push_str(if keeps_logins {
            "\n\nThis uses the pot's kept browser profile and any site that is logged in there."
        } else {
            "\n\nThis uses a temporary browser profile that starts with no logins and is \
             deleted afterwards."
        });
    }
    if user_asked {
        body.push_str(
            "\n\nYou asked for this in your message; what the pot has read may have changed \
             the action.",
        );
    }
    // The card of work whose pot was deleted is the user's own: the approval
    // list and the push show it; no pot has a conversation or an activity.
    if let Some(pot_id) = holder.pot_id {
        threads::post_card(
            conn,
            owner,
            pot_id,
            &body,
            threads::Card::EffectApproval {
                approval_id: id.clone(),
            },
        )?;
        activity::log(
            conn,
            owner,
            pot_id,
            Entry::new(
                Kind::EffectApproval,
                Text::EffectAsks {
                    op: attempt.call.op.clone(),
                    class: attempt.class.as_str().to_owned(),
                    target: attempt.target.clone(),
                    session: session.map(str::to_owned).unwrap_or_default(),
                    reason: attempt.reason.clone().unwrap_or_default(),
                },
            )
            .toward(Counterpart::User)
            .refs(Refs {
                effect_approval: Some(id.clone()),
                root: run.causal_root.clone(),
                ..Refs::default()
            })
            .root(run.causal_root.as_deref())
            .provenance(Some(run.origin), Some(trust)),
        )?;
    }
    read(conn, owner, &id)
}

/// The user's answers.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Decision {
    Deny,
    AllowOnce,
    AllowFor,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Answer {
    pub answer: Decision,
    #[serde(default)]
    pub reason: Option<String>,
    /// For `allow_for`: one of [`grant_durations`].
    #[serde(default)]
    pub duration_s: Option<i64>,
    /// For an allow: the `argsDigest` the user reviewed.
    #[serde(default)]
    pub args_digest: Option<String>,
}

/// What the pot reads when the user answered.
fn answer_text(approval: &EffectApproval) -> String {
    let result = match (approval.state, &approval.grant) {
        (ApprovalState::AllowedOnce, _) => {
            "allowed once: make the same call again with the same arguments".to_owned()
        }
        (ApprovalState::AllowedFor, Some(grant)) => format!(
            "allowed: make the same call again with the same arguments; calls of the same \
             kind toward the same target are allowed until {} (Unix ms) unless your settings change",
            grant.expires_at
        ),
        (ApprovalState::Denied, _) => match &approval.deny_reason {
            Some(reason) => format!("denied, reason {}", quoted(reason)),
            None => "denied".to_owned(),
        },
        _ => "answered".to_owned(),
    };
    let target = quoted(&approval.target);
    match &approval.session_id {
        Some(session) => format!(
            "The user answered the call {} toward the target {target} of your work session {session}: {result}. \
             The work session is told too.",
            approval.op
        ),
        None => format!(
            "The user answered your call {} toward the target {target}: {result}.",
            approval.op
        ),
    }
}

/// What a work session reads when the user answered one of its calls.
pub fn work_answer_text(approval: &EffectApproval) -> String {
    let result = match approval.state {
        ApprovalState::AllowedOnce | ApprovalState::AllowedFor => {
            "allowed: make exactly the same call again with the same arguments".to_owned()
        }
        ApprovalState::Denied => match &approval.deny_reason {
            Some(reason) => format!("denied, reason {}. Do not make it again", quoted(reason)),
            None => "denied. Do not make it again".to_owned(),
        },
        _ => "answered".to_owned(),
    };
    format!(
        "The user answered this session's call {} toward the target {}: {result}.",
        approval.op,
        quoted(&approval.target)
    )
}

/// Answer a pending effect approval; every answer wakes the pot.
pub fn answer(
    conn: &mut Connection,
    owner: &str,
    id: &str,
    answer: Answer,
) -> ApiResult<EffectApproval> {
    let reason = match &answer.reason {
        Some(reason) => {
            let reason = reason.trim();
            if reason.chars().count() > MAX_REASON {
                return Err(invalid("reason must be 0 to 2000 characters"));
            }
            Some(reason.to_owned()).filter(|r| !r.is_empty())
        }
        None => None,
    };
    let allow = answer.answer != Decision::Deny;
    if allow && answer.reason.is_some() {
        return Err(invalid("A reason is only for a deny answer"));
    }
    if !allow && answer.args_digest.is_some() {
        return Err(invalid("An arguments digest is only for an allow answer"));
    }
    let duration = match (answer.answer, answer.duration_s) {
        (Decision::AllowFor, Some(duration)) if GRANT_DURATIONS_S.contains(&duration) => {
            Some(duration)
        }
        (Decision::AllowFor, _) => {
            return Err(invalid(
                "durationS is 1800, 7200 or 28800 for an allow_for answer",
            ));
        }
        (_, Some(_)) => return Err(invalid("durationS is only for an allow_for answer")),
        (_, None) => None,
    };
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let current = read(&tx, owner, id)?;
    if let Some(duration) = duration
        && !grant_durations(&current.effect_class, &current.target).contains(&duration)
    {
        return Err(invalid(
            "This call can be allowed for 1800 seconds only (raw page access of a named \
             site), or once only (a page or an outbound shell command whose destination is \
             not known)",
        ));
    }
    match current.state {
        ApprovalState::Pending => {}
        ApprovalState::Expired => return Err(super::approvals::expired()),
        _ => {
            return Err(ApiError::new(
                409,
                "already_answered",
                "This approval was already answered",
            ));
        }
    }
    if allow && answer.args_digest.as_deref() != Some(current.args_digest.as_str()) {
        return Err(ApiError::new(
            400,
            "approval_review_required",
            "Review the call in a current pirc client before allowing it",
        ));
    }
    let now = now_ms();
    let grant_id = match duration {
        Some(duration) => {
            let grant = new_id("egrant");
            let (kind, scope_id) = match &current.session_id {
                Some(session) => ("work_session", session.as_str()),
                None => ("pot", current.pot_id.as_deref().unwrap_or_default()),
            };
            tx.execute(
                "INSERT INTO effect_grants(id,owner_user,pot_id,scope_kind,scope_id,effect_class,
                  target,pot_revision,approval_id,created_at,expires_at,reason)
                 VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
                params![
                    grant,
                    owner,
                    current.pot_id,
                    kind,
                    scope_id,
                    current.effect_class,
                    current.target,
                    current.pot_revision,
                    id,
                    now,
                    now + duration * 1000,
                    current.reason
                ],
            )?;
            Some(grant)
        }
        None => None,
    };
    let state = match answer.answer {
        Decision::Deny => ApprovalState::Denied,
        Decision::AllowOnce => ApprovalState::AllowedOnce,
        Decision::AllowFor => ApprovalState::AllowedFor,
    };
    let changed = tx.execute(
        "UPDATE effect_approvals SET state=?1,deny_reason=?2,answered_at=?3,grant_id=?4
         WHERE id=?5 AND owner_user=?6 AND EXISTS (
           SELECT 1 FROM effect_approval_states
           WHERE id=?5 AND owner_user=?6 AND effective_state='pending')",
        params![
            state,
            if allow { None } else { reason.clone() },
            now,
            grant_id,
            id,
            owner
        ],
    )?;
    if changed != 1 {
        return Err(super::approvals::expired());
    }
    let approval = read(&tx, owner, id)?;
    // The answer to a call of work whose pot was deleted goes to the work
    // session alone ([`super::tool_gate::tell_work`]): no pot is woken.
    if let Some(pot_id) = approval.pot_id.as_deref() {
        if let Some(reason) = &approval.deny_reason {
            let notice = threads::Card::notice(
                "effect_denied",
                Some(pot_id),
                json!({ "op": approval.op, "target": approval.target, "reason": reason }),
            );
            threads::post_notice(
                &tx,
                owner,
                pot_id,
                &format!(
                    "Denied {} toward the target {}, reason {}",
                    approval.op,
                    quoted(&approval.target),
                    quoted(reason)
                ),
                notice,
            )?;
        }
        if let Some(root_id) = &approval.causal_root {
            super::guard::progress(&tx, root_id, pot_id, "approval_answered")?;
        }
        let thread = threads::direct(&tx, owner, pot_id)?;
        let woken = runtime::enqueue(
            &tx,
            owner,
            pot_id,
            NewWake {
                source: Source::Approval,
                thread_id: Some(&thread.id),
                causal_root: approval.causal_root.as_deref(),
                depth: approval.depth,
                from_pot: None,
                caused_by: None,
                purpose: super::guard::purpose(
                    &format!("pot:{pot_id}"),
                    "approval_answer",
                    &format!("effect_approval:{}", approval.id),
                ),
                content: &answer_text(&approval),
                details: json!({
                    "effectApprovalId": approval.id,
                    "potId": pot_id,
                    "sessionId": approval.session_id,
                    "state": approval.state,
                    "op": approval.op,
                    "target": approval.target,
                }),
                // The answer is the Gateway's typed fact, but it names the call
                // the pot made: that material keeps the trust it was made at.
                trust: Trust::parse_or_external(Some(&approval.trust)),
            },
        );
        runtime::unless_stopped(woken)?;
        let (op, target) = (approval.op.clone(), approval.target.clone());
        let verdict = match approval.state {
            ApprovalState::AllowedOnce => Text::EffectAllowedOnce { op, target },
            ApprovalState::AllowedFor => Text::EffectAllowedFor {
                minutes: duration.unwrap_or_default() / 60,
                op,
                target,
            },
            _ => Text::EffectDenied { op, target },
        };
        activity::log(
            &tx,
            owner,
            pot_id,
            Entry::new(Kind::ApprovalAnswered, verdict)
                .toward(Counterpart::User)
                .refs(Refs {
                    effect_approval: Some(approval.id.clone()),
                    ..Refs::default()
                })
                .provenance(Some(InputOrigin::User), None),
        )?;
    }
    tx.commit()?;
    Ok(approval)
}

/// What the card sheet shows beyond the list: the exact arguments the
/// digest covers, all of them (`args`, canonical JSON), and the durations an
/// "allow for" answer may choose.
pub fn detail(conn: &Connection, owner: &str, id: &str) -> ApiResult<Value> {
    let approval = read(conn, owner, id)?;
    let args: String = conn.query_row(
        "SELECT args_json FROM effect_approvals WHERE id=?1 AND owner_user=?2",
        params![id, owner],
        |r| r.get(0),
    )?;
    let mut detail = json!(approval);
    if let Value::Object(map) = &mut detail {
        map.insert("args".into(), Value::String(args));
        let durations = grant_durations(&approval.effect_class, &approval.target);
        map.insert(
            "grantDurationsS".into(),
            Value::Array(durations.iter().map(|d| json!(d)).collect()),
        );
    }
    Ok(detail)
}
