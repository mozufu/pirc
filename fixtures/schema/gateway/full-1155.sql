-- A pirc schema fixture at schema version 1155 (pirc-migrations).
-- Load it with fixture::load; it is data for tests, not a backup.
CREATE TABLE workspaces (
  id TEXT PRIMARY KEY, host_id TEXT NOT NULL, display_name TEXT NOT NULL,
  canonical_path TEXT NOT NULL UNIQUE, defaults_json TEXT NOT NULL, created_at INTEGER NOT NULL,
  kind TEXT NOT NULL DEFAULT 'directory',
  -- The repository's normalized origin (pirc_protocol::normalize_origin), as the node reports it.
  repo TEXT
);
CREATE TABLE checkpoint_workspace_owners (
  workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id) ON DELETE CASCADE,
  owner_user TEXT
);
CREATE TABLE sessions (
  id TEXT PRIMARY KEY, workspace_id TEXT NOT NULL REFERENCES workspaces(id), pi_session_id TEXT,
  private_session_path TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  name_source TEXT NOT NULL DEFAULT 'user', runner_state TEXT NOT NULL DEFAULT 'stopped',
  runner_epoch INTEGER NOT NULL DEFAULT 0, partial_output_lost INTEGER NOT NULL DEFAULT 0,
  node_id TEXT, owner_user TEXT, pinned_at INTEGER, settled_at INTEGER,
  -- Unread: the agent finished something (activity_at) after the user last read it (read_at).
  activity_at INTEGER, read_at INTEGER,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
);
CREATE TABLE commands (
  id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id), payload_hash TEXT NOT NULL,
  payload_json TEXT NOT NULL, status TEXT NOT NULL, result_json TEXT, error_text TEXT,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
);
CREATE TABLE leases (
  session_id TEXT PRIMARY KEY REFERENCES sessions(id), client_id TEXT NOT NULL,
  generation INTEGER NOT NULL, expires_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
  owner_user TEXT
, device_id TEXT);
CREATE TABLE session_deletions (
  session_id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, status TEXT NOT NULL, created_at INTEGER NOT NULL,
  -- Its workspace, so a workspace-wide cleanup also finds earlier session deletions.
  workspace_id TEXT
);
CREATE TABLE workspace_deletions (
  workspace_id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, status TEXT NOT NULL, created_at INTEGER NOT NULL
);
CREATE TABLE device_tokens (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, name TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL,
  -- After a rotation (devices.rs), the token it replaced works until the new
  -- one is first used or `previous_expires_at`, whichever comes first.
  previous_token_hash TEXT UNIQUE, previous_expires_at INTEGER
);
CREATE TABLE clients (
  owner_user TEXT NOT NULL, client_id TEXT NOT NULL, device_id TEXT,
  name TEXT CHECK(name IS NULL OR length(name) BETWEEN 1 AND 60),
  user_agent TEXT, last_seen_at INTEGER NOT NULL,
  PRIMARY KEY (owner_user, client_id)
);
CREATE TABLE session_actions (
  session_id TEXT NOT NULL, client_id TEXT NOT NULL, at INTEGER NOT NULL,
  PRIMARY KEY (session_id, client_id)
);
CREATE TABLE memory_entries (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, kind TEXT NOT NULL, content TEXT NOT NULL,
  status TEXT NOT NULL, revision INTEGER NOT NULL, origins_json TEXT NOT NULL,
  sources_json TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
  -- Creation provenance is immutable even when later revisions come from other chats.
  created_by_session TEXT
);
CREATE TABLE memory_log (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, owner_user TEXT NOT NULL, entry_id TEXT NOT NULL,
  revision INTEGER NOT NULL, op TEXT NOT NULL, content TEXT, origins_json TEXT NOT NULL,
  sources_json TEXT NOT NULL, actor TEXT NOT NULL, at INTEGER NOT NULL
);
CREATE TABLE memory_proposals (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, action TEXT NOT NULL, target_id TEXT,
  target_revision INTEGER, content TEXT, content_hash TEXT, quote TEXT NOT NULL,
  sources_json TEXT NOT NULL, session_id TEXT NOT NULL, status TEXT NOT NULL,
  created_at INTEGER NOT NULL, decided_at INTEGER
);
CREATE TABLE memory_tombstones (
  -- 'global' (Forget, session deletion) refuses the text from then on.
  owner_user TEXT NOT NULL, scope_id TEXT NOT NULL DEFAULT 'global', content_hash TEXT NOT NULL,
  forgotten_at INTEGER NOT NULL,
  PRIMARY KEY (owner_user, scope_id, content_hash)
);
CREATE TABLE memory_mirrors (
  node_id TEXT NOT NULL, ledger_key TEXT NOT NULL, watermark INTEGER NOT NULL,
  updated_at INTEGER NOT NULL, digest TEXT, PRIMARY KEY (node_id, ledger_key)
);
CREATE TABLE memory_records (
  node_id TEXT NOT NULL, ledger_key TEXT NOT NULL, id TEXT NOT NULL,
  content TEXT NOT NULL, relevance TEXT NOT NULL, recorded_at TEXT NOT NULL,
  git_json TEXT, source_ids_json TEXT NOT NULL, origins_json TEXT,
  node_session_id TEXT, session_id TEXT, workspace_id TEXT, owner_user TEXT,
  status TEXT NOT NULL,
  -- Its workspace's repo when recorded, so clones find each other's notes.
  repo TEXT,
  PRIMARY KEY (node_id, ledger_key, id)
);
CREATE TABLE schedules (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, workspace_id TEXT NOT NULL,
  title TEXT NOT NULL, prompt TEXT NOT NULL, cron TEXT, run_at INTEGER,
  timezone TEXT NOT NULL, model_json TEXT, thinking TEXT,
  status TEXT NOT NULL, next_run_at INTEGER, created_by_session TEXT,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
  -- Which runs push a notification.
  notify TEXT NOT NULL DEFAULT 'all'
, proposer_kind TEXT NOT NULL DEFAULT 'user'
 CHECK(proposer_kind IN ('user','pot')), proposer_pot TEXT, proposer_trust TEXT NOT NULL DEFAULT 'clean'
 CHECK(proposer_trust IN ('clean','external')));
CREATE TABLE schedule_runs (
  id TEXT PRIMARY KEY, schedule_id TEXT NOT NULL, owner_user TEXT NOT NULL,
  due_at INTEGER NOT NULL, status TEXT NOT NULL, session_id TEXT, result TEXT,
  started_at INTEGER, finished_at INTEGER, created_at INTEGER NOT NULL,
  -- What started the run (calendar/schema.sql); NULL when unknown.
  origin TEXT
);
CREATE TABLE schedule_proposals (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, session_id TEXT NOT NULL,
  schedule_id TEXT, spec_json TEXT NOT NULL, status TEXT NOT NULL,
  expires_at INTEGER NOT NULL, created_at INTEGER NOT NULL,
  -- What approving does: 'save' creates or changes (schedule_id), 'delete' deletes schedule_id.
  operation TEXT NOT NULL DEFAULT 'save'
, context_trust TEXT
 CHECK(context_trust IN ('clean','external')), proposer_pot TEXT);
CREATE TABLE push_subscriptions (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, endpoint TEXT NOT NULL UNIQUE,
  p256dh TEXT NOT NULL, auth TEXT NOT NULL, kind TEXT NOT NULL, name TEXT,
  device_id TEXT, created_at INTEGER NOT NULL, last_success_at INTEGER,
  failures INTEGER NOT NULL DEFAULT 0,
  -- Notification preferences (push/preferences.rs): a level per category,
  -- quiet hours (local HH:MM, may cross midnight), the target's time zone,
  -- what the lock screen shows and the local time of the daily summary.
  levels_json TEXT NOT NULL DEFAULT '{}',
  quiet_start TEXT, quiet_end TEXT,
  time_zone TEXT NOT NULL DEFAULT 'UTC',
  lock_screen TEXT NOT NULL DEFAULT 'title' CHECK(lock_screen IN ('hidden','title','full')),
  digest_at TEXT NOT NULL DEFAULT '18:00',
  revision INTEGER NOT NULL DEFAULT 1,
  -- Summary moments (digest time, end of quiet hours) up to here are handled.
  summary_mark INTEGER NOT NULL DEFAULT 0,
  -- 1: a change ended quiet hours, so a summary is due at the next tick.
  summary_now INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE push_digest_items (
  id INTEGER PRIMARY KEY,
  subscription_id TEXT NOT NULL REFERENCES push_subscriptions(id) ON DELETE CASCADE,
  category TEXT NOT NULL, title TEXT NOT NULL, created_at INTEGER NOT NULL
);
CREATE TABLE workspace_capabilities (
  workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id), policy_json TEXT NOT NULL
);
CREATE TABLE workspace_removals (
  workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id) ON DELETE CASCADE,
  owner_user TEXT NOT NULL, removed_at INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'removed' CHECK(status IN ('checking','removed')),
  token TEXT NOT NULL DEFAULT ''
);
CREATE TABLE assistant_node (singleton INTEGER PRIMARY KEY CHECK(singleton = 1), node_id TEXT NOT NULL);
CREATE TABLE images (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL,
  mime_type TEXT NOT NULL CHECK(mime_type IN ('image/png','image/jpeg','image/webp')),
  bytes BLOB NOT NULL, created_at INTEGER NOT NULL
, role TEXT NOT NULL DEFAULT 'avatar'
 CHECK(role IN ('avatar','original','thumbnail')));
