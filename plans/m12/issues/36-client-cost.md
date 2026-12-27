# 36 Drawing and typing cost no more than they must

Status: ready-for-agent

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
