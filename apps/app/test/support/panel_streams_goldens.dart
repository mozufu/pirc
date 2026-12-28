import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';
import 'session_fixture.dart';

const _base = '/api/sessions/s2';

/// A drawn page, as the browser's picture.
const _page =
    'iVBORw0KGgoAAAANSUhEUgAAAUAAAADICAIAAAAWZq/8AAACE0lEQVR42u3cOw0AIRBFUTyhBU/jiXYFYICKblWsBLbjk5McBS9z20m5BHCoZAIQMCBgQMAgYEDAgIABAYOAAQEDAgYBAwIGBAwIGAQMCBgQMCBgEDAgYEDAIGBAwICAAQGDgIENA+7jBQ4lYBAwIGBAwCBgQMCAgAEBg4ABAQMCBgEDAgYEDAgYBAwIGBAwIGAQMCBgQMAgYEDAgIABAYOAAQEDAgYEDAIGBAzsFnB9GiBgELCAQcACBgGDgAUMAhYwCFjAIGAQsIBBwAIGAYOABQwCFjAIWMAgYBCwgEHAAgYBCxhuCBjw1A4QMAgYEDAgYBAwIGBAwICAQcCAgAEBAwIGAQMCBgQMAgYEDAgYEDAIGBAwIGBAwCBgQMCAgEHAgIABAQPLAs4l+MMhImABI2ABCxgBC1jACFjAIGABI2ABCxgBI2AELGAQsIARsIAFjIAFDAIWMAIWsIARsDgFjIAFDAIWMAIWsIARMAJGwAJGwAIWMAIWsIARsIBBwAJGwAIWMAJGwAhYwCBgASNgAQuY2wMGBAwIGAQMCBgQMAgYEDAgYEDAIGBAwICAAQGDgAEBAwIGAQMCBgQMCBgEDAgYEDAgYBAwIGBAwCBgQMCAgAEBg4ABAQMCBgQMAgYEDAgYBAwIGBAwIGAQMCBgQMAgYEDAgIABAYOAAQEDAgYEDAIGBAwIGAQMCBgQMDDzAeUjTO+w8w3yAAAAAElFTkSuQmCC';

/// The browser panel (tabs, an ended recording, cut off) and a terminal that
/// is cut off, phone and wide, light and dark.
void panelStreamsGoldens({required bool chinese}) {
  final language = chinese ? 'zh' : 'en';
  for (final width in const [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final at = '${language}_${width.toInt()}_${mode.name}';
      Future<FakeGateway> open(WidgetTester tester, String section) async {
        await tester.runAsync(
          () => chinese
              ? loadGoldenFonts(textFont: cjkGoldenFont)
              : loadGoldenFonts(),
        );
        final gateway = FixtureSession('joined-mid-stream.json').install();
        gateway.json['GET $_base/terminals'] = (_) => {
          'terminals': [
            {'id': 't1', 'title': 'zsh', 'cwd': '/w', 'exited': false},
          ],
        };
        final container = await pumpApp(
          tester,
          gateway: gateway,
          location: '/work?open=s2&side=panel:$section',
          width: width,
          height: goldenHeight(width),
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        if (chinese) container.read(languageProvider.notifier).select('zh-TW');
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pump(const Duration(seconds: 1));
        return gateway;
      }

      Future<void> matches(WidgetTester tester, String name) async {
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${name}_$at.png'),
        );
      }

      appTest('browser panel $at', (tester) async {
        final gateway = await open(tester, 'browser');
        final stream = gateway.socket('$_base/browser/stream')!;
        stream
          ..push({
            'type': 'state',
            'state': {
              'url': 'https://example.test/sign-up',
              'mode': 'user',
              'tabs': [
                {
                  'url': 'https://example.test/',
                  'title': 'Example',
                  'active': false,
                },
                {
                  'url': 'https://example.test/sign-up',
                  'title': 'Sign up for the newsletter today',
                  'active': true,
                },
              ],
              'recordingEnded': {
                'at': fixedNow.millisecondsSinceEpoch,
                'path': '.pirc/recordings/demo.webm',
              },
            },
          })
          ..push({
            'type': 'log',
            'entries': [
              {'action': 'Saved recording .pirc/recordings/demo.webm'},
            ],
          })
          ..push({
            'type': 'frame',
            'data': _page,
            'width': 1280,
            'height': 800,
          });
        await tester.pump(const Duration(milliseconds: 10));
        await tester.pump();
        final picture = find.byType(Image).evaluate().last;
        await tester.runAsync(
          () => precacheImage((picture.widget as Image).image, picture),
        );
        await matches(tester, 'browser_panel');
        stream.serverClose(1006);
        await tester.pump(const Duration(milliseconds: 10));
        await matches(tester, 'browser_cut');
      });

      appTest('terminal cut $at', (tester) async {
        final gateway = await open(tester, 'terminal');
        await tester.pumpAndSettle();
        await tester.tap(find.text('zsh'));
        await tester.pumpAndSettle();
        final stream = gateway.socket('$_base/terminals/t1/stream')!;
        stream.push({'type': 'ready', 'replay': r'$ make test'});
        await tester.pump();
        stream.serverClose(1006);
        await tester.pump(const Duration(milliseconds: 10));
        await tester.pump();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/terminal_cut_$at.png'),
        );
      });
    }
  }
}
