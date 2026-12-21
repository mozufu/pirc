import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 9);

Map<String, Object?> _phone({
  int revision = 4,
  Map<String, String>? levels,
  Object? quietHours,
  String lockScreen = 'title',
  String digestAt = '18:00',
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
  'quietHours': quietHours,
  'timeZone': 'Asia/Taipei',
  'lockScreen': lockScreen,
  'digestAt': digestAt,
  'revision': revision,
};

FakeGateway _gateway() {
  final gateway = FakeGateway();
  gateway.json['GET /api/push'] = (_) => {
    'publicKey': 'KEY',
    'subscriptions': [_phone()],
  };
  gateway.json['PATCH /api/push/subscriptions/push-phone'] = (request) {
    final body = request.json! as Map;
    final current = _phone();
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

Future<(FakeGateway, ProviderContainer)> _open(
  WidgetTester tester, {
  FakeGateway? gateway,
  FakePush? push,
  Saved? saved,
  String? location,
  double width = 1300,
}) async {
  final g = gateway ?? _gateway();
  final container = await pumpApp(
    tester,
    gateway: g,
    location: location ?? '/settings/notifications',
    saved: saved,
    width: width,
    height: 2400,
    push:
        push ??
        FakePush(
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
  return (g, container);
}

Finder _field(String key) => find.byKey(Key(key));

Finder _option(String label) =>
    find.descendant(of: find.byType(PircOptionRow), matching: find.text(label));

FocusNode _fieldFocus(WidgetTester tester, String key) => tester
    .widget<FocusableActionDetector>(
      find
          .descendant(
            of: _field(key),
            matching: find.byType(FocusableActionDetector),
          )
          .first,
    )
    .focusNode!;

List<Map> _patches(FakeGateway g) => [
  for (final request in g.sent('PATCH', '/api/push/subscriptions/push-phone'))
    request.json! as Map,
];

Future<void> _openMenu(WidgetTester tester, String key) async {
  await tester.tap(_field(key));
  await tester.pumpAndSettle();
  expect(find.byType(PircOptionRow), findsWidgets);
}

Future<void> _cancelMenu(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  expect(find.byType(PircOptionRow), findsNothing);
}

void main() {
  group('notifications select fields', () {
    appTest('selects a level once and keeps focus on the field', (
      tester,
    ) async {
      final (g, _) = await _open(tester);
      await _openMenu(tester, 'level-done');
      expect(find.byType(PircOptionRow), findsNWidgets(3));
      expect(_option('At once'), findsOneWidget);
      expect(_option('Off'), findsOneWidget);

      await tester.tap(_option('Off'));
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(_patches(g), [
        {
          'revision': 4,
          'levels': {'done': 'off'},
        },
      ]);
      expect(
        tester.widget<PircSelectField<Object?>>(_field('level-done')).value,
        'off',
      );
      expect(_fieldFocus(tester, 'level-done').hasFocus, isTrue);

      // Choosing the current value again closes without a second save.
      await _openMenu(tester, 'level-done');
      await tester.tap(_option('Off'));
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(_patches(g), hasLength(1));
      expect(_fieldFocus(tester, 'level-done').hasFocus, isTrue);
    });

    appTest('cancels with outside tap, Escape and Back without saving', (
      tester,
    ) async {
      final (g, _) = await _open(tester);

      await _openMenu(tester, 'lock-screen');
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(_patches(g), isEmpty);
      expect(
        tester.widget<PircSelectField<Object?>>(_field('lock-screen')).value,
        'title',
      );
      expect(_fieldFocus(tester, 'lock-screen').hasFocus, isTrue);

      await _openMenu(tester, 'lock-screen');
      await _cancelMenu(tester);
      expect(_patches(g), isEmpty);
      expect(_fieldFocus(tester, 'lock-screen').hasFocus, isTrue);

      await _openMenu(tester, 'lock-screen');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(_patches(g), isEmpty);
      expect(_fieldFocus(tester, 'lock-screen').hasFocus, isTrue);
    });

    appTest('keyboard opens, arrows move and Enter selects once', (
      tester,
    ) async {
      final (g, _) = await _open(tester);
      final focus = _fieldFocus(tester, 'level-needs_you');
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNWidgets(3));
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-0');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-1');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(_patches(g), [
        {
          'revision': 4,
          'levels': {'needs_you': 'digest'},
        },
      ]);
      expect(focus.hasFocus, isTrue);

      // Escape after keyboard open restores focus without saving.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNWidgets(3));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PircOptionRow), findsNothing);
      expect(_patches(g), hasLength(1));
      expect(focus.hasFocus, isTrue);
    });

    appTest('distributor hint is nullable and chosen once, localized', (
      tester,
    ) async {
      final push = FakePush(
        installed: const [
          PushDistributor('io.heckel.ntfy', 'ntfy'),
          PushDistributor('org.unifiedpush.distributor.nextpush', 'NextPush'),
        ],
        current: const PushStatus(PushState.off, timeZone: 'UTC'),
      );
      final (g, container) = await _open(
        tester,
        push: push,
        saved: Saved(
          prefs: {
            'gatewayUrl': 'https://gateway.test/',
            PrefKeys.language: 'zh-TW',
          },
        ),
      );
      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(_field('push-distributor')),
      );
      expect(find.text(l10n.pushDistributor), findsOneWidget);
      expect(find.text(l10n.pushChooseDistributor), findsOneWidget);
      expect(
        tester
            .widget<PircSelectField<Object?>>(_field('push-distributor'))
            .value,
        isNull,
      );
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel(l10n.pushChooseDistributor), findsOneWidget);
      semantics.dispose();

      await _openMenu(tester, 'push-distributor');
      expect(find.byType(PircOptionRow), findsNWidgets(2));
      expect(_option('ntfy'), findsOneWidget);
      expect(_option('NextPush'), findsOneWidget);

      // Cancel keeps the unset value and does not enable push.
      await _cancelMenu(tester);
      expect(
        tester
            .widget<PircSelectField<Object?>>(_field('push-distributor'))
            .value,
        isNull,
      );
      expect(push.calls.where((call) => call.startsWith('enable')), isEmpty);
      expect(_patches(g), isEmpty);

      await _openMenu(tester, 'push-distributor');
      await tester.tap(_option('NextPush'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PircSelectField<Object?>>(_field('push-distributor'))
            .value,
        'org.unifiedpush.distributor.nextpush',
      );
      // Push was off, so the choice is kept locally without enabling push.
      expect(push.calls.where((call) => call.startsWith('enable')), isEmpty);
      expect(_patches(g), isEmpty);
      expect(_fieldFocus(tester, 'push-distributor').hasFocus, isTrue);
    });

    appTest('localized labels, hint and timezone remain', (tester) async {
      final (g, container) = await _open(
        tester,
        saved: Saved(
          prefs: {
            'gatewayUrl': 'https://gateway.test/',
            PrefKeys.language: 'zh-TW',
          },
        ),
      );
      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      final context = tester.element(_field('level-done'));
      final l10n = AppLocalizations.of(context);
      expect(find.text(l10n.pushTimeZone('Asia/Taipei')), findsOneWidget);
      expect(find.text(l10n.pushLevelDigest), findsOneWidget);
      expect(find.text(l10n.pushLockTitle), findsOneWidget);

      await _openMenu(tester, 'lock-screen');
      for (final label in [
        l10n.pushLockHidden,
        l10n.pushLockTitle,
        l10n.pushLockFull,
      ]) {
        expect(_option(label), findsOneWidget);
      }
      await tester.tap(_option(l10n.pushLockFull));
      await tester.pumpAndSettle();
      expect(_patches(g), [
        {'revision': 4, 'lockScreen': 'full'},
      ]);
      expect(find.text(l10n.pushLockFull), findsOneWidget);
    });

    appTest(
      'large text and narrow window wrap without overflow or double save',
      (tester) async {
        final (g, container) = await _open(tester, width: 320);
        container.read(textScaleProvider.notifier).select(1.3);
        await tester.pumpAndSettle();

        await _openMenu(tester, 'level-done');
        expect(find.byType(PircOptionRow), findsNWidgets(3));
        await tester.tap(_option('Off'));
        await tester.pumpAndSettle();
        expect(_patches(g), hasLength(1));
        expect(
          tester.widget<PircSelectField<Object?>>(_field('level-done')).value,
          'off',
        );
      },
    );

    for (final language in ['en', 'zh-TW']) {
      appTest('375 system 200% text stacks the lock-screen row and saves once '
          '($language)', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final (g, _) = await _open(
          tester,
          width: 375,
          saved: Saved(
            prefs: {
              'gatewayUrl': 'https://gateway.test/',
              PrefKeys.language: language,
            },
          ),
        );
        await tester.scrollUntilVisible(
          _field('lock-screen'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final l10n = AppLocalizations.of(tester.element(_field('lock-screen')));
        final title = find.text(l10n.pushLockScreenShows);
        expect(title, findsOneWidget);
        final titleRect = tester.getRect(title);
        final fieldRect = tester.getRect(_field('lock-screen'));
        expect(titleRect.left, greaterThanOrEqualTo(0));
        expect(titleRect.right, lessThanOrEqualTo(375));
        expect(fieldRect.left, greaterThanOrEqualTo(0));
        expect(fieldRect.right, lessThanOrEqualTo(375));
        expect(titleRect.overlaps(fieldRect), isFalse);
        expect(fieldRect.top, greaterThanOrEqualTo(titleRect.bottom - 0.5));

        await _openMenu(tester, 'lock-screen');
        expect(find.byType(PircOptionRow), findsNWidgets(3));
        for (final label in [
          l10n.pushLockHidden,
          l10n.pushLockTitle,
          l10n.pushLockFull,
        ]) {
          expect(_option(label), findsOneWidget);
        }
        await tester.tap(_option(l10n.pushLockFull));
        await tester.pumpAndSettle();
        expect(find.byType(PircOptionRow), findsNothing);
        expect(_patches(g), [
          {'revision': 4, 'lockScreen': 'full'},
        ]);
        expect(
          tester.widget<PircSelectField<Object?>>(_field('lock-screen')).value,
          'full',
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
