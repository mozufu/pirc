import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _menuKey = ValueKey<String>('pirc-select-menu');
const _sheetKey = ValueKey<String>('pirc-select-sheet');
final _now = DateTime(2026, 11, 25, 9);

Map<String, Object?> _phone({
  int revision = 4,
  String digestAt = '18:00',
  Map<String, String>? levels,
}) => {
  'id': 'push-phone',
  'kind': 'unifiedpush',
  'name': 'Pixel 9',
  'host': 'ntfy.sh',
  'createdAt': 1,
  'lastSuccessAt': DateTime(2026, 11, 25, 8, 53).millisecondsSinceEpoch,
  'failing': false,
  'levels':
      levels ??
      {
        'needs_you': 'immediate',
        'done': 'digest',
        'progress': 'off',
        'calendar': 'immediate',
      },
  'quietHours': null,
  'timeZone': 'Asia/Taipei',
  'lockScreen': 'title',
  'digestAt': digestAt,
  'revision': revision,
};

FakeGateway _notificationsGateway({Map<String, String>? levels}) {
  final gateway = FakeGateway();
  gateway.json['GET /api/push'] = (_) => {
    'publicKey': 'KEY',
    'subscriptions': [_phone(levels: levels)],
  };
  gateway.json['PATCH /api/push/subscriptions/push-phone'] = (request) {
    final body = request.json! as Map;
    final current = _phone(levels: levels);
    return {
      'subscription': {
        ...current,
        for (final MapEntry(:key, :value) in body.entries)
          if (key != 'revision' && key != 'levels') '$key': value,
        'levels': {
          ...current['levels']! as Map,
          ...(body['levels'] as Map? ?? const {}),
        },
        'revision': (body['revision'] as int) + 1,
      },
    };
  };
  return gateway;
}

Saved _saved({
  String language = 'en',
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  String motion = 'reduced',
}) => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: language,
    PrefKeys.appearance: brightness.name,
    PrefKeys.textScale: textScale,
    PrefKeys.motion: motion,
  },
);

