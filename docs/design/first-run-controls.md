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
  height cap and scrollable body.
- **Motion/platform:** full open uses `enter` slide+fade and `exit` close;
  reduced motion is a 150 ms linear fade with no displacement; off jumps
  instantly; live preference changes finish mid-flight; platform
  `disableAnimations` takes priority over app full while preserving the 150 ms
  fade. Barrier, close button, Escape and Back dismiss once and return focus
  to the trigger.
- **Nearest references and differences:** E22 grouped sheet language and the
  existing themed `showModalBottomSheet` goldens, restyled as a pirc route with
  explicit `PircMotionPolicy` handling instead of framework defaults. No
  dedicated design mock exists for the first-run sheets.
- **AST gate:** `pirc_sheet.dart` is the registered wrapper in
  `apps/app/test/ui_gate_test.dart` with one `PopupRoute` call; evidence is
  this legend, `packages/pirc_ui/test/support/pirc_sheet_gallery.dart` and
  `packages/pirc_ui/test/pirc_sheet_test.dart`. App call sites use
  `showPircSheet` directly and add no framework overlay entry points.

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
