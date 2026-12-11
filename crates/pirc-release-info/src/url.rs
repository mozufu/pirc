//! The URL rule (P22): the only links in release information are the release
//! pages of the repository's GitHub Releases.

use crate::error::{ErrorCode, ParseError};

/// Every link shown to a user starts with this.
pub const RELEASES_URL_PREFIX: &str = "https://github.com/mozufu/pirc/releases/";

/// The page of one release, `…/releases/tag/<tag>`.
pub fn release_page_url(tag: &str) -> String {
    format!("{RELEASES_URL_PREFIX}tag/{tag}")
}

/// Accepts only the exact tag page of `tag`; any other text, including other
/// pages under the releases prefix, other hosts and look-alike prefixes, is
/// refused.
pub fn check_release_url(url: &str, tag: &str) -> Result<(), ParseError> {
    if url == release_page_url(tag) {
        Ok(())
    } else {
        Err(ParseError::new(
            ErrorCode::ForeignUrl,
            format!("`{url}` is not {}", release_page_url(tag)),
        ))
    }
}

/// A local stand-in for every GitHub host, for tests on this host only:
/// `http://127.0.0.1:<port>` or `http://[::1]:<port>` (a trailing `/` is
/// dropped), nothing else. Release information is otherwise only ever read
/// from GitHub (P22). The Gateway (`PIRC_UPDATES_GITHUB_BASE`) and the
/// updater apply this same rule.
pub fn github_stand_in(value: &str) -> Option<String> {
    let port = value
        .strip_prefix("http://127.0.0.1:")
        .or_else(|| value.strip_prefix("http://[::1]:"))
        .map(|port| port.strip_suffix('/').unwrap_or(port))?;
    let valid = !port.is_empty()
        && port.len() <= 5
        && port.bytes().all(|b| b.is_ascii_digit())
        && port.parse::<u16>().is_ok_and(|port| port > 0);
    valid.then(|| value.trim_end_matches('/').to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_only_the_exact_tag_page() {
        assert!(
            check_release_url(
                "https://github.com/mozufu/pirc/releases/tag/v1.2.3",
                "v1.2.3"
            )
            .is_ok()
        );
        for url in [
            "https://github.com/mozufu/pirc/releases/tag/v1.2.4",
            "https://github.com/mozufu/pirc/releases/tag/v1.2.3/",
            "https://github.com/mozufu/pirc/releases/tag/v1.2.3?x=1",
            "https://github.com/mozufu/pirc/releases/",
            "http://github.com/mozufu/pirc/releases/tag/v1.2.3",
            "https://github.com.evil.example/mozufu/pirc/releases/tag/v1.2.3",
            "https://github.com/mozufu/pirc-evil/releases/tag/v1.2.3",
            "https://github.com/mozufu/pirc/releases/../../x/tag/v1.2.3",
            "",
        ] {
            let error = check_release_url(url, "v1.2.3").unwrap_err();
            assert_eq!(error.code, ErrorCode::ForeignUrl, "{url}");
        }
    }
}
