//! The owner's command domains: the hosts the owner lets the shell commands
//! of pots and their work reach, besides what a node's own configuration
//! allows. One list per owner, shared by all their pots. The Gateway stores
//! it and the node applies it; both check every entry here.
//!
//! An entry is a public domain name, `example.com` or `*.example.com` (the
//! names under it, not the name itself), and is reached on port 443 only. It
//! is kept in its canonical spelling: ASCII (an internationalized name in its
//! `xn--` form, as the sandbox's proxy compares names), lower case, without a
//! trailing dot.

use crate::session::POT_WORK_ALLOWED_DOMAINS;

/// How many entries one owner's list holds.
pub const MAX_COMMAND_DOMAINS: usize = 100;

/// The port every entry is reached on.
pub const COMMAND_PORT: u16 = 443;

/// Why a text is not an entry.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// A whole address was given (a scheme, a path, a query or a user name).
    Url,
    /// A port was typed.
    Port,
    /// An IP address.
    Address,
    /// `localhost`, or a name that only means something on a local network.
    Local,
    /// A name with one label.
    SingleLabel,
    /// `*` anywhere but in `*.` in front of a name with two labels or more.
    Wildcard,
    /// Not a host name.
    Invalid,
}

/// Name suffixes that are never public: a name is one of them or ends in
/// one of them.
const LOCAL_SUFFIXES: [&str; 14] = [
    "localhost",
    "local",
    "localdomain",
    "internal",
    "intranet",
    "lan",
    "home",
    "arpa",
    "corp",
    "private",
    "test",
    "example",
    "invalid",
    "onion",
];

/// The canonical spelling of `text`, which is ASCII already (the caller
/// converts an internationalized name first), or why it is refused.
pub fn command_domain(text: &str) -> Result<String, Refusal> {
    let text = text.trim();
    if text.contains("://") || text.contains(['/', '\\', '?', '#', '@']) {
        return Err(Refusal::Url);
    }
    if text.contains([':', '[', ']']) {
        let bare = text.trim_start_matches('[').trim_end_matches(']');
        return Err(if bare.parse::<std::net::Ipv6Addr>().is_ok() {
            Refusal::Address
        } else {
            Refusal::Port
        });
    }
    if !text.is_ascii() {
        return Err(Refusal::Invalid);
    }
    let lower = text.to_ascii_lowercase();
    let lower = lower.strip_suffix('.').unwrap_or(&lower);
    let (wildcard, host) = match lower.strip_prefix("*.") {
        Some(host) => (true, host),
        None => (false, lower),
    };
    if host.contains('*') {
        return Err(Refusal::Wildcard);
    }
    let labels: Vec<&str> = host.split('.').collect();
    let label = |part: &&str| {
        (1..=63).contains(&part.len())
            && part.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
            && !part.starts_with('-')
            && !part.ends_with('-')
    };
    if host.len() > 253 || !labels.iter().all(label) {
        return Err(Refusal::Invalid);
    }
    // Any spelling a URL parser reads as an IPv4 address: the last label is a
    // number, decimal or hexadecimal.
    let number = |part: &str| {
        part.bytes().all(|b| b.is_ascii_digit())
            || part
                .strip_prefix("0x")
                .is_some_and(|hex| hex.bytes().all(|b| b.is_ascii_hexdigit()))
    };
    let top = labels.last().copied().unwrap_or_default();
    if number(top) {
        return Err(Refusal::Address);
    }
    if LOCAL_SUFFIXES.contains(&top) {
        return Err(Refusal::Local);
    }
    if labels.len() < 2 {
        return Err(if wildcard {
            Refusal::Wildcard
        } else {
            Refusal::SingleLabel
        });
    }
    // A top-level domain is alphabetic, or an internationalized one.
    if !(top.len() >= 2
        && (top.bytes().all(|b| b.is_ascii_alphabetic()) || top.starts_with("xn--")))
    {
        return Err(Refusal::Invalid);
    }
    Ok(lower.to_owned())
}

/// Whether `domain` (canonical) is in the built-in list of a pot's work
/// ([`POT_WORK_ALLOWED_DOMAINS`]). A wildcard never is: the list names
/// single hosts.
pub fn built_in(domain: &str) -> bool {
    POT_WORK_ALLOWED_DOMAINS
        .iter()
        .any(|entry| entry.strip_suffix(":443") == Some(domain))
}

/// The hosts of the built-in list of a pot's work, without the port.
pub fn built_in_hosts() -> impl Iterator<Item = &'static str> {
    POT_WORK_ALLOWED_DOMAINS
        .iter()
        .map(|entry| entry.strip_suffix(":443").unwrap_or(entry))
}

/// The sandbox allowlist entry of a canonical domain.
pub fn entry(domain: &str) -> String {
    format!("{domain}:{COMMAND_PORT}")
}

