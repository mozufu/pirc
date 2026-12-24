//! Pure decisions over parsed release information. Nothing here reads a clock,
//! the network or the disk: the time and the facts arrive as arguments.

use crate::index::{
    Advisory, AdvisoryKind, AdvisoryState, Component, ReleaseEntry, ReleaseIndex, ReleaseStatus,
};
use crate::release::ReleaseFile;
use crate::time::Timestamp;
use crate::url::release_page_url;
use crate::version::Version;

/// Hours an update waits after the release became public (P28).
pub const WAIT_HOURS: i64 = 48;
/// The wait for a release that fixes an active `security` advisory affecting
/// the installed version.
pub const SECURITY_WAIT_HOURS: i64 = 24;
/// Install offers need a good check at most this old.
pub const INSTALL_CHECK_MAX_AGE_HOURS: i64 = 24;
/// Data from a check older than this is marked stale.
pub const STALE_AFTER_DAYS: i64 = 7;

/// What the GitHub Releases API reports for one release. It is the reference
/// the index is checked against, never the other way round.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GithubRelease {
    pub immutable: bool,
    pub prerelease: bool,
    pub published_at: Timestamp,
}

/// The facts gathered for one index entry: the release file fetched for `tag`
/// and the API's answer for it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReleaseFacts {
    pub tag: String,
    pub file: ReleaseFile,
    pub github: GithubRelease,
}

/// Why a version is refused. The first failing check wins.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// No release file or API answer for the entry (not fetched, unreadable
    /// or invalid).
    MissingReleaseInfo,
    NotImmutable,
    VersionMismatch,
    TagMismatch,
    UrlMismatch,
    PublishedAtMismatch,
    PrereleaseMismatch,
}

impl Refusal {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::MissingReleaseInfo => "missing_release_info",
            Self::NotImmutable => "not_immutable",
            Self::VersionMismatch => "version_mismatch",
            Self::TagMismatch => "tag_mismatch",
            Self::UrlMismatch => "url_mismatch",
            Self::PublishedAtMismatch => "published_at_mismatch",
            Self::PrereleaseMismatch => "prerelease_mismatch",
        }
    }
}

/// The release file's `version`, `tag` and `url` must match the index entry.
pub fn check_file_matches_entry(entry: &ReleaseEntry, file: &ReleaseFile) -> Result<(), Refusal> {
    if file.version != entry.version {
        return Err(Refusal::VersionMismatch);
    }
    if file.tag != entry.tag {
        return Err(Refusal::TagMismatch);
    }
    if file.url != release_page_url(&entry.tag) {
        return Err(Refusal::UrlMismatch);
    }
    Ok(())
}

/// Consistency of an index entry with its release file and the GitHub API
/// facts: the release is immutable, the file matches the entry, and the
/// entry's `publishedAt` and `prerelease` equal GitHub's.
pub fn check_consistency(entry: &ReleaseEntry, facts: &ReleaseFacts) -> Result<(), Refusal> {
    if !facts.github.immutable {
        return Err(Refusal::NotImmutable);
    }
    check_file_matches_entry(entry, &facts.file)?;
    if facts.github.published_at != entry.published_at {
        return Err(Refusal::PublishedAtMismatch);
    }
    if facts.github.prerelease != entry.prerelease {
        return Err(Refusal::PrereleaseMismatch);
    }
    Ok(())
}

/// The active advisories that apply to `version` of any of `components`.
/// Retracted advisories and components this reader does not know never match.
pub fn matching_advisories<'a>(
    index: &'a ReleaseIndex,
    components: &[Component],
    version: &Version,
) -> Vec<&'a Advisory> {
    index
        .advisories
        .iter()
        .filter(|advisory| {
            advisory.state == AdvisoryState::Active
                && advisory.components.iter().any(|component| {
                    !matches!(component, Component::Unknown(_)) && components.contains(component)
                })
                && advisory
                    .affected
                    .iter()
                    .any(|range| range.contains(version))
        })
        .collect()
}

/// What `pirc-updater` counts for an install's waiting period: the Gateway, the
/// chat node, coding nodes and, where a Compose install runs the `web` service,
/// the Web app. The chat node and coding nodes count whether or not one is
/// connected: the updater updates both, and its answer does not depend on what
/// is. A Gateway whose updates the updater carries out counts the same, so the
/// two agree on when a release is ready.
pub fn updater_components(web_service: bool) -> &'static [Component] {
    const ALL: [Component; 4] = [
        Component::Gateway,
        Component::Chat,
        Component::Node,
        Component::AppWeb,
    ];
    if web_service { &ALL } else { &ALL[..3] }
}

