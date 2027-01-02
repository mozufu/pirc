//! Pot records (plans/pots.md, Data model): create with every section at once,
//! read, update by section with a revision check, pause/resume/archive, and the
//! owner-wide settings. All queries are owner-scoped.

use super::activity_text::Text;
use std::collections::HashMap;

use rusqlite::{Connection, OptionalExtension, Row, TransactionBehavior, params};
use serde::{Deserialize, Serialize};

use super::activity::{Counterpart, Entry, Kind};
use super::appearance::{self, Appearance};
use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, now_ms};

/// Pots one owner may have, archived ones included.
pub const MAX_POTS: i64 = 32;
const MAX_RESPONSIBILITIES: usize = 50;
const MAX_SCOPES: usize = 100;
const MAX_LOCATIONS: usize = 50;
const MAX_FALLBACKS: usize = 19;
const MAX_WORK_MODELS: usize = 50;
const MAX_OUTBOUND: usize = 50;
const MAX_OUTBOUND_ENTRY: usize = 512;

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

fn text(value: &str, field: &str, min: usize, max: usize) -> ApiResult<String> {
    let value = value.trim();
    let count = value.chars().count();
    if count < min || count > max {
        return Err(invalid(&format!(
            "{field} must be {min} to {max} characters"
        )));
    }
    Ok(value.to_owned())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Reach {
    Answer,
    Observe,
    Work,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DmRule {
    All,
    Selected,
    Off,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PotState {
    Active,
    Paused,
    Archived,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ScopeKind {
    Project,
    Workspace,
    Session,
    Calendar,
    Schedules,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Access {
    Read,
    Write,
}

/// How long a pot's answers are (P93).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AnswerLength {
    #[default]
    Short,
    Normal,
    Detailed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ModelMode {
    Direct,
    Ask,
}

macro_rules! text_enum {
    ($type:ty { $($variant:ident = $text:literal),* $(,)? }) => {
        impl $type {
            pub fn as_str(self) -> &'static str {
                match self { $(Self::$variant => $text),* }
            }
            pub fn parse(text: &str) -> Option<Self> {
                match text { $($text => Some(Self::$variant),)* _ => None }
            }
        }
        crate::db::sql_text_enum!($type);
    };
}
pub(crate) use text_enum;
text_enum!(Reach { Answer = "answer", Observe = "observe", Work = "work" });
text_enum!(DmRule { All = "all", Selected = "selected", Off = "off" });
text_enum!(PotState { Active = "active", Paused = "paused", Archived = "archived" });
text_enum!(ScopeKind {
    Project = "project",
    Workspace = "workspace",
    Session = "session",
    Calendar = "calendar",
    Schedules = "schedules",
});
text_enum!(Access { Read = "read", Write = "write" });
text_enum!(AnswerLength { Short = "short", Normal = "normal", Detailed = "detailed" });
text_enum!(ModelMode { Direct = "direct", Ask = "ask" });

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Profile {
    pub name: String,
    /// How the pot looks (`appearance.rs`). A read always has it; a write
    /// without it keeps the stored look (a new pot gets the next unused
    /// creature).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub appearance: Option<Appearance>,
    /// Read only: the 1 to 5 colour derived from the appearance, for an older
    /// app ([`Appearance::legacy_color`]). A write may still send it (an older
    /// app does); it is checked to be 1 to 5 and then ignored.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub avatar_color: Option<u8>,
    /// Sent by an older app, which set a pot's picture this way: accepted and
    /// ignored. A pot's picture is `appearance.image`.
    #[serde(default, skip_serializing)]
    pub avatar_image: Option<String>,
    #[serde(default)]
    pub personality: String,
    /// A read always has it; a write without it keeps the stored one (a new
    /// pot answers briefly).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub answer_length: Option<AnswerLength>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Responsibility {
    pub title: String,
    #[serde(default)]
    pub detail: String,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Work {
    #[serde(default)]
    pub intro: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub responsibilities: Vec<Responsibility>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Scope {
    pub kind: ScopeKind,
    #[serde(default)]
    pub r#ref: String,
    #[serde(default)]
    pub lead: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Location {
    pub workspace_id: String,
    pub access: Access,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Dm {
    pub send: DmRule,
    pub receive: DmRule,
    /// Pots this one may message when `send` is `selected`.
    #[serde(default)]
    pub send_to: Vec<String>,
    /// Pots this one accepts messages from when `receive` is `selected`.
    #[serde(default)]
    pub receive_from: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Permissions {
    pub reach: Reach,
    #[serde(default)]
    pub observe: Vec<Scope>,
    pub dm: Dm,
    #[serde(default)]
    pub work_locations: Vec<Location>,
    pub max_concurrent_works: u32,
    /// Money per calendar month, micro-US-dollars; `None` is no money limit.
    pub budget_money_month_micros: Option<u64>,
    /// Tokens per calendar day; `None` is no token limit. Both may be `None`
    /// only once the user has confirmed it ([`limits_unconfirmed`]); the
    /// owner-wide caps still apply.
    pub budget_tokens_day: Option<u64>,
}

impl Permissions {
    /// Whether both limits are off: nothing of the pot's own stops its
    /// spending.
    pub fn no_limits(&self) -> bool {
        self.budget_money_month_micros.is_none() && self.budget_tokens_day.is_none()
    }
}

/// A save that would turn off both limits without the user's confirmation.
fn limits_unconfirmed() -> ApiError {
    ApiError::new(
        409,
        "limits_unconfirmed",
        "With both limits off the pot wakes by itself and no limit of its own stops its \
         spending. Confirm this to save it.",
    )
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ModelChoice {
    pub provider: String,
    pub model: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct WorkModel {
    pub provider: String,
    pub model: String,
    pub mode: ModelMode,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Models {
    pub main: ModelChoice,
    #[serde(default)]
    pub fallbacks: Vec<ModelChoice>,
    pub thinking: String,
    #[serde(default)]
    pub thinking_auto: bool,
    #[serde(default)]
    pub work_models: Vec<WorkModel>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Autonomy {
    /// Seconds between autonomy reviews; `None` turns them off.
    pub interval_s: Option<u64>,
}

/// How trust limits the pot (plans/security.md, Step 3): its preset, the
/// destinations it may reach at external trust (P41) and whether its browser
/// keeps its logins (P49). Changing any is a permission change: it moves the
/// pot's revision like every update, so approvals and grants bound to the
/// old revision end.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct TrustSettings {
    #[serde(default)]
    pub preset: super::trust::TrustPreset,
    /// `https://` URL prefixes a pot may read at external trust without the
    /// read counting as an exit; empty by default. A URL matches an entry
    /// when it starts with it and the entry ends at a `/`, `?` or the end of
    /// the URL's host (step 3b applies it to `web_read`).
    #[serde(default)]
    pub outbound_allowlist: Vec<String>,
    /// Keep browser logins (P49): the pot's sessions share one browser
    /// profile that stays until the pot is deleted or this is turned off.
    /// Off by default: a pot's browser starts signed out each time. The
    /// profile holds logins, so the step 5 combination counts it as sensitive
    /// access.
    #[serde(default)]
    pub keep_browser_logins: bool,
}

/// One outbound allowlist entry, normalized: `https://`, a host without user
/// information, no fragment, no whitespace.
fn outbound_entry(entry: &str) -> ApiResult<String> {
    let entry = entry.trim();
    let rest = entry
        .strip_prefix("https://")
        .ok_or_else(|| invalid("Outbound allowlist entries start with https://"))?;
    let host = rest.split(['/', '?']).next().unwrap_or_default();
    if host.is_empty()
        || host.contains('@')
        || entry.chars().count() > MAX_OUTBOUND_ENTRY
        || entry.contains('#')
        || entry.chars().any(|c| c.is_whitespace() || c.is_control())
    {
        return Err(invalid(
            "An outbound allowlist entry is an https:// URL prefix with a host",
        ));
    }
    Ok(format!(
        "https://{}{}",
        host.to_ascii_lowercase(),
        &rest[host.len()..]
    ))
}

/// Everything a pot is created with (the four steps of the design).
///
/// A request that leaves `autonomy` out gets the review default of its
/// reach ([`default_autonomy`]); `{"intervalS": null}` is an explicit off.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", from = "PotInputWire")]
pub struct PotInput {
    pub profile: Profile,
    pub work: Work,
    pub permissions: Permissions,
    pub models: Models,
    pub autonomy: Autonomy,
    pub trust: TrustSettings,
}

/// What a create request carries: [`PotInput`] with the review interval
/// still optional, so the default can follow the reach.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct PotInputWire {
    profile: Profile,
    work: Work,
    permissions: Permissions,
    models: Models,
    autonomy: Option<Autonomy>,
    #[serde(default)]
    trust: TrustSettings,
}

impl From<PotInputWire> for PotInput {
    fn from(wire: PotInputWire) -> Self {
        let autonomy = wire
            .autonomy
            .unwrap_or_else(|| default_autonomy(wire.permissions.reach));
        PotInput {
            profile: wire.profile,
            work: wire.work,
            permissions: wire.permissions,
            models: wire.models,
            autonomy,
            trust: wire.trust,
        }
    }
}

/// The review a new pot gets when the request names none (2026-12-10, P61):
/// a pot that only answers does not start on its own (off); the others
/// review every 2 days.
pub fn default_autonomy(reach: Reach) -> Autonomy {
    Autonomy {
        interval_s: match reach {
            Reach::Answer => None,
            Reach::Observe | Reach::Work => Some(172_800),
        },
    }
}

/// A partial update: each present section replaces that section whole.
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PotPatch {
    pub revision: i64,
    pub profile: Option<Profile>,
    pub work: Option<Work>,
    pub permissions: Option<Permissions>,
    pub models: Option<Models>,
    pub autonomy: Option<Autonomy>,
    pub trust: Option<TrustSettings>,
    /// The user confirmed the capability combination this save results in
    /// (plans/security.md, Step 5; see `combination.rs`).
    #[serde(default)]
    pub confirm_combination: bool,
    /// The user confirmed that this save turns off both of the pot's limits.
    /// A save of a pot that already has none needs no confirmation.
    #[serde(default)]
    pub confirm_no_limits: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Pot {
    pub id: String,
    pub state: PotState,
    pub revision: i64,
    pub created_at: i64,
    pub updated_at: i64,
    pub session_id: Option<String>,
    #[serde(flatten)]
    pub input: PotInput,
}

pub const THINKING: [&str; 7] = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];

impl PotInput {
    /// Shape and limits only; whether models, workspaces and peers exist is
    /// checked against the owner's data by [`validate_references`].
    fn normalize(mut self) -> ApiResult<Self> {
        let p = &mut self.profile;
        p.name = text(&p.name, "name", 1, 40)?;
        if p.avatar_color.is_some_and(|c| !(1..=5).contains(&c)) {
            return Err(invalid("avatarColor must be 1 to 5"));
        }
        // Read only (see `Profile`).
        p.avatar_color = None;
        p.avatar_image = None;
        if let Some(look) = &p.appearance {
            look.validate()?;
        }
        p.personality = text(&p.personality, "personality", 0, 8000)?;
        let w = &mut self.work;
        w.intro = text(&w.intro, "intro", 0, 200)?;
        w.description = text(&w.description, "description", 0, 8000)?;
        if w.responsibilities.len() > MAX_RESPONSIBILITIES {
            return Err(invalid("Too many responsibilities"));
        }
        for r in &mut w.responsibilities {
            r.title = text(&r.title, "responsibility title", 1, 200)?;
            r.detail = text(&r.detail, "responsibility detail", 0, 2000)?;
        }
        let perm = &self.permissions;
        if perm.observe.len() > MAX_SCOPES || perm.work_locations.len() > MAX_LOCATIONS {
            return Err(invalid("Too many scopes or work locations"));
        }
        if perm.max_concurrent_works > 16 {
            return Err(invalid("maxConcurrentWorks must be 0 to 16"));
        }
        if perm.reach != Reach::Work && !perm.work_locations.is_empty() {
            return Err(invalid("Only a pot that may start work has work locations"));
        }
        if perm.reach == Reach::Answer && !perm.observe.is_empty() {
            return Err(invalid("A pot that only answers observes nothing"));
        }
        for scope in &perm.observe {
            let global = matches!(scope.kind, ScopeKind::Calendar | ScopeKind::Schedules);
            if global != scope.r#ref.is_empty() || scope.r#ref.len() > 256 {
                return Err(invalid(
                    "Observe scopes name a source, except calendar and schedules",
                ));
            }
        }
        let m = &self.models;
        if m.fallbacks.len() > MAX_FALLBACKS || m.work_models.len() > MAX_WORK_MODELS {
            return Err(invalid("Too many models"));
        }
        if !THINKING.contains(&m.thinking.as_str()) {
            return Err(invalid("Unknown thinking level"));
        }
        if self.permissions.reach != Reach::Work && !m.work_models.is_empty() {
            return Err(invalid("Only a pot that may start work has work models"));
        }
        if let Some(interval) = self.autonomy.interval_s
            && !(3_600..=31_536_000).contains(&interval)
        {
            return Err(invalid("The autonomy interval is 1 hour to 1 year, or off"));
        }
        let allowlist = &mut self.trust.outbound_allowlist;
        if allowlist.len() > MAX_OUTBOUND {
            return Err(invalid("Too many outbound allowlist entries"));
        }
        let mut entries = allowlist
            .iter()
            .map(|entry| outbound_entry(entry))
            .collect::<ApiResult<Vec<_>>>()?;
        entries.sort();
        entries.dedup();
        *allowlist = entries;
        Ok(self)
    }
}

/// Whether a conversation or folder was deleted.
pub(super) fn gone(conn: &Connection, kind: ScopeKind, id: &str) -> ApiResult<bool> {
    let sql = match kind {
        ScopeKind::Session => {
            "SELECT NOT EXISTS(SELECT 1 FROM sessions WHERE id=?1)
                 OR EXISTS(SELECT 1 FROM unavailable_sessions WHERE session_id=?1)"
        }
        ScopeKind::Workspace | ScopeKind::Project => {
            "SELECT NOT EXISTS(SELECT 1 FROM workspaces WHERE id=?1)
                 OR EXISTS(SELECT 1 FROM workspace_deletions WHERE workspace_id=?1)"
        }
        ScopeKind::Calendar | ScopeKind::Schedules => return Ok(false),
    };
    Ok(conn.query_row(sql, [id], |r| r.get(0))?)
}

/// Peers must be the owner's other pots; locations known workspaces (the API
/// also checks the owner can see them).
fn validate_references(
    conn: &Connection,
    owner: &str,
    pot_id: Option<&str>,
    input: &PotInput,
) -> ApiResult<()> {
    if let Some(look) = &input.profile.appearance {
        appearance::require_images(conn, owner, look)?;
    }
    let dm = &input.permissions.dm;
    for peer in dm.send_to.iter().chain(&dm.receive_from) {
        let owned: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM pots WHERE id=?1 AND owner_user=?2)",
            params![peer, owner],
            |r| r.get(0),
        )?;
        if !owned || Some(peer.as_str()) == pot_id {
            return Err(invalid("Message peers must be your other pots"));
        }
    }
    for location in &input.permissions.work_locations {
        let owned: bool = conn.query_row(
            // Work without a project is not one to send a pot to.
            "SELECT EXISTS(SELECT 1 FROM workspaces WHERE id=?1 AND id!=host_id||':'||?2)",
            [
                location.workspace_id.as_str(),
                pirc_config::STANDALONE_WORKSPACE_ID,
            ],
            |r| r.get(0),
        )?;
        // One the pot already has and that was deleted since may stay.
        let kept: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM pot_work_locations WHERE pot_id=?1 AND workspace_id=?2)",
            params![pot_id, location.workspace_id],
            |r| r.get(0),
        )?;
        if !owned && !kept {
            return Err(invalid("Work locations must be your workspaces"));
        }
    }
    Ok(())
}

fn write_sections(conn: &Connection, id: &str, input: &PotInput, replace: bool) -> ApiResult<()> {
    if replace {
        for table in [
            "pot_responsibilities",
            "pot_observe_scopes",
            "pot_dm_peers",
            "pot_work_locations",
            "pot_models",
            "pot_work_models",
            "pot_outbound_allowlist",
        ] {
            conn.execute(&format!("DELETE FROM {table} WHERE pot_id=?1"), [id])?;
        }
    }
    for (position, r) in input.work.responsibilities.iter().enumerate() {
        conn.execute(
            "INSERT INTO pot_responsibilities(id,pot_id,title,detail,position) VALUES(?1,?2,?3,?4,?5)",
            params![new_id("resp"), id, r.title, r.detail, position as i64],
        )?;
    }
    let perm = &input.permissions;
    conn.execute(
        "INSERT INTO pot_permissions(pot_id,reach,dm_send,dm_receive,max_concurrent_works,
          budget_money_month_micros,budget_tokens_day,trust_preset,keep_browser_logins)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9)
         ON CONFLICT(pot_id) DO UPDATE SET reach=excluded.reach,dm_send=excluded.dm_send,
          dm_receive=excluded.dm_receive,max_concurrent_works=excluded.max_concurrent_works,
          budget_money_month_micros=excluded.budget_money_month_micros,
          budget_tokens_day=excluded.budget_tokens_day,trust_preset=excluded.trust_preset,
          keep_browser_logins=excluded.keep_browser_logins",
        params![
            id,
            perm.reach,
            perm.dm.send,
            perm.dm.receive,
            perm.max_concurrent_works,
            perm.budget_money_month_micros.map(|v| v as i64),
            perm.budget_tokens_day.map(|v| v as i64),
            input.trust.preset.as_str(),
            input.trust.keep_browser_logins,
        ],
    )?;
    for entry in &input.trust.outbound_allowlist {
        conn.execute(
            "INSERT OR IGNORE INTO pot_outbound_allowlist(pot_id,entry) VALUES(?1,?2)",
            params![id, entry],
        )?;
    }
    for scope in &perm.observe {
        conn.execute(
            "INSERT OR REPLACE INTO pot_observe_scopes(pot_id,kind,ref,lead) VALUES(?1,?2,?3,?4)",
            params![id, scope.kind, scope.r#ref, scope.lead],
        )?;
    }
    for (peers, direction) in [
        (&perm.dm.send_to, "send"),
        (&perm.dm.receive_from, "receive"),
    ] {
        for peer in peers {
            conn.execute(
                "INSERT OR IGNORE INTO pot_dm_peers(pot_id,peer_pot_id,direction) VALUES(?1,?2,?3)",
                params![id, peer, direction],
            )?;
        }
    }
    for location in &perm.work_locations {
        conn.execute(
            "INSERT OR REPLACE INTO pot_work_locations(pot_id,workspace_id,access) VALUES(?1,?2,?3)",
            params![id, location.workspace_id, location.access],
        )?;
    }
    let models = &input.models;
    for (position, choice) in std::iter::once(&models.main)
        .chain(&models.fallbacks)
        .enumerate()
    {
        conn.execute(
            "INSERT INTO pot_models(pot_id,position,provider,model) VALUES(?1,?2,?3,?4)",
            params![id, position as i64, choice.provider, choice.model],
        )?;
    }
    for work in &models.work_models {
        conn.execute(
            "INSERT OR REPLACE INTO pot_work_models(pot_id,provider,model,mode) VALUES(?1,?2,?3,?4)",
            params![id, work.provider, work.model, work.mode],
        )?;
    }
    conn.execute(
        "INSERT INTO pot_runtime(pot_id,thinking,thinking_auto,autonomy_interval_s,autonomy_trust,thinking_trust)
         VALUES(?1,?2,?3,?4,'clean','clean')
         ON CONFLICT(pot_id) DO UPDATE SET thinking=excluded.thinking,
          thinking_auto=excluded.thinking_auto,autonomy_interval_s=excluded.autonomy_interval_s",
        params![
            id,
            models.thinking,
            models.thinking_auto,
            input.autonomy.interval_s.map(|s| s as i64),
        ],
    )?;
    Ok(())
}

/// Without the capability combination check, and without any confirmation:
/// tests only.
#[cfg(test)]
pub fn create(conn: &mut Connection, owner: &str, input: PotInput) -> ApiResult<Pot> {
    create_checked(conn, owner, input, None, false)
}

/// [`create_once`] for a form without a creation ID.
#[cfg(test)]
pub fn create_checked(
    conn: &mut Connection,
    owner: &str,
    input: PotInput,
    check: Option<&super::combination::Check>,
    no_limits_confirmed: bool,
) -> ApiResult<Pot> {
    create_once(conn, owner, input, check, no_limits_confirmed, None)
}

/// Creates a pot after the other refusals run the user's capability
/// combination check, storing its confirmation in the same transaction. For a
/// form that sends `creation`, its creation ID, the pot it made before is
/// returned as it is.
pub fn create_once(
    conn: &mut Connection,
    owner: &str,
    input: PotInput,
    check: Option<&super::combination::Check>,
    no_limits_confirmed: bool,
    creation: Option<&str>,
) -> ApiResult<Pot> {
    let input = input.normalize()?;
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let id = match creation {
        Some(creation) => {
            match super::creations::id(&tx, owner, super::creations::Kind::Pot, creation)? {
                super::creations::Id::Made(id) => return read(&tx, owner, &id),
                super::creations::Id::New(id) => id,
            }
        }
        None => new_id("pot"),
    };
    let count: i64 = tx.query_row(
        &format!("SELECT count(*) FROM pots p WHERE p.owner_user=?1 AND {LIVE}"),
        [owner],
        |r| r.get(0),
    )?;
    if count >= MAX_POTS {
        return Err(too_many());
    }
    validate_references(&tx, owner, None, &input)?;
    if input.permissions.no_limits() && !no_limits_confirmed {
        return Err(limits_unconfirmed());
    }
    let confirmed = match check {
        Some(check) => Some(check.needs(&input)?),
        None => None,
    };
    let stamp = now_ms();
    let p = &input.profile;
    // Before the insert: the new pot must not count as wearing the default.
    let look = match &p.appearance {
        Some(look) => look.clone(),
        None => appearance::next_creature(&tx, owner)?,
    };
    tx.execute(
        "INSERT INTO pots(id,owner_user,name,personality,intro,work_description,created_at,
          updated_at,answer_length)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?7,?8)",
        params![
            id,
            owner,
            p.name,
            p.personality,
            input.work.intro,
            input.work.description,
            stamp,
            p.answer_length.unwrap_or_default()
        ],
    )?;
    appearance::write(&tx, owner, &id, &look)?;
    write_sections(&tx, &id, &input, false)?;
    // A new pot's context has admitted nothing yet.
    tx.execute(
        "UPDATE pot_runtime SET context_trust='clean',context_started_at=?2 WHERE pot_id=?1",
        params![id, stamp],
    )?;
    let pot = read(&tx, owner, &id)?;
    if let Some(confirmed) = confirmed {
        super::combination::record(&tx, &id, pot.revision, confirmed)?;
    }
    super::activity::log(
        &tx,
        owner,
        &id,
        Entry::new(
            Kind::Created,
            Text::Created {
                name: pot.input.profile.name.clone(),
            },
        )
        .toward(Counterpart::User),
    )?;
    tx.commit()?;
    Ok(pot)
}

fn base(row: &Row) -> rusqlite::Result<(Pot, String)> {
    let look = appearance::from_row(row, 22)?;
    Ok((
        Pot {
            id: row.get(0)?,
            state: row.get(1)?,
            revision: row.get(2)?,
            created_at: row.get(3)?,
            updated_at: row.get(4)?,
            session_id: row.get(5)?,
            input: PotInput {
                profile: Profile {
                    name: row.get(6)?,
                    avatar_color: Some(look.legacy_color()),
                    avatar_image: None,
                    appearance: Some(look),
                    personality: row.get(7)?,
                    answer_length: Some(row.get(33)?),
                },
                work: Work {
                    intro: row.get(8)?,
                    description: row.get(9)?,
                    responsibilities: Vec::new(),
                },
                permissions: Permissions {
                    reach: row.get(10)?,
                    observe: Vec::new(),
                    dm: Dm {
                        send: row.get(11)?,
                        receive: row.get(12)?,
                        send_to: Vec::new(),
                        receive_from: Vec::new(),
                    },
                    work_locations: Vec::new(),
                    max_concurrent_works: row.get(13)?,
                    budget_money_month_micros: row.get::<_, Option<i64>>(14)?.map(|v| v as u64),
                    budget_tokens_day: row.get::<_, Option<i64>>(15)?.map(|v| v as u64),
                },
                models: Models {
                    main: ModelChoice {
                        provider: String::new(),
                        model: String::new(),
                    },
                    fallbacks: Vec::new(),
                    thinking: row.get(16)?,
                    thinking_auto: row.get(17)?,
                    work_models: Vec::new(),
                },
                autonomy: Autonomy {
                    interval_s: row.get::<_, Option<i64>>(18)?.map(|s| s as u64),
                },
                trust: TrustSettings {
                    // The column's CHECK keeps it one of the presets.
                    preset: super::trust::TrustPreset::parse(&row.get::<_, String>(20)?)
                        .unwrap_or(super::trust::TrustPreset::Strict),
                    outbound_allowlist: Vec::new(),
                    keep_browser_logins: row.get(21)?,
                },
            },
        },
        row.get(19)?,
    ))
}

const SELECT: &str = concat!(
    "SELECT p.id,p.state,p.revision,p.created_at,p.updated_at,r.session_id,
  p.name,p.personality,p.intro,p.work_description,
  m.reach,m.dm_send,m.dm_receive,m.max_concurrent_works,m.budget_money_month_micros,m.budget_tokens_day,
  r.thinking,r.thinking_auto,r.autonomy_interval_s,p.owner_user,m.trust_preset,m.keep_browser_logins,
  ",
    // The appearance's eleven columns (`appearance::from_row`), from index 22.
    "p.avatar_kind,p.avatar_swatch,p.avatar_shape,p.avatar_seed,
  p.avatar_image_original,p.avatar_image_thumbnail,p.avatar_image_center_x,
  p.avatar_image_center_y,p.avatar_image_scale,p.avatar_image_brightness,
  p.avatar_custom_color,p.answer_length
  FROM pots p JOIN pot_permissions m ON m.pot_id=p.id JOIN pot_runtime r ON r.pot_id=p.id"
);

/// The rows of the child tables of `pots`, one statement for each table
/// however many pots there are. `scope` picks their rows by `pot_id`, with
/// `key` as `?1`.
fn fill(conn: &Connection, pots: &mut [Pot], scope: &str, key: &str) -> rusqlite::Result<()> {
    let at: HashMap<String, usize> = pots
        .iter()
        .enumerate()
        .map(|(index, pot)| (pot.id.clone(), index))
        .collect();
    // Each row goes to the pot its first column names.
    let mut each = |sql: String,
                    take: &mut dyn FnMut(&mut Pot, &Row) -> rusqlite::Result<()>|
     -> rusqlite::Result<()> {
        let mut statement = conn.prepare(&sql)?;
        let mut rows = statement.query([key])?;
        while let Some(row) = rows.next()? {
            if let Some(index) = at.get(&row.get::<_, String>(0)?) {
                take(&mut pots[*index], row)?;
            }
        }
        Ok(())
    };
    each(
        format!(
            "SELECT pot_id,title,detail FROM pot_responsibilities WHERE {scope}
             ORDER BY pot_id,position"
        ),
        &mut |pot, r| {
            pot.input.work.responsibilities.push(Responsibility {
                title: r.get(1)?,
                detail: r.get(2)?,
            });
            Ok(())
        },
    )?;
    each(
        format!(
            "SELECT pot_id,kind,ref,lead FROM pot_observe_scopes WHERE {scope}
             ORDER BY pot_id,kind,ref"
        ),
        &mut |pot, r| {
            pot.input.permissions.observe.push(Scope {
                kind: r.get(1)?,
                r#ref: r.get(2)?,
                lead: r.get(3)?,
            });
            Ok(())
        },
    )?;
    each(
        format!(
            "SELECT pot_id,direction,peer_pot_id FROM pot_dm_peers WHERE {scope}
             ORDER BY pot_id,direction,peer_pot_id"
        ),
        &mut |pot, r| {
            let dm = &mut pot.input.permissions.dm;
            match r.get::<_, String>(1)?.as_str() {
                "send" => dm.send_to.push(r.get(2)?),
                _ => dm.receive_from.push(r.get(2)?),
            }
            Ok(())
        },
    )?;
    each(
        format!(
            "SELECT pot_id,workspace_id,access FROM pot_work_locations WHERE {scope}
             ORDER BY pot_id,workspace_id"
        ),
        &mut |pot, r| {
            pot.input.permissions.work_locations.push(Location {
                workspace_id: r.get(1)?,
                access: r.get(2)?,
            });
            Ok(())
        },
    )?;
    // The first model of a pot is its main one, the rest its fallbacks.
    each(
        format!(
            "SELECT pot_id,provider,model FROM pot_models WHERE {scope} ORDER BY pot_id,position"
        ),
        &mut |pot, r| {
            let model = ModelChoice {
                provider: r.get(1)?,
                model: r.get(2)?,
            };
            if pot.input.models.main.provider.is_empty() {
                pot.input.models.main = model;
            } else {
                pot.input.models.fallbacks.push(model);
            }
            Ok(())
        },
    )?;
    each(
        format!(
            "SELECT pot_id,provider,model,mode FROM pot_work_models WHERE {scope}
             ORDER BY pot_id,provider,model"
        ),
        &mut |pot, r| {
            pot.input.models.work_models.push(WorkModel {
                provider: r.get(1)?,
                model: r.get(2)?,
                mode: r.get(3)?,
            });
            Ok(())
        },
    )?;
    each(
        format!(
            "SELECT pot_id,entry FROM pot_outbound_allowlist WHERE {scope} ORDER BY pot_id,entry"
        ),
        &mut |pot, r| {
            pot.input.trust.outbound_allowlist.push(r.get(1)?);
            Ok(())
        },
    )?;
    Ok(())
}

fn not_found() -> ApiError {
    ApiError::not_found("Pot not found")
}

fn too_many() -> ApiError {
    ApiError::new(409, "limit_reached", "You have the most pots allowed")
}

/// Of `pots p`: those that are not in the trash (`trash.rs`).
pub const LIVE: &str = "NOT EXISTS(SELECT 1 FROM trash WHERE trash.kind='pot' AND trash.ref=p.id)";

/// A pot; one in the trash is not found.
pub fn read(conn: &Connection, owner: &str, id: &str) -> ApiResult<Pot> {
    if crate::trash::contains(conn, crate::trash::Kind::Pot, id)? {
        return Err(not_found());
    }
    read_any(conn, owner, id)
}

/// [`read`], also of one in the trash.
pub fn read_any(conn: &Connection, owner: &str, id: &str) -> ApiResult<Pot> {
    let found = conn
        .query_row(
            &format!("{SELECT} WHERE p.id=?1 AND p.owner_user=?2"),
            params![id, owner],
            base,
        )
        .optional()?;
    let (mut pot, _) = found.ok_or_else(not_found)?;
    fill(conn, std::slice::from_mut(&mut pot), "pot_id=?1", id)?;
    Ok(pot)
}

pub fn list(conn: &Connection, owner: &str) -> ApiResult<Vec<Pot>> {
    let rows: Vec<(Pot, String)> = conn
        .prepare(&format!(
            "{SELECT} WHERE p.owner_user=?1 AND {LIVE} ORDER BY p.created_at, p.id"
        ))?
        .query_map([owner], base)?
        .collect::<Result<_, _>>()?;
    let mut pots: Vec<Pot> = rows.into_iter().map(|(pot, _)| pot).collect();
    fill(
        conn,
        &mut pots,
        "pot_id IN (SELECT id FROM pots WHERE owner_user=?1)",
        owner,
    )?;
    Ok(pots)
}

fn conflict() -> ApiError {
    ApiError::new(
        409,
        "revision_conflict",
        "The pot changed; reload it and try again",
    )
}

/// Without the capability combination check: tests only.
#[cfg(test)]
pub fn update(conn: &mut Connection, owner: &str, id: &str, patch: PotPatch) -> ApiResult<Pot> {
    update_checked(conn, owner, id, patch, None)
}

/// [`update`], with the user's capability combination check
/// (plans/security.md, Step 5) for a save that includes permissions,
/// autonomy or trust, after the other refusals; the confirmation is stored
/// or cleared in the same transaction. Other saves keep it.
pub fn update_checked(
    conn: &mut Connection,
    owner: &str,
    id: &str,
    patch: PotPatch,
    fixed: Option<&super::combination::Fixed>,
) -> ApiResult<Pot> {
    let decides = patch.permissions.is_some() || patch.autonomy.is_some() || patch.trust.is_some();
    // What the user saves is the user's: the review interval and the thinking
    // level are clean again, whatever run set them before.
    let saves_autonomy = patch.autonomy.is_some();
    let saves_models = patch.models.is_some();
    let check = fixed
        .filter(|_| decides)
        .map(|fixed| super::combination::Check {
            fixed,
            confirmed: patch.confirm_combination,
        });
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let current = read(&tx, owner, id)?;
    if current.revision != patch.revision {
        return Err(conflict());
    }
    if current.state == PotState::Archived {
        return Err(ApiError::new(
            409,
            "pot_archived",
            "Restore the pot before changing it",
        ));
    }
    let mut input = current.input.clone();
    if let Some(mut profile) = patch.profile {
        // A save without `appearance` keeps the stored look.
        if profile.appearance.is_none() {
            profile.appearance = current.input.profile.appearance.clone();
        }
        profile.answer_length = profile
            .answer_length
            .or(current.input.profile.answer_length);
        input.profile = profile;
    }
    if let Some(work) = patch.work {
        input.work = work;
    }
    if let Some(permissions) = patch.permissions {
        input.permissions = permissions;
    }
    if let Some(models) = patch.models {
        input.models = models;
    }
    if let Some(autonomy) = patch.autonomy {
        input.autonomy = autonomy;
    }
    if let Some(trust) = patch.trust {
        input.trust = trust;
    }
    let input = input.normalize()?;
    validate_references(&tx, owner, Some(id), &input)?;
    if input.permissions.no_limits()
        && !current.input.permissions.no_limits()
        && !patch.confirm_no_limits
    {
        return Err(limits_unconfirmed());
    }
    let confirmed = match &check {
        Some(check) => Some(check.needs(&input)?),
        None => None,
    };
    let p = &input.profile;
    tx.execute(
        "UPDATE pots SET name=?1,personality=?2,intro=?3,work_description=?4,
          revision=revision+1,updated_at=?5,answer_length=?8 WHERE id=?6 AND owner_user=?7",
        params![
            p.name,
            p.personality,
            input.work.intro,
            input.work.description,
            now_ms(),
            id,
            owner,
            p.answer_length.unwrap_or_default()
        ],
    )?;
    if let Some(look) = &p.appearance {
        appearance::write(&tx, owner, id, look)?;
    }
    write_sections(&tx, id, &input, true)?;
    if saves_autonomy {
        tx.execute(
            "UPDATE pot_runtime SET autonomy_trust='clean' WHERE pot_id=?1",
            [id],
        )?;
    }
    if saves_models {
        tx.execute(
            "UPDATE pot_runtime SET thinking_trust='clean' WHERE pot_id=?1",
            [id],
        )?;
    }
    // A picture the pot no longer shows goes unless something else still
    // refers to it; the ones it keeps (a repeated save) stay.
    let kept = input.profile.appearance.as_ref().map(Appearance::images);
    for old in current
        .input
        .profile
        .appearance
        .iter()
        .flat_map(Appearance::images)
    {
        if !kept.as_ref().is_some_and(|kept| kept.contains(&old)) {
            crate::images::release(&tx, Some(old))?;
        }
    }
    let pot = read(&tx, owner, id)?;
    if let Some(confirmed) = confirmed {
        super::combination::record(&tx, id, pot.revision, confirmed)?;
    }
    let sections: Vec<&str> = [
        (current.input.profile != pot.input.profile, "profile"),
        (current.input.work != pot.input.work, "work"),
        (
            current.input.permissions != pot.input.permissions,
            "permissions",
        ),
        (current.input.models != pot.input.models, "models"),
        (current.input.autonomy != pot.input.autonomy, "autonomy"),
        (current.input.trust != pot.input.trust, "trust"),
    ]
    .into_iter()
    .filter_map(|(changed, name)| changed.then_some(name))
    .collect();
    if !sections.is_empty() {
        super::activity::log(
            &tx,
            owner,
            id,
            Entry::new(
                Kind::Updated,
                Text::Updated {
                    sections: sections.iter().map(|s| (*s).to_owned()).collect(),
                },
            )
            .toward(Counterpart::User),
        )?;
    }
    tx.commit()?;
    Ok(pot)
}

/// A pot that leaves the trash: paused, and under another name when its own
/// was taken meanwhile. Returns the name.
pub fn bring_back(conn: &Connection, owner: &str, id: &str) -> ApiResult<String> {
    let others: Vec<String> = conn
        .prepare(&format!(
            "SELECT p.name FROM pots p WHERE p.owner_user=?1 AND p.id!=?2 AND {LIVE}"
        ))?
        .query_map([owner, id], |r| r.get(0))?
        .collect::<Result<_, _>>()?;
    if others.len() as i64 >= MAX_POTS {
        return Err(too_many());
    }
    let name = read(conn, owner, id)?.input.profile.name;
    let name = crate::trash::free_name(&others, &name, 40);
    conn.execute(
        "UPDATE pots SET state='paused',name=?2,revision=revision+1,updated_at=?3 WHERE id=?1",
        params![id, name, now_ms()],
    )?;
    Ok(name)
}

/// Pause, resume, archive or restore. Archived pots are restored to paused.
pub fn set_state(
    conn: &mut Connection,
    owner: &str,
    id: &str,
    revision: i64,
    to: PotState,
) -> ApiResult<Pot> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let current = read(&tx, owner, id)?;
    if current.revision != revision {
        return Err(conflict());
    }
    let allowed = matches!(
        (current.state, to),
        (PotState::Active, PotState::Paused)
            | (PotState::Paused, PotState::Active)
            | (PotState::Active | PotState::Paused, PotState::Archived)
            | (PotState::Archived, PotState::Paused)
    );
    if !allowed {
        return Err(ApiError::new(
            409,
            "invalid_transition",
            "The pot cannot change to that state",
        ));
    }
    tx.execute(
        "UPDATE pots SET state=?1,revision=revision+1,updated_at=?2 WHERE id=?3 AND owner_user=?4",
        params![to, now_ms(), id, owner],
    )?;
    if (current.state, to) == (PotState::Paused, PotState::Active) {
        super::missed::summarize(&tx, id)?;
    }
    let pot = read(&tx, owner, id)?;
    let name = pot.input.profile.name.clone();
    let (kind, text) = match (current.state, to) {
        (_, PotState::Archived) => (Kind::Archived, Text::Archived { name }),
        (PotState::Archived, _) => (Kind::Restored, Text::Restored { name }),
        (_, PotState::Paused) => (Kind::Paused, Text::Paused { name }),
        _ => (Kind::Resumed, Text::Resumed { name }),
    };
    super::activity::log(
        &tx,
        owner,
        id,
        Entry::new(kind, text).toward(Counterpart::User),
    )?;
    tx.commit()?;
    Ok(pot)
}

/// Owner-wide pot settings.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Settings {
    pub cap_money_month_micros: u64,
    pub cap_tokens_day: u64,
    pub on_exhausted: String,
    pub activity_retention_days: u32,
    pub count_subscription_money: bool,
    pub loop_depth: u32,
    pub loop_fanout: u32,
    pub loop_no_progress_wakes: u32,
    pub loop_no_progress_messages: u32,
    /// Rate ceilings: delivery waits while a pair or root is over them.
    pub loop_pair_messages_minute: u32,
    pub loop_pair_messages_hour: u32,
    pub loop_root_wakes_minute: u32,
    pub handback_cooldown_s: u32,
    #[serde(default)]
    pub revision: i64,
}

pub fn settings(conn: &Connection, owner: &str) -> ApiResult<Settings> {
    conn.execute(
        "INSERT OR IGNORE INTO pot_settings(owner_user) VALUES(?1)",
        [owner],
    )?;
    Ok(conn.query_row(
        "SELECT cap_money_month_micros,cap_tokens_day,on_exhausted,activity_retention_days,
          count_subscription_money,loop_depth,loop_fanout,loop_no_progress_wakes,
          loop_no_progress_messages,loop_pair_messages_minute,loop_pair_messages_hour,
          loop_root_wakes_minute,handback_cooldown_s,revision
         FROM pot_settings WHERE owner_user=?1",
        [owner],
        |r| {
            Ok(Settings {
                cap_money_month_micros: r.get::<_, i64>(0)? as u64,
                cap_tokens_day: r.get::<_, i64>(1)? as u64,
                on_exhausted: r.get(2)?,
                activity_retention_days: r.get(3)?,
                count_subscription_money: r.get(4)?,
                loop_depth: r.get(5)?,
                loop_fanout: r.get(6)?,
                loop_no_progress_wakes: r.get(7)?,
                loop_no_progress_messages: r.get(8)?,
                loop_pair_messages_minute: r.get(9)?,
                loop_pair_messages_hour: r.get(10)?,
                loop_root_wakes_minute: r.get(11)?,
                handback_cooldown_s: r.get(12)?,
                revision: r.get(13)?,
            })
        },
    )?)
}

pub fn update_settings(conn: &mut Connection, owner: &str, next: Settings) -> ApiResult<Settings> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let current = settings(&tx, owner)?;
    if current.revision != next.revision {
        return Err(conflict());
    }
    let changed = tx.execute(
        "UPDATE pot_settings SET cap_money_month_micros=?1,cap_tokens_day=?2,on_exhausted=?3,
          activity_retention_days=?4,count_subscription_money=?5,loop_depth=?6,loop_fanout=?7,
          loop_no_progress_wakes=?8,loop_no_progress_messages=?9,
          loop_pair_messages_minute=?10,loop_pair_messages_hour=?11,loop_root_wakes_minute=?12,
          handback_cooldown_s=?13,revision=revision+1 WHERE owner_user=?14",
        params![
            next.cap_money_month_micros as i64,
            next.cap_tokens_day as i64,
            next.on_exhausted,
            next.activity_retention_days,
            next.count_subscription_money,
            next.loop_depth,
            next.loop_fanout,
            next.loop_no_progress_wakes,
            next.loop_no_progress_messages,
            next.loop_pair_messages_minute,
            next.loop_pair_messages_hour,
            next.loop_root_wakes_minute,
            next.handback_cooldown_s,
            owner,
        ],
    );
    // The table's CHECK constraints are the range rules.
    if let Err(rusqlite::Error::SqliteFailure(failure, _)) = &changed
        && failure.code == rusqlite::ErrorCode::ConstraintViolation
    {
        return Err(invalid("A setting is out of range"));
    }
    changed?;
    let out = settings(&tx, owner)?;
    tx.commit()?;
    Ok(out)
}

