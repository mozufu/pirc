//! What a picture's first bytes say about it, read by hand: no image library
//! is linked.

/// The picture's type by its signature, never by what the client claims.
pub fn sniff(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(&[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]) {
        Some("image/png")
    } else if bytes.starts_with(&[0xff, 0xd8, 0xff]) {
        Some("image/jpeg")
    } else if bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        Some("image/webp")
    } else {
        None
    }
}

fn be16(bytes: &[u8], at: usize) -> Option<u32> {
    Some(u32::from(u16::from_be_bytes([
        *bytes.get(at)?,
        *bytes.get(at + 1)?,
    ])))
}

/// `count` bytes at `at` as a little-endian number.
fn le(bytes: &[u8], at: usize, count: usize) -> Option<u32> {
    let part = bytes.get(at..at + count)?;
    Some(
        part.iter()
            .rev()
            .fold(0u32, |value, byte| (value << 8) | u32::from(*byte)),
    )
}

/// The width and height a picture's header states, read by hand (no image
/// library is linked): PNG's `IHDR`, a JPEG's first start-of-frame marker,
/// and WebP's `VP8 `, `VP8L` or `VP8X` header. `None` when the header is
/// missing, cut off or states a zero side.
pub fn dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    let (width, height) = match sniff(bytes)? {
        "image/png" => {
            // The signature, then the IHDR chunk: length 13, "IHDR", width,
            // height (big endian).
            if bytes.get(12..16)? != b"IHDR" {
                return None;
            }
            let side = |at: usize| -> Option<u32> {
                Some(u32::from_be_bytes(bytes.get(at..at + 4)?.try_into().ok()?))
            };
            (side(16)?, side(20)?)
        }
        "image/jpeg" => {
            let mut at = 2;
            loop {
                // A marker is 0xFF and its code; 0xFF may repeat as padding.
                while *bytes.get(at)? == 0xff && *bytes.get(at + 1)? == 0xff {
                    at += 1;
                }
                if *bytes.get(at)? != 0xff {
                    return None;
                }
                let marker = *bytes.get(at + 1)?;
                at += 2;
                match marker {
                    // Start of frame: length, precision, height, width.
                    0xc0..=0xcf if !matches!(marker, 0xc4 | 0xc8 | 0xcc) => {
                        break (be16(bytes, at + 5)?, be16(bytes, at + 3)?);
                    }
                    // Markers without a length.
                    0x01 | 0xd0..=0xd8 => {}
                    // The end, or the scan, before any frame header.
                    0xd9 | 0xda => return None,
                    _ => at += usize::try_from(be16(bytes, at)?).ok()?,
                }
            }
        }
        "image/webp" => match bytes.get(12..16)? {
            // Lossy: frame tag (3 bytes), start code, then 14-bit sides.
            b"VP8 " => {
                if bytes.get(23..26)? != [0x9d, 0x01, 0x2a] {
                    return None;
                }
                (le(bytes, 26, 2)? & 0x3fff, le(bytes, 28, 2)? & 0x3fff)
            }
            // Lossless: the signature byte, then 14-bit sides minus one.
            b"VP8L" => {
                if *bytes.get(20)? != 0x2f {
                    return None;
                }
                let bits = le(bytes, 21, 4)?;
                ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1)
            }
            // Extended: the canvas, 24-bit sides minus one.
            b"VP8X" => (le(bytes, 24, 3)? + 1, le(bytes, 27, 3)? + 1),
            _ => return None,
        },
        _ => return None,
    };
    (width > 0 && height > 0).then_some((width, height))
}

/// The largest picture a chat shows; a larger one is a file to save.
pub const SHOWN_MAX_BYTES: usize = 10 * 1024 * 1024;

/// The size a picture has on the screen, for the types every client can show:
/// those of [`dimensions`], with a photo turned as its camera says, and GIF.
/// `None` for any other file.
pub fn shown_size(bytes: &[u8]) -> Option<(u32, u32)> {
    if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        let (width, height) = (le(bytes, 6, 2)?, le(bytes, 8, 2)?);
        return (width > 0 && height > 0).then_some((width, height));
    }
    let (width, height) = dimensions(bytes)?;
    Some(if on_its_side(bytes).unwrap_or(false) {
        (height, width)
    } else {
        (width, height)
    })
}

