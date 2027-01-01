# F - Motion and pot appearance: design specification

2026-12-17. F extends E (chat-style pots). It does not change E's layout or
navigation flows; it changes how pots look and how the interface moves.

**Owner decisions P72 and `plans/app-ui-f.md` take priority over older design text.**
Where this specification and the plan differ, the plan wins. Existing permission,
trust, approval, data-truthfulness and return contracts still apply. Example times
in the prototype are demo values and never serve as backend events.

Core idea: **state is conveyed by motion and expression, with less text.** The
interface stays quiet. Text is kept for content, confirmed progress, risks that
need a human decision, and next steps.

Reference files in this directory:

| What                                           | Where                                                                                                |
| ---------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| Interactive prototype                          | `prototype/index.html`, F section at the top                                                         |
| Motion reference recordings                    | [videos/README.md](videos/README.md) (index only; MP4 files stay outside git)                        |
| Static references                              | `screenshots/F-外觀實驗室`, `screenshots/F-動態語言`, `screenshots/F-手機`, `screenshots/F-圖片調整` |
| Exact shape, eye and expression data           | `data/pot-avatar.json`                                                                               |
| Times, curves and pot tokens                   | `tokens.json` (`motion`, `pot`)                                                                      |
| Flutter implementation, vectors and acceptance | `flutter-F.md`                                                                                       |
| Shared visual rules                            | `design-rules.md` A6, A7, A8                                                                         |

---

## 1. Pot appearance

### 1.1 Three appearance sources

Appearance is chosen in pot settings. **Settings picks only color and shape.**
The creature always has two eyes and no mouth, long capsule eyes by default,
automatic contrast and a natural rhythm. There is no editor for eye shape, eye
color, motion style, parts, expression binding or per-item badges. Randomizing
changes only color and shape (the stored seed for a random shape is an internal
part of that shape). The F lab in `prototype/BotsF.dc.html` may show internal forms
and controls for inspection; do not copy them into the settings page as they are.

| Source                 | Look                                         | How state is shown                      | Default badges |
| ---------------------- | -------------------------------------------- | --------------------------------------- | -------------- |
| **Creature** (default) | Shaped body with two eyes and no mouth       | Eyes and body motion, short expressions | All off        |
| **Solid color**        | One-color shape, optional first letter       | Bottom-right badge                      | All on         |
| **Custom image**       | Uploaded image clipped to the selected shape | Bottom-right badge                      | All on         |

- New pots use this specification directly. Existing test data that lacks an
  appearance gets the new default. There is no old-avatar conversion, per-item
  color mapping, dual-track compatibility, migration prompt or dedicated flow to
  switch back to the old version. Do not use this to clear conversations,
  permissions or other data.
- Solid color keeps E's five avatar colors and the simple first-letter display.
- Image offers only picking, composition correction and a shape mask. It adds no
  adjustable parameters to the creature.
- New pots are assigned combinations without repetition: stagger across the eight
  default colors first, then across shapes, then across internal eye types. Reuse
  combinations only after they are exhausted.

### 1.2 Shapes

- **12 basic shapes:** soft/blob, circle, rounded square, capsule, cloud, flower,
  cookie, four-point star, hexagon, triangle, drop, rhombus (exact IDs in
  `data/pot-avatar.json`: `blob`, `circle`, `round`, `pill`, `cloud`, `flower`,
  `scallop`, `star4`, `hexagon`, `triangle`, `drop`, `tilt`).
- **8 special shapes:** flower pot, pudding, slime, ghost, sprout, apple, gummy,
  cat ears (`pot`, `pudding`, `slime`, `ghost`, `sprout`, `apple`, `gummy`, `cat`).
  Except for the flower pot, each has a small special action (see 2.4).
- **Random shape:** each pot stores a seed so the same seed produces the same
  shape on every device. The shape stays inside the frame; eyes scale to the
  narrowest part. The editor offers "Shuffle" for a new random shape.
- Each shape defines its eye position and scale and its badge anchor. A shape is
  accepted only if the eyes are still visible at 28 px.

### 1.3 Color and contrast

- Default creature palette: eight muted colors (mist blue, sage, clay, lilac,
  sand, stone, apricot, ink). Solid color uses E's five avatar colors.
- Eye color is automatic by default: light eyes on dark bodies and dark eyes on
  light bodies. Stored colors are not changed. If a dark or grayscale color cannot
  be seen on a dark background, slightly adjust displayed brightness first and add
  a thin outline only if it is still hard to see.
