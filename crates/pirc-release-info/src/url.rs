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
