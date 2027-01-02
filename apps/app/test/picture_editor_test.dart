import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/composer/picture_edit.dart';
import 'package:pirc_app/src/composer/picture_editor.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/pictures.dart';

const _editor = ValueKey('picture-editor');
final _canvas = find.byKey(const ValueKey('picture-canvas'));

Finder _key(String key) => find.byKey(ValueKey(key));

/// The editor over an empty page, and what it gave back.
class _Host {
  EditedPicture? result;
  bool closed = false;

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(375, 812),
    Locale locale = const Locale('en'),
    Brightness brightness = Brightness.light,
    Uint8List? bytes,
    PictureEdit edit = PictureEdit.none,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: appTheme(brightness),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: PircMotionScope(
            preference: PircMotionPreference.off,
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  closed = false;
                  result = await editPicture(
                    context,
                    bytes: bytes ?? pngBytes(900, 600),
                    mimeType: 'image/png',
                    edit: edit,
                  );
                  closed = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await decodePictures(tester);
    expect(find.byKey(_editor), findsOneWidget);
  }

  Future<void> done(WidgetTester tester) async {
    await tester.tap(_key('picture-done'));
    await tester.pump();
    for (var i = 0; i < 100 && !closed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

bool _enabled(WidgetTester tester, String key) =>
    tester
        .widget<ButtonStyleButton>(
          find.descendant(
            of: _key(key),
            matching: find.bySubtype<ButtonStyleButton>(),
            matchRoot: true,
          ),
        )
        .onPressed !=
    null;

/// Where a 900 by 600 picture stands at first.
Rect _picture(WidgetTester tester) => PicturePlace.fit(
  turns: 0,
  part: const Rect.fromLTWH(0, 0, 900, 600),
  area: tester.getRect(_canvas).deflate(24),
).rectToSurface(const Rect.fromLTWH(0, 0, 900, 600));

Future<void> _drag(
  WidgetTester tester,
  Offset from,
  Offset by, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
}) async {
  final finger = await tester.startGesture(from, kind: kind);
  for (var i = 0; i < 5; i++) {
    await finger.moveBy(by / 5);
    await tester.pump();
  }
  await finger.up();
  await tester.pumpAndSettle();
}

/// Two fingers around [center], from [apart] to [until] each side.
Future<void> _pinch(
  WidgetTester tester,
  Offset center,
  double apart,
  double until, {
  Offset move = Offset.zero,
}) async {
  final one = await tester.startGesture(center - Offset(apart, 0), pointer: 7);
  final two = await tester.startGesture(center + Offset(apart, 0), pointer: 8);
  await one.moveTo(center + move - Offset(until, 0));
  await two.moveTo(center + move + Offset(until, 0));
  await tester.pump();
  await one.up();
  await two.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a corner cuts the picture', (tester) async {
    final host = _Host();
    await host.open(tester);
    final picture = _picture(tester);
    await _drag(
      tester,
      picture.topLeft + const Offset(3, 3),
      Offset(picture.width / 3, picture.height / 2),
    );
    await host.done(tester);
    final crop = host.result!.edit.crop!;
    expect(crop.left, closeTo(300, 4));
    expect(crop.top, closeTo(300, 4));
    expect(crop.bottomRight, const Offset(900, 600));
    final image = (await tester.runAsync(
      () => readPicture(host.result!.file!.bytes),
    ))!;
    addTearDown(image.dispose);
    expect(Size(image.width.toDouble(), image.height.toDouble()), crop.size);
  });

  testWidgets('a side moves alone with free corners', (tester) async {
    final host = _Host();
    await host.open(tester);
    final picture = _picture(tester);
    await _drag(tester, picture.centerRight, Offset(-picture.width / 2, 40));
    await host.done(tester);
    final crop = host.result!.edit.crop!;
    expect(crop.right, closeTo(450, 4));
    expect(crop.topLeft, Offset.zero);
    expect(crop.bottom, 600);
  });

  testWidgets('a corner never goes past the other one or out of the picture', (
    tester,
  ) async {
    final host = _Host();
    await host.open(tester);
    final picture = _picture(tester);
    await _drag(tester, picture.topLeft, const Offset(900, 900));
    await _drag(tester, _picture(tester).center, const Offset(5, 5));
    await host.done(tester);
    final crop = host.result!.edit.crop!;
    expect(crop.width, greaterThanOrEqualTo(32));
    expect(crop.height, greaterThanOrEqualTo(32));
    expect(crop.right, lessThanOrEqualTo(900));
    expect(crop.bottom, lessThanOrEqualTo(600));
  });

