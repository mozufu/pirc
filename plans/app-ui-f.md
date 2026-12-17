# 3.2 | Pot appearance, chat motion and interaction feel

[M13](polish.md) · [P72](README.md) · [3.1 Shared UI plan](app-ui-consistency.md) · [Whole-app style acceptance](app-ui-consistency.md#ui-gate) · [Client](client.md) · [pots](pots.md)

**2026-12-17 | Decisions confirmed; not yet implemented or verified on a real device.** E decides layout and flow. F adds appearance, motion and feedback. State is conveyed by motion and expression. Text is kept for content, confirmed progress, risks that need a human decision, and next steps. The interface stays quiet. The pot that is being interacted with is the motion focus.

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

| Stage | Work and dependencies                                                                                                                                                                                 | Completion condition                                                                                                                                                                                                                                                                                                                    |
| ----- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0     | Bring in F sources, update rules, P0-1 generator and preference model                                                                                                                                 | A clean checkout can rebuild. Value and vector tests pass                                                                                                                                                                                                                                                                               |
| 1     | P0-2a–g shared styles, menus and pickers, existing pairing surface restyle ([§11.2](#112-stage-split-and-dependencies)), P0-3 connection prompt                                                       | Light and dark expanded states reviewed against the design. Existing pairing surface passes the UI gate and P0-2d (v1 + optional v2 states; no new welcome routing yet). Reconnect keeps the draft, panels and reading position                                                                                                         |
| 2     | P1-1 routing, back and avatar anchor → **stop at G1** → P1-2 right column → P1-3 sidebar                                                                                                              | Pass G1 on a real Android phone and a portrait tablet before continuing. Emulators and golden tests do not substitute                                                                                                                                                                                                                   |
| 2b    | First-run onboarding: welcome, first-launch routing, coherent pairing flow, preferences sheet and first-usable Chat empty state (**after G1**, [§11](#11-first-run-onboarding-and-first-usable-chat)) | §11.8 acceptance: welcome only on first native launch, re-pair direct, deep links skip intro, real-status pairing success, empty Chat opens the existing new-pot flow; light/dark/locale/keyboard/resize tests and goldens pass; no protocol/capability/backend-storage change; Web has no native gate. Not accepted until owner review |
| 3     | F-01–03, 05 drawing and state resolution, first wired to controllable fake data                                                                                                                       | Four layouts, light and dark, small sizes and intermediate frames. Real list / DM / group prototypes reviewed, G2                                                                                                                                                                                                                       |
| 3b    | First-run F avatar illustration and semantic motion, connected only after stage 3/G2 ([§11.7](#117-f-avatar-illustration-and-motion-after-stage-3))                                                   | Idle blink only (never breathing); thinking/awaiting/success/failed follow real pairing states; reduced/off static; no extra tickers or permission prompts; tests and goldens pass                                                                                                                                                      |
| 4     | F-04 appearance editing, image and Gateway storage                                                                                                                                                    | Two devices read back the same. Cancel, failure and conflict do not overwrite the saved appearance                                                                                                                                                                                                                                      |
| 5     | Reply state, expression, work and handoff association, stop contract                                                                                                                                  | Gateway → Dart → fake connection end-to-end scenarios. Empty data, out-of-order, reconnect, refusal and cancel                                                                                                                                                                                                                          |
| 6     | F-06–09 DM, long text, group, avatar movement                                                                                                                                                         | Three dots to message, collapse to full text, and a gesture cancel does not interrupt reading. Real-device feel, G3                                                                                                                                                                                                                     |
| 7     | Work cards, handoff, UX-07 complete / failed / cancelled / unknown                                                                                                                                    | Works do not interfere with each other. Real results and allowed actions are correct                                                                                                                                                                                                                                                    |
| 8     | UX-01, 02, 04 input, keyboard, haptics, long press / right-click                                                                                                                                      | Input method, draft, selection, attachments, focus and feedback counts are correct                                                                                                                                                                                                                                                      |
| 9     | P2-1–4 shared migration, UX-03 search filter, tabs                                                                                                                                                    | Audit unadapted controls, duplicate prompts and replays. Acceptance of open states across the whole screen                                                                                                                                                                                                                              |
| 10    | UX-06 work hierarchy, P3 font size / loading / long list / streaming                                                                                                                                  | Regression of permission and control semantics. Measure the before/after difference                                                                                                                                                                                                                                                     |
| 11    | UX-05 cross-layout final acceptance, recording comparison, performance and battery, G4                                                                                                                | §10 has evidence for every item. Untested items are listed as pending                                                                                                                                                                                                                                                                   |

The UX-05 layout rules apply from stage 0. When a shared control is created, apply the formal style at once. Do not place a default control first and fix it in stage 9. G1 follows the gesture, back, rotation, recording and failure-fix conditions of [3.1 P1-1](app-ui-consistency.md).

## 3. Shared motion and preferences

- [ ] Align the F documents, the necessary prototypes and their dependencies, the geometry, the representative images and the index of the five recordings with `docs/design/`. Update the README, decisions, rules and component examples. When merging tokens, compare key by key and keep the existing E calls. Add `motion`, `pot`, light and dark badge colors, 20 / 32 avatars, the 280 crop area and the 60×32 tab indicator block. State the data authorization scope and the actual storage location in the handoff index.
- [ ] `packages/pirc_ui/tool/generate_tokens.dart` both validates and generates times, curves, geometry and badge anchors. Fill in the times, ratios, offsets, contrast, random ranges, collapse thresholds and typing thresholds that the prototype has but the JSON does not list. Keep ms, ratio, logical px and 100-grid coordinates distinct. An invalid path, a duplicate name, an undefined form, or a color missing a light or dark value makes the check fail. Never edit generated output by hand or write a separate set of constants in a page.
- [ ] `packages/pirc_ui/lib/src/motion.dart` provides one unified policy. `apps/app/lib/src/preferences.dart` and `settings/basic_pages.dart` store the local interaction preferences. Appearance data is stored with the pot in the Gateway. Settings use grouped rows, a selected check and shared switches. Menu expansion also follows the UI gate.

| Setting                             | Default and boundary                                                                                                                                                                               |
| ----------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Motion effects                      | Follow system / Full / Reduced / Off. The effective strength is the lower of what the system allows and what the App selects. When off, no visual transitions, loops or per-character display run. |
| Avatar movement                     | On. Skipped for reduced motion, off, no visible start or end point, or both columns visible at once.                                                                                               |
| Show replies character by character | Off. It is a way of displaying content that has already been received. It does not fake streaming and does not block the next step.                                                                |
| Allow pots to express proactively   | **Off**. When on, it applies only to current chat events received afterward. Turning it off removes proactive expressions immediately.                                                             |
| Natural idle motion                 | On. Turning it off stops only the idle blinking and the special small actions.                                                                                                                     |
| Haptic feedback                     | On. Only on devices where the system supports it and allows it. Separate from visual motion.                                                                                                       |

**Motion semantics**: breathing = work; three dots = reply; float-in = new content; expand/collapse = details; push-in = next level; slider = switch; ring closing into a check = completed successfully; short shake = invalid; dimmed and still = paused / unavailable; background flashes only once = needs attention. Never use repeated flashing, glow, glass or decorative floating orbs to draw attention.

**Reduced motion**: push-in, float-up and bubble growth only fade for 150ms. Eyes, avatar position, handoff label and completion icon go straight to the end. The static three dots, the full ring and the static eye shape of each state can still be told apart. When off, even the fade is dropped. Switching the preference midway, the App returning to the foreground, and coming back from off-screen all show the latest facts, with no catch-up replay. Gesture results, sending and data updates must not depend on an animation ending.

## 4. Avatars and expressions (F-01–05)

### 4.1 Drawing, sizes and natural rhythm

- [ ] Under `packages/pirc_ui/lib/src/components/`, use `avatar.dart` as the entry point, and separate the ordinary user avatar from the pot painter. The pot uses `CustomPainter`, a local `RepaintBoundary`, at most one on-demand ticker, and a bounded path cache. Avoid re-laying out the whole list on every frame, rebuilding providers, repeatedly decoding images, or a full-layer `saveLayer`.
- [ ] 12 basic shapes (soft, circle, rounded square, capsule, cloud, flower, cookie, four-point star, hexagon, triangle, drop, rhombus), 8 special shapes (flower pot, pudding, slime, ghost, sprout, apple, gummy, cat ears), and a random shape that is the same for the same seed. First compute the usable area, eye distance and anchors. Merge the body and part outlines, then draw the outline. A stacked outline extends 2.4 outside, takes the actual background color, and does not use a shared round frame to cut a notch.
- [ ] The long capsule has fully round ends. Eyes use a 12-point path with the same direction and start point. `eyeMorph` morphs directly in 320ms. If the target changes midway, it continues from the current path. The spiral and symbols such as the question mark and exclamation mark are drawn separately. Forms serve states and expressions. No eye-shape menu is provided.
- [ ] Verify 20 (handoff), 28, 32 (stacking), 36, 48 and 88 logical px. At ≤32, eyes are enlarged 1.3 times and limited by the narrowest point. Eye color is picked automatically for light/dark contrast. Where an ink or grayscale color cannot be used on a dark background, first adjust the displayed brightness slightly. Use a thin outline only if it is still hard to see. Never change the stored color value. Verify that there are no seams or clipping in light and dark lists, bubbles, where badges intersect, and when ears / leaves rotate.
- [ ] Base blink 5.6s, work blink 6.4s, breathing 2.4s, thinking 4s, replying 0.9s. Idle intervals are staggered within 4–9s, with a very low chance of a double blink. The breathing period, gaze dwell and special-action interval vary slightly. Initialize the phase per pot. Tests may pass a fixed clock and random source. Animation randomness must not change the appearance seed. It does not follow the cursor.
- [ ] In a list, keep only the work breathing and the staggered blinking. History avatars are completely still. Special actions play only for a visible large avatar at idle. The flower pot has none. Pudding, sprout and cat ears may react once when a message is received. A group animates only the live speaker. When scrolled out of view, in a hidden tab, or with the App in the background, stop the ticker and wake-up timers. Do not rely only on dispose.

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

- [ ] **State > behavior > personality**. A question triggers "?". A failure that needs handling triggers "!". System block, pending approval, refusal and error must not be covered by a personality expression. F's 13 forms serve as an internal whitelist. Proactive types are off by default. When on, only the proactive types within the spec are allowed. Asleep and sweating are not used by default. Only the latest valid one plays, for 1–2s. A repeated event plays only once. Unknown values are ignored. An expression must never decide success, payment, authorization or a tool trigger.
- [ ] The creature no longer stacks a green dot. Solid color / image carries at most one badge at a time, in this order: shut down > quota used up > waiting for you > typing > working > paused > group host. The group host's gold background with a white crown appears only in a group. The badge follows the shape anchor: minimum 14, ratio 34%, 1.55 times for capsule width, outer ring 2. First exclude behaviors that are no longer valid.
- [ ] Semantics: a valid avatar reads "name, state". The three dots read "so-and-so is replying". The same state is announced only once per zone. Short expressions and decoration are skipped. For a failure, a refusal or something that needs a decision, keep a clear reason and an actionable entry. Do not rely on color or animation alone.

### 4.3 Appearance editing and storage

- [ ] `apps/app/lib/src/chat/{pot_form,pot_draft,new_pot_screen,pot_settings_screen}.dart`: creating and settings share `PotLookForm` / `AvatarPicker` and the draft. The preview is fixed at the top and shrinks as the page scrolls down. Below it are shape pictures and color swatches that can be tapped directly. More shapes use a grid sheet in the same style. Use a selected check and inner frame, large-text labels, screen-reader names and keyboard focus. Avoid listing 20 shapes as dropdown text.
- [ ] A new pot first staggers across 8 colors, then across shapes. Reuse only when the combinations are exhausted. Solid color keeps 5 colors. Random pairing changes only color, shape and the random-shape seed, and offers undo of the last one. Switching source keeps the draft. Cancel writes nothing. Done commits only once. If the response fails, keep the preview and the editing. On a revision conflict, fetch again first. Never overwrite silently.
- [ ] Images keep using `platform/files.dart` to pick, replacing the direct center crop in `pot_draft.dart`. The 280 crop area has a dark mask outside, a white border, and thirds lines while dragging. Drag, two-finger pinch or scroll wheel 1–3 times, zoom about the focal point, and clamp to the edges so no white shows. Brightness −50 to +50. Support reset, change image, cancel and done. The 88 / 48 / 28 and dark-background previews share the formal painter.
- [ ] `crates/pirc-gateway/src/pots/store.rs` currently limits `avatarColor` to 1–5. Adjust together the database constraints, input validation, read and write, list summary, activity snapshot and `packages/pirc_client/lib/src/api/pots_api.dart`. The appearance source, swatch ID, shape ID, required seed and image reference use explicit types, with the validation pattern and value range. Do not widen the valid range of the ordinary account / group swatches. Check the snapshots and references after export, archive and delete.
- [ ] For images, store the permission-controlled original, the relative center coordinates, the scale, the brightness and a 512×512 PNG thumbnail. The thumbnail does not bake in the shape. It is clipped at display time, so changing the shape does not need a re-upload. `images.rs` checks size, decode limits, owner, replacement, and reclaiming of uncommitted files. On two devices, verify that the same parameters give the same composition. Cancel, read failure, removal and repeated saves must not leak or wrongly delete a shared image.

## 5. Reply lifecycle and data contract

**Current state**: `chat/thread_data.dart` re-reads after receiving `threads_changed`. `PostedMessage.woken/refused` in `threads_api.dart` indicates the wake-up result. `pot.status == working` is the overall work state. None of the three can prove that a particular message is being answered. `ThreadMessage` has `threadId/id/seq` and can serve as a stable anchor. Reading whole messages currently does not mean that per-token streaming is supported.

**Where to change**: in the Gateway, `pots/threads.rs`, the wake-up / run lifecycle, `pots/work.rs`, handoff handling, `sockets.rs` and capability announcement. In Dart, `threads_api.dart`, `pots_api.dart`, the hint subscription and `ThreadController`. The names in the table below are semantic contracts. Before wiring, align them with the existing hint + re-read architecture, the API docs and the P71 capability negotiation. A hint only prompts a read. A raw hint is not treated as a success receipt.

| Semantics                      | Required data and rules                                                                                                                                                                                                                                                                                                                             |
| ------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `thread.typing`                | Thread within the owner's readable scope, pot, reply / run, trigger message, stage, increasing version, expiry time. Tell apart truly received, thinking, started output, ended, refused, failed and cancelled. The three dots appear only once the reply starts. The end links to the actual message IDs, and one round may have several messages. |
| `pot.activity`                 | A public short summary bound to the conversation and the work / reply ID, with version and validity period. It must not expose internal reasoning or the content of another conversation. With no data, do not guess.                                                                                                                               |
| `pot.expression`               | An optional whitelisted value linked to the chat reply, the author and the event ID. It has no behavior capability. It is not played when the preference is off. History backfill pages do not replay it.                                                                                                                                           |
| `handoff.confirmed`            | Handoff ID, source thread and message, the one who hands off, the one who takes over, work ID, confirmed version. Proposal, refusal, withdrawal and completion are kept separate.                                                                                                                                                                   |
| Stop this reply (停止這次回覆) | Explicitly names the current DM, pot and reply ID. Checks ownership, permission, state and version. The result can be queried repeatedly. A repeated stop or an expired request must not affect the next round.                                                                                                                                     |

- [ ] On first entry, reconnect and return to the foreground, first read the current snapshot and version, then apply newer state. Ignore duplicate, expired, older and other-account events. A long reply renews its validity. On expiry, clear the three dots and query the state. Never show a false failure. On disconnect, stop the loops. Leaving the page cancels the subscription. Switching account clears local state. Notifications and re-reads must follow the existing read scope.
- [ ] `woken` is only wake-up information. `refused` keeps the reason for each one. "Received" does not play without proof. Without this capability, show only the existing messages and the real work state, and hide the unavailable stop-reply action. Never use a fixed delay to simulate received, thinking, done or handoff success.
- [ ] In a DM, stop is offered only for a cancellable reply of this round. After it is pressed, lock that round, show stopping, and wait for the host to confirm. When finish and cancel race, the latest terminal state wins. Delivered messages stay. Unsent drafts stay. If the response is lost, only query the state and do not resend. When it cannot abort precisely, do not fall back to calling pause pot, and do not stop background work, other threads or other members of the same group.
- [ ] Test the real Gateway flow and `FakeGateway`: A/B at the same time, two threads of the same pot, a previous round arriving late, the message arriving before the end, wake-up only with no output, refusal, disconnect, reconnect, expiry, permission revoked, repeated stop, cross-account refusal. Verify that stop acts only once and that fake-data injection does not enter the production UI.

## 6. DMs and groups (F-06, 08, 09)

### 6.1 Entering, going back and avatar movement

- [ ] `chat_list_screen.dart` → `pot_conversation_screen.dart` → `pot_profile_screen.dart` → appearance editing use the same pot identity and a visible start / end rectangle. From the list into the DM page, the page pushes in over 300ms, the page below retreats 26%, and the black scrim is 6% in light and 30% in dark. Going back takes 200ms. The avatar uses linear interpolation: 340ms enter on the way out, 260ms standard on the way back. Other levels follow the same rule.
- [ ] `?open=` and `NoTransitionPage` do not guarantee that `Hero` is triggered. Reuse the P1-1 controller and the pane progress of `AdaptiveScaffold`. Where the durations differ, split the same timeline into segments. While dragging, it follows the finger. Draw the flight only once. Keep the size at both ends, and hide the original image and the duplicate semantics. Cancel restores the original page, the focus and the avatar. Completion commits the return only once.
- [ ] In these cases, retract the overlay and show the correct endpoint directly: deep link, the list source scrolled out, data reordering that makes an endpoint disappear, rotation, crossing a breakpoint, very fast taps A→B, two columns side by side, or reduced motion. With no matching avatar, do not fly in from a corner. Turning off avatar movement does not affect normal page navigation.

### 6.2 Send → three dots → reply

1. In `ThreadComposer`, pressing send shrinks it to 0.94 over 150ms, with the background color over 250ms. A confirmed new own message goes from 18 → 0 at the bottom, scales 0.98 → 1, and fades in over 300ms. A failure does not pretend to be delivered. When it can be stopped, the arrow moves up, shrinks and fades over 150ms, and the stop icon rotates in over 250ms. Only one semantic and one hit area remain. The DM input draft does not disappear because the button changes shape.
2. After a real reply state for the current thread is received, the first-round threshold is **250ms**. If the formal message arrives, or the reply is cancelled or invalidated, within the threshold, skip the three dots. Never delay content to finish an animation. The ordinary loading threshold of 300ms and the reply threshold are separate. The timer is bound to the reply ID and is cleaned up on page switch and on end.
3. The three-dot bubble is 40 high with a minimum width of 62. The bottom-left radius is 6 and the others are 18. Dot diameter 6, gap 4, 1200ms per cycle, 150ms offset between dots, maximum rise 4. Only in an already open DM header, and only when there is really a summary, expand one row with a 12px small spinner and the summary. A height of 16 is the baseline for the normal font size and may grow for large text. A summary change replaces it locally. Do not add a persistent "is replying" text, and do not replace the list preview.
4. By default the whole reply appears in place of the three dots, growing from 0.9 to 1 from the bottom-left origin and fading in over 250ms. A fast reply with no three dots also appears in place. A normal message joins smoothly in height. For a very long one, only the collapsed preview fades in. Retract the old three dots first and then attach the content of the same round, leaving no gap. A new message is readable and copyable without waiting for the animation.
5. With character-by-character display on, the content already received is shown in batches by grapheme cluster, with 150ms to adjust the tail height. Tapping a blank area of the text being displayed shows the received content immediately, and still obeys the long-text collapse. Links, selection, long press and "Show full message" (顯示完整訊息) take priority. Tables, code and images appear as whole blocks to avoid breaking the format. Do not re-lay out the whole history for every character. A screen reader announces only once and does not read character by character.

### 6.3 Groups, handoff and multiple events

- [ ] `group_conversation_screen.dart`, `thread_view.dart`: beside the same set of three dots, show at most three 28px avatars, stacked along their shapes. Any beyond that show as `+N`. Tapping opens a list of those currently replying, in stable join order, and keeps focus when members change. Eight replying at once shows three plus `+5`. They are in the actual order in which messages arrive, not sorted by avatar.
- [ ] Aggregate valid reply IDs by thread + pot. A first join pops in over 360ms. Removal happens only when the last round ends, with 200ms to fill the gap. The same pot sending repeatedly does not bounce repeatedly. A pot that is only woken, refused, or simply doing work does not join. When someone replies and others are still replying, keep the three dots. Remove them only when the last one finishes. `@所有人` (@everyone) keeps the existing routing and visible scope.
- [ ] `thread_cards.dart`, `thread_data.dart`, `bubble.dart`: only a confirmed handoff expands a label under the message of the one who hands off (arrow, 20px avatar of the one who takes over, name, work, state), with the height growing and fading in over 300ms. The result below is updated in place. The one who takes over briefly shows "received". Only if the fact is already working does it continue into breathing. The prototype's 700ms is not treated as a business state.
- [ ] A handoff proposal, a risk, or an operation that needs approval stays on the original card. When there is no reliable message association, keep the original record and do not guess the most recent message. When a backfill page finds the source, merge by handoff ID, without inserting a duplicate card or replaying. Cover multiple works on one message, a collapsed body, a deleted source, late events and revocation.

## 7. Very long messages and reading position (F-07)

**What the user sees**: read the beginning first. At the bottom of the bubble or body there is a clear "Show full message" (顯示完整訊息) with a down arrow. One tap expands the full text in place, and the action becomes "Collapse" (收合) with an up arrow. There is no whole-page jump, no gradient covering the last line, and no tap gesture that can only be guessed.

### 7.1 Scope and first-round thresholds

- [ ] DMs, groups, own messages and pot messages, and the read-only view apply the same rule. A work conversation keeps the document layout and uses the same expand / collapse behavior at the body layer, without a chat bubble. Test together the text and rich text / mentions of `packages/pirc_ui/lib/src/components/bubble.dart` and the custom path of `ThreadMessageList.bubbleOf`. `work/timeline.dart` connects to the document blocks.
- [ ] Decide by the **actual content width, font, font scale and layout height**, not by character count. In the first round, the plain-text limit is 12 whole visual lines, and also 50% of the stable visible height of the conversation. Take the smaller of the two. Keep at least 3 lines. The preview ends on a whole line. When the text does not exceed the limit, show no control. The height baseline excludes interference from the keyboard, banners and toasts appearing and leaving, and the input box suddenly growing taller, so that opening the keyboard does not cause a collapse.
- [ ] Code, tables, images and multi-paragraph documents are presented by whole block, using the same height budget. If the first block is already too tall, show a bounded block preview and an entry to the full text. After expanding, keep the original horizontal scrolling, copy or open abilities. Do not split Markdown source. Do not break emoji, links or `@` marks. The current plain-text path is not forced to introduce a new parser because of this.
- [ ] The limit applies to the **message body**. The author, time, trust mark, handoff label, attachment actions, work result summary, errors, confirm / refuse, approval deadline, stop and check state always stay outside. Approval content, risk scope and required reasons must not be folded away.

### 7.2 Expand / collapse, selection and performance

1. In `chat/thread_view.dart` or the conversation state it belongs to, record the expand / collapse intent of this reading by `threadId + message.id` (for work, `sessionId + message.id`). Use stable IDs, not list indexes. Loading older pages, recycling and recreating, reconnecting, rotating and changing columns do not lose a manual choice. Switching account clears them. When the width or font scale changes, recompute whether the text overflows. One that was expanded manually is not folded back automatically.
2. In a reversed list, first record the visible message and its offset relative to the viewport, then change the height. On expand, pin the start of that message or the first line currently visible. Do not take the person to the end of the full text. When collapsing from the bottom, keep the preview and the entry of the same message visible. If needed, correct the scroll difference. Do not play a height animation across many screens. A short-distance expand / collapse uses `standard`. A cross-screen one only fades locally. A screen reader reports expanded / collapsed and the focus. The hidden part cannot take focus.
3. For a long text being received, stop at the preview the first time it exceeds the threshold, and afterwards only update the received data. Do not force it back to collapsed if it is already expanded or the user is selecting. Tapping the full text immediately shows the full text received so far, without waiting for character-by-character playback. Only a person who was following the bottom follows new messages. While scrolled up reading, show a small jump-to-new-message entry. Do not steal the position or wrongly mark as read.
4. "Copy whole message" (複製整則) and share get the complete original. A partial selection copies only the selected range. Search still covers the collapsed part, and jumping to a hit expands it locally first and then positions. When collapsed, clean up the hidden selection handles. Keep the original semantics of links, code copy and the long-press menu.
5. Plain text is measured only up to the limit plus one line. A document is built lazily by block, avoiding laying out the whole long text and then cropping it, or building two copies of the full text. The cache is invalidated by content version, available width, font and scale. Test with 2,000 characters, long URLs, Traditional Chinese / English, emoji, code, tables, deferred image loading, several consecutive messages and large font.

**Boundary acceptance**: with enough height, 12 lines do not collapse and 13 lines collapse. A narrow window that reaches the height limit first also collapses. Test: expand → scroll up → new message → rotate → collapse; two messages expanded separately; copy the last segment; a search hit in the last segment; streaming crossing the threshold; work approval still operable. Compare the first-line coordinate and the message ID, not just that a button exists. A short message leaves no blank space.

## 8. Input, search and cross-layout (UX-01–05)

### Keyboard and composer

- [ ] Check together `ThreadComposer`, `work/composer/composer.dart`, `work/new_conversation/` and the attachment row. The keyboard inset is consumed by only one layer. Do not apply a second displacement. Multi-line input grows by content over `standard` 250ms, first capped at six lines or one third of the available height. At the cap it scrolls internally. With large font and in landscape, at least the current line and send must remain operable.
- [ ] Adding and removing attachments expands, collapses and fills the gap locally. Keep attachments that succeeded, per-item failures and the re-pick entry. Returning to the foreground, changing columns, opening and closing a panel, and switching back to the original conversation keep the draft, cursor, selection and attachments, and do not reset input-method composition. Enter while choosing Chinese candidates does not send. Desktop keeps the original send / newline shortcuts. If the next text is typed while sending, the receipt of the previous message must not clear the new draft.
- [ ] Test system keyboard open and close, a physical keyboard, rapid taps, pasting long text, keyboard occlusion, a reply arriving at the same time, and both the scrolled-up and follow-the-bottom modes. Back closes the keyboard or the topmost overlay first. It must not leave the page by mistake.

### Haptics and message actions

- [ ] A shared light haptic entry. Give feedback only when a segmented value changes, a switch is toggled, a long press opens a menu, a drag threshold is crossed (once), an important confirmation succeeds, or there is an explicit invalid / refusal. Do not stack it when the system already gives feedback. Swiping back and forth does not buzz continuously. A cancel does not report success. A message arriving, background completion, character-by-character display and ordinary typing do not buzz. Test off, unsupported, and the count per valid action.
- [ ] A long press, right-click or keyboard menu opens near the bubble. The selected item lifts slightly and the scrim is restrained. Tapping outside or Esc closes it in place and restores focus. Provide copy whole message, select text, code block copy, and share where available. Coordinate with native selection, links, horizontal scrolling and swipe-back. On mobile with too little space, use the pirc sheet. On desktop, use an anchored menu. Do not show the default toolbar skin.
- [ ] Quoting a specific message is evaluated separately for data association, deletion and permissions. Until it is supported, do not place a fake button.

### Search, tabs and four widths

- [ ] When search starts, the same field moves up, the title makes way, and cancel is linked with the keyboard. Results update locally, and an old request does not overwrite a new result. Clear / cancel restores the original filter and the visible items. Filtering keeps the common rows and keys, and animates only the items entering and leaving. Empty, loading and error states reuse the shared styles. Reconnecting and backfilling history do not play a float-in for new rows.
- [ ] The bottom tabs and Rail indicator block take 300ms, the icon 420ms, the text 250ms. A new badge pops lightly over 400ms, and a number change rolls up over 320ms. They follow the real count and do not replay for every progress event. Content fades and shifts 16 locally by direction over 250ms. A fast reversal finishes toward the latest target. Do not rebuild hidden tabs. Do not stack route transitions.

| Available width | Navigation and profile                                                                                                | Interaction                                                                       |
| --------------- | --------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| <600            | Full-page push, bottom bar, flies when the source is visible; profile is a full page                                  | Tap, long press, edge back                                                        |
| 600–899         | Rail fixed, content pane pushes in; profile slides in from the right at 440, Work follows its original full-page rule | Back only at the content edge; the scrim covers the Rail                          |
| 900–1199        | List persistent, content cross-fades locally, profile replaces the content pane                                       | Touch / right-click, avoid cross-column flight                                    |
| ≥1200           | List persistent, conversation width capped at 760, settings 720, right column expanded 400                            | hover, right-click, keyboard, visible focus; switching does not push a whole page |

## 9. Work and results (UX-06, 07)

- [ ] `work/pot_bar.dart`, `work/conversation_screen.dart`, `work/timeline.dart`: change ordinary coordination into a low-contrast compact row. Keep the source, the takeover entry, who has control and the stop conditions. Give priority to pending approval, pending answer, errors and the necessary next step. Work stays document-style. Do not add a pot bubble, and do not restate the same state in several places.
- [ ] Work can have both send and stop at the same time. Keep steer / queue, takeover confirmation, `canSend` and permissions. Entering from a notification, a work card or a handoff reads the latest state first. A new animation must not skip insufficient permission, handoff impact, single-use approval, stopping or delivery unknown.
- [ ] Card height and content fade in over 300ms, and the result appears in place. The shared `ProgressRing` follows the single path of F §5.7: while running, 1s per lap, the arc wraps around across the boundary. After a confirmed success is received, finish the current lap, then close into a check over 650ms. The result and the control state update immediately and must not wait for the icon to finish. A first load that is already complete, scrolling back, and reduced motion show the terminal state directly. A non-success path never passes through the check.

| Real result                                      | Display and operability                                                                                                                        |
| ------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| Completed successfully                           | The ring closes into a check once, and the result is shown directly. The success color is given only when the result is also a success.        |
| Run ended but tests failed / partially completed | Show a neutral completion and the prominent actual breakdown, such as "32 passed, 3 failed" (32 通過、3 失敗). Never leave only a green check. |
| Run failed                                       | The ring stops. Show an error symbol, the reason, and the available handling entry.                                                            |
| Stopping / cancelled                             | While the request is pending, keep waiting and prevent repeated presses. After the host confirms, show the abort icon.                         |
| Needs approval / answer                          | A waiting symbol and an actionable card. Keep the necessary text. Do not rely on color.                                                        |
| Result unknown                                   | A static pending-confirmation symbol and a query entry. Check the receipt or re-read. Never resend automatically.                              |

Test: completing at half a lap, switching page while the check is closing, retrying the same work in a new round, two works interleaved, reconnecting after a failure, unknown turning into success, and a late event after a cancel. Different works and different rounds use independent identities. The result text, the control state and the screen-reader report must not lag.

## 10. Acceptance matrix and stop points

Follow [3.1 §7 command and test rules](app-ui-consistency.md) and run only the quick checks affected by each step. New tests ship with the feature. Update a golden only after comparing it with the design and reviewing the image. Every stop point records the version, device / OS, available width, mode, recording or image file, result and unverified items. Something not yet verified must not be marked as passed.

- [ ] **G1 | Back**: P1-1 real-device stop point, see §2. Verify that cancel and complete each happen only once, with no double back, resend, lost draft or wrong focus.
- [ ] **G2 | Appearance**: add geometry, motion and legend tests in `packages/pirc_ui/test/`. Check the three seed groups in `flutter-F.md` §2.4 and the eye vectors in §3.3. Cover shape × size × light/dark, the nine states, the 13 expressions, badges, stacking, special parts, and changing the target midway through a morph. Capture at fixed times: received 270ms, the morph midpoint, and the end. Look at the real list, conversation and editing screens, not only the lab.
- [ ] **G3 | Chat on a real device**: extend `apps/app/test/` with chat, group, pot profile, handover, composer, connection, conversation and cross-layout scenarios. Verify one by one: the frame before and after the threshold, an eight-person group, long-text collapse, keyboard, stop race, offline and back. Test the contract in the Gateway and in Dart together. Record cropping, avatar flight, gestures and the input method on a real device. If it does not pass, fix it first, then go on to later motion.
- [ ] **G4 | Overall**: 375 / 700 / 1000 / 1300, across 599↔600, 899↔900 and 1199↔1200. Light and dark, Traditional Chinese / English, large font, mouse / keyboard / touch, reduced motion and fully off. Re-check the open states of the dropdown, nested menu and time picker in the [UI gate](app-ui-consistency.md#ui-gate). In normal mode, test intermediate frames. For loops, use a controlled `pump`, not `pumpAndSettle`, which waits without limit. After coming to rest, there is no extra scheduling and no off-screen repaint.
- [ ] **Reference material**: `screenshots/F-手機` 01–17, `F-外觀實驗室`, `F-圖片調整`, `F-動態語言`, plus the E tablet and desktop references. Place the five recordings "Phone - DM flow" (手機-私訊流程), "Phone - group handoff" (手機-群組交接), "Appearance - special shape states and expressions" (外觀-特殊形狀狀態表情), "Appearance - expression switching" (外觀-表情切換) and "Motion language" (動態語言) side by side with the same flows in Flutter, and mark the deliberate differences of P72. Test scenarios may inject expressions directly. The product default is still off.
- [ ] **Performance and battery**: Android profile mode on a real device. A 50-pot list scrolled continuously, with a 60fps target. Also record idle, many people in a group, long-history streaming, opening and closing the keyboard, and background then resume. Record the refresh rate, UI / raster p95, dropped-frame ratio, repaint and ticker counts, memory, and the battery difference under the same brightness / time of day / network. Rerun with the same data according to 3.1 P3-4, excluding off-screen wake-ups and whole-page re-layout.

## 11. First-run onboarding and first usable chat

**Status: owner-approved proposal for the plan only; not implemented, not verified, not accepted.**
There is no new P row. This section adds the first-run scope without changing P72,
E/C/D, the pairing protocols or capability gates. Every acceptance item below stays
unchecked until implemented and reviewed.

### 11.1 Owner-approved flow and invariants

- **Lightweight welcome, first native launch only.** Show a single welcome screen
  with a brand visual, short copy and one primary action, **Get started**. No
  forced carousel, no multi-page tutorial and no artificial delay. An optional
  **Language & appearance** action opens a styled pirc sheet. Subsequent launches,
  unpairing and re-pairing go directly to pairing; an expired pairing shows the
  pairing screen with its notice. The Web build has no native pairing gate and no
  native welcome.
- **Optional preferences sheet.** Reuse the E22 grouped settings pattern, selected
  check and shared switches in a styled pirc sheet. Use the shared P2-1d sheet
  wrapper; if it has not landed yet, extract that wrapper early rather than calling
  the framework sheet directly (UI gate and P0-2c sheet styling). It offers
  language (system / English / Traditional Chinese),
  appearance (system / light / dark), text size (0.9 / 1.0 / 1.15 / 1.3) and
  motion effects (follow system / full / reduced / off; default **follow system**).
  Changes apply immediately through the existing providers (`languageProvider`,
  `themeModeProvider`, `textScaleProvider`, `motionPreferenceProvider`), survive
  restart, and closing the sheet keeps them. It adds only those pre-existing local
  preferences; no Gateway profile, account or protocol storage.
- **One coherent pairing screen with one primary action per state.** Keep existing
  v1 link paste, deep-link and QR scanning and the optional v2 browser-approval
  flow until M11's separate v2-only cutover. Do not change the v1/v2 protocols,
  `pairingV2EnabledProvider` / `PIRC_PAIRING_V2` gates, capability negotiation or
  server routes.
  - Supported mobile with a scanner (`scannerProvider != null`): **Scan QR code**
    is the primary action. Manual link entry is a secondary action that expands
    inline on the same screen, smoothly and keyboard-aware, preserving already
    typed input when it opens, closes, rotates or resizes. While expanded it shows
    the focus ring/touch target and a single primary **Pair** action for that state.
  - Desktop or any build without a scanner: manual entry is expanded by default
    and **Pair** is the primary action; no dead scan button appears. Errors appear
    inline next to the relevant field, with the entered text preserved for retry.
  - Deep links (`pirc://pair`, initial or while running) skip the intro even on the
    first native launch and show the host confirmation before pairing. Never
    auto-pair, never send a request or save a token before an explicit confirmation,
    and never echo the token in notices, errors, semantics or logs. The link stays
    confined to the pairing input/controller.
  - Re-pair and expired-pairing notices use the pirc notice style; an expired
    pairing still keeps existing local settings. Existing v1 errors (invalid link,
    refused token, app too old, unreachable, failed) keep their distinct reasons.
  - Optional v2 keeps every existing state and reason: address/name validation,
    creating, waiting for browser approval, approved waiting for the 6-digit code,
    claiming, wrong code with remaining attempts, denied, expired, failed/rate
    limits/phone limit, browser failure and retry/start again. The Web approval page
    in `settings/pairing_approval.dart` keeps its pending/approved/denied/expired
    states. Present v2 as a secondary mode/panel without competing with the active
    mode's single primary action; restart/retry clears stale requests cleanly and
    does not duplicate requests.
  - **Success only from real status.** Show the success state only after the token
    has been saved and the connection is actually online/paired; never use a timer
    or fake success. Failure keeps the editing state and error. On success, return
    to the normal app honoring `startTabProvider`; do not force Chat, override the
    configured first tab, clear existing account data/preferences/drafts or reset
    the first-run marker. Do not request notification, overlay, calendar or other
    permissions in welcome, pairing or after success; notification permission
    remains deferred to the relevant interaction (Settings → Notifications or the
    existing first-question path).
  - **Help and deployment docs.** A secondary Help action opens a styled pirc sheet
    with concise pairing prerequisites and links to the deployment documentation
    (`docs/deploy/reverse-proxy.md#device-tokens`,
    `docs/deploy/troubleshooting.md`, and the pairing/first-pot references in
    `docs/deploy/quickstart-linux.md`). Use the existing external-browser pattern
    with a copy-address fallback, never an unadapted dialog, and never include a
    token or secret in help text or diagnostics.
- **First usable chat empty state.** After a real successful load with no pots or
  entries to show in Chat (not while loading, not on error/offline/stale data, not
  with an active search or filter), show the first-use empty state with one primary
  action, **Create first pot** (localized), using the existing new-pot flow
  `chatLocation(newPotKey)` → `chat/new_pot_screen.dart`. Existing accounts with
  any pots or groups keep their normal list; loading and failed states keep their
  existing UI. Do not override existing account data, drafts, preferences or the
  configured first tab. The action only appears on Chat when the user lands there.
- **F avatar illustration/animations only after stage 3.** Until stage 3/G2 lands,
  use a static brand visual/wordmark only. After stage 3/G2, connect the shared F
  avatar painter and motion policy to the welcome and pairing states without
  duplicating constants or adding a Gateway pot/appearance record.

### 11.2 Stage split and dependencies

| Part                        | When                                             | Depends on                                                                                     | Scope                                                                                                                                                                                                                                                                                                | Completion                                                                                                                                                         |
| --------------------------- | ------------------------------------------------ | ---------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Stage 1 pairing restyle     | Before G1, inside stage 1                        | Stage 0 tokens and P0-2c/P0-2d shared controls; UI gate                                        | Visual restyle of the existing native pairing surface only: v1 paste/scan/deep link, optional v2 flow and approval page, notices, help sheet, inline keyboard-aware expansion, light/dark/locale/resize. No new welcome route, first-launch marker, preference sheet wiring or empty-state flow yet. | Existing and new pairing tests pass; light/dark goldens reviewed against the UI gate; keyboard/resize and locale verified; P1-1e pairing route exemption unchanged |
| Stage 2b net-new onboarding | After the owner G1 gate, as its own work package | G1 passed; stage 1 pairing restyle; shared styled sheet/buttons from 3.1; existing preferences | First-launch routing and local marker, lightweight welcome, optional preferences sheet, coherent pairing composition and first-usable Chat empty state; static brand visual only (no F avatar animation yet)                                                                                         | §11.8 checks pass; Web has no native gate; no protocol/capability/backend-storage change; owner review before acceptance                                           |
| Stage 3b F avatar motion    | After stage 3/G2 only                            | Stage 3 F avatar painter/geometry and motion policy                                            | F avatar illustration and gentle idle blink, thinking/awaiting/success/failed semantics hooked to real states, reduced/off behavior; no breathing                                                                                                                                                    | §11.8 tests/goldens pass; no extra ticker/permission prompt; owner review                                                                                          |

### 11.3 Welcome and preferences details

- Welcome appears only when the build is native (`!kIsWeb`), unpaired, has no saved
  pairing data, the local first-launch marker is unset, and no pairing deep link is
  pending. A saved pairing with existing data skips welcome. An incoming deep link
  takes priority over welcome even if the marker is unset.
- Layout: safe area, centered content within the existing narrow form width
  (max 440), pirc tokens/spacing/typography, light and dark themes, large text wraps
  without pushing out **Get started**. Primary action is ink/`action.primary` per
  the pirc system; **Language & appearance** is secondary. No carousel indicators
  or dots.
- Preferences sheet: bottom sheet with handle, pirc background/radius, grouped rows
  and selected check or switch; opening/closing obeys the UI gate, Back closes the
  topmost sheet first, tapping outside cancels without losing already-applied
  changes, and the sheet reflows with keyboard/resize. Changing language updates
  all copy and layout direction/Traditional Chinese strings immediately; changing
  text size updates and wraps; motion default is Follow system and system reduced
  motion takes priority. No notification or system permission is requested.
- The first-launch marker is a local boolean in the existing device
  `SharedPreferences` via `PrefKeys` (`connection/storage.dart`). It is not stored
  in the Gateway, account, API or SQLite schema. It persists across unpair and
  re-pair so re-pairing opens the pairing screen directly; uninstall/clearing app
  data naturally resets it. No reset-onboarding control is included.

### 11.4 Pairing screen states and behavior

- Reuse the existing pairing controllers and security boundaries: `PairingLink`
  parsing, `pairLinkInboxProvider`, `PairingController`, `PairingV2Controller`,
  `PairingApprovalScreen`, `gatewayOrigin`, `approveAddressFor` and
  `ConnectionController.savePairing`. Do not add a pairing protocol, route, token
  store or capability.
- Screen composition: pirc top/brand area, concise instruction, active primary
  action, inline manual form where applicable, inline error/notice, secondary
  Help and optional v2 entry, loading/checking states disable duplicate actions.
  Keep stable widget keys used by tests (`pairing-link`, `pairing-scan`,
  `pairing-submit`, `pairing-expired`, `pairing-v2-*`, `pairing-approval-*`) or
  update the tests in the same commit when a key changes deliberately.
- Inline expansion: use an animated size/visibility reveal that follows
  `PircMotionPolicy` (`standard` in normal motion; reduced only 150 ms fade with no
  offset/scale; off jumps directly). The scroll view accounts for
  `MediaQuery.viewInsets` so the field/action remains visible above the keyboard;
  focus stays in the entered field, entered link/address/name survives collapse,
  reopen, rotation, breakpoint/resize and sheet close. Do not rebuild the whole
  pairing state on keyboard changes.
- Deep links: if the app is launched from or receives `pirc://pair`, take/skip the
  link as today, bypass welcome, pre-fill only in the pairing flow and show the
  host confirmation such as "A pairing link for `gateway.test` was opened. Tap Pair
  to use it." Never submit automatically, never save before the tap, never log or
  include the token in notices, semantics, help or error strings. A scanned v1 link
  behaves the same; a scanned v2 Gateway address fills the v2 address field without
  auto-submitting.
- Help/deployment docs: a pirc sheet with concise v1/v2 prerequisites and links to
  deployment docs using the existing browser/copy fallback. When implementation
  lands, update `docs/deploy/reverse-proxy.md#device-tokens` (phone pairing from
  Settings → Devices, proxy device-token route and expiry),
  `docs/deploy/troubleshooting.md` (401/expired pairing) and
  `docs/deploy/quickstart-linux.md` (first-pot/paired-app notes) so the in-app help
  and repository docs agree. Do not invent a documentation host URL in code.

### 11.5 First usable chat empty state

- Trigger only on a real successful Chat load: `chatListProvider` has data and the
  Chat list has no entries/pots to show, with no active search or filter. While
  loading, failed/`NotConnected`, offline without fresh data, or during a refresh
  that still has data, keep the existing loading/error/list behavior; never replace
  cached real rows with the empty state.
- Copy is localized and explicit, one primary action **Create first pot** (English
  and Traditional Chinese via `app_en.arb` / `app_zh.arb` + `flutter gen-l10n`).
  The action calls the existing flow (`context.go(chatLocation(newPotKey))` →
  `chat/new_pot_screen.dart`), not a new creation path or permission prompt.
- Preserve existing account data and preferences: no clearing/resetting of
  conversations, permissions, drafts, language/appearance/text size/motion,
  `startTabProvider`, or `PrefKeys.gatewayUrl`. The configured first tab is honored
  after pairing success and on later launches; only a Chat view that is actually
  shown uses the empty state.

### 11.6 Files to change (implementation map)

- **New:** `apps/app/lib/src/first_run/first_run.dart` — native first-launch gate,
  local first-launch marker read/write via existing `SharedPreferences`/`PrefKeys`,
  deep-link bypass decision and routing handoff; no Gateway/account state.
- **New:** `apps/app/lib/src/first_run/welcome_screen.dart` — lightweight welcome,
  static brand visual before stage 3, optional **Language & appearance** styled
  pirc sheet using existing preference providers; stage 3b may add the F avatar
  illustration through the shared `packages/pirc_ui` painter.
- **Modify:** `apps/app/lib/src/connection/connection_screens.dart` — restyle
  `PairingScreen`, `PairingV2Flow`, `_Problem`, `_Notice` and Help sheet, inline
  expansion, deep-link host confirmation, real-status success transition and
  expired/re-pair notices; keep protocol behavior.
- **Modify only if needed for presentation/status:** `apps/app/lib/src/connection/pairing.dart`,
  `pairing_v2.dart`, `connection.dart` — keep parse/inbox/controllers, validation,
  optional v2 state machine and capability gates; expose real saved/online status to
  the success transition; no protocol or storage changes.
- **Modify:** `apps/app/lib/src/router.dart` — native-only first-run gate/route for
  unpaired first launch without a pending deep link; keep Web behavior (`isWebProvider`)
  without welcome/pairing gate; keep `/pair` exempt from P1-1e shared transitions.
- **Modify:** `apps/app/lib/src/app.dart` only as needed to use existing
  localization/theme/text-scale/motion providers and the router first-run gate.
- **Modify:** `apps/app/lib/src/preferences.dart` — reuse existing language,
  theme mode, text scale and motion providers/defaults (motion default system); no
  new storage format or synced preference.
- **Modify:** `apps/app/lib/src/connection/storage.dart` — add the local
  first-launch marker key to `PrefKeys` (existing `SharedPreferences`, not secret,
  not Gateway).
- **Modify:** `apps/app/lib/src/chat/chat_list_screen.dart` — first-use empty state
  and Create first pot action using existing `newPotKey` flow; preserve loading,
  error, search/filter and existing data behavior.
- **Modify:** `apps/app/lib/l10n/app_en.arb`, `apps/app/lib/l10n/app_zh.arb` and
  generated `apps/app/lib/l10n/app_localizations*.dart` via `flutter gen-l10n` for
  welcome, preferences sheet, pairing restyle, help and empty-state copy.
- **Modify only if the restyle includes the Web v2 approval page:**
  `apps/app/lib/src/settings/pairing_approval.dart` (keep protocol/state unchanged).
- **Docs when implemented:** `docs/deploy/reverse-proxy.md#device-tokens`,
  `docs/deploy/troubleshooting.md`, `docs/deploy/quickstart-linux.md`.
- **Stage 3b only:** import/use the shared F avatar painter and motion policy from
  `packages/pirc_ui/lib/src/components/avatar.dart` /
  `packages/pirc_ui/lib/src/components/pot_avatar/` (created in stage 3); do not
  duplicate constants or edit `packages/pirc_ui` for onboarding before stage 3.

### 11.7 F avatar illustration and motion after stage 3

Connect only after stage 3/G2; before that the welcome uses a static brand visual
only. The illustration uses the shared F avatar painter with a fixed internal
appearance (not a Gateway pot record and not a user appearance editor) and existing
motion tokens/policy.

- **Idle / welcome / manual pairing:** gentle idle blink only. Do **not** use work
  breathing; breathing is reserved for work. Natural idle motion off stops blink;
  reduced motion stops loops at the static open-eye look; full off is static.
- **Thinking:** active local verification/requests (checking a link, creating/claiming
  a v2 request) use the thinking state without blocking input or faking progress.
- **Awaiting:** waiting for a browser approval, a 6-digit code, or explicit deep-link
  confirmation uses the waiting/awaiting look; it never turns into auto-pairing.
- **Success:** only when real connection status is paired/online; brief done state
  (crescent) may play once and then resolves to current state. Never timer-driven.
- **Failed / invalid:** refused/invalid/denied/expired/unreachable/rate-limited/
  failed states use the existing F failure/error vocabulary (for example the
  failure-mark `!` prompt and still cannot-work/closed-eye look, with no new F
  state) plus the existing textual reason and actionable retry; no green/success
  animation, no color-only meaning and no decorative expression replacing an error.
- **Reduced / off / visibility:** follow `PircMotionPolicy` and system limits;
  reduced/off show static distinguishable state shapes with no loops; switching
  motion preference midway, returning to foreground and returning from off-screen
  show the latest state with no catch-up replay; stop tickers/timers off-screen and
  in background; screen readers get the equivalent status text, not decorative
  animation. No extra permission requests or haptics are added here.

### 11.8 Tests, goldens and acceptance

- **New unit/widget tests:** `apps/app/test/first_run_test.dart`
  - first native launch unpaired with marker unset shows one lightweight welcome
    (no carousel); **Get started** marks the local marker and opens pairing;
    optional **Language & appearance** sheet opens/closes, applies and persists
    language, light/dark, text scale and motion default system; reopening shows
    selections; Back closes the topmost sheet first.
  - second launch, unpair, expired pairing and re-pair skip welcome and go directly
    to pairing; expired notice still shows; existing paired install with data skips
    welcome; existing account data and `startTabProvider` are unchanged.
  - deep link (`FakeAppLinks` initial and stream) on first launch/while unpaired
    skips intro, shows the host confirmation, emits no pairing request and saves no
    token until explicit Pair; token does not appear in visible notices/errors/
    semantics; v1 paste and scanned link still work.
  - Web (`pumpApp(web: true, saved: Saved.unpaired())`) shows no native welcome and
    no pairing gate; optional v2 capability/flag behavior remains unchanged.
- **Extend existing tests:**
  - `apps/app/test/connection_test.dart`: restyled pairing states, inline manual
    expansion/keyboard-aware layout preserving input, scanner errors, help sheet
    browser/copy fallback, v1 errors/retry, real-status success transition, help and
    pairing copy in both locales; update existing unpaired expectations to seed the
    first-launch-seen fixture where they test direct pairing.
  - `apps/app/test/pairing_v2_test.dart` and `pairing_approval_test.dart`: v2 stays
    optional behind `pairingV2EnabledProvider`; address validation, waiting/approved/
    claiming, wrong code attempts, denied, expired/timeouts, retry/restart, 429/409,
    browser failure, approval page states; one primary action per active state and
    no duplicate requests.
  - `apps/app/test/chat_test.dart`: real-load empty state with **Create first pot**
    opens existing new-pot flow; loading, failed/`NotConnected`, offline stale,
    search/filter and pre-existing pots/groups do not show/replace; start-tab and
    existing preferences/data remain.
  - `apps/app/test/app_shell_test.dart`: configured first tab survives onboarding
    success and normal navigation; `apps/app/test/interaction_preferences_test.dart`:
    sheet values use existing defaults/providers and motion system priority.
  - `apps/app/test/locale_test.dart`: zh-TW/en resolution and all new welcome,
    preferences, pairing, help and empty-state copy through l10n (no hardcoded
    strings); `apps/app/test/rotation_test.dart` and `settings_test.dart`:
    expired/unpair/re-pair notices and direct pairing without clearing other data.
  - `apps/app/test/panels_test.dart` and other unpaired flow tests: seed the marker
    where they assume direct pairing; verify 401/pairing path still returns to
    pairing (with expired notice when applicable).
  - No-extra-permission test using `FakeNotifications`/`FakePush`: pairing success
    does not call `requestPermission` or open overlay/other permission pages
    (`asked == 0`, `overlayPages == 0`); existing Settings → Notifications and
    first-question permission tests still cover the intentional prompt.
- **Goldens:** add `apps/app/test/first_run_golden_test.dart` using existing
  `goldenWidths` (375 / 700 / 1000 / 1300) and light/dark for welcome, preferences
  sheet, pairing with scanner-capable mobile layout, pairing manual/no-scanner
  layout (including desktop width), and first-use Chat empty state. Add zh-TW
  snapshots for welcome/pairing at phone width in light and dark. Update affected
  existing pairing goldens in `apps/app/test/screens_golden_test.dart` and
  `apps/app/test/m8_golden_test.dart` only after visual comparison and review.
  Include keyboard/resize widget tests (simulated `viewInsets`/field focus, widths
  across 599↔600, 899↔900, 1199↔1200 and rotation) proving the inline expansion
  preserves input and does not obscure the action. Record references/components
  reused/states added for these new screens in the UI-gate evidence note (no design
  mock exists for them).
- **Acceptance (all unchecked until done):**
  - [ ] Stage 1 pre-G1: existing pairing surface restyled under UI gate/P0-2d;
        v1 + optional v2 behavior/protocol/gates unchanged; light/dark/locale/keyboard/
        resize tests and goldens reviewed; P1-1e pairing route exemption unchanged.
  - [ ] Stage 2b post-G1: first native launch welcome only, subsequent re-pair
        direct, deep links skip intro and never auto-pair or leak tokens, preferences
        sheet defaults/applies, one-primary-action pairing and all v1/v2/approval/
        timeout/retry states, real-status success, no permission cascade, first-usable
        Chat empty state after real load uses existing new-pot flow and preserves
        existing data/first tab; Web has no native gate; no protocol/capability/backend
        storage change. Owner review required; do not mark done beforehand.
  - [ ] Stage 3b after stage 3/G2: F avatar illustration/motion connected only
        now; gentle idle blink, no work breathing; thinking/awaiting/success/failed map
        to real states; reduced/off static; no off-screen/background ticker; tests and
        goldens pass and reviewed on device.

### 11.9 Open questions and boundaries (surface before deciding)

1. **Help documentation destination.** No hosted app help URL or in-app help page
   exists in the repository today. The plan uses a styled help sheet with concise
   copy and repository deployment references (`docs/deploy/reverse-proxy.md#device-tokens`,
   `docs/deploy/troubleshooting.md`, `docs/deploy/quickstart-linux.md`); confirm
   whether the app should open a public repository/GitHub documentation URL (a new
   URL constant) or only show/copy links. Do not invent a new server route or
   protocol.
2. **First-launch marker reset policy.** The approved flow implies a device-local
   marker kept across unpair/re-pair and naturally cleared by uninstall/clear app
   data; no in-app reset is planned. Confirm if an explicit "show welcome again"
   control is wanted; that would be a separate UI/storage decision. No Gateway or
   account-synced storage is introduced without approval.
3. **Brand visual before stage 3.** Until the stage 3 F avatar painter is available,
   use a static pirc wordmark/brand visual from existing tokens. Confirm whether a
   dedicated illustration asset is expected before then; none is specified in the
   approved proposal.
4. **M11 v2-only cutover.** Optional v2 and v1 both remain until M11's separate
   cutover; this plan does not change protocols, capability gates or the v2-only
   timing. If M11 removes v1 or changes the pairing route earlier, update this
   section and its tests together.

---

**Follow-up separate topics**: a unified, de-duplicated entry for pending items; a summary of related work activity; quoting a specific message. Define the data, routing and permissions after F's core feel is accepted. Do not add extra persistent explanation rows in this round.
