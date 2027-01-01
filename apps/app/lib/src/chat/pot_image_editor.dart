import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../platform/files.dart';
import '../route_transition.dart';
import 'pot_image_crop.dart';

part 'pot_image_editor_parts.dart';

/// The result of adjusting a pot's picture locally.
///
/// [original] is the untouched original bytes of the chosen picture and
/// [contentType] its type (`image/png`, `image/jpeg` or `image/webp`).
/// [thumbnail] is the 512 x 512 PNG rendered from the original with
/// [composition], without baking in a mask shape.
///
/// No upload or other request is made here. The save layer uploads
/// [original] as `ImageRole.original` and [thumbnail] as
/// `ImageRole.thumbnail`, then writes [composition] with the assigned IDs.
/// The composition's IDs are empty when the picture is new or was changed;
/// they keep the passed-in IDs when an existing picture only had its
/// composition adjusted. Send the appearance only to a Gateway that
/// announces `features.pots.version` 2 or later.
@immutable
class PotImageEdit {
  const PotImageEdit({
    required this.original,
    required this.thumbnail,
    required this.contentType,
    required this.composition,
  });

  /// The original picture's bytes, unchanged.
  final Uint8List original;

  /// A 512 x 512 PNG rendered with the stored composition; no mask shape is
  /// baked in.
  final Uint8List thumbnail;

  /// The original's media type: `image/png`, `image/jpeg` or `image/webp`.
  final String contentType;

  /// The composition to store with the original and thumbnail. Its image IDs
  /// stay empty for a new picture and are filled by the save layer.
  final PotImageAppearance composition;
}

/// Picks a new pot picture when [original] is null, or adjusts [original]
/// (starting from [initial] when given) with the local crop and brightness
/// editor.
///
/// Returns null when the user cancels or the picture cannot be used; a pick
/// or read failure is shown in a pirc sheet. Nothing is uploaded or saved
/// here, so the caller decides when the composed appearance is written and
/// must not send it to a Gateway older than `features.pots.version` 2.
///
/// With [resultOnly] the original is not sent, so it may be larger than one a
/// pot keeps (up to [FilesPlatform.maxPickBytes]); more pixels than
/// [potImageMaxSide] a side are scaled down while it is read. The previews
/// then show no pot's badge.
Future<PotImageEdit?> editPotImage(
  BuildContext context, {
  Uint8List? original,
  PotImageAppearance? initial,
  bool resultOnly = false,
}) async {
  final l10n = AppLocalizations.of(context);
  Uint8List? bytes = original;
  var composition = initial;
  if (bytes == null) {
    try {
      bytes = await _pickPotImageBytes(context, l10n, resultOnly: resultOnly);
    } on _PotCropFailure catch (error) {
      if (context.mounted) await _showPotCropError(context, error.message);
      return null;
    }
    if (bytes == null) return null;
    // A newly picked picture starts a fresh composition with no image IDs.
    composition = null;
    if (!context.mounted) return null;
  }
  final sourceBytes = bytes;
  final ({ui.Image image, String contentType}) decoded;
  try {
    decoded = await _decodePotImage(sourceBytes, l10n, resultOnly: resultOnly);
  } on _PotCropFailure catch (error) {
    if (context.mounted) await _showPotCropError(context, error.message);
    return null;
  }
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) {
    decoded.image.dispose();
    return null;
  }
  return pushPircPage<PotImageEdit>(
    context,
    'pot-image-editor',
    _PotImageEditorScreen(
      originalBytes: sourceBytes,
      sourceImage: decoded.image,
      contentType: decoded.contentType,
      initial: composition,
      resultOnly: resultOnly,
    ),
    fullscreenDialog: true,
  );
}

class _PotCropFailure implements Exception {
  const _PotCropFailure(this.message);
  final String message;
}

int _maxBytes({required bool resultOnly}) =>
    resultOnly ? FilesPlatform.maxPickBytes : potImageMaxBytes;

