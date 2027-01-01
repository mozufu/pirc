// Settings, General: how often Android draws the screen.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/refresh_rate.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

void main() {
  appTest('the choice is asked for at once, kept, and asked for again at '
      'the next start', (tester) async {
    final saved = Saved();
    final platform = FakeRefreshRatePlatform();
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: saved,
      height: 4000,
      location: '/settings/general',
      refreshRate: platform,
    );
    expect(platform.selected, isEmpty, reason: 'the system already chooses');
    bool selected(RefreshRate rate) => tester
        .widget<GroupedRow>(find.byKey(ValueKey('refresh-rate-${rate.name}')))
        .selected;
    expect(selected(RefreshRate.system), isTrue);
    expect(find.textContaining('Android may show another'), findsOneWidget);
    for (final rate in [RefreshRate.sixty, RefreshRate.highest]) {
      await tester.tap(find.byKey(ValueKey('refresh-rate-${rate.name}')));
      await tester.pumpAndSettle();
      expect(selected(rate), isTrue);
    }
    expect(platform.selected, [RefreshRate.sixty, RefreshRate.highest]);

    await tester.pumpWidget(const SizedBox());
    final next = FakeRefreshRatePlatform();
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.refreshRate: 'highest',
        },
      ),
      refreshRate: next,
    );
    expect(next.selected, [RefreshRate.highest]);
  });

  appTest('without such a request the choice is not offered', (tester) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      height: 4000,
      location: '/settings/general',
    );
    expect(find.text('Refresh rate'), findsNothing);
  });

  test('only Android has it', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(refreshRatePlatformProvider),
        platform == TargetPlatform.android
            ? isA<ChannelRefreshRatePlatform>()
            : isNull,
      );
    }
  });

  testWidgets('the channel sends the rate by name', (tester) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ChannelRefreshRatePlatform.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        ChannelRefreshRatePlatform.channel,
        null,
      ),
    );
    await ChannelRefreshRatePlatform().select(RefreshRate.sixty);
    expect(calls.single.method, 'select');
    expect(calls.single.arguments, {'rate': 'sixty'});
  });
}
