import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/error_words.dart';
import 'package:pirc_app/src/known_text.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

/// The Rust the codes come from, without its tests.
final _sources = [
  for (final crate in ['pirc-gateway', 'pirc-node', 'pirc-providers'])
    for (final file in Directory(
      '../../crates/$crate/src',
    ).listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.rs') &&
          !RegExp(
            r'(/|^)(tests?|\w*_tests?|test_support)(/|\.rs$)',
          ).hasMatch(file.path))
        // A test module ends at its closing brace; code may follow it.
        file.readAsStringSync().replaceAll(
          RegExp(
            r'#\[cfg\(test\)\]\s*(?:pub(?:\(\w+\))? )?mod \w+ \{.*?\n\}',
            dotAll: true,
          ),
          '',
        ),
];

/// How a code is written: an error made with it, or a status beside it.
final _codes = [
  RegExp(
    r'(?:\b(?:Api|Backend|Op|Page)?Error::(?:new|coded)\(\s*'
    r'(?:[0-9]+|status|[a-z.]+status)?\s*,?\s*|\bconflict_code\(\s*|'
    r'"code":\s*|\brefus\w*\(\s*(?:[0-9]+,\s*)?|\bfail(?:ed)?\(\s*[0-9]+,\s*)'
    r'"([a-z][a-z0-9_]+)"',
  ),
  RegExp(r'\(\s*[45][0-9][0-9],\s*"([a-z][a-z0-9_]+)"'),
];

void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('every code of the Gateway and the Node has Chinese words', () {
    final codes = {
      for (final source in _sources)
        for (final pattern in _codes)
          for (final match in pattern.allMatches(source)) match[1]!,
    };
    // The scan still finds them.
    expect(codes.length, greaterThan(200));
    expect(codes, containsAll(['update_refused', 'host_write_pending']));
    const none = 'no words';
    // The code of a proposal card is not a refusal: the card words it.
    final cards = File('lib/src/proposal_words.dart').readAsStringSync();
    expect([
      for (final code in codes.toList()..sort())
        if (zh.errorByCode(code, none) == none && !cards.contains("'$code'"))
          code,
    ], isEmpty);
    expect(en.errorByCode('not_found', 'No pot'), 'No pot');
  });

  test('every code of a thread notice has words', () {
    final codes = {
      for (final source in _sources)
        for (final match in RegExp(
          r'Card::notice\(\s*"(\w+)"',
        ).allMatches(source))
          match[1]!,
    };
    expect(codes, noticeCodes.toSet());
  });

  test('every sentence with its own words is one the server writes', () {
    // Literals as they read: line continuations joined, format places filled.
    final literals = [
      for (final source in _sources)
        for (final match in RegExp(
          r'"((?:[^"\\]|\\.)*)"',
          dotAll: true,
        ).allMatches(source))
          match[1]!
              .replaceAll(RegExp(r'\\\n\s*'), '')
              .replaceAll(RegExp(r'\{[^{}]*\}'), '5')
              .replaceAll(r'\"', '"'),
    ];
    for (final (reason, pattern) in refusalReasons) {
      final whole = RegExp('^(?:$pattern)\$');
      expect(literals.any(whole.hasMatch), isTrue, reason: reason);
      expect(zh.errorByReason(reason, 'no words'), isNot('no words'));
    }
    for (final (pattern, words) in valuedReasons) {
      final whole = RegExp('^(?:$pattern)\$');
      expect(literals.any(whole.hasMatch), isTrue, reason: pattern);
      expect(words(zh, '5'), isNot(words(en, '5')));
    }
  });

  test('a refusal is worded by its sentence, else by its code', () {
    expect(
      errorWords(zh, 'invalid', 'A message is 1 byte to 32 KiB'),
      '訊息長度要在 1 byte 到 32 KiB 之間',
    );
    expect(
      errorWords(
        zh,
        'conflict',
        'At most 20 devices can be paired; revoke one '
            'first',
      ),
      '最多配對 20 台裝置，請先撤銷一台',
    );
    expect(errorWords(zh, 'node_offline', 'Node is offline'), 'Node 離線中');
    expect(errorWords(zh, 'something_newer', 'As sent'), 'As sent');
    expect(errorWords(zh, 'not_found', 'No pot p-1'), '找不到要操作的項目（No pot p-1）');
    expect(
      errorWords(en, 'node_offline', 'Node is offline'),
      'Node is offline',
    );
  });

  test('a refused approval of a limit that is off says to close it', () {
    for (final (l10n, words) in [
      (
        en,
        'This limit is off now, so there is nothing to raise. '
            'Deny the request to close it.',
      ),
      (zh, '這項上限現在是關閉的，沒有可以提高的。拒絕這個申請就能結束它。'),
    ]) {
      expect(errorWords(l10n, 'budget_unlimited', 'Refused.'), words);
    }
  });

  for (final language in ['zh-TW', 'en']) {
    appTest('a refused answer reads in the app\'s language ($language)', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
          },
        ),
      );
      final error = errorFor(apiError(403, 'forbidden', 'Not allowed'))!;
      expect(
        error.message,
        language == 'en' ? 'Not allowed' : '沒有權限執行這個操作（Not allowed）',
      );
      expect(error.serverMessage, 'Not allowed');
    });
  }
}
