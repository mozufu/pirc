//! Pictures the user uploads for avatars (pots, groups, the user), kept by the
//! Gateway so every device shows them (plans/roadmap.md M7 step 0; pot
//! appearance, P76).
//!
//! `POST /api/images` takes the raw bytes of a PNG, JPEG or WebP picture and
//! returns its `imageId`; `GET /api/images/{id}` serves it to its owner. The
//! optional query parameter `role` says what the upload is for, and so what is
//! checked:
//!
//! - no `role` (or `avatar`): a group's or the user's picture, at most 1 MiB
//!   (the app crops and scales it to 512 x 512 first);
//! - `role=original`: a pot's original picture, at most 8 MiB and at most 4096
//!   px on either side;
//! - `role=thumbnail`: a pot's thumbnail, a PNG of exactly 512 x 512 px of at
//!   most 2 MiB, which the app rendered from the original with the stored
//!   composition.
//!
//! The Gateway never decodes a picture: it checks the signature, the byte size
//! and the dimensions its header states. A picture nobody refers to any more is
//! deleted by whoever replaced or removed it; one that was uploaded and never
//! used (a cancelled edit) is deleted by [`sweep`] after a day.

use axum::Router;
use axum::extract::{Extension, Path, State};
use axum::http::{StatusCode, Uri, header};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::json;

use crate::app::{AppState, ReqBody, query_map};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::http::Body;
use crate::util::{new_id, now_ms};

/// A group's or the user's picture.
pub const MAX_BYTES: usize = 1024 * 1024;
/// A pot's original picture.
pub const MAX_ORIGINAL_BYTES: usize = 8 * 1024 * 1024;
/// Either side of a pot's original picture, in pixels.
pub const MAX_ORIGINAL_SIDE: u32 = 4096;
/// A pot's thumbnail: a PNG of this many pixels on each side.
pub const THUMBNAIL_SIDE: u32 = 512;
pub const MAX_THUMBNAIL_BYTES: usize = 2 * 1024 * 1024;
/// How long an upload that nothing refers to is kept.
pub const UNUSED_GRACE_MS: i64 = 24 * 60 * 60 * 1000;

/// What an upload is for (`role` of the `images` table).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    Avatar,
    Original,
    Thumbnail,
}

impl Role {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Avatar => "avatar",
            Self::Original => "original",
            Self::Thumbnail => "thumbnail",
        }
    }

    fn parse(text: &str) -> Option<Self> {
        match text {
            "avatar" => Some(Self::Avatar),
            "original" => Some(Self::Original),
            "thumbnail" => Some(Self::Thumbnail),
            _ => None,
        }
    }

    fn max_bytes(self) -> usize {
        match self {
            Self::Avatar => MAX_BYTES,
            Self::Original => MAX_ORIGINAL_BYTES,
            Self::Thumbnail => MAX_THUMBNAIL_BYTES,
        }
    }
}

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

fn too_large(role: Role) -> ApiError {
    ApiError::new(
        413,
        "payload_too_large",
        match role {
            Role::Avatar => "A picture is at most 1 MiB",
            Role::Original => "An original picture is at most 8 MiB",
            Role::Thumbnail => "A thumbnail is at most 2 MiB",
        },
    )
}

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

/// Check an upload for `role`: its size, its signature and, for a pot's
/// pictures, the dimensions its header states. Returns its media type.
pub fn check(bytes: &[u8], role: Role) -> ApiResult<&'static str> {
    if bytes.is_empty() || bytes.len() > role.max_bytes() {
        return Err(too_large(role));
    }
    let mime = sniff(bytes).ok_or_else(|| invalid("A picture is a PNG, JPEG or WebP image"))?;
    match role {
        Role::Avatar => {}
        Role::Original => {
            let (width, height) = dimensions(bytes)
                .ok_or_else(|| invalid("The picture's size could not be read from its header"))?;
            if width > MAX_ORIGINAL_SIDE || height > MAX_ORIGINAL_SIDE {
                return Err(invalid("A picture is at most 4096 px on either side"));
            }
        }
        Role::Thumbnail => {
            if mime != "image/png" {
                return Err(invalid("A thumbnail is a PNG image"));
            }
            if dimensions(bytes) != Some((THUMBNAIL_SIDE, THUMBNAIL_SIDE)) {
                return Err(invalid("A thumbnail is 512 x 512 px"));
            }
        }
    }
    Ok(mime)
}

#[cfg(test)]
pub fn store(conn: &Connection, owner: &str, bytes: &[u8]) -> ApiResult<String> {
    store_role(conn, owner, bytes, Role::Avatar)
}

