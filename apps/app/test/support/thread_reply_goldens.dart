import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

// F phone 04 and 10, with static dots and a fourth group member to exercise
// overflow. The DM has no running work, so its usual status stays visible.
enum _Scene {
  replying('dm_replying'),
  stopping('dm_stopping'),
  overflow('group_overflow'),
  participants('group_participants');

  const _Scene(this.name);
  final String name;
  bool get group => this == overflow || this == participants;
}

const _members = ['p-butler', 'p-research', 'p-tester', 'p-designer'];
const _stopPath = '/api/threads/t-butler/replies/r1/stop';

FakeGateway _gateway(bool group, bool chinese) {
  final threadId = group ? 't-mobile' : 't-butler';
  final question = switch ((group, chinese)) {
    (true, true) => '大家可以在週五前確認登入畫面嗎？',
    (false, true) => '幫我看看昨晚的測試為什麼失敗。',
    (true, false) => 'Can everyone review the login screen before Friday?',
    (false, false) => 'Can you check why the nightly tests failed?',
  };
  final messages = [
    messageJson(
      1,
      switch ((group, chinese)) {
        (true, true) => '平板版面已經完成了。',
        (false, true) => '昨晚有三個測試失敗。',
        (true, false) => 'The tablet layout is ready.',
        (false, false) => 'Three tests failed last night.',
      },
      threadId: threadId,
      authorId: group ? 'p-research' : 'p-butler',
      createdAt: at(10, 58),
    ),
    messageJson(
      2,
      question,
      threadId: threadId,
      authorKind: 'user',
      createdAt: at(10, 59),
    ),
  ];
  final ChatFixture fixture;
  if (group) {
    messages.last['all'] = true;
    fixture = GroupFixture()
      ..pots.add(potJson('p-designer', 'Designer', color: 4))
      ..group['pots'] = _members
      ..messages = messages;
  } else {
    fixture = ConversationFixture()
      ..unread = 0
      ..messages = messages;
  }
  fixture.pots.first['needsYou'] = 0;
  if (chinese) {
    const names = ['管家', '研究員', '測試員', '設計師'];
    for (final pot in fixture.pots) {
      final i = _members.indexOf(pot['id'] as String);
      if (i != -1) (pot['profile'] as Map)['name'] = names[i];
    }
    if (fixture is GroupFixture) fixture.group['name'] = '行動開發小組';
  }
  fixture.threads.firstWhere((t) => t['id'] == threadId)
    ..['lastMessage'] = lastJson(question, at(10, 59), authorKind: 'user')
    ..['updatedAt'] = at(10, 59)
    ..['unread'] = 0;
  final gateway = fixture.install();
  (gateway.capabilities['features']! as Map)['threadReplies'] = {
    'supported': true,
    'enabled': true,
    'version': 1,
  };
  final replies = [
    for (final (i, pot) in _members.take(group ? 4 : 1).indexed)
      <String, Object?>{
        'id': 'r${i + 1}',
        'threadId': threadId,
        'potId': pot,
        'triggerMessageId': 'm2',
        'phase': 'replying',
        'version': 3,
        'createdAt': at(10, 59),
        'startedAt': at(10, 59),
        'expiresAt': at(11, 1),
      },
  ];
  gateway.json['GET /api/threads/$threadId/replies'] = (_) => {
    'now': at(11),
    'replies': replies,
  };
  if (!group) {
    gateway.json['POST $_stopPath'] = (_) {
      replies.single
        ..['phase'] = 'stopping'
        ..['version'] = 4;
      return {'reply': replies.single, 'result': 'stopping', 'now': at(11)};
    };
  }
  return gateway;
}

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _show(
  WidgetTester tester,
  _Scene scene,
  FakeGateway gateway,
) async {
  // Check small controls explicitly: they can fit under the full-screen
  // golden comparator's pixel tolerance on a wide display.
  final send = _key('thread-send');
  final l10n = AppLocalizations.of(tester.element(send));
  expect(_key('reply-bubble'), findsOneWidget);
  for (var i = 0; i < 3; i++) {
    expect(_key('reply-dot-$i'), findsOneWidget);
  }
  if (scene.group) {
    if (l10n.localeName.startsWith('zh')) {
      expect(find.bySemanticsLabel('管家、研究員、測試員、設計師正在回覆'), findsOneWidget);
    }
    expect(find.byTooltip(l10n.send), findsOneWidget);
    expect(_key('thread-stop-icon'), findsNothing);
    for (final id in _members.take(3)) {
      expect(_key('reply-avatar-$id'), findsOneWidget);
    }
    expect(
      find.descendant(of: _key('reply-overflow'), matching: find.text('+1')),
      findsOneWidget,
    );
    if (scene == _Scene.participants) {
      await tester.tap(_key('reply-indicator'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.replyingTitle), findsOneWidget);
      for (final id in _members) {
        expect(_key('reply-participant-$id'), findsOneWidget);
      }
    }
    return;
  }
  expect(_key('reply-avatars'), findsNothing);
  expect(find.byTooltip(l10n.stopThisReply), findsOneWidget);
  expect(tester.widget<IconButton>(send).onPressed, isNotNull);
  if (scene == _Scene.stopping) {
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(gateway.sent('POST', _stopPath).single.json, {'version': 3});
    expect(_key('reply-indicator'), findsNothing);
    expect(tester.widget<IconButton>(send).onPressed, isNull);
    expect(find.byTooltip(l10n.replyStopping), findsOneWidget);
    expect(find.text(l10n.replyStopping), findsOneWidget);
    expect(
      tester.getBottomLeft(find.text(l10n.replyStopping)).dy,
      lessThan(tester.getTopLeft(_key('thread-composer-field')).dy),
    );
  }
  expect(_key('thread-stop-icon'), findsOneWidget);
}

void runReplyGoldens({bool chinese = false}) {
  for (final scene in _Scene.values) {
    for (final width in chinese ? const [375.0] : goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'thread_reply_${scene.name}${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => chinese
                ? loadGoldenFonts(textFont: cjkGoldenFont)
                : loadGoldenFonts(),
          );
          final gateway = _gateway(scene.group, chinese);
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: scene.group
                ? '/chat?open=t-mobile'
                : '/chat?open=pot:p-butler',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          if (chinese) {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          await _show(tester, scene, gateway);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
