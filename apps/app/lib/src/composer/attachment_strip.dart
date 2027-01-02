import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../work/composer/attachments.dart';
import 'composer_input.dart';
import 'image_viewer.dart';
import 'picture_edit.dart';
import 'picture_editor.dart';

/// The height of a tile, and of one in a short window.
const attachmentTileHeight = 104.0;
const attachmentShortTileHeight = 48.0;

/// The space the strip takes in a short window: the tile and the gap above it.
const attachmentShortStripHeight =
    attachmentShortTileHeight + PircSpacing.stackXs;

/// The widest picture tile, as a multiple of its height.
const _widestPicture = 1.4;
const _fileWidth = 148.0;
const _shortFileWidth = 160.0;
const _removeCircle = 24.0;

/// How far the remove button of a small tile stands out of the tile, so that
/// its target leaves part of the tile free.
const _shortRemoveOverhang = 24.0;

const _pictureTypes = {'image/png', 'image/jpeg', 'image/webp', 'image/gif'};

/// The files waiting to be sent, shared by the work composer and a new
/// conversation: one strip of tiles that scrolls sideways. A picture shows
/// itself; any other file, and a picture that cannot be read, is a card with
/// its name. A tap on a picture opens the pictures of the strip on the whole
/// screen, where they can be removed as well. The strip gets lower in a short
/// window, so the field and the buttons stay on screen with the keyboard open.
///
/// Adding the first attachment and removing the last one change the height
/// over `standard` in place.
class ComposerAttachmentRow extends StatefulWidget {
  const ComposerAttachmentRow({
    super.key,
    required this.attachments,
    required this.onDeleted,
    required this.onReplaced,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 0),
  });

  final List<PendingAttachment> attachments;
  final ValueChanged<String> onDeleted;

  /// The file with the given ID was edited, or its original brought back.
  final void Function(String id, PendingAttachment next) onReplaced;
  final EdgeInsetsGeometry padding;

  @override
  State<ComposerAttachmentRow> createState() => _ComposerAttachmentRowState();
}

class _ComposerAttachmentRowState extends State<ComposerAttachmentRow> {
  final _scroll = ScrollController();
  late Set<String> _known = {for (final a in widget.attachments) a.id};

  /// Files were added and the strip follows its end, where they are, while
  /// their tiles take shape; a drag by the user ends it.
  bool _following = false;

  /// Pictures that did not decode: their tiles are file cards.
  final _unreadable = <String>{};

  void _open(PendingAttachment tapped) {
    final l10n = AppLocalizations.of(context);
    ViewerImage shown(PendingAttachment a) =>
        ViewerImage(id: a.id, bytes: a.bytes, name: a.name);
    final pictures = {
      for (final a in widget.attachments)
        if (_isPicture(a) && !_unreadable.contains(a.id)) a.id: a,
    };
    final images = [for (final a in pictures.values) shown(a)];
    ViewerImage? put(ViewerImage image, PendingAttachment next) {
      if (!mounted) return null;
      widget.onReplaced(image.id as String, next);
      pictures[next.id] = next;
      return shown(next);
    }

    showImageViewer(
      context,
      images: images,
      initial: images.indexWhere((image) => image.id == tapped.id),
      actions: [
        ViewerAction.replace(
          icon: LucideIcons.history,
          label: l10n.pictureRestore,
          appliesTo: (image) => pictures[image.id]?.original != null,
          replace: (_, image) async =>
              put(image, pictures[image.id]!.restored()),
        ),
        ViewerAction.replace(
          icon: LucideIcons.pencil,
          label: l10n.pictureEdit,
          // Editing would keep only the first picture of a moving one.
          appliesTo: (image) => !isMovingPicture(image.bytes!),
          replace: (context, image) async {
            final picture = pictures[image.id]!;
            final original = picture.original;
            final edited = await editPicture(
              context,
              bytes: original?.bytes ?? picture.bytes,
              mimeType: original?.mimeType ?? picture.mimeType,
              edit: original?.edit ?? PictureEdit.none,
            );
            return edited == null ? null : put(image, picture.withEdit(edited));
          },
        ),
        ViewerAction(
          icon: LucideIcons.trash2,
          label: l10n.imageViewerRemove,
          removesImage: true,
          // The row's callback of now: the list changed with every removal.
          onSelected: (image) {
            if (!mounted) return false;
            widget.onDeleted(image.id as String);
            return true;
          },
        ),
      ],
    );
  }

