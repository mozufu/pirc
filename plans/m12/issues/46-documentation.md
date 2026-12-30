# 46 The documents describe what is there

Status: resolved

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

### 1, 2, 4 and 5. Checks on macOS

- Ran the three command lines in `first-send-acceptance.md` with snapshot
  updates disabled. The debug build, 1,247 Gateway tests and six checks in
  the five named conformance targets passed. The renderer format command
  checked 310 files; the generated catalog is excluded.
- With isolated state, a local Gateway and chat and coding nodes, checked
  both curl examples, `GET` and `PUT /api/agent-preferences` and
  `GET /api/devices` on debug and release builds. Both nodes were online.
  The nodes probe needed the client header (426 without it).
- `bun run version:check`, `bun run build`, `bun run typecheck` and
  `bun test scripts/test/documentation.test.ts` passed. `bun run check`
  stopped at the first screencast frame in `browser_engine`; rerunning
  `cargo test --locked -p pirc-node --test browser_engine` passed all 20.
- Checked the upgrade notes against the 1137 migration, the dev.2 and
  current installers, the drain fence and participant deadline. All 120
  updater tests passed. The 14 days were already in the guide; clarified
  the starting point, expiry and operator action.
- Fixed three obsolete section links. A local check of 1,090 relative
  Markdown links and anchors passed. Replaced two outdated Rust test names
  and three citations of the ignored memory case with active coverage.
  Flutter: 40 app checks (browser panel, message documents, links and
  forms, Web content, guards, script note and shell) and 14 renderer
  checks (remote content and malformed diagrams) passed.
- Not run: operating on a live installation or backups, service and account
  changes, external proxy and sign-in examples, Docker, Linux systemd and
  cross-host operations, signing, version changes, release preparation,
  publishing or workflow dispatch. Fixture recording used temporary files;
  the release-only baseline collapse was not performed.

### 4. Owner review

The owner accepted the operator steps (2026-12-30). They were compared with the
program; nobody has followed them on a live installation yet.

### 6. Completed (2026-12-30)

The owner confirmed by read-only queries that immutable releases are
enabled for `mozufu/pirc` (`enabled: true`). Both `v0.11.0-dev.2` and
`v0.11.0-alpha.1` reported `immutable: true`. The guide keeps that statement.

The owner also confirmed that `pirc-gateway`, `pirc-node`, `pirc-updater`
and `pirc-web` under `ghcr.io/mozufu` are public and accessible without
signing in. `pirc-web` shipped with `v0.11.0-alpha.1`. The guide now calls
for a visibility and repository-link check only when adding a new package,
without assuming its initial visibility.
