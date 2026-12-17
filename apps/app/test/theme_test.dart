import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/me_fixtures.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

Future<Color> _pixelAt(WidgetTester tester, Finder finder, Offset local) async {
  final element = tester.element(finder);
  final fieldBox = element.renderObject! as RenderBox;
  RenderObject boundary = fieldBox;
  while (!boundary.isRepaintBoundary) {
    boundary = boundary.parent!;
  }
  final boundaryBox = boundary as RenderBox;
  final image = await captureImage(element);
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final origin = fieldBox.localToGlobal(Offset.zero, ancestor: boundary);
  final point = origin + local - boundaryBox.paintBounds.topLeft;
  final x = point.dx.round().clamp(0, image.width - 1);
  final y = point.dy.round().clamp(0, image.height - 1);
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
    expect(
      withResponsiveAppBar(theme, 375).snackBarTheme.width,
      375 - 2 * PircSpacing.gutterPhone,
    );
    expect(
      withResponsiveAppBar(theme, 700).snackBarTheme.width,
      PircSize.snackbarWidth,
    );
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
  appTest('composer fields opt out of themed fills and focus borders', (
    tester,
  ) async {
    final session = FixtureSession('joined-mid-stream.json');
    session.snapshot['agent'] = {
      'model': {'provider': 'local', 'id': 'small'},
      'thinkingLevel': 'medium',
    };
    final gateway = session.install();
    gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 800,
      location: '/work?open=s2',
      reduceMotion: true,
    );
    final field = find.byKey(const Key('composer-field'));
    expect(field, findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    final decoration = tester.widget<TextField>(field).decoration!;
    expect(decoration.filled, isFalse);
    for (final border in [
      decoration.border,
      decoration.enabledBorder,
      decoration.disabledBorder,
      decoration.focusedBorder,
      decoration.errorBorder,
      decoration.focusedErrorBorder,
    ]) {
      expect(border, isNotNull);
      expect(border!.borderSide, BorderSide.none);
    }
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
    final colors = PircTheme.colors(Brightness.light);
    final size = tester.getSize(field);
    final center = (await tester.runAsync(
      () => _pixelAt(tester, field, Offset(size.width - 24, size.height / 2)),
    ))!;
    expect(center, colors['surface.input'], reason: 'only the shell fills');
    final edge = (await tester.runAsync(
      () => _pixelAt(tester, field, Offset(1, size.height / 2)),
    ))!;
    expect(edge, colors['surface.input'], reason: 'no themed focus border');
    expect(tester.takeException(), isNull);
  });
  appTest('new conversation field opts out of themed fills and focus borders', (
    tester,
  ) async {
    final gateway = WorkFixture().install();
    gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 800,
      location: '/work?open=new',
      reduceMotion: true,
    );
    final field = find.byKey(const Key('new-conversation-field'));
    expect(field, findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    final decoration = tester.widget<TextField>(field).decoration!;
    expect(decoration.filled, isFalse);
    for (final border in [
      decoration.border,
      decoration.enabledBorder,
      decoration.disabledBorder,
      decoration.focusedBorder,
      decoration.errorBorder,
      decoration.focusedErrorBorder,
    ]) {
      expect(border, isNotNull);
      expect(border!.borderSide, BorderSide.none);
    }
    final colors = PircTheme.colors(Brightness.light);
    final size = tester.getSize(field);
    final center = (await tester.runAsync(
      () => _pixelAt(tester, field, Offset(size.width - 24, size.height / 2)),
    ))!;
    expect(center, colors['surface.input'], reason: 'only the shell fills');
    final edge = (await tester.runAsync(
      () => _pixelAt(tester, field, Offset(1, size.height / 2)),
    ))!;
    expect(edge, colors['surface.input'], reason: 'no themed focus border');
    expect(tester.takeException(), isNull);
  });
  appTest('floating snackbars keep phone gutters and a long notice wraps', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      width: 375,
      height: 700,
      location: '/settings',
    );
    final context = tester.element(find.byType(Scaffold).first);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Saved. A long notice keeps its side gutters and wraps without '
          'clipping on a phone-width window.',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    final rect = tester.getRect(
      find
          .descendant(
            of: find.byType(SnackBar),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(rect.left, PircSpacing.gutterPhone);
    expect(rect.right, 375 - PircSpacing.gutterPhone);
    expect(tester.takeException(), isNull);
  });
}
