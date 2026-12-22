import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/devices_page.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

Saved _chinese() => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: 'zh-TW',
  },
);

void main() {
  appTest(
    'devices access cards use grouped surfaces, trailing CTAs and distinct '
    'existing purpose labels without changing requests',
    (tester) async {
      final gateway = FakeGateway();
      gateway.json['POST /api/native-management/requests'] = (request) {
        final body = request.json! as Map;
        return reply(201, {
          'id': 'req1',
          'status': 'pending',
          'expiresAt': fixedNow
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch,
          'serverNow': fixedNow.millisecondsSinceEpoch,
          'deviceName': 'Pixel',
          'capabilities': body['capabilities'],
          'verificationPath': '/?nativeManagement=req1',
        });
      };
      final container = await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/devices',
        width: 320,
        height: 1400,
        saved: _chinese(),
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      container.read(textScaleProvider.notifier).select(1.3);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.byType(Card), findsNothing);
      final cards = find.byType(AccessCard);
      expect(cards, findsNWidgets(2));
      final access = tester.widgetList<AccessCard>(cards).toList();
      expect(access[0].capabilities, ['devices:read', 'devices:revoke']);
      expect(access[1].capabilities, ['devices:pair', 'devices:read']);
      expect(access[0].title, '查看已配對的裝置');
      expect(access[1].title, '配對可以使用這個 Gateway 的新裝置');
      expect(find.text('查看已配對的裝置'), findsOneWidget);
      expect(find.text('配對可以使用這個 Gateway 的新裝置'), findsOneWidget);
      expect(find.text('需要核准'), findsNothing);

      final light = PircTheme.colors(Brightness.light);
      final materials = tester.widgetList<Material>(
        find.descendant(of: cards, matching: find.byType(Material)),
      );
      expect(
        materials.where((m) => m.color == light['surface.layer']),
        hasLength(2),
      );

      final ask = find.widgetWithText(FilledButton, '請求存取');
      expect(ask, findsNWidgets(2));
      for (final index in [0, 1]) {
        final rect = tester.getRect(ask.at(index));
        expect(rect.left, greaterThanOrEqualTo(16));
        expect(rect.right, lessThanOrEqualTo(288));
        expect(rect.right, greaterThan(270), reason: 'trailing CTA $index');
      }

      await tester.tap(ask.first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('access-address')), findsOneWidget);
      final copy = find.widgetWithText(OutlinedButton, '複製');
      final cancel = find.widgetWithText(TextButton, '取消');
      expect(copy, findsOneWidget);
      expect(cancel, findsOneWidget);
      final copyRect = tester.getRect(copy);
      final cancelRect = tester.getRect(cancel);
      expect(cancelRect.right, lessThanOrEqualTo(288));
      expect(cancelRect.right, greaterThan(270));
      expect(
        copyRect.right,
        lessThanOrEqualTo(cancelRect.left - PircSpacing.stackSm + 0.5),
      );
      expect(copyRect.left, greaterThanOrEqualTo(16));
    },
  );

  appTest('the providers access entry matches the grouped settings surface', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/providers',
      width: 320,
      height: 1000,
      saved: _chinese(),
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.byType(Card), findsNothing);
    expect(find.byType(AccessCard), findsOneWidget);
    expect(find.text('變更模型供應商與憑證'), findsOneWidget);
    expect(find.text('需要核准'), findsNothing);
    expect(find.byIcon(LucideIcons.cpu), findsOneWidget);
    final ask = find.widgetWithText(FilledButton, '請求存取');
    final rect = tester.getRect(ask);
    expect(rect.left, greaterThanOrEqualTo(16));
    expect(rect.right, lessThanOrEqualTo(288));
    expect(rect.right, greaterThan(270));
  });
}
