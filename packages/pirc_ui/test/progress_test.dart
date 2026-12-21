import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/theme_test_support.dart';

void main() {
  group('progress', () {
    test('the generated size tokens map to the three steps', () {
      expect(PircProgressSize.compact.dimension, PircSize.progressCompact);
      expect(PircProgressSize.inline.dimension, PircSize.progressInline);
      expect(PircProgressSize.block.dimension, PircSize.progressBlock);
      expect(PircProgressSize.inline.strokeWidth, PircSize.progressStrokeWidth);
      expect(PircProgressSize.compact.dimension, 12);
      expect(PircProgressSize.inline.dimension, 16);
      expect(PircProgressSize.block.dimension, 20);
    });

    for (final brightness in Brightness.values) {
      testWidgets('$brightness draws 12, 16 and 20 at the token stroke', (
        tester,
      ) async {
        final colors = PircTheme.colors(brightness);
        await pumpTheme(
          tester,
          PircMotionScope(
            preference: PircMotionPreference.reduced,
            child: Column(
              children: [
                for (final size in PircProgressSize.values)
                  PircProgress(
                    key: ValueKey(size),
                    size: size,
                    semanticLabel: 'Loading ${size.name}',
                  ),
              ],
            ),
          ),
          brightness: brightness,
        );
        for (final size in PircProgressSize.values) {
          final finder = find.byKey(ValueKey(size));
          expect(tester.getSize(finder), Size.square(size.dimension));
          final paint = tester.widget<CustomPaint>(
            find.descendant(of: finder, matching: find.byType(CustomPaint)),
          );
          final painter = paint.painter! as PircProgressPainter;
          expect(painter.color, colors['accent.default']);
          expect(painter.strokeWidth, PircSize.progressStrokeWidth);
          expect(painter.turn, 0);
          expect(painter.fullCircle, isTrue);
          final radius = (size.dimension - PircSize.progressStrokeWidth) / 2;
          final expectedRect = Rect.fromCircle(
            center: Offset(size.dimension / 2, size.dimension / 2),
            radius: radius,
          );
          expect(
            expectedRect.inflate(PircSize.progressStrokeWidth / 2),
            Offset.zero & Size.square(size.dimension),
          );
          void paintProgress(Canvas canvas) =>
              painter.paint(canvas, Size.square(size.dimension));
          expect(
            paintProgress,
            paints..arc(
              rect: expectedRect,
              startAngle: -math.pi / 2,
              sweepAngle: math.pi * 2,
              useCenter: false,
              color: colors['accent.default'],
              strokeWidth: PircSize.progressStrokeWidth,
              style: PaintingStyle.stroke,
              strokeCap: StrokeCap.round,
            ),
          );
          expect(find.bySemanticsLabel('Loading ${size.name}'), findsOneWidget);
        }
        final before =
            tester
                    .widget<CustomPaint>(
                      find.descendant(
                        of: find.byKey(const ValueKey(PircProgressSize.inline)),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .painter!
                as PircProgressPainter;
        await tester.pump(PircMotion.ringLap);
        final after =
            tester
                    .widget<CustomPaint>(
                      find.descendant(
                        of: find.byKey(const ValueKey(PircProgressSize.inline)),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .painter!
                as PircProgressPainter;
        expect(after.turn, before.turn);
      });
    }

    testWidgets('an outer SizedBox limits the drawn size', (tester) async {
      await pumpTheme(
        tester,
        const Center(
          child: SizedBox(
            width: 12,
            height: 12,
            child: PircProgress(
              key: Key('limited'),
              size: PircProgressSize.block,
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byKey(const Key('limited'))),
        const Size(12, 12),
      );
    });

    testWidgets('exposes the loading spinner role with an optional label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await pumpTheme(
          tester,
          const PircMotionScope(
            preference: PircMotionPreference.reduced,
            child: Column(
              children: [
                PircProgress(
                  key: Key('labelled'),
                  semanticLabel: 'Loading list',
                ),
                PircProgress(key: Key('plain')),
              ],
            ),
          ),
        );
        await tester.pump();
        final labelled = tester
            .getSemantics(find.byKey(const Key('labelled')))
            .getSemanticsData();
        expect(labelled.role, SemanticsRole.loadingSpinner);
        expect(labelled.label, 'Loading list');
        final plain = tester
            .getSemantics(find.byKey(const Key('plain')))
            .getSemanticsData();
        expect(plain.role, SemanticsRole.loadingSpinner);
        expect(plain.label, isEmpty);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('loops only while the motion policy allows loops', (
      tester,
    ) async {
      Widget app(PircMotionPreference preference, {bool system = false}) =>
          MaterialApp(
            theme: PircTheme.of(Brightness.light),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: system),
              child: PircMotionScope(
                preference: preference,
                child: const Center(
                  child: PircProgress(
                    key: Key('spinner'),
                    semanticLabel: 'Loading',
                  ),
                ),
              ),
            ),
          );
      PircProgressPainter painter() {
        final paint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byKey(const Key('spinner')),
            matching: find.byType(CustomPaint),
          ),
        );
        return paint.painter! as PircProgressPainter;
      }

      await tester.pumpWidget(app(PircMotionPreference.full));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isFalse);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap ~/ 2);
      expect(painter().turn, closeTo(0.5, 0.02));

      await tester.pumpWidget(app(PircMotionPreference.reduced));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap);
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(app(PircMotionPreference.off));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap);
      expect(painter().turn, 0);

      await tester.pumpWidget(app(PircMotionPreference.full, system: true));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap ~/ 2);
      expect(painter().turn, 0);

      await tester.pumpWidget(app(PircMotionPreference.full));
      await tester.pump();
      expect(painter().fullCircle, isFalse);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap ~/ 4);
      expect(painter().turn, closeTo(0.25, 0.02));

      await tester.pumpWidget(const SizedBox());
    });
  });
}