void _setSystemTextScale(WidgetTester tester, double scale) {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<ProviderContainer> _pumpNotifications(
  WidgetTester tester, {
  FakeGateway? gateway,
  double width = 375,
  double height = 900,
  String language = 'en',
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  double systemTextScale = 1.0,
  String motion = 'reduced',
  bool systemReduceMotion = false,
  Map<String, String>? levels,
}) {
  if (systemTextScale != 1.0) {
    _setSystemTextScale(tester, systemTextScale);
  }
  return pumpApp(
    tester,
    gateway: gateway ?? _notificationsGateway(levels: levels),
    width: width,
    height: height,
    location: '/settings/notifications',
    saved: _saved(
      language: language,
      brightness: brightness,
      textScale: textScale,
      motion: motion,
    ),
    reduceMotion: systemReduceMotion,
    push: FakePush(
      current: const PushStatus(
        PushState.on,
        distributor: 'io.heckel.ntfy',
        subscriptionId: 'push-phone',
        timeZone: 'Asia/Taipei',
      ),
    ),
    notifications: FakeNotifications(),
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
}

List<Map<String, Object?>> _shortPresets() => [
  {
    'id': 'openrouter',
    'name': 'OpenRouter',
    'api': 'openai-chat',
    'baseUrl': 'https://openrouter.ai/api/v1',
    'keyless': false,
  },
  {
    'id': 'local',
    'name': 'Local server',
    'api': 'openai-chat',
    'baseUrl': 'http://localhost:8080/v1',
    'keyless': true,
  },
  {
    'id': 'other',
    'name': 'Other gateway',
    'api': 'openai-chat',
    'baseUrl': 'https://example.test/v1',
    'keyless': false,
  },
];

List<Map<String, Object?>> _longPresets({required bool chinese}) => [
  for (var i = 1; i <= 9; i++)
    {
      'id': 'p$i',
      'name': chinese ? '供應商 $i 的長名稱' : 'Provider $i with a long name',
      'api': 'openai-chat',
      'baseUrl': 'https://example.test/$i/v1',
      'keyless': true,
    },
];

Map<String, Object?> _provider(String id, String name) => {
  'id': id,
  'name': name,
  'source': 'ui',
  'readOnly': false,
  'api': 'openai-chat',
  'baseUrl': 'https://openrouter.ai/api/v1',
  'hasApiKey': true,
  'models': [
    {'id': 'm1', 'name': 'Model one'},
    {'id': 'm2', 'name': 'Model two'},
  ],
};

Map<String, Object?> _providersSnapshot() => {
  'providers': [_provider('openrouter', 'OpenRouter')],
  'oauthProviders': <Object?>[],
  'defaultModel': {'provider': 'openrouter', 'id': 'm1'},
};

class _Granted extends ManagementAccess {
  _Granted(this.capabilities);
  final List<String> capabilities;

  @override
  AccessState build() =>
      AccessState(phase: AccessPhase.granted, capabilities: capabilities);
}

Future<FakeGateway> _pumpProviders(
  WidgetTester tester, {
  required List<Map<String, Object?>> presets,
  double width = 1300,
  double height = 900,
  String language = 'en',
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  double systemTextScale = 1.0,
  String motion = 'reduced',
  bool systemReduceMotion = false,
}) {
  if (systemTextScale != 1.0) {
    _setSystemTextScale(tester, systemTextScale);
  }
  final gateway = FakeGateway();
  gateway.json['GET /api/providers'] = (_) => _providersSnapshot();
  gateway.json['GET /api/providers/presets'] = (_) => {'presets': presets};
  return pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/settings/providers',
    saved: _saved(
      language: language,
      brightness: brightness,
      textScale: textScale,
      motion: motion,
    ),
    reduceMotion: systemReduceMotion,
    overrides: [
      managementAccessProvider.overrideWith(
        () => _Granted(const ['providers']),
      ),
    ],
  ).then((_) => gateway);
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  double delta = 200,
}) async {
  await tester.scrollUntilVisible(
    finder,
    delta,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

Finder _option(String label) =>
    find.descendant(of: find.byKey(_menuKey), matching: find.text(label));

List<String> _barrierLabels(WidgetTester tester) => tester
    .widgetList<ModalBarrier>(find.byType(ModalBarrier))
    .map((barrier) => barrier.semanticsLabel)
    .whereType<String>()
    .toList();

void _expectWithinScreen(
  WidgetTester tester,
  Rect rect, {
  required double width,
  required double height,
  String? reason,
}) {
  expect(rect.left, greaterThanOrEqualTo(0), reason: '$reason left');
  expect(rect.right, lessThanOrEqualTo(width), reason: '$reason right');
  expect(rect.top, greaterThanOrEqualTo(0), reason: '$reason top');
  expect(rect.bottom, lessThanOrEqualTo(height), reason: '$reason bottom');
}

void _expectAnchoredTo(Rect menu, Rect trigger, {required String reason}) {
  expect(
    menu.top >= trigger.bottom - 0.5 || menu.bottom <= trigger.top + 0.5,
    isTrue,
    reason: '$reason menu $menu overlaps trigger $trigger',
  );
}

double? _opacityOf(WidgetTester tester, Finder child) {
  final opacities = find.ancestor(of: child, matching: find.byType(Opacity));
  if (opacities.evaluate().isEmpty) return null;
  return tester.widget<Opacity>(opacities.first).opacity;
}

double _menuScale(WidgetTester tester) {
  final transforms = find.ancestor(
    of: find.byKey(_menuKey),
    matching: find.byType(Transform),
  );
  expect(transforms, findsOneWidget);
  return tester.widget<Transform>(transforms).transform.storage[0];
}

Opacity _pickerFade(WidgetTester tester) =>
    tester.widget<Opacity>(find.byKey(const Key('pirc-overlay-opacity')));

class _PaintCounters {
  final builds = <String, int>{};
  final paints = <String, int>{};
  bool attached = false;

  void attach() {
    attached = true;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final name = element.widget.runtimeType.toString();
      builds[name] = (builds[name] ?? 0) + 1;
    };
    debugOnProfilePaint = (renderObject) {
      final name = renderObject.runtimeType.toString();
      paints[name] = (paints[name] ?? 0) + 1;
    };
  }

  void clear() {
    builds.clear();
    paints.clear();
  }

  void detach() {
    if (!attached) return;
    attached = false;
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
  }

  Future<void> expectRest(WidgetTester tester, {required String reason}) async {
    attach();
    try {
      clear();
      await tester.pump();
      clear();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(builds, isEmpty, reason: '$reason rebuilds at rest');
      expect(paints, isEmpty, reason: '$reason paints at rest');
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason: '$reason transient callbacks',
      );
      expect(
        tester.binding.hasScheduledFrame,
        isFalse,
        reason: '$reason scheduled frame',
      );
      await tester.pump(const Duration(seconds: 5));
      expect(builds, isEmpty, reason: '$reason delayed rebuild');
      expect(paints, isEmpty, reason: '$reason delayed paint');
    } finally {
      detach();
    }
  }
}

