# 14 The loop guard stops loops, not the user's own requests

Status: ready-for-agent

Blocked by: 13

Decision: P84, which changes acceptance case POT.h16.02 in `plans/pots.md`. Messages the
user sends, a message to all included, and reports that a piece of work ended do not
count as wakes without progress.

## 1. A message to all in a group of 12 or more is suspended at once

**Now.** The guard counts 12 wakes without progress and suspends the chain. No member
answers until the user presses Resume on the card; the send reported all as woken.

**Evidence.** **reported, reproduced twice**.

**Want.** The user's own fan-out is not counted.

**Done when.** A test with 16 members gets 16 answers and no card. A test with two pots
that hand the same work back and forth is still stopped.

## 2. Reports of handed-out work stop the whole chain

**Now.** A pot that gives work to three others (or four pieces to one) and is still
working when they report back has the chain suspended; the reports are never read.

**Evidence.** **reported, reproduced**.

**Want.** A report that work ended is progress.

**Done when.** A test with four reports ends normally.
