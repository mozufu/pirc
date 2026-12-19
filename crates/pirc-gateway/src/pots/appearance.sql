-- Pot appearance in typed columns (P76, plans/app-ui-f.md 4.3). Applied after
-- updates/drain.sql to every database, new or from schema 1136.
--
-- Earlier pot appearances are not carried over: the old colour and picture
-- columns go, the pictures they named are released, and every existing pot
-- gets a new default creature, staggered by colour and then by shape over its
-- owner's pots in ID order. Groups, threads and the user keep their own
-- `avatar_color` (1 to 5) and `avatar_image`. Nothing else is touched.
--
-- Shape IDs are the `shapes` keys of docs/design/data/pot-avatar.json, or
-- `random` (then `avatar_seed` fixes the shape). A creature has one of 8
-- swatches (the `palette.default` order of that file), a solid colour one of
-- 5. An image keeps the original, a 512 x 512 PNG thumbnail and the
-- composition the app rendered the thumbnail with: the centre as a fraction
-- of the original's width and height, the zoom (1 to 3) and the brightness
-- (-50 to 50).

-- An upload says what it is for: a legacy avatar (a group's or the user's), a
-- pot's original picture (at most 8 MiB, 4096 px a side) or its thumbnail.
ALTER TABLE images ADD COLUMN role TEXT NOT NULL DEFAULT 'avatar'
 CHECK(role IN ('avatar','original','thumbnail'));

-- Release the pictures the old pot columns named, unless a group or the
-- user's profile still shares one.
DELETE FROM images
 WHERE id IN (SELECT avatar_upload FROM pots WHERE avatar_upload IS NOT NULL)
   AND NOT EXISTS(SELECT 1 FROM threads t WHERE t.avatar_image=images.id)
   AND NOT EXISTS(SELECT 1 FROM user_profiles u WHERE u.avatar_image=images.id);

ALTER TABLE pots ADD COLUMN avatar_kind TEXT NOT NULL DEFAULT 'creature'
 CHECK(avatar_kind IN ('creature','color','image'));
ALTER TABLE pots ADD COLUMN avatar_swatch INTEGER DEFAULT 1
 CHECK(avatar_swatch IS NULL OR avatar_swatch BETWEEN 1 AND 8);
ALTER TABLE pots ADD COLUMN avatar_shape TEXT DEFAULT 'blob'
 CHECK(avatar_shape IS NULL OR avatar_shape IN ('random','blob','circle','round','pill','cloud','flower','scallop','star4','hexagon','triangle','drop','tilt','pot','pudding','slime','ghost','sprout','apple','gummy','cat'));
ALTER TABLE pots ADD COLUMN avatar_seed INTEGER
 CHECK(avatar_seed IS NULL OR avatar_seed BETWEEN 0 AND 4294967295);
ALTER TABLE pots ADD COLUMN avatar_image_original TEXT REFERENCES images(id);
ALTER TABLE pots ADD COLUMN avatar_image_thumbnail TEXT REFERENCES images(id);
ALTER TABLE pots ADD COLUMN avatar_image_center_x REAL
 CHECK(avatar_image_center_x IS NULL OR avatar_image_center_x BETWEEN 0 AND 1);
ALTER TABLE pots ADD COLUMN avatar_image_center_y REAL
 CHECK(avatar_image_center_y IS NULL OR avatar_image_center_y BETWEEN 0 AND 1);
ALTER TABLE pots ADD COLUMN avatar_image_scale REAL
 CHECK(avatar_image_scale IS NULL OR avatar_image_scale BETWEEN 1 AND 3);
-- The last column carries the combination of all of them: a creature has a
-- swatch of 1 to 8 and a shape, a seed exactly when the shape is `random`, and
-- no picture; a solid colour a swatch of 1 to 5 and nothing else; a picture no
-- swatch, shape or seed, and the original, the thumbnail (two different
-- pictures) and all four composition values.
ALTER TABLE pots ADD COLUMN avatar_image_brightness INTEGER
 CHECK(avatar_image_brightness IS NULL OR avatar_image_brightness BETWEEN -50 AND 50)
 CHECK(
  (avatar_kind='creature'
    AND avatar_swatch IS NOT NULL AND avatar_swatch BETWEEN 1 AND 8
    AND avatar_shape IS NOT NULL
    AND (avatar_shape='random')=(avatar_seed IS NOT NULL)
    AND avatar_image_original IS NULL AND avatar_image_thumbnail IS NULL
    AND avatar_image_center_x IS NULL AND avatar_image_center_y IS NULL
    AND avatar_image_scale IS NULL AND avatar_image_brightness IS NULL)
  OR (avatar_kind='color'
    AND avatar_swatch IS NOT NULL AND avatar_swatch BETWEEN 1 AND 5
    AND avatar_shape IS NULL AND avatar_seed IS NULL
    AND avatar_image_original IS NULL AND avatar_image_thumbnail IS NULL
    AND avatar_image_center_x IS NULL AND avatar_image_center_y IS NULL
    AND avatar_image_scale IS NULL AND avatar_image_brightness IS NULL)
  OR (avatar_kind='image'
    AND avatar_swatch IS NULL AND avatar_shape IS NULL AND avatar_seed IS NULL
    AND avatar_image_original IS NOT NULL AND avatar_image_thumbnail IS NOT NULL
    AND avatar_image_original<>avatar_image_thumbnail
    AND avatar_image_center_x IS NOT NULL AND avatar_image_center_y IS NOT NULL
    AND avatar_image_scale IS NOT NULL AND avatar_image_brightness IS NOT NULL)
 );

