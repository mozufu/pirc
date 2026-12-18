# pirc design handoff

2026-12-17. Current direction: **E (chat-style pots) + F (motion and pot
appearance)**. E covers phone, tablet (landscape and portrait) and desktop, and
builds on D (unified conversation architecture) and C (web visual language,
interactive notifications, work panels). F changes only how pots look and how the
interface moves; it does not change layout or flows. Where F conflicts with E, F
wins.

**Owner decision P72 and [`plans/app-ui-f.md`](../../plans/app-ui-f.md) take
priority over all files in this directory.** The UI gate is in
[`plans/app-ui-consistency.md`](../../plans/app-ui-consistency.md). Every app
surface, including open dropdowns, pickers, menus and transient states, must match
pirc; unadapted framework defaults are not allowed.

## Start here

| File                  | Contents                                                                                                                                                                                                                            |
| --------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `decisions.md`        | **Key decisions**. Section 0 is F; sections 1-3 keep E, D and C decisions; open items and backend support needs                                                                                                                     |
| `design-spec-F.md`    | **F specification**: appearance sources, shapes, eyes, nine states, expressions, eye morphing, bottom-right badge, chat motion, image adjustment, motion language/budget, reduced motion, long-message collapse and owner overrides |
| `flutter-F.md`        | **Flutter implementation**: geometry algorithms and test vectors, exact state/transition values, component split, performance, tests and acceptance, prototype difference log                                                       |
| `design-spec-pots.md` | **E specification** (original reference document): information architecture, screens E1-E36, lists, creation/settings, model approval, handoff/removal, activity/perspective, usage, layout, new components                         |
| `design-rules.md`     | App interface rules (C, D A5b, E A7, F A6/A7/A8) and agent content presentation rules                                                                                                                                               |
| `components.md`       | Component list (C, D, E, F additions) with states, tokens and reference/difference notes                                                                                                                                            |

## Other files

| File                               | Contents                                                                                                                                                                                                   |
| ---------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `controls.md`                      | Shared theme/control legend: P0-2a–f primitives, `PircProgress`, reconnect banner, `PircTimePickerDialog`/`showPircTimePicker`, `PircTextSelectionToolbar`, tokens, differences and test/golden links      |
| `design-spec-D.md`                 | D (original reference): unified conversation, workspace switching, projects, leaving/deleting, file references, notification priority, calendar                                                            |
| `design-spec-C.md`                 | C (original reference): visuals, layout/back, input/keyboard, Android interactive notifications and quick-reply window, results container, work panels, states                                             |
| `tokens.json`                      | Semantic design tokens: E avatar colors, working colors, avatar/tab sizes, four layouts; F theme `motion` (times, curves, loops) and `pot` (palette, badge, outline, small-eye, crop/tab/avatar additions) |
| `data/pot-avatar.json`             | **F geometry data**: 20 shape paths and parts, eye positions, badge anchors, eye types/forms, state/expression mapping, symbols, badge priority                                                            |
| `brand/`                           | The app icon sources, `app-icon-dark.svg` (the default) and `app-icon-light.svg`; `apps/app/tool/generate_icons.py` renders every platform asset from them                                                |
| `videos/README.md`                 | Index of the five F reference recordings (MP4s are not committed)                                                                                                                                          |
| `screenshots/M8-overlay/README.md` | Quick-reply overlay emulator reference and differences from C 13-15/28                                                                                                                                     |

C, D and E specification documents are retained reference documents from the
earlier handoff and keep their original language and names. New F documents,
indexes and updates are in English. Original reference assets (prototype HTML/CSS/
JS, `data/pot-avatar.json`, screenshots) are preserved verbatim.

## Owner overrides to remember

- **Appearance picks only color and shape.** The creature always has two eyes and
  no mouth, long capsule eyes by default, automatic contrast and natural rhythm.
  There is no editor for eye shape, eye color, motion style, parts, expression
  binding or per-item badges. Randomize changes only color and shape. The F lab may
  show internal forms; do not copy them into settings.
- Appearance sources are F's creature, solid color (keeps simple first-letter
  display) and the existing image upload entry. Image offers only picking,
  composition correction and a shape mask.
- **No pre-release appearance migration:** new pots use the new spec directly;
  existing test data lacking an appearance gets the new default; there is no old
  avatar conversion, per-item color mapping, dual-track compatibility, migration
  prompt or switch-back flow. Do not clear conversations, permissions or other
  data.
