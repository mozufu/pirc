-- A pot's thinking level may be `max`, as a session's may (plans/pots.md).
-- Applied after work_tombstones.sql to every database, new or from schema
-- 1131. SQLite cannot change a CHECK, so the two tables that hold a thinking
-- level are rebuilt with every row, column and index. No table references
-- either of them, so dropping the old one cascades nothing; the one view over
-- model_approvals is dropped for the rebuild and made again.

DROP VIEW model_approval_states;

CREATE TABLE pot_runtime_next (
 pot_id TEXT PRIMARY KEY REFERENCES pots(id) ON DELETE CASCADE,
 thinking TEXT NOT NULL DEFAULT 'medium' CHECK(thinking IN ('off','minimal','low','medium','high','xhigh','max')),
 thinking_auto INTEGER NOT NULL DEFAULT 0 CHECK(thinking_auto IN (0,1)),
 -- Its persistent session on the chat node, once allocated.
 session_id TEXT UNIQUE,
 -- NULL turns autonomy reviews off; 172800 s is the 2-day default.
 autonomy_interval_s INTEGER DEFAULT 172800 CHECK(autonomy_interval_s IS NULL OR autonomy_interval_s BETWEEN 3600 AND 31536000),
 next_review_at INTEGER,
 last_engaged_at INTEGER,
 active_fallback INTEGER NOT NULL DEFAULT 0,
 context_trust TEXT NOT NULL DEFAULT 'external'
  CHECK(context_trust IN ('clean','external')),
 context_external_since INTEGER,
 context_started_at INTEGER
);
INSERT INTO pot_runtime_next(rowid,pot_id,thinking,thinking_auto,session_id,autonomy_interval_s,
  next_review_at,last_engaged_at,active_fallback,context_trust,context_external_since,
  context_started_at)
 SELECT rowid,pot_id,thinking,thinking_auto,session_id,autonomy_interval_s,
  next_review_at,last_engaged_at,active_fallback,context_trust,context_external_since,
  context_started_at
 FROM pot_runtime ORDER BY rowid;
DROP TABLE pot_runtime;
ALTER TABLE pot_runtime_next RENAME TO pot_runtime;

CREATE TABLE model_approvals_next (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 work_title TEXT NOT NULL CHECK(length(work_title) BETWEEN 1 AND 200),
 -- Where the work would run.
 workspace_id TEXT NOT NULL CHECK(length(workspace_id) BETWEEN 1 AND 256),
 provider TEXT NOT NULL CHECK(length(provider) BETWEEN 1 AND 100),
 model TEXT NOT NULL CHECK(length(model) BETWEEN 1 AND 200),
 thinking TEXT CHECK(thinking IS NULL OR thinking IN ('off','minimal','low','medium','high','xhigh','max')),
 -- The causal root of the wake that asked, so the answer continues it.
 causal_root TEXT,
 depth INTEGER NOT NULL DEFAULT 0 CHECK(depth>=0),
 -- The pot's reason for this start.
 reason TEXT NOT NULL DEFAULT '' CHECK(length(reason)<=2000),
 estimate_micros INTEGER NOT NULL DEFAULT 0 CHECK(estimate_micros>=0),
 remaining_micros INTEGER CHECK(remaining_micros IS NULL OR remaining_micros>=0),
 state TEXT NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','allowed_once','denied','used')),
 deny_reason TEXT CHECK(deny_reason IS NULL OR length(deny_reason)<=2000),
 created_at INTEGER NOT NULL,
 answered_at INTEGER,
 used_at INTEGER,
 instruction TEXT
  CHECK(instruction IS NULL OR length(CAST(instruction AS BLOB)) BETWEEN 1 AND 32768),
 instruction_digest TEXT
  CHECK(instruction_digest IS NULL OR length(instruction_digest)=64),
 pot_revision INTEGER,
 context_trust TEXT NOT NULL DEFAULT 'external'
  CHECK(context_trust IN ('clean','external')),
 CHECK(deny_reason IS NULL OR state='denied'),
 CHECK(answered_at IS NULL OR state!='pending'),
 CHECK(used_at IS NULL OR state='used')
);
INSERT INTO model_approvals_next(rowid,id,owner_user,pot_id,work_title,workspace_id,provider,model,
  thinking,causal_root,depth,reason,estimate_micros,remaining_micros,state,deny_reason,created_at,
  answered_at,used_at,instruction,instruction_digest,pot_revision,context_trust)
 SELECT rowid,id,owner_user,pot_id,work_title,workspace_id,provider,model,
  thinking,causal_root,depth,reason,estimate_micros,remaining_micros,state,deny_reason,created_at,
  answered_at,used_at,instruction,instruction_digest,pot_revision,context_trust
 FROM model_approvals ORDER BY rowid;
DROP TABLE model_approvals;
ALTER TABLE model_approvals_next RENAME TO model_approvals;
CREATE INDEX model_approvals_owner ON model_approvals(owner_user, state, created_at DESC);
CREATE INDEX model_approvals_pot_pending ON model_approvals(pot_id, state) WHERE state='pending';

CREATE VIEW model_approval_states AS
 SELECT a.*, a.rowid AS approval_order,
 CASE WHEN a.state IN ('pending','allowed_once') AND (
   a.instruction IS NULL OR a.instruction_digest IS NULL OR a.pot_revision IS NULL
   OR a.pot_revision != p.revision
   OR a.created_at <= CAST(unixepoch('subsec') * 1000 AS INTEGER) - 86400000
 ) THEN 'expired' ELSE a.state END AS effective_state
 FROM model_approvals a JOIN pots p ON p.id=a.pot_id;
