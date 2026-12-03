-- Capability combinations (plans/security.md, Step 5). Applied after
-- provenance.sql to every database, new or from schema 1126.

-- The revision of the save that confirmed the pot's capability
-- combination (all three legs of the Rule of Two and unattended action).
-- A save that includes permissions, autonomy or trust sets it when the
-- user confirmed the combination and clears it when no confirmation is
-- needed; other changes keep it. A pot made before this step has none.
ALTER TABLE pots ADD COLUMN combination_confirmed_revision INTEGER
 CHECK(combination_confirmed_revision IS NULL OR combination_confirmed_revision>0);
