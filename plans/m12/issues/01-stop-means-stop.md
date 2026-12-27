# 01 Stop ends the work, and nothing starts again by itself

Status: resolved

Blocked by: none

Decision: P82. After Stop nothing starts by itself until the user sends a message or
resumes a goal. What finishes in the background meanwhile is kept and given to the model
with the next message.

## 1. A stop during a cold start lets the message run anyway

**Now.** When the agent process is still starting, Stop answers `202 accepted`, but the
message then goes to the model and its commands run. The composer keeps "Stopping" until
that same run ends (`composer_controller.dart`, `stopRequested`). With default settings
the window is a few to about 60 ms after sending; a slow host makes it seconds.

**Evidence.** **reported, reproduced twice**.

**Want.** A stop accepted before the run exists cancels that message. The message is
shown as stopped, not as sent and running.

**Done when.** A test holds the agent's start at a sync point, sends Stop, releases it,
and sees no model request and no command; the composer leaves "Stopping" and can stop
again.

## 2. A stop while a message waits for the agent ends in two different ways

**Now.** The final state of the run is written from two places, so the same stop ends as
`interrupted` or as `succeeded` depending on order.

**Evidence.** **reported, reproduced**. Stop handling changed since; confirm it still
happens before changing anything.

**Want.** One place writes the final state; a stopped run is `interrupted`.

**Done when.** A test runs both orders and gets `interrupted` in each.

## 3. Background work, a goal or a queued message starts a new run after Stop

**Now.** A background command or subagent that ends after Stop, a goal, or a second
message still queued on the Node starts a new run without the user.

**Evidence.** **reported, read only**.

**Want.** None of them starts a run after Stop. Their results wait for the next user
message; the queued message goes back to the user (ticket "Queued messages are never
lost").

**Done when.** One test for each of the three sources: after Stop no run starts within
the test's fake minute, and the next user message carries the waiting result.

## 4. A goal continues when Stop falls between two of its rounds

**Now.** Stop while the next round is starting, or after a round ended and repository
memory is still finishing, does not pause the goal; the next round starts.

**Evidence.** **reported, reproduced**.

**Want.** Stop at any moment of an active goal pauses it. `/goal resume` continues it.

**Done when.** Tests stop in both windows and see the goal paused.

## 5. Reports of background subagents are withheld after `/goal resume`

**Now.** After Stop and `/goal resume` the reports of background subagents stay
withheld; the goal goes round after round without them.

**Evidence.** **reported, read only**.

**Want.** Resuming a goal delivers everything that was waiting.

**Done when.** A test resumes a goal with a waiting report and finds it in the next
request.

## 6. A report is lost when Stop falls while the run it woke is starting

**Now.** A subagent's report or the end of a background command wakes an idle agent. If
Stop comes while that run starts, the notice is lost and never mentioned again.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** A notice is marked as delivered only once it is in the conversation. Otherwise
it waits.

**Done when.** Tests for both kinds: stop in the start window, then the next message
carries the notice.

## 7. The todo list is no longer sent after a stop during the first run after a restart

**Now.** After a restart or a compaction, a first run stopped while starting leaves the
model without the todo list until the list changes.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The list is sent with the next run that reaches the model.

**Done when.** A test stops the first run and finds the list in the next request.

## 8. The model does not know about the partial answer the user still sees

**Now.** After Stop the screen keeps the partial answer (`stopReason aborted`), but on
the Pi protocols the next request holds neither the text nor a note. The native
`openai-chat` and `anthropic` routes do send it.

**Evidence.** **reported, reproduced twice**.

**Want.** Every route sends the partial text, marked as stopped by the user part way
(P82).

**Done when.** Route tests (completions, responses, Anthropic messages, Codex responses)
find the text and the mark in the next request.

## Out of scope

- Pots stop through their own route: see "Messages to a pot are delivered once and never
  dropped".

## Comments

1. A message still on its way when Stop arrives is refused ("Stopped before the
   message was sent"): it stays in the composer, the run it opened ends as
   `interrupted`, and the model is not asked. This also replaces the "admission could
   not be confirmed" answer for a stop before anything was written.
2. Confirmed for one order: an agent that settled before it answered `clear_queue`
   left the run `succeeded`. The run is now marked stopped before the agent hears of
   it.
3. After a stop the agent holds: a finished background command is recorded in the
   conversation without a run, subagent reports stay deferred as before, and on the
   Node a message still waiting for its turn is not sent. Clearing the queue keeps
   background results.
4. A stop between two rounds pauses the goal as well.
5. `/goal resume`, `/goal set` and `/goal edit` of an active goal lift the hold.
6. A notice whose run was stopped while starting is written to the conversation.
7. Done with 6: hidden messages due at that start are written too.
8. The request sends the stopped text as a reply of its own, followed by a note.
   Reasoning and tool calls of that reply are left out, as before.

Not covered: a scheduled run or other message the Gateway delivers after a stop still
starts a run (an owner question). An update's stop at a tool boundary is not the user's
Stop and behaves as before.

Recorded traces that change (accept from Linux CI only): `agent_queues` (agent_core)
and `agent_goal_interrupted` (agent_goal).
