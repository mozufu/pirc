//! Reading release information from GitHub (P22) through
//! `pirc-release-fetch`, with the Gateway's outbound proxy rule, kept in the
//! form the store holds.

use pirc_release_info::Version;
use serde_json::Value;

pub use pirc_release_fetch::Failure;

use super::store::{KeptGithub, KeptRelease};

const USER_AGENT: &str = "pirc-update-check";
/// At most this many newer versions are looked up per check, newest first,
/// so one check stays well inside GitHub's unauthenticated limits.
pub const MAX_RELEASES: usize = 10;

pub struct Github(pirc_release_fetch::Github);

impl Github {
    /// `base`: `PIRC_UPDATES_GITHUB_BASE`, a local stand-in for every GitHub host.
    pub fn new(base: Option<String>) -> Self {
        Self(pirc_release_fetch::Github::new(
            base,
            USER_AGENT,
            |builder| {
                // The gateway's outbound proxy rule (`pirc_providers::proxy`).
                pirc_providers::proxy::apply(builder)
                    .expect("the proxy variables were checked at startup")
            },
        ))
    }

    /// The release index as JSON; it must parse.
    pub async fn index(&self) -> Result<Value, Failure> {
        self.0.index().await
    }

    /// The facts for `tag`: `None` when the release, its `pirc-release.json`
    /// or a valid copy of it is missing (the version is then refused).
    pub async fn release(&self, tag: &str) -> Result<Option<KeptRelease>, Failure> {
        Ok(self.0.release(tag).await?.map(|release| KeptRelease {
            tag: release.tag,
            file: release.file,
            github: KeptGithub {
                immutable: release.github.immutable,
                prerelease: release.github.prerelease,
                published_at: release.github.published_at.to_rfc3339(),
            },
        }))
    }
}

/// The tags to look up: versions newer than `installed` that the index does
/// not list as withdrawn, at most [`MAX_RELEASES`]: stable versions first,
/// newest first, so pre-releases never crowd out a stable update. The newest
/// patch of the installed line is looked up beside them: it keeps the API
/// version, so the app can take it however many releases of another followed.
pub fn newer_tags(index: &pirc_release_info::ReleaseIndex, installed: &Version) -> Vec<String> {
    use pirc_release_info::ReleaseStatus;
    let mut entries: Vec<_> = index
        .releases
        .iter()
        .filter(|entry| {
            entry.version > *installed
                && matches!(
                    entry.status,
                    ReleaseStatus::Supported | ReleaseStatus::Deprecated
                )
        })
        .collect();
    entries.sort_by(|a, b| {
        a.prerelease
            .cmp(&b.prerelease)
            .then_with(|| b.version.cmp(&a.version))
    });
    let patch = entries
        .iter()
        .position(|entry| !entry.prerelease && entry.version.same_line(installed));
    if let Some(at) = patch.filter(|at| *at >= MAX_RELEASES) {
        entries.swap(MAX_RELEASES - 1, at);
    }
    entries
        .into_iter()
        .take(MAX_RELEASES)
        .map(|entry| entry.tag.clone())
        .collect()
}

/// The tag of the Gateway's own version when the index lists it and has not
/// withdrawn it (P71): its release file tells the app which release this
/// Gateway's API version belongs to, so an app older than its Gateway is
/// offered an update. It is never a candidate for the Gateway's own update.
pub fn own_tag(index: &pirc_release_info::ReleaseIndex, installed: &Version) -> Option<String> {
    use pirc_release_info::ReleaseStatus;
    index
        .releases
        .iter()
        .find(|entry| {
            entry.version == *installed
                && matches!(
                    entry.status,
                    ReleaseStatus::Supported | ReleaseStatus::Deprecated
                )
        })
        .map(|entry| entry.tag.clone())
}
