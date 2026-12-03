//! Lexical checks for addresses and host names that are not public
//! internet destinations. They look only at the text: no name is resolved.
//!
//! Shared by the Node's browser host guard (`pirc-node` `browser/hosts.rs`,
//! a port of `node/browser-hosts.ts`), which also resolves names, and the
//! Gateway, which checks the links of a reader digest (plans/security.md,
//! Step 3b) without resolving them.

/// Why an IP address is not public, or `None` when it is
/// (`privateAddressKind`).
pub fn private_address_kind(address: &str) -> Option<&'static str> {
    if let Some(v4) = parse_ipv4(address) {
        return ipv4_kind(v4);
    }
    ipv6_kind(&parse_ipv6(address)?)
}

/// `parseIPv4`: exactly four dot-separated decimal parts of 1–3 digits,
/// each at most 255 (leading zeros are decimal).
pub fn parse_ipv4(text: &str) -> Option<u32> {
    let parts: Vec<&str> = text.split('.').collect();
    if parts.len() != 4 {
        return None;
    }
    let mut value: u32 = 0;
    for part in parts {
        if part.is_empty() || part.len() > 3 || !part.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        let byte: u32 = part.parse().ok()?;
        if byte > 255 {
            return None;
        }
        value = value * 256 + byte;
    }
    Some(value)
}

const V4_RANGES: &[(&str, u32, &str)] = &[
    ("0.0.0.0", 8, "unspecified"),
    ("10.0.0.0", 8, "private"),
    ("100.64.0.0", 10, "carrier-grade NAT"),
    ("127.0.0.0", 8, "loopback"),
    ("169.254.0.0", 16, "link-local"),
    ("172.16.0.0", 12, "private"),
    ("192.0.0.0", 24, "reserved"),
    ("192.0.2.0", 24, "reserved"),
    ("192.88.99.0", 24, "reserved"),
    ("192.168.0.0", 16, "private"),
    ("198.18.0.0", 15, "reserved"),
    ("198.51.100.0", 24, "reserved"),
    ("203.0.113.0", 24, "reserved"),
    ("224.0.0.0", 4, "multicast"),
    ("240.0.0.0", 4, "reserved"),
];

pub fn in_v4(address: u32, base: u32, bits: u32) -> bool {
    bits == 0 || (address >> (32 - bits)) == (base >> (32 - bits))
}

fn ipv4_kind(address: u32) -> Option<&'static str> {
    V4_RANGES.iter().find_map(|&(base, bits, kind)| {
        let base = parse_ipv4(base).expect("valid range");
        in_v4(address, base, bits).then_some(kind)
    })
}

/// `parseIPv6`: eight 16-bit groups, or `None`. Accepts `::`, embedded
/// dotted IPv4, brackets and zone ids.
pub fn parse_ipv6(text: &str) -> Option<[u16; 8]> {
    let mut raw = text.trim();
    if raw.starts_with('[') && raw.ends_with(']') && raw.len() >= 2 {
        raw = &raw[1..raw.len() - 1];
    }
    // `.replace(/%.*$/, '')`: `.` stops at line terminators.
    let mut raw = match raw.find('%') {
        Some(at) if !raw[at..].contains(['\n', '\r', '\u{2028}', '\u{2029}']) => {
            raw[..at].to_owned()
        }
        Some(_) => return None,
        None => raw.to_owned(),
    };
    if !raw.contains(':') {
        return None;
    }
    let mut tail: Vec<u32> = Vec::new();
    let last_colon = raw.rfind(':').expect("has a colon");
    let last = &raw[last_colon + 1..];
    if last.contains('.') {
        let v4 = parse_ipv4(last)?;
        tail = vec![v4 / 65536, v4 % 65536];
        // `::ffff:1.2.3.4` → `::ffff` + two groups; `::1.2.3.4` → `::` + two groups.
        raw.truncate(last_colon);
        if raw.ends_with(':') {
            raw.push(':');
        }
    }
    let halves: Vec<&str> = raw.split("::").collect();
    if halves.len() > 2 {
        return None;
    }
    let groups = |part: &str| -> Option<Vec<u32>> {
        if part.is_empty() {
            return Some(Vec::new());
        }
        part.split(':')
            .map(|item| {
                (!item.is_empty() && item.len() <= 4 && item.bytes().all(|b| b.is_ascii_hexdigit()))
                    .then(|| u32::from_str_radix(item, 16).expect("hex"))
            })
            .collect()
    };
    let a = groups(halves[0])?;
    let mut b = if halves.len() == 2 {
        groups(halves[1])?
    } else {
        Vec::new()
    };
    b.extend(tail);
    let missing = 8 - a.len() as i64 - b.len() as i64;
    if (halves.len() == 1 && missing != 0) || (halves.len() == 2 && missing < 1) {
        return None;
    }
    let mut out = [0u16; 8];
    let all = a
        .iter()
        .copied()
        .chain(std::iter::repeat_n(0, missing.max(0) as usize))
        .chain(b);
    for (slot, value) in out.iter_mut().zip(all) {
        *slot = value as u16;
    }
    Some(out)
}

