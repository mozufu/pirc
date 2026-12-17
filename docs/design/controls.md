# Shared controls legend (P0-2)

Descriptive map of the shared pirc controls and theme entry points verified
against current source on 2026-12-17. Tokens are in `tokens.json` and generated
as `Pirc*` identifiers in `packages/pirc_ui/lib/src/tokens.g.dart`. This file
is not an acceptance record; completion stays in
[`plans/app-ui-consistency.md`](../../plans/app-ui-consistency.md).

Most symbols are exported from `packages/pirc_ui/lib/pirc_ui.dart`. App-level
theme and frame helpers live under `apps/app/lib/src/`.

## Theme primitives (P0-2a–f)

### P0-2a Surface and feedback

- **Symbols:** `PircTheme`, `PircTheme.of`, `PircTheme.colors`,
  `PircColorTokens`, `PircElevationTokens` (`theme.dart`); app `appTheme`,
  `renderColors` (`apps/app/lib/src/render_bridge.dart`); shared
  `pircButtonOverlay` (`components/buttons.dart`).
- **Tokens/behavior:** transparent `surfaceTint`; `NoSplash` with transparent
  splash; `hoverColor` `fill.hover`; `highlightColor` `fill.hoverStrong`;
  `focusColor` `fill.hover`; disabled overlay transparent; tooltip background
  `text.primary`, text `surface.page`, `PircRadius.sm`, `PircType.caption`,
  `PircSpacing.tooltipPaddingInline/Block`. No Material ripples or tinted
  overlays; theme identity is cached per brightness.
- **Design and differences:** C visual foundations / E22 settings. Unlike
  Material 3 defaults, surfaces carry no tint and feedback uses the pirc fill
  tokens.
- **Code and gallery/tests:** `packages/pirc_ui/lib/src/theme.dart`;
  `packages/pirc_ui/test/theme_test.dart` groups `$brightness theme`,
  `surfaces have no tint…`, `opens a menu and a dialog while the AppBar scrolls`;
  gallery `Samples.sections` (`test/support/gallery.dart`) consumed by
  `components_test.dart`/`components_golden_test.dart`.

### P0-2b Buttons

- **Symbols:** `pircFontWeight`, `pircButtonLabel`, `pircButtonOverlay`,
  `pircFilledButtonStyle`, `pircFilledButtonThemeStyle`,
  `pircOutlinedButtonStyle`, `pircTextButtonStyle`, `inkButtonStyle`,
  `plainButtonStyle`, `dangerButtonStyle`, `ghostButtonStyle`
  (`components/buttons.dart`), plus `PircTheme.of` button/icon-button themes.
- **Tokens/behavior:** filled ink `action.primary`/`onPrimary`; outlined ghost
  text `text.primary` with `line.default`; text action `text.primary`; danger
  `status.dangerSoft`/`status.danger`; focus `accent.default` at
  `PircSize.strokeFocus` (1.5); hover/press `fill.hover`/`fill.hoverStrong`;
  disabled uses `PircGeometry.disabledOpacity`; 44 minimum target
  (`PircSize.touchTargetMin`), `PircSpacing.buttonPaddingInline`, pill
  (`StadiumBorder`), button type 15/500 (`PircType.button`), icon 18
  (`PircSize.iconRow`), `PircMotion.standard`. `FilledButton.tonal` keeps its
  secondary fill; pure style helpers give explicit variants without
  `BuildContext`.
- **Design and differences:** C `.c-btn` (`components.md`) and E25/E26
  primary/danger actions. Framework buttons are fully token-themed; ghost uses
  `line.default`; height is driven by the 44 token, not a separate small style.
- **Code and gallery/tests:** `packages/pirc_ui/lib/src/components/buttons.dart`;
  `packages/pirc_ui/test/theme_test.dart` group `buttons`; gallery
  `Samples.sections` (`Buttons`).

### P0-2c Overlays: dialog, sheet, snackbar, popup menu

