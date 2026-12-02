-- Trust levels, effect classes and the gate (plans/security.md, Step 3; P29,
-- P40, P41, P42). Applied after the pot schema to every database, new or
-- from schema 1121/1122. A level that is not recorded is external: unknown
-- provenance is not clean. Only a new pot starts with a clean context.

-- The pot's trust preset and outbound allowlist (P41, step 6).
ALTER TABLE pot_permissions ADD COLUMN trust_preset TEXT NOT NULL DEFAULT 'standard'
 CHECK(trust_preset IN ('strict','standard','trusted'));
CREATE TABLE pot_outbound_allowlist (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 -- An https:// URL prefix the pot may reach at external trust.
 entry TEXT NOT NULL CHECK(length(entry) BETWEEN 9 AND 512),
 PRIMARY KEY(pot_id, entry)
);

-- The trust of the pot's long-lived session context: external once
-- external input is admitted, until the user resets it.
ALTER TABLE pot_runtime ADD COLUMN context_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(context_trust IN ('clean','external'));
ALTER TABLE pot_runtime ADD COLUMN context_external_since INTEGER;
-- When the current context started: the pot's creation or the last reset.
ALTER TABLE pot_runtime ADD COLUMN context_started_at INTEGER;

-- Each run's typed origin and its input's trust, set when the wake is
-- queued; the context's trust once the wake was admitted into it.
ALTER TABLE pot_wakes ADD COLUMN origin TEXT NOT NULL DEFAULT 'unknown'
 CHECK(origin IN ('user','pot','event','self','system','unknown'));
ALTER TABLE pot_wakes ADD COLUMN input_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(input_trust IN ('clean','external'));
ALTER TABLE pot_wakes ADD COLUMN run_trust TEXT
 CHECK(run_trust IS NULL OR run_trust IN ('clean','external'));

-- A pot's message records its sender's trust when sent (P42); NULL for the
-- user's and the Gateway's messages.
ALTER TABLE messages ADD COLUMN sender_trust TEXT
 CHECK(sender_trust IS NULL OR sender_trust IN ('clean','external'));

-- Derivatives keep the lowest trust of what wrote them.
ALTER TABLE pot_reminders ADD COLUMN trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external'));
ALTER TABLE pot_memory ADD COLUMN trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external'));
ALTER TABLE obs_observations ADD COLUMN trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external'));
-- Work opened or instructed from an external context is external, and so is
-- work that read external content; the Node enforces it (step 3, part 2).
ALTER TABLE pot_works ADD COLUMN trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external'));
ALTER TABLE pot_work_instructions ADD COLUMN trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external'));
-- The context a card came from: a handover, a model approval or a budget
-- request from an external context is marked so (P42).
ALTER TABLE pot_handovers ADD COLUMN context_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(context_trust IN ('clean','external'));
ALTER TABLE model_approvals ADD COLUMN context_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(context_trust IN ('clean','external'));
ALTER TABLE budget_requests ADD COLUMN context_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(context_trust IN ('clean','external'));
-- A schedule or calendar proposal a pot's own session made: its
-- confirmation card is the gate's approval and shows the pot's trust (P42).
-- NULL: no pot made it.
ALTER TABLE schedule_proposals ADD COLUMN context_trust TEXT
 CHECK(context_trust IN ('clean','external'));
ALTER TABLE calendar_proposals ADD COLUMN context_trust TEXT
 CHECK(context_trust IN ('clean','external'));

