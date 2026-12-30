import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _button = ValueKey('thread-send');
const _field = ValueKey('thread-composer-field');
const _arrow = ValueKey('thread-send-arrow');
const _stop = ValueKey('thread-stop-icon');

Widget _app(
  Widget child, {
  PircMotionPreference motion = PircMotionPreference.full,
  bool systemReduced = false,
}) => PircMotionScope(
  preference: motion,
  child: MaterialApp(
    theme: appTheme(Brightness.light),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(
          disableAnimations: systemReduced || media.disableAnimations,
        ),
        child: child!,
      );
    },
    home: Scaffold(body: child),
  ),
);

Future<void> _pump(
  WidgetTester tester, {
  VoidCallback? onStop,
  bool stopping = false,
  Future<bool> Function(String body)? onSend,
  TextEditingController? controller,
  bool enabled = true,
  PircMotionPreference motion = PircMotionPreference.full,
  bool systemReduced = false,
  List<Widget> tools = const [],
  Widget? above,
}) => tester.pumpWidget(
  _app(
    ThreadComposer(
      key: const ValueKey('thread-composer'),
      hint: 'Message',
      controller: controller,
      onSend: onSend ?? (_) async => true,
      onStop: onStop,
      stopping: stopping,
      enabled: enabled,
      tools: tools,
      above: above,
    ),
    // The composer tests always keep the same root so changing a prop keeps
    // the field state, draft and focus.
    motion: motion,
    systemReduced: systemReduced,
  ),
);

bool _fieldHasFocus(WidgetTester tester) {
  final editable = tester.widget<EditableText>(
    find.descendant(
      of: find.byKey(_field),
      matching: find.byType(EditableText),
    ),
  );
  return editable.focusNode.hasFocus;
}

double? _opacity(WidgetTester tester, Key key) {
  final finder = find.byKey(key);
  if (finder.evaluate().isEmpty) return null;
  return tester.widget<Opacity>(finder).opacity;
}

List<Matrix4> _transforms(WidgetTester tester, Key key) => [
  for (final transform in tester.widgetList<Transform>(
    find.descendant(of: find.byKey(key), matching: find.byType(Transform)),
  ))
    transform.transform,
];

double _y(Matrix4 matrix) => matrix.getTranslation().y;
double _scale(Matrix4 matrix) => matrix.entry(0, 0);
double _rotation(Matrix4 matrix) =>
    math.atan2(matrix.entry(1, 0), matrix.entry(0, 0));

