# 05 Gestures, tabs and the month view

Status: resolved

Blocked by: none

Decision: P101 (changes `plans/app-ui-f.md` §8, `plans/app-ui-consistency.md` P1-1c and
`plans/roadmap.md` M6, horizontal month swipe). Settings → General has two switches,
both on by default: "Swipe between tabs" (左右滑動切換分頁) and "Swipe to reply" (滑動回覆).

## 1. The app's own edge gesture collides with Android's

**Want.** On Android the app no longer has its own drag from the left edge; the system's
Back works everywhere, with its preview where Android offers it. Drags that close a side
panel or the drawer stay.

**Done when.** Widget tests; the existing back tests pass.

**Owner checks.** Back with gesture navigation on the phone in every kind of page.

## 2. Swiping between Chat, Work, Activity and Calendar

**Want.** On phones, only on the root page of the four tabs. The page follows the
finger. Horizontal strips (chips), and the drawer's edge at the first tab, keep their
own drags. In a conversation a horizontal swipe is only for replying.

**Done when.** Widget tests for each neighbour, a cancelled drag, chips and the switch.

## 3. The month view changes by weeks

**Now.** A horizontal swipe changes the month; a vertical one scrolls the page.

**Want.** Dragging up or down on the grid moves it by weeks, without end, and the title
follows the month most days belong to. The list below keeps its own scrolling. The
arrows and "Today" stay. The horizontal swipe belongs to the tabs.

**Done when.** Widget tests over a year's end and in both week starts, and a drag on the
list below.

## 4. A tap on a tab returns to the last page

**Want.** As today by default. Settings → General, under the start page: "Keep each tab
where I left it" (保留各分頁的位置), on. When off, a tap on phones opens the tab's root; drafts
stay. Wide layouts do not change.

**Done when.** Widget tests for both.

## Comments

- 2027-01-02: done. Android's edges belong to the system in lists, conversations and
  projects alike, and the manifest asks for its preview of Back. The app's own edge
  drag stays for browsers on other systems.
- A tab that was never opened shows its page while the finger brings it in and is built
  for good with the first visit, so that starting the app does no more than before.
- On the first tab a swipe to the right opens the drawer from anywhere on the page.
- The month grid moves by weeks where the page keeps room to be dragged beside it. In a
  low window, such as a phone on its side, a drag scrolls the page as before.
- No setting for the first day of the week exists; weeks start on Sunday. The weeks and
  the title's month are tested for a start on Monday too.
- "Swipe to reply" has nothing to swipe yet. Its switch comes with ticket 19.
- Left for the owner's check on a phone: Back with gesture navigation in every kind of
  page, with the preview.
