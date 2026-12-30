@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/pot_legend_board.dart';

const _shapeLabelWidth = 118.0;
const _shapeStageHeight = 88.0;
const _shapeCellExtra = 20.0;
const _shapeBoardWidth = 530.0;

const _specialPaletteIndex = <String, int>{
  'pot': 3,
  'pudding': 4,
  'slime': 1,
  'ghost': 0,
  'sprout': 1,
  'apple': 2,
  'gummy': 2,
  'cat': 3,
};

const _expressionSpecs = <String, (String, int)>{
  'question': ('blob', 0),
  'puzzled': ('sprout', 1),
  'hollow': ('slime', 1),
  'soft': ('cat', 2),
  'exclaim': ('round', 2),
  'dizzy': ('cloud', 3),
  'bean': ('blob', 4),
  'happy': ('flower', 6),
  'wink': ('drop', 1),
  'heart': ('blob', 2),
  'star': ('hexagon', 0),
  'sleep': ('pill', 5),
  'strain': ('scallop', 4),
  'sweat': ('round', 1),
  'meh': ('tilt', 3),
};

String _golden(String name, Brightness brightness) =>
    'pot_${name}_${brightness.name}';

String _hex(Color color) => color
    .toARGB32()
    .toRadixString(16)
    .padLeft(8, '0')
    .substring(2)
    .toUpperCase();

class _ShapeRow {
  const _ShapeRow({
    required this.id,
    required this.label,
    required this.color,
    this.seed = 1,
  });

  final String id;
  final String label;
  final Color color;
  final int seed;
}

Widget _shapeRowWidget(
  BuildContext context,
  _ShapeRow row, {
  required PotSurface surface,
}) {
  final theme = Theme.of(context);
  final colors = PircColorTokens.of(context);
  return Row(
    children: [
      SizedBox(
        width: _shapeLabelWidth,
        height: _shapeStageHeight,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              row.label,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: colors['text.primary'],
              ),
            ),
            potLegendCaption(context, row.id, textAlign: TextAlign.start),
          ],
        ),
      ),
      for (final size in potLegendSizes)
        SizedBox(
          width: size + _shapeCellExtra,
          height: _shapeStageHeight,
          child: Center(
            child: potLegendAvatar(
              name: row.id == 'random' ? 'Random' : potLegendShapeName(row.id),
              statusLabel: 'Idle',
              color: row.color,
              diameter: size,
              surface: surface,
              shapeId: row.id,
              seed: row.seed,
              presentation: const PotPresentation(animate: false),
              naturalIdle: false,
              phaseSeed: 0,
            ),
          ),
        ),
    ],
  );
}

/// One compact board keeps the full G2 matrix: 20 generated shapes plus the
/// three pinned random seeds, each across all six sizes.
Widget _shapesBoard(Brightness brightness) {
  final rows = <_ShapeRow>[
    for (var index = 0; index < 12; index++)
      _ShapeRow(
        id: PircPotGeometry.shapes[index].id,
        label: potLegendShapeName(PircPotGeometry.shapes[index].id),
        color: PircPot.paletteDefault[index % PircPot.paletteDefault.length],
      ),
    for (final shape in PircPotGeometry.shapes)
      if (shape.kind == PircPotShapeKind.special)
        _ShapeRow(
          id: shape.id,
          label: potLegendShapeName(shape.id),
          color: PircPot.paletteDefault[_specialPaletteIndex[shape.id] ?? 0],
        ),
    for (var index = 0; index < potLegendRandomSeeds.length; index++)
      _ShapeRow(
        id: 'random',
        label: 'seed ${potLegendRandomSeeds[index]}',
        color:
            PircPot.paletteDefault[(index + 3 + potLegendRandomSeeds[index]) %
                PircPot.paletteDefault.length],
        seed: potLegendRandomSeeds[index],
      ),
  ];

  return potLegendBoard(
    brightness: brightness,
    width: _shapeBoardWidth,
    title: 'Shapes - 20 generated + seeds 1/11/48 x 6 sizes',
    subtitle:
        '12 basic, 8 special and 3 random shapes at 20 / 28 / 32 / 36 / 48 / 88 px on surface list.',
    builder: (context) {
      final colors = PircColorTokens.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: _shapeLabelWidth),
              for (final size in potLegendSizes)
                SizedBox(
                  width: size + _shapeCellExtra,
                  child: Center(
                    child: potLegendCaption(
                      context,
                      '${size.round()} px',
                      color: colors['text.muted'],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (final row in rows)
            _shapeRowWidget(context, row, surface: PotSurface.list),
        ],
      );
    },
  );
}