  @override
  void didUpdateWidget(ComposerAttachmentRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = {for (final a in widget.attachments) a.id};
    final added = ids.difference(_known);
    _known = ids;
    // An edited picture took the place of another: the strip stays.
    if (added.isNotEmpty &&
        widget.attachments.length > oldWidget.attachments.length) {
      _following = true;
      _showEnd();
    }
  }

  void _showEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_following || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      final duration = PircMotionPolicy.of(
        context,
      ).transition(PircMotion.standard);
      if (duration == Duration.zero) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(end, duration: duration, curve: PircMotion.ease);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final short = composerSavesHeight(context);
    final content = widget.attachments.isEmpty
        ? const SizedBox(width: double.infinity, height: 0)
        // A tap on a tile is part of writing the message: the field keeps
        // the focus.
        : TextFieldTapRegion(
            child: NotificationListener<UserScrollNotification>(
              onNotification: (_) {
                _following = false;
                return false;
              },
              child: SingleChildScrollView(
                key: const ValueKey('composer-attachment-strip'),
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                padding: short
                    ? const EdgeInsets.fromLTRB(
                        PircSpacing.stackMd,
                        PircSpacing.stackXs,
                        PircSpacing.stackMd,
                        0,
                      )
                    : widget.padding,
                child: Row(
                  spacing: PircSpacing.stackSm,
                  children: [
                    for (final attachment in widget.attachments)
                      _AttachmentTile(
                        key: ValueKey('attachment-${attachment.id}'),
                        attachment: attachment,
                        short: short,
                        onRemove: () => widget.onDeleted(attachment.id),
                        onShaped: _showEnd,
                        onUnreadable: () => _unreadable.add(attachment.id),
                        onOpen: () => _open(attachment),
                      ),
                  ],
                ),
              ),
            ),
          );
    if (policy.isOff) return content;
    // Bound the transition too: when the window gets short, the tall strip
    // must not stay over the field for the length of the animation.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: short ? attachmentShortStripHeight : double.infinity,
      ),
      child: AnimatedSize(
        duration: policy.transition(PircMotion.standard),
        curve: policy.transitionCurve(PircMotion.ease),
        alignment: Alignment.topCenter,
        clipBehavior: Clip.hardEdge,
        child: content,
      ),
    );
  }
}

/// A picture decoded no larger than it takes to cover [box], so that many
/// large photographs waiting to be sent do not fill the memory.
@immutable
class ThumbnailImage extends ImageProvider<ThumbnailImage> {
  const ThumbnailImage(this.bytes, this.box);

  final Uint8List bytes;

  /// The tile in physical pixels, at its widest.
  final Size box;

  /// The size to decode a [width] by [height] picture at.
  ui.TargetImageSize targetSize(int width, int height) {
    var scale = math.min(1.0, math.max(box.width / width, box.height / height));
    // A very long picture is bounded on its long side as well.
    scale = math.min(scale, 4 * box.longestSide / math.max(width, height));
    return ui.TargetImageSize(
      width: math.max(1, (width * scale).round()),
      height: math.max(1, (height * scale).round()),
    );
  }

  @override
  Future<ThumbnailImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ThumbnailImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: ui.ImmutableBuffer.fromUint8List(
      bytes,
    ).then((buffer) => decode(buffer, getTargetSize: targetSize)),
    scale: 1,
  );

  @override
  bool operator ==(Object other) =>
      other is ThumbnailImage &&
      identical(other.bytes, bytes) &&
      other.box == box;

  @override
  int get hashCode => Object.hash(identityHashCode(bytes), box);
}

/// Whether [a] can be shown as a picture. A file that came back with an unsent
/// message has no bytes here.
bool _isPicture(PendingAttachment a) =>
    a.uploadId == null &&
    a.bytes.isNotEmpty &&
    _pictureTypes.contains(a.mimeType);

class _AttachmentTile extends StatefulWidget {
  const _AttachmentTile({
    super.key,
    required this.attachment,
    required this.short,
    required this.onRemove,
    required this.onShaped,
    required this.onUnreadable,
    required this.onOpen,
  });

  final PendingAttachment attachment;
  final bool short;
  final VoidCallback onRemove;

