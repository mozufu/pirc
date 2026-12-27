# 22 Pots open their own Work

Status: ready-for-agent

Blocked by: 11, 20

Decision: P98. One additive schema step for the permission.

## 1. A pot needs a project to work in

**Now.** `work_open` requires a `workspaceId` from the pot's locations.

**Want.** A permission "Open standalone Work" (開獨立 Work): Off, Ask (default), Allow. The
work gets its own folder like the user's. The Work list says which pot opened it, and it
can be filtered. Its cost counts for the pot. Opening Work inside a project stays its
own permission.

**Done when.** Gateway tests for the three values, the limit on open works and the cost;
a card shows folder, host and model.

## 2. New permissions have three values

**Want.** Every permission added in 0.11.0 uses Off, Ask, Allow and the same control, so
that the full table of 0.11.1 can take it over. "Allow" never removes the approvals of
P40 and P41.

**Done when.** One shared control, used here.
