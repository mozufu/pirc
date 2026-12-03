//! The external content reader (plans/security.md, Step 3b): the limits
//! the Node, the Gateway and the agent share, and the digest a pot gets
//! instead of a web page.
//!
//! The Node loads the page in a fresh browser context and sends its text
//! and links to the Gateway ([`crate::NodeMessage::ReaderStart`]). The
//! Gateway runs the reader model and answers with a validated
//! [`ReaderDigest`] ([`crate::GatewayMessage::ReaderEnd`]).
//!
//! Every length here counts characters (Unicode scalar values, Rust's
//! `chars()`), as SQLite's `length()` does on text.

use serde::{Deserialize, Serialize};

/// The tool a pot reads web pages with.
pub const WEB_READ_TOOL: &str = "web_read";
/// The `web_read` argument that asks for the page itself (raw page access
/// for a pot, P40).
pub const WEB_READ_RAW_ARG: &str = "raw";
/// The longest question a `web_read` call may ask the reader. A question is
/// one line ([`valid_web_read_question`]).
pub const WEB_READ_QUESTION_MAX: usize = 300;

/// How long the Node waits for a page to load for a read.
pub const READER_LOAD_TIMEOUT_MS: u64 = 30_000;
/// The most page text the reader gets; longer text is cut, with a note.
pub const READER_TEXT_MAX_CHARS: usize = 200_000;
/// The most links the Node sends for one page (absolute `a.href` of every
/// frame).
pub const READER_PAGE_LINKS_MAX: usize = 2_000;
/// The longest link the Node sends, and the longest a digest keeps.
pub const READER_LINK_MAX_CHARS: usize = 2_048;
/// Reads one Node runs at the same time.
pub const READS_IN_FLIGHT_MAX: usize = 2;
/// Reads of one Node that may wait for the Gateway's reader at a time: the
/// Node sends no more, and the Gateway runs no more for one Node.
pub const READS_PER_NODE_MAX: usize = 8;
/// The reader model's output limit, in tokens.
pub const READER_MAX_TOKENS: u64 = 4_096;

/// The longest digest title.
pub const DIGEST_TITLE_MAX_CHARS: usize = 300;
/// The most facts in a digest.
pub const DIGEST_FACTS_MAX: usize = 20;
/// The longest digest fact.
pub const DIGEST_FACT_MAX_CHARS: usize = 300;
/// The longest answer to a question; kept only when a question was asked.
pub const DIGEST_ANSWER_MAX_CHARS: usize = 2_000;
/// The most links in a digest.
pub const DIGEST_LINKS_MAX: usize = 50;

/// The most addresses the Gateway remembers per pot as known to it (P41
/// exits): user messages, search results and digest links. The oldest are
/// forgotten first. The Gateway's `pot_known_urls` table enforces the same
/// number (`pots/reader.sql`).
pub const POT_KNOWN_URLS_MAX: usize = 1_000;
/// The shortest and longest address the Gateway remembers as known.
pub const KNOWN_URL_MIN_CHARS: usize = 8;
pub const KNOWN_URL_MAX_CHARS: usize = 2_048;

/// Whether `question` is a valid `web_read` question: not blank, at most
/// [`WEB_READ_QUESTION_MAX`] characters, and one line (no control
/// characters, no line or paragraph separators).
pub fn valid_web_read_question(question: &str) -> bool {
    !question.trim().is_empty()
        && question.chars().count() <= WEB_READ_QUESTION_MAX
        && !question
            .chars()
            .any(|c| c.is_control() || matches!(c, '\u{2028}' | '\u{2029}'))
}

/// What a pot gets instead of a web page. Written by the reader model and
/// validated by the Gateway: an item that breaks a limit or a rule is
/// dropped, never cut or repaired, and every link was in the page.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReaderDigest {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(default)]
    pub facts: Vec<String>,
    /// The answer to the pot's question; absent when none was asked.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub answer: Option<String>,
    #[serde(default)]
    pub links: Vec<String>,
}

/// Why the Gateway made no digest (`reader_unavailable`, a budget refusal,
/// a model error, an invalid digest).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ReaderError {
    pub code: String,
    pub message: String,
}

/// `ReaderEnd.result` on the wire: `{"ok": digest}` or `{"error": {code,
/// message}}`, a [`Result`] in Rust.
pub(crate) mod result {
    use serde::{Deserialize, Deserializer, Serialize, Serializer};

    use super::{ReaderDigest, ReaderError};

    #[derive(Serialize)]
    #[serde(rename_all = "snake_case")]
    enum Out<'a> {
        Ok(&'a ReaderDigest),
        Error(&'a ReaderError),
    }

    #[derive(Deserialize)]
    #[serde(rename_all = "snake_case")]
    enum In {
        Ok(ReaderDigest),
        Error(ReaderError),
    }

    pub fn serialize<S: Serializer>(
        value: &Result<ReaderDigest, ReaderError>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        match value {
            Ok(digest) => Out::Ok(digest),
            Err(error) => Out::Error(error),
        }
        .serialize(serializer)
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(
        deserializer: D,
    ) -> Result<Result<ReaderDigest, ReaderError>, D::Error> {
        Ok(match In::deserialize(deserializer)? {
            In::Ok(digest) => Ok(digest),
            In::Error(error) => Err(error),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::round_trip;
    use serde_json::json;

    #[test]
    fn questions_are_one_short_line() {
        assert!(valid_web_read_question("What is the install command?"));
        assert!(valid_web_read_question(&"é".repeat(WEB_READ_QUESTION_MAX)));
        for invalid in [
            String::new(),
            "  ".to_owned(),
            "a".repeat(WEB_READ_QUESTION_MAX + 1),
            "first\nsecond".to_owned(),
            "first\rsecond".to_owned(),
            "tab\there".to_owned(),
            "first\u{2028}second".to_owned(),
        ] {
            assert!(!valid_web_read_question(&invalid), "{invalid:?}");
        }
    }

    #[test]
    fn digests_round_trip_and_refuse_unknown_fields() {
        round_trip::<ReaderDigest>(&json!({ "title": "T", "facts": ["a"], "answer": "b",
            "links": ["https://example.com/"] }))
        .unwrap();
        round_trip::<ReaderDigest>(&json!({ "facts": [], "links": [] })).unwrap();
        assert!(round_trip::<ReaderDigest>(&json!({ "facts": [], "links": [], "x": 1 })).is_err());
    }
}