- **Symbols:** theme slots `DialogThemeData`, `BottomSheetThemeData`,
  `SnackBarThemeData`, `PopupMenuThemeData` inside `PircTheme.of`
  (`theme.dart`); `withResponsiveAppBar` adjusts snackbar width for the app.
- **Tokens/behavior:** dialog `surface.layer`, `titleLarge` 20/600, radius
  `PircRadius.xl`, elevation overlay, scrim barrier, `PircSpacing.stackLg`
  actions; sheet `surface.layer`, top radius `PircRadius.panel`, handle
  `line.strong` 36×5, `showDragHandle: true`; snackbar floating, width
  `PircSize.snackbarWidth` capped with phone gutters, background
  `text.primary`, text `surface.page`, pill shape; popup menu `surface.layer`,
  radius `PircRadius.lg`, `PircSpacing.stackXs`.
- **Close, focus, keyboard, large text:** dismissal/barrier/Back remain owned by
  the opening call; sheet content owns keyboard inset and scrolling (overlay
  golden scene lifts content above a 280 px inset and caps height at 80%).
  Dialog/sheet buttons inherit the focus rings from P0-2b; desktop-focus
  goldens include focus on the danger/primary action. Long dialog/snackbar
  text wraps at 280 width; snackbar narrow gutters are verified.
- **Design and differences:** nearest sources E25/E26 confirmations, C1b model
  panel, C11/C30 notification settings. Material dialog/sheet/snackbar/popup
  menu is fully re-themed rather than using framework visuals; grouped sheet
  content stays on `surface.grouped` over a `surface.layer` sheet. Existing
  `SnackBar` call sites remain the interim ink pill until the separate toast
  component replaces them.
- **Code and gallery/tests:** `theme.dart`;
  `packages/pirc_ui/test/theme_test.dart` group `overlays` (long dialog/snackbar
  at 280, snackbar at 700);
  `packages/pirc_ui/test/theme_overlay_golden_test.dart` and
  `packages/pirc_ui/test/goldens/overlay_{dialog,sheet,snackbar}_*.png` (light
  and dark, narrow/desktop focus/keyboard);
  `apps/app/test/theme_test.dart` (settings, profile/group sheets, snackbar
  gutters); screen goldens `apps/app/test/goldens/approval_*.png`,
  `notifications_*.png`.

### P0-2d Fields and rows

- **Symbols:** theme slots `inputDecorationTheme`, `listTileTheme`,
  `checkboxTheme`, `radioTheme`, `textSelectionTheme` in `PircTheme.of`
  (`theme.dart`).
- **Tokens/behavior:** input filled `surface.subtle`, radius `PircRadius.md`,
  no idle border, focus `accent.default` at `PircSize.strokeFocus` (1.5),
  error/focused-error `status.danger`; padding
  `PircSpacing.fieldPaddingInline/Block`; hint/label `text.muted`; helper/error
  `errorMaxLines: 3`; list tile minimum `PircSize.listTileMinHeight` (56),
  horizontal 16, title `row` 15/400 `text.primary`, subtitle `secondary`
  13/muted, selected `fill.active`; checkbox/radio `accent.default` /
  `line.strong`, `PircSize.strokeControl`; cursor/selection/handles
  `accent.default`/`accent.soft`/`accent.default`.
- **Close, focus, keyboard, large text:** focus border is an inner 1.5 accent
  stroke; fields keep normal focus/locator semantics and callers own keyboard
  scrolling; multiline/error text wraps up to three lines. The work composer and
  new-conversation fields deliberately opt out (`filled: false`, all borders
  none) so their shell owns `surface.input` and focus.
- **Design and differences:** nearest C `.c-field`/E22 grouped settings. The
  theme is the generic field/row baseline; composer shells opt out rather than
  stacking a second fill or focus frame, and grouped settings rows continue to
  use the grouped components.
- **Code and gallery/tests:** `theme.dart`;
  `packages/pirc_ui/test/theme_test.dart` group `fields and rows`;
  `apps/app/test/theme_test.dart` composer/new-conversation opt-out tests;
  gallery `Samples.sections` (`Form controls`).

