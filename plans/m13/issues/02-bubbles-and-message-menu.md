# 02 Message bubbles, menu and copying

Status: resolved

Blocked by: 01

Decision: P101.

## 1. Corners of the bubbles (done)

**Now.** Every bubble has one 6 px corner on its sender's side.

**Want.** A single message has 18 px corners all round. When the same sender writes
twice in a row, the touching corners on that sender's side are 6 px: the lower one of
the first, the upper one of the next. A day line, a notice, a card or another sender
ends the row. Messages of a row are 3 px apart, and in groups the avatar and the name
appear once. The bubble with the three dots follows.

**Added by the owner on 2027-01-02.** The avatar is beside the last message of a row only, in
every chat. A pause of five minutes ends a row, and so does anything said under a message, such as
a handoff label. The three dots are a bubble on their own.

**Done when.** Widget tests for one, two and three in a row and for each thing that ends
it; goldens.

## 2. One's own messages have no menu (done)

**Now.** `Bubble.build` returns before `PircMessageActions` when `mine`. In Work the
menu works on the text but not on its margin or on pictures.

**Want.** Long press, right click and the keyboard open the same menu on every message.

**Done when.** Widget tests on phone and desktop.

## 3. Closing the menu opens the keyboard (done)

**Now.** `_openMenu` gives the focus back to the composer.

**Want.** On touch the keyboard is as it was before the menu. With a hardware keyboard
the focus returns.

**Done when.** Widget tests for both.

## 4. Copying is confirmed in some places only (done)

**Now.** Seven places say nothing, for example the address in Devices, commands of
Claude Code and Antigravity, and Copy of a selected part.

**Want.** Every successful copy shows "Copied" (已複製) once, through one helper; a failed
one says so.

**Done when.** A test finds no direct `Clipboard.setData` outside the helper.

## 5. The selection menu shows every app on the phone (done)

**Now.** Android adds each app that handles text, and all are drawn.

**Want.** Copy, Select all, Quote and Share are shown; the others are under "More" (更多).
Text fields keep Cut and Paste. Plain `SelectableText` uses get the same menu.

**Done when.** A widget test with ten foreign entries; goldens closed and open.

## 6. No way back to the newest message (done)

**Now.** The button appears only when something new arrived.

**Want.** Scrolling up by more than one screen shows a round button with a downward
arrow, with the number of new messages when there are any. The same in Work.

**Done when.** Widget tests for both, and that it hides at the end.

## Comments

- 2027-01-02: all six problems corrected, one commit each.
- Platforms do not say whether a real keyboard is there. A character typed while no keyboard
  is on the screen is taken as one, until the keyboard of the screen shows again.
- "Copy whole message" in the menu of selected text is under "More"; the menu of the message
  itself has it in sight. "Quote" comes with [19](19-quote-reply.md).
- A question that waits in Work keeps its words on the button.
