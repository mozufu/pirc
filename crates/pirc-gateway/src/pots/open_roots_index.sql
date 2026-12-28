-- The pot list counts each pot's suspended causal roots. Only those rows are
-- indexed, so the count does not grow with the roots that have ended.
CREATE INDEX causal_roots_suspended ON causal_roots(owner_user, initiator_pot)
 WHERE state='suspended';
