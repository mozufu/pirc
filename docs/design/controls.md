# Shared controls legend (P0-2)

Descriptive map of shared pirc theme/control entry points verified against current
source on 2026-12-17; not an acceptance record (see
[plans/app-ui-consistency.md](../../plans/app-ui-consistency.md)). Tokens are in
`tokens.json` / `tokens.g.dart`; symbols export from `pirc_ui.dart` unless noted.
Paths are under `packages/pirc_ui/` unless app-side; themes/tests cover light/dark
via `Brightness`/`ThemeMode`. Theme tests are split across `theme_test.dart`,
`controls_test.dart` and `progress_test.dart`; link files, not test group names.

## P0-2a Surface and feedback

- **Symbols/tokens:** `PircTheme`, `PircTheme.of`, `PircTheme.colors`, `PircColorTokens`, `PircElevationTokens`; app `appTheme`, `renderColors`
  (`apps/app/lib/src/render_bridge.dart`); `pircButtonOverlay`. Transparent `surfaceTint`, `NoSplash`, hover `fill.hover`, press `fill.hoverStrong`, focus
  `fill.hover`, disabled transparent; tooltip `text.primary`/`surface.page`, `PircRadius.sm`, `PircType.caption`, `PircSpacing.tooltipPadding*`.
- **Difference:** token feedback replaces Material ripples/tinted surfaces (C foundations / E22). **Code/tests:** `lib/src/theme.dart`,
  `lib/src/components/buttons.dart`; `test/theme_test.dart`; gallery `Samples.sections` and `components_golden_test.dart` goldens
  `test/goldens/{buttons,progress,form_controls}_{light,dark}.png`.

## P0-2b Buttons

- **Symbols/tokens:** `pircFontWeight`, `pircButtonLabel`, `pircButtonOverlay`, `pircFilledButtonStyle`, `pircFilledButtonThemeStyle`,
  `pircOutlinedButtonStyle`, `pircTextButtonStyle`, `inkButtonStyle`, `plainButtonStyle`, `dangerButtonStyle`, `ghostButtonStyle`; button/icon-button
  themes in `PircTheme.of`. Ink `action.primary`/`onPrimary`; ghost `text.primary`/`line.default`; text `text.primary`; danger
  `status.dangerSoft`/`status.danger`; focus `accent.default` at `PircSize.strokeFocus`; hover/press `fill.hover`/`fill.hoverStrong`; disabled
  `PircGeometry.disabledOpacity`; `PircSize.touchTargetMin` 44, `PircSpacing.buttonPaddingInline`, `StadiumBorder`, `PircType.button` 15/500,
  `PircSize.iconRow` 18, `PircMotion.standard`.
- **Difference:** tonal keeps secondary fill; standalone `IconButton`s use `text.secondary` / disabled `text.faint`, while enabled AppBar leading/actions
  inherit `text.primary` (explicit styles win). C `.c-btn` / E25/E26 actions are token-themed; ghost uses `line.default`, and the 44 token governs height.
  **Code/tests:** `lib/src/components/buttons.dart`, `test/theme_test.dart`, `test/components_test.dart`, gallery `Buttons` /
  `goldens/buttons_{light,dark}.png`; app `apps/app/test/theme_test.dart`.

## P0-2c Overlays: dialog, sheet, snackbar, popup menu

- **Symbols/tokens:** `DialogThemeData`, `BottomSheetThemeData`, `SnackBarThemeData`, `PopupMenuThemeData` in `PircTheme.of`; app `withResponsiveAppBar`.
  Dialog `surface.layer`, `titleLarge` 20/600, `PircRadius.xl`, overlay elevation, width min 280 / capped at `PircSize.readingMaxWidth` (680; explicit
  constraints still win), `scrim`, `PircSpacing.stackLg`; sheet `surface.layer`, top radius
  `PircRadius.panel`, handle `line.strong` 36×5, `showDragHandle: true`; snackbar floating, width `PircSize.snackbarWidth` capped by phone gutters,
  `text.primary`/`surface.page`, pill; menu `surface.layer`, `PircRadius.lg`, `stackXs`.
- **Close/focus/keyboard/type:** barrier/Back/dismiss stay caller-owned; sheet content owns keyboard inset/scrolling (golden scene lifts above 280 px
  inset, caps height 80%). Buttons inherit P0-2b focus rings; desktop focus is in goldens. Long dialog/snackbar text wraps at 280; narrow snackbar keeps
  gutters.
