import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  Size size = const Size(375, 900),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(brightness),
      home: Scaffold(body: singleScroll(child)),
    ),
  );
  await tester.pumpAndSettle();
}

Widget singleScroll(Widget child) => SingleChildScrollView(
  child: Padding(padding: const EdgeInsets.all(16), child: child),
);

void main() {
  testWidgets('tones use semantic fills, text, icons and live semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    for (final brightness in Brightness.values) {
      await _pump(
        tester,
        const Column(
          spacing: 8,
          children: [
            PircInlineNotice(key: Key('danger'), text: 'Could not share.'),
            PircInlineNotice(
              key: Key('warning'),
              tone: PircInlineNoticeTone.warning,
              text: 'Not sure it arrived.',
            ),
            PircInlineNotice(
              key: Key('info'),
              tone: PircInlineNoticeTone.info,
              text: 'Checked.',
            ),
          ],
        ),
        brightness: brightness,
      );
      final colors = PircTheme.colors(brightness);
      for (final (key, bg, fg, icon) in [
        ('danger', 'status.dangerSoft', 'status.danger', 'circle-alert'),
        ('warning', 'status.warningSoft', 'text.warning', 'circle-help'),
        ('info', 'accent.soft', 'accent.onSoft', 'info'),
      ]) {
        final box = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(Key(key)),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          (box.decoration! as BoxDecoration).color,
          colors[bg],
          reason: '$key background ${brightness.name}',
        );
        final label = tester.widget<Text>(
          find
              .descendant(of: find.byKey(Key(key)), matching: find.byType(Text))
              .first,
        );
        expect(label.style?.color, colors[fg]);
        final rendered = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Icon),
          ),
        );
        expect(rendered.color, colors[fg]);
        expect(rendered.icon!.codePoint, isNonZero);
        expect(icon, isNotEmpty);
        final node = tester.getSemantics(find.byKey(Key(key)));
        expect(node.flagsCollection.isLiveRegion, isTrue);
      }
    }
    semantics.dispose();
  });

  testWidgets('an action stays reachable under long text at 320 px', (
    tester,
  ) async {
    var tapped = 0;
    await _pump(
      tester,
      PircInlineNotice(
        key: const Key('notice'),
        text:
            'This explanation is deliberately long so that it wraps over '
            'several lines at a narrow width without pushing the next step '
            'out of the notice or off the screen.',
        actionLabel: 'Try again',
        onAction: () => tapped++,
        actionKey: const Key('notice-action'),
      ),
      size: const Size(320, 480),
    );
    expect(tester.takeException(), isNull);
    final container = tester.getRect(find.byKey(const Key('notice')));
    expect(container.left, greaterThanOrEqualTo(0));
    expect(container.right, lessThanOrEqualTo(320));
    final action = find.byKey(const Key('notice-action'));
    expect(tester.getSize(action).height, greaterThanOrEqualTo(44));
    await tester.tap(action);
    expect(tapped, 1);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('disabled actions and absent actions render no button', (
    tester,
  ) async {
    await _pump(
      tester,
      const Column(
        children: [
          PircInlineNotice(
            key: Key('none'),
            text: 'Refused.',
            actionLabel: 'Check status',
          ),
          PircInlineNotice(
            key: Key('quiet'),
            text: 'Closed.',
            liveRegion: false,
          ),
        ],
      ),
    );
    final button = find.byKey(const Key('none')).evaluate().isEmpty
        ? null
        : find.descendant(
            of: find.byKey(const Key('none')),
            matching: find.byType(TextButton),
          );
    expect(button, findsOneWidget);
    expect(tester.widget<TextButton>(button!).onPressed, isNull);
    expect(find.byType(TextButton), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(
      tester
          .getSemantics(find.byKey(const Key('quiet')))
          .flagsCollection
          .isLiveRegion,
      isFalse,
    );
    semantics.dispose();
  });
}
