import 'html_form_submission.dart';
import 'html_document_content.dart';
import 'html_media_box.dart';
import 'native_html.dart' show NativeHtmlLink, NativeHtmlMediaBuilder;
import 'dart:convert' show LineSplitter, utf8;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show CharacterBoundary;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'native_tex_adapter.dart';
import 'native_math_block.dart';
import 'native_math_error.dart';
import 'native_inline_math.dart';
import 'native_math_paragraph.dart';
import 'native_equation_numbers.dart';
import 'native_picture.dart';
import 'native_svg.dart';
import 'package:markdown/markdown.dart' as md;
import 'render_theme.dart';
import 'code_block.dart';
import 'mermaid/native_mermaid.dart';
import 'markdown_syntax.dart';
import 'markdown_text.dart';
import 'markdown_file_links.dart';
import 'markdown_stream.dart';
import 'markdown_spacing.dart';
import 'markdown_cursor.dart';
import 'markdown_selection.dart';
import 'html_syntax.dart';
import 'remote_content_gate.dart' show nativeHeldMarkdownImage;

/// Flutter widgets only; no web view and no HTML/JS execution. All unsupported
/// rich-content cases remain visible and tracked in PARITY.md.
class NativeMarkdown extends StatefulWidget {
  const NativeMarkdown({
    super.key,
    required this.source,
    this.onLink,
    this.onHtmlNavigate,
    this.onFormSubmit,
    this.imageBuilder,
    this.mediaBuilder,
    this.fontSize,
    this.lineHeight,
    this.textColor,
    this.compact = false,
    this.streaming = false,
    this.fontWeight = FontWeight.w400,
    this.alignment = WrapAlignment.start,
    this.inlineOnly = false,
    this.chat = false,
    this.linkReferences = const {},
    this.previewMaxHeight,
    this.onPreviewOverflowChanged,
  });
  final String source;
  final void Function(String)? onLink;
  final ValueChanged<NativeHtmlLink>? onHtmlNavigate;
  final ValueChanged<NativeHtmlFormSubmission>? onFormSubmit;
  final MarkdownImageBuilder? imageBuilder;
  final NativeHtmlMediaBuilder? mediaBuilder;
  final double? fontSize, lineHeight;
  final Color? textColor;
  final bool compact, streaming;
  final bool inlineOnly;

  /// Written for a chat. A single line break starts a new line, where Markdown
  /// joins the lines. HTML shows as text, and an image as its description and
  /// address: nothing in it is ever loaded, not even by a tap.
  final bool chat;
  final Map<String, md.LinkReference> linkReferences;
  final FontWeight fontWeight;
  final WrapAlignment alignment;

  /// When set, the document is laid out lazily by block inside this height.
  /// Overlong first blocks show a bounded, whole-line preview; later blocks
  /// are only included whole. Reports whether the document exceeds the budget.
  final double? previewMaxHeight;
  final ValueChanged<bool>? onPreviewOverflowChanged;

  /// Whether [source] has a script element or an inline event handler in its
  /// HTML. Content shows such HTML statically and runs none of it (P34), so a
  /// host says so beside it.
  /// Scripts written as code (a fence, an inline span) are not HTML.
  static bool holdsScripts(String source) =>
      _mayHoldScripts.hasMatch(source) &&
      _nodesHoldScripts(
        md.Document(
          blockSyntaxes: _NativeMarkdownState._blockSyntaxes,
          inlineSyntaxes: _NativeMarkdownState._inlineSyntaxes,
          extensionSet: nativeGitHubFlavored,
          encodeHtml: false,
        ).parseLines(const LineSplitter().convert(source)),
      );

  /// A cheap look before the parse, which decides.
  static final _mayHoldScripts = RegExp(
    r'''<script[\s/>]|[\s/"']on[a-z]+\s*=''',
    caseSensitive: false,
  );

  static bool _nodesHoldScripts(Iterable<md.Node> nodes) => nodes.any(
    (node) => switch (node) {
      NativeHtmlRaw(:final html) => _htmlHoldsScripts(html),
      NativeSvgElement(:final textContent) => _htmlHoldsScripts(textContent),
      // A cell keeps its source, which the table parses on its own.
      NativeTableElement(:final rows, :final references) => rows.any(
        (row) => row.any(
          (cell) =>
              _mayHoldScripts.hasMatch(cell.source) &&
              _nodesHoldScripts(
                md.Document(
                  blockSyntaxes: [NativeInlineBlockSyntax(references)],
                  inlineSyntaxes: _NativeMarkdownState._inlineSyntaxes,
                  extensionSet: nativeGitHubFlavored,
                  encodeHtml: false,
                ).parseLines(const LineSplitter().convert(cell.source)),
              ),
        ),
      ),
      md.Element(:final children) => _nodesHoldScripts(children ?? const []),
      _ => false,
    },
  );

  static bool _htmlHoldsScripts(String html) =>
      NativeHtmlDocumentContent.fromBytes(
        utf8.encode(html),
        mimeType: 'text/html',
        charset: 'utf-8',
      ).hasScripts;

  /// What a reader sees of [source], without its markers: the text a search
  /// looks through.
  static String visibleText(String source, {bool chat = false}) =>
      nativeVisibleText(
        md.Document(
          blockSyntaxes: _NativeMarkdownState._blocksFor(chat),
          inlineSyntaxes: _NativeMarkdownState._inlineFor(chat),
          extensionSet: nativeGitHubFlavored,
          encodeHtml: false,
        ).parseLines(const LineSplitter().convert(source)),
        cell: (cell, table) => md.Document(
          blockSyntaxes: [NativeInlineBlockSyntax(table.references)],
          inlineSyntaxes: _NativeMarkdownState._inlineFor(chat),
          extensionSet: nativeGitHubFlavored,
          encodeHtml: false,
        ).parseLines(const LineSplitter().convert(cell.source)),
      );

  /// The body line height the widget uses for the current context.
  static double lineHeightFor(
    BuildContext context, {
    double fontSize = 15,
    double? lineHeight,
    bool compact = false,
  }) {
    final phone = MediaQuery.widthOf(context) <= 650;
    final height = lineHeight ?? (compact ? 1.6 : (phone ? 1.65 : 1.75));
    return MediaQuery.textScalerOf(context).scale(fontSize) * height;
  }

  @override
  State<NativeMarkdown> createState() => _NativeMarkdownState();
}

typedef _BodyParts = ({
  Map<String, MarkdownElementBuilder> builders,
  Widget Function(Uri, String?, String?) imageBuilder,
  MarkdownCheckboxBuilder checkboxBuilder,
  String Function(String) imageSourceTransform,
});

class _NativeMarkdownState extends State<NativeMarkdown> {
  static const List<md.BlockSyntax> _blockSyntaxes = [
    NativeSvgBlockSyntax(),
    NativeHtmlBlockSyntax(),
    NativeHeadingSyntax(),
    NativeMathBlockSyntax(),
    NativeFenceSyntax(),
    NativeTableSyntax(),
  ];
  static final List<md.InlineSyntax> _inlineSyntaxes =
      List<md.InlineSyntax>.unmodifiable([
        NativeHtmlInlineSyntax(),
        NativeMathInlineSyntax(),
        ...nativeFileLinkSyntaxes(),
      ]);
  static const List<md.BlockSyntax> _chatBlockSyntaxes = [
    NativeSvgBlockSyntax(),
    NativeHtmlAsTextSyntax(),
    NativeHeadingSyntax(),
    NativeMathBlockSyntax(),
    NativeFenceSyntax(),
    NativeTableSyntax(),
  ];
  static final List<md.InlineSyntax> _chatInlineSyntaxes =
      List<md.InlineSyntax>.unmodifiable([
        NativeLineBreakSyntax(),
        NativeImageAsTextSyntax(),
        NativeMathInlineSyntax(),
        ...nativeFileLinkSyntaxes(),
      ]);

  static List<md.BlockSyntax> _blocksFor(bool chat) =>
      chat ? _chatBlockSyntaxes : _blockSyntaxes;
  static List<md.InlineSyntax> _inlineFor(bool chat) =>
      chat ? _chatInlineSyntaxes : _inlineSyntaxes;

  // Only the active streaming tail is cached: one cursor source and the two
  // block edges of the current boundary. Released when the stream ends.
  static const _edgeCacheLimit = 2;
  String? _cursorSource;
  NativeCursorPlacement? _resolvedCursor;
  final _blockEdges = <String, ({md.Element? first, md.Element? last})>{};

