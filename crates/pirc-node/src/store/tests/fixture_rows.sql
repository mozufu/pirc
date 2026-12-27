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
