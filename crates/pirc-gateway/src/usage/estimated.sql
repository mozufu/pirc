-- Whether a request's counts are an estimate from its size, because the
-- provider reported no usage. Steps a database from schema 1142.
ALTER TABLE usage_events ADD COLUMN estimated INTEGER NOT NULL DEFAULT 0
  CHECK(estimated IN (0,1));
