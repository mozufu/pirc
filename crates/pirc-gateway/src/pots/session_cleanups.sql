-- The sessions of deleted pots whose files may still be on a Node (P86). A row
-- stays until the Node confirms the removal, so a Node that was away is asked
-- again, also after a Gateway restart. `thread_id` is the pot's direct thread,
-- which shows that the removal is still to be done.
CREATE TABLE pot_session_cleanups (
 session_id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 thread_id TEXT REFERENCES threads(id) ON DELETE CASCADE
);
CREATE INDEX pot_session_cleanups_thread ON pot_session_cleanups(thread_id);
