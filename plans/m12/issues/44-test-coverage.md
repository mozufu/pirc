# 44 Tests protect the rules that matter

Status: resolved

Blocked by: none

Decision: P104. Linux arm64 runs with every CI run; macOS runs only before a release.
Each group below is a gap where the reviewer changed a rule and all tests still passed.

## 1. Four repository memory tests count as passed without running

**Now.** They return at once when no agent can start, which is always so in CI.

**Evidence.** **reported, reproduced twice**.

**Want.** They run in a job that can start an agent, and fail when they cannot.

**Done when.** The CI log shows them; breaking a rule makes them red.

## 2. Budget rules

**Now.** Unclear costs, last month's spending, money already spent in a chain; the
December window is tested only in December.

**Evidence.** mixed: **reported, reproduced twice**; **reported, read only**.

**Want.** A test for each rule, with a fixed clock.

**Done when.** Each rule broken by hand makes a test fail; the list is in the comments.

## 3. Journal rules

**Now.** A last line cut inside a character, no append after an unknown result, the 64
MiB limit.

**Evidence.** **reported, reproduced twice**.

**Want.** As above.

**Done when.** As above.

## 4. Rules of schedules, event replay, first messages, checks and cleared caches

**Evidence.** **reported, read only**.

**Want.** As above.

**Done when.** As above.

## 5. Checks that no workflow runs

**Now.** The IndexedDB tests, Dart checks when only shared cases or design files change,
the isolated build of `pirc-llm`, the browser check of forms, the ssh-agent isolation
test.

**Evidence.** **reported, read only**.

**Want.** Each runs in CI, or the document that names it says otherwise.

**Done when.** A CI run shows each.

## 6. Platforms that are built and never tested

**Now.** Releases carry macOS and arm64 programs, but no Rust test ever ran there. The
Android release build is first tried on release day, and its version is printed but not
compared.

**Evidence.** **reported, read only**.

**Want.** P104, and an Android release build once a week without signing.

**Done when.** The workflows exist and passed once.

## 7. The upgrade test uses mostly empty tables

**Now.** 89 of 104 Gateway tables and 36 of 43 Node tables are empty; nothing reminds of
a missing fixture for a new version.

**Evidence.** **reported, read only**.

**Want.** Every table has a row; a missing fixture fails the release check.

**Done when.** A step that drops a table's data makes it red.

## 8. The Docker check calls a healthy chat node unready

**Now.** `pipefail` with `grep -q`.

**Evidence.** **reported, reproduced**.

**Want.** It reads the whole log.

**Done when.** The check passes with a longer log.

## 9. Tests that fail at random or test something else

**Now.** Four timing tests, 25 checkpoint tests of a prototype, and fixed paths that
fail or skip on NixOS.

**Evidence.** **reported, read only**.

**Want.** They wait for events, test the product, and find programs by `PATH`. What
cannot run is reported as skipped.

**Done when.** 20 runs under load.

## 10. Smaller gaps

**Now.** 80 renderer test files were deleted with the old app, so sequence, journey and
board diagrams have no input. Not tested: the frame host with real headers, content
staying in its frame, the proxy examples, the API version in Kotlin, an icon newer than
its source, JavaScript packages in the APK. End-to-end runs ask GitHub for versions.

**Evidence.** **reported, read only**.

**Want.** A test for each; end-to-end runs stay local.

**Done when.** CI runs them.

## 11. Developer scripts

**Now.** After `flutter pub get`, `bun run check:base` stops at formatting.
`release-info.ts check` with a relative path checks another file.
`scripts/approval-stats.ts` fails on every 0.11 database.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** They work.

**Done when.** A test for each or a run in the comments.

## 12. Seen in earlier work

**Now.** The tests of `pirc-llm --no-default-features --features anthropic-messages` do
not compile. Some goldens drifted. The download of the seccomp profile in
`deploy/docker/smoke.sh` has no retry.

**Want.** Corrected; every changed golden is looked at.

**Done when.** The runs are listed in the comments.

## Comments

1. The four memory tests used to report success without an agent. All four
   now run against the Node executable with fake inference, including in the
   default suite. `bun scripts/agent-tests.ts` also builds the binary and
   checks the exact list and pass count in Check. All four passed on macOS.
   Removing either the changed-source guard or the incomplete-tool-group
   guard failed a test. Since `ffdf6e978` a timeout cancels a waiting hook;
   the test checks its real end event and cancellation, then moves the
   recorded operation in the disposable journal to exercise late ordering
   across a reused call ID and restart. It no longer assumes cancellation
   lets a waiting hook run on. The CI log still needs verification.

2. Fixed-clock budget tests failed with each of these mutations: omit the
   December rollover (UTC and Taipei); ignore either window boundary for
   money or tokens; include older reservations, omit charged ones or count
   settled ones again; treat missing usage as known, ignore reported usage
   on failure or abort, or make unknown charges free; omit stale settlement
   on the request or chain; skip a chain hold, release or spend, or settle
   twice. Restored code: 438 focused Gateway tests passed.

3. Journal tests failed when a cut UTF-8 tail was rejected, arbitrary invalid
   bytes were treated as a cut, a failed write could bypass reopening,
   either append path accepted a byte over 64 MiB or refused the exact
   limit, or parsing or reading accepted an oversized file. Restored code:
   39 focused agent tests passed.

