-- Representative rows at the current Gateway schema, from which a release
-- records its fixture (docs/development/releasing.md). They must fit the
-- current schema with foreign keys on: extend them when a change adds a
-- table or a column worth keeping. Made-up data only.
INSERT INTO workspaces (id,host_id,display_name,canonical_path,defaults_json,created_at,kind,repo)
VALUES ('w1','n1','Project','/srv/project','{}',1,'directory','github.com/example/project');
INSERT INTO sessions (id,workspace_id,private_session_path,name,node_id,owner_user,created_at,updated_at)
VALUES ('s1','w1','/state/sessions/s1.jsonl','Fix the build','n1','alice',3,4);
INSERT INTO device_tokens (id,owner_user,name,token_hash,created_at,expires_at,last_used_at)
VALUES ('d1','alice','Phone','fixture-hash-not-a-token',5,4102444800000,6);
INSERT INTO memory_entries (id,owner_user,kind,content,status,revision,origins_json,sources_json,
 created_at,updated_at)
VALUES ('m1','alice','fact','Prefers short answers.','active',1,'[]','[]',7,7);
INSERT INTO memory_log (owner_user,entry_id,revision,op,content,origins_json,sources_json,actor,at)
VALUES ('alice','m1',1,'create','Prefers short answers.','[]','[]','user',7);
INSERT INTO pots (id,owner_user,name,created_at,updated_at,avatar_custom_color)
VALUES ('p','alice','Pot',8,8,'#12AB9F');
INSERT INTO pot_permissions (pot_id) VALUES ('p');
INSERT INTO pot_runtime (pot_id) VALUES ('p');
INSERT INTO pot_reminders (id,pot_id,owner_user,note,due_at,created_at)
VALUES ('r','p','alice','Check the build',9,8);
INSERT INTO pot_activity (id,owner_user,pot_id,pot_name,pot_avatar_kind,pot_avatar_swatch,
 pot_avatar_shape,at,kind,summary,text_json,pot_avatar_custom_color)
VALUES ('a1','alice','p','Pot','creature',1,'blob',8,'created','Pot was created',
 '{"key":"created","args":{"name":"Pot"}}','#12AB9F');
INSERT INTO update_settings (singleton,check_enabled,allow_prereleases,revision) VALUES (1,1,0,2);
INSERT INTO threads (id,owner_user,kind,name,pot_a,last_seq,created_at,updated_at)
VALUES ('t','alice','direct','','p',2,8,8);
INSERT INTO pot_wakes (id,pot_id,owner_user,source,thread_id,content,state,reply,created_at,settled_at,
 replying_at,expires_at,reply_version)
