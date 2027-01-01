# pirc component list (direction C base, with D, E and F additions)

For each component: purpose, variants, states and tokens used. Token names are in
`tokens.json`. Prototype CSS class names are in parentheses for canvas comparison
(`prototype/pirc-c.css`, `pirc-f.css`).

Separation principle: **raised = shadow, grouped = background tint, thin lines only
for table and list separators**. Do not use both outline and shadow on one
component.

Every control and overlay — including the closed dropdown, opened list, nested
menu, picker, sheet and transient states — must pass the UI gate in
`plans/app-ui-consistency.md`. Never ship an unadapted framework visual.

Shared theme/control symbols, tokens, implementation links and current design
differences: [controls.md](controls.md).

---

## Navigation

### TopBar (c-top)

- Height 56; one action on left (menu, back, close), title centered on screen, up
  to two actions on right.
- Title: `title.bar` + subtitle `caption`, one line ellipsis each.
- Variants: phone (centered), tablet pane (left aligned), dark terminal
  (`terminal.*`).

### Drawer / Sidebar (c-drawer / c-side)

- Phone: overlay, width 318, `surface.sidebar`, shadow only (`elevation.float` to
  right). Tablet: embedded width 280, right `line.hairline`.
- Content order: brand row (π, name, search key, close) -> Chat/Work switch -> "New
  chat / New work" row -> content -> bottom schedules, settings.
- Text left edge 24.
- "Needs you" row: yellow dot + title + earliest expiry + right number capsule
  (`status.warningSoft` / `text.warning`), never full-width color block.

### ModeSwitch (c-mode)

- Two segments: Chat / Work; background `fill.hover`, selected segment
  `surface.layer` + subtle shadow; pending "Work" has 6 px yellow dot top-right.

### FilterChips (c-filter / c-fchip)

- Height 32, fully rounded, background `fill.hover`; selected `action.primary`
  background with `action.onPrimary` text. Horizontally scrollable.
- Used for workspace filters and conversation top status row (height 30).

## Lists

### Row (c-row / c-drow)

- Minimum height 52 (sidebar 48), horizontal padding 16 (sidebar 12).
- Title `row` (400), subtitle `secondary`. Leading: status dot, 18 icon or 32
  square icon; trailing: time, number, chevron, button.
- States: normal, pressed (`fill.hover`), selected (`fill.active`), disabled (50%).

### InboxItem (c-inbox)

- Grouped background: `surface.layer` on pages, `fill.hover` in sidebar,
  `surface.subtle` in panels.
- Content: status dot + title (500) + expiry (`text.warning`); subtitle; action row.
- States: pending, checking (spinner + "checking latest state..."), allowed,
  skipped, handled elsewhere (shows handler).

### GroupedList (c-group / c-grow)

- Settings style: `surface.layer` groups on `surface.grouped` page, radius 16, no
  outline; divider starts at text edge (16).
- Group title `label.section`, left edge 32.

### StateDot (state-dot)

- 7 px; running (accent, pulsing, still under reduced motion), waiting (warning),
  done (success), failed (danger), idle (hollow).
- Always paired with text, never color alone.

## Conversation

### MessageUser (c-user)

- `surface.bubble`, radius 20, max width 82%, right aligned; `body.reading` with
  line height 24.

### MessageAssistant (c-asst)

- No container, `body.reading` (16/28); paragraph gap 10. Bottom message actions
  (copy, model name), `caption`.

### RunCard (c-run)

- Collapsible tool-step card: `surface.subtle` background, radius 12, no outline.
- Summary row height 44: chevron, "n tool steps", failure count (cross + text),
  related filename capsules.
- Expanded: one row per step (check/cross + command or title), output in `code.bg`
  monospace block.
- Title is a rule-based summary; do not assume model-generated title.

### QuestionCard (c-int)

- Raised card: `surface.layer` + `elevation.card`, radius 16.
- Header: 32 circle icon (`accent.soft` / `accent.default`), question `title.card`,
  explanation.
- Options (c-opt): height 48, `fill.hover` background, selected `accent.soft` + 1
  px accent inner border; radio mark.
- Footer: expiry (clock + `text.warning`), cancel, send.
- States: waiting, sending, answered (one-line check summary), expired (dimmed and
  marked), control elsewhere (send disabled + take control).
