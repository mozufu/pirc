import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/harness.dart';
import 'support/web_content.dart';

/// Safety regressions of the Web build (default suite, never tagged): in the
/// app's timeline, remote pictures and media of a reply open in a new tab on
/// the user's tap or key, once, and nothing else opens.
void main() {
  late FakeWebPage page;
  late RenderHost previous;

  setUp(() {
    page = FakeWebPage();
    previous = RenderHost.fallback;
    installWebRenderHost(page);
  });
  tearDown(() => RenderHost.fallback = previous);

  // A narrow window shows the thread alone, so Tab stays within it.
  Future<void> pump(WidgetTester tester) async {
    await pumpApp(
      tester,
      gateway: webContentGateway(),
      width: 420,
      height: 1800,
      location: '/work?open=s2',
      web: true,
    );
    await showWholeReply(tester);
  }

  appTest('a tap opens the picture or clip it names, once', (tester) async {
    await pump(tester);
    expect(find.text('Tap to open in a new tab'), findsNWidgets(3));
    expect(find.text('This address cannot be opened here'), findsOneWidget);

    await tester.tap(find.text('Saved screenshot'));
    await tester.pumpAndSettle();
    expect(page.opened, isEmpty);

    await tester.tap(find.text('Coverage chart'));
    await tester.pumpAndSettle();
    expect(page.opened, [Uri.parse(webPicture)]);

    await tester.tap(find.text('Remote media from media.example.test'));
    await tester.pumpAndSettle();
    expect(page.opened, [Uri.parse(webPicture), Uri.parse(webClip)]);
    // The reply stays as it was: nothing turned into an image in the page.
    expect(find.text('Tap to open in a new tab'), findsNWidgets(3));
  });

  appTest('the keyboard opens one too, and skips the refused one', (
    tester,
  ) async {
    await pump(tester);
    final focused = <String>[];
    // Tab through the screen; a placeholder is reached when the focused ink
    // well holds its title.
    for (var i = 0; i < 80 && focused.length < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final context = FocusManager.instance.primaryFocus?.context;
      final well = context?.findAncestorWidgetOfExactType<InkWell>();
      if (well?.key != const ValueKey('remote-content-placeholder')) continue;
      final title = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byWidget(well!),
              matching: find.byType(Text),
            ),
          )
          .first
          .data!;
      if (focused.contains(title)) continue;
      focused.add(title);
      if (focused.length == 1) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(page.opened, [Uri.parse(webPicture)]);
      }
    }
    expect(focused, [
      'Coverage chart',
      'Sign-in page',
      'Remote media from media.example.test',
    ]);
    expect(page.opened, hasLength(1));
  });
}
