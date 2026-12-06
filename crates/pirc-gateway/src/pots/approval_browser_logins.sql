-- Approval cards record the pot's Keep browser logins setting (plans/security.md,
-- Step 6, P49). Applied after instruction_claims.sql to every database, new or
-- from schema 1129.

-- Whether the pot kept its browser logins when the gate made the card, so the
-- card keeps showing which profile the call would have used even after the
-- setting changes. Only meaningful for a call that uses a browser profile.
-- A card made before this existed reads as 0.
ALTER TABLE effect_approvals ADD COLUMN keeps_browser_logins INTEGER NOT NULL DEFAULT 0
 CHECK(keeps_browser_logins IN (0,1));