  /// The picture was read and the tile took its shape.
  final VoidCallback onShaped;
  final VoidCallback onUnreadable;

  /// Opens the picture; a file card has nothing to open.
  final VoidCallback onOpen;

  @override
  State<_AttachmentTile> createState() => _AttachmentTileState();
}

class _AttachmentTileState extends State<_AttachmentTile> {
  ThumbnailImage? _image;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  /// Width over height once the picture was read.
  double? _shape;
  bool _unreadable = false;
  bool _focused = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_AttachmentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.attachment.bytes, widget.attachment.bytes)) {
      _shape = null;
      _unreadable = false;
    }
    _resolve();
  }

  void _resolve() {
    if (!_isPicture(widget.attachment)) {
      _stop();
      _image = null;
      return;
    }
    // Always the full tile: opening the keyboard does not decode again.
    final height =
        attachmentTileHeight * MediaQuery.devicePixelRatioOf(context);
    final image = ThumbnailImage(
      widget.attachment.bytes,
      Size(height * _widestPicture, height),
    );
    if (image == _image) return;
    _stop();
    _image = image;
    final listener = ImageStreamListener(
      (info, _) {
        final shape = info.image.width / info.image.height;
        info.dispose();
        if (!mounted || shape == _shape) return;
        setState(() => _shape = shape);
        widget.onShaped();
      },
      onError: (_, _) {
        if (!mounted) return;
        setState(() => _unreadable = true);
        widget.onUnreadable();
        widget.onShaped();
      },
    );
    _listener = listener;
    _stream = image.resolve(createLocalImageConfiguration(context))
      ..addListener(listener);
  }

  void _stop() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final attachment = widget.attachment;
    final short = widget.short;
    final picture = _image != null && !_unreadable;
    final height = short ? attachmentShortTileHeight : attachmentTileHeight;
    final width = picture
        ? height * (_shape ?? 1).clamp(1.0, _widestPicture)
        : short
        ? _shortFileWidth
        : _fileWidth;
    final target = short
        ? PircSize.touchTargetMin
        : PircSize.touchTargetPreferred;
    final radius = BorderRadius.circular(PircRadius.md);
    final size = attachment.uploadId == null
        ? formatBytes(attachment.byteSize)
        : null;

    final Widget body = picture
        ? ClipRRect(
            borderRadius: radius,
            child: ColoredBox(
              color: colors['surface.subtle'],
              child: _shape == null
                  ? const SizedBox.expand()
                  : Image(
                      image: _image!,
                      fit: BoxFit.cover,
                      width: width,
                      height: height,
                      gaplessPlayback: true,
                      excludeFromSemantics: true,
                    ),
            ),
          )
        : _FileCard(
            attachment: attachment,
            size: size,
            short: short,
            radius: radius,
          );

    return FocusableActionDetector(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.delete): _RemoveIntent(),
        SingleActivator(LogicalKeyboardKey.backspace): _RemoveIntent(),
      },
      actions: {
        if (picture)
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onOpen();
              return null;
            },
          ),
        _RemoveIntent: CallbackAction<_RemoveIntent>(
          onInvoke: (_) {
            widget.onRemove();
            return null;
          },
        ),
      },
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: SizedBox(
        width: width + (short ? _shortRemoveOverhang : 0),
        height: height,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              width: width,
              height: height,
              child: Semantics(
                container: true,
                image: picture,
                focusable: true,
                button: picture,
                onTap: picture ? widget.onOpen : null,
                label: [attachment.name, if (!picture) ?size].join(', '),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: _focused
                        ? Border.all(color: colors['accent.default'], width: 2)
                        : null,
                  ),
                  child: ExcludeSemantics(
                    child: picture
                        ? GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onOpen,
                            child: body,
                          )
                        : body,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              width: target,
              height: target,
              child: IconButton(
                key: ValueKey('attachment-remove-${attachment.id}'),
                tooltip: l10n.removeAttachment(attachment.name),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  minimumSize: Size.square(target),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: widget.onRemove,
                icon: SizedBox.square(
                  dimension: target,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: EdgeInsets.all(short ? 0 : PircSpacing.stackXs),
                      // Opaque with an outline: it reads on any picture.
                      child: Container(
                        width: _removeCircle,
                        height: _removeCircle,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors['surface.layer'],
                          border: Border.all(color: colors['line.strong']),
                        ),
                        child: Icon(
                          LucideIcons.x,
                          size: PircSize.iconInline,
                          color: colors['text.primary'],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RemoveIntent extends Intent {
  const _RemoveIntent();
}

/// The icon of a file of [type].
IconData fileTypeIcon(String type) {
  if (type.startsWith('image/')) return LucideIcons.fileImage;
  if (type.startsWith('video/')) return LucideIcons.fileVideo;
  if (type.startsWith('audio/')) return LucideIcons.fileMusic;
  if (type == 'application/json') return LucideIcons.fileCode;
  if (type == 'application/pdf' || type.startsWith('text/')) {
    return LucideIcons.fileText;
  }
  if (type.contains('zip') || type.contains('compressed')) {
    return LucideIcons.fileArchive;
  }
  return LucideIcons.file;
}

/// A file that is not shown as a picture: an icon for its type, its name and
/// its size. What does not fit at large text is left out, the name last.
class _FileCard extends StatelessWidget {
  const _FileCard({
    required this.attachment,
    required this.size,
    required this.short,
    required this.radius,
  });

  final PendingAttachment attachment;
  final String? size;
  final bool short;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final nameStyle = (text.bodySmall ?? const TextStyle()).copyWith(
      color: colors['text.primary'],
    );
    final sizeStyle = (text.labelSmall ?? const TextStyle()).copyWith(
      color: colors['text.muted'],
    );
    double line(TextStyle style) =>
        scaler.scale(style.fontSize ?? 12) * (style.height ?? 1.3);
    final icon = Icon(
      fileTypeIcon(attachment.mimeType),
      size: PircSize.iconBar,
      color: colors['text.secondary'],
    );
    Widget name(int lines) =>
        MiddleEllipsis(attachment.name, style: nameStyle, maxLines: lines);

    return Container(
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: colors['surface.subtle'],
        borderRadius: radius,
        border: Border.all(color: colors['line.default']),
      ),
      padding: short
          ? const EdgeInsets.only(
              left: PircSpacing.stackSm,
              right: PircSpacing.stackMd,
            )
          : const EdgeInsets.all(PircSpacing.stackSm),
      child: short
          ? Row(
              spacing: PircSpacing.stackXs,
              children: [
                icon,
                Expanded(child: name(1)),
              ],
            )
          : LayoutBuilder(
              builder: (context, bounds) {
                var left = bounds.maxHeight - line(nameStyle);
                final showIcon = left >= PircSize.iconBar;
                if (showIcon) left -= PircSize.iconBar;
                final showSize = size != null && left >= line(sizeStyle);
                if (showSize) left -= line(sizeStyle);
                final lines = left >= line(nameStyle) ? 2 : 1;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (showIcon) ...[icon, const Spacer()],
                    name(lines),
                    if (showSize) Text(size!, maxLines: 1, style: sizeStyle),
                  ],
                );
              },
            ),
    );
  }
}

