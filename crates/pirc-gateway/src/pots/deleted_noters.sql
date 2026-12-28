-- The names of deleted pots whose notes a notification showed (P85): the
-- notification still says who noticed. The notes go with the pot. One column
-- is added and no row is rewritten.
ALTER TABLE obs_notifications ADD COLUMN deleted_noters_json TEXT
 CHECK(deleted_noters_json IS NULL OR json_valid(deleted_noters_json));
