-- Free colours (P100): a pot, a group and the user may have any colour,
-- `#RRGGBB` in capitals, beside the given one it replaces. The given colour
-- (`avatar_swatch`, `avatar_color`) is kept as the nearest one, which an
-- older app shows. NULL is a given colour, as every row had until now.
ALTER TABLE pots ADD COLUMN avatar_custom_color TEXT
 CHECK(avatar_custom_color IS NULL OR (avatar_kind<>'image'
  AND avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]'));
ALTER TABLE threads ADD COLUMN avatar_custom_color TEXT
 CHECK(avatar_custom_color IS NULL OR (avatar_color IS NOT NULL
  AND avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]'));
ALTER TABLE user_profiles ADD COLUMN avatar_custom_color TEXT
 CHECK(avatar_custom_color IS NULL
  OR avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]');

-- The look of a deleted pot and of a pot in the activity log keep it too.
ALTER TABLE deleted_pot_appearances ADD COLUMN custom_color TEXT
 CHECK(custom_color IS NULL
  OR custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]');
ALTER TABLE pot_activity ADD COLUMN pot_avatar_custom_color TEXT
 CHECK(pot_avatar_custom_color IS NULL
  OR pot_avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]');
