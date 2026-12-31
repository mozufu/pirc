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
  const NativePicture({required this.name, required this.builder});

  final String name;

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
  });

  final NativePicture picture;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = NativePictureScope.maybeOf(context);
    return Semantics(
      image: true,
      button: scope != null,
      label: picture.name,
      excludeSemantics: true,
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
      picture: NativePicture(
        name: tr('Diagram'),
        builder: (_) => _LargeDiagram(source: source),
      ),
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

/// An SVG in a message as a still picture on white paper, with its source one
/// tap away. One that cannot be drawn is its source.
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
  bool _showsSource = false;
  bool _failed = false;

  @override
  void didUpdateWidget(NativeSvgPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _showsSource = _failed = false;
  }

  void _toggle() => setState(() => _showsSource = !_showsSource);

  Widget _draw({double? width, double? height}) => SvgPicture.string(
    widget.svg.source,
    width: width,
    height: height,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) {
      if (!_failed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _failed = true);
        });
      }
      return const SizedBox.shrink();
    },
  );

  @override
  Widget build(BuildContext context) {
    RenderL10n.watch(context);
    if (_showsSource || _failed) {
      return NativeCodeBlock(
        source: widget.source,
        language: 'svg',
        headerLineHeight: widget.headerLineHeight,
        action: _failed
            ? null
            : (label: tr('Show picture'), onPressed: _toggle),
      );
    }
    final colors = Theme.of(context).extension<RenderColors>()!;
    final svg = widget.svg;
    final maxHeight = NativePictureScope.maybeOf(context)?.maxHeight ?? 480;
    final shape = BorderRadius.circular(12);
    return Container(
      key: const ValueKey('native-svg-picture'),
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: colors['code.bg'], borderRadius: shape),
      foregroundDecoration: BoxDecoration(
        borderRadius: shape,
        border: Border.all(color: colors['line.hairline']),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NativeCodeHeader(
            language: 'svg',
            lineHeight: widget.headerLineHeight,
            actions: [(label: tr('Show source'), onPressed: _toggle)],
          ),
          NativePictureButton(
            picture: NativePicture(
              name: svg.title ?? tr('Picture'),
              builder: (_) => AspectRatio(
                aspectRatio: svg.size.aspectRatio,
                child: ColoredBox(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SvgPicture.string(
                      svg.source,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
              ),
            ),
            // Drawn for a page: most have dark lines and no ground of their
            // own.
            child: Ink(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final room = constraints.maxWidth;
                  final wanted = svg.fixedSize ? svg.size.width : room;
                  final width = math.min(
                    math.min(wanted, room),
                    maxHeight * svg.size.aspectRatio,
                  );
                  return Center(
                    heightFactor: 1,
                    child: _draw(
                      width: width,
                      height: width / svg.size.aspectRatio,
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