Widget _statesBoard(Brightness brightness) {
  const hues = <int>[0, 1, 2, 3, 0, 4, 1, 5, 5];
  final moods = PotMood.values;
  return potLegendBoard(
    brightness: brightness,
    width: 592,
    title: 'States - nine resolved moods',
    subtitle:
        'Static state look at 88 px on surface dm, using generated mood IDs on the blob shape.',
    builder: (context) => potLegendGrid(
      columns: 5,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var index = 0; index < moods.length; index++)
          potLegendCell(
            context,
            width: 104,
            stageHeight: 96,
            label: moods[index].name,
            avatar: potLegendAvatar(
              name: 'Pot',
              statusLabel: moods[index].name,
              color: PircPot.paletteDefault[hues[index]],
              diameter: 88,
              surface: PotSurface.dm,
              presentation: PotPresentation(mood: moods[index], animate: false),
              naturalIdle: false,
              phaseSeed: 0,
            ),
          ),
      ],
    ),
  );
}

Widget _expressionsBoard(Brightness brightness) {
  final expressions = PircPotGeometry.expressions.keys.toList(growable: false);
  return potLegendBoard(
    brightness: brightness,
    width: 592,
    title: 'Expressions - 15 short forms',
    subtitle:
        'Static expression look at 88 px on surface profile; shapes and colors vary as in the F lab.',
    builder: (context) => potLegendGrid(
      columns: 5,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final id in expressions)
          Builder(
            builder: (context) {
              final spec = _expressionSpecs[id] ?? ('blob', 0);
              return potLegendCell(
                context,
                width: 104,
                stageHeight: 96,
                label: id,
                avatar: potLegendAvatar(
                  name: 'Pot',
                  statusLabel: id,
                  color: PircPot.paletteDefault[spec.$2],
                  diameter: 88,
                  surface: PotSurface.profile,
                  shapeId: spec.$1,
                  presentation: PotPresentation(
                    mood: PotMood.idle,
                    expression: id,
                    animate: false,
                  ),
                  naturalIdle: false,
                  phaseSeed: 0,
                ),
              );
            },
          ),
      ],
    ),
  );
}

