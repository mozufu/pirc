# 04 The pot's state is visible from the first moment

Status: resolved

Blocked by: 03

Decision: P101 (changes P76 and `plans/app-ui-f.md` §5).

## 1. The three dots come only with the first word

**Now.** The dots need the phase `replying`; `received` and `thinking` show nothing in
the chat.

**Want.** The dots show from the moment the pot has the message until its answer is
there, tool work included. While it waits for the user, its card is shown instead.
Paused, over budget or host away show their text, not dots.

**Done when.** Widget tests for each phase, for a restart of the Gateway in the middle,
and for the expiry.

## 2. A still badge with three dots means "working somewhere"

**Now.** `PotBadge.working` looks like typing and does not move. It is set for any run,
also in other chats, reviews and schedules.

**Want.** Its own sign: a small gear without dots, "Working". Only replies use dots. It
ends when the last run ends, also after a lost end.

**Done when.** Goldens in both themes; a Gateway test for the lost end.

## Out of scope

- Status texts written by the pot: 0.11.1.

## Comments

- 2027-01-02: problem 1 is done. A reply has the new field `asking`, true while the
  pot's session has an open question of its own; then the card is all that shows. A
  message that the round sent on the way does not end the dots. A message that waits
  behind the pot's present reply adds none of its own.
- 2027-01-02: problem 2 is done. The badge was read from the session's run, but the app
  was not told when that run ended with nothing else changing, so the sign could stay.
  The Gateway now tells it at each change of a pot session's run, at the node's next
  report and at the loss of the node. Work that the pot has given to a work session is
  not its own run and has no badge, as before.
