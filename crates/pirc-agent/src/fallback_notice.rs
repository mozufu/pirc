//! The warning an agent shows when a run switches to a fallback model. The
//! node reads it for its log, so its form is written and read here.

const START: &str = "Model ";
const FAILED: &str = " failed (";
const SWITCHING: &str = "); switching to ";

/// A switch within a run: `from` and `to` are `provider/model` (`from` is
/// `none` when no model was selected).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FallbackNotice {
    pub from: String,
    pub reason: String,
    pub to: String,
}

impl FallbackNotice {
    pub fn text(&self) -> String {
        format!(
            "{START}{}{FAILED}{}{SWITCHING}{}",
            self.from, self.reason, self.to
        )
    }

    /// The notice `text` is, if it is one.
    pub fn parse(text: &str) -> Option<Self> {
        let rest = text.strip_prefix(START)?;
        let (from, rest) = rest.split_once(FAILED)?;
        let (reason, to) = rest.rsplit_once(SWITCHING)?;
        let name = |name: &str| !name.is_empty() && !name.contains(char::is_whitespace);
        (name(from) && name(to)).then(|| Self {
            from: from.to_owned(),
            reason: reason.to_owned(),
            to: to.to_owned(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_is_shown_is_read_back() {
        let notice = FallbackNotice {
            from: "p/first".into(),
            reason: "Model request failed (HTTP 503)".into(),
            to: "q/second".into(),
        };
        assert_eq!(
            notice.text(),
            "Model p/first failed (Model request failed (HTTP 503)); switching to q/second"
        );
        assert_eq!(FallbackNotice::parse(&notice.text()), Some(notice));
        for other in [
            "Model context window exceeded",
            "Model p failed (x); switching to two words",
            "Tool list: x ignored",
        ] {
            assert_eq!(FallbackNotice::parse(other), None, "{other}");
        }
    }
}