- **Allow pots to express themselves proactively: off by default.** Always off
  when unset, reset or preference not finished loading. Applies only to short
  expressions a pot chooses itself for current chat events received afterward;
  turning it off removes proactive expressions immediately. It does not turn off
  real state, the question mark or failure prompts that need handling.
- **Very long messages are collapsed by default** with explicit "Show full
  message" (`顯示完整訊息`) / "Collapse" (`收合`); full data, search and copy are
  not truncated; actions and warnings always stay outside collapsed body.
- **Reply and work are distinct:** three dots mean only this pot is replying in
  that conversation; "Stop this reply" (`停止這次回覆`) in DM, "Stop current work"
  (`停止目前工作`) in work, and "Pause pot" (`暫停 pot`) in management must never
  stand in for one another.
- **Accessibility and motion:** follow system by default; reduced motion keeps
  necessary 150 ms linear fade; app also has full off; system limits take priority;
  screen readers get equivalent information without piling state text back onto the
  screen.
- AI-assisted implementation of missing states still follows the UI gate: record
  reference screen, components reused and states added (for example "Show full
  message" reuses the text action inside the bubble; `+N` list reuses group member
  row and pirc sheet; motion preference reuses E22 grouped settings). All new copy
  goes through Traditional Chinese / English l10n.

## Authority and conflict handling

1. P72 and the owner decision table in `plans/app-ui-f.md` §1 take priority.
   Existing permission, trust, approval, data-truthfulness and return contracts
   still apply. Example times in F prototypes never serve as backend events.
2. For F geometry and keyframes, `prototype/BotF.dc.html`, `pirc-f.css`,
   `PhoneF.dc.html`, `data/pot-avatar.json` and `tokens.json` are the reference.
   When values differ from `flutter-F.md`, check the prototype, record the
   difference (see `flutter-F.md` §10) and update spec, tokens and tests together.
3. New behaviour such as motion preference switching, proactive-expression
   boundaries, very long message collapsing, stop reply semantics and two-device
   appearance storage follows `plans/app-ui-f.md` and `design-spec-F.md`.
4. Layouts and interactions decided by E/C/D and unchanged by F still stand.
   Shared motion/feel fixes are tracked by
   [`plans/app-ui-consistency.md`](../../plans/app-ui-consistency.md) (3.1); do not
   duplicate a component or import a second copy of that work plan.
5. When no design image exists, record the reference screen, components reused and
   states to add before coding.

## Screenshots `screenshots/` (2x resolution)

F references added from the 2026-12-17 handoff (35 images):

| Folder              | Contents                                                                                                                                                                                           |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `F-手機` (17)       | DM flow (avatar flight, three dots, whole message, work card, ring closing into check), tabs, group multi-reply and handoff label, dark, solid color/image badges, character-by-character display  |
| `F-外觀實驗室` (10) | Three appearance modes, shapes (basic, special, random, outline comparison), eyes, nine states, expression library, expression switching, bottom-right badge, custom appearance, ten pots together |
| `F-圖片調整` (4)    | Default crop, zoom 2.1x + brightness +22 + drop mask, dragging with thirds lines, dark                                                                                                             |
| `F-動態語言` (4)    | Ten motions and ten meanings, timing and curves, motion budget per surface, full board                                                                                                             |

Existing E/C/D references remain (144 images):

| Folder                               | Contents                                                                                                                                          |
| ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| `E-手機`                             | E1-E36 and dark                                                                                                                                   |
| `E-平板橫向`, `E-平板直向`, `E-電腦` | Layout variants and dark                                                                                                                          |
| `C-通知`                             | Android interactive notification board: collapsed, expanded options, missed schedule, live progress, handled, expired, lock screen and open flows |
| `C-手機`                             | Interactive notification, quick-reply window (answerable/checking/handled), work panel, full-screen terminal, model panel                         |
| `C-平板`, `D-手機`, `D-平板`         | Corresponding direction screens                                                                                                                   |

Plus `screenshots/M8-overlay/` quick-reply overlay reference images documented by its
own README. Screenshots were generated from a simplified viewer; a few line wraps
or spacing may differ from the design canvas (for example terminal text wrap). The
design canvas/prototype takes precedence.

## Videos

