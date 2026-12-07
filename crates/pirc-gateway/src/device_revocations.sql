-- A revoked device's terminals and control end with it (plans/security.md,
-- Step 10). Applied after pots/origin_records.sql to every database, new or
-- from schema 1133.

-- The paired device whose client took control; NULL for a browser. No
-- foreign key: revoking deletes the device's token row.
ALTER TABLE leases ADD COLUMN device_id TEXT;

-- Nodes still to tell that a device was revoked: they end the terminals it
-- opened and release the control it held. A row is deleted only after its
-- node answers, so an offline node is told when it registers again.
CREATE TABLE device_revocations (
 device_id TEXT NOT NULL,
 owner_user TEXT NOT NULL,
 node_id TEXT NOT NULL,
 created_at INTEGER NOT NULL,
 PRIMARY KEY (device_id, node_id)
);
