-- Nullable for historical records from the unreleased M8 schema. Until the
-- pot asks again, an approval with no recorded scope cannot authorize work.
ALTER TABLE model_approvals ADD COLUMN instruction TEXT
 CHECK(instruction IS NULL OR length(CAST(instruction AS BLOB)) BETWEEN 1 AND 32768);
ALTER TABLE model_approvals ADD COLUMN instruction_digest TEXT
 CHECK(instruction_digest IS NULL OR length(instruction_digest)=64);
ALTER TABLE model_approvals ADD COLUMN pot_revision INTEGER;

CREATE VIEW model_approval_states AS
 SELECT a.*, a.rowid AS approval_order,
 CASE WHEN a.state IN ('pending','allowed_once') AND (
   a.instruction IS NULL OR a.instruction_digest IS NULL OR a.pot_revision IS NULL
   OR a.pot_revision != p.revision
   OR a.created_at <= CAST(unixepoch('subsec') * 1000 AS INTEGER) - 86400000
 ) THEN 'expired' ELSE a.state END AS effective_state
 FROM model_approvals a JOIN pots p ON p.id=a.pot_id;
