# 27 A first run that sets things up

Status: ready-for-agent

Blocked by: 24, 25, 11, 07

Decision: P102 (replaces the limits of `plans/app-ui-f.md` §11.1).

## 1. Nothing is asked and nothing explained

**Now.** Welcome, pairing, then the start page.

**Want.** After pairing (on the Web after the first sign-in): name and picture;
notifications; quick reply window (Android); a model provider; the first pot; the first
Work. Each step has one main button, "Skip" and a progress mark. "Skip all" ends it. A
system question appears only after a tap on "Turn on". What is already set is shown as
done. It stops where it is and goes on there after a restart. The account remembers that
it was done; a second device shows only its own steps.

**Done when.** Widget tests for skipping each, a restart in the middle, a second device,
Web and macOS; goldens at four widths in both languages and themes.

## 2. Seeing it again

**Want.** Settings → About: "Show the introduction again" (重新看引導). Nothing already set
is changed.

**Done when.** A widget test.

## Out of scope

- The waiting time of updates (P28) stays a fixed rule and is explained in the update
  settings.
