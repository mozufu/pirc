//! A pot's appearance (P76, plans/app-ui-f.md 4.3): a soft creature (8
//! swatches, one of 20 shapes or a random one fixed by a seed), a solid colour
//! (5 swatches) or a picture. It is stored in typed columns of `pots`
//! (`appearance.sql`); the CHECK constraints there and [`Appearance::validate`]
//! state the same rules.
//!
//! On the wire, reads and writes carry `profile.appearance`:
//! `{ kind, swatch?, customColor?, shape?, seed?, image? }` with
//! `image: { original, thumbnail, centerX, centerY, scale, brightness }`.
//! `customColor` (P100) is any colour, `#RRGGBB`, of a creature or a solid
//! colour; `swatch` is then the nearest given one, which an older app shows.
//! Reads also carry `profile.avatarColor`, derived by [`Appearance::legacy_color`]
//! so an older app keeps parsing.

use std::collections::HashMap;

use rusqlite::{Connection, Row, params};
use serde::{Deserialize, Serialize};

use crate::error::{ApiError, ApiResult};

/// The shape IDs: the `shapes` keys of `docs/design/data/pot-avatar.json`, in
/// that file's order. A new pot walks them in this order.
pub const SHAPES: [&str; 20] = [
    "blob", "circle", "round", "pill", "cloud", "flower", "scallop", "star4", "hexagon",
    "triangle", "drop", "tilt", "pot", "pudding", "slime", "ghost", "sprout", "apple", "gummy",
    "cat",
];
/// `palette.default` of the design data: a creature's swatches.
pub const CREATURE_SWATCHES: i64 = 8;
/// `palette.mono`: a solid colour's swatches (the range groups and the user
/// keep for `avatar_color`).
pub const COLOR_SWATCHES: i64 = 5;
pub const MAX_SEED: i64 = u32::MAX as i64;
pub const MIN_SCALE: f64 = 1.0;
pub const MAX_SCALE: f64 = 3.0;
pub const MAX_BRIGHTNESS: i64 = 50;
/// The shape ID that takes its outline from the seed.
pub const RANDOM: &str = "random";

fn invalid(message: &str) -> ApiError {
    ApiError::new(400, "invalid_input", message)
}

/// A colour the user typed or picked, `#RRGGBB`, in capitals as it is stored.
pub fn custom_color(value: &str) -> ApiResult<String> {
    match value.strip_prefix('#') {
        Some(digits) if digits.len() == 6 && digits.bytes().all(|b| b.is_ascii_hexdigit()) => {
            Ok(value.to_ascii_uppercase())
        }
        _ => Err(invalid("A custom colour is #RRGGBB")),
    }
}

/// The picture of an image appearance and the composition the app rendered
/// its thumbnail with. `center_x` and `center_y` are fractions of the
/// original's width and height (0 to 1), `scale` the zoom (1 to 3) and
/// `brightness` -50 to 50, so two devices draw the same composition.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ImageAppearance {
    /// The original (`POST /api/images?role=original`).
    pub original: String,
    /// The 512 x 512 PNG thumbnail (`POST /api/images?role=thumbnail`).
    pub thumbnail: String,
    pub center_x: f64,
    pub center_y: f64,
    pub scale: f64,
    pub brightness: i64,
}

/// A pot's look. `kind` is `creature`, `color` or `image`; [`Self::validate`]
/// says which other fields each kind takes.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Appearance {
    pub kind: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub swatch: Option<i64>,
    /// A colour of the user's own, shown in place of the swatch's.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub custom_color: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shape: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub seed: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<ImageAppearance>,
}

impl Appearance {
    pub fn creature(swatch: i64, shape: &str) -> Self {
        Self {
            kind: "creature".to_owned(),
            swatch: Some(swatch),
            custom_color: None,
            shape: Some(shape.to_owned()),
            seed: None,
            image: None,
        }
    }