- Avatar color represents identity only. It never represents state and is not used
  as a chart category color (A7.2).

### 1.4 Eyes

All states use two eyes. The long capsule is the default: two fully round capsule
ends, not a pointed ellipse. At sizes at or below 32 px, eyes are enlarged 1.3
times and limited by the narrowest point of the shape.

Internal forms used by states, expressions and the F lab include dot, short
capsule, long capsule, line and tilted head, plus expression forms (wide, bean,
tiny, flat, small, big, happy crescent, chevron, heart, star, ring and thin). They are not a
user setting. The geometry and 12-point paths are specified in `flutter-F.md`.

### 1.5 Outline

Group stacking and badges use an outline that follows the body and parts (leaves,
ears), not a shared round frame that cuts unrelated gaps in non-round shapes. The
outline is the merged body-and-parts silhouette, extends 2.4 px outward, and takes
the actual background color. It also moves with the body animation.

### 1.6 Natural rhythm

Natural rhythm is the default. An optional local preference **Natural idle motion**
is on; turning it off stops only idle blinking and the special small actions. The
F lab may show internal style speeds; they are not an appearance setting.
Animation randomness never changes the stored appearance seed.

---

## 2. States, expressions and switching

### 2.1 Nine states

State always comes from backend facts. The same pot can have several things going
on at once: filter by surface scope first, then choose **one** primary state by
priority, and consider the short expression last. Resolution is a pure,
unit-testable function. Display priority never changes backend state, permissions,
unread counts or work results.

| State           | Meaning                                                     | Motion                                                    | Reduced motion / static look |
| --------------- | ----------------------------------------------------------- | --------------------------------------------------------- | ---------------------------- |
| Idle            | Nothing active                                              | Occasional blink; staggered in lists                      | Eyes open, still             |
| Received        | A message reached the pot (only after backend confirmation) | Eyes enlarge, body hops once                              | Eyes enlarged, held          |
| Thinking        | Processing, no output yet                                   | Eyes squint and look around (fast moves, long dwells)     | Looking to one side          |
| Replying        | This conversation is being answered                         | Eyes rhythmically stretch, body bobs slightly             | Half-squinted eyes           |
| Working         | Work is running                                             | Breathing, eyes focused downward                          | Eyes downward                |
| Waiting for you | Needs your response or confirmation                         | Eyes look upward                                          | Eyes upward                  |
| Done            | Just completed                                              | Crescent eyes for 1.2 s, then resolve current state again | Crescent eyes held for 1.2 s |
| Paused          | You paused it                                               | Eyes closed (a line), still                               | Same                         |
| Cannot work     | Host offline, quota used up, etc.                           | Grayscale, eyes closed, still                             | Same                         |

- **Replying** and **Working** are separate. Replying means this thread's pot is
  producing a reply; working means a work is running. They require separate
  backend facts.
- Surface resolution:
  - List and profile: whole-pot facts in order cannot work -> paused -> waiting
    for you -> replying -> thinking -> received -> working -> just completed ->
    idle. Lists use the quiet version and never show another conversation's reply
    as this row's typing bubble.
  - DM header: apply global unavailable/paused first. Otherwise use only this
    thread's waiting-for-you, replying, thinking, received and related work.
    Waiting for approval elsewhere does not cover this reply.
  - Group: resolve per pot within the same thread. Only members taking part in
    this reply or handoff animate.
  - History and read-only views: static identity. No live state subscription and no
    expression. A deleted author keeps retained author data; do not open a profile
    page that does not exist.
  - Work card and handoff label: look only at the linked work ID and handoff ID.
    One item finishing does not change other works or tick the whole group.
- On expiry, clear the three dots and query state. On disconnect, stop loops and
  do not assert that the pot shut down. Never replay missed events.
- **State > behavior > personality.** A question triggers `?`. A failure that
  needs handling triggers `!`. System block, pending approval, refusal and error
  must not be covered by a personality expression. An expression never decides
  success, payment, authorization or a tool trigger.

### 2.2 Expression library

The 15 short expressions are: question, puzzled, taken aback (`hollow`: hollow
round eyes whose hole opens from the middle), eyes softly closed (`soft`: a thin
line curving down), exclamation, dizzy, bean eyes,
happy, wink, heart eyes, star eyes, asleep, strain, sweat, speechless (`meh`).
Each lasts 1-2 seconds and then returns to the state. They are internal forms;
there is no expression-binding editor in settings.

