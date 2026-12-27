# 11 Messages to a pot are delivered once and never dropped

Status: resolved

Blocked by: none

Decision: P85. A message the user sends to a pot waits while the pot is paused, over its
budget or its host is away. The user can take it back while it waits. Reminders that are
more than 24 hours late are recorded as missed instead.

## 1. A pot never answers again after the Gateway stopped at the wrong moment

**Now.** When the Gateway ends unexpectedly while a wake is `delivering`, and the user
then presses Stop on that reply, the wake stays `delivering` and `stopping` for good.
Nothing later is delivered; restarts, more stops, pause and resume do not help. The same
follows, without a stop, when the pot's first session was being made, and when the
message was lost on the link while no agent runs.

**Evidence.** mixed: **read**; **reported, reproduced**.

**Want.** On start and on reconnect the Gateway asks the Node about each unsettled wake
and settles it. A stop of a wake the Node never got ends it at once. Making a session
can be repeated without making two.

**Done when.** Conformance tests kill the Gateway in the three windows, press Stop in
two of them, restart, and get an answer to the next message.

## 2. A short absence of the chat node drops messages silently

**Now.** Each look at a waiting wake while the node is offline counts as an attempt;
after three the wake is `failed` ("Node is offline"). That is 30 to 60 s after writing,
or at once for the oldest of three quick messages. Nothing sends it later and the app
shows nothing. A pot's own reminders are lost the same way.

**Evidence.** **read**.

**Want.** Being offline is not an attempt. The wake waits, the message shows "Waiting
for the chat host" with "Take back", and it is delivered after the reconnect, in order.

**Done when.** A test keeps the node away for ten fake minutes with three messages and a
reminder; all four arrive. Taking one back removes it.

## 3. A replaced chat node makes every pot deaf

**Now.** After the chat node lost its data or was replaced, each pot that ever spoke
gets its messages tried three times and dropped. One that was answering is stuck for
good.

**Evidence.** **reported, seen once**.

**Want.** When the node does not know a pot's session, the Gateway opens a new one, says
in the chat that the earlier session is gone, and delivers.

**Done when.** A conformance test wipes the node's state and gets an answer from an old
pot.

## 4. A crash between two writes loses an answer or an event

**Now.** If the Gateway ends between marking a wake done and storing the message, the
reply is done but absent. An observed event can be recorded without any pot being told.

**Evidence.** **reported, read only**.

**Want.** The related rows are written in one transaction, or finished on start.

**Done when.** Tests stop the process (or fail the second write) at each point and find
the message after a restart.

## 5. A stopped half answer is posted as a complete one

**Now.** If the Node stopped but its answer to the stop is lost, the partial text is
posted as the whole reply, without a stop note.

**Evidence.** **reported, reproduced**.

**Want.** A stop the user asked for is recorded before it is sent. The reply then ends
as stopped and posts no partial text (P76).

**Done when.** A test cuts the link after the stop and compares the reply.

## 6. Deleting the host pot leaves other members' queued messages stuck

**Now.** After a message to all in a group, a busy member's wake is queued under the
host's causal root. Deleting the host removes that root and the wake stays `queued` for
good. The deletion preview counts 0 dropped messages.

**Evidence.** **reported, reproduced twice**.

**Want.** A queued wake does not depend on the pot whose root it shares. The others
still get the message.

**Done when.** A test deletes the host while a member is busy and sees the member
answer.

## 7. A message is sent again after a stop or after the pot was archived

**Now.** If the Node refuses a message late, one the user stopped is sent again, and one
to a pot archived meanwhile is not dropped with the rest and is sent after the restore.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** A stopped or withdrawn wake is never sent again.

**Done when.** A test for each.

## 8. Deleting a pot while its first session is made leaves an orphan

**Now.** The session is finished after the pot is gone, and both sides keep it.

**Evidence.** **reported, read only**.

**Want.** The Gateway removes a session whose pot no longer exists.

**Done when.** A test deletes in that window and finds nothing on either side.

## 9. A delivery with an unknown result shows only "thinking"

**Now.** For up to 10 minutes the app shows "thinking" or "received", although the
Gateway knows the result is unclear.

**Evidence.** **reported, read only**.

**Want.** The reply says the delivery is being checked, and the check runs as soon as
the node is back.

**Done when.** A widget test for the state, and the reconnect test above.

## Comments

All nine problems are fixed. Conformance: `crates/pirc-conformance/tests/pot_delivery.rs`
(a chat node behind a relay that loses or cuts one frame). Gateway tests:
`crates/pirc-gateway/src/pots/tests.rs`.

1. A wake in flight is checked with the Node (`GET
/api/sessions/{id}/deliveries/{wake}`, new Node route). The session is made under
   a key (`?key=` on the internal creation route), so asking again finds it.
2. An absent chat node is not an attempt. A queued reply carries `waiting`
   (`paused`, `host_away`) and the message can be taken back
   (`POST /api/threads/{id}/messages/{message}/take-back`, feature
   `messageTakeBack`). Reminders more than 24 hours late are recorded as missed. The
   test leaves the node out and ages the wakes by ten minutes.
3. A session the Node does not know is replaced, and the pot's chat says so.
4. The message with its wakes, a fact with its wakes, and a round's end with its
   message are each one transaction.
5. A stop is recorded before it is sent; a run that ends cancelled after it posts no
   partial text.
6. A root started by a deleted pot passes to a pot that still waits under it.
7. Covered by the handling of a refused delivery, with a test for each case.
8. The session made for a deleted pot is deleted.
9. An unconfirmed delivery carries `checking`; the conversation says so.

Not checked on a device: the look of the waiting and checking lines under a message.
The pot guide (`docs/guides/pots.md`) is still a stub and was not extended.
