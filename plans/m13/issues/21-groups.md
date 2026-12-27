# 21 Everyone reads by default, or only when mentioned

Status: ready-for-agent

Blocked by: 20, [m12 14](../../m12/issues/14-loop-guard.md)

Decision: P94 (replaces "only the host" in `plans/pots.md` and its acceptance cases, and
P9 for members of a group in mention mode). One additive schema step for the mode.

## 1. A message without a mention reaches the host only

**Now.** `addressees()` (`pots/threads.rs`). The others never see it. A host that wants
to hand on gets neither the thread's ID nor the members' names.

**Want.** Mode "Everyone reads" (default up to 5 pots): each message of the user wakes
all members, who may stay silent; nothing is shown for a silent one. What pots say wakes
nobody except the mentioned; the others read it at their next wake. No host is needed.

**Done when.** Gateway tests: five members, two answer; an answer wakes nobody; a
mention wakes one; what was missed is in the next wake.

## 2. "Only when mentioned"

**Want.** Default from 6 pots. A message without a mention goes to the host, who must be
chosen. The host may mention any member. A mentioned pot gets the messages it missed,
bounded in number and size. Changing a large group to "Everyone reads" says that each
message then costs up to N answers.

**Done when.** Tests for host, mention by the host, missed messages and the warning.

## 3. Pots know the group they are in

**Want.** Each wake holds the group's name, its members with names and work, the mode
and the host.

**Done when.** A prompt test; text of other pots stays marked as not from the user.
