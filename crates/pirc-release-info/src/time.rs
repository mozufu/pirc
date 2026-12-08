//! Timestamps as whole seconds since the Unix epoch, read from RFC 3339.

use std::fmt;

/// An instant with one-second resolution. Decision functions take it as input
/// and never read a clock.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Timestamp(i64);

const HOUR: i64 = 3600;

impl Timestamp {
    pub fn from_unix(seconds: i64) -> Self {
        Self(seconds)
    }

    pub fn unix(self) -> i64 {
        self.0
    }

    /// `YYYY-MM-DDTHH:MM:SS` followed by `Z` or `+HH:MM` / `-HH:MM`. Fractional
    /// seconds, leap seconds and lower-case letters are refused: GitHub reports
    /// whole seconds and the index must compare equal to it.
    pub fn parse(text: &str) -> Result<Self, String> {
        let bad = || format!("`{text}` is not a timestamp like 2026-12-20T07:40:00Z");
        let bytes = text.as_bytes();
        if bytes.len() < 20 || !text.is_ascii() {
            return Err(bad());
        }
        let digits = |from: usize, to: usize| -> Option<i64> {
            let part = &text[from..to];
            if part.bytes().all(|b| b.is_ascii_digit()) {
                part.parse().ok()
            } else {
                None
            }
        };
        let separators = [(4, b'-'), (7, b'-'), (10, b'T'), (13, b':'), (16, b':')];
        if separators.iter().any(|&(at, byte)| bytes[at] != byte) {
            return Err(bad());
        }
        let (Some(year), Some(month), Some(day), Some(hour), Some(minute), Some(second)) = (
            digits(0, 4),
            digits(5, 7),
            digits(8, 10),
            digits(11, 13),
            digits(14, 16),
            digits(17, 19),
        ) else {
            return Err(bad());
        };
        let offset = match &text[19..] {
            "Z" => 0,
            rest if rest.len() == 6 && (rest.starts_with('+') || rest.starts_with('-')) => {
                if rest.as_bytes()[3] != b':' {
                    return Err(bad());
                }
                let (Some(h), Some(m)) = (digits(20, 22), digits(23, 25)) else {
                    return Err(bad());
                };
                if h > 23 || m > 59 {
                    return Err(bad());
                }
                let seconds = h * HOUR + m * 60;
                if rest.starts_with('-') {
                    -seconds
                } else {
                    seconds
                }
            }
            _ => return Err(bad()),
        };
        if !(1..=12).contains(&month)
            || day < 1
            || day > days_in_month(year, month)
            || hour > 23
            || minute > 59
            || second > 59
        {
            return Err(bad());
        }
        let days = days_from_civil(year, month, day);
        Ok(Self(
            days * 86_400 + hour * HOUR + minute * 60 + second - offset,
        ))
    }

    /// `YYYY-MM-DDTHH:MM:SSZ`.
    pub fn to_rfc3339(self) -> String {
        let days = self.0.div_euclid(86_400);
        let rest = self.0.rem_euclid(86_400);
        let (year, month, day) = civil_from_days(days);
        format!(
            "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
            rest / HOUR,
            rest % HOUR / 60,
            rest % 60
        )
    }

    pub fn plus_hours(self, hours: i64) -> Self {
        Self(self.0 + hours * HOUR)
    }

    /// Whole seconds from `earlier` to `self` (negative when `earlier` is later).
    pub fn seconds_since(self, earlier: Timestamp) -> i64 {
        self.0 - earlier.0
    }
}

impl fmt::Display for Timestamp {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.to_rfc3339())
    }
}

fn is_leap(year: i64) -> bool {
    year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
}

fn days_in_month(year: i64, month: i64) -> i64 {
    match month {
        2 if is_leap(year) => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

/// Days since 1970-01-01 of a proleptic Gregorian date.
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let year_of_era = year - era * 400;
    let month_index = (month + 9) % 12;
    let day_of_year = (153 * month_index + 2) / 5 + day - 1;
    let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
    era * 146_097 + day_of_era - 719_468
}

fn civil_from_days(days: i64) -> (i64, i64, i64) {
    let days = days + 719_468;
    let era = days.div_euclid(146_097);
    let day_of_era = days - era * 146_097;
    let year_of_era =
        (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_index = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * month_index + 2) / 5 + 1;
    let month = if month_index < 10 {
        month_index + 3
    } else {
        month_index - 9
    };
    let year = year_of_era + era * 400 + i64::from(month <= 2);
    (year, month, day)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_utc_and_offsets_as_the_same_instant() {
        let utc = Timestamp::parse("2026-12-20T07:40:00Z").unwrap();
        assert_eq!(Timestamp::parse("2026-12-20T15:40:00+08:00").unwrap(), utc);
        assert_eq!(Timestamp::parse("2026-12-19T22:10:00-09:30").unwrap(), utc);
        assert_eq!(utc.to_rfc3339(), "2026-12-20T07:40:00Z");
        assert_eq!(
            Timestamp::parse("1970-01-02T00:00:00Z").unwrap().unix(),
            86_400
        );
    }

    #[test]
    fn refuses_what_github_never_reports() {
        for text in [
            "2026-12-20T07:40:00.5Z",
            "2026-12-20 07:40:00Z",
            "2026-12-20T07:40:00z",
            "2026-12-20T07:40:60Z",
            "2026-02-30T07:40:00Z",
            "2026-13-01T07:40:00Z",
            "2026-12-20T24:00:00Z",
            "2026-12-20T07:40:00",
            "2026-12-20T07:40:00+0800",
            "",
        ] {
            assert!(Timestamp::parse(text).is_err(), "{text}");
        }
        assert!(Timestamp::parse("2028-02-29T00:00:00Z").is_ok());
        assert!(Timestamp::parse("2027-02-29T00:00:00Z").is_err());
    }

    #[test]
    fn formats_what_it_parses() {
        for text in [
            "1970-01-01T00:00:00Z",
            "2000-02-29T23:59:59Z",
            "2099-12-31T00:00:01Z",
        ] {
            assert_eq!(Timestamp::parse(text).unwrap().to_rfc3339(), text);
        }
    }
}
