import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

const _path = '/api/agent-preferences';
const _group = ValueKey('compaction-percent-group');
const _slider = ValueKey('compaction-percent');
const _value = ValueKey('compaction-percent-value');
const _error = ValueKey('compaction-percent-error');
const _tokens = ValueKey('compaction-percent-tokens');
const _automatic = ValueKey('compaction-percent-automatic');

class _Granted extends ManagementAccess {
  @override
  AccessState build() => AccessState(
    phase: AccessPhase.granted,
    capabilities: const ['providers'],
  );
}

/// The providers page; [stored] is what the Gateway keeps, changed by a `PUT`
/// the way the Gateway changes it.
Future<FakeGateway> _page(
  WidgetTester tester, {
  Map<String, Object?>? capabilities,
  Map<String, Object?>? stored,
  Saved? saved,
  double width = 1000,
  bool granted = true,
  int? contextWindow = 1000000,
  void Function(FakeGateway g)? routes,
}) async {
  final preferences =
      stored ?? {'questionLanguage': 'conversation', 'compactionPercent': 80};
  final gateway = FakeGateway(
    capabilities: capabilities ?? capabilitiesJson(compactionPercent: true),
  );
  gateway.json['GET /api/providers'] = (_) => {
    'providers': const [],
    'oauthProviders': const [],
    'defaultModel': null,
  };
  gateway.json['GET /api/models'] = (_) => {
    'models': [
      {'provider': 'p', 'id': 'small', 'name': 'Small', 'contextWindow': 8192},
      {
        'provider': 'p',
        'id': 'main',
        'name': 'Main model',
        'contextWindow': contextWindow,
      },
    ],
    'defaultModel': {'provider': 'p', 'id': 'main'},
  };
  gateway.json['GET $_path'] = (_) => {...preferences};
  gateway.json['PUT $_path'] = (request) {
    preferences.addAll(request.json! as Map<String, Object?>);
    return {...preferences};
  };
  routes?.call(gateway);
  await pumpApp(
    tester,
    gateway: gateway,
    saved: saved,
    width: width,
    height: 900,
    location: '/settings/providers',
    overrides: [
      if (granted) managementAccessProvider.overrideWith(_Granted.new),
    ],
  );
  await tester.pumpAndSettle();
  return gateway;
}

Slider _widget(WidgetTester tester) => tester.widget(find.byKey(_slider));

String _shown(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_value)).data!;

/// Where [percent] is on the slider's track.
Offset _at(WidgetTester tester, int percent) {
  final box = tester.getRect(find.byKey(_slider));
  // The track is inset by the overlay at both ends.
  const inset = 22.0;
  return Offset(
    box.left + inset + (box.width - 2 * inset) * (percent - 25) / 70,
    box.center.dy,
  );
}

List<Object?> _puts(FakeGateway g) => [
  for (final request in g.sent('PUT', _path)) request.json,
];

Future<void> _focusSlider(WidgetTester tester) async {
  bool onSlider() {
    var inside = false;
    final target = tester.element(find.byKey(_slider));
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      if (e == target) inside = true;
      return !inside;
    });
    return inside;
  }

  for (var i = 0; i < 30 && !onSlider(); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(onSlider(), isTrue, reason: 'Tab reaches the slider');
}

