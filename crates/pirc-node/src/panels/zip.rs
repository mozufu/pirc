//! Writes a zip as it goes: each file compressed, with its sizes after it, and
//! the list at the end. Without the 64-bit extensions: its caller keeps it
//! below 4 GiB and 65,535 entries.

use std::io::{self, Write};

use flate2::write::DeflateEncoder;
use flate2::{Compression, Crc};

/// Names are UTF-8 (bit 11), and sizes follow the data (bit 3).
const FLAGS: u16 = 1 << 11 | 1 << 3;
const DEFLATED: u16 = 8;
const STORED: u16 = 0;
/// Made on Unix, so that the mode of a file is kept.
const MADE_BY: u16 = 3 << 8 | 20;
const NEEDS: u16 = 20;

struct Entry {
    name: String,
    method: u16,
    flags: u16,
    time: (u16, u16),
    mode: u32,
    crc: u32,
    compressed: u64,
    size: u64,
    at: u64,
}

/// Counts what goes through.
struct Counted<W> {
    to: W,
    at: u64,
}

impl<W: Write> Write for Counted<W> {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        let written = self.to.write(bytes)?;
        self.at += written as u64;
        Ok(written)
    }
    fn flush(&mut self) -> io::Result<()> {
        self.to.flush()
    }
}

enum To<W: Write> {
    Plain(Counted<W>),
    /// A file, its checksum, and where its data began.
    File(Box<DeflateEncoder<Counted<W>>>, Crc, u64),
    /// A write failed.
    Broken,
}

pub(super) struct Writer<W: Write> {
    to: To<W>,
    entries: Vec<Entry>,
}

fn broken() -> io::Error {
    io::Error::other("the zip is not open for this")
}

fn field(bytes: &mut Vec<u8>, values: &[u16]) {
    for value in values {
        bytes.extend_from_slice(&value.to_le_bytes());
    }
}

fn long(value: u64) -> io::Result<[u8; 4]> {
    u32::try_from(value)
        .map(u32::to_le_bytes)
        .map_err(|_| io::Error::other("the zip is too large"))
}

fn short(value: usize) -> io::Result<u16> {
    u16::try_from(value).map_err(|_| io::Error::other("the zip has too much in it"))
}

impl<W: Write> Writer<W> {
    pub(super) fn new(to: W) -> Self {
        Self {
            to: To::Plain(Counted { to, at: 0 }),
            entries: Vec::new(),
        }
    }

    fn plain(&mut self) -> io::Result<&mut Counted<W>> {
        match &mut self.to {
            To::Plain(to) => Ok(to),
            _ => Err(broken()),
        }
    }

    fn header(&mut self, entry: Entry) -> io::Result<()> {
        let mut bytes = b"PK\x03\x04".to_vec();
        field(
            &mut bytes,
            &[NEEDS, entry.flags, entry.method, entry.time.0, entry.time.1],
        );
        bytes.extend_from_slice(&[0; 12]);
        field(&mut bytes, &[short(entry.name.len())?, 0]);
        bytes.extend_from_slice(entry.name.as_bytes());
        self.plain()?.write_all(&bytes)?;
        self.entries.push(entry);
        Ok(())
    }

    /// An entry for a folder; its name ends in `/`.
    pub(super) fn folder(&mut self, name: &str) -> io::Result<()> {
        let at = self.plain()?.at;
        self.header(Entry {
            name: name.to_owned(),
            method: STORED,
            flags: 1 << 11,
            time: dos_time(0),
            mode: 0o040_755,
            crc: 0,
            compressed: 0,
            size: 0,
            at,
        })
    }

    /// Starts a file; `mode` and `modified` (seconds) as the system gives them.
    pub(super) fn begin(&mut self, name: &str, mode: u32, modified: i64) -> io::Result<()> {
        let at = self.plain()?.at;
        self.header(Entry {
            name: name.to_owned(),
            method: DEFLATED,
            flags: FLAGS,
            time: dos_time(modified),
            // No set-user-ID and such.
            mode: mode & 0o170_777,
            crc: 0,
            compressed: 0,
            size: 0,
            at,
        })?;
        let To::Plain(to) = std::mem::replace(&mut self.to, To::Broken) else {
            return Err(broken());
        };
        let start = to.at;
        let encoder = DeflateEncoder::new(to, Compression::fast());
        self.to = To::File(Box::new(encoder), Crc::new(), start);
        Ok(())
    }

