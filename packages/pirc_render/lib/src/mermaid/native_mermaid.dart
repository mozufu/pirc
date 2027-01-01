import 'diagram_colors.dart';
import '../render_l10n.dart';
import 'package:flutter/material.dart';
import '../native_picture.dart';
import '../render_theme.dart';
import 'flowchart.dart';
import 'requirement_parser.dart';
import 'requirement_rendering.dart';
import 'c4_parser.dart';
import 'c4_layout.dart';
import 'c4_rendering.dart';
import 'mindmap_parser.dart';
import 'mindmap_rendering.dart';
import 'timeline_parser.dart';
import 'timeline_rendering.dart';
import 'sequence.dart';
import 'pie.dart';
import 'class_diagram.dart';
import 'state_diagram.dart';
import 'er_diagram.dart';
import 'er_rendering.dart';
import 'gantt_parser.dart';
import 'gantt_rendering.dart';
import 'quadrant_parser.dart';
import 'quadrant_rendering.dart';
import 'xy_parser.dart';
import 'xy_rendering.dart';
import 'journey_parser.dart';
import 'journey_rendering.dart';
import 'kanban_parser.dart';
import 'kanban_rendering.dart';
import 'sankey_parser.dart';
import 'sankey_rendering.dart';
import 'd3_sankey_layout.dart';
import 'block_parser.dart';
import 'block_layout.dart';
import 'block_rendering.dart';
import 'git_graph_parser.dart';
import 'git_graph_rendering.dart';
import 'packet_parser.dart';
import 'packet_rendering.dart';
import 'radar_parser.dart';
import 'radar_rendering.dart';
import 'architecture_parser.dart';
import 'architecture_rendering.dart';

/// Mermaid fences share the web container and defer diagrams until streaming
/// ends. Every successful figure is Flutter paint/layout; unsupported grammar
/// remains visibly identified, with its source intact.
class NativeMermaid extends StatefulWidget {
  const NativeMermaid({
    super.key,
    required this.source,
    this.ready = true,
    this.clock,
    this.fontSize = 15,
    this.lineHeight = 1.65,
  });
  final String source;
  final DateTime? clock;
  final bool ready;
  final double fontSize, lineHeight;

  @override
  State<NativeMermaid> createState() => _NativeMermaidState();
}

class _NativeMermaidState extends State<NativeMermaid> {
  /// The figure is kept while everything it is drawn from stays the same, so
  /// a rebuild of the message neither parses nor paints it again.
  Object? _inputs;
  Widget? _drawn;

  @override
  Widget build(BuildContext context) {
    RenderL10n.watch(context);
    final small = NativePictureScope.maybeOf(context)?.small ?? false;
    final inputs = (
      widget.source,
      widget.clock,
      widget.ready,
      widget.fontSize,
      widget.lineHeight,
      Theme.of(context),
      MediaQuery.widthOf(context),
      Localizations.maybeLocaleOf(context),
      small,
    );
    if (inputs != _inputs) {
      _inputs = inputs;
      // Its own layer: whatever repaints around it leaves it as it is.
      _drawn = RepaintBoundary(child: _draw(context, small: small));
    }
    return _drawn!;
  }

  Widget _draw(BuildContext context, {required bool small}) {
    final NativeMermaid(:source, :clock, :ready, :fontSize, :lineHeight) =
        widget;
    final colors = Theme.of(context).extension<RenderColors>()!;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget? figure;
    String? error;
    final (:title, :body) = _withoutFrontMatter(source);
    final plain = body.replaceAll(_settings, '');
    // Settings a diagram cannot follow, such as a theme, do not keep it from
    // being drawn.
    for (final text in [body, if (plain != body) plain]) {
      if (!ready || figure != null) break;
      try {
        figure = _figure(context, text, dark: dark, clock: clock);
        error = null;
      } on FormatException catch (e) {
        error = 'Mermaid: ${e.message.split('\n').first}';
      } catch (_) {
        // A diagram the parser or layout fails on keeps its source in view.
        error = 'Mermaid: ${tr("Content could not be rendered")}';
      }
    }
    if (figure != null && title != null) {
      figure = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                height: 1.5,
                fontWeight: FontWeight.w600,
                color: DiagramColors.ink(dark),
              ),
            ),
          ),
          figure,
        ],
      );
    }
    const key = ValueKey('native-mermaid-block');
    if (figure != null) {
      // Straight on the page: the nodes are its only surfaces.
      return Container(
        key: key,
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: small ? 0 : 4),
        child: small
            ? NativeSmallDiagram(source: source, figure: figure)
            : NativePictureButton(
                picture: nativeDiagramPicture(source),
                readsOut: true,
                child: _MermaidSvgLineBox(
                  fontSize: fontSize,
                  lineHeight: lineHeight,
                  child: figure,
                ),
              ),
      );
    }
    return Container(
      key: key,
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors['code.bg'],
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              source,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.6,
                letterSpacing: 0,
                color: colors['text.secondary'],
              ),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.65,
                  color: colors['status.danger'],
                  letterSpacing: 0,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// `%%{init: ...}%%`, which may cover several lines.
