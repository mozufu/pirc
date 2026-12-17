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
  Dialog `surface.layer`, `titleLarge` 20/600, `PircRadius.xl`, overlay elevation, `scrim`, `PircSpacing.stackLg`; sheet `surface.layer`, top radius
  `PircRadius.panel`, handle `line.strong` 36×5, `showDragHandle: true`; snackbar floating, width `PircSize.snackbarWidth` capped by phone gutters,
  `text.primary`/`surface.page`, pill; menu `surface.layer`, `PircRadius.lg`, `stackXs`.
- **Close/focus/keyboard/type:** barrier/Back/dismiss stay caller-owned; sheet content owns keyboard inset/scrolling (golden scene lifts above 280 px
  inset, caps height 80%). Buttons inherit P0-2b focus rings; desktop focus is in goldens. Long dialog/snackbar text wraps at 280; narrow snackbar keeps
  gutters.
- **Difference:** nearest E25/E26, C1b, C11/C30. Material overlays are fully re-themed; grouped sheet content stays on `surface.grouped` over
  `surface.layer`; existing `SnackBar` call sites use the interim ink pill.
- **Code/tests:** `lib/src/theme.dart`, `test/theme_test.dart`, `test/theme_overlay_golden_test.dart`,
  `test/goldens/overlay_{dialog,sheet,snackbar}_*.png`; app `apps/app/test/theme_test.dart`, `screens_golden_test.dart`, `goldens/approval_*.png`,
  `notifications_*.png`.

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

## P0-2e Title bar and responsive width

- **Symbols/tokens:** `appBarTheme` in `PircTheme.of`; app `appTheme`, `withResponsiveAppBar` (`apps/app/lib/src/render_bridge.dart`). Title
  `PircType.titleBar` 16/600 via `titleSmall`, background `surface.page`, foreground `text.primary`, zero elevation/scrolled-under elevation,
  `PircSize.topBar` 56, icons `PircSize.iconBar` 22.
- **Difference:** `withResponsiveAppBar` centers compact (< 600) titles even with asymmetric actions, left-aligns panes, and caps snackbar width with
  phone gutters. Settings keeps `surface.grouped`; terminal keeps its dark bar. E22 centers phone titles and left-aligns panes; `PircApp`'s
  `MaterialApp.builder` applies width, not the cached theme. **Code/tests:** `lib/src/theme.dart`, app `render_bridge.dart`, `test/theme_test.dart`,
  `apps/app/test/theme_test.dart`, `app_shell_test.dart`, `screens_golden_test.dart`.

## P0-2f Controls and PircProgress

- **Symbols/tokens:** `switchTheme`, `segmentedButtonTheme`, `sliderTheme`, `expansionTileTheme`, `scrollbarTheme`, `tabBarTheme`,
  `progressIndicatorTheme`, `navigationBarTheme`, `navigationRailTheme`, `badgeTheme`; `PircProgress`, `PircProgressSize` (`compact`, `inline`, `block`),
  `PircProgressPainter`, `PircSpinner` (`lib/src/components/progress.dart`). Switches `accent.default`/`line.strong` with disabled opacity; segmented
  `surface.layer`/`fill.hover`, `PircSize.segmentHeight` 36, `PircType.segment`, `PircRadius.md`, hairline border, `PircMotion.standard`; sliders
  `action.primary`/`line.strong`; tabs/navigation use `accent.soft` indicator, selected icon and label `accent.onSoft` vs unselected `text.muted` (F
  selected tab), icon 22, type tokens. `PircProgress` defaults `inline`; sizes `PircSize.progressCompact/Inline/Block` (12/16/20), stroke
  `PircSize.progressStrokeWidth` (2), color `accent.default`, one-second lap `PircMotion.ringLap`.
- **Behavior/difference:** `PircProgress` draws a complete static circle when `PircMotionPolicy.allowsLoops` is false (reduced/off), exposes
  `semanticLabel`, uses `RepaintBoundary`, and respects outer constraints. C `c-switch`/`c-seg`/`c-loading` and E22 use token colors; `PircProgress` is
  the shared spinner and stays static under reduced/off (not the separate F completion `ProgressRing`). Remaining framework spinner call sites are
  migrated later in P3-2; `progressIndicatorTheme` covers them meanwhile.
- **Code/tests:** `lib/src/theme.dart`, `lib/src/components/progress.dart`, `test/controls_test.dart`, `test/progress_test.dart`,
  `test/connection_states_test.dart`; gallery `Progress`/`FormControls` and `goldens/{progress,form_controls}_{light,dark}.png`.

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

## P0-2g Shared time picker

