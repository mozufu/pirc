-- How many requests a row stands for: 1, or those of one day once its details
-- are older than the ledger keeps them (usage/retention.rs). Steps a database
-- from schema 1148.
ALTER TABLE usage_events ADD COLUMN requests INTEGER NOT NULL DEFAULT 1
  CHECK(requests>=1);
