import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_cards.dart';
import 'package:pirc_app/src/known_text.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The Gateway's notices: a typed one by its code, and one stored as an English
/// sentence by that sentence.
void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));
  final chinese = RegExp(r'[\u4e00-\u9fff]');

  test('every notice code has a text', () {
    for (final code in noticeCodes) {
      expect(noticeText(zh, code, const {}), matches(chinese), reason: code);
    }
    expect(noticeText(zh, 'something_newer', const {}), isNull);
  });

  test('old sentences are recognised', () {
    for (final body in [
      "You stopped Mo's reply.",
      'Mo could not answer this message: Agent loop crashed: x',
      'Not everything here was woken.\n\nMo was not woken: The pot is '
          'archived\nBo was not woken: The causal root reached its depth '
          'limit (4)',
      'Not everything here was woken.',
      "The pot's earlier session is gone, so a new one was started. It does "
          'not remember what was said before.',
      'Budget request denied.',
      'Budget request approved: 2500000 more micro-dollars this month.',
      'Budget request approved: 12000 more tokens today.',
      'Model approval denied for the work titled "Fix CI", reason "no"',
      'Denied net.send toward the target "a@b.c", reason "no"',
      'Opened "Fix CI" in repo.',
      'Proposes handing over 2 items.',
      'Asks to use openai/gpt for "Fix CI".',
      'Budget request: 12000 more tokens today.\n\nReason: long task',
      'Loop guard: I suspended this causal root because it repeats.',
    ]) {
      expect(systemNotice(zh, body), matches(chinese), reason: body);
    }
    expect(
      systemNotice(
        zh,
        'Not everything here was woken.\n\nMo was not woken: The pot is '
        'archived',
      ),
      '這裡不是每個 pot 都被喚醒。\nMo沒有被喚醒：這個 pot 已封存',
    );
    expect(systemNotice(zh, "You stopped Mo's reply."), '你停止了Mo的回覆。');
    expect(
      systemNotice(en, "You stopped Mo's reply.", readOnly: true),
      "The user stopped Mo's reply.",
    );
    // A person's words are never taken for a notice.
    expect(
      previewLine(zh, 'user', "You stopped Mo's reply."),
      "You stopped Mo's reply.",
    );
    expect(previewLine(zh, 'system', 'Schedule this task?'), '要排定這個任務嗎？');
  });

  for (final (language, readOnly, shown) in [
    ('zh', false, '你停止了Mo的回覆。'),
    ('zh', true, '使用者停止了Mo的回覆。'),
    ('en', false, "You stopped Mo's reply."),
    ('en', true, "The user stopped Mo's reply."),
  ]) {
    testWidgets('a typed notice is written for its reader ($language, '
        '${readOnly ? 'point of view' : 'chat'})', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: PircTheme.of(Brightness.light),
            locale: Locale(language),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ThreadNotice(
                text: "You stopped Mo's reply.",
                notice: const NoticeCard(
                  code: 'reply_stopped',
                  potId: 'p1',
                  values: {'name': 'Mo'},
                ),
                readOnly: readOnly,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(shown, findRichText: true), findsOneWidget);
    });
  }
}