    /// The same rules as the CHECK constraints of `pots`, with the message a
    /// client can show.
    pub fn validate(&self) -> ApiResult<()> {
        let none_of = |present: bool, what: &str, kind: &str| {
            if present {
                Err(invalid(&format!("A {kind} appearance has no {what}")))
            } else {
                Ok(())
            }
        };
        if let Some(color) = &self.custom_color {
            none_of(self.kind == "image", "customColor", "image")?;
            if custom_color(color)? != *color {
                return Err(invalid("appearance.customColor is #RRGGBB in capitals"));
            }
        }
        match self.kind.as_str() {
            "creature" => {
                if !self
                    .swatch
                    .is_some_and(|s| (1..=CREATURE_SWATCHES).contains(&s))
                {
                    return Err(invalid("appearance.swatch must be 1 to 8 for a creature"));
                }
                let Some(shape) = self.shape.as_deref() else {
                    return Err(invalid("A creature appearance needs a shape"));
                };
                if shape == RANDOM {
                    if !self.seed.is_some_and(|s| (0..=MAX_SEED).contains(&s)) {
                        return Err(invalid(
                            "A random shape needs appearance.seed from 0 to 4294967295",
                        ));
                    }
                } else if !SHAPES.contains(&shape) {
                    return Err(invalid(
                        "appearance.shape must be one of the 20 shape IDs or random",
                    ));
                } else if self.seed.is_some() {
                    return Err(invalid("appearance.seed is only for a random shape"));
                }
                none_of(self.image.is_some(), "image", "creature")
            }
            "color" => {
                if !self
                    .swatch
                    .is_some_and(|s| (1..=COLOR_SWATCHES).contains(&s))
                {
                    return Err(invalid("appearance.swatch must be 1 to 5 for a color"));
                }
                none_of(self.shape.is_some(), "shape", "color")?;
                none_of(self.seed.is_some(), "seed", "color")?;
                none_of(self.image.is_some(), "image", "color")
            }
            "image" => {
                none_of(self.swatch.is_some(), "swatch", "image")?;
                none_of(self.shape.is_some(), "shape", "image")?;
                none_of(self.seed.is_some(), "seed", "image")?;
                let Some(image) = &self.image else {
                    return Err(invalid("An image appearance needs appearance.image"));
                };
                if image.original.is_empty() || image.thumbnail.is_empty() {
                    return Err(invalid(
                        "appearance.image needs the original and the thumbnail",
                    ));
                }
                if image.original == image.thumbnail {
                    return Err(invalid(
                        "The original and the thumbnail must be two pictures",
                    ));
                }
                let fraction = |v: f64| v.is_finite() && (0.0..=1.0).contains(&v);
                if !fraction(image.center_x) || !fraction(image.center_y) {
                    return Err(invalid("appearance.image centerX and centerY are 0 to 1"));
                }
                if !(image.scale.is_finite() && (MIN_SCALE..=MAX_SCALE).contains(&image.scale)) {
                    return Err(invalid("appearance.image scale is 1 to 3"));
                }
                if !(-MAX_BRIGHTNESS..=MAX_BRIGHTNESS).contains(&image.brightness) {
                    return Err(invalid("appearance.image brightness is -50 to 50"));
                }
                Ok(())
            }
            _ => Err(invalid("appearance.kind must be creature, color or image")),
        }
    }

    /// The 1 to 5 colour an older app reads as `profile.avatarColor`.
    ///
    /// A solid colour is its own swatch. A creature maps its 8 swatches to the
    /// nearest of the 5 (blue, green, terracotta, purple, olive): swatches
    /// 1 to 5 keep their number, the grey (6) and the ink (8) read as 1, the
    /// sand (7) as 3. A picture has no colour: 1.
    pub fn legacy_color(&self) -> u8 {
        const CREATURE: [u8; 8] = [1, 2, 3, 4, 5, 1, 3, 1];
        let swatch = self.swatch.unwrap_or(1).clamp(1, CREATURE_SWATCHES) as usize;
        match self.kind.as_str() {
            "color" => swatch.min(COLOR_SWATCHES as usize) as u8,
            "creature" => CREATURE[swatch - 1],
            _ => 1,
        }
    }

    /// The picture IDs this look refers to, original first.
    pub fn images(&self) -> Vec<&str> {
        self.image
            .iter()
            .flat_map(|i| [i.original.as_str(), i.thumbnail.as_str()])
            .collect()
    }
}

/// The appearance from eleven columns, from `first`, in this order: `avatar_kind`,
/// `avatar_swatch`, `avatar_shape`, `avatar_seed`, `avatar_image_original`,
/// `avatar_image_thumbnail`, `avatar_image_center_x`, `avatar_image_center_y`,
/// `avatar_image_scale`, `avatar_image_brightness`, `avatar_custom_color`.
pub fn from_row(row: &Row, first: usize) -> rusqlite::Result<Appearance> {
    let original: Option<String> = row.get(first + 4)?;
    let thumbnail: Option<String> = row.get(first + 5)?;
    let image = match (original, thumbnail) {
        (Some(original), Some(thumbnail)) => Some(ImageAppearance {
            original,
            thumbnail,
            center_x: row.get(first + 6)?,
            center_y: row.get(first + 7)?,
            scale: row.get(first + 8)?,
            brightness: row.get(first + 9)?,
        }),
        _ => None,
    };
    Ok(Appearance {
        kind: row.get(first)?,
        swatch: row.get(first + 1)?,
        custom_color: row.get(first + 10)?,
        shape: row.get(first + 2)?,
        seed: row.get(first + 3)?,
        image,
    })
}

/// Store a validated appearance. The caller has checked the pictures
/// ([`require_images`]).
pub fn write(conn: &Connection, owner: &str, pot_id: &str, a: &Appearance) -> ApiResult<()> {
    let image = a.image.as_ref();
    conn.execute(
        "UPDATE pots SET avatar_kind=?3,avatar_swatch=?4,avatar_shape=?5,avatar_seed=?6,
          avatar_image_original=?7,avatar_image_thumbnail=?8,avatar_image_center_x=?9,
          avatar_image_center_y=?10,avatar_image_scale=?11,avatar_image_brightness=?12,
          avatar_custom_color=?13
         WHERE id=?1 AND owner_user=?2",
        params![
            pot_id,
            owner,
            a.kind,
            a.swatch,
            a.shape,
            a.seed,
            image.map(|i| i.original.as_str()),
            image.map(|i| i.thumbnail.as_str()),
            image.map(|i| i.center_x),
            image.map(|i| i.center_y),
            image.map(|i| i.scale),
            image.map(|i| i.brightness),
            a.custom_color,
        ],
    )?;
    Ok(())
}

