# 44 Tests protect the rules that matter

Status: ready-for-agent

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

5. Both client path filters include shared fixtures and design data. The
   IndexedDB suite uses the browser test configuration. Check runs the isolated
   transport matrix, V1 in a required browser and the SSH agent tests under
   bubblewrap. The workflow tests failed before these edits and passed after.
   The Linux jobs and Chrome tests still need CI.
8. Not reproduced. `compose-test.sh` already captures the entire log before
   matching; `smoke.sh` checks a file. Ran the actual `logged` function under
   `bash -euo pipefail` with the ready line followed by 4 MB of output and
   with no ready line. Both verdicts were correct. No local Docker run.
