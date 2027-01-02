import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../render_bridge.dart';
import 'picture_edit.dart';

/// A picture the viewer shows. [id] tells it from the others in the list.
@immutable
class ViewerImage {
  const ViewerImage({
    required this.id,
    required Uint8List this.bytes,
    required this.name,
  }) : builder = null,
       source = null,
       language = '';

  /// One the app draws, such as a diagram.
  const ViewerImage.drawn({
    required this.id,
    required WidgetBuilder this.builder,
    required this.name,
    this.source,
    this.language = '',
  }) : bytes = null;

  final Object id;
  final Uint8List? bytes;
  final WidgetBuilder? builder;

  /// What it is drawn from, which can be shown in its place.
  final String? source;
  final String language;
  final String name;
}

/// Something that can be done with the picture on screen.
@immutable
class ViewerAction {
  const ViewerAction({
    required this.icon,
    required this.label,
    required bool Function(ViewerImage image) this.onSelected,
    this.removesImage = false,
  }) : replace = null,
       appliesTo = null,
       builder = null;

  /// One with a control of its own.
  const ViewerAction.control(
    Widget Function(BuildContext context, ViewerImage image) this.builder,
  ) : icon = null,
      label = '',
      onSelected = null,
      replace = null,
      appliesTo = null,
      removesImage = false;

  /// One that puts another picture in the place of the one on screen.
  const ViewerAction.replace({
    required this.icon,
    required this.label,
    required Future<ViewerImage?> Function(
      BuildContext context,
      ViewerImage image,
    )
    this.replace,
    this.appliesTo,
  }) : onSelected = null,
       builder = null,
       removesImage = false;

  final IconData? icon;
  final String label;
  final Widget Function(BuildContext context, ViewerImage image)? builder;

  /// Returns false when what the pictures came from is gone: the viewer then
  /// closes.
  final bool Function(ViewerImage image)? onSelected;

  /// Returns the picture to show instead, or null to keep this one.
  final Future<ViewerImage?> Function(BuildContext context, ViewerImage image)?
  replace;

  /// The pictures that have the action; null for all of them.
  final bool Function(ViewerImage image)? appliesTo;

  /// The picture leaves the viewer once [onSelected] ran.
  final bool removesImage;
}

/// Shows [images] on the whole screen, starting at [initial]. Close, Escape
/// and system Back return to the screen that opened it, with the focus where
/// it was.
Future<void> showImageViewer(
  BuildContext context, {
  required List<ViewerImage> images,
  int initial = 0,
  List<ViewerAction> actions = const [],
}) async {
  final previousFocus = FocusManager.instance.primaryFocus;
  // The backdrop is dark in both themes.
  final theme = appTheme(
    Brightness.dark,
    fontFamilyFallback:
        Theme.of(context).textTheme.bodyMedium?.fontFamilyFallback ?? const [],
  );
  await pushPircViewer<void>(
    context,
    'image-viewer',
    Theme(
      data: theme,
      child: _ImageViewer(images: images, initial: initial, actions: actions),
    ),
  );
  if (previousFocus != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (previousFocus.context == null || !previousFocus.canRequestFocus) {
        return;
      }
      previousFocus.requestFocus();
    });
  }
}

class _ImageViewer extends StatefulWidget {
  const _ImageViewer({
    required this.images,
    required this.initial,
    required this.actions,
  });

  final List<ViewerImage> images;
  final int initial;
  final List<ViewerAction> actions;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  late final _images = List.of(widget.images);
  late int _index = widget.initial.clamp(0, _images.length - 1);
  late final _pages = PageController(initialPage: _index);
  bool _zoomed = false;
  bool _showsSource = false;
  int _fingers = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  void _go(int step) {
    final next = _index + step;
    if (next < 0 || next >= _images.length) return;
    final duration = PircMotionPolicy.of(
      context,
    ).transition(PircMotion.standard);
    if (duration == Duration.zero) {
      _pages.jumpToPage(next);
    } else {
      _pages.animateToPage(next, duration: duration, curve: PircMotion.ease);
    }
  }

  Future<void> _run(ViewerAction action) async {
    final image = _images[_index];
    if (action.replace case final replace?) {
      final next = await replace(context, image);
      final at = _images.indexOf(image);
      if (next == null || at < 0 || !mounted) return;
      setState(() {
        _images[at] = next;
        if (at == _index) _zoomed = false;
      });
      return;
    }
    if (!action.onSelected!(image)) {
      _close();
      return;
    }
    if (!action.removesImage) return;
    if (_images.length == 1) {
      _close();
      return;
    }
    setState(() {
      _images.removeAt(_index);
      _index = math.min(_index, _images.length - 1);
      _zoomed = false;
    });
    _pages.jumpToPage(_index);
  }