### P0-2e Title bar and responsive width

- **Symbols:** `appBarTheme` in `PircTheme.of` (`theme.dart`); `appTheme`,
  `withResponsiveAppBar` (`apps/app/lib/src/render_bridge.dart`).
- **Tokens/behavior:** `titleSmall` mapped to `PircType.titleBar` 16/600;
  background `surface.page`; foreground `text.primary`; elevation and
  `scrolledUnderElevation` 0; `PircSize.topBar` (56); bar icons
  `PircSize.iconBar` (22). `withResponsiveAppBar` centers compact (< 600)
  titles even with asymmetric actions and left-aligns panes; it also caps the
  snackbar width with phone gutters. Settings keeps its `surface.grouped`
  override; terminal keeps its dark bar.
- **Design and differences:** E22 phone title is centered and panes left-align;
  the app applies this by available width in `PircApp`'s `MaterialApp.builder`
  rather than caching width in the theme.
- **Code and gallery/tests:** `packages/pirc_ui/lib/src/theme.dart`,
  `apps/app/lib/src/render_bridge.dart`,
  `packages/pirc_ui/test/theme_test.dart` group `title bar`,
  `apps/app/test/theme_test.dart` (`settings title is centered at 375…`,
  `an asymmetric compact AppBar still centers its title`), app screen goldens
  `apps/app/test/screens_golden_test.dart`.

### P0-2f Controls and PircProgress

- **Symbols:** theme slots `switchTheme`, `segmentedButtonTheme`,
  `sliderTheme`, `expansionTileTheme`, `scrollbarTheme`, `tabBarTheme`,
  `progressIndicatorTheme`, `navigationBarTheme`, `navigationRailTheme`,
  `badgeTheme` (`theme.dart`); progress widgets `PircProgress`,
  `PircProgressSize` (`compact`, `inline`, `block`), `PircProgressPainter`,
  `PircSpinner` alias (`components/progress.dart`, exported from `pirc_ui.dart`).
- **Tokens/behavior:** switches use `accent.default`/`line.strong` with
  disabled opacity; segmented controls use `surface.layer`/`fill.hover`,
  `PircSize.segmentHeight` (36), `PircType.segment`, `PircRadius.md`, hairline
  border and `PircMotion.standard`; sliders use `action.primary`/`line.strong`,
  `PircSize.sliderTrackHeight`, thumb/overlay tokens; tabs/navigation use
  `tabIndicator`/`accent.soft`, icon 22 and type tokens. `PircProgress` defaults
  to `inline`; sizes map to `PircSize.progressCompact/Inline/Block` (12/16/20),
  stroke `PircSize.progressStrokeWidth` (2), color `accent.default`, one-second
  lap `PircMotion.ringLap`. Its 270° arc becomes a complete static circle when
  `PircMotionPolicy.allowsLoops` is false (reduced motion/off); it exposes
  `semanticLabel`, wraps in `RepaintBoundary`, and can be constrained smaller by
  an outer `SizedBox`.
- **Design and differences:** C `c-switch`/`c-seg`/`c-loading` and E22 settings.
  Material control colors are replaced by tokens; `PircProgress` replaces
  default framework spinners and stays static under reduced/off. This is the
  shared spinner, not the separate F completion `ProgressRing`.
- **Code and gallery/tests:** `packages/pirc_ui/lib/src/theme.dart`,
  `packages/pirc_ui/lib/src/components/progress.dart`;
  `packages/pirc_ui/test/theme_test.dart` groups `controls` and `progress`
  (sizes, stroke, outer constraints, reduced/off loop policy);
  `packages/pirc_ui/test/connection_states_test.dart`; gallery
  `Samples.sections` (`Progress`, `Form controls`).

## P0-3 Reconnect banner and connection frame

