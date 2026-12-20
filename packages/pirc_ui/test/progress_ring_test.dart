import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _ringKey = Key('ring');

Widget _host({
  required ProgressRingStatus status,
  PircMotionPreference preference = PircMotionPreference.full,
  bool systemReduced = false,
  bool tickerEnabled = true,
  String? label,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: systemReduced),
    child: PircMotionScope(
      preference: preference,
      child: Scaffold(
        body: TickerMode(
          enabled: tickerEnabled,
          child: Center(
            child: ProgressRing(
              key: _ringKey,
              status: status,
              semanticLabel:
                  label ??
                  (status == ProgressRingStatus.completed
                      ? 'Completed'
                      : 'Running'),
            ),
          ),
        ),
      ),
    ),
  ),
);

Widget _twoHostTree({
  required ProgressRingStatus first,
  required ProgressRingStatus second,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: MediaQuery(
    data: const MediaQueryData(),
    child: PircMotionScope(
      preference: PircMotionPreference.full,
      child: Scaffold(
        body: Row(
          children: [
            Expanded(
              child: Center(
                child: ProgressRing(
                  key: const Key('first'),
                  status: first,
                  semanticLabel: 'First',
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: ProgressRing(
                  key: const Key('second'),
                  status: second,
                  semanticLabel: 'Second',
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

PircProgressRingPainter _painter(WidgetTester tester, [Key key = _ringKey]) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(of: find.byKey(key), matching: find.byType(CustomPaint)),
  );
  return paint.painter! as PircProgressRingPainter;
}

void main() {
  group('ProgressRing geometry and sizes', () {
    test('uses the 24-grid circle and check lengths from F 5.7', () {
      expect(PircProgressRingGeometry.grid, 24);
      expect(PircProgressRingGeometry.radius, 9);
      expect(PircProgressRingGeometry.arcLength, 14);
      // Skia's metric length approximates the circle within 1%; the design
      // value is 2 pi 9 = 56.55 and the check extension is 22.05.
      expect(PircProgressRingGeometry.circleLength, closeTo(56.55, 0.5));
      expect(PircProgressRingGeometry.checkLength, closeTo(22.05, 0.02));
      expect(ProgressRingSize.compact.dimension, 12);
      expect(ProgressRingSize.compact.strokeWidth, 3);
      expect(ProgressRingSize.inline.dimension, 16);
      expect(ProgressRingSize.inline.strokeWidth, 2.4);
      expect(ProgressRingSize.standard.dimension, 24);
      expect(ProgressRingSize.standard.strokeWidth, 2.4);
    });

    for (final brightness in Brightness.values) {
      testWidgets(
        'draws every size at the token stroke in ${brightness.name}',
        (tester) async {
          final colors = PircTheme.colors(brightness);
          await tester.pumpWidget(
            MaterialApp(
              theme: PircTheme.of(brightness),
              home: MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: PircMotionScope(
                  preference: PircMotionPreference.reduced,
                  child: Scaffold(
                    body: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final size in ProgressRingSize.values)
                          ProgressRing(
                            key: ValueKey(size),
                            size: size,
                            semanticLabel: 'Loading ${size.name}',
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          for (final size in ProgressRingSize.values) {
            final finder = find.byKey(ValueKey(size));
            expect(tester.getSize(finder), Size.square(size.dimension));
            final painter = _painter(tester, ValueKey(size));
            expect(painter.fullCircle, isTrue);
            expect(painter.strokeWidth, size.strokeWidth);
            expect(painter.color, colors['accent.default']);
            expect(
              find.bySemanticsLabel('Loading ${size.name}'),
              findsOneWidget,
            );
          }
          expect(tester.binding.hasScheduledFrame, isFalse);
        },
      );
    }
  });

  group('ProgressRing motion', () {
    testWidgets('runs one lap per second and wraps on the circle only', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump();
      expect(_painter(tester).start, 0);
      expect(_painter(tester).length, PircProgressRingGeometry.arcLength);
      expect(_painter(tester).circleOnly, isTrue);
      expect(_painter(tester).fullCircle, isFalse);
      expect(_painter(tester).color, colors['accent.default']);

      await tester.pump(const Duration(milliseconds: 500));
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength * 0.5, 0.02),
      );
      expect(_painter(tester).length, PircProgressRingGeometry.arcLength);

      await tester.pump(const Duration(milliseconds: 450));
      final wrapped = _painter(tester);
      expect(
        wrapped.start,
        closeTo(PircProgressRingGeometry.circleLength * 0.95, 0.05),
      );
      expect(
        wrapped.start + wrapped.length,
        greaterThan(PircProgressRingGeometry.circleLength),
        reason: 'the arc crosses the 56.55 seam',
      );
      expect(wrapped.circleOnly, isTrue);
      expect(
        wrapped.length,
        lessThan(PircProgressRingGeometry.checkLength),
        reason: 'a running arc never extends onto the check',
      );
      expect(wrapped.circleOnly, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('confirmed success finishes the lap, then closes over 650ms', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      final accent = colors['accent.default']!;
      final success = colors['text.success']!;
      final circle = PircProgressRingGeometry.circleLength;
      final arc = PircProgressRingGeometry.arcLength;
      final check = PircProgressRingGeometry.checkLength;
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump(const Duration(milliseconds: 500));
      expect(_painter(tester).start, closeTo(circle * 0.5, 0.02));

      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('Completed'), findsOneWidget);
      expect(_painter(tester).circleOnly, isTrue);
      expect(_painter(tester).color, accent);
      expect(_painter(tester).start, closeTo(circle * 0.5, 0.05));

      await tester.pump(const Duration(milliseconds: 490));
      expect(_painter(tester).circleOnly, isTrue);
      expect(_painter(tester).color, accent);
      expect(_painter(tester).start, closeTo(circle * 0.99, 0.05));

      await tester.pump(const Duration(milliseconds: 11));
      await tester.pump();
      expect(_painter(tester).circleOnly, isFalse);
      expect(_painter(tester).start, closeTo(0, 0.05));
      expect(_painter(tester).length, closeTo(arc, 0.05));
      expect(_painter(tester).color, accent);

      await tester.pump(const Duration(milliseconds: 125));
      final rawMid =
          125 *
          Duration.microsecondsPerMillisecond /
          PircMotion.ringDone.inMicroseconds;
      final pathMid = PircMotion.enterCurve.transform(rawMid);
      final mid = _painter(tester);
      expect(mid.start, closeTo(pathMid * circle, 0.1));
      expect(mid.length, closeTo(arc + (check - arc) * pathMid, 0.1));
      expect(mid.color, isNot(accent));
      expect(mid.color, isNot(success));

      await tester.pump(const Duration(milliseconds: 135));
      final rawColorDone =
          260 *
          Duration.microsecondsPerMillisecond /
          PircMotion.ringDone.inMicroseconds;
      final pathColorDone = PircMotion.enterCurve.transform(rawColorDone);
      final colored = _painter(tester);
      expect(colored.color, success);
      expect(colored.start, closeTo(pathColorDone * circle, 0.1));
      expect(colored.length, closeTo(arc + (check - arc) * pathColorDone, 0.1));
      expect(colored.circleOnly, isFalse);

      await tester.pump(const Duration(milliseconds: 390));
      final done = _painter(tester);
      expect(done.start, closeTo(circle, 0.01));
      expect(done.length, closeTo(check, 0.01));
      expect(done.color, success);
      expect(done.circleOnly, isFalse);
      await tester.pumpAndSettle();
      expect(_painter(tester).start, closeTo(circle, 0.01));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('already complete draws the terminal check without replay', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      final painter = _painter(tester);
      expect(
        painter.start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(
        painter.length,
        closeTo(PircProgressRingGeometry.checkLength, 0.01),
      );
      expect(painter.circleOnly, isFalse);
      expect(painter.color, colors['text.success']);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(milliseconds: 700));
      expect(_painter(tester).start, painter.start);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('switching away while closing returns to the static check', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_painter(tester).circleOnly, isFalse);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      final returned = _painter(tester);
      expect(
        returned.start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(
        returned.length,
        closeTo(PircProgressRingGeometry.checkLength, 0.01),
      );
      expect(returned.color, colors['text.success']);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a sparse frame spanning a whole lap still finishes the lap', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      final accent = colors['accent.default']!;
      final success = colors['text.success']!;
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength * 0.4, 0.05),
      );

      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      // One frame later, +1100ms crosses both the remaining 0.6 lap and the
      // old repeating lap seam. The completion must not be missed.
      await tester.pump(const Duration(milliseconds: 1100));
      final closing = _painter(tester);
      expect(closing.circleOnly, isFalse);
      expect(closing.color, accent);
      expect(closing.start, closeTo(0, 0.05));
      expect(closing.length, closeTo(PircProgressRingGeometry.arcLength, 0.05));

      await tester.pump(const Duration(milliseconds: 325));
      final mid = _painter(tester);
      expect(mid.circleOnly, isFalse);
      expect(mid.color, success);
      expect(mid.start, greaterThan(0));
      expect(
        mid.start + mid.length,
        greaterThan(PircProgressRingGeometry.circleLength),
      );
      await tester.pumpAndSettle();
      final done = _painter(tester);
      expect(done.start, closeTo(PircProgressRingGeometry.circleLength, 0.01));
      expect(done.length, closeTo(PircProgressRingGeometry.checkLength, 0.01));
      expect(done.color, success);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('the same mounted ring hidden while waiting settles directly', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      expect(_painter(tester).circleOnly, isTrue);
      expect(_painter(tester).color, colors['accent.default']);

      await tester.pumpWidget(
        _host(
          status: ProgressRingStatus.completed,
          tickerEnabled: false,
          label: 'Completed',
        ),
      );
      await tester.pump();
      final hidden = _painter(tester);
      expect(hidden.circleOnly, isFalse);
      expect(
        hidden.start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(
        hidden.length,
        closeTo(PircProgressRingGeometry.checkLength, 0.01),
      );
      expect(hidden.color, colors['text.success']);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      final shown = _painter(tester);
      expect(shown.start, closeTo(PircProgressRingGeometry.circleLength, 0.01));
      expect(shown.length, closeTo(PircProgressRingGeometry.checkLength, 0.01));
      expect(shown.color, colors['text.success']);
      await tester.pump(const Duration(milliseconds: 700));
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('completed while hidden settles directly without replay', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength * 0.4, 0.05),
      );

      await tester.pumpWidget(
        _host(status: ProgressRingStatus.running, tickerEnabled: false),
      );
      await tester.pump();
      expect(_painter(tester).start, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        _host(
          status: ProgressRingStatus.completed,
          tickerEnabled: false,
          label: 'Completed',
        ),
      );
      await tester.pump();
      final hidden = _painter(tester);
      expect(hidden.circleOnly, isFalse);
      expect(
        hidden.start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(
        hidden.length,
        closeTo(PircProgressRingGeometry.checkLength, 0.01),
      );
      expect(hidden.color, colors['text.success']);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(_painter(tester).color, colors['text.success']);
      await tester.pump(const Duration(milliseconds: 700));
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a hidden running ring sleeps and resumes when shown', (
      tester,
    ) async {
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(
        _host(status: ProgressRingStatus.running, tickerEnabled: false),
      );
      await tester.pump();
      expect(_painter(tester).start, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(milliseconds: 2000));
      expect(_painter(tester).start, 0);

      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength * 0.3, 0.05),
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('reduced motion, off and system reduce draw static states', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      final cases = [
        (PircMotionPreference.reduced, false),
        (PircMotionPreference.off, false),
        (PircMotionPreference.full, true),
      ];
      for (final (preference, system) in cases) {
        await tester.pumpWidget(
          _host(
            status: ProgressRingStatus.running,
            preference: preference,
            systemReduced: system,
          ),
        );
        await tester.pump();
        expect(_painter(tester).fullCircle, isTrue);
        expect(_painter(tester).start, 0);
        expect(_painter(tester).color, colors['accent.default']);
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pump(const Duration(milliseconds: 500));
        expect(_painter(tester).fullCircle, isTrue);
        expect(_painter(tester).start, 0);

        await tester.pumpWidget(
          _host(
            status: ProgressRingStatus.completed,
            preference: preference,
            systemReduced: system,
            label: 'Completed',
          ),
        );
        await tester.pump();
        final painter = _painter(tester);
        expect(painter.fullCircle, isFalse);
        expect(painter.circleOnly, isFalse);
        expect(
          painter.start,
          closeTo(PircProgressRingGeometry.circleLength, 0.01),
        );
        expect(
          painter.length,
          closeTo(PircProgressRingGeometry.checkLength, 0.01),
        );
        expect(painter.color, colors['text.success']);
        expect(tester.binding.hasScheduledFrame, isFalse);
      }
    });

    testWidgets('switching to reduced mid-check jumps to the terminal check', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(_host(status: ProgressRingStatus.running));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_painter(tester).circleOnly, isFalse);

      await tester.pumpWidget(
        _host(
          status: ProgressRingStatus.completed,
          preference: PircMotionPreference.reduced,
          label: 'Completed',
        ),
      );
      await tester.pump();
      final terminal = _painter(tester);
      expect(
        terminal.start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(
        terminal.length,
        closeTo(PircProgressRingGeometry.checkLength, 0.01),
      );
      expect(terminal.color, colors['text.success']);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        _host(status: ProgressRingStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      expect(
        _painter(tester).start,
        closeTo(PircProgressRingGeometry.circleLength, 0.01),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('two works and a retried round keep independent identity', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(
        _twoHostTree(
          first: ProgressRingStatus.running,
          second: ProgressRingStatus.running,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        _painter(tester, const Key('first')).start,
        closeTo(PircProgressRingGeometry.circleLength * 0.3, 0.05),
      );
      await tester.pumpWidget(
        _twoHostTree(
          first: ProgressRingStatus.completed,
          second: ProgressRingStatus.running,
        ),
      );
      await tester.pump(const Duration(milliseconds: 710));
      await tester.pump();
      final closing = _painter(tester, const Key('first'));
      expect(closing.circleOnly, isFalse);
      expect(closing.color, colors['accent.default']);
      final stillRunning = _painter(tester, const Key('second'));
      expect(stillRunning.circleOnly, isTrue);
      expect(stillRunning.length, PircProgressRingGeometry.arcLength);

      await tester.pump(const Duration(milliseconds: 650));
      expect(
        _painter(tester, const Key('first')).color,
        colors['text.success'],
      );
      expect(_painter(tester, const Key('second')).circleOnly, isTrue);

      await tester.pumpWidget(
        _twoHostTree(
          first: ProgressRingStatus.running,
          second: ProgressRingStatus.running,
        ),
      );
      await tester.pump();
      final retried = _painter(tester, const Key('first'));
      expect(retried.circleOnly, isTrue);
      expect(retried.color, colors['accent.default']);
      expect(retried.length, PircProgressRingGeometry.arcLength);
      expect(retried.start, lessThan(0.1));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