  void _setFingers(int change) {
    final before = _fingers >= 2;
    _fingers = math.max(0, _fingers + change);
    if (before != _fingers >= 2) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final image = _images[_index];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _close,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: const ValueKey('image-viewer'),
            backgroundColor: colors['surface.page'],
            body: SafeArea(
              child: Column(
                children: [
                  SizedBox(
                    // Grows with large text.
                    height: math.max(
                      PircSize.topBar,
                      MediaQuery.textScalerOf(context).scale(36),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: PircSpacing.stackXs),
                        IconButton(
                          tooltip: l10n.close,
                          icon: const Icon(LucideIcons.x),
                          onPressed: _close,
                        ),
                        const SizedBox(width: PircSpacing.stackXs),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Flexible(
                                child: Text(
                                  image.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.titleSmall,
                                ),
                              ),
                              if (_images.length > 1)
                                Flexible(
                                  child: Text(
                                    '${_index + 1} / ${_images.length}',
                                    style: text.bodySmall?.copyWith(
                                      color: colors['text.muted'],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (image.source != null)
                          IconButton(
                            tooltip: _showsSource
                                ? l10n.filesShowPicture
                                : l10n.filesShowSource,
                            icon: Icon(
                              _showsSource
                                  ? LucideIcons.image
                                  : LucideIcons.code,
                            ),
                            onPressed: () =>
                                setState(() => _showsSource = !_showsSource),
                          ),
                        for (final action in widget.actions)
                          if (action.builder case final control?)
                            control(context, image)
                          else if (action.appliesTo?.call(image) ?? true)
                            IconButton(
                              tooltip: action.label,
                              icon: Icon(action.icon),
                              onPressed: () => _run(action),
                            ),
                        const SizedBox(width: PircSpacing.stackXs),
                      ],
                    ),
                  ),
                  Expanded(
                    // Two fingers zoom; they must not turn the page.
                    child: Listener(
                      onPointerDown: (_) => _setFingers(1),
                      onPointerUp: (_) => _setFingers(-1),
                      onPointerCancel: (_) => _setFingers(-1),
                      child: PageView.builder(
                        controller: _pages,
                        physics: _zoomed || _fingers >= 2
                            ? const NeverScrollableScrollPhysics()
                            : null,
                        itemCount: _images.length,
                        onPageChanged: (index) => setState(() {
                          _index = index;
                          _zoomed = false;
                          _showsSource = false;
                        }),
                        itemBuilder: (context, index) =>
                            _showsSource && index == _index
                            ? _Source(image: _images[index])
                            : _ZoomableImage(
                                key: ValueKey(_images[index].id),
                                image: _images[index],
                                onZoomed: (zoomed) {
                                  if (zoomed != _zoomed) {
                                    setState(() => _zoomed = zoomed);
                                  }
                                },
                              ),
                      ),
                    ),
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

/// What a picture is drawn from, with Copy.
class _Source extends StatelessWidget {
  const _Source({required this.image});

  final ViewerImage image;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(PircSpacing.stackMd),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: PircSelectionArea(
          child: NativeCodeBlock(
            source: image.source!,
            language: image.language,
          ),
        ),
      ),
    ),
  );
}

/// One picture, whole until it is pinched or tapped twice.
class _ZoomableImage extends StatefulWidget {
  const _ZoomableImage({
    super.key,
    required this.image,
    required this.onZoomed,
  });

  final ViewerImage image;
  final ValueChanged<bool> onZoomed;

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage> {
  static const _doubleTapScale = 2.5;

  final _view = TransformationController();
  Offset _tapped = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _view.addListener(_onTransform);
  }

  void _onTransform() {
    final zoomed = _view.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
    widget.onZoomed(zoomed);
  }

  void _toggle() {
    if (_zoomed) {
      _view.value = Matrix4.identity();
      return;
    }
    // The tapped point stays under the finger.
    final shift = _tapped * (1 - _doubleTapScale);
    _view.value = Matrix4.identity()
      ..translateByDouble(shift.dx, shift.dy, 0, 1)
      ..scaleByDouble(_doubleTapScale, _doubleTapScale, 1, 1);
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return GestureDetector(
      onDoubleTapDown: (details) => _tapped = details.localPosition,
      onDoubleTap: _toggle,
      child: InteractiveViewer(
        transformationController: _view,
        maxScale: 8,
        // A drag over the whole picture belongs to the page.
        panEnabled: _zoomed,
        child: SizedBox.expand(
          child: switch (widget.image) {
            ViewerImage(:final builder?, :final name) => Semantics(
              image: true,
              label: name,
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.all(PircSpacing.stackMd),
                child: Center(child: Builder(builder: builder)),
              ),
            ),
            // No larger than the screen can use when it is zoomed: a photo of
            // many megapixels would fill the memory.
            ViewerImage(:final bytes, :final name) => Image(
              image: ResizeImage(
                MemoryImage(bytes!),
                width: pictureEditMaxSide,
                height: pictureEditMaxSide,
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.contain,
              semanticLabel: name,
              errorBuilder: (context, _, _) => Center(
                child: Text(
                  l10n.imageUnreadable,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          },
        ),
      ),
    );
  }
}
