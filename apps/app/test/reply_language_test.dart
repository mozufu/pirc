import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _path = '/api/agent-preferences';
const _row = ValueKey('reply-language-row');
const _select = ValueKey('reply-language');
const _menuKey = ValueKey<String>('pirc-select-menu');

Future<FakeGateway> _page(
  WidgetTester tester, {
  bool supported = true,
  Saved? saved,
  double width = 1000,
  void Function(FakeGateway g)? routes,
}) async {
  final gateway = FakeGateway(
    capabilities: capabilitiesJson(replyLanguage: supported),
  );
  routes?.call(gateway);
  await pumpApp(
    tester,
    gateway: gateway,
    saved: saved,
    width: width,
    height: 900,
    location: '/settings/general',
  );
  return gateway;
}

PircSelectField<ReplyLanguage> _field(WidgetTester tester) =>
    tester.widget(find.byKey(_select));

Future<void> _choose(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(_select));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(of: find.byKey(_menuKey), matching: find.text(label)),
  );
  await tester.pump();
}

void main() {
  appTest('nothing is shown for a Gateway without the setting', (tester) async {
    final g = await _page(tester, supported: false);
    expect(find.byKey(_row), findsNothing);
    expect(find.text('Write to me in'), findsNothing);
    expect(g.sent('GET', _path), isEmpty);
  });

  appTest('saves the chosen language and shows the saving state', (
    tester,
  ) async {
    var language = 'app';
    final pending = Completer<ApiResponse?>();
    final g = await _page(
      tester,
      routes: (g) {
        g.json['GET $_path'] = (_) => {
          'replyLanguage': language,
          'appLanguage': 'en',
        };
        g.routes.add(
          (request) => request.method == 'PUT' && request.path == _path
              ? pending.future
              : null,
        );
      },
    );
    expect(_field(tester).value, ReplyLanguage.app);
    expect(_field(tester).semanticLabel, 'Reply language');
    await tester.tap(find.byKey(_select));
    await tester.pumpAndSettle();
    for (final label in ['Same as the app', 'Traditional Chinese', 'English']) {
      expect(
        find.descendant(of: find.byKey(_menuKey), matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.tap(
      find.descendant(
        of: find.byKey(_menuKey),
        matching: find.text('Traditional Chinese'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(_field(tester).enabled, isFalse);
    expect(_field(tester).value, ReplyLanguage.traditionalChinese);
    expect(find.bySemanticsLabel('Saving'), findsOneWidget);
    expect(g.sent('PUT', _path).single.json, {'replyLanguage': 'zh-Hant'});
    language = 'zh-Hant';
    pending.complete(reply(200, {'replyLanguage': language}));
    await tester.pumpAndSettle();
    expect(_field(tester).enabled, isTrue);
    expect(_field(tester).value, ReplyLanguage.traditionalChinese);
    expect(find.bySemanticsLabel('Saving'), findsNothing);
  });

  appTest('says when a change was not saved or may not have arrived', (
    tester,
  ) async {
    var lost = false;
    await _page(
      tester,
      routes: (g) {
        g.json['GET $_path'] = (_) => {
          'replyLanguage': 'en',
          'appLanguage': 'en',
        };
        g.json['PUT $_path'] = (_) => lost
            ? throw const TransportException('response lost')
            : apiError(500, 'node_error', 'no');
      },
    );
    await _choose(tester, 'Same as the app');
    await tester.pumpAndSettle();
    expect(find.text('The change was not saved.'), findsOneWidget);
    expect(_field(tester).value, ReplyLanguage.english);

    lost = true;
    await _choose(tester, 'Same as the app');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Not sure the change reached the Gateway.'),
      findsOneWidget,
    );
    expect(_field(tester).enabled, isTrue);
  });

  for (final (name, answer) in [
    ("a proxy's 502", const ApiResponse(502, [])),
    ("a proxy's 504", const ApiResponse(504, [])),
    ('a node that did not answer', apiError(504, 'node_timeout')),
  ]) {
    appTest('a change answered by $name may have arrived', (tester) async {
      await _page(
        tester,
        routes: (g) {
          g.json['GET $_path'] = (_) => {
            'replyLanguage': 'en',
            'appLanguage': 'en',
          };
          g.json['PUT $_path'] = (_) => answer;
        },
      );
      await _choose(tester, 'Same as the app');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Not sure the change reached the Gateway.'),
        findsOneWidget,
      );
    });
  }

  appTest('offers a retry when the setting cannot be read', (tester) async {
    var broken = true;
    await _page(
      tester,
      routes: (g) {
        g.json['GET $_path'] = (_) => broken
            ? apiError(500, 'node_error', 'no')
            : {'replyLanguage': 'en', 'appLanguage': 'en'};
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('This setting could not be read.'), findsOneWidget);
    expect(find.byKey(_select), findsNothing);
    broken = false;
    await tester.tap(find.byKey(const ValueKey('reply-language-retry')));
    await tester.pumpAndSettle();
    expect(_field(tester).value, ReplyLanguage.english);
  });

  appTest('a language a newer Gateway has is shown as none chosen', (
    tester,
  ) async {
    await _page(
      tester,
      routes: (g) {
        g.json['GET $_path'] = (_) => {
          'replyLanguage': 'fr',
          'appLanguage': 'en',
        };
      },
    );
    await tester.pumpAndSettle();
    expect(_field(tester).value, isNull);
    expect(_field(tester).enabled, isTrue);
  });

  appTest('is named apart from the app language and works from the keyboard', (
    tester,
  ) async {
    final g = await _page(
      tester,
      width: 375,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      routes: (g) {
        g.json['GET $_path'] = (_) => {
          'replyLanguage': 'app',
          'appLanguage': 'en',
        };
        g.json['PUT $_path'] = (_) => {'replyLanguage': 'en'};
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('回覆'), findsOneWidget);
    expect(find.text('回覆時使用'), findsOneWidget);
    expect(_field(tester).semanticLabel, '回覆語言');
    expect(find.textContaining('再選一次「跟隨 App」。'), findsOneWidget);
    bool onSelect() {
      var inside = false;
      final target = tester.element(find.byKey(_select));
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        if (e == target) inside = true;
        return !inside;
      });
      return inside;
    }

    for (var i = 0; i < 20 && !onSelect(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onSelect(), isTrue, reason: 'Tab reaches the select');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byKey(_menuKey), matching: find.text('English')),
    );
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _path).single.json, {'replyLanguage': 'en'});
    expect(tester.takeException(), isNull);
  });

  appTest('following the app takes the language it is shown in here', (
    tester,
  ) async {
    final g = await _page(
      tester,
      routes: (g) {
        g.json['GET $_path'] = (_) => {
          'replyLanguage': 'app',
          'appLanguage': 'zh-Hant',
        };
        g.json['PUT $_path'] = (_) => {};
      },
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('last set to Traditional Chinese, on another device'),
      findsOneWidget,
    );
    await _choose(tester, 'Same as the app');
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _path).single.json, {
      'replyLanguage': 'app',
      'appLanguage': 'en',
    });
  });

  group('the Gateway is told the language of the app', () {
    Future<(FakeGateway, ProviderContainer)> open(
      WidgetTester tester, {
      String? known,
      String? before,
      bool supported = true,
    }) async {
      var told = known;
      final gateway = FakeGateway(
        capabilities: capabilitiesJson(replyLanguage: supported),
      );
      gateway.json['GET $_path'] = (_) => {
        'replyLanguage': 'app',
        'appLanguage': told,
      };
      gateway.json['PUT $_path'] = (request) {
        told = (request.json! as Map)['appLanguage'] as String;
        return {};
      };
      final container = await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.toldLanguage: ?before,
          },
        ),
      );
      await tester.pumpAndSettle();
      return (gateway, container);
    }

    List<Object?> told(FakeGateway g) => [
      for (final request in g.sent('PUT', _path)) request.json,
    ];

    appTest('the first time, and when it changes here', (tester) async {
      final (g, container) = await open(tester);
      expect(told(g), [
        {'appLanguage': 'en'},
      ]);
      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      expect(told(g), [
        {'appLanguage': 'en'},
        {'appLanguage': 'zh-Hant'},
      ]);
    });

    appTest('when it changed while the Gateway was away', (tester) async {
      final (g, _) = await open(tester, known: 'zh-Hant', before: 'zh-Hant');
      expect(told(g), [
        {'appLanguage': 'en'},
      ]);
    });

    appTest('but not by opening a second device', (tester) async {
      final (g, _) = await open(tester, known: 'zh-Hant');
      expect(told(g), isEmpty);
    });

    appTest('and an older Gateway is asked nothing', (tester) async {
      final (g, _) = await open(tester, supported: false);
      expect(g.sent('GET', _path), isEmpty);
    });
  });
}
