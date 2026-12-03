-- The gate on the Node's tool path (plans/security.md, Step 3 and Step 3b;
-- P40). Applied after trust.sql to every database, new or from schema 1123.

-- The reason a pot stated for raw page access: its approval, and the grant
-- an "allow for" answer makes, are bound to it as well as to the page.
ALTER TABLE effect_approvals ADD COLUMN reason TEXT
 CHECK(reason IS NULL OR length(reason) BETWEEN 1 AND 500);
ALTER TABLE effect_grants ADD COLUMN reason TEXT
 CHECK(reason IS NULL OR length(reason) BETWEEN 1 AND 500);
DROP VIEW effect_approval_states;
CREATE VIEW effect_approval_states AS
 SELECT a.*, a.rowid AS approval_order,
 CASE WHEN a.state IN ('pending','allowed_once','allowed_for') AND (
   a.pot_revision != p.revision
   OR a.created_at <= CAST(unixepoch('subsec') * 1000 AS INTEGER) - 86400000
 ) THEN 'expired' ELSE a.state END AS effective_state
 FROM effect_approvals a JOIN pots p ON p.id=a.pot_id;
