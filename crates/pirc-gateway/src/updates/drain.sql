-- The update drain fence (plans/updates.md, M10 step 6a). Applied after
-- updates/schema.sql to every database, new or from schema 1135.

-- While this row exists the Gateway starts no run: no message, first message,
-- pot wake, schedule or pot work. It is written when the updater's plan starts
-- draining and removed when that plan ends, so a Gateway started during an
-- update starts fenced.
CREATE TABLE update_drain_fence (
 singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
 -- The plan that is draining.
 plan_id TEXT NOT NULL,
 -- When the fence was put up (milliseconds since the Unix epoch).
 since INTEGER NOT NULL
);
