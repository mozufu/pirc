-- The reply contract (P76, plans/app-ui-f.md 5). Applied after
-- pots/appearance.sql to every database, new or from schema 1137.
--
-- A reply is a `pot_wakes` row: the round a pot takes for one message in a
-- thread. Its phase is derived from the row (see `phase` below) and its
-- version goes up by one whenever the phase changes, so a client that holds
-- version N and reads N+1 knows something happened. Nothing is rewritten:
-- earlier wakes read as rounds with version 1 and no recorded output, and
-- earlier handovers and messages have no source.

-- The first assistant text of the pot's session after it took this wake
-- (thinking does not count): the reply is `replying` from then on.
ALTER TABLE pot_wakes ADD COLUMN replying_at INTEGER;
-- Until when the reply is live. The running session renews it; once it lapses
-- a client stops showing the reply as in progress and reads it again.
ALTER TABLE pot_wakes ADD COLUMN expires_at INTEGER;
-- The Gateway refused to deliver the wake (its sender may no longer wake the
-- pot): its failure is a refusal.
ALTER TABLE pot_wakes ADD COLUMN refused INTEGER NOT NULL DEFAULT 0
 CHECK(refused IN (0,1));
-- The user asked to stop this reply. `stopping`: the request is recorded and
-- the pot's next wake is held until the stop's outcome is known (the wake is
-- still in flight); `stopped`: the round ended because of the stop, with no
-- answer posted.
ALTER TABLE pot_wakes ADD COLUMN stop_state TEXT
 CHECK(stop_state IS NULL OR stop_state IN ('stopping','stopped'));
ALTER TABLE pot_wakes ADD COLUMN stop_requested_at INTEGER;
-- When the session's `stop` was last sent, and when the Node accepted it.
ALTER TABLE pot_wakes ADD COLUMN stop_sent_at INTEGER;
ALTER TABLE pot_wakes ADD COLUMN stop_acked_at INTEGER;
ALTER TABLE pot_wakes ADD COLUMN reply_version INTEGER NOT NULL DEFAULT 1
 CHECK(reply_version>=1);
-- What the reply is doing: received (queued, or being sent), thinking (the
-- session has it), replying (the session wrote text), stopping, done (it
-- ended, with its messages, possibly none), failed, refused or stopped.
ALTER TABLE pot_wakes ADD COLUMN phase TEXT GENERATED ALWAYS AS (
 CASE
  WHEN stop_state='stopped' THEN 'stopped'
  WHEN stop_state='stopping' AND state IN ('delivering','delivered') THEN 'stopping'
  WHEN state IN ('queued','delivering') THEN 'received'
  WHEN state='delivered' AND replying_at IS NOT NULL THEN 'replying'
  WHEN state='delivered' THEN 'thinking'
  WHEN state='failed' AND refused=1 THEN 'refused'
  WHEN state='failed' THEN 'failed'
  WHEN trim(COALESCE(reply,''))='' AND trim(COALESCE(error,''))<>'' THEN 'failed'
  ELSE 'done'
 END
) VIRTUAL;
CREATE TRIGGER pot_wakes_reply_version AFTER UPDATE ON pot_wakes
WHEN OLD.phase IS NOT NEW.phase
BEGIN
 UPDATE pot_wakes SET reply_version=reply_version+1 WHERE id=NEW.id;
END;
-- A thread's open and recently settled replies.
CREATE INDEX pot_wakes_thread ON pot_wakes(thread_id, created_at)
 WHERE thread_id IS NOT NULL;

-- The reply a pot's message belongs to: the messages a round produced.
ALTER TABLE messages ADD COLUMN wake_id TEXT REFERENCES pot_wakes(id) ON DELETE SET NULL;
CREATE INDEX messages_wake ON messages(wake_id) WHERE wake_id IS NOT NULL;

-- The thread and message a handover was proposed from, when they are known.
-- Never guessed: earlier handovers have none.
ALTER TABLE pot_handovers ADD COLUMN thread_id TEXT REFERENCES threads(id) ON DELETE SET NULL;
ALTER TABLE pot_handovers ADD COLUMN message_id TEXT REFERENCES messages(id) ON DELETE SET NULL;