  // Block preview state. It is separate from the streaming cache and only
  // lives while previewMaxHeight is set.
  String? _previewSource;
  List<md.Node> _previewNodes = const [];
  List<NativeMarkdownBlock> _previewBlocks = const [];
  bool _previewHasHtml = false;
  int _previewRevision = 0;
  int _previewVisible = 0;
  bool _previewOverflow = false;
  bool? _previewReportedOverflow;
  double? _previewLayoutWidth;
  bool _previewCodeTruncated = false;
  bool _previewParagraphTruncated = false;
  bool _previewFirstBounded = false;
  bool _previewFirstBlockSafe = false;
  bool _previewFirstGuarded = false;
  String? _previewFrozenSource;
  String? _previewLastFittingSource;
  bool _previewCheckScheduled = false;
  final _previewContentKey = GlobalKey();
  final _previewMeasureKey = GlobalKey();
  ThemeData? _previewTheme;
  TextScaler? _previewTextScaler;
  Locale? _previewLocale;
  TextDirection? _previewDirection;
  bool? _previewPhone;

  bool _previewStyleChanged(NativeMarkdown old) =>
      old.fontSize != widget.fontSize ||
      old.lineHeight != widget.lineHeight ||
      old.textColor != widget.textColor ||
      old.compact != widget.compact ||
      old.fontWeight != widget.fontWeight ||
      old.alignment != widget.alignment ||
      old.inlineOnly != widget.inlineOnly ||
      old.chat != widget.chat ||
      old.linkReferences != widget.linkReferences ||
      old.imageBuilder != widget.imageBuilder ||
      old.mediaBuilder != widget.mediaBuilder;

  void _resetPreviewLayout({bool clearFrozen = true}) {
    _previewVisible = 1;
    _previewOverflow = false;
    _previewCodeTruncated = false;
    _previewParagraphTruncated = false;
    _previewFirstBounded = false;
    _previewFirstGuarded = false;
    _previewLayoutWidth = null;
    if (clearFrozen) _previewFrozenSource = null;
    _schedulePreviewCheck();
  }