- **Symbols:** `ConnectionBanner`, `LoadingOverlay`, `BlockingPage`
  (`components/connection_states.dart`); `ConnectionFrame`
  (`apps/app/lib/src/connection/connection_screens.dart`); `PircProgress`.
- **Tokens/behavior:** `ConnectionBanner` takes `text`, `reconnecting` and
  `topInset`; it uses `status.warningSoft` / `text.warning` with `bodySmall`,
  `PircSize.iconInline` (`cloud_off_outlined` offline) or inline
  `PircProgress` when reconnecting, and a `liveRegion` semantics node. It never
  offers resend. `ConnectionFrame` keeps one fixed `Column` with the keyed hint
  slot (`connection-hint-slot`) above the router, handles the top safe-area
  inset once, reduces router top padding by slot progress, and keeps the router
  identity keyed by gateway/account so hints do not remount it. Hint states:
  offline/reconnecting/connecting; expand/collapse uses `standard`, keeps the
  last text on exit and during offline transitions, fades 150 ms under reduced
  motion without moving the slot, and jumps when off. Fatal gates clear the
  slot; first cold load uses `LoadingOverlay` (block progress, no buttons,
  static reduced/off); a retry after a session exists keeps the existing tree
  with `AbsorbPointer`/`ExcludeFocus`/`ExcludeSemantics` until settled.
- **Close, focus, keyboard:** no close action or buttons; retry blocks keyboard
  focus and restores a previously focused editable only when focus was not
  moved, no sheet/route owns it and the field still exists. Account switches
  are a blocking load, not an ordinary banner. Tests cover reverse/offline,
  reduced/off, cold start, sockets, focus retention/cancel, sheet/route changes
  and retry blocking.
- **Design and differences:** nearest C state / `c-loading` rules and existing E
  connection frame. Deliberately no modal dialog or resend control; the banner
  is a persistent slot that removes framework-default layout jumps and reuses
  `PircProgress`.
- **Code and tests:** `packages/pirc_ui/lib/src/components/connection_states.dart`,
  `packages/pirc_ui/test/connection_states_test.dart`,
  `apps/app/lib/src/connection/connection_screens.dart`,
  `apps/app/test/connection_test.dart` group `connection frame`; no dedicated
  gallery/golden entry (covered by widget tests; screen goldens are in
  `apps/app/test/screens_golden_test.dart`).

## P0-2g Shared time picker

- **Exact symbols:** `showPircTimePicker` (returns `Future<TimeOfDay?>`) and
  `PircTimePickerDialog` (`components/time_picker.dart`, exported from
  `pirc_ui.dart`). There is no public `PircTimePicker` class; `PircTimePicker`
  is only the gallery/test group label. `_PircTimePickerRoute` and internal
  focus/dial widgets are private.
- **Behavior and focus/keyboard:** opens a pirc dialog with clock dial and text
  entry (`dial`/`input`, switchable unless `dialOnly`/`inputOnly`), 12/24-hour
  display from `alwaysUse24HourFormat` or ambient `MediaQuery`, localized
  labels from `MaterialLocalizations` plus overrides. Close via cancel, confirm,
  Back or Escape, or dismissible barrier, returning `null` or the selected time
  once; initial focus is the dial-hour control or hour input, hour submit moves
  to minutes, mode toggle moves focus, dial arrow keys adjust hour/minute,
  Enter/Space activates pressables, and tests confirm focus returns to the
  trigger. Input fields are numeric 2-digit, show a live error region on invalid
  values, and lift/resize with `MediaQuery.viewInsets`; dialog content scrolls
  within safe area (240 dial, max width 360). Dial labels use
  `MediaQuery.textScalerOf`; semantics expose hour/minute/dial values and
  increased/decreased actions. Route fade follows `PircMotionPolicy` (`enter`/
  `exit`, 150 ms linear reduced, instant off).
- **Tokens:** `surface.layer`, `PircRadius.xl`/`md`/`pill`,
  `PircElevationTokens.float`, `PircSpacing`, `PircSize.iconBar`/`touchTarget*`/
  `strokeFocus`, `PircMotionPolicy`, colors `accent.default`/`onSoft`/`soft`,
  `fill.hover`, `text.*`, `status.danger`, `scrim`.
