-- Verification checks (P79, UI stage 7): the commands an owner declares for a
-- project, and the rounds in which a node ran them after a run ended
-- `succeeded`. Nothing here is derived from what a model said or from commands
-- an agent ran: a round records only what the node's own run of the declared
-- commands returned.

-- The checks an account declares for a project: each account has its own, and a
-- session's rounds use only those of the session's owner. The row stays when
-- the owner clears them (an empty list), so `revision` only ever goes up and a
-- stale edit is refused.
CREATE TABLE workspace_checks (
 workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
 owner_user TEXT NOT NULL CHECK(length(owner_user)>0),
 revision INTEGER NOT NULL DEFAULT 1 CHECK(typeof(revision)='integer' AND revision>=1),
 timeout_seconds INTEGER NOT NULL DEFAULT 600
  CHECK(typeof(timeout_seconds)='integer' AND timeout_seconds BETWEEN 10 AND 3600),
 checks_json TEXT NOT NULL DEFAULT '[]'
  CHECK(json_valid(checks_json) AND json_type(checks_json)='array' AND json_array_length(checks_json)<=10),
 updated_at INTEGER NOT NULL,
 PRIMARY KEY(workspace_id, owner_user)
);

-- One round of checks for one run of a session. `run_id` is the node's run;
-- `seq` numbers the rounds of that run from 1, so a rerun and a late result
-- each have an identity of their own. The outcome of a run is the outcome of
-- its newest round; a result is stored against its own round only.
CREATE TABLE run_check_rounds (
 id TEXT PRIMARY KEY,
 session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
 run_id TEXT NOT NULL,
 seq INTEGER NOT NULL CHECK(typeof(seq)='integer' AND seq>=1),
 trigger TEXT NOT NULL CHECK(trigger IN ('run_ended','again')),
 outcome TEXT NOT NULL CHECK(outcome IN ('checking','verified','checksFailed','unverified','unknown')),
 -- Why a round is `unknown` or `unverified` (short codes, never node text).
 reason TEXT CHECK(reason IS NULL OR length(reason)<=40),
 settings_revision INTEGER NOT NULL,
 timeout_seconds INTEGER NOT NULL CHECK(timeout_seconds BETWEEN 10 AND 3600),
 -- The checks as declared when the round started.
 checks_json TEXT NOT NULL CHECK(json_valid(checks_json) AND json_type(checks_json)='array'),
 -- What the node returned, per check, once the round ended.
 results_json TEXT CHECK(results_json IS NULL OR (json_valid(results_json) AND json_type(results_json)='array')),
 started_at INTEGER NOT NULL,
 -- A `checking` round that is still open after this is `unknown`.
 deadline_at INTEGER NOT NULL,
 finished_at INTEGER,
 UNIQUE(session_id, run_id, seq)
);
-- A run's automatic round is made once.
CREATE UNIQUE INDEX run_check_rounds_run_ended ON run_check_rounds(session_id, run_id) WHERE trigger='run_ended';
CREATE INDEX run_check_rounds_session ON run_check_rounds(session_id, started_at DESC);
CREATE INDEX run_check_rounds_open ON run_check_rounds(deadline_at) WHERE outcome='checking';
