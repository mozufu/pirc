import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
// ignore: unnecessary_import
import 'package:pirc_ui/src/components/progress.dart';

Widget _host(
  Widget child, {
  Brightness brightness = Brightness.light,
  PircMotionPreference preference = PircMotionPreference.full,
  bool systemReduced = false,
}) => MediaQuery(
  data: MediaQueryData(
    size: const Size(375, 900),
    disableAnimations: systemReduced,
  ),
  child: PircMotionScope(
    preference: preference,
    child: MaterialApp(
      theme: PircTheme.of(brightness),
      home: Scaffold(body: child),
    ),
  ),
);

void main() {
  testWidgets('ConnectionBanner owns one top inset and keeps its live region', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const ConnectionBanner(text: 'Offline', topInset: 24)),
    );
    expect(
      find.descendant(
        of: find.byType(ConnectionBanner),
        matching: find.byType(SafeArea),
      ),
      findsNothing,
    );
    final banner = tester.getRect(find.byType(ConnectionBanner));
    expect(banner.top, 0);
    final text = tester.getRect(
      find.descendant(
        of: find.byType(ConnectionBanner),
        matching: find.text('Offline'),
      ),
    );
    expect(text.top, closeTo(24 + PircSpacing.stackSm, 0.5));
    expect(
      tester.getSize(find.byType(ConnectionBanner)).height,
      closeTo(24 + PircSpacing.stackSm * 2 + text.height, 0.5),
    );
    final material = tester.widget<Material>(
      find.descendant(
        of: find.byType(ConnectionBanner),
        matching: find.byType(Material),
      ),
    );
    expect(
      material.color,
      PircTheme.colors(Brightness.light)['status.warningSoft'],
    );
    expect(
      find.descendant(
        of: find.byType(ConnectionBanner),
        matching: find.byType(PircStatusBanner),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ConnectionBanner),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.liveRegion == true,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'ConnectionBanner uses shared progress and is static with less motion',
    (tester) async {
      await tester.pumpWidget(
        _host(
          const ConnectionBanner(text: 'Reconnecting', reconnecting: true),
          preference: PircMotionPreference.full,
        ),
      );
      expect(find.byType(PircProgress), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.sync), findsNothing);
      final full = tester.widget<PircProgress>(find.byType(PircProgress));
      expect(full.size, PircProgressSize.inline);
      PircProgressPainter painter() =>
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(PircProgress),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as PircProgressPainter;
      expect(painter().fullCircle, isFalse);
      final before = painter().turn;
      await tester.pump(const Duration(milliseconds: 120));
      expect(painter().turn, isNot(before));

      for (final host in [
        _host(
          const ConnectionBanner(text: 'Reconnecting', reconnecting: true),
          preference: PircMotionPreference.reduced,
        ),
        _host(
          const ConnectionBanner(text: 'Reconnecting', reconnecting: true),
          preference: PircMotionPreference.off,
        ),
        _host(
          const ConnectionBanner(text: 'Reconnecting', reconnecting: true),
          preference: PircMotionPreference.full,
          systemReduced: true,
        ),
      ]) {
        await tester.pumpWidget(host);
        expect(find.byType(PircProgress), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byIcon(Icons.sync), findsNothing);
        expect(painter().fullCircle, isTrue);
        expect(painter().turn, 0);
        await tester.pump(const Duration(milliseconds: 120));
        expect(painter().turn, 0);
      }
    },
  );

  testWidgets(
    'LoadingOverlay uses shared progress with no buttons and static with less motion',
    (tester) async {
      await tester.pumpWidget(
        _host(
          const LoadingOverlay(
            title: 'Reconnecting and fetching the latest state…',
            note: 'No buttons are shown until the state is known.',
          ),
          preference: PircMotionPreference.full,
        ),
      );
      expect(find.byType(LoadingOverlay), findsOneWidget);
      expect(find.byType(PircProgress), findsOneWidget);
      final progress = tester.widget<PircProgress>(find.byType(PircProgress));
      expect(progress.size, PircProgressSize.block);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LoadingOverlay),
          matching: find.text('Reconnecting and fetching the latest state…'),
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(
        _host(
          const LoadingOverlay(
            title: 'Reconnecting and fetching the latest state…',
            note: 'No buttons are shown until the state is known.',
          ),
          preference: PircMotionPreference.reduced,
        ),
      );
      expect(find.byType(PircProgress), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(PircProgress),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as PircProgressPainter;
      expect(painter.fullCircle, isTrue);
      await tester.pump(const Duration(milliseconds: 120));
      expect(painter.turn, 0);
    },
  );
}