- Variants: select (single/multi), confirm (yes/no), input, editor (monospace input
  area).

### ComposerDock (c-dock)

- Goal / todo / queue area above input: `surface.subtle`, top radius 16, inset 20
  each side.
- Collapsed one row (status dot, goal, progress 2/3); expanded lists steps.
  Auto-collapses when keyboard opens.

### Composer (c-composer)

- Flat panel: `surface.input`, radius 28, 12 from screen sides. No shadow, at rest
  or when typing: light mode draws a `line.default` hairline outside the box, dark
  mode separates by fill alone. The expanded draft editor uses the same surface.
- One line: a 52 row with + attachment (no outline, background only on press), the
  text and the send button. Focused, or with a draft or attachments, the text has the
  whole width and the buttons stand in a 52 toolbar row under it, which holds no
  text: + attachment, model and thinking (c-sel, fully rounded `fill.hover`, as high
  as send), approval shield (by setting), expand, send.
- Send button: a `composer.send` (36) circle in the middle of the 52 row, with its
  touch target at the usual size. `action.primary` (ink); empty `surface.subtle`
  background + `text.faint`.
- Send and Stop are one button, never both. With text or attachments it is Send,
  also while a run or reply can be stopped; with an empty box and something to
  stop it is Stop (ink square); otherwise a disabled Send. A stop under way shows
  a disabled Stop with its "stopping" label. For half a second after it turns
  into Stop a press does nothing (P82), keyboard focus on Send does not stay on
  Stop, and Enter in the field never stops.
- Attachments (Work and new conversation): one strip of tiles above the text,
  inside the box, that scrolls sideways and scrolls to what was just added. A tile
  is 104 high (48 in a short window, sooner with larger text), radius 12, gap 8,
  no shadow. A picture (PNG, JPEG, WebP, GIF) fills its tile, cropped, between
  square and 1.4 wide. Any other file, a picture that cannot be read and a file
  already on the node is a `surface.subtle` card with a `line.default` hairline:
  type icon, name (two lines, cut in the middle so the extension stays) and size.
  Each tile has a remove button at its top right: a 24 `surface.layer` circle
  with a `line.strong` outline in a 48 touch target (44 on a short tile, standing
  out of the tile by 24). A focused tile has an `accent.default` outline; Delete
  removes it. A tap or Enter on a picture opens the ImageViewer with the strip's
  pictures and a Remove action; a file card does nothing.
- Approval shield: a device setting says when it stands in the message box:
  only with full access (default: the crossed-out shield as a warning), always,
  or never. A shown shield opens the mode menu.
- Work settings: a gear in the header of the panels page or side pane opens a
  sheet with the approval mode of the conversation, each choice with a one-line
  explanation (Ask and Full access only for an installed program). It asks before
  full access and follows the shield's enabled rules.
- While a run is active, a tap on Send and Enter follow the device setting "Send
  while it is working" (Steer by default, or Queue); holding Send opens the hold
  chooser for that one message, at every width. An installed program's
  conversation always queues and has no chooser.
- Variants: new conversation, in conversation, read-only (control elsewhere),
  offline (disconnect row above).

### ImageViewer

- A picture on the whole screen, on the dark `surface.page` in both themes. Used
  by the pictures waiting to be sent and by the images of a message.
- Top row: close, the name and the position (2 / 5), then the caller's actions.
- Pinch or double tap zooms; a swipe or the arrow keys move between the pictures
  of the same list while not zoomed. Close, Escape and system Back return to the
  screen with its draft and focus as they were.

### Hold chooser (PircHoldChooser)

- A choice made from a button by holding it and dragging straight up. Used by
  Send while a Work run is active: Steer is the stop nearest the button, Queue
  the one above.
- A 40 wide capsule track (`surface.input`, `line.default` hairline, no shadow)
  stands above the button, centred on it, with one dot per stop and the stop's
  label in a pill to its left. Stops are 56 apart, down to 40 where there is no
  room. The rest of the screen is dimmed with `scrim`; the button shows an X.
