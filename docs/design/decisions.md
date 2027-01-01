# pirc design - Key decisions

2026-12-17. Current direction: **E (chat-style pots) + F (motion and pot
appearance)**. E builds on D's unified-conversation architecture and C's visual
language. F changes only how pots look and how the interface moves; it does not
change E's layout or flows. Where F conflicts with E, F wins.

Reading order: this document first, then `design-spec-F.md` (F specification) and
`design-spec-pots.md` (E specification); see C/D specifications for details.
Implementers of F also read `flutter-F.md`. Owner decision P72 and
`plans/app-ui-f.md` override older text in this directory.

---

## 0. F - Motion and pot appearance (newest; wins over E on conflict)

**Owner decisions P72 and `plans/app-ui-f.md` take priority.** F conveys state
through motion and expression with less text. The interface stays quiet; text is
kept for content, confirmed progress, risks needing a human decision and next
steps. The pot being interacted with is the motion focus.

### Pot appearance

- **Three appearance sources:** default creature body + two eyes; solid color with
  optional first letter; custom image clipped to a selected shape.
- **Pot settings pick only color and shape.** The creature always has two eyes and
  no mouth, long capsule eyes by default, automatic contrast and a natural rhythm.
  There is no editor for eye shape, eye color, motion style, parts, expression
  binding or per-item badges. Randomize changes only color and shape (a random
  shape keeps an internal stored seed). The F lab may show internal forms; do not
  copy them into settings as they are.
- **Appearance sources:** keep F's creature, solid color, and the existing image
  upload entry. Solid color keeps the simple first-letter display. Image offers
  only picking, composition correction and a shape mask. These entries add no
  adjustable parameters to the creature.
- **Shapes:** 12 basic shapes, 8 special shapes (flower pot, pudding, slime, ghost,
  sprout, apple, gummy, cat ears; most have a special small action), and random
  shape generated from a stored seed so every device matches. Every shape must
  keep eyes visible at 28 px and define eye placement/scale and badge anchor.
- **Outlines:** group stacking and badges use an outline following the actual body
  and parts (merged silhouette), not a shared round frame. Outward exposure
  roughly 2.4 px, colored as the surrounding background.
- **New pots:** use the new specification directly, assigned combinations without
  repetition (stagger colors, then shapes). Existing test data lacking an
  appearance gets the new default. There is no old-avatar conversion, per-item
  color mapping, dual-track compatibility, migration prompt, or dedicated flow to
  switch back. Do not clear conversations, permissions or other data for this.

### States, expressions and switching

- **Nine states:** idle, received, thinking, replying, working, waiting for you,
  done, paused, cannot work. All come from backend facts. Replying in this
  conversation and running work are separate facts.
- **Resolution:** filter by surface scope, pick one primary state by priority, then
  consider short expression. Pure function, unit-tested; display priority never
  changes backend state, permissions, unread counts or work results.
- **Expression library:** 15 internal forms. Default real-event expressions are
  only question = asks you and exclamation = failure needs handling; asleep and
  sweating are not used by default. Short expressions last 1-2 s; only latest valid
  one plays; repeated event plays once; unknown values ignored; history backfill
  never replays; expressions never decide success, payment, authorization or a tool
  trigger.
- **Allow pots to express themselves proactively: off by default.** Always off when
  unset, reset, or preference not finished loading. Applies only to current chat
  events received afterward; turning off removes proactive expressions immediately.
  It does not turn off real state, the question mark or failure prompts needing
  handling. There is no expression-binding editor in settings.
- **Eye switching:** eyes morph directly between 12-point closed paths over 320 ms
  with `eyeMorph`, no fade and no closing first; a mid-morph target change
  continues from current path. Dizzy spiral and symbols are separate overlays.
- **Bottom-right badge:** priority shut down > quota used up > waiting for you >
  typing > working > paused > group host. Show at most one. Defaults all off for
  creature (expressions already speak), all on for solid color and image. Group
  host is gold circle + white crown and only in groups. No per-badge editor.
- **Replaces E's "only two badges":** the old green working capsule and gray dot
  appear only in solid-color/image sources (or internal test surface), never as a
  second state system on top of the creature.
- **Working badge:** a gear in a green circle, still and without dots (P101).
- **Motion language:** breathing = running; three dots = replying in this
  conversation; float-up = new content; expand/collapse = details; push-in = next
  level; slider = switch; ring closing into check = completed successfully; short
  shake = invalid; dimmed and still = paused/unavailable; background flash once =
  needs attention. Never repeated flashing, glow, glass or decorative floating orbs.
- **Motion budget:** list low; current conversation high; group medium; profile
  high; settings low; off-screen/background stopped. Return shows latest state with
  no catch-up replay.
