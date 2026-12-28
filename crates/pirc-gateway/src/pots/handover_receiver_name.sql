-- The name of a handover's receiver, written when that pot is deleted: the
-- record still says who it was (P85). One column is added and no row is
-- rewritten.
ALTER TABLE pot_handovers ADD COLUMN to_name TEXT;
