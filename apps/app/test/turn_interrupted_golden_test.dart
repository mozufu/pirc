@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/turn_interrupted.dart';

void main() {
  for (final (chinese, width, mode) in [
    (true, 375.0, ThemeMode.light),
    (false, 1300.0, ThemeMode.dark),
  ]) {
    final name =
        'turn_interrupted${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
    appTest(name, (tester) async {
      await tester.runAsync(
        () => loadGoldenFonts(
          textFont: chinese ? cjkGoldenFont : '/System/Library/Fonts/SFNS.ttf',
        ),
      );
      await openInterrupted(
        tester,
        width: width,
        height: 800,
        language: chinese ? 'zh-TW' : 'en',
        mode: mode,
        text: chinese
            ? '我先檢查了版面，問題出在鍵盤'
            : 'I checked the layout first; the problem is the keyboard',
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