  @override
  void didUpdateWidget(covariant NativeMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.streaming || !widget.source.startsWith(oldWidget.source)) {
      _clearStreamingCaches();
    }
    if (widget.previewMaxHeight == null) return;
    if (oldWidget.previewMaxHeight == null ||
        oldWidget.previewMaxHeight != widget.previewMaxHeight) {
      _previewSource = null;
      _resetPreviewLayout();
      return;
    }
    if (_previewStyleChanged(oldWidget)) {
      _resetPreviewLayout();
    }
    if (oldWidget.streaming && !widget.streaming) {
      // The finished message is laid out afresh, like one that was loaded at
      // once: a snapshot taken during the stream holds cut markup and part of
      // the text behind its copy buttons.
      _previewSource = null;
      _previewLastFittingSource = null;
      _resetPreviewLayout();
      return;
    }
    if (widget.source != oldWidget.source) {
      if (_previewFrozenSource != null &&
          widget.source.startsWith(_previewFrozenSource!)) {
        return;
      }
      if (!widget.source.startsWith(oldWidget.source)) {
        _previewSource = null;
        _previewFrozenSource = null;
        _resetPreviewLayout();
      } else {
        _previewSource = null;
        if (_previewVisible < 1) _previewVisible = 1;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final phone = MediaQuery.widthOf(context) <= 650;
    final direction = Directionality.maybeOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final themeChanged =
        _previewTheme != null &&
        (theme.brightness != _previewTheme!.brightness ||
            theme.textTheme.bodyMedium?.fontFamily !=
                _previewTheme!.textTheme.bodyMedium?.fontFamily);
    final scalerChanged =
        _previewTextScaler != null && textScaler != _previewTextScaler;
    if (widget.previewMaxHeight != null &&
        _previewTheme != null &&
        (themeChanged ||
            scalerChanged ||
            phone != _previewPhone ||
            direction != _previewDirection ||
            locale != _previewLocale)) {
      _resetPreviewLayout();
    }
    _previewTheme = theme;
    _previewTextScaler = textScaler;
    _previewPhone = phone;
    _previewDirection = direction;
    _previewLocale = locale;
  }

  void _clearStreamingCaches() {
    _cursorSource = null;
    _resolvedCursor = null;
    _blockEdges.clear();
  }

  String get source => widget.source;
  double? get fontSize => widget.fontSize;
  double? get lineHeight => widget.lineHeight;
  Color? get textColor => widget.textColor;
  bool get streaming => widget.streaming;
  bool get compact => widget.compact;
  bool get inlineOnly => widget.inlineOnly;
  Map<String, md.LinkReference> get linkReferences => widget.linkReferences;
  FontWeight get fontWeight => widget.fontWeight;
  WrapAlignment get alignment => widget.alignment;
  void onLink(String href) => widget.onLink?.call(href);
  @override
  Widget build(BuildContext context) {
    if (widget.previewMaxHeight != null) {
      return NativeEquationNumberDocument.ensure(
        context,
        NativeSelection(
          child: NativeSelectionGroup(
            blockSeparation: true,
            child: _buildPreview(context),
          ),
        ),
      );
    }
    return NativeEquationNumberDocument.ensure(
      context,
      NativeSelection(
        child: NativeSelectionGroup(
          blockSeparation: true,
          child: MarkdownStream(
            source: source,
            streaming: streaming,
            configuration: (
              fontSize,
              lineHeight,
              textColor,
              compact,
              inlineOnly,
              widget.chat,
              linkReferences,
              fontWeight,
              alignment,
              widget.imageBuilder != null,
            ),
            spacing: (fontSize ?? 15) * (compact ? .55 : .85),
            boundarySpacing: (previous, next) =>
                _boundarySpacing(context, previous, next),
            builder: (part, cursor, first, last) =>
                _body(context, part, cursor, first, last),
          ),
        ),
      ),
    );
  }

  // A rebuilt body draws again only when something it is drawn from changed,
  // so what it is handed stays the same object until then.
  final _bodyParts = <Object, _BodyParts>{};
  final _imageUris = _MarkdownImageUris();

  void _onTapLink(String text, String? href, String title) {
    if (href != null) onLink(href);
  }

  _BodyParts _createBodyParts(
    double size,
    double height,
    double? codePreviewMaxHeight,
  ) {
    // Without a caller-supplied builder, images still go through the hold-back
    // for remote sources; the package default would fetch them on display.
    final image = widget.imageBuilder;
    Widget imageBuilder(Uri uri, String? title, String? alt) =>
        (image ?? nativeHeldMarkdownImage)(_imageUris.restore(uri), title, alt);
    return (
      imageBuilder: imageBuilder,
      checkboxBuilder: (checked) =>
          NativeTaskCheckbox(checked: checked, lineHeight: size * height),
      imageSourceTransform: _imageUris.preserve,
      builders: {
        'pirc-stream-cursor': NativeCursorBuilder(),
        'pirc-math': _MathBuilder(block: false, size: size, lineHeight: height),
        'pirc-math-block': _MathBuilder(
          block: true,
          size: size,
          lineHeight: height,
        ),
        'pirc-code': _CodeBuilder(
          ready: !streaming,
          fontSize: size,
          lineHeight: height,
          maxHeight: codePreviewMaxHeight,
          headerLineHeight: height,
        ),
        'code': _InlineCodeBuilder(size: size, onLink: onLink),
        'pirc-table': _TableBuilder(
          size: size,
          chat: widget.chat,
          onLink: onLink,
          onHtmlNavigate: widget.onHtmlNavigate,
          onFormSubmit: widget.onFormSubmit,
          imageBuilder: imageBuilder,
          mediaBuilder: widget.mediaBuilder,
        ),
      },
    );
  }

  double _phoneHeight(BuildContext context) =>
      lineHeight ??
      (compact ? 1.6 : (MediaQuery.widthOf(context) <= 650 ? 1.65 : 1.75));

  NativeMarkdownMargins _previewMargins(BuildContext context) {
    final size = fontSize ?? 15.0;
    return NativeMarkdownMargins(
      fontSize: size,
      paragraphSpacing: size * (compact ? .55 : .85),
      textScaler: MediaQuery.textScalerOf(context),
    );
  }

  String _previewRenderSource() => _previewFrozenSource ?? widget.source;

  void _ensurePreviewParsed() {
    final source = _previewRenderSource();
    if (_previewSource == source) return;
    _previewSource = source;
    final document = md.Document(
      blockSyntaxes: inlineOnly
          ? [NativeInlineBlockSyntax(linkReferences)]
          : _blocksFor(widget.chat),
      inlineSyntaxes: _inlineFor(widget.chat),
      extensionSet: nativeGitHubFlavored,
      encodeHtml: false,
    );
    final nodes = document.parseLines(const LineSplitter().convert(source));
    prepareNativeMarkdownNodes(nodes);
    _previewRevision++;
    _previewNodes = nodes;
    _previewHasHtml = containsNativeHtml(nodes);
    _previewBlocks = _previewHasHtml
        ? const []
        : splitNativeMarkdownBlocks(nodes);
    _previewCodeTruncated = false;
    _previewParagraphTruncated = false;
    _previewFirstBounded = false;
    _previewFirstGuarded = false;
    if (_previewFrozenSource != null) {
      _previewVisible = _previewBlocks.length;
      // A later code block may still be growing in the snapshot. Blocks after
      // the first are shown only whole, so its copy button never has a part.
      if (_previewBlocks.length > 1 && _isCode(_previewBlocks.last)) {
        _previewVisible--;
      }
    } else {
      if (_previewVisible < 1) _previewVisible = 1;
      if (_previewVisible > _previewBlocks.length) {
        _previewVisible = _previewBlocks.length;
      }
    }
    debugNotifyMarkdownParse(source);
  }

  void _schedulePreviewCheck() {
    if (_previewCheckScheduled) return;
    _previewCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _previewCheckScheduled = false;
      if (!mounted || widget.previewMaxHeight == null) return;
      _checkPreview();
    });
  }

  static bool _isCode(NativeMarkdownBlock block) => switch (block.nodes) {
    [final md.Element element] => _isCodeElement(element),
    _ => false,
  };

  /// Whether [element] is drawn as code and not as a picture.
  static bool _isCodeElement(md.Element element) =>
      element.tag == 'pirc-code' &&
      element.attributes['language'] != 'mermaid' &&
      (element.attributes['language'] != 'svg' ||
          NativeSvg.of(element.textContent) == null);

  bool get _opensWithCode =>
      _previewBlocks.isNotEmpty && _isCode(_previewBlocks.first);

  void _reportPreviewOverflow(bool value) {
    if (_previewReportedOverflow == value) {
      _previewOverflow = value;
      return;
    }
    _previewReportedOverflow = value;
    _previewOverflow = value;
    // A code block that opens the message is capped by itself, so it needs no
    // snapshot, and its copy button keeps what has arrived.
    if (value &&
        widget.streaming &&
        _previewFrozenSource == null &&
        !_opensWithCode) {
      final last = _previewLastFittingSource;
      if (last != null && last != _previewSource) {
        _previewFrozenSource = last;
        _previewSource = null;
        _previewOverflow = true;
        if (mounted) setState(() {});
      } else if (last == null && _previewSource != null) {
        _previewFrozenSource = _previewSource;
      }
    }
    if (!value && widget.streaming && _previewSource != null) {
      _previewLastFittingSource = _previewSource;
    }
    widget.onPreviewOverflowChanged?.call(value);
  }

  void _reportPreviewOverflowFromBlock() {
    if (_previewOverflow) return;
    _reportPreviewOverflow(true);
  }

  double _blockLineHeight(BuildContext context, NativeMarkdownBlock block) {
    final size = fontSize ?? 15.0;
    final scaler = MediaQuery.textScalerOf(context);
    final base = _phoneHeight(context);
    final node = block.nodes.length == 1 && block.nodes.single is md.Element
        ? block.nodes.single as md.Element
        : null;
    return switch (node?.tag) {
      'h1' => scaler.scale(size * 1.35) * 1.35,
      'h2' => scaler.scale(size * 1.2) * 1.35,
      'h3' => scaler.scale(size * 1.08) * 1.35,
      'h4' || 'h5' || 'h6' => scaler.scale(size) * 1.35,
      'pirc-table' => scaler.scale(size * .92) * 1.5,
      _ => scaler.scale(size) * base,
    };
  }

  int _sourceLineCount(String text) {
    if (text.isEmpty) return 0;
    final lines = text.split(RegExp(r'\r\n|\r|\n|\u2028|\u2029'));
    if (lines.isNotEmpty &&
        lines.last.isEmpty &&
        (text.endsWith('\n') ||
            text.endsWith('\r') ||
            text.endsWith('\u2028') ||
            text.endsWith('\u2029'))) {
      lines.removeLast();
    }
    return lines.length;
  }

  static const _simpleInlineTags = {
    'a',
    'em',
    'strong',
    'del',
    's',
    'b',
    'i',
    'u',
  };
  static const _trimLeadingTextTags = {'ul', 'ol', 'li', 'p', 'br'};

  String _normalizeInlineText(String text, {required bool trimLeading}) {
    final trimmed = trimLeading ? text.replaceFirst(RegExp(r'^ *'), '') : text;
    return trimmed.replaceAll(RegExp(r' ?\n *'), ' ');
  }

  String? _inlinePlainString(md.Node node, {required String? previousTag}) {
    if (node is md.Text) {
      return _normalizeInlineText(
        node.text,
        trimLeading: _trimLeadingTextTags.contains(previousTag),
      );
    }
    if (node is md.Element) {
      if (node.tag == 'br') return '\n';
      if (!_simpleInlineTags.contains(node.tag) || node.children == null) {
        return null;
      }
      return _inlineChildrenPlain(node);
    }
    return null;
  }

  String? _inlineChildrenPlain(md.Element parent) {
    final buffer = StringBuffer();
    String? previousTag = parent.tag;
    for (final child in parent.children ?? const <md.Node>[]) {
      final text = _inlinePlainString(child, previousTag: previousTag);
      if (text == null) return null;
      buffer.write(text);
      previousTag = child is md.Element ? child.tag : null;
    }
    return buffer.toString();
  }

  String? _plainParagraphText(md.Element node) =>
      node.tag == 'p' ? _inlineChildrenPlain(node) : null;

  TextSpan _inlineMeasureSpan(
    md.Node node,
    TextStyle parentStyle,
    MarkdownStyleSheet styles, {
    required String? previousTag,
  }) {
    if (node is md.Text) {
      return TextSpan(
        text: _normalizeInlineText(
          node.text,
          trimLeading: _trimLeadingTextTags.contains(previousTag),
        ),
        style: parentStyle,
      );
    }
    if (node is md.Element) {
      if (node.tag == 'br') return TextSpan(text: '\n', style: parentStyle);
      final tagStyle = styles.styles[node.tag];
      final next = tagStyle == null ? parentStyle : parentStyle.merge(tagStyle);
      return TextSpan(
        style: next,
        children: _inlineMeasureChildren(node, next, styles),
      );
    }
    return const TextSpan();
  }

  List<TextSpan> _inlineMeasureChildren(
    md.Element parent,
    TextStyle parentStyle,
    MarkdownStyleSheet styles,
  ) {
    final children = <TextSpan>[];
    String? previousTag = parent.tag;
    for (final child in parent.children ?? const <md.Node>[]) {
      children.add(
        _inlineMeasureSpan(
          child,
          parentStyle,
          styles,
          previousTag: previousTag,
        ),
      );
      previousTag = child is md.Element ? child.tag : null;
    }
    return children;
  }

  md.Node? _sliceInlineNode(
    md.Node node,
    int start,
    int end, {
    required String? previousTag,
  }) {
    final plain = _inlinePlainString(node, previousTag: previousTag);
    if (plain == null) return node;
    final length = plain.length;
    final a = start.clamp(0, length);
    final b = end.clamp(0, length);
    if (b <= a) return null;
    if (a == 0 && b == length) return node;
    if (node is md.Text) return md.Text(plain.substring(a, b));
    if (node is md.Element) {
      if (node.tag == 'br') return b > a ? md.Element.empty('br') : null;
      final children = _sliceInlineChildren(node, a, b);
      if (children == null || children.isEmpty) return null;
      final copy = md.Element(node.tag, children);
      copy.attributes.addAll(node.attributes);
      copy.generatedId = node.generatedId;
      copy.footnoteLabel = node.footnoteLabel;
      return copy;
    }
    return null;
  }

  List<md.Node>? _sliceInlineChildren(md.Element parent, int start, int end) {
    final children = <md.Node>[];
    var position = 0;
    String? previousTag = parent.tag;
    for (final child in parent.children ?? const <md.Node>[]) {
      final context = previousTag;
      final childPlain = _inlinePlainString(child, previousTag: context);
      previousTag = child is md.Element ? child.tag : null;
      if (childPlain == null) return null;
      final childLength = childPlain.length;
      final from = (start - position).clamp(0, childLength);
      final to = (end - position).clamp(0, childLength);
      if (to > from) {
        final sliced = _sliceInlineNode(child, from, to, previousTag: context);
        if (sliced != null) children.add(sliced);
      }
      position += childLength;
      if (position >= end) break;
    }
    return children;
  }

  md.Element? _slicePlainParagraph(md.Element original, int cut) {
    final children = _sliceInlineChildren(original, 0, cut);
    if (children == null) return null;
    final node = md.Element('p', children);
    node.attributes.addAll(original.attributes);
    return node;
  }

  TextAlign _previewTextAlign(WrapAlignment wrap) => switch (wrap) {
    WrapAlignment.start => TextAlign.start,
    WrapAlignment.center => TextAlign.center,
    WrapAlignment.end => TextAlign.end,
    WrapAlignment.spaceAround => TextAlign.justify,
    WrapAlignment.spaceBetween => TextAlign.justify,
    WrapAlignment.spaceEvenly => TextAlign.justify,
  };

  ({bool overflow, int cut}) _limitPlainParagraph(
    BuildContext context,
    md.Element paragraph,
    String text,
    double width,
    int limit,
  ) {
    final colors = Theme.of(context).extension<RenderColors>()!;
    final size = fontSize ?? 15.0;
    final phone = MediaQuery.widthOf(context) <= 650;
    final height = lineHeight ?? (compact ? 1.6 : (phone ? 1.65 : 1.75));
    final styles = _markdownStyleSheet(context, size, height, colors);
    final pStyle = styles.p!;
    final effective = DefaultTextStyle.of(context).style.merge(pStyle);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    final locale = Localizations.maybeLocaleOf(context);
    final span = TextSpan(
      style: effective,
      children: _inlineMeasureChildren(paragraph, effective, styles),
    );
    final painter = TextPainter(
      text: span,
      textAlign: _previewTextAlign(styles.textAlign),
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
      strutStyle: StrutStyle(
        fontFamily: pStyle.fontFamily,
        fontSize: pStyle.fontSize,
        height: pStyle.height,
        leading: 0,
        forceStrutHeight: true,
      ),
      maxLines: limit + 1,
    )..layout(maxWidth: math.max(0, width));
    final metrics = painter.computeLineMetrics();
    if (metrics.length <= limit) {
      painter.dispose();
      return (overflow: false, cut: text.length);
    }
    final last = metrics[math.min(limit, metrics.length) - 1];
    final baselineY = last.baseline + (last.descent - last.ascent) / 2;
    final position = painter.getPositionForOffset(
      Offset(last.left + last.width / 2, baselineY),
    );
    final boundary = painter.getLineBoundary(position);
    painter.dispose();
    var cut = boundary.end.clamp(0, text.length).toInt();
    if (cut > 0 && cut < text.length) {
      final previous = text.codeUnitAt(cut - 1);
      if (previous == 0x0A) {
        cut--;
        if (cut > 0 && text.codeUnitAt(cut - 1) == 0x0D) cut--;
      } else if (previous == 0x0D || previous == 0x2028 || previous == 0x2029) {
        cut--;
      }
    }
    return (overflow: true, cut: cut);
  }

  void _noteFirstBlockMeasured(bool value) {
    _previewFirstBounded = value;
    final guard = value && !_previewFirstBlockSafe;
    if (guard != _previewFirstGuarded) {
      _previewFirstGuarded = guard;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Widget _previewBlockWidget(
    BuildContext context,
    int index,
    NativeMarkdownMargins margins,
    double maxHeight,
    double width,
  ) {
    final blocks = _previewBlocks;
    final block = blocks[index];
    final top = index == 0
        ? margins.startEdge(block.flow)
        : margins.gap(blocks[index - 1].flow, block.flow);
    final bottom = index == blocks.length - 1
        ? margins.endEdge(block.flow)
        : 0.0;
    Widget child;
    final isFirst = index == 0;
    final single = block.nodes.length == 1 && block.nodes.single is md.Element
        ? block.nodes.single as md.Element
        : null;
    final isCode = single != null && _isCodeElement(single);
    final plainText = isFirst && single != null
        ? _plainParagraphText(single)
        : null;
    if (isFirst) _previewFirstBlockSafe = false;
    if (isFirst && isCode) {
      _previewFirstBlockSafe = true;
      final available = math.max(0.0, maxHeight - top - bottom);
      final scaler = MediaQuery.textScalerOf(context);
      final limit = NativeCodeBlock.previewLineLimit(
        maxHeight: available,
        textScaler: scaler,
        headerLineHeight: _phoneHeight(context),
      );
      if (_sourceLineCount(single.textContent) > limit) {
        _previewCodeTruncated = true;
      }
      child = NativeCodeBlock(
        source: single.textContent,
        language: single.attributes['language'] ?? '',
        headerLineHeight: _phoneHeight(context),
        maxHeight: available,
      );
    } else if (isFirst && plainText != null) {
      _previewFirstBlockSafe = true;
      final lineHeight = _blockLineHeight(context, block);
      final available = math.max(lineHeight, maxHeight - top - bottom);
      final limit = math.max(1, (available / lineHeight + 0.001).floor());
      final limited = _limitPlainParagraph(
        context,
        single!,
        plainText,
        width,
        limit,
      );
      final truncated = limited.overflow
          ? _slicePlainParagraph(single, limited.cut)
          : null;
      if (truncated != null) {
        _previewParagraphTruncated = true;
        child = _body(
          context,
          widget.source,
          false,
          false,
          false,
          parsedNodes: [truncated],
          parseRevision:
              '$_previewRevision:p:$limit:${limited.cut}:${limited.cut > 0 ? plainText.substring(0, limited.cut).hashCode : 0}',
          documentStart: false,
          documentEnd: false,
          reportParse: false,
        );
      } else {
        child = _body(
          context,
          widget.source,
          false,
          false,
          false,
          parsedNodes: block.nodes,
          parseRevision: _previewRevision,
          documentStart: false,
          documentEnd: false,
          reportParse: false,
        );
      }
    } else {
      final body = _body(
        context,
        widget.source,
        false,
        false,
        false,
        parsedNodes: block.nodes,
        parseRevision: _previewRevision,
        documentStart: false,
        documentEnd: false,
        reportParse: false,
      );
      if (isFirst) {
        final lineHeight = _blockLineHeight(context, block);
        final available = math.max(lineHeight, maxHeight - top - bottom);
        child = _BoundedBlock(
          maxHeight: available,
          lineHeight: lineHeight,
          onMeasured: _noteFirstBlockMeasured,
          onOverflowChanged: (value) {
            _noteFirstBlockMeasured(value);
            if (value) _reportPreviewOverflowFromBlock();
          },
          child: body,
        );
      } else {
        child = body;
      }
    }
    Widget padded = Padding(
      padding: EdgeInsets.only(top: top, bottom: bottom),
      child: child,
    );
    if (isFirst) {
      Widget wrapped = padded;
      if (_previewFirstGuarded && !_previewFirstBlockSafe) {
        wrapped = ExcludeFocus(
          excluding: true,
          child: ExcludeSemantics(
            excluding: true,
            child: SelectionContainer.disabled(
              child: IgnorePointer(child: padded),
            ),
          ),
        );
      }
      padded = _BoundedBlock(
        maxHeight: maxHeight,
        lineHeight: _blockLineHeight(context, block),
        onMeasured: (_) {},
        onOverflowChanged: (_) {},
        child: wrapped,
      );
    }
    return KeyedSubtree(key: ValueKey('native-preview-$index'), child: padded);
  }

  Widget _buildPreview(BuildContext context) {
    final maxHeight = widget.previewMaxHeight!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.widthOf(context);
        if (_previewLayoutWidth != null && _previewLayoutWidth != width) {
          _resetPreviewLayout();
        }
        _previewLayoutWidth = width;
        _ensurePreviewParsed();
        _previewCodeTruncated = false;
        _previewParagraphTruncated = false;
        _previewFirstBlockSafe = false;
        _schedulePreviewCheck();
        if (_previewHasHtml) {
          final body = _body(
            context,
            _previewRenderSource(),
            false,
            true,
            true,
            parsedNodes: _previewNodes,
            parseRevision: _previewRevision,
            reportParse: false,
          );
          Widget wrapped = body;
          if (_previewFirstGuarded) {
            wrapped = ExcludeFocus(
              excluding: true,
              child: ExcludeSemantics(
                excluding: true,
                child: SelectionContainer.disabled(
                  child: IgnorePointer(child: body),
                ),
              ),
            );
          }
          return _BoundedBlock(
            maxHeight: maxHeight,
            lineHeight: _blockLineHeight(
              context,
              NativeMarkdownBlock(_previewNodes, md.Element('p', const [])),
            ),
            onMeasured: _noteFirstBlockMeasured,
            onOverflowChanged: (value) {
              _noteFirstBlockMeasured(value);
              if (value) _reportPreviewOverflowFromBlock();
            },
            child: wrapped,
          );
        }
        final blocks = _previewBlocks;
        if (blocks.isEmpty) {
          if (_previewReportedOverflow != false) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _reportPreviewOverflow(false);
            });
          }
          return const SizedBox.shrink();
        }
        final visible = _previewVisible.clamp(0, blocks.length);
        final margins = _previewMargins(context);
        final children = <Widget>[
          for (var index = 0; index < visible; index++)
            _previewBlockWidget(context, index, margins, maxHeight, width),
        ];
        if (!_previewOverflow && visible < blocks.length) {
          final next = _previewBlockWidget(
            context,
            visible,
            margins,
            maxHeight,
            width,
          );
          children.add(
            Offstage(
              offstage: true,
              child: ExcludeFocus(
                excluding: true,
                child: ExcludeSemantics(
                  excluding: true,
                  child: IgnorePointer(
                    child: SelectionContainer.disabled(
                      child: SizedBox(key: _previewMeasureKey, child: next),
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        final column = SizedBox(
          key: _previewContentKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        );
        if (_previewOverflow) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _reportPreviewOverflow(true);
          });
        } else if (_previewCodeTruncated || _previewParagraphTruncated) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _reportPreviewOverflow(true);
          });
        }
        return column;
      },
    );
  }

  void _checkPreview() {
    if (!mounted || widget.previewMaxHeight == null) return;
    if (_previewHasHtml) return;
    final blocks = _previewBlocks;
    if (blocks.isEmpty) {
      if (_previewReportedOverflow != false) _reportPreviewOverflow(false);
      return;
    }
    if (_previewCodeTruncated ||
        _previewParagraphTruncated ||
        _previewFirstBounded) {
      if (!_previewOverflow) _reportPreviewOverflow(true);
      return;
    }
    if (_previewOverflow) {
      if (_previewReportedOverflow != true) _reportPreviewOverflow(true);
      return;
    }
    final maxHeight = widget.previewMaxHeight!;
    final content = _previewContentKey.currentContext?.findRenderObject();
    if (content is! RenderBox || !content.hasSize) return;
    final contentHeight = content.size.height;
    final visible = _previewVisible.clamp(1, blocks.length);
    if (visible < blocks.length) {
      final measure = _previewMeasureKey.currentContext?.findRenderObject();
      if (measure is! RenderBox || !measure.hasSize) return;
      // The measured next block includes its own top gap and end margin.
      final needed = contentHeight + measure.size.height;
      if (needed <= maxHeight + 0.05) {
        setState(() => _previewVisible = visible + 1);
      } else {
        _reportPreviewOverflow(true);
      }
      return;
    }
    if (contentHeight > maxHeight + 0.05) {
      _reportPreviewOverflow(true);
    } else {
      if (widget.streaming && _previewSource != null) {
        _previewLastFittingSource = _previewSource;
      }
      if (_previewReportedOverflow != false) {
        _reportPreviewOverflow(false);
      }
    }
  }

  ({md.Element? first, md.Element? last}) _blockEdge(String value) {
    if (_blockEdges.containsKey(value)) {
      final cached = _blockEdges.remove(value)!;
      _blockEdges[value] = cached;
      return cached;
    }
    final blocks = md.Document(
      extensionSet: nativeGitHubFlavored,
      blockSyntaxes: _blocksFor(widget.chat),
      encodeHtml: false,
    ).parseLines(value.split('\n')).whereType<md.Element>().toList();
    final edge = (
      first: blocks.isEmpty ? null : blocks.first,
      last: blocks.isEmpty ? null : blocks.last,
    );
    _blockEdges[value] = edge;
    while (_blockEdges.length > _edgeCacheLimit) {
      _blockEdges.remove(_blockEdges.keys.first);
    }
    return edge;
  }

  NativeCursorPlacement? _cursorPlacement(String value) {
    if (_cursorSource == value) return _resolvedCursor;
    final placement = nativeCursorPlacement(value);
    _cursorSource = value;
    _resolvedCursor = placement;
    return placement;
  }

  double _boundarySpacing(BuildContext context, String previous, String next) {
    final before = _blockEdge(previous), after = _blockEdge(next);
    final size = fontSize ?? 15.0;
    return NativeMarkdownMargins(
      fontSize: size,
      paragraphSpacing: size * (compact ? .55 : .85),
      textScaler: MediaQuery.textScalerOf(context),
    ).gap(
      before.last ?? md.Element.empty('p'),
      after.first ?? md.Element.empty('p'),
    );
  }

  MarkdownStyleSheet _markdownStyleSheet(
    BuildContext context,
    double size,
    double height,
    RenderColors colors,
  ) {
    final em = MediaQuery.textScalerOf(context).scale(size);
    TextStyle heading(double scale) => TextStyle(
      fontSize: size * scale,
      height: 1.35,
      fontWeight: FontWeight.w700,
      color: colors['text.primary'],
    );
    return MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      textAlign: alignment,
      p: TextStyle(
        letterSpacing: 0,
        fontWeight: fontWeight,
        fontSize: size,
        height: height,
        color: textColor ?? colors['text.primary'],
      ),
      a: TextStyle(
        color: colors['accent.default'],
        decoration: TextDecoration.underline,
        decorationColor: colors['accent.default'].withValues(alpha: .35),
      ),
      strong: TextStyle(
        fontWeight: FontWeight.w700,
        color: colors['text.primary'],
      ),
      h1: heading(1.35),
      h2: heading(1.2),
      h3: heading(1.08),
      h4: heading(1),
      h5: heading(1),
      h6: heading(1),
      blockSpacing: size * (compact ? .55 : .85),
      listIndent: em * 1.5,
      // Between a number and its text.
      listBulletPadding: EdgeInsets.only(right: em * .3),
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: size * .87,
        color: colors['text.primary'],
        backgroundColor: colors['surface.subtle'],
      ),
      codeblockDecoration: BoxDecoration(
        color: colors['code.bg'],
        borderRadius: BorderRadius.circular(12),
      ),
      blockquote: TextStyle(
        color: colors['text.muted'],
        fontSize: size,
        height: height,
      ),
      blockquotePadding: EdgeInsets.fromLTRB(3 + em * .95, em * .1, 0, em * .1),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: colors['line.strong'], width: 3),
        ),
      ),
      tableHead: TextStyle(
        fontSize: size * .92,
        height: 1.5,
        fontWeight: FontWeight.w600,
      ),
      tableBody: TextStyle(fontSize: size * .92, height: 1.5),
      tableColumnWidth: const IntrinsicColumnWidth(),
      tableHeadAlign: TextAlign.left,
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 6,
      ),
      tableHeadCellsDecoration: BoxDecoration(color: colors['surface.subtle']),
      tableBorder: TableBorder(
        horizontalInside: BorderSide(color: colors['line.default']),
        top: BorderSide(color: colors['line.default']),
        bottom: BorderSide(color: colors['line.default']),
        left: BorderSide(color: colors['line.default']),
        right: BorderSide(color: colors['line.default']),
        borderRadius: BorderRadius.circular(12),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors['line.default'])),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    String part,
    bool cursor,
    bool first,
    bool last, {
    List<md.Node>? parsedNodes,
    Object? parseRevision,
    bool documentStart = true,
    bool documentEnd = true,
    bool reportParse = true,
    double? codePreviewMaxHeight,
  }) {
    final colors = Theme.of(context).extension<RenderColors>()!;
    final phone = MediaQuery.widthOf(context) <= 650;
    final size = fontSize ?? 15.0;
    final height = lineHeight ?? (compact ? 1.6 : (phone ? 1.65 : 1.75));
    final parts = _bodyParts.putIfAbsent((
      size,
      height,
      !streaming,
      codePreviewMaxHeight,
      widget.onHtmlNavigate,
      widget.onFormSubmit,
      widget.imageBuilder,
      widget.mediaBuilder,
    ), () => _createBodyParts(size, height, codePreviewMaxHeight));
    return SelectionMarkdownBody(
      data: part,
      onFormSubmit: widget.onFormSubmit,
      onHtmlNavigate: widget.onHtmlNavigate,
      mediaBuilder: widget.mediaBuilder,
      documentStart: first && documentStart,
      documentEnd: last && documentEnd,
      parsedNodes: parsedNodes,
      parseRevision: parseRevision,
      reportParse: reportParse,
      extensionSet: nativeGitHubFlavored,
      blockSyntaxes: inlineOnly
          ? [NativeInlineBlockSyntax(linkReferences)]
          : _blocksFor(widget.chat),
      inlineSyntaxes: _inlineFor(widget.chat),
      paddingBuilders: cursor
          ? _cursorPlacement(part)?.builders ?? const {}
          : const {},
      builders: parts.builders,
      checkboxBuilder: parts.checkboxBuilder,
      imageBuilder: parts.imageBuilder,
      imageSourceTransform: parts.imageSourceTransform,
      onTapLink: _onTapLink,
      styleSheet: _markdownStyleSheet(context, size, height, colors),
    );
  }
}

