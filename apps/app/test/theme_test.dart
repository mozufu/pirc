import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

void main() {
  test('the app theme keeps the renderer colors and responsive bar', () {
    final theme = appTheme(Brightness.light);
    expect(theme.extension<RenderColors>(), isNotNull);
    expect(
      theme.appBarTheme.backgroundColor,
      PircTheme.colors(Brightness.light)['surface.page'],
    );
    expect(withResponsiveAppBar(theme, 375).appBarTheme.centerTitle, isTrue);
    expect(withResponsiveAppBar(theme, 700).appBarTheme.centerTitle, isFalse);
  });

  appTest('settings title is centered at 375 and left aligned at 700', (
    tester,
  ) async {
    for (final width in [375.0, 700.0]) {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        width: width,
        location: '/settings',
      );
      final context = tester.element(find.byType(Scaffold).first);
      final centered = width < PircBreakpoints.portrait;
      expect(Theme.of(context).appBarTheme.centerTitle, centered);
      final titleFinder = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Settings'),
      );
      expect(titleFinder, findsOneWidget);
      final rect = tester.getRect(titleFinder);
      if (centered) {
        expect(rect.center.dx, closeTo(width / 2, 1));
      } else {
        expect(rect.center.dx, lessThan(width / 2));
        expect(rect.left, lessThan(80));
      }
      await disposeApp(tester);
    }
  });

  appTest('an asymmetric compact AppBar still centers its title', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: withResponsiveAppBar(PircTheme.of(Brightness.light), 375),
        home: Scaffold(
          appBar: AppBar(
            leading: IconButton(onPressed: () {}, icon: const Icon(Icons.menu)),
            title: const Text('Centered'),
            actions: [
              IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
            ],
          ),
          body: const SizedBox(),
        ),
      ),
    );
    final rect = tester.getRect(find.text('Centered'));
    expect(rect.center.dx, closeTo(187.5, 1));
  });
}
