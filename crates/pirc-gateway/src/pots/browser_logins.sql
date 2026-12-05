-- Keep browser logins (plans/security.md, Step 6, P49). Applied after
-- combination.sql to every database, new or from schema 1127.

-- Whether the pot's browser keeps its logins: its sessions then share one
-- profile per pot that stays until the pot is deleted or the setting is
-- turned off. Off by default: a pot's browser starts signed out each time.
ALTER TABLE pot_permissions ADD COLUMN keep_browser_logins INTEGER NOT NULL DEFAULT 0
 CHECK(keep_browser_logins IN (0,1));
