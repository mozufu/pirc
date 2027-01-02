import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/me_fixtures.dart';
import 'support/work_fixtures.dart';

/// The user's and a group's picture go through the picture editor of pots
/// (P100), and only its result is sent.

Future<Uint8List> _landscape() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(const Color(0xFFCDDFEC), BlendMode.src)
    ..drawCircle(
      const Offset(305, 84),
      32,
      Paint()..color = const Color(0xFFF3CE75),
    )
    ..drawCircle(
      const Offset(100, 550),
      380,
      Paint()..color = const Color(0xFF97BFA9),
    )
    ..drawCircle(
      const Offset(390, 530),
      340,
      Paint()..color = const Color(0xFF497769),
    );
  final picture = recorder.endRecording();
  final image = await picture.toImage(480, 320);
  picture.dispose();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// The two forms: where each is, and what opens it.
const _forms = [
  ('user', '/me', 'me-edit', 'me-edit-save'),
  (
    'group',
    '/chat?open=t-mobile&side=group-info',
    'group-edit-look',
    'group-edit-save',
  ),
];

Future<(FakeGateway, ProviderContainer)> _open(
  WidgetTester tester,
  String location, {
  double width = 375,
  double height = 812,
}) async {
  final bytes = (await tester.runAsync(_landscape))!;
  final gateway = location == '/me'
      ? MeFixture().install()
      : GroupFixture().install();
  gateway.json['POST /api/images'] = (_) => {'imageId': 'img-new'};
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    files: FakeFilesPlatform(
      picks: [
        FilePick(
          files: [
            PickedFile(name: 'hill.png', mimeType: 'image/png', bytes: bytes),
          ],
        ),
      ],
    ),
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  return (gateway, container);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Decoding and encoding a picture take real time.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue);
  await tester.pumpAndSettle();
}

Future<void> _openEditor(WidgetTester tester, String edit) async {
  await _tap(tester, edit);
  await _tap(tester, 'swatch-upload');
  final screen = find.byKey(const ValueKey('pot-crop-screen'));
  await _until(tester, () => screen.evaluate().isNotEmpty);
}

void main() {
  for (final (name, location, edit, save) in _forms) {
    appTest('the picture of a $name is placed in the editor first', (
      tester,
    ) async {
      final (gateway, _) = await _open(tester, location);
      await _openEditor(tester, edit);
      expect(gateway.sent('POST', '/api/images'), isEmpty);
      tester
          .widget<Slider>(find.byKey(const ValueKey('pot-crop-zoom')))
          .onChanged!(2);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pot-crop-done')));
      await _until(
        tester,
        () => gateway.sent('POST', '/api/images').isNotEmpty,
      );

      final upload = gateway.sent('POST', '/api/images').single;
      expect(upload.query, isEmpty, reason: 'the result, not an original');
      final size = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(
          Uint8List.fromList(upload.bytes!),
        );
        final image = (await codec.getNextFrame()).image;
        return (image.width, image.height);
      });
      expect(size, (512, 512));
      await _tap(tester, save);
      expect(
        gateway.requests
            .where((r) => r.method == 'PATCH')
            .map((r) => (r.json as Map)['avatarImage']),
        ['img-new'],
      );
    });

    appTest('Cancel in the editor keeps the picture of a $name', (
      tester,
    ) async {
      final (gateway, _) = await _open(tester, location);
      await _openEditor(tester, edit);
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(save)), findsOneWidget);
      expect(gateway.sent('POST', '/api/images'), isEmpty);
    });
  }

  group('golden images', () {
    for (final (name, location, edit, _) in _forms) {
      // The same editor for both: one width is enough for the second.
      for (final width in name == 'user' ? goldenWidths : [375.0]) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          final file = 'avatar_picture_${name}_${width.toInt()}_${mode.name}';
          appTest(file, (tester) async {
            await tester.runAsync(loadGoldenFonts);
            final (_, container) = await _open(
              tester,
              location,
              width: width,
              height: goldenHeight(width),
            );
            container.read(themeModeProvider.notifier).select(mode);
            await tester.pumpAndSettle();
            await _openEditor(tester, edit);
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/$file.png'),
            );
          }, tags: ['golden']);
        }
      }
    }
  });
}