- **Difference:** nearest E25/E26, C1b, C11/C30. Material overlays are fully re-themed; grouped sheet content stays on `surface.grouped` over
  `surface.layer`; existing `SnackBar` call sites use the interim ink pill. Only the new shared time picker, selection toolbar and select/action menu
  use `PircElevationTokens.overlayFloat` and `PircSelectSheet` uses `PircElevationTokens.overlayPop`; light keeps `float`/`pop` shadows, while dark is
  flat by fill because `depth.overlay.dark == 0` (`PircElevation.overlayDark`). Nested dark anchored select/action menus inside a dialog or sheet use
  `surface.subtle` instead of `surface.layer` (still no shadow); normal page dark menus and light menus keep `surface.layer`.
- **Code/tests:** `lib/src/theme.dart`, `test/theme_test.dart`, `test/overlay_elevation_test.dart`, `test/theme_overlay_golden_test.dart`,
  `test/goldens/overlay_{dialog,sheet,snackbar}_*.png`; app `apps/app/test/theme_test.dart`, `trust_test.dart`, `screens_golden_test.dart`,
  `goldens/approval_*.png`, `notifications_*.png`.

## Movement of pages and overlays

One table, `PircTransition` (`packages/pirc_ui/lib/src/transitions.dart`), says how what opens comes in and goes out. In
takes `motion.duration.pageIn` (250 ms) and out `pageOut` (200 ms), along the same path and with the even curve `page`.
Reduced motion leaves a linear fade of 150 ms, and off leaves nothing.

| Kind     | Movement                                                                  | Opened with                                                   |
| -------- | ------------------------------------------------------------------------- | ------------------------------------------------------------- |
| `page`   | From the right, the page below moves back a little; a fade from 900 wide  | `pircRoutePage`, `pushPircPage`, panes, a form that fills a phone |
| `sheet`  | Slides up from the bottom by its own height, without a fade               | `showPircSheet`, `showPircSelectSheet`                        |
| `dialog` | Fades with a slight scale                                                 | `showPircDialog`, `showPircTimePicker`                        |
| `menu`   | Fades with a slight scale out of what it belongs to                       | `showPircAnchoredMenu`, `PircHoldChooser`                     |
| `viewer` | Fades                                                                     | `pushPircViewer`                                              |
| `tab`    | Follows the finger, or fades                                              | the tabs                                                      |

- **Without a movement:** the check of a tapped notification, which is gone again in a moment.
- **Tests:** `apps/app/test/transitions_gate_test.dart` walks through every route and overlay and fails for one that is not
  in the table; `packages/pirc_ui/test/transitions_test.dart` and `apps/app/test/route_transition_test.dart` measure each kind.

## PircInlineNotice (P2-1c in-place failure and next step)

- **Symbols/tokens:** `PircInlineNotice`, `PircInlineNoticeTone` (`info`, `warning`, `danger`; `packages/pirc_ui/lib/src/components/inline_notice.dart`, exported from `pirc_ui.dart`). `danger` uses `status.dangerSoft`/`status.danger` + `circleAlert`; `warning` (unknown outcome) uses `status.warningSoft`/`text.warning` + `circleHelp`; `info` uses `accent.soft`/`accent.onSoft` + `info`. `PircRadius.md`, `PircSpacing.stackSm`, `PircSize.touchTargetMin`, `PircType.secondary`; long text wraps and the optional action stays below it instead of pushing out at 320 px. The notice is a `liveRegion` once when it appears and its action has button semantics.
- **Behavior:** persistent in-place replacement for failure snack bars. Local/read failures and explicit refusals use `danger` and an action only when retrying is safe (for example re-picking local files or sharing again). A `warning` notice is only for a request that was sent while its result is unknown; its action says "Check status" and only re-reads or checks the receipt, never resends. Known conflicts use their localized explanation and refetch the data.
- **Code/tests:** `packages/pirc_ui/lib/src/components/inline_notice.dart`, `test/inline_notice_test.dart`, gallery `PircInlineNotice` in `test/support/gallery.dart`, `test/goldens/inline_notice_{light,dark}.png`; app call sites in the P2-1c failure-notice migration.

## PircFormDialog (responsive creation/edit forms)