- The stop under the finger: the dot grows from 8 to 18 in `accent.default`, the
  pill takes an accent border and the label becomes `text.primary`. A light
  haptic on each change. Only the height picks the stop (within 120 beside the
  button's centre); releasing on the button or away from the stops cancels.
- Secondary click, Shift+F10 and the context-menu key open it to stay: tap or
  arrows and Enter choose; Escape, the X and a tap outside cancel; focus returns.
- Motion: full grows and fades upward from the button, reduced fades, off is
  immediate.

### ModelSheet

- Root: GroupedList two rows "Model" and "Thinking level", right side current
  value.
- Sub-list: back + title; option rows, selected check; returns to root when
  chosen.
- When model does not support thinking, "Thinking level" row disabled showing "This
  model does not support it".

## Results

### ResultCard (c-res)

- Raised card: `surface.layer` + `elevation.card`, radius 16.
- Content: type label (`accent.pressed`, 12/600) + version, state text, title
  `title.card`, one-line summary, source count; actions: copy, share, "Open" (small
  primary button).
- States: generating, done, new version, failed, unsupported (see design spec
  section 7). Returning highlights outline for 1 s (2 px accent).

### ResultReader (c-reader)

- Full screen: top-left close, centered title, right copy and share.
- Content `body.reader`, body max width 680; tables horizontally scrollable; top
  "from ... reply n" capsule returns to source.
- Version note (c-note): `accent.soft` background.

## Work panels

### PanelTabs (c-ptabs / c-ptab)

- Six equal cells (four in chat), height 56, icon 20 + text 12; selected
  `fill.hover` background + `text.primary` + 600.
- Number badge at icon top-right, `fill.hoverStrong` background.

### GitView

- Branch row (`surface.subtle`), change rows (status letter square M/?, monospace
  filename, +n -n), diff blocks (`code.bg`, added row green tint, removed red tint),
  recent commits.

### FileBrowser

- Path navigation (each segment clickable); folder/file rows; changed folders mark
  M.

### TerminalList

- Explanation, new terminal, terminal row (name, `path · cols x rows · state`),
  finished removable.

### TerminalScreen (t-screen)

- Full screen `terminal.bg`; top 52 (back, name + path and cols x rows, font size,
  more).
- Character cell `mono.terminal`, newest line at bottom; cursor inverse block.
- Extra key row: `terminal.keys.bg` background, keys 40x38, radius 8; Ctrl can lock
  (inverted).
- States: running, ended (bottom exit code and "Close"), no control (read-only +
  take control), disconnected (top notice + reconnect).

### TasksView / MemoryView / BrowserView

- Tasks: background work blocks (`surface.subtle`, stoppable), teammates rows, task
  board, messages.
- Memory: state capsule, observation rows (with source), reflection block
  (two-line truncation + expand).
- Browser: preview frame (address bar + page screenshot with agent cursor marked),
  take over / return buttons, tab count, recording state, operation log.
- Empty state (c-empty): centered title + one sentence, no illustration.

## Pending items and notifications

### ActivitySheet

- Bottom sheet: title "Pending and activity"; "Needs you" section (by expiry);
  "Recent activity" chronological list (time, status dot, title, subtitle); footer
  "Seeing is not handling".

### ConfirmSheet

- Entered from notification or card: source explanation row (`surface.subtle`,
  green dot + "reconfirmed..."), content, two buttons (secondary + primary).
- Variants: answer question (preselected answer), run missed schedule, handled
  (only "OK"), cannot confirm (only "Retry").

### QuickReplyWindow (c-pop)

- App-drawn bottom window: 10 sides, radius 26, `surface.layer`, heavier shadow.
- Header: π, source, open full conversation, close; content: expiry, question,
  options; two buttons; footer control explanation.
- States: checking, answerable, sent, handled.

### AndroidNotification (system drawn, content spec only)

- Collapsed, expanded (max 3 options), missed schedule, live progress,
  done/failed, handled, expired, lock-screen public version. See notification board.

## Shared

- Button (c-btn): height 44, fully rounded; variants default (`fill.hover`),
  primary (accent), dark (`action.primary`), ghost (`line.default` inner border),
  danger (`status.dangerSoft`), small (36).
- IconButton (c-ib): 44 circle, icon 22, stroke 1.75.
- Switch (c-switch): 52x32; on accent.
- Segmented (c-seg): same look as ModeSwitch.
- Toast (c-toast): `text.primary` background, `surface.page` text, above bottom 120.
- LoadingOverlay (c-loading): full page; "Reconnecting and fetching latest
  state..." + explanation "No actions shown before confirmation".
- ProposalTag (tag-new): **design draft only**, marks proposed capability; remove
  in implementation.

---

## Direction D and E components

- D: see `design-spec-D.md` section 13 (task row, workspace, preview, calendar,
  etc., prefixes `d-`, `k-`).
- E: see `design-spec-pots.md` section 10 (avatar, state badge, chat row, tab bar,
  handoff item, activity, perspective, stats, layout shell, prefix `e-`).
- E adjusted two C components: Drawer pushes the page aside; TopBar has no back
  button in desktop conversation.

---

## Direction F components (P72 overrides apply)

F adds appearance, motion and feedback. E decides layout and flow. Shared style
work (surface, buttons, overlays, fields, menus/pickers) lives in
`plans/app-ui-consistency.md` P0-2; implement each shared component once.

### PotAvatar / PotAppearance (prototype `BotF`, `data/pot-avatar.json`)

- **Purpose:** draw the pot identity in all surfaces. Entry point
  `components/avatar.dart` separates the ordinary user avatar from the pot painter.
- **Sources:** creature (default; shape + two eyes, no mouth; long capsule default;
  auto contrast; natural rhythm), solid color (E 5 avatar colors + optional simple
  first letter), custom image (512x512 PNG thumbnail clipped to shape mask).
- **Internal data (not all settings):** `PotAppearance` holds source, shape ID,
  seed for random shape, color, image reference and crop parameters; painters also
  accept internal eye form, motion style, parts and expression for states/lab.
  P72 settings expose only color and shape; solid color keeps first-letter display;
  image exposes only pick, composition correction and shape mask. No editor for eye
  shape, eye color, motion style, parts, expression binding or per-item badges.
- **Geometry:** 12 basic + 8 special + seeded random shapes; coordinates in 100x100
  grid scaled to size; 12-point eye paths with `eyeMorph` 320 ms path
  interpolation; symbols/dizzy spiral separate overlays; 32 px and below eyes
  enlarged 1.3x; verified sizes 20, 28, 32, 36, 48, 88 logical px.
- **States:** nine backend-fact states (idle, received, thinking, replying,
  working, waiting, done, paused, cannot work) resolved by scope then priority
  (`plans/app-ui-f.md` §4.2). 13 short internal expressions; default question =
  asks you, exclamation = failure; proactive expressions off by default. Only
  latest valid plays once, 1-2 s. History/read-only static; deleted author keeps
  retained data.
- **Quiet/list:** only working breathing and staggered blinking; no special
  actions; group animates only live speaker. Off-screen/hidden/background stops
  ticker and timers.
- **Outline:** merged body+parts path filled/stroked with surrounding background,
  outward 2.4 px, no shared round frame; follows body motion.
- **Tokens:** body/eye contrast (`pot.palette.*`, `pot.eye.*`), `pot.smallEye.*`,
  `pot.outline.width`, `motion.loop.*`, `motion.duration.*`, `motion.curve.*`.
- **Accessibility:** reads "name, state"; expressions/decor skipped; static look
  under reduced motion and full off remains distinguishable.

### PotBadge (part of `pot_avatar`)

- One badge maximum, priority shut down > quota used up > waiting > typing >
  working > paused > group host.
- Defaults all off for creature, all on for solid/image; no per-badge editor.
- Size `max(14, round(size * 0.34))`; typing capsule width 1.55x; 2 px ring
  in surrounding background; centered on per-shape badge anchor.
- Content/icons: typing three dots jumping; working a white gear (dark text
  color token in dark), still and without dots, as dots mean a reply; waiting solid; lead gold circle (#E0A526) + white crown,
  group only; quota gauge; off power; paused pause. Light/dark badge colors in
  tokens.
- Not used as a second state layer on top of creature eyes/expressions.

### PotLookForm / AvatarPicker (app side; reference E7/E24 + F lab)

- Shared create/settings appearance editor and draft (no design image for final
  simplified editor). Reuses fixed-top shrinking preview, grouped sheet, selected
  check + inner frame, grid shape sheet, 32 swatches with 44+ hit area, large-text
  labels, reader names and keyboard focus.
- **Additions relative to draft:** direct color + shape only; "More shapes" grid
  sheet in pirc style; randomize (color/shape/random seed) with undo; source
  switch preserving draft; image entry opens `AvatarCropScreen`; cancel writes
  nothing; done commits once; failure keeps preview/editing; revision conflict
  refetches first. Reference screens: E7, E24, `screenshots/F-外觀實驗室/08`.
- Solid color keeps first letter; no old-avatar conversion; existing test data
  lacking appearance gets new default.

### AvatarCropScreen (reference `screenshots/F-圖片調整`, `PhotoF`, plan §4.3)

- Top bar cancel / Adjust image / done; crop area 360 high (#18191C) with 280x280
  mask centered top 40 (token crop area 280); dark mask outside shape path, 1.6 px
  white border, thirds lines while dragging (250 ms fade).
- Six shape mask options; zoom 1-3x; brightness -50 to +50; previews 88, 48 with
  badge, 28, dark 48 sharing formal painter.
- Drag, pinch, wheel (x1.06 per step), clamp cover; reset, change image, cancel,
  done. Store original + relative center, scale, brightness, shape mask + 512x512
  PNG thumbnail not baking shape. Additions beyond screenshots: real picker and
  failure/cancel handling.

### TypingBubble / GroupTypingStack (reference F-手機 04/10, plan §6.2–6.3)

- Three-dot bubble: height 40, min width 62, radius 18 all round (P101); dot
  diameter 6, gap 4; 1.2 s cycle, 150 ms stagger, max rise 4; reduced static;
  reader "name is replying". Appears only after real reply state for this thread
  and 250 ms threshold; never delays content; timer bound to reply ID.
- Reply content replaces in place: whole reply 0.9 -> 1 bottom-left + fade 250 ms
  (no dots fast reply also in place); character-by-character off by default,
  batches grapheme clusters, 150 ms tail height, tap blank reveals all, rich blocks
  whole, reader once.
- Group stack: at most three 28 px avatars beside same dots, overlap 7, along
  shape outlines, then `+N`; stable join/arrival order; pop 360 ms spring; remove
  only when last round ends with 200 ms gap fill; same pot no bounce;
  a pot joins once it has the message (P101), refused/working-only do not. `+N` list reuses group member row and
  pirc sheet (record reference/differences), focus preserved when members change;
  eight replying = three + `+5`.
- Activity row under DM header: 12 px spinner + summary, height 0 <-> 16 standard
  250 ms, change local 300 ms enter; no persistent replying text; list preview
  unchanged.

### HandoffLabel / WorkCard / ProgressRing (reference F-手機 06/07/11/12, plan §9)

- WorkCard: expands 300 ms enter height + fade in place; ring follows state; result
  in place; multiple works independent.
- HandoffLabel (no separate card): only confirmed `handoff.confirmed`; arrow, 20 px
  receiver avatar, name, work, ring; expands 300 ms; receiver shows received then
  breathing only if working; prototype 700 ms not a business state; proposals stay
  on original card.
- ProgressRing (24 grid): circle center 12,12 r 9, length 56.55; check to (10,17)
  then (19,7), length 22.05; running 14-unit arc 1 s/lap wraps at seam; confirmed
  success waits current lap then 650 ms extract combined path start 0 -> 56.55 and
  length 14 -> 22.05, color accent -> success 250 ms; stroke 2.4 round; static
  complete check without replay; reduced static circle/check. Non-success states
  use plan UX-07 symbols and never pass through check.

### PircNavigationBar / tabs (reference F-手機 08/09, plan §8)

- Bottom bar and rail use icon and label color for selection, without a filled
  background or sliding marker. The selected bottom label is heavier. Selected
  icon 420 ms spring bounce 1 -> 1.14 -> 1, text 250 ms; new badge pop 400 ms
  spring, number roll up 320 ms enter;
  content fade + 16 local shift 250 ms; fast reversal converges latest; hidden tabs
  not rebuilt; no stacked route transitions.
- Shared slider/switch press feedback uses `standard`/`enter`/`fast` tokens; press
  buttons shrink 94-96%.

### VeryLongMessageFold (reference: reused text action inside bubble, plan §7)

- No new bubble shell; reuse the text action inside the bubble. Collapsed preview
  ends on whole line; explicit "Show full message" (`顯示完整訊息`) with down arrow
  / "Collapse" (`收合`) with up arrow; tap expands in place, no whole-page jump, no
  gradient over last line.
- Threshold by actual content width/font/scale/layout height: smaller of 12 whole
  visual lines and 50% stable visible height, min 3 lines; whole-block budget for
  code/tables/images/multi-paragraph docs; bounded block preview when first block
  too tall; no control when under limit.
- Actions/warnings outside body; stable ID fold choice persists across reload,
  reconnect, rotation, width; recompute overflow but do not auto-fold manual
  expand; anchor scroll compensation; local fade for cross-screen changes;
  full copy/search; hidden part not focusable; search hit expands locally first.
- States to add beyond design images: expanded, collapsed, narrow height trigger,
  large font, streaming crossing threshold, selection active, scrolled-up mode,
  work document body.

### MotionPreference rows (reference E22 grouped settings, plan §3)

- Reuse E22 grouped settings, selected check and shared switches/segmented rows.
- Motion effects: Follow system / Full / Reduced / Off (effective strength lower
  of system and app; off no transitions/loops/per-char display).
- Switches: Avatar movement (off by default), Show replies character by character (off), Allow
  pots to express themselves proactively (off; pending load treated off), Natural
  idle motion (on), Haptic feedback (on, supported devices). Grouped rows use pirc
  style; all copy through zh-TW/en l10n.

---

### PircInlineNotice (P2-1c failure and next-step notice)

- **Purpose:** show a failure, explicit refusal or unknown-outcome explanation in place, beside the content it concerns, with an optional safe next step. Replaces transient failure snack bars; success notices use the shared toast instead.
- **Tones:** danger (`status.dangerSoft`/`status.danger`, `circleAlert`) for local failures, read failures and explicit refusals; warning (`status.warningSoft`/`text.warning`, `circleHelp`) only for a sent request whose result is unknown, with a "Check status" action that only re-reads or checks the receipt; info (`accent.soft`/`accent.onSoft`) for neutral state. No new bubble shell, border or shadow: grouped tint, `PircRadius.md`, body small text, 16 px icon and an optional text action with 44 px target under the text.
- **Behavior:** stays until its cause is resolved or replaced; live region once; wraps long text at narrow widths and large text; action can be disabled or omitted. Explicit rejection or an oversized file is never worded as an unknown delivery.
- **Reference/tests:** reuses the E/C failure note style (`ErrorBox`, `_Uncertain`), no separate mock; `packages/pirc_ui/test/inline_notice_test.dart`, gallery `PircInlineNotice`, goldens `test/goldens/inline_notice_{light,dark}.png`; app callers listed in `docs/design/controls.md`.

## Shared selection and action menus (P0-2g)

Reference screens and prototypes: E10 model fields (`.c-field`), E22 settings
trailing values, E34 member option rows (`.c-opt`), E17 picker lists and the
C/F bottom sheet (`.c-sheet`, `.c-grab`). The closest existing components are
`GroupedRow`, `MentionPopover` and `PanelTabs`; the shared implementation
replaces framework `DropdownButton`, `DropdownButtonFormField`,
`PopupMenuButton`, `CheckedPopupMenuItem` and selection sheets. Anchored menus
and the select sheet use `overlayFloat`/`overlayPop` shadows in light only; dark
separates by fill (see [controls.md](controls.md) P0-2c). Nested dark anchored
menus inside a dialog/sheet use `surface.subtle` (no shadow); page-dark and
light menus keep `surface.layer`.

### PircSelectField

- Typed single-select trigger in three variants: `form` (`surface.subtle`,
  52 high, 14/15 padding, `md` radius, 1.5 focus border), `settings` (compact
  value + Lucide arrow for a grouped row's trailing, 44 minimum target) and
  `pill` (36 high `fill.hover` capsule, composer `.c-sel`). Shares the Lucide
  `chevronDown` / `chevronUp` expand icon, disabled 50 % opacity and error
  border in `status.danger`.
- Accepts nullable values and a null/empty option without confusing it with
  cancellation: selecting calls `onChanged(value)` (including `null`);
  cancelling never calls it.
- Opens the anchored menu, or `PircSelectSheet` on a narrow window
  (`< 600`) with a long list (> 8 options by default). Anchored placement uses
  the trigger rectangle in the nearest navigator overlay's coordinates,
  aligns/clamps inside safe area, flips when space below is short, scrolls
  inside a 336 height cap and repositions on keyboard inset or resize.
- Keyboard Enter/Space/Arrow opens; focus returns to the trigger after close.
  Stale selections are ignored when the trigger becomes disabled/removed or
  the option disappeared/became disabled while open. The selected value
  dispatches immediately on commit, not after the exit animation.

### PircJumpButton (c-jump)

- Round, 40 on `surface.layer` with `overlayFloat`, arrow down in
  `text.primary`, centred over the end of a conversation in Chat and Work.
- Shown once the reader went up by more than a screen, or as soon as something
  arrives below; it stays until the end is reached.
- The number of new messages is the unread badge at its upper right, "99+" at
  most. Steps of a work are not counted.
- A question that waits in Work turns it into a pill with those words in
  `text.warning`.

### PircTextSelectionToolbar

- The menu of every text field and every selected part: a row of Cut, Copy,
  Paste, Select all and Share, as far as they apply. Everything else, such as
  "Copy whole message" and the entries Android adds for installed apps, is
  behind "More" (更多).
- "More" turns the row into a list at the same place: 44 high rows aligned at
  the start, at most 280 wide and 6.5 rows high, which scrolls.
- Copy shows the "Copied" toast.

### PircSelectFormField

- `FormField<T>` wrapper around `PircSelectField` with `initialValue`,
  `validator`, `autovalidateMode`, `forceErrorText`, required check and
  helper/error text. `hint`, `requiredHint` and `requiredMessage` are
  app-supplied localized strings (no English fallback); `closeLabel` and
  barrier labels derive from `MaterialLocalizations` unless supplied.
- Reference: E10/D25 forms. Added states: validation error border/text,
  required hint, disabled, empty nullable option, cancel preserving form
  state. Golden samples in the gallery for both themes.

### PircSelectSheet

- Long-list single selection on `surface.layer` with `panel` top radius,
  `overlayPop` shadow, 36×5 handle, 20/600 title, close button, wrapping option rows
  and a Lucide check. Scrim uses `scrim`; safe area and keyboard inset lift
  and cap the sheet at 86 % of available height. Opens with the current option
  in view and keeps it visible when the viewport shrinks or resizes.
- Keyboard Up/Down/Home/End traversal skips disabled options; Enter selects
  once; Esc/Back/close/scrim cancel only the topmost overlay. Close/barrier
  labels default from `MaterialLocalizations`. When embedded in a Material
  `BottomSheet` whose theme already shows a drag handle, the shared handle is
  suppressed to avoid a duplicate.
- Similarities/differences vs `.c-sheet`: same handle, title hierarchy and
  surface; shared option rows are inset with rounded hover/focus instead of a
  full-width highlight or default ripple. Motion: full enter/exit slide+fade;
  reduced motion linear 150 ms fade; off instant.

### PircActionMenu

- Shared icon or custom-child trigger (44 minimum target) with token
  hover/pressed/focus states, themed tooltip, keyboard activation and focus
  restoration. Menu items reuse `PircSelectOption`: Lucide icon, selected
  check, disabled, danger (`status.danger`) and hairline divider.
- Same anchored placement, flipping, safe-area/keyboard/resize handling,
  selected-in-view and one-layer Esc/Back/scrim behavior as `PircSelectField`;
  narrow windows with more than 8 items reuse `PircSelectSheet`.
  `showPircActionMenu` also converts global anchor rectangles/points into the
  nearest navigator overlay's coordinates.
- Same guarded commit as the select field: stale/removed/disabled items or a
  disabled/removed trigger never dispatch; double activation during the exit
  animation is ignored; `onSelected` runs immediately before the exit
  animation finishes so follow-up actions (for example a confirmation sheet)
  start without waiting on motion. `PanelTabs` overflow uses this menu and
  keeps the selected tab's check.

### PircOptionRow

- Reusable option/action row used by the menu, sheet and action menu:
  48 minimum height, wrapping label and subtitle, optional icon or leading
  widget, trailing Lucide check when selected, danger foreground, shared
  disabled opacity, rounded inset hover/press fill and 1.5 px inner focus
  ring; button/selected/enabled/group semantics. `PircMenuDivider` is the
  shared hairline between rows.
