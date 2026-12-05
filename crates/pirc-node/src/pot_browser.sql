-- Browser profiles of pots (plans/security.md, Step 6, P49). A session a pot
-- opened, or that is a pot's own, gets a temporary browser profile instead of
-- its workspace's; the pot's id names the one profile kept per pot when the
-- pot keeps browser logins. Removed with its session.
CREATE TABLE pot_sessions (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 pot_id TEXT NOT NULL CHECK(length(pot_id) BETWEEN 1 AND 200)
);

-- Pots whose setting "Keep browser logins" is on, as the Gateway told this
-- node, with the user whose pot it is. Their sessions share one profile per
-- pot, which stays until the pot is deleted or the setting is turned off.
CREATE TABLE kept_browser_pots (
 pot_id TEXT PRIMARY KEY CHECK(length(pot_id) BETWEEN 1 AND 200),
 user TEXT NOT NULL
);
