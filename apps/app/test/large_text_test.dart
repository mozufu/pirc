import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// A small phone at double text size, in [locale].
Future<void> _pump(
  WidgetTester tester,
  FakeGateway gateway,
  String location,
  Locale locale,
) async {
  // The fonts people read in: the test font is far wider.
  await tester.runAsync(loadReadingFonts);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  tester.platformDispatcher.localesTestValue = [locale];
  tester.platformDispatcher.localeTestValue = locale;
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await pumpApp(
    tester,
    gateway: gateway,
    width: 360,
    height: 640,
    location: location,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
}

/// [finder]'s text is laid out on one line and inside [within].
void _whole(WidgetTester tester, Finder finder, Finder within) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: finder, matching: find.byType(RichText)).first,
  );
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: paragraph.text.toPlainText().length,
    ),
  );
  expect({for (final box in boxes) box.top}, hasLength(1), reason: 'one line');
  expect(
    paragraph.size.height,
    greaterThanOrEqualTo(
      paragraph.getMaxIntrinsicHeight(double.infinity) - 0.5,
    ),
    reason: 'no line is squeezed',
  );
  final text = tester.getRect(finder);
  final outer = tester.getRect(within);
  expect(text.top, greaterThanOrEqualTo(outer.top - 0.5));
  expect(text.bottom, lessThanOrEqualTo(outer.bottom + 0.5));
}

void main() {
  for (final locale in const [Locale('en'), Locale('zh', 'TW')]) {
    final language = locale.languageCode;

    appTest('at double size every day of the month keeps both digits '
        '($language)', (tester) async {
      final gateway = WorkFixture().install();
      gateway.json['GET /api/calendar'] = (_) => {
        'items': <Object?>[],
        'nextCursor': null,
      };
      gateway.json['GET /api/schedules'] = (_) => {'schedules': <Object?>[]};
      await _pump(tester, gateway, '/calendar', locale);

      for (final day in ['10', '22', '28']) {
        final number = find.text(day).first;
        await tester.ensureVisible(number);
        await tester.pumpAndSettle();
        _whole(
          tester,
          number,
          find.ancestor(of: number, matching: find.byType(Container)).first,
        );
      }
      expect(tester.takeException(), isNull);
    });

    appTest('at double size the second line of a list header is whole '
        '($language)', (tester) async {
      await _pump(tester, ConversationFixture().install(), '/chat', locale);

      final bar = find.byType(PircTopBar);
      final texts = find.descendant(of: bar, matching: find.byType(RichText));
      for (final element in texts.evaluate()) {
        final line = find.byElementPredicate((e) => e == element);
        expect(
          tester.getRect(line).bottom,
          lessThanOrEqualTo(tester.getRect(bar).bottom + 0.5),
          reason: (element.widget as RichText).text.toPlainText(),
        );
      }
      expect(texts.evaluate().length, greaterThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
    });

    appTest('at double size a profile chip holds its text ($language)', (
      tester,
    ) async {
      await _pump(
        tester,
        ConversationFixture().install(),
        '/chat?open=pot:p-butler&side=profile',
        locale,
      );

      final label = find.textContaining(language == 'en' ? 'Hosts' : '主持');
      _whole(
        tester,
        label,
        find.ancestor(of: label, matching: find.byType(Container)).first,
      );
    });
  }
}
