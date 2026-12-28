# 18 Lists do not get slower as history grows

Status: resolved

Blocked by: none

Counts of statements are the measure. An index is an additive schema step; the plan
approves the partial indexes named here.

## 1. `GET /api/pots` runs 41 statements for each pot and scans all history

**Evidence.** **reproduced**. Test:
[pot-list-statements.patch](../repro/pot-list-statements.patch), see the
[list](../repro/README.md).

**Want.** A fixed number of statements for the list, and no scan of all causal roots,
reservations or the month's usage for each pot. A partial index on open causal roots may
be added.

**Done when.** The linked test passes with a constant count for 1 and 32 pots.

## 2. `GET /api/threads` and the notices run two or more statements for each row

**Evidence.** **reported, read only**.

**Want.** A fixed number of statements.

**Done when.** Tests for 1 and 200 rows.

## 3. Every model request scans all reservations ever made

**Evidence.** **reported, read only**.

**Want.** A partial index on open reservations, or settled rows older than two months
are removed.

**Done when.** A query-plan test.

## 4. Calendar and schedules query each event's exceptions one by one

**Now.** The same is done by two timers every 30 s.

**Evidence.** **reported, read only**.

**Want.** Exceptions are read once for the range.

**Done when.** A statement count for 1 and 500 events.

## 5. Slow work holds the only database lock

**Now.** Image writes and list reads keep the lock while they work, and with enough of
them even `/api/health` does not answer.

**Evidence.** **reported, read only**.

**Want.** Files are written outside the lock; `/api/health` never needs it. See also
"Reliability items of the M9 review".

**Done when.** A test with a slow image write reads a list at the same time.

## Comments

1. The pot list runs 17 statements with 1 pot and with 32 (before: 42 and 1,313).
   Schema 1147 adds `causal_roots_suspended`. One assertion of the linked test
   asked for a month's usage that costs nothing for each pot, which a list that
   sums usage cannot meet; it now asks that the month's usage is read once for
   the whole list.
2. Threads, a pot's view and the notices run the same statements for 1 and for
   200 rows.
3. Schema 1148 adds `budget_reservations_open`, a partial index of held and
   charged reservations. Settled rows are kept.
4. A calendar range, the reminder timer and the calendar poll of pots read the
   exceptions of one user with one statement. Schedules have no exceptions; the
   schedule list still reads the workspace and runs of each schedule, which this
   ticket does not cover.
5. Submission attachments are written and synced before the lock is taken, and
   what was written is removed if the submission was cancelled meanwhile. A
   request that waits for the database now hands its runtime worker over, so
   `GET /api/health` is answered however many wait. Images in messages are
   stored in the database itself, so their write stays under the lock.