final _settings = RegExp(r'%%\{.*?\}%%[ \t]*\n?', dotAll: true);

({String? title, String body}) _withoutFrontMatter(String source) {
  final match = RegExp(
    r'^\s*---[ \t]*\n(.*?)\n[ \t]*---[ \t]*(?:\n|$)',
    dotAll: true,
  ).firstMatch(source);
  if (match == null) return (title: null, body: source);
  final title = RegExp(
    r'^title:[ \t]*(.+?)[ \t]*$',
    multiLine: true,
  ).firstMatch(match.group(1)!)?.group(1);
  return (
    title: title == null || title.length < 2
        ? title
        : title.replaceAll(RegExp('^["\']|["\']\$'), ''),
    body: source.substring(match.end),
  );
}

Widget _figure(
  BuildContext context,
  String source, {
  required bool dark,
  DateTime? clock,
}) {
  final kind = source
      .split('\n')
      .map((line) => line.trim())
      .firstWhere(
        (line) => line.isNotEmpty && !line.startsWith('%%'),
        orElse: () => '',
      );
  if (RegExp(r'^(flowchart|graph)(-elk)?(\s|$)').hasMatch(kind)) {
    return NativeMermaidFlowchart(
      source: source,
      dark: dark,
      parsed: parseNativeMermaidFlowchart(source),
    );
  } else if (RegExp(
    r'^requirementDiagram(?:\s|$)',
    caseSensitive: false,
  ).hasMatch(kind)) {
    final diagram = parseNativeMermaidRequirement(source);
    _release(layoutNativeMermaidRequirement(diagram, dark: dark).painters);
    return NativeMermaidRequirement(diagram: diagram, dark: dark);
  } else if (RegExp(r'^packet(?:-beta)?(?:\s|$)').hasMatch(kind)) {
    return NativeMermaidPacket(
      diagram: parseNativeMermaidPacket(source),
      dark: dark,
    );
  } else if (RegExp(r'^radar(?:-beta)?(?:\s|$)').hasMatch(kind)) {
    return NativeMermaidRadar(
      diagram: parseNativeMermaidRadar(source),
      dark: dark,
    );
  } else if (RegExp(r'^architecture(?:-beta)?(?:\s|$)').hasMatch(kind)) {
    return NativeMermaidArchitecture(
      diagram: parseNativeMermaidArchitecture(source),
      dark: dark,
    );
  } else if (RegExp(
    r'^C4(?:Context|Container|Component|Dynamic|Deployment)(?:\s|$)',
  ).hasMatch(kind)) {
    final diagram = parseNativeMermaidC4(source);
    validateNativeC4Styles(diagram);
    _release(
      layoutNativeMermaidC4(
        diagram,
        screenWidth: MediaQuery.widthOf(context),
        resolveColor: nativeC4Color,
      ).painters,
    );
    return NativeMermaidC4(diagram: diagram, dark: dark);
  } else if (RegExp(r'^gitGraph\b', caseSensitive: false).hasMatch(kind)) {
    final diagram = parseNativeMermaidGitGraph(source);
    return NativeMermaidGitGraph(diagram: diagram, dark: dark);
  } else if (kind.toLowerCase() == 'mindmap') {
    final diagram = parseNativeMermaidMindmap(source);
    layoutNativeMermaidMindmap(
      diagram,
      width: MediaQuery.widthOf(context),
      dark: dark,
      fontFamily:
          Theme.of(context).extension<NativeMindmapTypography>()?.fontFamily ??
          Theme.of(context).textTheme.bodyMedium?.fontFamily,
      letterSpacing:
          Theme.of(
            context,
          ).extension<NativeMindmapTypography>()?.labelLetterSpacing ??
          0,
    );
    return NativeMermaidMindmap(diagram: diagram, dark: dark);
  } else if (kind.startsWith('timeline')) {
    final diagram = parseNativeMermaidTimeline(source);
    final typography =
        Theme.of(context).extension<NativeTimelineTypography>() ??
        const NativeTimelineTypography();
    layoutNativeMermaidTimeline(
      diagram,
      width: MediaQuery.widthOf(context),
      dark: dark,
      fontFamily:
          typography.fontFamily ??
          Theme.of(context).textTheme.bodyMedium?.fontFamily,
      letterSpacing: typography.letterSpacing,
      titleFontSize: typography.titleFontSize,
      titleLetterSpacing: typography.titleLetterSpacing,
      svgXHeight: typography.svgXHeight,
    );
    return NativeMermaidTimeline(diagram: diagram, dark: dark);
  } else if (kind == 'sequenceDiagram') {
    return NativeMermaidSequence(
      source: source,
      dark: dark,
      parsed: parseNativeMermaidSequence(source),
    );
  } else if (kind == 'classDiagram' || kind == 'classDiagram-v2') {
    return NativeMermaidClassDiagram(
      source: source,
      dark: dark,
      parsed: parseNativeMermaidClassDiagram(source),
    );
  } else if (kind == 'erDiagram') {
    return NativeMermaidErDiagram(
      source: source,
      dark: dark,
      parsed: parseNativeMermaidErDiagram(source),
    );
  } else if (kind == 'stateDiagram-v2') {
    return NativeMermaidStateDiagram(
      source: source,
      dark: dark,
      parsed: parseNativeMermaidStateDiagram(source),
    );
  } else if (kind == 'quadrantChart') {
    final diagram = parseNativeMermaidQuadrant(source);
    layoutNativeMermaidQuadrant(
      diagram,
      width: MediaQuery.widthOf(context),
      dark: dark,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    );
    return NativeMermaidQuadrant(diagram: diagram, dark: dark);
  } else if (RegExp(r'^xychart(?:-beta)?(?:\s|$)').hasMatch(kind)) {
    final diagram = parseNativeMermaidXYChart(source);
    layoutNativeMermaidXYChart(
      diagram,
      width: MediaQuery.widthOf(context),
      dark: dark,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    );
    return NativeMermaidXYChart(diagram: diagram, dark: dark);
  } else if (kind == 'gantt') {
    final diagram = parseNativeMermaidGantt(source, clock: clock);
    final layout = layoutNativeMermaidGantt(
      diagram,
      width: MediaQuery.widthOf(context),
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    );
    return NativeMermaidGantt(
      diagram: diagram,
      layout: layout,
      dark: dark,
      clock: clock,
    );
  } else if (RegExp(r'^pie(?:\s|$)').hasMatch(kind)) {
    return NativeMermaidPie(diagram: parseNativeMermaidPie(source), dark: dark);
  } else if (RegExp(r'^block(?:-beta)?$').hasMatch(kind)) {
    final diagram = parseNativeMermaidBlock(source);
    layoutNativeMermaidBlock(
      diagram,
      width: MediaQuery.widthOf(context),
      dark: dark,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    );
    return NativeMermaidBlockChart(diagram: diagram, dark: dark);
  } else if (kind == 'kanban') {
    final board = parseNativeMermaidKanban(source);
    layoutNativeMermaidKanban(
      board,
      width: MediaQuery.widthOf(context),
      dark: dark,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: NativeMermaidKanban(board: board, dark: dark),
    );
  } else if (RegExp(r'^sankey(?:-beta)?$').hasMatch(kind)) {
    final diagram = parseNativeMermaidSankey(source);
    layoutNativeMermaidSankey(
      diagram,
      dark: dark,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: NativeMermaidSankey(diagram: diagram, dark: dark),
    );
  } else if (kind.toLowerCase() == 'journey') {
    return NativeMermaidJourney(
      diagram: parseNativeMermaidJourney(source),
      dark: dark,
    );
  } else {
    throw FormatException(
      tr(
        "This diagram type is not yet supported by the native Mermaid renderer",
      ),
    );
  }
}

