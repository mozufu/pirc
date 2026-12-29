import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// The four widths of every screen's golden images: phone, tablet
/// portrait, tablet landscape and desktop (E spec § 9).
const goldenWidths = [375.0, 700.0, 1000.0, 1300.0];

/// The window height of a golden image: 812 on a phone, else 900.
double goldenHeight(double width) => width < 600 ? 812 : 900;

bool _loaded = false;

/// The system font with Traditional Chinese glyphs that the zh-TW golden
/// images use as their default family: San Francisco has none, and the
/// test text engine has no fallback font.
const cjkGoldenFont = '/System/Library/Fonts/Supplemental/Arial Unicode.ttf';

/// Loads real fonts for golden images (macOS only, tag `golden`): every
/// font the app bundles (the icon fonts) and the system San Francisco font
/// (or [textFont]) as the default family and SF Mono as `monospace`. Fonts
/// stay loaded for the test file, so a file uses one [textFont].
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
  // The last one is what a macOS golden (`TargetPlatform.macOS`) asks for.
  for (final family in [
    'Roboto',
    '.SF UI Text',
    '.SF UI Display',
    '.AppleSystemUIFont',
  ]) {
    await (FontLoader(family)..addFont(system(textFont))).load();
  }
}

bool _readingLoaded = false;

/// Loads Roboto, which comes with the Flutter SDK, as the default family and
/// `monospace`: for a test of a layout at a large text size, where the test
/// font is far wider than what people read. Works on every platform.
Future<void> loadReadingFonts() async {
  if (_readingLoaded) return;
  _readingLoaded = true;
  final root = Platform.environment['FLUTTER_ROOT']!;
  final bytes = await File(
    '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  ).readAsBytes();
  for (final family in [
    'Roboto',
    '.SF UI Text',
    '.SF UI Display',
    '.AppleSystemUIFont',
    'monospace',
  ]) {
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}
