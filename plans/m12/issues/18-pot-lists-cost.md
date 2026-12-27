# 18 Lists do not get slower as history grows

Status: ready-for-agent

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