Future<Uint8List?> _pickPotImageBytes(
  BuildContext context,
  AppLocalizations l10n, {
  required bool resultOnly,
}) async {
  final maxBytes = _maxBytes(resultOnly: resultOnly);
  final container = ProviderScope.containerOf(context, listen: false);
  final files = container.read(filesPlatformProvider);
  if (files != null) {
    final FilePick pick;
    try {
      pick = await files.pick(
        multiple: false,
        mimeTypes: const ['image/png', 'image/jpeg', 'image/webp'],
        maxBytes: maxBytes,
      );
    } on FilesFailure catch (error) {
      if (error.code == FilesError.busy) return null;
      throw _PotCropFailure(l10n.potCropPickFailed);
    } on Object {
      throw _PotCropFailure(l10n.potCropPickFailed);
    }
    if (pick.refused.isNotEmpty) {
      final reason = pick.refused.first.reason;
      throw _PotCropFailure(
        reason == RefusedFile.tooLarge
            ? l10n.potCropPictureTooLarge
            : l10n.potCropPictureNotRead,
      );
    }
    if (pick.files.isEmpty) return null;
    return pick.files.first.bytes;
  }
  try {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'images',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
          mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
          uniformTypeIdentifiers: [
            'public.png',
            'public.jpeg',
            'org.webmproject.webp',
          ],
        ),
      ],
    );
    if (file == null) return null;
    if (await file.length() > maxBytes) {
      throw _PotCropFailure(l10n.potCropPictureTooLarge);
    }
    return await file.readAsBytes();
  } on _PotCropFailure {
    rethrow;
  } on Object {
    throw _PotCropFailure(l10n.potCropPickFailed);
  }
}

Future<({ui.Image image, String contentType})> _decodePotImage(
  Uint8List bytes,
  AppLocalizations l10n, {
  required bool resultOnly,
}) async {
  if (bytes.length > _maxBytes(resultOnly: resultOnly)) {
    throw _PotCropFailure(l10n.potCropPictureTooLarge);
  }
  final contentType = potImageContentType(bytes);
  if (contentType == null) {
    throw _PotCropFailure(l10n.potCropPictureUnsupported);
  }
  final ui.Codec codec;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        if (width > potImageMaxSide || height > potImageMaxSide) {
          if (resultOnly) {
            // One side only: the other follows the picture's own shape.
            return width >= height
                ? const ui.TargetImageSize(width: potImageMaxSide)
                : const ui.TargetImageSize(height: potImageMaxSide);
          }
          throw _PotCropFailure(l10n.potCropPictureTooLarge);
        }
        return const ui.TargetImageSize();
      },
    );
  } on _PotCropFailure {
    rethrow;
  } on Object {
    throw _PotCropFailure(l10n.potCropPictureNotRead);
  }
  ui.FrameInfo frame;
  try {
    frame = await codec.getNextFrame();
  } on Object {
    codec.dispose();
    throw _PotCropFailure(l10n.potCropPictureNotRead);
  }
  codec.dispose();
  final image = frame.image;
  if (image.width <= 0 ||
      image.height <= 0 ||
      image.width > potImageMaxSide ||
      image.height > potImageMaxSide) {
    image.dispose();
    throw _PotCropFailure(
      image.width <= 0 || image.height <= 0
          ? l10n.potCropPictureNotRead
          : l10n.potCropPictureTooLarge,
    );
  }
  return (image: image, contentType: contentType);
}

Future<void> _showPotCropError(BuildContext context, String message) async {
  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context);
  await showPircSheet<void>(
    context,
    useRootNavigator: true,
    title: l10n.potCropErrorTitle,
    builder: (sheetContext) {
      final colors = PircColorTokens.of(sheetContext);
      return Padding(
        key: const ValueKey('pot-crop-error'),
        padding: const EdgeInsets.fromLTRB(
          PircSpacing.gutterPhone,
          0,
          PircSpacing.gutterPhone,
          PircSpacing.stackXl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: PircSpacing.stackLg,
          children: [
            Text(
              message,
              style: Theme.of(
                sheetContext,
              ).textTheme.bodyMedium?.copyWith(color: colors['text.secondary']),
            ),
            FilledButton(
              key: const ValueKey('pot-crop-error-close'),
              style: inkButtonStyle(sheetContext),
              onPressed: () => Navigator.of(sheetContext).pop(),
              child: Text(l10n.close),
            ),
          ],
        ),
      );
    },
  );
}

const Rect _referenceMaskRect = Rect.fromLTWH(
  55,
  potCropMaskTop,
  potCropMaskSize,
  potCropMaskSize,
);

