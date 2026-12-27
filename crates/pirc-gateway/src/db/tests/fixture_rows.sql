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
INSERT INTO pots (id,owner_user,name,created_at,updated_at) VALUES ('p','alice','Pot',8,8);
INSERT INTO pot_permissions (pot_id) VALUES ('p');
INSERT INTO pot_runtime (pot_id) VALUES ('p');
INSERT INTO pot_reminders (id,pot_id,owner_user,note,due_at,created_at)
VALUES ('r','p','alice','Check the build',9,8);
INSERT INTO pot_activity (id,owner_user,pot_id,pot_name,pot_avatar_kind,pot_avatar_swatch,
 pot_avatar_shape,at,kind,summary)
VALUES ('a1','alice','p','Pot','creature',1,'blob',8,'created','Pot was created');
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
