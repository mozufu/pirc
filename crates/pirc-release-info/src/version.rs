//! Release versions (P56) and `affected` ranges.
//!
//! A version is `MAJOR.MINOR.PATCH`, optionally followed by a stage,
//! `-dev.N`, `-alpha.N`, `-beta.N` or `-rc.N`. Nothing else is a version: no
//! other pre-release text, no `N` of zero or with leading zeros, no build
//! metadata and no leading `v`. Precedence compares the numbers of
//! `MAJOR.MINOR.PATCH`, then a release is newer than any staged version of the
//! same numbers, then the stage (`dev` < `alpha` < `beta` < `rc`, an explicit
//! order, not SemVer's alphabetical one), then `N`.
//!
//! Mirrored by `scripts/version.ts` and `packages/pirc_client`'s
//! `ReleaseVersion`; all three read `fixtures/release-info/cases.json`.

use std::cmp::Ordering;
use std::fmt;

/// The longest run of digits in a number of a version: it keeps every number
/// exact in every implementation, whatever integer type it has.
const MAX_DIGITS: usize = 9;

/// The pre-release stage of a version, in order of precedence.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Stage {
    Dev,
    Alpha,
    Beta,
    Rc,
}

impl Stage {
    pub fn name(self) -> &'static str {
        match self {
            Self::Dev => "dev",
            Self::Alpha => "alpha",
            Self::Beta => "beta",
            Self::Rc => "rc",
        }
    }

    fn parse(text: &str) -> Option<Self> {
        Some(match text {
            "dev" => Self::Dev,
            "alpha" => Self::Alpha,
            "beta" => Self::Beta,
            "rc" => Self::Rc,
            _ => return None,
        })
    }
}

/// A release version compared by precedence (see the module comment):
/// `0.11.0-dev.128` < `0.11.0-alpha.1` < `0.11.0-beta.1` < `0.11.0-rc.1` <
/// `0.11.0`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Version {
    major: u64,
    minor: u64,
    patch: u64,
    /// The stage and its positive number; `None` for a stable version.
    stage: Option<(Stage, u64)>,
}

/// A number of a version: digits only, no leading zero, at most
/// [`MAX_DIGITS`] of them. `positive` additionally refuses zero.
fn number(text: &str, positive: bool) -> Option<u64> {
    let valid = !text.is_empty()
        && text.len() <= MAX_DIGITS
        && text.bytes().all(|byte| byte.is_ascii_digit())
        && (text == "0" || !text.starts_with('0'));
    if !valid {
        return None;
    }
    let value: u64 = text.parse().ok()?;
    (!positive || value > 0).then_some(value)
}

impl Version {
    /// The same major and minor version: a patch of one another.
    pub fn same_line(&self, other: &Self) -> bool {
        (self.major, self.minor) == (other.major, other.minor)
    }

    pub fn parse(text: &str) -> Result<Self, String> {
        Self::parse_inner(text).ok_or_else(|| {
            format!(
                "`{text}` is not a version: expected MAJOR.MINOR.PATCH, optionally followed by \
                 -dev.N, -alpha.N, -beta.N or -rc.N (N a positive integer without leading zeros)"
            )
        })
    }

    fn parse_inner(text: &str) -> Option<Self> {
        let (core, stage) = match text.split_once('-') {
            Some((core, stage)) => (core, Some(stage)),
            None => (text, None),
        };
        let mut numbers = core.split('.');
        let major = number(numbers.next()?, false)?;
        let minor = number(numbers.next()?, false)?;
        let patch = number(numbers.next()?, false)?;
        if numbers.next().is_some() {
            return None;
        }
        let stage = match stage {
            None => None,
            Some(stage) => {
                let (name, count) = stage.split_once('.')?;
                Some((Stage::parse(name)?, number(count, true)?))
            }
        };
        Some(Self {
            major,
            minor,
            patch,
            stage,
        })
    }

