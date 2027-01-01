import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'code_block.dart';
import 'mermaid/native_mermaid.dart';
import 'native_svg.dart';
import 'render_l10n.dart';
import 'render_theme.dart';

/// A picture drawn from text in a message, to be shown large.
class NativePicture {
  const NativePicture({
    required this.name,
    required this.builder,
    required this.source,
    required this.language,
  });

  final String name;

  /// What it is drawn from, and the language of that.
  final String source;
  final String language;

  /// Draws it as large as its place, in the theme it is built in.
  final WidgetBuilder builder;
}

/// Where the pictures below are drawn: how the app opens one, and whether
/// they are small ones of a chat, that fit the bubble.
class NativePictureScope extends InheritedWidget {
  const NativePictureScope({
    super.key,
    required this.onOpen,
    this.small = false,
    required super.child,
  });

  final void Function(BuildContext context, NativePicture picture) onOpen;
  final bool small;

  static NativePictureScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativePictureScope>();

  /// The greatest height of a picture in a message.
  double get maxHeight => small ? 200 : 480;

  @override
  bool updateShouldNotify(NativePictureScope oldWidget) =>
      small != oldWidget.small;
}

/// Opens [picture] by a tap or a key.
class NativePictureButton extends StatelessWidget {
  const NativePictureButton({
    super.key,
    required this.picture,
    required this.child,
    this.readsOut = false,
  });

  final NativePicture picture;
  final Widget child;

  /// Whether [child] describes itself to a screen reader better than the name
  /// of the picture does.
  final bool readsOut;

  @override
  Widget build(BuildContext context) {
    final scope = NativePictureScope.maybeOf(context);
    return Semantics(
      image: !readsOut,
      button: scope != null,
      label: readsOut ? null : picture.name,
      excludeSemantics: !readsOut,
      onTap: scope == null ? null : () => scope.onOpen(context, picture),
      child: scope == null
          ? child
          : SelectionContainer.disabled(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => scope.onOpen(context, picture),
                  child: child,
                ),
              ),
            ),
    );
  }
}

/// The diagram in a Mermaid [source], to be shown large.
NativePicture nativeDiagramPicture(String source) => NativePicture(
  name: tr('Diagram'),
  source: source,
  language: 'mermaid',
  builder: (_) => _LargeDiagram(source: source),
);

/// The picture in an SVG, to be shown large.
NativePicture nativeSvgPicture(NativeSvg svg, String source) => NativePicture(
  name: svg.title ?? tr('Picture'),
  source: source,
  language: 'svg',
  builder: (_) => AspectRatio(
    aspectRatio: svg.size.aspectRatio,
    child: NativeSvgDrawing(svg: svg),
  ),
);

/// A diagram as a small picture: laid out as on a page and scaled down whole.
class NativeSmallDiagram extends StatelessWidget {
  const NativeSmallDiagram({
    super.key,
    required this.source,
    required this.figure,
  });

  final String source;
  final Widget figure;

  static const _pageWidth = 480.0;

  @override
  Widget build(BuildContext context) {
    final scope = NativePictureScope.maybeOf(context)!;
    final page = MediaQuery.of(
      context,
    ).copyWith(size: Size(_pageWidth, MediaQuery.heightOf(context)));
    return NativePictureButton(
      picture: nativeDiagramPicture(source),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: scope.maxHeight),
        child: Center(
          heightFactor: 1,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: IgnorePointer(
              child: MediaQuery(
                data: page,
                child: SizedBox(width: _pageWidth, child: figure),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LargeDiagram extends StatelessWidget {
  const _LargeDiagram({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => FittedBox(
      child: SizedBox(
        width: math.max(NativeSmallDiagram._pageWidth, constraints.maxWidth),
        child: IgnorePointer(child: NativeMermaid(source: source)),
      ),
    ),
  );
}

/// Draws [svg] as large as its place. One that could not be read on the page
/// of the present theme lies on paper.
class NativeSvgDrawing extends StatelessWidget {
  const NativeSvgDrawing({
    super.key,
    required this.svg,
    this.fit = BoxFit.contain,
    this.onFailed,
  });

  final NativeSvg svg;
  final BoxFit fit;
  final VoidCallback? onFailed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paper = svg.paper(theme.brightness);
    final drawing = SvgPicture.string(
      svg.source,
      fit: fit,
      width: double.infinity,
      height: double.infinity,
      excludeFromSemantics: true,
      theme: SvgTheme(
        currentColor: paper == null
            ? theme.extension<RenderColors>()!['text.primary']
            : paper.computeLuminance() > .5
            ? Colors.black
            : Colors.white,
      ),
      errorBuilder: (_, _, _) {
        final failed = onFailed;
        if (failed != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => failed());
        }
        return const SizedBox.shrink();
      },
    );
    if (paper == null) return drawing;
    return ColoredBox(
      color: paper,
      child: Padding(padding: const EdgeInsets.all(12), child: drawing),
    );
  }
}

/// An SVG in a message as a still picture, with nothing around it. One that
/// cannot be drawn is its source.
class NativeSvgPicture extends StatefulWidget {
  const NativeSvgPicture({
    super.key,
    required this.svg,
    required this.source,
    this.headerLineHeight = 1.65,
  });

  final NativeSvg svg;
  final String source;
  final double headerLineHeight;

  @override
  State<NativeSvgPicture> createState() => _NativeSvgPictureState();
}

class _NativeSvgPictureState extends State<NativeSvgPicture> {
  bool _failed = false;

  @override
  void didUpdateWidget(NativeSvgPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    RenderL10n.watch(context);
    if (_failed) {
      return NativeCodeBlock(
        source: widget.source,
        language: 'svg',
        headerLineHeight: widget.headerLineHeight,
      );
    }
    final svg = widget.svg;
    final maxHeight = NativePictureScope.maybeOf(context)?.maxHeight ?? 480;
    return LayoutBuilder(
      key: const ValueKey('native-svg-picture'),
      builder: (context, constraints) {
        final room = constraints.maxWidth;
        final wanted = svg.fixedSize ? svg.size.width : room;
        final width = math.min(
          math.min(wanted, room),
          maxHeight * svg.size.aspectRatio,
        );
        return Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: SizedBox(
            width: width,
            height: width / svg.size.aspectRatio,
            child: NativePictureButton(
              picture: nativeSvgPicture(svg, widget.source),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: NativeSvgDrawing(
                  svg: svg,
                  onFailed: () {
                    if (mounted && !_failed) setState(() => _failed = true);
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