  testWidgets('a fixed shape is kept by its corners, also once turned', (
    tester,
  ) async {
    final host = _Host();
    await host.open(tester);
    await _tap(tester, 'picture-shape-1:1');
    await _tap(tester, 'picture-shape-16:9');
    await _tap(tester, 'picture-rotate');
    // 16:9 turned to the side is 9:16.
    expect(
      tester.widget<PillChip>(_key('picture-shape-9:16')).selected,
      isTrue,
    );
    final frame = PicturePlace.fit(
      turns: 0,
      part: const Rect.fromLTWH(0, 0, 9, 16),
      area: tester.getRect(_canvas).deflate(24),
    ).rectToSurface(const Rect.fromLTWH(0, 0, 9, 16));
    await _drag(tester, frame.bottomRight, const Offset(-90, -10));
    await host.done(tester);
    final edit = host.result!.edit;
    expect(edit.turns, 1);
    expect(edit.crop!.width, lessThan(895));
    expect(edit.crop!.width / edit.crop!.height, closeTo(16 / 9, 0.01));
  });

  testWidgets('a finger moves and two fingers zoom the picture under the '
      'frame', (tester) async {
    final host = _Host();
    await host.open(tester);
    final center = tester.getCenter(_canvas);
    await _pinch(tester, center, 40, 80);
    await _drag(tester, center, const Offset(-2000, 0));
    await host.done(tester);
    final crop = host.result!.edit.crop!;
    expect(crop.width, closeTo(450, 3));
    expect(crop.height, closeTo(300, 3));
    expect(crop.right, 900, reason: 'the picture ends at the frame');
    expect(crop.center.dy, closeTo(300, 3));
  });

