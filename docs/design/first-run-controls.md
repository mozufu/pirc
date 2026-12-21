# First-run controls legend (stage 2b)

Descriptive map of the shared UI added for the native first-run flow. This is a
UI-gate reference, not an acceptance record or device result; see
[plans/app-ui-f.md](../../plans/app-ui-f.md) §11 and
[plans/app-ui-consistency.md](../../plans/app-ui-consistency.md).

## Shared sheet wrapper (PircSheet)

- **Symbols:** `PircSheet`, `PircSheetCloseButton` and `showPircSheet<T>` in
  `packages/pirc_ui/lib/src/components/pirc_sheet.dart`, exported from
  `package:pirc_ui/pirc_ui.dart`. The wrapper owns the `surface.layer` panel,
  top `PircRadius.panel` radius, `PircElevationTokens.overlayPop` shadow,
  36×5 `line.strong` handle, optional title/close header, optional grouped
  `surface.grouped` body, safe-area/keyboard inset, 640 wide-window cap, 86%
  height cap and scrollable body. The body is under a transparent `Material`
  so fields and rows keep their themed inks. A bounded header caps its share
  at 40% of the sheet height; a longer title scrolls in place instead of
  pushing the scrollable body and actions out.
- **Confirmations:** `PircConfirmSheet` and `showPircConfirmSheet` use the same
  route and surface. `PircConfirmSheet` lays out a wrapping message and/or
  custom content above a 16 px inset row with the secondary Cancel action
  (`plainButtonStyle`) first and the primary action (`inkButtonStyle`, or
  `dangerButtonStyle` when `danger` is true) second; the bottom padding is
  24. `showPircConfirmSheet` resolves `true` only from the confirm action and
  `false` from Cancel, the close button, Escape, Back and the scrim. It
  defaults `useRootNavigator` to true to match the dialogs it replaces.
  Stateful confirmations (typed name, asynchronously loaded preview) build
  `PircConfirmSheet` directly inside `showPircSheet`.
- **Motion/platform:** full open uses `enter` slide+fade and `exit` close;
  reduced motion is a 150 ms linear fade with no displacement; off jumps
  instantly; live preference changes finish mid-flight; platform
  `disableAnimations` takes priority over app full while preserving the 150 ms
  fade. Barrier, close button, Escape and Back dismiss once and return focus
  to the trigger. The route does not capture `InheritedTheme` and reads the
  scrim token from the live theme, so theme, locale and motion changes update
  an open sheet, its title, scrim and closing duration immediately.
- **Nearest references and differences:** E22 grouped sheet language, E25/E26
  confirmation language and the existing themed `showModalBottomSheet`
  goldens, restyled as a pirc route with explicit `PircMotionPolicy` handling
  instead of framework defaults. No dedicated design mock exists for the
  first-run sheets. Confirm sheet states are recorded in
  `packages/pirc_ui/test/goldens/pirc_confirm_sheet_{narrow,desktop_focus}_{light,dark}.png`.
- **AST gate:** `pirc_sheet.dart` is the registered wrapper in
  `apps/app/test/ui_gate_test.dart` with one `PopupRoute` call; evidence is
  this legend, `packages/pirc_ui/test/support/pirc_sheet_gallery.dart`,
  `packages/pirc_ui/test/pirc_sheet_test.dart` and
  `packages/pirc_ui/test/pirc_confirm_sheet_golden_test.dart`. App call sites
  use `showPircSheet` / `showPircConfirmSheet` directly and add no framework
  overlay entry points. Kept dialogs and their reasons are listed in
  [controls.md](controls.md#p2-1d-sheet-and-confirmation-migration).

## Static brand mark (PircBrandMark)

- **Symbols:** `PircBrandMark` and `PircBrandMarkPainter` in
  `packages/pirc_ui/lib/src/components/brand_mark.dart`, exported from
  `package:pirc_ui/pirc_ui.dart`. Draws the exact 160-unit helper path, dot and
  rounded-square colors of `brand/app-icon-{light,dark}.svg` from brightness,
  with no ticker or animation (stage 3b F motion is separate). Decorative by
  default; pass `semanticLabel` to expose it as an image.
- **Difference and tests:** static brand visual only for stage 2b, aligned
  with the latest app mark rather than the F avatar painter. Tests:
  `packages/pirc_ui/test/brand_mark_test.dart`. No golden images are added in
  this batch.

## Welcome screen and preferences sheet

- **Files:** `apps/app/lib/src/first_run/welcome_screen.dart`
  (`WelcomeScreen({super.key, required VoidCallback onStart})`). The welcome is
  a static brand visual (`PircBrandMark`, outlined with `line.strong` like the
  app-icon previews so it reads on `surface.grouped`), concise localized copy,
  one primary **Get started** (`FilledButton`) and a secondary text action for
  **Language & appearance**. It requests no permissions and has no ticker.
- **Preferences sheet:** uses `showPircSheet` with `grouped: true` and E22
  `GroupLabel` / `GroupedList` / `PircOptionRow` check rows. It reuses the
  current `languageProvider`, `themeModeProvider`, `textScaleProvider` and
  `motionPreferenceProvider`, applies changes immediately (title and copy
  follow locale changes through `titleBuilder`) and persists locally. Defaults
  are follow-system language, appearance and motion effects plus default text
  size; all four groups stay in the sheet until closed. Back, scrim, Escape and
  the close button dismiss the sheet before the welcome leaves.
- **States/tests:** light/dark, narrow width, 195% combined text scale, keyboard
  inset, immediate apply/persist/reopen, Back order, focus, headings/buttons
  and selected-row semantics are covered by `apps/app/test/welcome_screen_test.dart`
  with `apps/app/test/support/welcome_test_harness.dart`; the real app with
  `Saved.fresh()` is covered by
  `apps/app/test/first_run_preferences_app_test.dart` (open sheet theme,
  title, scrim and motion/off/system-reduced closing behavior). No golden
  images are added in this batch.

## Pairing help sheet

- **File:** `apps/app/lib/src/first_run/pairing_help.dart`
  (`showPairingHelp(BuildContext context)`). It opens a grouped
  `showPircSheet` with the concise pairing prerequisites and three public
  GitHub deployment documents:
  `docs/deploy/reverse-proxy.md#device-tokens`,
  `docs/deploy/troubleshooting.md` and `docs/deploy/quickstart-linux.md`.
- **Browser and copy fallback:** nearest existing pattern is the
  browser-with-copy-fallback in `updates/updates.dart`, restyled here with the
  shared sheet instead of an unadapted dialog. Android uses
  `AppLinks.openBrowser`; Web opens a new tab through `WebPage`; a failure or
  missing browser opens a second `PircSheet` showing the exact address with a
  **Copy** action that changes to **Copied**; if the platform refuses the
  clipboard the address stays selectable and **Copy** stays available for a
  retry. Back closes the fallback sheet first and then help. The sheet never
  shows pairing links, tokens or secrets and has no Settings replay or
  permission prompt.
- **States/tests:** light/dark surface, grouped rows with external-link icons
  and docs paths, one sheet at a time above the host, narrow width, 130% text
  and keyboard inset, headings/link-row/close semantics and clipboard writes
  are covered by `apps/app/test/pairing_help_test.dart`. No golden images are
  added in this batch.
