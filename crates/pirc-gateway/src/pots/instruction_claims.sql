-- Claiming a pot's instruction (plans/security.md, Step 2). Applied after
-- browser_logins.sql to every database, new or from schema 1128.

-- The pot's revision when the instruction was admitted, and the model and
-- thinking level the first instruction of a start was admitted with. A row
-- without a revision (written before claims existed) can never be claimed.
ALTER TABLE pot_work_instructions ADD COLUMN pot_revision INTEGER;
ALTER TABLE pot_work_instructions ADD COLUMN provider TEXT;
ALTER TABLE pot_work_instructions ADD COLUMN model TEXT;
ALTER TABLE pot_work_instructions ADD COLUMN thinking TEXT;
-- When the work session claimed it, once; or why its claim was refused.
ALTER TABLE pot_work_instructions ADD COLUMN claimed_at INTEGER;
ALTER TABLE pot_work_instructions ADD COLUMN claim_refusal TEXT;