void main() {
  testWidgets('one button: Stop with an empty field, Send with text', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final sent = <String>[];
    var stops = 0;
    await _pump(
      tester,
      controller: controller,
      onSend: (body) async {
        sent.add(body);
        return true;
      },
      onStop: () => stops++,
      tools: [
        IconButton(
          key: const ValueKey('attach'),
          onPressed: () {},
          icon: const Icon(Icons.attach_file),
        ),
      ],
      above: const Text('Targets', key: ValueKey('above')),
    );
    expect(find.byTooltip('Stop this reply'), findsOneWidget);
    expect(find.byTooltip('Send'), findsNothing);
    await tester.tap(find.byKey(_field));
    await tester.pump();

    // Spaces are not text.
    await tester.enterText(find.byKey(_field), '  ');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Stop this reply'), findsOneWidget);

    await tester.enterText(find.byKey(_field), 'More to say');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Send'), findsOneWidget);
    expect(find.byTooltip('Stop this reply'), findsNothing);
    expect(find.byKey(_button), findsOneWidget);
    expect(find.byType(IconButton), findsNWidgets(2));
    expect(find.byKey(const ValueKey('above')), findsOneWidget);

    await tester.tap(find.byKey(_button));
    await tester.pump();
    expect(sent, ['More to say']);
    expect(controller.text, isEmpty);
    expect(find.byTooltip('Stop this reply'), findsOneWidget);
    // The second tap of a double tap does not stop (P82).
    await tester.tap(find.byKey(_button));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(_button));
    await tester.pump();
    expect(stops, 0);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(_button));
    await tester.pump();
    expect(stops, 1);
    expect(_fieldHasFocus(tester), isTrue);
  });

  testWidgets('stopping is disabled, shows its label and stops once', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var stops = 0;
    await _pump(tester, controller: controller, onStop: () => stops++);
    await tester.tap(find.byKey(_field));
    await tester.pump();
    await _pump(
      tester,
      controller: controller,
      onStop: () => stops++,
      stopping: true,
    );
    await tester.pump(const Duration(seconds: 1));

    expect(find.byTooltip('Stopping reply…'), findsOneWidget);
    expect(find.byTooltip('Stop this reply'), findsNothing);
    expect(tester.widget<IconButton>(find.byKey(_button)).onPressed, isNull);
    expect(tester.widget<TextField>(find.byKey(_field)).enabled, isTrue);
    expect(_fieldHasFocus(tester), isTrue);
    expect(find.byKey(_stop), findsOneWidget);
    expect(find.byKey(_arrow), findsNothing);
    await tester.tap(find.byKey(_button), warnIfMissed: false);
    await tester.pump();
    expect(stops, 0);

    // With text the button is Send again while the stop is under way.
    await tester.enterText(find.byKey(_field), 'Still here');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Send'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(_button)).onPressed, isNotNull);
  });

  testWidgets(
    'keyboard submit sends text and never stops',
    (tester) async {
      final controller = TextEditingController(text: 'Draft');
      addTearDown(controller.dispose);
      var sends = 0;
      var stops = 0;
      await _pump(
        tester,
        controller: controller,
        onSend: (_) async {
          sends++;
          return true;
        },
        onStop: () => stops++,
      );
      await tester.tap(find.byKey(_field));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(sends, 1);
      expect(stops, 0);
      expect(controller.text, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('full motion: arrow leaves in 150ms and stop springs in 250ms', (
    tester,
  ) async {
    await _pump(tester);
    expect(_opacity(tester, _arrow), 1);
    expect(_opacity(tester, _stop), isNull);

    await _pump(tester, onStop: () {});
    await tester.pump(const Duration(milliseconds: 75));

    final arrow = _opacity(tester, _arrow)!;
    expect(arrow, inExclusiveRange(0, 1));
    final arrowTransforms = _transforms(tester, _arrow);
    expect(_y(arrowTransforms[0]), inExclusiveRange(-8, 0));
    expect(_scale(arrowTransforms[1]), inExclusiveRange(0.6, 1));

    final stop = _opacity(tester, _stop)!;
    expect(stop, inExclusiveRange(0, 1));
    final stopTransforms = _transforms(tester, _stop);
    expect(_rotation(stopTransforms[0]), inExclusiveRange(-math.pi / 4, 0));
    expect(_scale(stopTransforms[1]), inExclusiveRange(0.5, 1));

    // 150ms: the arrow is gone; the stop icon is still settling.
    await tester.pump(const Duration(milliseconds: 75));
    expect(_opacity(tester, _arrow), isNull);
    expect(_opacity(tester, _stop), isNotNull);

    // Another 100ms completes the 250ms stop spring.
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester, _stop), 1);
    final settled = _transforms(tester, _stop);
    expect(_rotation(settled[0]), closeTo(0, 1e-9));
    expect(_scale(settled[1]), closeTo(1, 1e-9));
    await tester.pump(const Duration(seconds: 1));
    expect(_opacity(tester, _stop), 1);
  });

  testWidgets(
    'reduced motion fades only over 150ms without movement or rotation',
    (tester) async {
      await _pump(tester, motion: PircMotionPreference.reduced);
      await _pump(tester, motion: PircMotionPreference.reduced, onStop: () {});
      await tester.pump(const Duration(milliseconds: 75));

      expect(_opacity(tester, _arrow), closeTo(0.5, 0.05));
      expect(_opacity(tester, _stop), closeTo(0.5, 0.05));
      final arrow = _transforms(tester, _arrow);
      expect(_y(arrow[0]), 0);
      expect(_scale(arrow[1]), 1);
      final stop = _transforms(tester, _stop);
      expect(_rotation(stop[0]), 0);
      expect(_scale(stop[1]), 1);

      await tester.pump(const Duration(milliseconds: 75));
      expect(_opacity(tester, _arrow), isNull);
      expect(_opacity(tester, _stop), 1);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_opacity(tester, _stop), 1);
    },
  );

  testWidgets('system reduced motion keeps the 150ms linear fade', (
    tester,
  ) async {
    await _pump(tester, motion: PircMotionPreference.full, systemReduced: true);
    await _pump(
      tester,
      motion: PircMotionPreference.full,
      systemReduced: true,
      onStop: () {},
    );
    await tester.pump(const Duration(milliseconds: 75));

    expect(_opacity(tester, _arrow), closeTo(0.5, 0.05));
    expect(_opacity(tester, _stop), closeTo(0.5, 0.05));
    expect(_y(_transforms(tester, _arrow)[0]), 0);
    expect(_rotation(_transforms(tester, _stop)[0]), 0);

    await tester.pump(const Duration(milliseconds: 75));
    expect(_opacity(tester, _arrow), isNull);
    expect(_opacity(tester, _stop), 1);
  });

  testWidgets('off motion swaps the icons immediately', (tester) async {
    await _pump(tester, motion: PircMotionPreference.off);
    await _pump(tester, motion: PircMotionPreference.off, onStop: () {});
    await tester.pump();

    expect(_opacity(tester, _arrow), isNull);
    expect(_opacity(tester, _stop), 1);
    final stop = _transforms(tester, _stop);
    expect(_rotation(stop[0]), 0);
    expect(_scale(stop[1]), 1);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_opacity(tester, _arrow), isNull);
    expect(_opacity(tester, _stop), 1);
    expect(_rotation(_transforms(tester, _stop)[0]), 0);
    expect(find.byTooltip('Stop this reply'), findsOneWidget);
  });

  testWidgets('mid-morph only one button, semantic and hit target remains', (
    tester,
  ) async {
    final semanticsHandle = tester.ensureSemantics();
    var sends = 0;
    var stops = 0;
    await _pump(
      tester,
      onSend: (_) async {
        sends++;
        return true;
      },
    );
    await _pump(
      tester,
      onSend: (_) async {
        sends++;
        return true;
      },
      onStop: () => stops++,
    );
    await tester.pump(const Duration(milliseconds: 75));

    expect(find.byKey(_arrow), findsOneWidget);
    expect(find.byKey(_stop), findsOneWidget);
    expect(find.byType(IconButton), findsOneWidget);
    expect(find.byKey(_button), findsOneWidget);
    final node = tester.getSemantics(find.byKey(_button));
    expect(node.tooltip, 'Stop this reply');
    expect(node.label, isEmpty);
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: find.byKey(_arrow),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isTrue,
    );
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: find.byKey(_stop),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isTrue,
    );

    // The button takes no stop for half a second after it turned (P82).
    await tester.tap(find.byKey(_button));
    await tester.pump();
    expect(stops, 0);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(_button));
    await tester.pump();
    expect(stops, 1);
    expect(sends, 0);
    semanticsHandle.dispose();
  });

  testWidgets('returning from stop restores the send arrow', (tester) async {
    await _pump(tester, onStop: () {});
    expect(find.byKey(_stop), findsOneWidget);
    expect(find.byKey(_arrow), findsNothing);
    await _pump(tester);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(_arrow), findsOneWidget);
    expect(find.byKey(_stop), findsNothing);
    expect(find.byTooltip('Send'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(_button)).onPressed, isNull);
  });
}
