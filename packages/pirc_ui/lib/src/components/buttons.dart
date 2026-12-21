export 'pirc_pressable.dart';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../tokens.g.dart';

/// A token's weight value as a Flutter font weight.
FontWeight pircFontWeight(int weight) =>
    FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)];

/// The pirc button label: 15/500.
TextStyle? pircButtonLabel(TextTheme text) => text.labelLarge?.copyWith(
  fontSize: PircType.button.size,
  height: PircType.button.lineHeight! / PircType.button.size,
  fontWeight: pircFontWeight(PircType.button.weight),
  letterSpacing: PircType.button.letterSpacing,
);

/// Button feedback: token hover and press fills, nothing while disabled.
/// Standalone button press motion is added by P2-4; this keeps the color
/// states in step with tappable rows.
WidgetStateProperty<Color?> pircButtonOverlay(PircColorTokens colors) =>
    WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return Colors.transparent;
      if (states.contains(WidgetState.pressed) ||
          states.contains(WidgetState.focused)) {
        return colors['fill.hoverStrong'];
      }
      if (states.contains(WidgetState.hovered)) {
        return colors['fill.hover'];
      }
      return Colors.transparent;
    });

WidgetStateProperty<Color?> _solidColor(Color enabled, Color disabled) =>
    WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled) ? disabled : enabled,
    );

WidgetStateProperty<BorderSide?> _focusSide(
  PircColorTokens colors, {
  BorderSide idle = BorderSide.none,
}) => WidgetStateProperty.resolveWith((states) {
  if (states.contains(WidgetState.disabled)) return idle;
  if (states.contains(WidgetState.focused)) {
    return BorderSide(
      color: colors['accent.default'],
      width: PircSize.strokeFocus,
    );
  }
  return idle;
});

ButtonStyle _buttonBase(
  PircColorTokens colors,
  TextTheme text, {
  WidgetStateProperty<Color?>? foreground,
  WidgetStateProperty<Color?>? background,
  required WidgetStateProperty<BorderSide?> side,
}) => ButtonStyle(
  foregroundColor: foreground,
  iconColor: foreground,
  backgroundColor: background,
  overlayColor: pircButtonOverlay(colors),
  side: side,
  shape: const WidgetStatePropertyAll(StadiumBorder()),
  minimumSize: const WidgetStatePropertyAll(
    Size(PircSize.touchTargetMin, PircSize.touchTargetMin),
  ),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: PircSpacing.buttonPaddingInline),
  ),
  textStyle: WidgetStatePropertyAll(pircButtonLabel(text)),
  iconSize: const WidgetStatePropertyAll(PircSize.iconRow),
  animationDuration: PircMotion.standard,
  mouseCursor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.disabled)
        ? SystemMouseCursors.basic
        : WidgetStateMouseCursor.adaptiveClickable,
  ),
);

/// A filled button (`c-btn`) with explicit background and foreground tokens.
ButtonStyle pircFilledButtonStyle(
  PircColorTokens colors,
  TextTheme text, {
  required Color background,
  required Color foreground,
  Color? disabledBackground,
  Color? disabledForeground,
  BorderSide? side,
}) {
  final disabledBackgroundColor =
      disabledBackground ??
      background.withValues(alpha: background.a * PircGeometry.disabledOpacity);
  final disabledForegroundColor =
      disabledForeground ??
      foreground.withValues(alpha: foreground.a * PircGeometry.disabledOpacity);
  return _buttonBase(
    colors,
    text,
    foreground: _solidColor(foreground, disabledForegroundColor),
    background: _solidColor(background, disabledBackgroundColor),
    side: _focusSide(colors, idle: side ?? BorderSide.none),
  );
}

/// The common filled-button theme without fixed colors, so `FilledButton`
/// keeps `action.primary` and `FilledButton.tonal` keeps its secondary fill.
ButtonStyle pircFilledButtonThemeStyle(
  PircColorTokens colors,
  TextTheme text,
) => _buttonBase(
  colors,
  text,
  foreground: null,
  background: null,
  side: _focusSide(colors),
);

/// `c-btn.ghost`: no fill, `line.default` inner line and ink text.
ButtonStyle pircOutlinedButtonStyle(
  PircColorTokens colors,
  TextTheme text, {
  Color? foreground,
}) {
  final ink = foreground ?? colors['text.primary'];
  final line = colors['line.default'];
  return _buttonBase(
    colors,
    text,
    foreground: _solidColor(
      ink,
      ink.withValues(alpha: ink.a * PircGeometry.disabledOpacity),
    ),
    background: const WidgetStatePropertyAll(Colors.transparent),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return BorderSide(
          color: line.withValues(alpha: line.a * PircGeometry.disabledOpacity),
          width: PircSize.strokeBorder,
        );
      }
      if (states.contains(WidgetState.focused)) {
        return BorderSide(
          color: colors['accent.default'],
          width: PircSize.strokeFocus,
        );
      }
      return BorderSide(color: line, width: PircSize.strokeBorder);
    }),
  );
}

/// Text actions use the primary text token, with a focus outline instead of
/// a permanent border.
ButtonStyle pircTextButtonStyle(PircColorTokens colors, TextTheme text) {
  final ink = colors['text.primary'];
  return _buttonBase(
    colors,
    text,
    foreground: _solidColor(
      ink,
      ink.withValues(alpha: ink.a * PircGeometry.disabledOpacity),
    ),
    background: const WidgetStatePropertyAll(Colors.transparent),
    side: _focusSide(colors),
  );
}

/// `c-btn.dark`: the ink fill, for the one main action of a sheet.
ButtonStyle inkButtonStyle(BuildContext context) => pircFilledButtonStyle(
  PircColorTokens.of(context),
  Theme.of(context).textTheme,
  background: PircColorTokens.of(context)['action.primary'],
  foreground: PircColorTokens.of(context)['action.onPrimary'],
);

/// `c-btn`: the hover fill with ink text.
ButtonStyle plainButtonStyle(BuildContext context) => pircFilledButtonStyle(
  PircColorTokens.of(context),
  Theme.of(context).textTheme,
  background: PircColorTokens.of(context)['fill.hover'],
  foreground: PircColorTokens.of(context)['text.primary'],
);

/// `c-btn.danger`: the soft danger fill with danger text.
ButtonStyle dangerButtonStyle(BuildContext context) => pircFilledButtonStyle(
  PircColorTokens.of(context),
  Theme.of(context).textTheme,
  background: PircColorTokens.of(context)['status.dangerSoft'],
  foreground: PircColorTokens.of(context)['status.danger'],
);

/// `c-btn.ghost`: no fill, a 1 line inside, ink text.
ButtonStyle ghostButtonStyle(BuildContext context) => pircOutlinedButtonStyle(
  PircColorTokens.of(context),
  Theme.of(context).textTheme,
);
