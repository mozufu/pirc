# 38 Input methods work in every text field

Status: ready-for-agent

Blocked by: none

These come from the Flutter channel and engine sources. A real Chinese input method on
macOS and Android has not confirmed them, so the owner's check decides.

## 1. Leaving a field while composing overwrites text

**Now.** Work gives the old composing range to the new input connection, so the next
character replaces that part, or Enter does nothing.

**Evidence.** **reported, reproduced twice**.

**Want.** Losing focus ends the composition and keeps its text. Four existing tests
describe the present behaviour and change with it.

**Done when.** Tests on the text input channel for the model sheet, a click elsewhere
and leaving the window.

## 2. On macOS Enter is taken from the input method in the four composers

**Evidence.** **reported, reproduced twice**.

**Want.** While composing, the app's shortcuts leave Enter alone.

**Done when.** Widget tests with macOS as platform see the key as not handled.

## 3. Escape closes a page instead of the list of candidates

**Evidence.** **reported, reproduced**.

**Want.** As above, for the page, the large editor and the search.

**Done when.** Widget tests.

## 4. A sent text stays in the field

**Now.** When the composition ends while the send is under way, the text stays and a
second tap sends it again.

**Evidence.** mixed: **reported, reproduced twice**; **reported, read only**. The send
path changed since; confirm it.

**Want.** What was sent is removed; what was typed after it stays. In Safari an Enter
that confirms a candidate does not send.

**Done when.** Tests with both ends of a composition.

## 5. On Android the first Back after closing the keyboard does nothing

**Evidence.** **reported, read only**.

**Want.** Back goes back.

**Done when.** A widget test.

## Owner checks

- Type Chinese on a Mac and an Android phone in a direct chat, a group, Work and New
  conversation: Enter and Escape during the choice of characters, and leaving the field
  half way.