- **Symbols/behavior:** `PircFormDialog` (`packages/pirc_ui/lib/src/components/pirc_form_dialog.dart`, exported from `pirc_ui.dart`). On a phone or limited-height window (either safe-area extent below `PircBreakpoints.portrait` 600), it fills the available safe area with a fixed `surface.page` Cancel / title / Save header and a scrolling `surface.page` body constrained to 520; on tablet/desktop it uses the tuned pirc `AlertDialog` with a 420-wide scrolling body and fixed title/actions. It owns keyboard-inset padding on the full-screen branch, keeps focused fields (whole `InputDecorator`, helper/error included) above the IME and below the fixed header, and preserves route dismiss/cancel/save semantics from the caller. Header uses the pirc top-bar 56 minimum, `titleSmall`, `line.hairline`, ink text buttons and the filled primary action; the compact body uses 12 field gaps and stacks date/time pairs under large text or narrow widths.
- **Tokens/difference:** `surface.page`/`surface.layer`, `line.hairline`, `text.primary`, `accent.default`, `PircRadius`, `PircSpacing`, `PircSize.topBar`/`touchTargetMin`, `PircElevationTokens.overlayFloat` via the dialog theme, and `PircMotionPolicy` for focus scrolling. Nearest E25/E26 dialog and pirc full-screen top bar (New pot, appearance editor); no dedicated mock. Unlike the stock AlertDialog content, the shared form scrolls the whole field column above the keyboard and never moves the header actions under the IME.
- **Code/tests:** `lib/src/components/pirc_form_dialog.dart`; gallery `test/support/pirc_form_dialog_gallery.dart`; `test/form_dialog_test.dart`; app callers `apps/app/lib/src/work/project_screen.dart` and `apps/app/lib/src/calendar/calendar_forms.dart`, app tests `apps/app/test/creation_forms_test.dart`.

## P2-1d sheet and confirmation migration

