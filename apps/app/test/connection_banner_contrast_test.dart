import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/network_hint.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

enum _BannerState {
  offlineNoInternet,
  offlineGateway,
  offlineSaved,
  reconnecting,
  connecting,
}

class _ConnectionControl extends Notifier<AppConnectionState> {
  @override
  AppConnectionState build() => AppConnectionState.online;

  void set(AppConnectionState value) => state = value;
}

final _connectionControlProvider =
    NotifierProvider<_ConnectionControl, AppConnectionState>(
      _ConnectionControl.new,
    );

Future<Color> _screenPixelAt(WidgetTester tester, Offset global) async {
  final element = tester.element(find.byType(MaterialApp));
  final image = await captureImage(element);
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final x = global.dx.round().clamp(0, image.width - 1);
  final y = global.dy.round().clamp(0, image.height - 1);
  final at = (y * image.width + x) * 4;
  final color = Color.fromARGB(
    data.getUint8(at + 3),
    data.getUint8(at),
    data.getUint8(at + 1),
    data.getUint8(at + 2),
  );
  image.dispose();
  return color;
}

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

Future<void> _showBanner(
  WidgetTester tester, {
  required Brightness brightness,
  required _BannerState state,
}) async {
  final container = await pumpApp(
    tester,
    gateway: ChatFixture().install(),
    location: '/chat',
    reduceMotion: true,
    overrides: [
      appConnectionStateProvider.overrideWith(
        (ref) => ref.watch(_connectionControlProvider),
      ),
      if (state == _BannerState.offlineNoInternet)
        offlineReasonProvider.overrideWithValue(OfflineReason.noInternet),
      if (state == _BannerState.offlineSaved) ...[
        savedContentTimeProvider.overrideWithValue(fixedNow),
        clockProvider.overrideWithValue(() => fixedNow),
      ],
    ],
  );
  container
      .read(themeModeProvider.notifier)
      .select(brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light);
  await tester.pumpAndSettle();
  final target = switch (state) {
    _BannerState.reconnecting => AppConnectionState.reconnecting,
    _BannerState.connecting => AppConnectionState.connecting,
    _ => AppConnectionState.offline,
  };
  container.read(_connectionControlProvider.notifier).set(target);
  await tester.pump();
  // A break is told only once it has lasted a moment.
  await tester.pump(const Duration(seconds: 3));
  await tester.pump(PircMotion.standard);
  expect(find.byType(ConnectionBanner), findsOneWidget);
}

void main() {
  for (final brightness in Brightness.values) {
    for (final state in _BannerState.values) {
      appTest('connection banner contrast: ${state.name}, ${brightness.name}', (
        tester,
      ) async {
        await _showBanner(tester, brightness: brightness, state: state);
        final colors = PircTheme.colors(brightness);
        final banner = find.byType(ConnectionBanner);
        final rect = tester.getRect(banner);
        final pixel = (await tester.runAsync(
          () => _screenPixelAt(tester, Offset(rect.right - 4, rect.bottom - 4)),
        ))!;

        // The translucent warning fill must blend over the page ground, not
        // leave the top strip transparent against the window.
        final expectedBackground = Color.alphaBlend(
          colors['status.warningSoft']!,
          colors['surface.page']!,
        );
        expect(pixel.a, closeTo(1, 0.001));
        expect(pixel.r * 255, closeTo(expectedBackground.r * 255, 2));
        expect(pixel.g * 255, closeTo(expectedBackground.g * 255, 2));
        expect(pixel.b * 255, closeTo(expectedBackground.b * 255, 2));

        final text = tester.widget<Text>(
          find.descendant(of: banner, matching: find.byType(Text)),
        );
        final foreground = text.style!.color!;
        expect(foreground, colors['text.warning']);
        expect(_contrast(foreground, pixel), greaterThanOrEqualTo(4.5));

        if (state == _BannerState.reconnecting ||
            state == _BannerState.connecting) {
          expect(
            find.descendant(of: banner, matching: find.byType(PircProgress)),
            findsOneWidget,
          );
          final progress = tester.widget<PircProgress>(
            find.descendant(of: banner, matching: find.byType(PircProgress)),
          );
          expect(progress.color, colors['text.warning']);
          expect(_contrast(progress.color!, pixel), greaterThanOrEqualTo(4.5));
          expect(find.byIcon(Icons.cloud_off_outlined), findsNothing);
        } else {
          final icon = tester.widget<Icon>(
            find.descendant(
              of: banner,
              matching: find.byIcon(Icons.cloud_off_outlined),
            ),
          );
          expect(icon.color, colors['text.warning']);
          expect(_contrast(icon.color!, pixel), greaterThanOrEqualTo(4.5));
          expect(
            find.descendant(of: banner, matching: find.byType(PircProgress)),
            findsNothing,
          );
        }
      });
    }
  }
}
