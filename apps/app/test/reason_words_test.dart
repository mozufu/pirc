import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/reason_words.dart';

/// Every source under [directory] in one string, line continuations joined.
String _sources(String directory, String extension) => [
  for (final file in Directory(
    directory,
  ).listSync(recursive: true).whereType<File>())
    if (file.path.endsWith(extension))
      file.readAsStringSync().replaceAll(RegExp(r'\\\n\s*'), ''),
].join();

void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));
  final chinese = RegExp(r'[\u4e00-\u9fff]');

  test(
    'the Gateway\'s fixed reasons are still its own and read in Chinese',
    () {
      final rust = _sources('../../crates/pirc-gateway/src/pots', '.rs');
      for (final reason in [
        'You are no longer a member of that group',
        'Delivery could not be confirmed',
        'The pot was archived',
        'The causal root was stopped',
        'The pot stopped before it took the message',
        'The pot is archived',
      ]) {
        expect(rust, contains(reason));
        expect(replyReason(zh, reason), matches(chinese), reason: reason);
        expect(replyReason(en, reason), reason);
      }
      expect(
        replyReason(zh, 'The causal root reached its depth limit (8)'),
        '這串訊息已達深度上限（8）',
      );
      expect(replyReason(zh, 'HTTP 503 from there'), 'HTTP 503 from there');
    },
  );

  test(
    'the phone\'s own push errors are still its own and read in Chinese',
    () {
      final kotlin = _sources(
        'android/app/src/main/kotlin/org/mozufu/pirc/push',
        '.kt',
      );
      for (final error in [
        'The gateway gave no push key',
        'The gateway gave no subscription',
        'The gateway gave no subscription id',
        'This device is not paired',
        'The distributor is not installed',
        'Could not register with the distributor',
        'The distributor gave no Web Push keys; it needs UnifiedPush 3',
        'Could not register this endpoint',
      ]) {
        expect(kotlin, contains('"$error"'));
        expect(pushSetupError(zh, error), matches(chinese), reason: error);
      }
      expect(pushSetupError(zh, 'The gateway answered 502'), 'Gateway 回應 502');
      expect(pushSetupError(zh, 'NETWORK'), 'NETWORK');
    },
  );

  test('a shipped mode reads in Chinese until the user changes it', () {
    for (final (id, file) in [('directory', 'directory'), ('pot', 'pot')]) {
      final text = File(
        '../../crates/pirc-config/src/modes/$file.md',
      ).readAsStringSync();
      String field(String name) =>
          RegExp('^$name: (.*)\$', multiLine: true).firstMatch(text)![1]!;
      final (_, description) = modeWords(
        zh,
        id,
        field('label'),
        field('description'),
      );
      expect(description, matches(chinese), reason: id);
    }
    expect(modeWords(zh, 'directory', 'Mine', 'My own.'), ('Mine', 'My own.'));
  });
}