- Default real-event expressions are **question = asks you** and
  **exclamation = failure needs handling**. These are not turned off by the
  proactive-expression preference.
- Asleep and sweating are not used by default.
- **Allow pots to express themselves proactively** is a local preference and is
  **off by default**. Always off when unset, reset, or while the preference has not
  finished loading. It controls only short expressions a pot chooses itself during
  current chat events received afterward; turning it off removes proactive
  expressions immediately. It never turns off real state, the question mark or
  failure prompts that need handling.
- When several expressions arrive, only the latest valid one plays. A repeated
  event plays once. Unknown values are ignored. History backfill does not replay
  expressions. Short expressions and decorative motion are skipped by screen
  readers.

### 2.3 Switching: eyes morph directly

- The eyes belong to the body: every breath, hop, squash and tilt of the body
  moves them too, and their own movement comes on top.
- When state or expression changes, the eyes themselves morph between two
  12-point closed paths with the same direction and start point. Morph takes
  320 ms with the `eyeMorph` curve, interpolating from the current on-screen path
  (including mid-morph), without fading or closing first.
- Dizzy's spiral is not part of the 12-point path: it scales from 0.2 to 1 from
  the eye centers with the spring curve over 320 ms and rotates each spiral every
  1.1 s. The eyes themselves morph to tiny beneath it.
- Symbols such as `?`, `!`, `zz` and sweat drops are separate overlays. Symbols fade
  in over 150 ms; exclamation also pops.

### 2.4 Special-shape actions

Special actions play only at **idle**, on a visible large avatar, and not in the
quiet list mode. A received reaction is allowed outside idle. Seed time offsets so
pots do not move together, and stop all tickers/timers off-screen, in hidden tabs
and while the app is in the background.

| Shape      | Action                                                            |
| ---------- | ----------------------------------------------------------------- |
| Flower pot | None                                                              |
| Pudding    | Occasional jiggle; stronger shake when received                   |
| Slime      | A low, wide dome with a small highlight; occasional squash and bounce back |
| Ghost      | Slow up-and-down float                                            |
| Sprout     | Leaves sway; leaves perk up when received                         |
| Apple      | Leaf sways gently                                                 |
| Gummy      | Slow side-to-side twist                                           |
| Cat ears   | Right ear twitches twice occasionally; ears perk up when received |

Seam safety for parts (cat ears, sprout and apple leaves): roots must be hidden
inside the body so no gap appears at maximum rotation; use the merged silhouette
for the outline. The prototype's keyframes are the reference (`-16deg` and
`-10deg` for cat ears in `pirc-f.css` and `data/pot-avatar.json`). Earlier rule
text capped rotation at 12 degrees; `flutter-F.md` records this difference and
requires seam-free rendering at the prototype keyframes. If a smaller cap is
needed, update tokens, tests, the difference record and this specification
together. Never animate parts below 28 px.

### 2.5 Bottom-right badge

- **Priority, showing at most one:** shut down (off) > quota used up (quota) >
  waiting for you (waiting) > typing (typing) > working (working) > paused (paused)
  > group host (lead).
- Defaults: creature appearance all off (expressions already show state); solid
  color and image all on. There is no per-badge editor in settings.
- The group host badge is a gold circle with a white crown and appears only in a
  group.
- Size is 34% of avatar size (minimum 14 px). Typing is a capsule 1.55 times
  wider; working is a gear without dots, as dots mean a reply. Rings are 2 px in the surrounding background color. Center on
  the shape's badge anchor.
- This replaces E's "only two badges" rule. The old green working capsule and gray
  dot appear only in solid-color/image sources (or for an internal test surface),
  never together with the creature's eyes/expression as two state systems.
- Badge light and dark colors come from tokens.

---

## 3. Motion in chat

### 3.1 Motion preferences

Local interaction preferences are stored on the device in
`apps/app/lib/src/preferences.dart` and edited in grouped settings rows with a
selected check and shared switches.

