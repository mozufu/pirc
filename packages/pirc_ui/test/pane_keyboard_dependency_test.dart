import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat', badge: 3),
  PircDestination(icon: Icons.work_outline, label: 'Work'),
  PircDestination(icon: Icons.notifications_none, label: 'Activity'),
  PircDestination(icon: Icons.calendar_today_outlined, label: 'Calendar'),
];

Widget _app({
  required ValueListenable<double> insets,
  Widget? side,
  VoidCallback? onBack,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: ValueListenableBuilder<double>(
    valueListenable: insets,
    builder: (context, inset, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(viewInsets: EdgeInsets.only(bottom: inset)),
      child: child!,
    ),
    child: PircMotionScope(
      preference: PircMotionPreference.off,
      child: TickerMode(
        enabled: true,
        child: AdaptiveScaffold(
          destinations: _destinations,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          list: const SizedBox.expand(),
          content: const SizedBox.expand(key: Key('content')),
          side: side,
          onSideDismiss: side == null ? null : () {},
          canGoBack: onBack != null,
          onBack: onBack,
          placeholder: const SizedBox.expand(),
        ),
      ),
    ),
  ),
);

Future<void> _size(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  await tester.pump();
}

void main() {
  tearDown(() {
    final views = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final view in views) {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    }
  });

  testWidgets('IME inset changes do not rebuild an AdaptiveScaffold without '
      'an actionable side, and a closed side drops the dependency', (
    tester,
  ) async {
    await _size(tester, 700);
    final insets = ValueNotifier<double>(0);
    addTearDown(insets.dispose);
    await tester.pumpWidget(_app(insets: insets));
    await tester.pumpAndSettle();

    final counts = <Type, int>{};
    debugOnRebuildDirtyWidget = (element, _) {
      final type = element.widget.runtimeType;
      if (type == AdaptiveScaffold ||
          type.toString() == '_SideKeyboardWatcher') {
        counts.update(type, (value) => value + 1, ifAbsent: () => 1);
      }
    };
    try {
      for (final inset in [100.0, 200.0, 300.0, 100.0, 0.0]) {
        insets.value = inset;
        await tester.pump();
      }
      expect(counts, isEmpty);

      // With an actionable side the watcher follows the inset, but the
      // scaffold itself still does not rebuild per pixel.
      await tester.pumpWidget(
        _app(
          insets: insets,
          side: const SizedBox(key: Key('side')),
        ),
      );
      await tester.pumpAndSettle();
      counts.clear();
      for (final inset in [100.0, 300.0, 200.0]) {
        insets.value = inset;
        await tester.pump();
      }
      expect(counts[AdaptiveScaffold], isNull);
      expect(
        counts.values.fold<int>(0, (sum, value) => sum + value),
        greaterThan(0),
      );

      // Closing the side removes the inset dependency again.
      await tester.pumpWidget(_app(insets: insets));
      await tester.pumpAndSettle();
      counts.clear();
      for (final inset in [100.0, 300.0, 0.0]) {
        insets.value = inset;
        await tester.pump();
      }
      expect(counts, isEmpty);
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
  });

  testWidgets('edge back reads the live IME inset without rebuilding', (
    tester,
  ) async {
    await _size(tester, 375);
    final insets = ValueNotifier<double>(0);
    addTearDown(insets.dispose);
    var backs = 0;
    await tester.pumpWidget(_app(insets: insets, onBack: () => backs++));
    await tester.pumpAndSettle();

    insets.value = 300;
    await tester.pump();
    final blocked = await tester.startGesture(const Offset(5, 300));
    await blocked.moveBy(const Offset(190, 0));
    await blocked.up();
    await tester.pumpAndSettle();
    expect(backs, 0);

    insets.value = 0;
    await tester.pump();
    final allowed = await tester.startGesture(const Offset(5, 300));
    await allowed.moveBy(const Offset(190, 0));
    await allowed.up();
    await tester.pumpAndSettle();
    expect(backs, 1);
  });
}
