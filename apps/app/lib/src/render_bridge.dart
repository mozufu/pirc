import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Renderer color names that the design tokens call differently.
const _renderAliases = {
  'border.default': 'line.default',
  'code.head': 'text.muted',
  'web.bg': 'surface.page',
  'web.line': 'line.hairline',
  'web.muted': 'text.muted',
  'web.bg-hover': 'fill.hover',
  'web.bg-subtle': 'surface.subtle',
  'web.code-bg': 'code.bg',
  'web.code-head': 'text.muted',
  'web.code-ink': 'code.text',
  'web.hl-comment': 'code.hl.comment',
  'web.hl-keyword': 'code.hl.keyword',
  'web.hl-string': 'code.hl.string',
  'web.hl-number': 'code.hl.number',
  'web.hl-title': 'code.hl.title',
  'web.hl-type': 'code.hl.type',
  'web.hl-attr': 'code.hl.attr',
  'web.hl-tag': 'code.hl.tag',
  'web.hl-del': 'code.hl.delete',
  'web.hl-meta': 'code.hl.meta',
  'web.line-dark': 'line.strong',
};

/// The renderer's colors for [brightness], from the design tokens.
RenderColors renderColors(Brightness brightness) {
  final colors = PircTheme.colors(brightness);
  return RenderColors({
    ...colors,
    for (final MapEntry(:key, :value) in _renderAliases.entries)
      key: colors[value]!,
  });
}

final _themes = <String, ThemeData>{};

/// The app theme: design tokens plus the renderer's color extension.
ThemeData appTheme(
  Brightness brightness, {
  List<String> fontFamilyFallback = const [],
}) => _themes.putIfAbsent(
  '${brightness.name}:${fontFamilyFallback.join(',')}',
  () {
    final base = PircTheme.of(
      brightness,
      fontFamilyFallback: fontFamilyFallback,
    );
    return base.copyWith(
      extensions: [...base.extensions.values, renderColors(brightness)],
    );
  },
);

/// Keeps the renderer's language in step with the app's locale.
class AppRenderLocalizations extends CatalogRenderLocalizations {
  const AppRenderLocalizations();

  @override
  void watch(BuildContext context) => Localizations.localeOf(context);
}

/// The compact layout centres AppBar titles; panes at 600 and wider left-align
/// them. A floating snackbar stays within the 420 max width and keeps the
/// phone side gutters when the window is narrower. The theme itself is cached
/// by brightness only, so the app applies this by available width in its
/// builder.
ThemeData withResponsiveAppBar(ThemeData theme, double width) {
  final compact = width < PircBreakpoints.portrait;
  final appBar = theme.appBarTheme;
  final snackWidth = math.min(
    PircSize.snackbarWidth,
    math.max(0.0, width - 2 * PircSpacing.gutterPhone),
  );
  final snackBar = theme.snackBarTheme;
  if (appBar.centerTitle == compact && snackBar.width == snackWidth) {
    return theme;
  }
  return theme.copyWith(
    appBarTheme: appBar.copyWith(centerTitle: compact),
    snackBarTheme: snackBar.copyWith(width: snackWidth),
  );
}
