-- The external content reader (plans/security.md, Step 3b; P41). Applied
-- after tool_gate.sql to every database, new or from schema 1124.

-- Addresses a pot was given, so reading their digest is not an exit (P41):
-- http(s) addresses in the user's clean messages to the pot, its web
-- search results and the links of its validated digests. Matched by exact
-- string. Reset trust clears them.
CREATE TABLE pot_known_urls (
 pot_id TEXT NOT NULL REFERENCES pots(id) ON DELETE CASCADE,
 url TEXT NOT NULL CHECK(length(url) BETWEEN 8 AND 2048
  AND (url GLOB 'http://*' OR url GLOB 'https://*')),
 source TEXT NOT NULL CHECK(source IN ('user','search','digest')),
 created_at INTEGER NOT NULL,
 PRIMARY KEY(pot_id, url)
);
CREATE INDEX pot_known_urls_age ON pot_known_urls(pot_id, created_at);
-- At most 1000 per pot (POT_KNOWN_URLS_MAX in pirc-protocol): each insert
-- forgets the oldest beyond that. A forgotten address only makes a later
-- read of it the stricter class.
CREATE TRIGGER pot_known_urls_cap AFTER INSERT ON pot_known_urls BEGIN
 DELETE FROM pot_known_urls WHERE rowid IN (
  SELECT rowid FROM pot_known_urls WHERE pot_id=NEW.pot_id
  ORDER BY created_at DESC, rowid DESC LIMIT -1 OFFSET 1000
 );
END;

-- The owner-wide reader model (Settings → Pots → Reader model), apart from
-- `pot_settings`. Without a row, or with both columns NULL, the Gateway
-- uses its default: the cheapest configured model.
CREATE TABLE pot_reader_settings (
 owner_user TEXT PRIMARY KEY,
 provider TEXT CHECK(provider IS NULL OR length(provider) BETWEEN 1 AND 200),
 model TEXT CHECK(model IS NULL OR length(model) BETWEEN 1 AND 500),
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0),
 updated_at INTEGER NOT NULL,
 CHECK((provider IS NULL) = (model IS NULL))
);
