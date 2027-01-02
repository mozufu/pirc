//! The gate on the Node's tool path (plans/security.md, Step 3 and Step 3b;
//! P40, P41).
//!
//! Before the agent of a pot's own session, or of work a pot opened or
//! instructed, runs a tool that the shared table does not let run without
//! asking ([`pirc_protocol::effect::node_gate`]), the Node asks here with the
//! agent operation [`GATE_TOOL_OP`]: the tool's name and its exact
//! arguments. The Gateway is the authority. It finds whose session asks from
//! its own records (the pot's current session, a pot work), never from the
//! request, and decides the call as the pot's attempt with
//! [`super::effects::decide_attempt`]. The answer is one of:
//!
//! - `allowed`: the tool runs;
//! - `refused`, with a code and a message;
//! - `awaiting_approval`, with the card's id: the user is asked, and the pot
//!   (and, for a work session's call, the work session) is told the answer.
//!
//! The Node runs the tool only on `allowed`. On an error or no answer it does
//! not run it. A session that is neither a pot's nor a pot's work is answered
//! `allowed` with scope `none`: the gate does not cover it. Work whose pot
//! was deleted stays open for the user and is decided under the Strict
//! preset at its recorded trust ([`super::tombstone`]).
//!
//! What the Node adds to a request can only make the decision stricter: a
//! class for a shell command that its rules found to write to the network
//! (the stricter of it and the tool's class is used), tools the session ran
//! whose results are outside content (they lower the level), and the page a
//! browser tool acts on (it names the target of a page call).
//!
//! - A pot's raw page access (`web_fetch`, `browser_*`; P40) always needs the
//!   user's approval, even under Trusted. The call states its reason in the
//!   [`PAGE_REASON_ARG`] argument, which only pot sessions have; the
//!   approval is bound to the page and the reason, and an "allow for" answer
//!   is a 30-minute task grant for that page and reason. The card says that
//!   the call uses the pot's own browser profile and its logged-in sites.
//!   Once allowed, the pot's context is external.
//! - A `web_read` names one `http(s)` address of at most 2048 characters.
//!   Without `raw` it is a digest from the reader (Step 3b): refused with
//!   `reader_unavailable` before anything is fetched when no reader model is
//!   usable. Its address is an exit (P41) unless the pot was given exactly
//!   that address (a user's clean message, its own `web_search` result, a
//!   link of an earlier digest) or it matches the pot's outbound allowlist:
//!   such a read is irreversible or outbound, toward `web_read:<address>`,
//!   or toward `web_read:<origin>#sha256:<digest of the address>` when the
//!   address is too long for a target, which is allowed once only. The
//!   address must be in its standard form, as a web address parser writes
//!   it (no `..` or `%2e%2e` segments or backslashes, a lower case host, a
//!   path of at least `/`), else the call is refused with that form: the
//!   browser loads exactly the address decided on, and known addresses are
//!   stored in that form. With
//!   `raw: true` a pot's read is raw page access, as above, toward
//!   `read:<origin>`: its grant covers no `web_fetch` or `browser_*` call,
//!   and theirs does not cover it.
//! - `sandbox_allow_domains` from a pot or from work a pot opened is
//!   refused: their network stays inside the sandbox domain allowlist (P41),
//!   which no approval widens. The Node refuses it as well.
//! - `sandbox_add_folder` from either is refused as well: no approval opens
//!   more of the host to what a pot may have read.
//! - Arguments too long for the agent channel are left out. Such a call runs
//!   only where the preset lets it run or a grant covers it, and is never
//!   made into a card that the user could not review.

use super::activity_text::Text;
use rusqlite::{Connection, OptionalExtension, params};
use serde::Deserialize;
use serde_json::{Value, json};

use pirc_protocol::effect::{
    self, Caller, EffectClass, GATE_TOOL_OP, PAGE_REASON_ARG, PAGE_REASON_MAX,
};
use pirc_protocol::reader::WEB_READ_TOOL;

use super::activity::{self, Counterpart, Entry, Kind, Refs};
use super::effects::{self, Decision, Effect};
use super::gate::{self, Attempt, Call, EffectApproval, Scope};
use super::trust::{self, Trust};
use crate::agent_ops::OpContext;
use crate::app::AppState;
use crate::db::Store;
use crate::error::{ApiError, ApiResult};