/// Protect URL fragments from the dependency's legacy size-hint split.
/// The encoded URI exists only in the parsed AST; the Markdown source stays
/// untouched and the custom loader receives the original URI.
class _MarkdownImageUris {
  final String _nonce = _newNonce();
  final Map<String, Uri> _sources = {};
  final Map<String, String> _markers = {};

  String preserve(String source) {
    if (!source.contains('#')) return source;
    final known = _markers[source];
    if (known != null) return known;
    final original = Uri.tryParse(source);
    if (original == null) return source;
    final marker = Uri(
      scheme: 'pirc-markdown-fragment',
      host: _nonce,
      pathSegments: ['${_sources.length}'],
    ).toString();
    _sources[marker] = original;
    return _markers[source] = marker;
  }

  Uri restore(Uri uri) => _sources[uri.toString()] ?? uri;

  static String _newNonce() {
    final random = math.Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}

class _InlineCodeBuilder extends MarkdownElementBuilder {
  _InlineCodeBuilder({required this.size, required this.onLink});
  final double size;
  final void Function(String) onLink;
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final colors = Theme.of(context).extension<RenderColors>()!;
    final font = (parentStyle?.fontSize ?? size) * .87;
    final href = element.attributes['pirc-href'];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors['web.bg-subtle'],
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: font * .4,
          vertical: font * .12,
        ),
        child: GestureDetector(
          onTap: href == null ? null : () => onLink(href),
          child: Text(
            element.textContent,
            style: (parentStyle ?? TextStyle(fontSize: size)).copyWith(
              fontFamily: 'monospace',
              fontSize: font,
              height: 1,
              color: colors['text.primary'],
              backgroundColor: Colors.transparent,
              decoration: href != null
                  ? TextDecoration.underline
                  : parentStyle?.decoration,
              decorationColor: href != null
                  ? colors['accent.default'].withValues(alpha: .35)
                  : parentStyle?.decorationColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _MathBuilder extends MarkdownElementBuilder {
  _MathBuilder({
    required this.block,
    required this.size,
    required this.lineHeight,
  });
  final bool block;
  final double size, lineHeight;
  @override
  bool isBlockElement() => block;
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final display = block || element.attributes['display'] == 'true';
    final fontSize = parentStyle?.fontSize ?? size;
    final height = parentStyle?.height ?? lineHeight;
    registerNativeTexExtensions();
    final colors = Theme.of(context).extension<RenderColors>()!;
    return NativeMarkdownMath(
      bodyStyle: parentStyle,
      bodyFontSize: fontSize,
      lineHeight: height,
      display: display,
      math: NativeMathTex(
        element.textContent,
        mathStyle: display ? MathStyle.display : MathStyle.text,
        settings: TexParserSettings(
          displayMode: display,
          throwOnError: false,
          maxExpand: 500,
          strict: Strict.ignore,
        ),
        textStyle: TextStyle(
          fontSize: fontSize * 1.08,
          color: parentStyle?.color ?? colors['text.primary'],
        ),
        onParsed: display
            ? (_, math) => NativeMathDisplayBlock(
                bodyFontSize: fontSize,
                mathFontSize: fontSize * 1.08,
                child: math,
              )
            : (_, math) => NativeInlineMath(
                math: math as Math,
                bodyFontSize: fontSize,
                lineHeight: height,
              ),
        onErrorFallback: (_) => NativeMathErrorText(
          source: element.textContent,
          bodyFontSize: fontSize,
          lineHeight: height,
          block: block,
          fontFamily:
              parentStyle?.fontFamily ??
              Theme.of(context).textTheme.bodyMedium?.fontFamily,
        ),
      ),
    );
  }
}

class _CodeBuilder extends MarkdownElementBuilder {
  _CodeBuilder({
    required this.ready,
    required this.fontSize,
    required this.lineHeight,
    this.maxHeight,
    this.headerLineHeight,
  });
  final bool ready;
  final double fontSize, lineHeight;
  final double? maxHeight;
  final double? headerLineHeight;
  @override
  bool isBlockElement() => true;
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final source = element.textContent;
    final language = element.attributes['language'] ?? '';
    if (language == 'mermaid') {
      return NativeMermaid(
        source: source,
        ready: ready,
        fontSize: fontSize,
        lineHeight: lineHeight,
      );
    }
    final svg = ready && language == 'svg' ? NativeSvg.of(source) : null;
    if (svg != null) {
      return NativeSvgPicture(
        svg: svg,
        source: source,
        headerLineHeight: headerLineHeight ?? lineHeight,
      );
    }
    return NativeCodeBlock(
      source: source,
      language: language,
      headerLineHeight: headerLineHeight ?? lineHeight,
      maxHeight: maxHeight,
    );
  }
}

class _TableBuilder extends MarkdownElementBuilder {
  _TableBuilder({
    required this.size,
    required this.chat,
    this.onLink,
    this.onHtmlNavigate,
    this.onFormSubmit,
    this.imageBuilder,
    this.mediaBuilder,
  });
  final double size;
  final bool chat;
  final void Function(String)? onLink;
  final ValueChanged<NativeHtmlLink>? onHtmlNavigate;
  final ValueChanged<NativeHtmlFormSubmission>? onFormSubmit;
  final MarkdownImageBuilder? imageBuilder;
  final NativeHtmlMediaBuilder? mediaBuilder;

  MarkdownImageBuilder? _cellImageBuilder(BuildContext context, bool isHeader) {
    final imageBuilder = this.imageBuilder;
    if (imageBuilder == null) return null;
    final style = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
          fontSize: size * .92,
          height: 1.5,
          fontWeight: isHeader ? FontWeight.w600 : FontWeight.w400,
        );
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    return (uri, title, alt) => _MarkdownTableInlineImage(
      style: style,
      textScaler: textScaler,
      textDirection: textDirection,
      child: imageBuilder(uri, title, alt),
    );
  }

  /// A short cell is narrower than its column.
  static Widget _aligned(NativeTableCell cell, Widget child) =>
      switch (cell.alignment) {
        'center' => Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: child,
        ),
        'right' => Align(
          alignment: Alignment.topRight,
          heightFactor: 1,
          child: child,
        ),
        _ => child,
      };