-- An approval card the gate made for one exact effect. "Allow once" covers
-- exactly that call; it ends when used, when the pot's revision changes, or
-- after 24 hours. "Allow for" also grants a time-limited scope.
CREATE TABLE effect_approvals (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 -- A work session's call; NULL for the pot's own session.
 session_id TEXT,
 -- The operation or tool, a digest of its exact arguments, and its target.
 op TEXT NOT NULL CHECK(length(op) BETWEEN 1 AND 100),
 args_digest TEXT NOT NULL CHECK(length(args_digest)=64),
 args_preview TEXT NOT NULL CHECK(length(args_preview)<=4000),
 -- The exact arguments the digest covers, in canonical JSON: the card shows
 -- all of them, so the user never allows what they could not see.
 args_json TEXT NOT NULL CHECK(length(args_json)<=262144),
 target TEXT NOT NULL CHECK(length(target) BETWEEN 1 AND 600),
 effect_class TEXT NOT NULL CHECK(effect_class IN
  ('read','internal','reversible_effect','irreversible_or_outbound','raw_page_access')),
 trust TEXT NOT NULL CHECK(trust IN ('clean','external')),
 origin TEXT NOT NULL CHECK(origin IN ('user','pot','event','self','system','unknown')),
 -- A user-origin run asked for this in its message.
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
 CHECK(deny_reason IS NULL OR state='denied'),
 CHECK(answered_at IS NULL OR state!='pending'),
 CHECK(used_at IS NULL OR state='used')
);
CREATE INDEX effect_approvals_owner ON effect_approvals(owner_user, state, created_at DESC);
CREATE INDEX effect_approvals_pot ON effect_approvals(pot_id, state);
CREATE VIEW effect_approval_states AS
 SELECT a.*, a.rowid AS approval_order,
 CASE WHEN a.state IN ('pending','allowed_once','allowed_for') AND (
   a.pot_revision != p.revision
   OR a.created_at <= CAST(unixepoch('subsec') * 1000 AS INTEGER) - 86400000
 ) THEN 'expired' ELSE a.state END AS effective_state
 FROM effect_approvals a JOIN pots p ON p.id=a.pot_id;
-- A time-limited grant from an "allow for" answer: calls of one effect class
-- toward one target, in one work session or the pot's own session. It ends
-- at its expiry or when the pot's revision changes.
CREATE TABLE effect_grants (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 scope_kind TEXT NOT NULL CHECK(scope_kind IN ('pot','work_session')),
 scope_id TEXT NOT NULL,
 effect_class TEXT NOT NULL CHECK(effect_class IN
  ('read','internal','reversible_effect','irreversible_or_outbound','raw_page_access')),
 target TEXT NOT NULL CHECK(length(target) BETWEEN 1 AND 600),
 pot_revision INTEGER NOT NULL,
 approval_id TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 expires_at INTEGER NOT NULL,
 CHECK(expires_at>created_at)
);
CREATE INDEX effect_grants_pot ON effect_grants(pot_id, expires_at);

-- Sessions a pot left behind when the user reset its trust: readable, never
-- in the model's context again, deleted with the pot.
CREATE TABLE pot_past_sessions (
 session_id TEXT PRIMARY KEY,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 ended_at INTEGER NOT NULL
);
CREATE INDEX pot_past_sessions_pot ON pot_past_sessions(pot_id);

-- Activity gains the gate's kinds and each row's run origin and trust.
CREATE TABLE pot_activity_next (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT REFERENCES pots(id) ON DELETE SET NULL,
 pot_name TEXT NOT NULL,
 pot_avatar_color INTEGER NOT NULL,
 at INTEGER NOT NULL,
 kind TEXT NOT NULL CHECK(kind IN (
  'created','updated','paused','resumed','archived','restored','deleted',
  'dm','group_message','assign','work_opened','work_instruction','file_read',
  'thinking_adjust','fallback','autonomy_changed','reminder_set','review',
  'handover_proposed','awaiting_confirm','awaiting_approval','approval_answered',
  'forwarded_to_user','budget_request','budget_exhausted','loop_guard',
  'refused','effect_approval','trust_reset','context_external')),
 counterpart_kind TEXT CHECK(counterpart_kind IS NULL OR counterpart_kind IN ('user','pot','work_session','workspace','system')),
 counterpart_id TEXT,
 summary TEXT NOT NULL CHECK(length(summary) BETWEEN 1 AND 400),
 refs_json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(refs_json)),
 causal_root TEXT,
 origin TEXT CHECK(origin IS NULL OR origin IN ('user','pot','event','self','system','unknown')),
 trust TEXT CHECK(trust IS NULL OR trust IN ('clean','external')),
 CHECK(counterpart_id IS NULL OR counterpart_kind IS NOT NULL)
);
INSERT INTO pot_activity_next(id,owner_user,pot_id,pot_name,pot_avatar_color,at,kind,
  counterpart_kind,counterpart_id,summary,refs_json,causal_root)
 SELECT id,owner_user,pot_id,pot_name,pot_avatar_color,at,kind,
  counterpart_kind,counterpart_id,summary,refs_json,causal_root
 FROM pot_activity ORDER BY rowid;
DROP TABLE pot_activity;
ALTER TABLE pot_activity_next RENAME TO pot_activity;
CREATE INDEX pot_activity_owner ON pot_activity(owner_user, at DESC);
CREATE INDEX pot_activity_pot ON pot_activity(pot_id, at DESC);
