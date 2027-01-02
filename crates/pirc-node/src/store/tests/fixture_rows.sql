-- Representative rows at the current node schema, from which a release
-- records its fixture (docs/development/releasing.md). They must fit the
-- current schema with foreign keys on: extend them when a change adds a
-- table or a column worth keeping. Made-up data only.
INSERT INTO workspaces (id,host_id,display_name,canonical_path,defaults_json,created_at,kind)
VALUES ('w1','n1','Project','/srv/project','{}',1,'directory');
INSERT INTO sessions (id,workspace_id,private_session_path,name,owner_user,node_id,created_at,updated_at)
VALUES ('s1','w1','/state/sessions/s1.jsonl','Fix the build','alice','n1',2,3);
INSERT INTO runs (id,session_id,status,started_at,ended_at,created_at)
VALUES ('r1','s1','succeeded',4,5,4);
INSERT INTO pot_work_sessions (session_id,trust,preset,updated_at)
VALUES ('s1','external','standard',6);
INSERT INTO pot_sessions (session_id,pot_id) VALUES ('s1','p');
INSERT INTO kept_browser_pots (pot_id,user) VALUES ('p','alice');
INSERT INTO queued_messages (command_id,session_id,runner_epoch,kind,sent,message,upload_ids,created_at)
VALUES ('c1','s1',1,'follow_up','Run the tests','Run the tests','[]',7);
INSERT INTO commands (id,session_id,payload_hash,payload_json,status,result_json,error_text,created_at,updated_at)
VALUES ('commands-id','s1','commands-payload_hash','{}','commands-status','{}','commands-error_text',1,1);
INSERT INTO interactions (id,rpc_id,session_id,runner_epoch,kind,status,request_json,answer_json,expires_at,created_at,answered_at,answered_by,resolved_at)
VALUES ('interactions-id','interactions-rpc_id','s1',1,'interactions-kind','interactions-status','{}','{}',1,1,1,'interactions-answered_by',1);
INSERT INTO leases (session_id,client_id,generation,expires_at,updated_at,owner_user)
VALUES ('s1','leases-client_id',1,1,1,'leases-owner_user');
INSERT INTO uploads (id,owner_user,mime_type,byte_size,storage_name,sha256,created_at,filename,kind,workspace_id,session_id)
VALUES ('uploads-id','uploads-owner_user','uploads-mime_type',1,'uploads-storage_name','uploads-sha256',1,'uploads-filename','uploads-kind','uploads-workspace_id','uploads-session_id');
INSERT INTO workspace_trust (workspace_id,project_hash,trusted_by,trusted_at)
VALUES ('w1','workspace_trust-project_hash','workspace_trust-trusted_by',1);
INSERT INTO workspace_deletions (workspace_id,owner_user,status,created_at)
VALUES ('workspace_deletions-workspace_id','workspace_deletions-owner_user','workspace_deletions-status',1);
INSERT INTO session_deletions (session_id,owner_user,status,created_at)
VALUES ('session_deletions-session_id','session_deletions-owner_user','session_deletions-status',1);
INSERT INTO checkpoint_intents (job,owner,source_session,capture,expected_revision,accept_unresolved,scope_json,created_at)
VALUES ('checkpoint_intents-job','checkpoint_intents-owner','checkpoint_intents-source_session','checkpoint_intents-capture',1,1,'{}',1);
INSERT INTO checkpoint_workspaces (workspace_id,job,owner,session_id,created_at)
VALUES ('checkpoint_workspaces-workspace_id','checkpoint_intents-job','checkpoint_workspaces-owner','checkpoint_workspaces-session_id',1);
INSERT INTO session_creations (owner_user,operation_id,workspace_id,submission_hash,session_id,state,created_at)
VALUES ('session_creations-owner_user','session_creations-operation_id','session_creations-workspace_id','session_creations-submission_hash','session_creations-session_id','reserved',1);
INSERT INTO creation_uploads (owner_user,operation_id,attachment_id,session_id,upload_id,request_hash,upload_json,state,created_at)
VALUES ('creation_uploads-owner_user','creation_uploads-operation_id','creation_uploads-attachment_id','creation_uploads-session_id','creation_uploads-upload_id','creation_uploads-request_hash','{}','reserved',1);
INSERT INTO creation_initial_admissions (owner_user,operation_id,session_id,command_id,input_hash,stop_requested,stop_confirmed,created_at,updated_at)
VALUES ('creation_initial_admissions-owner_user','creation_initial_admissions-operation_id','creation_initial_admissions-session_id','creation_initial_admissions-command_id','creation_initial_admissions-input_hash',0,0,1,1);
INSERT INTO creation_cancellations (owner_user,operation_id,workspace_id,submission_hash,session_id,complete,last_error_code,created_at,updated_at)
VALUES ('creation_cancellations-owner_user','creation_cancellations-operation_id','creation_cancellations-workspace_id','creation_cancellations-submission_hash','creation_cancellations-session_id',0,'creation_cancellations-last_error_code',1,1);
INSERT INTO creation_pre_stops (owner_user,operation_id,workspace_id,submission_hash,created_at)
VALUES ('creation_pre_stops-owner_user','creation_pre_stops-operation_id','creation_pre_stops-workspace_id','creation_pre_stops-submission_hash',1);
INSERT INTO creation_admission_attempts (owner_user,operation_id,command_id,input_hash,previous_command_id,created_at)
VALUES ('creation_initial_admissions-owner_user','creation_initial_admissions-operation_id','creation_admission_attempts-command_id','creation_admission_attempts-input_hash','creation_admission_attempts-previous_command_id',1);
INSERT INTO command_environments (command_id,binding_json)
VALUES ('commands-id','{"version":1}');
INSERT INTO host_command_runs (id,session_id,workspace_id,runner_epoch,incarnation,request_id,state,created_at,updated_at,binding_generation)
VALUES ('host_command_runs-id','host_command_runs-session_id','host_command_runs-workspace_id',1,'host_command_runs-incarnation','host_command_runs-request_id','launching',1,1,1);
INSERT INTO host_command_resources (run_id,paths_json)
VALUES ('host_command_runs-id','[]');
INSERT INTO terminal_runs (id,session_id,workspace_id,cwd,incarnation,state,created_at,updated_at,binding_generation)
VALUES ('terminal_runs-id','terminal_runs-session_id','terminal_runs-workspace_id','terminal_runs-cwd','terminal_runs-incarnation','launching',1,1,1);
INSERT INTO browser_groups (id,session_id,workspace_id,root,incarnation,state,created_at,updated_at,binding_generation)
VALUES ('browser_groups-id','browser_groups-session_id','browser_groups-workspace_id','browser_groups-root','browser_groups-incarnation','active',1,1,1);
INSERT INTO host_execution_approvals (interaction_id,execution_path,session_id,workspace_id,runner_epoch,incarnation,request_id,intent_hash,run_id,created_at)
VALUES ('host_execution_approvals-interaction_id','host_management','host_execution_approvals-session_id','host_execution_approvals-workspace_id',1,'host_execution_approvals-incarnation','host_execution_approvals-request_id','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','host_command_runs-id',1);
INSERT INTO sandbox_launches (launch_id,session_id,workspace_id,runner_epoch,incarnation,state,identity_json,created_at,updated_at,guard_state,resource_kind,binding_generation)
VALUES ('sandbox_launches-launch_id','sandbox_launches-session_id','sandbox_launches-workspace_id',1,'sandbox_launches-incarnation','launching','{}',1,1,'untracked','agent',1);
INSERT INTO terminal_io_owners (incarnation,identity_json,state,created_at,updated_at)
VALUES ('terminal_io_owners-incarnation','{}','captured',1,1);
INSERT INTO terminal_host_requests (id,owner_user,session_id,request_id,incarnation,intent_hash,review_json,created_at,expires_at,run_id,terminal_id,error_code,acknowledged_at,acknowledged_by)
VALUES ('terminal_host_requests-id','terminal_host_requests-owner_user','terminal_host_requests-session_id','terminal_host_requests-request_id','terminal_host_requests-incarnation','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','{}',1,1,'terminal_runs-id','terminal_host_requests-terminal_id','terminal_host_requests-error_code',1,'terminal_host_requests-acknowledged_by');
INSERT INTO terminal_work_requests (owner_user,session_id,request_id,incarnation,workspace_id,runner_epoch,cwd,intent_hash,state,error_code,run_id,terminal_id,created_at,acknowledged_at,acknowledged_by)
VALUES ('terminal_work_requests-owner_user','terminal_work_requests-session_id','terminal_work_requests-request_id','terminal_work_requests-incarnation','terminal_work_requests-workspace_id',1,'terminal_work_requests-cwd','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','accepted','terminal_work_requests-error_code','terminal_runs-id','terminal_work_requests-terminal_id',1,1,'terminal_work_requests-acknowledged_by');
INSERT INTO execution_fences (owner_user,operation_id,session_id,intent_json,state,error_code,created_at,updated_at,cancel_requested_at,cancel_reason)
VALUES ('execution_fences-owner_user','execution_fences-operation_id','execution_fences-session_id','{}','fenced','execution_fences-error_code',1,1,1,'execution_fences-cancel_reason');
INSERT INTO execution_fence_targets (owner_user,operation_id,target_json)
VALUES ('execution_fence_targets-owner_user','execution_fence_targets-operation_id','{}');
INSERT INTO transition_acknowledgements (owner_user,operation_id,digest,items_json,client_id,generation,created_at)
VALUES ('transition_acknowledgements-owner_user','transition_acknowledgements-operation_id','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','{}','transition_acknowledgements-client_id',1,1);
INSERT INTO environment_events (owner_user,operation_id,session_id,from_workspace_id,to_workspace_id,revocation,state,created_at,updated_at)
VALUES ('environment_events-owner_user','environment_events-operation_id','environment_events-session_id','environment_events-from_workspace_id','environment_events-to_workspace_id','confirmed','pending',1,1);
INSERT INTO operation_authorities (owner_user,operation_id,revision,token_hash,deadline_at,issued_at,revoked_at)
VALUES ('operation_authorities-owner_user','operation_authorities-operation_id',1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',2,1,1);
INSERT INTO operation_authority_clock (id,max_seen_at)
VALUES (1,1);
INSERT INTO revocation_evaluations (owner_user,operation_id,evaluation_id,digest,status,items_total,items_json,created_at)
VALUES ('revocation_evaluations-owner_user','revocation_evaluations-operation_id','revocation_evaluations-evaluation_id','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','revocation_evaluations-status',1,'{}',1);
INSERT INTO folder_grants (grant_id,session_id,path,access,client_id,created_at,revoked_at)
VALUES ('folder_grants-grant_id','folder_grants-session_id','folder_grants-path','read','folder_grants-client_id',1,1);
INSERT INTO creation_admission_voids (owner_user,operation_id,command_id,session_id,input_hash,created_at)
VALUES ('session_creations-owner_user','session_creations-operation_id','creation_admission_voids-command_id','creation_admission_voids-session_id','creation_admission_voids-input_hash',1);
INSERT INTO execution_fence_voids (owner_user,operation_id,session_id,plan_hash,created_at)
VALUES ('execution_fence_voids-owner_user','execution_fence_voids-operation_id','execution_fence_voids-session_id','execution_fence_voids-plan_hash',1);
INSERT INTO standalone_folders (session_id,path)
VALUES ('s1','standalone_folders-path');
INSERT INTO standalone_place (id,path)
VALUES (1,'standalone_place-path');
