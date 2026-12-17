import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/me_fixtures.dart';
import 'support/work_fixtures.dart';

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
  appTest('profile and group sheets stay on the layer with narrow windows', (
    tester,
  ) async {
    final me = MeFixture().install();
    await pumpApp(
      tester,
      gateway: me,
      width: 320,
      height: 800,
      location: '/me',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    await tester.tap(find.byKey(const ValueKey('me-edit')));
    await tester.pumpAndSettle();
    expect(find.text('Edit profile'), findsOneWidget);
    final meSheet = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(meSheet.color, PircTheme.colors(Brightness.light)['surface.layer']);
    final meShape = meSheet.shape! as RoundedRectangleBorder;
    expect((meShape.borderRadius as BorderRadius).topLeft.x, PircRadius.panel);
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
    tester.view.reset();

    final group = GroupFixture().install();
    await pumpApp(
      tester,
      gateway: group,
      width: 375,
      height: 900,
      location: '/chat?open=t-mobile&side=group-info',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    await tester.tap(find.byKey(const ValueKey('group-edit-look')));
    await tester.pumpAndSettle();
    final groupSheet = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(
      groupSheet.color,
      PircTheme.colors(Brightness.light)['surface.layer'],
    );
    final grouped = tester
        .widgetList<ColoredBox>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(ColoredBox),
          ),
        )
        .map((box) => box.color);
    expect(
      grouped,
      contains(PircTheme.colors(Brightness.light)['surface.grouped']),
    );
    expect(tester.takeException(), isNull);
  });
}