/// The longest tool name, what-label and observed list a request may carry.
const MAX_NAME: usize = 64;
const MAX_WHAT: usize = 100;
const MAX_OBSERVED: usize = 64;
const MAX_CALL_ID: usize = 256;
/// Allowed calls kept per session until the Node reports their end.
const ALLOWED_KEPT: usize = 256;
/// The longest host a page target keeps.
const MAX_HOST: usize = 253;

/// A `gate.tool` request from the Node.
#[derive(Clone, Debug, Default, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ToolRequest {
    pub tool: String,
    /// The exact arguments; absent when they were too long to send.
    #[serde(default)]
    pub args: Option<Value>,
    /// The Node's class for this call when its rules classify it more
    /// strictly than its tool (a shell command that writes to the network).
    #[serde(default)]
    pub class: Option<String>,
    /// What that class names (`git push`), for the call's target.
    #[serde(default)]
    pub what: Option<String>,
    /// Where an outbound shell command sends to (`remote origin`, a host),
    /// when its text says it. Part of the target: a grant for an outbound
    /// shell command is bound to it ([`gate::grant_durations`]).
    #[serde(default)]
    pub destination: Option<String>,
    /// Tools the session ran since it last asked whose results are outside
    /// content.
    #[serde(default)]
    pub observed: Vec<String>,
    /// The call's id in the session's events, so that the Node's report of
    /// the call's end can be matched with this decision ([`Allowed`]).
    #[serde(default)]
    pub tool_call_id: Option<String>,
}

/// `None`: not this operation; `Some(Err)`: invalid arguments.
pub fn parse_op(op: &str, args: &Value) -> Option<Result<ToolRequest, ()>> {
    if op != GATE_TOOL_OP {
        return None;
    }
    let request = serde_json::from_value::<ToolRequest>(args.clone()).map_err(|_| ());
    Some(request.and_then(|request| {
        let short = |text: &str, max: usize| !text.is_empty() && text.chars().count() <= max;
        let valid = short(&request.tool, MAX_NAME)
            && request.args.as_ref().is_none_or(Value::is_object)
            && request.what.as_deref().is_none_or(|w| short(w, MAX_WHAT))
            && request.destination.as_deref().is_none_or(|d| {
                short(d, MAX_WHAT) && !d.contains(gate::DESTINATION_SEPARATOR.trim())
            })
            && request
                .class
                .as_deref()
                .is_none_or(|c| EffectClass::parse(c).is_some())
            && request
                .tool_call_id
                .as_deref()
                .is_none_or(|id| short(id, MAX_CALL_ID))
            && request.observed.len() <= MAX_OBSERVED
            && request.observed.iter().all(|t| short(t, MAX_NAME));
        if valid { Ok(request) } else { Err(()) }
    }))
}

/// Whose session asks.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Asking {
    /// The pot's current session.
    Pot(String),
    /// Work the pot opened or instructed.
    Work(String),
    /// Work whose pot was deleted: it stays open for the user and is decided
    /// under Strict at its recorded trust ([`super::tombstone`]).
    Tombstoned,
    /// Not covered by the gate.
    Other,
}

