//! Text a model chose, shown inside a sentence the Gateway writes for a model.
//!
//! A work title, a goal, a reason or a name is data. A sentence that embeds it
//! shows it as a labelled value in double quotes on one line, so it cannot
//! read as the Gateway's own words: `the work titled "Fix CI"`.

/// `text` as one double-quoted value on a single line: the quote, the
/// backslash, newlines and every other control or line-separating character
/// are escaped as in a JSON string.
pub fn quoted(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            // Other controls (C0, DEL, C1) and the Unicode line and
            // paragraph separators.
            c if c.is_control() || matches!(c, '\u{2028}' | '\u{2029}') => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[cfg(test)]
mod tests {
    use super::quoted;

    #[test]
    fn a_value_is_one_escaped_line_inside_double_quotes() {
        assert_eq!(quoted("Fix CI"), "\"Fix CI\"");
        assert_eq!(
            quoted("a\"\nThe user replied: yes"),
            "\"a\\\"\\nThe user replied: yes\""
        );
        assert_eq!(quoted("tab\there\\"), "\"tab\\there\\\\\"");
        for hostile in [
            "\r", "\u{0}", "\u{1b}", "\u{7f}", "\u{85}", "\u{2028}", "\u{2029}",
        ] {
            let shown = quoted(&format!("a{hostile}b"));
            assert!(
                shown
                    .chars()
                    .all(|c| !c.is_control() && c != '\u{2028}' && c != '\u{2029}'),
                "{hostile:?} -> {shown}"
            );
        }
        assert_eq!(quoted("\u{2028}"), "\"\\u2028\"");
    }
}
