//! Helpers the update scenarios share: `tests/update_drain.rs` (a stand-in
//! coordinator, one host) and `tests/compose_update.rs` (the real updater on a
//! Docker Compose install, driven by `deploy/docker/compose-test.sh`).
//!
//! The scenario is the same in both: a reply in progress, a pot wake queued and
//! a schedule due while the Gateway drains, each done once after the update.
//! The markers tell the three apart in the fake model's requests.

use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde_json::{Value, json};

use crate::{Api, FakeLlm};

/// The text of the reply that is in progress during the update.
pub const REPLY: &str = "REPLY-MARKER: answer slowly";
/// The message to the pot, whose wake is queued while the Gateway drains.
pub const WAKE: &str = "WAKE-MARKER: are the nightly tests green?";
/// The prompt of the schedule that falls due during the update.
pub const SCHEDULED: &str = "SCHEDULE-MARKER: check the backups";
/// What the held reply says once it is let go.
pub const SLOW_ANSWER: &str = "The slow answer, in full.";

pub fn now_ms() -> i64 {
    i64::try_from(
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_millis(),
    )
    .unwrap()
}

/// (year, month, day) of days since 1970-01-01.
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

/// `YYYY-MM-DDTHH:MM:SS` in UTC, without an offset.
pub fn iso(ms: i64) -> String {
    let (y, m, d) = civil(ms.div_euclid(86_400_000));
    let s = ms.rem_euclid(86_400_000) / 1000;
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}",
        s / 3600,
        s / 60 % 60,
        s % 60
    )
}

/// The model requests whose newest message carries `marker`.
pub fn asked(llm: &FakeLlm, marker: &str) -> usize {
    llm.requests()
        .iter()
        .filter(|request| {
            request["messages"]
                .as_array()
                .and_then(|messages| messages.last())
                .is_some_and(|last| last.to_string().contains(marker))
        })
        .count()
}

/// Polls `probe` every quarter second until it answers, or panics after
/// `seconds`.
pub async fn eventually<T>(
    what: &str,
    seconds: u64,
    mut probe: impl AsyncFnMut() -> Option<T>,
) -> T {
    let until = Instant::now() + Duration::from_secs(seconds);
    loop {
        if let Some(value) = probe().await {
            return value;
        }
        assert!(Instant::now() < until, "timed out waiting for {what}");
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
}

/// Whether the Gateway's drain fence is up (`GET /api/updates/plan`).
pub async fn draining(api: &Api, headers: &[(&'static str, String)]) -> bool {
    let seen = api.send("GET", "/api/updates/plan", headers, None).await;
    seen.body["draining"] == true
}

/// A pot that only answers, on the fake model.
pub fn pot() -> Value {
    json!({
        "profile": { "name": "Tester", "avatarColor": 2, "personality": "Calm and exact." },
        "work": { "intro": "Tests things", "description": "Answers about the nightly tests.",
                  "responsibilities": [{ "title": "Nightly tests" }] },
        "permissions": { "reach": "answer", "observe": [],
            "dm": { "send": "all", "receive": "all" },
            "maxConcurrentWorks": 1, "budgetMoneyMonthMicros": null, "budgetTokensDay": 500_000 },
        "models": { "main": { "provider": "fake", "model": "fake-model" }, "thinking": "low" },
        "confirmCombination": true,
    })
}
