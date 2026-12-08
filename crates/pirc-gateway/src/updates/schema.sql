-- Update checks (plans/updates.md, M10 step 1). Applied after
-- device_revocations.sql to every database, new or from schema 1134.

-- The Gateway-wide settings: one row, created on first read.
CREATE TABLE update_settings (
 singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
 -- Check for updates every 12 hours.
 check_enabled INTEGER NOT NULL DEFAULT 1 CHECK(check_enabled IN (0,1)),
 -- Also offer versions GitHub marks as pre-releases (P52).
 allow_prereleases INTEGER NOT NULL DEFAULT 0 CHECK(allow_prereleases IN (0,1)),
 revision INTEGER NOT NULL DEFAULT 1
);

-- What the last checks found: the accepted release index (with every
-- advisory seen earlier that a newer index no longer lists), the facts kept
-- for each newer release, and when and how the checks went.
CREATE TABLE update_check (
 singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
 -- The accepted index as JSON; NULL before the first good check.
 index_json TEXT,
 -- A JSON array of {tag, file, github} for the releases newer than this
 -- Gateway that the accepted index lists.
 releases_json TEXT NOT NULL DEFAULT '[]',
 -- A JSON array of the tags that check looked up (at most 10, stable
 -- versions first); newer versions beyond them are neither offered nor
 -- refused.
 looked_up_json TEXT NOT NULL DEFAULT '[]',
 last_attempt_at INTEGER,
 last_good_at INTEGER,
 -- 'ok', or why the last check could not use what it fetched.
 last_result TEXT
);