void main() {
  group('dropdown open state', () {
    final cases = [
      (375.0, Brightness.light, 'en', 1.0, 1.0),
      (375.0, Brightness.light, 'en', 1.0, 2.0),
      (375.0, Brightness.dark, 'zh-TW', 1.3, 1.0),
      (375.0, Brightness.dark, 'zh-TW', 1.0, 2.0),
      (375.0, Brightness.light, 'zh-TW', 1.3, 1.0),
      (700.0, Brightness.light, 'zh-TW', 1.3, 1.0),
      (700.0, Brightness.dark, 'en', 1.0, 1.0),
      (700.0, Brightness.light, 'en', 1.0, 2.0),
      (1000.0, Brightness.light, 'zh-TW', 1.0, 1.0),
      (1000.0, Brightness.dark, 'en', 1.3, 1.0),
      (1000.0, Brightness.dark, 'zh-TW', 1.0, 2.0),
      (1300.0, Brightness.dark, 'zh-TW', 1.0, 1.0),
      (1300.0, Brightness.light, 'en', 1.3, 1.0),
      (1300.0, Brightness.light, 'zh-TW', 1.0, 1.0),
    ];

    for (final (width, brightness, language, textScale, systemScale) in cases) {
      final label =
          'w=$width ${brightness.name} $language scale=$textScale/$systemScale';
      appTest('$label opens, fits, cancels and selects once', (tester) async {
        final gateway = _notificationsGateway();
        await _pumpNotifications(
          tester,
          gateway: gateway,
          width: width,
          height: 900,
          language: language,
          brightness: brightness,
          textScale: textScale,
          systemTextScale: systemScale,
        );
        final field = find.byKey(const Key('level-done'));
        await _scrollTo(tester, field);
        final l10n = AppLocalizations.of(tester.element(field));
        expect(tester.takeException(), isNull, reason: label);

        await tester.tap(field);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(find.byKey(_menuKey), findsOneWidget, reason: label);
        expect(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.byType(PircOptionRow),
          ),
          findsNWidgets(3),
          reason: label,
        );
        for (final option in [
          l10n.pushLevelImmediate,
          l10n.pushLevelDigest,
          l10n.pushLevelOff,
        ]) {
          expect(_option(option), findsOneWidget, reason: '$label $option');
        }
        final fieldRect = tester.getRect(field);
        final menuRect = tester.getRect(find.byKey(_menuKey));
        _expectWithinScreen(
          tester,
          menuRect,
          width: width,
          height: 900,
          reason: label,
        );
        _expectAnchoredTo(menuRect, fieldRect, reason: label);
        final material = MaterialLocalizations.of(tester.element(field));
        expect(
          _barrierLabels(tester),
          contains(material.modalBarrierDismissLabel),
          reason: label,
        );
        if (language == 'zh-TW') {
          expect(
            _barrierLabels(tester),
            isNot(contains('Dismiss')),
            reason: label,
          );
        }
        for (final row
            in find
                .descendant(
                  of: find.byKey(_menuKey),
                  matching: find.byType(PircOptionRow),
                )
                .evaluate()) {
          final box = row.renderObject! as RenderBox;
          expect(box.size.height, greaterThanOrEqualTo(44), reason: label);
        }
        expect(tester.takeException(), isNull, reason: label);

        await tester.tap(_option(l10n.pushLevelOff));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(find.byKey(_menuKey), findsNothing, reason: label);
        expect(
          gateway.sent('PATCH', '/api/push/subscriptions/push-phone'),
          hasLength(1),
          reason: label,
        );
        expect(
          (gateway
                  .sent('PATCH', '/api/push/subscriptions/push-phone')
                  .single
                  .json!
              as Map)['levels'],
          {'done': 'off'},
          reason: label,
        );
        expect(
          find.descendant(of: field, matching: find.text(l10n.pushLevelOff)),
          findsOneWidget,
          reason: label,
        );
        expect(tester.takeException(), isNull, reason: label);
      });
    }
  });

  group('nested menu over dialog', () {
    final cases = [
      (375.0, Brightness.light, 'en', 1.0, 1.0),
      (375.0, Brightness.dark, 'zh-TW', 1.3, 1.0),
      (375.0, Brightness.dark, 'en', 1.0, 2.0),
      (375.0, Brightness.light, 'zh-TW', 1.0, 2.0),
      (700.0, Brightness.light, 'zh-TW', 1.3, 1.0),
      (1000.0, Brightness.dark, 'en', 1.0, 1.0),
      (1300.0, Brightness.light, 'zh-TW', 1.0, 1.0),
    ];

    for (final (width, brightness, language, textScale, systemScale) in cases) {
      final label =
          'w=$width ${brightness.name} $language scale=$textScale/$systemScale';
      appTest('$label opens the preset menu inside the add dialog and '
          'closes only the top layer', (tester) async {
        await _pumpProviders(
          tester,
          presets: _shortPresets(),
          width: width,
          height: 900,
          language: language,
          brightness: brightness,
          textScale: textScale,
          systemTextScale: systemScale,
        );
        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsPage)),
        );
        final add = find.text(l10n.providersAdd);
        await _scrollTo(tester, add);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.byType(PircFormDialog), findsOneWidget, reason: label);
        expect(find.text(l10n.providersAdd), findsWidgets, reason: label);

        final preset = find.byKey(const Key('provider-preset'));
        expect(preset, findsOneWidget, reason: label);
        await tester.ensureVisible(preset);
        await tester.pump();
        final focusNode = tester
            .widget<FocusableActionDetector>(
              find
                  .descendant(
                    of: preset,
                    matching: find.byType(FocusableActionDetector),
                  )
                  .first,
            )
            .focusNode!;
        await tester.tap(preset);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(find.byKey(_menuKey), findsOneWidget, reason: label);
        expect(find.byKey(_sheetKey), findsNothing, reason: label);
        expect(find.byType(PircFormDialog), findsOneWidget, reason: label);

        final menuRect = tester.getRect(find.byKey(_menuKey));
        _expectWithinScreen(
          tester,
          menuRect,
          width: width,
          height: 900,
          reason: label,
        );
        final fieldRect = tester.getRect(preset);
        _expectAnchoredTo(menuRect, fieldRect, reason: label);
        expect(find.text('OpenRouter'), findsWidgets, reason: label);
        expect(find.text('Local server'), findsWidgets, reason: label);
        expect(_barrierLabels(tester), contains(l10n.close), reason: label);
        expect(_barrierLabels(tester).last, l10n.close, reason: label);
        if (language == 'zh-TW') {
          expect(
            _barrierLabels(tester),
            isNot(contains('Dismiss')),
            reason: label,
          );
          expect(
            _barrierLabels(tester),
            isNot(contains('Close')),
            reason: label,
          );
        }
        final decoration =
            tester.widget<DecoratedBox>(find.byKey(_menuKey)).decoration
                as BoxDecoration;
        final colors = PircTheme.colors(brightness);
        expect(
          decoration.color,
          brightness == Brightness.dark
              ? colors['surface.subtle']
              : colors['surface.layer'],
          reason: label,
        );
        expect(tester.takeException(), isNull, reason: label);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(find.byKey(_menuKey), findsNothing, reason: label);
        expect(find.byType(PircFormDialog), findsOneWidget, reason: label);
        expect(focusNode.hasFocus, isTrue, reason: '$label focus returns');

        await tester.tap(preset);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(find.byKey(_menuKey), findsOneWidget, reason: label);
        await tester.tap(_option('Local server'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(find.byKey(_menuKey), findsNothing, reason: label);
        expect(find.byType(PircFormDialog), findsOneWidget, reason: label);
        expect(
          find.descendant(of: preset, matching: find.text('Local server')),
          findsOneWidget,
          reason: label,
        );
        final fields = tester
            .widgetList<TextField>(
              find.descendant(
                of: find.byType(PircFormDialog),
                matching: find.byType(TextField),
              ),
            )
            .toList();
        expect(fields.first.controller!.text, 'local', reason: label);

        final cancel = find.widgetWithText(TextButton, l10n.cancel);
        await tester.ensureVisible(cancel);
        await tester.pump();
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(find.byType(PircFormDialog), findsNothing, reason: label);
        expect(tester.takeException(), isNull, reason: label);
      });
    }

    for (final (width, brightness, language, textScale) in [
      (599.0, Brightness.light, 'en', 1.0),
      (599.0, Brightness.dark, 'zh-TW', 1.3),
      (600.0, Brightness.light, 'zh-TW', 1.3),
      (600.0, Brightness.dark, 'en', 1.0),
    ]) {
      final label = 'w=$width ${brightness.name} $language scale=$textScale';
      appTest('$label long preset list is a nested sheet below 600 and a '
          'menu at 600', (tester) async {
        await _pumpProviders(
          tester,
          presets: _longPresets(chinese: language == 'zh-TW'),
          width: width,
          height: 900,
          language: language,
          brightness: brightness,
          textScale: textScale,
        );
        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsPage)),
        );
        final add = find.text(l10n.providersAdd);
        await _scrollTo(tester, add);
        await tester.tap(add);
        await tester.pumpAndSettle();
        final preset = find.byKey(const Key('provider-preset'));
        await tester.ensureVisible(preset);
        await tester.pump();

        await tester.tap(preset);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        if (width < 600) {
          expect(find.byKey(_sheetKey), findsOneWidget, reason: label);
          expect(find.byKey(_menuKey), findsNothing, reason: label);
          expect(find.byType(PircFormDialog), findsOneWidget, reason: label);
          expect(find.byTooltip(l10n.close), findsOneWidget, reason: label);
          expect(_barrierLabels(tester), contains(l10n.close), reason: label);
          final sheetRect = tester.getRect(find.byKey(_sheetKey));
          _expectWithinScreen(
            tester,
            sheetRect,
            width: width,
            height: 900,
            reason: label,
          );
          await tester.tap(find.byTooltip(l10n.close));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
          expect(find.byKey(_sheetKey), findsNothing, reason: label);
          expect(find.byType(PircFormDialog), findsOneWidget, reason: label);

          await tester.tap(preset);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
          final option = language == 'zh-TW'
              ? '供應商 9 的長名稱'
              : 'Provider 9 with a long name';
          await tester.scrollUntilVisible(
            find.descendant(
              of: find.byKey(_sheetKey),
              matching: find.text(option),
            ),
            120,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pump();
          await tester.tap(
            find.descendant(
              of: find.byKey(_sheetKey),
              matching: find.text(option),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
          expect(find.byKey(_sheetKey), findsNothing, reason: label);
          expect(find.byType(PircFormDialog), findsOneWidget, reason: label);
          expect(
            find.descendant(of: preset, matching: find.text(option)),
            findsOneWidget,
            reason: label,
          );
        } else {
          expect(find.byKey(_menuKey), findsOneWidget, reason: label);
          expect(find.byKey(_sheetKey), findsNothing, reason: label);
          expect(find.byType(PircFormDialog), findsOneWidget, reason: label);
          final menuRect = tester.getRect(find.byKey(_menuKey));
          _expectWithinScreen(
            tester,
            menuRect,
            width: width,
            height: 900,
            reason: label,
          );
          final scrollable = find.descendant(
            of: find.byKey(_menuKey),
            matching: find.byType(Scrollable),
          );
          expect(scrollable, findsWidgets, reason: label);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
          expect(find.byKey(_menuKey), findsNothing, reason: label);
          expect(find.byType(PircFormDialog), findsOneWidget, reason: label);
        }
        expect(tester.takeException(), isNull, reason: label);
      });
    }
  });

  group('time picker open state', () {
    final cases = [
      (375.0, Brightness.light, 'en', 1.0, 1.0),
      (375.0, Brightness.light, 'en', 1.0, 2.0),
      (375.0, Brightness.dark, 'zh-TW', 1.3, 1.0),
      (375.0, Brightness.dark, 'zh-TW', 1.0, 2.0),
      (375.0, Brightness.light, 'zh-TW', 1.3, 1.0),
      (700.0, Brightness.light, 'zh-TW', 1.3, 1.0),
      (700.0, Brightness.dark, 'en', 1.0, 2.0),
      (1000.0, Brightness.light, 'zh-TW', 1.0, 2.0),
      (1000.0, Brightness.dark, 'en', 1.3, 1.0),
      (1300.0, Brightness.light, 'zh-TW', 1.0, 1.0),
      (1300.0, Brightness.dark, 'en', 1.3, 1.0),
    ];

    for (final (width, brightness, language, textScale, systemScale) in cases) {
      final label =
          'w=$width ${brightness.name} $language scale=$textScale/$systemScale';
      appTest('$label opens the localized dial, switches to input and '
          'cancels without a write', (tester) async {
        final gateway = _notificationsGateway();
        await _pumpNotifications(
          tester,
          gateway: gateway,
          width: width,
          height: 900,
          language: language,
          brightness: brightness,
          textScale: textScale,
          systemTextScale: systemScale,
        );
        final open = find.byKey(const Key('digest-at'));
        await _scrollTo(tester, open);
        await tester.ensureVisible(open);
        await tester.pump();
        await tester.tap(open);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(
          find.byType(PircTimePickerDialog),
          findsOneWidget,
          reason: label,
        );
        final dialogContext = tester.element(find.byType(PircTimePickerDialog));
        final material = MaterialLocalizations.of(dialogContext);
        expect(
          find.text(material.timePickerDialHelpText),
          findsOneWidget,
          reason: label,
        );
        expect(
          find.text(material.okButtonLabel),
          findsOneWidget,
          reason: label,
        );
        expect(
          find.text(material.cancelButtonLabel),
          findsOneWidget,
          reason: label,
        );
        expect(
          find.text('Select time'),
          language == 'en' ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const Key('time-picker-period-am')),
          findsNothing,
          reason: '$label 24-hour',
        );
        expect(find.text('18'), findsOneWidget, reason: label);
        expect(find.text('00'), findsOneWidget, reason: label);
        final dialRect = tester.getRect(
          find.byKey(const Key('time-picker-dial')),
        );
        _expectWithinScreen(
          tester,
          dialRect,
          width: width,
          height: 900,
          reason: '$label dial',
        );
        final cancelFinder = find.byKey(const Key('time-picker-cancel'));
        final confirmFinder = find.byKey(const Key('time-picker-confirm'));
        await tester.ensureVisible(cancelFinder);
        await tester.pump();
        expect(tester.getRect(cancelFinder).height, greaterThanOrEqualTo(44));
        expect(tester.getRect(confirmFinder).height, greaterThanOrEqualTo(44));
        _expectWithinScreen(
          tester,
          tester.getRect(cancelFinder),
          width: width,
          height: 900,
          reason: '$label cancel',
        );
        _expectWithinScreen(
          tester,
          tester.getRect(confirmFinder),
          width: width,
          height: 900,
          reason: '$label confirm',
        );
        expect(tester.takeException(), isNull, reason: label);

        await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(
          find.byKey(const Key('time-picker-input')),
          findsOneWidget,
          reason: label,
        );
        expect(find.byKey(const Key('time-picker-dial')), findsNothing);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('time-picker-hour-input')),
              )
              .controller!
              .text,
          '18',
          reason: label,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('time-picker-minute-input')),
              )
              .controller!
              .text,
          '00',
          reason: label,
        );
        await tester.tap(cancelFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();
        expect(find.byType(PircTimePickerDialog), findsNothing, reason: label);
        expect(
          gateway.sent('PATCH', '/api/push/subscriptions/push-phone'),
          isEmpty,
          reason: label,
        );
        expect(tester.takeException(), isNull, reason: label);
      });
    }

    appTest('zh-TW large font input mode confirms once with localized labels', (
      tester,
    ) async {
      final gateway = _notificationsGateway();
      await _pumpNotifications(
        tester,
        gateway: gateway,
        width: 375,
        height: 900,
        language: 'zh-TW',
        brightness: Brightness.dark,
        textScale: 1.3,
      );
      final open = find.byKey(const Key('digest-at'));
      await _scrollTo(tester, open);
      await tester.ensureVisible(open);
      await tester.pump();
      await tester.tap(open);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.byType(PircTimePickerDialog), findsOneWidget);
      final material = MaterialLocalizations.of(
        tester.element(find.byType(PircTimePickerDialog)),
      );
      expect(find.text('確定'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('Select time'), findsNothing);
      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '07',
      );
      await tester.enterText(
        find.byKey(const Key('time-picker-minute-input')),
        '30',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(find.byType(PircTimePickerDialog), findsNothing);
      final patches = gateway.sent(
        'PATCH',
        '/api/push/subscriptions/push-phone',
      );
      expect(patches, hasLength(1));
      expect((patches.single.json! as Map)['digestAt'], '07:30');
      expect(find.text('07:30'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text(material.okButtonLabel), findsNothing);
    });
  });

  group('overlay motion and rest scheduling', () {
    appTest('dropdown full motion frames settle to no scheduled work', (
      tester,
    ) async {
      final preference = PircMotionPreference.full;
      await _pumpNotifications(
        tester,
        width: 375,
        height: 900,
        motion: preference.name,
      );
      final field = find.byKey(const Key('level-done'));
      await _scrollTo(tester, field);
      await tester.ensureVisible(field);
      await tester.pump();
      await tester.tap(field);
      await tester.pump();
      await tester.pump(PircMotion.pageIn ~/ 2);
      expect(
        _opacityOf(tester, find.byKey(_menuKey)),
        closeTo(PircMotion.pageCurve.transform(0.5), 0.03),
      );
      expect(_menuScale(tester), lessThan(1));
      await tester.pump(
        PircMotion.pageIn ~/ 2 + const Duration(milliseconds: 1),
      );
      await tester.pump();
      expect(_opacityOf(tester, find.byKey(_menuKey)), closeTo(1, 0.001));
      expect(_menuScale(tester), closeTo(1, 0.001));
      final counters = _PaintCounters();
      await counters.expectRest(tester, reason: 'open menu');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(PircMotion.pageOut ~/ 2);
      expect(find.byKey(_menuKey), findsOneWidget);
      expect(
        _opacityOf(tester, find.byKey(_menuKey)),
        closeTo(PircMotion.pageCurve.transform(0.5), 0.05),
      );
      await tester.pump(
        PircMotion.pageOut ~/ 2 + const Duration(milliseconds: 1),
      );
      await tester.pump();
      expect(find.byKey(_menuKey), findsNothing);
      await counters.expectRest(tester, reason: 'closed menu');
    });

    for (final (mode, systemReduced, expectedOpacityAt75) in [
      ('reduced', false, 0.5),
      ('full', true, 0.5),
      ('off', false, 1.0),
    ]) {
      appTest('$mode${systemReduced ? ' with system reduce' : ''} dropdown '
          'motion and rest', (tester) async {
        await _pumpNotifications(
          tester,
          width: 375,
          height: 900,
          motion: mode,
          systemReduceMotion: systemReduced,
        );
        final field = find.byKey(const Key('level-done'));
        await _scrollTo(tester, field);
        await tester.ensureVisible(field);
        await tester.pump();
        await tester.tap(field);
        await tester.pump();
        if (mode == 'off') {
          await tester.pump();
          expect(find.byKey(_menuKey), findsOneWidget);
          expect(_opacityOf(tester, find.byKey(_menuKey)), closeTo(1, 0.001));
          expect(
            find.ancestor(
              of: find.byKey(_menuKey),
              matching: find.byType(Transform),
            ),
            findsNothing,
          );
          expect(tester.binding.transientCallbackCount, 0);
          expect(tester.binding.hasScheduledFrame, isFalse);
        } else {
          await tester.pump(const Duration(milliseconds: 75));
          expect(
            _opacityOf(tester, find.byKey(_menuKey)),
            closeTo(expectedOpacityAt75, 0.05),
          );
          expect(
            find.ancestor(
              of: find.byKey(_menuKey),
              matching: find.byType(Transform),
            ),
            findsNothing,
          );
          await tester.pump(const Duration(milliseconds: 76));
          await tester.pump();
          expect(_opacityOf(tester, find.byKey(_menuKey)), closeTo(1, 0.001));
        }
        final counters = _PaintCounters();
        await counters.expectRest(tester, reason: '$mode open menu');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        if (mode == 'off') {
          await tester.pump();
          expect(find.byKey(_menuKey), findsNothing);
          expect(tester.binding.transientCallbackCount, 0);
          expect(tester.binding.hasScheduledFrame, isFalse);
        } else {
          await tester.pump(const Duration(milliseconds: 75));
          expect(find.byKey(_menuKey), findsOneWidget);
          expect(_opacityOf(tester, find.byKey(_menuKey)), closeTo(0.5, 0.08));
          await tester.pump(const Duration(milliseconds: 76));
          await tester.pump();
          expect(find.byKey(_menuKey), findsNothing);
        }
        await counters.expectRest(tester, reason: '$mode closed menu');
      });
    }

    appTest('nested menu over dialog full motion frames and rest', (
      tester,
    ) async {
      await _pumpProviders(
        tester,
        presets: _shortPresets(),
        width: 375,
        height: 900,
        motion: 'full',
      );
      final l10n = AppLocalizations.of(
        tester.element(find.byType(SettingsPage)),
      );
      final add = find.text(l10n.providersAdd);
      await _scrollTo(tester, add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      final preset = find.byKey(const Key('provider-preset'));
      await tester.ensureVisible(preset);
      await tester.pump();
      await tester.tap(preset);
      await tester.pump();
      await tester.pump(PircMotion.pageIn ~/ 2);
      expect(_opacityOf(tester, find.byKey(_menuKey)), isNotNull);
      expect(
        _opacityOf(tester, find.byKey(_menuKey)),
        closeTo(PircMotion.pageCurve.transform(0.5), 0.03),
      );
      expect(_menuScale(tester), lessThan(1));
      await tester.pump(
        PircMotion.pageIn ~/ 2 + const Duration(milliseconds: 1),
      );
      await tester.pump();
      expect(_opacityOf(tester, find.byKey(_menuKey)), closeTo(1, 0.001));
      expect(_menuScale(tester), closeTo(1, 0.001));
      final counters = _PaintCounters();
      await counters.expectRest(tester, reason: 'nested menu');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(PircMotion.pageOut ~/ 2);
      expect(find.byKey(_menuKey), findsOneWidget);
      expect(
        _opacityOf(tester, find.byKey(_menuKey)),
        closeTo(PircMotion.pageCurve.transform(0.5), 0.05),
      );
      await tester.pump(
        PircMotion.pageOut ~/ 2 + const Duration(milliseconds: 1),
      );
      await tester.pump();
      expect(find.byKey(_menuKey), findsNothing);
      expect(find.byType(PircFormDialog), findsOneWidget);
      await counters.expectRest(tester, reason: 'nested menu closed');
    });

    appTest('nested menu off opens and closes without a frame of motion', (
      tester,
    ) async {
      await _pumpProviders(
        tester,
        presets: _shortPresets(),
        width: 375,
        height: 900,
        motion: 'off',
      );
      final l10n = AppLocalizations.of(
        tester.element(find.byType(SettingsPage)),
      );
      final add = find.text(l10n.providersAdd);
      await _scrollTo(tester, add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      final preset = find.byKey(const Key('provider-preset'));
      await tester.ensureVisible(preset);
      await tester.pump();
      await tester.tap(preset);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(_menuKey), findsOneWidget);
      expect(_opacityOf(tester, find.byKey(_menuKey)), closeTo(1, 0.001));
      expect(
        find.ancestor(
          of: find.byKey(_menuKey),
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      final counters = _PaintCounters();
      await counters.expectRest(tester, reason: 'off nested menu open');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(_menuKey), findsNothing);
      expect(find.byType(PircFormDialog), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await counters.expectRest(tester, reason: 'off nested menu closed');
    });

    appTest('time picker full motion frames, cancel frames and rest', (
      tester,
    ) async {
      await _pumpNotifications(tester, motion: 'full');
      final open = find.byKey(const Key('digest-at'));
      await _scrollTo(tester, open);
      await tester.ensureVisible(open);
      await tester.pump();
      await tester.tap(open);
      await tester.pump();
      expect(_pickerFade(tester).opacity, closeTo(0, 0.001));
      await tester.pump(PircMotion.pageIn ~/ 2);
      expect(
        _pickerFade(tester).opacity,
        closeTo(PircMotion.pageCurve.transform(0.5), 0.03),
      );
      expect(
        tester
            .widget<AnimatedPadding>(
              find.byKey(const Key('time-picker-content')),
            )
            .duration,
        PircMotion.standard,
      );
      await tester.pump(PircMotion.pageIn ~/ 2);
      await tester.pump();
      expect(_pickerFade(tester).opacity, closeTo(1, 0.001));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      final counters = _PaintCounters();
      await counters.expectRest(tester, reason: 'open time picker');

      await tester.tap(find.byKey(const Key('time-picker-cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(PircTimePickerDialog), findsOneWidget);
      expect(
        _pickerFade(tester).opacity,
        closeTo(PircMotion.pageCurve.transform(0.5), 0.04),
      );
      await tester.pump(const Duration(milliseconds: 110));
      await tester.pump();
      expect(find.byType(PircTimePickerDialog), findsNothing);
      await counters.expectRest(tester, reason: 'closed time picker');
    });

    for (final (mode, systemReduced) in [
      ('reduced', false),
      ('full', true),
      ('off', false),
    ]) {
      appTest('$mode${systemReduced ? ' with system reduce' : ''} time '
          'picker motion and rest', (tester) async {
        await _pumpNotifications(
          tester,
          motion: mode,
          systemReduceMotion: systemReduced,
        );
        final open = find.byKey(const Key('digest-at'));
        await _scrollTo(tester, open);
        await tester.ensureVisible(open);
        await tester.pump();
        await tester.tap(open);
        await tester.pump();
        if (mode == 'off') {
          await tester.pump();
          expect(find.byType(PircTimePickerDialog), findsOneWidget);
          expect(_pickerFade(tester).opacity, closeTo(1, 0.001));
          expect(
            tester
                .widget<AnimatedPadding>(
                  find.byKey(const Key('time-picker-content')),
                )
                .duration,
            Duration.zero,
          );
          expect(tester.binding.transientCallbackCount, 0);
          expect(tester.binding.hasScheduledFrame, isFalse);
        } else {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 75));
          expect(_pickerFade(tester).opacity, closeTo(0.5, 0.04));
          expect(
            tester
                .widget<AnimatedPadding>(
                  find.byKey(const Key('time-picker-content')),
                )
                .duration,
            Duration.zero,
          );
          await tester.pump(const Duration(milliseconds: 76));
          await tester.pump();
          expect(find.byType(PircTimePickerDialog), findsOneWidget);
          expect(_pickerFade(tester).opacity, closeTo(1, 0.001));
        }
        final counters = _PaintCounters();
        await counters.expectRest(tester, reason: '$mode open time picker');

        await tester.tap(find.byKey(const Key('time-picker-cancel')));
        await tester.pump();
        if (mode == 'off') {
          await tester.pump();
          expect(find.byType(PircTimePickerDialog), findsNothing);
          expect(tester.binding.transientCallbackCount, 0);
          expect(tester.binding.hasScheduledFrame, isFalse);
        } else {
          await tester.pump(const Duration(milliseconds: 75));
          expect(find.byType(PircTimePickerDialog), findsOneWidget);
          expect(_pickerFade(tester).opacity, closeTo(0.5, 0.06));
          await tester.pump(const Duration(milliseconds: 76));
          await tester.pump();
          expect(find.byType(PircTimePickerDialog), findsNothing);
        }
        await counters.expectRest(tester, reason: '$mode closed time picker');
      });
    }
  });
}
