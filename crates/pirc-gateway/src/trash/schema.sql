-- The trash (P86): a Work conversation, a pot or a group that was deleted
-- keeps its rows and is named here until it is brought back or removed for
-- good. Whatever reads conversations, pots or threads for the user or for an
-- agent leaves out what is named here.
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
CREATE INDEX trash_owner ON trash(owner_user, deleted_at DESC);
-- Who deleted, brought back or finally removed what kind of thing, and when,
-- by id. It holds nothing of the thing itself, and no request removes a row.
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
CREATE INDEX deletion_records_owner ON deletion_records(owner_user, at DESC);
-- The final removal is recorded with the removal itself, whichever way the
-- rows go.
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
-- Conversations no one can use: being deleted, deleted, or in the trash.
CREATE VIEW unavailable_sessions AS
 SELECT session_id FROM session_deletions
 UNION ALL SELECT ref FROM trash WHERE kind='work';
