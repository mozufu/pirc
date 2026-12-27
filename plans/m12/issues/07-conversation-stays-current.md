# 07 A conversation shows what the Gateway has

Status: resolved

Blocked by: none

## 1. Opening a conversation during output can miss its end or a question

**Now.** Between taking the snapshot and subscribing, events can fall into a gap: text,
the end of the run or a waiting question is missing until the next reload.

**Evidence.** **reproduced**. Test:
[snapshot-event-gap.patch](../repro/snapshot-event-gap.patch), see the
[list](../repro/README.md).

**Want.** Snapshot and events join without a gap.

**Done when.** The linked test passes.

## 2. One failed reload after a reset leaves old content for good

**Now.** After `reset` the app reads the snapshot once. If that fails it never tries
again; the socket shows as connected and nothing is said. At the end of a run there are
two reads, so only a double failure sticks.

**Evidence.** **reported, reproduced twice**.

**Want.** The read is repeated with back-off while the page is open, and the page says
it is not up to date.

**Done when.** A fake-clock test fails the first read and sees the second.

## 3. The model and thinking level shown are not the ones in use

**Now.** After a change in an open conversation the composer shows the old choice until
the next run. Changing the model again then resets the level just chosen. In New
conversation the thinking row is off while the default model is used, and a level chosen
first is kept for a model that does not have it. When a model change is refused the app
still changes the level.

**Evidence.** **reported, read only**.

**Want.** The display follows the accepted answer. The level is adjusted to the new
model, and the row works with the default model.

**Done when.** Widget tests for the five cases.

## 4. Rows disappear, double or change places

**Now.** Older messages already loaded can vanish after the next hint when the saved
page is slower than the Gateway. Two custom messages of the same millisecond are shown
as one, and their order differs after a reload. After one failed append the agent does
not open the record again until it restarts.

**Evidence.** **reported, read only**.

**Want.** A row's identity and order come from the record, not from its time. A failed
append is retried after opening the record again.

**Done when.** A test for each.

## 5. An old event position is accepted after a Gateway restart

**Now.** Before the Node has registered again, an old cursor is taken as continuous when
its number is not above the new stream's, and the events between are skipped.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The cursor names its stream; one from another stream gets `reset`.

**Done when.** A test restarts the Gateway and sees `reset`.

## 6. A conversation deleted elsewhere still looks usable

**Now.** The open page keeps renewing control every 10 s, and a saved copy is shown as
if it could be written to.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The page says the conversation was deleted, stops its requests and offers to
go back.

**Done when.** A widget test for the open page and one for the saved copy.

## 7. An oversized request leaves an unfinished reply behind

**Now.** When a request does not fit the context budget it is not sent, but a reply
without an end stays, and switching or editing a branch answers "busy" until the next
reply.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The failed request ends its reply with the reason.

**Done when.** A test sees the reason and can edit at once.

## Comments

1. A snapshot's watermark is now the Gateway position that matches the Node's own
   watermark, and a Node no longer sends part of a chunked answer ahead of events it
   queued before it. Test: `pirc-conformance` `snapshot_event_gap`.
2. A failed read of an open conversation is repeated with back-off, and the page says
   it is not up to date.
3. An accepted model or thinking change is read back; a refused model change leaves
   the level; the thinking row works with the default model; a level chosen first is
   fitted to the chosen model.
4. Older messages of a Chat conversation stay when the saved page is read late. Custom
   messages are identified by their record. A failed append opens the record again and
   is tried once more; a record another writer added to stays refused.
5. The Gateway moves every session's epoch on when it starts, so an earlier position
   is reset. No new cursor form.
6. A deleted conversation says so, stops its requests and offers to go back.
7. A request that does not fit ends its reply with the reason.

Owner check: delete an open conversation from a second device.
