# 3.2 | Pot appearance, chat motion and interaction feel

[M13](polish.md) · [P72](README.md) · [3.1 Shared UI plan](app-ui-consistency.md) · [Whole-app style acceptance](app-ui-consistency.md#ui-gate) · [Client](client.md) · [pots](pots.md)

**2026-12-19 | G1, G2, stage 2b and stage 3b owner-accepted.** The owner checked stage 3b on a device on 2026-12-19 (owner-attested). The owner accepted the stage 2b and G2 look and feel on 2026-12-18 (owner-attested; merged in `02fdfce1`), and the performance fixes followed in `cfd44724`. Decisions confirmed 2026-12-17. G1 acceptance is owner-attested; device details and recording were not provided. E decides layout and flow. F adds appearance, motion and feedback. State is conveyed by motion and expression. Text is kept for content, confirmed progress, risks that need a human decision, and next steps. The interface stays quiet. The pot that is being interacted with is the motion focus.

## 1. Read first: decisions and overrides

| Item                                                             | Implementation rule                                                                                                                                                                                                                                                                                                                                                 |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Any UI change**                                                | **Even when the design draft lacks a page, lacks a state, or draws only the collapsed look, the pirc style must be continued. Never use a default component whose appearance has not been adapted.** Every item passes the [UI gate](app-ui-consistency.md#ui-gate), especially the dropdown itself, the opened list, and any overlay opened again from the list.   |
| **Pot appearance picks only color and shape**                    | The creature always has two eyes and no mouth, long capsule eyes by default, automatic contrast and a natural rhythm. There is no editor for eye shape, eye color, motion style, parts, expression binding or per-item badges. Randomize also changes only color and shape. The F lab may show internal forms. Do not copy them into the settings page as they are. |
| Appearance sources                                               | Keep F's creature, the solid color, and the existing image upload entry. Solid color keeps the simple first-letter display. Image offers only picking, composition correction and a shape mask. These entries add no adjustable parameters to the creature.                                                                                                         |
| Not yet officially released                                      | New pots use the new spec directly. Existing test data that lacks an appearance gets the new default. There is no old-avatar conversion, per-item color mapping, dual-track compatibility, migration prompt, or dedicated flow to switch back to the old version. Do not use this to clear conversations, permissions or other data.                                |
| **Allow pots to express themselves proactively: off by default** | Always off when unset, reset, or when the preference has not finished loading. It controls only the short expressions a pot chooses itself. It does not turn off real state, the question mark, or failure prompts that need handling.                                                                                                                              |
| **Very long messages are collapsed by default**                  | Show a readable beginning at the original position, with "Show full message" (顯示完整訊息). After expanding, it can be "Collapse" (收合). Full data, search and copy are not truncated. Actions and warnings are always outside the collapsed area. See §7.                                                                                                        |
| Reply and work                                                   | The three dots mean only that a pot is replying in that conversation. "Stop this reply" (停止這次回覆) in a DM, "Stop current work" (停止目前工作) in work, and "Pause pot" (暫停 pot) in management are three different things. They must not stand in for one another.                                                                                            |
| Accessibility                                                    | Follow the system by default. Reduced motion keeps the necessary 150ms linear fade. There is also a full off. System reduced-motion limits take priority. Screen readers get equivalent information. Do not pile state text back onto the screen.                                                                                                                   |

### Design basis and conflict handling

The delivery source is `../pirc-design-handoff/` (2026-12-17), which sits beside the repository. Before implementation, bring the necessary basis into `docs/design/`, so that development and tests do not depend on a personal disk. The current [design directory](../docs/design/README.md) is still the E baseline.

1. The user decision P72 and the table above take priority. Existing permission, trust, approval, data-truthfulness and return contracts still apply. Example times in F cannot serve as backend events.
2. For F geometry and keyframes, see `prototype/BotF.dc.html`, `pirc-f.css`, `PhoneF.dc.html`, `data/pot-avatar.json` and `tokens.json`. When values differ from `flutter-F.md`, check against the prototype, record the difference, and fix the spec, tokens and tests together. New behavior such as motion changes and collapsing follows this plan.
3. `design-spec-F.md`, `flutter-F.md`, `decisions.md` §0 and `design-rules.md` A6/A8 supplement F. Layouts and interactions that E/C/D decided and that were not changed still stand. The shared work in `flutter-feel-fixes.md` is taken by 3.1. Implement the same component only once.
4. When there is no design image, first record the reference screen, the components reused, and the states that need to be added. For example, "Show full message" (顯示完整訊息) reuses the text action inside the bubble. The `+N` list reuses the group member row and the pirc sheet. The motion preference reuses the E22 grouped settings. All new copy goes through Traditional Chinese / English l10n.

## 2. Merged execution order

Each row is a work package that can be split. **Each problem that can be accepted on its own gets one commit.** Shared items are changed at the places named in 3.1. This section lists the dependencies and the added acceptance. Except for confirmed product requirements, the thresholds below are first-round implementation values. Real-device tuning must update tokens, tests and the difference record together.

| Stage | Work and dependencies                                                                                                                                                                                                         | Completion condition                                                                                                                                                                                                                                                                                                                                 |
| ----- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0     | Bring in F sources, update rules, P0-1 generator and preference model                                                                                                                                                         | A clean checkout can rebuild. Value and vector tests pass                                                                                                                                                                                                                                                                                            |
| 1     | P0-2a–g shared styles, menus and pickers, existing pairing surface restyle ([§11.2](#112-stage-split-and-dependencies)), P0-3 connection prompt                                                                               | Light and dark expanded states reviewed against the design. Existing pairing surface passes the UI gate and P0-2d (v1 + optional v2 states; no new welcome routing yet). Reconnect keeps the draft, panels and reading position                                                                                                                      |
| 2     | P1-1 routing, back and avatar anchor → G1 owner-accepted 2026-12-18 → P1-2 right column → P1-3 sidebar (**implemented; pending final acceptance**)                                                                            | G1 accepted by owner on 2026-12-18 (owner-attested; device details and recording not provided). P1-2 and P1-3 are implemented pending final acceptance; emulators and golden tests still do not substitute for later on-device checks                                                                                                                |
| 2b    | First-run onboarding: welcome, first-launch routing, coherent pairing flow, preferences sheet and first-usable Chat empty state (G1 passed; owner-accepted 2026-12-18, [§11](#11-first-run-onboarding-and-first-usable-chat)) | §11.4 acceptance: welcome only on first native launch, re-pair direct, deep links skip intro, real-status pairing success, empty Chat opens the existing new-pot flow; light/dark/locale/keyboard/resize tests and goldens pass; no protocol/capability/backend-storage change; Web has no native gate. Owner review passed on 2026-12-18 (see §11). |
| 3     | F-01–03, 05 drawing and state resolution, first wired to controllable fake data (**G2 owner-accepted 2026-12-18**)                                                                                                            | Four layouts, light and dark, small sizes and intermediate frames. Real list / DM / group prototypes reviewed at G2.                                                                                                                                                                                                                                 |
| 3b    | First-run F avatar illustration and semantic motion, connected only after stage 3/G2 ([§11.1](#111-approved-flow-and-boundaries))                                                                                             | Idle blink only (never breathing); thinking/awaiting/success/failed follow real pairing states; reduced/off static; no extra tickers or permission prompts; tests and goldens pass                                                                                                                                                                   |
| 4     | F-04 appearance editing, image and Gateway storage                                                                                                                                                                            | Two devices read back the same. Cancel, failure and conflict do not overwrite the saved appearance                                                                                                                                                                                                                                                   |
| 5     | Reply state, expression, work and handoff association, stop contract                                                                                                                                                          | Gateway → Dart → fake connection end-to-end scenarios. Empty data, out-of-order, reconnect, refusal and cancel                                                                                                                                                                                                                                       |
| 6     | F-06–09 DM, long text, group, avatar movement                                                                                                                                                                                 | Three dots to message, collapse to full text, and a gesture cancel does not interrupt reading. Real-device feel, G3                                                                                                                                                                                                                                  |
| 7     | Work cards, handoff, UX-07 complete / failed / cancelled / unknown, UX-03 tab content transitions                                                                                                                             | Works do not interfere with each other. Real results and allowed actions are correct. Switching tabs preserves each tab's state                                                                                                                                                                                                                      |
| 8     | UX-01, 02, 04 input, keyboard, haptics, long press / right-click                                                                                                                                                              | Input method, draft, selection, attachments, focus and feedback counts are correct                                                                                                                                                                                                                                                                   |
| 9     | P2-1–4 shared migration, UX-03 search filter, tab controls and badges                                                                                                                                                         | Audit unadapted controls, duplicate prompts and replays. Acceptance of open states across the whole screen                                                                                                                                                                                                                                           |
| 10    | UX-06 work hierarchy, P3 font size / loading / long list / streaming                                                                                                                                                          | Regression of permission and control semantics. Measure the before/after difference                                                                                                                                                                                                                                                                  |
| 11    | UX-05 cross-layout final acceptance, recording comparison, performance and battery, G4                                                                                                                                        | §10 has evidence for every item. Untested items are listed as pending                                                                                                                                                                                                                                                                                |

The UX-05 layout rules apply from stage 0. When a shared control is created, apply the formal style at once. Do not place a default control first and fix it in stage 9. G1 follows the gesture, back, rotation, recording and failure-fix conditions of [3.1 P1-1](app-ui-consistency.md).

## 3. Shared motion and preferences

- [x] Align the F documents, the necessary prototypes and their dependencies, the geometry, the representative images and the index of the five recordings with `docs/design/`. Update the README, decisions, rules and component examples. When merging tokens, compare key by key and keep the existing E calls. Add `motion`, `pot`, light and dark badge colors, 20 / 32 avatars, the 280 crop area and the 60×32 tab indicator block. State the data authorization scope and the actual storage location in the handoff index.
  - Done: `cc859dea2`, `2893f9d40`, `58ef3b723`, `ea4201c36`.
- [x] `packages/pirc_ui/tool/generate_tokens.dart` both validates and generates times, curves, geometry and badge anchors. Fill in the times, ratios, offsets, contrast, random ranges, collapse thresholds and typing thresholds that the prototype has but the JSON does not list. Keep ms, ratio, logical px and 100-grid coordinates distinct. An invalid path, a duplicate name, an undefined form, or a color missing a light or dark value makes the check fail. Never edit generated output by hand or write a separate set of constants in a page.
  - Done: `ec9633928`, `350954858`.
- [x] `packages/pirc_ui/lib/src/motion.dart` provides one unified policy. `apps/app/lib/src/preferences.dart` and `settings/basic_pages.dart` store the local interaction preferences. Appearance data is stored with the pot in the Gateway. Settings use grouped rows, a selected check and shared switches. Menu expansion also follows the UI gate.
  - Done: `7686523e7`, `9707f5f9b`, `a3f8ce624`.

| Setting                             | Default and boundary                                                                                                                                                                               |
| ----------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Motion effects                      | Follow system / Full / Reduced / Off. The effective strength is the lower of what the system allows and what the App selects. When off, no visual transitions, loops or per-character display run. |
| Avatar movement                     | Off by default and can be turned on in Settings. An explicit saved choice persists. Skipped for reduced motion, motion off, no visible start or end point, or both columns visible at once.        |
| Show replies character by character | Off. It is a way of displaying content that has already been received. It does not fake streaming and does not block the next step.                                                                |
| Allow pots to express proactively   | **Off**. When on, it applies only to current chat events received afterward. Turning it off removes proactive expressions immediately.                                                             |
| Natural idle motion                 | On. Turning it off stops only the idle blinking and the special small actions.                                                                                                                     |
| Haptic feedback                     | On. Only on devices where the system supports it and allows it. Separate from visual motion.                                                                                                       |

**Motion semantics**: breathing = work; three dots = reply; float-in = new content; expand/collapse = details; push-in = next level; slider = switch; ring closing into a check = completed successfully; short shake = invalid; dimmed and still = paused / unavailable; background flashes only once = needs attention. Never use repeated flashing, glow, glass or decorative floating orbs to draw attention.

**Reduced motion**: push-in, float-up and bubble growth only fade for 150ms. Eyes, avatar position, handoff label and completion icon go straight to the end. The static three dots, the full ring and the static eye shape of each state can still be told apart. When off, even the fade is dropped. Switching the preference midway, the App returning to the foreground, and coming back from off-screen all show the latest facts, with no catch-up replay. Gesture results, sending and data updates must not depend on an animation ending.

## 4. Avatars and expressions (F-01–05)

### 4.1 Drawing, sizes and natural rhythm

- [x] Under `packages/pirc_ui/lib/src/components/`, use `avatar.dart` as the entry point, and separate the ordinary user avatar from the pot painter. The pot uses `CustomPainter`, a local `RepaintBoundary`, at most one on-demand ticker, and a bounded path cache. Avoid re-laying out the whole list on every frame, rebuilding providers, repeatedly decoding images, or a full-layer `saveLayer`.
  - Done: `9c67157f4`, `6d56b3ee6`, `085ecf9d0`.
- [x] 12 basic shapes (soft, circle, rounded square, capsule, cloud, flower, cookie, four-point star, hexagon, triangle, drop, rhombus), 8 special shapes (flower pot, pudding, slime, ghost, sprout, apple, gummy, cat ears), and a random shape that is the same for the same seed. First compute the usable area, eye distance and anchors. Merge the body and part outlines, then draw the outline. A stacked outline extends 2.4 outside, takes the actual background color, and does not use a shared round frame to cut a notch.
  - Done: `da049789e`, `9c67157f4`, `97c2a3c14`.
- [x] The long capsule has fully round ends. Eyes use a 12-point path with the same direction and start point. `eyeMorph` morphs directly in 320ms. If the target changes midway, it continues from the current path. The spiral and symbols such as the question mark and exclamation mark are drawn separately. Forms serve states and expressions. No eye-shape menu is provided.
  - Done: `b51335fa6`, `9c67157f4`.
- [x] Verify 20 (handoff), 28, 32 (stacking), 36, 48 and 88 logical px. At ≤32, eyes are enlarged 1.3 times and limited by the narrowest point. Eye color is picked automatically for light/dark contrast. Where an ink or grayscale color cannot be used on a dark background, first adjust the displayed brightness slightly. Use a thin outline only if it is still hard to see. Never change the stored color value. Verify that there are no seams or clipping in light and dark lists, bubbles, where badges intersect, and when ears / leaves rotate.
  - Done: `967c3a036`, `9c67157f4`, `97c2a3c14`; P100: free colours keep the same contrast.
- [x] Base blink 5.6s, work blink 6.4s, breathing 2.4s, thinking 4s, replying 0.9s. Idle intervals are staggered within 4–9s, with a very low chance of a double blink. The breathing period, gaze dwell and special-action interval vary slightly. Initialize the phase per pot. Tests may pass a fixed clock and random source. Animation randomness must not change the appearance seed. It does not follow the cursor.
  - Done: `120e19778`.
- [x] In a list, keep only the work breathing and the staggered blinking. History avatars are completely still. Special actions play only for a visible large avatar at idle. The flower pot has none. Pudding, sprout and cat ears may react once when a message is received. A group animates only the live speaker. When scrolled out of view, in a hidden tab, or with the App in the background, stop the ticker and wake-up timers. Do not rely only on dispose.
  - Done: `6d56b3ee6`, `085ecf9d0`, `120e19778`.

### 4.2 State resolution (the same pot can have several things going on at once)

Filter by scope first. Then pick **one** primary state by priority. Only last consider the short expression. Resolution is a pure function that can be unit-tested. Display priority does not change backend state, permissions, unread or work results.

| Surface                    | Scope and priority                                                                                                                                                                                                                                    |
| -------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| List and profile page      | Facts for the whole pot: cannot work → paused → waiting for you → replying → thinking → received → working → just completed → idle. The list takes only the quiet version. It does not draw another conversation's reply as this row's typing bubble. |
| DM header                  | First apply global unavailable / paused. For the rest, use only this thread's waiting-for-you, replying, thinking, received and related work. Waiting for approval elsewhere does not cover this reply.                                               |
| Group                      | Resolved per pot within the same thread. Only members taking part in this reply / handoff animate.                                                                                                                                                    |
| History and read-only view | Static identity. Does not subscribe to live state and adds no expression. A deleted author keeps the retained author data. Do not open a profile page that does not exist.                                                                            |
| Work card, handoff label   | Look only at the linked work ID and handoff ID. One item finishing does not change other works and does not tick the whole group.                                                                                                                     |

Nine states: idle with eyes open; received, one enlarged light hop; thinking, squinting eyes with a moving gaze; replying, rhythmic stretching; working, focused and breathing downward; waiting for you, looking upward; completed successfully, crescent eyes for 1.2s; paused, eyes closed; cannot work, grayscale with eyes closed. Completion shows briefly only when there is no higher-priority behavior, and at the end the current state is resolved again. Expired events are not queued. Client disconnection means only that data is not fresh. Stop the live performance. Never assert on its own that the pot has shut down.

- [x] **State > behavior > personality**. A question triggers "?". A failure that needs handling triggers "!". System block, pending approval, refusal and error must not be covered by a personality expression. F's 15 forms serve as an internal whitelist. Proactive types are off by default. When on, only the proactive types within the spec are allowed. Asleep and sweating are not used by default. Only the latest valid one plays, for 1–2s. A repeated event plays only once. Unknown values are ignored. An expression must never decide success, payment, authorization or a tool trigger.
  - Done: `4c31cc575`, `d680deb0c`; M13 ticket 09 plays the "?" and the "!" in a direct chat, which were drawn but never shown.
- [x] The creature no longer stacks a green dot. Solid color / image carries at most one badge at a time, in this order: shut down > quota used up > waiting for you > typing > working > paused > group host. The group host's gold background with a white crown appears only in a group. The badge follows the shape anchor: minimum 14, ratio 34%, 1.55 times for capsule width, outer ring 2. First exclude behaviors that are no longer valid.
  - Done: `4c31cc575`, `ddfb1cf77`.
- [x] Semantics: a valid avatar reads "name, state". The three dots read "so-and-so is replying". The same state is announced only once per zone. Short expressions and decoration are skipped. For a failure, a refusal or something that needs a decision, keep a clear reason and an actionable entry. Do not rely on color or animation alone.
  - Done: `c97db5559`, `b80291ded`.

### 4.3 Appearance editing and storage

- [x] `apps/app/lib/src/chat/{pot_form,pot_draft,new_pot_screen,pot_settings_screen}.dart`: creating and settings share `PotLookForm` / `AvatarPicker` and the draft. The preview is fixed at the top and shrinks as the page scrolls down. Below it are shape pictures and color swatches that can be tapped directly. More shapes use a grid sheet in the same style. Show selection with a filled source chip, a ring around the color swatch and a highlighted shape frame, without check marks. Keep large-text labels, screen-reader names and keyboard focus. Avoid listing 20 shapes as dropdown text.
  - Done: `64cebefaf`, `54bb63ac1`; P100 adds a free colour after the given ones.
- [x] A new pot first staggers across 8 colors, then across shapes. Reuse only when the combinations are exhausted. Solid color keeps 5 colors. Random pairing changes only color, shape and the random-shape seed, and offers undo of the last one. Switching source keeps the draft. Cancel writes nothing. Done commits only once. If the response fails, keep the preview and the editing. On a revision conflict, fetch again first. Never overwrite silently.
  - Done: `54bb63ac1`, `29c1bc865`; P100: random pairing and new pots stay with the given colours.
- [x] Images keep using `platform/files.dart` to pick, replacing the direct center crop in `pot_draft.dart`. The 280 crop area has a dark mask outside, a white border, and thirds lines while dragging. Drag, two-finger pinch or scroll wheel 1–3 times, zoom about the focal point, and clamp to the edges so no white shows. Brightness −50 to +50. Support reset, change image, cancel and done. The 88 / 48 / 28 and dark-background previews share the formal painter.
      **Decided storage (P76, 2026-12-19).** One schema step. No other Gateway API or node
      protocol change, and `API_VERSION` stays 2.
  - Done: `8e3bee4d7`, `b4583ca91`, `18840a5b4`; M13 ticket 08 uses the same editor for users and groups.

- [x] **Columns on `pots`.**
  - `avatar_kind`: `creature`, `color` or `image`.
  - `avatar_swatch`: 1–8 for `creature` (the `palette.default` order of
    `docs/design/data/pot-avatar.json`), 1–5 for `color`.
  - `avatar_shape`: one of the 20 shape IDs of that file, or `random`.
  - `avatar_seed`: required for `random`, null otherwise.
  - The image fields below.
  - `CHECK` constraints enforce every range and combination; the store validates the
    same rules with clear errors.
  - Groups and the user keep `avatar_color` 1–5; their range is not widened.
  - **P100** adds a free colour beside the given one: `avatar_custom_color`
    on pots, groups and the user ([M13 ticket 08](m13/issues/08-pictures-and-colours.md)).
  - Done: `8efaae1ea`.
- [x] **Built fresh.** Earlier pot appearances are not carried over.
  - The schema step drops the old pot avatar columns and releases the images they
    referred to.
  - It gives every existing pot a new default creature appearance, staggered by
    colour and then shape over the pots' IDs.
  - It does not touch conversations, permissions or other data.
  - New pots get the next unused colour and shape combination; combinations are
    reused only once all are taken.
  - Done: `8efaae1ea`.
- [x] **API.**
  - Pot reads and writes carry a `profile.appearance` object: `kind`, `swatch`,
    `shape`, `seed`, and for an image `image: {original, thumbnail, centerX, centerY,
scale, brightness}`.
  - `features.pots.version` becomes 2.
  - Reads still return a derived `avatarColor` (1–5), so an older app keeps parsing.
  - A write without `appearance` keeps the stored one.
  - Writes use the existing revision check: a conflict returns the current pot, and
    the app re-reads before it edits again.
  - Done: `8efaae1ea`, `dfac9e64d`, `18840a5b4`.
- [x] **Images.**
  - `POST /api/images` keeps the original, at most 8 MiB and at most 4096 px on
    either side, and a 512×512 PNG thumbnail that the app renders from the original
    with the stored composition.
  - The Gateway checks the file signature, the byte size and the dimensions in the
    PNG, JPEG or WebP header. It does not decode images, so no image library is
    added and the size budget is unchanged.
  - The thumbnail does not bake in the shape; the shape is clipped at display time,
    so changing the shape needs no upload.
  - `images.rs` checks the owner, replacement, and reclaiming of uploads no pot
    refers to. Cancel, read failure, removal and repeated saves must not leak or
    wrongly delete a shared image.
  - On two devices, the same parameters give the same composition.
  - Units: `centerX` and `centerY` are fractions (0 to 1) of the original's width
    and height, `scale` is 1 to 3, `brightness` is an integer from -50 to 50. A
    thumbnail is a 512×512 PNG of at most 2 MiB.
  - The app sends `appearance` only to a Gateway that announces
    `features.pots.version` 2 or later.
  - Done: `8efaae1ea`, `8e3bee4d7`, `b4583ca91`; for users and groups the app takes up to 32 MiB and sends only the thumbnail (M13 ticket 08).
- [x] **Deleted pots.**
  - Deleting a pot keeps its name and its creature or colour appearance (`swatch`,
    `shape`, `seed`) for the history.
  - An image appearance falls back to the default creature (swatch 1, `blob`) in the
    history, and the images are released as before.
  - `pot_activity` snapshots the whole appearance instead of only the colour.
  - History and read-only views show this static identity (§4.2).
  - Done: `8efaae1ea`, `dfac9e64d`.
- [x] Check the list summary, the activity snapshot, export, archive and delete, and
      `packages/pirc_client/lib/src/api/pots_api.dart`.
  - Done: `8efaae1ea`, `dfac9e64d`, `18840a5b4`; there is no export yet, it comes with
    [M13 ticket 29](m13/issues/29-export.md).

## 5. Reply lifecycle and data contract

> P101 changes this section: the dots show from the moment a pot has the message.

**Current state**: `chat/thread_data.dart` re-reads after receiving `threads_changed`. `PostedMessage.woken/refused` in `threads_api.dart` indicates the wake-up result. `pot.status == working` is the overall work state. None of the three can prove that a particular message is being answered. `ThreadMessage` has `threadId/id/seq` and can serve as a stable anchor. Reading whole messages currently does not mean that per-token streaming is supported.

**Where to change**: in the Gateway, `pots/threads.rs`, the wake-up / run lifecycle, `pots/work.rs`, handoff handling, `sockets.rs` and capability announcement. In Dart, `threads_api.dart`, `pots_api.dart`, the hint subscription and `ThreadController`. The names in the table below are semantic contracts. Before wiring, align them with the existing hint + re-read architecture, the API docs and the P71 capability negotiation. A hint only prompts a read. A raw hint is not treated as a success receipt.

| Semantics                      | Required data and rules                                                                                                                                                                                                                                                                                                                             |
| ------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `thread.typing`                | Thread within the owner's readable scope, pot, reply / run, trigger message, stage, increasing version, expiry time. Tell apart truly received, thinking, started output, ended, refused, failed and cancelled. The three dots appear only once the reply starts. The end links to the actual message IDs, and one round may have several messages. |
| `pot.activity`                 | A public short summary bound to the conversation and the work / reply ID, with version and validity period. It must not expose internal reasoning or the content of another conversation. With no data, do not guess.                                                                                                                               |
| `pot.expression`               | An optional whitelisted value linked to the chat reply, the author and the event ID. It has no behavior capability. It is not played when the preference is off. History backfill pages do not replay it.                                                                                                                                           |
| `handoff.confirmed`            | Handoff ID, source thread and message, the one who hands off, the one who takes over, work ID, confirmed version. Proposal, refusal, withdrawal and completion are kept separate.                                                                                                                                                                   |
| Stop this reply (停止這次回覆) | Explicitly names the current DM, pot and reply ID. Checks ownership, permission, state and version. The result can be queried repeatedly. A repeated stop or an expired request must not affect the next round.                                                                                                                                     |

**Decided contract (P76, 2026-12-19).** One schema step. No `API_VERSION` bump and
no node protocol change; the features are announced as `features.threadReplies`
(version 1). The semantic names in the table above map onto it as follows.

- [x] **A reply is a `pot_wakes` row.** Each wake that a thread message causes is one
      reply round, with its own ID.
  - `GET /api/threads/{id}/replies` returns the thread's open and recently settled
    replies with a version.
  - The hint `thread_replies_changed` carries only the thread ID; the app re-reads
    (hint + re-read, as today).
  - Phases: `received` (queued), `thinking` (delivered, the run started), `replying`
    (output observed), `done` (with the IDs of the messages it produced; one round
    may produce several), `failed`, `refused`, `stopped`.
  - Messages get a `wake_id` column linking a pot message to its reply.
  - A reply has an expiry that the running session renews. On expiry the app clears
    the three dots and re-reads; it never shows a failure it was not told about.
  - Done: `57352b018`, `54042353e`.
- [x] **`replying` needs proof of output.**
  - Checked 2026-12-19: the node forwards a pot session's `message_start` and
    `message_update` events with `text_delta`, and the Gateway already subscribes
    to every event (`pots/runtime.rs`). `replying` starts at the first text delta
    after the wake was taken; thinking deltas do not count.
  - The reply is posted when the run ends, so the three dots stay until then, also
    while tools run after the first text. No fixed delay imitates typing.
  - Done: `57352b018`, `54042353e`; P101: the dots show from the moment the pot has the message.
- [x] **Stop this reply (DM only in this round).**
  - `POST /api/threads/{thread}/replies/{id}/stop` takes the reply's version. It
    sends the existing session `stop` to the pot's session only while that reply is
    the one in flight.
  - A repeated or late stop returns the same result and does not touch the next
    round. Messages already posted stay.
  - Checked 2026-12-19: the node already takes a `stop` command for a session
    (`pirc-node/src/app.rs`), so no node protocol change is needed. A session stop
    ends the run in flight, so the reply is marked `stopping` first and the next
    wake is not delivered until the stop's outcome is known; a stop can never land
    on the next round.
  - A stopped round posts no partial answer. It is marked `stopped` and the thread
    shows a one-line notice. Messages posted before the stop stay.
  - Groups get no stop action in this round.
  - Done: `54042353e`, `8ae68df6a`.
- [x] **`pot.activity`** is derived only from existing work records (for example
      the title of the work in progress). There is no model-written summary, and
      nothing from another thread.
  - Done: `d680deb0c`.
- [x] **`pot.expression` is not built in this round** (no new pot tool). Only the
      system expressions derived from existing data play: "?" for a question
      waiting for the user and "!" for a failure that needs handling.
  - Done: `4c31cc575`; M13 ticket 09 plays the two system expressions.
- [x] **`handoff.confirmed`.**
  - `pot_handovers` records `thread_id` and `message_id` of the message the
    proposal came from.
  - Once applied, that message shows the handoff label.
  - A handover without a source, including earlier ones, shows no label; the app
    never guesses the message.
  - Done: `f89d8522f`, `ca6747192`, `fc99783b8`.
- [x] **Landed (Gateway and `pirc_client`, `57352b01..59bb846c`).** Schema 1138.
      `stopping` is shown while a stop is in flight. Only wakes caused by a user,
      group or pot DM message are replies; approval, reminder and review wakes are
      not. A reply expires 90 s after the last sign of life (session events renew it
      at most every 10 s, and run checks and the 30 s sweep renew it too); settled
      replies stay listed for 10 minutes, at most 50 per thread. After a Gateway
      restart a run in progress shows `thinking` until it ends, because the first
      output is tracked in memory. The app part is still open.
  - Done: `57352b018`, `54042353e`, `fc02992c4`, `b80291ded`, `8ae68df6a`; the last three are the app part.
- [x] **Landed (Gateway and `pirc_client`, `ca674719..364ede78`).** Schema 1139,
      an index on `pot_handovers(message_id)`. Each message of
      `GET /api/threads/{id}/messages` (and of a pot's `sent` view) carries
      `handovers`, the confirmed handovers made from it, so a page of older
      messages keeps its labels without `GET /api/handovers` (which lists only the
      latest 200). Announced as `features.messageHandovers` version 1;
      `ThreadMessage.handovers` and `Capabilities.messageHandovers` in
      `pirc_client`. The label itself is stage 7.
  - Done: `ca6747192`, `8d652eb02`, `364ede78b`, `fc99783b8`; the last one is the label.
- [x] **Order.** Stage 4 goes first (its Gateway part landed in `8efaae1e`). The two
      checks above were reported to the owner on 2026-12-19; stage 5 can start.
  - Done: `8efaae1ea`, `57352b018`; both stages are built.

- [x] On first entry, reconnect and return to the foreground, first read the current snapshot and version, then apply newer state. Ignore duplicate, expired, older and other-account events. A long reply renews its validity. On expiry, clear the three dots and query the state. Never show a false failure. On disconnect, stop the loops. Leaving the page cancels the subscription. Switching account clears local state. Notifications and re-reads must follow the existing read scope.
  - Done: `fc02992c4`.
- [x] `woken` is only wake-up information. `refused` keeps the reason for each one. "Received" does not play without proof. Without this capability, show only the existing messages and the real work state, and hide the unavailable stop-reply action. Never use a fixed delay to simulate received, thinking, done or handoff success.
  - Done: `fc02992c4`, `b80291ded`.
- [x] In a DM, stop is offered only for a cancellable reply of this round. After it is pressed, lock that round, show stopping, and wait for the host to confirm. When finish and cancel race, the latest terminal state wins. Delivered messages stay. Unsent drafts stay. If the response is lost, only query the state and do not resend. When it cannot abort precisely, do not fall back to calling pause pot, and do not stop background work, other threads or other members of the same group.
  - Done: `8ae68df6a`, `937fad4e8`; P101: the button is Send with text and Stop without.
- [x] Test the real Gateway flow and `FakeGateway`: A/B at the same time, two threads of the same pot, a previous round arriving late, the message arriving before the end, wake-up only with no output, refusal, disconnect, reconnect, expiry, permission revoked, repeated stop, cross-account refusal. Verify that stop acts only once and that fake-data injection does not enter the production UI.
  - Done: `fc02992c4`, `b80291ded`, `8ae68df6a`; in `thread_replies_test.dart`, `reply_indicator_test.dart` and `thread_reply_flow_test.dart`.

## 6. DMs and groups (F-06, 08, 09)

### 6.1 Entering, going back and avatar movement

- [x] `chat_list_screen.dart` → `pot_conversation_screen.dart` → `pot_profile_screen.dart` → appearance editing use the same pot identity and a visible start / end rectangle. From the list into the DM page, the page pushes in over 300ms, the page below retreats 26%, and the black scrim is 6% in light and 30% in dark. Going back takes 200ms. The avatar uses linear interpolation: 340ms enter on the way out, 260ms standard on the way back. Other levels follow the same rule.
  - Done: `9b3cdd469`, `b8b827d29`; M13 ticket 06 gives all pages the same times.
- [x] `?open=` and `NoTransitionPage` do not guarantee that `Hero` is triggered. Reuse the P1-1 controller and the pane progress of `AdaptiveScaffold`. Where the durations differ, split the same timeline into segments. While dragging, it follows the finger. Draw the flight only once. Keep the size at both ends, and hide the original image and the duplicate semantics. Cancel restores the original page, the focus and the avatar. Completion commits the return only once.
  - Done: `9b3cdd469`, `b8b827d29`.
- [x] In these cases, retract the overlay and show the correct endpoint directly: deep link, the list source scrolled out, data reordering that makes an endpoint disappear, rotation, crossing a breakpoint, very fast taps A→B, two columns side by side, or reduced motion. With no matching avatar, do not fly in from a corner. Turning off avatar movement does not affect normal page navigation.
  - Done: `9b3cdd469`, `b8b827d29`.

### 6.2 Send → three dots → reply

> P101 changes step 1: with text the button is Send, and a message joins the running answer.
> After Stop the messages that still wait are not sent ([M13 ticket 36](m13/issues/36-stop-in-chat.md)).

1. In `ThreadComposer`, pressing send shrinks it to 0.94 over 150ms, with the background color over 250ms. A confirmed new own message goes from 18 → 0 at the bottom, scales 0.98 → 1, and fades in over 300ms. A failure does not pretend to be delivered. When it can be stopped, the arrow moves up, shrinks and fades over 150ms, and the stop icon rotates in over 250ms. Only one semantic and one hit area remain. The DM input draft does not disappear because the button changes shape.
2. After a real reply state for the current thread is received, the first-round threshold is **250ms**. If the formal message arrives, or the reply is cancelled or invalidated, within the threshold, skip the three dots. Never delay content to finish an animation. The ordinary loading threshold of 300ms and the reply threshold are separate. The timer is bound to the reply ID and is cleaned up on page switch and on end.
3. The three-dot bubble is 40 high with a minimum width of 62. The bottom-left radius is 6 and the others are 18. Dot diameter 6, gap 4, 1200ms per cycle, 150ms offset between dots, maximum rise 4. Only in an already open DM header, and only when there is really a summary, expand one row with a 12px small spinner and the summary. A height of 16 is the baseline for the normal font size and may grow for large text. A summary change replaces it locally. Do not add a persistent "is replying" text, and do not replace the list preview.
4. By default the whole reply appears in place of the three dots, growing from 0.9 to 1 from the bottom-left origin and fading in over 250ms. A fast reply with no three dots also appears in place. A normal message joins smoothly in height. For a very long one, only the collapsed preview fades in. Retract the old three dots first and then attach the content of the same round, leaving no gap. A new message is readable and copyable without waiting for the animation.
5. With character-by-character display on, the content already received is shown in batches by grapheme cluster, with 150ms to adjust the tail height. Tapping a blank area of the text being displayed shows the received content immediately, and still obeys the long-text collapse. Links, selection, long press and "Show full message" (顯示完整訊息) take priority. Tables, code and images appear as whole blocks to avoid breaking the format. Do not re-lay out the whole history for every character. A screen reader announces only once and does not read character by character.

### 6.3 Groups, handoff and multiple events

- [x] `group_conversation_screen.dart`, `thread_view.dart`: beside the same set of three dots, show at most three 28px avatars, stacked along their shapes. Any beyond that show as `+N`. Tapping opens a list of those currently replying, in stable join order, and keeps focus when members change. Eight replying at once shows three plus `+5`. They are in the actual order in which messages arrive, not sorted by avatar.
  - Done: `b80291ded`.
- [x] Aggregate valid reply IDs by thread + pot. A first join pops in over 360ms. Removal happens only when the last round ends, with 200ms to fill the gap. The same pot sending repeatedly does not bounce repeatedly. A pot that is only woken, refused, or simply doing work does not join. When someone replies and others are still replying, keep the three dots. Remove them only when the last one finishes. `@所有人` (@everyone) keeps the existing routing and visible scope.
  - Done: `b80291ded`.

**Stage 7 frontend carryover — work cards and handoff.** Implemented in Stage 7; final acceptance is with the owner.

- [x] `thread_cards.dart`, `thread_data.dart`, `bubble.dart`: only a confirmed handoff expands a label under the message of the one who hands off (arrow, 20px avatar of the one who takes over, name, work, state), with the height growing and fading in over 300ms. The result below is updated in place. The one who takes over briefly shows "received". Only if the fact is already working does it continue into breathing. The prototype's 700ms is not treated as a business state.
  - P78: labels come from each message's `ThreadMessage.handovers`, gated by `Capabilities.messageHandovers` version 1. An older Gateway or a missing/disabled capability shows no label and the app never reads the owner-wide handover list for labels. A deleted receiver pot keeps the label without an avatar or a guessed identity.
- [x] A handoff proposal, a risk, or an operation that needs approval stays on the original card. When there is no reliable message association, keep the original record and do not guess the most recent message. When a backfill page finds the source, merge by handoff ID, without inserting a duplicate card or replaying. Cover multiple works on one message, a collapsed body, a deleted source, late events and revocation. Confirming or rejecting a sourced handover sends `threads_changed` and refreshes the exact source thread; the pot's sent view carries the same labels.

## 7. Very long messages and reading position (F-07)

**What the user sees**: read the beginning first. At the bottom of the bubble or body there is a clear "Show full message" (顯示完整訊息) with a down arrow. One tap expands the full text in place, and the action becomes "Collapse" (收合) with an up arrow. There is no whole-page jump, no gradient covering the last line, and no tap gesture that can only be guessed.

### 7.1 Scope and first-round thresholds

- [x] DMs, groups, own messages and pot messages, and the read-only view apply the same rule. A work conversation keeps the document layout and uses the same expand / collapse behavior at the body layer, without a chat bubble. Test together the text and rich text / mentions of `packages/pirc_ui/lib/src/components/bubble.dart` and the custom path of `ThreadMessageList.bubbleOf`. `work/timeline.dart` connects to the document blocks.
  - Done: `c6506c5f2`, `de99513a0`, `a7b1c8aac`.
- [x] Decide by the **actual content width, font, font scale and layout height**, not by character count. In the first round, the plain-text limit is 12 whole visual lines, and also 50% of the stable visible height of the conversation. Take the smaller of the two. Keep at least 3 lines. The preview ends on a whole line. When the text does not exceed the limit, show no control. The height baseline excludes interference from the keyboard, banners and toasts appearing and leaving, and the input box suddenly growing taller, so that opening the keyboard does not cause a collapse.
  - Done: `c6506c5f2`.
- [x] Code, tables, images and multi-paragraph documents are presented by whole block, using the same height budget. If the first block is already too tall, show a bounded block preview and an entry to the full text. After expanding, keep the original horizontal scrolling, copy or open abilities. Do not split Markdown source. Do not break emoji, links or `@` marks. The current plain-text path is not forced to introduce a new parser because of this.
  - Done: `c6506c5f2`, `de99513a0`.
- [x] The limit applies to the **message body**. The author, time, trust mark, handoff label, attachment actions, work result summary, errors, confirm / refuse, approval deadline, stop and check state always stay outside. Approval content, risk scope and required reasons must not be folded away.
  - Done: `c6506c5f2`, `a7b1c8aac`.

### 7.2 Expand / collapse, selection and performance

1. In `chat/thread_view.dart` or the conversation state it belongs to, record the expand / collapse intent of this reading by `threadId + message.id` (for work, `sessionId + message.id`). Use stable IDs, not list indexes. Loading older pages, recycling and recreating, reconnecting, rotating and changing columns do not lose a manual choice. Switching account clears them. When the width or font scale changes, recompute whether the text overflows. One that was expanded manually is not folded back automatically.
2. In a reversed list, first record the visible message and its offset relative to the viewport, then change the height. On expand, pin the start of that message or the first line currently visible. Do not take the person to the end of the full text. When collapsing from the bottom, keep the preview and the entry of the same message visible. If needed, correct the scroll difference. Do not play a height animation across many screens. A short-distance expand / collapse uses `standard`. A cross-screen one only fades locally. A screen reader reports expanded / collapsed and the focus. The hidden part cannot take focus.
3. For a long text being received, stop at the preview the first time it exceeds the threshold, and afterwards only update the received data. Do not force it back to collapsed if it is already expanded or the user is selecting. Tapping the full text immediately shows the full text received so far, without waiting for character-by-character playback. Only a person who was following the bottom follows new messages. While scrolled up reading, show a small jump-to-new-message entry. Do not steal the position or wrongly mark as read.
4. "Copy whole message" (複製整則) and share get the complete original. A partial selection copies only the selected range. Search still covers the collapsed part, and jumping to a hit expands it locally first and then positions. When collapsed, clean up the hidden selection handles. Keep the original semantics of links, code copy and the long-press menu.
5. Plain text is measured only up to the limit plus one line. A document is built lazily by block, avoiding laying out the whole long text and then cropping it, or building two copies of the full text. The cache is invalidated by content version, available width, font and scale. Test with 2,000 characters, long URLs, Traditional Chinese / English, emoji, code, tables, deferred image loading, several consecutive messages and large font.

**Boundary acceptance**: with enough height, 12 lines do not collapse and 13 lines collapse. A narrow window that reaches the height limit first also collapses. Test: expand → scroll up → new message → rotate → collapse; two messages expanded separately; copy the last segment; a search hit in the last segment; streaming crossing the threshold; work approval still operable. Compare the first-line coordinate and the message ID, not just that a button exists. A short message leaves no blank space.

## 8. Input, search and cross-layout (UX-01–05)

> P96 and P101 change this section: replying to a message is built, gestures are new.

### Gestures (P101)

- **Edge:** on Android the app has no drag of its own from an edge; the system's Back
  works everywhere and previews the pane it goes back to. In a browser on other systems
  the pane keeps its drag from the left edge. Drags that close a side panel or the
  drawer work everywhere.
- **Tabs:** on a phone, a swipe on the root page of a tab goes to the tab beside it. The
  page follows the finger with its neighbour beside it. 40% of the width or a quick
  flick changes the tab. On the first tab a swipe to the right opens the drawer. A row
  that scrolls sideways keeps its own drag. Settings → General can turn the swipe off.
- **Keeping the place:** a tab opens where it was left. With "Keep each tab where I left
  it" off, a tap or a swipe opens its list on a phone; drafts stay.
- **Month view:** see [roadmap.md](roadmap.md) M6, step 13.

### Keyboard and composer

**Visual balance follow-up (2026-12-22).** Keep an empty, unfocused
conversation input to one row. Focus, a draft or an attachment opens the
editing tools. A long draft offers a larger editor; returning must preserve
the draft and selection. Stop stays reachable during a run. Place the
Work access control beside the model, keeping full access visible even
when collapsed. Changing its location does not change the confirmation
or control requirements.

When the Work toolbar cannot fit both choices, a normal send during a
run steers immediately. Holding Send and dragging to Queue schedules that
message after the turn. Releasing outside the choices cancels. Keep a
non-drag alternative, and never apply a previous compact queue gesture to
a subsequent tap. Wide layouts retain explicit steer and queue controls.
Keep approval cards anchored to the message column and their action at
the trailing edge as the available width changes.

**Visual balance follow-up results (2026-12-22).** Chat, Work and New
conversation share the three composer states: an empty, unfocused field
is one row of about 52 logical pixels; focus, a draft or an attachment
opens the tools; a draft of four visual lines offers the shared expanded
editor and returns the draft, selection and composition. Stop and Send
stay reachable through keyboard insets, large text and rotation. Short
windows use a horizontal scrolling attachment strip instead of wrapping
over the field. Work places the approval shield beside the model and
keeps a full-access warning in the collapsed row; message search moves
to the trailing action. Compact active runs replace the explicit toggle
with tap-to-steer and long-press-drag-to-queue, cancel outside the
targets, offer keyboard choices on Shift+F10 or the menu key and screen
reader actions, and capture the one-shot choice before lease or upload
waits without changing the stored preference. Wide runs keep the
explicit toggle. Message actions leave the bubble at its original
position and size: touch selection tints only the bubble, keyboard focus
uses a ring, and desktop secondary click has no scrim. Approval, question
and result cards keep the message leading edge with a 480 px cap;
pending cards keep a light shadow, and decided and result cards use a
border with trailing actions. Navigation keeps color and weight as its
only selection cue with tighter icon-label rhythm; chat and work rows,
badges, avatars, search/filter spacing and settings rows use the shared
tokens. Settings access cards use grouped surfaces and clarify the two
device permissions without changing requested capabilities; project
check rows, dialogs and save actions wrap on narrow and large-text
layouts.

Checks at this revision: in `apps/app`, `flutter analyze` and
`dart format --set-exit-if-changed` passed; `flutter test --no-pub -r
expanded` passed 2,160 tests with 353 skipped; `flutter test --no-pub -r
expanded --run-skipped -t golden --concurrency=3` passed 1,611 images,
including 52 new composer and send-choice goldens. The earlier review
set refreshed 1,082 existing baselines after comparing each grouped
screen family with its previous image. In `packages/pirc_ui`,
`flutter analyze` passed, the default suite passed 790 tests with 21
skipped, and the golden suite passed 122 images. A settings review
captured all 48 route, language and width images (12 routes, English and
Traditional Chinese, 320 and 1000 logical pixels, 1.3 text) against its
baseline; 40 images changed intentionally and the 24 capture tests
passed. External evidence is under `balance/review-final/` and
`balance/settings-after2/`. Existing phone, tablet, macOS native and
recording evidence predates this visual revision, so it does not
re-accept G4 by itself.

**Owner acceptance and follow-up settings audit (2026-12-22).** The owner
accepted the current stage (owner-attested) after the visual balance
results above, with the evidence limits stated there. A follow-up
settings audit then moved the Pots settings page onto the shared
`SettingsPage`, `SettingsErrorState` and `SettingsLoading` surfaces,
aligned its value rows with the shared typography and end alignment,
gave the Providers access card a purpose title and leading icon, added
retry actions to Devices and Providers load errors, wrapped the General
time-zone note on narrow windows, and centered the wrapped
notification-settings action. The settings review was recaptured at
`balance/settings-after3/`; the affected settings routes were reviewed
again, and the 16 Pots golden images and four 375 px App icon goldens
were refreshed after review. At this follow-up, `flutter analyze` and
the 2,163-test default suite (353 skipped) passed, and the full golden
suite with these refreshed baselines passed all 1,611 images. This
acceptance is the owner's attestation of the current stage, not a new
phone, tablet, macOS native or recording run.

**Stage 8:** Widget tests simulate keyboard insets, key events and editing values.
Device acceptance still needs a real Chinese input method, a hardware keyboard
and a check of system haptic settings. In-memory drafts are scoped to the current
Gateway and account; the existing on-device draft storage follows P80.

- [x] Check together `ThreadComposer`, `work/composer/composer.dart`, `work/new_conversation/` and the attachment row. The keyboard inset is consumed by only one layer. Do not apply a second displacement. Multi-line input grows by content over `standard` 250ms, first capped at six lines or one third of the available height. At the cap it scrolls internally. With large font and in landscape, at least the current line and send must remain operable.
- [x] Adding and removing attachments expands, collapses and fills the gap locally. Keep attachments that succeeded, per-item failures and the re-pick entry. Returning to the foreground, changing columns, opening and closing a panel, and switching back to the original conversation keep the draft, cursor, selection and attachments, and do not reset input-method composition. Enter while choosing Chinese candidates does not send. Desktop keeps the original send / newline shortcuts. If the next text is typed while sending, the receipt of the previous message must not clear the new draft.
- [x] Test system keyboard open and close, a physical keyboard, rapid taps, pasting long text, keyboard occlusion, a reply arriving at the same time, and both the scrolled-up and follow-the-bottom modes. Back closes the keyboard or the topmost overlay first. It must not leave the page by mistake.

### Haptics and message actions

- [x] A shared light haptic entry. Give feedback only when a segmented value changes, a switch is toggled, a long press opens a menu, a drag threshold is crossed (once), an important confirmation succeeds, or there is an explicit invalid / refusal. Do not stack it when the system already gives feedback. Swiping back and forth does not buzz continuously. A cancel does not report success. A message arriving, background completion, character-by-character display and ordinary typing do not buzz. Test off, unsupported, and the count per valid action.
- [x] A long press, right-click or keyboard menu opens near the bubble. Keep the selected message at its original scale and position, with a restrained scrim. Tapping outside or Esc closes it in place and restores focus. Provide copy whole message, select text, code block copy, and share where available. Coordinate with native selection, links, horizontal scrolling and swipe-back. On mobile with too little space, use the pirc sheet. On desktop, use an anchored menu. Do not show the default toolbar skin.
- [ ] Quoting a specific message is evaluated separately for data association, deletion and permissions. Until it is supported, do not place a fake button.
  - Open: moved to [M13 ticket 19](m13/issues/19-quote-reply.md).

### Search, tabs and four widths

- [x] When search starts, the same field moves up, the title makes way, and cancel is linked with the keyboard. Results update locally, and an old request does not overwrite a new result. Clear / cancel restores the original filter and the visible items. Filtering keeps the common rows and keys, and animates only the items entering and leaving. Empty, loading and error states reuse the shared styles. Reconnecting and backfilling history do not play a float-in for new rows.
- [x] **Stage 7:** Switching between Chat, Work, Activity and Calendar fades the content and shifts it 16 logical pixels in the direction of travel over 250ms. Keep the navigation stationary and preserve each tab's route, scroll position and draft. A fast reversal finishes toward the latest target. Do not rebuild hidden tabs or stack route transitions.
- [x] **Stage 9:** Bottom tabs and the rail show selection through icon and label color only, without a filled background or extra marker. The bottom bar keeps its press feedback, gives the selected label a heavier weight, and keeps the icon centered over the label regardless of the badge count. The icon transition takes 420ms, the text 250ms. A new badge pops lightly over 400ms, and a number change rolls up over 320ms. They follow the real count and do not replay for every progress event.

| Available width | Navigation and profile                                                                                                | Interaction                                                                       |
| --------------- | --------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| <600            | Full-page push, bottom bar, flies when the source is visible; profile is a full page                                  | Tap, long press, edge back                                                        |
| 600–899         | Rail fixed, content pane pushes in; profile slides in from the right at 440, Work follows its original full-page rule | Back only at the content edge; the scrim covers the Rail                          |
| 900–1199        | List persistent, content cross-fades locally, profile replaces the content pane                                       | Touch / right-click, avoid cross-column flight                                    |
| ≥1200           | List persistent, conversation width capped at 760, settings 720, right column expanded 400                            | hover, right-click, keyboard, visible focus; switching does not push a whole page |

## 9. Work and results (UX-06, 07)

- [x] A work row that needs the user shows a compact outlined alert icon at the end instead of the "Needs you" (待你) text pill. Keep the warning tone and the accessible label, without repeating nearby state.

- [x] `work/pot_bar.dart`, `work/conversation_screen.dart`, `work/timeline.dart`: change ordinary coordination into a low-contrast compact row. Keep the source, the takeover entry, who has control and the stop conditions. Give priority to pending approval, pending answer, errors and the necessary next step. Work stays document-style. Do not add a pot bubble, and do not restate the same state in several places.
- [x] Work can have both send and stop at the same time. Keep steer / queue, takeover confirmation, `canSend` and permissions. Entering from a notification, a work card or a handoff reads the latest state first. A new animation must not skip insufficient permission, handoff impact, single-use approval, stopping or delivery unknown.
- [x] Card height and content fade in over 300ms, and the result appears in place. The shared `ProgressRing` follows the single path of F §5.7: while running, 1s per lap, the arc wraps around across the boundary. After a confirmed success is received, finish the current lap, then close into a check over 650ms. The result and the control state update immediately and must not wait for the icon to finish. A first load that is already complete, scrolling back, and reduced motion show the terminal state directly. A non-success path never passes through the check.

**P79 (2026-12-20):** Stage 7's neutral "Run finished" (執行結束) remains the default for a `succeeded` run without verification and for older Gateways. On a Gateway advertising `features.runChecks`, the project Checks tab edits the account's commands and timeout. Work shows the latest round and loads output tails on demand. Chat work cards and handoff labels summarize the result without acquiring control of the session.

| Real result                                      | Display and operability                                                                                                                        |
| ------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| Completed successfully                           | The ring closes into a check once, and the result is shown directly. The success color is given only when the result is also a success.        |
| Run ended but tests failed / partially completed | Show a neutral completion and the prominent actual breakdown, such as "32 passed, 3 failed" (32 通過、3 失敗). Never leave only a green check. |
| Run failed                                       | The ring stops. Show an error symbol, the reason, and the available handling entry.                                                            |
| Stopping / cancelled                             | While the request is pending, keep waiting and prevent repeated presses. After the host confirms, show the abort icon.                         |
| Needs approval / answer                          | A waiting symbol and an actionable card. Keep the necessary text. Do not rely on color.                                                        |
| Result unknown                                   | A static pending-confirmation symbol and a query entry. Check the receipt or re-read. Never resend automatically.                              |

**Decided contract: verification checks (owner, 2026-12-20; P79).** The row "Run ended
but tests failed" above is only true when the host ran the owner's checks. One schema
step (1140); no `API_VERSION` bump, no node protocol change and no updater envelope
change; announced as `features.runChecks` (version 1). The full contract (routes,
shapes, outcomes, limits) is in
[Gateway and node](../docs/development/gateway-and-node.md).

- [x] **The only source is a node run of the owner's declared commands.** After a
      run ends `succeeded`, the node runs them in the same workspace and under the
      same sandbox and path policy as the session's agent. A word of the model or a
      command the agent ran by itself never makes a run verified.
  - Declared per account and project in the app and stored in the Gateway (not read from a
    repository file): at most 10 checks, each with a timeout of 10 s to 60 min
    (default 10 min).
  - Failed, cancelled and interrupted runs run no checks. A failed check is only
    shown; nothing is fed back to the agent.
  - A result keeps the name, the command, the exit code, the duration and the last
    8 KiB of the output with secrets redacted.
- [x] **Outcomes the app shows.**
  - `verified`: at least one check and all exit 0. The only state that may show a
    green check.
  - `checksFailed`: show the failing checks and their output tails.
  - `unverified`: nothing declared or nothing run. This is the ordinary state. The
    snapshot carries no `run.verification` for it, and the app reads that as
    unverified for a succeeded run. No green check, no warning.
  - `checking`: a round is running.
  - `unknown`: the result was lost (link, node, Gateway restart, no answer), or the
    host cannot run checks (`host_unsupported`: "checks unavailable on this host").
    Offer "check again"; never rerun by itself. A round stopped because the session
    started a new run or was stopped is `unknown` too, with the reason `superseded` or
    `stopped`: its commands were killed, and a late result never replaces it.
  - Not applicable (any run that did not succeed): no value; the existing failed,
    stopped and unknown rows apply.
- [x] **Counts such as "32 passed, 3 failed" (32 通過、3 失敗)** only when the
      node read the runner's own summary whole and it agrees with the exit code
      (`cargo test`, `flutter test`, `dart test`, `pytest`, `go test` with `-v` or
      `-json`, `jest`). A round's total exists only when every test check has counts.
      Without counts show the plain outcome; never invent a number.
- [x] **Updates reach the app without polling** through the snapshot, the
      `run_checks_changed` hint (`runChecks=1`) and the session event
      `run_checks_round`, then a read. "Check again" (`POST /api/sessions/{id}/checks`)
      is for the session's latest run only and starts no agent run.
- [x] **Landed (Gateway, node, agent and `pirc_client`).** Schema 1140, the
      checks routes, the node's `run-checks` routes and agent feature, and the
      client models and API (`RunChecksApi`, `RunState.verification`,
      `Capabilities.supportsRunChecks`). The app uses these APIs in the project
      declaration editor and Work result row. "Check again" passes the displayed
      run ID. A lost response offers a read-only status check.

Test: completing at half a lap, switching page while the check is closing, retrying the same work in a new round, two works interleaved, reconnecting after a failure, unknown turning into success, and a late event after a cancel. Different works and different rounds use independent identities. The result text, the control state and the screen-reader report must not lag.

## 10. Acceptance matrix and stop points

**Stages 9–11, local evidence (macOS, Flutter 3.44.4).** The automated checks
below supplement the device and recording checks. G4 awaits owner acceptance.

At `71e52edb`, five reference comparisons were captured from the integrated
branch without a validation overlay. The external `recordings-integrated/`
directory contains `review/index.html`, the side-by-side videos and the
P72/P79 differences in `EVIDENCE.md`. The 2,171 Flutter frames use 40 ms
widget-test steps in light mode at normal text size. The appearance boards
inject states, and the motion board uses a test driver for the bubble rise.
These captures do not measure frame times. The separate Android profile
fixture passed its host checks and built successfully. Device input,
performance and battery measurements were pending at that revision.

**Final recording comparison (`9af80c08`).** All five flows and 12 capture
checks passed. See `recordings-final-9af80c08/review/index.html` and
`EVIDENCE.md` outside Git for the comparisons and intentional P72 differences.
Of 2,171 Flutter frames compared with `71e52edb`, 215 changed only in the
top bar (194 DM, 21 group). The other 91 changed frames differ only in the
14 × 14 group handoff indicator: verified 3/0 now shows a green check.
The separate 32/3 case still has no success check. The appearance, special
state and motion sequences are byte-identical. The special-state comparison
uses 599 of 600 frames to match the reference; at 11.6 s the DM comparison
already shows Activity on the Flutter side. These are controlled widget
captures, not device recordings.

**Native macOS (`9af80c08`).** Six debug integration tests passed, with
26 app-only captures in `mac-native/results/20261222T080008Z/`. The real
window crossed all three boundaries from 1300 down to 375 and returned
to 1300. Work retained the draft, caret and focus. App-local AppKit events
exercised dropdown hover and selection, right-click message actions, text
selection, Tab and Shift+Tab, Space, Escape, multiline input and single
submission. Escape dismissed the time picker without saving. The tests
used an in-memory Gateway, English, light mode, normal text and reduced
motion. They did not use physical input devices or test IME composition.
The follow-up in `mac-native/results/cmdf-menu-20261222T080931Z/` sent
Command+F through `NSApplication` with the app active and its main menu
installed. With either the Flutter view or the composer focused, the
disabled Find menu item did not intercept the shortcut. Message search
opened and reported `1 of 80` for `g4` in both cases.

**Android profile baseline (`996afbde`).** Xiaomi 24122RKC7G, Android 17,
384 × 853 logical pixels, 120 Hz. The isolated profile build used production
screens and fixture data. All seven timing windows contained engine samples.
On the 50-pot list, Flutter measured 112.78 frames/s. Android FrameTimeline
recorded 850 system display frames in that window: one late, none marked
dropped. These are display-wide observations, not app-specific drop counts.

| Scenario                        | UI p95 (ms) | Raster p95 (ms) | Flutter frames over 8.33 ms |
| ------------------------------- | ----------: | --------------: | --------------------------: |
| Scroll 50 pots                  |       2.655 |           1.385 |                       7/849 |
| Idle with visible working pots  |       2.093 |           1.573 |                       0/483 |
| Scroll a 16-member group        |       1.383 |           1.513 |                       1/355 |
| Open and close the system IME   |       2.927 |           2.350 |                       2/153 |
| Framework pause and resume      |       1.986 |           1.541 |                       0/275 |
| Follow a streaming Work reply   |       9.182 |           1.394 |                      23/200 |
| Read older rows while streaming |       8.588 |           4.723 |                       6/119 |

The system IME inset rose to 1,245 physical pixels and returned to zero.
Process peak RSS reached 360 MiB. Both streaming windows exceeded the
120 Hz UI budget at p95. The phone was charging, so this run cannot measure
discharge. See external `device/results/phone-normal/profile_results.json`
and `frame_windows.csv` for the timing windows and display counts.

The separate instrumented run (`device/results/phone-detail/`) switched
to Android Home and returned to the same process. Android reported a 50 ms
hot return. During pause the app had zero transient callbacks and no frame
scheduled. With visible working avatars the idle list had eight transient
callbacks per frame, no widget builds and 23,667 render-object paint events
in four seconds. These instrumented counts are separate from frame timing.

The streaming read exposed a scroll jump: a 540-pixel drag moved the scroll
position 10,058 pixels as the lazy list revised its extent estimate. At
`0468655c` a visible row anchors content growth. The same drag moved the
position 528 pixels in both device repeats (`device/results/phone-anchor/`).
Following the reply still cost 8.97 and 9.18 ms UI p95 at 120 Hz.

At `a25967d7`, streaming text updates rebuild the timeline independently
of the surrounding controls. The same 120-message fixture on the same phone
(`device/results/phone-optimized/`) yielded UI p95 of 5.765 and 5.877 ms
following the reply, with no Flutter budget overruns in 502 frames. Reading
older messages yielded 4.907 and 4.653 ms UI p95 and one overrun in 249
frames. The drag moved the scroll position 528 pixels in both repeats.
With instrumentation at `2bf9260f`, 90 follow deltas produced 20,440 build
events versus 67,647 at baseline; 45 reading deltas produced 14,181 versus
45,105. Render-object paint events changed less: 102,343 to 100,373 and
58,647 to 57,565 respectively. These totals span different frame counts;
see `device/results/phone-optimized-detail/` for the raw counters.

**Unplugged battery comparison (`996afbde`).** On the same Xiaomi, the
50-pot profile fixture ran four consecutive 100-second blocks after an
8-second warm-up. All four passed the screen, lifecycle, charging, network
and brightness checks. The reported brightness setting stayed at 52 in
automatic mode and the network stayed cellular. The Android charge counter
fell by 13, 15, 14 and 7 mAh respectively for idle, scroll, scroll, idle.
The two scrolling blocks averaged 116.31 and 116.43 Flutter frames/s.
Total discharge was 29 mAh scrolling versus 20 mAh idle over 200 seconds
each. The two idle windows showed different rows and animation activity
(105.96 versus 0.35 frames/s), so the 45% difference describes this short
whole-device run, not an isolated scrolling cost or a battery-life forecast.
Use the charge counter rather than the fixture's sign-inverted power estimate:
this device reported positive instantaneous current while discharging.
External evidence: `power/results/phone-1797922616237163000.json`. An earlier
run lost foreground focus and was excluded.

**Android visual review (`e3051bdb`).** The external directory
`visual/results/device-e3051bdb/` contains 248 captures and 26 contact
sheets. The phone rendered the native 384-pixel logical width and scaled
375, 700, 1000 and 1300 layouts with real device fonts and fixture data.
Review covered light and dark English and Traditional Chinese Work, Chat,
settings, dropdown, nested menu and time picker screens. The first pass
covered 1.3 text at 375, 700 and native width, and motion off at 375 and
native width. Both background trips reached Android Home and returned.
Exclude the four keyboard captures: none showed a keyboard inset.

The supplement at `2bf9260f` (`visual/results/device-supplement-2bf9260f/`)
adds 180 captures. All four replacement keyboard cases recorded positive
system insets with an enabled composer. The 32 large-text and 48 motion-off
captures complete the four widths for Work and Chat conversations, general
settings and the time picker. The other 96 show Work and Chat lists and
conversations at 599/600, 899/900 and 1199/1200 after 900 ms of normal
motion. The 424 usable captures across the two passes are phone renders;
wide viewports are scaled, and the keyboard images show the app surface
above the inset rather than the keyboard's own window.

**Tablet review (`9af80c08`).** On a Samsung SM-X510 running Android 16,
`visual/results/tablet-9af80c08/` contains 248 profile captures. Of these,
72 used the unscaled landscape display (2304 × 1440 physical pixels,
1316.6 × 822.9 logical); 176 used constrained layouts. The native set covers
Work and Chat lists and conversations, settings, dropdown and nested menus,
the time picker, light and dark themes, English and Traditional Chinese,
1.3 text, reduced motion and motion off. The four keyboard cases each
reported a 683-physical-pixel system inset. Both Home trips returned to
the running app without the simulated lifecycle fallback.
The 180 supplemental captures in `visual/results/tablet-supplement-9af80c08/`
include four more native keyboard checks (683 pixels each), 32 wide 1.3-text
cases, 48 motion-off cases and 96 post-transition views of the three layout
boundaries. The boundary views are constrained layouts, not physical rotations.

**Tablet rotation (`9af80c08`).** On the same SM-X510, the debug integration
test passed 28 checks across 12 captures in
`tablet-rotation/results/tablet-9af80c08-native/`. Android changed the actual
Flutter view from 1440 × 2304 to 2304 × 1440 and back. The test APK alone
enabled Android 16 orientation requests, then restored the default orientation.
Both selected conversations, unsent drafts and the visible Work reading row
survived the round trip. The test drove touch gestures and framework Back,
entered fixture text through the test input channel, observed the system IME,
and dismissed menus by outside tap and Back. This was not a sensor-driven
turn: the earlier manual attempt timed out waiting for landscape.

| Area             | Evidence                                                                                                        | Scope                                                                                                                                                              |
| ---------------- | --------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Navigation       | `navigation_controls_test.dart`, `tab_content_transition_test.dart`                                             | Badge count changes, press, focus, direction changes and motion policy.                                                                                            |
| Width boundaries | `g4_cross_layout_acceptance_test.dart`                                                                          | Round trips across 599/600, 899/900 and 1199/1200 with a profile, Work files and a settings page open. Check drafts, selection, routes, focus and scroll position. |
| Open controls    | `g4_overlays_acceptance_test.dart`, `notifications_select_test.dart`                                            | Dropdown, nested menu and time picker; English and Traditional Chinese, including 375 at system scale 2.0. Test focus return, cancellation and single submission.  |
| Narrow text      | `typography_wrapping_fonts_test.dart`, `settings_pots_test.dart`, `pot_profile_test.dart`, `activity_test.dart` | Run the `fonts` tag separately on macOS for 320 logical pixels at scale 1.3 with real Latin and CJK fonts.                                                         |
| Work streaming   | `work_timeline_motion_test.dart`, `work_markdown_reparse_test.dart`, `timeline_rows_test.dart`                  | Initial and backfilled rows stay still. Same-ID deltas do not replay entrances or reparse completed messages.                                                      |

An instrumented widget run with 1,000 Work messages and 12 updates to the
same tail message compared the initial entrance implementation (`df43a683`)
with the optimized path (`92813665`). Message ID reads fell from 48,384 to
396 across the run. Full ID sets allocated per delta fell from two to zero.
The fast path still checks object identity along the list to detect a changed
middle row. These are operation counts, not device frame times or power data.

Follow [3.1 §7 command and test rules](app-ui-consistency.md) and run only the quick checks affected by each step. New tests ship with the feature. Update a golden only after comparing it with the design and reviewing the image. Every stop point records the version, device / OS, available width, mode, recording or image file, result and unverified items. Something not yet verified must not be marked as passed.

- [x] **G1 | Back**: P1-1 real-device stop point, see §2. Owner-accepted on 2026-12-18 (owner-attested; device details and recording not provided). Cancel and complete each happen only once, with no double back, resend, lost draft or wrong focus.
- [x] **G2 | Appearance** (owner-accepted 2026-12-18, owner-attested): Geometry, motion, state and legend checks are implemented in `packages/pirc_ui/test/pot_geometry_test.dart`, `pot_eyes_test.dart`, `pot_paths_test.dart`, `pot_pose_test.dart`, `pot_state_test.dart`, `pot_painter_test.dart`, `pot_avatar_lifecycle_test.dart` and `pot_legend_golden_test.dart`. Check the three seed groups in `flutter-F.md` §2.4 and the eye vectors in §3.3. Cover shape × size × light/dark, the nine states, the 13 expressions, badges, stacking, special parts, and changing the target midway through a morph. Capture at fixed times: received 270ms, the morph midpoint, and the end. Look at the real list, conversation and editing screens, not only the lab. Review commands are in [3.1 §7](app-ui-consistency.md#7-commands-for-running-and-acceptance). Full review screenshots stay external per owner; only compact essential baselines are committed.
- [x] **G3 | Chat on a real device**: extend `apps/app/test/` with chat, group, pot profile, handover, composer, connection, conversation and cross-layout scenarios. Verify one by one: the frame before and after the threshold, an eight-person group, long-text collapse, keyboard, stop race, offline and back. Test the contract in the Gateway and in Dart together. Record cropping, avatar flight, gestures and the input method on a real device. If it does not pass, fix it first, then go on to later motion. Owner-accepted on 2026-12-20 (owner-attested after on-device testing of the six Stage 6 checks: reply dots, long-message expansion and collapse, keyboard reading position, stop race, eight-person group, and avatar flight with back gesture). Stage verification was run on a Xiaomi 24122RKC7G, Android 17, 384 dp compact width, dark mode; temporary harness, independent test build and recordings were removed after acceptance. No unverified items remain for this stop point; G4 and performance checks stay below.
- [x] **G4 | Overall**: 375 / 700 / 1000 / 1300, across 599↔600, 899↔900 and 1199↔1200. Light and dark, Traditional Chinese / English, large font, mouse / keyboard / touch, reduced motion and fully off. Re-check the open states of the dropdown, nested menu and time picker in the [UI gate](app-ui-consistency.md#ui-gate). In normal mode, test intermediate frames. For loops, use a controlled `pump`, not `pumpAndSettle`, which waits without limit. After coming to rest, there is no extra scheduling and no off-screen repaint. Owner-accepted the current stage on 2026-12-22 (owner-attested), with the evidence limits recorded above; the phone, tablet, macOS native and recording runs were not repeated for the visual revision.
- [x] **Reference material**: `screenshots/F-手機` 01–17, `F-外觀實驗室`, `F-圖片調整`, `F-動態語言`, plus the E tablet and desktop references. Place the five recordings "Phone - DM flow" (手機-私訊流程), "Phone - group handoff" (手機-群組交接), "Appearance - special shape states and expressions" (外觀-特殊形狀狀態表情), "Appearance - expression switching" (外觀-表情切換) and "Motion language" (動態語言) side by side with the same flows in Flutter, and mark the deliberate differences of P72. Test scenarios may inject expressions directly. The product default is still off.
- [x] **Performance and battery**: Android profile mode on a real device. A 50-pot list scrolled continuously, with a 60fps target. Also record idle, many people in a group, long-history streaming, opening and closing the keyboard, and background then resume. Record the refresh rate, UI / raster p95, dropped-frame ratio, repaint and ticker counts, memory, and the battery difference under the same brightness / time of day / network. Rerun with the same data according to 3.1 P3-4, excluding off-screen wake-ups and whole-page re-layout.

## 11. First-run onboarding and first usable chat

**Status: owner-approved plan; G1 owner-accepted 2026-12-18 (owner-attested; device details and recording
not provided). Stage 2b and G2 owner-accepted 2026-12-18 (owner-attested); stage 3b owner-accepted 2026-12-19 (owner-attested).** No new P row; no protocol, capability or backend/account-storage change. M11's v2-only
cutover and stage 3/G2 F avatar availability are dependencies, not open decisions.

### 11.1 Approved flow and boundaries

> P102 replaces the limits of this flow; the new first run is an M13 ticket.

- **Welcome, first native launch only.** Show one lightweight welcome with the F illustration, short
  copy and one primary **Get started**; no forced carousel or multi-page tutorial. Optional **Language &
  appearance** opens a styled pirc sheet (use the P2-1d shared sheet wrapper, or extract it early if
  needed; E22 grouped rows/check/switch; UI gate) offering language (system / English / Traditional
  Chinese), appearance (system / light / dark), text scale (0.9 / 1.0 / 1.15 / 1.3) and motion effects
  (follow system / full / reduced / off, default **follow system**). Changes apply immediately via
  `languageProvider`, `themeModeProvider`, `textScaleProvider` and `motionPreferenceProvider`, persist
  locally, and stay when the sheet closes; Back closes the topmost sheet first. No permission prompt.
  Welcome is native-only (`!kIsWeb`); Web has no native welcome or pairing gate. Saved pairing/existing
  data skips welcome; an incoming deep link skips the intro; later launches, unpair and re-pair go
  directly to pairing, with the expired notice when applicable.
- **Coherent pairing screen with one primary action per state.** On supported mobile with
  `scannerProvider != null`, **Scan QR code** is primary and manual link entry is a secondary inline
  expansion that is smooth (`PircMotionPolicy`: standard, reduced 150 ms fade, off jumps),
  keyboard-aware (`MediaQuery.viewInsets`), focuses the field and preserves typed input across
  open/close, rotation and resize. On desktop or builds without a scanner, manual entry is expanded by
  default with **Pair** primary and no scan button; errors stay inline with input preserved for retry.
  Keep existing v1 link paste, deep-link/QR and v2 until M11's v2-only cutover, without changing
  protocols, capability gates or routes. Since M11 step 8, v2 takes the primary place described here
  (scan, or the address as the manual entry) and the v1 link is the secondary mode/panel, with one
  primary per active state; keep all
  existing states/reasons: address/name validation, creating, waiting for browser approval, approved
  awaiting the 6-digit code, claiming, wrong code with attempts left, denied, expired, failed/429/409,
  browser failure, retry/start again, and the Web approval page pending/approved/denied/expired; restart
  clears stale requests without duplicates. Keep existing widget keys or update tests in the same
  commit.
- **Deep links, re-pair and success.** (The links were removed with pairing v1 on 2026-12-26, M11
  step 17; the rest of this item still applies.) Initial and runtime `pirc://pair` links bypass welcome even on
  first launch, show only the host confirmation and require explicit Pair; never auto-pair, send a
  request or save a token before confirmation. Keep the token confined to the pairing input/controller
  and never show it in notices, errors, semantics or logs. Keep re-pair and expired notices and distinct
  v1/v2 errors. Show success only after the token is saved and `ConnectionPhase.online` is real; never
  timer-driven. Failure keeps input/error. Success returns to the normal router honoring
  `startTabProvider` without forcing Chat, clearing existing account data/preferences/drafts or
  resetting the first-launch marker. Do not request notification, overlay, calendar or other permissions
  in welcome, pairing or after success; notification permission remains in **Settings → Notifications**
  (currently the only `requestPermission` caller); do not add an onboarding-first-question prompt.
- **Help and deployment docs.** A secondary Help action opens a styled pirc sheet with concise pairing
  prerequisites and links to `docs/deploy/reverse-proxy.md#device-tokens`,
  `docs/deploy/troubleshooting.md` and the first-pot/pairing notes in `docs/deploy/quickstart-linux.md`.
  Reuse the existing browser-with-copy-fallback pattern; never use an unadapted dialog or include
  tokens/secrets in help.
- **First usable Chat empty state.** On a real successful `chatListProvider` load with no pots/entries
  and no active search/filter, show localized copy and one primary **Create first pot** opening the
  existing `chatLocation(newPotKey)` → `chat/new_pot_screen.dart` flow. Never replace loading,
  failed/`NotConnected`, offline-stale data, active search/filter or pre-existing account rows. Preserve
  account data, drafts, preferences, `gatewayUrl` and `startTabProvider`; only a Chat view actually
  shown uses the empty state.
- **F avatar illustration and motion after stage 3/G2.** Before stage 3b use a static brand visual only.
  After stage 3/G2 use the shared F avatar painter with a fixed internal appearance (not a Gateway pot
  record or user editor) and existing motion policy: gentle idle blink only (never work breathing);
  thinking for active checking/creating/claiming; awaiting for browser approval, code entry or deep-link
  confirmation; success only on real paired/online state (a brief done crescent may play once); failed
  uses existing failure/error vocabulary plus text reason and retry; reduced/off static; system limits
  take priority; midway changes/foreground/off-screen show latest state with no replay; stop tickers
  when hidden/background; readers get equivalent status text; no extra permissions or haptics.

### 11.2 Stage split and dependencies

| Part                        | When and dependencies                                                                                           | Scope                                                                                                                                                                                                                                                                                                                                                          | Completion                                                                                                             |
| --------------------------- | --------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| Stage 1 pairing styling     | Before G1, inside stage 1; depends on stage 0 and P0-2c/P0-2d                                                   | Style only the existing pairing controls, fields, notices and keyboard fit using existing behaviors; keep v1 paste/scan/deep link, optional v2/approval states, widget keys, protocols/gates and P1-1e's pairing route exemption. No new one-primary composition, inline expansion, help sheet, startup/welcome/marker/preferences wiring or empty-state flow. | Existing pairing tests and affected light/dark/locale/keyboard-resize goldens pass and are reviewed under the UI gate. |
| Stage 2b net-new onboarding | G1 owner-accepted 2026-12-18; depends on stage 1, shared styled sheet/buttons from 3.1 and existing preferences | First-launch marker/routing, lightweight welcome, preferences sheet, one-primary pairing composition, inline keyboard-aware expansion, help/docs, real-status success, notices and first-usable Chat empty state; static brand visual only.                                                                                                                    | Owner-accepted 2026-12-18; Web has no native gate; no protocol/capability/backend-storage change.                      |
| Stage 3b F avatar motion    | After stage 3/G2; depends on stage 3 F painter/geometry and motion policy                                       | Connect F avatar illustration and §11.1 idle/thinking/awaiting/success/failed motion to welcome and pairing.                                                                                                                                                                                                                                                   | §11.4 acceptance passes; owner review.                                                                                 |

M11's v2-only cutover is a separate dependency; until then keep v1 and optional v2 as above.

### 11.3 Files, tests and goldens

- **New implementation files:** `apps/app/lib/src/first_run/first_run.dart` (native first-launch gate,
  local marker via existing `SharedPreferences`/`PrefKeys`, deep-link bypass and routing; no
  Gateway/account state) and `apps/app/lib/src/first_run/welcome_screen.dart` (welcome + preferences
  sheet). Stage 3b shares `first_run/onboarding_avatar.dart` between welcome, native pairing and
  the success toast. While a new pairing connects, `LoadingOverlay` replaces its spinner with
  the thinking avatar. Only the online notification shows the done crescent. When the keyboard
  leaves less than 600 logical pixels of height, the form omits the illustration so the primary
  action stays within reach.
- **Modify:** `apps/app/lib/src/connection/connection_screens.dart` (pairing styling and stage 2b
  composition/inline/help/success/notices; keep protocols); `pairing.dart`, `pairing_v2.dart` and
  `connection.dart` only for presentation/real-status exposure if needed (keep parse/inbox/controllers,
  validation, v2 state machine, gates); `router.dart` (native-only first-run gate/route without a
  pending deep link, Web unchanged without gate, `/pair` still exempt from P1-1e transitions);
  `app.dart` only for wiring; `preferences.dart` reuses existing providers/defaults;
  `connection/storage.dart` adds the local first-launch key to `PrefKeys` (existing `SharedPreferences`,
  not secret/Gateway); `chat/chat_list_screen.dart` empty state and Create first pot via `newPotKey`;
  `l10n/app_en.arb`, `app_zh.arb` and generated `app_localizations*.dart` via `flutter gen-l10n`;
  `settings/pairing_approval.dart` only if the restyle touches the Web approval page. Update
  `docs/deploy/reverse-proxy.md#device-tokens`, `docs/deploy/troubleshooting.md` and
  `docs/deploy/quickstart-linux.md` when implemented. Stage 3b uses the shared
  `packages/pirc_ui/lib/src/components/pot_avatar.dart` created in stage 3; do not duplicate
  constants or add a Gateway appearance record.
- **Tests (implemented pending final acceptance):**
  `apps/app/test/onboarding_avatar_test.dart` checks the blink, gaze, waiting nudge, static
  expressions, motion preferences, visibility and lifecycle. `pairing_avatar_test.dart` follows
  link confirmation, scanning, browser approval, code claim, failure and retry with fake services.
  `apps/app/test/first_run_test.dart` plus `first_run_preferences_app_test.dart`,
  `welcome_screen_test.dart` and `pairing_help_test.dart` cover one-time native welcome/Get
  started/preferences sheet defaults, immediate application, persistence and Back order; later
  launches, unpair, expired/re-pair direct pairing; existing paired data and `startTabProvider`
  unchanged; initial/runtime deep links skip intro, show host confirmation without request/token save
  until Pair, and keep tokens out of visible notice/error/semantics; Web has no welcome/pairing gate;
  `FakeNotifications`/`FakePush` show no permission prompt or overlay page during onboarding; real-load
  Chat empty state and existing new-pot flow; keyboard/resize/rotation input preservation and mid-frame
  motion. `apps/app/test/first_run_golden_test.dart` covers light/dark goldens at `goldenWidths`
  (375 / 700 / 1000 / 1300) for welcome, preferences sheet, scanner-capable and manual/no-scanner
  pairing, pairing help and fallback, pairing success, keyboard/large text, resize and Chat empty
  state. `apps/app/test/pairing_zh_golden_test.dart` covers the zh-TW phone welcome/pairing light/dark
  subset. The repository keeps only compact mobile light/dark baselines; full sizes and states are
  exercised externally per owner with `PIRC_GOLDEN_REVIEW_DIR` set to an absolute directory outside
  the repo. Update affected existing goldens in `screens_golden_test.dart` (`pairing <width> <mode>`
  test names) and `m8_golden_test.dart` (`pairing_v2_*`, `pairing_approval_*`) after review, and
  record UI-gate references/components/states added.
- **Existing tests to extend/update:** `connection_test.dart`, `pairing_v2_test.dart`,
  `pairing_approval_test.dart`, `chat_test.dart`, `locale_test.dart`,
  `interaction_preferences_test.dart`, `app_shell_test.dart`, `rotation_test.dart`,
  `settings_test.dart`, `panels_test.dart`, `credentials_test.dart`; seed the first-launch-seen marker
  where tests assume direct pairing, and keep all existing v1/v2/401/expiry/data/first-tab coverage.

### 11.4 Acceptance

- [x] Stage 1 pre-G1: existing pairing surface styled only (controls, fields, notices, keyboard fit)
      under UI gate/P0-2d; existing v1/optional v2/approval behaviors, widget keys, protocols/gates and
      P1-1e pairing route exemption unchanged; existing tests and light/dark/locale/keyboard-resize goldens
      reviewed.
  - Done: `d1918800d`.
- [x] Stage 2b post-G1 (owner-accepted 2026-12-18, owner-attested): first native launch welcome only, re-pair direct, deep links skip
      intro and require explicit confirmation without auto-pairing or token leaks; preferences sheet
      defaults/applies; coherent one-primary pairing with scanner/manual inline expansion preserving input,
      help/deployment docs and all v1/v2/approval/timeout/retry states; real-status success; no permission
      cascade; first-usable Chat empty state after real load uses existing new-pot flow and preserves
      data/first tab; Web has no native gate; no protocol/capability/backend-storage change; new
      light/dark/locale/keyboard/resize tests and goldens pass.
- [x] Stage 3b post-stage 3/G2 (owner-accepted on a device 2026-12-19, owner-attested): F avatar illustration (gentle idle blink, no
      work breathing; thinking/awaiting/success/failed tied to real states); reduced/off static, no late
      replay or off-screen/background ticker; tests/goldens reviewed on device.

### 11.5 Open questions

None open as of 2026-12-18. Owner decisions:

1. **Help documentation destination (resolved 2026-12-18).** The help sheet opens the public GitHub
   deployment documentation links (`docs/deploy/reverse-proxy.md#device-tokens`,
   `docs/deploy/troubleshooting.md`, `docs/deploy/quickstart-linux.md`) and keeps the copy-address
   fallback. No hosted app help URL, server route or protocol is added.
2. **First-launch marker reset policy (resolved 2026-12-18).** The marker stays device-local in existing
   `SharedPreferences`/`PrefKeys`, kept across unpair/re-pair and cleared only by uninstall/app-data reset.
   There is no Settings control or other in-app flow to show welcome again. No Gateway/account-synced
   storage is added.

---

**Follow-up separate topics**: a unified, de-duplicated entry for pending items; a summary of related work activity; quoting a specific message. Define the data, routing and permissions after F's core feel is accepted. Do not add extra persistent explanation rows in this round.