/// Whether the Exif orientation of a JPEG turns it by a quarter.
fn on_its_side(bytes: &[u8]) -> Option<bool> {
    if sniff(bytes)? != "image/jpeg" {
        return None;
    }
    let mut at = 2;
    // Its segments, up to the one that holds Exif.
    let exif = loop {
        while *bytes.get(at)? == 0xff && *bytes.get(at + 1)? == 0xff {
            at += 1;
        }
        if *bytes.get(at)? != 0xff {
            return None;
        }
        let marker = *bytes.get(at + 1)?;
        let length = usize::try_from(be16(bytes, at + 2)?).ok()?;
        match marker {
            0xe1 if bytes.get(at + 4..at + 10)? == b"Exif\0\0" => {
                break bytes.get(at + 10..at + 2 + length)?;
            }
            // The picture itself begins.
            0xc0..=0xc3 | 0xd9 | 0xda => return None,
            _ => at += 2 + length,
        }
    };
    let little = match exif.get(..2)? {
        b"II" => true,
        b"MM" => false,
        _ => return None,
    };
    let number = |at: usize, count: usize| -> Option<usize> {
        let part = exif.get(at..at + count)?;
        let fold = |value: usize, byte: &u8| (value << 8) | usize::from(*byte);
        Some(if little {
            part.iter().rev().fold(0, fold)
        } else {
            part.iter().fold(0, fold)
        })
    };
    let directory = number(4, 4)?;
    for entry in 0..number(directory, 2)? {
        let at = directory + 2 + entry * 12;
        if number(at, 2)? == 0x0112 {
            return Some((5..=8).contains(&number(at + 8, 2)?));
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn jpeg(exif: Option<(&[u8], u8)>) -> Vec<u8> {
        let mut bytes = vec![0xff, 0xd8];
        if let Some((order, orientation)) = exif {
            let little = order == b"II";
            let put = |value: u32, count: usize| -> Vec<u8> {
                if little {
                    value.to_le_bytes()[..count].to_vec()
                } else {
                    value.to_be_bytes()[4 - count..].to_vec()
                }
            };
            let mut tiff = order.to_vec();
            tiff.extend(put(42, 2));
            tiff.extend(put(8, 4));
            tiff.extend(put(1, 2));
            tiff.extend(put(0x0112, 2));
            tiff.extend(put(3, 2));
            tiff.extend(put(1, 4));
            tiff.extend(put(u32::from(orientation), 2));
            tiff.extend([0, 0]);
            bytes.extend([0xff, 0xe1]);
            bytes.extend(u16::try_from(tiff.len() + 8).unwrap().to_be_bytes());
            bytes.extend(b"Exif\0\0");
            bytes.extend(tiff);
        }
        // 40 wide, 30 high.
        bytes.extend([0xff, 0xc0, 0, 11, 8, 0, 30, 0, 40, 1, 1, 0x11, 0]);
        bytes
    }

    #[test]
    fn a_photo_has_the_size_it_is_shown_at() {
        assert_eq!(shown_size(&jpeg(None)), Some((40, 30)));
        for order in [b"II", b"MM"] {
            for upright in 1..=4 {
                assert_eq!(shown_size(&jpeg(Some((order, upright)))), Some((40, 30)));
            }
            for turned in 5..=8 {
                assert_eq!(shown_size(&jpeg(Some((order, turned)))), Some((30, 40)));
            }
        }
        // Cut short: the frame is not reached.
        assert_eq!(shown_size(&jpeg(Some((b"II", 6)))[..30]), None);
    }

    #[test]
    fn only_what_every_client_shows_has_a_size() {
        assert_eq!(shown_size(b"GIF89a\x02\0\x03\0rest"), Some((2, 3)));
        assert_eq!(shown_size(b"GIF89a\0\0\x03\0rest"), None);
        assert_eq!(shown_size(b"GIF89a"), None);
        assert_eq!(shown_size(b"%PDF-1.7"), None);
        assert_eq!(shown_size(b"<svg/>"), None);
        assert_eq!(shown_size(&[]), None);
    }
}
