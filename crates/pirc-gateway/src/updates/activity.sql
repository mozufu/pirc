-- The Activity entries of finished and undone updates (P101), one for each
-- user and plan. They are about no pot, so `pot_activity` cannot hold them.
CREATE TABLE update_activity (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 plan_id TEXT NOT NULL,
 -- When the plan ended.
 at INTEGER NOT NULL,
 -- 'updated', 'returned' (a finished return to the version before) or
 -- 'undone' (a change that was rolled back).
 outcome TEXT NOT NULL,
 -- What pirc runs since, and the version it left or did not keep.
 version TEXT NOT NULL,
 other_version TEXT NOT NULL,
 UNIQUE(owner_user, plan_id)
);
CREATE INDEX update_activity_owner ON update_activity(owner_user, at DESC);