fn asking(conn: &Connection, owner: &str, session_id: &str) -> ApiResult<Asking> {
    if let Some((pot_owner, pot_id)) = super::runtime::pot_of(conn, session_id) {
        return Ok(if pot_owner == owner {
            Asking::Pot(pot_id)
        } else {
            Asking::Other
        });
    }
    let work: Option<String> = conn
        .query_row(
            "SELECT pot_id FROM pot_works WHERE session_id=?1 AND owner_user=?2",
            params![session_id, owner],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(pot_id) = work {
        return Ok(Asking::Work(pot_id));
    }
    Ok(
        if super::tombstone::find(conn, owner, session_id)?.is_some() {
            Asking::Tombstoned
        } else {
            Asking::Other
        },
    )
}

/// What the gate answered.
#[derive(Debug)]
pub enum Answer {
    /// The tool runs. `scope` is `pot`, `work` or `none`; `trust` and
    /// `class` are what the call was decided at (absent for `none`).
    Allowed {
        scope: &'static str,
        trust: Option<Trust>,
        class: Option<EffectClass>,
    },
    Refused(ApiError),
    Awaiting(Box<EffectApproval>),
}

impl Answer {
    pub fn to_json(&self) -> Value {
        match self {
            Self::Allowed {
                scope,
                trust,
                class,
            } => json!({
                "decision": "allowed",
                "scope": scope,
                "trust": trust,
                "class": class,
            }),
            Self::Refused(error) => json!({
                "decision": "refused",
                "code": error.code,
                "message": error.message,
            }),
            Self::Awaiting(approval) => {
                let mut value = gate::awaiting(approval);
                value["decision"] = json!("awaiting_approval");
                value
            }
        }
    }
}

/// The origin (scheme, host and port) of an `http(s)` address, lower case;
/// `None` for anything else.
fn origin_of(url: &str) -> Option<String> {
    let parsed = url::Url::parse(url.trim()).ok()?;
    if !matches!(parsed.scheme(), "http" | "https") || parsed.host_str()?.len() > MAX_HOST {
        return None;
    }
    Some(parsed.origin().ascii_serialization())
}

/// The page a raw page call of `tool` reaches: the address it names, else
/// the session's current tab. A raw `web_read` has its own prefix, `read:`:
/// it loads the page in a fresh browser, so its grant never covers
/// `web_fetch` or `browser_*` on the pot's own browser profile, nor the
/// other way round.
fn page_target(tool: &str, args: &Value) -> String {
    let prefix = if tool == WEB_READ_TOOL {
        "read"
    } else {
        "page"
    };
    // Only the address the call names: a call on the current tab is never
    // matched with a site, whatever the browser last showed.
    match args.get("url").and_then(Value::as_str) {
        Some(url) => match origin_of(url) {
            Some(origin) => format!("{prefix}:{origin}"),
            None => format!("{prefix}:(not a web address)"),
        },
        None => format!("{prefix}:(the current tab)"),
    }
}

/// The standard form of `url`, as a web address parser writes it back,
/// when `url` is not in it (dot segments such as `/a/../b` or `%2e%2e`, a
/// backslash, an upper case host, no `/` path). The browser loads the
/// standard form, so a `web_read` must name exactly that: then the address
/// the gate decides on is the page that is read.
fn standard_form(url: &str) -> Option<String> {
    let parsed = url::Url::parse(url).ok()?;
    (parsed.as_str() != url).then(|| parsed.into())
}

/// The target of a `web_read` of `url`: the exact address, or its origin
/// and a digest of it when the address does not fit a target
/// ([`gate::grant_durations`] then offers no grant).
pub fn read_target(url: &str) -> String {
    let exact = format!("{WEB_READ_TOOL}:{url}");
    if exact.chars().count() <= gate::MAX_TARGET {
        return exact;
    }
    format!(
        "{WEB_READ_TOOL}:{}{}{}",
        origin_of(url).unwrap_or_else(|| "(not a web address)".to_owned()),
        gate::HASHED_TARGET_MARK,
        crate::util::sha256_hex(url)
    )
}

/// The reason a pot's raw page call states (P40).
fn page_reason(args: &Value) -> Result<String, ApiError> {
    let reason = args
        .get(PAGE_REASON_ARG)
        .and_then(Value::as_str)
        .map(str::trim)
        .unwrap_or_default();
    if reason.is_empty() || reason.chars().count() > PAGE_REASON_MAX {
        return Err(ApiError::new(
            400,
            "reason_required",
            format!(
                "Reading a page itself needs a reason: say in `{PAGE_REASON_ARG}` (1 to \
                 {PAGE_REASON_MAX} characters) why a digest of the page is not enough"
            ),
        ));
    }
    Ok(reason.to_owned())
}

/// Record a refusal made before the gate in the pot's activity. Work whose
/// pot was deleted has none: the Node gets the refusal.
fn refused(
    conn: &Connection,
    owner: &str,
    pot_id: Option<&str>,
    session: Option<&str>,
    tool: &str,
    error: ApiError,
) -> ApiResult<Answer> {
    if let Some(pot_id) = pot_id {
        activity::log(
            conn,
            owner,
            pot_id,
            Entry::new(
                Kind::Refused,
                Text::ToolRefused {
                    tool: tool.to_owned(),
                    code: error.code.to_owned(),
                    reason: error.message.clone(),
                },
            )
            .toward(Counterpart::System)
            .refs(Refs {
                session: session.map(str::to_owned),
                ..Refs::default()
            }),
        )?;
    }
    Ok(Answer::Refused(error))
}

/// The level the call would lower: the pot's context, or the work's trust.
fn level(conn: &Connection, asking: &Asking, session_id: &str) -> ApiResult<Trust> {
    Ok(match asking {
        Asking::Pot(pot_id) => trust::context(conn, pot_id)?.trust,
        Asking::Work(_) => trust::stored(
            conn.query_row(
                "SELECT trust FROM pot_works WHERE session_id=?1",
                [session_id],
                |r| r.get(0),
            )
            .optional()?,
        ),
        Asking::Tombstoned => super::tombstone::level(conn, session_id)?,
        Asking::Other => Trust::Clean,
    })
}

/// Decide one tool call of `session_id` (of the owner `owner`, in a session
/// of `mode`), with the configured `models` (the reader model). Call it
/// under the Gateway lock; it records refusals, cards, and the approvals and
/// grants it uses, and lowers levels. Returns the answer and whether a level
/// changed.
pub fn decide(
    conn: &Connection,
    owner: &str,
    session_id: &str,
    mode: &pirc_protocol::Mode,
    models: &pirc_protocol::Models,
    request: &ToolRequest,
) -> ApiResult<(Answer, bool)> {
    let asking = asking(conn, owner, session_id)?;
    let (pot_id, caller, scope) = match &asking {
        Asking::Pot(pot_id) => (Some(pot_id.clone()), Caller::Pot, Scope::Pot),
        Asking::Work(pot_id) => (
            Some(pot_id.clone()),
            Caller::Work,
            Scope::WorkSession(session_id.to_owned()),
        ),
        Asking::Tombstoned => (
            None,
            Caller::Work,
            Scope::WorkSession(session_id.to_owned()),
        ),
        // A pot session that is no longer the pot's (its trust was reset)
        // never acts again.
        Asking::Other if mode.pot => {
            return Ok((
                Answer::Refused(ApiError::new(
                    403,
                    "not_a_pot",
                    "This pot session has ended",
                )),
                false,
            ));
        }
        Asking::Other => {
            return Ok((
                Answer::Allowed {
                    scope: "none",
                    trust: None,
                    class: None,
                },
                false,
            ));
        }
    };
    let before = level(conn, &asking, session_id)?;
    for tool in &request.observed {
        trust::admit_session_tool(conn, session_id, tool)?;
    }
    let session = matches!(asking, Asking::Work(_) | Asking::Tombstoned).then_some(session_id);
    let pot = pot_id.as_deref();
    let tool = request.tool.as_str();
    let answer = 'decided: {
        let Some(table) = effect::tool_call_class(tool, caller, request.args.as_ref()) else {
            break 'decided refused(
                conn,
                owner,
                pot,
                session,
                tool,
                ApiError::new(
                    403,
                    "unclassified_operation",
                    format!("{tool} has no effect class, so it is refused"),
                ),
            )?;
        };
        if caller == Caller::Pot && !mode.allows_tool(tool) {
            break 'decided refused(
                conn,
                owner,
                pot,
                session,
                tool,
                ApiError::new(403, "tool_disabled", format!("{tool} is not a pot's tool")),
            )?;
        }
        // Its Gateway operation is decided when it is asked.
        if effect::decided_at_gateway_op(tool) {
            break 'decided Answer::Allowed {
                scope: if caller == Caller::Pot { "pot" } else { "work" },
                trust: None,
                class: Some(table),
            };
        }
        if tool == "sandbox_allow_domains" {
            break 'decided refused(
                conn,
                owner,
                pot,
                session,
                tool,
                ApiError::new(
                    403,
                    "network_confined",
                    "Network from a pot and from work a pot opened stays inside the sandbox's \
                     domain allowlist; no approval widens it",
                ),
            )?;
        }
        if tool == "sandbox_add_folder" {
            break 'decided refused(
                conn,
                owner,
                pot,
                session,
                tool,
                ApiError::new(
                    403,
                    "folder_confined",
                    "A pot and work a pot opened stay in their own folder; no folder is added",
                ),
            )?;
        }
        let mut class = request
            .class
            .as_deref()
            .and_then(EffectClass::parse)
            .map_or(table, |hint| effect::stricter(table, hint));
        let args = request.args.clone().unwrap_or(Value::Null);
        // A digest read (Step 3b; P41): its address names its target.
        let mut read_toward = None;
        if tool == WEB_READ_TOOL && !args.is_null() {
            let url = args.get("url").and_then(Value::as_str).unwrap_or_default();
            if !crate::reader::web_address(url) {
                break 'decided refused(
                    conn,
                    owner,
                    pot,
                    session,
                    tool,
                    ApiError::new(
                        400,
                        "invalid_input",
                        "web_read reads one http:// or https:// address of at most 2048 \
                         characters",
                    ),
                )?;
            }
            if let Some(standard) = standard_form(url) {
                break 'decided refused(
                    conn,
                    owner,
                    pot,
                    session,
                    tool,
                    ApiError::new(
                        400,
                        "invalid_input",
                        format!("Use the address in its standard form: {standard}"),
                    ),
                )?;
            }
            if !effect::raw_page_call(tool, Some(&args)) {
                if crate::reader::resolve(conn, models, owner)?.is_none() {
                    break 'decided refused(
                        conn,
                        owner,
                        pot,
                        session,
                        tool,
                        ApiError::new(
                            503,
                            crate::reader::READER_UNAVAILABLE,
                            crate::reader::UNAVAILABLE_MESSAGE,
                        ),
                    )?;
                }
                // Work whose pot was deleted has no allowlist and was given
                // no address: such a read is an exit.
                let given = match pot {
                    Some(pot_id) => {
                        let allowlist = super::store::read(conn, owner, pot_id)?
                            .input
                            .trust
                            .outbound_allowlist;
                        super::store::known_url(conn, pot_id, url)?
                            || super::store::outbound_allows(&allowlist, url)
                    }
                    None => false,
                };
                if !given {
                    class = effect::stricter(class, EffectClass::IrreversibleOrOutbound);
                }
                read_toward = Some(read_target(url));
            }
        }
        let page = caller == Caller::Pot && class == EffectClass::RawPageAccess;
        let reason = if page {
            if args.is_null() {
                break 'decided refused(
                    conn,
                    owner,
                    pot,
                    session,
                    tool,
                    ApiError::new(
                        400,
                        "arguments_too_large",
                        "This call's arguments are too long for the user to review",
                    ),
                )?;
            }
            match page_reason(&args) {
                Ok(reason) => Some(reason),
                Err(error) => break 'decided refused(conn, owner, pot, session, tool, error)?,
            }
        } else {
            None
        };
        let target = if page {
            page_target(tool, &args)
        } else if let Some(target) = read_toward {
            target
        } else {
            match (&request.what, &request.destination) {
                (Some(what), Some(to)) => {
                    format!("{tool}:{what}{}{to}", gate::DESTINATION_SEPARATOR)
                }
                (Some(what), None) => format!("{tool}:{what}"),
                (None, _) => format!("tool:{tool}"),
            }
        };
        let call = Call {
            op: tool.to_owned(),
            args,
            approval_id: None,
        };
        let attempt = Attempt {
            call: &call,
            class,
            target,
            scope: scope.clone(),
            own_card: false,
            reason,
        };
        let effect = match &asking {
            Asking::Pot(_) => Effect::UseTool { tool },
            _ => Effect::WorkCall,
        };
        let scope_name = if caller == Caller::Pot { "pot" } else { "work" };
        let allowed = |conn: &Connection| -> ApiResult<Answer> {
            Ok(Answer::Allowed {
                scope: scope_name,
                trust: Some(level(conn, &asking, session_id)?),
                class: Some(class),
            })
        };
        match pot {
            Some(pot_id) => {
                match effects::decide_attempt(conn, owner, pot_id, &effect, &attempt)? {
                    Decision::Allowed(_) => allowed(conn)?,
                    Decision::Refused(error) => Answer::Refused(error),
                    Decision::AwaitingApproval(approval) => Answer::Awaiting(approval),
                }
            }
            None => match super::tombstone::decide_attempt(conn, owner, &attempt)? {
                super::tombstone::Verdict::Allowed => allowed(conn)?,
                super::tombstone::Verdict::Refused(error) => Answer::Refused(error),
                super::tombstone::Verdict::Awaiting(approval) => Answer::Awaiting(approval),
            },
        }
    };
    let changed = level(conn, &asking, session_id)? != before;
    Ok((answer, changed))
}

