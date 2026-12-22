import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/chat/thread_cards.dart';
import 'package:pirc_app/src/conversation_card_layout.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _surface = ValueKey('decision-card-surface');
const _decidedSurface = ValueKey('decided-line-surface');

Future<void> _pumpCard(
  WidgetTester tester,
  Widget child, {
  double width = 900,
  double left = 60,
  double textScale = 1.0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(Brightness.light),
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: appChild!,
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.only(left: left, top: 24),
            child: child,
          ),
        ),
      ),
    ),
  );
}

DecisionCard _decision({VoidCallback? onPressed}) => DecisionCard(
  title: 'Butler wants to use Claude Opus',
  body: 'Tidy the API docs · Three specs disagree',
  inlineMeta: r'Estimated $0.30',
  inlineActionLabel: 'Review',
  onInlineAction: onPressed ?? () {},
  onTap: () {},
);

void main() {
  testWidgets('a decision card caps its width on wide windows, stays on the '
      'leading edge and places cost and Review inline when they fit', (
    tester,
  ) async {
    await _pumpCard(tester, _decision());

    final surface = find.byKey(_surface);
    final rect = tester.getRect(surface);
    expect(rect.left, closeTo(60, 0.1));
    expect(rect.width, closeTo(conversationCardMaxWidth, 0.1));

    final decoration =
        tester.widget<DecoratedBox>(surface).decoration as BoxDecoration;
    expect(decoration.boxShadow, isNotEmpty);
    expect(decoration.border, isNull);

    final meta = tester.getRect(find.text(r'Estimated $0.30'));
    final review = tester.getRect(find.widgetWithText(FilledButton, 'Review'));
    expect(meta.right, lessThanOrEqualTo(review.left - 12 + 0.5));
    expect((meta.center.dy - review.center.dy).abs(), lessThan(1));
    expect(review.right, closeTo(rect.right - 16, 0.5));
    expect(review.bottom, closeTo(rect.bottom - 14, 0.5));
  });

  testWidgets('a narrow or large-text decision card wraps the cost above the '
      'trailing Review button', (tester) async {
    for (final (width, scale) in [(320.0, 1.0), (900.0, 2.0)]) {
      await _pumpCard(tester, _decision(), width: width, textScale: scale);
      expect(tester.takeException(), isNull);
      final surface = find.byKey(_surface);
      final rect = tester.getRect(surface);
      expect(rect.left, closeTo(60, 0.1));
      expect(rect.width, lessThanOrEqualTo(width - 60));
      expect(rect.width, lessThanOrEqualTo(conversationCardMaxWidth));
      final meta = tester.getRect(find.text(r'Estimated $0.30'));
      final review = tester.getRect(
        find.widgetWithText(FilledButton, 'Review'),
      );
      expect(meta.right, lessThan(rect.right));
      expect(review.top, greaterThanOrEqualTo(meta.bottom));
      expect(review.right, closeTo(rect.right - 16, 0.5));
      expect(review.bottom, closeTo(rect.bottom - 14, 0.5));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a decided line is capped, bordered without a shadow and its '
      'small result glyph is optically centred with the text', (tester) async {
    await _pumpCard(
      tester,
      const DecidedLine(text: r'Approved · $10.00 more this month'),
    );

    final surface = find.byKey(_decidedSurface);
    final rect = tester.getRect(surface);
    expect(rect.left, closeTo(60, 0.1));
    expect(rect.width, closeTo(conversationCardMaxWidth, 0.1));

    final material = tester.widget<Material>(surface);
    final shape = material.shape! as RoundedRectangleBorder;
    final side = shape.side;
    expect(side.width, PircSize.strokeBorder);
    expect(side.color, PircTheme.colors(Brightness.light)['line.default']);
    expect(material.elevation, 0);

    expect(find.text('✓'), findsNothing);
    final icon = find.byIcon(LucideIcons.check);
    expect(icon, findsOneWidget);
    final iconRect = tester.getRect(icon);
    final textRect = tester.getRect(
      find.text(r'Approved · $10.00 more this month'),
    );
    expect((iconRect.center.dy - textRect.center.dy).abs(), lessThan(0.6));
    expect(iconRect.right, lessThan(textRect.left));
  });
}
