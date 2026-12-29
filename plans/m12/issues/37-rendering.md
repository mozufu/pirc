# 37 Messages are drawn completely and correctly

Status: resolved

Blocked by: none

## 1. A folded answer copies half a code block

**Now.** Folded during the stream, the preview stays as it was then: cut marks, half a
table, and Copy gives a part.

**Evidence.** **reproduced**. Test:
[folded-code-copy.patch](../repro/folded-code-copy.patch), see the
[list](../repro/README.md).

**Want.** Copy always gives the whole block, and the preview is renewed at the end.

**Done when.** The linked tests pass.

## 2. One wrong formula or bracket replaces the whole message by an error box

**Now.** A line break in an inline formula, one backslash too many, or a paragraph that
opens with `[` and ends with a backslash.

**Evidence.** **reported, seen once**.

**Want.** Only the formula shows as source; the text around it stays.

**Done when.** Table tests with the reported texts.

## 3. Code has no colours, and highlight classes hide the message

**Now.** The app never passes the ten `web.hl-*` colours to the renderer. Raw HTML with
a `hljs-` class shows "Content could not be rendered".

**Evidence.** **read**.

**Want.** Colours in both themes from the tokens, at 4.5:1 or better. An unknown class
is ignored.

**Done when.** A golden in both themes and a test with the class.

## 4. A diagram in a short answer shows only its source

**Evidence.** **reported, read only**.

**Want.** It is drawn, as in a long one.

**Done when.** A widget test with one sentence and a Mermaid block.

## 5. One wrong date breaks a Gantt chart

**Now.** `1M`, `1y`, `until` or a missing date gives an error box 100,000 px high.

**Evidence.** **reported, read only**.

**Want.** The valid forms work; otherwise the source is shown.

**Done when.** Tests with each form.

## 6. Selecting with the mouse leaves out parts

**Now.** Inner list items, table cells, inline code and the first lines of code can be
missing in the copy.

**Evidence.** **reported, seen once**.

**Want.** All text between start and end is copied, in order.

**Done when.** A test drags over each and compares the text.

## 7. Text jumps when a streamed answer ends

**Now.** Numbered lists with blank lines, formulas and lines that begin with `#`.

**Evidence.** **reported, seen once**.

**Want.** Same layout before and after.

**Done when.** A test compares heights just before and after the end.

## 8. HTML with inline handlers and no script has no note

**Want.** The note about scripts is shown.

**Done when.** A test.

## Comments

1. Done. A folded answer is laid out afresh when its stream ends, and a code
   block is not frozen or shown in part during the stream. The linked tests pass.
2. Done. A formula with a stray line break shows as source. A paragraph that
   opens with `[` and ends with a backslash is read as text; the fault is in the
   Markdown package, which this works around.
3. Done. Ten `code.hl.*` tokens, each at 5.5:1 or better on the code background,
   with goldens in both themes, phone and wide. An unknown class is ignored.
4. Done. A tall diagram in a short answer now folds behind "Show full message",
   as any tall block does.
5. Done. `ms`, `s`, `m`, `h`, `d`, `w`, `M` and `y` lengths and `until` work.
   An end that cannot be read shows the source.
6. Done. A drag copies every part between its ends; the Copy button is left out.
7. Done for the three reported cases. A boundary is no longer taken before a
   bare list or heading marker, or inside a formula that is still open.
8. Done. An inline event handler counts as a script for the note.

Owner checks, on a real device: drag with a mouse over a list, a table and a
code block and paste; watch a long streamed answer with a numbered list and a
formula end without a jump.
