-- The files of Chat (P91), on top of trash/schema.sql. The Gateway keeps them
-- in `<state>/chat-files`; a file of Work stays on its host.
CREATE TABLE chat_files (
 id TEXT PRIMARY KEY CHECK(length(id) BETWEEN 8 AND 100),
 owner_user TEXT NOT NULL,
 -- NULL until its message is known, as with the file a pot hands over.
 thread_id TEXT REFERENCES threads(id) ON DELETE CASCADE,
 -- NULL while it waits to be sent, and again when its message is taken back.
 message_id TEXT REFERENCES messages(id) ON DELETE SET NULL,
 position INTEGER NOT NULL DEFAULT 0,
 -- The pot that handed it over; NULL for the user.
 pot_id TEXT,
 name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 255),
 mime_type TEXT NOT NULL CHECK(length(mime_type) BETWEEN 1 AND 255),
 byte_size INTEGER NOT NULL CHECK(byte_size>=0),
 sha256 TEXT NOT NULL CHECK(length(sha256)=64),
 -- Where the content came from (P29): a file one was given stays external,
 -- whoever sends it on.
 trust TEXT NOT NULL DEFAULT 'clean' CHECK(trust IN ('clean','external')),
 -- The size of a picture as it is shown; NULL for any other file.
 width INTEGER CHECK(width>0),
 height INTEGER CHECK(height>0),
 state TEXT NOT NULL DEFAULT 'arriving' CHECK(state IN ('arriving','ready','deleted')),
 created_at INTEGER NOT NULL,
 -- The last time something was done with it before it was sent.
 touched_at INTEGER NOT NULL
);
CREATE INDEX chat_files_message ON chat_files(message_id, position) WHERE message_id IS NOT NULL;
CREATE INDEX chat_files_thread ON chat_files(thread_id);
CREATE INDEX chat_files_owner ON chat_files(owner_user, created_at DESC);
CREATE INDEX chat_files_content ON chat_files(owner_user, sha256);
-- A message of files alone: its body names them, for an app that shows none.
ALTER TABLE messages ADD COLUMN only_files INTEGER NOT NULL DEFAULT 0 CHECK(only_files IN (0,1));
