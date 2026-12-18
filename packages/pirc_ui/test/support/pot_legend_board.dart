import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Logical avatar diameters required by `plans/app-ui-f.md` §4 and
/// `docs/design/flutter-F.md` §9.
const potLegendSizes = <double>[20, 28, 32, 36, 48, 88];

/// Random-shape seeds whose vectors are pinned in `flutter-F.md` §2.4.
const potLegendRandomSeeds = <int>[1, 11, 48];

/// Fixed received reaction frame from `flutter-F.md` §9.
const potLegendReceivedFrame = Duration(milliseconds: 270);

const potLegendBoardKey = ValueKey<String>('pot-legend-board');

const _shapeNames = <String, String>{
  'blob': 'Blob',
  'circle': 'Circle',
  'round': 'Rounded square',
  'pill': 'Capsule',
  'cloud': 'Cloud',
  'flower': 'Flower',
  'scallop': 'Cookie',
  'star4': 'Four-point star',
  'hexagon': 'Hexagon',
  'triangle': 'Triangle',
  'drop': 'Drop',
  'tilt': 'Rhombus',
  'pot': 'Flower pot',
  'pudding': 'Pudding',
  'slime': 'Slime',
  'ghost': 'Ghost',
  'sprout': 'Sprout',
  'apple': 'Apple',
  'gummy': 'Gummy',
  'cat': 'Cat ears',
};

/// English display label for a generated shape id.
String potLegendShapeName(String id) => _shapeNames[id] ?? id;

/// Full `pirc` page board used as the golden surface. The board is wrapped
/// in a `RepaintBoundary` whose height is its content height, so golden files
/// have no dead space and every avatar keeps clear padding around its paint.
Widget potLegendBoard({
  required Brightness brightness,
  required double width,
  required String title,
  String? subtitle,
  required Widget Function(BuildContext context) builder,
}) {
  final theme = PircTheme.of(brightness);
  final colors = PircColorTokens(PircTheme.colors(brightness));
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: Scaffold(
      backgroundColor: colors['surface.page'],
      body: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: potLegendBoardKey,
          child: ColoredBox(
            color: colors['surface.page'],
            child: SizedBox(
              width: width,
              child: Theme(
                data: theme,
                child: Builder(
                  builder: (context) => DefaultTextStyle(
                    style: Theme.of(context).textTheme.bodyMedium!,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(color: colors['text.primary']),
                          ),
                          if (subtitle != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                subtitle,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      fontSize: 12,
                                      height: 1.35,
                                      color: colors['text.secondary'],
                                    ),
                              ),
                            ),
                          const SizedBox(height: 12),
                          builder(context),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Caption style used by the compact legend boards.
Widget potLegendCaption(
  BuildContext context,
  String text, {
  Color? color,
  TextAlign textAlign = TextAlign.center,
}) {
  final colors = PircColorTokens.of(context);
  return Text(
    text,
    textAlign: textAlign,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: 11,
      height: 1.25,
      color: color ?? colors['text.secondary'],
    ),
  );
}

/// Small section label and optional note inside a board.
Widget potLegendSection(
  BuildContext context, {
  required String title,
  String? note,
  required Widget child,
}) {
  final colors = PircColorTokens.of(context);
  return Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: colors['text.secondary']),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              note,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11.5,
                height: 1.3,
                color: colors['text.muted'],
              ),
            ),
          ),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}

/// A subtle grouped pirc surface used to check rings and outlines on a real
/// non-page background.
Widget potLegendPanel(
  BuildContext context, {
  required Widget child,
  String colorToken = 'surface.sidebar',
  EdgeInsets padding = const EdgeInsets.all(12),
}) {
  final colors = PircColorTokens.of(context);
  return DecoratedBox(
    decoration: BoxDecoration(
      color: colors[colorToken],
      borderRadius: BorderRadius.circular(PircRadius.md),
    ),
    child: Padding(padding: padding, child: child),
  );
}

/// One fixed-width labelled cell with a centered stage.
Widget potLegendCell(
  BuildContext context, {
  required String label,
  required Widget avatar,
  double width = 96,
  double stageHeight = 96,
  Color? labelColor,
}) => SizedBox(
  width: width,
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        height: stageHeight,
        child: Center(child: avatar),
      ),
      const SizedBox(height: 4),
      potLegendCaption(context, label, color: labelColor),
    ],
  ),
);

/// Deterministic row-major grid that keeps its column count at every width.
Widget potLegendGrid({
  required int columns,
  required List<Widget> children,
  double spacing = 8,
  double runSpacing = 10,
}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (var start = 0; start < children.length; start += columns)
      Padding(
        padding: EdgeInsets.only(
          bottom: start + columns < children.length ? runSpacing : 0,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (
              var index = start;
              index < start + columns && index < children.length;
              index++
            ) ...[if (index > start) SizedBox(width: spacing), children[index]],
          ],
        ),
      ),
  ],
);

