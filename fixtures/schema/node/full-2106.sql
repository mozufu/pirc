-- A pirc schema fixture at schema version 2106 (pirc-migrations).
-- Load it with fixture::load; it is data for tests, not a backup.
CREATE TABLE workspaces (
  id TEXT PRIMARY KEY,
  host_id TEXT NOT NULL,
  display_name TEXT NOT NULL,
  canonical_path TEXT NOT NULL UNIQUE,
  defaults_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  -- 'directory' or 'chat'
  kind TEXT NOT NULL DEFAULT 'directory'
);
CREATE TABLE sessions (
  id TEXT PRIMARY KEY,
  workspace_id TEXT NOT NULL REFERENCES workspaces(id),
  -- The agent's own session id (`get_state`), for `--continue`.
  pi_session_id TEXT,
  private_session_path TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  -- 'user' or 'auto' (a placeholder or generated title)
  name_source TEXT NOT NULL DEFAULT 'user',
  -- 'stopped', 'starting', 'ready' or 'failed'
  runner_state TEXT NOT NULL DEFAULT 'stopped',
  runner_epoch INTEGER NOT NULL DEFAULT 0,
  partial_output_lost INTEGER NOT NULL DEFAULT 0,
  owner_user TEXT,
  node_id TEXT,
  pinned_at INTEGER,
  settled_at INTEGER,
  activity_at INTEGER,
  read_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE runs (
  id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL REFERENCES sessions(id),
  -- queued, running, waiting_input, stopping (open); succeeded, failed,
  -- cancelled, interrupted
  status TEXT NOT NULL,
  started_at INTEGER,
  ended_at INTEGER,
  failure_reason TEXT,
  created_at INTEGER NOT NULL
);
CREATE TABLE commands (
  id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL REFERENCES sessions(id),
  payload_hash TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  -- received, dispatched, accepted, rejected, outcome_unknown
  status TEXT NOT NULL,
  result_json TEXT,
  error_text TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE interactions (
  id TEXT PRIMARY KEY,
  rpc_id TEXT NOT NULL,
  session_id TEXT NOT NULL REFERENCES sessions(id),
  runner_epoch INTEGER NOT NULL,
  kind TEXT NOT NULL,
  -- pending, answered, cancelled, expired, stale
  status TEXT NOT NULL,
  request_json TEXT NOT NULL,
  answer_json TEXT,
  expires_at INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  answered_at INTEGER,
  -- The client that answered (its clientId), and when the question ended for
  -- any reason, so every device can say what happened.
  answered_by TEXT,
  resolved_at INTEGER,
  UNIQUE(session_id, runner_epoch, rpc_id)
);
CREATE TABLE leases (
  session_id TEXT PRIMARY KEY REFERENCES sessions(id),
  client_id TEXT NOT NULL,
  generation INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  owner_user TEXT
);
CREATE TABLE uploads (
  id TEXT PRIMARY KEY,
  owner_user TEXT NOT NULL,
  mime_type TEXT NOT NULL,
  byte_size INTEGER NOT NULL,
  storage_name TEXT NOT NULL UNIQUE,
  sha256 TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  filename TEXT,
  -- 'image' or 'file'
  kind TEXT NOT NULL DEFAULT 'image',
  -- Where it was uploaded; it is usable in that workspace only and is
  -- deleted with it. NULL for uploads older than schema 2001.
  workspace_id TEXT,
  session_id TEXT
);
CREATE TABLE workspace_trust (
  workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id) ON DELETE CASCADE,
  project_hash TEXT NOT NULL,
  trusted_by TEXT NOT NULL,
  trusted_at INTEGER NOT NULL
);
CREATE TABLE workspace_deletions (
  workspace_id TEXT PRIMARY KEY,
  owner_user TEXT NOT NULL,
  -- 'deleting' or 'deleted'
  status TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE session_deletions (
  session_id TEXT PRIMARY KEY,
  owner_user TEXT NOT NULL,
  -- 'deleting' or 'deleted'
  status TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE checkpoint_intents (
  job TEXT PRIMARY KEY, owner TEXT NOT NULL, source_session TEXT NOT NULL,
  capture TEXT NOT NULL, expected_revision INTEGER NOT NULL,
  accept_unresolved INTEGER NOT NULL, scope_json TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE checkpoint_workspaces (
  workspace_id TEXT PRIMARY KEY,
  job TEXT NOT NULL UNIQUE REFERENCES checkpoint_intents(job),
  owner TEXT NOT NULL,
  session_id TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL
);
CREATE TABLE session_creations (
  owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
  workspace_id TEXT NOT NULL, submission_hash TEXT NOT NULL,
  session_id TEXT NOT NULL UNIQUE,
  state TEXT NOT NULL CHECK(state IN ('reserved', 'ready')),
  created_at INTEGER NOT NULL,
  PRIMARY KEY(owner_user, operation_id)
);
CREATE TABLE creation_uploads (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL, attachment_id TEXT NOT NULL,
 session_id TEXT NOT NULL, upload_id TEXT NOT NULL UNIQUE,
 request_hash TEXT NOT NULL, upload_json TEXT CHECK(upload_json IS NULL OR json_valid(upload_json)),
 state TEXT NOT NULL CHECK(state IN ('reserved','ready','deleted')), created_at INTEGER NOT NULL,
 CHECK((state='deleted' AND upload_json IS NULL) OR (state!='deleted' AND upload_json IS NOT NULL)),
 PRIMARY KEY(owner_user,operation_id,attachment_id)
);
CREATE TABLE creation_initial_admissions (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL UNIQUE, command_id TEXT UNIQUE, input_hash TEXT,
 stop_requested INTEGER NOT NULL DEFAULT 0 CHECK(stop_requested IN (0,1)),
 stop_confirmed INTEGER NOT NULL DEFAULT 0 CHECK(stop_confirmed IN (0,1)),
 created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id),
 CHECK((command_id IS NULL)=(input_hash IS NULL)),
 CHECK(stop_confirmed<=stop_requested)
);
CREATE TABLE creation_cancellations (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL, submission_hash TEXT NOT NULL,
 session_id TEXT, complete INTEGER NOT NULL DEFAULT 0 CHECK(complete IN (0,1)),
 last_error_code TEXT, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE creation_pre_stops (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL, submission_hash TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user, operation_id)
);
CREATE TABLE creation_admission_attempts (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 command_id TEXT NOT NULL UNIQUE, input_hash TEXT NOT NULL,
 previous_command_id TEXT, created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id,command_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES creation_initial_admissions(owner_user,operation_id),
 CHECK(previous_command_id IS NULL OR previous_command_id!=command_id)
);
CREATE TABLE command_environments (
 command_id TEXT PRIMARY KEY REFERENCES commands(id) ON DELETE CASCADE,
 binding_json TEXT NOT NULL CHECK(json_valid(binding_json))
);
CREATE TABLE upload_origins (
 upload_id TEXT PRIMARY KEY REFERENCES uploads(id) ON DELETE CASCADE,
 version INTEGER NOT NULL CHECK(version=1),
 scope TEXT NOT NULL CHECK(scope IN ('workspace','conversation','legacy_owner')),
 node_id TEXT,
 mode_id TEXT,
 upload_json TEXT NOT NULL CHECK(json_valid(upload_json))
);
CREATE TABLE host_command_runs (
 id TEXT PRIMARY KEY,
 session_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL,
 runner_epoch INTEGER NOT NULL,
 incarnation TEXT NOT NULL,
 request_id TEXT NOT NULL,
 state TEXT NOT NULL CHECK(state IN ('launching','running','not_started','settled','unconfirmed')),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL,
 binding_generation INTEGER
);
CREATE TABLE host_command_resources (
 run_id TEXT PRIMARY KEY REFERENCES host_command_runs(id),
 paths_json TEXT NOT NULL CHECK(json_valid(paths_json) AND json_type(paths_json)='array')
);
CREATE TABLE terminal_runs (
 id TEXT PRIMARY KEY,
 session_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL,
 cwd TEXT NOT NULL,
 incarnation TEXT NOT NULL,
 state TEXT NOT NULL CHECK(state IN ('launching','running','not_started','settled','unconfirmed')),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL,
 binding_generation INTEGER
);
CREATE TABLE browser_groups (
 id TEXT PRIMARY KEY,
 session_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL,
 root TEXT NOT NULL,
 incarnation TEXT NOT NULL,
 state TEXT NOT NULL CHECK(state IN ('active','settled','unconfirmed')),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL,
 binding_generation INTEGER
);
CREATE TABLE host_execution_approvals (
 interaction_id TEXT PRIMARY KEY,
 execution_path TEXT NOT NULL CHECK(execution_path='host_management'),
 session_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL,
 runner_epoch INTEGER NOT NULL,
 incarnation TEXT NOT NULL,
 request_id TEXT NOT NULL,
 intent_hash TEXT NOT NULL CHECK(length(intent_hash)=64),
 run_id TEXT UNIQUE REFERENCES host_command_runs(id),
 created_at INTEGER NOT NULL,
 UNIQUE(session_id,runner_epoch,incarnation,request_id)
);
CREATE TABLE sandbox_launches (
 launch_id TEXT PRIMARY KEY,
 session_id TEXT NOT NULL,
 workspace_id TEXT NOT NULL,
 runner_epoch INTEGER NOT NULL,
 incarnation TEXT NOT NULL,
 state TEXT NOT NULL CHECK(state IN ('launching','running','unconfirmed','terminated','not_started','legacy_untracked')),
 identity_json TEXT CHECK(identity_json IS NULL OR json_valid(identity_json)),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL,
 guard_state TEXT NOT NULL DEFAULT 'untracked' CHECK(guard_state IN ('untracked','waiting','released','denied')),
 resource_kind TEXT NOT NULL CHECK(resource_kind IN ('agent','terminal')),
 -- C2: every new launch or effect records the binding generation it ran under,
 -- in its own insert, before spawn. NULL means unattributed evidence; it is
 -- never assigned afterwards by time or workspace.
 binding_generation INTEGER,
 CHECK(state!='terminated' OR identity_json IS NOT NULL),
 CHECK(state!='not_started' OR identity_json IS NULL)
);
CREATE TABLE terminal_io_owners (
 incarnation TEXT PRIMARY KEY,
 identity_json TEXT NOT NULL CHECK(json_valid(identity_json)),
 state TEXT NOT NULL CHECK(state IN ('captured','gone')),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL
);
CREATE TABLE terminal_host_requests (
 id TEXT PRIMARY KEY,
 owner_user TEXT NOT NULL,
 session_id TEXT NOT NULL,
 request_id TEXT NOT NULL,
 incarnation TEXT NOT NULL,
 intent_hash TEXT NOT NULL CHECK(length(intent_hash)=64),
 review_json TEXT NOT NULL CHECK(json_valid(review_json)),
 created_at INTEGER NOT NULL,
 expires_at INTEGER NOT NULL,
 run_id TEXT UNIQUE REFERENCES terminal_runs(id),
 terminal_id TEXT UNIQUE,
 error_code TEXT,
 acknowledged_at INTEGER,
 acknowledged_by TEXT,
 UNIQUE(owner_user,session_id,request_id),
 CHECK((run_id IS NULL)=(terminal_id IS NULL))
);
CREATE TABLE terminal_work_requests (
 owner_user TEXT NOT NULL,
 session_id TEXT NOT NULL,
 request_id TEXT NOT NULL,
 incarnation TEXT NOT NULL,
 workspace_id TEXT NOT NULL,
 runner_epoch INTEGER NOT NULL,
 cwd TEXT NOT NULL,
 intent_hash TEXT NOT NULL CHECK(length(intent_hash)=64),
 state TEXT NOT NULL CHECK(state IN ('accepted','not_started','outcome_unknown')),
 error_code TEXT,
 run_id TEXT UNIQUE REFERENCES terminal_runs(id),
 terminal_id TEXT UNIQUE,
 created_at INTEGER NOT NULL,
 -- A user may acknowledge an unconfirmed start once. It only hides the request
 -- from discovery: the outcome, run evidence and transition blocks are unchanged.
 acknowledged_at INTEGER,
 acknowledged_by TEXT,
 PRIMARY KEY(owner_user,session_id,request_id),
 CHECK((run_id IS NULL)=(terminal_id IS NULL)),
 CHECK(state!='not_started' OR run_id IS NULL)
);
CREATE TABLE session_binding_generations (
 session_id TEXT NOT NULL,
 generation INTEGER NOT NULL CHECK(generation>=1),
 workspace_id TEXT NOT NULL,
 coverage TEXT NOT NULL CHECK(coverage IN ('legacy','complete')),
 start_epoch INTEGER NOT NULL CHECK(start_epoch>=0),
 started_at INTEGER NOT NULL CHECK(started_at>=0),
 operation_id TEXT,
 PRIMARY KEY(session_id,generation),
 CHECK((generation=1)=(operation_id IS NULL))
);
CREATE TABLE execution_fences (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 intent_json TEXT NOT NULL CHECK(json_valid(intent_json)),
 state TEXT NOT NULL CHECK(state IN ('fenced','stopping','blocked','supervisor_drained','installed','released','deleted')),
 error_code TEXT,
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL,
 -- C3: a durable cancellation request on the fence itself. Release, drain and
 -- installation serialize on this row; a request never clears and blocks install.
 cancel_requested_at INTEGER,
 cancel_reason TEXT,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE execution_fence_targets (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 target_json TEXT NOT NULL CHECK(json_valid(target_json)),
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE transition_acknowledgements (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 digest TEXT NOT NULL CHECK(length(digest)=64),
 items_json TEXT NOT NULL CHECK(json_valid(items_json)),
 client_id TEXT NOT NULL,
 generation INTEGER NOT NULL,
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id,digest)
);
CREATE TABLE environment_events (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 from_workspace_id TEXT NOT NULL,
 to_workspace_id TEXT NOT NULL,
 revocation TEXT NOT NULL CHECK(revocation IN ('confirmed','unproven')),
 state TEXT NOT NULL CHECK(state IN ('pending','sending','delivered','uncertain')),
 created_at INTEGER NOT NULL,
 updated_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE operation_authorities (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 revision INTEGER NOT NULL CHECK(revision>=1),
 token_hash TEXT NOT NULL CHECK(length(token_hash)=64),
 deadline_at INTEGER NOT NULL,
 issued_at INTEGER NOT NULL,
 revoked_at INTEGER,
 PRIMARY KEY(owner_user,operation_id,revision),
 CHECK(deadline_at>issued_at)
);
CREATE TABLE operation_authority_clock (
 id INTEGER PRIMARY KEY CHECK(id=1),
 max_seen_at INTEGER NOT NULL
);
CREATE TABLE revocation_evaluations (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 evaluation_id TEXT NOT NULL,
 digest TEXT NOT NULL CHECK(length(digest)=64),
 status TEXT NOT NULL,
 items_total INTEGER NOT NULL CHECK(items_total>=0),
 items_json TEXT NOT NULL CHECK(json_valid(items_json)),
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id,evaluation_id),
 UNIQUE(owner_user,operation_id,digest)
);
CREATE TABLE folder_grants (
 grant_id TEXT PRIMARY KEY,
 session_id TEXT NOT NULL,
 path TEXT NOT NULL,
 access TEXT NOT NULL CHECK(access IN ('read','write','deny')),
 client_id TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 revoked_at INTEGER
);
CREATE TABLE creation_admission_voids (
 owner_user TEXT NOT NULL, operation_id TEXT NOT NULL,
 command_id TEXT NOT NULL UNIQUE,
 session_id TEXT NOT NULL, input_hash TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id,command_id),
 FOREIGN KEY(owner_user,operation_id) REFERENCES session_creations(owner_user,operation_id)
);
CREATE TABLE execution_fence_voids (
 owner_user TEXT NOT NULL,
 operation_id TEXT NOT NULL,
 session_id TEXT NOT NULL,
 plan_hash TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 PRIMARY KEY(owner_user,operation_id)
);
CREATE TABLE pot_work_sessions (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 trust TEXT NOT NULL CHECK(trust IN ('clean','external')),
 preset TEXT NOT NULL CHECK(preset IN ('strict','standard','trusted')),
 updated_at INTEGER NOT NULL
);
CREATE TABLE pot_sessions (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 pot_id TEXT NOT NULL CHECK(length(pot_id) BETWEEN 1 AND 200)
);
CREATE TABLE kept_browser_pots (
 pot_id TEXT PRIMARY KEY CHECK(length(pot_id) BETWEEN 1 AND 200),
 user TEXT NOT NULL
);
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
CREATE TABLE standalone_folders (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 path TEXT NOT NULL UNIQUE
);
CREATE TABLE standalone_place (
 id INTEGER PRIMARY KEY CHECK(id = 1),
 path TEXT NOT NULL
);
INSERT INTO "workspaces"(rowid,"id","host_id","display_name","canonical_path","defaults_json","created_at","kind") VALUES(1,'w1','n1','Project','/srv/project','{}',1,'directory');
INSERT INTO "sessions"(rowid,"id","workspace_id","pi_session_id","private_session_path","name","name_source","runner_state","runner_epoch","partial_output_lost","owner_user","node_id","pinned_at","settled_at","activity_at","read_at","created_at","updated_at") VALUES(1,'s1','w1',NULL,'/state/sessions/s1.jsonl','Fix the build','user','stopped',0,0,'alice','n1',NULL,NULL,NULL,NULL,2,3);
INSERT INTO "runs"(rowid,"id","session_id","status","started_at","ended_at","failure_reason","created_at") VALUES(1,'r1','s1','succeeded',4,5,NULL,4);
INSERT INTO "commands"(rowid,"id","session_id","payload_hash","payload_json","status","result_json","error_text","created_at","updated_at") VALUES(1,'commands-id','s1','commands-payload_hash','{}','commands-status','{}','commands-error_text',1,1);
INSERT INTO "interactions"(rowid,"id","rpc_id","session_id","runner_epoch","kind","status","request_json","answer_json","expires_at","created_at","answered_at","answered_by","resolved_at") VALUES(1,'interactions-id','interactions-rpc_id','s1',1,'interactions-kind','interactions-status','{}','{}',1,1,1,'interactions-answered_by',1);
INSERT INTO "leases"(rowid,"session_id","client_id","generation","expires_at","updated_at","owner_user") VALUES(1,'s1','leases-client_id',1,1,1,'leases-owner_user');
INSERT INTO "uploads"(rowid,"id","owner_user","mime_type","byte_size","storage_name","sha256","created_at","filename","kind","workspace_id","session_id") VALUES(1,'uploads-id','uploads-owner_user','uploads-mime_type',1,'uploads-storage_name','uploads-sha256',1,'uploads-filename','uploads-kind','uploads-workspace_id','uploads-session_id');
INSERT INTO "workspace_trust"(rowid,"workspace_id","project_hash","trusted_by","trusted_at") VALUES(1,'w1','workspace_trust-project_hash','workspace_trust-trusted_by',1);
INSERT INTO "workspace_deletions"(rowid,"workspace_id","owner_user","status","created_at") VALUES(1,'workspace_deletions-workspace_id','workspace_deletions-owner_user','workspace_deletions-status',1);
INSERT INTO "session_deletions"(rowid,"session_id","owner_user","status","created_at") VALUES(1,'session_deletions-session_id','session_deletions-owner_user','session_deletions-status',1);
INSERT INTO "checkpoint_intents"(rowid,"job","owner","source_session","capture","expected_revision","accept_unresolved","scope_json","created_at") VALUES(1,'checkpoint_intents-job','checkpoint_intents-owner','checkpoint_intents-source_session','checkpoint_intents-capture',1,1,'{}',1);
INSERT INTO "checkpoint_workspaces"(rowid,"workspace_id","job","owner","session_id","created_at") VALUES(1,'checkpoint_workspaces-workspace_id','checkpoint_intents-job','checkpoint_workspaces-owner','checkpoint_workspaces-session_id',1);
INSERT INTO "session_creations"(rowid,"owner_user","operation_id","workspace_id","submission_hash","session_id","state","created_at") VALUES(1,'session_creations-owner_user','session_creations-operation_id','session_creations-workspace_id','session_creations-submission_hash','session_creations-session_id','reserved',1);
INSERT INTO "creation_uploads"(rowid,"owner_user","operation_id","attachment_id","session_id","upload_id","request_hash","upload_json","state","created_at") VALUES(1,'creation_uploads-owner_user','creation_uploads-operation_id','creation_uploads-attachment_id','creation_uploads-session_id','creation_uploads-upload_id','creation_uploads-request_hash','{}','reserved',1);
INSERT INTO "creation_initial_admissions"(rowid,"owner_user","operation_id","session_id","command_id","input_hash","stop_requested","stop_confirmed","created_at","updated_at") VALUES(1,'creation_initial_admissions-owner_user','creation_initial_admissions-operation_id','creation_initial_admissions-session_id','creation_initial_admissions-command_id','creation_initial_admissions-input_hash',0,0,1,1);
INSERT INTO "creation_cancellations"(rowid,"owner_user","operation_id","workspace_id","submission_hash","session_id","complete","last_error_code","created_at","updated_at") VALUES(1,'creation_cancellations-owner_user','creation_cancellations-operation_id','creation_cancellations-workspace_id','creation_cancellations-submission_hash','creation_cancellations-session_id',0,'creation_cancellations-last_error_code',1,1);
INSERT INTO "creation_pre_stops"(rowid,"owner_user","operation_id","workspace_id","submission_hash","created_at") VALUES(1,'creation_pre_stops-owner_user','creation_pre_stops-operation_id','creation_pre_stops-workspace_id','creation_pre_stops-submission_hash',1);
INSERT INTO "creation_admission_attempts"(rowid,"owner_user","operation_id","command_id","input_hash","previous_command_id","created_at") VALUES(1,'creation_initial_admissions-owner_user','creation_initial_admissions-operation_id','creation_admission_attempts-command_id','creation_admission_attempts-input_hash','creation_admission_attempts-previous_command_id',1);
INSERT INTO "command_environments"(rowid,"command_id","binding_json") VALUES(1,'commands-id','{"version":1}');
INSERT INTO "upload_origins"(rowid,"upload_id","version","scope","node_id","mode_id","upload_json") VALUES(1,'uploads-id',1,'workspace',NULL,NULL,'{"id":"uploads-id","ownerUser":"uploads-owner_user","mimeType":"uploads-mime_type","byteSize":1,"storageName":"uploads-storage_name","sha256":"uploads-sha256","kind":"uploads-kind","filename":"uploads-filename","workspaceId":"uploads-workspace_id","sessionId":"uploads-session_id"}');
INSERT INTO "host_command_runs"(rowid,"id","session_id","workspace_id","runner_epoch","incarnation","request_id","state","created_at","updated_at","binding_generation") VALUES(1,'host_command_runs-id','host_command_runs-session_id','host_command_runs-workspace_id',1,'host_command_runs-incarnation','host_command_runs-request_id','launching',1,1,1);
INSERT INTO "host_command_resources"(rowid,"run_id","paths_json") VALUES(1,'host_command_runs-id','[]');
INSERT INTO "terminal_runs"(rowid,"id","session_id","workspace_id","cwd","incarnation","state","created_at","updated_at","binding_generation") VALUES(1,'terminal_runs-id','terminal_runs-session_id','terminal_runs-workspace_id','terminal_runs-cwd','terminal_runs-incarnation','launching',1,1,1);
INSERT INTO "browser_groups"(rowid,"id","session_id","workspace_id","root","incarnation","state","created_at","updated_at","binding_generation") VALUES(1,'browser_groups-id','browser_groups-session_id','browser_groups-workspace_id','browser_groups-root','browser_groups-incarnation','active',1,1,1);
INSERT INTO "host_execution_approvals"(rowid,"interaction_id","execution_path","session_id","workspace_id","runner_epoch","incarnation","request_id","intent_hash","run_id","created_at") VALUES(1,'host_execution_approvals-interaction_id','host_management','host_execution_approvals-session_id','host_execution_approvals-workspace_id',1,'host_execution_approvals-incarnation','host_execution_approvals-request_id','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','host_command_runs-id',1);
INSERT INTO "sandbox_launches"(rowid,"launch_id","session_id","workspace_id","runner_epoch","incarnation","state","identity_json","created_at","updated_at","guard_state","resource_kind","binding_generation") VALUES(1,'sandbox_launches-launch_id','sandbox_launches-session_id','sandbox_launches-workspace_id',1,'sandbox_launches-incarnation','launching','{}',1,1,'untracked','agent',1);
INSERT INTO "terminal_io_owners"(rowid,"incarnation","identity_json","state","created_at","updated_at") VALUES(1,'terminal_io_owners-incarnation','{}','captured',1,1);
INSERT INTO "terminal_host_requests"(rowid,"id","owner_user","session_id","request_id","incarnation","intent_hash","review_json","created_at","expires_at","run_id","terminal_id","error_code","acknowledged_at","acknowledged_by") VALUES(1,'terminal_host_requests-id','terminal_host_requests-owner_user','terminal_host_requests-session_id','terminal_host_requests-request_id','terminal_host_requests-incarnation','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','{}',1,1,'terminal_runs-id','terminal_host_requests-terminal_id','terminal_host_requests-error_code',1,'terminal_host_requests-acknowledged_by');
INSERT INTO "terminal_work_requests"(rowid,"owner_user","session_id","request_id","incarnation","workspace_id","runner_epoch","cwd","intent_hash","state","error_code","run_id","terminal_id","created_at","acknowledged_at","acknowledged_by") VALUES(1,'terminal_work_requests-owner_user','terminal_work_requests-session_id','terminal_work_requests-request_id','terminal_work_requests-incarnation','terminal_work_requests-workspace_id',1,'terminal_work_requests-cwd','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','accepted','terminal_work_requests-error_code','terminal_runs-id','terminal_work_requests-terminal_id',1,1,'terminal_work_requests-acknowledged_by');
INSERT INTO "session_binding_generations"(rowid,"session_id","generation","workspace_id","coverage","start_epoch","started_at","operation_id") VALUES(1,'s1',1,'w1','complete',0,0,NULL);
INSERT INTO "execution_fences"(rowid,"owner_user","operation_id","session_id","intent_json","state","error_code","created_at","updated_at","cancel_requested_at","cancel_reason") VALUES(1,'execution_fences-owner_user','execution_fences-operation_id','execution_fences-session_id','{}','fenced','execution_fences-error_code',1,1,1,'execution_fences-cancel_reason');
INSERT INTO "execution_fence_targets"(rowid,"owner_user","operation_id","target_json") VALUES(1,'execution_fence_targets-owner_user','execution_fence_targets-operation_id','{}');
INSERT INTO "transition_acknowledgements"(rowid,"owner_user","operation_id","digest","items_json","client_id","generation","created_at") VALUES(1,'transition_acknowledgements-owner_user','transition_acknowledgements-operation_id','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','{}','transition_acknowledgements-client_id',1,1);
INSERT INTO "environment_events"(rowid,"owner_user","operation_id","session_id","from_workspace_id","to_workspace_id","revocation","state","created_at","updated_at") VALUES(1,'environment_events-owner_user','environment_events-operation_id','environment_events-session_id','environment_events-from_workspace_id','environment_events-to_workspace_id','confirmed','pending',1,1);
INSERT INTO "operation_authorities"(rowid,"owner_user","operation_id","revision","token_hash","deadline_at","issued_at","revoked_at") VALUES(1,'operation_authorities-owner_user','operation_authorities-operation_id',1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',2,1,1);
INSERT INTO "operation_authority_clock"(rowid,"id","max_seen_at") VALUES(1,1,1);
INSERT INTO "revocation_evaluations"(rowid,"owner_user","operation_id","evaluation_id","digest","status","items_total","items_json","created_at") VALUES(1,'revocation_evaluations-owner_user','revocation_evaluations-operation_id','revocation_evaluations-evaluation_id','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','revocation_evaluations-status',1,'{}',1);
INSERT INTO "folder_grants"(rowid,"grant_id","session_id","path","access","client_id","created_at","revoked_at") VALUES(1,'folder_grants-grant_id','folder_grants-session_id','folder_grants-path','read','folder_grants-client_id',1,1);
INSERT INTO "creation_admission_voids"(rowid,"owner_user","operation_id","command_id","session_id","input_hash","created_at") VALUES(1,'session_creations-owner_user','session_creations-operation_id','creation_admission_voids-command_id','creation_admission_voids-session_id','creation_admission_voids-input_hash',1);
INSERT INTO "execution_fence_voids"(rowid,"owner_user","operation_id","session_id","plan_hash","created_at") VALUES(1,'execution_fence_voids-owner_user','execution_fence_voids-operation_id','execution_fence_voids-session_id','execution_fence_voids-plan_hash',1);
INSERT INTO "pot_work_sessions"(rowid,"session_id","trust","preset","updated_at") VALUES(1,'s1','external','standard',6);
INSERT INTO "pot_sessions"(rowid,"session_id","pot_id") VALUES(1,'s1','p');
INSERT INTO "kept_browser_pots"(rowid,"pot_id","user") VALUES(1,'p','alice');
INSERT INTO "queued_messages"(rowid,"command_id","session_id","runner_epoch","kind","sent","message","upload_ids","created_at") VALUES(1,'c1','s1',1,'follow_up','Run the tests','Run the tests','[]',7);
INSERT INTO "standalone_folders"(rowid,"session_id","path") VALUES(1,'s1','standalone_folders-path');
INSERT INTO "standalone_place"(rowid,"id","path") VALUES(1,1,'standalone_place-path');
CREATE INDEX runs_session_status ON runs(session_id, status);
CREATE INDEX commands_session_status ON commands(session_id, status);
CREATE INDEX interactions_pending ON interactions(session_id, status, expires_at);
CREATE INDEX uploads_workspace ON uploads(workspace_id);
CREATE INDEX session_creations_workspace ON session_creations(workspace_id);
CREATE INDEX creation_uploads_session ON creation_uploads(session_id);
CREATE TRIGGER command_environment_immutable BEFORE UPDATE ON command_environments BEGIN
 SELECT RAISE(ABORT,'Command environments are immutable');
END;
CREATE TRIGGER upload_origin_capture AFTER INSERT ON uploads BEGIN
 INSERT INTO upload_origins(upload_id,version,scope,node_id,mode_id,upload_json)
 SELECT NEW.id,1,
  CASE WHEN EXISTS(SELECT 1 FROM creation_uploads WHERE upload_id=NEW.id)
       THEN 'conversation' WHEN NEW.workspace_id IS NULL THEN 'legacy_owner' ELSE 'workspace' END,
  (SELECT host_id FROM workspaces WHERE id=NEW.workspace_id),
  (SELECT kind FROM workspaces WHERE id=NEW.workspace_id),
  json_object('id',NEW.id,'ownerUser',NEW.owner_user,'mimeType',NEW.mime_type,
   'byteSize',NEW.byte_size,'storageName',NEW.storage_name,'sha256',NEW.sha256,
   'kind',NEW.kind,'filename',NEW.filename,'workspaceId',NEW.workspace_id,'sessionId',NEW.session_id);
END;
CREATE TRIGGER upload_origin_immutable BEFORE UPDATE ON upload_origins BEGIN
 SELECT RAISE(ABORT,'Upload origins are immutable');
END;
CREATE TRIGGER upload_origin_remove BEFORE DELETE ON upload_origins
 WHEN EXISTS(SELECT 1 FROM uploads WHERE id=OLD.upload_id) BEGIN
 SELECT RAISE(ABORT,'Remove an upload through its owning record');
END;
CREATE TRIGGER upload_record_immutable BEFORE UPDATE ON uploads
 WHEN EXISTS(SELECT 1 FROM upload_origins WHERE upload_id=OLD.id) BEGIN
 SELECT RAISE(ABORT,'Saved upload content and scope are immutable');
END;
CREATE UNIQUE INDEX host_command_request ON host_command_runs(session_id,runner_epoch,incarnation,request_id);
CREATE INDEX host_command_session ON host_command_runs(session_id,state);
CREATE TRIGGER host_command_identity BEFORE UPDATE OF id,session_id,workspace_id,runner_epoch,incarnation,request_id,created_at ON host_command_runs BEGIN
 SELECT RAISE(ABORT,'Host command identity is immutable');
END;
CREATE TRIGGER host_command_terminal BEFORE UPDATE OF state ON host_command_runs
WHEN OLD.state IN ('not_started','settled','unconfirmed') AND NEW.state!=OLD.state BEGIN
 SELECT RAISE(ABORT,'Host command outcome cannot be replayed');
END;
CREATE TRIGGER host_command_retained BEFORE DELETE ON host_command_runs BEGIN
 SELECT RAISE(ABORT,'Host command evidence is retained');
END;
CREATE TRIGGER host_resources_immutable BEFORE UPDATE ON host_command_resources BEGIN
 SELECT RAISE(ABORT,'Host resource origins are immutable');
END;
CREATE TRIGGER host_resources_retained BEFORE DELETE ON host_command_resources BEGIN
 SELECT RAISE(ABORT,'Host resource origins are retained');
END;
CREATE INDEX host_commands_pending ON host_command_runs(id)
 WHERE state IN ('launching','running','unconfirmed');
CREATE INDEX terminal_runs_session ON terminal_runs(session_id,state);
CREATE TRIGGER terminal_runs_identity BEFORE UPDATE OF id,session_id,workspace_id,cwd,incarnation,created_at ON terminal_runs BEGIN
 SELECT RAISE(ABORT,'Terminal origin is immutable');
END;
CREATE TRIGGER terminal_runs_retained BEFORE DELETE ON terminal_runs BEGIN
 SELECT RAISE(ABORT,'Terminal evidence is retained');
END;
CREATE INDEX browser_groups_session ON browser_groups(session_id,state);
CREATE TRIGGER browser_groups_identity BEFORE UPDATE OF id,session_id,workspace_id,root,incarnation,created_at ON browser_groups BEGIN
 SELECT RAISE(ABORT,'Browser group origin is immutable');
END;
CREATE TRIGGER browser_groups_terminal BEFORE UPDATE OF state ON browser_groups
WHEN OLD.state!='active' AND NEW.state!=OLD.state BEGIN
 SELECT RAISE(ABORT,'Browser outcome cannot be replayed');
END;
CREATE TRIGGER browser_groups_retained BEFORE DELETE ON browser_groups BEGIN
 SELECT RAISE(ABORT,'Browser evidence is retained');
END;
CREATE TRIGGER host_approval_identity BEFORE UPDATE OF interaction_id,execution_path,session_id,workspace_id,runner_epoch,incarnation,request_id,intent_hash,created_at ON host_execution_approvals BEGIN
 SELECT RAISE(ABORT,'Host approval origin is immutable');
END;
CREATE TRIGGER host_approval_once BEFORE UPDATE OF run_id ON host_execution_approvals
WHEN OLD.run_id IS NOT NULL OR NEW.run_id IS NULL BEGIN
 SELECT RAISE(ABORT,'Host approval can be consumed only once');
END;
CREATE TRIGGER host_approval_retained BEFORE DELETE ON host_execution_approvals BEGIN
 SELECT RAISE(ABORT,'Host approval evidence is retained');
END;
CREATE UNIQUE INDEX sandbox_agent_epoch ON sandbox_launches(session_id,runner_epoch)
 WHERE resource_kind='agent';
CREATE INDEX sandbox_launches_pending ON sandbox_launches(session_id,updated_at)
 WHERE state IN ('running','unconfirmed','launching') AND identity_json IS NOT NULL;
CREATE INDEX sandbox_guard_pending ON sandbox_launches(session_id,created_at) WHERE guard_state='waiting';
CREATE TRIGGER sandbox_launch_identity BEFORE UPDATE OF launch_id,session_id,workspace_id,runner_epoch,incarnation,created_at,resource_kind ON sandbox_launches BEGIN
 SELECT RAISE(ABORT,'Sandbox launch identity is immutable');
END;
CREATE TRIGGER sandbox_kernel_identity BEFORE UPDATE OF identity_json ON sandbox_launches
WHEN OLD.identity_json IS NOT NULL AND NEW.identity_json IS NOT OLD.identity_json BEGIN
 SELECT RAISE(ABORT,'Sandbox kernel identity is immutable');
END;
CREATE TRIGGER sandbox_launch_terminal BEFORE UPDATE OF state ON sandbox_launches
WHEN OLD.state IN ('terminated','not_started','legacy_untracked') AND NEW.state!=OLD.state BEGIN
 SELECT RAISE(ABORT,'Sandbox launch terminal evidence is immutable');
END;
CREATE TRIGGER sandbox_launch_retained BEFORE DELETE ON sandbox_launches BEGIN
 SELECT RAISE(ABORT,'Sandbox launch evidence is retained');
END;
CREATE TRIGGER sandbox_guard_monotonic BEFORE UPDATE OF guard_state ON sandbox_launches
WHEN NEW.guard_state!=OLD.guard_state AND NOT (OLD.guard_state='waiting' AND NEW.guard_state IN ('released','denied')) BEGIN
 SELECT RAISE(ABORT,'Sandbox launch guard cannot be reset');
END;
CREATE TRIGGER terminal_owner_identity BEFORE UPDATE OF incarnation,identity_json,created_at ON terminal_io_owners BEGIN
 SELECT RAISE(ABORT,'Terminal I/O owner identity is immutable');
END;
CREATE TRIGGER terminal_owner_monotonic BEFORE UPDATE OF state ON terminal_io_owners
WHEN NEW.state!=OLD.state AND NOT (OLD.state='captured' AND NEW.state='gone') BEGIN
 SELECT RAISE(ABORT,'Terminal I/O owner cannot be revived');
END;
CREATE TRIGGER terminal_owner_retained BEFORE DELETE ON terminal_io_owners BEGIN
 SELECT RAISE(ABORT,'Terminal I/O ownership evidence is retained');
END;
CREATE TRIGGER terminal_runs_terminal BEFORE UPDATE OF state ON terminal_runs
WHEN OLD.state IN ('not_started','settled','unconfirmed') AND NEW.state!=OLD.state
 AND NOT (OLD.state='unconfirmed' AND NEW.state='settled' AND EXISTS(
 SELECT 1 FROM sandbox_launches l JOIN terminal_io_owners o ON o.incarnation=OLD.incarnation
 WHERE l.launch_id=OLD.id AND l.session_id=OLD.session_id AND l.workspace_id=OLD.workspace_id
 AND l.incarnation=OLD.incarnation AND l.resource_kind='terminal' AND l.state='terminated'
 AND l.identity_json IS NOT NULL AND o.state='gone'
 AND json_extract(l.identity_json,'$.bootId')=json_extract(o.identity_json,'$.bootId')
 AND json_extract(l.identity_json,'$.observerNamespace')=json_extract(o.identity_json,'$.observerNamespace')
 )) BEGIN
 SELECT RAISE(ABORT,'Terminal outcome requires confirmed closure evidence');
END;
CREATE TRIGGER terminal_host_identity BEFORE UPDATE OF id,owner_user,session_id,request_id,incarnation,intent_hash,review_json,created_at,expires_at ON terminal_host_requests BEGIN
 SELECT RAISE(ABORT,'Host terminal review is immutable');
END;
CREATE TRIGGER terminal_host_once BEFORE UPDATE OF run_id,terminal_id ON terminal_host_requests
WHEN OLD.run_id IS NOT NULL OR NEW.run_id IS NULL OR NEW.terminal_id IS NULL
 OR NOT EXISTS(SELECT 1 FROM terminal_runs r WHERE r.id=NEW.run_id
  AND r.session_id=OLD.session_id AND r.incarnation=OLD.incarnation
  AND r.workspace_id=json_extract(OLD.review_json,'$.workspaceId')
  AND r.cwd=json_extract(OLD.review_json,'$.cwd') AND r.state='launching') BEGIN
 SELECT RAISE(ABORT,'Host terminal review can be consumed only once');
END;
CREATE TRIGGER terminal_host_retained BEFORE DELETE ON terminal_host_requests BEGIN
 SELECT RAISE(ABORT,'Host terminal authority evidence is retained');
END;
CREATE TRIGGER terminal_work_identity BEFORE UPDATE OF owner_user,session_id,request_id,incarnation,workspace_id,runner_epoch,cwd,intent_hash,created_at ON terminal_work_requests BEGIN
 SELECT RAISE(ABORT,'Work terminal request identity is immutable');
END;
CREATE TRIGGER terminal_work_once BEFORE UPDATE OF run_id,terminal_id ON terminal_work_requests
WHEN OLD.run_id IS NOT NULL OR NEW.run_id IS NULL OR NEW.terminal_id IS NULL OR OLD.state!='accepted'
 OR NOT EXISTS(SELECT 1 FROM terminal_runs t JOIN sandbox_launches l ON l.launch_id=t.id
  WHERE t.id=NEW.run_id AND t.session_id=OLD.session_id AND t.workspace_id=OLD.workspace_id
  AND t.incarnation=OLD.incarnation AND t.cwd=OLD.cwd AND t.state='launching'
  AND l.session_id=t.session_id AND l.workspace_id=t.workspace_id AND l.incarnation=t.incarnation
  AND l.resource_kind='terminal' AND l.runner_epoch=OLD.runner_epoch
  AND l.state='launching' AND l.guard_state='waiting') BEGIN
 SELECT RAISE(ABORT,'Work terminal request can reserve its own scope only once');
END;
CREATE TRIGGER terminal_work_retained BEFORE DELETE ON terminal_work_requests BEGIN
 SELECT RAISE(ABORT,'Work terminal request evidence is retained');
END;
CREATE TRIGGER terminal_work_monotonic BEFORE UPDATE OF state,error_code ON terminal_work_requests
WHEN NOT (OLD.state='accepted' AND NEW.state='accepted' AND OLD.run_id IS NOT NULL
  AND OLD.error_code IS NULL AND NEW.error_code IS NOT NULL
  AND EXISTS(SELECT 1 FROM terminal_runs r WHERE r.id=OLD.run_id AND r.state='not_started'))
 AND (OLD.state!='accepted' OR NEW.state='accepted' OR (NEW.state='not_started' AND OLD.run_id IS NOT NULL)
  OR OLD.error_code IS NOT NULL) BEGIN
 SELECT RAISE(ABORT,'Work terminal outcome cannot be retried or reset');
END;
CREATE TRIGGER terminal_host_error_once BEFORE UPDATE OF error_code ON terminal_host_requests
WHEN OLD.error_code IS NOT NULL OR NEW.error_code IS NULL OR OLD.run_id IS NULL
 OR NOT EXISTS(SELECT 1 FROM terminal_runs r WHERE r.id=OLD.run_id AND r.state='not_started') BEGIN
 SELECT RAISE(ABORT,'Host terminal start failure is recorded once for its own run');
END;
CREATE INDEX terminal_work_requests_page ON terminal_work_requests(owner_user,session_id,created_at,request_id);
CREATE INDEX terminal_host_requests_page ON terminal_host_requests(owner_user,session_id,created_at,request_id);
CREATE TRIGGER terminal_work_acknowledged_once BEFORE UPDATE OF acknowledged_at,acknowledged_by ON terminal_work_requests
WHEN OLD.acknowledged_at IS NOT NULL OR NEW.acknowledged_at IS NULL OR NEW.acknowledged_by IS NULL
 OR OLD.state='not_started'
 OR (OLD.run_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM terminal_runs r WHERE r.id=OLD.run_id AND r.state IN ('launching','running'))) BEGIN
 SELECT RAISE(ABORT,'Only an unconfirmed work terminal start can be acknowledged, once');
END;
CREATE TRIGGER terminal_host_acknowledged_once BEFORE UPDATE OF acknowledged_at,acknowledged_by ON terminal_host_requests
WHEN OLD.acknowledged_at IS NOT NULL OR NEW.acknowledged_at IS NULL OR NEW.acknowledged_by IS NULL
 OR NOT EXISTS(SELECT 1 FROM terminal_runs r WHERE r.id=OLD.run_id AND r.state IN ('launching','running')) BEGIN
 SELECT RAISE(ABORT,'Only an unconfirmed host terminal start can be acknowledged, once');
END;
CREATE TRIGGER session_binding_generation_new AFTER INSERT ON sessions BEGIN
 INSERT INTO session_binding_generations VALUES(NEW.id,1,NEW.workspace_id,'complete',NEW.runner_epoch,0,NULL);
END;
CREATE TRIGGER session_binding_generation_identity BEFORE UPDATE ON session_binding_generations BEGIN
 SELECT RAISE(ABORT,'Binding generations are immutable');
END;
CREATE TRIGGER session_binding_generation_retained BEFORE DELETE ON session_binding_generations
WHEN EXISTS(SELECT 1 FROM sessions WHERE id=OLD.session_id) BEGIN
 SELECT RAISE(ABORT,'Binding generations are retained while their session exists');
END;
CREATE TRIGGER session_binding_generation_deleted AFTER DELETE ON sessions BEGIN
 DELETE FROM session_binding_generations WHERE session_id=OLD.id;
END;
CREATE UNIQUE INDEX execution_fence_active ON execution_fences(session_id) WHERE state NOT IN ('deleted','installed','released');
CREATE TRIGGER execution_fence_identity BEFORE UPDATE OF owner_user,operation_id,session_id,intent_json,created_at ON execution_fences BEGIN
 SELECT RAISE(ABORT,'Execution fence identity is immutable');
END;
CREATE TRIGGER execution_fence_retained BEFORE DELETE ON execution_fences BEGIN
 SELECT RAISE(ABORT,'Execution fences are retained for reconciliation');
END;
CREATE TRIGGER execution_fence_session_deleted AFTER DELETE ON sessions BEGIN
 UPDATE execution_fences SET state='deleted',error_code=NULL WHERE session_id=OLD.id;
END;
CREATE TRIGGER execution_fence_terminal BEFORE UPDATE OF state ON execution_fences
WHEN (OLD.state IN ('installed','released','deleted') AND NEW.state!='deleted')
 OR (NEW.state='installed' AND (OLD.state!='supervisor_drained' OR NOT EXISTS(
  SELECT 1 FROM session_binding_generations g WHERE g.session_id=OLD.session_id AND g.operation_id=OLD.operation_id)))
 OR (NEW.state='released' AND OLD.state NOT IN ('fenced','stopping','blocked','supervisor_drained')) BEGIN
 SELECT RAISE(ABORT,'A transition fence ends once, by drain plus installation or explicit release');
END;
CREATE TRIGGER execution_fence_target_immutable BEFORE UPDATE ON execution_fence_targets BEGIN
 SELECT RAISE(ABORT,'A reviewed transition target is immutable');
END;
CREATE TRIGGER execution_fence_target_retained BEFORE DELETE ON execution_fence_targets BEGIN
 SELECT RAISE(ABORT,'A reviewed transition target is retained');
END;
CREATE TRIGGER transition_acknowledgement_immutable BEFORE UPDATE ON transition_acknowledgements BEGIN
 SELECT RAISE(ABORT,'Transition acknowledgements are immutable');
END;
CREATE TRIGGER transition_acknowledgement_retained BEFORE DELETE ON transition_acknowledgements BEGIN
 SELECT RAISE(ABORT,'Transition acknowledgements are retained');
END;
CREATE INDEX environment_events_pending ON environment_events(session_id) WHERE state='pending';
CREATE TRIGGER environment_event_identity BEFORE UPDATE OF owner_user,operation_id,session_id,from_workspace_id,to_workspace_id,revocation,created_at ON environment_events BEGIN
 SELECT RAISE(ABORT,'Environment event identity is immutable');
END;
CREATE TRIGGER environment_event_session_deleted AFTER DELETE ON sessions BEGIN
 DELETE FROM environment_events WHERE session_id=OLD.id;
END;
CREATE TRIGGER operation_authority_immutable BEFORE UPDATE ON operation_authorities
WHEN NEW.owner_user IS NOT OLD.owner_user OR NEW.operation_id IS NOT OLD.operation_id OR NEW.revision IS NOT OLD.revision
 OR NEW.token_hash IS NOT OLD.token_hash OR NEW.deadline_at IS NOT OLD.deadline_at OR NEW.issued_at IS NOT OLD.issued_at
 OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL BEGIN
 SELECT RAISE(ABORT,'Operation authority is immutable except for one revocation');
END;
CREATE TRIGGER operation_authority_retained BEFORE DELETE ON operation_authorities BEGIN
 SELECT RAISE(ABORT,'Operation authority history is retained');
END;
CREATE TRIGGER sandbox_launch_generation AFTER INSERT ON sandbox_launches WHEN NEW.binding_generation IS NULL BEGIN
 UPDATE sandbox_launches SET binding_generation=(SELECT max(generation) FROM session_binding_generations WHERE session_id=NEW.session_id) WHERE launch_id=NEW.launch_id;
END;
CREATE TRIGGER host_command_generation AFTER INSERT ON host_command_runs WHEN NEW.binding_generation IS NULL BEGIN
 UPDATE host_command_runs SET binding_generation=(SELECT max(generation) FROM session_binding_generations WHERE session_id=NEW.session_id) WHERE id=NEW.id;
END;
CREATE TRIGGER terminal_run_generation AFTER INSERT ON terminal_runs WHEN NEW.binding_generation IS NULL BEGIN
 UPDATE terminal_runs SET binding_generation=(SELECT max(generation) FROM session_binding_generations WHERE session_id=NEW.session_id) WHERE id=NEW.id;
END;
CREATE TRIGGER browser_group_generation AFTER INSERT ON browser_groups WHEN NEW.binding_generation IS NULL BEGIN
 UPDATE browser_groups SET binding_generation=(SELECT max(generation) FROM session_binding_generations WHERE session_id=NEW.session_id) WHERE id=NEW.id;
END;
CREATE TRIGGER sandbox_launch_generation_fixed BEFORE UPDATE OF binding_generation ON sandbox_launches WHEN OLD.binding_generation IS NOT NULL BEGIN
 SELECT RAISE(ABORT,'A launch generation is immutable');
END;
CREATE TRIGGER host_command_generation_fixed BEFORE UPDATE OF binding_generation ON host_command_runs WHEN OLD.binding_generation IS NOT NULL BEGIN
 SELECT RAISE(ABORT,'A host command generation is immutable');
END;
CREATE TRIGGER terminal_run_generation_fixed BEFORE UPDATE OF binding_generation ON terminal_runs WHEN OLD.binding_generation IS NOT NULL BEGIN
 SELECT RAISE(ABORT,'A terminal generation is immutable');
END;
CREATE TRIGGER browser_group_generation_fixed BEFORE UPDATE OF binding_generation ON browser_groups WHEN OLD.binding_generation IS NOT NULL BEGIN
 SELECT RAISE(ABORT,'A browser group generation is immutable');
END;
CREATE TRIGGER revocation_evaluation_immutable BEFORE UPDATE ON revocation_evaluations BEGIN
 SELECT RAISE(ABORT,'Revocation evaluations are immutable');
END;
CREATE TRIGGER revocation_evaluation_retained BEFORE DELETE ON revocation_evaluations BEGIN
 SELECT RAISE(ABORT,'Revocation evaluations are retained');
END;
CREATE TRIGGER execution_fence_cancel_once BEFORE UPDATE OF cancel_requested_at ON execution_fences
WHEN OLD.cancel_requested_at IS NOT NULL OR NEW.cancel_requested_at IS NULL OR OLD.state IN ('installed','deleted') BEGIN
 SELECT RAISE(ABORT,'A cancellation request is recorded once and never after installation');
END;
CREATE TRIGGER execution_fence_cancel_blocks_install BEFORE UPDATE OF state ON execution_fences
WHEN NEW.state='installed' AND OLD.cancel_requested_at IS NOT NULL BEGIN
 SELECT RAISE(ABORT,'A cancelled transition cannot install');
END;
CREATE TRIGGER environment_event_once BEFORE UPDATE OF state ON environment_events
WHEN NOT ((OLD.state IN ('pending','uncertain') AND NEW.state='sending')
 OR (OLD.state='sending' AND NEW.state IN ('delivered','uncertain'))) BEGIN
 SELECT RAISE(ABORT,'An environment notice is delivered once; only unconfirmed sends are retransmitted');
END;
CREATE INDEX folder_grants_active ON folder_grants(session_id) WHERE revoked_at IS NULL;
CREATE TRIGGER folder_grant_immutable BEFORE UPDATE ON folder_grants
WHEN NEW.grant_id IS NOT OLD.grant_id OR NEW.session_id IS NOT OLD.session_id OR NEW.path IS NOT OLD.path
 OR NEW.access IS NOT OLD.access OR NEW.client_id IS NOT OLD.client_id OR NEW.created_at IS NOT OLD.created_at
 OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL BEGIN
 SELECT RAISE(ABORT,'A folder grant is immutable except for one revocation');
END;
CREATE TRIGGER folder_grant_session_deleted AFTER DELETE ON sessions BEGIN
 DELETE FROM folder_grants WHERE session_id=OLD.id;
END;
CREATE TRIGGER creation_admission_void_immutable BEFORE UPDATE ON creation_admission_voids BEGIN
 SELECT RAISE(ABORT,'A first-message void is immutable');
END;
CREATE TRIGGER creation_admission_void_retained BEFORE DELETE ON creation_admission_voids BEGIN
 SELECT RAISE(ABORT,'A first-message void is retained');
END;
CREATE TRIGGER creation_admission_void_not_admitted BEFORE INSERT ON creation_admission_voids
WHEN EXISTS(SELECT 1 FROM commands WHERE id=NEW.command_id)
  OR EXISTS(SELECT 1 FROM creation_admission_attempts WHERE command_id=NEW.command_id)
  OR EXISTS(SELECT 1 FROM creation_initial_admissions WHERE command_id=NEW.command_id) BEGIN
 SELECT RAISE(ABORT,'An admitted command cannot be voided');
END;
CREATE TRIGGER creation_admission_void_blocks_command BEFORE INSERT ON commands
WHEN EXISTS(SELECT 1 FROM creation_admission_voids WHERE command_id=NEW.id) BEGIN
 SELECT RAISE(ABORT,'command_voided');
END;
CREATE TRIGGER creation_admission_void_blocks_attempt BEFORE INSERT ON creation_admission_attempts
WHEN EXISTS(SELECT 1 FROM creation_admission_voids WHERE command_id=NEW.command_id) BEGIN
 SELECT RAISE(ABORT,'command_voided');
END;
CREATE TRIGGER creation_admission_void_blocks_initial_insert BEFORE INSERT ON creation_initial_admissions
WHEN NEW.command_id IS NOT NULL AND EXISTS(SELECT 1 FROM creation_admission_voids WHERE command_id=NEW.command_id) BEGIN
 SELECT RAISE(ABORT,'command_voided');
END;
CREATE TRIGGER creation_admission_void_blocks_initial_update BEFORE UPDATE OF command_id ON creation_initial_admissions
WHEN NEW.command_id IS NOT NULL AND EXISTS(SELECT 1 FROM creation_admission_voids WHERE command_id=NEW.command_id) BEGIN
 SELECT RAISE(ABORT,'command_voided');
END;
CREATE TRIGGER execution_fence_void_immutable BEFORE UPDATE ON execution_fence_voids BEGIN
 SELECT RAISE(ABORT,'A transition void is immutable');
END;
CREATE TRIGGER execution_fence_void_retained BEFORE DELETE ON execution_fence_voids BEGIN
 SELECT RAISE(ABORT,'A transition void is retained as long as fence receipts are');
END;
CREATE TRIGGER execution_fence_void_not_created BEFORE INSERT ON execution_fence_voids
WHEN EXISTS(SELECT 1 FROM execution_fences WHERE owner_user=NEW.owner_user AND operation_id=NEW.operation_id) BEGIN
 SELECT RAISE(ABORT,'A created fence cannot be voided');
END;
CREATE TRIGGER execution_fence_blocked_by_void BEFORE INSERT ON execution_fences
WHEN EXISTS(SELECT 1 FROM execution_fence_voids WHERE owner_user=NEW.owner_user AND operation_id=NEW.operation_id) BEGIN
 SELECT RAISE(ABORT,'operation_voided');
END;
CREATE INDEX queued_messages_session ON queued_messages(session_id);
PRAGMA user_version = 2106;
