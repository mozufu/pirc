# 36 Drawing and typing cost no more than they must

Status: resolved

Blocked by: none

Measure before and after with the existing scripts or a widget test that counts builds,
layouts or parses. A change without a measurable gain is not made; say so in the
comments.

## 1. Markdown and Mermaid are parsed and drawn again

**Now.** The Markdown cache is rarely hit, diagrams are parsed several times and drawn
without a change, and text painters are not released.

**Evidence.** **reported, read only**.

**Want.** Same source, same width: no second parse or paint.

**Done when.** Counting tests.

## 2. Code blocks lay out more than they need

**Now.** A rebuild lays out everything, a final line break causes one more pass, and the
tab width is searched each time.

**Evidence.** **reported, read only**.

**Want.** None of the three.

**Done when.** Counting tests.

## 3. Streaming copies messages and a closed search still compares

**Evidence.** **reported, read only**.

**Want.** Updates are joined for each frame; search works only while open.

**Done when.** Counting tests.

## 4. Each key writes the draft and each caret move lays out

**Evidence.** **reported, read only**.

**Want.** Drafts are written half a second after the last key, and at once when the page
is left, the app goes to the background or the account changes.

**Done when.** A test types 50 characters and counts the writes; leaving keeps the last
one.

## 5. Saved content is encoded three times on the UI thread, and hints rebuild the whole app

**Evidence.** **reported, read only**.

**Want.** One pass, away from the UI thread where the platform allows; reading does not
write. Only the affected parts rebuild (`ref.listen` in `app.dart`).

**Done when.** Counting tests.

## 6. A list in `flutter_markdown_plus` grows with each build

**Evidence.** **reported, reproduced**.

**Want.** It does not grow.

**Done when.** A test builds 1,000 messages.

## 7. Unclosed tags and long words make parsing quadratic

**Now.** `Set<S>` or a `<think>` line makes each update of a stream parse the whole
answer again: about half a second for 12 KB. A long text without spaces (base64) costs
the square of its length.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Linear in the length.

**Done when.** Tests at 12, 24 and 48 KB.

## 8. The order in which saved files are used is lost on restart

**Now.** Only seconds are kept, so the wrong ones are removed.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** A counter is kept.

**Done when.** A test with three files in one second.

## Comments

Measured with widget and unit tests that count work, before and after.

1. Done. Five rebuilds of an unchanged message drew its images six times, now
   once. A rebuild repainted a diagram five times over five frames, now never.
   Seven diagram kinds left text painters alive, now none. A finished message
   was already parsed once; the streaming tail is still parsed for its cursor
   and its spacing as well as for drawing.
2. Done. A rebuild of code with tabs made six text layouts, now none; twenty
   tabs made 72, now as many as one.
3. Done. Forty deltas within a frame changed the timeline forty times, now once.
   A closed search reads no message. A message list is still copied for each
   frame that changes it.
4. Done. Fifty typed characters wrote the draft fifty times, now once. Ten
   caret moves laid the draft out ten times, now never.
5. Done. A saved JSON answer is no longer decoded and encoded again on the way
   in or out; entries over 256 KB are decoded in another isolate, except on the
   Web. A read writes nothing: times of use go out with the next write, so uses
   in a run that writes nothing afterwards are not kept. The app was rebuilt on
   each change of the hint socket's state, now it is not.
6. Done. Each block tag is registered with the package once.
7. Done. Finding the settled part of a stream with an unclosed tag took 1.1 s,
   4 s and 33 s at 12, 24 and 48 KB on the development machine; it takes under
   0.3 s at 48 KB, and 0.5 s with a few thousand unclosed tags. A 12 KB word
   took 3 s to parse, now a few milliseconds.
8. Done. Each use takes the next free second.

Owner checks, on a real device: type in a draft, switch to another app at once,
stop pirc, and find the draft whole on the next start.