void main() {
  for (final (name, capabilities) in [
    ('without agent preferences', capabilitiesJson()),
    (
      'with the question language alone',
      capabilitiesJson(agentPreferences: true),
    ),
  ]) {
    appTest('nothing is shown for a Gateway $name', (tester) async {
      final g = await _page(tester, capabilities: capabilities);
      expect(find.byKey(_group), findsNothing);
      expect(find.text('Compact automatically at'), findsNothing);
      expect(g.sent('GET', _path), isEmpty);
    });
  }

  appTest('shows the saved value and saves once, when let go', (tester) async {
    final pending = Completer<ApiResponse?>();
    var percent = 70;
    final g = await _page(
      tester,
      routes: (g) {
        g.json.remove('PUT $_path');
        g.json['GET $_path'] = (_) => {'compactionPercent': percent};
        g.routes.add(
          (request) => request.method == 'PUT' && request.path == _path
              ? pending.future
              : null,
        );
      },
    );
    expect(_shown(tester), '70%');
    expect(_widget(tester).value, 70);
    expect(_widget(tester).divisions, 14);
    expect(find.textContaining('every request costs more'), findsOneWidget);

    final gesture = await tester.startGesture(_at(tester, 70));
    for (final next in [75, 80, 85, 90]) {
      await gesture.moveTo(_at(tester, next));
      await tester.pump();
      expect(_shown(tester), '$next%');
    }
    expect(_puts(g), isEmpty, reason: 'nothing is sent while dragging');
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_puts(g), [
      {'compactionPercent': 90},
    ]);
    expect(find.bySemanticsLabel('Saving'), findsOneWidget);
    expect(_shown(tester), '90%');

    percent = 90;
    pending.complete(reply(200, {'compactionPercent': 90}));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Saving'), findsNothing);
    expect(_shown(tester), '90%');
    expect(find.byKey(_error), findsNothing);
  });

  appTest('letting go on the saved value sends nothing', (tester) async {
    final g = await _page(tester);
    final gesture = await tester.startGesture(_at(tester, 80));
    await gesture.moveTo(_at(tester, 60));
    await tester.pump();
    await gesture.moveTo(_at(tester, 80));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_puts(g), isEmpty);
  });

  appTest('sends the last of the changes made during a save', (tester) async {
    final first = Completer<void>();
    var percent = 80;
    final g = await _page(
      tester,
      routes: (g) {
        g.json.remove('PUT $_path');
        g.json['GET $_path'] = (_) => {'compactionPercent': percent};
        g.routes.add((request) async {
          if (request.method != 'PUT' || request.path != _path) return null;
          percent = (request.json! as Map)['compactionPercent'] as int;
          if (!first.isCompleted) await first.future;
          return reply(200, {'compactionPercent': percent});
        });
      },
    );
    await _focusSlider(tester);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
    }
    expect(_shown(tester), '65%');
    expect(_puts(g), [
      {'compactionPercent': 75},
    ], reason: 'one request at a time');
    first.complete();
    await tester.pumpAndSettle();
    expect(_puts(g), [
      {'compactionPercent': 75},
      {'compactionPercent': 65},
    ]);
    expect(_shown(tester), '65%');
    expect(_widget(tester).value, 65);
  });

  appTest('a change still waiting is sent after the page is left', (
    tester,
  ) async {
    final first = Completer<void>();
    final g = await _page(
      tester,
      routes: (g) {
        g.json.remove('PUT $_path');
        g.routes.add((request) async {
          if (request.method != 'PUT' || request.path != _path) return null;
          if (!first.isCompleted) await first.future;
          return reply(200, request.json);
        });
      },
    );
    await _focusSlider(tester);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    GoRouter.of(tester.element(find.byKey(_slider))).go('/settings');
    await tester.pumpAndSettle();
    expect(find.byKey(_slider), findsNothing);
    first.complete();
    await tester.pumpAndSettle();
    expect(_puts(g), [
      {'compactionPercent': 85},
      {'compactionPercent': 90},
    ]);
    expect(tester.takeException(), isNull);
  });

  appTest('a failed save goes back to the stored value and says so', (
    tester,
  ) async {
    var lost = false;
    final g = await _page(
      tester,
      routes: (g) {
        g.json['PUT $_path'] = (_) => lost
            ? throw const TransportException('response lost')
            : apiError(500, 'node_error', 'no');
      },
    );
    await tester.tapAt(_at(tester, 55));
    await tester.pumpAndSettle();
    expect(find.text('The change was not saved.'), findsOneWidget);
    expect(_shown(tester), '80%');
    expect(_widget(tester).value, 80);

    // The same value again is sent again.
    lost = true;
    await tester.tapAt(_at(tester, 55));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Not sure the change reached the Gateway.'),
      findsOneWidget,
    );
    expect(_shown(tester), '80%');
    expect(_puts(g), [
      {'compactionPercent': 55},
      {'compactionPercent': 55},
    ]);
    expect(_widget(tester).onChanged, isNotNull);
  });

  for (final (name, answer) in [
    ('cannot be read', apiError(500, 'node_error', 'no')),
    ('is missing', reply(200, {'questionLanguage': 'en'})),
  ]) {
    appTest('offers a retry when the value $name', (tester) async {
      var broken = true;
      await _page(
        tester,
        routes: (g) {
          g.json['GET $_path'] = (_) =>
              broken ? answer : {'compactionPercent': 60};
        },
      );
      await tester.pumpAndSettle();
      expect(find.text('This setting could not be read.'), findsOneWidget);
      expect(find.byKey(_slider), findsNothing);
      broken = false;
      await tester.tap(find.byKey(const ValueKey('compaction-percent-retry')));
      await tester.pumpAndSettle();
      expect(_shown(tester), '60%');
    });
  }

  appTest('needs no access to the providers', (tester) async {
    final g = await _page(tester, granted: false);
    expect(find.byKey(_group), findsOneWidget);
    expect(_shown(tester), '80%');
    expect(g.sent('GET', '/api/providers'), isEmpty);
  });

  appTest('works from the keyboard and names itself to a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final g = await _page(
      tester,
      width: 375,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    expect(find.text('對話壓縮'), findsOneWidget);
    expect(find.text('對話用到多少就自動壓縮'), findsOneWidget);
    expect(find.textContaining('每次請求都比較貴'), findsOneWidget);

    final slider = find.semantics.byLabel('對話用到多少就自動壓縮');
    final data = slider.evaluate().single.getSemanticsData();
    expect(data.value, '80%');
    expect(data.increasedValue, '85%');
    expect(data.decreasedValue, '75%');
    expect(data.flagsCollection.isSlider, isTrue);
    expect(data.hasAction(SemanticsAction.increase), isTrue);
    expect(data.hasAction(SemanticsAction.decrease), isTrue);
    // The title and the value are read with the slider alone.
    expect(find.bySemanticsLabel('對話用到多少就自動壓縮'), findsOneWidget);
    expect(find.bySemanticsLabel('80%'), findsNothing);

    await _focusSlider(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_puts(g), [
      {'compactionPercent': 85},
    ]);
    expect(_shown(tester), '85%');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(_puts(g).last, {'compactionPercent': 80});

    tester.semantics.increase(slider);
    await tester.pumpAndSettle();
    expect(_puts(g).last, {'compactionPercent': 85});
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  String tokens(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(_tokens)).data!;

  for (final (window, share, stop, at) in [
    (2000000, 20, 25, '400,000'),
    (1048576, 38, 40, '400,000'),
    (1000000, 40, 40, '400,000'),
    (500000, 80, 80, '400,000'),
    (128000, 80, 80, '102,400'),
  ]) {
    appTest('automatic is $share% of a window of $window', (tester) async {
      await _page(
        tester,
        stored: {'compactionPercent': null},
        contextWindow: window,
      );
      expect(_shown(tester), 'Automatic · $share%');
      expect(_widget(tester).value, stop);
      expect(
        tokens(tester),
        startsWith('Compacts at about $at tokens with Main model'),
      );
      expect(find.byKey(_automatic), findsNothing);
    });
  }

  appTest('the tokens follow the slider, and automatic can be had back', (
    tester,
  ) async {
    final g = await _page(tester, stored: {'compactionPercent': null});
    final gesture = await tester.startGesture(_at(tester, 40));
    await gesture.moveTo(_at(tester, 25));
    await tester.pump();
    expect(_shown(tester), '25%');
    expect(tokens(tester), contains('about 250,000 tokens'));
    // Back where it was, it is still automatic.
    await gesture.moveTo(_at(tester, 40));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_puts(g), isEmpty);
    expect(_shown(tester), 'Automatic · 40%');

    await tester.tapAt(_at(tester, 30));
    await tester.pumpAndSettle();
    expect(_shown(tester), '30%');
    expect(tokens(tester), contains('about 300,000 tokens'));
    // Moved there from elsewhere, that stop is a choice of its own.
    await tester.tapAt(_at(tester, 40));
    await tester.pumpAndSettle();
    expect(_shown(tester), '40%');

    await tester.tap(find.byKey(_automatic));
    await tester.pumpAndSettle();
    expect(_shown(tester), 'Automatic · 40%');
    expect(find.byKey(_automatic), findsNothing);
    expect(_puts(g), [
      {'compactionPercent': 30},
      {'compactionPercent': 40},
      {'compactionPercent': null},
    ]);
  });

  appTest('names no number of tokens without a known default model', (
    tester,
  ) async {
    await _page(
      tester,
      stored: {'compactionPercent': null},
      contextWindow: null,
    );
    expect(_shown(tester), 'Automatic');
    expect(tokens(tester), contains("depends on each conversation's model"));
    expect(_widget(tester).value, 80);
  });

  appTest('keeps a value a newer Gateway has outside the range', (
    tester,
  ) async {
    await _page(tester, stored: {'compactionPercent': 20});
    expect(_shown(tester), '20%');
    expect(_widget(tester).value, 25);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 375.0]) {
    appTest('fits at ${width.toInt()} with 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _page(
        tester,
        width: width,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: 'zh-TW',
          },
        ),
      );
      expect(find.byKey(_slider), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
