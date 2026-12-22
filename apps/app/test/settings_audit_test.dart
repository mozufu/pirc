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
import 'support/updates_fixture.dart';
import 'support/work_fixtures.dart';

Saved _chinese() => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: 'zh-TW',
  },
);

void main() {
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