- **Reduced motion and off:** effective strength is lower of system and app
  selection (Follow system / Full / Reduced / Off). Reduced keeps necessary 150 ms
  linear fade; avatar flight, eye morph, handoff expand and completion icon go
  straight to end; loops stop in each state's static look; static three dots and
  full ring remain distinguishable. Off drops even the fade; no visual transitions,
  loops or per-character display run. System limits take priority. Screen readers
  get equivalent information; do not pile state text back onto screen.
- **Local interaction preferences:** motion effects; avatar movement (off by
  default, opt-in; an explicit saved choice persists); show
  replies character by character (off; displays already received content, never
  fakes streaming); allow proactive expressions (off); natural idle motion (on;
  only idle blinking and special small actions stop when off); haptic feedback (on,
  supported devices only, separate from visual motion). Appearance data is stored
  with the pot in the Gateway; local preferences stay on device.

### Motion in chat

- **DM enter:** avatar flies from list to header (preference on by default,
  skipped for reduced motion, off, no endpoints, or both columns visible), page
  pushes in over 300 ms, list retreats 26% with dark scrim 6% light / 30% dark;
  back 200 ms. Avatar flight 340 ms forward, 260 ms back.
- **Reply:** three dots mean only that this pot is replying in this conversation,
  from the moment it has the message until its answer, tool work included (P101).
  Show only after real reply state and 250 ms threshold (skip if real message
  arrives/cancelled earlier); never delay content for animation. "Stop this reply"
  in a DM, "Stop current work" in work, and "Pause pot" in management are three
  distinct actions and never stand in for one another.
- **Activity:** "what is happening now" appears only under DM header title with a
  real summary and 12 px spinner; list preview unchanged.
- **Whole message:** default reply replaces three dots in place, growing 0.9 -> 1
  from bottom-left and fading in over 250 ms. Character-by-character display is off
  by default, works only on already received content in grapheme batches with 150
  ms tail height adjustment, and can be revealed immediately by tapping blank text
  area.
- **Work cards and handoff:** work card expands in place over 300 ms; ring follows
  state. Handoff label appears under sender's message only after confirmed
  `handoff.confirmed`, with receiver avatar, name, work and ring; the prototype's
  700 ms is not a business state. Proposal/refusal/withdrawal stay on original
  card and never guess message association.
- **Progress ring:** one path, running arc 1 s per lap, after confirmed success
  finish current lap then close into check over 650 ms; result and controls update
  immediately. Non-success never passes through check; first-load completed,
  scroll-back and reduced motion show terminal directly.
- **Groups:** at most three 28 px avatars beside three dots, then `+N` (eight
  replying = three + `+5`), in stable join order by actual arrival; tap opens list
  reusing group member row and pirc sheet; `@everyone` keeps existing routing and
  visible scope. Only live speakers animate.
- **Tabs and buttons:** indicator block 60x32 slides 300 ms, icon bounce 420 ms,
  text 250 ms; new badge pops 400 ms, number rolls up 320 ms; tab content fades and
  shifts 16 over 250 ms. Buttons press 94-96%; send/stop icons morph (150 ms / 250
  ms). New rows float in over 300 ms.
- **Very long messages collapsed by default:** show readable beginning in place
  with explicit "Show full message" (`顯示完整訊息`); after expanding it becomes
  "Collapse" (`收合`). Full data, search and copy remain complete; actions and
  warnings stay outside collapsed area. Decision uses actual content width, font,
  scale and layout height; first-round plain text limit is smaller of 12 whole
  lines and 50% stable visible height, minimum 3 lines; rich blocks use same budget
  as whole blocks. Details in `design-spec-F.md` §3.7 and `plans/app-ui-f.md` §7.

### F backend and settings needs

- `thread.typing`: pot starts/ends replying in a thread, with reply/run ID, stage,
  version and expiry; separate from `pot.working`.
- `pot.activity`: short public summary bound to conversation and work/reply ID.
- `handoff.confirmed`: sender, receiver, work ID, source thread/message, confirmed
  version.
- `pot.expression`: optional whitelisted expression a pot attaches in chat.
- Appearance data stored with the pot in Gateway: source, swatch/shape IDs,
  required seed, image reference and crop parameters with explicit types and
  validation. Gateway stores permission-controlled original and 512x512 PNG
  thumbnail. Local preferences: motion effects, avatar movement,
  character-by-character, proactive expressions, natural idle, haptics.

---

## 1. Current direction: E - chat-style pots

### Layout

- **Tabs:** mobile bottom bar in order Chat, Work, Activity, Calendar.
  - Chat: only pots and groups.
  - Work: sessions grouped by project.
  - Activity: everything pots do.