The five reference recordings are indexed in [`videos/README.md`](videos/README.md)
with their expected handoff filenames and matching screens/prototypes. The MP4
files are intentionally not stored in git; compare Flutter recordings side by side
with the delivery copy and mark deliberate P72 differences.

## Prototype `prototype/`

- Open `prototype/index.html` to see links to every screen; F is at the top. Files
  run locally in a browser. Append `?dark=true` to a URL (or `&dark=true` if it
  already has query parameters) for dark mode.
- F sources brought in with their dependency closure:
  - Screens: `BotF.dc.html`, `BotsF.dc.html`, `MotionF.dc.html`, `PhoneF.dc.html`,
    `PhotoF.dc.html`.
  - Shared viewer: `support.js` and `dc-bundle.js` (local viewer bundle containing
    the BotF child component source so `file://` opens directly), CSS
    `pirc-c.css` + `pirc-f.css`, canvas metadata `canvas.json`, navigation
    `index.html`.
  - Style order: E screens load `pirc-c.css` -> `pirc-d.css` -> `pirc-e.css`; F
    screens load `pirc-c.css` -> `pirc-f.css`.
  - Eye morph in the prototype uses CSS `d` interpolation: use Chrome or Edge;
    Safari switches directly. This affects only the prototype, not Flutter.
- `support.js` is a simplified local viewer, not the design tool runtime; it
  preserves elements on redraw so F transitions and eye morphing play. Overview
  boards (`Phones*`, `Tablets*`, `Desktops*`) need the design canvas.
- `prototype/archive/` contains the first-round A/B direction. These prototypes are
  web simulations for comparing values and flows; they do not compile into the app.

## Data scope and storage location

Design reference data in this directory is documentation-only and grants no
runtime permission or access. It contains no secrets or personal paths, and
development/tests must not depend on a personal disk path.

| Data                           | Actual storage location                                                                                                                                                                        | Authorization scope                                                                                                                              |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| F geometry (`pot-avatar.json`) | `docs/design/data/pot-avatar.json`                                                                                                                                                             | Public repository reference data; generator input; no runtime write access                                                                       |
| Prototype closure              | `docs/design/prototype/`                                                                                                                                                                       | Reference only; opened locally in browser                                                                                                        |
| Reference images               | `docs/design/screenshots/` (F folders added; E/C/D retained)                                                                                                                                   | Reference only; do not delete or modify originals                                                                                                |
| Reference recordings           | External handoff delivery copy; index only at `docs/design/videos/README.md`                                                                                                                   | Not committed; documentation comparison only                                                                                                     |
| Pot appearance data            | Stored with the pot in the **Gateway** (source, swatch/shape IDs, required seed, image reference and crop parameters)                                                                          | Existing pot read/write authorization and owner readable scope; explicit types and validation; do not widen ordinary account/group swatch ranges |
| Pot appearance images          | Gateway permission-controlled storage: original plus 512x512 PNG thumbnail (thumbnail does not bake shape; clipped at display)                                                                 | Owner/permission checks; replacement/reclaim safe; cancel/failure/repeated save must not leak or delete shared image                             |
| Local interaction preferences  | Device-local in `apps/app/lib/src/preferences.dart` (motion effects, avatar movement, character-by-character replies, allow proactive expressions (off), natural idle motion, haptic feedback) | Device-local, not synced to Gateway                                                                                                              |

## Repository notes

- `.pirc/` is ignored by `.gitignore`. If design rules are needed by the
  `pirc-design` skill, the official source belongs in `skills/pirc-design/` and is
  synced from there.
- The earlier 11-23 handoff fixed two C/D issues already in `pirc-c.css` and
  `pirc-d.css`: a class collision between the tablet outer shell and work-panel tab
  (`.c-tab`) clipped the tablet to rounded corners and centered content vertically;
  the D sidebar now pushes the page aside instead of covering it, avoiding half-cut
  icons.

## When adding to this directory

- New authored repository text is English; keep original reference assets and
  their names intact.
- Do not hardcode color, duration or geometry values in app code. Edit
  `tokens.json` and `data/pot-avatar.json`, then run
  `packages/pirc_ui/tool/generate_tokens.dart` (do not hand-edit generated Dart).
- Keep screenshots and prototypes exact. Add new F images under the matching F
  folder and update the counts/index only when intentional.
- Use the design handoff as reference; do not reintroduce personal paths, OS junk
  or large recordings.
