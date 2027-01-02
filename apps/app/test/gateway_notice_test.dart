import 'dart:io';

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

  test('the archive and delete preview reads in Chinese, and every sentence '
      'of it is one the Gateway writes', () {
    final source = [
      for (final file in ['retire', 'handover'])
        File('../../crates/pirc-gateway/src/pots/$file.rs').readAsStringSync(),
    ].join();
    for (final (sentence, written) in [
      ('stays with the archived pot', null),
      ('is cancelled', null),
      ('goes on without a pot; you take it over', null),
      ('the group has no host', null),
      ('Choose a new host for the group first', null),
      ("The user does not hold a pot's responsibilities", null),
      ('The reminder ends', null),
      ('A group is hosted by a pot', null),
      ('Mo may do less', '{} may do less'),
      ('Mo may not work there', '{} may not work there'),
      ('Mo is not in the group', '{} is not in the group'),
      (
        'Mo had this recently; only the user can hand it back',
        '{} had this recently; only the user can hand it back',
      ),
      ('It changed or is gone', null),
      (
        '2 waiting messages and events are dropped',
        '{queued} waiting messages and events are dropped',
      ),
      (
        'Mo takes no wakes and does nothing until restored',
        '{} takes no wakes and does nothing until restored',
      ),
      ('goes to the trash with it', null),
      (
        'Mo stops at once and goes to the trash',
        '{} stops at once and goes to the trash',
      ),
      (
        'Its conversation, memory, personality and settings, for 30 days in '
            'the trash',
        'Its conversation, memory, personality and settings, for {} days in '
            'the trash',
      ),
      (
        'Its activity and its messages in groups, with its name and look, '
            'until your retention removes them',
        null,
      ),
      (
        'Its activity and its messages in threads, with its name and look, '
            'until your retention removes them',
        null,
      ),
      (
        'Its personality, settings and memory; restoring does not take '
            'handed-over items back',
        null,
      ),
    ]) {
      expect(source, contains('"${written ?? sentence}'), reason: sentence);
      expect(handoverReason(zh, sentence), matches(chinese), reason: sentence);
      expect(handoverReason(en, sentence), sentence);
    }
    // What a Gateway without the trash writes.
    for (final sentence in [
      'is removed',
      'Its session, memory, personality and settings are deleted',
    ]) {
      expect(source, isNot(contains('"$sentence')), reason: sentence);
      expect(handoverReason(zh, sentence), matches(chinese), reason: sentence);
    }
    expect(handoverReason(zh, 'Anything else'), 'Anything else');
  });

  test('why a scheduled run has no answer reads in Chinese', () {
    final source = File(
      '../../crates/pirc-gateway/src/schedules/timer.rs',
    ).readAsStringSync();
    for (final sentence in [
      'The Gateway stopped while it was starting the run',
      'The Gateway stopped before the task reached the agent',
      'The agent stopped before it took the task',
      'The run ended without a final answer',
    ]) {
      expect(source, contains('"$sentence"'), reason: sentence);
      expect(runResultText(zh, sentence), matches(chinese), reason: sentence);
      expect(runResultText(en, sentence), sentence);
    }
    expect(source, contains('"Could not start the run: {message}"'));
    expect(
      runResultText(zh, 'Could not start the run: Node 離線中'),
      '無法開始這次執行：Node 離線中',
    );
    expect(runResultText(zh, 'All tests passed.'), 'All tests passed.');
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
