//! The release index (`release/index.json`), read leniently (P43).
//!
//! Every installed Gateway reads the same index, so a parser must keep working
//! when the index gains fields and values: unknown fields are ignored, an
//! unknown `kind` becomes a general notice, an unknown `action` counts as
//! `update`, an unknown `components` value is kept but never matched, and an
//! advisory is never dropped for any of that. [`ParsedIndex::needs_newer_version`]
//! tells the reader that something unknown was seen. Only a `format` other
//! than 1, or a field this parser cannot read at all, refuses the index.

use std::collections::BTreeMap;
use std::collections::BTreeSet;

use serde_json::{Map, Value};

use crate::error::{ErrorCode, ParseError};
use crate::time::Timestamp;
use crate::version::{Range, Version};

/// A text in several languages; `en` is always present and the fallback.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Localized(BTreeMap<String, String>);

impl Localized {
    pub fn english(&self) -> &str {
        &self.0["en"]
    }

    /// The text in `language` (for example `zh-TW`), or English.
    pub fn get(&self, language: &str) -> &str {
        self.0
            .get(language)
            .map_or_else(|| self.english(), String::as_str)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ReleaseStatus {
    Supported,
    Deprecated,
    Withdrawn,
    /// A status a newer index defines. Never offered.
    Unknown(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AdvisoryKind {
    Security,
    Bug,
    Performance,
    Compatibility,
    /// A `kind` this reader does not know, shown as a general notice.
    Notice,
}

impl AdvisoryKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Security => "security",
            Self::Bug => "bug",
            Self::Performance => "performance",
            Self::Compatibility => "compatibility",
            Self::Notice => "notice",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Severity {
    Info,
    Low,
    Medium,
    High,
    Critical,
    Unknown,
}

impl Severity {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Info => "info",
            Self::Low => "low",
            Self::Medium => "medium",
            Self::High => "high",
            Self::Critical => "critical",
            Self::Unknown => "unknown",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Component {
    Gateway,
    Node,
    Chat,
    AppAndroid,
    AppWeb,
    AppMacos,
    /// A component a newer index names. Kept, never matched.
    Unknown(String),
}

impl Component {
    pub fn parse(name: &str) -> Self {
        match name {
            "gateway" => Self::Gateway,
            "node" => Self::Node,
            "chat" => Self::Chat,
            "app-android" => Self::AppAndroid,
            "app-web" => Self::AppWeb,
            "app-macos" => Self::AppMacos,
            other => Self::Unknown(other.to_string()),
        }
    }

    pub fn as_str(&self) -> &str {
        match self {
            Self::Gateway => "gateway",
            Self::Node => "node",
            Self::Chat => "chat",
            Self::AppAndroid => "app-android",
            Self::AppWeb => "app-web",
            Self::AppMacos => "app-macos",
            Self::Unknown(name) => name,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    None,
    Update,
    UpdateNow,
    Workaround,
}

impl Action {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::None => "none",
            Self::Update => "update",
            Self::UpdateNow => "update_now",
            Self::Workaround => "workaround",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AdvisoryState {
    Active,
    Retracted,
}

impl AdvisoryState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Active => "active",
            Self::Retracted => "retracted",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReleaseEntry {
    pub version: Version,
    pub tag: String,
    /// Must equal GitHub's `published_at` for the release.
    pub published_at: Timestamp,
    pub status: ReleaseStatus,
    /// Must equal GitHub's `prerelease` flag for the release (P52), and is
    /// true exactly when the version has a stage (P56).
    pub prerelease: bool,
    pub summary: Localized,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Advisory {
    pub id: String,
    pub kind: AdvisoryKind,
    pub severity: Severity,
    pub components: Vec<Component>,
    /// Affected when the version is in any range.
    pub affected: Vec<Range>,
    pub fixed_in: Option<Version>,
    pub published_at: Timestamp,
    pub title: Localized,
    pub summary: Localized,
    pub action: Action,
    pub workaround: Option<Localized>,
    pub state: AdvisoryState,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReleaseIndex {
    pub updated_at: Timestamp,
    pub releases: Vec<ReleaseEntry>,
    pub advisories: Vec<Advisory>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ParsedIndex {
    pub index: ReleaseIndex,
    /// Something in the index is unknown to this reader (a field, a `kind`, an
    /// `action`, a `components` value, a `status`, a `severity` or a `state`):
    /// the page should say some information needs a newer version.
    pub needs_newer_version: bool,
}

/// A JSON object read field by field, remembering which fields were asked for
/// so that the rest can be reported as unknown.
struct Fields<'a> {
    map: &'a Map<String, Value>,
    path: String,
    asked: Vec<&'static str>,
}

impl<'a> Fields<'a> {
    fn new(value: &'a Value, path: impl Into<String>) -> Result<Self, ParseError> {
        let path = path.into();
        let map = value
            .as_object()
            .ok_or_else(|| ParseError::field(format!("{path} must be an object")))?;
        Ok(Self {
            map,
            path,
            asked: Vec::new(),
        })
    }

    fn take(&mut self, key: &'static str) -> Option<&'a Value> {
        self.asked.push(key);
        self.map.get(key).filter(|value| !value.is_null())
    }

    fn required(&mut self, key: &'static str) -> Result<&'a Value, ParseError> {
        let path = self.path.clone();
        self.take(key)
            .ok_or_else(|| ParseError::field(format!("{path}.{key} is missing")))
    }

    fn string(&mut self, key: &'static str) -> Result<&'a str, ParseError> {
        let path = self.path.clone();
        match self.required(key)? {
            Value::String(text) if !text.is_empty() => Ok(text),
            _ => Err(ParseError::field(format!(
                "{path}.{key} must be a non-empty string"
            ))),
        }
    }

    fn optional_string(&mut self, key: &'static str) -> Result<Option<&'a str>, ParseError> {
        let path = self.path.clone();
        match self.take(key) {
            None => Ok(None),
            Some(Value::String(text)) if !text.is_empty() => Ok(Some(text)),
            Some(_) => Err(ParseError::field(format!(
                "{path}.{key} must be a non-empty string"
            ))),
        }
    }

    fn boolean(&mut self, key: &'static str) -> Result<bool, ParseError> {
        let path = self.path.clone();
        self.required(key)?
            .as_bool()
            .ok_or_else(|| ParseError::field(format!("{path}.{key} must be true or false")))
    }

    fn array(&mut self, key: &'static str) -> Result<&'a [Value], ParseError> {
        let path = self.path.clone();
        self.required(key)?
            .as_array()
            .map(Vec::as_slice)
            .ok_or_else(|| ParseError::field(format!("{path}.{key} must be an array")))
    }

    fn timestamp(&mut self, key: &'static str) -> Result<Timestamp, ParseError> {
        let path = self.path.clone();
        Timestamp::parse(self.string(key)?)
            .map_err(|message| ParseError::field(format!("{path}.{key}: {message}")))
    }

    fn version(&mut self, key: &'static str) -> Result<Version, ParseError> {
        let path = self.path.clone();
        Version::parse(self.string(key)?)
            .map_err(|message| ParseError::field(format!("{path}.{key}: {message}")))
    }

    fn optional_version(&mut self, key: &'static str) -> Result<Option<Version>, ParseError> {
        let path = self.path.clone();
        self.optional_string(key)?
            .map(|text| {
                Version::parse(text)
                    .map_err(|message| ParseError::field(format!("{path}.{key}: {message}")))
            })
            .transpose()
    }

    fn localized(&mut self, key: &'static str) -> Result<Localized, ParseError> {
        let value = self.required(key)?;
        localized(value, &format!("{}.{key}", self.path))
    }

    fn has_unknown_field(&self) -> bool {
        self.map
            .keys()
            .any(|key| !self.asked.contains(&key.as_str()))
    }
}

fn localized(value: &Value, path: &str) -> Result<Localized, ParseError> {
    let object = value
        .as_object()
        .ok_or_else(|| ParseError::field(format!("{path} must be an object of languages")))?;
    let mut texts = BTreeMap::new();
    for (language, text) in object {
        let Some(text) = text.as_str() else {
            return Err(ParseError::field(format!(
                "{path}.{language} must be a string"
            )));
        };
        texts.insert(language.clone(), text.to_string());
    }
    if texts.get("en").is_none_or(String::is_empty) {
        return Err(ParseError::field(format!(
            "{path}.en must be a non-empty string"
        )));
    }
    Ok(Localized(texts))
}

/// Reads the release index. See the module comment for what is tolerated.
pub fn parse_index(text: &str) -> Result<ParsedIndex, ParseError> {
    let value: Value = serde_json::from_str(text)
        .map_err(|error| ParseError::new(ErrorCode::InvalidJson, error.to_string()))?;
    check_format(&value)?;
    let mut root = Fields::new(&value, "index")?;
    root.take("format");
    let mut unknown = false;
    let updated_at = root.timestamp("updatedAt")?;
    let mut releases = Vec::new();
    let mut versions = BTreeSet::new();
    for (position, item) in root.array("releases")?.iter().enumerate() {
        let entry = parse_release(item, position, &mut unknown)?;
        if !versions.insert(entry.version.to_string()) {
            return Err(ParseError::new(
                ErrorCode::DuplicateVersion,
                format!("version {} is listed twice", entry.version),
            ));
        }
        releases.push(entry);
    }
    let mut advisories = Vec::new();
    let mut ids = BTreeSet::new();
    for (position, item) in root.array("advisories")?.iter().enumerate() {
        let advisory = parse_advisory(item, position, &mut unknown)?;
        if !ids.insert(advisory.id.clone()) {
            return Err(ParseError::new(
                ErrorCode::DuplicateAdvisory,
                format!("advisory {} is listed twice", advisory.id),
            ));
        }
        advisories.push(advisory);
    }
    unknown |= root.has_unknown_field();
    Ok(ParsedIndex {
        index: ReleaseIndex {
            updated_at,
            releases,
            advisories,
        },
        needs_newer_version: unknown,
    })
}

/// `format` must be the integer 1: another integer is a format this reader does
/// not know, anything else is not a format at all.
pub(crate) fn check_format(value: &Value) -> Result<(), ParseError> {
    match value.get("format") {
        Some(Value::Number(number)) if number.is_i64() || number.is_u64() => {
            if number.as_i64() == Some(1) {
                Ok(())
            } else {
                Err(ParseError::new(
                    ErrorCode::UnsupportedFormat,
                    format!("format {number} is not supported (this reader knows format 1)"),
                ))
            }
        }
        _ => Err(ParseError::field("format must be the integer 1")),
    }
}

fn parse_release(
    item: &Value,
    position: usize,
    unknown: &mut bool,
) -> Result<ReleaseEntry, ParseError> {
    let path = format!("releases[{position}]");
    let mut fields = Fields::new(item, &path)?;
    let version_text = fields.string("version")?;
    let version = fields.version("version")?;
    let tag = fields.string("tag")?;
    if tag != format!("v{version_text}") {
        return Err(ParseError::field(format!(
            "{path}.tag must be v{version_text}"
        )));
    }
    let published_at = fields.timestamp("publishedAt")?;
    let status = match fields.string("status")? {
        "supported" => ReleaseStatus::Supported,
        "deprecated" => ReleaseStatus::Deprecated,
        "withdrawn" => ReleaseStatus::Withdrawn,
        other => {
            *unknown = true;
            ReleaseStatus::Unknown(other.to_string())
        }
    };
    let prerelease = fields.boolean("prerelease")?;
    if prerelease != version.is_prerelease() {
        return Err(ParseError::field(format!(
            "{path}.prerelease must be {} for version {version_text}",
            version.is_prerelease()
        )));
    }
    let summary = fields.localized("summary")?;
    *unknown |= fields.has_unknown_field();
    Ok(ReleaseEntry {
        version,
        tag: tag.to_string(),
        published_at,
        status,
        prerelease,
        summary,
    })
}

fn parse_advisory(
    item: &Value,
    position: usize,
    unknown: &mut bool,
) -> Result<Advisory, ParseError> {
    let path = format!("advisories[{position}]");
    let mut fields = Fields::new(item, &path)?;
    let id = fields.string("id")?.to_string();
    // One without a kind, or with one unknown here, is a general notice: it
    // must not keep the rest of the index from being read.
    let kind = match fields.optional_string("kind")?.unwrap_or_default() {
        "security" => AdvisoryKind::Security,
        "bug" => AdvisoryKind::Bug,
        "performance" => AdvisoryKind::Performance,
        "compatibility" => AdvisoryKind::Compatibility,
        _ => {
            *unknown = true;
            AdvisoryKind::Notice
        }
    };
    let severity = match fields.string("severity")? {
        "info" => Severity::Info,
        "low" => Severity::Low,
        "medium" => Severity::Medium,
        "high" => Severity::High,
        "critical" => Severity::Critical,
        _ => {
            *unknown = true;
            Severity::Unknown
        }
    };
    let mut components = Vec::new();
    for value in fields.array("components")? {
        let Some(name) = value.as_str() else {
            return Err(ParseError::field(format!(
                "{path}.components must hold strings"
            )));
        };
        let component = Component::parse(name);
        *unknown |= matches!(component, Component::Unknown(_));
        components.push(component);
    }
    let mut affected = Vec::new();
    for (range_position, value) in fields.array("affected")?.iter().enumerate() {
        let mut range = Fields::new(value, format!("{path}.affected[{range_position}]"))?;
        let from = range.optional_version("from")?;
        let before = range.optional_version("before")?;
        *unknown |= range.has_unknown_field();
        affected.push(Range { from, before });
    }
    let fixed_in = fields.optional_version("fixedIn")?;
    let published_at = fields.timestamp("publishedAt")?;
    let title = fields.localized("title")?;
    let summary = fields.localized("summary")?;
    let action = match fields.string("action")? {
        "none" => Action::None,
        "update" => Action::Update,
        "update_now" => Action::UpdateNow,
        "workaround" => Action::Workaround,
        _ => {
            *unknown = true;
            Action::Update
        }
    };
    let workaround = match fields.take("workaround") {
        Some(value) => Some(localized(value, &format!("{path}.workaround"))?),
        None => None,
    };
    if action == Action::Workaround && workaround.is_none() {
        return Err(ParseError::field(format!("{path}.workaround is missing")));
    }
    let state = match fields.string("state")? {
        "active" => AdvisoryState::Active,
        "retracted" => AdvisoryState::Retracted,
        _ => {
            *unknown = true;
            AdvisoryState::Active
        }
    };
    *unknown |= fields.has_unknown_field();
    Ok(Advisory {
        id,
        kind,
        severity,
        components,
        affected,
        fixed_in,
        published_at,
        title,
        summary,
        action,
        workaround,
        state,
    })
}