/// The installation an offer is computed for, and the moment.
pub struct OfferContext<'a> {
    pub installed: &'a Version,
    /// What this installation runs, for example Gateway and Node.
    pub components: &'a [Component],
    /// The setting **Also offer pre-releases** (P52).
    pub allow_prereleases: bool,
    pub now: Timestamp,
    /// The time of the last successful check, if any.
    pub last_good_check: Option<Timestamp>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VersionOffer {
    pub version: Version,
    pub tag: String,
    pub deprecated: bool,
    pub prerelease: bool,
    /// GitHub's `published_at`, never the index's own claim.
    pub published_at: Timestamp,
    pub wait_hours: i64,
    pub ready_at: Timestamp,
    /// The waiting period is over at `now`.
    pub ready: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refused {
    pub version: Version,
    pub reason: Refusal,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Offers {
    /// Newer versions that passed every check, lowest first, ready or waiting.
    pub versions: Vec<VersionOffer>,
    pub refused: Vec<Refused>,
    /// A good check within the last 24 hours exists: installing may be offered.
    pub install_allowed: bool,
}

impl Offers {
    /// Versions that may be offered for installation now.
    pub fn offered(&self) -> impl Iterator<Item = &VersionOffer> {
        self.versions
            .iter()
            .filter(|offer| self.install_allowed && offer.ready)
    }

    /// Versions still inside their waiting period.
    pub fn waiting(&self) -> impl Iterator<Item = &VersionOffer> {
        self.versions.iter().filter(|offer| !offer.ready)
    }
}

/// Whether `entry` fixes an active `security` advisory that affects the
/// installed version: the release is at or above `fixedIn` and is not itself
/// affected.
fn fixes_active_security_advisory(
    index: &ReleaseIndex,
    entry: &ReleaseEntry,
    context: &OfferContext<'_>,
) -> bool {
    matching_advisories(index, context.components, context.installed)
        .into_iter()
        .any(|advisory| {
            advisory.kind == AdvisoryKind::Security
                && advisory
                    .fixed_in
                    .as_ref()
                    .is_some_and(|fixed| &entry.version >= fixed)
                && !advisory
                    .affected
                    .iter()
                    .any(|range| range.contains(&entry.version))
        })
}

/// Which versions an installation is offered. For each index entry that is
/// newer than the installed version and not withdrawn: it must be consistent
/// with its facts (otherwise it is refused), then pre-releases are left out
/// unless the setting is on, and the waiting period counted from GitHub's
/// `published_at` decides whether it is ready.
pub fn evaluate_offers(
    index: &ReleaseIndex,
    facts: &[ReleaseFacts],
    context: &OfferContext<'_>,
) -> Offers {
    let mut versions = Vec::new();
    let mut refused = Vec::new();
    for entry in &index.releases {
        let deprecated = match entry.status {
            ReleaseStatus::Supported => false,
            ReleaseStatus::Deprecated => true,
            ReleaseStatus::Withdrawn | ReleaseStatus::Unknown(_) => continue,
        };
        if entry.version <= *context.installed {
            continue;
        }
        let checked = facts
            .iter()
            .find(|facts| facts.tag == entry.tag)
            .ok_or(Refusal::MissingReleaseInfo)
            .and_then(|facts| check_consistency(entry, facts).map(|()| facts));
        let facts = match checked {
            Ok(facts) => facts,
            Err(reason) => {
                refused.push(Refused {
                    version: entry.version.clone(),
                    reason,
                });
                continue;
            }
        };
        if entry.prerelease && !context.allow_prereleases {
            continue;
        }
        let wait_hours = if fixes_active_security_advisory(index, entry, context) {
            SECURITY_WAIT_HOURS
        } else {
            WAIT_HOURS
        };
        let ready_at = facts.github.published_at.plus_hours(wait_hours);
        versions.push(VersionOffer {
            version: entry.version.clone(),
            tag: entry.tag.clone(),
            deprecated,
            prerelease: entry.prerelease,
            published_at: facts.github.published_at,
            wait_hours,
            ready_at,
            ready: context.now >= ready_at,
        });
    }
    versions.sort_by(|a, b| a.version.cmp(&b.version));
    refused.sort_by(|a, b| a.version.cmp(&b.version));
    Offers {
        versions,
        refused,
        install_allowed: staleness(context.last_good_check, context.now).install_allowed,
    }
}

/// The result of accepting a fetched index.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum IndexAcceptance {
    /// The index to keep: the new one, plus every advisory seen earlier that
    /// the new one no longer lists.
    Accepted(ReleaseIndex),
    /// The fetched index has a lower `updatedAt` than the one kept.
    IgnoredOlder,
}

/// Index rollback: keeps the highest `updatedAt` accepted, and every advisory
/// seen stays until the index marks it `retracted`.
pub fn accept_index(kept: Option<&ReleaseIndex>, fetched: ReleaseIndex) -> IndexAcceptance {
    let Some(kept) = kept else {
        return IndexAcceptance::Accepted(fetched);
    };
    if fetched.updated_at < kept.updated_at {
        return IndexAcceptance::IgnoredOlder;
    }
    let mut merged = fetched;
    for advisory in &kept.advisories {
        if !merged
            .advisories
            .iter()
            .any(|listed| listed.id == advisory.id)
        {
            merged.advisories.push(advisory.clone());
        }
    }
    IndexAcceptance::Accepted(merged)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Freshness {
    /// No good check yet.
    NoData,
    Current,
    /// The last good check is older than 7 days. The data may still be shown,
    /// marked stale, and is never shown as "up to date".
    Stale,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Staleness {
    pub freshness: Freshness,
    /// The last good check is at most 24 hours old.
    pub install_allowed: bool,
}

/// How old the last good check is, and what that allows. A check dated after
/// `now` (a clock that moved back) counts as just made.
pub fn staleness(last_good_check: Option<Timestamp>, now: Timestamp) -> Staleness {
    let Some(last) = last_good_check else {
        return Staleness {
            freshness: Freshness::NoData,
            install_allowed: false,
        };
    };
    let age = now.seconds_since(last).max(0);
    Staleness {
        freshness: if age > STALE_AFTER_DAYS * 24 * 3600 {
            Freshness::Stale
        } else {
            Freshness::Current
        },
        install_allowed: age <= INSTALL_CHECK_MAX_AGE_HOURS * 3600,
    }
}
