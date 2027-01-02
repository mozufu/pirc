# 01 Chat shows Markdown, and long messages open clearly

Status: resolved

Blocked by: [m12 37](../../m12/issues/37-rendering.md)

Decisions: P93, P101.

## 1. Messages of pots show `##` and `**` as text

**Now.** `thread_view.dart` gives `message.body` to `Bubble`, which draws plain `Text`.
Work uses `NativeMarkdown` (`work/message_fold.dart`).

**Evidence.** **reported, read only**. Read on `327fdb9fb`; seen by the owner.

**Want.** A pot's messages in direct chats, groups and "See as <pot>" are drawn with the
renderer Work uses: headings, bold, lists, tables, code with Copy, formulas, links. The
user's own messages stay plain text, with links. Mentions, search, selection, folding
and copying keep working.

**Done when.** Widget tests for each element inside the bubble's width; search finds
text across bold; Copy gives the source. Goldens in both themes at four widths.

## 2. Pictures and diagrams in both places

**Now.** Inline `<svg>` is drawn as a picture in Work only, and a fenced `svg` block
shows as code.

**Want.** A complete `svg` block and an inline `<svg>` show as a still picture in Work
and in Chat, with "Show source". In Chat, diagrams are pictures too; a tap opens them
large. Scripts, links and outside references inside never run or load.

**Done when.** Renderer tests with a script, an outside reference and an oversized file;
goldens.

## 3. "Show full message" is too faint

**Now.** The present text button is easy to miss.

**Want.** A folded message fades out at the bottom, with a clear button "Show full
message" (顯示完整訊息) and a downward arrow in the middle; opened, "Collapse" (收合) stays
reachable at its end. The same component in Work and Chat. The thresholds of
`plans/app-ui-f.md` §7.1 stay.

**Done when.** One shared component, a golden folded and open in both themes, a
semantics test, and the reading position stays after both.

## Comments

- 2026-12-31: all three problems corrected, one commit each.
- A chat draws less than Work: HTML shows as text and an image as its description and
  address, so the rule of `plans/security.md` that nothing in a chat loads still holds. A
  single line break stays a line break in a chat.
- The search in a conversation looks through the visible text in Work too.
- An SVG lies on white paper in both themes. Simple rules of a `<style>` inside it are
  applied; the drawing library ignores them, which would leave everything black.
- An `<svg>` in the middle of a sentence is text in a chat and stays a bare picture in Work.
- Not changed here, decided later in [35](35-open-links.md): a tap on a link in a message opens nothing (`plans/client.md`); whether it
  should open the browser is for the owner to decide. Numbers of a list stand close to
  their text, in Work as before.

- 2027-01-02, the owner: the button is words and an arrow, without a frame or a ground.