-- Every existing pot: a new default creature. The n-th pot of an owner (by ID)
-- takes swatch n mod 8 + 1 and shape (n div 8) mod 20, colour first.
WITH shapes(i,id) AS (VALUES
  (0,'blob'),(1,'circle'),(2,'round'),(3,'pill'),(4,'cloud'),(5,'flower'),
  (6,'scallop'),(7,'star4'),(8,'hexagon'),(9,'triangle'),(10,'drop'),(11,'tilt'),
  (12,'pot'),(13,'pudding'),(14,'slime'),(15,'ghost'),(16,'sprout'),(17,'apple'),
  (18,'gummy'),(19,'cat')),
 ranked AS (
  SELECT id, row_number() OVER (PARTITION BY owner_user ORDER BY id) - 1 AS n FROM pots)
UPDATE pots SET
 avatar_swatch=(SELECT n % 8 + 1 FROM ranked WHERE ranked.id=pots.id),
 avatar_shape=(SELECT s.id FROM ranked r JOIN shapes s ON s.i=(r.n / 8) % 20 WHERE r.id=pots.id);

ALTER TABLE pots DROP COLUMN avatar_color;
ALTER TABLE pots DROP COLUMN avatar_upload;

-- The activity log snapshots the whole appearance of the pot at the time, so a
-- row still reads after the pot is deleted. A picture is not kept: the snapshot
-- of a pot with a picture is the default creature (swatch 1, shape `blob`).
ALTER TABLE pot_activity ADD COLUMN pot_avatar_kind TEXT NOT NULL DEFAULT 'creature'
 CHECK(pot_avatar_kind IN ('creature','color'));
ALTER TABLE pot_activity ADD COLUMN pot_avatar_swatch INTEGER NOT NULL DEFAULT 1
 CHECK(pot_avatar_swatch BETWEEN 1 AND 8);
ALTER TABLE pot_activity ADD COLUMN pot_avatar_shape TEXT DEFAULT 'blob'
 CHECK(pot_avatar_shape IS NULL OR pot_avatar_shape IN ('random','blob','circle','round','pill','cloud','flower','scallop','star4','hexagon','triangle','drop','tilt','pot','pudding','slime','ghost','sprout','apple','gummy','cat'));
ALTER TABLE pot_activity ADD COLUMN pot_avatar_seed INTEGER
 CHECK(pot_avatar_seed IS NULL OR pot_avatar_seed BETWEEN 0 AND 4294967295)
 CHECK(
  (pot_avatar_kind='creature' AND pot_avatar_shape IS NOT NULL
    AND (pot_avatar_shape='random')=(pot_avatar_seed IS NOT NULL))
  OR (pot_avatar_kind='color' AND pot_avatar_swatch BETWEEN 1 AND 5
    AND pot_avatar_shape IS NULL AND pot_avatar_seed IS NULL)
 );
-- Rows of pots that still exist take the pot's new appearance; the rows of
-- deleted pots keep the default creature.
UPDATE pot_activity SET
 pot_avatar_swatch=(SELECT avatar_swatch FROM pots WHERE pots.id=pot_activity.pot_id),
 pot_avatar_shape=(SELECT avatar_shape FROM pots WHERE pots.id=pot_activity.pot_id),
 pot_avatar_seed=(SELECT avatar_seed FROM pots WHERE pots.id=pot_activity.pot_id)
 WHERE pot_id IN (SELECT id FROM pots);
ALTER TABLE pot_activity DROP COLUMN pot_avatar_color;

-- What a deleted pot leaves for the history that outlives it (the messages it
-- wrote, its direct thread): its creature or solid colour, never a picture
-- (that falls back to the default creature). The row is removed with the last
-- message of the pot.
CREATE TABLE deleted_pot_appearances (
 pot_id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 -- The pot's direct thread, which stays under the pot's name.
 direct_thread_id TEXT,
 kind TEXT NOT NULL CHECK(kind IN ('creature','color')),
 swatch INTEGER NOT NULL,
 shape TEXT CHECK(shape IS NULL OR shape IN ('random','blob','circle','round','pill','cloud','flower','scallop','star4','hexagon','triangle','drop','tilt','pot','pudding','slime','ghost','sprout','apple','gummy','cat')),
 seed INTEGER CHECK(seed IS NULL OR seed BETWEEN 0 AND 4294967295),
 CHECK(
  (kind='creature' AND swatch BETWEEN 1 AND 8 AND shape IS NOT NULL
    AND (shape='random')=(seed IS NOT NULL))
  OR (kind='color' AND swatch BETWEEN 1 AND 5 AND shape IS NULL AND seed IS NULL)
 )
);
CREATE INDEX deleted_pot_appearances_thread ON deleted_pot_appearances(direct_thread_id);
