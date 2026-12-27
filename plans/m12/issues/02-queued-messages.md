# 02 Queued messages are never lost

Status: resolved

Blocked by: 01

Decision: P82. When a stop or a restart meets a queued message, the message is not run
by itself and does not disappear: it returns to the user as "Not sent" and can be put
back into the composer.

Storing accepted queued messages needs one additive schema step on the Node. The plan
approves that step; anything beyond it goes to the owner.

## 1. Queued messages disappear when the Node restarts

**Now.** A steer or follow-up accepted during a run (`202`, listed in the snapshot's
`queue`) is held in memory only. After the Node stops or crashes it is in neither the
history nor the queue; the receipt still says `accepted`, and the app says only that
some output was lost.

**Evidence.** **reported, reproduced twice**.

**Want.** The Node stores an accepted queued message until it is in the conversation.
After a restart it is reported as not sent, with its text and attachments.

**Done when.** A conformance test queues both kinds, restarts the Node with SIGTERM and
with SIGKILL, and reads both back as not sent; neither ran.

## 2. A queued message is lost when Stop falls between taking it out and writing it down

**Now.** When a run ended with a provider error or an abort, the queue's message is
taken to open a new run (`agent.rs`, settle, then `start_features`). A stop in that
window loses it: not in the conversation, not in the queue, and `cleared` is empty. With
a `beforePrompt` hook the window is as long as the hook.

**Evidence.** **reported, reproduced twice**.

**Want.** The message is in the conversation, in the queue or in the stop's `cleared`
list at every moment.

**Done when.** A test holds a `beforePrompt` hook, stops, and finds the text in
`cleared`.

## 3. Stop puts the wrong text back into the draft

**Now.** The app restores the queue it last saw, not what the agent actually cleared.
With slow events a message disappears, or one that already ran comes back.

**Evidence.** **reported, seen once**.

**Want.** The app restores exactly the `cleared` list of the stop's result.

**Done when.** A widget test delays the queue events and compares the draft with
`cleared`.

## 4. A later message overtakes earlier queued ones after a failed run

**Now.** When a run ends with an error and messages are queued, a new message runs
before the older ones.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** Messages run in the order the user sent them.

**Done when.** A test queues two messages, fails the run, sends a third and sees the
order 1, 2, 3.

## 5. "Clear queue" and "Send now" are missing

**Now.** The guides describe clearing the queue and sending a queued message at once;
the Flutter app has neither.

**Evidence.** **reported, read only**.

**Want.** Each queued message has "Send now" and "Remove", and the queue has "Clear".
Removed text is offered back to the composer. Editing a message that was already sent is
planned for 0.11.1.

**Done when.** Widget tests for the three actions on phone and wide layouts, a golden of
the queue in both languages, and the guides describe the buttons that exist.

## Comments

1. The Node stores a steer or follow-up before the agent hears of it (Node schema
   2105, table `queued_messages`) and removes the row when the message is in the
   conversation, cleared or refused. The snapshot lists what a gone runner still
   held as `notSent`, and the event `not_sent_update` follows it. A new command,
   `remove_queued`, takes one message back; `queueActions` in
   `GET /api/capabilities` announces it. `API_VERSION` and
   `NODE_PROTOCOL_VERSION` are unchanged. The conformance test `queued_messages`
   covers SIGTERM and SIGKILL.
2. The change for 01 already kept a message in the stop's `cleared` list while it
   is admitted; a test with a held `beforePrompt` hook now covers it.
3. The app puts back the `cleared` list of the stop's result. After a repeated or
   unconfirmed Stop it puts back nothing.
4. A message sent while nothing runs now follows the ones still queued. After a
   Stop they keep waiting.
5. Send now, Remove and Clear queue are in the dock above the composer, with the
   list of messages that were not sent. Claude Code and Antigravity have no Send
   now. The guides describe the buttons.

The Node matches its rows to the agent's messages by their text, oldest first,
because the agent has no id for a queued message.

For the owner to check on a device: the icon buttons of the queue on a phone, and
taking back a message that had an image after a Node restart.