CREATE TABLE user_profiles (
  owner_user TEXT PRIMARY KEY,
  display_name TEXT NOT NULL CHECK(length(display_name) BETWEEN 1 AND 60),
  avatar_color INTEGER NOT NULL DEFAULT 1 CHECK(avatar_color BETWEEN 1 AND 5),
  avatar_image TEXT REFERENCES images(id) ON DELETE SET NULL,
  revision INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL
, avatar_custom_color TEXT
 CHECK(avatar_custom_color IS NULL
  OR avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]'));
CREATE TABLE calendar_events (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, creation_key TEXT NOT NULL,
  creation_hash TEXT NOT NULL, spec_json TEXT NOT NULL, revision INTEGER NOT NULL,
  end_before TEXT, deleted INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
  UNIQUE(owner_user, creation_key)
);
CREATE TABLE calendar_exceptions (
  event_id TEXT NOT NULL REFERENCES calendar_events(id) ON DELETE CASCADE,
  original_start TEXT NOT NULL, spec_json TEXT, cancelled INTEGER NOT NULL,
  PRIMARY KEY(event_id, original_start)
);
CREATE TABLE calendar_permissions (
  owner_user TEXT PRIMARY KEY, allow_read INTEGER NOT NULL DEFAULT 0,
  allow_propose INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE calendar_proposals (
  id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, session_id TEXT NOT NULL,
  event_id TEXT, expected_revision INTEGER, operation TEXT NOT NULL,
  spec_json TEXT, scope TEXT NOT NULL DEFAULT 'series', occurrence TEXT,
  request_hash TEXT NOT NULL,
  status TEXT NOT NULL, expires_at INTEGER NOT NULL, created_at INTEGER NOT NULL,
  decision TEXT, applied_event_id TEXT, result_json TEXT
, context_trust TEXT
 CHECK(context_trust IN ('clean','external')));
CREATE TABLE calendar_reminder_deliveries (
  event_id TEXT NOT NULL REFERENCES calendar_events(id) ON DELETE CASCADE,
  occurrence_key TEXT NOT NULL, reminder_minutes INTEGER NOT NULL,
  status TEXT NOT NULL, created_at INTEGER NOT NULL,
  PRIMARY KEY(event_id, occurrence_key, reminder_minutes)
);
CREATE TABLE conversation_submissions (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL, node_id TEXT NOT NULL, local_workspace_id TEXT NOT NULL,
 session_id TEXT NOT NULL UNIQUE, node_operation_id TEXT NOT NULL UNIQUE,
 command_id TEXT NOT NULL UNIQUE, submission_hash TEXT NOT NULL,
 payload_json TEXT CHECK(payload_json IS NULL OR json_valid(payload_json)),
 state TEXT NOT NULL CHECK(state IN ('preparing','cancelled')),
 created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
 -- Staged attachment deadline and expiry (attachments.sql).
 attachments_expires_at INTEGER, attachments_expired_at INTEGER,
 PRIMARY KEY(owner_user,operation_id),
 CHECK((state='preparing' AND payload_json IS NOT NULL) OR (state='cancelled' AND payload_json IS NULL))
);
CREATE TABLE conversation_submission_attachments (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL, attachment_id TEXT NOT NULL,
 byte_size INTEGER NOT NULL CHECK(byte_size>0), sha256 TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id,attachment_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id)
);
CREATE TABLE conversation_submission_cleanup (
 session_id TEXT PRIMARY KEY, owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 attachment_ids_json TEXT NOT NULL CHECK(json_valid(attachment_ids_json)),
 created_at INTEGER NOT NULL, last_attempt_at INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE conversation_submission_acceptances (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 phase TEXT NOT NULL CHECK(phase IN ('accepted','ready','cancelled')),
 accepted_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
 model_json TEXT CHECK(model_json IS NULL OR json_valid(model_json)), thinking TEXT,
 node_session_id TEXT, upload_ids_json TEXT NOT NULL DEFAULT '[]' CHECK(json_valid(upload_ids_json)),
 last_error_code TEXT,
 PRIMARY KEY(owner_user,operation_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id)
);
CREATE TABLE conversation_submission_dispatches (
 owner_user TEXT NOT NULL,operation_id TEXT NOT NULL,command_id TEXT NOT NULL UNIQUE,
 input_hash TEXT,
 state TEXT NOT NULL CHECK(state IN ('dispatched','accepted','rejected','outcome_unknown','stopping','stopped','cancelled')),
 outcome TEXT NOT NULL CHECK(outcome IN ('pending','admitted','not_admitted','outcome_unknown')),
 stop_requested INTEGER NOT NULL DEFAULT 0 CHECK(stop_requested IN (0,1)),
 stop_confirmed INTEGER NOT NULL DEFAULT 0 CHECK(stop_confirmed IN (0,1)),
 admitted_at INTEGER, last_error_code TEXT,
 created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id),
 CHECK(stop_confirmed<=stop_requested)
);
CREATE TABLE conversation_submission_remote_cleanup (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL UNIQUE, node_id TEXT NOT NULL,
 node_operation_id TEXT NOT NULL, local_workspace_id TEXT NOT NULL,
 submission_hash TEXT NOT NULL, expected_node_session_id TEXT,
 created_at INTEGER NOT NULL, last_attempt_at INTEGER NOT NULL DEFAULT 0,
 last_error_code TEXT,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE conversation_submission_stop_controls (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 client_id TEXT NOT NULL, generation INTEGER NOT NULL CHECK(generation>0),
 expires_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id)
);
CREATE TABLE conversation_submission_pending_stops (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 node_id TEXT NOT NULL, node_operation_id TEXT NOT NULL,
 local_workspace_id TEXT NOT NULL, submission_hash TEXT NOT NULL,
 created_at INTEGER NOT NULL, last_attempt_at INTEGER NOT NULL DEFAULT 0,
 PRIMARY KEY(owner_user,operation_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id)
);
CREATE TABLE conversation_submission_retry_attempts (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL, retry_id TEXT NOT NULL,
 command_id TEXT NOT NULL UNIQUE, previous_command_id TEXT NOT NULL,
 attempt_number INTEGER NOT NULL CHECK(attempt_number>0),
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id,retry_id),
 UNIQUE(owner_user,operation_id,attempt_number),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id),
 CHECK(command_id!=previous_command_id)
);
CREATE TABLE conversation_submission_retry_retirements (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL, retry_id TEXT NOT NULL,
 previous_command_id TEXT NOT NULL, retired_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id,retry_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id)
);
CREATE TABLE conversation_bindings (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 membership_revision INTEGER NOT NULL DEFAULT 1 CHECK(typeof(membership_revision)='integer' AND membership_revision BETWEEN 1 AND 9007199254740991),
 legacy_workspace_id TEXT NOT NULL REFERENCES workspaces(id),
 generation INTEGER NOT NULL DEFAULT 1 CHECK(typeof(generation)='integer' AND generation BETWEEN 1 AND 9007199254740991),
 execution_workspace_id TEXT NOT NULL REFERENCES workspaces(id),
 node_id TEXT,
 mode_id TEXT NOT NULL
);
CREATE TABLE binding_catalog_state (id INTEGER PRIMARY KEY CHECK(id=1), initialized INTEGER NOT NULL CHECK(initialized IN (0,1)));
CREATE TABLE mode_policy_versions (
 mode_id TEXT NOT NULL, revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision BETWEEN 1 AND 9007199254740991),
 mode_json TEXT CHECK(mode_json IS NULL OR json_valid(mode_json)),
 PRIMARY KEY(mode_id,revision)
);
CREATE TABLE workspace_policy_versions (
 workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
 revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision BETWEEN 1 AND 9007199254740991),
 policy_json TEXT NOT NULL CHECK(json_valid(policy_json)),
 PRIMARY KEY(workspace_id,revision)
);
CREATE TABLE conversation_project_memberships (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 revision INTEGER NOT NULL DEFAULT 1 CHECK(typeof(revision)='integer' AND revision BETWEEN 1 AND 9007199254740991),
 source_workspace_id TEXT NOT NULL REFERENCES workspaces(id),
 project_workspace_id TEXT REFERENCES workspaces(id),
 resolution TEXT NOT NULL CHECK(resolution IN ('unresolved','none','member','mode_unavailable')),
 CHECK(resolution!='member' OR project_workspace_id IS NOT NULL),
 CHECK(resolution!='none' OR project_workspace_id IS NULL)
);
CREATE TABLE memory_version_contexts (
 log_seq INTEGER PRIMARY KEY REFERENCES memory_log(seq) ON DELETE CASCADE,
 origin_json TEXT NOT NULL CHECK(json_valid(origin_json) AND COALESCE(json_extract(origin_json,'$.version')=1,0))
);
CREATE TABLE memory_proposal_contexts (
 proposal_id TEXT PRIMARY KEY REFERENCES memory_proposals(id) ON DELETE CASCADE,
 origin_json TEXT NOT NULL CHECK(json_valid(origin_json) AND COALESCE(json_extract(origin_json,'$.version')=1,0))
);
CREATE TABLE command_environments (
 command_id TEXT PRIMARY KEY REFERENCES commands(id) ON DELETE CASCADE,
 binding_json TEXT NOT NULL CHECK(json_valid(binding_json) AND COALESCE(json_extract(binding_json,'$.version')=1,0))
);
CREATE TABLE conversation_transition_previews (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
 target_workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
 intent_hash TEXT NOT NULL,
 plan_hash TEXT NOT NULL,
 plan_json TEXT NOT NULL CHECK(json_valid(plan_json)),
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE conversation_node_fences (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 intent_digest TEXT NOT NULL,
 state TEXT NOT NULL CHECK(state IN ('fenced','installed','released','deleted')),
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE conversation_transition_acceptances (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 intent_hash TEXT NOT NULL,
 frozen_json TEXT,
 state TEXT NOT NULL CHECK(state IN ('accepted','outcome_unknown','node_fenced','installed','released','deleted')),
 created_at INTEGER NOT NULL,
 CHECK((state='deleted' AND frozen_json IS NULL) OR (state!='deleted' AND frozen_json IS NOT NULL)),
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE conversation_transition_progress (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 receipt_json TEXT NOT NULL CHECK(json_valid(receipt_json)),
 updated_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE conversation_operation_authorities (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 revision INTEGER NOT NULL CHECK(revision>=1),
 token TEXT NOT NULL CHECK(length(token)=64),
 deadline_at INTEGER NOT NULL,
 issued_at INTEGER NOT NULL,
 revoked_at INTEGER,
 PRIMARY KEY(owner_user,operation_id,revision),
 CHECK(deadline_at>issued_at)
);
CREATE TABLE conversation_authority_clock (
 id INTEGER PRIMARY KEY CHECK(id=1),
 max_seen_at INTEGER NOT NULL
);
CREATE TABLE conversation_transition_cancellations (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 client_id TEXT NOT NULL,
 requested_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE conversation_submission_reconcile_attempts (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL, attempted_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id)
);
CREATE TABLE conversation_submission_voids (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL, command_id TEXT NOT NULL UNIQUE,
 input_hash TEXT NOT NULL,
 requested_at INTEGER NOT NULL, last_attempt_at INTEGER,
 -- NULL until the Node answers: 'voided' (never admitted, never will be) or
 -- 'admission' (it holds an admission or rejection receipt instead).
 result TEXT CHECK(result IN ('voided','admission')),
 answered_at INTEGER,
 PRIMARY KEY(owner_user,operation_id,command_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_submissions(owner_user,operation_id),
 CHECK((result IS NULL)=(answered_at IS NULL))
);
CREATE TABLE conversation_transition_voids (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL, session_id TEXT NOT NULL,
 node_id TEXT NOT NULL, plan_hash TEXT NOT NULL,
 requested_at INTEGER NOT NULL, last_attempt_at INTEGER,
 -- NULL until the Node answers: 'voided' (never created, never will be). When the
 -- Node holds the fence instead, nothing is recorded here: the fence is adopted.
 result TEXT CHECK(result IN ('voided')),
 answer_json TEXT CHECK(answer_json IS NULL OR json_valid(answer_json)),
 answered_at INTEGER,
 PRIMARY KEY(owner_user,operation_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES conversation_transition_acceptances(owner_user,operation_id),
 CHECK((result IS NULL)=(answered_at IS NULL) AND (result IS NULL)=(answer_json IS NULL))
);
CREATE TABLE usage_events (
 id INTEGER PRIMARY KEY,
 at INTEGER NOT NULL,
 -- NULL when the Node session is unknown to the Gateway.
 owner_user TEXT,
 session_id TEXT,
 node_id TEXT NOT NULL,
 node_session TEXT NOT NULL,
 actor_kind TEXT NOT NULL CHECK(actor_kind IN ('user','schedule','delegation','pot','system')),
 actor_id TEXT,
 causal_root TEXT,
 purpose TEXT,
 provider TEXT NOT NULL,
 model TEXT NOT NULL,
 auth_kind TEXT NOT NULL CHECK(auth_kind IN ('api_key','subscription','keyless')),
 -- The subscription plan's name, for subscription requests.
 plan TEXT,
 input_tokens INTEGER NOT NULL CHECK(input_tokens>=0),
 output_tokens INTEGER NOT NULL CHECK(output_tokens>=0),
 cache_read_tokens INTEGER NOT NULL CHECK(cache_read_tokens>=0),
 cache_write_tokens INTEGER NOT NULL CHECK(cache_write_tokens>=0),
 -- Billed API cost; NULL for subscriptions and unpriced models.
 cost_micros INTEGER CHECK(cost_micros IS NULL OR cost_micros>=0),
 -- The same tokens at public API prices; NULL when unpriced.
 api_equiv_micros INTEGER CHECK(api_equiv_micros IS NULL OR api_equiv_micros>=0),
 pricing_revision TEXT,
 outcome TEXT NOT NULL CHECK(outcome IN ('ok','error','aborted')), estimated INTEGER NOT NULL DEFAULT 0
  CHECK(estimated IN (0,1)), requests INTEGER NOT NULL DEFAULT 1
  CHECK(requests>=1),
 CHECK(auth_kind!='subscription' OR (cost_micros IS NULL AND plan IS NOT NULL))
);
CREATE TABLE budget_reservations (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT NOT NULL,
 node_id TEXT NOT NULL,
 node_session TEXT NOT NULL,
 month_start INTEGER NOT NULL,
 month_end INTEGER NOT NULL,
 day_start INTEGER NOT NULL,
 day_end INTEGER NOT NULL,
 -- The reserved upper bound, in micro-US-dollars and tokens.
 money_micros INTEGER NOT NULL CHECK(money_micros>=0),
 tokens INTEGER NOT NULL CHECK(tokens>=0),
 -- Dollars per million tokens, at the accepted pricing revision.
 input_price REAL NOT NULL CHECK(input_price>=0),
 output_price REAL NOT NULL CHECK(output_price>=0),
 cache_read_price REAL NOT NULL CHECK(cache_read_price>=0),
 cache_write_price REAL NOT NULL CHECK(cache_write_price>=0),
 pricing_revision TEXT NOT NULL,
 state TEXT NOT NULL DEFAULT 'held' CHECK(state IN ('held','settled','charged')),
 actual_money_micros INTEGER CHECK(actual_money_micros IS NULL OR actual_money_micros>=0),
 actual_tokens INTEGER CHECK(actual_tokens IS NULL OR actual_tokens>=0),
 created_at INTEGER NOT NULL,
 settled_at INTEGER,
 CHECK(state='held' OR settled_at IS NOT NULL)
);
CREATE TABLE pots (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 40),
 personality TEXT NOT NULL DEFAULT '' CHECK(length(personality)<=8000),
 intro TEXT NOT NULL DEFAULT '' CHECK(length(intro)<=200),
 work_description TEXT NOT NULL DEFAULT '' CHECK(length(work_description)<=8000),
 state TEXT NOT NULL DEFAULT 'active' CHECK(state IN ('active','paused','archived')),
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL, combination_confirmed_revision INTEGER
 CHECK(combination_confirmed_revision IS NULL OR combination_confirmed_revision>0), avatar_kind TEXT NOT NULL DEFAULT 'creature'
 CHECK(avatar_kind IN ('creature','color','image')), avatar_swatch INTEGER DEFAULT 1
 CHECK(avatar_swatch IS NULL OR avatar_swatch BETWEEN 1 AND 8), avatar_shape TEXT DEFAULT 'blob'
 CHECK(avatar_shape IS NULL OR avatar_shape IN ('random','blob','circle','round','pill','cloud','flower','scallop','star4','hexagon','triangle','drop','tilt','pot','pudding','slime','ghost','sprout','apple','gummy','cat')), avatar_seed INTEGER
 CHECK(avatar_seed IS NULL OR avatar_seed BETWEEN 0 AND 4294967295), avatar_image_original TEXT REFERENCES images(id), avatar_image_thumbnail TEXT REFERENCES images(id), avatar_image_center_x REAL
 CHECK(avatar_image_center_x IS NULL OR avatar_image_center_x BETWEEN 0 AND 1), avatar_image_center_y REAL
 CHECK(avatar_image_center_y IS NULL OR avatar_image_center_y BETWEEN 0 AND 1), avatar_image_scale REAL
 CHECK(avatar_image_scale IS NULL OR avatar_image_scale BETWEEN 1 AND 3), avatar_image_brightness INTEGER
 CHECK(avatar_image_brightness IS NULL OR avatar_image_brightness BETWEEN -50 AND 50)
 CHECK(
  (avatar_kind='creature'
    AND avatar_swatch IS NOT NULL AND avatar_swatch BETWEEN 1 AND 8
    AND avatar_shape IS NOT NULL
    AND (avatar_shape='random')=(avatar_seed IS NOT NULL)
    AND avatar_image_original IS NULL AND avatar_image_thumbnail IS NULL
    AND avatar_image_center_x IS NULL AND avatar_image_center_y IS NULL
    AND avatar_image_scale IS NULL AND avatar_image_brightness IS NULL)
  OR (avatar_kind='color'
    AND avatar_swatch IS NOT NULL AND avatar_swatch BETWEEN 1 AND 5
    AND avatar_shape IS NULL AND avatar_seed IS NULL
    AND avatar_image_original IS NULL AND avatar_image_thumbnail IS NULL
    AND avatar_image_center_x IS NULL AND avatar_image_center_y IS NULL
    AND avatar_image_scale IS NULL AND avatar_image_brightness IS NULL)
  OR (avatar_kind='image'
    AND avatar_swatch IS NULL AND avatar_shape IS NULL AND avatar_seed IS NULL
    AND avatar_image_original IS NOT NULL AND avatar_image_thumbnail IS NOT NULL
    AND avatar_image_original<>avatar_image_thumbnail
    AND avatar_image_center_x IS NOT NULL AND avatar_image_center_y IS NOT NULL
    AND avatar_image_scale IS NOT NULL AND avatar_image_brightness IS NOT NULL)
 ), avatar_custom_color TEXT
 CHECK(avatar_custom_color IS NULL OR (avatar_kind<>'image'
  AND avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]')), answer_length TEXT NOT NULL DEFAULT 'short'
 CHECK(answer_length IN ('short','normal','detailed')),
 UNIQUE(id, owner_user)
);
CREATE TABLE pot_responsibilities (
 id TEXT PRIMARY KEY,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 title TEXT NOT NULL CHECK(length(title) BETWEEN 1 AND 200),
 detail TEXT NOT NULL DEFAULT '' CHECK(length(detail)<=2000),
 position INTEGER NOT NULL
);
CREATE TABLE pot_permissions (
 pot_id TEXT PRIMARY KEY REFERENCES pots(id) ON DELETE CASCADE,
 reach TEXT NOT NULL DEFAULT 'answer' CHECK(reach IN ('answer','observe','work')),
 dm_send TEXT NOT NULL DEFAULT 'all' CHECK(dm_send IN ('all','selected','off')),
 dm_receive TEXT NOT NULL DEFAULT 'all' CHECK(dm_receive IN ('all','selected','off')),
 max_concurrent_works INTEGER NOT NULL DEFAULT 1 CHECK(max_concurrent_works BETWEEN 0 AND 16),
 -- Either may be off (NULL), never both (the service enforces it).
 budget_money_month_micros INTEGER CHECK(budget_money_month_micros IS NULL OR budget_money_month_micros>=0),
 budget_tokens_day INTEGER CHECK(budget_tokens_day IS NULL OR budget_tokens_day>=0)
, trust_preset TEXT NOT NULL DEFAULT 'standard'
 CHECK(trust_preset IN ('strict','standard','trusted')), keep_browser_logins INTEGER NOT NULL DEFAULT 0
 CHECK(keep_browser_logins IN (0,1)));
CREATE TABLE pot_observe_scopes (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 kind TEXT NOT NULL CHECK(kind IN ('project','workspace','session','calendar','schedules')),
 ref TEXT NOT NULL DEFAULT '',
 lead INTEGER NOT NULL DEFAULT 0 CHECK(lead IN (0,1)),
 PRIMARY KEY(pot_id, kind, ref)
);
CREATE TABLE pot_dm_peers (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 peer_pot_id TEXT NOT NULL,
 direction TEXT NOT NULL CHECK(direction IN ('send','receive')),
 PRIMARY KEY(pot_id, peer_pot_id, direction),
 CHECK(peer_pot_id!=pot_id)
);
CREATE TABLE pot_work_locations (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 -- A project or a directory workspace the owner holds.
 workspace_id TEXT NOT NULL,
 access TEXT NOT NULL DEFAULT 'write' CHECK(access IN ('read','write')),
 PRIMARY KEY(pot_id, workspace_id)
);
CREATE TABLE pot_models (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 position INTEGER NOT NULL CHECK(position BETWEEN 0 AND 19),
 provider TEXT NOT NULL,
 model TEXT NOT NULL,
 PRIMARY KEY(pot_id, position)
);
CREATE TABLE pot_work_models (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 provider TEXT NOT NULL,
 model TEXT NOT NULL,
 mode TEXT NOT NULL CHECK(mode IN ('direct','ask')),
 PRIMARY KEY(pot_id, provider, model)
);
CREATE TABLE pot_settings (
 owner_user TEXT PRIMARY KEY,
 cap_money_month_micros INTEGER NOT NULL DEFAULT 0 CHECK(cap_money_month_micros>=0),
 cap_tokens_day INTEGER NOT NULL DEFAULT 0 CHECK(cap_tokens_day>=0),
 on_exhausted TEXT NOT NULL DEFAULT 'ask' CHECK(on_exhausted IN ('pause_all','ask')),
 activity_retention_days INTEGER NOT NULL DEFAULT 90 CHECK(activity_retention_days BETWEEN 1 AND 3650),
 -- Count subscription usage at API-equivalent prices in money caps (P20).
 count_subscription_money INTEGER NOT NULL DEFAULT 0 CHECK(count_subscription_money IN (0,1)),
 loop_depth INTEGER NOT NULL DEFAULT 4 CHECK(loop_depth BETWEEN 1 AND 16),
 loop_fanout INTEGER NOT NULL DEFAULT 4 CHECK(loop_fanout BETWEEN 1 AND 16),
 loop_no_progress_wakes INTEGER NOT NULL DEFAULT 12 CHECK(loop_no_progress_wakes BETWEEN 2 AND 1000),
 loop_no_progress_messages INTEGER NOT NULL DEFAULT 30 CHECK(loop_no_progress_messages BETWEEN 2 AND 10000),
 -- Rate ceilings: delivery waits while a pair or root is over them.
 loop_pair_messages_minute INTEGER NOT NULL DEFAULT 12 CHECK(loop_pair_messages_minute BETWEEN 1 AND 1000),
 loop_pair_messages_hour INTEGER NOT NULL DEFAULT 120 CHECK(loop_pair_messages_hour BETWEEN 1 AND 100000),
 loop_root_wakes_minute INTEGER NOT NULL DEFAULT 20 CHECK(loop_root_wakes_minute BETWEEN 1 AND 1000),
 handback_cooldown_s INTEGER NOT NULL DEFAULT 3600 CHECK(handback_cooldown_s BETWEEN 0 AND 604800),
 revision INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE pot_wakes (
 id TEXT PRIMARY KEY,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 owner_user TEXT NOT NULL,
 source TEXT NOT NULL CHECK(source IN ('user','group','dm','event','approval','handover','reminder','review','budget')),
 thread_id TEXT,
 causal_root TEXT,
 -- The root's first wake is depth 0; each pot message or work start adds one.
 depth INTEGER NOT NULL DEFAULT 0 CHECK(depth>=0),
 -- The pot whose message caused this wake, and that wake's id (fan-out).
 from_pot TEXT,
 caused_by TEXT,
 -- Structured purpose (target, action, source) for repeated-purpose detection.
 purpose_json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(purpose_json)),
 content TEXT NOT NULL CHECK(length(content) BETWEEN 1 AND 100000),
 details_json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(details_json)),
 state TEXT NOT NULL DEFAULT 'queued' CHECK(state IN ('queued','delivering','delivered','settled','failed')),
 attempts INTEGER NOT NULL DEFAULT 0,
 delivered_at INTEGER,
 settled_at INTEGER,
 reply TEXT,
 error TEXT,
 created_at INTEGER NOT NULL
, origin TEXT NOT NULL DEFAULT 'unknown'
 CHECK(origin IN ('user','pot','event','self','system','unknown')), input_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(input_trust IN ('clean','external')), run_trust TEXT
 CHECK(run_trust IS NULL OR run_trust IN ('clean','external')), replying_at INTEGER, expires_at INTEGER, refused INTEGER NOT NULL DEFAULT 0
 CHECK(refused IN (0,1)), stop_state TEXT
 CHECK(stop_state IS NULL OR stop_state IN ('stopping','stopped')), stop_requested_at INTEGER, stop_sent_at INTEGER, stop_acked_at INTEGER, reply_version INTEGER NOT NULL DEFAULT 1
 CHECK(reply_version>=1), phase TEXT GENERATED ALWAYS AS (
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
) VIRTUAL);
CREATE TABLE threads (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 kind TEXT NOT NULL CHECK(kind IN ('direct','group','pot_dm')),
 name TEXT NOT NULL DEFAULT '' CHECK(length(name)<=60),
 avatar_color INTEGER CHECK(avatar_color IS NULL OR avatar_color BETWEEN 1 AND 5),
 host_pot_id TEXT REFERENCES pots(id) ON DELETE SET NULL,
 project_id TEXT,
 -- The direct thread's pot, or a pot DM's two pots in order. Cleared when a
 -- pot is deleted: the thread stays, named, until the retention removes it.
 pot_a TEXT REFERENCES pots(id) ON DELETE SET NULL,
 pot_b TEXT REFERENCES pots(id) ON DELETE SET NULL,
 last_seq INTEGER NOT NULL DEFAULT 0,
 -- The user's read position and a group's edit revision.
 last_read_seq INTEGER NOT NULL DEFAULT 0,
 revision INTEGER NOT NULL DEFAULT 1,
 -- An uploaded picture (images.rs) instead of the colour.
 avatar_image TEXT,
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL, avatar_custom_color TEXT
 CHECK(avatar_custom_color IS NULL OR (avatar_color IS NOT NULL
  AND avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]')),
 CHECK(kind!='direct' OR pot_b IS NULL),
 CHECK(kind!='pot_dm' OR pot_a IS NULL OR pot_b IS NULL OR pot_a<pot_b),
 CHECK(kind!='group' OR (pot_a IS NULL AND pot_b IS NULL))
);
CREATE TABLE thread_members (
 thread_id TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 PRIMARY KEY(thread_id, pot_id)
);
CREATE TABLE messages (
 id TEXT PRIMARY KEY,
 thread_id TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
 seq INTEGER NOT NULL,
 author_kind TEXT NOT NULL CHECK(author_kind IN ('user','pot','system')),
 author_id TEXT,
 -- The author pot's name, kept once the pot is deleted.
 author_name TEXT,
 body TEXT NOT NULL CHECK(length(body) BETWEEN 1 AND 32768),
 mentions_json TEXT NOT NULL DEFAULT '[]' CHECK(json_valid(mentions_json)),
 all_mention INTEGER NOT NULL DEFAULT 0 CHECK(all_mention IN (0,1)),
 causal_root TEXT,
 created_at INTEGER NOT NULL,
 -- A Gateway card (approval, budget request, work): a typed system message.
 card_json TEXT CHECK(card_json IS NULL OR (json_valid(card_json) AND author_kind='system')), sender_trust TEXT
 CHECK(sender_trust IS NULL OR sender_trust IN ('clean','external')), wake_id TEXT REFERENCES pot_wakes(id) ON DELETE SET NULL, only_files INTEGER NOT NULL DEFAULT 0 CHECK(only_files IN (0,1)),
 UNIQUE(thread_id, seq),
 CHECK(all_mention=0 OR author_kind='user')
);
CREATE TABLE pot_works (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 session_id TEXT NOT NULL UNIQUE,
 workspace_id TEXT NOT NULL,
 title TEXT NOT NULL CHECK(length(title) BETWEEN 1 AND 200),
 provider TEXT NOT NULL,
 model TEXT NOT NULL,
 thinking TEXT,
 -- The root that started this work; its session's requests charge it.
 causal_root TEXT,
 -- taken_over: the user took it; the pot may no longer send into it.
 state TEXT NOT NULL DEFAULT 'open' CHECK(state IN ('open','taken_over')),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL
, trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external')));
CREATE TABLE pot_work_instructions (
 id TEXT PRIMARY KEY,
 work_id TEXT NOT NULL REFERENCES pot_works(id) ON DELETE CASCADE,
 -- The root of the wake that sent it (work keeps charging its start root).
 causal_root TEXT,
 body TEXT NOT NULL CHECK(length(body) BETWEEN 1 AND 32768),
 state TEXT NOT NULL CHECK(state IN ('sending','delivered','refused','uncertain')),
 error TEXT,
 created_at INTEGER NOT NULL
, trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external')), pot_revision INTEGER, provider TEXT, model TEXT, thinking TEXT, claimed_at INTEGER, claim_refusal TEXT, sender_pot_id TEXT);
CREATE TABLE pot_reminders (
 id TEXT PRIMARY KEY,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 owner_user TEXT NOT NULL,
 note TEXT NOT NULL CHECK(length(note) BETWEEN 1 AND 4000),
 due_at INTEGER NOT NULL,
 state TEXT NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','delivered')),
 wake_id TEXT,
 created_at INTEGER NOT NULL
, trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external')));
CREATE TABLE pot_session_settings (
 pot_id TEXT PRIMARY KEY REFERENCES pots(id) ON DELETE CASCADE,
 provider TEXT NOT NULL,
 model TEXT NOT NULL,
 thinking TEXT NOT NULL,
 updated_at INTEGER NOT NULL
);
CREATE TABLE budget_requests (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 window TEXT NOT NULL CHECK(window IN ('month','day')),
 amount_micros INTEGER CHECK(amount_micros IS NULL OR amount_micros>=0),
 tokens INTEGER CHECK(tokens IS NULL OR tokens>=0),
 reason TEXT NOT NULL DEFAULT '' CHECK(length(reason)<=2000),
 -- The causal root of the wake that asked; the answer continues it.
 causal_root TEXT,
 depth INTEGER NOT NULL DEFAULT 0 CHECK(depth>=0),
 state TEXT NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','approved','approved_amount','denied')),
 approved_amount_micros INTEGER CHECK(approved_amount_micros IS NULL OR approved_amount_micros>=0),
 approved_tokens INTEGER CHECK(approved_tokens IS NULL OR approved_tokens>=0),
 created_at INTEGER NOT NULL,
 answered_at INTEGER, context_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(context_trust IN ('clean','external')),
 CHECK((amount_micros IS NULL) != (tokens IS NULL)),
 CHECK(window!='month' OR (amount_micros IS NOT NULL AND amount_micros>0)),
 CHECK(window!='day' OR (tokens IS NOT NULL AND tokens>0)),
 CHECK(answered_at IS NULL OR state!='pending'),
 CHECK(state='pending' OR approved_amount_micros IS NOT NULL OR approved_tokens IS NOT NULL OR state='denied')
);
CREATE TABLE obs_events (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 source_kind TEXT NOT NULL CHECK(source_kind IN ('session','schedule_run','calendar')),
 source_ref TEXT NOT NULL,
 condition_key TEXT NOT NULL,
 occurrence_key TEXT NOT NULL,
 source_revision TEXT,
 created_at INTEGER NOT NULL,
 UNIQUE(owner_user, source_kind, source_ref, condition_key, occurrence_key)
);
CREATE TABLE obs_targets (
 event_id TEXT NOT NULL REFERENCES obs_events(id) ON DELETE CASCADE,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 lead INTEGER NOT NULL DEFAULT 0 CHECK(lead IN (0,1)),
 PRIMARY KEY(event_id, pot_id)
);
CREATE TABLE obs_observations (
 id TEXT PRIMARY KEY,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 event_id TEXT NOT NULL REFERENCES obs_events(id) ON DELETE CASCADE,
 note TEXT NOT NULL CHECK(length(note) BETWEEN 1 AND 4000),
 evidence_json TEXT NOT NULL DEFAULT '[]' CHECK(json_valid(evidence_json)),
 created_at INTEGER NOT NULL, trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external')),
 UNIQUE(pot_id, event_id)
);
CREATE TABLE obs_notifications (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 event_id TEXT NOT NULL REFERENCES obs_events(id) ON DELETE CASCADE,
 -- The lead pot that notified; NULL for a merged notification.
 issuer_pot_id TEXT REFERENCES pots(id) ON DELETE SET NULL,
 observation_ids_json TEXT NOT NULL DEFAULT '[]' CHECK(json_valid(observation_ids_json)),
 state TEXT NOT NULL DEFAULT 'open' CHECK(state IN ('open','read')),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL, deleted_noters_json TEXT
 CHECK(deleted_noters_json IS NULL OR json_valid(deleted_noters_json)),
 UNIQUE(owner_user, event_id)
);
CREATE TABLE obs_dispatches (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 event_id TEXT NOT NULL REFERENCES obs_events(id) ON DELETE CASCADE,
 purpose_key TEXT NOT NULL,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 work_id TEXT,
 state TEXT NOT NULL DEFAULT 'active' CHECK(state IN ('active','released')),
 created_at INTEGER NOT NULL
);
CREATE TABLE pot_handovers (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 from_pot_id TEXT REFERENCES pots(id) ON DELETE SET NULL,
 to_kind TEXT NOT NULL CHECK(to_kind IN ('pot','user')),
 to_pot_id TEXT REFERENCES pots(id) ON DELETE SET NULL,
 proposed_by TEXT NOT NULL CHECK(proposed_by IN ('user','pot')),
 reason TEXT NOT NULL DEFAULT '' CHECK(length(reason)<=2000),
 state TEXT NOT NULL DEFAULT 'proposed' CHECK(state IN ('proposed','applied','rejected')),
 revision INTEGER NOT NULL DEFAULT 1,
 created_at INTEGER NOT NULL,
 applied_at INTEGER
, context_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(context_trust IN ('clean','external')), thread_id TEXT REFERENCES threads(id) ON DELETE SET NULL, message_id TEXT REFERENCES messages(id) ON DELETE SET NULL, to_name TEXT);
CREATE TABLE pot_handover_items (
 handover_id TEXT NOT NULL REFERENCES pot_handovers(id) ON DELETE CASCADE,
 kind TEXT NOT NULL CHECK(kind IN ('responsibility','reminder','work','group_host')),
 ref TEXT NOT NULL,
 label TEXT NOT NULL,
 -- How the item is recognised across handovers (loop-guard rule 1).
 item_key TEXT NOT NULL,
 fit TEXT NOT NULL CHECK(fit IN ('ok','narrowed','stop')),
 reason TEXT,
 PRIMARY KEY(handover_id, kind, ref)
);
CREATE TABLE causal_roots (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 origin_kind TEXT NOT NULL CHECK(origin_kind IN ('user_message','event','review','reminder')),
 origin_ref TEXT NOT NULL,
 -- Where the user sees it: the message's thread, else the initiator's direct thread.
 thread_id TEXT,
 initiator_pot TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 depth_limit INTEGER NOT NULL CHECK(depth_limit BETWEEN 1 AND 16),
 fanout_limit INTEGER NOT NULL CHECK(fanout_limit BETWEEN 1 AND 16),
 budget_money_micros INTEGER NOT NULL DEFAULT 0 CHECK(budget_money_micros>=0),
 budget_tokens INTEGER NOT NULL DEFAULT 0 CHECK(budget_tokens>=0),
 spent_money_micros INTEGER NOT NULL DEFAULT 0 CHECK(spent_money_micros>=0),
 spent_tokens INTEGER NOT NULL DEFAULT 0 CHECK(spent_tokens>=0),
 reserved_money_micros INTEGER NOT NULL DEFAULT 0 CHECK(reserved_money_micros>=0),
 reserved_tokens INTEGER NOT NULL DEFAULT 0 CHECK(reserved_tokens>=0),
 state TEXT NOT NULL DEFAULT 'active' CHECK(state IN ('active','suspended','stopped')),
 -- Why the loop guard suspended it, and since when delivery has waited.
 suspend_reason TEXT,
 suspended_at INTEGER,
 blocked_since INTEGER,
 last_progress_at INTEGER NOT NULL,
 created_at INTEGER NOT NULL
);
CREATE TABLE causal_root_events (
 id TEXT PRIMARY KEY,
 root_id TEXT NOT NULL REFERENCES causal_roots(id) ON DELETE CASCADE,
 at INTEGER NOT NULL,
 kind TEXT NOT NULL CHECK(kind IN ('wake','message','progress')),
 -- The wake's receiver, or the message's sender.
 pot_id TEXT NOT NULL,
 -- The other pot of the pair (a wake's sender, a message's receiver).
 peer_pot_id TEXT,
 purpose_json TEXT NOT NULL DEFAULT '{}' CHECK(json_valid(purpose_json))
);
CREATE TABLE root_reservations (
 reservation_id TEXT PRIMARY KEY,
 root_id TEXT NOT NULL REFERENCES causal_roots(id) ON DELETE CASCADE,
 money_micros INTEGER NOT NULL CHECK(money_micros>=0),
 tokens INTEGER NOT NULL CHECK(tokens>=0),
 created_at INTEGER NOT NULL
);
CREATE TABLE pot_memory (
 id TEXT PRIMARY KEY,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 content TEXT NOT NULL CHECK(length(content) BETWEEN 1 AND 2000),
 revision INTEGER NOT NULL DEFAULT 1,
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL
, trust TEXT NOT NULL DEFAULT 'external'
 CHECK(trust IN ('clean','external')), wake_id TEXT, origin TEXT NOT NULL DEFAULT 'unknown'
 CHECK(origin IN ('user','pot','event','self','system','unknown')), written_at INTEGER, promoted_revision INTEGER
 CHECK(promoted_revision IS NULL OR promoted_revision>0));
CREATE TABLE pot_outbound_allowlist (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 -- An https:// URL prefix the pot may reach at external trust.
 entry TEXT NOT NULL CHECK(length(entry) BETWEEN 9 AND 512),
 PRIMARY KEY(pot_id, entry)
);
CREATE TABLE pot_past_sessions (
 session_id TEXT PRIMARY KEY,
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 ended_at INTEGER NOT NULL
);
CREATE TABLE "pot_activity" (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 pot_id TEXT REFERENCES pots(id) ON DELETE SET NULL,
 pot_name TEXT NOT NULL,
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
 trust TEXT CHECK(trust IS NULL OR trust IN ('clean','external')), pot_avatar_kind TEXT NOT NULL DEFAULT 'creature'
 CHECK(pot_avatar_kind IN ('creature','color')), pot_avatar_swatch INTEGER NOT NULL DEFAULT 1
 CHECK(pot_avatar_swatch BETWEEN 1 AND 8), pot_avatar_shape TEXT DEFAULT 'blob'
 CHECK(pot_avatar_shape IS NULL OR pot_avatar_shape IN ('random','blob','circle','round','pill','cloud','flower','scallop','star4','hexagon','triangle','drop','tilt','pot','pudding','slime','ghost','sprout','apple','gummy','cat')), pot_avatar_seed INTEGER
 CHECK(pot_avatar_seed IS NULL OR pot_avatar_seed BETWEEN 0 AND 4294967295)
 CHECK(
  (pot_avatar_kind='creature' AND pot_avatar_shape IS NOT NULL
    AND (pot_avatar_shape='random')=(pot_avatar_seed IS NOT NULL))
  OR (pot_avatar_kind='color' AND pot_avatar_swatch BETWEEN 1 AND 5
    AND pot_avatar_shape IS NULL AND pot_avatar_seed IS NULL)
 ), text_json TEXT, pot_avatar_custom_color TEXT
 CHECK(pot_avatar_custom_color IS NULL
  OR pot_avatar_custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]'),
 CHECK(counterpart_id IS NULL OR counterpart_kind IS NOT NULL)
);
CREATE TABLE pot_known_urls (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 url TEXT NOT NULL CHECK(length(url) BETWEEN 8 AND 2048
  AND (url GLOB 'http://*' OR url GLOB 'https://*')),
 source TEXT NOT NULL CHECK(source IN ('user','search','digest')),
 created_at INTEGER NOT NULL,
 PRIMARY KEY(pot_id, url)
);
CREATE TABLE pot_reader_settings (
 owner_user TEXT PRIMARY KEY,
 provider TEXT CHECK(provider IS NULL OR length(provider) BETWEEN 1 AND 200),
 model TEXT CHECK(model IS NULL OR length(model) BETWEEN 1 AND 500),
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0),
 updated_at INTEGER NOT NULL,
 CHECK((provider IS NULL) = (model IS NULL))
);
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
CREATE TABLE "effect_approvals" (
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
CREATE TABLE "effect_grants" (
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
CREATE TABLE "pot_runtime" (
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
, autonomy_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(autonomy_trust IN ('clean','external')), thinking_trust TEXT NOT NULL DEFAULT 'external'
 CHECK(thinking_trust IN ('clean','external')));
CREATE TABLE "model_approvals" (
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
CREATE TABLE device_revocations (
 device_id TEXT NOT NULL,
 owner_user TEXT NOT NULL,
 node_id TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 PRIMARY KEY (device_id, node_id)
);
CREATE TABLE update_settings (
 singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
 -- Check for updates every 12 hours.
 check_enabled INTEGER NOT NULL DEFAULT 1 CHECK(check_enabled IN (0,1)),
 -- Also offer versions GitHub marks as pre-releases (P52).
 allow_prereleases INTEGER NOT NULL DEFAULT 0 CHECK(allow_prereleases IN (0,1)),
 revision INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE update_check (
 singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
 -- The accepted index as JSON; NULL before the first good check.
 index_json TEXT,
 -- A JSON array of {tag, file, github} for the releases newer than this
 -- Gateway that the accepted index lists.
 releases_json TEXT NOT NULL DEFAULT '[]',
 -- A JSON array of the tags that check looked up (at most 10, stable
 -- versions first); newer versions beyond them are neither offered nor
 -- refused.
 looked_up_json TEXT NOT NULL DEFAULT '[]',
 last_attempt_at INTEGER,
 last_good_at INTEGER,
 -- 'ok', or why the last check could not use what it fetched.
 last_result TEXT
);
CREATE TABLE update_drain_fence (
 singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
 -- The plan that is draining.
 plan_id TEXT NOT NULL,
 -- When the fence was put up (milliseconds since the Unix epoch).
 since INTEGER NOT NULL
);
CREATE TABLE deleted_pot_appearances (
 pot_id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 -- The pot's direct thread, which stays under the pot's name.
 direct_thread_id TEXT,
 kind TEXT NOT NULL CHECK(kind IN ('creature','color')),
 swatch INTEGER NOT NULL,
 shape TEXT CHECK(shape IS NULL OR shape IN ('random','blob','circle','round','pill','cloud','flower','scallop','star4','hexagon','triangle','drop','tilt','pot','pudding','slime','ghost','sprout','apple','gummy','cat')),
 seed INTEGER CHECK(seed IS NULL OR seed BETWEEN 0 AND 4294967295), custom_color TEXT
 CHECK(custom_color IS NULL
  OR custom_color GLOB '#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]'),
 CHECK(
  (kind='creature' AND swatch BETWEEN 1 AND 8 AND shape IS NOT NULL
    AND (shape='random')=(seed IS NOT NULL))
  OR (kind='color' AND swatch BETWEEN 1 AND 5 AND shape IS NULL AND seed IS NULL)
 )
);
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
CREATE TABLE pot_command_domains (
 owner_user TEXT PRIMARY KEY CHECK(length(owner_user)>0),
 domains_json TEXT NOT NULL CHECK(json_valid(domains_json)
  AND json_type(domains_json)='array' AND json_array_length(domains_json)<=100),
 revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision>=1),
 updated_at INTEGER NOT NULL
);
CREATE TABLE gateway_interaction_answers (
  session_id TEXT NOT NULL,
  interaction_id TEXT NOT NULL,
  title TEXT NOT NULL,
  client_id TEXT NOT NULL,
  confirmed INTEGER NOT NULL,
  answered_at INTEGER NOT NULL,
  PRIMARY KEY (session_id, interaction_id)
);
CREATE TABLE pot_session_cleanups (
 session_id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 thread_id TEXT REFERENCES threads(id) ON DELETE CASCADE
);
CREATE TABLE update_activity (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 plan_id TEXT NOT NULL,
 -- When the plan ended.
 at INTEGER NOT NULL,
 -- 'updated', 'returned' (a finished return to the version before) or
 -- 'undone' (a change that was rolled back).
 outcome TEXT NOT NULL,
 -- What pirc runs since, and the version it left or did not keep.
 version TEXT NOT NULL,
 other_version TEXT NOT NULL,
 UNIQUE(owner_user, plan_id)
);
CREATE TABLE trash (
 kind TEXT NOT NULL CHECK(kind IN ('work','pot','group')),
 -- The id in `sessions`, `pots` or `threads`.
 ref TEXT NOT NULL,
 owner_user TEXT NOT NULL,
 deleted_at INTEGER NOT NULL,
 purge_at INTEGER NOT NULL,
 -- 'removing' from the moment its final removal is decided until it is done:
 -- a host that is away has to return first.
 state TEXT NOT NULL DEFAULT 'trashed' CHECK(state IN ('trashed','removing')),
 -- How often its host is still to be told to stop what runs in it.
 halts INTEGER NOT NULL DEFAULT 0 CHECK(halts>=0),
 -- Work without a project: whether its folder goes with the final removal.
 remove_folder INTEGER NOT NULL DEFAULT 0 CHECK(remove_folder IN (0,1)),
 -- Who decided the final removal: the user, from a device, or the time.
 removed_by TEXT CHECK(removed_by IS NULL OR removed_by IN ('user','time')),
 removed_device TEXT,
 -- Why the last attempt of the final removal failed (an error code).
 problem TEXT,
 PRIMARY KEY(kind, ref)
) WITHOUT ROWID;
CREATE TABLE deletion_records (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 at INTEGER NOT NULL,
 action TEXT NOT NULL CHECK(action IN ('trashed','restored','removed')),
 kind TEXT NOT NULL CHECK(kind IN ('work','pot','group')),
 ref TEXT NOT NULL,
 actor TEXT NOT NULL CHECK(actor IN ('user','time')),
 -- The paired device it was done from; NULL for a browser.
 device_id TEXT
);
CREATE TABLE chat_files (
 id TEXT PRIMARY KEY CHECK(length(id) BETWEEN 8 AND 100),
 owner_user TEXT NOT NULL,
 -- NULL until its message is known, as with the file a pot hands over.
 thread_id TEXT REFERENCES threads(id) ON DELETE CASCADE,
 -- NULL while it waits to be sent, and again when its message is taken back.
 message_id TEXT REFERENCES messages(id) ON DELETE SET NULL,
 position INTEGER NOT NULL DEFAULT 0,
 -- The pot that handed it over; NULL for the user.
 pot_id TEXT,
 name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 255),
 mime_type TEXT NOT NULL CHECK(length(mime_type) BETWEEN 1 AND 255),
 byte_size INTEGER NOT NULL CHECK(byte_size>=0),
 sha256 TEXT NOT NULL CHECK(length(sha256)=64),
 -- Where the content came from (P29): a file one was given stays external,
 -- whoever sends it on.
 trust TEXT NOT NULL DEFAULT 'clean' CHECK(trust IN ('clean','external')),
 -- The size of a picture as it is shown; NULL for any other file.
 width INTEGER CHECK(width>0),
 height INTEGER CHECK(height>0),
 state TEXT NOT NULL DEFAULT 'arriving' CHECK(state IN ('arriving','ready','deleted')),
 created_at INTEGER NOT NULL,
 -- The last time something was done with it before it was sent.
 touched_at INTEGER NOT NULL
);
CREATE TABLE reply_languages (
 owner_user TEXT PRIMARY KEY,
 -- NULL until the user chooses: then what was saved for questions counts
 -- (agent_preferences.rs), and without that the language of the app.
 choice TEXT CHECK(choice IS NULL OR choice IN ('app','zh-Hant','en')),
 -- What the user's app is shown in, as the last app to change it said.
 app_language TEXT CHECK(app_language IS NULL OR app_language IN ('zh-Hant','en'))
);
INSERT INTO "workspaces"(rowid,"id","host_id","display_name","canonical_path","defaults_json","created_at","kind","repo") VALUES(1,'w1','n1','Project','/srv/project','{}',1,'directory','github.com/example/project');
INSERT INTO "checkpoint_workspace_owners"(rowid,"workspace_id","owner_user") VALUES(1,'w1','checkpoint_workspace_owners-owner_user');
INSERT INTO "sessions"(rowid,"id","workspace_id","pi_session_id","private_session_path","name","name_source","runner_state","runner_epoch","partial_output_lost","node_id","owner_user","pinned_at","settled_at","activity_at","read_at","created_at","updated_at") VALUES(1,'s1','w1',NULL,'/state/sessions/s1.jsonl','Fix the build','user','stopped',0,0,'n1','alice',NULL,NULL,NULL,NULL,3,4);
INSERT INTO "commands"(rowid,"id","session_id","payload_hash","payload_json","status","result_json","error_text","created_at","updated_at") VALUES(1,'commands-id','s1','commands-payload_hash','{}','commands-status','{}','commands-error_text',1,1);
INSERT INTO "leases"(rowid,"session_id","client_id","generation","expires_at","updated_at","owner_user","device_id") VALUES(1,'s1','leases-client_id',1,1,1,'leases-owner_user','leases-device_id');
INSERT INTO "session_deletions"(rowid,"session_id","owner_user","status","created_at","workspace_id") VALUES(1,'session_deletions-session_id','session_deletions-owner_user','session_deletions-status',1,'session_deletions-workspace_id');
INSERT INTO "workspace_deletions"(rowid,"workspace_id","owner_user","status","created_at") VALUES(1,'workspace_deletions-workspace_id','workspace_deletions-owner_user','workspace_deletions-status',1);
INSERT INTO "device_tokens"(rowid,"id","owner_user","name","token_hash","created_at","expires_at","last_used_at","previous_token_hash","previous_expires_at") VALUES(1,'d1','alice','Phone','fixture-hash-not-a-token',5,4102444800000,6,NULL,NULL);
INSERT INTO "clients"(rowid,"owner_user","client_id","device_id","name","user_agent","last_seen_at") VALUES(1,'clients-owner_user','clients-client_id','clients-device_id','clients-name','clients-user_agent',1);
INSERT INTO "session_actions"(rowid,"session_id","client_id","at") VALUES(1,'session_actions-session_id','session_actions-client_id',1);
INSERT INTO "memory_entries"(rowid,"id","owner_user","kind","content","status","revision","origins_json","sources_json","created_at","updated_at","created_by_session") VALUES(1,'m1','alice','fact','Prefers short answers.','active',1,'[]','[]',7,7,NULL);
INSERT INTO "memory_log"(rowid,"seq","owner_user","entry_id","revision","op","content","origins_json","sources_json","actor","at") VALUES(1,1,'alice','m1',1,'create','Prefers short answers.','[]','[]','user',7);
INSERT INTO "memory_proposals"(rowid,"id","owner_user","action","target_id","target_revision","content","content_hash","quote","sources_json","session_id","status","created_at","decided_at") VALUES(1,'memory_proposals-id','memory_proposals-owner_user','memory_proposals-action','memory_proposals-target_id',1,'memory_proposals-content','memory_proposals-content_hash','memory_proposals-quote','{}','memory_proposals-session_id','memory_proposals-status',1,1);
INSERT INTO "memory_tombstones"(rowid,"owner_user","scope_id","content_hash","forgotten_at") VALUES(1,'memory_tombstones-owner_user','memory_tombstones-scope_id','memory_tombstones-content_hash',1);
INSERT INTO "memory_mirrors"(rowid,"node_id","ledger_key","watermark","updated_at","digest") VALUES(1,'memory_mirrors-node_id','memory_mirrors-ledger_key',1,1,'memory_mirrors-digest');
INSERT INTO "memory_records"(rowid,"node_id","ledger_key","id","content","relevance","recorded_at","git_json","source_ids_json","origins_json","node_session_id","session_id","workspace_id","owner_user","status","repo") VALUES(1,'memory_records-node_id','memory_records-ledger_key','memory_records-id','memory_records-content','memory_records-relevance','memory_records-recorded_at','{}','{}','{}','memory_records-node_session_id','memory_records-session_id','memory_records-workspace_id','memory_records-owner_user','memory_records-status','memory_records-repo');
INSERT INTO "schedules"(rowid,"id","owner_user","workspace_id","title","prompt","cron","run_at","timezone","model_json","thinking","status","next_run_at","created_by_session","created_at","updated_at","notify","proposer_kind","proposer_pot","proposer_trust") VALUES(1,'schedules-id','schedules-owner_user','schedules-workspace_id','schedules-title','schedules-prompt','schedules-cron',1,'schedules-timezone','{}','schedules-thinking','schedules-status',1,'schedules-created_by_session',1,1,'schedules-notify','user','schedules-proposer_pot','clean');
INSERT INTO "schedule_runs"(rowid,"id","schedule_id","owner_user","due_at","status","session_id","result","started_at","finished_at","created_at","origin") VALUES(1,'schedule_runs-id','schedule_runs-schedule_id','schedule_runs-owner_user',1,'schedule_runs-status','schedule_runs-session_id','schedule_runs-result',1,1,1,'schedule_runs-origin');
INSERT INTO "schedule_proposals"(rowid,"id","owner_user","session_id","schedule_id","spec_json","status","expires_at","created_at","operation","context_trust","proposer_pot") VALUES(1,'schedule_proposals-id','schedule_proposals-owner_user','schedule_proposals-session_id','schedule_proposals-schedule_id','{}','schedule_proposals-status',1,1,'schedule_proposals-operation','clean','schedule_proposals-proposer_pot');
INSERT INTO "push_subscriptions"(rowid,"id","owner_user","endpoint","p256dh","auth","kind","name","device_id","created_at","last_success_at","failures","levels_json","quiet_start","quiet_end","time_zone","lock_screen","digest_at","revision","summary_mark","summary_now") VALUES(1,'push_subscriptions-id','push_subscriptions-owner_user','push_subscriptions-endpoint','push_subscriptions-p256dh','push_subscriptions-auth','push_subscriptions-kind','push_subscriptions-name','push_subscriptions-device_id',1,1,1,'{}','push_subscriptions-quiet_start','push_subscriptions-quiet_end','push_subscriptions-time_zone','hidden','push_subscriptions-digest_at',1,1,1);
INSERT INTO "push_digest_items"(rowid,"id","subscription_id","category","title","created_at") VALUES(1,1,'push_subscriptions-id','push_digest_items-category','push_digest_items-title',1);
INSERT INTO "workspace_capabilities"(rowid,"workspace_id","policy_json") VALUES(1,'w1','{}');
INSERT INTO "workspace_removals"(rowid,"workspace_id","owner_user","removed_at","status","token") VALUES(1,'w1','workspace_removals-owner_user',1,'checking','workspace_removals-token');
INSERT INTO "assistant_node"(rowid,"singleton","node_id") VALUES(1,1,'assistant_node-node_id');
INSERT INTO "images"(rowid,"id","owner_user","mime_type","bytes","created_at","role") VALUES(1,'images-id','images-owner_user','image/png','x',1,'avatar');
INSERT INTO "user_profiles"(rowid,"owner_user","display_name","avatar_color","avatar_image","revision","updated_at","avatar_custom_color") VALUES(1,'user_profiles-owner_user','user_profiles-display_name',1,'images-id',1,1,'#12AB9F');
INSERT INTO "calendar_events"(rowid,"id","owner_user","creation_key","creation_hash","spec_json","revision","end_before","deleted","created_at","updated_at") VALUES(1,'calendar_events-id','calendar_events-owner_user','calendar_events-creation_key','calendar_events-creation_hash','{}',1,'calendar_events-end_before',1,1,1);
INSERT INTO "calendar_exceptions"(rowid,"event_id","original_start","spec_json","cancelled") VALUES(1,'calendar_events-id','calendar_exceptions-original_start','{}',1);
INSERT INTO "calendar_permissions"(rowid,"owner_user","allow_read","allow_propose") VALUES(1,'calendar_permissions-owner_user',1,1);
INSERT INTO "calendar_proposals"(rowid,"id","owner_user","session_id","event_id","expected_revision","operation","spec_json","scope","occurrence","request_hash","status","expires_at","created_at","decision","applied_event_id","result_json","context_trust") VALUES(1,'calendar_proposals-id','calendar_proposals-owner_user','calendar_proposals-session_id','calendar_proposals-event_id',1,'calendar_proposals-operation','{}','calendar_proposals-scope','calendar_proposals-occurrence','calendar_proposals-request_hash','calendar_proposals-status',1,1,'calendar_proposals-decision','calendar_proposals-applied_event_id','{}','clean');
INSERT INTO "calendar_reminder_deliveries"(rowid,"event_id","occurrence_key","reminder_minutes","status","created_at") VALUES(1,'calendar_events-id','calendar_reminder_deliveries-occurrence_key',1,'calendar_reminder_deliveries-status',1);
INSERT INTO "conversation_submissions"(rowid,"owner_user","operation_id","workspace_id","node_id","local_workspace_id","session_id","node_operation_id","command_id","submission_hash","payload_json","state","created_at","updated_at","attachments_expires_at","attachments_expired_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submissions-workspace_id','conversation_submissions-node_id','conversation_submissions-local_workspace_id','conversation_submissions-session_id','conversation_submissions-node_operation_id','conversation_submissions-command_id','conversation_submissions-submission_hash','{}','preparing',1,1,1,1);
INSERT INTO "conversation_submission_attachments"(rowid,"owner_user","operation_id","attachment_id","byte_size","sha256","created_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_attachments-attachment_id',1,'conversation_submission_attachments-sha256',1);
INSERT INTO "conversation_submission_cleanup"(rowid,"session_id","owner_user","operation_id","attachment_ids_json","created_at","last_attempt_at") VALUES(1,'conversation_submission_cleanup-session_id','conversation_submission_cleanup-owner_user','conversation_submission_cleanup-operation_id','{}',1,1);
INSERT INTO "conversation_submission_acceptances"(rowid,"owner_user","operation_id","phase","accepted_at","updated_at","model_json","thinking","node_session_id","upload_ids_json","last_error_code") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','accepted',1,1,'{}','conversation_submission_acceptances-thinking','conversation_submission_acceptances-node_session_id','{}','conversation_submission_acceptances-last_error_code');
INSERT INTO "conversation_submission_dispatches"(rowid,"owner_user","operation_id","command_id","input_hash","state","outcome","stop_requested","stop_confirmed","admitted_at","last_error_code","created_at","updated_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_dispatches-command_id','conversation_submission_dispatches-input_hash','dispatched','pending',0,0,NULL,'conversation_submission_dispatches-last_error_code',1,1);
INSERT INTO "conversation_submission_remote_cleanup"(rowid,"owner_user","operation_id","session_id","node_id","node_operation_id","local_workspace_id","submission_hash","expected_node_session_id","created_at","last_attempt_at","last_error_code") VALUES(1,'conversation_submission_remote_cleanup-owner_user','conversation_submission_remote_cleanup-operation_id','conversation_submission_remote_cleanup-session_id','conversation_submission_remote_cleanup-node_id','conversation_submission_remote_cleanup-node_operation_id','conversation_submission_remote_cleanup-local_workspace_id','conversation_submission_remote_cleanup-submission_hash','conversation_submission_remote_cleanup-expected_node_session_id',1,1,'conversation_submission_remote_cleanup-last_error_code');
INSERT INTO "conversation_submission_stop_controls"(rowid,"owner_user","operation_id","client_id","generation","expires_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_stop_controls-client_id',1,1);
INSERT INTO "conversation_submission_pending_stops"(rowid,"owner_user","operation_id","node_id","node_operation_id","local_workspace_id","submission_hash","created_at","last_attempt_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_pending_stops-node_id','conversation_submission_pending_stops-node_operation_id','conversation_submission_pending_stops-local_workspace_id','conversation_submission_pending_stops-submission_hash',1,1);
INSERT INTO "conversation_submission_retry_attempts"(rowid,"owner_user","operation_id","retry_id","command_id","previous_command_id","attempt_number","created_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_retry_attempts-retry_id','conversation_submission_retry_attempts-command_id','conversation_submission_retry_attempts-previous_command_id',1,1);
INSERT INTO "conversation_submission_retry_retirements"(rowid,"owner_user","operation_id","retry_id","previous_command_id","retired_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_retry_retirements-retry_id','conversation_submission_retry_retirements-previous_command_id',1);
INSERT INTO "conversation_bindings"(rowid,"session_id","membership_revision","legacy_workspace_id","generation","execution_workspace_id","node_id","mode_id") VALUES(1,'s1',1,'w1',2,'w1','n1','directory');
INSERT INTO "binding_catalog_state"(rowid,"id","initialized") VALUES(1,1,0);
INSERT INTO "mode_policy_versions"(rowid,"mode_id","revision","mode_json") VALUES(1,'mode_policy_versions-mode_id',1,'{}');
INSERT INTO "workspace_policy_versions"(rowid,"workspace_id","revision","policy_json") VALUES(1,'w1',1,'{"version":1,"memory_search":true,"remote_recall":true,"schedules":true,"web_search":true}');
INSERT INTO "workspace_policy_versions"(rowid,"workspace_id","revision","policy_json") VALUES(2,'w1',2,'{}');
INSERT INTO "conversation_project_memberships"(rowid,"session_id","revision","source_workspace_id","project_workspace_id","resolution") VALUES(1,'s1',1,'w1',NULL,'unresolved');
INSERT INTO "memory_version_contexts"(rowid,"log_seq","origin_json") VALUES(1,1,'{"version":1}');
INSERT INTO "memory_proposal_contexts"(rowid,"proposal_id","origin_json") VALUES(1,'memory_proposals-id','{"version":1}');
INSERT INTO "command_environments"(rowid,"command_id","binding_json") VALUES(1,'commands-id','{"version":1}');
INSERT INTO "conversation_transition_previews"(rowid,"owner_user","operation_id","session_id","target_workspace_id","intent_hash","plan_hash","plan_json","created_at") VALUES(1,'conversation_transition_previews-owner_user','conversation_transition_previews-operation_id','s1','w1','conversation_transition_previews-intent_hash','conversation_transition_previews-plan_hash','{}',1);
INSERT INTO "conversation_node_fences"(rowid,"owner_user","operation_id","session_id","intent_digest","state","created_at") VALUES(1,'conversation_node_fences-owner_user','conversation_node_fences-operation_id','conversation_node_fences-session_id','conversation_node_fences-intent_digest','fenced',1);
INSERT INTO "conversation_transition_acceptances"(rowid,"owner_user","operation_id","session_id","intent_hash","frozen_json","state","created_at") VALUES(1,'conversation_transition_acceptances-owner_user','conversation_transition_acceptances-operation_id','s1','conversation_transition_acceptances-intent_hash','{}','outcome_unknown',1);
INSERT INTO "conversation_transition_progress"(rowid,"owner_user","operation_id","session_id","receipt_json","updated_at") VALUES(1,'conversation_transition_progress-owner_user','conversation_transition_progress-operation_id','conversation_transition_progress-session_id','{}',1);
INSERT INTO "conversation_operation_authorities"(rowid,"owner_user","operation_id","session_id","revision","token","deadline_at","issued_at","revoked_at") VALUES(1,'conversation_operation_authorities-owner_user','conversation_operation_authorities-operation_id','conversation_operation_authorities-session_id',1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',2,1,1);
INSERT INTO "conversation_authority_clock"(rowid,"id","max_seen_at") VALUES(1,1,1);
INSERT INTO "conversation_transition_cancellations"(rowid,"owner_user","operation_id","session_id","client_id","requested_at") VALUES(1,'conversation_transition_acceptances-owner_user','conversation_transition_acceptances-operation_id','s1','conversation_transition_cancellations-client_id',1);
INSERT INTO "conversation_submission_reconcile_attempts"(rowid,"owner_user","operation_id","attempted_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id',1);
INSERT INTO "conversation_submission_voids"(rowid,"owner_user","operation_id","command_id","input_hash","requested_at","last_attempt_at","result","answered_at") VALUES(1,'conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_dispatches-command_id','conversation_submission_dispatches-input_hash',1,1,NULL,NULL);
INSERT INTO "conversation_transition_voids"(rowid,"owner_user","operation_id","session_id","node_id","plan_hash","requested_at","last_attempt_at","result","answer_json","answered_at") VALUES(1,'conversation_transition_acceptances-owner_user','conversation_transition_acceptances-operation_id','s1','conversation_transition_voids-node_id','conversation_transition_voids-plan_hash',1,1,NULL,NULL,NULL);
INSERT INTO "usage_events"(rowid,"id","at","owner_user","session_id","node_id","node_session","actor_kind","actor_id","causal_root","purpose","provider","model","auth_kind","plan","input_tokens","output_tokens","cache_read_tokens","cache_write_tokens","cost_micros","api_equiv_micros","pricing_revision","outcome","estimated","requests") VALUES(1,1,1,'usage_events-owner_user','usage_events-session_id','usage_events-node_id','usage_events-node_session','user','usage_events-actor_id','usage_events-causal_root','usage_events-purpose','usage_events-provider','usage_events-model','api_key','usage_events-plan',1,1,1,1,1,1,'usage_events-pricing_revision','ok',0,1);
INSERT INTO "budget_reservations"(rowid,"id","owner_user","pot_id","node_id","node_session","month_start","month_end","day_start","day_end","money_micros","tokens","input_price","output_price","cache_read_price","cache_write_price","pricing_revision","state","actual_money_micros","actual_tokens","created_at","settled_at") VALUES(1,'budget_reservations-id','budget_reservations-owner_user','budget_reservations-pot_id','budget_reservations-node_id','budget_reservations-node_session',1,1,1,1,1,1,1.0,1.0,1.0,1.0,'budget_reservations-pricing_revision','held',1,1,1,1);
INSERT INTO "pots"(rowid,"id","owner_user","name","personality","intro","work_description","state","revision","created_at","updated_at","combination_confirmed_revision","avatar_kind","avatar_swatch","avatar_shape","avatar_seed","avatar_image_original","avatar_image_thumbnail","avatar_image_center_x","avatar_image_center_y","avatar_image_scale","avatar_image_brightness","avatar_custom_color","answer_length") VALUES(1,'p','alice','Pot','','','','active',1,8,8,NULL,'creature',1,'blob',NULL,NULL,NULL,NULL,NULL,NULL,NULL,'#12AB9F','short');
INSERT INTO "pot_responsibilities"(rowid,"id","pot_id","title","detail","position") VALUES(1,'pot_responsibilities-id','p','pot_responsibilities-title','pot_responsibilities-detail',1);
INSERT INTO "pot_permissions"(rowid,"pot_id","reach","dm_send","dm_receive","max_concurrent_works","budget_money_month_micros","budget_tokens_day","trust_preset","keep_browser_logins") VALUES(1,'p','answer','all','all',1,NULL,NULL,'standard',0);
INSERT INTO "pot_observe_scopes"(rowid,"pot_id","kind","ref","lead") VALUES(1,'p','project','pot_observe_scopes-ref',0);
INSERT INTO "pot_dm_peers"(rowid,"pot_id","peer_pot_id","direction") VALUES(1,'p','pot_dm_peers-peer_pot_id','send');
INSERT INTO "pot_work_locations"(rowid,"pot_id","workspace_id","access") VALUES(1,'p','pot_work_locations-workspace_id','read');
INSERT INTO "pot_models"(rowid,"pot_id","position","provider","model") VALUES(1,'p',1,'pot_models-provider','pot_models-model');
INSERT INTO "pot_work_models"(rowid,"pot_id","provider","model","mode") VALUES(1,'p','pot_work_models-provider','pot_work_models-model','direct');
INSERT INTO "pot_settings"(rowid,"owner_user","cap_money_month_micros","cap_tokens_day","on_exhausted","activity_retention_days","count_subscription_money","loop_depth","loop_fanout","loop_no_progress_wakes","loop_no_progress_messages","loop_pair_messages_minute","loop_pair_messages_hour","loop_root_wakes_minute","handback_cooldown_s","revision") VALUES(1,'pot_settings-owner_user',1,1,'pause_all',1,0,1,1,2,2,1,1,1,1,1);
INSERT INTO "pot_wakes"(rowid,"id","pot_id","owner_user","source","thread_id","causal_root","depth","from_pot","caused_by","purpose_json","content","details_json","state","attempts","delivered_at","settled_at","reply","error","created_at","origin","input_trust","run_trust","replying_at","expires_at","refused","stop_state","stop_requested_at","stop_sent_at","stop_acked_at","reply_version") VALUES(1,'w','p','alice','user','t',NULL,0,NULL,NULL,'{}','Hello','{}','settled',0,NULL,9,'Hi there',NULL,8,'unknown','external',NULL,9,10,0,NULL,NULL,NULL,NULL,3);
INSERT INTO "threads"(rowid,"id","owner_user","kind","name","avatar_color","host_pot_id","project_id","pot_a","pot_b","last_seq","last_read_seq","revision","avatar_image","created_at","updated_at","avatar_custom_color") VALUES(1,'t','alice','direct','',NULL,NULL,NULL,'p',NULL,2,0,1,NULL,8,8,NULL);
INSERT INTO "thread_members"(rowid,"thread_id","pot_id") VALUES(1,'t','p');
INSERT INTO "messages"(rowid,"id","thread_id","seq","author_kind","author_id","author_name","body","mentions_json","all_mention","causal_root","created_at","card_json","sender_trust","wake_id","only_files") VALUES(1,'m1','t',1,'user',NULL,NULL,'Hello','[]',0,NULL,8,NULL,NULL,NULL,0);
INSERT INTO "messages"(rowid,"id","thread_id","seq","author_kind","author_id","author_name","body","mentions_json","all_mention","causal_root","created_at","card_json","sender_trust","wake_id","only_files") VALUES(2,'m2','t',2,'pot','p',NULL,'Hi there','[]',0,NULL,9,NULL,NULL,'w',0);
INSERT INTO "pot_works"(rowid,"id","owner_user","pot_id","session_id","workspace_id","title","provider","model","thinking","causal_root","state","created_at","updated_at","trust") VALUES(1,'pot_works-id','pot_works-owner_user','p','pot_works-session_id','pot_works-workspace_id','pot_works-title','pot_works-provider','pot_works-model','pot_works-thinking','pot_works-causal_root','open',1,1,'clean');
INSERT INTO "pot_work_instructions"(rowid,"id","work_id","causal_root","body","state","error","created_at","trust","pot_revision","provider","model","thinking","claimed_at","claim_refusal","sender_pot_id") VALUES(1,'pot_work_instructions-id','pot_works-id','pot_work_instructions-causal_root','pot_work_instructions-body','sending','pot_work_instructions-error',1,'clean',1,'pot_work_instructions-provider','pot_work_instructions-model','pot_work_instructions-thinking',1,'pot_work_instructions-claim_refusal','pot_work_instructions-sender_pot_id');
INSERT INTO "pot_reminders"(rowid,"id","pot_id","owner_user","note","due_at","state","wake_id","created_at","trust") VALUES(1,'r','p','alice','Check the build',9,'pending',NULL,8,'external');
INSERT INTO "pot_session_settings"(rowid,"pot_id","provider","model","thinking","updated_at") VALUES(1,'p','pot_session_settings-provider','pot_session_settings-model','pot_session_settings-thinking',1);
INSERT INTO "budget_requests"(rowid,"id","owner_user","pot_id","window","amount_micros","tokens","reason","causal_root","depth","state","approved_amount_micros","approved_tokens","created_at","answered_at","context_trust") VALUES(1,'budget_requests-id','budget_requests-owner_user','p','month',1,NULL,'budget_requests-reason','budget_requests-causal_root',1,'pending',1,1,1,NULL,'clean');
INSERT INTO "obs_events"(rowid,"id","owner_user","source_kind","source_ref","condition_key","occurrence_key","source_revision","created_at") VALUES(1,'obs_events-id','obs_events-owner_user','session','obs_events-source_ref','obs_events-condition_key','obs_events-occurrence_key','obs_events-source_revision',1);
INSERT INTO "obs_targets"(rowid,"event_id","pot_id","lead") VALUES(1,'obs_events-id','p',0);
INSERT INTO "obs_observations"(rowid,"id","pot_id","event_id","note","evidence_json","created_at","trust") VALUES(1,'obs_observations-id','p','obs_events-id','obs_observations-note','{}',1,'clean');
INSERT INTO "obs_notifications"(rowid,"id","owner_user","event_id","issuer_pot_id","observation_ids_json","state","created_at","updated_at","deleted_noters_json") VALUES(1,'obs_notifications-id','obs_notifications-owner_user','obs_events-id','p','{}','open',1,1,'{}');
INSERT INTO "obs_dispatches"(rowid,"id","owner_user","event_id","purpose_key","pot_id","work_id","state","created_at") VALUES(1,'obs_dispatches-id','obs_dispatches-owner_user','obs_events-id','obs_dispatches-purpose_key','p','obs_dispatches-work_id','active',1);
INSERT INTO "pot_handovers"(rowid,"id","owner_user","from_pot_id","to_kind","to_pot_id","proposed_by","reason","state","revision","created_at","applied_at","context_trust","thread_id","message_id","to_name") VALUES(1,'h','alice','p','user',NULL,'pot','','proposed',1,9,NULL,'external','t','m1',NULL);
INSERT INTO "pot_handover_items"(rowid,"handover_id","kind","ref","label","item_key","fit","reason") VALUES(1,'h','responsibility','pot_handover_items-ref','pot_handover_items-label','pot_handover_items-item_key','ok','pot_handover_items-reason');
INSERT INTO "causal_roots"(rowid,"id","owner_user","origin_kind","origin_ref","thread_id","initiator_pot","depth_limit","fanout_limit","budget_money_micros","budget_tokens","spent_money_micros","spent_tokens","reserved_money_micros","reserved_tokens","state","suspend_reason","suspended_at","blocked_since","last_progress_at","created_at") VALUES(1,'causal_roots-id','causal_roots-owner_user','user_message','causal_roots-origin_ref','causal_roots-thread_id','p',1,1,1,1,1,1,1,1,'active','causal_roots-suspend_reason',1,1,1,1);
INSERT INTO "causal_root_events"(rowid,"id","root_id","at","kind","pot_id","peer_pot_id","purpose_json") VALUES(1,'causal_root_events-id','causal_roots-id',1,'wake','causal_root_events-pot_id','causal_root_events-peer_pot_id','{}');
INSERT INTO "root_reservations"(rowid,"reservation_id","root_id","money_micros","tokens","created_at") VALUES(1,'root_reservations-reservation_id','causal_roots-id',1,1,1);
INSERT INTO "pot_memory"(rowid,"id","pot_id","content","revision","created_at","updated_at","trust","wake_id","origin","written_at","promoted_revision") VALUES(1,'pot_memory-id','p','pot_memory-content',1,1,1,'clean','pot_memory-wake_id','user',1,1);
INSERT INTO "pot_outbound_allowlist"(rowid,"pot_id","entry") VALUES(1,'p','pot_outbound_allowlist-entry');
INSERT INTO "pot_past_sessions"(rowid,"session_id","pot_id","ended_at") VALUES(1,'pot_past_sessions-session_id','p',1);
INSERT INTO "pot_activity"(rowid,"id","owner_user","pot_id","pot_name","at","kind","counterpart_kind","counterpart_id","summary","refs_json","causal_root","origin","trust","pot_avatar_kind","pot_avatar_swatch","pot_avatar_shape","pot_avatar_seed","text_json","pot_avatar_custom_color") VALUES(1,'a1','alice','p','Pot',8,'created',NULL,NULL,'Pot was created','{}',NULL,NULL,NULL,'creature',1,'blob',NULL,'{"key":"created","args":{"name":"Pot"}}','#12AB9F');
INSERT INTO "pot_known_urls"(rowid,"pot_id","url","source","created_at") VALUES(1,'p','https://docs.example.com/','user',1);
INSERT INTO "pot_reader_settings"(rowid,"owner_user","provider","model","revision","updated_at") VALUES(1,'pot_reader_settings-owner_user','pot_reader_settings-provider','pot_reader_settings-model',1,1);
INSERT INTO "pot_work_tombstones"(rowid,"session_id","owner_user","trust","title","deleted_pot_name","created_at") VALUES(1,'pot_work_tombstones-session_id','pot_work_tombstones-owner_user','clean','pot_work_tombstones-title','pot_work_tombstones-deleted_pot_name',1);
INSERT INTO "effect_approvals"(rowid,"id","owner_user","pot_id","session_id","op","args_digest","args_preview","args_json","target","effect_class","trust","origin","user_asked","causal_root","depth","pot_revision","state","grant_id","deny_reason","created_at","answered_at","used_at","reason","keeps_browser_logins") VALUES(1,'effect_approvals-id','effect_approvals-owner_user','p',NULL,'effect_approvals-op','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','effect_approvals-args_preview','{}','effect_approvals-target','read','clean','user',0,NULL,1,1,'pending',NULL,NULL,1,NULL,NULL,NULL,0);
INSERT INTO "effect_grants"(rowid,"id","owner_user","pot_id","scope_kind","scope_id","effect_class","target","pot_revision","approval_id","created_at","expires_at","reason") VALUES(1,'effect_grants-id','effect_grants-owner_user','p','pot','effect_grants-scope_id','read','effect_grants-target',1,'effect_grants-approval_id',1,2,'effect_grants-reason');
INSERT INTO "pot_runtime"(rowid,"pot_id","thinking","thinking_auto","session_id","autonomy_interval_s","next_review_at","last_engaged_at","active_fallback","context_trust","context_external_since","context_started_at","autonomy_trust","thinking_trust") VALUES(1,'p','medium',0,NULL,172800,NULL,NULL,0,'external',NULL,NULL,'external','external');
INSERT INTO "model_approvals"(rowid,"id","owner_user","pot_id","work_title","workspace_id","provider","model","thinking","causal_root","depth","reason","estimate_micros","remaining_micros","state","deny_reason","created_at","answered_at","used_at","instruction","instruction_digest","pot_revision","context_trust") VALUES(1,'model_approvals-id','model_approvals-owner_user','p','model_approvals-work_title','model_approvals-workspace_id','model_approvals-provider','model_approvals-model',NULL,NULL,1,'model_approvals-reason',1,NULL,'pending',NULL,1,NULL,NULL,NULL,NULL,NULL,'clean');
INSERT INTO "device_revocations"(rowid,"device_id","owner_user","node_id","created_at") VALUES(1,'device_revocations-device_id','device_revocations-owner_user','device_revocations-node_id',1);
INSERT INTO "update_settings"(rowid,"singleton","check_enabled","allow_prereleases","revision") VALUES(1,1,1,0,2);
INSERT INTO "update_check"(rowid,"singleton","index_json","releases_json","looked_up_json","last_attempt_at","last_good_at","last_result") VALUES(1,1,'{}','{}','{}',1,1,'update_check-last_result');
INSERT INTO "update_drain_fence"(rowid,"singleton","plan_id","since") VALUES(1,1,'update_drain_fence-plan_id',1);
INSERT INTO "deleted_pot_appearances"(rowid,"pot_id","owner_user","direct_thread_id","kind","swatch","shape","seed","custom_color") VALUES(1,'deleted_pot_appearances-pot_id','deleted_pot_appearances-owner_user','deleted_pot_appearances-direct_thread_id','creature',1,'random',1,'#12AB9F');
INSERT INTO "workspace_checks"(rowid,"workspace_id","owner_user","revision","timeout_seconds","checks_json","updated_at") VALUES(1,'w1','workspace_checks-owner_user',1,10,'[]',1);
INSERT INTO "run_check_rounds"(rowid,"id","session_id","run_id","seq","trigger","outcome","reason","settings_revision","timeout_seconds","checks_json","results_json","started_at","deadline_at","finished_at") VALUES(1,'run_check_rounds-id','s1','run_check_rounds-run_id',1,'run_ended','checking','run_check_rounds-reason',1,10,'[]','[]',1,1,1);
INSERT INTO "pot_command_domains"(rowid,"owner_user","domains_json","revision","updated_at") VALUES(1,'alice','["docs.example.com"]',2,9);
INSERT INTO "gateway_interaction_answers"(rowid,"session_id","interaction_id","title","client_id","confirmed","answered_at") VALUES(1,'s','memory-proposal:x','Save USER memory?','web',1,9);
INSERT INTO "pot_session_cleanups"(rowid,"session_id","owner_user","thread_id") VALUES(1,'pot_session_cleanups-session_id','pot_session_cleanups-owner_user','t');
INSERT INTO "update_activity"(rowid,"id","owner_user","plan_id","at","outcome","version","other_version") VALUES(1,'update_activity-id','alice','upd_fixture',9,'updated','0.11.1','0.11.0');
INSERT INTO "trash"("kind","ref","owner_user","deleted_at","purge_at","state","halts","remove_folder","removed_by","removed_device","problem") VALUES('pot','trash-ref','trash-owner_user',1,2,'removing',1,1,'user','trash-removed_device','trash-problem');
INSERT INTO "deletion_records"(rowid,"id","owner_user","at","action","kind","ref","actor","device_id") VALUES(1,'deletion_records-id','deletion_records-owner_user',1,'trashed','pot','deletion_records-ref','user','deletion_records-device_id');
INSERT INTO "chat_files"(rowid,"id","owner_user","thread_id","message_id","position","pot_id","name","mime_type","byte_size","sha256","trust","width","height","state","created_at","touched_at") VALUES(1,'chat_files-id','alice','t','m2',1,'p','report.pdf','application/pdf',1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','external',1,1,'ready',1,1);
INSERT INTO "reply_languages"(rowid,"owner_user","choice","app_language") VALUES(1,'reply_languages-owner_user','en','zh-Hant');
DELETE FROM sqlite_sequence;
INSERT INTO "sqlite_sequence"("name","seq") VALUES('memory_log',1);
CREATE INDEX sessions_node_id ON sessions(node_id);
CREATE UNIQUE INDEX sessions_remote_identity ON sessions(node_id, pi_session_id) WHERE node_id IS NOT NULL;
CREATE INDEX commands_session_status ON commands(session_id, status);
CREATE INDEX device_tokens_owner ON device_tokens(owner_user);
CREATE INDEX memory_entries_owner ON memory_entries(owner_user, kind, status);
CREATE INDEX memory_entries_creator ON memory_entries(owner_user, created_by_session);
CREATE INDEX memory_log_entry ON memory_log(entry_id, revision);
CREATE INDEX memory_proposals_owner ON memory_proposals(owner_user, status);
CREATE INDEX memory_records_owner ON memory_records(owner_user, status);
CREATE INDEX memory_records_id ON memory_records(id);
CREATE INDEX schedules_owner ON schedules(owner_user);
CREATE INDEX schedules_due ON schedules(status, next_run_at);
CREATE INDEX schedule_runs_schedule ON schedule_runs(schedule_id, created_at);
CREATE INDEX schedule_runs_session ON schedule_runs(session_id, status);
CREATE INDEX schedule_proposals_session ON schedule_proposals(session_id, status);
CREATE INDEX push_subscriptions_owner ON push_subscriptions(owner_user);
CREATE INDEX push_digest_items_subscription ON push_digest_items(subscription_id);
CREATE INDEX images_owner ON images(owner_user);
CREATE INDEX calendar_events_owner ON calendar_events(owner_user, deleted);
CREATE INDEX calendar_proposals_session ON calendar_proposals(session_id, status);
CREATE UNIQUE INDEX calendar_proposals_pending_request
  ON calendar_proposals(owner_user, session_id, request_hash) WHERE status='pending';
CREATE INDEX conversation_submissions_workspace ON conversation_submissions(workspace_id);
CREATE TRIGGER submission_project_deletion AFTER INSERT ON workspace_deletions BEGIN
 UPDATE conversation_submissions SET state='cancelled',payload_json=NULL,updated_at=NEW.created_at
 WHERE workspace_id=NEW.workspace_id;
END;
CREATE TRIGGER submission_session_deletion AFTER INSERT ON session_deletions BEGIN
 UPDATE conversation_submissions SET state='cancelled',payload_json=NULL,updated_at=NEW.created_at
 WHERE session_id=NEW.session_id;
END;
CREATE TRIGGER submission_workspace_deleted AFTER DELETE ON workspaces BEGIN
 UPDATE conversation_submissions SET state='cancelled',payload_json=NULL
 WHERE workspace_id=OLD.id;
END;
CREATE TRIGGER submission_attachment_cancelled AFTER UPDATE OF state ON conversation_submissions
 WHEN NEW.state='cancelled' AND OLD.state!='cancelled' BEGIN
 INSERT INTO conversation_submission_cleanup(session_id,owner_user,operation_id,attachment_ids_json,created_at)
 VALUES(NEW.session_id,NEW.owner_user,NEW.operation_id,
   COALESCE((SELECT json_group_array(json_extract(value,'$.id')) FROM json_each(OLD.payload_json,'$.attachments')),'[]'),NEW.updated_at)
 ON CONFLICT(session_id) DO NOTHING;
 DELETE FROM conversation_submission_attachments WHERE owner_user=NEW.owner_user AND operation_id=NEW.operation_id;
END;
CREATE INDEX submission_attachment_expiry ON conversation_submissions(attachments_expires_at) WHERE state='preparing';
CREATE TRIGGER submission_acceptance_cancelled AFTER UPDATE OF state ON conversation_submissions
 WHEN NEW.state='cancelled' BEGIN
 UPDATE conversation_submission_acceptances SET phase='cancelled',model_json=NULL,thinking=NULL,
   upload_ids_json='[]',last_error_code=NULL,updated_at=NEW.updated_at
 WHERE owner_user=NEW.owner_user AND operation_id=NEW.operation_id;
END;
CREATE TRIGGER submission_workspace_removed AFTER INSERT ON workspace_removals
 WHEN NEW.status='removed' BEGIN
 UPDATE conversation_submissions SET state='cancelled',payload_json=NULL,updated_at=NEW.removed_at
 WHERE workspace_id=NEW.workspace_id AND NOT EXISTS(
  SELECT 1 FROM conversation_submission_acceptances a
  WHERE a.owner_user=conversation_submissions.owner_user AND a.operation_id=conversation_submissions.operation_id);
END;
CREATE TRIGGER submission_workspace_removal_completed AFTER UPDATE OF status ON workspace_removals
 WHEN NEW.status='removed' BEGIN
 UPDATE conversation_submissions SET state='cancelled',payload_json=NULL,updated_at=NEW.removed_at
 WHERE workspace_id=NEW.workspace_id AND NOT EXISTS(
  SELECT 1 FROM conversation_submission_acceptances a
  WHERE a.owner_user=conversation_submissions.owner_user AND a.operation_id=conversation_submissions.operation_id);
END;
CREATE TRIGGER submission_dispatch_cancelled AFTER UPDATE OF state ON conversation_submissions
 WHEN NEW.state='cancelled' BEGIN
 UPDATE conversation_submission_dispatches SET state='cancelled',last_error_code=NULL,updated_at=NEW.updated_at
 WHERE owner_user=NEW.owner_user AND operation_id=NEW.operation_id;
END;
CREATE TRIGGER submission_remote_cancelled AFTER UPDATE OF state ON conversation_submissions
 WHEN NEW.state='cancelled' AND OLD.state!='cancelled' BEGIN
 INSERT OR IGNORE INTO conversation_submission_remote_cleanup(owner_user,operation_id,session_id,node_id,node_operation_id,local_workspace_id,submission_hash,expected_node_session_id,created_at)
 SELECT NEW.owner_user,NEW.operation_id,NEW.session_id,NEW.node_id,NEW.node_operation_id,NEW.local_workspace_id,NEW.submission_hash,a.node_session_id,NEW.updated_at
 FROM conversation_submission_acceptances a WHERE a.owner_user=NEW.owner_user AND a.operation_id=NEW.operation_id;
END;
CREATE TRIGGER submission_pre_stop_cancelled AFTER UPDATE OF state ON conversation_submissions
 WHEN NEW.state='cancelled' BEGIN
 DELETE FROM conversation_submission_pending_stops WHERE owner_user=NEW.owner_user AND operation_id=NEW.operation_id;
 DELETE FROM conversation_submission_stop_controls WHERE owner_user=NEW.owner_user AND operation_id=NEW.operation_id;
END;
CREATE INDEX conversation_bindings_workspace ON conversation_bindings(execution_workspace_id);
CREATE TRIGGER conversation_binding_insert AFTER INSERT ON sessions BEGIN
 INSERT INTO conversation_bindings(session_id,legacy_workspace_id,execution_workspace_id,node_id,mode_id)
 SELECT NEW.id,NEW.workspace_id,NEW.workspace_id,NEW.node_id,kind
 FROM workspaces WHERE id=NEW.workspace_id;
END;
CREATE TRIGGER conversation_binding_mapping AFTER UPDATE OF workspace_id,node_id,pi_session_id ON sessions
 WHEN NEW.workspace_id IS NOT OLD.workspace_id OR NEW.node_id IS NOT OLD.node_id
   OR (OLD.pi_session_id IS NOT NULL AND NEW.pi_session_id IS NOT OLD.pi_session_id)
 BEGIN
 UPDATE conversation_bindings SET
   membership_revision=membership_revision+(NEW.workspace_id IS NOT OLD.workspace_id),
   legacy_workspace_id=NEW.workspace_id,
   generation=generation+1,execution_workspace_id=NEW.workspace_id,node_id=NEW.node_id,
   mode_id=(SELECT kind FROM workspaces WHERE id=NEW.workspace_id)
 WHERE session_id=NEW.id;
END;
CREATE TRIGGER conversation_binding_mode AFTER UPDATE OF kind ON workspaces
 WHEN NEW.kind IS NOT OLD.kind BEGIN
 UPDATE conversation_bindings SET generation=generation+1,
   membership_revision=membership_revision+1,mode_id=NEW.kind
 WHERE execution_workspace_id=NEW.id;
END;
CREATE VIEW current_mode_policies AS SELECT v.* FROM mode_policy_versions v
 WHERE revision=(SELECT MAX(revision) FROM mode_policy_versions WHERE mode_id=v.mode_id);
CREATE VIEW current_workspace_policies AS SELECT v.* FROM workspace_policy_versions v
 WHERE revision=(SELECT MAX(revision) FROM workspace_policy_versions WHERE workspace_id=v.workspace_id);
CREATE TRIGGER binding_workspace_policy_insert AFTER INSERT ON workspaces BEGIN
 INSERT INTO workspace_policy_versions VALUES(NEW.id,1,'{"version":1,"memory_search":true,"remote_recall":true,"schedules":true,"web_search":true}');
END;
CREATE TRIGGER binding_workspace_policy_changed AFTER INSERT ON workspace_policy_versions
 WHEN NEW.revision>1 BEGIN
 UPDATE conversation_bindings SET generation=generation+1 WHERE execution_workspace_id=NEW.workspace_id;
END;
CREATE TRIGGER binding_capabilities_insert AFTER INSERT ON workspace_capabilities BEGIN
 INSERT INTO workspace_policy_versions
 SELECT NEW.workspace_id,revision+1,NEW.policy_json FROM current_workspace_policies
 WHERE workspace_id=NEW.workspace_id AND policy_json IS NOT NEW.policy_json;
END;
CREATE TRIGGER binding_capabilities_update AFTER UPDATE ON workspace_capabilities BEGIN
 INSERT INTO workspace_policy_versions
 SELECT NEW.workspace_id,revision+1,NEW.policy_json FROM current_workspace_policies
 WHERE workspace_id=NEW.workspace_id AND policy_json IS NOT NEW.policy_json;
END;
CREATE TRIGGER binding_capabilities_delete AFTER DELETE ON workspace_capabilities BEGIN
 INSERT INTO workspace_policy_versions
 SELECT OLD.workspace_id,revision+1,'{"version":1,"memory_search":true,"remote_recall":true,"schedules":true,"web_search":true}' FROM current_workspace_policies
 WHERE workspace_id=OLD.workspace_id AND EXISTS(SELECT 1 FROM workspaces WHERE id=OLD.workspace_id) AND policy_json IS NOT '{"version":1,"memory_search":true,"remote_recall":true,"schedules":true,"web_search":true}';
END;
CREATE VIEW conversation_membership_targets AS
 SELECT b.session_id,b.legacy_workspace_id AS source_workspace_id,
 CASE WHEN state.initialized=0 THEN 'unresolved'
      WHEN mode.mode_json IS NULL THEN 'mode_unavailable'
      WHEN json_extract(mode.mode_json,'$.repository')=1
       AND substr(w.id,1,length(w.host_id)+1)=w.host_id||':' THEN 'member'
      ELSE 'none' END AS resolution,
 CASE WHEN mode.mode_json IS NULL THEN
        CASE WHEN previous.source_workspace_id=b.legacy_workspace_id THEN previous.project_workspace_id ELSE NULL END
      WHEN json_extract(mode.mode_json,'$.repository')=1
       AND substr(w.id,1,length(w.host_id)+1)=w.host_id||':' THEN w.id
      ELSE NULL END AS project_workspace_id
 FROM conversation_bindings b JOIN workspaces w ON w.id=b.legacy_workspace_id
 CROSS JOIN binding_catalog_state state
 LEFT JOIN current_mode_policies mode ON mode.mode_id=w.kind
 LEFT JOIN conversation_project_memberships previous ON previous.session_id=b.session_id;
CREATE TRIGGER binding_project_insert AFTER INSERT ON conversation_bindings BEGIN
INSERT INTO conversation_project_memberships(session_id,source_workspace_id,project_workspace_id,resolution)
 SELECT session_id,source_workspace_id,project_workspace_id,resolution FROM conversation_membership_targets WHERE session_id=NEW.session_id
 ON CONFLICT(session_id) DO UPDATE SET
   revision=conversation_project_memberships.revision+(
     conversation_project_memberships.resolution!='unresolved' AND
     (conversation_project_memberships.resolution IS NOT excluded.resolution
       OR conversation_project_memberships.project_workspace_id IS NOT excluded.project_workspace_id)),
   source_workspace_id=excluded.source_workspace_id,
   project_workspace_id=excluded.project_workspace_id,resolution=excluded.resolution;
END;
CREATE TRIGGER binding_project_mapping AFTER UPDATE OF legacy_workspace_id,mode_id ON conversation_bindings BEGIN
INSERT INTO conversation_project_memberships(session_id,source_workspace_id,project_workspace_id,resolution)
 SELECT session_id,source_workspace_id,project_workspace_id,resolution FROM conversation_membership_targets WHERE session_id=NEW.session_id
 ON CONFLICT(session_id) DO UPDATE SET
   revision=conversation_project_memberships.revision+(
     conversation_project_memberships.resolution!='unresolved' AND
     (conversation_project_memberships.resolution IS NOT excluded.resolution
       OR conversation_project_memberships.project_workspace_id IS NOT excluded.project_workspace_id)),
   source_workspace_id=excluded.source_workspace_id,
   project_workspace_id=excluded.project_workspace_id,resolution=excluded.resolution;
END;
CREATE TRIGGER binding_mode_policy_changed AFTER INSERT ON mode_policy_versions
 WHEN (SELECT initialized FROM binding_catalog_state WHERE id=1)=1 BEGIN
 UPDATE conversation_bindings SET generation=generation+1 WHERE mode_id=NEW.mode_id;
END;
CREATE TRIGGER binding_mode_policy_immutable BEFORE UPDATE ON mode_policy_versions BEGIN
 SELECT RAISE(ABORT,'Mode policy versions are immutable');
END;
CREATE TRIGGER binding_mode_policy_retained BEFORE DELETE ON mode_policy_versions BEGIN
 SELECT RAISE(ABORT,'Mode policy versions are retained');
END;
CREATE TRIGGER binding_workspace_policy_immutable BEFORE UPDATE ON workspace_policy_versions BEGIN
 SELECT RAISE(ABORT,'Workspace policy versions are immutable');
END;
CREATE TRIGGER binding_workspace_policy_retained BEFORE DELETE ON workspace_policy_versions
 WHEN EXISTS(SELECT 1 FROM workspaces WHERE id=OLD.workspace_id) BEGIN
 SELECT RAISE(ABORT,'Workspace policy versions belong to the workspace');
END;
CREATE TRIGGER memory_version_context_immutable BEFORE UPDATE ON memory_version_contexts BEGIN
 SELECT RAISE(ABORT,'Memory version origins are immutable');
END;
CREATE TRIGGER memory_proposal_context_immutable BEFORE UPDATE ON memory_proposal_contexts BEGIN
 SELECT RAISE(ABORT,'Memory proposal origins are immutable');
END;
CREATE TRIGGER memory_version_context_scrub AFTER UPDATE OF content ON memory_log
 WHEN NEW.content IS NULL BEGIN
 DELETE FROM memory_version_contexts WHERE log_seq=NEW.seq;
END;
CREATE TRIGGER memory_proposal_context_scrub AFTER UPDATE OF quote,sources_json ON memory_proposals
 WHEN NEW.quote='' AND NEW.sources_json='{}' BEGIN
 DELETE FROM memory_proposal_contexts WHERE proposal_id=NEW.id;
END;
CREATE TRIGGER command_environment_immutable BEFORE UPDATE ON command_environments BEGIN
 SELECT RAISE(ABORT,'Command environments are immutable');
END;
CREATE INDEX transition_previews_session ON conversation_transition_previews(session_id);
CREATE TRIGGER transition_preview_immutable BEFORE UPDATE ON conversation_transition_previews BEGIN
 SELECT RAISE(ABORT,'Transition previews are immutable');
END;
CREATE UNIQUE INDEX conversation_node_fence_active ON conversation_node_fences(session_id) WHERE state='fenced';
CREATE TRIGGER conversation_node_fence_immutable BEFORE UPDATE OF owner_user,operation_id,session_id,intent_digest,created_at ON conversation_node_fences BEGIN
 SELECT RAISE(ABORT,'Node fence identities are immutable');
END;
CREATE TRIGGER conversation_node_fence_retained BEFORE DELETE ON conversation_node_fences BEGIN
 SELECT RAISE(ABORT,'Node fence receipts are retained');
END;
CREATE TRIGGER conversation_node_fence_closed BEFORE UPDATE OF state ON conversation_node_fences WHEN NEW.state!=OLD.state AND NOT(
 (OLD.state='fenced' AND NEW.state IN ('installed','released'))
 OR (NEW.state='deleted' AND NOT EXISTS(SELECT 1 FROM sessions WHERE id=OLD.session_id))) BEGIN
 SELECT RAISE(ABORT,'A Node fence ends only by installation, release or canonical session deletion');
END;
CREATE UNIQUE INDEX conversation_transition_acceptance_active ON conversation_transition_acceptances(session_id) WHERE state NOT IN ('deleted','installed','released');
CREATE TRIGGER conversation_transition_acceptance_immutable BEFORE UPDATE OF owner_user,operation_id,session_id,intent_hash,created_at ON conversation_transition_acceptances BEGIN
 SELECT RAISE(ABORT,'Accepted transition identities are immutable');
END;
CREATE TRIGGER conversation_transition_acceptance_retained BEFORE DELETE ON conversation_transition_acceptances BEGIN
 SELECT RAISE(ABORT,'Accepted transition identities are retained');
END;
CREATE TRIGGER conversation_transition_acceptance_session_deleted AFTER DELETE ON sessions BEGIN
 UPDATE conversation_transition_acceptances SET state='deleted',frozen_json=NULL WHERE session_id=OLD.id;
END;
CREATE TRIGGER conversation_node_fence_session_deleted AFTER DELETE ON sessions BEGIN
 UPDATE conversation_node_fences SET state='deleted' WHERE session_id=OLD.id;
END;
CREATE TRIGGER conversation_transition_progress_session_deleted AFTER DELETE ON sessions BEGIN
 DELETE FROM conversation_transition_progress WHERE session_id=OLD.id;
END;
CREATE TRIGGER conversation_operation_authority_immutable BEFORE UPDATE ON conversation_operation_authorities
WHEN NEW.token IS NOT OLD.token OR NEW.deadline_at IS NOT OLD.deadline_at OR NEW.revision IS NOT OLD.revision
 OR NEW.issued_at IS NOT OLD.issued_at OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL BEGIN
 SELECT RAISE(ABORT,'Operation authority is immutable except for one revocation');
END;
CREATE TRIGGER conversation_operation_authority_session_deleted AFTER DELETE ON sessions BEGIN
 DELETE FROM conversation_operation_authorities WHERE session_id=OLD.id;
END;
CREATE TRIGGER conversation_transition_cancellation_immutable BEFORE UPDATE ON conversation_transition_cancellations BEGIN
 SELECT RAISE(ABORT,'A cancellation intent is immutable');
END;
CREATE TRIGGER conversation_transition_cancellation_session_deleted AFTER DELETE ON sessions BEGIN
 DELETE FROM conversation_transition_cancellations WHERE session_id=OLD.id;
END;
CREATE TRIGGER submission_void_needs_unadmitted_attempt BEFORE INSERT ON conversation_submission_voids
WHEN NOT EXISTS(SELECT 1 FROM conversation_submission_dispatches d
  WHERE d.owner_user=NEW.owner_user AND d.operation_id=NEW.operation_id AND d.command_id=NEW.command_id
    AND d.input_hash=NEW.input_hash AND d.admitted_at IS NULL AND d.stop_requested=0
    AND d.state IN ('dispatched','outcome_unknown')) BEGIN
 SELECT RAISE(ABORT,'A void needs an unadmitted first-message attempt');
END;
CREATE TRIGGER submission_void_answered_once BEFORE UPDATE ON conversation_submission_voids
WHEN OLD.result IS NOT NULL OR NEW.owner_user!=OLD.owner_user OR NEW.operation_id!=OLD.operation_id
  OR NEW.command_id!=OLD.command_id OR NEW.input_hash!=OLD.input_hash OR NEW.requested_at!=OLD.requested_at BEGIN
 SELECT RAISE(ABORT,'A first-message void request is answered once');
END;
CREATE TRIGGER submission_void_retained BEFORE DELETE ON conversation_submission_voids BEGIN
 SELECT RAISE(ABORT,'A first-message void request is retained');
END;
CREATE TRIGGER submission_void_blocks_dispatch BEFORE INSERT ON conversation_submission_dispatches
WHEN EXISTS(SELECT 1 FROM conversation_submission_voids WHERE command_id=NEW.command_id) BEGIN
 SELECT RAISE(ABORT,'command_voided');
END;
CREATE TRIGGER submission_void_blocks_redispatch BEFORE UPDATE OF command_id,state ON conversation_submission_dispatches
WHEN NEW.state='dispatched' AND (NEW.command_id!=OLD.command_id OR OLD.state!='dispatched')
  AND EXISTS(SELECT 1 FROM conversation_submission_voids WHERE command_id=NEW.command_id) BEGIN
 SELECT RAISE(ABORT,'command_voided');
END;
CREATE TRIGGER submission_void_blocks_command BEFORE INSERT ON commands
WHEN EXISTS(SELECT 1 FROM conversation_submission_voids WHERE command_id=NEW.id) BEGIN
 SELECT RAISE(ABORT,'command_voided');
END;
CREATE TRIGGER conversation_transition_void_needs_unknown_outcome BEFORE INSERT ON conversation_transition_voids
WHEN NOT EXISTS(SELECT 1 FROM conversation_transition_acceptances a
  WHERE a.owner_user=NEW.owner_user AND a.operation_id=NEW.operation_id AND a.session_id=NEW.session_id AND a.state='outcome_unknown')
  OR NOT EXISTS(SELECT 1 FROM conversation_transition_cancellations c
  WHERE c.owner_user=NEW.owner_user AND c.operation_id=NEW.operation_id AND c.session_id=NEW.session_id) BEGIN
 SELECT RAISE(ABORT,'A void needs an unknown outcome and a recorded cancellation');
END;
CREATE TRIGGER conversation_transition_void_answered_once BEFORE UPDATE ON conversation_transition_voids
WHEN OLD.result IS NOT NULL OR NEW.owner_user!=OLD.owner_user OR NEW.operation_id!=OLD.operation_id
  OR NEW.session_id!=OLD.session_id OR NEW.node_id!=OLD.node_id OR NEW.plan_hash!=OLD.plan_hash
  OR NEW.requested_at!=OLD.requested_at
  OR (NEW.result IS NOT NULL AND NOT EXISTS(SELECT 1 FROM conversation_transition_acceptances a
    WHERE a.owner_user=OLD.owner_user AND a.operation_id=OLD.operation_id AND a.state='outcome_unknown')) BEGIN
 SELECT RAISE(ABORT,'A transition void request is answered once');
END;
CREATE TRIGGER conversation_transition_void_retained BEFORE DELETE ON conversation_transition_voids BEGIN
 SELECT RAISE(ABORT,'A transition void request is retained');
END;
CREATE TRIGGER conversation_transition_acceptance_progress BEFORE UPDATE ON conversation_transition_acceptances WHEN
 (NEW.frozen_json IS NOT OLD.frozen_json AND NOT(NEW.state='deleted' AND NEW.frozen_json IS NULL AND NOT EXISTS(SELECT 1 FROM sessions WHERE id=OLD.session_id))) OR
 NOT(NEW.state=OLD.state OR (OLD.state='accepted' AND NEW.state='outcome_unknown') OR (OLD.state IN ('accepted','outcome_unknown') AND NEW.state='node_fenced')
  OR (OLD.state='node_fenced' AND NEW.state IN ('installed','released')) OR (OLD.state='accepted' AND NEW.state='released')
  OR (OLD.state='outcome_unknown' AND NEW.state='released' AND EXISTS(SELECT 1 FROM conversation_transition_voids v
      WHERE v.owner_user=OLD.owner_user AND v.operation_id=OLD.operation_id AND v.session_id=OLD.session_id AND v.result='voided'))
  OR (NEW.state='deleted' AND NOT EXISTS(SELECT 1 FROM sessions WHERE id=OLD.session_id))) BEGIN
 SELECT RAISE(ABORT,'Accepted transitions cannot reopen or change intent');
END;
CREATE TRIGGER conversation_transition_void_blocks_fenced BEFORE UPDATE OF state ON conversation_transition_acceptances
WHEN NEW.state='node_fenced' AND EXISTS(SELECT 1 FROM conversation_transition_voids v
  WHERE v.owner_user=OLD.owner_user AND v.operation_id=OLD.operation_id AND v.result='voided') BEGIN
 SELECT RAISE(ABORT,'A voided transition has no Node fence');
END;
CREATE TRIGGER conversation_transition_void_blocks_fence_receipt BEFORE INSERT ON conversation_node_fences
WHEN EXISTS(SELECT 1 FROM conversation_transition_voids v
  WHERE v.owner_user=NEW.owner_user AND v.operation_id=NEW.operation_id AND v.result='voided') BEGIN
 SELECT RAISE(ABORT,'A voided transition has no Node fence');
END;
CREATE INDEX usage_events_owner_at ON usage_events(owner_user, at);
CREATE INDEX usage_events_actor_at ON usage_events(actor_kind, actor_id, at);
CREATE INDEX budget_reservations_owner ON budget_reservations(owner_user, month_start, day_start, state);
CREATE INDEX budget_reservations_pot ON budget_reservations(pot_id, month_start, day_start, state);
CREATE INDEX pots_owner ON pots(owner_user, state);
CREATE INDEX pot_responsibilities_pot ON pot_responsibilities(pot_id, position);
CREATE INDEX pot_wakes_pending ON pot_wakes(pot_id, state, created_at);
CREATE UNIQUE INDEX pot_wakes_in_flight ON pot_wakes(pot_id) WHERE state IN ('delivering','delivered');
CREATE UNIQUE INDEX threads_direct ON threads(owner_user, pot_a) WHERE kind='direct';
CREATE UNIQUE INDEX threads_pot_dm ON threads(owner_user, pot_a, pot_b) WHERE kind='pot_dm';
CREATE INDEX threads_owner ON threads(owner_user, updated_at);
CREATE INDEX pot_works_pot ON pot_works(pot_id, state);
CREATE INDEX pot_works_owner ON pot_works(owner_user, created_at DESC);
CREATE INDEX pot_work_instructions_work ON pot_work_instructions(work_id, created_at);
CREATE INDEX pot_reminders_due ON pot_reminders(state, due_at) WHERE state='pending';
CREATE INDEX pot_reminders_pot ON pot_reminders(pot_id, state);
CREATE INDEX budget_requests_owner ON budget_requests(owner_user, state, created_at DESC);
CREATE UNIQUE INDEX budget_requests_open ON budget_requests(pot_id) WHERE state='pending';
CREATE INDEX obs_events_created ON obs_events(created_at);
CREATE INDEX obs_notifications_owner ON obs_notifications(owner_user, state, updated_at DESC);
CREATE UNIQUE INDEX obs_dispatches_active ON obs_dispatches(owner_user, purpose_key) WHERE state='active';
CREATE INDEX pot_handovers_owner ON pot_handovers(owner_user, state, created_at DESC);
CREATE INDEX pot_handover_items_key ON pot_handover_items(item_key);
CREATE INDEX causal_roots_owner ON causal_roots(owner_user, created_at DESC);
CREATE INDEX causal_root_events_root ON causal_root_events(root_id, at);
CREATE INDEX causal_root_events_pair ON causal_root_events(pot_id, peer_pot_id, at);
CREATE INDEX root_reservations_root ON root_reservations(root_id);
CREATE INDEX pot_memory_pot ON pot_memory(pot_id, created_at);
CREATE INDEX pot_past_sessions_pot ON pot_past_sessions(pot_id);
CREATE INDEX pot_activity_owner ON pot_activity(owner_user, at DESC);
CREATE INDEX pot_activity_pot ON pot_activity(pot_id, at DESC);
CREATE INDEX pot_known_urls_age ON pot_known_urls(pot_id, created_at);
CREATE TRIGGER pot_known_urls_cap AFTER INSERT ON pot_known_urls BEGIN
 DELETE FROM pot_known_urls WHERE rowid IN (
  SELECT rowid FROM pot_known_urls WHERE pot_id=NEW.pot_id
  ORDER BY created_at DESC, rowid DESC LIMIT -1 OFFSET 1000
 );
END;
CREATE INDEX pot_work_tombstones_owner ON pot_work_tombstones(owner_user, created_at);
CREATE INDEX effect_approvals_owner ON effect_approvals(owner_user, state, created_at DESC);
CREATE INDEX effect_approvals_pot ON effect_approvals(pot_id, state);
CREATE INDEX effect_approvals_session ON effect_approvals(session_id) WHERE pot_id IS NULL;
CREATE INDEX effect_grants_pot ON effect_grants(pot_id, expires_at);
CREATE INDEX effect_grants_session ON effect_grants(scope_id) WHERE pot_id IS NULL;
CREATE VIEW effect_approval_states AS
 SELECT a.*, a.rowid AS approval_order, t.deleted_pot_name AS deleted_pot_name,
 CASE WHEN a.state IN ('pending','allowed_once','allowed_for') AND (
   (p.id IS NOT NULL AND a.pot_revision != p.revision)
   OR a.created_at <= CAST(unixepoch('subsec') * 1000 AS INTEGER) - 86400000
 ) THEN 'expired' ELSE a.state END AS effective_state
 FROM effect_approvals a
 LEFT JOIN pots p ON p.id=a.pot_id
 LEFT JOIN pot_work_tombstones t ON a.pot_id IS NULL AND t.session_id=a.session_id;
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
CREATE INDEX deleted_pot_appearances_thread ON deleted_pot_appearances(direct_thread_id);
CREATE TRIGGER pot_wakes_reply_version AFTER UPDATE ON pot_wakes
WHEN OLD.phase IS NOT NEW.phase
BEGIN
 UPDATE pot_wakes SET reply_version=reply_version+1 WHERE id=NEW.id;
END;
CREATE INDEX pot_wakes_thread ON pot_wakes(thread_id, created_at)
 WHERE thread_id IS NOT NULL;
CREATE INDEX messages_wake ON messages(wake_id) WHERE wake_id IS NOT NULL;
CREATE INDEX pot_handovers_message ON pot_handovers(message_id)
 WHERE message_id IS NOT NULL;
CREATE UNIQUE INDEX run_check_rounds_run_ended ON run_check_rounds(session_id, run_id) WHERE trigger='run_ended';
CREATE INDEX run_check_rounds_session ON run_check_rounds(session_id, started_at DESC);
CREATE INDEX run_check_rounds_open ON run_check_rounds(deadline_at) WHERE outcome='checking';
CREATE INDEX pot_session_cleanups_thread ON pot_session_cleanups(thread_id);
CREATE INDEX causal_roots_suspended ON causal_roots(owner_user, initiator_pot)
 WHERE state='suspended';
CREATE INDEX budget_reservations_open ON budget_reservations(owner_user, day_start, pot_id)
 WHERE state IN ('held','charged');
CREATE INDEX update_activity_owner ON update_activity(owner_user, at DESC);
CREATE INDEX trash_owner ON trash(owner_user, deleted_at DESC);
CREATE INDEX deletion_records_owner ON deletion_records(owner_user, at DESC);
CREATE TRIGGER trash_work_removed AFTER DELETE ON sessions
 WHEN EXISTS(SELECT 1 FROM trash WHERE kind='work' AND ref=OLD.id) BEGIN
 INSERT INTO deletion_records(id,owner_user,at,action,kind,ref,actor,device_id)
 SELECT 'del_'||lower(hex(randomblob(16))),owner_user,CAST(unixepoch('subsec')*1000 AS INTEGER),
  'removed',kind,ref,COALESCE(removed_by,'user'),removed_device
 FROM trash WHERE kind='work' AND ref=OLD.id;
 DELETE FROM trash WHERE kind='work' AND ref=OLD.id;
END;
CREATE TRIGGER trash_pot_removed AFTER DELETE ON pots
 WHEN EXISTS(SELECT 1 FROM trash WHERE kind='pot' AND ref=OLD.id) BEGIN
 INSERT INTO deletion_records(id,owner_user,at,action,kind,ref,actor,device_id)
 SELECT 'del_'||lower(hex(randomblob(16))),owner_user,CAST(unixepoch('subsec')*1000 AS INTEGER),
  'removed',kind,ref,COALESCE(removed_by,'user'),removed_device
 FROM trash WHERE kind='pot' AND ref=OLD.id;
 DELETE FROM trash WHERE kind='pot' AND ref=OLD.id;
END;
CREATE TRIGGER trash_group_removed AFTER DELETE ON threads
 WHEN EXISTS(SELECT 1 FROM trash WHERE kind='group' AND ref=OLD.id) BEGIN
 INSERT INTO deletion_records(id,owner_user,at,action,kind,ref,actor,device_id)
 SELECT 'del_'||lower(hex(randomblob(16))),owner_user,CAST(unixepoch('subsec')*1000 AS INTEGER),
  'removed',kind,ref,COALESCE(removed_by,'user'),removed_device
 FROM trash WHERE kind='group' AND ref=OLD.id;
 DELETE FROM trash WHERE kind='group' AND ref=OLD.id;
END;
CREATE VIEW unavailable_sessions AS
 SELECT session_id FROM session_deletions
 UNION ALL SELECT ref FROM trash WHERE kind='work';
CREATE INDEX chat_files_message ON chat_files(message_id, position) WHERE message_id IS NOT NULL;
CREATE INDEX chat_files_thread ON chat_files(thread_id);
CREATE INDEX chat_files_owner ON chat_files(owner_user, created_at DESC);
CREATE INDEX chat_files_content ON chat_files(owner_user, sha256);
PRAGMA user_version = 1155;