/// Whether `url` matches an entry of a pot's outbound allowlist
/// ([`TrustSettings::outbound_allowlist`]): it starts with the entry, and
/// the entry ends at a `/` or `?`, or where the URL's host ends (the URL
/// goes on with `/` or `?`, or ends there). Exact text: a host in another
/// case, a port, user information or a longer host never matches.
pub fn outbound_allows(list: &[String], url: &str) -> bool {
    list.iter().any(|entry| {
        url.strip_prefix(entry.as_str()).is_some_and(|rest| {
            entry.ends_with(['/', '?']) || rest.is_empty() || rest.starts_with(['/', '?'])
        })
    })
}

/// Where the Gateway learned that a pot was given an address (P41).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UrlSource {
    /// The user's own clean message to the pot.
    User,
    /// A result of the pot's own `web_search`.
    Search,
    /// A link of a validated reader digest.
    Digest,
}

impl UrlSource {
    fn as_str(self) -> &'static str {
        match self {
            Self::User => "user",
            Self::Search => "search",
            Self::Digest => "digest",
        }
    }
}

/// Remember `urls` as given to the pot (`pot_known_urls`), each in its
/// standard form (as a web address parser writes it back: `https://e.example`
/// is `https://e.example/`), the only form a `web_read` may name. An
/// address that does not parse, or whose standard form is not a web address
/// ([`crate::reader::web_address`]), is skipped; one already known moves to
/// the newest. The table keeps the newest
/// [`pirc_protocol::reader::POT_KNOWN_URLS_MAX`].
pub fn remember_urls<'a>(
    conn: &Connection,
    pot_id: &str,
    urls: impl IntoIterator<Item = &'a str>,
    source: UrlSource,
) -> ApiResult<()> {
    let now = now_ms();
    let mut insert = conn.prepare_cached(
        "INSERT INTO pot_known_urls(pot_id,url,source,created_at) VALUES(?1,?2,?3,?4)
         ON CONFLICT(pot_id,url) DO UPDATE SET source=excluded.source,created_at=excluded.created_at",
    )?;
    for url in urls {
        let Ok(parsed) = url::Url::parse(url) else {
            continue;
        };
        let standard = parsed.as_str();
        if crate::reader::web_address(standard) {
            insert.execute(params![pot_id, standard, source.as_str(), now])?;
        }
    }
    Ok(())
}