- **Design and differences:** nearest C11/C30 notification settings and the
  pirc dialog/field/button language; no dedicated time-picker mock. It replaces
  framework `showTimePicker` with pirc surface, dial, mode/period controls,
  validation styling and localizations rather than Material defaults.
- **Code and gallery/tests:** `packages/pirc_ui/lib/src/components/time_picker.dart`;
  app caller `_pickTime` in `apps/app/lib/src/settings/notifications_page.dart`;
  gallery helper `packages/pirc_ui/test/support/time_picker_gallery.dart`
  (`timePickerGallerySections`, section `PircTimePicker`); tests
  `packages/pirc_ui/test/time_picker_test.dart` (group `PircTimePicker`) and
  `time_picker_golden_test.dart` with goldens
  `goldens/time_picker_{dial,dial_12h,input_error}_{light,dark}.png`; app tests
  `overlay_time_picker_test.dart`, `overlays_time_picker_golden_test.dart` with
  `goldens/overlays_notifications_time_picker_375_{light,dark}.png` and
  `..._zh_375_...png`.

## P0-2g Shared text selection toolbar

- **Exact symbols:** `PircTextSelectionToolbar` and static
  `PircTextSelectionToolbar.labelFor(BuildContext, ContextMenuButtonItem)`
  (`components/selection_toolbar.dart`, exported from `pirc_ui.dart`). There is
  no public `PircSelectionToolbar` class.
- **Behavior and focus/keyboard:** wraps a text field's `contextMenuAnchors`
  and platform `ContextMenuButtonItems`, preserving item order/actions and
  custom labels; labels use `MaterialLocalizations`/`CupertinoLocalizations`
  otherwise. Anchored above or below the selection, flips near the top, clamps
  to an 8 px screen/safe-area margin, and wraps long rows inside available
  width; each item has a 44 minimum target, focus ring (1.5 accent), hover/press
  fills, disabled styling and semantics. Escape invokes `onDismiss` when
  provided; `autofocusFirst` defaults false so pointer selections keep field
  focus; Tab traversal, Enter and Space activate. The caller hides the toolbar
  through the item/`onDismiss` callbacks. It is wired in `composerContextMenu`
  (`apps/app/lib/src/work/composer/attachment_input.dart`), including the
  custom Paste that attaches clipboard images once before pasting text, and is
  used by `work/composer/composer.dart` and
  `work/new_conversation/new_conversation_screen.dart`.
- **Tokens:** `surface.layer`, `PircRadius.lg` surface, `PircRadius.sm`
  buttons, `PircElevationTokens.float`, `fill.hover`/`fill.hoverStrong`,
  `accent.default`, `text.primary`/`text.faint`, `labelLarge` 15/500, 44
  spacing/target and 8 px safe-area margins.
- **Design and differences:** nearest pirc sheet/button/type language and the
  composer field; no separate selection-toolbar mock. Replaces framework
  `AdaptiveTextSelectionToolbar` appearance without changing platform menu
  items, labels, order or actions.
- **Code and gallery/tests:** `packages/pirc_ui/lib/src/components/selection_toolbar.dart`,
  `apps/app/lib/src/work/composer/attachment_input.dart`;
  gallery helper `packages/pirc_ui/test/support/selection_toolbar_gallery.dart`
  (`selectionToolbarGallerySections`, section `PircTextSelectionToolbar`);
  tests `packages/pirc_ui/test/selection_toolbar_test.dart` and
  `selection_toolbar_golden_test.dart` with goldens
  `goldens/selection_toolbar_{light,dark}.png` and
  `selection_toolbar_wrapped_{light,dark}.png`; app tests
  `overlay_paste_menu_test.dart`, `overlays_paste_menu_golden_test.dart` with
  `goldens/overlays_composer_{paste,standard_menu}_375_{light,dark}.png`.
