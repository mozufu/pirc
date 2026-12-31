# 32 A page opens while one of its frames still loads

Status: resolved

Blocked by: none

Decision: the owner, 2026-12-31: part of M13, and done first.

## 1. A frame without a document refuses its page

**Now.** Before the agent reads a page, the browser checks the address of every frame. A
frame that has been attached but has not loaded anything has no address (`""`, or `:` from
some builds of Chromium). The check takes that for a bad address, leaves the page and
answers `The browser may not open : not a valid URL`. So a page with a slow embedded frame,
an advertisement or a video for example, cannot be opened, and the message says nothing
useful.

When the frame's navigation was refused at a redirect and Chromium has not shown its error
page yet, the same message hides the address that was refused.

**Evidence.** **reproduced** on `e7a7d7546`: a page whose frame never answers is refused. In
CI on macOS, `names_a_refused_redirect_hop_as_ts` failed now and then with this message.

**Want.** A frame without an address is judged only by a redirect that was refused in it,
and that address is named. Otherwise the page opens. The frame is checked like any other
from the moment it has an address, each time the agent looks at the page. The check of each
request before it is sent does not change.

**Done when.** A test with a real Chromium opens a page whose frame does not answer, lets
the frame answer with a redirect to a blocked address, and sees the next look at the page
refused with that address; a unit test covers `""` and `:`, with and without a refused
redirect; `names_a_refused_redirect_hop_as_ts` passes 30 times in a row on a macOS runner.

## 2. Reading such a page would wait for the frame without end

**Now.** After the check, the browser looks for password fields in every frame, to mask
their values, and before a key press it looks whether one has the focus. A frame without a
document has nowhere to run that, and the wait has no limit. The refusal of problem 1 came
first, so this did not show.

**Evidence.** **reproduced** with problem 1 corrected: opening the page took until the
frame's server answered.

**Want.** A frame that still has no document after the page was read is left out: nothing
of it was read. A frame that got its document meanwhile is searched as before, so its
passwords are masked.

**Done when.** With a real Chromium, opening a page and pressing a key end while the frame's
server never answers, and the password in a frame that loads during the snapshot is masked.

## Comments

- 2026-12-31: both corrected in one commit, because problem 1 alone would have turned the
  refusal into a wait. All browser tests of `browser_netio`, the unstable one among them,
  passed 30 times in a row on a macOS runner.
- Not changed: a snapshot waits up to 10 seconds for frames that still load, so each look at
  a page whose frame never answers takes that long.
