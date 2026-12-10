# Timeline fixtures

Golden cases for a client that turns gateway snapshots and events into a chat timeline: the Dart port in `packages/pirc_client` (`test/timeline_fixtures_test.dart`) and the app's session tests read them.

Each file holds a raw `GET /api/sessions/:id/snapshot` reply (`snapshot`), the raw `/api/events` messages that follow it (`events`), and `expected`: a projection of the client state after the snapshot and after every event has been applied. The projection leaves out timestamps and anything clients may format differently.

The old Svelte web client generated `expected`; it was deleted on 2026-12-10 (see [historical records](../../docs/development/historical-records.md#removed-svelte-web-client)), and the generator is `git show 065e3560:apps/web/src/lib/timeline-fixtures.test.ts`. Today the files are edited by hand: after an intended behavior change, update `snapshot`, `events` and `expected` together, keep the Dart test's projection in step, and run `npx prettier --write fixtures`.
