# 05 Gestures, tabs and the month view

Status: ready-for-agent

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
