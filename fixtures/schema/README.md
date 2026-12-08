# Schema fixtures

Gateway (`gateway/<version>.sql`) and node (`node/<version>.sql`) databases as each release
left them, written down as SQL text with made-up rows. The Gateway and node tests rebuild each
one, step it up to the current schema and compare it with a new database. They are recorded at a
release and never changed afterwards; see
[Schema migrations](../../docs/development/releasing.md#schema-migrations). There are none
before pirc 0.11.0.