4. Breaking each of the following rules failed a new test:
   - Schedule ownership, pause and revival, proposal expiry on deletion,
     pruning with unhandled runs, both limits, notification levels, open-run
     completion, missed-run ownership, missing final answers, withdrawn
     capabilities, late one-shot approval and redaction.
   - Connection-scoped probe caching, retry after probe failure, drain and
     read-only refusals, cumulative deadlines, report ownership and waiting
     for settlement before automatic checks.
   - First-message acceptance before materialization, receipt and workspace
     binding, current attempt and unchanged input, unique command IDs.
   - New replay epoch resets numbering; unreadable saved answers, drafts on
     account change or shared mode and another tab's account switch clear
     the corresponding local state.

   Restored code: 236 focused Gateway tests and 30 Dart tests passed.
   No mutation of Node replay, Gateway socket backpressure, the app's
   first-send controller or conformance cases.

5. Both client path filters include shared fixtures and design data. The
   IndexedDB suite uses the browser test configuration. Check runs the isolated
   transport matrix, V1 in a required browser and the SSH agent tests under
   bubblewrap. The workflow tests failed before these edits and passed after.
   All four IndexedDB tests passed in local Chrome, and V1 and V2 passed
   against debug binaries with temporary state. Linux jobs still need CI.

6. Check runs Rust tests on Linux arm64. Release runs Rust workspace
   tests on macOS before packaging. A weekly job builds an unsigned standard
   release APK. Signed and unsigned checks compare both version fields to
   `pubspec.yaml`. Mocked wrong names and build numbers passed before the fix
   and now fail. Workflow tests passed; the real jobs still need CI.

7. The original data missed 89 Gateway tables and 36 Node tables. Both
   table-loss tests failed with those rows. New fixtures `full-1149.sql`
   and `full-2105.sql` cover every table. Six fixture tests passed per
   database, including losing the contents of each table in turn. New
   schema versions need a complete fixture. Release preparation also checks
   that both files for its release version exist at the right schema. Its
   script test was added after the check; removing the Node guard in a
   temporary copy turned it red.
   Historical fixtures are unchanged. Rows are synthetic and do not cover
   all data-dependent branches. No schema or user database changed.

8. Not reproduced. `compose-test.sh` already captures the entire log before
   matching; `smoke.sh` checks a file. Ran the actual `logged` function under
   `bash -euo pipefail` with the ready line followed by 4 MB of output and
   with no ready line. Both verdicts were correct. No local Docker run.

9. Added 19 product recovery tests and four mid-copy tests. The broker and
   policy tests already use product code. Kept all prototype cases, including
   ones whose conflict labels and cleanup differ from the product. Tests find
   host programs on PATH. Both directory spellings are exercised on either
   filesystem, with the number of physically distinct files checked.

   Under CPU load on macOS eight integration targets passed 20 times; two of
   the 20 Node library runs failed. Replaced sleeps with observed pings on
   a paused clock, heartbeat and upgrade events, and an already expired
   three-second authority in the fixture. The three failures plus silent-link
   reconnect passed 20 more loaded rounds. The launch guard's original
   three-second deadline remains; a cold launch timed out earlier. The ticket
   does not identify the original four timing tests. Linux and NixOS still
   need confirmation.

10. Added input, layout and drawing checks for sequence, journey and board
    diagrams. The real frame host ran in headless Chrome with the Nix headers
    (five checks); proxy examples were compared statically, not deployed. Added
    checks of the Kotlin and Dart API constants, script files and notices,
    APK contents and local release requests in end-to-end runs. Mutations of
    rendering, headers, the host, Kotlin version, packaged scripts and release
    location failed. Regenerated icons matched byte for byte. Changing either
    a source SVG or a PNG failed the new manifest check. Actual Android
    builds still need CI.

11. All three optional issues reproduced. The formatting check now ignores
    package build output. A relative release index is checked from the caller's
    directory. Approval statistics use work sessions on 0.11 and still read the
    earlier delegation table on older databases. Both fixture suites pass.

12. The isolated Anthropic tests failed on `mapped_effort`, and the standalone
    Codex transport failed to compile a test and failed strict lint. The matrix
    now carries the pinned toolchain into its temporary workspace. All seven
    isolated configurations and the all-features suite passed on macOS.
    The profile download failed on a local HTTP 503 before the fix; the new
    loopback test receives the profile on its second request. Shell syntax
    passed. Docker was not started. The first app run timed out during suite
    loading. All 2,601 app golden cases across the 127 files and all 122
    `pirc_ui` cases passed on macOS with unchanged references and tolerance.

Local macOS checks: 307 script tests, TypeScript, Prettier, Dart formatting,
analysis of the app and both touched packages, and four renderer tests passed.
Rust formatting and strict clippy passed for the Gateway, agent, migrations,
conformance and LLM crates. Their test runs passed 1,911 plus 134 LLM cases.
The 306 ignored cases in the combined run require other environments or the
conformance executables. Node strict clippy passed. Its suite passed 1,159
cases, ignored seven and failed one: the first screencast frame was 1280 by
713 rather than 1280 by 800. The whole browser target passed on rerun (20
cases); the intermittent mismatch remains for review. No conformance
snapshots were recorded. No CI job or release was launched.
