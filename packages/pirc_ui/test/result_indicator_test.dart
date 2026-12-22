import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _indicatorKey = Key('indicator');

Widget _host({
  required ResultStatus status,
  PircMotionPreference preference = PircMotionPreference.full,
  ProgressRingSize size = ProgressRingSize.standard,
  String? label = 'Status',
  bool systemReduced = false,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: systemReduced),
    child: PircMotionScope(
      preference: preference,
      child: Scaffold(
        body: Center(
          child: ResultIndicator(
            key: _indicatorKey,
            status: status,
            size: size,
            semanticLabel: label,
          ),
        ),
      ),
    ),
  ),
);

PircResultMarkPainter _mark(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byKey(_indicatorKey),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as PircResultMarkPainter;
}

PircProgressRingPainter _ring(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byKey(_indicatorKey),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as PircProgressRingPainter;
}

ProgressRing _ringWidget(WidgetTester tester) => tester.widget<ProgressRing>(
  find.descendant(
    of: find.byKey(_indicatorKey),
    matching: find.byType(ProgressRing),
  ),
);

void main() {
  group('ResultIndicator outcomes', () {
    for (final brightness in Brightness.values) {
      testWidgets('uses the UX-07 symbol and color in ${brightness.name}', (
        tester,
      ) async {
        final colors = PircTheme.colors(brightness);
        await tester.pumpWidget(
          MaterialApp(
            theme: PircTheme.of(brightness),
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: PircMotionScope(
                preference: PircMotionPreference.reduced,
                child: const Scaffold(
                  body: Center(
                    child: ResultIndicator(
                      key: _indicatorKey,
                      status: ResultStatus.running,
                      semanticLabel: 'Status',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        Future<void> show(ResultStatus status, String label) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: PircTheme.of(brightness),
              home: MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: PircMotionScope(
                  preference: PircMotionPreference.reduced,
                  child: Scaffold(
                    body: Center(
                      child: ResultIndicator(
                        key: _indicatorKey,
                        status: status,
                        semanticLabel: label,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(find.bySemanticsLabel(label), findsOneWidget);
        }

        for (final status in [ResultStatus.running, ResultStatus.stopping]) {
          await show(status, status.name);
          expect(find.byType(ProgressRing), findsOneWidget);
          expect(_ringWidget(tester).status, ProgressRingStatus.running);
          expect(_ring(tester).fullCircle, isTrue);
          expect(_ring(tester).color, colors['accent.default']);
          expect(_ring(tester).opticalOffset, Offset.zero);
          expect(tester.binding.hasScheduledFrame, isFalse);
        }

        await show(ResultStatus.completed, 'completed');
        expect(find.byType(ProgressRing), findsOneWidget);
        expect(_ringWidget(tester).status, ProgressRingStatus.completed);
        expect(
          _ring(tester).start,
          closeTo(PircProgressRingGeometry.circleLength, 0.01),
        );
        expect(
          _ring(tester).length,
          closeTo(PircProgressRingGeometry.checkLength, 0.01),
        );
        expect(_ring(tester).color, colors['text.success']);
        expect(_ring(tester).drawsCheckOnly, isTrue);
        expect(
          _ring(tester).opticalOffset,
          const Offset(PircProgressRingGeometry.checkOpticalShiftX, 0),
        );
        expect(tester.binding.hasScheduledFrame, isFalse);

        final expectedMark = <ResultStatus, String>{
          ResultStatus.partial: 'text.secondary',
          ResultStatus.failed: 'status.danger',
          ResultStatus.cancelled: 'text.secondary',
          ResultStatus.needsInput: 'text.warning',
          ResultStatus.unknown: 'text.secondary',
        };
        for (final MapEntry(key: status, value: token)
            in expectedMark.entries) {
          await show(status, status.name);
          expect(find.byType(ProgressRing), findsNothing);
          final mark = _mark(tester);
          expect(mark.status, status);
          expect(mark.color, colors[token]);
          expect(mark.color, isNot(colors['text.success']));
          expect(mark.color, isNot(colors['accent.default']));
          expect(mark.strokeWidth, PircProgressRingGeometry.strokeWidth);
          expect(tester.binding.hasScheduledFrame, isFalse);
        }
      });
    }

    testWidgets('every status draws its compact, inline and standard size', (
      tester,
    ) async {
      for (final size in ProgressRingSize.values) {
        for (final status in ResultStatus.values) {
          await tester.pumpWidget(
            _host(
              status: status,
              preference: PircMotionPreference.reduced,
              size: size,
              label: status.name,
            ),
          );
          await tester.pump();
          expect(
            tester.getSize(find.byKey(_indicatorKey)),
            Size.square(size.dimension),
          );
          if (status == ResultStatus.running ||
              status == ResultStatus.stopping ||
              status == ResultStatus.completed) {
            expect(_ring(tester).strokeWidth, size.strokeWidth);
          } else {
            expect(_mark(tester).strokeWidth, size.strokeWidth);
          }
        }
      }
    });
  });

  group('ResultIndicator transitions', () {
    testWidgets('non-success paths never show the check or success color', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(_host(status: ResultStatus.running));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_ring(tester).circleOnly, isTrue);

      for (final target in [
        ResultStatus.partial,
        ResultStatus.failed,
        ResultStatus.cancelled,
        ResultStatus.needsInput,
        ResultStatus.unknown,
      ]) {
        await tester.pumpWidget(_host(status: target, label: target.name));
        await tester.pump();
        expect(find.byType(ProgressRing), findsNothing);
        final mark = _mark(tester);
        expect(mark.status, target);
        expect(mark.color, isNot(colors['text.success']));
        expect(mark.color, isNot(colors['accent.default']));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_mark(tester).status, target);
        expect(_mark(tester).color, isNot(colors['text.success']));
        expect(tester.binding.hasScheduledFrame, isFalse);

        await tester.pumpWidget(_host(status: ResultStatus.running));
        await tester.pump(const Duration(milliseconds: 100));
        expect(_ring(tester).circleOnly, isTrue);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stopping stays on the running ring and cancel aborts', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(_host(status: ResultStatus.running));
      await tester.pump(const Duration(milliseconds: 300));
      final before = _ring(tester).start;
      expect(
        before,
        closeTo(PircProgressRingGeometry.circleLength * 0.3, 0.05),
      );

      await tester.pumpWidget(
        _host(status: ResultStatus.stopping, label: 'Stopping'),
      );
      await tester.pump();
      expect(find.byType(ProgressRing), findsOneWidget);
      expect(_ringWidget(tester).status, ProgressRingStatus.running);
      final pending = _ring(tester);
      expect(pending.circleOnly, isTrue);
      expect(pending.color, colors['accent.default']);
      expect(pending.start, closeTo(before, 0.05));

      await tester.pumpWidget(
        _host(status: ResultStatus.cancelled, label: 'Cancelled'),
      );
      await tester.pump();
      expect(find.byType(ProgressRing), findsNothing);
      expect(_mark(tester).status, ResultStatus.cancelled);
      expect(_mark(tester).color, colors['text.secondary']);
      expect(_mark(tester).color, isNot(colors['text.success']));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('semantics and ring completion do not delay the result', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(
        _host(status: ResultStatus.running, label: 'Running'),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.bySemanticsLabel('Running'), findsOneWidget);

      await tester.pumpWidget(
        _host(status: ResultStatus.completed, label: 'Completed'),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('Completed'), findsOneWidget);
      expect(_ringWidget(tester).status, ProgressRingStatus.completed);
      final waiting = _ring(tester);
      expect(waiting.circleOnly, isTrue);
      expect(waiting.color, colors['accent.default']);
      expect(
        waiting.start,
        closeTo(PircProgressRingGeometry.circleLength * 0.3, 0.1),
      );

      await tester.pump(const Duration(milliseconds: 710));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 325));
      expect(_ring(tester).color, isNot(colors['accent.default']));
      await tester.pumpAndSettle();
      final done = _ring(tester);
      expect(done.start, closeTo(PircProgressRingGeometry.circleLength, 0.01));
      expect(done.length, closeTo(PircProgressRingGeometry.checkLength, 0.01));
      expect(done.color, colors['text.success']);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets(
      'an initially complete or unknown-to-success result is direct',
      (tester) async {
        final colors = PircTheme.colors(Brightness.light);
        await tester.pumpWidget(
          _host(status: ResultStatus.completed, label: 'Completed'),
        );
        await tester.pump();
        expect(_ring(tester).color, colors['text.success']);
        expect(tester.binding.hasScheduledFrame, isFalse);

        await tester.pumpWidget(
          _host(status: ResultStatus.unknown, label: 'Unknown'),
        );
        await tester.pump();
        expect(_mark(tester).status, ResultStatus.unknown);
        expect(tester.binding.hasScheduledFrame, isFalse);

        await tester.pumpWidget(
          _host(status: ResultStatus.completed, label: 'Completed'),
        );
        await tester.pump();
        expect(find.byType(ProgressRing), findsOneWidget);
        expect(_ringWidget(tester).status, ProgressRingStatus.completed);
        final done = _ring(tester);
        expect(
          done.start,
          closeTo(PircProgressRingGeometry.circleLength, 0.01),
        );
        expect(
          done.length,
          closeTo(PircProgressRingGeometry.checkLength, 0.01),
        );
        expect(done.color, colors['text.success']);
        expect(tester.binding.hasScheduledFrame, isFalse);
      },
    );

    testWidgets('reduced motion shows every terminal state directly', (
      tester,
    ) async {
      final colors = PircTheme.colors(Brightness.light);
      await tester.pumpWidget(
        _host(
          status: ResultStatus.running,
          preference: PircMotionPreference.reduced,
          label: 'Running',
        ),
      );
      await tester.pump();
      expect(_ring(tester).fullCircle, isTrue);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        _host(
          status: ResultStatus.completed,
          preference: PircMotionPreference.reduced,
          label: 'Completed',
        ),
      );
      await tester.pump();
      final done = _ring(tester);
      expect(done.start, closeTo(PircProgressRingGeometry.circleLength, 0.01));
      expect(done.length, closeTo(PircProgressRingGeometry.checkLength, 0.01));
      expect(done.color, colors['text.success']);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        _host(
          status: ResultStatus.running,
          preference: PircMotionPreference.off,
          label: 'Running',
        ),
      );
      await tester.pump();
      expect(_ring(tester).fullCircle, isTrue);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });
}
