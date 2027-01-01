# pirc design rules

(C rules, plus D addition A5b, E addition A7, and F additions/updates A6, A7.1 and
A8. P72 and `plans/app-ui-f.md` take priority where rules conflict.)

For use by the pirc design work and implementation. Two parts with different
purposes:

- **A. App interface**: follow when building pirc web/Flutter UI.
- **B. Agent-presented content**: how an agent chooses paragraphs, tables, charts,
  documents or interactive panels in a conversation.

All rules refer to semantic names in `tokens.json` and component names in
`components.md`. Never hardcode color literals in code or content.

---

## A. App interface rules

### A1. Color

1. Use semantic tokens, never raw color literals; light/dark switch through the
   theme; components do not check theme.
2. `accent.default` only for: selected state, links, running state, primary but not
   "send" buttons. Do not fill large areas with accent (progress bars, banners,
   whole backgrounds).
3. Final actions such as send and done use `action.primary` (ink).
4. Status colors as text use `text.warning`/`text.success`, never `status.*`
   directly.
5. Warning yellow only for dots, numbers, small labels and small background areas;
   never full-width yellow stripes.
6. Terminal always uses `color.terminal.*`, not app theme.

### A2. Separation and hierarchy

1. Each surface uses one separation: raised uses `elevation.*`, grouped uses
   background tint (`surface.subtle`/`fill.hover`/`surface.layer` on
   `surface.grouped`), thin lines only for tables, list separators and field
   boundaries.
2. Do not use outline and shadow together; selected state may use a 1-1.5 px inner
   border.
3. Dark mode has no visible shadow; hierarchy uses lightness steps `surface.page` ->
   `surface.layer` -> `surface.subtle`.
4. White components on light backgrounds need a background at least as deep as
   `surface.grouped`; otherwise use `fill.hover` as component background.

### A3. Type and layout

1. Font sizes only from `typography`; Chinese body/list 400, buttons and pending
   items 500, titles 600.
2. Phone horizontal margin 16; sidebar text left edge 24; grouped list text left
   edge 32.
3. Phone top title centered on screen; pane titles on tablet left aligned.
4. Icons: top 22, list 18, inline 16, stroke 1.75, Lucide style.
5. Touch target at least 44, recommended 48; do not shrink hit area even in dense
   info.
6. Body text max width 680.

### A4. Layout and back

1. Choose layout by available width (`layout.compact/medium/expanded`), not device
   model.
2. Switching layout preserves: current session, scroll position, draft, right pane
   content and position.
3. Opening right pane closes sidebar; if width insufficient right pane becomes full
   page.
4. Back order: keyboard -> panel -> sidebar -> full page content -> source screen.
5. Returning from result or panel returns to original message with brief highlight.

### A5. State and safety semantics

1. State always text + symbol, not color alone (check complete, cross failed,
   diamond waiting, half circle running).
2. Actions that change remote state (answer, run, skip, stop, send) disabled when
   offline, checking or lacking control, with reason stated.
3. Actions entered from notification, card or quick-reply window refetch latest
   state before enabling buttons; never send automatically.
4. After disconnect never claim success or auto-resend; show "not sure whether
   delivered" and "check status".
5. Stop buttons describe the exact action: "Stop this reply" in a DM, "Stop current
   work" in work, "Pause pot" in management. They are different and must not stand
   in for one another.
6. Control (who can operate session) and write access (which session can write
   workspace) displayed separately.
7. Read does not mean handled.

### A5b. Unified conversations (D addition)

1. No split between chat and work; conversation capability comes from workspace,
   permissions, approval and availability; UI location is not authorization.
2. Explain which requirement is missing: read-only, unauthorized, waiting for you,
   waiting for resource, host offline, each with its own wording.
3. Normal messages do not stop work; stop only on tasks, showing "stopping" until
   host confirms.
4. Task updates take one line in conversation; details in task detail. Side
   questions state which task they belong to.
5. Instructions sent by pots always marked "From pots", assigned by backend; never
   imitated with text.
6. Workspace switch, mount removal, leave project, delete: preview first, show
   applying after confirm; do not start work in new location before revocation
   completes; failure does not restore old permissions.
7. Preview separates: interrupted, deleted (owned), kept (only referenced or user
   folder), still-independent permissions.
8. Live file references check current permission each time; cache marks time and
   never counts as current content.

### A6. Animation (F updated)

1. Times and curves only from `tokens.json` `motion`: pageIn 250 and pageOut 200 with
   the curve `page` for pages and overlays (`controls.md`, Movement of pages and
   overlays), enter 300, exit 200, standard 250, fast 150, react 450 (spring, small elements only), eyeMorph 320.
2. Each motion means one thing: breathing = running, three dots = replying in this
   conversation, float-up = new content, expand/collapse = details, horizontal
   push-in = next level, slider block = switch, ring closing into check =
   completed successfully, short shake = invalid, dimmed and still = paused or
   cannot work, background flashes once = needs attention. Do not add motion with
   no meaning.
3. Motion budget: list low (only working breathe, others staggered blink), current
   conversation high, group medium, settings low; everything off-screen stopped
   and not replayed on return.
4. Reduced motion: displacement/scale become 150 ms linear fade; loops stop in each
   state's static look; avatar flight does not play. Full off drops even the fade.
   System reduced-motion limits take priority.
5. Never use gradients, glass, glow or floating orbs; expressions have no mouth and
   do not act cute.

### A7. Chat-style pots (E addition, updated by F)

