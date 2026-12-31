import 'package:html/parser.dart' as html;
import 'package:markdown/markdown.dart' as md;

import 'html_syntax.dart';
import 'markdown_syntax.dart';
import 'native_svg.dart';

/// A line break in a paragraph starts a new line, as the writer of a chat
/// message means it. Markdown itself joins such lines.
class NativeLineBreakSyntax extends md.InlineSyntax {
  NativeLineBreakSyntax() : super(r' *\n *');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty('br'));
    return true;
  }
}

/// HTML in a chat message is what its writer typed: it is shown, never read as
/// HTML. Tags inside a sentence need no syntax; the package leaves them.
class NativeHtmlAsTextSyntax extends md.HtmlBlockSyntax {
  const NativeHtmlAsTextSyntax();

  @override
  md.Node parse(md.BlockParser parser) {
    final lines = super.parse(parser).textContent.split('\n');
    return md.Element('p', [
      for (final (index, line) in lines.indexed) ...[
        if (index > 0) md.Element.empty('br'),
        md.Text(line),
      ],
    ]);
  }
}

/// An image in a chat message is its description and address, as text.
class NativeImageAsTextSyntax extends md.ImageSyntax {
  @override
  md.Element createNode(
    String destination,
    String? title, {
    required List<md.Node> Function() getChildren,
  }) {
    final alt = super
        .createNode(destination, title, getChildren: getChildren)
        .attributes['alt']!;
    // An image inside the address is only noise.
    final address = destination.startsWith('data:') ? 'data:' : destination;
    return md.Element('span', [
      md.Text(alt.isEmpty ? address : '$alt ($address)'),
    ]);
  }
}

/// The text a reader sees of parsed Markdown [nodes]: no markers, one line for
/// each block, code and formulas as they are written.
String nativeVisibleText(
  List<md.Node> nodes, {
  required List<md.Node> Function(NativeTableCell, NativeTableElement) cell,
}) {
  final out = StringBuffer();
  var ended = true;

  void endLine() {
    if (!ended) out.write('\n');
    ended = true;
  }

  void write(String text) {
    if (text.isEmpty) return;
    out.write(text);
    ended = text.endsWith('\n');
  }

  void visit(md.Node node, {bool code = false}) {
    switch (node) {
      case NativeHtmlRaw(html: final source):
        final parsed = html.parseFragment(source);
        for (final hidden in parsed.querySelectorAll('script, style')) {
          hidden.remove();
        }
        write(parsed.text ?? '');
      case final NativeTableElement table:
        endLine();
        for (final row in table.rows) {
          for (final item in row) {
            for (final node in cell(item, table)) {
              visit(node);
            }
            endLine();
          }
        }
      case md.Element(:final tag, :final attributes, :final children):
        if (tag == 'br') return write('\n');
        if (tag == 'img') return write(attributes['alt'] ?? '');
        final block = _blockTags.contains(tag);
        if (tag == 'pirc-code' && attributes['language'] == 'svg') {
          final svg = NativeSvg.of(node.textContent);
          if (svg != null) {
            endLine();
            write(svg.text);
            return endLine();
          }
        }
        if (block) endLine();
        final verbatim = code || tag.startsWith('pirc-') || tag == 'code';
        for (final child in children ?? const <md.Node>[]) {
          visit(child, code: verbatim);
        }
        if (block) endLine();
      case md.Text(:final text):
        write(code ? text : text.replaceAll(RegExp(r' ?\n *'), ' '));
      default:
        write(node.textContent);
    }
  }

  for (final node in nodes) {
    visit(node);
  }
  return out.toString().trimRight();
}

const _blockTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'ul',
  'ol',
  'li',
  'blockquote',
  'pre',
  'hr',
  'pirc-code',
  'pirc-math-block',
};
