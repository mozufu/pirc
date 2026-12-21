import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// The new UX-03 list states: Chat and Work with search open in the title
/// row, and the static first-load Chat skeleton.
enum _Scene { chatSearch, workSearch, chatLoading }

class _HoldPotsGateway extends FakeGateway {
  final hold = Completer<ApiResponse>();

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/pots') {
      requests.add(request);
      return hold.future;
    }
    return super.answer(request);
  }
}

void runListStateGoldens({bool chinese = false}) {
  for (final scene in _Scene.values) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final suffix = chinese ? '_zh' : '';
        final name =
            '${_name(scene)}$suffix'
            '_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => chinese
                ? loadGoldenFonts(textFont: cjkGoldenFont)
                : loadGoldenFonts(),
          );
          final saved = Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              if (chinese) PrefKeys.language: 'zh-TW',
            },
          );
          switch (scene) {
            case _Scene.chatSearch:
            case _Scene.workSearch:
              final work = scene == _Scene.workSearch;
              final gateway = work
                  ? WorkFixture().install()
                  : ChatFixture().install();
              final container = await pumpApp(
                tester,
                gateway: gateway,
                width: width,
                height: goldenHeight(width),
                location: work ? '/work' : '/chat',
                saved: saved,
                overrides: [clockProvider.overrideWithValue(() => fixedNow)],
                reduceMotion: true,
              );
              container.read(themeModeProvider.notifier).select(mode);
              await tester.pumpAndSettle();
              final field = find.byKey(const ValueKey('list-search-field'));
              await tester.tap(field);
              await tester.pumpAndSettle();
              await tester.enterText(field, work ? 'travel' : 'hotel');
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('search-cancel')),
                findsOneWidget,
              );
            case _Scene.chatLoading:
              final fixture = ChatFixture();
              final gateway = _HoldPotsGateway();
              fixture.install(gateway);
              final container = await pumpApp(
                tester,
                gateway: gateway,
                width: width,
                height: goldenHeight(width),
                location: '/chat',
                saved: saved,
                overrides: [clockProvider.overrideWithValue(() => fixedNow)],
                reduceMotion: true,
                settle: false,
              );
              for (
                var i = 0;
                i < 20 &&
                    container.read(appConnectionStateProvider) !=
                        AppConnectionState.online;
                i++
              ) {
                await tester.pump(const Duration(milliseconds: 10));
              }
              container.read(themeModeProvider.notifier).select(mode);
              await tester.pump(const Duration(milliseconds: 50));
              await tester.pump();
              expect(
                find.byKey(const ValueKey('list-skeleton-chat')),
                findsOneWidget,
              );
              await tester.pumpAndSettle();
              await expectLater(
                find.byType(MaterialApp),
                matchesGoldenFile('goldens/$name.png'),
              );
              gateway.hold.complete(reply(200, {'pots': fixture.pots}));
              await tester.pumpAndSettle();
              await disposeApp(tester);
              return;
          }
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }
    }
  }
}

String _name(_Scene scene) => switch (scene) {
  _Scene.chatSearch => 'chat_search_active',
  _Scene.workSearch => 'work_search_active',
  _Scene.chatLoading => 'chat_loading',
};
