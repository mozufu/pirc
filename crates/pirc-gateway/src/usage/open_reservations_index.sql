-- What a day still holds is summed over every pot of the owner before each
-- model request. Only open rows are indexed, so settled history is not read.
CREATE INDEX budget_reservations_open ON budget_reservations(owner_user, day_start, pot_id)
 WHERE state IN ('held','charged');