/// A file name cut in the middle when it does not fit, so that its end and
/// its extension stay readable.
class MiddleEllipsis extends StatelessWidget {
  const MiddleEllipsis(
    this.text, {
    super.key,
    required this.style,
    required this.maxLines,
  });

  final String text;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: maxLines,
      );
      bool fits(String value) {
        painter
          ..text = TextSpan(text: value, style: style)
          ..layout(maxWidth: bounds.maxWidth);
        return !painter.didExceedMaxLines;
      }

      var shown = text;
      if (!fits(text)) {
        final characters = text.characters.toList();
        String cut(int kept) {
          // The end holds the extension and a little of the name.
          final dot = characters.lastIndexOf('.');
          final wanted = dot < 0 ? 4 : characters.length - dot + 4;
          final tail = math.min(wanted, (kept + 1) ~/ 2 + 2);
          final end = math.min(tail, kept);
          return '${characters.take(kept - end).join()}\u2026'
              '${characters.skip(characters.length - end).join()}';
        }

        var low = 0;
        var high = characters.length - 1;
        while (low < high) {
          final middle = (low + high + 1) ~/ 2;
          if (fits(cut(middle))) {
            low = middle;
          } else {
            high = middle - 1;
          }
        }
        shown = cut(low);
      }
      painter.dispose();
      return Text(
        shown,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    },
  );
}