/// Answer the Node's `gate.tool` for `context`'s session.
pub async fn run_op(app: &AppState, context: &OpContext, request: ToolRequest) -> ApiResult<Value> {
    let owner = context.user.as_str();
    let models = app.models();
    let conn = app.db.lock();
    // What the session's tools read before this call is recorded first.
    trust::drain_observed(app, &conn, &context.session.id)?;
    let (answer, changed) = crate::db::atomic(&conn, |conn| {
        decide(
            conn,
            owner,
            &context.session.id,
            &context.mode,
            &models,
            &request,
        )
    })?;
    if changed {
        app.pots_changed(owner);
    }
    if let (Answer::Allowed { scope, .. }, Some(call)) = (&answer, &request.tool_call_id)
        && *scope != "none"
    {
        app.slots
            .get_or_init(Allowed::default)
            .record(&context.session.id, call);
    }
    match &answer {
        Answer::Awaiting(approval) => {
            gate::announce(app, &conn, owner, approval);
        }
        Answer::Refused(_) => app.activity_changed(owner),
        Answer::Allowed { .. } if changed => app.activity_changed(owner),
        Answer::Allowed { .. } => {}
    }
    Ok(answer.to_json())
}

/// Tell the work session whose call the user answered. The pot is woken
/// with the answer too ([`gate::answer`]). A failed delivery is logged; the
/// call still waits for nothing, and the pot can instruct the work again.
pub async fn tell_work(app: &AppState, owner: &str, approval: &EffectApproval) {
    let Some(session_id) = &approval.session_id else {
        return;
    };
    // While an update drains, no run starts: the answer is not told, as when
    // its delivery fails, and the pot can instruct the work again.
    if crate::updates::drain::fenced(&app.db.lock()).unwrap_or(true) {
        crate::log::warn_event(
            "approval_not_told",
            format!(
                "approval {} not told to work session {session_id}: pirc is updating",
                approval.id
            ),
        )
        .id("session", session_id)
        .id("approval", &approval.id)
        .code("updating")
        .emit();
        return;
    }
    let session = match app.db.lock().get_session(session_id) {
        Ok(session) => session,
        Err(error) => {
            crate::log::warn_event(
                "approval_not_told",
                format!(
                    "approval {} for work session {session_id} failed",
                    approval.id
                ),
            )
            .id("session", session_id)
            .id("approval", &approval.id)
            .code(error.code)
            .emit();
            return;
        }
    };
    let message = json!({
        "customType": "pot-approval",
        "content": gate::work_answer_text(approval),
        "details": {
            "origin": pirc_protocol::InputOrigin::System,
            "potId": approval.pot_id,
            "effectApprovalId": approval.id,
            "state": approval.state,
            // The answer is the Gateway's fact, but it names the call the
            // work made: it keeps the trust that call was made at.
            "trust": Trust::parse_or_external(Some(&approval.trust)),
        },
    });
    if let super::delivery::Sent::Refused(_)
    | super::delivery::Sent::Offline(_)
    | super::delivery::Sent::Gone(_)
    | super::delivery::Sent::Uncertain(_) =
        super::delivery::send(app, &session, owner, message).await
    {
        crate::log::warn_event(
            "approval_not_told",
            format!(
                "approval {} not told to work session {session_id}",
                approval.id
            ),
        )
        .id("session", session_id)
        .id("approval", &approval.id)
        .emit();
    }
}

