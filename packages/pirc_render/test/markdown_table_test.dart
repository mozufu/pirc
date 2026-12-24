import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

const _good =
    'Before the table.\n\n'
    '| Name | Qty | Price |\n|---|---|---|\n| apple | 3 | 1.20 |\n\n'
    'After the table.';

Widget _host(
  String source, {
  bool streaming = false,
  double? previewMaxHeight,
}) => MaterialApp(
  theme: renderTestTheme(),
  home: Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(
        width: 390,
        child: NativeMarkdown(
          source: source,
          streaming: streaming,
          previewMaxHeight: previewMaxHeight,
          onPreviewOverflowChanged: previewMaxHeight == null ? null : (_) {},
        ),
      ),
    ),
  ),
);

bool _shows(String text) =>
    find.textContaining(text, findRichText: true).evaluate().isNotEmpty;

void main() {
  for (final (name, previewMaxHeight) in [('whole', null), ('folded', 300.0)]) {
    testWidgets(
      'a $name message shows a table with mismatched columns as text',
      (tester) async {
        for (final delimiter in ['|---|---|', '|---|---|---|---|']) {
          final source = _good.replaceFirst('|---|---|---|', delimiter);
          await tester.pumpWidget(
            _host(source, previewMaxHeight: previewMaxHeight),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(Table), findsNothing);
          for (final text in [
            'Before the table.',
            '| Name | Qty | Price |',
            delimiter,
            '| apple | 3 | 1.20 |',
            'After the table.',
          ]) {
            expect(
              _shows(text),
              isTrue,
              reason: '$name message is missing "$text"',
            );
          }
        }
      },
    );

    testWidgets('a $name message stays visible as a good table streams in', (
      tester,
    ) async {
      final delimiterAt = _good.indexOf('|---');
      final prefix = _good.substring(0, delimiterAt);
      await tester.pumpWidget(
        _host(prefix, streaming: true, previewMaxHeight: previewMaxHeight),
      );
      await tester.pumpAndSettle();
      expect(_shows('Before the table.'), isTrue);
      var source = prefix;
      for (var index = delimiterAt; index < _good.length; index++) {
        source += _good[index];
        await tester.pumpWidget(
          _host(source, streaming: true, previewMaxHeight: previewMaxHeight),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(
          _shows('Before the table.'),
          isTrue,
          reason: '$name message disappeared at "${source.split('\n').last}"',
        );
      }
      await tester.pumpAndSettle();
      expect(find.byType(Table), findsOneWidget);
      expect(_shows('After the table.'), isTrue);
    });

    testWidgets('a $name message still renders a table with matching columns', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_good, previewMaxHeight: previewMaxHeight));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Table), findsOneWidget);
      expect(find.byType(TableCell), findsNWidgets(6));
      for (final text in [
        'Before the table.',
        'Name',
        'Qty',
        'Price',
        'apple',
        '1.20',
        'After the table.',
      ]) {
        expect(
          _shows(text),
          isTrue,
          reason: '$name message is missing "$text"',
        );
      }
    });
  }
}
