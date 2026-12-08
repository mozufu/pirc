//! SemVer 2.0 precedence and `affected` ranges.

use std::cmp::Ordering;
use std::fmt;

/// A SemVer 2.0 version compared by precedence: build metadata is ignored, so
/// `1.0.0+a` equals `1.0.0`, and `0.12.0-rc.1` is lower than `0.12.0`.
#[derive(Clone, Debug)]
pub struct Version(semver::Version);

impl Version {
    pub fn parse(text: &str) -> Result<Self, String> {
        semver::Version::parse(text)
            .map(Self)
            .map_err(|error| format!("`{text}` is not a SemVer version: {error}"))
    }

    /// True for a version with a pre-release part (`0.12.0-rc.1`).
    pub fn is_prerelease(&self) -> bool {
        !self.0.pre.is_empty()
    }
}

impl fmt::Display for Version {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        self.0.fmt(f)
    }
}

impl Ord for Version {
    fn cmp(&self, other: &Self) -> Ordering {
        (self.0.major, self.0.minor, self.0.patch)
            .cmp(&(other.0.major, other.0.minor, other.0.patch))
            .then_with(|| self.0.pre.cmp(&other.0.pre))
    }
}

impl PartialOrd for Version {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl PartialEq for Version {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}

impl Eq for Version {}

/// One `affected` range: `from` is included, `before` is excluded, and either
/// may be absent. Compared by precedence alone, so a pre-release inside the
/// range is affected.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Range {
    pub from: Option<Version>,
    pub before: Option<Version>,
}

impl Range {
    pub fn contains(&self, version: &Version) -> bool {
        self.from.as_ref().is_none_or(|from| version >= from)
            && self.before.as_ref().is_none_or(|before| version < before)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v(text: &str) -> Version {
        Version::parse(text).unwrap()
    }

    #[test]
    fn orders_by_the_semver_precedence_chain() {
        let chain = [
            "1.0.0-alpha",
            "1.0.0-alpha.1",
            "1.0.0-alpha.beta",
            "1.0.0-beta",
            "1.0.0-beta.2",
            "1.0.0-beta.11",
            "1.0.0-rc.1",
            "1.0.0",
            "1.0.1",
            "1.1.0",
            "2.0.0",
        ];
        for pair in chain.windows(2) {
            assert!(v(pair[0]) < v(pair[1]), "{} < {}", pair[0], pair[1]);
        }
    }

    #[test]
    fn ignores_build_metadata() {
        assert_eq!(v("1.0.0+a"), v("1.0.0+b"));
        assert!(v("1.0.0+a").cmp(&v("1.0.0+b")).is_eq());
    }

    #[test]
    fn refuses_what_is_not_semver() {
        for text in ["1.0", "01.0.0", "1.0.0-", "v1.0.0", "1.0.0-01", ""] {
            assert!(Version::parse(text).is_err(), "{text}");
        }
    }

    #[test]
    fn range_includes_from_and_excludes_before() {
        let range = Range {
            from: Some(v("0.11.0")),
            before: Some(v("0.12.2")),
        };
        assert!(range.contains(&v("0.11.0")));
        assert!(range.contains(&v("0.12.1")));
        assert!(range.contains(&v("0.12.2-rc.1")));
        assert!(!range.contains(&v("0.12.2")));
        assert!(!range.contains(&v("0.11.0-rc.1")));
        let open = Range {
            from: None,
            before: None,
        };
        assert!(open.contains(&v("0.0.1")));
    }
}
