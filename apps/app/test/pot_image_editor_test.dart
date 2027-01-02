import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/pot_image_crop.dart';
import 'package:pirc_app/src/chat/pot_image_editor.dart';
import 'package:pirc_app/src/connection/data.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    this.original,
    this.initial,
    this.resultOnly = false,
  });

  final Uint8List? original;
  final PotImageAppearance? initial;
  final bool resultOnly;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool completed = false;
  PotImageEdit? result;
  Object? error;

  Future<void> open() async {
    try {
      final value = await editPotImage(
        context,
        original: widget.original,
        initial: widget.initial,
        resultOnly: widget.resultOnly,
      );
      if (mounted) {
        setState(() {
          result = value;
          completed = true;
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          this.error = error;
          completed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: const ValueKey('host-open'),
          onPressed: open,
          child: const Text('open'),
        ),
      ),
    );
  }
}

Future<Uint8List> _makePng(
  int width,
  int height,
  void Function(Canvas canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  draw(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return Uint8List.fromList(data!.buffer.asUint8List());
}

void _quadrants(Canvas canvas) {
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 20, 20),
    Paint()..color = const Color(0xFFFF0000),
  );
  canvas.drawRect(
    const Rect.fromLTWH(20, 0, 20, 20),
    Paint()..color = const Color(0xFF00FF00),
  );
  canvas.drawRect(
    const Rect.fromLTWH(0, 20, 20, 20),
    Paint()..color = const Color(0xFF0000FF),
  );
  canvas.drawRect(
    const Rect.fromLTWH(20, 0, 20, 20),
    Paint()..color = const Color(0xFF00FF00),
  );
  canvas.drawRect(
    const Rect.fromLTWH(20, 20, 20, 20),
    Paint()..color = const Color(0xFFFFFF00),
  );
}

FilePick _pick(Uint8List bytes, {String name = 'picture.png'}) => FilePick(
  files: [PickedFile(name: name, mimeType: 'image/png', bytes: bytes)],
);