  testWidgets('the wheel zooms the crop', (tester) async {
    final host = _Host();
    await host.open(tester, size: const Size(1000, 800));
    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(_canvas));
    for (var i = 0; i < 5; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -50)));
    }
    await tester.pumpAndSettle();
    await host.done(tester);
    final crop = host.result!.edit.crop!;
    expect(crop.width, lessThan(800));
    expect(crop.width / crop.height, closeTo(1.5, 0.02));
    expect((crop.center - const Offset(450, 300)).distance, lessThan(3));
  });

  for (final kind in [
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.mouse,
  ]) {
    testWidgets('a line is drawn by ${kind.name} in its colour and width', (
      tester,
    ) async {
      final host = _Host();
      await host.open(tester);
      await _tap(tester, 'picture-tool-draw');
      await _tap(tester, 'picture-color-3');
      await _tap(tester, 'picture-width-2');
      final picture = _picture(tester);
      await _drag(
        tester,
        picture.topLeft + Offset(picture.width / 3, picture.height / 2),
        Offset(picture.width / 3, 0),
        kind: kind,
      );
      await host.done(tester);
      final line = host.result!.edit.lines.single;
      expect(line.points.first.dx, closeTo(300, 2));
      expect(line.points.last.dx, closeTo(600, 5));
      expect(line.points.last.dy, closeTo(300, 2));
      expect(line.color, const Color(0xFF0090FF));
      expect(line.width, closeTo(12 * 900 / picture.width, 0.01));
    });
  }

  testWidgets('two fingers zoom and move while drawing, and draw nothing', (
    tester,
  ) async {
    final host = _Host();
    await host.open(tester);
    await _tap(tester, 'picture-tool-draw');
    final center = tester.getCenter(_canvas);
    await _pinch(tester, center, 30, 90);
    expect(_enabled(tester, 'picture-undo'), isFalse);
    await _drag(tester, center, const Offset(60, 0));
    final scale = _picture(tester).width / 900 * 3;
    await host.done(tester);
    final line = host.result!.edit.lines.single;
    expect(line.points.first.dx, closeTo(450, 2));
    expect(line.points.last.dx, closeTo(450 + 60 / scale, 3));
    expect(line.width, closeTo(6 / scale, 0.01), reason: 'finer when near');
  });

  testWidgets('a line keeps its place when the picture is cropped and turned '
      'after it', (tester) async {
    final host = _Host();
    await host.open(tester);
    await _tap(tester, 'picture-tool-draw');
    await _drag(tester, tester.getCenter(_canvas), const Offset(30, 0));
    await _tap(tester, 'picture-tool-crop');
    await _tap(tester, 'picture-shape-1:1');
    await _tap(tester, 'picture-rotate');
    await host.done(tester);
    final edit = host.result!.edit;
    expect(edit.turns, 1);
    expect(edit.crop, const Rect.fromLTWH(150, 0, 600, 600));
    expect(
      (edit.lines.single.points.first - const Offset(450, 300)).distance,
      lessThan(2),
    );
  });

  testWidgets('undo, redo and Reset go across the tools', (tester) async {
    final host = _Host();
    await host.open(tester);
    for (final key in ['picture-undo', 'picture-redo', 'picture-reset']) {
      expect(_enabled(tester, key), isFalse, reason: key);
    }
    await _tap(tester, 'picture-rotate');
    await _tap(tester, 'picture-tool-draw');
    await _drag(tester, tester.getCenter(_canvas), const Offset(30, 0));
    await _tap(tester, 'picture-tool-crop');
    await _tap(tester, 'picture-shape-1:1');
    await _tap(tester, 'picture-undo');
    await _tap(tester, 'picture-undo');
    await _tap(tester, 'picture-redo');
    await _tap(tester, 'picture-reset');
    expect(_enabled(tester, 'picture-reset'), isFalse);
    // Reset is a step as well.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await host.done(tester);
    final edit = host.result!.edit;
    expect(edit.turns, 1);
    expect(edit.lines, hasLength(1));
    expect(edit.crop, isNull);
  });

  testWidgets('leaving asks only when something was changed', (tester) async {
    final host = _Host();
    await host.open(tester);
    await _tap(tester, 'picture-cancel');
    expect(host.closed, isTrue);
    expect(host.result, isNull);

    await host.open(tester);
    await _tap(tester, 'picture-rotate');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byKey(_editor), findsOneWidget);
    expect(_enabled(tester, 'picture-undo'), isTrue);
    await _tap(tester, 'picture-cancel');
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byKey(_editor), findsNothing);
    expect(host.closed, isTrue);
    expect(host.result, isNull);
  });

  testWidgets('"Done" without a step gives the picture back as it was', (
    tester,
  ) async {
    final host = _Host();
    await host.open(tester);
    await host.done(tester);
    expect(host.result, isNull, reason: 'nothing was done');

    await host.open(tester, edit: PictureEdit.none.turned());
    await _tap(tester, 'picture-reset');
    await host.done(tester);
    expect(host.result!.edit, PictureEdit.none);
    expect(host.result!.file, isNull);
  });

  testWidgets('the steps of before are still there', (tester) async {
    final host = _Host();
    final before = PictureEdit.none.turned().drawn(
      const PictureLine(
        points: [Offset(10, 10), Offset(90, 90)],
        color: Color(0xFFE5484D),
        width: 9,
      ),
    );
    await host.open(tester, edit: before);
    await _tap(tester, 'picture-rotate');
    await host.done(tester);
    expect(host.result!.edit, before.turned());
  });

  testWidgets('what is not a picture says so and can be left', (tester) async {
    final host = _Host();
    await host.open(tester, bytes: Uint8List.fromList([1, 2, 3]));
    expect(find.text('This image cannot be shown.'), findsOneWidget);
    expect(_enabled(tester, 'picture-done'), isFalse);
    await _tap(tester, 'picture-cancel');
    expect(host.closed, isTrue);
  });

  testWidgets('every control has a name and room for a finger', (tester) async {
    final handle = tester.ensureSemantics();
    final host = _Host();
    await host.open(tester);
    for (final tool in ['crop', 'draw']) {
      await _tap(tester, 'picture-tool-$tool');
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    }
    for (var i = 0; i < 6; i++) {
      expect(
        tester.getSize(_key('picture-color-$i')).shortestSide,
        greaterThanOrEqualTo(44),
      );
    }
    handle.dispose();
  });

  testWidgets('it fits low windows and large text', (tester) async {
    for (final (size, scale) in [
      (const Size(812, 375), 1.0),
      (const Size(667, 320), 1.0),
      (const Size(320, 568), 2.0),
      (const Size(375, 812), 2.0),
    ]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final host = _Host();
      await host.open(tester, size: size);
      await _tap(tester, 'picture-tool-draw');
      expect(tester.takeException(), isNull, reason: '$size $scale');
      expect(tester.getSize(_canvas).height, greaterThan(120));
      await _tap(tester, 'picture-cancel');
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('picture editor', () {
    for (final locale in const [Locale('en'), Locale('zh')]) {
      for (final brightness in Brightness.values) {
        for (final width in const [375.0, 700.0, 1000.0, 1300.0]) {
          final name =
              'picture_editor_${width.round()}_${brightness.name}'
              '${locale.languageCode == 'zh' ? '_zh' : ''}';
          testWidgets(name.replaceAll('_', ' '), tags: 'golden', (
            tester,
          ) async {
            await tester.runAsync(
              () => loadGoldenFonts(textFont: cjkGoldenFont),
            );
            final host = _Host();
            await host.open(
              tester,
              size: Size(width, goldenHeight(width)),
              locale: locale,
              brightness: brightness,
            );
            await _tap(tester, 'picture-shape-1:1');
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/${name}_crop.png'),
            );
            await _tap(tester, 'picture-tool-draw');
            final center = tester.getCenter(_canvas);
            await _drag(tester, center, const Offset(70, -50));
            await _tap(tester, 'picture-color-5');
            await _tap(tester, 'picture-width-2');
            await _drag(
              tester,
              center + const Offset(-80, 40),
              const Offset(120, 10),
            );
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/${name}_draw.png'),
            );
          });
        }
      }
    }
  });
}
