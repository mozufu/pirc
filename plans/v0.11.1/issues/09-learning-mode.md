# 09 Learning mode

Status: ready-for-agent

Blocked by: 08

Decision: P103. Work only.

## 1. A conversation made for learning

**Want.** The conversation's menu turns "Learning mode" (學習模式) on, and an agent can also
set questions by itself. The mode brings its own built-in instructions, kept as a skill
in the repository: find out what the user knows, small steps, one question at a time,
hints before answers, repetition of what went wrong.

**Done when.** A trial with a real model on three subjects, written down in the
comments.

## 2. Questions with their own controls

**Want.** Own components, not the card for questions to the owner: one choice, several,
filling gaps, putting in order; pictures, formulas and charts inside. The answer is
judged at once in the app, with an explanation, "Try again" and a score for the set. It
does not count in "Needs you", sends no notification and does not stop the run.

**Done when.** Widget and semantics tests for each kind, goldens at four widths; answers
survive a reload and are the same on two devices.