Future<({ProviderContainer container, GlobalKey<_HostState> host})> _pump(
  WidgetTester tester, {
  FakeFilesPlatform? files,
  Uint8List? original,
  PotImageAppearance? initial,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  Size size = const Size(390, 844),
  bool resultOnly = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final filePlatform = files ?? FakeFilesPlatform();
  final container = ProviderContainer(
    overrides: [
      filesPlatformProvider.overrideWithValue(filePlatform),
      apiProvider.overrideWith(
        (ref) => throw StateError('The image editor must not use the Gateway'),
      ),
    ],
  );
  addTearDown(container.dispose);
  final host = GlobalKey<_HostState>();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: PircTheme.of(brightness),
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: _Host(
          key: host,
          original: original,
          initial: initial,
          resultOnly: resultOnly,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container: container, host: host);
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready, {
  int steps = 120,
}) async {
  for (var i = 0; i < steps && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Future<void> _settleImages(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump();
}

Future<void> _openEditor(
  WidgetTester tester,
  GlobalKey<_HostState> host, {
  bool expectRoute = true,
}) async {
  await tester.tap(find.byKey(const ValueKey('host-open')));
  await tester.pump();
  await _pumpUntil(
    tester,
    () =>
        host.currentState?.completed == true ||
        find.byKey(const ValueKey('pot-crop-screen')).evaluate().isNotEmpty ||
        find.byKey(const ValueKey('pot-crop-error')).evaluate().isNotEmpty,
  );
  if (expectRoute) {
    expect(find.byKey(const ValueKey('pot-crop-screen')), findsOneWidget);
    await _settleImages(tester);
  }
}

Future<void> _tapAndWait(
  WidgetTester tester,
  Finder finder,
  GlobalKey<_HostState> host,
) async {
  await tester.tap(finder);
  await tester.pump();
  await _pumpUntil(tester, () => host.currentState?.completed == true);
}

Future<void> _closeError(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('pot-crop-error-close')));
  await tester.pumpAndSettle();
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

void main() {
  testWidgets('a short landscape window keeps crop and controls reachable', (
    tester,
  ) async {
    final image = await tester.runAsync(() => _makePng(40, 40, _quadrants));
    final (:host, container: _) = await _pump(
      tester,
      original: image!,
      size: const Size(812, 375),
    );
    await _openEditor(tester, host);
    expect(
      find.byKey(const ValueKey('pot-crop-area')).hitTestable(),
      findsOneWidget,
    );
    final reset = find.byKey(const ValueKey('pot-crop-reset'));
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    expect(reset.hitTestable(), findsOneWidget);
    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-cancel')),
      host,
    );
    expect(host.currentState!.result, isNull);
  });
  testWidgets('a cancelled pick returns null without opening the editor', (
    tester,
  ) async {
    final files = FakeFilesPlatform(picks: [FilePick.empty]);
    final (:host, container: _) = await _pump(tester, files: files);
    await _openEditor(tester, host, expectRoute: false);
    await _pumpUntil(tester, () => host.currentState?.completed == true);
    expect(host.currentState?.result, isNull);
    expect(host.currentState?.error, isNull);
    expect(find.byKey(const ValueKey('pot-crop-screen')), findsNothing);
    final (multiple, mimeTypes, maxBytes) = files.pickCalls.single;
    expect(multiple, isFalse);
    expect(mimeTypes, ['image/png', 'image/jpeg', 'image/webp']);
    expect(maxBytes, potImageMaxBytes);
  });

  testWidgets('a picture of which only the result is sent may be larger', (
    tester,
  ) async {
    // More pixels a side than a pot's original may have.
    final bytes = (await tester.runAsync(
      () => _makePng(
        potImageMaxSide + 104,
        42,
        (canvas) => canvas.drawPaint(Paint()..color = const Color(0xFF336699)),
      ),
    ))!;
    final refused = FakeFilesPlatform(picks: [_pick(bytes)]);
    final pot = await _pump(tester, files: refused);
    await _openEditor(tester, pot.host, expectRoute: false);
    await _pumpUntil(
      tester,
      () => find.text('This picture is too large.').evaluate().isNotEmpty,
    );
    expect(refused.pickCalls.single.$3, potImageMaxBytes);
    await _closeError(tester);

    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(
      tester,
      files: files,
      resultOnly: true,
    );
    await _openEditor(tester, host);
    expect(files.pickCalls.single.$3, FilesPlatform.maxPickBytes);
    // No pot's badge on the previews.
    for (final preview in tester.widgetList<PircPotAvatar>(
      find.byType(PircPotAvatar),
    )) {
      expect(preview.presentation.badge, isNull);
    }
    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-done')),
      host,
    );
    final result = host.currentState!.result!;
    final size = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(result.thumbnail);
      final image = (await codec.getNextFrame()).image;
      return (image.width, image.height);
    });
    expect(size, (potImageThumbnailSize, potImageThumbnailSize));
  });

  testWidgets('a new picture is edited locally and returned on Done', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () => _makePng(40, 20, (canvas) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 40, 20),
          Paint()..color = const Color(0xFF336699),
        );
      }),
    ))!;
    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(tester, files: files);
    await _openEditor(tester, host);

    expect(find.text('Adjust image'), findsOneWidget);
    expect(find.byTooltip('Cancel'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Zoom'), findsOneWidget);
    expect(find.text('Brightness'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);
    expect(find.text('Change image'), findsOneWidget);
    expect(find.text('Drag to move · Pinch or scroll to zoom'), findsOneWidget);

    final area = tester.getRect(find.byKey(const ValueKey('pot-crop-area')));
    expect(area.width, 390);
    expect(area.height, 360);

    final zoom = tester.widget<Slider>(
      find.byKey(const ValueKey('pot-crop-zoom')),
    );
    expect(zoom.value, closeTo(potCropDefaultScale, 1e-9));
    expect(zoom.min, potCropMinScale);
    expect(zoom.max, potCropMaxScale);
    final brightness = tester.widget<Slider>(
      find.byKey(const ValueKey('pot-crop-brightness')),
    );
    expect(brightness.value, 0);
    expect(brightness.min, potCropMinBrightness);
    expect(brightness.max, potCropMaxBrightness);
    expect(find.text('1.4×'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);

    expect(find.byKey(const ValueKey('pot-crop-preview-88')), findsOneWidget);
    expect(find.byKey(const ValueKey('pot-crop-preview-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('pot-crop-preview-28')), findsOneWidget);
    expect(find.byKey(const ValueKey('pot-crop-preview-dark')), findsOneWidget);
    expect(find.text('88'), findsOneWidget);
    expect(find.text('48 · List'), findsOneWidget);
    expect(find.text('28'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
    final previews = tester
        .widgetList<PircPotAvatar>(
          find.byWidgetPredicate(
            (widget) =>
                widget is PircPotAvatar &&
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'pot-crop-preview-',
                ),
          ),
        )
        .toList();
    expect(
      [for (final preview in previews) preview.diameter],
      [88, 48, 28, 48],
    );
    for (final preview in previews) {
      expect(preview.mode, PotMode.image);
      expect(preview.shapeId, 'circle');
      expect(preview.surface, PotSurface.profile);
      expect(preview.presentation.animate, isFalse);
      expect(preview.excludeSemantics, isTrue);
    }
    expect(previews[1].presentation.badge, PotBadge.typing);
    expect(previews[3].presentation.badge, PotBadge.typing);
    expect(previews[0].presentation.badge, isNull);
    expect(previews[2].presentation.badge, isNull);
    expect(
      previews[3].background,
      PircTheme.colors(Brightness.dark)['surface.page'],
    );
    expect(
      previews[0].background,
      PircTheme.colors(Brightness.light)['surface.page'],
    );

    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-done')),
      host,
    );
    final edit = host.currentState!.result;
    expect(host.currentState!.error, isNull);
    expect(edit, isNotNull);
    expect(edit!.original, bytes);
    expect(edit.contentType, 'image/png');
    expect(edit.thumbnail.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(edit.thumbnail.length, lessThanOrEqualTo(2 * 1024 * 1024));
    final thumbnail = (await tester.runAsync(() => _decode(edit.thumbnail)))!;
    expect((thumbnail.width, thumbnail.height), (512, 512));
    thumbnail.dispose();
    expect(edit.composition.original, '');
    expect(edit.composition.thumbnail, '');
    expect(edit.composition.centerX, closeTo(0.5, 1e-9));
    expect(edit.composition.centerY, closeTo(0.5, 1e-9));
    expect(edit.composition.scale, closeTo(potCropDefaultScale, 1e-9));
    expect(edit.composition.brightness, 0);
    expect(files.pickCalls, hasLength(1));
    expect(find.byKey(const ValueKey('pot-crop-screen')), findsNothing);
  });

  testWidgets('adjusting an existing picture keeps its image IDs', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () => _makePng(40, 40, (canvas) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 40, 40),
          Paint()..color = const Color(0xFF884422),
        );
      }),
    ))!;
    final initial = const PotImageAppearance(
      original: 'orig-1',
      thumbnail: 'thumb-1',
      centerX: 0.5,
      centerY: 0.5,
      scale: 2,
      brightness: -10,
    );
    final files = FakeFilesPlatform();
    final (:host, container: _) = await _pump(
      tester,
      files: files,
      original: bytes,
      initial: initial,
    );
    await _openEditor(tester, host);
    expect(files.pickCalls, isEmpty);
    expect(
      tester.widget<Slider>(find.byKey(const ValueKey('pot-crop-zoom'))).value,
      closeTo(2, 1e-9),
    );
    expect(
      tester
          .widget<Slider>(find.byKey(const ValueKey('pot-crop-brightness')))
          .value,
      -10,
    );
    expect(find.text('2.0×'), findsOneWidget);
    expect(find.text('-10'), findsOneWidget);

    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-done')),
      host,
    );
    final edit = host.currentState!.result!;
    expect(edit.composition.original, 'orig-1');
    expect(edit.composition.thumbnail, 'thumb-1');
    expect(edit.composition.centerX, closeTo(0.5, 1e-9));
    expect(edit.composition.centerY, closeTo(0.5, 1e-9));
    expect(edit.composition.scale, 2);
    expect(edit.composition.brightness, -10);
    expect(edit.original, bytes);
  });

  testWidgets('an initial composition is clamped to cover the mask', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () => _makePng(40, 20, (canvas) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 40, 20),
          Paint()..color = const Color(0xFF224466),
        );
      }),
    ))!;
    final files = FakeFilesPlatform();
    final (:host, container: _) = await _pump(
      tester,
      files: files,
      original: bytes,
      initial: const PotImageAppearance(
        original: 'orig-1',
        thumbnail: 'thumb-1',
        centerX: 0,
        centerY: 0,
        scale: 1,
        brightness: 60,
      ),
    );
    await _openEditor(tester, host);
    expect(
      tester
          .widget<Slider>(find.byKey(const ValueKey('pot-crop-brightness')))
          .value,
      50,
    );
    expect(find.text('+50'), findsOneWidget);
    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-done')),
      host,
    );
    final edit = host.currentState!.result!;
    expect(edit.composition.original, 'orig-1');
    expect(edit.composition.thumbnail, 'thumb-1');
    expect(edit.composition.centerX, closeTo(0.25, 1e-9));
    expect(edit.composition.centerY, closeTo(0.5, 1e-9));
    expect(edit.composition.scale, 1);
    expect(edit.composition.brightness, 50);
  });

  testWidgets('zoom and brightness are live and reset', (tester) async {
    final bytes = (await tester.runAsync(() => _makePng(40, 40, _quadrants)))!;
    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(tester, files: files);
    await _openEditor(tester, host);

    final zoomFinder = find.byKey(const ValueKey('pot-crop-zoom'));
    final brightnessFinder = find.byKey(const ValueKey('pot-crop-brightness'));
    tester.widget<Slider>(zoomFinder).onChanged!(2.0);
    await tester.pump();
    expect(find.text('2.0×'), findsOneWidget);
    expect(tester.widget<Slider>(zoomFinder).value, 2);

    tester.widget<Slider>(brightnessFinder).onChanged!(22);
    await tester.pump();
    expect(find.text('+22'), findsOneWidget);
    expect(tester.widget<Slider>(brightnessFinder).value, 22);

    tester.widget<Slider>(brightnessFinder).onChanged!(-13);
    await tester.pump();
    expect(find.text('-13'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pot-crop-reset')));
    await tester.pump();
    expect(tester.widget<Slider>(zoomFinder).value, potCropDefaultScale);
    expect(tester.widget<Slider>(brightnessFinder).value, 0);
    expect(find.text('1.4×'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(
      tester
          .widget<PircPotAvatar>(
            find.byKey(const ValueKey('pot-crop-preview-88-avatar')),
          )
          .shapeId,
      'circle',
    );

    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-done')),
      host,
    );
    final edit = host.currentState!.result!;
    expect(edit.composition.original, '');
    expect(edit.composition.scale, closeTo(potCropDefaultScale, 1e-9));
    expect(edit.composition.brightness, 0);
  });

  testWidgets('dragging moves the picture, shows the drag hint and clamps', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () => _makePng(40, 20, (canvas) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 40, 20),
          Paint()..color = const Color(0xFF224466),
        );
      }),
    ))!;
    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(tester, files: files);
    await _openEditor(tester, host);

    final zoomFinder = find.byKey(const ValueKey('pot-crop-zoom'));
    tester.widget<Slider>(zoomFinder).onChanged!(2.0);
    await tester.pump();

    final area = tester.getRect(find.byKey(const ValueKey('pot-crop-area')));
    final center = area.topLeft + const Offset(195, 180);
    final gesture = await tester.startGesture(center);
    await tester.pump();
    expect(find.text('Release to place'), findsOneWidget);
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(find.text('Release to place'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(find.text('Drag to move · Pinch or scroll to zoom'), findsOneWidget);

    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-done')),
      host,
    );
    final edit = host.currentState!.result!;
    expect(edit.composition.scale, 2);
    expect(edit.composition.centerX, greaterThan(0.5));
    expect(edit.composition.centerY, closeTo(0.5, 1e-9));
  });

  testWidgets('pinch, scroll wheel and reset compose the picture', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(() => _makePng(40, 40, _quadrants)))!;
    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(tester, files: files);
    await _openEditor(tester, host);

    final zoomFinder = find.byKey(const ValueKey('pot-crop-zoom'));
    final area = tester.getRect(find.byKey(const ValueKey('pot-crop-area')));
    final center = area.topLeft + const Offset(195, 180);
    final first = await tester.startGesture(
      center - const Offset(20, 0),
      pointer: 1,
    );
    final second = await tester.startGesture(
      center + const Offset(20, 0),
      pointer: 2,
    );
    await tester.pump();
    await first.moveTo(center - const Offset(60, 0));
    await second.moveTo(center + const Offset(60, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();
    expect(tester.widget<Slider>(zoomFinder).value, greaterThan(1.35));

    await tester.tap(find.byKey(const ValueKey('pot-crop-reset')));
    await tester.pump();
    final beforeWheel = tester.widget<Slider>(zoomFinder).value;
    await tester.sendEventToBinding(
      PointerScrollEvent(position: center, scrollDelta: const Offset(0, -1)),
    );
    await tester.pump();
    expect(
      tester.widget<Slider>(zoomFinder).value,
      closeTo(beforeWheel * potCropWheelStep, 1e-6),
    );
  });

  testWidgets('change image cancels safely, swaps the source and clears IDs', (
    tester,
  ) async {
    final firstBytes = (await tester.runAsync(
      () => _makePng(40, 40, _quadrants),
    ))!;
    final secondBytes = (await tester.runAsync(
      () => _makePng(20, 20, (canvas) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 20, 20),
          Paint()..color = const Color(0xFF00AA00),
        );
      }),
    ))!;
    final files = FakeFilesPlatform(
      picks: [
        FilePick.empty,
        _pick(secondBytes, name: 'second.png'),
      ],
    );
    final initial = const PotImageAppearance(
      original: 'orig-1',
      thumbnail: 'thumb-1',
      scale: 2,
      brightness: 20,
    );
    final (:host, container: _) = await _pump(
      tester,
      files: files,
      original: firstBytes,
      initial: initial,
    );
    await _openEditor(tester, host);

    await tester.tap(find.byKey(const ValueKey('pot-crop-change')));
    await tester.pump();
    await _settleImages(tester);
    expect(find.byKey(const ValueKey('pot-crop-screen')), findsOneWidget);
    expect(
      tester.widget<Slider>(find.byKey(const ValueKey('pot-crop-zoom'))).value,
      2,
    );

    await tester.tap(find.byKey(const ValueKey('pot-crop-change')));
    await tester.pump();
    await _settleImages(tester);
    expect(find.byKey(const ValueKey('pot-crop-screen')), findsOneWidget);
    expect(
      tester.widget<Slider>(find.byKey(const ValueKey('pot-crop-zoom'))).value,
      closeTo(potCropDefaultScale, 1e-9),
    );
    expect(
      tester
          .widget<Slider>(find.byKey(const ValueKey('pot-crop-brightness')))
          .value,
      0,
    );

    await _tapAndWait(
      tester,
      find.byKey(const ValueKey('pot-crop-done')),
      host,
    );
    final edit = host.currentState!.result!;
    expect(edit.original, secondBytes);
    expect(edit.contentType, 'image/png');
    expect(edit.composition.original, '');
    expect(edit.composition.thumbnail, '');
    expect(edit.composition.scale, closeTo(potCropDefaultScale, 1e-9));
    expect(edit.composition.brightness, 0);
    expect(files.pickCalls, hasLength(2));
  });

  testWidgets('cancel leaves without a result', (tester) async {
    final bytes = (await tester.runAsync(() => _makePng(40, 40, _quadrants)))!;
    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(tester, files: files);
    await _openEditor(tester, host);
    await tester.tap(find.byKey(const ValueKey('pot-crop-cancel')));
    await tester.pump();
    await _pumpUntil(tester, () => host.currentState?.completed == true);
    expect(host.currentState!.result, isNull);
    expect(host.currentState!.error, isNull);
    expect(find.byKey(const ValueKey('pot-crop-screen')), findsNothing);
  });

  testWidgets('picker and picture failures show a pirc sheet and return null', (
    tester,
  ) async {
    Future<void> expectFailure(
      FakeFilesPlatform files,
      String message, {
      Uint8List? original,
    }) async {
      final (:host, container: _) = await _pump(
        tester,
        files: files,
        original: original,
      );
      await tester.tap(find.byKey(const ValueKey('host-open')));
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            find.byKey(const ValueKey('pot-crop-error')).evaluate().isNotEmpty,
      );
      expect(find.text('Could not use this picture'), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(find.byKey(const ValueKey('pot-crop-screen')), findsNothing);
      await _closeError(tester);
      await _pumpUntil(tester, () => host.currentState?.completed == true);
      expect(host.currentState!.result, isNull);
      expect(host.currentState!.error, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    final unavailable = FakeFilesPlatform(
      picks: [const FilesFailure(FilesError.unavailable)],
    );
    await expectFailure(unavailable, 'The file picker could not open.');

    final busy = FakeFilesPlatform(
      picks: [const FilesFailure(FilesError.busy)],
    );
    final (:host, container: _) = await _pump(tester, files: busy);
    await _openEditor(tester, host, expectRoute: false);
    await _pumpUntil(tester, () => host.currentState?.completed == true);
    expect(host.currentState!.result, isNull);
    expect(host.currentState!.error, isNull);
    expect(find.byKey(const ValueKey('pot-crop-error')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    final tooLargePick = FakeFilesPlatform(
      picks: [
        const FilePick(
          refused: [RefusedFile('huge.png', RefusedFile.tooLarge)],
        ),
      ],
    );
    await expectFailure(tooLargePick, 'This picture is too large.');

    final unsupported = FakeFilesPlatform(
      picks: [
        _pick(Uint8List.fromList([1, 2, 3, 4])),
      ],
    );
    await expectFailure(unsupported, 'Choose a PNG, JPEG or WebP picture.');

    final corrupt = FakeFilesPlatform(
      picks: [
        _pick(
          Uint8List.fromList([
            0x89,
            0x50,
            0x4e,
            0x47,
            0x0d,
            0x0a,
            0x1a,
            0x0a,
            1,
            2,
            3,
          ]),
        ),
      ],
    );
    await expectFailure(corrupt, 'This picture could not be read.');

    final tooWide = (await tester.runAsync(
      () => _makePng(4097, 1, (canvas) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 4097, 1),
          Paint()..color = const Color(0xFF224466),
        );
      }),
    ))!;
    await expectFailure(
      FakeFilesPlatform(picks: [_pick(tooWide)]),
      'This picture is too large.',
    );

    final overBytes = Uint8List(potImageMaxBytes + 1);
    overBytes.setAll(0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    await expectFailure(
      FakeFilesPlatform(picks: [_pick(overBytes)]),
      'This picture is too large.',
    );

    await expectFailure(
      FakeFilesPlatform(),
      'Choose a PNG, JPEG or WebP picture.',
      original: Uint8List.fromList([9, 8, 7]),
    );
  });

  testWidgets('a failed change image keeps the editor open', (tester) async {
    final bytes = (await tester.runAsync(() => _makePng(40, 40, _quadrants)))!;
    final files = FakeFilesPlatform(
      picks: [
        _pick(bytes),
        _pick(Uint8List.fromList([1, 2, 3])),
      ],
    );
    final (:host, container: _) = await _pump(tester, files: files);
    await _openEditor(tester, host);
    await tester.tap(find.byKey(const ValueKey('pot-crop-change')));
    await tester.pump();
    await _pumpUntil(
      tester,
      () => find.byKey(const ValueKey('pot-crop-error')).evaluate().isNotEmpty,
    );
    expect(find.text('Choose a PNG, JPEG or WebP picture.'), findsOneWidget);
    await _closeError(tester);
    await _settleImages(tester);
    expect(find.byKey(const ValueKey('pot-crop-screen')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pot-crop-cancel')));
    await tester.pump();
    await _pumpUntil(tester, () => host.currentState?.completed == true);
    expect(host.currentState!.result, isNull);
    expect(host.currentState!.error, isNull);
  });

  testWidgets('the editor is localized in Traditional Chinese', (tester) async {
    final bytes = (await tester.runAsync(() => _makePng(40, 40, _quadrants)))!;
    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(
      tester,
      files: files,
      locale: const Locale('zh', 'TW'),
    );
    await _openEditor(tester, host);
    expect(find.text('調整圖片'), findsOneWidget);
    expect(find.byTooltip('取消'), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);
    expect(find.text('縮放'), findsOneWidget);
    expect(find.text('亮度'), findsOneWidget);
    expect(find.text('預覽'), findsOneWidget);
    expect(find.text('重設'), findsOneWidget);
    expect(find.text('換一張圖片'), findsOneWidget);
    expect(find.text('48 · 列表'), findsOneWidget);
    expect(find.text('深色'), findsOneWidget);
    expect(find.text('拖曳移動 · 雙指或滾輪縮放'), findsOneWidget);
    final context = tester.element(
      find.byKey(const ValueKey('pot-crop-screen')),
    );
    final l10n = AppLocalizations.of(context);
    expect(l10n.potCropPictureUnsupported, '請選擇 PNG、JPEG 或 WebP 圖片。');
    expect(l10n.potCropErrorTitle, '無法使用這張圖片');
  });

  testWidgets('the editor fits a 375 phone in dark mode without overflow', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(() => _makePng(40, 40, _quadrants)))!;
    final files = FakeFilesPlatform(picks: [_pick(bytes)]);
    final (:host, container: _) = await _pump(
      tester,
      files: files,
      brightness: Brightness.dark,
      size: const Size(375, 812),
    );
    await _openEditor(tester, host);
    expect(tester.takeException(), isNull);
    final scaffold = tester.widget<Scaffold>(
      find.byKey(const ValueKey('pot-crop-screen')),
    );
    expect(
      scaffold.backgroundColor,
      PircTheme.colors(Brightness.dark)['surface.page'],
    );
    expect(find.byKey(const ValueKey('pot-crop-preview-dark')), findsOneWidget);
  });
}