pub fn store_role(conn: &Connection, owner: &str, bytes: &[u8], role: Role) -> ApiResult<String> {
    let mime = check(bytes, role)?;
    let id = new_id("img");
    conn.execute(
        "INSERT INTO images(id,owner_user,mime_type,bytes,created_at,role) VALUES(?1,?2,?3,?4,?5,?6)",
        params![id, owner, mime, bytes, now_ms(), role.as_str()],
    )?;
    Ok(id)
}

/// An `avatarImage` a request names (a group's or the user's) must be one of
/// the owner's pictures uploaded without a role.
pub fn require_owned(conn: &Connection, owner: &str, id: &str) -> ApiResult<()> {
    require_role(conn, owner, id, Role::Avatar.as_str())
}

/// A pot's `appearance.image` names the owner's pictures, each uploaded for
/// its part (`role=original`, `role=thumbnail`).
pub fn require_role(conn: &Connection, owner: &str, id: &str, role: &str) -> ApiResult<()> {
    let found: Option<String> = conn
        .query_row(
            "SELECT role FROM images WHERE id=?1 AND owner_user=?2",
            params![id, owner],
            |r| r.get(0),
        )
        .optional()?;
    match found {
        None => Err(invalid("Upload the picture first")),
        Some(actual) if actual == role => Ok(()),
        Some(_) => Err(invalid(&format!(
            "That picture was not uploaded as the {role}"
        ))),
    }
}

/// The condition that nothing refers to the picture `images.id` any more: no
/// pot (original or thumbnail), group or user profile.
const UNREFERENCED: &str = "NOT EXISTS(SELECT 1 FROM pots WHERE avatar_image_original=images.id OR avatar_image_thumbnail=images.id)
  AND NOT EXISTS(SELECT 1 FROM threads WHERE avatar_image=images.id)
  AND NOT EXISTS(SELECT 1 FROM user_profiles WHERE avatar_image=images.id)";

/// Delete a picture once nothing refers to it any more (a pot, a group or the
/// user); call it after the reference changed, in the same transaction. A
/// picture something still refers to stays.
pub fn release(conn: &Connection, id: Option<&str>) -> ApiResult<()> {
    let Some(id) = id else {
        return Ok(());
    };
    conn.execute(
        &format!("DELETE FROM images WHERE id=?1 AND {UNREFERENCED}"),
        [id],
    )?;
    Ok(())
}

/// Delete the pictures nothing refers to that were uploaded more than
/// [`UNUSED_GRACE_MS`] before `now`: an edit that was cancelled, or whose save
/// failed, leaves its uploads behind.
pub fn sweep(conn: &Connection, now: i64) -> rusqlite::Result<usize> {
    conn.execute(
        &format!("DELETE FROM images WHERE created_at < ?1 - {UNUSED_GRACE_MS} AND {UNREFERENCED}"),
        [now],
    )
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/api/images", post(upload))
        .route("/api/images/{id}", get(download))
}

async fn upload(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    uri: Uri,
    ReqBody(body): ReqBody,
) -> ApiResult<(StatusCode, axum::Json<serde_json::Value>)> {
    let role = match query_map(&uri).get("role").and_then(|v| v.first()) {
        None => Role::Avatar,
        Some(text) => {
            Role::parse(text).ok_or_else(|| invalid("role is avatar, original or thumbnail"))?
        }
    };
    let Body::Raw { bytes, .. } = body else {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "Send the picture's bytes",
        ));
    };
    let id = store_role(&app.db.lock(), &identity.user, &bytes, role)?;
    Ok((StatusCode::CREATED, axum::Json(json!({ "imageId": id }))))
}