| Setting                             | Default and boundary                                                                                                                                                                           |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Motion effects                      | Follow system / Full / Reduced / Off. Effective strength is the lower of what the system allows and what the app selects. When off, no visual transitions, loops or per-character display run. |
| Avatar movement                     | Off by default and can be turned on in Settings. An explicit saved choice persists. Skipped for reduced motion, motion off, no visible start or end point, or both columns visible at once. |
| Show replies character by character | Off. Displays content already received; never fakes streaming or blocks the next step.                                                                                                         |
| Allow pots to express proactively   | **Off.** Applies only to current chat events received afterward. Turning it off removes proactive expressions immediately.                                                                     |
| Natural idle motion                 | On. Turning it off stops only idle blinking and special small actions.                                                                                                                         |
| Haptic feedback                     | On. Only on devices where the system supports and allows it. Separate from visual motion.                                                                                                      |

### 3.2 DM flow

1. **Enter:** the avatar flies from the list position to the DM header (340 ms
   enter, 260 ms back, linear rect interpolation). The new page pushes in from the
   right over 300 ms (`enter`); the list recedes 26% and darkens (black scrim 6% in
   light, 30% in dark). Back takes 200 ms (`exit`). Avatar movement is off by
   default and can be turned on; an explicit saved choice persists. Reduced
   motion always skips the flight.
2. **Send:** the send button shrinks to 0.94 over 150 ms and the background changes
   over 250 ms. A confirmed own message enters from the bottom (translate 18 -> 0,
   scale 0.98 -> 1, fade in, 300 ms `enter`). The arrow moves up, shrinks and fades
   over 150 ms while the stop icon rotates in over 250 ms when the reply can be
   stopped. Only one semantic and one hit area remain. A failed send never pretends
   to be delivered.
3. **Reply state:** after a real reply state for this thread is received, the
   three-dot threshold is 250 ms. If the real message arrives, or the reply is
   cancelled or invalidated within that threshold, skip the three dots. Never
   delay content for an animation. The ordinary 300 ms loading threshold is
   separate. The timer is bound to the reply ID and cleaned up on page switch and
   end. The three dots mean only that this pot is replying in this conversation,
   from the moment it has the message (P101).
   "Stop this reply" (`停止這次回覆`) in a DM, "Stop current work"
   (`停止目前工作`) in work, and "Pause pot" (`暫停 pot`) in management are three
   different things.
4. **What is happening now:** only in an already open DM header, and only with a
   real summary, show one row with a 12 px spinner and the summary (height 16 at
   normal font, may grow with large text). A summary change replaces it locally.
   Do not add persistent "is replying" text and do not replace the list preview.
5. **Reply:** by default the whole reply replaces the three-dot bubble in place,
   growing 0.9 -> 1 from bottom-left origin and fading in over 250 ms. A fast reply
   with no three dots also appears in place. A normal message joins smoothly in
   height. For a very long message only the collapsed preview fades in. A new
   message is readable and copyable without waiting for the animation.
6. **Character by character:** when enabled, show content already received in
   batches by grapheme cluster with 150 ms tail height adjustment. Tapping a blank
   area of the displaying text shows received content immediately and still obeys
   long-text collapse. Links, selection, long press and "Show full message"
   (`顯示完整訊息`) take priority. Tables, code and images appear as whole blocks.
   Do not re-lay out the whole history per character. Screen readers announce once
   and never character by character.

### 3.3 Reply lifecycle and stop contract

- `thread.typing`: thread within the owner's readable scope, pot, reply/run ID,
  trigger message ID, stage, increasing version and expiry. Distinguishes truly
  received, thinking, started output, ended, refused, failed and cancelled. The
  three dots appear once the pot has the message (P101). One round may produce several
  messages.
- `pot.activity`: short public summary bound to conversation and work/reply ID,
  with version and validity period. Never exposes internal reasoning or another
  conversation's content. If absent, do not guess.
- `pot.expression`: optional whitelisted value linked to chat reply, author and
  event ID. It has no behavior capability, is not played when the preference is
  off, and history backfill never replays it.
- `handoff.confirmed`: handoff ID, source thread and message, sender, receiver,
  work ID and confirmed version. Proposal, refusal, withdrawal and completion stay
  separate.
- Stop this reply (`停止這次回覆`): explicitly names the current DM, pot and reply
  ID; checks ownership, permission, state and version; result can be queried
  repeatedly; a repeated stop or expired request never affects the next round.
- On first entry, reconnect and foreground return, read the current snapshot and
  version first, then apply newer state. Ignore duplicate, expired, older and other
  account events. A long reply renews validity. On expiry clear the three dots and
  query state; never show a false failure.
