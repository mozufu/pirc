import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/basic_pages.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/real_fonts.dart';
import 'support/updates_fixture.dart';
import 'support/work_fixtures.dart';

Widget _rowHost(Widget child) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: Scaffold(
    backgroundColor: PircTheme.colors(Brightness.light)['surface.grouped'],
    body: Align(
      alignment: Alignment.topCenter,
      child: SizedBox(width: 320, child: GroupedList(children: [child])),
    ),
  ),
);

Saved _chinese() => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: 'zh-TW',
  },
);

void main() {
  appTest(
    'plain text value rows stay inline at 320/1.3 when they fit and stack '
    'when they do not',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        _rowHost(
          const SettingsControlRow(
            title: 'A',
            control: Text('1.0'),
            inlineTextValue: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      var title = tester.getRect(find.text('A'));
      var value = tester.getRect(find.text('1.0'));
      expect(value.top, lessThan(title.bottom));
      expect(value.left, greaterThan(title.right));
      expect(value.right, lessThanOrEqualTo(288));
      expect((value.center.dy - title.center.dy).abs(), lessThan(1));

      await tester.pumpWidget(
        _rowHost(
          const SettingsControlRow(
            title: 'A',
            control: Text('123456789012345678901234567890'),
            inlineTextValue: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      title = tester.getRect(find.text('A'));
      value = tester.getRect(find.text('123456789012345678901234567890'));
      expect(value.top, greaterThanOrEqualTo(title.bottom - 0.5));
      expect(value.right, lessThanOrEqualTo(288));
      expect(value.left, greaterThanOrEqualTo(32));

      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      await tester.pumpWidget(
        _rowHost(
          const SettingsControlRow(
            title: 'A',
            control: Text('1.0'),
            inlineTextValue: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      title = tester.getRect(find.text('A'));
      value = tester.getRect(find.text('1.0'));
      expect(value.top, greaterThanOrEqualTo(title.bottom - 0.5));

      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      tester.view.physicalSize = const Size(260, 800);
      await tester.pumpWidget(
        _rowHost(
          const SettingsControlRow(
            title: 'A',
            control: Text('1.0'),
            inlineTextValue: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      title = tester.getRect(find.text('A'));
      value = tester.getRect(find.text('1.0'));
      expect(value.top, greaterThanOrEqualTo(title.bottom - 0.5));

      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpWidget(
        _rowHost(
          SettingsControlRow(
            title: 'A',
            control: TextButton(onPressed: () {}, child: const Text('Go')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      title = tester.getRect(find.text('A'));
      final go = tester.getRect(find.text('Go'));
      expect(go.top, greaterThanOrEqualTo(title.bottom - 0.5));
    },
  );

  appTest('320/1.3 real fonts keep short plain values inline on About, account '
      'and one distributor', (tester) async {
    await loadRealFonts(tester);
    final gateway = FakeGateway();
    gateway.json['GET /api/updates'] = (_) =>
        updatesJson(gatewayVersion: '2.0.0-test');
    final container = await pumpApp(
      tester,
      gateway: gateway,
      saved: narrowSaved('en'),
      width: 320,
      height: 1800,
      location: '/settings/about',
      overrides: [clockProvider.overrideWithValue(() => updatesNow)],
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final (label, value) in [
      ('App version', appVersion),
      ('Gateway version', '2.0.0-test'),
    ]) {
      final title = find.text(label);
      final row = find.ancestor(
        of: title,
        matching: find.byType(SettingsControlRow),
      );
      final titleRect = tester.getRect(title);
      final valueRect = tester.getRect(
        find.descendant(of: row, matching: find.text(value)),
      );
      expect(valueRect.left, greaterThan(titleRect.right), reason: label);
      expect(valueRect.right, lessThanOrEqualTo(288), reason: label);
    }
    await disposeApp(tester);

    final deviceGateway = FakeGateway();
    deviceGateway.json['GET /api/device'] = (_) => {
      'device': {
        'id': 'd1',
        'name': 'Pixel 9',
        'createdAt': 1000,
        'expiresAt': 2000,
        'lastUsedAt': 1500,
      },
    };
    await pumpApp(
      tester,
      gateway: deviceGateway,
      saved: narrowSaved('en'),
      width: 320,
      height: 900,
      location: '/settings/account',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final accountTitle = tester.getRect(find.text('Account'));
    final accountValue = tester.getRect(find.text('ana'));
    expect(accountValue.left, greaterThan(accountTitle.right));
    expect(accountValue.right, lessThanOrEqualTo(288));
    await disposeApp(tester);

    final pushGateway = FakeGateway();
    pushGateway.json['GET /api/push'] = (_) => {
      'publicKey': 'K',
      'subscriptions': [
        {
          'id': 'push-phone',
          'kind': 'unifiedpush',
          'name': 'Pixel 9',
          'host': 'ntfy.sh',
          'createdAt': 1,
          'lastSuccessAt': 1,
          'failing': false,
          'levels': {
            'needs_you': 'immediate',
            'done': 'digest',
            'progress': 'off',
            'calendar': 'immediate',
          },
          'quietHours': null,
          'timeZone': 'UTC',
          'lockScreen': 'title',
          'digestAt': '18:00',
          'revision': 4,
        },
      ],
    };
    await pumpApp(
      tester,
      gateway: pushGateway,
      saved: narrowSaved('en'),
      width: 320,
      height: 1800,
      location: '/settings/notifications',
      push: FakePush(
        current: const PushStatus(
          PushState.on,
          distributor: 'io.heckel.ntfy',
          subscriptionId: 'push-phone',
          timeZone: 'UTC',
        ),
      ),
      notifications: FakeNotifications(),
      overrides: [clockProvider.overrideWithValue(() => updatesNow)],
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final distributorTitle = tester.getRect(find.text('Distributor'));
    final distributorValue = tester.getRect(find.text('ntfy'));
    expect(distributorValue.left, greaterThan(distributorTitle.right));
    expect(distributorValue.right, lessThanOrEqualTo(288));
  }, tags: ['fonts']);

  appTest('General time zone note wraps at 320 with large text', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      width: 320,
      height: 3200,
      location: '/settings/general',
      saved: narrowSaved('en'),
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    const note =
        'The calendar shows times and creates events and tasks in this '
        'time zone.';
    final text = find.text(note);
    expect(text, findsOneWidget);
    expect(tester.widget<Text>(text).maxLines, isNull);
    final rect = tester.getRect(text);
    expect(rect.left, greaterThanOrEqualTo(32));
    expect(rect.right, lessThanOrEqualTo(288));
  });

  appTest('settings navigation rows use the shared icon sizes and chevrons', (
    tester,
  ) async {
    await pumpApp(tester, gateway: FakeGateway(), location: '/settings');
    final links = find.byType(SettingsLink);
    expect(links, findsWidgets);
    final chevrons = find.descendant(
      of: links,
      matching: find.byIcon(LucideIcons.chevronRight),
    );
    expect(chevrons, findsNWidgets(11));
    for (final element in chevrons.evaluate()) {
      final icon = element.widget as Icon;
      expect(icon.size, PircSize.iconInline);
      expect(icon.color, PircTheme.colors(Brightness.light)['text.faint']);
    }
    final leading = find.descendant(
      of: links,
      matching: find.byIcon(LucideIcons.monitorSmartphone),
    );
    final icon = tester.widget<Icon>(leading);
    expect(icon.size, PircSize.iconRow);
    expect(icon.color, PircTheme.colors(Brightness.light)['text.secondary']);
  });

  appTest('memory proposal actions stack inside the card with token spacing at '
      'narrow large text', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/memory'] = (_) => {
      'user': <Object?>[],
      'notes': <Object?>[],
      'removed': <Object?>[],
      'proposals': [
        {'id': 'p1', 'action': 'add', 'content': 'Lives in Taipei'},
      ],
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/settings/memory',
      width: 320,
      height: 900,
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final reject = find.widgetWithText(TextButton, 'Reject');
    final approve = find.widgetWithText(FilledButton, 'Approve');
    expect(reject, findsOneWidget);
    expect(approve, findsOneWidget);
    final rejectRect = tester.getRect(reject);
    final approveRect = tester.getRect(approve);
    expect(approveRect.overlaps(rejectRect), isFalse);
    const gap = PircSpacing.stackSm;
    final stackedRuns =
        rejectRect.top >= approveRect.bottom - 0.5 ||
        approveRect.top >= rejectRect.bottom - 0.5;
    if (stackedRuns) {
      expect(
        (approveRect.right - rejectRect.right).abs(),
        lessThanOrEqualTo(1),
        reason: 'both runs align to the trailing edge',
      );
      final verticalGap = rejectRect.top >= approveRect.bottom - 0.5
          ? rejectRect.top - approveRect.bottom
          : approveRect.top - rejectRect.bottom;
      expect(verticalGap, greaterThanOrEqualTo(gap - 0.5));
    } else {
      final horizontalGap = approveRect.left >= rejectRect.right - 0.5
          ? approveRect.left - rejectRect.right
          : rejectRect.left - approveRect.right;
      expect(horizontalGap, greaterThanOrEqualTo(gap - 0.5));
    }
    expect(approveRect.right, lessThanOrEqualTo(288));
    final titleRect = tester.getRect(find.text('Lives in Taipei'));
    expect(rejectRect.top, greaterThanOrEqualTo(titleRect.bottom - 0.5));
  });

  appTest('notification category controls stack without squeezing the title at '
      '320 px and 1.3 text', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/push'] = (_) => {
      'publicKey': 'KEY',
      'subscriptions': [
        {
          'id': 'push-phone',
          'kind': 'unifiedpush',
          'name': 'Pixel 9',
          'host': 'ntfy.sh',
          'createdAt': 1,
          'lastSuccessAt': 1,
          'failing': false,
          'levels': {
            'needs_you': 'immediate',
            'done': 'digest',
            'progress': 'off',
            'calendar': 'immediate',
          },
          'quietHours': null,
          'timeZone': 'Asia/Taipei',
          'lockScreen': 'title',
          'digestAt': '18:00',
          'revision': 4,
        },
      ],
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/settings/notifications',
      width: 320,
      height: 1800,
      saved: _chinese(),
      push: FakePush(
        current: const PushStatus(
          PushState.on,
          distributor: 'io.heckel.ntfy',
          subscriptionId: 'push-phone',
          timeZone: 'Asia/Taipei',
        ),
      ),
      notifications: FakeNotifications(),
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final field = find.byKey(const Key('level-needs_you'));
    final l10n = AppLocalizations.of(tester.element(field));
    final title = find.text(l10n.pushCategoryNeedsYou);
    final fieldRect = tester.getRect(field);
    final titleRect = tester.getRect(title);
    expect(fieldRect.overlaps(titleRect), isFalse);
    expect(fieldRect.top, greaterThanOrEqualTo(titleRect.bottom - 0.5));
    expect(fieldRect.right, lessThanOrEqualTo(288));
    expect(fieldRect.left, greaterThanOrEqualTo(16));
  });

  appTest('About version rows stack at large text without overflow', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final gateway = FakeGateway();
    gateway.json['GET /api/updates'] = (_) => updatesJson();
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/settings/about',
      width: 320,
      height: 3000,
      saved: Saved(prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/'}),
      overrides: [clockProvider.overrideWithValue(() => updatesNow)],
    );
    expect(tester.takeException(), isNull);
    final appRow = find.ancestor(
      of: find.text('App version'),
      matching: find.byType(SettingsControlRow),
    );
    final titleRect = tester.getRect(find.text('App version'));
    final valueRect = tester.getRect(
      find.descendant(of: appRow, matching: find.text(appVersion)),
    );
    expect(valueRect.overlaps(titleRect), isFalse);
    expect(valueRect.top, greaterThanOrEqualTo(titleRect.bottom - 0.5));
    expect(valueRect.left, greaterThanOrEqualTo(16));
    expect(valueRect.right, lessThanOrEqualTo(304));
  });
}
