import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

void main() {
  Future<void> pumpBanner(
    WidgetTester tester,
    Widget banner, {
    PircMotionPreference preference = PircMotionPreference.full,
    bool disableAnimations = false,
    Size size = const Size(375, 812),
  }) async {
    await pumpPirc(
      tester,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [banner],
      ),
      preference: preference,
      disableAnimations: disableAnimations,
      size: size,
    );
  }

  group('PircStatusBanner', () {
    testWidgets('the four kinds use their token fills and text colours', (
      tester,
    ) async {
      const samples = {
        PircStatusBannerKind.normal: (
          'surface.subtle',
          'text.secondary',
          'text.primary',
        ),
        PircStatusBannerKind.info: (
          'accent.soft',
          'accent.onSoft',
          'accent.onSoft',
        ),
        PircStatusBannerKind.warning: (
          'status.warningSoft',
          'text.warning',
          'text.warning',
        ),
        PircStatusBannerKind.danger: (
          'status.dangerSoft',
          'status.danger',
          'status.danger',
        ),
      };
      for (final MapEntry(:key, :value) in samples.entries) {
        await pumpBanner(
          tester,
          PircStatusBanner(
            key: const Key('banner'),
            kind: key,
            icon: const Icon(LucideIcons.info),
            title: 'Lead.',
            message: ' Support text.',
            detail: 'More detail.',
          ),
        );
        final colors = PircTheme.colors(Brightness.light);
        final material = tester.widget<Material>(
          find.descendant(
            of: find.byKey(const Key('banner')),
            matching: find.byType(Material),
          ),
        );
        expect(material.color, colors[value.$1], reason: key.name);
        final rich = tester.widget<Text>(
          find.byWidgetPredicate(
            (widget) => widget is Text && widget.textSpan != null,
          ),
        );
        expect(rich.textSpan!.toPlainText(), 'Lead. Support text.');
        final base = colors[value.$2];
        expect(rich.style?.color, base);
        final titleSpan =
            (rich.textSpan! as TextSpan).children!.first as TextSpan;
        expect(titleSpan.style?.color, colors[value.$3]);
        expect(
          tester.widget<Text>(find.text('More detail.')).style?.color,
          base,
        );
        final iconTheme = tester.widget<IconTheme>(
          find.descendant(
            of: find.byKey(const Key('banner')),
            matching: find.byType(IconTheme),
          ),
        );
        expect(iconTheme.data.color, base);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('actions wrap in a narrow window, dismiss runs once and '
        'liveRegion is optional', (tester) async {
      var dismiss = 0;
      await pumpBanner(
        tester,
        PircStatusBanner(
          key: const Key('banner'),
          kind: PircStatusBannerKind.warning,
          icon: const Icon(LucideIcons.triangleAlert),
          title: 'Update available',
          detail: 'A high-severity advisory affects this app.',
          actions: [
            TextButton(
              key: const Key('first-action'),
              onPressed: () {},
              child: const Text('View release notes'),
            ),
            TextButton(
              key: const Key('second-action'),
              onPressed: () {},
              child: const Text('Reload this page'),
            ),
          ],
          onDismiss: () => dismiss++,
          dismissTooltip: 'Hide advisory',
          dismissKey: const Key('dismiss'),
          liveRegion: true,
        ),
        size: const Size(320, 800),
      );
      final first = tester.getRect(find.byKey(const Key('first-action')));
      final second = tester.getRect(find.byKey(const Key('second-action')));
      expect(second.top, greaterThanOrEqualTo(first.bottom - 0.01));
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Hide advisory'), findsOneWidget);
      await tester.tap(find.byKey(const Key('dismiss')));
      expect(dismiss, 1);
      expect(
        find.descendant(
          of: find.byKey(const Key('banner')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('Update available')), findsOneWidget);
    });
  });

  group('PircStatusBannerSlot', () {
    testWidgets('expands and collapses with standard, reverses and keeps '
        'the last content during exit', (tester) async {
      var shown = false;
      StateSetter? setHostState;
      await pumpPirc(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Column(
              children: [
                PircStatusBannerSlot(
                  child: shown
                      ? const PircStatusBanner(
                          key: Key('banner'),
                          title: 'Offline',
                          detail: 'Your draft is kept.',
                        )
                      : null,
                ),
                const Expanded(child: SizedBox()),
              ],
            );
          },
        ),
      );
      expect(tester.getSize(find.byType(PircStatusBannerSlot)).height, 0);
      expect(find.byKey(const Key('banner')), findsNothing);

      setHostState!(() => shown = true);
      await tester.pump();
      expect(tester.getSize(find.byType(PircStatusBannerSlot)).height, 0);
      final natural = tester.getSize(find.byKey(const Key('banner'))).height;
      expect(natural, greaterThan(0));
      await tester.pump(PircMotion.standard ~/ 2);
      expect(
        tester.getSize(find.byType(PircStatusBannerSlot)).height,
        closeTo(natural * PircMotion.standardCurve.transform(0.5), 0.01),
      );
      await tester.pump(PircMotion.standard);
      expect(
        tester.getSize(find.byType(PircStatusBannerSlot)).height,
        closeTo(natural, 0.01),
      );

      // Exit keeps the last content while the slot clips shut.
      setHostState!(() => shown = false);
      await tester.pump();
      expect(
        tester.getSize(find.byType(PircStatusBannerSlot)).height,
        closeTo(natural, 0.01),
      );
      expect(find.text('Offline'), findsOneWidget);
      await tester.pump(PircMotion.standard ~/ 2);
      expect(
        tester.getSize(find.byType(PircStatusBannerSlot)).height,
        closeTo(natural * (1 - PircMotion.standardCurve.transform(0.5)), 0.01),
      );
      expect(find.text('Offline'), findsOneWidget);
      await tester.pump(PircMotion.standard);
      expect(tester.getSize(find.byType(PircStatusBannerSlot)).height, 0);
      expect(find.byKey(const Key('banner')), findsNothing);

      // Reversing mid-open returns toward zero.
      setHostState!(() => shown = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final opening = tester.getSize(find.byType(PircStatusBannerSlot)).height;
      expect(opening, greaterThan(0));
      expect(opening, lessThan(natural));
      setHostState!(() => shown = false);
      await tester.pump();
      await tester.pump(PircMotion.standard ~/ 2);
      final reversing = tester
          .getSize(find.byType(PircStatusBannerSlot))
          .height;
      expect(reversing, greaterThan(0));
      expect(reversing, lessThan(opening));
      expect(find.text('Offline'), findsOneWidget);
      await tester.pump(PircMotion.standard);
      expect(tester.getSize(find.byType(PircStatusBannerSlot)).height, 0);
    });

    testWidgets('reduced motion changes layout directly and only fades', (
      tester,
    ) async {
      var shown = false;
      StateSetter? setHostState;
      await pumpPirc(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Column(
              children: [
                PircStatusBannerSlot(
                  child: shown
                      ? const PircStatusBanner(
                          key: Key('banner'),
                          title: 'Offline',
                        )
                      : null,
                ),
                const Expanded(child: SizedBox()),
              ],
            );
          },
        ),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      double opacity() => tester
          .widget<Opacity>(
            find.ancestor(
              of: find.byKey(const Key('banner')),
              matching: find.byType(Opacity),
            ),
          )
          .opacity;
      double height() =>
          tester.getSize(find.byType(PircStatusBannerSlot)).height;

      setHostState!(() => shown = true);
      await tester.pump();
      final natural = tester.getSize(find.byKey(const Key('banner'))).height;
      expect(height(), closeTo(natural, 0.01));
      expect(opacity(), 0);
      await tester.pump(const Duration(milliseconds: 75));
      expect(opacity(), closeTo(0.5, 0.02));
      expect(height(), closeTo(natural, 0.01));
      await tester.pump(const Duration(milliseconds: 75));
      expect(opacity(), 1);
      expect(height(), closeTo(natural, 0.01));

      setHostState!(() => shown = false);
      await tester.pump();
      expect(height(), closeTo(natural, 0.01));
      expect(opacity(), 1);
      await tester.pump(const Duration(milliseconds: 75));
      expect(opacity(), closeTo(0.5, 0.02));
      expect(height(), closeTo(natural, 0.01));
      await tester.pump(const Duration(milliseconds: 75));
      expect(height(), 0);
      expect(find.byKey(const Key('banner')), findsNothing);
    });

    testWidgets('motion off jumps straight to each end state', (tester) async {
      var shown = false;
      StateSetter? setHostState;
      await pumpPirc(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Column(
              children: [
                PircStatusBannerSlot(
                  child: shown
                      ? const PircStatusBanner(
                          key: Key('banner'),
                          title: 'Offline',
                        )
                      : null,
                ),
                const Expanded(child: SizedBox()),
              ],
            );
          },
        ),
        preference: PircMotionPreference.off,
      );
      setHostState!(() => shown = true);
      await tester.pump();
      final natural = tester.getSize(find.byKey(const Key('banner'))).height;
      expect(
        tester.getSize(find.byType(PircStatusBannerSlot)).height,
        closeTo(natural, 0.01),
      );
      setHostState!(() => shown = false);
      await tester.pump();
      expect(tester.getSize(find.byType(PircStatusBannerSlot)).height, 0);
      expect(find.byKey(const Key('banner')), findsNothing);
    });
  });
}
