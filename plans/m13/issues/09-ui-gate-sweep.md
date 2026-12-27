# 09 The rest of the UI plan is checked and finished

Status: ready-for-agent

Blocked by: 06, 07, 08

What is left of the original M13 steps 3.1 to 3.3
([app-ui-consistency.md](../../app-ui-consistency.md),
[app-ui-f.md](../../app-ui-f.md)). P72: every surface matches pirc, opened menus and
pickers included.

## 1. Check boxes nobody ticked

**Now.** Most boxes in both plans are empty although their stages were accepted.

**Want.** Each box is compared with the program and ticked with its commit, or done
here, or moved to a new ticket. Where P100 to P102 decide otherwise, the text is
changed.

**Done when.** No empty box without a reason beside it.

## 2. Framework surfaces

**Now.** 13 direct uses of `showDialog` or `showModalBottomSheet` in `apps/app/lib` and
`packages`.

**Want.** Through the shared sheets and dialogs, or allowed by name in the gate's test.

**Done when.** The gate's test covers them.

## 3. Avatar illustration in the first run (stage 3b)

**Want.** As in `plans/app-ui-f.md` §11; it now belongs to the new first run (P102).

**Done when.** The owner looks at it on the phone together with "First run".

## Owner checks

- The owner's own trial of all changed screens, collapsed and open, on Android, Web and
  macOS.
