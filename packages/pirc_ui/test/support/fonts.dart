import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// The system font with Traditional Chinese glyphs that the zh-TW golden
/// images use as their default family: San Francisco has none, and the
/// test text engine has no fallback font.
const cjkGoldenFont = '/System/Library/Fonts/Supplemental/Arial Unicode.ttf';

bool _loaded = false;

/// Loads real fonts for golden images (macOS only, tag `golden`): every
/// font the app bundles (the icon fonts) and the system San Francisco font
/// (or [textFont]) as the default family and SF Mono as `monospace`.
Future<void> loadGoldenFonts({
  String textFont = '/System/Library/Fonts/SFNS.ttf',
}) async {
  if (_loaded) return;
  _loaded = true;
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json'))
          as List<Object?>;
  for (final family in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(family['family']! as String);
    for (final font
        in (family['fonts']! as List).cast<Map<String, Object?>>()) {
      loader.addFont(rootBundle.load(font['asset']! as String));
    }
    await loader.load();
  }
  Future<ByteData> system(String path) async =>
      ByteData.sublistView(await File(path).readAsBytes());
  await (FontLoader(
    'monospace',
  )..addFont(system('/System/Library/Fonts/SFNSMono.ttf'))).load();
  for (final family in ['Roboto', '.SF UI Text', '.SF UI Display']) {
    await (FontLoader(family)..addFont(system(textFont))).load();
  }
}
