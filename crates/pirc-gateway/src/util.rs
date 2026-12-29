//! Small helpers shared by the gateway's modules (`apps/gateway/src/util.ts`).

use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{Map, Value};
use sha2::{Digest, Sha256};

/// A Node's clock may differ from this one, so it says how long a waiting
/// question has left (`expiresInMs`). Turn that into `expiresAt` by this clock.
/// A Node that sends no duration keeps its own `expiresAt`.
pub fn adopt_time_left(interaction: &mut serde_json::Value) {
    let left = interaction
        .as_object_mut()
        .and_then(|row| row.shift_remove("expiresInMs"))
        .and_then(|left| left.as_i64());
    if let Some(left) = left {
        interaction["expiresAt"] = serde_json::json!(now_ms().saturating_add(left.max(0)));
    }
}

/// Add `expiresInMs`, what a waiting question has left by this clock, next
/// to `expiresAt`.
pub fn add_time_left(interaction: &mut serde_json::Value) {
    adopt_time_left(interaction);
    let pending = interaction["status"]
        .as_str()
        .is_none_or(|status| status == "pending");
    if let Some(at) = interaction["expiresAt"].as_i64()
        && pending
    {
        interaction["expiresInMs"] = serde_json::json!((at - now_ms()).max(0));
    }
}

/// Milliseconds since the Unix epoch (`Date.now()`).
pub fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |elapsed| elapsed.as_millis() as i64)
}

/// `n` bytes from the operating system's random source.
pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut bytes = [0; N];
    getrandom::fill(&mut bytes).expect("the operating system's random source failed");
    bytes
}

/// A random (version 4) UUID, lowercase (`crypto.randomUUID()`).
pub fn uuid() -> String {
    uuid_from(random_bytes::<16>())
}

/// `bytes` in the form of a random UUID.
pub fn uuid_from(mut bytes: [u8; 16]) -> String {
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let hex = hex(&bytes);
    format!(
        "{}-{}-{}-{}-{}",
        &hex[..8],
        &hex[8..12],
        &hex[12..16],
        &hex[16..20],
        &hex[20..]
    )
}

/// `<prefix>_<uuid>`: the gateway's generated ids.
pub fn new_id(prefix: &str) -> String {
    format!("{prefix}_{}", uuid())
}

pub fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write;
    bytes
        .iter()
        .fold(String::with_capacity(bytes.len() * 2), |mut out, byte| {
            let _ = write!(out, "{byte:02x}");
            out
        })
}

pub fn sha256_hex(data: impl AsRef<[u8]>) -> String {
    hex(&Sha256::digest(data.as_ref()))
}

/// The value with object keys sorted, so equal payloads hash equally, and
/// integral numbers written as integers (`JSON.stringify(1.0)` is `1`).
fn stable(value: &Value) -> Value {
    match value {
        Value::Number(number) if number.is_f64() => number
            .as_f64()
            .filter(|f| f.fract() == 0.0 && f.abs() < 9.007_199_254_740_992e15)
            .map_or_else(|| value.clone(), |f| Value::from(f as i64)),
        Value::Array(items) => items.iter().map(stable).collect(),
        Value::Object(object) => {
            let mut entries: Vec<_> = object.iter().collect();
            entries.sort_by(|a, b| a.0.cmp(b.0));
            Value::Object(
                entries
                    .into_iter()
                    .map(|(key, item)| (key.clone(), stable(item)))
                    .collect::<Map<_, _>>(),
            )
        }
        _ => value.clone(),
    }
}

/// SHA-256 of the payload's JSON with sorted keys: a command's identity.
pub fn payload_hash(value: &Value) -> String {
    sha256_hex(stable(value).to_string())
}

/// `#[serde(default, deserialize_with = "present")]`: an optional field
/// that may be absent but not `null`, like zod's `.optional()`.
pub fn present<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: serde::Deserialize<'de>,
{
    T::deserialize(deserializer).map(Some)
}

/// Parse stored JSON, or `fallback` when it does not parse (`safeJson`).
pub fn safe_json(text: &str, fallback: Value) -> Value {
    serde_json::from_str(text).unwrap_or(fallback)
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn a_nodes_time_left_wins_over_its_clock() {
        let before = now_ms();
        let mut question = json!({ "status": "pending",
            "expiresAt": before - 3_540_000, "expiresInMs": 60_000 });
        add_time_left(&mut question);
        assert!(question["expiresAt"].as_i64().unwrap() >= before + 60_000);
        assert!(question["expiresInMs"].as_i64().unwrap() > 50_000);
    }

    #[test]
    fn uuids() {
        let id = uuid();
        assert_eq!(id.len(), 36);
        assert_eq!(&id[14..15], "4");
        assert!("89ab".contains(&id[19..20]));
        assert_ne!(uuid(), id);
        assert!(new_id("session").starts_with("session_"));
    }

    #[test]
    fn payload_hashes_ignore_key_order() {
        assert_eq!(
            payload_hash(&json!({ "a": 1, "b": { "c": 2, "d": [1, { "e": 1, "f": 2 }] } })),
            payload_hash(&json!({ "b": { "d": [1, { "f": 2, "e": 1 }], "c": 2 }, "a": 1 }))
        );
        assert_ne!(
            payload_hash(&json!({ "a": 1 })),
            payload_hash(&json!({ "a": 2 }))
        );
    }

    /// The update plan's digest (crates/pirc-update-plan, step 6) is this
    /// same hash, so a bound grant (6b) and the updater agree on it. The
    /// plan crate's own test checks the same plan and value.
    #[test]
    fn the_update_plan_digest_is_the_payload_hash() {
        let plan = json!({
            "format": 1,
            "id": "upd_0123456789abcdef0123456789abcdef",
            "action": "update",
            "consent": "owner_cli",
            "install": { "kind": "compose", "project": "pirc", "dir": "/srv/pirc" },
            "fromVersion": "0.11.0",
            "toVersion": "0.11.1",
            "release": { "tag": "v0.11.1", "publishedAt": "2026-12-01T00:00:00Z" },
            "changes": [{
                "component": "gateway",
                "from": "ghcr.io/mozufu/pirc-gateway@sha256:11",
                "to": "ghcr.io/mozufu/pirc-gateway@sha256:22"
            }],
            "createdAt": "2026-12-04T00:00:00Z"
        });
        assert_eq!(
            payload_hash(&plan),
            "7130349b39d618c9d4f653286ece83a0d1288e2d96557c39638bb80407864f05"
        );
        // A native plan (step 6a), the plan crate's second vector.
        let mut native = plan;
        native["install"] = json!({
            "kind": "native", "mode": "user", "root": "/home/pirc/.local/pirc",
            "platform": "linux-x86_64",
            "services": [
                { "role": "gateway", "name": "pirc-gateway.service" },
                { "role": "chat", "name": "pirc-chat.service" }
            ]
        });
        native["changes"] =
            json!([{ "component": "archive", "from": "v0.11.0", "to": "sha256:22" }]);
        assert_eq!(
            payload_hash(&native),
            "19a4ff940a6543e1b7d327b5ae3cb105f08916fdb0ae520103b74ee76331a4a1"
        );
    }
}