VALUES ('w','p','alice','user','t','Hello','settled','Hi there',8,9,9,10,3);
INSERT INTO messages (id,thread_id,seq,author_kind,author_id,body,created_at,wake_id)
VALUES ('m1','t',1,'user',NULL,'Hello',8,NULL),('m2','t',2,'pot','p','Hi there',9,'w');
INSERT INTO pot_handovers (id,owner_user,from_pot_id,to_kind,proposed_by,created_at,thread_id,message_id)
VALUES ('h','alice','p','user','pot',9,'t','m1');
INSERT INTO pot_command_domains (owner_user,domains_json,revision,updated_at)
VALUES ('alice','["docs.example.com"]',2,9);
INSERT INTO gateway_interaction_answers (session_id,interaction_id,title,client_id,confirmed,answered_at)
VALUES ('s','memory-proposal:x','Save USER memory?','web',1,9);
INSERT INTO checkpoint_workspace_owners (workspace_id,owner_user)
VALUES ('w1','checkpoint_workspace_owners-owner_user');
INSERT INTO commands (id,session_id,payload_hash,payload_json,status,result_json,error_text,created_at,updated_at)
VALUES ('commands-id','s1','commands-payload_hash','{}','commands-status','{}','commands-error_text',1,1);
INSERT INTO leases (session_id,client_id,generation,expires_at,updated_at,owner_user,device_id)
VALUES ('s1','leases-client_id',1,1,1,'leases-owner_user','leases-device_id');
INSERT INTO session_deletions (session_id,owner_user,status,created_at,workspace_id)
VALUES ('session_deletions-session_id','session_deletions-owner_user','session_deletions-status',1,'session_deletions-workspace_id');
INSERT INTO workspace_deletions (workspace_id,owner_user,status,created_at)
VALUES ('workspace_deletions-workspace_id','workspace_deletions-owner_user','workspace_deletions-status',1);
INSERT INTO clients (owner_user,client_id,device_id,name,user_agent,last_seen_at)
VALUES ('clients-owner_user','clients-client_id','clients-device_id','clients-name','clients-user_agent',1);
INSERT INTO session_actions (session_id,client_id,at)
VALUES ('session_actions-session_id','session_actions-client_id',1);
INSERT INTO memory_proposals (id,owner_user,action,target_id,target_revision,content,content_hash,quote,sources_json,session_id,status,created_at,decided_at)
VALUES ('memory_proposals-id','memory_proposals-owner_user','memory_proposals-action','memory_proposals-target_id',1,'memory_proposals-content','memory_proposals-content_hash','memory_proposals-quote','{}','memory_proposals-session_id','memory_proposals-status',1,1);
INSERT INTO memory_tombstones (owner_user,scope_id,content_hash,forgotten_at)
VALUES ('memory_tombstones-owner_user','memory_tombstones-scope_id','memory_tombstones-content_hash',1);
INSERT INTO memory_mirrors (node_id,ledger_key,watermark,updated_at,digest)
VALUES ('memory_mirrors-node_id','memory_mirrors-ledger_key',1,1,'memory_mirrors-digest');
INSERT INTO memory_records (node_id,ledger_key,id,content,relevance,recorded_at,git_json,source_ids_json,origins_json,node_session_id,session_id,workspace_id,owner_user,status,repo)
VALUES ('memory_records-node_id','memory_records-ledger_key','memory_records-id','memory_records-content','memory_records-relevance','memory_records-recorded_at','{}','{}','{}','memory_records-node_session_id','memory_records-session_id','memory_records-workspace_id','memory_records-owner_user','memory_records-status','memory_records-repo');
INSERT INTO schedules (id,owner_user,workspace_id,title,prompt,cron,run_at,timezone,model_json,thinking,status,next_run_at,created_by_session,created_at,updated_at,notify,proposer_kind,proposer_pot,proposer_trust)
VALUES ('schedules-id','schedules-owner_user','schedules-workspace_id','schedules-title','schedules-prompt','schedules-cron',1,'schedules-timezone','{}','schedules-thinking','schedules-status',1,'schedules-created_by_session',1,1,'schedules-notify','user','schedules-proposer_pot','clean');
INSERT INTO schedule_runs (id,schedule_id,owner_user,due_at,status,session_id,result,started_at,finished_at,created_at,origin)
VALUES ('schedule_runs-id','schedule_runs-schedule_id','schedule_runs-owner_user',1,'schedule_runs-status','schedule_runs-session_id','schedule_runs-result',1,1,1,'schedule_runs-origin');
INSERT INTO schedule_proposals (id,owner_user,session_id,schedule_id,spec_json,status,expires_at,created_at,operation,context_trust,proposer_pot)
VALUES ('schedule_proposals-id','schedule_proposals-owner_user','schedule_proposals-session_id','schedule_proposals-schedule_id','{}','schedule_proposals-status',1,1,'schedule_proposals-operation','clean','schedule_proposals-proposer_pot');
INSERT INTO push_subscriptions (id,owner_user,endpoint,p256dh,auth,kind,name,device_id,created_at,last_success_at,failures,levels_json,quiet_start,quiet_end,time_zone,lock_screen,digest_at,revision,summary_mark,summary_now)
VALUES ('push_subscriptions-id','push_subscriptions-owner_user','push_subscriptions-endpoint','push_subscriptions-p256dh','push_subscriptions-auth','push_subscriptions-kind','push_subscriptions-name','push_subscriptions-device_id',1,1,1,'{}','push_subscriptions-quiet_start','push_subscriptions-quiet_end','push_subscriptions-time_zone','hidden','push_subscriptions-digest_at',1,1,1);
INSERT INTO push_digest_items (id,subscription_id,category,title,created_at)
VALUES (1,'push_subscriptions-id','push_digest_items-category','push_digest_items-title',1);
INSERT INTO workspace_capabilities (workspace_id,policy_json)
VALUES ('w1','{}');
INSERT INTO workspace_removals (workspace_id,owner_user,removed_at,status,token)
VALUES ('w1','workspace_removals-owner_user',1,'checking','workspace_removals-token');
INSERT INTO assistant_node (singleton,node_id)
VALUES (1,'assistant_node-node_id');
INSERT INTO images (id,owner_user,mime_type,bytes,created_at,role)
VALUES ('images-id','images-owner_user','image/png','x',1,'avatar');
INSERT INTO user_profiles (owner_user,display_name,avatar_color,avatar_image,revision,updated_at,avatar_custom_color)
VALUES ('user_profiles-owner_user','user_profiles-display_name',1,'images-id',1,1,'#12AB9F');
INSERT INTO calendar_events (id,owner_user,creation_key,creation_hash,spec_json,revision,end_before,deleted,created_at,updated_at)
VALUES ('calendar_events-id','calendar_events-owner_user','calendar_events-creation_key','calendar_events-creation_hash','{}',1,'calendar_events-end_before',1,1,1);
INSERT INTO calendar_exceptions (event_id,original_start,spec_json,cancelled)
VALUES ('calendar_events-id','calendar_exceptions-original_start','{}',1);
INSERT INTO calendar_permissions (owner_user,allow_read,allow_propose)
VALUES ('calendar_permissions-owner_user',1,1);
INSERT INTO calendar_proposals (id,owner_user,session_id,event_id,expected_revision,operation,spec_json,scope,occurrence,request_hash,status,expires_at,created_at,decision,applied_event_id,result_json,context_trust)
VALUES ('calendar_proposals-id','calendar_proposals-owner_user','calendar_proposals-session_id','calendar_proposals-event_id',1,'calendar_proposals-operation','{}','calendar_proposals-scope','calendar_proposals-occurrence','calendar_proposals-request_hash','calendar_proposals-status',1,1,'calendar_proposals-decision','calendar_proposals-applied_event_id','{}','clean');
INSERT INTO calendar_reminder_deliveries (event_id,occurrence_key,reminder_minutes,status,created_at)
VALUES ('calendar_events-id','calendar_reminder_deliveries-occurrence_key',1,'calendar_reminder_deliveries-status',1);
INSERT INTO conversation_submissions (owner_user,operation_id,workspace_id,node_id,local_workspace_id,session_id,node_operation_id,command_id,submission_hash,payload_json,state,created_at,updated_at,attachments_expires_at,attachments_expired_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submissions-workspace_id','conversation_submissions-node_id','conversation_submissions-local_workspace_id','conversation_submissions-session_id','conversation_submissions-node_operation_id','conversation_submissions-command_id','conversation_submissions-submission_hash','{}','preparing',1,1,1,1);
INSERT INTO conversation_submission_attachments (owner_user,operation_id,attachment_id,byte_size,sha256,created_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_attachments-attachment_id',1,'conversation_submission_attachments-sha256',1);
INSERT INTO conversation_submission_cleanup (session_id,owner_user,operation_id,attachment_ids_json,created_at,last_attempt_at)
VALUES ('conversation_submission_cleanup-session_id','conversation_submission_cleanup-owner_user','conversation_submission_cleanup-operation_id','{}',1,1);
INSERT INTO conversation_submission_acceptances (owner_user,operation_id,phase,accepted_at,updated_at,model_json,thinking,node_session_id,upload_ids_json,last_error_code)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','accepted',1,1,'{}','conversation_submission_acceptances-thinking','conversation_submission_acceptances-node_session_id','{}','conversation_submission_acceptances-last_error_code');
INSERT INTO conversation_submission_dispatches (owner_user,operation_id,command_id,input_hash,state,outcome,stop_requested,stop_confirmed,admitted_at,last_error_code,created_at,updated_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_dispatches-command_id','conversation_submission_dispatches-input_hash','dispatched','pending',0,0,NULL,'conversation_submission_dispatches-last_error_code',1,1);
INSERT INTO conversation_submission_remote_cleanup (owner_user,operation_id,session_id,node_id,node_operation_id,local_workspace_id,submission_hash,expected_node_session_id,created_at,last_attempt_at,last_error_code)
VALUES ('conversation_submission_remote_cleanup-owner_user','conversation_submission_remote_cleanup-operation_id','conversation_submission_remote_cleanup-session_id','conversation_submission_remote_cleanup-node_id','conversation_submission_remote_cleanup-node_operation_id','conversation_submission_remote_cleanup-local_workspace_id','conversation_submission_remote_cleanup-submission_hash','conversation_submission_remote_cleanup-expected_node_session_id',1,1,'conversation_submission_remote_cleanup-last_error_code');
INSERT INTO conversation_submission_stop_controls (owner_user,operation_id,client_id,generation,expires_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_stop_controls-client_id',1,1);
INSERT INTO conversation_submission_pending_stops (owner_user,operation_id,node_id,node_operation_id,local_workspace_id,submission_hash,created_at,last_attempt_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_pending_stops-node_id','conversation_submission_pending_stops-node_operation_id','conversation_submission_pending_stops-local_workspace_id','conversation_submission_pending_stops-submission_hash',1,1);
INSERT INTO conversation_submission_retry_attempts (owner_user,operation_id,retry_id,command_id,previous_command_id,attempt_number,created_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_retry_attempts-retry_id','conversation_submission_retry_attempts-command_id','conversation_submission_retry_attempts-previous_command_id',1,1);
INSERT INTO conversation_submission_retry_retirements (owner_user,operation_id,retry_id,previous_command_id,retired_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_retry_retirements-retry_id','conversation_submission_retry_retirements-previous_command_id',1);
INSERT INTO mode_policy_versions (mode_id,revision,mode_json)
VALUES ('mode_policy_versions-mode_id',1,'{}');
INSERT INTO memory_version_contexts (log_seq,origin_json)
VALUES (1,'{"version":1}');
INSERT INTO memory_proposal_contexts (proposal_id,origin_json)
VALUES ('memory_proposals-id','{"version":1}');
INSERT INTO command_environments (command_id,binding_json)
VALUES ('commands-id','{"version":1}');
INSERT INTO conversation_transition_previews (owner_user,operation_id,session_id,target_workspace_id,intent_hash,plan_hash,plan_json,created_at)
VALUES ('conversation_transition_previews-owner_user','conversation_transition_previews-operation_id','s1','w1','conversation_transition_previews-intent_hash','conversation_transition_previews-plan_hash','{}',1);
INSERT INTO conversation_node_fences (owner_user,operation_id,session_id,intent_digest,state,created_at)
VALUES ('conversation_node_fences-owner_user','conversation_node_fences-operation_id','conversation_node_fences-session_id','conversation_node_fences-intent_digest','fenced',1);
INSERT INTO conversation_transition_acceptances (owner_user,operation_id,session_id,intent_hash,frozen_json,state,created_at)
VALUES ('conversation_transition_acceptances-owner_user','conversation_transition_acceptances-operation_id','s1','conversation_transition_acceptances-intent_hash','{}','outcome_unknown',1);
INSERT INTO conversation_transition_progress (owner_user,operation_id,session_id,receipt_json,updated_at)
VALUES ('conversation_transition_progress-owner_user','conversation_transition_progress-operation_id','conversation_transition_progress-session_id','{}',1);
INSERT INTO conversation_operation_authorities (owner_user,operation_id,session_id,revision,token,deadline_at,issued_at,revoked_at)
VALUES ('conversation_operation_authorities-owner_user','conversation_operation_authorities-operation_id','conversation_operation_authorities-session_id',1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',2,1,1);
INSERT INTO conversation_authority_clock (id,max_seen_at)
VALUES (1,1);
INSERT INTO conversation_transition_cancellations (owner_user,operation_id,session_id,client_id,requested_at)
VALUES ('conversation_transition_acceptances-owner_user','conversation_transition_acceptances-operation_id','s1','conversation_transition_cancellations-client_id',1);
INSERT INTO conversation_submission_reconcile_attempts (owner_user,operation_id,attempted_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id',1);
INSERT INTO conversation_submission_voids (owner_user,operation_id,command_id,input_hash,requested_at,last_attempt_at)
VALUES ('conversation_submissions-owner_user','conversation_submissions-operation_id','conversation_submission_dispatches-command_id','conversation_submission_dispatches-input_hash',1,1);
INSERT INTO conversation_transition_voids (owner_user,operation_id,session_id,node_id,plan_hash,requested_at,last_attempt_at)
VALUES ('conversation_transition_acceptances-owner_user','conversation_transition_acceptances-operation_id','s1','conversation_transition_voids-node_id','conversation_transition_voids-plan_hash',1,1);
INSERT INTO usage_events (id,at,owner_user,session_id,node_id,node_session,actor_kind,actor_id,causal_root,purpose,provider,model,auth_kind,plan,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,cost_micros,api_equiv_micros,pricing_revision,outcome,estimated,requests)
VALUES (1,1,'usage_events-owner_user','usage_events-session_id','usage_events-node_id','usage_events-node_session','user','usage_events-actor_id','usage_events-causal_root','usage_events-purpose','usage_events-provider','usage_events-model','api_key','usage_events-plan',1,1,1,1,1,1,'usage_events-pricing_revision','ok',0,1);
INSERT INTO budget_reservations (id,owner_user,pot_id,node_id,node_session,month_start,month_end,day_start,day_end,money_micros,tokens,input_price,output_price,cache_read_price,cache_write_price,pricing_revision,state,actual_money_micros,actual_tokens,created_at,settled_at)
VALUES ('budget_reservations-id','budget_reservations-owner_user','budget_reservations-pot_id','budget_reservations-node_id','budget_reservations-node_session',1,1,1,1,1,1,1,1,1,1,'budget_reservations-pricing_revision','held',1,1,1,1);
INSERT INTO pot_responsibilities (id,pot_id,title,detail,position)
VALUES ('pot_responsibilities-id','p','pot_responsibilities-title','pot_responsibilities-detail',1);
INSERT INTO pot_observe_scopes (pot_id,kind,ref,lead)
VALUES ('p','project','pot_observe_scopes-ref',0);
INSERT INTO pot_dm_peers (pot_id,peer_pot_id,direction)
VALUES ('p','pot_dm_peers-peer_pot_id','send');
INSERT INTO pot_work_locations (pot_id,workspace_id,access)
VALUES ('p','pot_work_locations-workspace_id','read');
INSERT INTO pot_models (pot_id,position,provider,model)
VALUES ('p',1,'pot_models-provider','pot_models-model');
INSERT INTO pot_work_models (pot_id,provider,model,mode)
VALUES ('p','pot_work_models-provider','pot_work_models-model','direct');
INSERT INTO pot_settings (owner_user,cap_money_month_micros,cap_tokens_day,on_exhausted,activity_retention_days,count_subscription_money,loop_depth,loop_fanout,loop_no_progress_wakes,loop_no_progress_messages,loop_pair_messages_minute,loop_pair_messages_hour,loop_root_wakes_minute,handback_cooldown_s,revision)
VALUES ('pot_settings-owner_user',1,1,'pause_all',1,0,1,1,2,2,1,1,1,1,1);
INSERT INTO thread_members (thread_id,pot_id)
VALUES ('t','p');
INSERT INTO pot_works (id,owner_user,pot_id,session_id,workspace_id,title,provider,model,thinking,causal_root,state,created_at,updated_at,trust)
VALUES ('pot_works-id','pot_works-owner_user','p','pot_works-session_id','pot_works-workspace_id','pot_works-title','pot_works-provider','pot_works-model','pot_works-thinking','pot_works-causal_root','open',1,1,'clean');
INSERT INTO pot_work_instructions (id,work_id,causal_root,body,state,error,created_at,trust,pot_revision,provider,model,thinking,claimed_at,claim_refusal,sender_pot_id)
VALUES ('pot_work_instructions-id','pot_works-id','pot_work_instructions-causal_root','pot_work_instructions-body','sending','pot_work_instructions-error',1,'clean',1,'pot_work_instructions-provider','pot_work_instructions-model','pot_work_instructions-thinking',1,'pot_work_instructions-claim_refusal','pot_work_instructions-sender_pot_id');
INSERT INTO pot_session_settings (pot_id,provider,model,thinking,updated_at)
VALUES ('p','pot_session_settings-provider','pot_session_settings-model','pot_session_settings-thinking',1);
INSERT INTO budget_requests (id,owner_user,pot_id,window,amount_micros,tokens,reason,causal_root,depth,state,approved_amount_micros,approved_tokens,created_at,answered_at,context_trust)
VALUES ('budget_requests-id','budget_requests-owner_user','p','month',1,NULL,'budget_requests-reason','budget_requests-causal_root',1,'pending',1,1,1,NULL,'clean');
INSERT INTO obs_events (id,owner_user,source_kind,source_ref,condition_key,occurrence_key,source_revision,created_at)
VALUES ('obs_events-id','obs_events-owner_user','session','obs_events-source_ref','obs_events-condition_key','obs_events-occurrence_key','obs_events-source_revision',1);
INSERT INTO obs_targets (event_id,pot_id,lead)
VALUES ('obs_events-id','p',0);
INSERT INTO obs_observations (id,pot_id,event_id,note,evidence_json,created_at,trust)
VALUES ('obs_observations-id','p','obs_events-id','obs_observations-note','{}',1,'clean');
INSERT INTO obs_notifications (id,owner_user,event_id,issuer_pot_id,observation_ids_json,state,created_at,updated_at,deleted_noters_json)
VALUES ('obs_notifications-id','obs_notifications-owner_user','obs_events-id','p','{}','open',1,1,'{}');
INSERT INTO obs_dispatches (id,owner_user,event_id,purpose_key,pot_id,work_id,state,created_at)
VALUES ('obs_dispatches-id','obs_dispatches-owner_user','obs_events-id','obs_dispatches-purpose_key','p','obs_dispatches-work_id','active',1);
INSERT INTO pot_handover_items (handover_id,kind,ref,label,item_key,fit,reason)
VALUES ('h','responsibility','pot_handover_items-ref','pot_handover_items-label','pot_handover_items-item_key','ok','pot_handover_items-reason');
INSERT INTO causal_roots (id,owner_user,origin_kind,origin_ref,thread_id,initiator_pot,depth_limit,fanout_limit,budget_money_micros,budget_tokens,spent_money_micros,spent_tokens,reserved_money_micros,reserved_tokens,state,suspend_reason,suspended_at,blocked_since,last_progress_at,created_at)
VALUES ('causal_roots-id','causal_roots-owner_user','user_message','causal_roots-origin_ref','causal_roots-thread_id','p',1,1,1,1,1,1,1,1,'active','causal_roots-suspend_reason',1,1,1,1);
INSERT INTO causal_root_events (id,root_id,at,kind,pot_id,peer_pot_id,purpose_json)
VALUES ('causal_root_events-id','causal_roots-id',1,'wake','causal_root_events-pot_id','causal_root_events-peer_pot_id','{}');
INSERT INTO root_reservations (reservation_id,root_id,money_micros,tokens,created_at)
VALUES ('root_reservations-reservation_id','causal_roots-id',1,1,1);
INSERT INTO pot_memory (id,pot_id,content,revision,created_at,updated_at,trust,wake_id,origin,written_at,promoted_revision)
VALUES ('pot_memory-id','p','pot_memory-content',1,1,1,'clean','pot_memory-wake_id','user',1,1);
INSERT INTO pot_outbound_allowlist (pot_id,entry)
VALUES ('p','pot_outbound_allowlist-entry');
INSERT INTO pot_past_sessions (session_id,pot_id,ended_at)
VALUES ('pot_past_sessions-session_id','p',1);
INSERT INTO pot_known_urls (pot_id,url,source,created_at)
VALUES ('p','https://docs.example.com/','user',1);
INSERT INTO pot_reader_settings (owner_user,provider,model,revision,updated_at)
VALUES ('pot_reader_settings-owner_user','pot_reader_settings-provider','pot_reader_settings-model',1,1);
INSERT INTO pot_work_tombstones (session_id,owner_user,trust,title,deleted_pot_name,created_at)
VALUES ('pot_work_tombstones-session_id','pot_work_tombstones-owner_user','clean','pot_work_tombstones-title','pot_work_tombstones-deleted_pot_name',1);
INSERT INTO effect_approvals (id,owner_user,pot_id,op,args_digest,args_preview,args_json,target,effect_class,trust,origin,user_asked,depth,pot_revision,state,created_at,keeps_browser_logins)
VALUES ('effect_approvals-id','effect_approvals-owner_user','p','effect_approvals-op','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','effect_approvals-args_preview','{}','effect_approvals-target','read','clean','user',0,1,1,'pending',1,0);
INSERT INTO effect_grants (id,owner_user,pot_id,scope_kind,scope_id,effect_class,target,pot_revision,approval_id,created_at,expires_at,reason)
VALUES ('effect_grants-id','effect_grants-owner_user','p','pot','effect_grants-scope_id','read','effect_grants-target',1,'effect_grants-approval_id',1,2,'effect_grants-reason');
INSERT INTO model_approvals (id,owner_user,pot_id,work_title,workspace_id,provider,model,depth,reason,estimate_micros,state,created_at,context_trust)
VALUES ('model_approvals-id','model_approvals-owner_user','p','model_approvals-work_title','model_approvals-workspace_id','model_approvals-provider','model_approvals-model',1,'model_approvals-reason',1,'pending',1,'clean');
INSERT INTO device_revocations (device_id,owner_user,node_id,created_at)
VALUES ('device_revocations-device_id','device_revocations-owner_user','device_revocations-node_id',1);
INSERT INTO update_check (singleton,index_json,releases_json,looked_up_json,last_attempt_at,last_good_at,last_result)
VALUES (1,'{}','{}','{}',1,1,'update_check-last_result');
INSERT INTO update_drain_fence (singleton,plan_id,since)
VALUES (1,'update_drain_fence-plan_id',1);
INSERT INTO deleted_pot_appearances (pot_id,owner_user,direct_thread_id,kind,swatch,shape,seed,custom_color)
VALUES ('deleted_pot_appearances-pot_id','deleted_pot_appearances-owner_user','deleted_pot_appearances-direct_thread_id','creature',1,'random',1,'#12AB9F');
INSERT INTO workspace_checks (workspace_id,owner_user,revision,timeout_seconds,checks_json,updated_at)
VALUES ('w1','workspace_checks-owner_user',1,10,'[]',1);
INSERT INTO run_check_rounds (id,session_id,run_id,seq,trigger,outcome,reason,settings_revision,timeout_seconds,checks_json,results_json,started_at,deadline_at,finished_at)
VALUES ('run_check_rounds-id','s1','run_check_rounds-run_id',1,'run_ended','checking','run_check_rounds-reason',1,10,'[]','[]',1,1,1);
INSERT INTO pot_session_cleanups (session_id,owner_user,thread_id)
VALUES ('pot_session_cleanups-session_id','pot_session_cleanups-owner_user','t');
INSERT INTO update_activity (id,owner_user,plan_id,at,outcome,version,other_version)
VALUES ('update_activity-id','alice','upd_fixture',9,'updated','0.11.1','0.11.0');
INSERT INTO trash (kind,ref,owner_user,deleted_at,purge_at,state,halts,remove_folder,removed_by,removed_device,problem)
VALUES ('pot','trash-ref','trash-owner_user',1,2,'removing',1,1,'user','trash-removed_device','trash-problem');
INSERT INTO deletion_records (id,owner_user,at,action,kind,ref,actor,device_id)
VALUES ('deletion_records-id','deletion_records-owner_user',1,'trashed','pot','deletion_records-ref','user','deletion_records-device_id');
INSERT INTO chat_files (id,owner_user,thread_id,message_id,position,pot_id,name,mime_type,byte_size,sha256,trust,width,height,state,created_at,touched_at)
VALUES ('chat_files-id','alice','t','m2',1,'p','report.pdf','application/pdf',1,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','external',1,1,'ready',1,1);
INSERT INTO reply_languages (owner_user,choice,app_language)
VALUES ('reply_languages-owner_user','en','zh-Hant');