/// Whether the configured allowlist entry `configured` lets through all that
/// the entry of `domain` does.
fn covers(configured: &str, domain: &str) -> bool {
    let (host, port) = match configured.split_once(':') {
        Some((host, port)) => (host, Some(port)),
        None => (configured, None),
    };
    if port.is_some_and(|port| port != "443") {
        return false;
    }
    let host = host.to_ascii_lowercase();
    if host == domain {
        return true;
    }
    host.strip_prefix("*.").is_some_and(|base| {
        let name = domain.strip_prefix("*.");
        name == Some(base) || name.unwrap_or(domain).ends_with(&format!(".{base}"))
    })
}

/// The sandbox entries that only the owner's list adds to a pot's commands:
/// the valid ones of `domains` that `configured` (the entries the node's
/// configuration and the built-in list give) does not already cover.
pub(crate) fn added_entries(domains: &[String], configured: &[String]) -> Vec<String> {
    let mut added: Vec<String> = Vec::new();
    for domain in domains.iter().take(MAX_COMMAND_DOMAINS) {
        if command_domain(domain).as_deref() != Ok(domain.as_str())
            || configured.iter().any(|item| covers(item, domain))
        {
            continue;
        }
        let entry = entry(domain);
        if !added.contains(&entry) {
            added.push(entry);
        }
    }
    added
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_public_names_in_one_spelling() {
        for (text, canonical) in [
            ("example.com", "example.com"),
            ("  Docs.Example.COM.  ", "docs.example.com"),
            ("*.Example.com", "*.example.com"),
            ("xn--mnchen-3ya.de", "xn--mnchen-3ya.de"),
            ("test.xn--p1ai", "test.xn--p1ai"),
            ("a-b.co.uk", "a-b.co.uk"),
            ("1password.com", "1password.com"),
            ("test.example.org", "test.example.org"),
            ("local.example.net", "local.example.net"),
        ] {
            assert_eq!(command_domain(text).as_deref(), Ok(canonical), "{text}");
        }
    }

    #[test]
    fn refuses_what_is_not_a_public_name() {
        use Refusal::*;
        for (text, why) in [
            ("https://example.com/path", Url),
            ("example.com/path", Url),
            ("example.com?x=1", Url),
            ("user@example.com", Url),
            ("example.com#a", Url),
            ("example.com:443", Port),
            ("example.com:8080", Port),
            ("::1", Address),
            ("[2001:db8::1]", Address),
            ("127.0.0.1", Address),
            ("10.0.0.1.", Address),
            ("0x7f.0.0.1", Address),
            ("127.1", Address),
            ("2130706433", Address),
            ("*.0.0.1", Address),
            ("localhost", Local),
            ("LOCALHOST.", Local),
            ("app.localhost", Local),
            ("*.localhost", Local),
            ("printer.local", Local),
            ("metadata.google.internal", Local),
            ("nas.lan", Local),
            ("router.home.arpa", Local),
            ("db.corp", Local),
            ("a.test", Local),
            ("intranet", Local),
            ("myhost", SingleLabel),
            ("com", SingleLabel),
            ("*.com", Wildcard),
            ("*", Wildcard),
            ("a.*.com", Wildcard),
            ("*.*.example.com", Wildcard),
            ("", Invalid),
            (".", Invalid),
            ("a..com", Invalid),
            ("-a.com", Invalid),
            ("a_b.com", Invalid),
            ("a b.com", Invalid),
            ("münchen.de", Invalid),
            ("example.c", Invalid),
            ("example.c0m", Invalid),
        ] {
            assert_eq!(command_domain(text), Err(why), "{text:?}");
        }
        let long = format!("{}.com", "a".repeat(64));
        assert_eq!(command_domain(&long), Err(Invalid));
        let longer = format!("{}com", "abcdefgh.".repeat(30));
        assert_eq!(command_domain(&longer), Err(Invalid));
    }

    #[test]
    fn knows_the_built_in_hosts() {
        assert!(built_in("github.com"));
        assert!(built_in("registry.npmjs.org"));
        assert!(!built_in("api.github.com"));
        assert!(!built_in("*.github.com"));
        assert_eq!(built_in_hosts().count(), POT_WORK_ALLOWED_DOMAINS.len());
        assert!(built_in_hosts().all(|host| command_domain(host).as_deref() == Ok(host)));
    }

    #[test]
    fn leaves_out_what_the_configuration_already_lets_through() {
        let list = |items: &[&str]| -> Vec<String> {
            items.iter().map(|item| (*item).to_owned()).collect()
        };
        let domains = list(&[
            "same.example.com",
            "any.example.com",
            "wild.example.org",
            "*.example.net",
            "other-port.example.com",
            "new.example.com",
            "new.example.com",
            "NOT-CANONICAL.example.com",
            "localhost",
        ]);
        let configured = list(&[
            "same.example.com:443",
            "Any.example.com",
            "*.example.org:443",
            "*.example.net",
            "other-port.example.com:8443",
        ]);
        assert_eq!(
            added_entries(&domains, &configured),
            ["other-port.example.com:443", "new.example.com:443"]
        );
    }
}
