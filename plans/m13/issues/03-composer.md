# 03 The composer: size, Stop, Send and adding to a running reply

Status: resolved

Blocked by: 02

Decisions: P82, P101. This changes `plans/app-ui-f.md` §6.2 step 1.

## 1. An empty composer stays large

**Now.** It follows the focus. Hiding Android's keyboard keeps the focus.

**Want.** When the keyboard closes or the pointer clicks elsewhere and the text is empty
(spaces count as empty), it returns to one row.

**Done when.** Widget tests for keyboard, click and a text of spaces.

## 2. In a direct chat Stop replaces Send even with text typed

**Want.** With text the button is Send, without text it is Stop while a reply is under
way. Enter follows the button.

**Done when.** Widget tests for each state.

## 3. A message during a reply waits for its end

**Now.** A pot runs one wake at a time and the rest queue (`pots/runtime.rs`).

**Want.** In the same direct chat the message goes into the running reply at its next
step, as in Work, and shows "Added to the running reply". While the pot works on another
chat or schedule, the message waits and says so. In groups it waits.

**Done when.** Gateway and Node tests: during a tool call, during the text, at the very
end (then a new round), and while busy elsewhere. Each message is answered once.

## Out of scope

- Claude Code cannot be steered; its conversations queue as today.

## Comments

- 2026-12-30: problem 2 is done ahead of this ticket, together with the owner's other
  decisions on the message box: Send and Stop are one button in every composer, holding
  Send chooses between Steer and Queue, and a device setting says what a tap does. 1 and
  3 are open.
- 2027-01-02: problem 1 is done in the field that every composer shares, so Chat and Work
  behave alike.
- 2027-01-02: problem 3 is done without a change of the database schema or of a protocol
  version. The Gateway sends the message into the session with `joins` in its details, and
  the agent takes it at its next step instead of after its run. Its wake stays in the
  queue, marked, until the session's transcript shows it. Then the round before it ends:
  with its own answer if it had given one, otherwise without one, as the next answer is
  for both. One message joins at a time. A message that the run never took is sent again
  as a round of its own; the agent drops it at the end of a run that failed or was
  stopped, so it cannot run twice. A stop of the running reply therefore lets a message
  that had not been taken run afterwards, as a queued message did before
  ([ticket 36](36-stop-in-chat.md) changes that). An older node
  takes the message at the end of its run, with the same result. New fields of a reply:
  `joined` and `busyElsewhere`.
