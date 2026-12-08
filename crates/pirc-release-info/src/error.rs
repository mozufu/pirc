//! Why a document was refused. The codes are the contract the shared fixtures
//! and the Dart parser use; the message is for people.

use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorCode {
    /// Not JSON.
    InvalidJson,
    /// A `format` this reader does not know.
    UnsupportedFormat,
    /// A missing field, a field of the wrong type or an invalid value.
    InvalidField,
    /// A field the strict release file does not define.
    UnknownField,
    /// A link that is not the release's own page under the repository's
    /// GitHub Releases.
    ForeignUrl,
    DuplicateVersion,
    DuplicateAdvisory,
}

impl ErrorCode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::InvalidJson => "invalid_json",
            Self::UnsupportedFormat => "unsupported_format",
            Self::InvalidField => "invalid_field",
            Self::UnknownField => "unknown_field",
            Self::ForeignUrl => "foreign_url",
            Self::DuplicateVersion => "duplicate_version",
            Self::DuplicateAdvisory => "duplicate_advisory",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ParseError {
    pub code: ErrorCode,
    pub message: String,
}

impl ParseError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    pub(crate) fn field(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::InvalidField, message)
    }
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code.as_str(), self.message)
    }
}

impl std::error::Error for ParseError {}
