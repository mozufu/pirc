# 03 The composer: size, Stop, Send and adding to a running reply

Status: ready-for-agent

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