- `woken` is wake-up information only. `refused` keeps the reason for each one.
  "Received" does not play without proof. Without the capability, show only the
  existing messages and real work state and hide stop-reply. Never use a fixed delay
  to simulate received, thinking, done or handoff success.
- In a DM, stop is offered only for a cancellable reply of this round. After it is
  pressed, lock that round, show stopping and wait for host confirmation. If finish
  and cancel race, latest terminal state wins. Delivered messages stay; unsent
  drafts stay. If the response is lost, query state only and do not resend. When it
  cannot abort precisely, do not fall back to pausing the pot or stopping
  background work, other threads or other group members.

### 3.4 Groups and handoff

- Together replying: beside the same three-dot bubble show at most three 28 px
  avatars stacked along their shapes. Additional members show as `+N`. Tapping
  opens a list of members currently replying in stable join order; focus stays
  when members change. Eight replying at once shows three plus `+5`. Order is actual
  message arrival order, not avatar sorting.
- Aggregate valid reply IDs by thread + pot. First join pops in over 360 ms
  (`spring`). Removal happens only when the last round ends, with 200 ms to fill
  the gap. The same pot sending repeatedly does not bounce repeatedly. A pot only
  woken, refused or working does not join. While someone else is still replying,
  keep the three dots; remove only when the last one finishes. `@everyone` keeps
  existing routing and visible scope.
- Handoff: do not insert a separate card or split the conversation. Only a
  confirmed `handoff.confirmed` expands a label under the sender's message (arrow,
  20 px receiver avatar, name, work, state) with height and fade over 300 ms. The
  result below updates in place. The receiver briefly shows "received"; only if
  already working does it continue into breathing. The prototype's 700 ms is not a
  business state. A handoff proposal, risk or approval stays on its original card.
  If there is no reliable message association, keep the original record and never
  guess the most recent message; backfill merges by handoff ID without duplicate
  cards or replay.

### 3.5 Work cards, progress ring and results

- Work cards expand in place (height and fade over 300 ms, `enter`) without
  jumping. The spinner follows work state.
- `ProgressRing` is one path: a circle arc (24 grid, center 12,12 radius 9) and a
  check extension (to (10,17) then (19,7)). While running, a 14-unit arc travels
  one lap per second and wraps across the seam, never extending onto the check.
- After confirmed success, finish the current lap, then close the current arc into
  the check over 650 ms along the combined path (start 0 -> 56.55, length
  14 -> 22.05). Color changes from accent to success over 250 ms. The result and
  control state update immediately and do not wait for the icon.
- A first load already complete, scrolling back, and reduced motion show the
  terminal state directly without replay. A non-success path never passes through
  the check. Completion only shows briefly when no higher-priority behavior is
  active, then current state resolves again.
- Real results keep the plan's UX-07 distinction: completed successfully; run
  ended with failures/partial completion (neutral completion plus prominent actual
  breakdown, never only a green check); run failed (stop ring, error symbol, reason
  and available entry); stopping/cancelled (waiting until host confirms, then abort
  icon); needs approval/answer (waiting symbol and actionable card); result unknown
  (static pending-confirmation symbol and query entry, never resend automatically).
  Different works and rounds use independent identities; no cross-work ticking.

### 3.6 Tabs, buttons and content

- **Bottom tabs / rail:** selection uses icon and label color, with a heavier
  selected label on the bottom bar. No filled background or sliding marker.
  The selected icon bounces 1 -> 1.14 -> 1 over 420 ms (`spring`); label color
  transitions over 250 ms.
- **Badge:** a new badge pops 0.4 -> 1.12 -> 1 over 400 ms (`spring`); a number
  change rolls up from 70% below over 320 ms (`enter`). Badges follow real counts
  and do not replay for every progress event.
- **Tab content:** old content fades and shifts 16 locally opposite the direction;
  new content fades in, 250 ms. Fast reversal finishes toward latest target. Do not
  rebuild hidden tabs or stack route transitions.
- **Buttons:** press shrinks to 94-96% over 150 ms `fast`; send/stop icons morph as
  above; background color changes 250 ms.
- **Lists and new rows:** new content floats up from below over 300 ms; do not
  replay for initial history, backfill or scroll back. Work list rows show a
  running ring, complete into a check once, and use a warning pause icon for items
  waiting on you.

### 3.7 Very long messages

Very long messages are collapsed by default with an explicit action.

