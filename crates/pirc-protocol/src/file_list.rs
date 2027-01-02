//! The pages of a list of files (P91): the Gateway lists those of Chat and a
//! node those of Work, in the same way.

use serde::Deserialize;

/// Files of one answer.
pub const FILE_LIST_PAGE: usize = 100;
const MAX_SEARCH: usize = 255;

/// What is asked for; absent means all of it, the newest first.
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct FileListQuery {
    /// Part of the name.
    pub search: Option<String>,
    pub kind: Option<FileKind>,
    #[serde(default)]
    pub order: FileOrder,
    /// `next` of the page before.
    pub after: Option<String>,
    /// Of this thread, or this conversation of Work.
    #[serde(rename = "in")]
    pub within: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FileKind {
    Image,
    Video,
    Audio,
    /// Documents, archives and everything else.
    Other,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FileOrder {
    #[default]
    Newest,
    Largest,
}

/// The SQL of a page over `created_at`, `byte_size`, `mime_type`, `id` and the
/// column of the name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileListSql {
    /// Conditions, with `:search`, `:value` and `:id`.
    pub conditions: String,
    pub order: &'static str,
    /// A `LIKE … ESCAPE '\'` pattern.
    pub search: String,
    /// The order's value and the ID of the last file of the page before.
    pub after: (i64, String),
}

impl FileListQuery {
    /// `None` for a query no client sends.
    pub fn sql(&self, name: &str) -> Option<FileListSql> {
        let search = self.search.as_deref().unwrap_or("").trim();
        if search.len() > MAX_SEARCH {
            return None;
        }
        let column = self.order.column();
        let (value, id) = match &self.after {
            None => (i64::MAX, String::new()),
            Some(after) => {
                let (value, id) = after.split_once('.')?;
                if id.is_empty() || id.len() > 200 {
                    return None;
                }
                (value.parse().ok()?, id.to_owned())
            }
        };
        let mut conditions = format!(
            "{name} LIKE :search ESCAPE '\\'
             AND ({column}<:value OR ({column}=:value AND id<:id))"
        );
        let of = |kind: &str| format!("mime_type LIKE '{kind}/%'");
        match self.kind {
            None => {}
            Some(FileKind::Image) => conditions += &format!(" AND {}", of("image")),
            Some(FileKind::Video) => conditions += &format!(" AND {}", of("video")),
            Some(FileKind::Audio) => conditions += &format!(" AND {}", of("audio")),
            Some(FileKind::Other) => {
                conditions += &format!(
                    " AND NOT ({} OR {} OR {})",
                    of("image"),
                    of("video"),
                    of("audio")
                );
            }
        }
        let escaped = search
            .replace('\\', "\\\\")
            .replace('%', "\\%")
            .replace('_', "\\_");
        Some(FileListSql {
            conditions,
            order: match self.order {
                FileOrder::Newest => "created_at DESC,id DESC",
                FileOrder::Largest => "byte_size DESC,id DESC",
            },
            search: format!("%{escaped}%"),
            after: (value, id),
        })
    }

    /// Where the page after a file goes on.
    pub fn next(&self, created_at: i64, byte_size: i64, id: &str) -> String {
        let value = match self.order {
            FileOrder::Newest => created_at,
            FileOrder::Largest => byte_size,
        };
        format!("{value}.{id}")
    }
}

impl FileOrder {
    fn column(self) -> &'static str {
        match self {
            Self::Newest => "created_at",
            Self::Largest => "byte_size",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_page_goes_on_after_the_one_before() {
        let query = FileListQuery {
            order: FileOrder::Largest,
            ..FileListQuery::default()
        };
        let next = query.next(7, 42, "file.1");
        assert_eq!(next, "42.file.1");
        let after = FileListQuery {
            after: Some(next),
            ..query
        };
        assert_eq!(after.sql("name").unwrap().after, (42, "file.1".to_owned()));
        for bad in ["", "42", "42.", "x.id"] {
            let query = FileListQuery {
                after: Some(bad.into()),
                ..FileListQuery::default()
            };
            assert!(query.sql("name").is_none(), "{bad}");
        }
    }

    #[test]
    fn a_search_has_no_wildcards() {
        let query = FileListQuery {
            search: Some(" 100%_a\\b ".into()),
            ..FileListQuery::default()
        };
        assert_eq!(query.sql("name").unwrap().search, "%100\\%\\_a\\\\b%");
    }
}