1. (F update) Default creature uses eyes and expressions for state, not badges;
   solid-color and image modes use the bottom-right badge per A8. Do not invent
   other colored dots.
2. Avatar color (`avatar.*`) represents identity only, never state or chart
   category color.
3. Work (session) has no avatar or icon; who coordinates is always written as text
   "From ...".
4. Pot conversations use bubbles plus avatar; work keeps document-style
   conversation; never mix.
5. Personality, work instructions, group, host and handoff grant no permission; any
   settings showing these must state that next to them.
6. Before handoff or assignment show whether receiver has sufficient permission
   (check / ! / square); if insufficient shrink scope, never add permission
   automatically.
7. Pot-to-pot DMs, assignments, instructions into work, automatic thinking
   adjustments and fallback switches all appear in Activity; no hidden channels.
8. Quota shown in money or tokens, never "number of works".
9. Approval screen has only three choices: refuse, refuse with reason, allow this
   time.
10. Removal action order: list handoff and impact -> confirm -> hand off first, then
    revoke permissions.
11. Layout switches by available width (see `tokens.json` layout). Desktop center
    content width limits: conversation 760, settings 720.

### A8. Pot appearance (F)

1. Three appearance sources: creature (shape + eyes), solid color, custom image.
   Avatar color represents identity only.
2. State comes only from backend facts; replying in this conversation and work
   running are separate. Three dots mean only replying in that conversation.
3. Expressions are short (1-2 s), only latest plays; default real-event question
   and failure prompts stay; proactive pot expressions are off by default and
   controlled only by the local preference. No expression-binding editor in
   settings.
4. Eye changes morph directly between 12-point closed paths (320 ms), no fade and
   no closing first. Symbols and dizzy spiral are separate overlays.
5. Only one bottom-right badge at a time, priority shut down > quota used up >
   waiting > typing > working > paused > group host. Defaults all off for creature,
   all on for solid/image. No per-badge editor. Position follows shape anchor, size
   34% min 14, capsule width 1.55x, ring 2 px. Group host gold background with white
   crown, group only.
6. Stacking outlines and badges follow the actual shape outline (merged body and
   parts), not a shared rounded frame.
7. New shapes accepted only if eyes remain visible at 28 px; shapes with moving
   parts keep roots hidden inside body. Follow prototype keyframes for part rotation
   (cat ears -16/-10 degrees) and verify seam-free rendering; earlier 12-degree cap
   and prototype conflict are recorded in `flutter-F.md` §10. If capped, update
   tokens, tests, difference record and specification together. Never animate parts
   below 28 px.
8. Settings pick only color and shape; creature always two eyes, no mouth, long
   capsule default, automatic contrast and natural rhythm; no editor for eye shape,
   eye color, motion style, parts, expression binding or per-item badges. Solid
   color keeps simple first-letter display; image offers only picking, composition
   correction and shape mask. No old-avatar conversion; existing test data lacking
   appearance gets new default.
9. Very long messages collapsed by default with explicit "Show full message"
   (`顯示完整訊息`) / "Collapse" (`收合`) action; full content, search and copy are
   complete; actions and warnings always outside collapsed body.
10. Accessibility: avatar reads "name, state"; three dots read "name is replying";
    same state announced once per zone; expressions/decoration skipped; reduced/off
    keeps static state distinguishable; do not pile state text back onto screen.

---

## B. Agent content presentation rules

When an agent replies, choose presentation by content type. Default is paragraphs;
upgrade only when content needs it.

| Content                                                                                    | Use                    | Component                                                                 | Rule                                                                                                                             |
| ------------------------------------------------------------------------------------------ | ---------------------- | ------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| Answer, explanation, suggestion, fewer than ~3 points                                      | **Paragraph**          | MessageAssistant                                                          | Conclusion first; no headings for layout                                                                                         |
| 3-7 parallel steps or points                                                               | **List**               | MessageAssistant                                                          | One sentence each; over 7 consider table or document                                                                             |
| Comparison of 2+ options across aspects, spec comparison                                   | **Table**              | In-message table; >5 rows or >3 columns switch to ResultCard (comparison) | First column is aspect; phone may scroll horizontally, max 4 columns                                                             |
| Trends, distribution, proportion, numbers where shape matters                              | **Chart**              | ResultCard (chart), summary states most important number                  | Use accent and neutral colors; chart always accompanied by text conclusion; data expandable to table                             |
| Long content saved/shared/read later (report, plan, spec), or longer than one phone screen | **Document**           | ResultCard (document) -> ResultReader                                     | Card has one-line conclusion; document includes sources; update creates new version                                              |
| User needs to adjust input and see result changes (estimate, filter, settings combination) | **Interactive panel**  | ResultCard (interactive) -> controlled container                          | State which operations change local display only and which request agent/remote; fall back to table + explanation if unsupported |
| Needs user decision to continue                                                            | **Question**           | QuestionCard                                                              | Use select/confirm/input/editor; choices <=3 may appear on expanded notification; state impact and cost of each                  |
| Files, diff, command output                                                                | **Link to work panel** | RunCard, GitView, FileBrowser                                             | Conversation shows only summary and path; full content in work panel                                                             |

Supplementary rules:

1. At most one ResultCard per reply; multiple results split into multiple replies or
   one document with sections.
2. ResultCard summary must stand alone (often only card is read on phone).
3. Every result traces back to the message that produced it and lists sources.
4. While generating, still provide readable partial content; on failure keep last
   usable version.
5. Unsupported rendered type always falls back to Markdown summary + "open on web".
6. Never express results by color alone (for example good/bad in table); add text
   or symbol.