/// Whether the pot was given exactly `url`.
pub fn known_url(conn: &Connection, pot_id: &str, url: &str) -> ApiResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM pot_known_urls WHERE pot_id=?1 AND url=?2)",
        params![pot_id, url],
        |r| r.get(0),
    )?)
}

/// The owner's reader model setting (Settings → Pots → Reader model).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReaderSetting {
    /// `None`: the default, the cheapest configured model.
    pub reader_model: Option<crate::reader::ReaderModel>,
    pub revision: i64,
}

/// The owner's reader model setting; revision 1 before it was ever set.
pub fn reader_setting(conn: &Connection, owner: &str) -> ApiResult<ReaderSetting> {
    let row: Option<(Option<String>, Option<String>, i64)> = conn
        .query_row(
            "SELECT provider,model,revision FROM pot_reader_settings WHERE owner_user=?1",
            [owner],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()?;
    Ok(match row {
        Some((provider, model, revision)) => ReaderSetting {
            reader_model: provider
                .zip(model)
                .map(|(provider, model)| crate::reader::ReaderModel { provider, model }),
            revision,
        },
        None => ReaderSetting {
            reader_model: None,
            revision: 1,
        },
    })
}

/// Set the owner's reader model (`None`: the default) at `revision`; a
/// stale revision is a conflict. The caller checks that the model is
/// configured.
pub fn update_reader_setting(
    conn: &mut Connection,
    owner: &str,
    next: Option<&crate::reader::ReaderModel>,
    revision: i64,
) -> ApiResult<ReaderSetting> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    if reader_setting(&tx, owner)?.revision != revision {
        return Err(ApiError::new(
            409,
            "revision_conflict",
            "The reader model setting changed; reload it and try again",
        ));
    }
    let now = now_ms();
    tx.execute(
        "INSERT OR IGNORE INTO pot_reader_settings(owner_user,updated_at) VALUES(?1,?2)",
        params![owner, now],
    )?;
    let changed = tx.execute(
        "UPDATE pot_reader_settings SET provider=?2,model=?3,revision=revision+1,updated_at=?4
         WHERE owner_user=?1",
        params![
            owner,
            next.map(|m| m.provider.as_str()),
            next.map(|m| m.model.as_str()),
            now
        ],
    );
    if let Err(rusqlite::Error::SqliteFailure(failure, _)) = &changed
        && failure.code == rusqlite::ErrorCode::ConstraintViolation
    {
        return Err(invalid(
            "The reader model is not a model this Gateway serves",
        ));
    }
    changed?;
    let out = reader_setting(&tx, owner)?;
    tx.commit()?;
    Ok(out)
}
