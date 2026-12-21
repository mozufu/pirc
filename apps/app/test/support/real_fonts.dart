import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/web_cjk_fonts.dart';

import 'fonts.dart';
import 'harness.dart';

bool _cjkLoaded = false;

/// Loads the real SF faces and registers the CJK font as a fallback family,
/// so English keeps its normal metrics and zh-TW renders real glyphs.
Future<void> loadRealFonts(WidgetTester tester) async {
  if (_cjkLoaded) return;
  await tester.runAsync(() async {
    await loadGoldenFonts();
    final bytes = await File(cjkGoldenFont).readAsBytes();
    await (FontLoader(
      _cjkFamily,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });
  _cjkLoaded = true;
}

const _cjkFamily = 'PircGoldenCjk';

/// Supplies the loaded CJK face as the app theme's fallback.
class TestCjkFonts extends WebCjkFontsController {
  @override
  WebCjkFontsState build() => const WebCjkFontsState(
    families: [_cjkFamily],
    labelReady: true,
    uiReady: true,
    fullReady: true,
  );
}

/// Saved state for the narrow 320 px / 1.3 text tests in [language].
Saved narrowSaved(String language) => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: language,
    PrefKeys.textScale: 1.3,
  },
);