    pub(super) fn write(&mut self, bytes: &[u8]) -> io::Result<()> {
        let To::File(encoder, crc, _) = &mut self.to else {
            return Err(broken());
        };
        crc.update(bytes);
        encoder.write_all(bytes)
    }

    pub(super) fn end(&mut self) -> io::Result<()> {
        let To::File(encoder, crc, start) = std::mem::replace(&mut self.to, To::Broken) else {
            return Err(broken());
        };
        let size = encoder.total_in();
        let mut to = encoder.finish()?;
        let entry = self.entries.last_mut().ok_or_else(broken)?;
        entry.crc = crc.sum();
        entry.size = size;
        entry.compressed = to.at - start;
        let mut bytes = b"PK\x07\x08".to_vec();
        bytes.extend_from_slice(&entry.crc.to_le_bytes());
        bytes.extend_from_slice(&long(entry.compressed)?);
        bytes.extend_from_slice(&long(entry.size)?);
        to.write_all(&bytes)?;
        self.to = To::Plain(to);
        Ok(())
    }

    /// Writes the list; the length of the whole zip.
    pub(super) fn finish(mut self) -> io::Result<u64> {
        let entries = std::mem::take(&mut self.entries);
        let to = self.plain()?;
        let start = to.at;
        for entry in &entries {
            let mut bytes = b"PK\x01\x02".to_vec();
            field(
                &mut bytes,
                &[
                    MADE_BY,
                    NEEDS,
                    entry.flags,
                    entry.method,
                    entry.time.0,
                    entry.time.1,
                ],
            );
            bytes.extend_from_slice(&entry.crc.to_le_bytes());
            bytes.extend_from_slice(&long(entry.compressed)?);
            bytes.extend_from_slice(&long(entry.size)?);
            field(&mut bytes, &[short(entry.name.len())?, 0, 0, 0, 0]);
            bytes.extend_from_slice(&(entry.mode << 16).to_le_bytes());
            bytes.extend_from_slice(&long(entry.at)?);
            bytes.extend_from_slice(entry.name.as_bytes());
            to.write_all(&bytes)?;
        }
        let length = to.at - start;
        let count = short(entries.len())?;
        let mut bytes = b"PK\x05\x06".to_vec();
        field(&mut bytes, &[0, 0, count, count]);
        bytes.extend_from_slice(&long(length)?);
        bytes.extend_from_slice(&long(start)?);
        field(&mut bytes, &[0]);
        to.write_all(&bytes)?;
        to.flush()?;
        Ok(to.at)
    }
}

/// The time and date of `seconds` since 1970 in UTC, as a zip has them: from
/// 1980 on, in steps of two seconds.
fn dos_time(seconds: i64) -> (u16, u16) {
    const FIRST: i64 = 315_532_800;
    const LAST: i64 = 4_354_819_198;
    let seconds = seconds.clamp(FIRST, LAST);
    let (days, rest) = (seconds / 86_400, seconds % 86_400);
    // Days to a date (H. Hinnant, "chrono-compatible low-level date algorithms").
    let shifted = days + 719_468;
    let era = shifted / 146_097;
    let day_of_era = shifted % 146_097;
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
    let time = (rest / 3600) << 11 | (rest % 3600 / 60) << 5 | (rest % 60 / 2);
    let date = (year - 1980) << 9 | month << 5 | day;
    (time as u16, date as u16)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn times_are_those_of_the_format() {
        // 2026-12-31 23:59:58 UTC.
        assert_eq!(
            dos_time(1_798_761_598),
            (23 << 11 | 59 << 5 | 29, 46 << 9 | 12 << 5 | 31)
        );
        // 2024-02-29 00:00:00 UTC.
        assert_eq!(dos_time(1_709_164_800), (0, 44 << 9 | 2 << 5 | 29));
        assert_eq!(dos_time(0), (0, 1 << 5 | 1));
    }
}
