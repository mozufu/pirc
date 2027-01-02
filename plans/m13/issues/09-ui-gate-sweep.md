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

## Comments

- 2026-12-30: with text at double size and the keyboard open, a very low window (a phone on
  its side, 812 x 375) cuts up to 45 of the message box with attachments, less than before
  the tiles. The box, the top bar and one line of text do not fit together there: decide
  what gives way.

**1.** All 70 empty boxes were compared with the program. 69 are ticked, each with its
commits and with what P100 and P101 changed. Quoting a message stays open and points to
[ticket 19](19-quote-reply.md). One box was not built: the "?" and "!" of a pot were drawn
but never shown. They now play once, for 1.6 s, on the avatar at the top of a direct chat.
A failure shows only where the reply was seen going on.

**2.** The gate's test of [ticket 06](06-transitions.md) covers every direct use; this part
is finished when that ticket is merged.

**3.** The illustration is built (stage 3b) and moves to [ticket 27](27-first-run.md).

**Low window.** The top bar gives way: it is hidden in Work and in a new conversation while
the keyboard is open and the bar, the attachments, one line of text and the buttons do not
fit together. It comes back with the keyboard put away. Text up to 1.3 is not affected at
812 x 375.
