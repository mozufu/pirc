-- Messages sent while the agent was busy (P82): kept from before the agent
-- hears of them until they are in the conversation or handed back to the
-- user. A row of a runner that is gone is a message that was not sent.
CREATE TABLE queued_messages (
 command_id TEXT PRIMARY KEY,
 session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
 runner_epoch INTEGER NOT NULL,
 kind TEXT NOT NULL CHECK(kind IN ('steer','follow_up')),
 sent TEXT NOT NULL,
 message TEXT NOT NULL,
 upload_ids TEXT NOT NULL,
 created_at INTEGER NOT NULL
);
CREATE INDEX queued_messages_session ON queued_messages(session_id);