Widget _modesBadgesBoard(Brightness brightness) {
  final badges = <PotBadge?>[null, ...PotBadge.values];
  const badgeWidth = 56.0;
  const rowLabelWidth = 68.0;
  return potLegendBoard(
    brightness: brightness,
    width: 556,
    title: 'Appearance modes and all badges',
    subtitle:
        'Creature uses eyes only (no badge); solid and image show every badge at 36 px, plus the 20 px solid strip for small-size badge overhang.',
    builder: (context) {
      final theme = Theme.of(context);
      final colors = PircColorTokens.of(context);
      Widget avatarFor(PotMode mode, PotBadge? badge, int column) {
        final surface = badge == PotBadge.lead
            ? PotSurface.group
            : PotSurface.dm;
        final presentation = PotPresentation(badge: badge, animate: false);
        return switch (mode) {
          PotMode.creature => potLegendAvatar(
            name: 'Pot',
            statusLabel: badge?.name ?? 'Idle',
            color:
                PircPot.paletteDefault[column % PircPot.paletteDefault.length],
            diameter: 36,
            surface: surface,
            shapeId: 'blob',
            presentation: presentation,
            phaseSeed: 0,
          ),
          PotMode.solid => potLegendAvatar(
            name: 'Researcher',
            statusLabel: badge?.name ?? 'Idle',
            color: PircPot.paletteMono[column % PircPot.paletteMono.length],
            diameter: 36,
            surface: surface,
            shapeId: 'round',
            mode: PotMode.solid,
            presentation: presentation,
            showInitial: true,
            phaseSeed: 0,
          ),
          PotMode.image => potLegendAvatar(
            name: 'Researcher',
            statusLabel: badge?.name ?? 'Idle',
            color: PircPot.paletteDefault[3],
            diameter: 36,
            surface: surface,
            shapeId: 'circle',
            mode: PotMode.image,
            presentation: presentation,
            image: const PotLegendImageProvider(),
            showInitial: true,
            phaseSeed: 0,
          ),
        };
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(width: rowLabelWidth),
              for (final badge in badges)
                SizedBox(
                  width: badgeWidth,
                  child: Center(
                    child: potLegendCaption(
                      context,
                      badge?.name ?? 'none',
                      color: colors['text.muted'],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (final mode in PotMode.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: rowLabelWidth,
                    height: 56,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        mode.name,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: colors['text.primary'],
                        ),
                      ),
                    ),
                  ),
                  for (var column = 0; column < badges.length; column++)
                    SizedBox(
                      width: badgeWidth,
                      height: 56,
                      child: Center(
                        child: avatarFor(mode, badges[column], column),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          potLegendCaption(
            context,
            'solid 20 px - smallest badge overhang and ring',
            textAlign: TextAlign.left,
          ),
          const SizedBox(height: 4),
          potLegendGrid(
            columns: 7,
            spacing: 6,
            children: [
              for (var index = 0; index < PotBadge.values.length; index++)
                potLegendCell(
                  context,
                  width: 50,
                  stageHeight: 40,
                  label: PotBadge.values[index].name,
                  avatar: potLegendAvatar(
                    name: 'Researcher',
                    statusLabel: PotBadge.values[index].name,
                    color:
                        PircPot.paletteMono[index % PircPot.paletteMono.length],
                    diameter: 20,
                    surface: PotBadge.values[index] == PotBadge.lead
                        ? PotSurface.group
                        : PotSurface.dm,
                    mode: PotMode.solid,
                    ring: true,
                    presentation: PotPresentation(
                      badge: PotBadge.values[index],
                      animate: false,
                    ),
                    showInitial: true,
                    phaseSeed: 0,
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );
}

Widget _stackingPair({
  required String shapeA,
  required Color colorA,
  required String shapeB,
  required Color colorB,
  required PotSurface surface,
}) => SizedBox(
  width: 64,
  height: 64,
  child: Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        left: 0,
        top: 0,
        child: potLegendAvatar(
          name: potLegendShapeName(shapeA),
          statusLabel: 'Idle',
          color: colorA,
          diameter: 44,
          surface: surface,
          shapeId: shapeA,
          presentation: const PotPresentation(animate: false),
          phaseSeed: 0,
        ),
      ),
      Positioned(
        right: 0,
        bottom: 0,
        child: potLegendAvatar(
          name: potLegendShapeName(shapeB),
          statusLabel: 'Idle',
          color: colorB,
          diameter: 44,
          surface: surface,
          shapeId: shapeB,
          ring: true,
          presentation: const PotPresentation(animate: false),
          phaseSeed: 0,
        ),
      ),
    ],
  ),
);

Widget _stackingTriple({required PotSurface surface}) {
  Widget avatar(
    String shape,
    Color color,
    double left,
    double top,
    bool ring,
  ) => Positioned(
    left: left,
    top: top,
    child: potLegendAvatar(
      name: potLegendShapeName(shape),
      statusLabel: 'Idle',
      color: color,
      diameter: 40,
      surface: surface,
      shapeId: shape,
      ring: ring,
      presentation: const PotPresentation(animate: false),
      phaseSeed: 0,
    ),
  );
  return SizedBox(
    width: 84,
    height: 70,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        avatar('blob', PircPot.paletteDefault[0], 0, 0, false),
        avatar('hexagon', PircPot.paletteDefault[1], 20, 8, true),
        avatar('star4', PircPot.paletteDefault[3], 40, 16, true),
      ],
    ),
  );
}

Widget _stackingPartsBoard(
  Brightness brightness,
  Set<String> mountedParts,
  Map<String, int> partFrames,
) {
  final pairs = <(String, int, String, int)>[
    ('blob', 0, 'drop', 6),
    ('hexagon', 1, 'star4', 3),
    ('cloud', 4, 'triangle', 2),
    ('round', 5, 'flower', 0),
  ];
  return potLegendBoard(
    brightness: brightness,
    width: 496,
    title: 'Stacking and special parts',
    subtitle:
        'Merged body-and-part outlines in the surrounding surface color, and special shapes at their peak prototype idle keyframes with ring outline.',
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        potLegendSection(
          context,
          title: 'Stacking - page and grouped surfaces',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              potLegendGrid(
                columns: 4,
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final pair in pairs)
                    potLegendCell(
                      context,
                      width: 108,
                      stageHeight: 72,
                      label: '${pair.$1} + ${pair.$3}',
                      avatar: _stackingPair(
                        shapeA: pair.$1,
                        colorA: PircPot.paletteDefault[pair.$2],
                        shapeB: pair.$3,
                        colorB: PircPot.paletteDefault[pair.$4],
                        surface: PotSurface.dm,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              potLegendPanel(
                context,
                colorToken: 'surface.grouped',
                padding: const EdgeInsets.all(10),
                child: potLegendGrid(
                  columns: 3,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final pair in <(String, int, String, int)>[
                      ('cat', 3, 'sprout', 1),
                      ('pot', 3, 'apple', 2),
                    ])
                      potLegendCell(
                        context,
                        width: 104,
                        stageHeight: 72,
                        label: '${pair.$1} + ${pair.$3}',
                        avatar: _stackingPair(
                          shapeA: pair.$1,
                          colorA: PircPot.paletteDefault[pair.$2],
                          shapeB: pair.$3,
                          colorB: PircPot.paletteDefault[pair.$4],
                          surface: PotSurface.group,
                        ),
                      ),
                    potLegendCell(
                      context,
                      width: 104,
                      stageHeight: 72,
                      label: 'blob + hexagon + star4',
                      avatar: _stackingTriple(surface: PotSurface.group),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        potLegendSection(
          context,
          title: 'Special parts - peak idle keyframes',
          note: '88 px with ring, captured at peak prototype frames.',
          child: potLegendGrid(
            columns: 4,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final shape in PircPotGeometry.shapes)
                if (shape.kind == PircPotShapeKind.special)
                  potLegendCell(
                    context,
                    width: 108,
                    stageHeight: 96,
                    label: '${shape.id} @ ${partFrames[shape.id]} ms',
                    avatar: mountedParts.contains(shape.id)
                        ? potLegendAvatar(
                            key: ValueKey<String>('special-${shape.id}'),
                            name: potLegendShapeName(shape.id),
                            statusLabel: 'Idle',
                            color:
                                PircPot
                                    .paletteDefault[_specialPaletteIndex[shape
                                        .id] ??
                                    0],
                            diameter: 88,
                            surface: PotSurface.dm,
                            shapeId: shape.id,
                            ring: true,
                            presentation: const PotPresentation(animate: true),
                            naturalIdle: true,
                            phaseSeed: 0,
                          )
                        : const SizedBox.square(dimension: 88),
                  ),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _contrastBoard(Brightness brightness) {
  final entries = <(String, Color)>[
    for (var index = 0; index < PircPot.paletteDefault.length; index++)
      ('default $index', PircPot.paletteDefault[index]),
    for (var index = 0; index < PircPot.paletteMono.length; index++)
      ('mono $index', PircPot.paletteMono[index]),
    ('eye.dark', PircPot.eyeDark),
    ('eye.light', PircPot.eyeLight),
    ('probe gray', const Color(0xFF6E7278)),
    ('probe dark', const Color(0xFF2C2C2E)),
    ('probe black', const Color(0xFF151517)),
  ];
  return potLegendBoard(
    brightness: brightness,
    width: 440,
    title: 'Contrast - stored colors and automatic eyes',
    subtitle:
        'Generated palettes plus dark, light and grayscale probes on surface history at 48 px. Stored colors stay unchanged.',
    builder: (context) => potLegendGrid(
      columns: 3,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (label, color) in entries)
          SizedBox(
            width: 128,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 52,
                  child: Center(
                    child: potLegendAvatar(
                      name: 'Pot',
                      statusLabel: 'Idle',
                      color: color,
                      diameter: 48,
                      surface: PotSurface.history,
                      presentation: const PotPresentation(animate: false),
                      naturalIdle: false,
                      phaseSeed: 0,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                potLegendCaption(context, '$label #${_hex(color)}'),
              ],
            ),
          ),
      ],
    ),
  );
}

Future<void> _pumpStackingParts(
  WidgetTester tester,
  Brightness brightness,
) async {
  const frames = <String, int>{
    'pot': 0,
    'pudding': 3200,
    'slime': 2880,
    'ghost': 1600,
    'sprout': 1800,
    'apple': 1500,
    'gummy': 1500,
    'cat': 3738,
  };
  final maxFrame = frames.values.reduce((a, b) => a > b ? a : b);
  final end = Duration(milliseconds: maxFrame);
  final mounted = <String>{};
  final events = <(Duration, VoidCallback)>[];
  for (final MapEntry(key: id, value: frameMs) in frames.entries) {
    final at = end - Duration(milliseconds: frameMs);
    events.add((at, () => mounted.add(id)));
  }
  events.sort((a, b) => a.$1.compareTo(b.$1));

  Widget build() => _stackingPartsBoard(brightness, mounted, frames);
  await pumpPotLegendTimeline(
    tester,
    size: const Size(580, 780),
    build: build,
    events: events,
  );
}

Color? _accentColor(BuildContext context) =>
    PircColorTokens.of(context)['accent.default'];

Future<void> _pumpMotionBoard(
  WidgetTester tester,
  Brightness brightness,
) async {
  final eyeMorph = PircMotion.eyeMorph;
  final halfMorph = eyeMorph ~/ 2;
  final end = eyeMorph + halfMorph;

  final targets = <String, PotPresentation>{};
  const heart = PotPresentation(
    mood: PotMood.idle,
    expression: 'heart',
    animate: true,
  );
  const star = PotPresentation(
    mood: PotMood.idle,
    expression: 'star',
    animate: true,
  );
  const received = PotPresentation(mood: PotMood.received, animate: true);

  final events = <(Duration, VoidCallback)>[
    (Duration.zero, () => targets['retargetEnd'] = heart),
    (
      end - eyeMorph,
      () {
        targets['retargetEnd'] = star;
        targets['retargetMid'] = heart;
        targets['morphEnd'] = heart;
      },
    ),
    (end - potLegendReceivedFrame, () => targets['received270'] = received),
    (
      end - halfMorph,
      () {
        targets['retargetMid'] = star;
        targets['retargetStart'] = heart;
        targets['morphMid'] = heart;
      },
    ),
    (
      end,
      () {
        targets['retargetStart'] = star;
        targets['morphStart'] = heart;
      },
    ),
  ];

  Widget build() => potLegendBoard(
    brightness: brightness,
    width: 512,
    title: 'Motion - fixed frames and direct eye morph',
    subtitle:
        'Received at 270 ms; base to heart at 0 / 160 / 320 ms; heart retargeted to star at 160 ms, then 0 / 160 / 320 ms.',
    builder: (context) {
      Widget cell(String id, String label) => potLegendCell(
        context,
        width: 112,
        stageHeight: 96,
        label: label,
        labelColor: id == 'received270' ? _accentColor(context) : null,
        avatar: potLegendAvatar(
          key: ValueKey<String>('motion-$id'),
          name: 'Pot',
          statusLabel: 'Motion',
          color: PircPot.paletteDefault[0],
          diameter: 88,
          surface: PotSurface.dm,
          presentation:
              targets[id] ??
              const PotPresentation(mood: PotMood.idle, animate: true),
          naturalIdle: false,
          phaseSeed: 0,
        ),
      );
      return potLegendGrid(
        columns: 4,
        spacing: 8,
        runSpacing: 10,
        children: [
          cell('received270', 'received 270 ms'),
          cell('morphStart', 'morph 0 ms'),
          cell('morphMid', 'morph 160 ms'),
          cell('morphEnd', 'morph 320 ms'),
          cell('retargetStart', 'retarget 0 ms'),
          cell('retargetMid', 'retarget 160 ms'),
          cell('retargetEnd', 'retarget 320 ms'),
        ],
      );
    },
  );

  await pumpPotLegendTimeline(
    tester,
    size: const Size(580, 460),
    build: build,
    events: events,
  );
}

void main() {
  setUpAll(() async {
    await loadGoldenFonts();
    expect(PircPotGeometry.shapes.length, 20);
    expect(
      PircPotGeometry.shapes
          .where((shape) => shape.kind == PircPotShapeKind.basic)
          .length,
      12,
    );
    expect(
      PircPotGeometry.shapes
          .where((shape) => shape.kind == PircPotShapeKind.special)
          .length,
      8,
    );
    expect(PotMood.values.length, 9);
    expect(PircPotGeometry.expressions.length, 15);
    expect(PotBadge.values.length, 7);
    expect(PotMode.values.length, 3);
    expect(PotSurface.values.length, 7);
    expect(PircPot.paletteDefault.length, 8);
    expect(PircPot.paletteMono.length, 5);
    expect(potLegendSizes, const [20, 28, 32, 36, 48, 88]);
    expect(potLegendRandomSeeds, const [1, 11, 48]);
  });

  for (final brightness in Brightness.values) {
    final mode = brightness.name;

    testWidgets('pot shapes $mode', (tester) async {
      await pumpPotLegendBoard(
        tester,
        size: const Size(620, 2250),
        board: _shapesBoard(brightness),
      );
      await expectPotLegendGolden(tester, _golden('shapes', brightness));
    });

    testWidgets('pot states $mode', (tester) async {
      await pumpPotLegendBoard(
        tester,
        size: const Size(650, 460),
        board: _statesBoard(brightness),
      );
      await expectPotLegendGolden(tester, _golden('states', brightness));
    });

    testWidgets('pot expressions $mode', (tester) async {
      expect(
        _expressionSpecs.keys.toSet(),
        PircPotGeometry.expressions.keys.toSet(),
      );
      await pumpPotLegendBoard(
        tester,
        size: const Size(650, 540),
        board: _expressionsBoard(brightness),
      );
      await expectPotLegendGolden(tester, _golden('expressions', brightness));
    });

    testWidgets('pot modes and badges $mode', (tester) async {
      await pumpPotLegendBoard(
        tester,
        size: const Size(650, 460),
        board: _modesBadgesBoard(brightness),
      );
      await expectPotLegendGolden(tester, _golden('modes_badges', brightness));
    });

    testWidgets('pot stacking and parts $mode', (tester) async {
      await _pumpStackingParts(tester, brightness);
      await expectPotLegendGolden(
        tester,
        _golden('stacking_parts', brightness),
      );
    });

    testWidgets('pot contrast $mode', (tester) async {
      await pumpPotLegendBoard(
        tester,
        size: const Size(520, 620),
        board: _contrastBoard(brightness),
      );
      await expectPotLegendGolden(tester, _golden('contrast', brightness));
    });

    testWidgets('pot motion frames $mode', (tester) async {
      await _pumpMotionBoard(tester, brightness);
      await expectPotLegendGolden(tester, _golden('motion_frames', brightness));
    });
  }
}
