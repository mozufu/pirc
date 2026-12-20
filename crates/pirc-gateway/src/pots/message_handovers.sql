-- The handovers made from a message (P76, UI stage 7). Applied after
-- pots/replies.sql to every database, new or from schema 1138.
--
-- A thread page reads the confirmed handovers of its messages by
-- `message_id` in one query. Only the index is new: no column is added and no
-- row is rewritten, so earlier databases read the same as before.
CREATE INDEX pot_handovers_message ON pot_handovers(message_id)
 WHERE message_id IS NOT NULL;
