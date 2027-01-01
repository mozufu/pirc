# 19 Replying to a message

Status: ready-for-agent

Blocked by: 18, 05

Decision: P96. One additive schema step on messages and an additive API field with a
capability.

## 1. Messages cannot be quoted

**Now.** `messages` has no such column, and `plans/app-ui-f.md` §8 left it for later.

**Want.** Swipe right on another's message, left on one's own, or "Reply" in the menu
(right click on a computer). The composer shows the quoted text with a cross. The sent
message shows it above; a tap jumps to the original and marks it for a moment. A deleted
original says "This message was deleted". Pots can quote too. The same in Work, where
the agent gets the quoted text and its place.

Settings → General, group Tabs, gets the switch "Swipe to reply" (滑動回覆), on (P101).
A conversation takes no swipe between tabs, so the two never meet.

**Done when.** Widget tests for swipe, menu, cancel, jump into an older page and deleted
originals; goldens.

## 2. Whom a reply wakes

**Want.** A reply without a mention wakes the quoted pot, which may stay silent. With a
mention only the mentioned pots are woken. Each woken pot gets the quoted text, its
author, its place in the conversation and the way to read around it.

**Done when.** Gateway tests for: reply to C; reply to C that mentions A; reply to one's
own message in a group of each kind; the text in the wake, with its origin and trust.
