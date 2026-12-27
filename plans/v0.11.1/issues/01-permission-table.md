# 01 One table of permissions for each pot

Status: ready-for-agent

Blocked by: [m13 22](../../m13/issues/22-pot-standalone-work.md)

Decisions: P103; P10 asked for a finer model that fits its levels.

## 1. Permissions are spread and too coarse

**Now.** Reach levels, scopes, locations and switches are stored apart
(`pots/store.rs`), and calendar or schedule changes always ask.

**Want.** One table with Off, Ask, Allow for each action: read and change the calendar,
schedules, open standalone Work, Work in each project (read, write), create pots, create
groups, install skills, write to other pots, read files of the owner, read activity.
Reading logs is a permission, changing them is not one. Defaults are Ask, or Allow for
simple reading. While making a pot the table is folded: "Permissions: standard" (權限：預設).
The approvals of P40 and P41 stay above "Allow". Existing pots keep exactly what they
could do.

**Done when.** A migration test for every present combination; a test of each action in
each value; goldens folded and open.

## 2. A leading pot looks after the others' permissions

**Want.** A pot with the permission "Manage other pots" may lower another pot's values
at once. Raising one needs the user's approval, and never above what the leading pot has
itself. Each change is in Activity with its reason.

**Done when.** Tests for lowering, raising, exceeding, and a chain of two leading pots.
