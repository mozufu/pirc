-- Work that outlives the pot that opened it (plans/pots.md P25; plans/security.md,
-- Steps 2 and 3). Applied after approval_browser_logins.sql to every database,
-- new or from schema 1130.

-- When a pot is deleted, each work session of it that still exists is handed
-- to the user and keeps a record without a pot: its trust as recorded, and
-- the Strict preset. The gate decides its calls from this record. It ends
-- with the work's session.
CREATE TABLE pot_work_tombstones (
 session_id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 -- The work's trust when the pot was deleted; it only goes down.
 trust TEXT NOT NULL DEFAULT 'external' CHECK(trust IN ('clean','external')),
 title TEXT NOT NULL CHECK(length(title) BETWEEN 1 AND 200),
 -- What the pot was called, for the cards the work's calls make.
 deleted_pot_name TEXT NOT NULL CHECK(length(deleted_pot_name) BETWEEN 1 AND 400),
 created_at INTEGER NOT NULL
);
CREATE INDEX pot_work_tombstones_owner ON pot_work_tombstones(owner_user, created_at);

-- Approval cards and grants of a tombstoned work have no pot: their pot is
-- NULL and their work session names the work. The tables are rebuilt to allow
-- it.
DROP VIEW effect_approval_states;
CREATE TABLE effect_approvals_next (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT REFERENCES pots(id) ON DELETE CASCADE,
 -- A work session's call; NULL for the pot's own session.
 session_id TEXT,
 op TEXT NOT NULL CHECK(length(op) BETWEEN 1 AND 100),
 args_digest TEXT NOT NULL CHECK(length(args_digest)=64),
 args_preview TEXT NOT NULL CHECK(length(args_preview)<=4000),
 args_json TEXT NOT NULL CHECK(length(args_json)<=262144),
 target TEXT NOT NULL CHECK(length(target) BETWEEN 1 AND 600),
 effect_class TEXT NOT NULL CHECK(effect_class IN
  ('read','internal','reversible_effect','irreversible_or_outbound','raw_page_access')),
 trust TEXT NOT NULL CHECK(trust IN ('clean','external')),
 origin TEXT NOT NULL CHECK(origin IN ('user','pot','event','self','system','unknown')),
 user_asked INTEGER NOT NULL DEFAULT 0 CHECK(user_asked IN (0,1)),
 causal_root TEXT,
 depth INTEGER NOT NULL DEFAULT 0 CHECK(depth>=0),
 pot_revision INTEGER NOT NULL,
 state TEXT NOT NULL DEFAULT 'pending'
  CHECK(state IN ('pending','allowed_once','allowed_for','denied','used')),
 grant_id TEXT,
 deny_reason TEXT CHECK(deny_reason IS NULL OR length(deny_reason)<=2000),
 created_at INTEGER NOT NULL,
 answered_at INTEGER,
 used_at INTEGER,
 reason TEXT CHECK(reason IS NULL OR length(reason) BETWEEN 1 AND 500),
 keeps_browser_logins INTEGER NOT NULL DEFAULT 0 CHECK(keeps_browser_logins IN (0,1)),
 CHECK(deny_reason IS NULL OR state='denied'),
 CHECK(answered_at IS NULL OR state!='pending'),
 CHECK(used_at IS NULL OR state='used'),
 CHECK(pot_id IS NOT NULL OR session_id IS NOT NULL)
);
INSERT INTO effect_approvals_next(id,owner_user,pot_id,session_id,op,args_digest,args_preview,
  args_json,target,effect_class,trust,origin,user_asked,causal_root,depth,pot_revision,state,
  grant_id,deny_reason,created_at,answered_at,used_at,reason,keeps_browser_logins)
 SELECT id,owner_user,pot_id,session_id,op,args_digest,args_preview,
  args_json,target,effect_class,trust,origin,user_asked,causal_root,depth,pot_revision,state,
  grant_id,deny_reason,created_at,answered_at,used_at,reason,keeps_browser_logins
 FROM effect_approvals ORDER BY rowid;
DROP TABLE effect_approvals;
ALTER TABLE effect_approvals_next RENAME TO effect_approvals;
CREATE INDEX effect_approvals_owner ON effect_approvals(owner_user, state, created_at DESC);
CREATE INDEX effect_approvals_pot ON effect_approvals(pot_id, state);
CREATE INDEX effect_approvals_session ON effect_approvals(session_id) WHERE pot_id IS NULL;

CREATE TABLE effect_grants_next (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT REFERENCES pots(id) ON DELETE CASCADE,
 scope_kind TEXT NOT NULL CHECK(scope_kind IN ('pot','work_session')),
 scope_id TEXT NOT NULL,
 effect_class TEXT NOT NULL CHECK(effect_class IN
  ('read','internal','reversible_effect','irreversible_or_outbound','raw_page_access')),
 target TEXT NOT NULL CHECK(length(target) BETWEEN 1 AND 600),
 pot_revision INTEGER NOT NULL,
 approval_id TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 expires_at INTEGER NOT NULL,
 reason TEXT CHECK(reason IS NULL OR length(reason) BETWEEN 1 AND 500),
 CHECK(expires_at>created_at),
 CHECK(pot_id IS NOT NULL OR scope_kind='work_session')
);
INSERT INTO effect_grants_next(id,owner_user,pot_id,scope_kind,scope_id,effect_class,target,
  pot_revision,approval_id,created_at,expires_at,reason)
 SELECT id,owner_user,pot_id,scope_kind,scope_id,effect_class,target,
  pot_revision,approval_id,created_at,expires_at,reason
 FROM effect_grants ORDER BY rowid;
DROP TABLE effect_grants;
ALTER TABLE effect_grants_next RENAME TO effect_grants;
CREATE INDEX effect_grants_pot ON effect_grants(pot_id, expires_at);
CREATE INDEX effect_grants_session ON effect_grants(scope_id) WHERE pot_id IS NULL;

-- A card of a pot's call ends when the pot's revision changes or after 24
-- hours; a card of a tombstoned work has no revision and ends after 24 hours.
CREATE VIEW effect_approval_states AS
 SELECT a.*, a.rowid AS approval_order, t.deleted_pot_name AS deleted_pot_name,
 CASE WHEN a.state IN ('pending','allowed_once','allowed_for') AND (
   (p.id IS NOT NULL AND a.pot_revision != p.revision)
   OR a.created_at <= CAST(unixepoch('subsec') * 1000 AS INTEGER) - 86400000
 ) THEN 'expired' ELSE a.state END AS effective_state
 FROM effect_approvals a
 LEFT JOIN pots p ON p.id=a.pot_id
 LEFT JOIN pot_work_tombstones t ON a.pot_id IS NULL AND t.session_id=a.session_id;