- **Sidebar:** top-left menu opens it.
  - Content is host status only.
  - Bottom in order: Settings button, light/dark toggle, your avatar and name
    (opens user and usage).
  - Opening pushes the page aside rather than covering it, so no half-cut icons.
- **Work (sessions) has no avatar or folder icon.** Who coordinates is written as
  text: "From Tester" or "You".
- **Pot avatar bottom-right badges (superseded by F, see section 0):**
  - Green three-dot capsule (height 16) = working.
  - Gray dot = cannot work, including paused, quota used up, host or model
    unavailable.
  - No badge when able to work; archived pots do not appear in lists.
- **Conversation style:** pot conversations use bubbles plus avatars; work keeps
  D's document-style conversation.
- **Decision card:** no icon before title.

### Pots (contacts) and groups

- **Creating a pot has four steps; all settings are set at creation:**
  1. Appearance and personality: avatar, name, soul.
  2. Work content: summary, work instructions, responsibilities.
  3. What it can do:
     - Reach: answer only / observe and suggest / may start work.
     - What it can see.
     - Direct messages to other pots: send and receive separately, each all /
       selected / off, default on.
     - Work location, quota, simultaneous work limit.
     - Autonomy review: default follows reach (answer-only off, observe/work every
       2 days); once the user chooses an interval, changing reach does not
       overwrite it. An answer-only pot may enable it. (P61)
  4. Model:
     - Primary model plus ordered fallbacks.
     - Thinking level and "adjust automatically as needed".
     - Providers/models allowed when starting work, each "direct" or "ask first".
- **Personality and work instructions grant no permissions**.
- **Adjust thinking automatically as needed:** normally use configured level; raise
  or lower as needed **without asking**; record every adjustment in Activity with
  reason.
- **To use a stronger model, start a work, choose the model and talk to it.** Only
  allowed models are selectable.
- **"Ask first" approval screen has only three choices:** refuse, refuse with
  reason, allow this time.
- **Quota is always in money or tokens**, not "number of works". Simultaneous work
  limit is separate.
- **Groups:**
  - Name and avatar editable at creation and in settings; avatar defaults to member
    avatar.
  - With no `@`, host replies and assigns work; `@someone` is answered by them.
  - **Permissions are not merged by sharing a group**; when host hands work to
    another, they use only their own permissions.

### Handoff, pause, archive, delete

- **Pots can hand off at any time**, no removal needed. A handoff proposed by a pot
  needs your confirmation.
- **Handoff transfers only the task, not permissions**. If receiver lacks
  permission it is marked and scope shrinks; permissions are never automatically
  added.
- **Pause is only a hint:** lists which are paused and which continue; transfers
  nothing.
- **Archive (recoverable) or delete (delete personality, memory, settings):**
  - First decide item by item for responsibilities, tracking, coordinated works and
    group host succession.
  - Then list what becomes invalid and what is kept.
  - Order: hand off first, then revoke permissions.

### Transparency

- **Activity:** records pot-to-pot DMs, assignments, instructions sent into work,
  files read, thinking-level adjustments, fallback switches, proposed handoffs.
  **No channels you cannot see.**
- **Pot perspective:** read-only simulation of the chat list and conversation it
  sees; right side is messages it sent, including instructions into work. Cannot
  send as that identity.

### Settings and user

- **Settings pages:**
  - Account
  - AI: pots, model providers, your default model, memory
  - Notifications and permissions
  - General: language, appearance, text size, time zone, on app open, haptic
    feedback, motion effects, avatar movement, character-by-character replies,
    proactive expressions, natural idle motion
  - Data
  - About
- **Settings -> pots:**
  - Top is combined limits for all pots (monthly money, daily tokens), behavior
    when used up, activity retention days.
  - Below lists all pots; tapping opens full settings with the same four steps as
    creation.
  - **No global pots settings page.**
- **User and usage:**
  - Overview numbers.
  - Token activity: daily heat map, weekly, cumulative.
  - Who used how much and which models this month.
  - Edit name and avatar; sharing produces chart images only.

### Sizes

| Available width             | Layout                                                                                                                                                          |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| >= 1200 (desktop)           | Tab rail 72 + list 340 + content. Right column 400 opens when needed (works pots dispatched, group info, pot data). Conversation width 760; settings pages 720. |
| 900-1199 (landscape tablet) | Tab rail + list 320 + content; right-column content replaces middle column.                                                                                     |
| < 900 (portrait tablet)     | Tab rail + one pane: entering conversation replaces list, arrow back to list; info slides in from right at 440.                                                 |
| < 600 (phone)               | Bottom tab bar, single screen.                                                                                                                                  |