fn ipv6_kind(g: &[u16; 8]) -> Option<&'static str> {
    let embedded = |hi: u16, lo: u16| ipv4_kind(u32::from(hi) * 65536 + u32::from(lo));
    if g.iter().all(|&x| x == 0) {
        return Some("unspecified");
    }
    if g[..7].iter().all(|&x| x == 0) && g[7] == 1 {
        return Some("loopback");
    }
    // IPv4-mapped (::ffff:a.b.c.d) and IPv4-compatible (::a.b.c.d): the IPv4 rules apply.
    if g[..5].iter().all(|&x| x == 0) && (g[5] == 0xffff || g[5] == 0) {
        return embedded(g[6], g[7]).or(if g[5] == 0 { Some("reserved") } else { None });
    }
    // NAT64 (64:ff9b::/96) and 6to4 (2002::/16) carry an IPv4 address too.
    if g[0] == 0x64 && g[1] == 0xff9b && g[2..6].iter().all(|&x| x == 0) {
        return embedded(g[6], g[7]);
    }
    if g[0] == 0x2002 {
        return embedded(g[1], g[2]);
    }
    let first = g[0];
    if first & 0xfe00 == 0xfc00 {
        return Some("unique-local");
    }
    if first & 0xffc0 == 0xfe80 {
        return Some("link-local");
    }
    if first & 0xffc0 == 0xfec0 {
        return Some("site-local");
    }
    if first & 0xff00 == 0xff00 {
        return Some("multicast");
    }
    if first == 0x2001 && g[1] == 0x0db8 {
        return Some("reserved");
    }
    None
}

/// Host names that only ever mean something on this machine or network
/// (`localNameKind`).
pub fn local_name_kind(hostname: &str) -> Option<&'static str> {
    let lower = hostname.to_lowercase();
    let host = lower.strip_suffix('.').unwrap_or(&lower);
    if host == "localhost" || host.ends_with(".localhost") {
        return Some("loopback");
    }
    for suffix in [
        ".local",
        ".internal",
        ".home.arpa",
        ".lan",
        ".intranet",
        ".corp",
    ] {
        if host.ends_with(suffix) || host == &suffix[1..] {
            return Some("local network");
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_literal_addresses_and_local_names() {
        assert_eq!(private_address_kind("10.1.2.3"), Some("private"));
        assert_eq!(private_address_kind("[::1]"), Some("loopback"));
        assert_eq!(
            private_address_kind("::ffff:169.254.169.254"),
            Some("link-local")
        );
        assert_eq!(private_address_kind("93.184.216.34"), None);
        assert_eq!(private_address_kind("example.com"), None);
        assert_eq!(local_name_kind("printer.local."), Some("local network"));
        assert_eq!(local_name_kind("LOCALHOST"), Some("loopback"));
        assert_eq!(local_name_kind("example.com"), None);
        assert!(in_v4(parse_ipv4("10.9.8.7").unwrap(), 0x0a00_0000, 8));
        assert_eq!(parse_ipv6("::"), Some([0; 8]));
    }
}
