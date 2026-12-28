# 21 Scheduled runs always end and can be found again

Status: resolved

Blocked by: 12

Decisions: P86, P88.

## 1. A run stays "running" for good after a hard stop of the Gateway

**Now.** If the Gateway is killed while it hands a run to the Node, the run stays
`running` without a session. Every later time is skipped, "Run now" answers 409, and
nobody is told. In another case a cut run was recorded as completed with "(no final
answer)".

**Evidence.** mixed: **reported, reproduced twice**; **reported, seen once**.

**Want.** On start the Gateway settles such runs with the Node: continued, or failed
with the reason and a notice. The next time runs normally.

**Done when.** A conformance test kills it during the hand-over and sees the next run. A
cut run is never `completed`.

## 2. Deleting the conversation breaks the schedules it created

**Now.** A schedule the user approved in a conversation fails with "Session not found"
after the conversation is deleted, and pauses itself.

**Evidence.** **reported, read only**.

**Want.** A schedule that opens its own conversations goes on and belongs to the user.
One that runs inside the deleted conversation stops, and the delete sheet says so (P86).

**Done when.** Tests for both kinds.

## 3. A paused task disappears from the app

**Now.** After Pause no view lists it, so it cannot be resumed.

**Evidence.** **reported, seen once**.

**Want.** It stays in all views, grey, marked "Paused", with Resume.

**Done when.** A widget test pauses and resumes from the month and the list view.

## 4. Times that pass unnoticed

**Now.** A time that came during an update's wait is lost when the title is changed.
After the host slept, tasks within the hour can be recorded as missed. After a week
offline the missed entry of an every-minute task shows an old time.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** A due time is run or recorded, whatever is edited; the wait counts from
waking; the entry shows the latest time.

**Done when.** Tests with a fake clock.

## 5. A full disk makes the timer spin

**Now.** The schedule timer retries with no delay and writes hundreds of log lines a
second.

**Evidence.** **reported, reproduced**.

**Want.** It backs off up to a minute and logs a change of state only.

**Done when.** A test with a failing write counts the tries.

## 6. Notices of scheduled runs show internal words

**Now.** The Chinese Activity page shows "run completed" and "run missed", and a tap
does nothing.

**Evidence.** **reported, read only**.

**Want.** Both languages, and a tap opens the run or its schedule.

**Done when.** A widget test.

## 7. A frequent task makes the month view load megabytes

**Now.** A task every 15 minutes needs 16 requests and up to 10.8 MB, each entry with
the full prompt.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The range answer gives counts for each day and no prompt text; details are
read when opened.

**Done when.** A test measures the answer for a month below 100 KB.

## Comments

1. At its start the Gateway fails a run that had no session yet, and follows the
   others: a task that is still not in its session 30 seconds after the node is
   back fails with that reason. A run that ends without a final answer is failed,
   never completed.
2. A schedule no longer depends on the chat that proposed it. Every schedule opens
   its own conversations, so none runs inside an existing one; what stops with a
   deleted conversation is a run that is going on in it, and the delete sheet says
   so.
3. The calendar range lists paused schedules with `state: "paused"`; the app shows
   them in grey. An app older than this shows the word `paused`.
4. An edit that leaves the times alone keeps a due time that already came; the
   timer reads the wall clock at least every 30 seconds; the missed entry has the
   latest time.
5. While due times cannot be handled the timer pauses 1, 2, 4 and up to 60
   seconds, and logs the start and the end.
6. Notices of scheduled runs are worded in both languages. A tap opens the run's
   conversation, or the calendar when it has none.
7. Not done (optional). Leaving the prompt out of the range answer would empty the
   detail and the edit form of an older app, so it needs its own announced read.

Owner checks: a host that sleeps and wakes around a due time, and a full disk.