/// The calls the gate allowed in pot and pot work sessions, by session,
/// until the Node reports that each ended. A call of a gated tool that
/// ended without one ran without the gate's answer ([`ended_unasked`]).
/// Kept in memory: after a restart, a session with a run that could still
/// report the end of an earlier call is external anyway
/// ([`trust::gateway_started`], [`trust::running_at_register`]).
#[derive(Default)]
pub struct Allowed(
    std::sync::Mutex<std::collections::HashMap<String, std::collections::VecDeque<String>>>,
);

impl Allowed {
    fn calls(
        &self,
    ) -> std::sync::MutexGuard<
        '_,
        std::collections::HashMap<String, std::collections::VecDeque<String>>,
    > {
        self.0
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    pub fn record(&self, session_id: &str, call_id: &str) {
        let mut calls = self.calls();
        let kept = calls.entry(session_id.to_owned()).or_default();
        if kept.len() >= ALLOWED_KEPT {
            kept.pop_front();
        }
        kept.push_back(call_id.to_owned());
    }

    /// A call that failed or was cancelled is over too: its record goes, so
    /// that it cannot push a running call's record out. It is not judged
    /// ([`ended_call`]).
    pub fn forget_failed(&self, session_id: &str, data: Option<&Value>) {
        if let Some(data) = data
            && data.get("type").and_then(Value::as_str) == Some("tool_execution_end")
            && data.get("isError").and_then(Value::as_bool) == Some(true)
            && let Some(call_id) = data.get("toolCallId").and_then(Value::as_str)
        {
            self.take(session_id, call_id);
        }
    }

    /// Whether the gate allowed `call_id`; the record is used up.
    pub fn take(&self, session_id: &str, call_id: &str) -> bool {
        let mut calls = self.calls();
        let Some(kept) = calls.get_mut(session_id) else {
            return false;
        };
        let Some(index) = kept.iter().position(|kept| kept == call_id) else {
            return false;
        };
        kept.remove(index);
        if kept.is_empty() {
            calls.remove(session_id);
        }
        true
    }
}

/// The `ptc` wrappers: the agent asks about each of their operations, not
/// about the wrapper call.
const WRAPPERS: [&str; 3] = ["code", "ptc", "ptc_docs"];

/// A call the Node reports as ended without an error: `(tool, call id)`,
/// for a tool the gate may decide (not a plain read, not a Gateway
/// operation, not a `ptc` wrapper whose operations are each decided).
pub fn ended_call(data: Option<&Value>) -> Option<(String, String)> {
    let data = data?;
    if data.get("type").and_then(Value::as_str) != Some("tool_execution_end")
        || data.get("isError").and_then(Value::as_bool) != Some(false)
    {
        return None;
    }
    let tool = data.get("toolName").and_then(Value::as_str)?;
    let call = data.get("toolCallId").and_then(Value::as_str)?;
    if WRAPPERS.contains(&tool) {
        return None;
    }
    let asked = [Caller::Pot, Caller::Work]
        .iter()
        .any(|caller| effect::node_gate(tool, *caller) != effect::NodeGate::Run);
    asked.then(|| (tool.to_owned(), call.to_owned()))
}

/// A pot's or pot work's call of `tool` ended without the gate having
/// allowed it: the session's level becomes external and the pot's activity
/// says so. Returns the owner when something was recorded.
pub fn ended_unasked(
    conn: &Connection,
    allowed: &Allowed,
    session_id: &str,
    tool: &str,
    call_id: &str,
) -> ApiResult<Option<String>> {
    if allowed.take(session_id, call_id) {
        return Ok(None);
    }
    let pot = super::runtime::pot_of(conn, session_id);
    let caller = if pot.is_some() {
        Caller::Pot
    } else {
        Caller::Work
    };
    if effect::node_gate(tool, caller) == effect::NodeGate::Run {
        return Ok(None);
    }
    let (owner, pot_id) = match pot {
        Some(found) => found,
        None => {
            let work: Option<(String, String)> = conn
                .query_row(
                    "SELECT owner_user,pot_id FROM pot_works WHERE session_id=?1",
                    [session_id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()?;
            match work {
                Some(found) => found,
                None => {
                    // Work whose pot was deleted: it has no pot to tell, and
                    // its trust goes down all the same.
                    let tombstoned: Option<String> = conn
                        .query_row(
                            "SELECT owner_user FROM pot_work_tombstones WHERE session_id=?1",
                            [session_id],
                            |r| r.get(0),
                        )
                        .optional()?;
                    let Some(owner) = tombstoned else {
                        return Ok(None);
                    };
                    trust::admit_session(
                        conn,
                        session_id,
                        &Text::OutsideUnanswered {
                            tool: tool.to_owned(),
                        },
                    )?;
                    crate::log::warn_event(
                        "tool_gate_unanswered",
                        format!("session {session_id}: a tool ran without the gate's answer"),
                    )
                    .id("session", session_id)
                    .id("tool", tool)
                    .emit();
                    return Ok(Some(owner));
                }
            }
        }
    };
    trust::admit_session(
        conn,
        session_id,
        &Text::OutsideUnanswered {
            tool: tool.to_owned(),
        },
    )?;
    let session = (caller == Caller::Work).then(|| session_id.to_owned());
    activity::log(
        conn,
        &owner,
        &pot_id,
        Entry::new(Kind::Refused, {
            let tool = tool.to_owned();
            if session.is_some() {
                Text::ToolUnansweredWork { tool }
            } else {
                Text::ToolUnansweredPot { tool }
            }
        })
        .toward(Counterpart::System)
        .refs(Refs {
            session,
            ..Refs::default()
        }),
    )?;
    crate::log::warn_event(
        "tool_gate_unanswered",
        format!("session {session_id}: a tool ran without the pot gate's answer"),
    )
    .id("session", session_id)
    .id("tool", tool)
    .emit();
    Ok(Some(owner))
}
