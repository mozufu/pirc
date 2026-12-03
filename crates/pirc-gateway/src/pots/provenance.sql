-- Memory provenance (plans/security.md, Step 4; P26). Applied after
-- reader.sql to every database, new or from schema 1125.

-- The run that last wrote a note: its wake (NULL when no wake was in
-- flight, or for notes written before this step) and that run's typed
-- origin. A note written before this step has an unknown origin. A wake
-- that is removed later does not remove the note.
ALTER TABLE pot_memory ADD COLUMN wake_id TEXT;
ALTER TABLE pot_memory ADD COLUMN origin TEXT NOT NULL DEFAULT 'unknown'
 CHECK(origin IN ('user','pot','event','self','system','unknown'));
-- The revision the user promoted. A note is promoted, and so placed in the
-- pot's prompt, only while this equals its revision: a later change by the
-- pot ends the promotion. Only the user's routes set it: promote, and an
-- edit that keeps an existing promotion. Nothing sets it automatically.
-- When the pot last wrote the note (its add or its own update), in epoch
-- ms. The user's edit or promotion does not change it. A note written
-- before this step takes its last change time.
ALTER TABLE pot_memory ADD COLUMN written_at INTEGER;
UPDATE pot_memory SET written_at=updated_at;
ALTER TABLE pot_memory ADD COLUMN promoted_revision INTEGER
 CHECK(promoted_revision IS NULL OR promoted_revision>0);
