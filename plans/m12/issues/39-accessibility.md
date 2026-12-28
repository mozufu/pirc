# 39 Everything can be used with a screen reader and large text

Status: resolved

Blocked by: none

## 1. Buttons that are read but do nothing

**Now.** "Do not send to ..." in a group; Restore for an archived pot; the work models
of a pot and their direct/ask choice.

**Evidence.** **reported, reproduced**.

**Want.** They work and tell their state.

**Done when.** Semantics tests perform the actions.

## 2. Choices without a state

**Now.** The chosen answer of a question, and in the calendar the chosen day and the
days with events.

**Evidence.** mixed: **reported, reproduced**; **reported, seen once**.

**Want.** Both are read out.

**Done when.** Semantics tests.

## 3. Text at double size

**Now.** On a small phone the coordination bar fills the conversation and hides the
question. The second line of list rows and headers is cut. Days 10 to 31 lose a digit
from about 1.8.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The bar folds to one line, rows grow, days fit.

**Done when.** Widget tests at 2.0 on 360 by 640.

## 4. Small targets

**Now.** Filter chips, calendar view switch and group recipients are 30 to 36 high.

**Evidence.** **reported, reproduced**.

**Want.** 44 or more to touch; the look may stay.

**Done when.** A test measures them.

## Comments

1. A recipient, Restore and the work models of a pot answer a screen reader and tell
   their state.
2. The chosen answer is read as checked. A day of the month is read with its date and
   the number of its events, and the chosen day as selected.
3. The coordination bar folds to one line from 1.5. A top bar with a second line
   grows with the text, a profile chip grows with its label, and the month grid fits
   both digits and the weekday names. List rows already grew; their one-line previews
   still end in an ellipsis.
4. Filter chips are touched over a strip 44 high and the view switch also beside its
   track; both look and sit as before. A group recipient looks as before, but its
   row is now 44 high: the composer is 7 higher while recipients show, 14 on a short
   window.

Not done, not named by the ticket: the labels of the buttons on a pot's profile
("Message", "Pause") end in an ellipsis at double size, and a long month heading in
the calendar wraps inside the word.

Owner checks: a real screen reader (TalkBack, VoiceOver) on the items of 1 and 2,
and double size on a small phone.
