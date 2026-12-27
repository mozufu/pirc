# 13 Deleted things can be brought back for 30 days

Status: ready-for-agent

Blocked by: [m12 15](../../m12/issues/15-pot-lifecycle.md), 11

Decision: P86. One shared state on conversations, chats and pots: one additive schema
step on the Gateway.

## 1. Deleting is final

**Now.** Work and group messages are removed at once, pots after typing the name.

**Evidence.** **reported, read only**.

**Want.** Delete moves Work conversations, pots and groups to the trash. Everything in
them stops at once: runs, schedules, reminders, wakes. Settings → Data → Trash (垃圾桶)
lists them with the day they go, "Restore", "Delete now" and "Empty". After 30 days they
are removed for good, on hosts that are away when they return ("Waiting for the host").
The confirmation says what will stop.

**Done when.** Gateway tests: nothing runs in the trash; restoring brings back messages,
memory and settings; a fake clock passes 30 days; an absent host.

## 2. What comes back how

**Want.** A pot comes back paused. A handed-over work stays with its new owner. A name
in use gets a number. A group whose host is deleted needs a new host before. A
standalone Work asks whether its folder stays (default) or goes; it goes only at the
final deletion.

**Done when.** A test for each.

## 3. A record of deletions

**Want.** The log and Activity say who deleted, restored or finally removed what kind of
thing and when, by ID, without content. The app cannot remove these entries before their
retention ends.

**Done when.** Tests of the entries.