/// Test entry point for the not-yet-exported `PircPotAvatar` API. Static
/// legends opt into `animate: false` and `naturalIdle: false` so they are
/// deterministic; motion and special-part boards pass their own values.
Widget potLegendAvatar({
  Key? key,
  required String name,
  String statusLabel = 'Idle',
  required Color color,
  required double diameter,
  PotSurface surface = PotSurface.dm,
  String shapeId = 'blob',
  int seed = 1,
  int? phaseSeed,
  PotMode mode = PotMode.creature,
  PotPresentation presentation = const PotPresentation(animate: false),
  bool naturalIdle = false,
  Color? background,
  bool ring = false,
  ImageProvider? image,
  bool showInitial = true,
  bool excludeSemantics = false,
}) => PircPotAvatar(
  key: key,
  name: name,
  statusLabel: statusLabel,
  color: color,
  diameter: diameter,
  surface: surface,
  shapeId: shapeId,
  seed: seed,
  phaseSeed: phaseSeed,
  mode: mode,
  presentation: presentation,
  naturalIdle: naturalIdle,
  background: background,
  ring: ring,
  image: image,
  showInitial: showInitial,
  excludeSemantics: excludeSemantics,
);

/// Small deterministic image used by the image appearance mode: a warm sky,
/// a coral sun and two green hills. It is produced synchronously so golden
/// tests never depend on file I/O or decode timing.
class PotLegendImageProvider extends ImageProvider<PotLegendImageProvider> {
  const PotLegendImageProvider();

  static ui.Image? _cached;

  @override
  Future<PotLegendImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<PotLegendImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    PotLegendImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture<ImageInfo>(ImageInfo(image: _image())),
  );

  static ui.Image _image() {
    final cached = _cached;
    if (cached != null) return cached;
    const size = 64.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, size, size),
      Paint()..color = const Color(0xFFF3DDA8),
    );
    canvas.drawCircle(
      const Offset(43, 23),
      13,
      Paint()..color = const Color(0xFFE58A5E),
    );
    final backHill = Path()
      ..moveTo(0, 47)
      ..quadraticBezierTo(17, 31, 33, 45)
      ..quadraticBezierTo(50, 56, 64, 40)
      ..lineTo(64, 64)
      ..lineTo(0, 64)
      ..close();
    canvas.drawPath(backHill, Paint()..color = const Color(0xFF7FA88A));
    final frontHill = Path()
      ..moveTo(0, 55)
      ..quadraticBezierTo(22, 42, 42, 54)
      ..quadraticBezierTo(54, 62, 64, 51)
      ..lineTo(64, 64)
      ..lineTo(0, 64)
      ..close();
    canvas.drawPath(frontHill, Paint()..color = const Color(0xFF4F7A63));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(64, 64);
    picture.dispose();
    return _cached = image;
  }

  @override
  bool operator ==(Object other) => other is PotLegendImageProvider;

  @override
  int get hashCode => runtimeType.hashCode;
}

void potLegendSetUpView(WidgetTester tester, Size logicalSize) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = logicalSize * 2;
  addTearDown(tester.view.reset);
}

Future<void> pumpPotLegendBoard(
  WidgetTester tester, {
  required Size size,
  required Widget board,
}) async {
  potLegendSetUpView(tester, size);
  await tester.pumpWidget(board);
  await tester.pump();
}

/// Pumps a sequence of timed presentation changes with fixed `pump` durations,
/// never `pumpAndSettle`, so animation frames are exact and deterministic.
Future<void> pumpPotLegendTimeline(
  WidgetTester tester, {
  required Size size,
  required Widget Function() build,
  required List<(Duration, VoidCallback)> events,
}) async {
  potLegendSetUpView(tester, size);
  await tester.pumpWidget(build());
  await tester.pump();
  var now = Duration.zero;
  for (final (at, apply) in events) {
    assert(!at.isNegative && at >= now);
    if (at > now) {
      await tester.pump(at - now);
      now = at;
    }
    apply();
    await tester.pumpWidget(build());
  }
}

/// Fails on layout/overflow errors and ensures every avatar's own box stays
/// clear of the capture edge, so clipping is visible in review rather than at
/// the image border.
void expectPotLegendClean(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  final board = tester.getRect(find.byKey(potLegendBoardKey));
  expect(board.width, greaterThan(0));
  expect(board.height, greaterThan(0));
  final avatars = find.byType(PircPotAvatar);
  for (var index = 0; index < avatars.evaluate().length; index++) {
    final rect = tester.getRect(avatars.at(index));
    expect(rect.left, greaterThanOrEqualTo(board.left + 8));
    expect(rect.top, greaterThanOrEqualTo(board.top + 8));
    expect(rect.right, lessThanOrEqualTo(board.right - 8));
    expect(rect.bottom, lessThanOrEqualTo(board.bottom - 8));
  }
}

Future<void> expectPotLegendGolden(WidgetTester tester, String name) async {
  expectPotLegendClean(tester);
  await expectLater(
    find.byKey(potLegendBoardKey),
    matchesGoldenFile('goldens/$name.png'),
  );
}