class _PotImageEditorScreen extends StatefulWidget {
  const _PotImageEditorScreen({
    required this.originalBytes,
    required this.sourceImage,
    required this.contentType,
    required this.resultOnly,
    this.initial,
  });

  /// See [editPotImage].
  final bool resultOnly;
  final Uint8List originalBytes;
  final ui.Image sourceImage;
  final String contentType;
  final PotImageAppearance? initial;

  @override
  State<_PotImageEditorScreen> createState() => _PotImageEditorScreenState();
}

class _PotImageEditorScreenState extends State<_PotImageEditorScreen>
    with SingleTickerProviderStateMixin {
  late Uint8List _sourceBytes;
  late ui.Image _sourceImage;
  late String _contentType;
  final List<ui.Image> _retiredSources = [];
  late double _centerX;
  late double _centerY;
  late double _scale;
  late int _brightness;
  late String _originalId;
  late String _thumbnailId;
  bool _dragging = false;
  bool _saving = false;

  late final AnimationController _guides;
  Curve _guidesCurve = PircMotion.ease;

  ui.Image? _previewImage;
  _UiImageProvider? _previewProvider;
  bool _previewBusy = false;
  bool _previewDirty = false;
  bool _disposed = false;

  PotCropMetrics? _gestureStart;
  Offset? _gestureFocalStart;
  Rect? _gestureMaskRect;

  @override
  void initState() {
    super.initState();
    _sourceBytes = widget.originalBytes;
    _sourceImage = widget.sourceImage;
    _contentType = widget.contentType;
    _guides = AnimationController(vsync: this, duration: PircMotion.cropGuides);
    final initial = widget.initial;
    _originalId = initial?.original ?? '';
    _thumbnailId = initial?.thumbnail ?? '';
    final start = potCropMetrics(
      imageWidth: _sourceImage.width.toDouble(),
      imageHeight: _sourceImage.height.toDouble(),
      centerX: initial?.centerX ?? 0.5,
      centerY: initial?.centerY ?? 0.5,
      scale: initial?.scale ?? potCropDefaultScale,
      maskRect: _referenceMaskRect,
    );
    _centerX = start.centerX;
    _centerY = start.centerY;
    _scale = start.scale;
    _brightness = (initial?.brightness ?? 0).clamp(
      potCropMinBrightness,
      potCropMaxBrightness,
    );
    _requestPreview();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    _guides.duration = policy.transition(PircMotion.cropGuides);
    _guidesCurve = policy.transitionCurve(PircMotion.ease);
  }

  @override
  void dispose() {
    _disposed = true;
    _guides.dispose();
    final preview = _previewImage;
    if (preview != null) preview.dispose();
    final provider = _previewProvider;
    if (provider != null) {
      PaintingBinding.instance.imageCache.evict(provider);
    }
    if (!_previewBusy) _disposeAllSources();
    super.dispose();
  }

  void _disposeAllSources() {
    final seen = <ui.Image>{};
    for (final image in [..._retiredSources, _sourceImage]) {
      if (seen.add(image)) image.dispose();
    }
    _retiredSources.clear();
  }

  void _requestPreview() {
    _previewDirty = true;
    if (!_previewBusy) unawaited(_drainPreview());
  }

  Future<void> _drainPreview() async {
    _previewBusy = true;
    try {
      while (mounted && _previewDirty) {
        _previewDirty = false;
        final centerX = _centerX;
        final centerY = _centerY;
        final scale = _scale;
        final brightness = _brightness;
        final source = _sourceImage;
        final image = await renderPotCropImage(
          source,
          centerX: centerX,
          centerY: centerY,
          scale: scale,
          brightness: brightness,
          size: 256,
          quality: ui.FilterQuality.medium,
        );
        if (!mounted) {
          image.dispose();
          break;
        }
        if (_previewDirty) {
          image.dispose();
          continue;
        }
        _setPreviewImage(image);
      }
    } finally {
      _previewBusy = false;
      if (_disposed) {
        _disposeAllSources();
      } else {
        _disposeRetiredSources();
      }
    }
  }

  void _setPreviewImage(ui.Image image) {
    final previous = _previewImage;
    final previousProvider = _previewProvider;
    final provider = _UiImageProvider(image);
    _previewImage = image;
    _previewProvider = provider;
    if (previousProvider != null) {
      PaintingBinding.instance.imageCache.evict(previousProvider);
    }
    setState(() {});
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _disposeRetiredSources() {
    if (_previewBusy || _disposed) return;
    for (final retired in _retiredSources) {
      if (!identical(retired, _sourceImage)) retired.dispose();
    }
    _retiredSources.clear();
  }

  void _setFreshComposition() {
    final fresh = potCropMetrics(
      imageWidth: _sourceImage.width.toDouble(),
      imageHeight: _sourceImage.height.toDouble(),
      centerX: 0.5,
      centerY: 0.5,
      scale: potCropDefaultScale,
      maskRect: _referenceMaskRect,
    );
    _centerX = fresh.centerX;
    _centerY = fresh.centerY;
    _scale = fresh.scale;
  }

  void _setScale(double value) {
    if (_saving) return;
    final next = potCropTransformed(
      imageWidth: _sourceImage.width.toDouble(),
      imageHeight: _sourceImage.height.toDouble(),
      startCenterX: _centerX,
      startCenterY: _centerY,
      startScale: _scale,
      newScale: value,
      focalStart: _referenceMaskRect.center,
      focalNow: _referenceMaskRect.center,
      maskRect: _referenceMaskRect,
    );
    if (next.scale == _scale &&
        next.centerX == _centerX &&
        next.centerY == _centerY) {
      return;
    }
    setState(() {
      _scale = next.scale;
      _centerX = next.centerX;
      _centerY = next.centerY;
    });
    _requestPreview();
  }

  void _setBrightness(int value) {
    if (_saving) return;
    final clamped = value.clamp(potCropMinBrightness, potCropMaxBrightness);
    if (clamped == _brightness) return;
    setState(() => _brightness = clamped);
    _requestPreview();
  }

  void _beginDrag() {
    if (_dragging) return;
    setState(() => _dragging = true);
    _guides.forward();
  }

  void _endDrag() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    _guides.reverse();
  }

  void _handleWheel(PointerScrollEvent event, Rect maskRect) {
    if (_saving || event.scrollDelta.dy == 0) return;
    final factor = event.scrollDelta.dy < 0
        ? potCropWheelStep
        : 1 / potCropWheelStep;
    final next = potCropTransformed(
      imageWidth: _sourceImage.width.toDouble(),
      imageHeight: _sourceImage.height.toDouble(),
      startCenterX: _centerX,
      startCenterY: _centerY,
      startScale: _scale,
      newScale: _scale * factor,
      focalStart: maskRect.center,
      focalNow: maskRect.center,
      maskRect: maskRect,
    );
    setState(() {
      _scale = next.scale;
      _centerX = next.centerX;
      _centerY = next.centerY;
    });
    _requestPreview();
  }

  void _reset() {
    if (_saving) return;
    setState(() {
      _setFreshComposition();
      _brightness = 0;
    });
    _requestPreview();
  }

  Future<void> _changeImage() async {
    if (_saving) return;
    final l10n = AppLocalizations.of(context);
    Uint8List? bytes;
    try {
      bytes = await _pickPotImageBytes(
        context,
        l10n,
        resultOnly: widget.resultOnly,
      );
    } on _PotCropFailure catch (error) {
      if (mounted) await _showPotCropError(context, error.message);
      return;
    }
    if (bytes == null || !mounted) return;
    final ({ui.Image image, String contentType}) decoded;
    try {
      decoded = await _decodePotImage(
        bytes,
        l10n,
        resultOnly: widget.resultOnly,
      );
    } on _PotCropFailure catch (error) {
      if (mounted) await _showPotCropError(context, error.message);
      return;
    }
    if (!mounted) {
      decoded.image.dispose();
      return;
    }
    final old = _sourceImage;
    late PotCropMetrics fresh;
    setState(() {
      _sourceBytes = bytes!;
      _sourceImage = decoded.image;
      _contentType = decoded.contentType;
      _originalId = '';
      _thumbnailId = '';
      _brightness = 0;
      fresh = potCropMetrics(
        imageWidth: _sourceImage.width.toDouble(),
        imageHeight: _sourceImage.height.toDouble(),
        centerX: 0.5,
        centerY: 0.5,
        scale: potCropDefaultScale,
        maskRect: _referenceMaskRect,
      );
      _centerX = fresh.centerX;
      _centerY = fresh.centerY;
      _scale = fresh.scale;
    });
    _retiredSources.add(old);
    _requestPreview();
  }

  void _cancel() {
    if (_saving || ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _finish() async {
    if (_saving) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _saving = true);
    try {
      final metrics = potCropMetrics(
        imageWidth: _sourceImage.width.toDouble(),
        imageHeight: _sourceImage.height.toDouble(),
        centerX: _centerX,
        centerY: _centerY,
        scale: _scale,
        maskRect: _referenceMaskRect,
      );
      final thumbnail = await renderPotImageThumbnail(
        _sourceImage,
        centerX: metrics.centerX,
        centerY: metrics.centerY,
        scale: metrics.scale,
        brightness: _brightness,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final edit = PotImageEdit(
        original: _sourceBytes,
        thumbnail: thumbnail,
        contentType: _contentType,
        composition: PotImageAppearance(
          original: _originalId,
          thumbnail: _thumbnailId,
          centerX: metrics.centerX,
          centerY: metrics.centerY,
          scale: metrics.scale,
          brightness: _brightness,
        ),
      );
      Navigator.of(context, rootNavigator: true).pop(edit);
    } on Object {
      if (!mounted) return;
      setState(() => _saving = false);
      await _showPotCropError(context, l10n.potCropPictureNotRead);
    }
  }

  String _zoomLabel() => '${_scale.toStringAsFixed(1)}×';

  String _brightnessLabel(int value) => value > 0 ? '+$value' : '$value';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        key: const ValueKey('pot-crop-screen'),
        backgroundColor: colors['surface.page'],
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topBar(context, l10n),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final viewport = MediaQuery.sizeOf(context);
                      if (viewport.height >= 600) {
                        return _cropArea(context, l10n);
                      }
                      return SizedBox(
                        height: viewport.height * 0.48,
                        child: FittedBox(
                          child: SizedBox(
                            width: constraints.maxWidth,
                            child: _cropArea(context, l10n),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: 640,
                            minHeight: constraints.maxHeight,
                          ),
                          child: SizedBox(
                            width: double.infinity,
                            child: IntrinsicHeight(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _controls(context, l10n),
                                  _previews(context, l10n),
                                  const Spacer(),
                                  _footer(context, l10n),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context, AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    return SizedBox(
      height: PircSize.topBar,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          spacing: 4,
          children: [
            IconButton(
              key: const ValueKey('pot-crop-cancel'),
              tooltip: l10n.cancel,
              onPressed: _saving ? null : _cancel,
              color: colors['text.primary'],
              icon: const Icon(LucideIcons.x, size: PircSize.iconBar),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Semantics(
                  header: true,
                  child: Text(
                    l10n.potCropTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontSize: PircType.titleCard.size,
                      height: 22 / PircType.titleCard.size,
                      fontWeight: FontWeight.w600,
                      color: colors['text.primary'],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilledButton(
                key: const ValueKey('pot-crop-done'),
                onPressed: _saving ? null : _finish,
                style: FilledButton.styleFrom(
                  backgroundColor: colors['action.primary'],
                  foregroundColor: colors['action.onPrimary'],
                  disabledBackgroundColor: colors['action.primary'].withValues(
                    alpha: 0.5,
                  ),
                  disabledForegroundColor: colors['action.onPrimary']
                      .withValues(alpha: 0.5),
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  shape: const StadiumBorder(),
                  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize: PircType.button.size,
                    height: 20 / PircType.button.size,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: _saving
                    ? PircProgress(
                        size: PircProgressSize.inline,
                        color: colors['action.onPrimary'],
                        semanticLabel: l10n.done,
                      )
                    : Text(l10n.done),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cropArea(BuildContext context, AppLocalizations l10n) {
    return SizedBox(
      height: potCropAreaHeight,
      width: double.infinity,
      child: ColoredBox(
        color: potCropAreaColor,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final maskRect = potCropMaskRect(width);
            final metrics = potCropMetrics(
              imageWidth: _sourceImage.width.toDouble(),
              imageHeight: _sourceImage.height.toDouble(),
              centerX: _centerX,
              centerY: _centerY,
              scale: _scale,
              maskRect: maskRect,
            );
            return Semantics(
              label: l10n.potCropCanvasLabel,
              image: true,
              child: Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    _handleWheel(event, maskRect);
                  }
                },
                child: GestureDetector(
                  key: const ValueKey('pot-crop-area'),
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: _saving
                      ? null
                      : (details) {
                          final start = potCropMetrics(
                            imageWidth: _sourceImage.width.toDouble(),
                            imageHeight: _sourceImage.height.toDouble(),
                            centerX: _centerX,
                            centerY: _centerY,
                            scale: _scale,
                            maskRect: maskRect,
                          );
                          _gestureStart = start;
                          _gestureFocalStart = details.localFocalPoint;
                          _gestureMaskRect = maskRect;
                          _beginDrag();
                        },
                  onScaleUpdate: _saving
                      ? null
                      : (details) {
                          final start = _gestureStart;
                          final focalStart = _gestureFocalStart;
                          final mask = _gestureMaskRect;
                          if (start == null ||
                              focalStart == null ||
                              mask == null) {
                            return;
                          }
                          final next = potCropTransformed(
                            imageWidth: _sourceImage.width.toDouble(),
                            imageHeight: _sourceImage.height.toDouble(),
                            startCenterX: start.centerX,
                            startCenterY: start.centerY,
                            startScale: start.scale,
                            newScale: start.scale * details.scale,
                            focalStart: focalStart,
                            focalNow: details.localFocalPoint,
                            maskRect: mask,
                          );
                          setState(() {
                            _scale = next.scale;
                            _centerX = next.centerX;
                            _centerY = next.centerY;
                          });
                          _requestPreview();
                        },
                  onScaleEnd: _saving
                      ? null
                      : (_) {
                          _gestureStart = null;
                          _gestureFocalStart = null;
                          _gestureMaskRect = null;
                          _endDrag();
                        },
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: AnimatedBuilder(
                          animation: _guides,
                          builder: (context, _) {
                            return CustomPaint(
                              key: const ValueKey('pot-crop-canvas'),
                              painter: _PotCropPainter(
                                image: _sourceImage,
                                metrics: metrics,
                                brightness: _brightness,
                                guideOpacity: _guidesCurve.transform(
                                  _guides.value,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 10,
                        child: IgnorePointer(
                          child: Text(
                            _dragging
                                ? l10n.potCropHintDragging
                                : l10n.potCropHint,
                            key: const ValueKey('pot-crop-hint'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: PircType.caption.size,
                              height: 18 / PircType.caption.size,
                              color: Color.fromRGBO(255, 255, 255, 0.78),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  double _gutter(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 390 ? 12 : 16;

  double _labelWidth(BuildContext context, AppLocalizations l10n) {
    final style = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: PircType.bodySmall.size,
        height: 20 / PircType.bodySmall.size,
        fontWeight: FontWeight.w600,
      ),
    );
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    var width = 64.0;
    for (final text in [
      l10n.potCropZoom,
      l10n.potCropBrightness,
      l10n.potCropPreview,
    ]) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      width = math.max(width, painter.width);
      painter.dispose();
    }
    return width.ceilToDouble();
  }

  Widget _rowLabel(String text, Color color, double width) => SizedBox(
    width: width,
    child: Text(
      text,
      style: TextStyle(
        fontSize: PircType.bodySmall.size,
        height: 20 / PircType.bodySmall.size,
        fontWeight: FontWeight.w600,
        color: color,
      ),
    ),
  );

  Widget _controls(BuildContext context, AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    final valueStyle = TextStyle(
      fontSize: PircType.secondary.size,
      height: 18 / PircType.secondary.size,
      color: colors['text.secondary'],
      fontFeatures: [ui.FontFeature.tabularFigures()],
    );
    final sliderTheme = SliderTheme.of(context);
    final gutter = _gutter(context);
    final labelWidth = _labelWidth(context, l10n);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 10, gutter, 4),
      child: Column(
        spacing: 2,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Row(
              spacing: 10,
              children: [
                _rowLabel(l10n.potCropZoom, colors['text.primary'], labelWidth),
                Icon(
                  LucideIcons.circleMinus,
                  size: PircSize.iconInline,
                  color: colors['text.muted'],
                ),
                Expanded(
                  child: Semantics(
                    label: l10n.potCropZoom,
                    child: SliderTheme(
                      data: sliderTheme.copyWith(
                        trackShape: const _PotCropTrackShape(centered: false),
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: PircSize.sliderThumbRadius,
                          elevation: 2,
                          pressedElevation: 4,
                        ),
                      ),
                      child: Slider(
                        key: const ValueKey('pot-crop-zoom'),
                        value: _scale,
                        min: potCropMinScale,
                        max: potCropMaxScale,
                        divisions: 200,
                        onChanged: _saving ? null : _setScale,
                        semanticFormatterCallback: (value) =>
                            '${value.toStringAsFixed(1)}×',
                      ),
                    ),
                  ),
                ),
                Icon(
                  LucideIcons.circlePlus,
                  size: PircSize.iconInline,
                  color: colors['text.muted'],
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    _zoomLabel(),
                    key: const ValueKey('pot-crop-zoom-value'),
                    textAlign: TextAlign.right,
                    style: valueStyle,
                  ),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Row(
              spacing: 10,
              children: [
                _rowLabel(
                  l10n.potCropBrightness,
                  colors['text.primary'],
                  labelWidth,
                ),
                Icon(
                  LucideIcons.circle,
                  size: PircSize.iconInline,
                  color: colors['text.muted'],
                ),
                Expanded(
                  child: Semantics(
                    label: l10n.potCropBrightness,
                    child: SliderTheme(
                      data: sliderTheme.copyWith(
                        trackShape: const _PotCropTrackShape(centered: true),
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: PircSize.sliderThumbRadius,
                          elevation: 2,
                          pressedElevation: 4,
                        ),
                      ),
                      child: Slider(
                        key: const ValueKey('pot-crop-brightness'),
                        value: _brightness.toDouble(),
                        min: potCropMinBrightness.toDouble(),
                        max: potCropMaxBrightness.toDouble(),
                        divisions: potCropMaxBrightness - potCropMinBrightness,
                        onChanged: _saving
                            ? null
                            : (value) => _setBrightness(value.round()),
                        semanticFormatterCallback: (value) =>
                            _brightnessLabel(value.round()),
                      ),
                    ),
                  ),
                ),
                Icon(
                  LucideIcons.sun,
                  size: PircSize.iconInline,
                  color: colors['text.muted'],
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    _brightnessLabel(_brightness),
                    key: const ValueKey('pot-crop-brightness-value'),
                    textAlign: TextAlign.right,
                    style: valueStyle,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _previews(BuildContext context, AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    Widget item({
      required String keyName,
      required String caption,
      required double diameter,
      bool badge = false,
      bool dark = false,
    }) => _PotCropPreview(
      key: ValueKey(keyName),
      previewKey: ValueKey('$keyName-avatar'),
      caption: caption,
      diameter: diameter,
      badge: badge,
      dark: dark,
      shapeId: 'circle',
      provider: _previewProvider,
    );
    final gutter = _gutter(context);
    final labelWidth = _labelWidth(context, l10n);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _rowLabel(
              l10n.potCropPreview,
              colors['text.primary'],
              labelWidth,
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    item(
                      keyName: 'pot-crop-preview-88',
                      caption: '88',
                      diameter: AvatarSize.lg.diameter,
                    ),
                    item(
                      keyName: 'pot-crop-preview-list',
                      caption: l10n.potCropPreviewList,
                      diameter: AvatarSize.standard.diameter,
                      badge: !widget.resultOnly,
                    ),
                    item(
                      keyName: 'pot-crop-preview-28',
                      caption: '28',
                      diameter: AvatarSize.sm.diameter,
                    ),
                    item(
                      keyName: 'pot-crop-preview-dark',
                      caption: l10n.potCropPreviewDark,
                      diameter: AvatarSize.standard.diameter,
                      badge: !widget.resultOnly,
                      dark: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context, AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          _PotCropPillButton(
            key: const ValueKey('pot-crop-reset'),
            label: l10n.potCropReset,
            onPressed: _saving ? null : _reset,
          ),
          _PotCropPillButton(
            key: const ValueKey('pot-crop-change'),
            label: l10n.potCropChange,
            onPressed: _saving ? null : _changeImage,
          ),
        ],
      ),
    );
  }
}
