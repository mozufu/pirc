import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

/// Pumps an app whose MediaQuery comes from the platform view, so the
/// platform accessibility setting (not a MediaQuery override) drives motion.
Future<void> _pumpPlatformMotion(
  WidgetTester tester,
  PircMotionPreference preference,
  Widget home,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(375, 812);
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewInsets = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PircMotionScope(
      preference: preference,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: PircTheme.of(Brightness.light),
        home: Scaffold(body: home),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('motion policy', () {
    testWidgets(
      'menu: full fade+scale, reduced linear fade, system limit, off and midway change',
      (tester) async {
        final preference = ValueNotifier(PircMotionPreference.full);
        addTearDown(preference.dispose);
        await pumpPircMotion(
          tester,
          preference,
          Center(
            child: SelectHost<String>(
              fieldKey: const Key('field'),
              options: colorOptions(),
              initialValue: 'blue',
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        final fullOpacity = opacityAncestor(tester, find.byKey(menuKey));
        expect(fullOpacity, isNotNull);
        expect(fullOpacity!, greaterThan(0));
        expect(fullOpacity, lessThan(1));
        final transforms = find.ancestor(
          of: find.byKey(menuKey),
          matching: find.byType(Transform),
        );
        expect(transforms, findsOneWidget);
        expect(
          tester.widget<Transform>(transforms).transform.storage[0],
          lessThan(1),
        );
        await tester.pumpAndSettle();
        expect(opacityAncestor(tester, find.byKey(menuKey)), 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        preference.value = PircMotionPreference.reduced;
        await tester.pump();
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        final reducedOpacity = opacityAncestor(tester, find.byKey(menuKey));
        expect(reducedOpacity, closeTo(0.5, 0.1));
        expect(
          find.ancestor(
            of: find.byKey(menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.pumpAndSettle();
        expect(opacityAncestor(tester, find.byKey(menuKey)), 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        preference.value = PircMotionPreference.off;
        await tester.pump();
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(opacityAncestor(tester, find.byKey(menuKey)), 1);
        expect(
          find.ancestor(
            of: find.byKey(menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(menuKey), findsNothing);

        preference.value = PircMotionPreference.full;
        await tester.pump();
        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(opacityAncestor(tester, find.byKey(menuKey)), lessThan(1));
        preference.value = PircMotionPreference.off;
        await tester.pump();
        await tester.pump();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(opacityAncestor(tester, find.byKey(menuKey)), 1);
        expect(
          find.ancestor(
            of: find.byKey(menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(menuKey), findsNothing);
      },
    );

    testWidgets('system reduce-motion wins over full preference', (
      tester,
    ) async {
      await pumpPircMotion(
        tester,
        ValueNotifier(PircMotionPreference.full),
        Center(
          child: SelectHost<String>(
            fieldKey: const Key('field'),
            options: colorOptions(),
            initialValue: 'blue',
          ),
        ),
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final opacity = opacityAncestor(tester, find.byKey(menuKey));
      expect(opacity, closeTo(0.5, 0.1));
      expect(
        find.ancestor(
          of: find.byKey(menuKey),
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(opacityAncestor(tester, find.byKey(menuKey)), 1);
    });

    testWidgets(
      'menu: platform disableAnimations keeps the 150ms fade, app full',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        expect(SemanticsBinding.instance.disableAnimations, isTrue);
        final picked = <String>[];
        await _pumpPlatformMotion(
          tester,
          PircMotionPreference.full,
          Center(
            child: SelectHost<String>(
              fieldKey: const Key('field'),
              options: colorOptions(),
              initialValue: 'blue',
              onChanged: picked.add,
            ),
          ),
        );
        expect(
          MediaQuery.of(
            tester.element(find.byKey(const Key('field'))),
          ).disableAnimations,
          isTrue,
        );

        await tester.tap(find.byKey(const Key('field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(
          opacityAncestor(tester, find.byKey(menuKey)),
          closeTo(0.5, 0.02),
        );
        expect(
          find.ancestor(
            of: find.byKey(menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.pump(const Duration(milliseconds: 75));
        expect(opacityAncestor(tester, find.byKey(menuKey)), closeTo(1, 0.001));
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        expect(find.byKey(menuKey), findsOneWidget);
        expect(
          opacityAncestor(tester, find.byKey(menuKey)),
          closeTo(80 / 150, 0.05),
        );
        expect(
          find.ancestor(
            of: find.byKey(menuKey),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );
        await tester.pump(const Duration(milliseconds: 90));
        await tester.pump();
        expect(find.byKey(menuKey), findsNothing);

        // Proper dismissal: selecting an option still commits once and closes.
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Red').last);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(picked, ['red']);
      },
    );

    testWidgets(
      'sheet: platform disableAnimations keeps the 150ms fade, app full',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        expect(SemanticsBinding.instance.disableAnimations, isTrue);
        PircSelectResult<String>? result;
        await _pumpPlatformMotion(
          tester,
          PircMotionPreference.full,
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const Key('open-sheet'),
                onPressed: () async {
                  result = await showPircSelectSheet<String>(
                    context,
                    options: colorOptions(),
                    value: 'blue',
                    title: 'Sheet',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        expect(
          MediaQuery.of(
            tester.element(find.byKey(const Key('open-sheet'))),
          ).disableAnimations,
          isTrue,
        );

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(
          opacityAncestor(tester, find.byKey(sheetKey)),
          closeTo(0.5, 0.02),
        );
        expect(
          find.ancestor(
            of: find.byKey(sheetKey),
            matching: find.byType(FractionalTranslation),
          ),
          findsNothing,
        );
        await tester.pump(const Duration(milliseconds: 75));
        expect(
          opacityAncestor(tester, find.byKey(sheetKey)),
          closeTo(1, 0.001),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        expect(find.byKey(sheetKey), findsOneWidget);
        expect(
          opacityAncestor(tester, find.byKey(sheetKey)),
          closeTo(80 / 150, 0.05),
        );
        expect(
          find.ancestor(
            of: find.byKey(sheetKey),
            matching: find.byType(FractionalTranslation),
          ),
          findsNothing,
        );
        await tester.pump(const Duration(milliseconds: 90));
        await tester.pump();
        expect(find.byKey(sheetKey), findsNothing);
        expect(result, isA<PircCancelled<String>>());
      },
    );

    testWidgets('sheet: full slide+fade, reduced fade only and off instantly', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      await pumpPircMotion(
        tester,
        preference,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSelectSheet<String>(
                context,
                options: colorOptions(),
                value: 'blue',
                title: 'Sheet',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final opacity = opacityAncestor(tester, find.byKey(sheetKey));
      expect(opacity, isNotNull);
      expect(opacity!, greaterThan(0));
      expect(opacity, lessThan(1));
      final translation = find.ancestor(
        of: find.byKey(sheetKey),
        matching: find.byType(FractionalTranslation),
      );
      expect(translation, findsOneWidget);
      expect(
        tester.widget<FractionalTranslation>(translation).translation.dy,
        isNot(0),
      );
      await tester.pumpAndSettle();
      expect(opacityAncestor(tester, find.byKey(sheetKey)), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(opacityAncestor(tester, find.byKey(sheetKey)), closeTo(0.5, 0.1));
      expect(
        find.ancestor(
          of: find.byKey(sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(opacityAncestor(tester, find.byKey(sheetKey)), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      preference.value = PircMotionPreference.off;
      await tester.pump();
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      expect(find.byKey(sheetKey), findsOneWidget);
      expect(opacityAncestor(tester, find.byKey(sheetKey)), 1);
      expect(
        find.ancestor(
          of: find.byKey(sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(sheetKey), findsNothing);
    });

    testWidgets('option row color transition follows the policy', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      await pumpPircMotion(
        tester,
        preference,
        const PircOptionRow(label: 'Row', selected: true),
      );
      AnimatedContainer animated() =>
          tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      expect(animated().duration, PircMotion.fast);
      expect(animated().curve, PircMotion.ease);

      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      expect(animated().duration, PircMotion.fast);
      expect(animated().curve, Curves.linear);

      preference.value = PircMotionPreference.off;
      await tester.pump();
      expect(animated().duration, Duration.zero);
    });
  });
}
