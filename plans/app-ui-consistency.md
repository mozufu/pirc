# 3.1 | pirc app interaction feel and visual consistency plan

[M13 trial and polish](polish.md#step-3--owner-trial-and-polish) · [Design handoff](../docs/design/README.md) · [Client architecture](client.md)

**Status: code and some existing screens checked; changes not started.** 2026-12-16, `main@48571c22`, Flutter 3.44.4, Dart 3.12.2.
Compared with the original list's `d608714f`, `packages/pirc_ui` and `docs/design/` are unchanged. The app has added the [Android app update row](../apps/app/lib/src/updates/app_update_tile.dart) (P71). The numbers and line numbers below include that change. When they move later, look them up by class or method.

**2026-12-17 addendum (P72)**: The whole plan follows [3.2 | F integration order and decisions](app-ui-f.md). First import the F reference basis → P0-1 → P0-2 (including the open state of menus) → P0-3 → P1-1. **Only after G1 passes on-device acceptance, do P1-2 and the later work.** The statistics below are still the original baseline; re-check them when work starts.

**2026-12-19 handoff**: Owner confirmed G1 device acceptance, stage 2b and G2 on 2026-12-18 (owner-attested). See [3.2 §11](app-ui-f.md#11-first-run-onboarding-and-first-usable-chat) for the first-run flow and stage 3b acceptance.

**Stage 3b UI gate**: Keep the stage 2b welcome, preferences sheet, native pairing forms, Help sheet and non-blocking success toast. Use the shared `PircPotAvatar` and `PircMotionPolicy` with the states and expressions in F appearance lab 04–05 and motion language 01. The illustration follows the visible status text. Check scanner/manual entry, deep-link confirmation, browser approval, code entry, errors and retries, saved credentials while connecting, and the online toast. P1-1e's pairing route exemption still applies; the Web approval page has no native pairing gate.

**Stage 4 appearance review**: Open Appearance from New pot (E7) and settings (E24). Compare the editor, expanded shape grid and selection feedback with F appearance lab 01, 02 and 08. Apply P72: only shape and colour are editable for creatures. Compare image framing, drag guides, brightness and previews with F image adjustment 01–04. The current Gateway accepts `shape` only on creatures, so image previews use the circular mask and thumbnails stay square. The original and thumbnail are uploaded on Create or section Save, not when leaving the crop screen. Check cancel at each level, retry after a failed upload and reread before replacing a conflicting revision. On a Gateway without pots version 2 or later, exercise the earlier five-colour and picture picker and inspect both POST and PATCH for an absent `appearance` key.

**List and navigation review**: Use E1, E2, E18 and the portrait list as layout references. Omit separators between conversations and between work items. Use warning text without a leading diamond for pending actions, including work cards. In D21 the calendar date cells and legend use a small square for a task, gold for a missed run. Check the four tabs with and without counts: selection changes icon and label color only with press feedback; the bottom bar keeps a heavier selected label, and each icon stays centered over its label.

**Calendar view switcher**: Keep Month, Week, Day and List on one continuous track without vertical dividers. Mark the selected view with a rounded fill and stronger text. Check all four choices at 320 px in both themes.

The first batch solves shared styles, connection switching, and entering and leaving a conversation. The biggest risks are handling one back action twice, and keeping the outer key but rebuilding the inner content when the layout changes.

## 1. Check results

In the text below, `app/` means [`apps/app/lib/src/`](../apps/app/lib/src/), `ui/` means [`packages/pirc_ui/lib/src/`](../packages/pirc_ui/lib/src/), and `components/` means `ui/components/`. Tests are in each package's `test/`. New names are suggested APIs.

### Actual counts and how they differ from the original list

The Dart analyzer parsed the calls and named arguments in both `lib/src` trees. It excluded generated files, declarations, comments and `.styleFrom`, and then the call sites were checked. The counts below cover only the app by default. The numbers are **source call sites**; one shared constructor may represent many screens.

| Item                              | Current state                                                                                                 | Effect on the plan                                                                                                                                                                                                |
| --------------------------------- | ------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Buttons, without `style:` / total | `FilledButton` 62/96, `OutlinedButton` 31/37, `TextButton` 78/88                                              | 171 sites in total with no style specified. The plain constructors are 54, 27 and 74 respectively; there are also 8 tonal variants and 4 each of outlined/text `.icon`. Check secondary and danger actions first. |
| Inputs and lists                  | `TextField` 49, `ListTile` 124, `SettingsGroup` 35                                                            | Notification settings are 13 plain rows + 3 switch rows; `about_page.dart` is 9 + 2, plus the 5 state rows of `AppUpdateTile`.                                                                                    |
| Switches and segments             | `Switch` 0, `SwitchListTile` 10, `PircSwitch` 7; `SegmentedButton` 3, `Segmented` 5                           | All three Material segmented controls already set `showSelectedIcon: false`. What needs unifying is layout, motion and operation.                                                                                 |
| Top bars and chips                | `AppBar` 15 sites / 14 files, `PotTopBar` 9; `FilterChips` 2, `FilterChip` 0                                  | The two composers use `InputChip(onDeleted:)` to remove attachments. Keep the delete function. The activity page has a separate custom filter.                                                                    |
| Notices                           | `SnackBar` 31 sites / 21 files, `AlertDialog` 30 sites / 19 files, `showModalBottomSheet` 18 sites / 17 files | 4 are success notices; 27 are errors, warnings or partial completion. Confirmations, input forms and info displays must be migrated by purpose.                                                                   |
| Font size, spinners               | Numeric `fontSize:` app 85 + UI 50; `CircularProgressIndicator` 52 + 2                                        | 13 already has `secondary` and `mono.code`; 13.5 appears 24 times. `LoadingOverlay` also has 28 and a stroke width of 2.5.                                                                                        |
| Motion                            | Custom animation is concentrated in the drawer, switch, avatar and handover arrow                             | There is also the scroll animation at `work/timeline.dart:89`, plus framework default animations. The four categories do not show that the whole app has only four motion sites.                                  |

### Verified and to be verified

- **114 items passed**: 47 in `tokens_test`, `adaptive_scaffold_test` and `components_test` of `packages/pirc_ui`; 67 in `connection_test`, `app_shell_test`, `drawer_test` and `app_update_test` of `apps/app`. They cover the existing four-width layouts, list position and draft, banner display, tap-to-toggle sidebar and the update flow. The in-between frames and gestures added below are not verified yet.
- **Passed and spot-checked visually**: `settings 375 light` and `pot_profile 700 light` in `screens_golden_test.dart` both match the current baseline. The comparisons below look at the title and the scrim respectively. Language, content and width differ, so there is no pixel-by-pixel comparison.
  - [375 settings today](../apps/app/test/goldens/settings_375_light.png) has a left-aligned title; the [E22 design](../docs/design/screenshots/E-手機/E22-設定.png) is centered. The test enters `/settings` directly. The back button is verified separately in the scenario pushed from the drawer.
  - [700 profile column today](../apps/app/test/goldens/pot_profile_700_light.png) has an undimmed background; in the [834 group info design](../docs/design/screenshots/E-平板直向/③-834-直向-群組資訊.png) the scrim covers the conversation and the left tab rail. The two pages share the portrait shell; add a group info golden for the same page.
- **To be verified**: `adb devices -l` shows no connected device. Real-device jitter, predictive back, dropped frames and Markdown re-parsing have not been measured. This round did not update goldens or run the full suite. Current screens matching the old baseline does not mean they match the new spec.

## 2. Shared implementation and delivery constraints

### UI gate

**Required acceptance for all UI changes, across milestones and platforms, including UI that has no design mock, only a partly drawn flow, or was added later. Delivering framework default components that are not adapted to the pirc look is prohibited.** Where a mock is missing, fill the gap in the order below. If any item does not hold, that item cannot be closed.

1. **Find a reference first**: List the closest existing screen / prototype number, the shared components, the differences, and every next layer that will open. Reuse the pirc pattern of the same purpose first. If a component is missing, first add it to `pirc_ui` with semantic tokens, the component legend and light/dark baselines, and only then use it in a screen. Even without an exactly matching design, do not apply Material, Cupertino or third-party default skins directly.
2. **Check the whole interaction**: Check layer by layer the entry, expand, submenus, search / empty result, selected, error, loading, disabled, cancel, and focus after close. This includes long-press / right-click, selection toolbars, tooltips, date and time, sliders, scrollbars, dialogs, sheets, and overlays opened again inside them. The framework may provide layout, focus, semantics and interaction; the appearance must be fully taken over by the pirc theme or shared components. Only system UI that really leaves the app (such as the OS file picker) uses the system style; Flutter pickers are not that case.
3. **Match the style**: Surface, foreground, selected, focus, error and disabled colors; font size and weight, line height, icons, left/right alignment, spacing, radius, dividers, shadows, scrims, and enter/exit motion all use the design vocabulary. A light overlay uses only one kind of separation, and dark relies on lightness. Default tint overlays, ripples, underlines, arbitrary gradients, and shadows stacked on outlines are prohibited. Touch hit area is at least 44, 48 recommended. Large text wraps and does not push out actions.
4. **Delivery evidence**: Each changed entry point gets a widget test that actually opens, selects, cancels and returns, verifying the return value, focus, semantics and no double trigger. Each shared overlay kind and each distinct layout gets light/dark goldens of the **expanded** state, including narrow-window long text and desktop keyboard focus. Check the font and theme of the navigator the overlay actually lives in; do not look only at the collapsed field, the theme declaration or updated snapshots. Where a mock is missing, record the reference and the differences, and review the images one by one.
5. **Prevent regression**: From P0-2, add a Dart call-site scan to the existing quick checks. It reports an error for newly added direct dropdown / menu / picker / overlay entry points and points to the shared wrapper. Existing calls are listed file by file and may only decrease, never increase. Only shared implementations that have a legend and tests are allowed; exempting a whole package is prohibited. Other controls still need screen-by-screen review; the scan cannot prove a style is acceptable.

### Engineering constraints

1. Check against [P72 and F](app-ui-f.md), [E §9–10](../docs/design/design-spec-pots.md), the [design rules](../docs/design/design-rules.md), the [component spec](../docs/design/components.md), [tokens.json](../docs/design/tokens.json) and the prototype. P0-1 syncs the F timings and the compatibility names. Final actions such as send and done use ink; the few exceptions list their purpose.
2. Add visual constants as tokens first, then change the [generator](../packages/pirc_ui/tool/generate_tokens.dart) and run the generate command. Do not hand-edit `tokens.g.dart`. UI package output goes through `packages/pirc_ui/lib/pirc_ui.dart`. Routing, Riverpod and copy stay in the app. For new strings, edit `apps/app/lib/l10n/app_{en,zh}.arb`, run `flutter gen-l10n`, and verify that both locales and the interpolation are consistent.
3. Every animation is tested with normal, `disableAnimations`, and fully off. First `pump()`, then `pump(duration ~/ 2)` to check the actual position/height/color/opacity, and last check the end state. Do not assume the curve is linear. Under reduced motion, push-in, float-up and bubble growth change to a 150ms linear fade, with no offset, scale or looping; avatar flight, eye morph and handover expand go straight to the end state. Fully off puts everything straight to the end state. Changing the preference midway must also finish; gestures can still complete or cancel. Timer expiry, loading delay and network timeout are not transition time.
4. When the width, connection banner, or left/right panes change within the same session, check the conversation ID, the text and selection range, the visible message anchor, the right pane tab/path and scroll position, the fields of an open sheet, and the route count. Test 375/700/1000/1300, and also across 599↔600, 899↔900 and 1199↔1200. Test reversing the action during the switch. Hidden or exiting content must not be tappable, focusable, or read out twice by a screen reader.
5. **Get the latest state first, then confirm explicitly.** Animation completion, cancel, rebuild, back and reconnect must not trigger a send. Permissions and enabled conditions stay with the original controller. Use `FakeGateway` to verify that cancel writes nothing, confirm writes once, and status checks are read-only. "Stopping" ends according to the host state. Abnormal authorization, upgrade and sign-out flows still go through the original router gate.
6. Each independently verifiable problem under a number gets its own commit, with the widget test, any needed golden, and the design change. Split large migrations further by screen. Use English `type(scope): summary`, for example `fix(app): keep the work draft steady when the connection banner opens`. For each step, record what was run, not run, and failed. Record the device and evidence for on-device acceptance separately.

## 3. P0 | Global foundation

### P0-1 | Add tokens and a reduced-motion helper

**Location**: `tokens.json:284`, `generate_tokens.dart:112–125`. The generator currently writes `ease/fast/sheet` one by one, so changing only the JSON gives no new Dart API.

| Duration name |  ms | Curve name / control points     | Use                    |
| ------------- | --: | ------------------------------- | ---------------------- |
| `enter`       | 300 | `enterCurve`: 0.05, 0.7, 0.1, 1 | Enter                  |
| `exit`        | 200 | `exitCurve`: 0.3, 0, 0.8, 0.15  | Exit                   |
| `standard`    | 250 | `ease`: 0.4, 0, 0.2, 1          | Size, expand, scroll   |
| `fast`        | 150 | `ease`                          | Selection, fade in/out |

- [x] The table above is the shared subset. The generator produces by type from F's `motion.duration/curve/loop/press`, `pot` and geometry data, excluding the `$` description entries; keep existing `sheet/ease` calls compiling. The old avatar pulse is included as a token before the switch, and after the switch it is driven by F state. Give new sizes, offsets, gesture thresholds and opacities semantic names; do not generate ratios as `Duration`.
  - Done: `ec9633928`, `350954858`, `4e88bda7f`.
- [x] Add `ui/motion.dart`. It decides full / fade only / jump to the end by the action category, the app preference and `MediaQuery.disableAnimationsOf(context)`; the system reduce-motion setting takes priority over full. Explicit controllers end their displacement; scrolling uses `jumpTo`; spinners and the three dots are static, and the screen reader reads out the state. Do not just set all durations to zero.
  - Done: `7686523e7`, `9707f5f9b`, `a3f8ce624`; the file is `motion.dart` in `pirc_ui`.
- [x] `tokens_test.dart` keeps the file sync check. It also verifies each duration and curve, light/dark token alignment, the helper both ways (on and off), and dynamic toggling. `components_test.dart` keeps the avatar pulse/still regression.
  - Done: `ec9633928`, `7686523e7`, `9707f5f9b`.

### P0-2 | Fully adapt control and overlay styles

**Location**: [PircTheme.\_build](../packages/pirc_ui/lib/src/theme.dart#L70), [button styles](../packages/pirc_ui/lib/src/components/buttons.dart), `app/render_bridge.dart:33–39`. The theme is cached per light/dark, so `_build` must not read the window width or call `inkButtonStyle` directly, because that depends on `BuildContext`. Change the pure style factories to take tokens and fonts, so the theme and the original helper share them. Keep the renderer extension.

| Split                      | Change                                                                                                                                                                                                                                                                                                                                                                                  | Acceptance                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| -------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| P0-2a Surface and feedback | `surfaceTint` transparent, `NoSplash`, hover uses `fill.hover`, press-and-hold on a tappable row uses `fill.hoverStrong`, standalone buttons follow P2-4; check whether `overlayColor` overrides them; tooltip uses semantic background and text colors.                                                                                                                                | In light and dark themes, push a dialog and a menu and scroll an AppBar. Press-and-hold and sliding in show no flash; disabled has no highlight.                                                                                                                                                                                                                                                                                                                          |
| P0-2b Buttons              | filled uses `action.primary/onPrimary`, outlined uses ghost, text uses the text token; shared `button` 15/500, height 44, pill. Keep the danger, secondary tonal, terminal and other uses. `ghostButtonStyle` currently uses `line.strong`, `components.md` says `line.default`, and the prototype uses `--line-dark`. Start from the current helper and decide the shared border once. | Render the three button kinds with no style, `.icon`, tonal, danger, disabled and focus. Test the actual text, shape and tap target. grep only verifies call sites.                                                                                                                                                                                                                                                                                                       |
| P0-2c Overlays             | dialog uses `titleLarge` 20/600, `surface.layer`, token radius and action spacing; sheet has the same background, `panel` radius on top and a handle; SnackBar is temporarily a floating, width-limited ink pill.                                                                                                                                                                       | `me_screen:487`, `settings/pots_page:758,791` and `chat/group_info_screen:328` have local background colors; move the grouped background to the content layer. Test keyboard, narrow window and tab-bar avoidance. Never set width and margin together.                                                                                                                                                                                                                   |
| P0-2d Fields and rows      | `inputDecorationTheme` uses `surface.subtle`, `md`, no border normally, and a 1.5 accent inner border on focus; review local border, filled and error. `listTileTheme` has minimum 56, left/right 16, `row` 15/400, and subtitle `secondary` 13 muted.                                                                                                                                  | Search, pairing, general forms, error, read-only, disabled, large text and two-line. Stage 1 pairing styling covers existing controls/fields/notices/keyboard fit and existing v1/v2/approval states only (light/dark/locale per [3.2 §11](app-ui-f.md#11-first-run-onboarding-and-first-usable-chat)); new one-primary composition, inline expansion/help and startup behavior are stage 2b. The composer already has a shell; avoid stacking two fills or focus frames. |
| P0-2e Title                | AppBar uses `titleBar` 16/600, `surface.page`, `scrolledUnderElevation: 0`. Compact is centered, panes are left-aligned; decided by the outer layout. Keep settings' `surface.grouped` and the terminal exception.                                                                                                                                                                      | Compare the title position at 375 and 700. Asymmetric left/right actions are still centered. No extra back button in a desktop conversation.                                                                                                                                                                                                                                                                                                                              |
| P0-2f Controls             | `switchTheme` and `segmentedButtonTheme` align with the shared controls; unified progress components, 12 in compact titles / 16 inline / 20 for blocks, with the stroke width following the corresponding token.                                                                                                                                                                        | Test selected, disabled, light/dark and static. The outer `SizedBox` limits the size; P3-2 replaces them point by point.                                                                                                                                                                                                                                                                                                                                                  |

**Test placement**: Add UI `theme_test.dart` and test scenes that actually open dialogs and sheets. Extend `test/support/gallery.dart`, `components_golden_test.dart` and the app `screens_golden_test.dart`. Compare settings to E22, notifications to C11/30, panel to C1b, and confirmation to E25/26. Also run the renderer color and locale tests in `app_shell_test.dart`.

#### P0-2g | Dropdowns, menus, pickers: deliver the entry and the opened state together

- [x] `pirc_ui` adds a shared single-select field, action menu, time picker and reusable option row. The form version keeps validation / required hints; the settings-row version keeps the group spacing. Text, current value, the Lucide expand arrow, selected check, danger action, divider, disabled and focus styles are shared. Avoid the native underline, the default triangle, the overlay's own tint, and a full-width highlight.
  - Done: `fa37ab9b9`, `89c02ae30`, `d477afe6d`.
- [x] Menus are positioned by the trigger point, flip direction when space is short, scroll inside a height cap, and keep the current value visible. On a narrow window a long list reuses the selection sheet. Handle the keyboard, window resize, safe area, scrim and nested popups. Arrow keys move, Enter selects, and Esc / Back / tap outside close only the topmost layer, with focus returning to the entry. Cancel and "select the empty value" must be distinguishable.
  - Done: `fa37ab9b9`, `d477afe6d`.
- [x] Dropdowns: `settings/providers_page.dart`, `settings/notifications_page.dart`, `calendar/calendar_forms.dart`, `updates/update_sheet.dart`, `work/project_screen.dart`, `work/environment/environment_ui.dart`. Keep the semantics of clearing the value, validation, time zone, reopen and the update waiting period.
  - Done: `f7942eb3d`, `c36993bb6`, `e504e9872`, `80cd46e13`, `9a5d2eb66`.
- [x] More menus: `settings/providers_page.dart`, `calendar/calendar_screen.dart`, `work/{project_screen,questions,result_reader}.dart`, `work/panels/recording_player.dart`, `components/panel_tabs.dart`. Test that danger items still go to confirmation, that selecting the playback speed does not jump the progress, and that overflow tabs keep the selection.
  - Done: `80cd46e13`, `eaf8fc12f`, `f0fb0d204`, `b87fbc5c6`, `c36993bb6`.
- [x] `showTimePicker` in `settings/notifications_page.dart`: after opening, verify the dial, number input, switching between them, the time format, localization, errors and confirm/cancel. A new date picker follows the same spec. Also check the paste menu of `work/composer/attachment_input.dart`, the recording slider, checkpoint checkboxes, the context expand row, bottom navigation and scrollbars, applying the same acceptance. Split the work into batches by control family and screen. P0-2 must not be marked complete until they pass.
  - Done: `89c02ae30`, `7ed8f536f`, `93f81e0fa`, `b87fbc5c6`; the month chooser became wheels for the year and the month.

### P0-3 | The connection banner does not remount the router

**Location**: [app.dart:73–84](../apps/app/lib/src/app.dart#L73) → [ConnectionFrame:602–637](../apps/app/lib/src/connection/connection_screens.dart#L602) → `components/connection_states.dart:8–65`. Today, with no banner it returns `child` directly, and only inserts a `Column` when there is a banner; the banner wraps its own `SafeArea`. The structural difference is confirmed. State loss has not been reproduced.

- [x] In the normal connection states the structure is always `Column → hint slot + Expanded → router`, with one layer handling the top safe area once; the banner no longer takes the safe area itself. With no banner the slot height is 0. Clip expand/collapse with `standard`. On exit keep the last text; when reconnecting changes to offline, do not shrink to 0 first. Keep `liveRegion`. P2-1 reuses this slot.
  - Done: `ce3aea185`, `dab9eef78`, `20634f833`.
- [x] `hints.dart:107–124` maps a hint socket disconnect to `reconnecting`; `start()/retryNow()` at `connection.dart:193,234–249` may return to `connecting` with no connection. Test the first-launch blocking page and a retry with an existing session separately. For the latter, if it would unmount the router, keep the original tree and block interaction. Do not treat first loading, an account switch, or 401/426 as an ordinary banner.
  - Done: `4008649f3`, `d3c196621`, `9dce88e80`; M13 ticket 33 also waits before it tells about the connection.
- [x] Extend `connection_test.dart`. Use `pumpApp`, `FakeGateway` from `support/harness.dart` and `support/session_fixture.dart` to open `/work?open=s2`, fill `composer-field`, scroll up and open the model sheet. With controllable state, run two rounds of online → reconnecting → offline → online; then test a real fake-socket disconnect and retry separately. Verify the draft, focus, visible message, sheet and request count. Under a non-zero top inset, measure the slot and the content top edge. Cover half-frame, reverse, reduced motion, and a cold start with no button.
  - Done: `4008649f3`, `d3c196621`, `9dce88e80`; in `connection_test.dart`.

## 4. P1 | Entering and leaving a conversation, the right pane, and the sidebar

### P1-1 | Keep parameterized routes; let enter, exit and back share one progress

**Current state**: [router.dart:80–110](../apps/app/lib/src/router.dart#L80) is `StatefulShellRoute.indexedStack` + a `NoTransitionPage` with a fixed `ValueKey(tab)`. [TabScreen:70–116](../apps/app/lib/src/tab_screen.dart#L70) decides the back destination. [AdaptiveScaffold:123–250](../packages/pirc_ui/lib/src/adaptive_scaffold.dart#L123) has three `GlobalKey`s, `Offstage` and `TickerMode`, but when `content` becomes null it is replaced by a placeholder, so `Offstage` cannot be relied on to play the exit.

1. **P1-1a Back decision and tests**: Extract the existing `switch` as a shared destination resolver. The UI takes only whether back is possible and a callback. System Back and an edge swipe each commit once on completion. Keep `from` in `work/work_side.dart:14–35`, chat's profile/settings/handover/retire, activity's POV/thread/work/filter, and calendar. Test `open A → open B` and `open → null`; back must not always go to the list. `_DecisionOpener:293–349` clearing a one-time query does not count as a page change.
2. **P1-1b Pane transition**: Identify the switch by content identity; updating the same item does not replay it. At 375/700, content goes `+100% → 0`, the list goes `0 → −26%`, and the black scrim's final effective opacity is 6% in light and 30% in dark. Enter uses `enter`, exit uses `exit`. Provide the direction, progress, cancel, and source/destination anchors to F's avatar flight. The exiting pane keeps its original element until the end, blocks input, focus and semantics, and is unmounted only at the end. At 1000/1300 only cross-fade the content with `fast`. Do not mount two trees with the same `GlobalKey` at once. On a width change or a fast A→B→A, converge to the latest position.
3. **P1-1c Finger drag back** (P101: not on Android, where the edge belongs to the system's Back): Accept only a rightward horizontal drag that starts within about 20 logical px of the left edge of the currently active pane. In portrait, start from the content edge, not the left end of the rail. The displacement follows the finger linearly by pane width. On release, go back only if it passes 40% or the rightward velocity exceeds 700 logical px/s; otherwise spring back. Restrict where the gesture can start, and do not use a transparent layer that swallows taps. The attachment row, filters, text selection, vertical scroll and the sidebar are mutually exclusive.
4. **P1-1d Android predictive back**: `PopScope(canPop: false)` gives no per-frame progress, and `?open=` has no new route to pop either. First do a minimal verification with Flutter 3.44.4 `WidgetsBindingObserver`'s `handleStartBackGesture`, `handleUpdateBackGestureProgress`, `handleCancelBackGesture` and `handleCommitBackGesture`. Only the visible branch takes over, and only when no other consumer is at the top level. Cancel does not change the URL; commit goes through the same decision. The system gesture gets no extra local release threshold. Check the actual merged manifest and the platform progress events. If no progress is obtained, keep the original Back and record it as not accepted.
5. **P1-1e Real routes**: `/settings`, `/me` and the 11 subpages at `router.dart:102–109,153–166` share the transition parameters. Keep `state.pageKey`, push/pop, direct links and the platform back. Use a `CustomTransitionPage` that supports forward and reverse time, to avoid applying two transitions at once. Pairing, upgrade, notification check and other routes keep their original flow. The first-run welcome in [3.2 §11](app-ui-f.md#11-first-run-onboarding-and-first-usable-chat) is a separate native gate in stage 2b (implemented pending final acceptance; G1 was owner-accepted on 2026-12-18; stage 2b owner review remains unchecked); it does not move `/pair` into the shared page-transition routes or change this pairing route exemption.

**Priority and acceptance**: The keyboard and upper modals come first. `work/panels/files_panel.dart:49` first backs out of files and directories, and `chat/effect_sheet.dart:417` has its own `PopScope`. Check that the two `PopScope`s of `TabScreen` and `PushDrawer` do not close two layers in one action, and that a hidden tab cannot intercept. Test the drawer and the panel each open alone and open together. By the existing rule, only the topmost layer goes back, and then back to the source.

- [x] UI `adaptive_scaffold_test.dart`: on enter and exit, measure `dx` and the scrim at half-frame, and check that the exiting pane cannot be tapped. Slow drag 30% springs back, 50% goes back, short fast fling, reverse, cancel, reduced motion, and compact→desktop keeps the text and the list.
  - Done: `d79d99726`, `bfa295e8e`, `6286be920`; P101: on Android the app has no edge drag of its own.
- [x] App `app_shell_test.dart`, `activity_test.dart`, `panels_test.dart`, `drawer_test.dart`, `notifications_test.dart`: simulate progress/cancel/commit, and check the URI, callback count, right pane and sheet. A rebuild does not reopen an approval. Add settings push and return, and Web browser back.
  - Done: `b2a7f5c34`, `303c80528`, `e7d8520b4`.

**On-device checkpoint G1 (owner-accepted 2026-12-18; owner-attested, device details and recording not provided)**: An Android phone with gesture navigation on, and also an Android tablet in portrait at 600–899. An iPad on Web can be added to test touch. Do each of these once: open a conversation from the list, type a draft, swipe the attachment row horizontally, slow-drag and cancel, fast-fling back, system back cancelled midway and completed, back to the source from a project, open a sheet and press Back, rotate, and reduced motion. Record the commit, model/OS, usable width, back mode, recording and result. Any accidental exit, double exit, lost draft or missing system progress goes back for repair first. G1 is satisfied; P1-2 and the later stage 2 work are implemented pending final acceptance.

### P1-2 | Right pane by layout

**Status: implemented pending final acceptance; checklist unchecked.**

**Location**: `ui/adaptive_scaffold.dart:175–249,269–285`, `app/tab_screen.dart:153–191`. `sideFullPage: tab == AppTab.work` is intentional. `_sideKey` wraps the `DecoratedBox` in portrait, while other layouts attach `side` directly, so the subtree structure under a fixed key must be settled first.

- [x] **Portrait**: Only chat profile/group-info use the 440 panel, with `enter/exit`, and support a rightward drag and tapping the scrim to call `onSideDismiss`. Today `side-barrier` is only inside the body. Extend the tint and the interception range to the rail, using the token `scrim` raw alpha multiplied by progress. Compact and portrait Work stay full page. During closing, still block pass-through.
  - Done: `69d096ddd`, `f6e20a231`, `44411a716`.
- [x] **Landscape**: Cross-fade the content and the right pane with `fast`; the content behind keeps its position. **Desktop**: `standard` changes the visible width from 0 to 400. The content is fixed at 400 and slides out from the right, clipped. The divider collapses with it. The middle column only changes its available width; the right pane text does not reflow frame by frame.
  - Done: `69d096ddd`.
- [x] `adaptive_scaffold_test.dart`, `group_test.dart`, `pot_profile_test.dart`, `panels_test.dart`: half-frame, reduced motion, and tapping/swiping the scrim over the rail area closes only once. 700→1000→1300→700 keeps the editable fields and scroll position of the inner column. Also test `sideFullPage` and the work file path. Compare to E tablet portrait ③ and E desktop ②③.
  - Done: `69d096ddd`, `f6e20a231`, `44411a716`.

### P1-3 | PushDrawer drag

**Status: implemented pending final acceptance; checklist unchecked.**

- [x] `components/push_drawer.dart` uses `onOpen` connected to `drawerOpenProvider` at `app/shell/app_drawer.dart`. The open state is held externally, and only the drag progress is kept internally. Keep the page stationary and slide the drawer over it. Keep clipping, focus exclusion and the scrim over the exposed part of the page.
  - Done: `1f36a37d2`, `b77d66481`.
- [x] The widths keep 310/396/412 and the narrow-window cap, converted to corresponding size tokens. The 318 in `size.drawer.width` is an old value and must not be applied directly. A rightward drag from the left edge of the list opens it. When it is open, a leftward drag on the page or the sidebar closes it. Judge 40%/700 using the actual drawer width and direction. Open uses `enter`, close uses `exit`. Content back, the system gesture, the panel and the drawer: only one of them takes over at a time.
  - Done: `4e88bda7f`, `1f36a37d2`; P101: on Android there is no edge drag; swiping right on the first tab opens the drawer.
- [x] `drawer_test.dart` + UI component tests: the half-drag displacement and the scrim stay in sync; short fling in both directions, cancel, Esc, Back, tap outside, reduced motion, resize, and the draft and sheet before and after open/close. Compare to E21 light and dark, and E desktop ⑦.
  - Done: `1f36a37d2`, `b77d66481`.

## 5. P2 | Feedback and component consistency

### P2-1 | Banners, success notices, errors and confirmations

**Stage 9 integration (2026-12-22).** The inventories below describe the
original call sites. The app now uses shared status banners, success toasts,
inline failure notices and sheets. An unknown write keeps its warning while
the status read is pending or fails. Checking status does not repeat the
write. A push-target read does not prove that a test notification arrived.
The app source scan found no direct `showSnackBar` or `showModalBottomSheet`.
See `success_toast_test.dart`, `connection_banner_contrast_test.dart` and the
operation-specific delayed and failed status-read tests.

**P2-1a Banner**: In `components/status_banner.dart`, build four kinds: normal, info, warning and danger, matching `prototype/pirc-d.css:24–32`. Support an icon, main text, a supplementary paragraph, up to two actions, and a separate dismiss button. The always-present display slot takes nullable content. Only one layer controls the `standard` expand/collapse, to avoid a parent `if` removing it directly or the double animation with P0-3.

| Old implementation                            | Keep when moving                                                                                       |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `components/connection_states.dart:8`         | The safe area of `ConnectionFrame`, the static/animated reconnect icon, the live region                |
| `app/updates/update_banner.dart:15`           | Announcement filter, dev line page, Web reload, hiding by announcement ID                              |
| `app/updates/update_sheet.dart:715`           | `updateDrainingProvider` and where it is shown in the chat/work lists                                  |
| `app/chat/handover_parts.dart:181`            | The proposal, reason, result and original key at `handover_screen.dart:352–360`                        |
| `app/work/environment/environment_ui.dart:14` | The workspace stage, offline/permission and confirm button; also check `_Uncertain` at composer `:423` |

Remove the duplicated painting classes; keep the data conversion in the app. Add goldens for the four kinds in light and dark, two-button wrapping in a narrow window, half-frame/reduced motion, and regressions in `updates_test`, `environment_test`, `handover_test` and `connection_test`.

**P2-1b Success notice**: `PircToast` shows an ink pill in the currently visible overlay, positioned according to the SafeArea, keyboard and bottom tab bar. It fades in and moves up with `fast`, and exits after 2–3 seconds. The timer is independent of the animation. Repeated triggers replace the old toast and clear the old timer. Migrate `settings/device_page:85`, `settings/notifications_page:205`, `work/result_reader:196` and `work/project_screen:356`. Use it only when save, test push, copy or create is confirmed successful. Test tab-bar avoidance, reduced motion, replacement, and removal on timeout.

**P2-1c The remaining 27 SnackBars**: First build a mapping by action, and change them into explanations and next steps that stay readable in place. Read and local failures can be retried. A known rejection or conflict explains the reason and refetches the data. Only **sent, but the result is unknown** shows "not sure whether it was delivered / check status", and that only checks the receipt or re-reads the resource; it never resends. Where there is no query capability, keep it undetermined, provide a usable way to check, and list the API requirement separately. An explicit rejection or a file that is too large must not be turned into a delivery-unknown message.

| Batch                        | Call sites (relative to app, `.dart` omitted)                                                                                                                    | Main acceptance                                                                                                                    |
| ---------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| Local and attachments 5      | `work/composer/attachment_input:24,28,54`, `work/result_reader:177`, `work/panels/browser_panel:361`                                                             | Keep the accepted attachments and the per-item reasons; allow re-picking or sharing                                                |
| Activity / chat / calendar 6 | `activity/activity_screen:555`, `chat/group_info_screen:136`, `pot_profile_screen:533`, `pot_pause:39`, `pot_settings_screen:273`, `calendar/calendar_forms:373` | Mark read, conflict, pause, delete and so on show on the correct item; a closed sheet returns its result to the still-mounted page |
| Settings / updates 8         | `settings/notifications_page:129`, `providers_page:41`, `more_pages:67`, `devices_page:259,332`, `updates/about_page:376,386`, `update_sheet:187`                | Keep 409, 429 and the sign-in/upgrade routing; do not show the raw `error.message`                                                 |
| Work and panels 8            | `work/pot_bar:36`, `work_list_screen:564`, `project_screen:140,216,255`, `panels/tasks_panel:165`, `panels/terminal_panel:74,86`                                 | Check the real state of the project, task and terminal; after a stop request, do not assume it has stopped from an animation       |

Reuse the `checkStatus` semantics at `work/composer/composer_controller.dart:232` and the receipt semantics at `new_conversation/first_send_controller.dart:208`. Also check the existing raw-text fallbacks such as `composer.dart:151–157`. For each batch, inject offline, explicit rejection and lost response in the corresponding screen tests, and verify the copy, the retained input and the write count.

**P2-1d Shared sheets**: Extract `showPircSheet<T>` / `showPircConfirmSheet` to unify the handle, background, padding, button order, keyboard inset and reduced motion. The 18 existing entry points keep their own return values, `useRootNavigator`, `useSafeArea`, scrolling and dismissal restrictions. Classify the 30 `AlertDialog`s one by one. Confirmations migrate. Forms, info and necessary interruptions are kept or moved by purpose, and the reasons for keeping are listed.

- [x] `chat/group_info_screen.dart:109`, `chat/retire_screen.dart:85,678–737`: verify groups and pots separately. Deleting a pot still requires a matching name, and keeps the impact and handover order.
  - Done: `51eb08189`, `c444d753b`.
- [x] `updates/app_update_tile.dart:46–76,108–200`: the Android app update has its own waiting-period confirmation, separate from the Gateway update. `app_update_test.dart` verifies that it cannot be pressed without a fresh check, that within the waiting period the version release time is shown first, that cancel does not download, the progress, and the return flow from the system installer. Reuse the existing localized error row.
  - Done: `c444d753b`, `97132eea3`.
- [x] `work/composer/composer.dart:57–76`: this is the "send anyway" that takes over control. Cancel or dismiss returns non-true. `updates/update_sheet.dart:250–331` keeps the waiting-period confirmation and the Web version confirmation; backing out one level stays in the original sheet. Also check the remaining confirmations: device removal, work/project, calendar and approval.
  - Done: `51eb08189`, `c444d753b`.
- [x] `group_test`, `handover_test`, `composer_test`, `take_over_test`, `update_plan_test`, `decision_sheet_test`, `notifications_test`: test that dismiss/back/expiry sends nothing and that confirm happens only once. At the end, check that `showSnackBar` in the app is zero and that direct sheet calls are centralized in the shared entry points.
  - Done: `c444d753b`, `97132eea3`, `af5da55e5`; `ui_gate_test.dart` keeps it so.

### P2-2 | Remove duplicate components

| Work      | Files and constraints                                                                                                                                                                                                                                                                            | Widget test                                                                                                                                |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Switch    | `calendar/calendar_forms:144,303`, `settings/more_pages:192,197`, `notifications_page:387,492,628`, `updates/about_page:404,413`, `work/project_screen:206` → `GroupedRow` + `PircSwitch`. The whole row and the switch share a single toggle and one set of semantics.                          | `calendar`, `notifications_settings`, `updates`, `project`: tap the row and the switch once each; disabled gives zero                      |
| Segmented | `work/composer/composer:410`, `work/panels/git_panel:94`, `calendar/calendar_screen:136` → `Segmented<T>`. Keep the steer/queue, Git and calendar selected values.                                                                                                                               | `composer`, `panels`, `calendar`: narrow width, large text, selected and disabled                                                          |
| Grouping  | `SettingsGroup` and `ChoiceRow` at `settings/settings_widgets:45–117` → `GroupLabel` / `GroupedList` / `GroupedRow`. First add multi-line subtitle, selection and trailing control, then migrate 8 files, including the updates page.                                                            | `settings`, `settings_pages`, `notifications_settings`, `updates`: dividers, font size, long text and operation                            |
| Title bar | `chat/new_pot_screen:323–388` → `components/PircTopBar`, supporting `PreferredSizeWidget`, custom title/subtitle, leading, actions and the safe area. Remove the fixed 100 padding on both sides. Settings, work, activity, calendar, notifications and so on replace `AppBar` screen by screen. | `app_shell`, `conversation`, `settings`, `panels`: back, desktop, terminal, and long titles do not overlap                                 |
| Filter    | Chat and work already use `FilterChips`. Evaluate adding visible positioning and custom content to `_PotChips` at `activity/activity_screen:391–508`. `composer:209` and `new_conversation_screen:238` keep deletable attachments.                                                               | `activity`, `composer`: a selected remote chip is visible, attachments can be deleted, a horizontal swipe does not trigger back by mistake |

Scan the app call sites. Do not count the internals of `PircSwitch`, `TopTextButton` or shared UI components. Remove plain `ListTile` inside settings groups; other non-grouped rows follow P0-2d. Update goldens page by page.

### P2-3 | Deliver small motions one by one

Each row has its own half-frame and reduced-motion widget tests, plus the behaviors in the right-hand column. Component tests start from UI `components_test.dart`; the rest use the corresponding app screen tests.

| #   | Location and change                                                                                                                                                                                                                                    | Additional acceptance                                                                                                                                            |
| --- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1   | `components/filter_chips.dart:42–90`: sync the background color, text color and count with `fast`                                                                                                                                                      | Fast reselection; the horizontal position does not jump                                                                                                          |
| 2   | `components/grouped_list.dart:266–345`: a single `surface.layer` slider moves with `standard`                                                                                                                                                          | None selected, across cells, disabled, width change                                                                                                              |
| 3   | Same file `:190–255`: the switch knob follows the drag; after release or tap, the knob uses `enter` 300ms and the track color uses `standard` 250ms, toward the same target                                                                            | Drag cancel, the parent rejects the change, disabled, no double trigger                                                                                          |
| 4   | `components/handover_item.dart:237`: remove the 150ms literal; the arrow and the content share `standard`; other details reuse it                                                                                                                      | Reverse during expand/collapse; no hidden focus after collapsing                                                                                                 |
| 5   | `ui/adaptive_scaffold.dart`: bottom bar and rail use icon and label color without a selection background or slider; icon 420ms, text 250ms, heavier selected bottom label (Stage 9)                                                                    | Selected semantics, badge, tab state                                                                                                                             |
| 6   | `chat/new_pot_screen.dart:73–104`: slide with `standard` according to the forward/back direction of `_go`, same draft, scroll back to the top                                                                                                          | Forward, back, and a validation error returns to the specified step; warning positioning takes priority over scrolling back to the top                           |
| 7   | `activity/activity_screen:97,429`, `chat/new_pot_screen:130`, `chat/pot_settings_screen:291`: `ensureVisible` uses `standard/ease`                                                                                                                     | Keep the original alignment and policy; move only after the target is mounted                                                                                    |
| 8   | `chat/chat_list_screen`, `work/work_list_screen`, `activity/activity_screen`, `calendar/calendar_screen`: static skeleton on first load; for other loads show the spinner only after 300ms; filter/empty/content use `fast`                            | Test before and after the delay; a short load does not flash; refresh keeps the original list; avoid double-mounting the same controller/key                     |
| 9   | `chat/thread_view:98–148`: send 300ms, reply 250ms, long text folds per F. `work/timeline:97–125` new document items fade in with `fast` and move up from 8 below. Record the first entrance by thread + seq, session + message.id, or status event ID | Exclude the first batch of history, backfilled older pages, streaming tokens with the same ID, and replay on scroll back; do not break the reverse list anchor   |
| 10  | `work/timeline:70–143`: the `FilledButton.tonalIcon` of `showJump` becomes a floating pill with a `fast` fade and scale in; `_toBottom` supports reduced motion                                                                                        | Keep `questionWaiting` and `_unseen`; the position compensation at `:85` is still immediate                                                                      |
| 11  | `work/composer/composer:128–157,326–365`: `fast` transition for the stop button entering and leaving, the send/sending icon and the enabled color                                                                                                      | While running, stop and send **coexist**. Keep queue, steer, the take-over confirmation and the original `canSend`; the exiting icon has no second tappable area |

### P2-4 | Press, hover and keyboard focus

- [x] The color swatches at `components/grouped_list.dart:246,303`, `components/handover_item.dart:109` and `app/chat/pot_form.dart:581`: a shared focusable press layer. Hover uses `fill.hover`; a row press-and-hold uses `fill.hoverStrong` for 150ms and does not shrink the whole row; small buttons shrink to 94–96% on press, and the selected background uses its own corresponding token. There is a visible inner focus ring, and Enter/Space trigger only once. The swatch graphic is 32, and the hit area is at least 44. Test mouse enter and leave, press cancel, keyboard, disabled, the screen reader name and the selected state.
  - Done: `e1bb14e17`, `ed276b639`.
- [x] `calendar/calendar_screen.dart:550–556` is a **long-press drag to select a time slot**. Keep start/move/end/cancel, and a short tap does not add an event. `calendar_test.dart` tests drag select, cancel and normal scrolling. The scrim and the remote browser pointer forwarding are not ordinary buttons; do not bulk-replace `GestureDetector`.
  - Done: `80cd46e13`, `93f81e0fa`; the long press is unchanged and covered by `calendar_test.dart`.

## 6. P3 | Font size, loading and performance

**Stage 10 integration (2026-12-22).** Shared typography roles replace numeric
font sizes except for avatar initial geometry. Loading uses `PircProgress`;
the label and static reduced-motion presentation are tested separately from
measured download progress. `list_states_test.dart` checks lazy row creation
with 1,000 entries, deep notification targeting and quiet reconnects.
`work_refresh_test.dart` checks row identity during refresh, the 300 ms
spinner delay and the transition from a failed read to a retry. The device
measurements in item 4 remain open. A frame over the Flutter build or raster
budget is not evidence of a dropped display frame.

1. **Font size**: Add `typography.meta` 13.5/20; the existing generator can turn it into `PircType.meta`. Map the rest by role, not by rounding. For roles specified by the design, such as the tab text 11.5/14 and the badge 10/700 at `ui/theme.dart:136–166`, add tokens. Check light/dark, Traditional Chinese/English, large text and wrapping. Use `tokens_test` and the tests of the affected screens to verify the migration of the 135 literals.
2. **Spinners**: Build on P0-2f. Replace the 54 calls across the two packages and the fixed frames. Verify 12/16/20, the corresponding stroke widths, semantics, and a static indicator under reduced motion. The first blocking page shows a non-interactive state immediately and does not delay the safety decision. The download percentage at `app_update_tile.dart:120` uses linear progress and keeps the real progress.
3. **Long lists**: `chat/chat_list_screen.dart:237` builds lazily by `entry.key`. `work/work_list_screen.dart:192` first builds the group headings, separators and work items into a lightweight index. `activity/activity_screen.dart:175–335` first removes the pre-built widget array, then moves to `ListView.builder`. `:137` is the kind panel and `:489` is the horizontal pots; each changes to build by index. Flutter's original `ListView(children:)` already lays out on demand, so the optimization goal is to reduce pre-built widgets. Note that for a remote item that is not mounted, `GlobalKey.currentContext` is null; locate by index first, then fine-tune. Use `activity_test`, `chat_test` and `work_list_test` to verify the first-frame build count for a thousand items, deep links from notifications and filters, paging, dividers and scroll anchors.
4. **Streaming performance (needs a real device)**: `work/conversation_screen.dart:62` watches the whole session. `work/timeline.dart:100` and `chat/thread_view.dart:102` build entries before the builder. The work message at `:235` passes `streaming: message.isPartial` to `NativeMarkdown`. `packages/pirc_render/lib/src/markdown_stream.dart:134–244` already caches completed streaming blocks. These are entry points for measurement. They cannot be used to conclude that every token re-parses the whole page.
   - On an Android device, run in `apps/app`: `flutter run --profile -d <device-id> --flavor standard --dart-define=PIRC_TAILSCALE=false`. Fix one reply with a long history, code and tables. After warm-up, record following the bottom and scrolling up to read, separately. In DevTools Performance look at build, layout and raster separately, and use the CPU profiler for Markdown parsing. Save the trace, the device refresh rate, the UI/raster p95, the share of frames over the frame budget, and the rebuild count of completed messages.
   - If there is repeated work, first narrow the provider subscriptions, stabilize the message keys, build the visible items on demand, and update only the changed tail segment and the rows whose state really changed. Only if re-parsing remains, evaluate a bounded cache and its invalidation conditions. List renderer changes as a separate scope. Re-record with the same data. `conversation_test` and `message_documents_test` verify that completed messages are not rebuilt repeatedly as new tokens arrive, and that the content and the anchors are correct.
5. **Portrait scrim**: Done in one go by P1-2, and closed out with the goldens of the 700 group info and profile pages.

**Progress (2026-12-19): tested performance fixes.** The integrated commits through `93017c84` add Markdown parse-tree reuse, lazy Work/Chat timeline rows, isolated IME and composer rebuilds, reduced-motion new-content jumping, chat-list and long-conversation stress coverage, and paced Traditional Chinese Web font loading with exact `zh-TW`/`zh-Hant` lazy fallback. Independent 390x844 measurements on Work with 3 messages over 12 IME steps at `8bafc6d3` vs `df5afcb1`: completed-Markdown reparses 39→0; across 12 streaming deltas 36→0. On Mac Chrome release 159 at 700x900 with 120 mock Work tasks, a fresh zh-TW run with the same 30-wheel sequence started 600 ms after UI slice fetch had two-run p95 97–108 ms before vs 17.4–17.7 ms integrated at `df5afcb1`. These results do not close P3-4. Real-device performance acceptance is separate from G2 appearance acceptance.

Repro tests:

```sh
# apps/app/
(cd apps/app && flutter test test/work_markdown_reparse_test.dart test/timeline_rows_test.dart test/shell_ime_rebuild_test.dart test/keyboard_composer_test.dart test/ime_behavior_test.dart test/chat_stress_test.dart test/web_cjk_fonts_test.dart test/web_shell_test.dart)
# packages/pirc_render/
(cd packages/pirc_render && flutter test test/markdown_parse_cache_test.dart)
# packages/pirc_ui/
(cd packages/pirc_ui && flutter test test/pane_keyboard_dependency_test.dart)
```

## 7. Commands for running and acceptance

Each step runs only the affected packages and tests. The following is the base set; new test files are added with their steps. `--run-skipped -t golden` is a **comparison**. Add `--update-goldens` only when an image is deliberately changed, then compare again after reviewing the diff. G2 full review screenshots stay external per owner; only compact essential baselines are committed.

```sh
# packages/pirc_ui/, generate first when changing tokens
dart run tool/generate_tokens.dart
flutter analyze
flutter test test/tokens_test.dart test/adaptive_scaffold_test.dart test/components_test.dart
flutter test --run-skipped -t golden test/components_golden_test.dart
```

```sh
# apps/app/
flutter analyze
# Stage 4: use an absolute PIRC_REVIEW_DIR outside the repository for captures.
flutter test test/pot_appearance_save_test.dart test/pot_avatar_adapter_test.dart
flutter test --run-skipped -t golden test/pot_avatar_golden_test.dart --plain-name 'appearance editor'
flutter test test/connection_test.dart test/app_shell_test.dart test/drawer_test.dart test/app_update_test.dart
# Pairing surface regressions (stage 1 styling; stage 2b updates/extensions):
flutter test test/connection_test.dart test/pairing_v2_test.dart test/pairing_approval_test.dart test/chat_test.dart test/locale_test.dart test/interaction_preferences_test.dart test/app_shell_test.dart test/rotation_test.dart test/settings_test.dart
flutter test --run-skipped -t golden test/screens_golden_test.dart --name '^(settings 375 light|pot_profile 700 light|pairing [0-9]+ (light|dark))$'
flutter test --run-skipped -t golden test/m8_golden_test.dart --name '^pairing'
# Stage 2b onboarding tests:
flutter test test/first_run_test.dart test/first_run_preferences_app_test.dart test/welcome_screen_test.dart test/pairing_help_test.dart test/pairing_style_test.dart
# Stage 3b: actual animation frames and native pairing status changes:
flutter test test/onboarding_avatar_test.dart test/pairing_avatar_test.dart
# Compact mobile light/dark baselines for first-run and the zh-TW phone subset:
flutter test --run-skipped -t golden test/first_run_golden_test.dart test/pairing_zh_golden_test.dart
# Full first_run_golden_test.dart sizes/states are exercised externally; PIRC_GOLDEN_REVIEW_DIR must be an absolute path outside the repo.
PIRC_GOLDEN_REVIEW_DIR=/absolute/path/outside/repo flutter test --run-skipped -t golden test/first_run_golden_test.dart
# When the look changes, extend to m8, updates and updates_zh as affected; a global theme needs a full comparison in each of the two packages
flutter test --run-skipped -t golden
```

```sh
# G2 appearance checks (run from repo root)
(cd packages/pirc_ui && flutter test test/pot_geometry_test.dart test/pot_eyes_test.dart test/pot_paths_test.dart test/pot_pose_test.dart test/pot_state_test.dart test/pot_painter_test.dart test/pot_avatar_lifecycle_test.dart)
(cd packages/pirc_ui && flutter test --run-skipped -t golden test/pot_legend_golden_test.dart)
(cd apps/app && flutter test test/pot_avatar_adapter_test.dart test/pot_conversation_test.dart test/pot_profile_test.dart)
# Opt-in capture for apps/app/test/pot_avatar_golden_test.dart: PIRC_REVIEW_DIR must be an absolute path outside the repo; unset writes nothing.
(cd apps/app && PIRC_REVIEW_DIR=/absolute/path/outside/repo flutter test --run-skipped -t golden test/pot_avatar_golden_test.dart)
```

```sh
# repo root: check after the migration, interpret by exact name and usage context
rg -n '\b(showSnackBar|showModalBottomSheet|AlertDialog)\b' apps/app/lib/src
rg -n '\b(DropdownButton(FormField)?|DropdownMenu|PopupMenuButton|MenuAnchor|showMenu|show(Date|DateRange|Time)Picker|Autocomplete|AdaptiveTextSelectionToolbar)\b' apps/app/lib packages/pirc_ui/lib
rg -n '\b(Switch|SwitchListTile|SegmentedButton|FilterChip|AppBar|PotTopBar|SettingsGroup)\b' apps/app/lib/src
rg -n 'fontSize:\s*[0-9]|\bCircularProgressIndicator\(' apps/app/lib/src packages/pirc_ui/lib/src
git diff --check
```

macOS goldens use the existing font loader and tolerance. `screens_golden_test.dart:259` and `components_golden_test.dart:29` already enable reduced motion, so they suit checking end states. Ordinary animation must be tested frame by frame, independently. For each screen, record the `docs/design/screenshots/` number compared against, the expected differences, the test results, and what was not verified. G1 is accepted by owner attestation on 2026-12-18 (device details and recording not provided); G2 remains unchecked and not accepted; P3-4 counts as accepted only with on-device evidence.