/// The pictures of an image appearance must be the owner's, uploaded for the
/// right role.
pub fn require_images(conn: &Connection, owner: &str, a: &Appearance) -> ApiResult<()> {
    if let Some(image) = &a.image {
        crate::images::require_role(conn, owner, &image.original, "original")?;
        crate::images::require_role(conn, owner, &image.thumbnail, "thumbnail")?;
    }
    Ok(())
}

/// The next creature a new pot of `owner` gets: colour first, then shape. A
/// combination one of the owner's pots wears is taken; when all 160 are taken
/// the least worn one is reused, the first in that order. Random shapes,
/// colours of the user's own, solid colours and pictures take none.
pub fn next_creature(conn: &Connection, owner: &str) -> ApiResult<Appearance> {
    let mut worn: HashMap<(i64, String), u32> = HashMap::new();
    let mut statement = conn.prepare(
        "SELECT avatar_swatch,avatar_shape FROM pots
         WHERE owner_user=?1 AND avatar_kind='creature' AND avatar_shape!='random'
          AND avatar_custom_color IS NULL",
    )?;
    for row in statement.query_map([owner], |r| Ok((r.get(0)?, r.get(1)?)))? {
        *worn.entry(row?).or_default() += 1;
    }
    let mut best: Option<(u32, i64, &str)> = None;
    for shape in SHAPES {
        for swatch in 1..=CREATURE_SWATCHES {
            let count = worn.get(&(swatch, shape.to_owned())).copied().unwrap_or(0);
            if best.is_none_or(|(least, _, _)| count < least) {
                best = Some((count, swatch, shape));
            }
            if count == 0 {
                return Ok(Appearance::creature(swatch, shape));
            }
        }
    }
    let (_, swatch, shape) = best.expect("there are 160 combinations");
    Ok(Appearance::creature(swatch, shape))
}

/// `SELECT` expressions for a pots row's (alias `p`) appearance as the history
/// keeps it after the pot is deleted, and as the activity log snapshots it:
/// kind, swatch, shape, seed and the user's own colour; a creature or a solid colour as it is, a
/// picture as the default creature (swatch 1, shape `blob`).
pub const RETAINED_COLUMNS: &str =
    "CASE p.avatar_kind WHEN 'image' THEN 'creature' ELSE p.avatar_kind END,
  CASE p.avatar_kind WHEN 'image' THEN 1 ELSE p.avatar_swatch END,
  CASE p.avatar_kind WHEN 'image' THEN 'blob' ELSE p.avatar_shape END,
  CASE p.avatar_kind WHEN 'image' THEN NULL ELSE p.avatar_seed END,
  p.avatar_custom_color";

/// A `SELECT` expression: the JSON of the retained appearance of the deleted
/// pot whose `deleted_pot_appearances` column `by` (`pot_id` or
/// `direct_thread_id`) equals `key`, a column expression; NULL when there is
/// none.
pub fn retained_json(by: &str, key: &str) -> String {
    format!(
        "(SELECT json_object('kind',d.kind,'swatch',d.swatch,'shape',d.shape,'seed',d.seed,
            'customColor',d.custom_color)
          FROM deleted_pot_appearances d WHERE d.{by}={key})"
    )
}

/// Parse a [`retained_json`] column.
pub fn parse_retained(json: Option<String>) -> Option<Appearance> {
    serde_json::from_str(&json?).ok()
}

/// Keep the look of a pot that is about to be deleted for the history that
/// outlives it. Call it before the `DELETE`.
pub fn retain(conn: &Connection, owner: &str, pot_id: &str) -> ApiResult<()> {
    conn.execute(
        &format!(
            "INSERT OR REPLACE INTO deleted_pot_appearances(pot_id,owner_user,direct_thread_id,kind,swatch,shape,seed,custom_color)
             SELECT p.id,p.owner_user,
              (SELECT t.id FROM threads t WHERE t.kind='direct' AND t.pot_a=p.id),
              {RETAINED_COLUMNS}
             FROM pots p WHERE p.id=?1 AND p.owner_user=?2"
        ),
        params![pot_id, owner],
    )?;
    Ok(())
}

/// Remove the retained looks of deleted pots that no message names any more.
pub fn sweep_retained(conn: &Connection) -> rusqlite::Result<usize> {
    conn.execute(
        "DELETE FROM deleted_pot_appearances
         WHERE NOT EXISTS(SELECT 1 FROM messages m
                          WHERE m.author_kind='pot' AND m.author_id=deleted_pot_appearances.pot_id)
           AND NOT EXISTS(SELECT 1 FROM threads t WHERE t.id=deleted_pot_appearances.direct_thread_id)",
        [],
    )
}
