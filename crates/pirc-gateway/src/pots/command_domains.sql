-- The owner's command domains (schema 1141): the hosts the shell commands of
-- pots and their work may reach besides what a node allows, one list per
-- owner (pots/command_domains.rs). Without a row the list is empty and its
-- revision 1. Applied after run_checks/schema.sql to every database, new or
-- from schema 1140.
CREATE TABLE pot_command_domains (
 owner_user TEXT PRIMARY KEY CHECK(length(owner_user)>0),
 domains_json TEXT NOT NULL CHECK(json_valid(domains_json)
  AND json_type(domains_json)='array' AND json_array_length(domains_json)<=100),
 revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision>=1),
 updated_at INTEGER NOT NULL
);