- **Shared entry points:** remaining app `showModalBottomSheet` call sites use
  `showPircSheet` (see the sheet legend in
  [first-run-controls.md](first-run-controls.md#shared-sheet-wrapper-pircsheet));
  confirmations use `showPircConfirmSheet` or `PircConfirmSheet` inside
  `showPircSheet` for typed-name and asynchronously loaded preview states.
  Root-navigator sheets keep `useRootNavigator: true`; the decision sheet
  still opens from the root overlay so an open sheet follows live theme and
  locale changes. Danger confirmations use the shared soft danger action.
- **Migrated confirmations:** restore pot, unpair this device, remove a
  device, remove a provider, delete a calendar event, skip a missed run,
  delete a group, delete a pot (typed name), promote an external memory note,
  stop a causal chain, reset trust, Android app update waiting period,
  Gateway update waiting and Web version confirmations, delete a work item,
  take-over "send anyway", full-access approval mode, remove a project and
  the host-switch preview. Cancel, close, Escape, Back and the scrim resolve
  non-true and write nothing; the confirm action resolves once.
- **Kept dialogs by purpose:**
  - **Forms:** provider API key, add provider, memory
    note editor, work rename, environment add-folder and the existing
    `PircFormDialog` event/task/new-project/calendar forms stay dialogs or
    full-screen forms because they collect input with validation, not a
    yes/no confirmation. Moving a single-field form to a sheet would not
    improve its keyboard or field error behavior.
  - **Information and necessary interruptions:** released-address copy fallback,
    provider sign-in progress/prompts and the conversation image viewer stay
    dialogs because they display selectable information or hold an ongoing
    system/browser flow that is not a confirmation.
  - **Picker:** the environment host list stays a `SimpleDialog` selection
    step before its migrated preview sheet; it is a list picker rather than a
    confirmation and does not write on cancel.
- **Difference/reference:** confirmations use the shared `surface.layer`
  sheet with the pirc title header, handle, 16 px body inset, fixed Cancel /
  confirm order and wrapped buttons at large text, instead of the framework
  AlertDialog's centered card and right-aligned action row. Nearest references
  are E22 sheets and E25/E26 confirmations. New goldens cover the confirm
  sheet narrow long text and desktop keyboard focus in light and dark.
- **Code/tests:** `packages/pirc_ui/lib/src/components/pirc_sheet.dart`,
  `packages/pirc_ui/test/pirc_sheet_test.dart`,
  `packages/pirc_ui/test/pirc_confirm_sheet_golden_test.dart`; app tests
  `handover_test`, `group_test`, `update_plan_test`, `app_update_test`,
  `providers_page_test`, `trust_test`, `project_test`, `calendar_test`,
  `devices_test`, `settings_test`, `settings_pots_test`, `questions_test`,
  `composer_test`, `environment_test`, `decision_sheet_test`,
  `notifications_test` and `ui_gate_test`.

## P0-2d Fields and rows

- **Symbols/tokens:** `inputDecorationTheme`, `listTileTheme`, `checkboxTheme`, `radioTheme`, `textSelectionTheme` in `PircTheme.of`. Input
  `surface.subtle`, `PircRadius.md`, no idle border, focus `accent.default` 1.5, error `status.danger`; padding `PircSpacing.fieldPaddingInline/Block`;
  hint/label `text.muted`; error max 3 lines; list tile minimum `PircSize.listTileMinHeight` 56, padding 16, title `row` 15/400 `text.primary`, subtitle
  `secondary` 13 muted, selected `fill.active`; checkbox/radio `accent.default`/`line.strong`, `PircSize.strokeControl`; cursor/selection/handles
  `accent.default`/`accent.soft`.
- **Focus/keyboard/type/difference:** inner 1.5 focus border; callers own keyboard scrolling; errors wrap to three lines. Work composer and
  new-conversation fields opt out (`filled: false`, all borders none) so their shell owns `surface.input` and focus. Nearest C `.c-field` / E22 grouped
  rows; composer shells avoid stacked fills/focus frames. **E1/E2 compact search** (`lib/src/components/search_field.dart`: `pircCompactSearchDecoration`,
  `pircSearchTextStyle`) uses the E1/E2 design height 40 but renders 44 at 1× (`PircSize.touchTargetMin`) as one target, has no fixed height and grows at
  200% text; `fill.hover`, `PircRadius.md`, 18 icon, muted hint, 1.5 accent focus. Grouped settings rows stay in grouped components.
- **Code/tests:** `lib/src/theme.dart`, `lib/src/components/search_field.dart`, `test/theme_test.dart`, `apps/app/test/theme_test.dart`, app `search`
  callers `chat_list_screen.dart`/`work_list_screen.dart`, tests `apps/app/test/chat_test.dart`/`work_list_test.dart`; gallery `FormControls` /
  `test/goldens/form_controls_{light,dark}.png`; app `apps/app/test/settings_general_golden_test.dart` (CJK golden font).
- **Composer app behavior:** `work/composer/composer_controller.dart` clears only the submitted draft when unchanged and only submitted attachment IDs on
  accepted/uncertain receipts; edits/attachments added after dispatch survive, stale old-transport/account/disposed receipts are ignored, and no
  duplicate command is sent. Tests: `apps/app/test/composer_retry_test.dart`.

## P0-2e Title bar and responsive width

- **Symbols/tokens:** `appBarTheme` in `PircTheme.of`; app `appTheme`, `withResponsiveAppBar` (`apps/app/lib/src/render_bridge.dart`). Title
  `PircType.titleBar` 16/600 via `titleSmall`, background `surface.page`, foreground `text.primary`, zero elevation/scrolled-under elevation,
  `PircSize.topBar` 56, icons `PircSize.iconBar` 22.
- **Title rule and exceptions (complete list):**

| Context                                                                              | Rule                                                                                                                                                                                                                | Source/tests                                                                                                                                         |
| ------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| General AppBar                                                                       | compact (< 600) centered even with asymmetric actions; panes (>= 600) left aligned; `withResponsiveAppBar` also caps snackbar width; width applied in `PircApp`'s `MaterialApp.builder`, not cached theme           | `apps/app/lib/src/render_bridge.dart`; `test/theme_test.dart`, `apps/app/test/theme_test.dart`, `app_shell_test.dart`, `screens_golden_test.dart`    |
| Work detail headers (`ConversationScreen`, `ProjectScreen`, `NewConversationScreen`) | compact centers the full title+subtitle column as a unit; wide left aligns both to the title edge; long title/subtitle ellipsize one line; asymmetric trailing actions do not shift alignment; back only below 1200 | `apps/app/lib/src/work/{conversation_screen,project_screen,new_conversation/new_conversation_screen}.dart`; `apps/app/test/detail_headers_test.dart` |
| Settings page                                                                        | keeps `surface.grouped` page background; phone/compact title still centered                                                                                                                                         | `settings/settings_screen.dart`; app screen goldens                                                                                                  |
| Terminal                                                                             | keeps its dark terminal title bar                                                                                                                                                                                   | `test/theme_test.dart`                                                                                                                               |

- **Detail:** nearest E22 centers phone titles and left-aligns panes. In the Work detail exception, Conversation's environment line stays tappable,
  Project's tabs sit below the header, and New conversation (back-only asymmetric bar) still centers compact. No title/action overlap at 375/700/1300.

## P0-2f Controls and PircProgress

- **Symbols/tokens:** `switchTheme`, `segmentedButtonTheme`, `sliderTheme`, `expansionTileTheme`, `scrollbarTheme`, `tabBarTheme`,
  `progressIndicatorTheme`, `navigationBarTheme`, `navigationRailTheme`, `badgeTheme`; `PircProgress`, `PircProgressSize` (`compact`, `inline`, `block`),
  `PircProgressPainter`, `PircSpinner` (`lib/src/components/progress.dart`). Switches `accent.default`/`line.strong` with disabled opacity; segmented
  `surface.layer`/`fill.hover`, `PircSize.segmentHeight` 36, `PircType.segment`, `PircRadius.md`, hairline border, `PircMotion.standard`; sliders
  `action.primary`/`line.strong`; tabs/navigation use `accent.soft` indicator, selected icon and label `accent.onSoft` vs unselected `text.muted` (F
  selected tab), icon 22, type tokens. `PircProgress` defaults `inline`; sizes `PircSize.progressCompact/Inline/Block` (12/16/20), stroke
  `PircSize.progressStrokeWidth` (2), color `accent.default`, one-second lap `PircMotion.ringLap`.
- **Behavior/difference:** `PircProgress` draws a complete static circle when `PircMotionPolicy.allowsLoops` is false (reduced/off), exposes
  `semanticLabel` and the `loadingSpinner` semantics role, uses `RepaintBoundary`, and respects outer constraints. C `c-switch`/`c-seg`/`c-loading` and E22
  use token colors; `PircProgress` is the shared spinner and stays static under reduced/off (not the separate F completion `ProgressRing`). P3-2 migrated
  the app's spinner call sites to the 12/16/20 tokens, with contextual labels where existing copy provides one; the app download percentage stays linear
  progress with its real value and `progressIndicatorTheme` covers it.
- **Code/tests:** `lib/src/theme.dart`, `lib/src/components/progress.dart`, `test/controls_test.dart`, `test/progress_test.dart`,
  `test/progress_golden_test.dart`, `test/connection_states_test.dart`; gallery `Progress`/`FormControls` and
  `goldens/{progress,progress_motion,form_controls}_{light,dark}.png`.

## Shared expansion tile (PircExpansionTile)

- **Symbols/behavior:** `PircExpansionTile` (`lib/src/components/pirc_expansion_tile.dart`, exported). Header is a `ListTile` (tap, keyboard, focus,
  semantics with `expanded`, hint and `onTapHint`; Android live region); Lucide `chevronDown`/`chevronUp` at `PircSize.iconRow` (trailing default,
  optional `controlAffinity` leading). `enabled`, `initiallyExpanded` (does not fire callback), `onExpansionChanged` fires only on actual toggle, never
  animation/rebuild. Closed body is `IgnorePointer`/`ExcludeSemantics` and unmounted unless `maintainState` (then `Offstage`). Full motion animates
  body height+opacity using `ExpansionTileThemeData.expansionAnimationStyle` (`PircMotion.enter`/`exit`); reduced shows final height and fades linearly
  150 ms; off changes immediately; live preference changes mid-flight take effect without restarting callbacks.
- **Tokens/design:** theme `expansionTileTheme`: transparent background, `text.primary` text, `text.secondary` chevron, tile padding 16, children padding
  16/0/16/12, `PircRadius.md` shape, `expandedAlignment: centerLeft`. Gallery `FormControls` includes the collapsed tile
  (`goldens/form_controls_{light,dark}.png`); interaction tests `test/pirc_expansion_tile_test.dart`; theme slots `test/controls_test.dart`.
- **App contexts:** long Work approval instruction (`chat/decision_sheet.dart`) and long effect args (`chat/effect_sheet.dart`, `initiallyExpanded`
  when already reviewed; expanding calls reviewed callback), and every context-panel section (`work/panels/context_panel.dart`). Expanding never
  answers/approves/submits; tests `decision_sheet_test.dart`, `trust_test.dart`, `panels_test.dart` expect `PircExpansionTile` and no framework
  `ExpansionTile`. Nearest design: E16 expand details, E25/E26 review sheets, C1b / C16–C21 panels; intentional difference: pirc chevron and motion
  policy (reduced fades at final height, off instant).

## P0-3 Reconnect banner and connection frame

- **Symbols/behavior:** `ConnectionBanner`, `LoadingOverlay`, `BlockingPage` (`lib/src/components/connection_states.dart`); app `ConnectionFrame`
  (`apps/app/lib/src/connection/connection_screens.dart`). `ConnectionBanner` uses `status.warningSoft`/`text.warning`, `bodySmall`, offline
  `cloud_off_outlined` at `PircSize.iconInline` or inline `PircProgress` while reconnecting, and a live region; never offers resend. `ConnectionFrame`
  keeps one fixed `Column`/keyed hint slot above the router, owns top safe area once, reduces router top padding by slot progress, and keys router
  identity by gateway/account so hints do not remount it. Hints use `standard`, retain last text on exit/reverse, fade 150 ms linearly under reduced
  motion without moving, jump when off. Fatal gates clear the slot; cold load shows `LoadingOverlay` (block progress, no buttons, static reduced/off);
  blocked retry keeps the tree with `AbsorbPointer`/`ExcludeFocus`/`ExcludeSemantics`.
- **Close/focus/keyboard/difference:** no close action/buttons; retry ignores keyboard focus and restores a previously focused editable only when focus
  was not moved, no sheet/route owns it and the field still exists. Account switches are blocking loads. Nearest C states/`c-loading` and existing E
  frame: no modal/resend control, persistent slot avoids framework layout jumps and reuses `PircProgress`; no dedicated gallery/golden entry.
- **Code/tests:** `lib/src/components/connection_states.dart`, `test/connection_states_test.dart`, app `connection_screens.dart`,
  `apps/app/test/connection_test.dart`.

## Shared colour picker (P100)

- **Symbols:** `showPircColorPicker` (`Future<Color?>`) and `PircColorPicker` (`lib/src/components/color_picker.dart`), in the shared sheet. From top to bottom:
  a field of saturation (across) and brightness (up and down), 200 high with radius `md`; a hue bar, 14 thick; the preview (88) beside the code field;
  Cancel and Done. The caller draws the preview and passes the words.
- **Behaviour:** the field takes the pointer at once, so the sheet does not move under a drag. Arrow keys move the mark by 2 %, a screen reader changes the
  brightness by 10 %. A code is read with or without `#`, in either case; a wrong one shows why and turns Done off. Black and grey keep the hue.
- **Contrast** (`lib/src/free_color.dart`): eyes and letters take the other ink where the first has less than 3:1. A shape below 1.25:1 against the page has
  a thin line. The given colours look as before.
- **Entry:** the multicoloured field after the given colours (`AnyColorFace` in the app), with the chosen colour in its middle.
- **Tests:** `test/free_color_test.dart`, `test/color_picker_test.dart`; in the app `test/free_colors_test.dart` with its goldens `color_picker_*` and
  `pot_own_color_*`.

## P0-2g Shared time picker

- **Exact symbols/behavior:** `showPircTimePicker` (`Future<TimeOfDay?>`) and `PircTimePickerDialog` (`lib/src/components/time_picker.dart`); no public
  `PircTimePicker` class (that name is only the gallery/test label). Dial and text entry (`dial`/`input`, toggle unless `dialOnly`/`inputOnly`),
  12/24-hour from `alwaysUse24HourFormat` or ambient `MediaQuery`, labels from `MaterialLocalizations` with overrides. Cancel, confirm, Back, Escape, or
  dismissible barrier returns `null` or chosen time once; initial focus is dial-hour or hour input, submit advances, mode toggle moves focus, dial arrows
  adjust, Enter/Space activate, and tests confirm focus returns to trigger. Numeric 2-digit inputs show a live error; content lifts with view insets and
  scrolls within safe area (240 dial, max width 360); dial labels honor `MediaQuery.textScalerOf`; semantics expose values and increase/decrease; it
  moves as the other dialogs (`showPircDialog`).
- **Tokens/difference:** `surface.layer`, `PircRadius.xl`/`md`/`pill`, `PircElevationTokens.overlayFloat`, `PircSpacing`, `PircSize.iconBar`/`touchTarget*`/
  `strokeFocus`, `PircMotionPolicy`, colors `accent.default`/`onSoft`/`soft`, `fill.hover`, `text.*`, `status.danger`, `scrim`. Nearest C11/C30
  notification settings plus pirc dialog/field/button language; no dedicated mock. Replaces framework `showTimePicker` with pirc dial, mode/period
  controls, validation and localizations.
- **Code/tests:** `lib/src/components/time_picker.dart`; app caller `_pickTime` (`apps/app/lib/src/settings/notifications_page.dart`); gallery helper
  `test/support/time_picker_gallery.dart` (`PircTimePicker` section); `test/time_picker_test.dart`, `test/time_picker_golden_test.dart`, goldens
  `test/goldens/time_picker_{dial,dial_12h,input_error}_{light,dark}.png`; app `overlay_time_picker_test.dart`, `overlays_time_picker_golden_test.dart`,
  goldens `apps/app/test/goldens/overlays_notifications_time_picker_375_{light,dark}.png` and CJK `overlays_notifications_time_picker_zh_375_light.png` /
  `overlays_notifications_time_picker_zh_375_dark.png`.

## Picture editor (M13 ticket 30)

`editPicture` (`apps/app/lib/src/composer/picture_editor.dart`) opens over the viewer of a
waiting picture and is dark in both themes, like the viewer.

- The bar has Cancel, Undo, Redo, Reset and Done; the title shows from 480 px on.
- Below the picture: the options of the tool above a `Segmented` (Crop, Draw), from 720 px
  on beside it. Both options take the same height, so the picture does not move when the
  tool changes.
- Crop: the frame stays and the picture moves and zooms under it, as in the editor of
  pots. Corners and sides can be dragged (28 px reach), with a fixed shape only the
  corners. The mask is `potCropOverlayColor`.
- Draw: one finger, pen or mouse draws; two fingers, the wheel or the trackpad zoom up to
  8 times. Six colours and three widths (3, 6 and 12 px on the screen). The colours belong
  to the picture and not to the theme, so they are not tokens.
- Golden images: `picture_editor_{375,700,1000,1300}_{light,dark}{,_zh}_{crop,draw}.png`.

## P0-2g Shared text selection toolbar

- **Exact symbols/behavior:** `PircTextSelectionToolbar` and static `PircTextSelectionToolbar.labelFor(BuildContext, ContextMenuButtonItem)`
  (`lib/src/components/selection_toolbar.dart`); no public `PircSelectionToolbar` class. Wraps `contextMenuAnchors` and platform `ContextMenuButtonItems`,
  keeping order/actions and custom labels; labels fall back to `MaterialLocalizations`/`CupertinoLocalizations`. Anchors above/below selection, flips near
  top, clamps to 8 px screen/safe-area margin and wraps long rows. Items have 44 minimum targets, 1.5 accent focus rings, hover/press fills, disabled
  styling and semantics. Escape invokes `onDismiss`; `autofocusFirst` defaults false so pointer selections keep field focus; Tab traverses and Enter/Space
  activate. Callers hide through item/`onDismiss` callbacks. Wired by `composerContextMenu` (`apps/app/lib/src/work/composer/attachment_input.dart`),
  including custom Paste that attaches clipboard images once before pasting text, for `work/composer/composer.dart` and `new_conversation_screen.dart`.
- **Tokens/difference:** `surface.layer`, `PircRadius.lg` surface, `PircRadius.sm` buttons, `PircElevationTokens.overlayFloat`, `fill.hover`/`fill.hoverStrong`,
  `accent.default`, `text.primary`/`text.faint`, `labelLarge` 15/500, 44 target, 8 px margins. Nearest pirc sheet/button/type language and composer field;
  no separate mock. Replaces framework `AdaptiveTextSelectionToolbar` appearance while preserving platform items, labels, order and actions.
- **Code/tests:** `lib/src/components/selection_toolbar.dart`, app `attachment_input.dart`; gallery helper `test/support/selection_toolbar_gallery.dart`
  (`PircTextSelectionToolbar` section); `test/selection_toolbar_test.dart`, `test/selection_toolbar_golden_test.dart`, goldens
  `test/goldens/selection_toolbar_{light,dark}.png`, `selection_toolbar_wrapped_{light,dark}.png`; app `overlay_paste_menu_test.dart`,
  `overlays_paste_menu_golden_test.dart`, goldens `apps/app/test/goldens/overlays_composer_paste_375_{light,dark}.png`,
  `overlays_composer_standard_menu_375_{light,dark}.png`.

## G1 routing and gesture checks

- **Implementation:** `apps/app/lib/src/back_resolver.dart` (`resolveBackLocation`, `isBackInputBlocked`, `isBackRouteTopmost`,
  `hasEditableFocus`, `dismissEditableFocus`), `back_gesture.dart` (`BackGestureRegion`, `backGesturePageKey`), `route_transition.dart`
  (`pircRoutePage`, `PircTransitionPage`), `router.dart`/`tab_screen.dart`; UI pane edge back/transition in `packages/pirc_ui`.
- **Widget/route/gesture tests (not device acceptance):** `apps/app/test/back_test.dart` (Chat/Work/Activity/Calendar destinations, open A->B/null,
  handover source, drawer/panel/sheet/decision-query precedence, focus, blocked restore), `route_transition_test.dart` (shared routes,
  375/700/1000/1300, reduced/off mid-flight, draft/focus/scroll/keyboard, inert/semantics of exiting page), `back_gesture_test.dart`,
  `back_preview_test.dart`, `predictive_back_test.dart` (channel/progress/cancel/commit, stale commit, sheet precedence, previews),
  `back_registration_test.dart` (375/700 Android framework outbound `SystemNavigator.setFrameworkHandlesBack` registration across branch reactivation,
  local sheets, root routes and drawer; framework checks only, not physical acceptance), `work_swipe_test.dart` (375/700: slow 30% edge drag cancels
  keeping draft/selection/focus/scroll anchor and zero command/submission writes;
  over 40% returns to project once; vertical scroll/attachment chip/selection/keyboard/model sheet take precedence; reconnect+rotation mid-drag commit no
  stale back), `detail_headers_test.dart`, `pane_anchor_test.dart` (375/700/1300: `PircPaneAnchorRole.list/header/profile/appearance` match the same pot's
  visible widgets, compact profile hides the header, missing/stale/group IDs return null; cancelled back restores anchors at 375/700); UI package
  `packages/pirc_ui/test/pane_edge_back_test.dart`, `pane_transition_test.dart`, `adaptive_scaffold_test.dart`.
- **Device confirmation still required:** G1 needs a real Android phone (gesture navigation) and a portrait Android tablet (600-899; iPad Web optional)
  for open conversation, draft, attachment-row swipe, slow-drag cancel, fast-fling back, system Back cancel/commit, return from a project, sheet + Back,
  rotation and reduced motion. Widget/golden tests do not substitute. No device result or recording is claimed here, and this legend is not an
  acceptance record or work diary; see `plans/app-ui-consistency.md` G1 rules for evidence.

## Reference index (closest design IDs and intentional differences)

| Affected screen/control group                                 | Closest design reference                            | Intentional difference / note                                                                                                                                                                         |
| ------------------------------------------------------------- | --------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Chat/Work lists, compact search, selected tabs                | E1, E2-E4, F-手機 01/08/13                          | E1/E2 search design 40 renders 44 at 1x with no fixed height (grows at 200%); token rows; F selected icon/label `accent.onSoft` vs muted                                                              |
| Theme forms, overlays, settings, notifications, time picker   | E22, E23, E24, E25/E26, C1b, C11/C30                | Material overlays re-themed; grouped content stays on `surface.grouped`; interim snackbar ink pill; E22 compact title centered; custom pirc time picker replaces `showTimePicker`                     |
| Work detail headers (conversation, project, new conversation) | E2/E4/E36, F-手機 06-08                             | Work stays document-style; compact centers title+subtitle column, wide left aligns; ellipsis; back only < 1200; asymmetric actions do not shift                                                       |
| Decision/effect review expansion and context panel            | E16, E25/E26, C1b, C16-C21                          | `PircExpansionTile` chevron/theme motion instead of framework `ExpansionTile`; expanding changes no answer/approval; closed body hidden from focus/semantics                                          |
| Composer fields, selection/paste toolbar, work edge swipe     | C4, C1, E11, F-手機 04/17                           | Composer/new-conversation fields opt out of theme fill/focus; `PircTextSelectionToolbar` replaces framework look; late receipts preserve later edits/attachments; edge swipe obeys gesture precedence |
| Connection banner/loading and routing/back                    | C states/`c-loading`, C4/C12, E1/E2, E21, F-手機 02 | Persistent hint slot with one top inset; offline icon/inline progress, no resend; shared push/back below 900, cross-fade wide, reduced 150 ms fade; G1 device confirmation still required             |

Design references are comparison targets only; no per-screen pass result, device result, recording or diary is asserted here.
