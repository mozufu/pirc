-- Work without a project (P90). Each such conversation has a folder of its
-- own; its path is kept here, so a later change of the place, or a folder
-- removed by hand, never moves a conversation to another one.
CREATE TABLE standalone_folders (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 path TEXT NOT NULL UNIQUE
);

-- Where new ones are made, when it is not `~/pirc/work`.
CREATE TABLE standalone_place (
 id INTEGER PRIMARY KEY CHECK(id = 1),
 path TEXT NOT NULL
);