- Show a readable beginning at the original position, with **Show full message**
  (`顯示完整訊息`) and a down arrow. Expanding shows the full text in place and
  changes the action to **Collapse** (`收合`) with an up arrow. No whole-page jump,
  no gradient covering the last line, no guessable-only tap target.
- Applies to DMs, groups, own and pot messages, read-only views and work
  conversation documents (body layer, no chat bubble). Reuses the text action
  inside the bubble.
- Decide by actual content width, font, font scale and layout height, not character
  count. First-round plain-text limit: 12 whole visual lines and 50% of stable
  visible conversation height, whichever is smaller, keeping at least 3 lines.
  Preview ends on a whole line. No control when content does not exceed the limit.
  Keyboard, banners and toasts do not change the stable height baseline.
- Code, tables, images and multi-paragraph documents are presented as whole blocks
  with the same height budget; if the first block is already too tall, show a
  bounded block preview and full-text entry. Whole content, search and copy are
  never truncated. Actions and warnings (author, time, trust mark, handoff label,
  attachments, work summary, errors, confirm/refuse, approval deadline, stop/check
  state, approval content/risk scope/required reasons) stay outside the collapsed
  area.
- Record expand/collapse intent by stable ID (`threadId + message.id`, or
  `sessionId + message.id` for work), not list index. Loading older pages,
  recycling, reconnecting, rotating and column changes keep the choice; account
  switch clears it. Recompute overflow on width/font scale change, but do not
  auto-fold a manually expanded message.
- Reverse list: record visible message and offset before height change. On expand
  pin the message start or first visible line, not the end. On collapse from the
  bottom keep preview and action visible. Short distance uses `standard`; a
  cross-screen change only fades locally. Screen reader reports expanded/collapsed
  and focus; hidden part cannot take focus.
- While a long reply is being received, stop at preview the first time it crosses
  the threshold, then update data only. Do not force collapse if already expanded
  or selection active. Tapping full text shows all received content immediately,
  still obeying collapse. Only a reader following the bottom follows new messages;
  while scrolled up show a small jump-to-new-message entry without stealing
  position or wrongly marking read.
- "Copy whole message" (`複製整則`) and share get the complete original; partial
  selection copies only selection. Search covers collapsed text; jumping to a hit
  expands locally first then positions. Clean up hidden selection handles when
  collapsed.
- Measure plain text only up to limit plus one line; build documents lazily by
  block, never lay out whole text then crop or build two full copies. Invalidate
  cache by content version, available width, font and scale. Test 2,000 characters,
  long URLs, Traditional Chinese/English, emoji, code, tables, deferred images,
  consecutive messages and large font.

---

## 4. Custom image adjustment

After picking an image, open "Adjust image".

- **Layout (390 phone):** top bar cancel, "Adjust image", done; crop area 360 high
  with background `#18191C`; six shape mask choices; zoom and brightness sliders;
  preview row at 88, 48 with badge, 28 and dark 48; footer reset and change image.
- **Crop area:** 280x280 mask horizontally centered, top 40 in crop area. Dark mask
  (`rgba(10,11,13,0.62)`) outside the shape path (100-grid scaled 2.8 plus
  translation); 1.6 px white border around shape; while dragging show thirds lines
  (white 55%, fade 250 ms).
- **Gestures:** drag moves; two-finger pinch zooms around midpoint; desktop wheel
  steps x1.06 / /1.06 around crop center; zoom range 1-3 times covering scale. Image
  always covers the mask (clamp all edges). Initial scale is cover x1.35 with image
  point (68%, 60%) centered; production may auto-detect subject, otherwise center.
  Formula for zoom about point: new position = center - (center - old position) \*
  newScale / oldScale.
- **Brightness:** -50 to +50 maps to k = 1 + value/100 (CSS `brightness()`), applied
  with a color matrix to RGB, alpha unchanged. Reset, change image, cancel and
  done. Cancel writes nothing; done commits once.
- **Output and storage:** store permission-controlled original plus relative crop
  center (0-1), scale, brightness and shape mask; also generate a 512x512 PNG
  thumbnail without baking in the shape (clip at display time so changing shape
  needs no re-upload). Previews share the formal painter. Two devices with the same
  parameters show the same composition. Cancel, read failure, removal and repeated
  saves must not leak or wrongly delete a shared image.

---

## 5. Motion language, budget and reduced motion

### 5.1 Motion meaning

Every motion means one thing only.