- **Exact symbols/behavior:** `showPircTimePicker` (`Future<TimeOfDay?>`) and `PircTimePickerDialog` (`lib/src/components/time_picker.dart`); no public
  `PircTimePicker` class (that name is only the gallery/test label). Dial and text entry (`dial`/`input`, toggle unless `dialOnly`/`inputOnly`),
  12/24-hour from `alwaysUse24HourFormat` or ambient `MediaQuery`, labels from `MaterialLocalizations` with overrides. Cancel, confirm, Back, Escape, or
  dismissible barrier returns `null` or chosen time once; initial focus is dial-hour or hour input, submit advances, mode toggle moves focus, dial arrows
  adjust, Enter/Space activate, and tests confirm focus returns to trigger. Numeric 2-digit inputs show a live error; content lifts with view insets and
  scrolls within safe area (240 dial, max width 360); dial labels honor `MediaQuery.textScalerOf`; semantics expose values and increase/decrease; route
  fade follows `PircMotionPolicy`.
- **Tokens/difference:** `surface.layer`, `PircRadius.xl`/`md`/`pill`, `PircElevationTokens.float`, `PircSpacing`, `PircSize.iconBar`/`touchTarget*`/
  `strokeFocus`, `PircMotionPolicy`, colors `accent.default`/`onSoft`/`soft`, `fill.hover`, `text.*`, `status.danger`, `scrim`. Nearest C11/C30
  notification settings plus pirc dialog/field/button language; no dedicated mock. Replaces framework `showTimePicker` with pirc dial, mode/period
  controls, validation and localizations.
- **Code/tests:** `lib/src/components/time_picker.dart`; app caller `_pickTime` (`apps/app/lib/src/settings/notifications_page.dart`); gallery helper
  `test/support/time_picker_gallery.dart` (`PircTimePicker` section); `test/time_picker_test.dart`, `test/time_picker_golden_test.dart`, goldens
  `test/goldens/time_picker_{dial,dial_12h,input_error}_{light,dark}.png`; app `overlay_time_picker_test.dart`, `overlays_time_picker_golden_test.dart`,
  goldens `apps/app/test/goldens/overlays_notifications_time_picker_375_{light,dark}.png` and CJK `overlays_notifications_time_picker_zh_375_light.png` /
  `overlays_notifications_time_picker_zh_375_dark.png`.

## P0-2g Shared text selection toolbar

- **Exact symbols/behavior:** `PircTextSelectionToolbar` and static `PircTextSelectionToolbar.labelFor(BuildContext, ContextMenuButtonItem)`
  (`lib/src/components/selection_toolbar.dart`); no public `PircSelectionToolbar` class. Wraps `contextMenuAnchors` and platform `ContextMenuButtonItems`,
  keeping order/actions and custom labels; labels fall back to `MaterialLocalizations`/`CupertinoLocalizations`. Anchors above/below selection, flips near
  top, clamps to 8 px screen/safe-area margin and wraps long rows. Items have 44 minimum targets, 1.5 accent focus rings, hover/press fills, disabled
  styling and semantics. Escape invokes `onDismiss`; `autofocusFirst` defaults false so pointer selections keep field focus; Tab traverses and Enter/Space
  activate. Callers hide through item/`onDismiss` callbacks. Wired by `composerContextMenu` (`apps/app/lib/src/work/composer/attachment_input.dart`),
  including custom Paste that attaches clipboard images once before pasting text, for `work/composer/composer.dart` and `new_conversation_screen.dart`.
- **Tokens/difference:** `surface.layer`, `PircRadius.lg` surface, `PircRadius.sm` buttons, `PircElevationTokens.float`, `fill.hover`/`fill.hoverStrong`,
  `accent.default`, `text.primary`/`text.faint`, `labelLarge` 15/500, 44 target, 8 px margins. Nearest pirc sheet/button/type language and composer field;
  no separate mock. Replaces framework `AdaptiveTextSelectionToolbar` appearance while preserving platform items, labels, order and actions.
- **Code/tests:** `lib/src/components/selection_toolbar.dart`, app `attachment_input.dart`; gallery helper `test/support/selection_toolbar_gallery.dart`
  (`PircTextSelectionToolbar` section); `test/selection_toolbar_test.dart`, `test/selection_toolbar_golden_test.dart`, goldens
  `test/goldens/selection_toolbar_{light,dark}.png`, `selection_toolbar_wrapped_{light,dark}.png`; app `overlay_paste_menu_test.dart`,
  `overlays_paste_menu_golden_test.dart`, goldens `apps/app/test/goldens/overlays_composer_paste_375_{light,dark}.png`,
  `overlays_composer_standard_menu_375_{light,dark}.png`.
