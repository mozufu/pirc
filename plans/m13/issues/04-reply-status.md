# 04 The pot's state is visible from the first moment

Status: ready-for-agent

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
