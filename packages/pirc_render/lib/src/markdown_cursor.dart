import 'render_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'render_theme.dart';
import 'markdown_syntax.dart';

const _blocks = {
  'p',
  'ul',
  'ol',
  'li',
  'blockquote',
  'pre',
  'hr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'pirc-code',
  'pirc-table',
  'pirc-math-block',
};

class NativeCursorPlacement {
  const NativeCursorPlacement(this.tag, this.target, this.count);
  final String tag;
  final int target, count;

  Map<String, MarkdownPaddingBuilder> get builders => {
    tag: _CursorInsertion(target, count),
  };
}

/// Append a widget to the parsed last block, never to the Markdown source.
/// This keeps unfinished emphasis, links and code fence contents unchanged.
Map<String, MarkdownPaddingBuilder> cursorPlacement(String source) =>
    nativeCursorPlacement(source)?.builders ?? const {};

/// Parses only the block structure needed to place the streaming cursor.
/// Callers may keep the immutable placement while the tail source is unchanged.
NativeCursorPlacement? nativeCursorPlacement(String source) {
  final document = md.Document(
    extensionSet: nativeGitHubFlavored,
    blockSyntaxes: const [
      NativeHeadingSyntax(),
      NativeMathBlockSyntax(),
      NativeFenceSyntax(),
      NativeTableSyntax(),
    ],
    inlineSyntaxes: [NativeMathInlineSyntax()],
    encodeHtml: false,
  );
  final nodes = document.parseLines(source.split('\n'));
  if (nodes.isEmpty || nodes.last is! md.Element) return null;
  var target = nodes.last as md.Element;
  // The cursor belongs on the last line, so in the innermost block that ends
  // the document: beside a paragraph it would take a line of its own.
  while (const {'ul', 'ol', 'li', 'blockquote'}.contains(target.tag)) {
    final last = target.children?.lastOrNull;
    if (last is md.Element && _blocks.contains(last.tag)) {
      target = last;
    } else if (target.tag == 'ul' || target.tag == 'ol') {
      return null;
    } else {
      break;
    }
  }
  // Web suppresses the tail cursor on code and tables. Block math and raw HTML
  // placement require separate native builders and remain explicitly pending.
  if (![
    'p',
    'li',
    'blockquote',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
  ].contains(target.tag)) {
    return null;
  }
  final matches = <md.Element>[];
  void visit(md.Node node) {
    if (node is md.Element) {
      if (node.tag == target.tag) matches.add(node);
      for (final child in node.children ?? <md.Node>[]) {
        visit(child);
      }
    }
  }

  for (final node in nodes) {
    visit(node);
  }
  return NativeCursorPlacement(
    target.tag,
    matches.indexOf(target),
    matches.length,
  );
}

class _CursorInsertion extends MarkdownPaddingBuilder {
  _CursorInsertion(this.target, this.count);
  final int target, count;
  int index = 0;
  @override
  void visitElementBefore(md.Element element) {
    if (index++ % count == target) {
      element.children?.add(md.Element.empty('pirc-stream-cursor'));
    }
  }

  @override
  EdgeInsets getPadding() => EdgeInsets.zero;
}

class NativeCursorBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => Text.rich(
    TextSpan(
      children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Semantics(
            label: tr("Streaming"),
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Container(
                key: const ValueKey('markdown-stream-cursor'),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Theme.of(
                    context,
                  ).extension<RenderColors>()!['accent.default'],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
