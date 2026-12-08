//! One JSON object per line on stderr, like the TS gateway's logger (pino
//! levels: 30 info, 40 warn, 50 error). Messages never carry secrets.

use serde_json::json;

use crate::util::now_ms;

fn write(level: u8, message: &str) {
    eprintln!(
        "{}",
        json!({ "level": level, "time": now_ms(), "msg": message })
    );
}

pub fn info(message: &str) {
    write(30, message);
}

pub fn warn(message: &str) {
    write(40, message);
}

pub fn error(message: &str) {
    write(50, message);
}

/// How many (reason, subject) pairs the limiter remembers at once.
const LIMITED_KEYS_MAX: usize = 256;

/// Remembers when each (reason, subject) pair was last logged.
#[derive(Default)]
pub struct Limiter {
    last: std::collections::HashMap<(&'static str, String), std::time::Instant>,
}

impl Limiter {
    /// True when this reason has not been logged for this subject within
    /// `interval`; the call counts as the logging. Subjects can come from a
    /// request, so past [`LIMITED_KEYS_MAX`] pairs they share one entry per
    /// reason: a flood of made-up subjects cannot hide another reason.
    pub fn allow(
        &mut self,
        reason: &'static str,
        subject: &str,
        interval: std::time::Duration,
        now: std::time::Instant,
    ) -> bool {
        let mut key = (reason, subject.to_owned());
        if !self.last.contains_key(&key) && self.last.len() >= LIMITED_KEYS_MAX {
            self.last
                .retain(|_, at| now.saturating_duration_since(*at) < interval);
            if self.last.len() >= LIMITED_KEYS_MAX {
                key.1.clear();
            }
        }
        match self.last.get(&key) {
            Some(at) if now.saturating_duration_since(*at) < interval => false,
            _ => {
                self.last.insert(key, now);
                true
            }
        }
    }
}

/// A warning logged at most once per `interval` for each `reason` and
/// `subject` (a node id, say): other reasons and other subjects log on their
/// own clocks.
pub fn warn_limited(
    reason: &'static str,
    subject: &str,
    interval: std::time::Duration,
    message: &str,
) {
    static LIMITER: std::sync::Mutex<Option<Limiter>> = std::sync::Mutex::new(None);
    let allowed = LIMITER
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .get_or_insert_with(Limiter::default)
        .allow(reason, subject, interval, std::time::Instant::now());
    if allowed {
        warn(message);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    #[test]
    fn each_reason_and_subject_has_its_own_clock() {
        let minute = Duration::from_secs(60);
        let start = Instant::now();
        let mut limiter = Limiter::default();
        assert!(limiter.allow("credentials", "a", minute, start));
        assert!(!limiter.allow("credentials", "a", minute, start + Duration::from_secs(3)));
        // Another reason, or another node, is not held back by it.
        assert!(limiter.allow("protocol", "a", minute, start + Duration::from_secs(3)));
        assert!(limiter.allow("credentials", "b", minute, start + Duration::from_secs(3)));
        // After the interval the same pair logs again.
        assert!(limiter.allow("credentials", "a", minute, start + minute));
    }

    #[test]
    fn made_up_subjects_cannot_hide_another_reason() {
        let minute = Duration::from_secs(60);
        let start = Instant::now();
        let mut limiter = Limiter::default();
        for index in 0..LIMITED_KEYS_MAX * 2 {
            limiter.allow("credentials", &format!("node-{index}"), minute, start);
        }
        assert!(limiter.last.len() <= LIMITED_KEYS_MAX + 1);
        assert!(limiter.allow("protocol", "real", minute, start));
        assert!(!limiter.allow("protocol", "real", minute, start));
    }
}
