import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme.dart';
import '../tokens.g.dart';

/// Text style for the compact search field's entered text (E1/E2: 15).
///
/// Keeping the style without a fixed line height lets the field grow with the
/// text scale instead of clipping large text inside the touch target.
final TextStyle pircSearchTextStyle = TextStyle(fontSize: PircType.row.size);

/// The compact search decoration used by the Chat and Work lists (E1/E2
/// `e-search`): subtle `fill.hover`, `md` radius, 18 icon and muted hint.
///
/// The visual box is 44 high — [PircSize.touchTargetMin] — rather than the
/// design's 40, so the whole field is one accessible touch target. It has no
/// fixed height and grows with large text. Focus uses the shared 1.5
/// `accent.default` inner border.
InputDecoration pircCompactSearchDecoration(
  BuildContext context, {
  required String hint,
}) {
  final colors = PircColorTokens.of(context);
  final text = Theme.of(context).textTheme;
  final radius = BorderRadius.circular(PircRadius.md);
  OutlineInputBorder border([BorderSide side = BorderSide.none]) =>
      OutlineInputBorder(borderRadius: radius, borderSide: side);

  return InputDecoration(
    isDense: true,
    hintText: hint,
    hintStyle: text.bodyMedium?.copyWith(color: colors['text.muted']),
    prefixIcon: const Icon(LucideIcons.search, size: PircSize.iconRow),
    prefixIconConstraints: const BoxConstraints(
      minWidth: PircSize.touchTargetMin,
      minHeight: PircSize.touchTargetMin,
    ),
    filled: true,
    fillColor: colors['fill.hover'],
    contentPadding: const EdgeInsets.symmetric(
      horizontal: PircSpacing.fieldPaddingInline,
    ),
    border: border(),
    enabledBorder: border(),
    disabledBorder: border(),
    focusedBorder: border(
      BorderSide(color: colors['accent.default'], width: PircSize.strokeFocus),
    ),
    errorBorder: border(
      BorderSide(color: colors['status.danger'], width: PircSize.strokeBorder),
    ),
    focusedErrorBorder: border(
      BorderSide(color: colors['status.danger'], width: PircSize.strokeFocus),
    ),
  );
}
