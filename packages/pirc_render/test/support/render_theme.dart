import 'package:flutter/material.dart';
import 'package:pirc_render/pirc_render.dart';

/// A theme carrying every color name the renderer reads.
ThemeData renderTestTheme([Brightness brightness = Brightness.light]) {
  final dark = brightness == Brightness.dark;
  final names = [
    'accent.default',
    'border.default',
    'code.bg',
    'code.head',
    'code.text',
    'line.default',
    'line.hairline',
    'line.strong',
    'status.danger',
    'surface.page',
    'surface.subtle',
    'text.muted',
    'text.primary',
    'text.secondary',
    'web.bg',
    for (final group in [
      'comment',
      'keyword',
      'string',
      'number',
      'title',
      'type',
      'attr',
      'tag',
      'del',
      'meta',
    ])
      'web.hl-$group',
    'web.bg-hover',
    'web.bg-subtle',
    'web.line',
    'web.line-dark',
    'web.muted',
  ];
  return ThemeData(
    brightness: brightness,
    extensions: [
      RenderColors({
        for (final name in names)
          name: dark ? const Color(0xFFDDDDDD) : const Color(0xFF333333),
      }),
    ],
  );
}
