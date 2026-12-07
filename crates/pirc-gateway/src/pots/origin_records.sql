-- Who an instruction, a schedule and a pot's own settings came from. Applied
-- after thinking_max.sql to every database, new or from schema 1132. Columns
-- are added in place: every row, index, trigger, view and foreign key stays.

-- The pot that sent an instruction into work, when it was admitted. A row
-- admitted before this has none and can never be claimed.
ALTER TABLE pot_work_instructions ADD COLUMN sender_pot_id TEXT;

-- Who proposed a confirmed schedule: the user, or an agent session of a pot or
-- of a pot's work (`proposer_pot` names the pot while it can be named), with
-- the trust of that context at the proposal. Each run starts its context at
-- this trust. A schedule made before this is the user's, unless an agent
-- session of a pot or of a pot's work saved it: it is then the pot's at
-- external, the level a record of unknown trust has.
ALTER TABLE schedules ADD COLUMN proposer_kind TEXT NOT NULL DEFAULT 'user'
 CHECK(proposer_kind IN ('user','pot'));
ALTER TABLE schedules ADD COLUMN proposer_pot TEXT;
ALTER TABLE schedules ADD COLUMN proposer_trust TEXT NOT NULL DEFAULT 'clean'
 CHECK(proposer_trust IN ('clean','external'));
UPDATE schedules SET
  proposer_kind='pot',
  proposer_trust='external',
  proposer_pot=COALESCE(
   (SELECT pot_id FROM pot_runtime WHERE session_id=schedules.created_by_session),
   (SELECT pot_id FROM pot_past_sessions WHERE session_id=schedules.created_by_session),
   (SELECT pot_id FROM pot_works WHERE session_id=schedules.created_by_session))
 WHERE created_by_session IS NOT NULL AND (
  EXISTS(SELECT 1 FROM pot_runtime WHERE session_id=schedules.created_by_session)
  OR EXISTS(SELECT 1 FROM pot_past_sessions WHERE session_id=schedules.created_by_session)
  OR EXISTS(SELECT 1 FROM pot_works WHERE session_id=schedules.created_by_session)
  OR EXISTS(SELECT 1 FROM pot_work_tombstones WHERE session_id=schedules.created_by_session));

-- The pot behind a proposal (its trust is `context_trust`).
ALTER TABLE schedule_proposals ADD COLUMN proposer_pot TEXT;

-- The trust of the run that last set a pot's review interval and its thinking
-- level; a save by the user records clean. A setting made before this is not
-- known to be clean.
ALTER TABLE pot_runtime ADD COLUMN autonomy_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(autonomy_trust IN ('clean','external'));
ALTER TABLE pot_runtime ADD COLUMN thinking_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(thinking_trust IN ('clean','external'));
