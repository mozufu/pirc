import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
// ignore: implementation_imports
import 'package:pirc_render/src/markdown_stream.dart';
// ignore: implementation_imports
import 'package:pirc_render/src/markdown_syntax.dart';

/// Counts the positions at which the parser has to try its syntaxes.
class _Positions extends md.InlineSyntax {
  _Positions() : super(r'(?!)');
  int count = 0;
  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    count++;
    return false;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;
}

const _line = 'Some more words follow in a paragraph.\n\n';

void main() {
  /// Characters read to settle the stream of [source], and how often.
  ({int checks, int read, int end}) settle(String source) {
    var checks = 0, read = 0;
    debugOnHtmlScopeCheck = (length) {
      checks++;
      read += length;
    };
    addTearDown(() => debugOnHtmlScopeCheck = null);
    final end = nativeStableBlockEnd(source);
    return (checks: checks, read: read, end: end);
  }

  for (final kb in [12, 24, 48]) {
    final body = _line * (kb * 1024 ~/ _line.length);

    test('an unclosed tag in $kb KB is not read again for each block', () {
      for (final opening in ['Uses Set<S> here.\n\n', '<think>\n']) {
        final source = '$opening$body';
        final cost = settle(source);
        expect(cost.checks, lessThanOrEqualTo(2));
        expect(cost.read, lessThanOrEqualTo(2 * source.length));
        expect(cost.end, 0);
      }
    });

    test('an unclosed tag at the end of $kb KB is found by halves', () {
      final source = '${body}Uses Set<S> here.\n\nAnd on.\n\nAnd on.';
      final cost = settle(source);
      expect(cost.checks, lessThanOrEqualTo(14));
      expect(cost.read, lessThanOrEqualTo(14 * source.length));
      // Everything before the tag is settled.
      expect(cost.end, source.indexOf('Uses Set'));
    });

    test('a $kb KB word is taken in one step', () {
      final positions = _Positions();
      final word = 'a1B2' * (kb * 256);
      final nodes = md.Document(
        extensionSet: nativeGitHubFlavored,
        inlineSyntaxes: [positions],
        encodeHtml: false,
      ).parseLines([word]);
      expect(nodes.single.textContent, word);
      expect(positions.count, lessThan(10));
    });
  }

  test('a long word does not hide what follows it', () {
    final word = 'a' * 300;
    for (final (source, tag) in [
      ('$word **bold**', 'strong'),
      ('$word https://example.test/a', 'a'),
      ('$word*emphasis*', 'em'),
    ]) {
      final paragraph =
          md.Document(
                extensionSet: nativeGitHubFlavored,
                encodeHtml: false,
              ).parseLines([source]).single
              as md.Element;
      expect(paragraph.textContent, startsWith(word));
      expect(
        paragraph.children!.whereType<md.Element>().map((e) => e.tag),
        contains(tag),
        reason: source,
      );
    }
  });
}
