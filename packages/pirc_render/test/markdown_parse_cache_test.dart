import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';
// ignore: implementation_imports
import 'package:pirc_render/src/markdown_selection.dart';

import 'support/render_theme.dart';

Iterable<Color?> _spanColors(InlineSpan span) sync* {
  if (span is! TextSpan) return;
  yield span.style?.color;
  for (final child in span.children ?? const <InlineSpan>[]) {
    yield* _spanColors(child);
  }
}

class _LocaleDelegate extends LocalizationsDelegate<Locale> {
  const _LocaleDelegate();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<Locale> load(Locale locale) => SynchronousFuture(locale);
  @override
  bool shouldReload(covariant LocalizationsDelegate<Locale> old) => false;
}

class _WidgetsDelegate extends LocalizationsDelegate<WidgetsLocalizations> {
  const _WidgetsDelegate();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<WidgetsLocalizations> load(Locale locale) =>
      SynchronousFuture(const DefaultWidgetsLocalizations());
  @override
  bool shouldReload(
    covariant LocalizationsDelegate<WidgetsLocalizations> old,
  ) => false;
}

class _LocaleBuilder extends MarkdownElementBuilder {
  _LocaleBuilder(this.seen);
  final List<String> seen;
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tag = Localizations.localeOf(context).toLanguageTag();
    seen.add(tag);
    return Text(tag);
  }
}

