-- Sessions a pot opened or instructed (plans/security.md, Step 3b). Their
-- agent asks the Gateway before each tool call that is not a plain read,
-- and their network stays inside the sandbox's domain allowlist. `trust` is
-- the lowest level an instruction carried; `preset` is the coordinating
-- pot's. Removed with its session.
CREATE TABLE pot_work_sessions (
 session_id TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
 trust TEXT NOT NULL CHECK(trust IN ('clean','external')),
 preset TEXT NOT NULL CHECK(preset IN ('strict','standard','trusted')),
 updated_at INTEGER NOT NULL
);