Switching layout preserves current conversation, scroll position, draft and right
pane content.

---

## 2. D - Unified conversations (architecture decisions retained)

E keeps the following; screens in `screenshots/D-*`:

- No split between chat and work; one conversation can have multiple tasks, task
  row at top. Composer can choose who receives the message.
- **Workspace:** host, primary folder, mounts. On switching or removing a mount:
  1. Preview first, then apply.
  2. Do not start work in new location before revoking old permissions finishes.
  3. Failure does not restore old permissions.
- **Leaving or deleting a project:** preview separately lists interrupted, deleted
  (owned), kept (only referenced), and still-independent permissions.
- **Files:** saved attachments and live file references separate; live references
  re-check current permission each time.
- **Calendar:**
  - Agent task execution target is "project + workspace"; if target is removed,
    pause and ask to re-choose; never silently switch location.
  - Missed runs require your permission to catch up.
- **Notification priority:** immediate / digest / silent.
- **"From pots" marker is always assigned by backend**, never imitated with text.

## 3. C - Web visual language decisions retained

E keeps the following; screens in `screenshots/C-*`:

- Visual:
  - Web-like radii, shadows, system fonts, Lucide line icons.
  - Primary color is deeper #4B6BA6; send button uses ink; blue only for selection,
    links and running states.
  - One separation per surface: raised uses shadow, grouped uses background tint,
    thin lines only for tables and list separators.
  - Dark mode uses lightness steps.
- Model and thinking level: one entry in composer opens a settings-style two-row
  panel.
- **Android large interactive notification:**
  - Options directly on notification, at most 3.
  - Tap opens app, refetches state, verifies still valid, then shows preselected
    answer; **never sends directly**.
  - Other states: handled on another device, expired, lock screen shows title only.
- **Bottom quick-reply window:** overlays other apps; buttons disabled until state
  confirmed.
- Work panels (files, Git, terminal, Tasks, memory, browser) and full-screen
  terminal reuse existing Android terminal list.
- State always uses text + symbol, not color alone; after disconnect never claim
  success or auto-resend.

---

## 4. Open items

- After restoring an archived pot, whether handed-off tasks should ask you before
  taking them back. Current design does not automatically take them back.
- Relationship between groups and projects: currently separate; a group can bind a
  project.
- Digest time, Do Not Disturb defaults, app sign-in method (from D).

The following were here before and were decided in the pirc 0.11.0 plan
(`plans/README.md`, 2026-11-24):

- On handoff, consents given to the original pot transfer to the receiver and
  permissions are re-checked before starting (P8).
- Pots may hand work directly to each other without the host when sender has
  dispatch right and receiver has execution right (P8).
- Each pot's memory is isolated from others (P8).
- `@everyone` is kept, user-only, with warning before sending that wakes every pot
  (P9).
- Work result updates are switched by the user, not automatic (C decision 3A, P1).

F has no open design decisions beyond `plans/app-ui-f.md`; its thresholds are
first-round implementation values and real-device tuning must update tokens, tests
and this documentation together.

## 5. Backend support needed (E and F; C/D needs in their specifications)

1. Multiple pot identities, each with personality, memory, responsibilities,
   authorization, quota and pause state. `plans/pots/design.md` phase 1 currently
   has one pot identity.
2. Groups: members, host, name and avatar, project binding, and message routing
   (host, `@someone`, everyone).
3. Pot-to-pot DMs and handoffs become logged events visible to the user; each pot
   has its own DM send/receive rules.
4. Activity log and "perspective" query, filterable by pot and paginated, with
   configurable retention days.
5. Handoff, archive, delete:
   - Versioned transfer.
   - Re-check permissions on takeover.
   - Hand off first, then revoke permissions.
6. Model settings: primary and fallback order, thinking level and automatic
   adjustment, models allowed to start work and "ask first" rule, one-time approval
   event.
7. Quota in money or tokens, per pot and combined; simultaneous works counted
   separately.
8. Usage statistics: daily tokens, cost, streak, distribution by source and model.
9. F reply/presence contract: `thread.typing` (with version, expiry, reply/run ID,
   trigger message ID and stages), `pot.activity`, `pot.expression`, and
   `handoff.confirmed`; explicit queryable stop-reply bound to DM, pot and reply ID.
   Hints only prompt reads and never serve as success receipts.
10. F appearance persistence with explicit types and validation: source, swatch ID,
    shape ID, required seed, image reference and crop parameters; store
    permission-controlled image original plus 512x512 PNG thumbnail with safe
    replacement/reclaim. Do not widen ordinary account/group swatch ranges.