async fn download(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(id): Path<String>,
) -> ApiResult<Response> {
    let found: Option<(String, Vec<u8>)> = app
        .db
        .lock()
        .query_row(
            "SELECT mime_type, bytes FROM images WHERE id=?1 AND owner_user=?2",
            params![id, identity.user],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    let (mime, bytes) = found.ok_or_else(|| ApiError::not_found("Picture not found"))?;
    // An id never changes its bytes: a new picture gets a new id.
    Ok((
        [
            (header::CONTENT_TYPE, mime),
            (
                header::CACHE_CONTROL,
                "private, max-age=31536000, immutable".to_owned(),
            ),
        ],
        bytes,
    )
        .into_response())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::{app_with_models, call};

    const PNG: &[u8] = &[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3];

    #[test]
    fn the_type_comes_from_the_bytes() {
        assert_eq!(sniff(PNG), Some("image/png"));
        assert_eq!(sniff(&[0xff, 0xd8, 0xff, 9]), Some("image/jpeg"));
        assert_eq!(sniff(b"RIFF\0\0\0\0WEBPVP8 "), Some("image/webp"));
        assert_eq!(sniff(b"GIF89a"), None);
    }

    fn png(width: u32, height: u32) -> Vec<u8> {
        let mut bytes = vec![0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13];
        bytes.extend_from_slice(b"IHDR");
        bytes.extend_from_slice(&width.to_be_bytes());
        bytes.extend_from_slice(&height.to_be_bytes());
        bytes
    }

    /// A JPEG with an APP0 segment, a comment, then a frame of `marker`.
    fn jpeg(marker: u8, width: u16, height: u16) -> Vec<u8> {
        let mut bytes = vec![0xff, 0xd8, 0xff, 0xe0, 0, 6, b'J', b'F', b'I', b'F'];
        bytes.extend_from_slice(&[0xff, 0xfe, 0, 4, b'h', b'i']);
        bytes.extend_from_slice(&[0xff, 0xff, 0xff, marker, 0, 11, 8]);
        bytes.extend_from_slice(&height.to_be_bytes());
        bytes.extend_from_slice(&width.to_be_bytes());
        bytes.extend_from_slice(&[1, 1, 0x11, 0]);
        bytes
    }

    fn webp(chunk: &[u8; 4], body: &[u8]) -> Vec<u8> {
        let mut bytes = b"RIFF\0\0\0\0WEBP".to_vec();
        bytes.extend_from_slice(chunk);
        bytes.extend_from_slice(&[0; 4]);
        bytes.extend_from_slice(body);
        bytes
    }

    #[test]
    fn the_size_is_read_from_the_header_by_hand() {
        assert_eq!(dimensions(&png(512, 300)), Some((512, 300)));
        assert_eq!(dimensions(&png(70_000, 1)), Some((70_000, 1)));
        // A baseline, an extended and a progressive frame; fill bytes and
        // segments before it.
        for marker in [0xc0, 0xc1, 0xc2] {
            assert_eq!(dimensions(&jpeg(marker, 4000, 3000)), Some((4000, 3000)));
        }
        // Lossy: tag, start code, 14-bit sides (the top bits are a scale).
        let lossy = webp(
            b"VP8 ",
            &[0, 0, 0, 0x9d, 0x01, 0x2a, 0x40, 0x41, 0xb4, 0xc0],
        );
        assert_eq!(dimensions(&lossy), Some((0x140, 0xb4)));
        // Lossless: signature, then width - 1 and height - 1 in 14 bits each.
        let bits: u32 = (1023) | (767 << 14);
        let mut body = vec![0x2f];
        body.extend_from_slice(&bits.to_le_bytes());
        assert_eq!(dimensions(&webp(b"VP8L", &body)), Some((1024, 768)));
        // Extended: flags, then the canvas minus one in 24 bits each.
        let mut body = vec![0, 0, 0, 0];
        body.extend_from_slice(&[0xff, 0x0f, 0]);
        body.extend_from_slice(&[0xff, 0x07, 0]);
        assert_eq!(dimensions(&webp(b"VP8X", &body)), Some((4096, 2048)));
    }

    #[test]
    fn a_header_that_does_not_say_is_refused() {
        let full = png(512, 512);
        assert_eq!(dimensions(&full[..23]), None, "cut inside the height");
        let mut no_header = full.clone();
        no_header[12..16].copy_from_slice(b"IDAT");
        assert_eq!(dimensions(&no_header), None);
        assert_eq!(dimensions(&png(0, 5)), None);
        assert_eq!(dimensions(&png(5, 0)), None);
        // JPEG: no frame before the scan or the end, a cut segment, a
        // marker that is not one, a non-frame marker in the frame range.
        assert_eq!(dimensions(&[0xff, 0xd8, 0xff, 0xda, 0, 2]), None);
        assert_eq!(dimensions(&[0xff, 0xd8, 0xff, 0xd9]), None);
        assert_eq!(dimensions(&[0xff, 0xd8, 0xff, 0xe0, 0xff, 0xf0, 0]), None);
        assert_eq!(dimensions(&[0xff, 0xd8, 0xff, 0x00, 0, 4]), None);
        assert_eq!(dimensions(&jpeg(0xc4, 10, 10)), None, "a Huffman table");
        let full = jpeg(0xc0, 100, 100);
        assert_eq!(dimensions(&full[..full.len() - 8]), None);
        assert_eq!(dimensions(&jpeg(0xc0, 0, 100)), None);
        // WebP: another chunk, a lossy frame without its start code, cut.
        assert_eq!(dimensions(&webp(b"ANIM", &[0; 20])), None);
        assert_eq!(dimensions(&webp(b"VP8 ", &[0; 12])), None);
        assert_eq!(dimensions(&webp(b"VP8L", &[0x2e, 0, 0, 0, 0])), None);
        assert_eq!(dimensions(&webp(b"VP8X", &[0; 5])), None);
        assert_eq!(dimensions(b"RIFF\0\0\0\0WEBP"), None);
        assert_eq!(dimensions(b"GIF89a"), None);
        assert_eq!(dimensions(&[]), None);
    }

    #[test]
    fn each_role_checks_its_size_type_and_dimensions() {
        let sized = |mut bytes: Vec<u8>, len: usize| {
            bytes.resize(len, 0);
            bytes
        };
        const MIB: usize = 1024 * 1024;
        // An original: at most 8 MiB and 4096 px a side, PNG, JPEG or WebP.
        let ok = |bytes: &[u8]| check(bytes, Role::Original);
        assert!(ok(&sized(png(4096, 4096), 8 * MIB)).is_ok());
        assert_eq!(
            ok(&sized(png(10, 10), 8 * MIB + 1)).unwrap_err().status,
            413
        );
        assert_eq!(ok(&png(4097, 10)).unwrap_err().status, 400);
        assert_eq!(ok(&png(10, 4097)).unwrap_err().status, 400);
        assert_eq!(ok(&jpeg(0xc0, 4097, 10)).unwrap_err().status, 400);
        assert_eq!(ok(&jpeg(0xc0, 4096, 4096)), Ok("image/jpeg"));
        assert_eq!(ok(&[]).unwrap_err().status, 413);
        assert_eq!(ok(b"GIF89a").unwrap_err().status, 400);
        // A header cut off before its size is not a picture the Gateway can
        // vouch for.
        assert_eq!(ok(&png(1, 1)[..20]).unwrap_err().status, 400);
        // A thumbnail: a PNG of exactly 512 x 512, at most 2 MiB.
        let thumb = |bytes: &[u8]| check(bytes, Role::Thumbnail);
        assert!(thumb(&sized(png(512, 512), 2 * MIB)).is_ok());
        assert_eq!(
            thumb(&sized(png(512, 512), 2 * MIB + 1))
                .unwrap_err()
                .status,
            413
        );
        for (w, h) in [(511, 512), (512, 511), (1024, 1024), (0, 0)] {
            assert_eq!(thumb(&png(w, h)).unwrap_err().status, 400, "{w}x{h}");
        }
        assert_eq!(thumb(&jpeg(0xc0, 512, 512)).unwrap_err().status, 400);
        // An avatar (a group's or the user's) is as it was: 1 MiB, no size
        // check.
        assert!(check(&sized(png(9000, 9000), MIB), Role::Avatar).is_ok());
        assert_eq!(
            check(&sized(png(1, 1), MIB + 1), Role::Avatar)
                .unwrap_err()
                .status,
            413
        );
        assert!(check(PNG, Role::Avatar).is_ok());
    }

    #[tokio::test]
    async fn pictures_are_the_owners_and_never_change_under_an_id() {
        let (app, _dir) = app_with_models(json!({}));
        let (status, uploaded) = call(
            &app,
            "POST",
            "/api/images",
            Some("alice"),
            None,
            Some(json!({ "bytes": true })),
        )
        .await;
        // JSON bodies are not pictures.
        assert_eq!(status, 400, "{uploaded}");
        let id = {
            let conn = app.db.lock();
            store(&conn, "alice", PNG).unwrap()
        };
        assert_eq!(
            store(&app.db.lock(), "alice", b"GIF89a")
                .unwrap_err()
                .status,
            400
        );
        assert_eq!(
            store(&app.db.lock(), "alice", &vec![0u8; MAX_BYTES + 1])
                .unwrap_err()
                .status,
            413
        );
        // Another owner cannot use or read it.
        assert_eq!(
            require_owned(&app.db.lock(), "bob", &id)
                .unwrap_err()
                .status,
            400
        );
        let (status, body) = call(
            &app,
            "GET",
            &format!("/api/images/{id}"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(status, 200);
        assert_eq!(body["error"], json!(null), "served as bytes, not JSON");
        assert_eq!(
            call(
                &app,
                "GET",
                &format!("/api/images/{id}"),
                Some("bob"),
                None,
                None
            )
            .await
            .0,
            404
        );
        // A picture only its owner still refers to stays; a released one goes.
        app.db
            .lock()
            .execute(
                "INSERT INTO user_profiles(owner_user,display_name,avatar_image,updated_at) VALUES('alice','A',?1,0)",
                [&id],
            )
            .unwrap();
        release(&app.db.lock(), Some(&id)).unwrap();
        assert!(require_owned(&app.db.lock(), "alice", &id).is_ok());
        app.db
            .lock()
            .execute("DELETE FROM user_profiles", [])
            .unwrap();
        release(&app.db.lock(), Some(&id)).unwrap();
        assert!(require_owned(&app.db.lock(), "alice", &id).is_err());
    }
}
