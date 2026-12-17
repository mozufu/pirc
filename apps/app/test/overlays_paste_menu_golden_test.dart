@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

final _png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]);

void _mockClipboard(WidgetTester tester, String text) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          return {'text': text};
        case 'Clipboard.hasStrings':
          return {'value': true};
        default:
          return null;
      }
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

Future<void> _openComposerMenu(
  WidgetTester tester, {
  required Brightness brightness,
  required bool withFiles,
}) async {
  final session = FixtureSession('joined-mid-stream.json');
  final container = await pumpApp(
    tester,
    gateway: session.install(),
    location: '/work?open=s2',
    width: 375,
    height: 812,
    reduceMotion: true,
    files: withFiles
        ? FakeFilesPlatform(
            clipboard: FilePick(
              files: [
                PickedFile(
                  name: 'screenshot.png',
                  mimeType: 'image/png',
                  bytes: _png,
                ),
              ],
            ),
          )
        : null,
  );
  container
      .read(themeModeProvider.notifier)
      .select(brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light);
  await tester.pumpAndSettle();
  _mockClipboard(tester, 'the build');
  await tester.tap(find.byKey(const Key('composer-field')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('composer-field')),
    'Check the build',
  );
  final state = tester.state<EditableTextState>(
    find.descendant(
      of: find.byKey(const Key('composer-field')),
      matching: find.byType(EditableText),
    ),
  );
  state.widget.controller.selection = const TextSelection(
    baseOffset: 6,
    extentOffset: 15,
  );
  await tester.pump();
  state.showToolbar();
  await tester.pumpAndSettle();
  expect(find.byType(PircTextSelectionToolbar), findsOneWidget);
}

void main() {
  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    appTest('opened composer paste menu with custom Paste, $mode', (
      tester,
    ) async {
      await tester.runAsync(loadGoldenFonts);
      await _openComposerMenu(tester, brightness: brightness, withFiles: true);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/overlays_composer_paste_375_$mode.png'),
      );
    });

    appTest('opened composer standard selection menu, $mode', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      await _openComposerMenu(tester, brightness: brightness, withFiles: false);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/overlays_composer_standard_menu_375_$mode.png',
        ),
      );
    });
  }
}
