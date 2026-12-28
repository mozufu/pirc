# 38 Input methods work in every text field

Status: resolved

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

## Comments

1. A field that loses focus now ends the composition and keeps its text. Kept
   drafts and the larger editor hold no composition. The tests that expected a
   composition to be resumed expect it to have ended.
2. and 3. One rule for every field (`composer/ime_keys.dart`): while a field
   composes, Enter and Escape reach no shortcut of the app and are reported to
   the platform as not handled.
3. Still present in Work (text typed after a send stayed together with the sent
   text); in pot and group chats the composition case no longer happened once
   drafts stopped counting a composition as an edit. What was sent is now removed
   and what was typed after it stays; a draft that was rewritten in between stays
   whole. In a browser, an Enter that follows the end of a composition at once is
   left alone (Safari).
4. Back now goes back once the keyboard is closed; it still closes an open
   keyboard first.

Not verified: a real input method on macOS and Android, and Safari.

Owner checks, in addition to the list above:

- Safari: confirm a candidate with Enter; nothing is sent and no line is added.
- Android: close the keyboard with Back, then press Back again; the page goes back.
