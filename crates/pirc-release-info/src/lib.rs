//! Release information (M10 step 0): the release index and the per-version
//! release file, version ordering (P56), the URL rule and the pure decisions built on
//! them. No network, no async, no clock: the Gateway and the updater fetch,
//! this crate decides. Dart mirrors it in `packages/pirc_client`, and both read
//! the cases in `fixtures/release-info/cases.json`.

pub mod decide;
pub mod error;
pub mod index;
pub mod release;
pub mod time;
pub mod url;
pub mod version;

pub use decide::{
    Freshness, GithubRelease, IndexAcceptance, OfferContext, Offers, Refusal, Refused,
    ReleaseFacts, Staleness, VersionOffer, accept_index, check_consistency,
    check_file_matches_entry, evaluate_offers, matching_advisories, staleness, updater_components,
};
pub use error::{ErrorCode, ParseError};
pub use index::{
    Action, Advisory, AdvisoryKind, AdvisoryState, Component, Localized, ParsedIndex, ReleaseEntry,
    ReleaseIndex, ReleaseStatus, Severity, parse_index,
};
pub use release::{Asset, Image, ReleaseFile, Rewrite, SchemaPath, parse_release_file};
pub use time::Timestamp;
pub use url::{RELEASES_URL_PREFIX, check_release_url, github_stand_in, release_page_url};
pub use version::{Range, Stage, Version};
