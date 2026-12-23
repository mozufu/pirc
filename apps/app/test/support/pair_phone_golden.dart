import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';

/// What Settings → Devices of the Web build shows.
enum PairPhoneImage {
  /// Served over HTTPS at a name a phone can reach: no note.
  ready,

  /// Opened on the Gateway's own computer.
  localhost,

  /// Plain HTTP on the network.
  http,

  /// Just after the address was copied.
  copied,

  /// The one-time link's two dialogs, opened from the row under the panel.
  name,
  link,
}

FakeGateway _gateway() => FakeGateway()
  ..json['GET /api/devices'] = (_) {
    final now = DateTime(2026, 12, 22, 9).millisecondsSinceEpoch;
    return {
      'devices': [
        {
          'id': 'd1',
          'name': 'Pixel 9',
          'createdAt': now,
          'lastUsedAt': now - const Duration(hours: 2).inMilliseconds,
          'expiresAt': now + const Duration(days: 30).inMilliseconds,
        },
      ],
      'pendingRevocations': <Object>[],
    };
  }
  ..json['POST /api/devices'] = (request) => reply(201, {
    'device': {
      'id': 'd2',
      'name': (request.json! as Map)['name'],
      'expiresAt': DateTime(2027, 1, 21, 9).millisecondsSinceEpoch,
    },
    'token': 'pirc_dev_golden',
  });

/// The day the images are made on: the list shows the phone as used yesterday
/// and the link of a new device expires in the next year.
final _now = DateTime(2026, 12, 23, 11);

/// The panel that pairs a phone, on its page. There is no design mock: it is a
/// settings group (label and grouped card) with the page's inline notice. A
/// phone-width image is tall enough to hold the whole page.
void pairPhoneGolden(
  PairPhoneImage image, {
  required double width,
  required ThemeMode mode,
  required String language,
}) {
  final name =
      'pair_phone_${image.name}_${width.toInt()}_${mode.name}'
      '${language == 'en' ? '' : '_zh'}';
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(
      () => language == 'en'
          ? loadGoldenFonts()
          : loadGoldenFonts(textFont: cjkGoldenFont),
    );
    final container = await pumpApp(
      tester,
      gateway: _gateway(),
      web: true,
      webOrigin: Uri.parse(switch (image) {
        PairPhoneImage.localhost => 'http://localhost:8787/',
        PairPhoneImage.http => 'http://192.168.1.20:8787/',
        _ => 'https://pirc.example.ts.net/',
      }),
      width: width,
      height: width < 600 ? 1040 : goldenHeight(width),
      location: '/settings/devices',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: language,
        },
      ),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => _now)],
    );
    container.read(themeModeProvider.notifier).select(mode);
    await tester.pumpAndSettle();
    final labels = language == 'en'
        ? (row: 'Pair a new device', pair: 'Pair')
        : (row: '配對新裝置', pair: '配對');
    switch (image) {
      case PairPhoneImage.copied:
        // A clipboard that answers, so the notice follows.
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (_) async => null,
        );
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final copy = find.byKey(const Key('pair-phone-copy'));
        await tester.ensureVisible(copy);
        await tester.tap(copy);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pirc-toast')), findsOneWidget);
      case PairPhoneImage.name || PairPhoneImage.link:
        await tester.ensureVisible(find.text(labels.row));
        await tester.tap(find.text(labels.row));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('device-name')), 'iPad');
        if (image == PairPhoneImage.link) {
          await tester.tap(find.widgetWithText(FilledButton, labels.pair));
        }
        await tester.pumpAndSettle();
      case PairPhoneImage.ready ||
          PairPhoneImage.localhost ||
          PairPhoneImage.http:
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    if (image == PairPhoneImage.copied) {
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }
  });
}
