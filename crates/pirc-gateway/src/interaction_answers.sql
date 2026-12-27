-- How the Gateway's own confirmations (schedule, calendar and memory
-- proposals) were answered, so that the owner's other devices can say so.
-- Steps a database from schema 1141.
CREATE TABLE gateway_interaction_answers (
  session_id TEXT NOT NULL,
  interaction_id TEXT NOT NULL,
  title TEXT NOT NULL,
  client_id TEXT NOT NULL,
  confirmed INTEGER NOT NULL,
  answered_at INTEGER NOT NULL,
  PRIMARY KEY (session_id, interaction_id)
);