| Motion                    | Meaning                       |
| ------------------------- | ----------------------------- |
| Breathing                 | Running                       |
| Three dots bouncing       | Replying in this conversation |
| Float up from below       | New content                   |
| Expand/collapse           | Details                       |
| Horizontal push-in        | Next level                    |
| Slider block moving       | Switch                        |
| Ring closing into a check | Completed successfully        |
| Short shake               | Invalid or rejected           |
| Dimmed and still          | Paused or cannot work         |
| Background flashes once   | Needs your attention          |

Never use repeated flashing, glow, glass or decorative floating orbs to draw
attention.

### 5.2 Motion budget by surface

| Surface                 | Budget | Moves                                                                                                                | Does not move                                                                                 |
| ----------------------- | ------ | -------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| Chat list               | Low    | Working pots breathe; others blink staggered (idle intervals 4-9 s, very low double-blink chance); new row floats in | Waiting/replying only change static expression; no special actions; preview text is not typed |
| Current conversation    | High   | Header pot full expressions; activity row; send -> dots -> whole message -> work card -> ring check                  | Old messages do not replay; scrolled up shows "new messages" entry                            |
| Group                   | Medium | Replying members stack beside dots; confirmed handoff label grows and receiver reacts; label ring follows work       | Non-speaking members stay still; only live speaker animates                                   |
| Pot profile             | High   | Large expressions, live appearance preview, avatar flight                                                            | Stats float in only on first appearance                                                       |
| Work list               | Low    | Running ring, completion check once, new work floats in                                                              | List itself and filter row                                                                    |
| Settings                | Low    | Switch slide, press feedback, expansion                                                                              | No loops                                                                                      |
| Off-screen / background | Stop   | None                                                                                                                 | Stop tickers and timers, wake directly into latest state without catch-up replay              |

Special actions play only on a visible large avatar at idle; the flower pot has
none. Pudding, sprout and cat ears may react once when a message is received. In
lists keep only work breathing and staggered blinking; history avatars are still.

### 5.3 Reduced motion and full off

- Effective preference follows system by default; system reduced-motion limits
  take priority over app selection. App options: Follow system / Full / Reduced /
  Off. Reduced motion keeps a necessary 150 ms linear fade.
- Push-in, float-up and bubble growth only fade over 150 ms (no offset or scale).
  Avatar flight, eye morph, handoff label expansion and completion icon go straight
  to the end state. Loops stop in the static look of each state; static three dots,
  full ring and each state's static eye shape remain distinguishable.
- When fully off, even the fade is dropped: no visual transitions, loops or
  per-character display. Gesture results, sending and data updates never depend on
  an animation ending. Switching preference midway, returning to foreground and
  coming back from off-screen show latest facts without replay.

---

## 6. Do not do

- Do not add a mouth, act cute or interrupt messages. Expressions stay restrained.
- Do not use gradients, glass, glow or floating AI orbs.
- Do not use two motions for one meaning or motion with no meaning.
- Do not invent state; it always comes from backend facts.
- Do not keep two state systems: the creature uses eyes/expressions; do not also
  stack the old green working badge unless it is a solid/image source.
- Do not expose internal F lab controls (eye shape, eye color, motion style, parts,
  expression binding, per-badge switches) as pot settings.
- Do not use default framework dropdowns, opened lists, menus, pickers, overlays or
  other unadapted controls; apply the pirc UI gate and shared components to every
  open state.

---

## 7. Backend, settings and data scope

- `thread.typing`: per-thread reply lifecycle with versions and expiry, separate
  from `pot.working`.
- `pot.activity`: one-line public status for DM header.
- `handoff.confirmed`: sender, receiver, work ID, source thread and message,
  confirmed version.
- `pot.expression`: optional whitelisted expression from a pot, chat only.
- Appearance data stored with the pot in the Gateway: source, swatch/shape IDs,
  seed, image reference and crop parameters with explicit types and validation.
  Gateway storage keeps the permission-controlled original and 512x512 PNG
  thumbnail; reads follow existing pot authorization and readable scope. Do not
  widen ordinary account/group swatch ranges.
- Local interaction preferences stored on device: motion effects, avatar movement,
  character-by-character replies, allow proactive expressions (off), natural idle
  motion, haptic feedback.
- All new copy goes through Traditional Chinese / English l10n; design-reference
  screenshots and prototype assets keep original references unchanged.
