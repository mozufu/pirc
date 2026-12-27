# 12 A pot's question reaches the user and always ends

Status: resolved

Blocked by: 11

Decision: P85. A pot's question is a card in the chat it belongs to and counts in "Needs
you". After 24 hours without an answer it expires: the pot is told that nobody answered,
goes on with what it can, and never takes silence as consent. Work questions keep their
own lifetime and expire in the same way.

## 1. A pot's question is shown nowhere

**Now.** `ask_user_question` is in a pot's tool list, but the question exists only in
the pot's own hidden session. The chat stays at "thinking" and later messages wait.

**Evidence.** **reproduced**. Test:
[pot-question-visible.patch](../repro/pot-question-visible.patch), see the
[list](../repro/README.md).

**Want.** The question is a card in the thread, answered there, from the notification,
or on another device.

**Done when.** The linked test passes. Goldens of the card for one choice, several
choices and free text.

## 2. A run waits for good for a question nobody can answer any more

**Now.** After its lifetime of an hour the question can no longer be answered, but the
run stays at "Waiting for you". Ten minutes later the card is gone and only Stop is
left.

**Evidence.** **reproduced**. Test:
[question-expiry.patch](../repro/question-expiry.patch), see the
[list](../repro/README.md).

**Want.** At expiry the Node records `expired`, sends an event and answers the agent
"nobody answered"; the run goes on.

**Done when.** The linked tests pass. An expired approval is a refusal, never an
approval.

## 3. After the answer, schedules and pots still count as waiting

**Now.** The run succeeded, but its scheduled run stays at waiting: it cannot be run
again, the project cannot be removed, and the pot that ordered the work is not told that
it ended.

**Evidence.** **reproduced**. Test:
[answer-ends-the-wait.patch](../repro/answer-ends-the-wait.patch), see the
[list](../repro/README.md).

**Want.** Answering, stopping or expiring ends the waiting state everywhere.

**Done when.** The linked tests pass.

## 4. The same question wakes observers again after every reconnect

**Now.** Each Node reconnect or Gateway restart reports an open question as a new event:
the observing pot is woken again and the user can be notified again.

**Evidence.** **reported, read only**.

**Want.** The interaction's ID is the event's identity.

**Done when.** A test reconnects three times and counts one wake and one notification.

## 5. A proposed calendar or schedule change is not counted in "Needs you"

**Now.** The Work list, the tab's badge and the row show nothing while the card waits;
only one notification tells it, and the proposal expires after an hour.

**Evidence.** **reported, read only**.

**Want.** It counts like a question.

**Done when.** A Gateway test for the count and a widget test for the row.

## 6. An approval on a handed-over work is accepted without effect

**Now.** When a work changes hands while a card is open, the answer is taken but the
call asks again.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The old card is closed with the reason and the new owner asks (P86).

**Done when.** A test for the handover with an open card.

## 7. A device with a fast clock shows a valid question as expired

**Evidence.** **reported, read only**.

**Want.** The app counts from the remaining time the Gateway sends, not from its own
clock.

**Done when.** A test with a clock one hour ahead can answer.

## Comments

1. A pot's question is a card in its chat (thread card kind `question`), answered
   there with the Work question card; a notification of it opens the chat. The pot
   counts in "Needs you".
2. The Node records `expired`, tells the app and tells the agent that nobody
   answered and that this is not consent. An expired approval is a refusal. A pot's
   question waits a day; `PIRC_INTERACTION_TTL_MS`, when set, is used for both.
3. Only a pending question counts as waiting.
4. A wake of an observer is keyed by the question's ID.
5. A proposed schedule or calendar change counts in "Needs you" (row and badge).
   The Gateway count was already covered by
   `closed_proposals_leave_the_list_and_every_change_is_hinted`.
6. Not done. An approval on handed-over work is bound to the gate's card of the old
   owner; closing it and asking again is a change of the gate, left for its own
   ticket.
7. The Gateway sends `expiresInMs`, and the app counts from it.

Owner checks: answering a pot's question from a notification on a real phone and
on macOS. The Android quick reply opens the chat for a pot's question with more
choices than it shows; it does not preselect a choice there.
