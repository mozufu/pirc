-- The words of an activity summary (P101): a key and its values beside the
-- English sentence. NULL for rows written before.
ALTER TABLE pot_activity ADD COLUMN text_json TEXT;