/// The browser's inline SVG keeps its own pixel-sized labels as surrounding
/// Markdown text scales. Match that line box without WidgetSpan applying a
/// second transform and extra leading above the figure.
class _MermaidSvgLineBox extends StatelessWidget {
  const _MermaidSvgLineBox({
    required this.child,
    required this.fontSize,
    required this.lineHeight,
  });
  final Widget child;
  final double fontSize, lineHeight;
  @override
  Widget build(BuildContext context) {
    RenderL10n.watch(context);
    final scaler = MediaQuery.textScalerOf(context);
    final text = TextPainter(
      text: TextSpan(
        text: ' ',
        style: TextStyle(
          fontFamily: DefaultTextStyle.of(context).style.fontFamily,
          fontSize: fontSize,
          letterSpacing: 0,
        ),
      ),
      textScaler: scaler,
      textDirection: Directionality.of(context),
    )..layout();
    final extra =
        (scaler.scale(fontSize) * lineHeight - text.preferredLineHeight).clamp(
          0.0,
          double.infinity,
        );
    text.dispose();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MediaQuery.withNoTextScaling(child: child),
        SizedBox(height: extra),
      ],
    );
  }
}

/// Painters of a layout made only to find out whether the diagram can be drawn.
void _release(List<TextPainter> painters) {
  for (final painter in painters) {
    painter.dispose();
  }
}