    /// True for a version with a stage (`0.12.0-rc.1`). The release's
    /// `prerelease` flag, GitHub's and the index's, is exactly this (P56).
    pub fn is_prerelease(&self) -> bool {
        self.stage.is_some()
    }

    /// The stage and its number, `None` for a stable version.
    pub fn stage(&self) -> Option<(Stage, u64)> {
        self.stage
    }
}

impl fmt::Display for Version {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}.{}.{}", self.major, self.minor, self.patch)?;
        match self.stage {
            Some((stage, count)) => write!(f, "-{}.{count}", stage.name()),
            None => Ok(()),
        }
    }
}

impl Ord for Version {
    fn cmp(&self, other: &Self) -> Ordering {
        (self.major, self.minor, self.patch)
            .cmp(&(other.major, other.minor, other.patch))
            .then_with(|| match (self.stage, other.stage) {
                (None, None) => Ordering::Equal,
                // A release is newer than any staged version of the same numbers.
                (None, Some(_)) => Ordering::Greater,
                (Some(_), None) => Ordering::Less,
                (Some(a), Some(b)) => a.cmp(&b),
            })
    }
}

impl PartialOrd for Version {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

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
    fn orders_by_the_release_chain() {
        let chain = [
            "0.10.9",
            "0.11.0-dev.1",
            "0.11.0-dev.128",
            "0.11.0-alpha.1",
            "0.11.0-alpha.2",
            "0.11.0-beta.1",
            "0.11.0-rc.1",
            "0.11.0-rc.10",
            "0.11.0",
            "0.11.1-dev.1",
            "0.11.1",
            "0.12.0-dev.1",
            "1.0.0",
            "10.0.0",
        ];
        for (position, low) in chain.iter().enumerate() {
            for high in &chain[position + 1..] {
                assert!(v(low) < v(high), "{low} < {high}");
                assert!(v(high) > v(low), "{high} > {low}");
            }
        }
    }

    #[test]
    fn accepts_the_five_forms_and_derives_the_flag() {
        for (text, prerelease) in [
            ("0.11.0", false),
            ("0.11.0-dev.1", true),
            ("0.11.0-alpha.2", true),
            ("0.11.0-beta.3", true),
            ("0.11.0-rc.10", true),
        ] {
            let version = v(text);
            assert_eq!(version.is_prerelease(), prerelease, "{text}");
            assert_eq!(version.to_string(), text);
        }
        assert_eq!(v("0.11.0-rc.4").stage(), Some((Stage::Rc, 4)));
        assert_eq!(v("0.11.0").stage(), None);
    }

    #[test]
    fn refuses_everything_else() {
        for text in [
            "",
            "1.0",
            "1.0.0.0",
            "01.0.0",
            "1.00.0",
            "v1.0.0",
            "1.0.0-",
            "1.0.0-dev",
            "1.0.0-dev.",
            "1.0.0-dev.0",
            "1.0.0-dev.01",
            "1.0.0-foo.1",
            "1.0.0-DEV.1",
            "1.0.0-rc.1.2",
            "1.0.0-rc.1-2",
            "1.0.0-rc.-1",
            "1.0.0-rc.+1",
            "1.0.0+x",
            "1.0.0-rc.1+x",
            "1.0.0-alpha",
            "1.0.0-alpha.beta",
            "1.0.0 ",
            "1.0.0\n",
            "+1.0.0",
            "1.0.-1",
            "1000000000.0.0",
            "1.0.0-dev.1000000000",
        ] {
            assert!(Version::parse(text).is_err(), "{text:?}");
        }
        assert!(Version::parse("999999999.999999999.999999999-rc.999999999").is_ok());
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
        assert!(range.contains(&v("0.11.1-dev.5")));
        assert!(!range.contains(&v("0.12.2")));
        assert!(!range.contains(&v("0.11.0-rc.1")));
        let open = Range {
            from: None,
            before: None,
        };
        assert!(open.contains(&v("0.0.1")));
    }
}
