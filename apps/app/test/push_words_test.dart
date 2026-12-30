import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/known_text.dart';

/// Every key of a push's words (`crates/pirc-gateway/src/push/text.rs`) has
/// words in the Android app, in the web's service worker and, for the
/// confirmations the app's own notifications name, in the app.
void main() {
  final gateway = File(
    '../../crates/pirc-gateway/src/push/text.rs',
  ).readAsStringSync();
  final constants = {
    for (final match in RegExp(
      r'pub const (\w+): &str =\s*"(\w+)";',
    ).allMatches(gateway))
      match[1]!: match[2]!,
  };
  final worker = File('web/sw.js').readAsStringSync();
  final android = File(
    'android/app/src/main/kotlin/org/mozufu/pirc/notifications/KnownText.kt',
  ).readAsStringSync();

  test('every key has words in the Android app and the service worker', () {
    expect(constants.length, greaterThan(30));
    final words = worker.substring(
      worker.indexOf('const ZH_WORDS'),
      worker.indexOf('const ZH_FIXED'),
    );
    for (final key in constants.values) {
      expect(words, matches(RegExp('\\b$key: \\{')), reason: '$key in sw.js');
      // A title sent as it is has no words of its own.
      if (key == 'asSent') continue;
      final named = key == 'summary' ? 'PushNote.SUMMARY_KEY' : '"$key"';
      expect(android, contains(named), reason: '$key in KnownText.kt');
    }
  });

  test('every confirmation a push names has Chinese words in the app', () {
    final zh = lookupAppLocalizations(const Locale('zh'));
    final from = gateway.indexOf('const CONFIRMATIONS');
    final confirmations = gateway.substring(from, gateway.indexOf('];', from));
    final table = [
      for (final match in RegExp(
        r'\(\s*(CONFIRM_\w+),\s*"(.+?)",?\s*\)',
      ).allMatches(confirmations))
        (constants[match[1]!]!, match[2]!),
    ];
    final keys = constants.entries
        .where((entry) => entry.key.startsWith('CONFIRM_'))
        .map((entry) => entry.value);
    expect(table.map((row) => row.$1).toSet(), keys.toSet());
    for (final (key, english) in table) {
      final title = english.replaceAll('{schedule}', 'Water');
      final shown = questionTitle(zh, title);
      expect(shown, isNot(title), reason: key);
      expect(shown, matches(RegExp(r'[\u4e00-\u9fff]')), reason: key);
      // The Android app knows the same English.
      expect(android, contains('"$key" to "$english"'), reason: key);
    }
  });
}
