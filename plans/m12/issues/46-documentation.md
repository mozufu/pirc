# 46 The documents describe what is there

Status: ready-for-agent

Blocked by: none

## 1. Documents that contradict the program

**Now.** Test commands for deleted tests, the format check of `packages/pirc_render`,
the old `kind` field, "Stop needs control", repository memory after shortening or
restoring, `503 node_offline` on delete, a decision card when an allowance ends.

**Evidence.** **reported, read only**.

**Want.** Corrected to the behaviour after this milestone.

**Done when.** Each command in the documents is run once.

## 2. Deployment and API reference

**Now.** Device routes are marked for the browser only. `/api/agent-preferences` is not
described. The guide promises Pause and Resume for goals on the Web, and a pot's thread
is made on first reading, not with the pot.

**Evidence.** **reported, read only**.

**Want.** Corrected.

**Done when.** As above.

## 3. Backup and release documents

**Now.** Manual steps name tables the Gateway does not have and say foreign keys are on;
following them leaves orphans. `releasing.md` uses the old repository name, a font test
that is not run and 7 instead of 90 days for symbols; the baseline steps compare the
wrong file.

**Evidence.** **reported, read only**.

**Want.** Corrected, and the manual steps tried on a copy.

**Done when.** The commands and their output are in the comments.

## 4. Release notes and operator steps

**Now.** Not described: pot colours and pictures are reset; a `dev.2` install in system
mode is updated by hand; what to do when a drain stays; how long hosts are caught up;
the browser's new path; the comment in the images example.

**Evidence.** **reported, read only**.

**Want.** Added.

**Done when.** Read by the owner.

## 5. What messages may show

**Now.** Media on macOS, forms, diagrams and the Android placeholder are described
wrongly; three links lead nowhere; two named tests do not exist or are ignored; most
"mobile parity" cases are said to be read by Dart tests.

**Evidence.** **reported, read only**.

**Want.** Corrected.

**Done when.** The link check passes.

## 6. Two sentences in `releasing.md` may be out of date

**Now.** "Immutable releases" and "`pirc-web` starts private".

**Want.** Checked against the repository's settings by the owner, then corrected.

**Done when.** The owner confirms both.

## Comments

### 3. Restore inspection (macOS)

Built two synthetic databases from the full fixtures. In a private temporary
directory, with `repo` pointing to this checkout, made SQLite backups and ran
the guide's probes on the copies only:

```sh
sqlite3 gateway-source.sqlite < "$repo/fixtures/schema/gateway/full-1149.sql"
sqlite3 node-source.sqlite < "$repo/fixtures/schema/node/full-2105.sql"
sqlite3 gateway-source.sqlite ".backup 'gateway.sqlite'"
sqlite3 node-source.sqlite ".backup 'node.sqlite'"
sqlite3 -readonly -bail gateway.sqlite <<'SQL'
PRAGMA foreign_keys=ON;
PRAGMA foreign_keys;
PRAGMA integrity_check;
PRAGMA foreign_key_check;
SELECT id,workspace_id,node_id,pi_session_id FROM sessions ORDER BY id;
SQL
sqlite3 -readonly -bail node.sqlite <<'SQL'
PRAGMA foreign_keys=ON;
PRAGMA foreign_keys;
PRAGMA integrity_check;
PRAGMA foreign_key_check;
SELECT id,workspace_id,private_session_path FROM sessions ORDER BY id;
SQL
```

```text
1
ok
s1|w1|n1|
1
ok
s1|w1|/state/sessions/s1.jsonl
```

Both foreign-key checks returned no rows. The fixtures are independent:
the Gateway's remote session ID is null. As a negative control, on each
copy in Python SQLite with `PRAGMA foreign_keys=ON` and `BEGIN`,
`DELETE FROM sessions WHERE id='s1'` returned `FOREIGN KEY constraint failed`.
After rollback both checks still returned no rows.

The two `record_the_current_schema_fixture` commands wrote temporary
`before-baseline.sql` files (one test passed per role). Both matched the
full fixtures byte for byte. Both `recorded_release_fixtures_step_up_to_the_current_schema`
tests passed on the current migration chains.
