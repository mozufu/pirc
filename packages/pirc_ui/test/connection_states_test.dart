import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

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
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.liveRegion == true,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'ConnectionBanner keeps a static reconnect icon with less motion',
    (tester) async {
      await tester.pumpWidget(
        _host(
          const ConnectionBanner(text: 'Reconnecting', reconnecting: true),
          preference: PircMotionPreference.full,
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.sync), findsNothing);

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
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byIcon(Icons.sync), findsOneWidget);
      }
    },
  );

  testWidgets(
    'LoadingOverlay shows no buttons and turns static with less motion',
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
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);

      await tester.pumpWidget(
        _host(
          const LoadingOverlay(
            title: 'Reconnecting and fetching the latest state…',
            note: 'No buttons are shown until the state is known.',
          ),
          preference: PircMotionPreference.reduced,
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.sync), findsOneWidget);
    },
  );
}
