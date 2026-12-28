# 24 Terminal and browser panels say when they are cut off, and return

Status: resolved

Blocked by: none

Decision: P101. Scrolling, tabs and reconnecting are added; the browser activity log is
taken out of the guide.

## 1. A cut terminal or browser view looks connected

**Now.** After a Node reconnect or a Gateway restart the picture stays, nothing is said,
input is lost and nothing reconnects.

**Evidence.** mixed: **reproduced**; **reported, seen once**. Test:
[terminal-cut.patch](../repro/terminal-cut.patch), see the [list](../repro/README.md).

**Want.** The panel says "Disconnected", stops taking input, and attaches again by
itself; what was typed meanwhile is not sent.

**Done when.** The linked test passes, and the same for the browser view.

## 2. A new terminal stays at 80x24

**Evidence.** **reported, seen once**.

**Want.** The panel's size is sent on opening.

**Done when.** A widget test compares the first size.

## 3. A lost request to open a terminal blocks the panel

**Now.** The panel asks for the state for good and no new terminal can be opened.

**Evidence.** **reported, seen once**.

**Want.** "Unknown to the host" ends the wait and offers to open again.

**Done when.** A test loses the request.

## 4. The browser refuses everything after a change of its login setting or of the pot

**Now.** After the owner changes "Keep browser logins" or the work goes to another pot,
each browser call answers 409, closing too, until the Node restarts.

**Evidence.** **reported, seen once**.

**Want.** The old browser is closed and the next call opens one with the new setting.

**Done when.** A test for both changes.

## 5. An idle-closed browser blocks the conversation after a crash of the Node

**Now.** Neither a new browser nor deleting works.

**Evidence.** **reported, seen once**.

**Want.** A browser recorded as closed needs no further proof.

**Done when.** A conformance test.

## 6. The browser panel cannot scroll, has no tabs and always presses Enter

**Now.** The guide promises scrolling and tabs. An address being typed is erased by each
page update.

**Evidence.** **reported, seen once**.

**Want.** Scrolling by touch and wheel, a tab list, a separate Enter, and an address
field that keeps the user's text.

**Done when.** Widget tests and a golden at phone and wide size.

## 7. Taking over does not take effect at once, or never ends

**Now.** The agent's slow typing goes on into the field the user chose. If the user
stops the run while the agent waits for them, the browser stays in "user control" and
never closes when idle.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Taking over stops the agent's input at once. Stop ends the user's control.

**Done when.** A test for each.

## 8. Recordings

**Now.** A recording ended by the 30-minute limit is saved but not listed. When ffmpeg
dies the panel still says recording. A failed start leaves an empty file.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** The list shows it; the panel says recording ended and until when; no empty
file stays.

**Done when.** A test for each with a fake ffmpeg.

## Comments

1. A cut terminal or browser view says it is disconnected, takes no input and
   attaches again; one attempt at a time.
2. A new terminal is told the size of the panel.
3. A request to open a terminal that the host never received ends.
4. The browser is opened anew after a change of pot or login setting.
5. An idle-closed browser is recorded as closed.
6. The panel scrolls, has tabs, and presses Enter only on request. The guide is
   updated.
7. A takeover stops slow typing between two keys and nothing is submitted; a fill
   is instant and cannot be interrupted. Stop ends control the agent had asked
   the user for. Control the user took on their own stays.
8. A recording that ends by itself is listed, the panel says when it ended, and no
   empty file is left.

Not covered: a browser start that fails leaves its record marked active, as an
idle-closed one did before item 5.

Owner checks: on a phone, cut the network with a terminal and the browser open; take
over while the agent types into a form; record past a Node restart.