void main() {
  final parses = <String>[];
  setUp(() {
    parses.clear();
    debugOnMarkdownParse = parses.add;
  });
  tearDown(() => debugOnMarkdownParse = null);

  testWidgets(
    'completed markdown keeps its parse tree across IME, theme and scale changes',
    (tester) async {
      addTearDown(() {
        tester.view.resetViewInsets();
        tester.view.resetPadding();
      });
      const source = 'COMPLETED **bold**\n\n[link](https://example.test/a)';
      late StateSetter setHost;
      var theme = renderTestTheme();
      var textScale = 1.0;
      void Function(String) link = (href) {};
      final links = <String>[];

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHost = setState;
            return MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
              home: Scaffold(
                body: NativeMarkdown(
                  source: source,
                  onLink: (href) => link(href),
                ),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(parses, [source]);
      expect(
        find.textContaining('COMPLETED', findRichText: true),
        findsWidgets,
      );
      expect(
        tester
            .widgetList<RichText>(
              find.descendant(
                of: find.byType(NativeMarkdown),
                matching: find.byType(RichText),
              ),
            )
            .expand((rich) => _spanColors(rich.text)),
        contains(const Color(0xFF333333)),
      );
      parses.clear();

      for (var step = 1; step <= 12; step++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 25.0 * step);
        tester.view.padding = FakeViewPadding(bottom: step.isEven ? 12 : 0);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump();
      expect(parses, isEmpty);

      // A streaming parent rebuild passes new closures and a new style sheet.
      setHost(() {});
      await tester.pump();
      expect(parses, isEmpty);

      // Real theme and text-scale changes rebuild widgets from the same tree.
      setHost(() {
        theme = renderTestTheme(Brightness.dark);
        textScale = 1.5;
      });
      await tester.pumpAndSettle();
      expect(parses, isEmpty);
      expect(
        tester
            .widgetList<RichText>(
              find.descendant(
                of: find.byType(NativeMarkdown),
                matching: find.byType(RichText),
              ),
            )
            .expand((rich) => _spanColors(rich.text)),
        contains(const Color(0xFFDDDDDD)),
      );
      final paragraphs = tester.renderObjectList<RenderParagraph>(
        find.descendant(
          of: find.byType(NativeMarkdown),
          matching: find.byType(RichText),
        ),
      );
      expect(
        paragraphs.any((paragraph) => paragraph.textScaler.scale(10) == 15),
        isTrue,
      );

      // Resolved callbacks stay current without reparsing.
      link = links.add;
      setHost(() {});
      await tester.pump();
      await tester.tap(find.text('link', findRichText: true));
      await tester.pump();
      expect(links, ['https://example.test/a']);
      expect(parses, isEmpty);
    },
  );

  testWidgets(
    'changed source, local cache reuse and block syntax invalidate the tree',
    (tester) async {
      late StateSetter setHost;
      var source = '# Heading';
      var inlineOnly = false;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHost = setState;
            return MaterialApp(
              theme: renderTestTheme(),
              home: Scaffold(
                body: NativeMarkdown(source: source, inlineOnly: inlineOnly),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(parses, ['# Heading']);
      expect(
        find.textContaining('# Heading', findRichText: true),
        findsNothing,
      );
      parses.clear();

      setHost(() => source = 'Changed **body**');
      await tester.pump();
      expect(parses, ['Changed **body**']);
      expect(
        find.textContaining('Changed body', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('Heading', findRichText: true), findsNothing);
      parses.clear();

      // Only the widget-local tree is retained; returning reparses safely.
      setHost(() => source = '# Heading');
      await tester.pump();
      expect(parses, ['# Heading']);

      setHost(() => inlineOnly = true);
      await tester.pump();
      expect(parses, ['# Heading', '# Heading']);
      expect(
        find.textContaining('# Heading', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets('cached parse tree reapplies image transforms on rebuilds', (
    tester,
  ) async {
    const source =
        '![chart](https://img.example.test/chart.svg?theme=dark#icon)';
    final uris = <Uri>[];
    late StateSetter setHost;
    var theme = renderTestTheme();

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          setHost = setState;
          return MaterialApp(
            theme: theme,
            home: Scaffold(
              body: NativeMarkdown(
                source: source,
                imageBuilder: (uri, title, alt) {
                  uris.add(uri);
                  return Text(alt ?? uri.toString());
                },
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(parses, [source]);
    expect(uris, isNotEmpty);
    expect(uris.last.toString(), startsWith('https://img.example.test/'));
    expect(uris.last.query, 'theme=dark');
    expect(uris.last.fragment, 'icon');
    parses.clear();
    uris.clear();

    setHost(() => theme = renderTestTheme(Brightness.dark));
    await tester.pumpAndSettle();
    expect(parses, isEmpty);
    expect(uris, isNotEmpty);
    expect(uris.last.query, 'theme=dark');
    expect(uris.last.fragment, 'icon');
  });

  testWidgets('parse trees stay local and bounded to each widget', (
    tester,
  ) async {
    late StateSetter setHost;
    var first = 'LOCAL_FIRST';
    const second = 'LOCAL_SECOND';

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          setHost = setState;
          return MaterialApp(
            theme: renderTestTheme(),
            home: Scaffold(
              body: Column(
                children: [
                  NativeMarkdown(source: first),
                  const NativeMarkdown(source: second),
                ],
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();
    expect(parses, ['LOCAL_FIRST', 'LOCAL_SECOND']);
    parses.clear();

    setHost(() => first = 'LOCAL_CHANGED');
    await tester.pump();
    expect(parses, ['LOCAL_CHANGED']);
    expect(
      find.textContaining('LOCAL_CHANGED', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('LOCAL_SECOND', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('LOCAL_FIRST', findRichText: true),
      findsNothing,
    );
  });

  testWidgets('locale changes rebuild cached markdown widgets', (tester) async {
    late StateSetter setHost;
    var locale = const Locale('en');
    final seen = <String>[];
    final builder = _LocaleBuilder(seen);
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          setHost = setState;
          return MaterialApp(
            theme: renderTestTheme(),
            home: Localizations(
              locale: locale,
              delegates: const [_LocaleDelegate(), _WidgetsDelegate()],
              child: SelectionMarkdownBody(
                data: 'LOCALE',
                builders: {'p': builder},
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(parses, ['LOCALE']);
    expect(seen, ['en']);
    expect(find.text('en'), findsOneWidget);
    parses.clear();
    seen.clear();

    setHost(() => locale = const Locale('zh', 'TW'));
    await tester.pumpAndSettle();
    expect(parses, isEmpty);
    expect(seen, isNotEmpty);
    expect(seen.every((tag) => tag == 'zh-TW'), isTrue);
    expect(find.text('zh-TW'), findsOneWidget);
  });

  testWidgets(
    'streaming reuses stable chunks and reparses changed tails and completion',
    (tester) async {
      addTearDown(() {
        tester.view.resetViewInsets();
        tester.view.resetPadding();
      });
      const stable = 'stable paragraph\n\n';
      late StateSetter setHost;
      var source = '${stable}live';
      var streaming = true;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHost = setState;
            return MaterialApp(
              theme: renderTestTheme(),
              home: Scaffold(
                body: NativeMarkdown(source: source, streaming: streaming),
              ),
            );
          },
        ),
      );
      await tester.pump();
      expect(parses, [stable, 'live']);
      expect(
        find.byKey(const ValueKey('markdown-stream-cursor')),
        findsOneWidget,
      );

      parses.clear();
      for (var step = 1; step <= 12; step++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 25.0 * step);
        tester.view.padding = FakeViewPadding(bottom: step.isEven ? 12 : 0);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump();
      expect(parses, isEmpty);
      expect(
        find.byKey(const ValueKey('markdown-stream-cursor')),
        findsOneWidget,
      );

      setHost(() {});
      await tester.pump();
      expect(parses, isEmpty);
      expect(
        find.byKey(const ValueKey('markdown-stream-cursor')),
        findsOneWidget,
      );

      source = '${stable}live one';
      setHost(() {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(parses, ['live one']);

      parses.clear();
      source = '${stable}live one two';
      setHost(() {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(parses, ['live one two']);

      parses.clear();
      final full = source;
      streaming = false;
      setHost(() {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(parses, [full]);
      expect(
        find.byKey(const ValueKey('markdown-stream-cursor')),
        findsNothing,
      );

      // A changed streaming source after the full render reparses both parts.
      parses.clear();
      streaming = true;
      source = 'fresh start\n\nnew tail';
      setHost(() {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(parses, ['fresh start\n\n', 'new tail']);
      expect(
        find.textContaining('fresh start', findRichText: true),
        findsWidgets,
      );

      parses.clear();
      source = 'other complete\n\nnewer';
      setHost(() {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(parses, ['other complete\n\n', 'newer']);
      expect(
        find.textContaining('fresh start', findRichText: true),
        findsNothing,
      );
      expect(
        find.textContaining('other complete', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('markdown-stream-cursor')),
        findsOneWidget,
      );
    },
  );
}
