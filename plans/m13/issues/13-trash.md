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

## Comments

- What the Gateway runs of something ends in the transaction that deletes it. Its host is
  asked to stop the rest twice at once and again whenever it connects; an older host gets
  the stop it knows and keeps the folder of a standalone Work.
- The memories of a conversation in the trash are hidden and come back with it.
- A pot that is removed for good takes its direct conversation with it. Its messages in
  groups keep its name and look until the retention.
- Work whose project was removed meanwhile can be restored after the project is added
  again.
- A host that could not delete a folder is named, and the user can keep the folder
  instead. A host that is no longer configured is not waited for.
- Entries of deletions stay at least 90 days, also with a shorter retention, and hold no
  name once the thing is gone.
- With an older Gateway the app says, as before, that deleting is final.