  @override
  bool isBlockElement() => true;
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final table = element as NativeTableElement;
    final colors = Theme.of(context).extension<RenderColors>()!;
    return LayoutBuilder(
      builder: (context, constraints) => Container(
        key: const ValueKey('native-markdown-table'),
        clipBehavior: Clip.antiAlias,
        // A clip needs a decoration.
        decoration: const BoxDecoration(),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _WebTableSizing(
            viewportWidth: constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 0,
            child: NativeSelectionGroup(
              table: true,
              child: Table(
                defaultColumnWidth: const _WebTableColumnWidth(),
                defaultVerticalAlignment: TableCellVerticalAlignment.top,
                // Open at the sides: only lines between the rows.
                border: TableBorder(
                  horizontalInside: BorderSide(color: colors['line.default']),
                ),
                children: [
                  for (var row = 0; row < table.rows.length; row++)
                    TableRow(
                      children: [
                        for (final (column, cell) in table.rows[row].indexed)
                          TableCell(
                            verticalAlignment:
                                cell.source.trim().isEmpty &&
                                    (column > 0 ||
                                        table.rows[row].any(
                                          (c) => c.source.trim().isNotEmpty,
                                        ))
                                ? TableCellVerticalAlignment.fill
                                : TableCellVerticalAlignment.top,
                            child: NativeSelectionGroup(
                              tableCell: (row: row, column: column),
                              child: Padding(
                                // The CSS collapsed divider is split between
                                // the two adjacent cells. TableBorder paints
                                // this divider but does not reserve its layout
                                // width, so allocate half on each side here.
                                padding: EdgeInsets.fromLTRB(
                                  column == 0 ? 0 : 10,
                                  row == 0 ? 4 : 8.5,
                                  column == table.rows[row].length - 1 ? 0 : 10,
                                  row == table.rows.length - 1 ? 4 : 8.5,
                                ),
                                child: _AnywhereWrapCell(
                                  enabled: row > 0,
                                  child: _aligned(
                                    cell,
                                    NativeMarkdown(
                                      source: cell.source,
                                      inlineOnly: true,
                                      chat: chat,
                                      linkReferences: table.references,
                                      fontSize: size * .92,
                                      lineHeight: 1.5,
                                      fontWeight: row == 0
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      alignment: switch (cell.alignment) {
                                        'center' => WrapAlignment.center,
                                        'right' => WrapAlignment.end,
                                        _ => WrapAlignment.start,
                                      },
                                      onLink: onLink,
                                      onHtmlNavigate: onHtmlNavigate,
                                      mediaBuilder: mediaBuilder,
                                      onFormSubmit: onFormSubmit,
                                      imageBuilder: _cellImageBuilder(
                                        context,
                                        row == 0,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gives body cells the min-content behavior of the source's
/// `overflow-wrap:anywhere`, while leaving their actual text and selection
/// offsets intact. The paragraph engine already emergency-wraps a long word
/// when layout gives it a narrower width; only its default word-based
/// min-intrinsic measurement needs adapting here.
class _AnywhereWrapCell extends SingleChildRenderObjectWidget {
  const _AnywhereWrapCell({required this.enabled, required super.child});

  final bool enabled;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAnywhereWrapCell(enabled);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderAnywhereWrapCell renderObject,
  ) {
    renderObject.enabled = enabled;
  }
}

class _RenderAnywhereWrapCell extends RenderProxyBox {
  _RenderAnywhereWrapCell(this._enabled);

  bool _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final box = child;
    if (!_enabled || box == null) return box?.getMinIntrinsicWidth(height) ?? 0;
    return _anywhereMinContentWidth(box);
  }

  @override
  double computeMaxIntrinsicWidth(double height) =>
      child?.getMaxIntrinsicWidth(height) ?? 0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      child?.getMinIntrinsicHeight(width) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      child?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final box = child;
    if (box == null) return constraints.smallest;
    return constraints.constrain(box.getDryLayout(constraints));
  }

  @override
  void performLayout() {
    final box = child;
    if (box == null) {
      size = constraints.smallest;
      return;
    }
    box.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(box.size);
  }
}

double _anywhereMinContentWidth(RenderBox box) {
  if (box is RenderNativeHtmlMediaBox) return _intrinsicMinWidth(box);
  if (box is RenderParagraph) return _paragraphMinContentWidth(box);

  if (box is RenderConstrainedBox) {
    final child = box.child;
    final childWidth = child == null ? 0.0 : _anywhereMinContentWidth(child);
    return box.additionalConstraints.constrainWidth(childWidth);
  }

  if (box is RenderPadding) {
    final child = box.child;
    return child == null
        ? box.padding.horizontal
        : _anywhereMinContentWidth(child) + box.padding.horizontal;
  }

  if (box is RenderFlex) {
    final children = _renderBoxChildren(box);
    if (children.isNotEmpty && box.direction == Axis.horizontal) {
      return children.fold<double>(0, (sum, child) {
            final width = _anywhereMinContentWidth(child);
            return sum + width;
          }) +
          box.spacing * math.max(0, children.length - 1);
    }
    if (children.isNotEmpty) {
      return children.fold<double>(
        0,
        (width, child) => math.max(width, _anywhereMinContentWidth(child)),
      );
    }
  }

  if (box is RenderProxyBox) {
    final child = box.child;
    return child == null
        ? _intrinsicMinWidth(box)
        : _anywhereMinContentWidth(child);
  }

  final children = _renderBoxChildren(box);
  if (children.isNotEmpty) {
    return children.fold<double>(
      0,
      (width, child) => math.max(width, _anywhereMinContentWidth(child)),
    );
  }
  return _intrinsicMinWidth(box);
}

double _paragraphMinContentWidth(RenderParagraph paragraph) {
  final atomicWidths = [
    for (
      RenderBox? child = paragraph.firstChild;
      child != null;
      child = paragraph.childAfter(child)
    )
      _intrinsicMinWidth(child),
  ];
  final cached = _paragraphMinContentWidths[paragraph];
  if (cached != null &&
      identical(cached.text, paragraph.text) &&
      cached.textScaler == paragraph.textScaler &&
      cached.textDirection == paragraph.textDirection &&
      cached.locale == paragraph.locale &&
      _sameWidths(cached.atomicWidths, atomicWidths)) {
    return cached.width;
  }

  var width = 0.0;
  final measurements = <(String, TextStyle), double>{};

  double measure(String text, TextStyle style) => measurements.putIfAbsent((
    text,
    style,
  ), () => _measureParagraphText(paragraph, text, style));

  void measureSpan(InlineSpan span, TextStyle inherited) {
    if (span is! TextSpan) return;
    final style = inherited.merge(span.style);
    final text = span.text;
    if (text != null && text.isNotEmpty) {
      final boundaries = CharacterBoundary(text);
      var offset = 0;
      while (offset < text.length) {
        final end = boundaries.getTrailingTextBoundaryAt(offset) ?? text.length;
        final cluster = text.substring(offset, end);
        width = math.max(width, measure(cluster, style));
        offset = end;
      }
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      measureSpan(child, style);
    }
  }

  measureSpan(paragraph.text, const TextStyle());
  // WidgetSpan children (images, TeX parts, and other replaced content) stay
  // atomic. Their own intrinsic contract supplies their minimum width.
  for (final childWidth in atomicWidths) {
    width = math.max(width, childWidth);
  }
  _paragraphMinContentWidths[paragraph] = _ParagraphMinContentMeasurement(
    text: paragraph.text,
    textScaler: paragraph.textScaler,
    textDirection: paragraph.textDirection,
    locale: paragraph.locale,
    atomicWidths: atomicWidths,
    width: width,
  );
  return width;
}

bool _sameWidths(List<double> first, List<double> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}

final _paragraphMinContentWidths = Expando<_ParagraphMinContentMeasurement>(
  'paragraph anywhere min-content width',
);

class _ParagraphMinContentMeasurement {
  const _ParagraphMinContentMeasurement({
    required this.text,
    required this.textScaler,
    required this.textDirection,
    required this.locale,
    required this.atomicWidths,
    required this.width,
  });

  final InlineSpan text;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final Locale? locale;
  final List<double> atomicWidths;
  final double width;
}

double _measureParagraphText(
  RenderParagraph paragraph,
  String text,
  TextStyle style,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

double _intrinsicMinWidth(RenderBox box) {
  final width = box.getMinIntrinsicWidth(double.infinity);
  return width.isFinite ? math.max(0, width) : math.max(0, box.size.width);
}

List<RenderBox> _renderBoxChildren(RenderObject object) {
  final children = <RenderBox>[];
  object.visitChildren((child) {
    if (child is RenderBox) children.add(child);
  });
  return children;
}

/// Give replaced images the baseline and inline strut that CSS assigns in a
/// table cell. Markdown's Flutter builder puts image widgets beside text in a
/// Wrap; a baseline-aligned placeholder restores the cell's line-box descent.
class _MarkdownTableInlineImage extends StatelessWidget {
  const _MarkdownTableInlineImage({
    required this.style,
    required this.textScaler,
    required this.textDirection,
    required this.child,
  });

  final TextStyle style;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Flutter scales WidgetSpan children along with text. CSS text scaling
    // changes the cell's line metrics but leaves a replaced image at its CSS
    // dimensions, so scale the strut font explicitly and keep the span child
    // at its natural size.
    final scaledFontSize = textScaler.scale(style.fontSize ?? 14);
    final scaledStyle = TextStyle(
      fontFamily: style.fontFamily,
      fontSize: scaledFontSize,
      fontWeight: style.fontWeight,
      fontStyle: style.fontStyle,
    );
    return RichText(
      text: TextSpan(
        style: scaledStyle,
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: _MarkdownImageBottomBaseline(child: child),
          ),
        ],
      ),
      textScaler: TextScaler.noScaling,
      textDirection: textDirection,
      textWidthBasis: TextWidthBasis.longestLine,
      strutStyle: StrutStyle(
        fontFamily: style.fontFamily,
        fontFamilyFallback: style.fontFamilyFallback,
        fontSize: scaledFontSize,
        fontWeight: style.fontWeight,
        fontStyle: style.fontStyle,
        height: style.height,
        leading: 0,
        leadingDistribution: TextLeadingDistribution.even,
      ),
    );
  }
}

/// Supplies an inline image's replaced-element baseline without asking
/// builder output (which may include Semantics or Tooltip render objects) to
/// implement dry-baseline queries.
class _MarkdownImageBottomBaseline extends SingleChildRenderObjectWidget {
  const _MarkdownImageBottomBaseline({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMarkdownImageBottomBaseline();
}

class _RenderMarkdownImageBottomBaseline extends RenderProxyBox {
  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => child?.getDryLayout(constraints).height;

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => size.height;
}

/// Gives a Markdown table the browser's 100% width while allowing
/// min-content columns to overflow horizontally in the scroll view.
class _WebTableSizing extends SingleChildRenderObjectWidget {
  const _WebTableSizing({required this.viewportWidth, required super.child});

  final double viewportWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWebTableSizing(viewportWidth);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderWebTableSizing renderObject,
  ) {
    renderObject.viewportWidth = viewportWidth;
  }
}

class _RenderWebTableSizing extends RenderProxyBox {
  _RenderWebTableSizing(this._viewportWidth);

  double _viewportWidth;

  set viewportWidth(double value) {
    if (_viewportWidth == value) return;
    _viewportWidth = value;
    markNeedsLayout();
  }

  double _minimumContentWidth() {
    final child = this.child;
    if (child == null) return 0;
    final width = child.getMinIntrinsicWidth(double.infinity);
    return width.isFinite ? math.max(0, width) : width;
  }

  double get _tableWidth => math.max(_viewportWidth, _minimumContentWidth());

  @override
  double computeMinIntrinsicWidth(double height) => _tableWidth;

  @override
  double computeMaxIntrinsicWidth(double height) => _tableWidth;

  @override
  double computeMinIntrinsicHeight(double width) =>
      child?.getMinIntrinsicHeight(_tableWidth) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      child?.getMaxIntrinsicHeight(_tableWidth) ?? 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final width = constraints.constrainWidth(_tableWidth);
    final childSize = child.getDryLayout(BoxConstraints.tightFor(width: width));
    return constraints.constrain(childSize);
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    final width = constraints.constrainWidth(_tableWidth);
    child.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
    size = constraints.constrain(child.size);
  }
}

/// Allocates a browser-style auto table width from the columns' min/max-content
/// widths. RenderTable's flex shrink updates its deficit while iterating
/// columns, making a max-content flex factor order-dependent. Instead, derive
/// the final width for each column from all columns together: distribute
/// available width above min-content in proportion to each column's remaining
/// max-content capacity. If all columns reach max-content, share any remaining
/// table width evenly. This preserves natural min/max constraints without
/// biasing earlier columns.
class _WebTableColumnWidth extends TableColumnWidth {
  const _WebTableColumnWidth();

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) {
    final columnCells = cells.toList(growable: false);
    if (columnCells.isEmpty) return 0;
    final parent = columnCells.first.parent;
    return _columnIntrinsicWidths(
      columnCells,
      table: parent is RenderTable ? parent : null,
    ).$1;
  }

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) {
    final columnCells = cells.toList(growable: false);
    final intrinsicMax = _intrinsicWidth(columnCells, maximum: true);
    if (!containerWidth.isFinite || columnCells.isEmpty) return intrinsicMax;

    final table = columnCells.first.parent;
    if (table is! RenderTable || table.columns < 1) return intrinsicMax;
    final columnIndex = _columnIndex(table, columnCells.first);
    if (columnIndex == null) return intrinsicMax;

    final minimums = <double>[];
    final maximums = <double>[];
    for (var column = 0; column < table.columns; column++) {
      final metrics = _columnIntrinsicWidths(
        table.column(column),
        table: table,
      );
      minimums.add(metrics.$1);
      maximums.add(metrics.$2);
    }
    return _allocatedColumnWidths(
      minimums,
      maximums,
      containerWidth,
    )[columnIndex];
  }

  static double _intrinsicWidth(
    Iterable<RenderBox> cells, {
    required bool maximum,
  }) {
    final widths = _columnIntrinsicWidths(cells);
    return maximum ? widths.$2 : widths.$1;
  }

  static (double, double) _columnIntrinsicWidths(
    Iterable<RenderBox> cells, {
    RenderTable? table,
  }) {
    final headerCells = table == null
        ? const <RenderBox>{}
        : table.row(0).toSet();
    var minimum = 0.0;
    var maximum = 0.0;
    for (final cell in cells) {
      final cellMax = cell.getMaxIntrinsicWidth(double.infinity);
      final cellMin = headerCells.contains(cell)
          ? cellMax
          : cell.getMinIntrinsicWidth(double.infinity);
      minimum = math.max(minimum, cellMin);
      maximum = math.max(maximum, cellMax);
    }
    return (minimum, math.max(minimum, maximum));
  }

  static int? _columnIndex(RenderTable table, RenderBox cell) {
    final parentData = cell.parentData;
    if (parentData is TableCellParentData && parentData.x != null) {
      return parentData.x;
    }
    // Parent data receives its column during layout, after RenderTable first
    // asks for intrinsic widths. Markdown tables have a child for each cell,
    // so the first row is enough to resolve the initial query as well.
    final firstRow = table.row(0).toList(growable: false);
    final index = firstRow.indexWhere((child) => identical(child, cell));
    return index < 0 ? null : index;
  }

  static List<double> _allocatedColumnWidths(
    List<double> minimums,
    List<double> maximums,
    double availableWidth,
  ) {
    final widths = List<double>.of(minimums);
    if (widths.isEmpty) return widths;
    var remaining = availableWidth - widths.fold<double>(0, (a, b) => a + b);
    if (remaining <= 0) return widths;

    final capacities = [
      for (var index = 0; index < widths.length; index++)
        math.max(0, maximums[index] - widths[index]),
    ];
    final totalCapacity = capacities.fold<double>(0, (a, b) => a + b);
    if (totalCapacity > 0 && remaining < totalCapacity) {
      for (var index = 0; index < widths.length; index++) {
        widths[index] += remaining * capacities[index] / totalCapacity;
      }
      return widths;
    }

    for (var index = 0; index < widths.length; index++) {
      widths[index] += capacities[index];
    }
    remaining -= totalCapacity;
    if (remaining > 1e-7) {
      final share = remaining / widths.length;
      for (var index = 0; index < widths.length; index++) {
        widths[index] += share;
      }
    }
    return widths;
  }
}

/// Markdown task lists are disabled HTML inputs in the reference, not app
/// actions. Draw the small checkbox directly, avoiding Material icon fonts.
class NativeTaskCheckbox extends StatelessWidget {
  const NativeTaskCheckbox({
    super.key,
    required this.checked,
    required this.lineHeight,
  });
  final bool checked;

  /// The height of the line it stands in, before text scaling.
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<RenderColors>()!;
    return Semantics(
      checked: checked,
      enabled: false,
      child: SizedBox(
        height: MediaQuery.textScalerOf(context).scale(lineHeight),
        child: Padding(
          padding: const EdgeInsets.only(right: 2),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: CustomPaint(
              size: const Size.square(15),
              painter: _TaskCheckboxPainter(
                checked: checked,
                fill: colors['text.muted'],
                edge: colors['line.strong'],
                tick: colors['surface.page'],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskCheckboxPainter extends CustomPainter {
  const _TaskCheckboxPainter({
    required this.checked,
    required this.fill,
    required this.edge,
    required this.tick,
  });
  final bool checked;
  final Color fill, edge, tick;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(4),
    );
    if (!checked) {
      canvas.drawRRect(
        shape.deflate(.75),
        Paint()
          ..color = edge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      return;
    }
    canvas.drawRRect(shape, Paint()..color = fill);
    canvas.drawPath(
      Path()
        ..moveTo(4, 7.8)
        ..lineTo(6.6, 10.3)
        ..lineTo(11, 5.2),
      Paint()
        ..color = tick
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(_TaskCheckboxPainter old) =>
      checked != old.checked ||
      fill != old.fill ||
      edge != old.edge ||
      tick != old.tick;
}

/// Lays its child out at full width and paints only whole [lineHeight] rows up
/// to [maxHeight], reporting when the child is taller. Used for the first
/// block of a long document so its preview ends on a line boundary.
class _BoundedBlock extends SingleChildRenderObjectWidget {
  const _BoundedBlock({
    required this.maxHeight,
    required this.lineHeight,
    required this.onMeasured,
    required this.onOverflowChanged,
    required super.child,
  });

  final double maxHeight, lineHeight;
  final ValueChanged<bool> onMeasured;
  final ValueChanged<bool> onOverflowChanged;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBoundedBlock(
    maxHeight: maxHeight,
    lineHeight: lineHeight,
    onMeasured: onMeasured,
    onOverflowChanged: onOverflowChanged,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBoundedBlock renderObject,
  ) {
    renderObject
      ..maxHeight = maxHeight
      ..lineHeight = lineHeight
      ..onMeasured = onMeasured
      ..onOverflowChanged = onOverflowChanged;
  }
}

class _RenderBoundedBlock extends RenderProxyBox {
  _RenderBoundedBlock({
    required this.maxHeight,
    required this.lineHeight,
    required this.onMeasured,
    required this.onOverflowChanged,
  });

  double maxHeight, lineHeight;
  ValueChanged<bool> onMeasured;
  ValueChanged<bool> onOverflowChanged;
  bool? _reported;
  bool _scheduled = false;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(
      BoxConstraints(
        minWidth: constraints.minWidth,
        maxWidth: constraints.maxWidth,
        minHeight: 0,
        maxHeight: double.infinity,
      ),
      parentUsesSize: true,
    );
    final natural = child.size.height;
    final lines = lineHeight > 0
        ? math.max(1, (maxHeight / lineHeight + 0.001).floor())
        : 1;
    final cap = lineHeight > 0
        ? math.min(maxHeight, math.max(lineHeight, lines * lineHeight))
        : maxHeight;
    final bounded = natural > cap + 0.01;
    onMeasured(bounded);
    final height = math.min(natural, cap);
    size = constraints.constrain(Size(child.size.width, height));
    final notify = bounded || _reported == true;
    if (bounded != _reported) _reported = bounded;
    if (notify && !_scheduled) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (attached) onOverflowChanged(bounded);
      });
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    if (child.size.height > size.height + 0.01) {
      context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        (context, offset) => context.paintChild(child, offset),
      );
    } else {
      context.paintChild(child, offset);
    }
  }
}
