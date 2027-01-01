import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'composer/image_viewer.dart';
import 'message_fold.dart';

/// Shows [pictures] on the whole screen, starting with [first].
void openPictures(
  BuildContext context,
  List<NativePicture> pictures, [
  int first = 0,
]) => showImageViewer(
  context,
  initial: first,
  images: [
    for (final picture in pictures)
      ViewerImage.drawn(
        id: picture,
        builder: picture.builder,
        name: picture.name,
        source: picture.source,
        language: picture.language,
      ),
  ],
);

/// What a pot's message is made of in a chat: its texts, each in the frame of
/// the bubble, and between them the pictures it drew, as if it had sent them.
/// Pictures without a word between them are one album.
List<BubblePart> potMessageParts({
  required String messageId,
  required String body,
}) {
  final parts = NativeChatPart.split(body);
  final result = <BubblePart>[];
  final pictures = <NativeChatPart>[];
  void endPictures() {
    if (pictures.isEmpty) return;
    result.add(BubblePart.bare(MessagePictures(parts: List.of(pictures))));
    pictures.clear();
  }

  for (final part in parts) {
    if (part.language != null) {
      pictures.add(part);
      continue;
    }
    endPictures();
    result.add(
      BubblePart.framed(
        PotMessageBody(
          messageId: messageId,
          body: part.source,
          // A message with pictures is there at once.
          reveal: parts.length == 1,
        ),
      ),
    );
  }
  endPictures();
  return result;
}

/// The pictures sent together in a chat.
class MessagePictures extends StatelessWidget {
  const MessagePictures({super.key, required this.parts});

  final List<NativeChatPart> parts;

  static const _maxHeight = 320.0;
  static const _inset = EdgeInsets.all(12);

  /// A tiny picture still is one that can be seen and tapped.
  static const _minWidth = 120.0;

  NativePicture _picture(NativeChatPart part) => part.language == 'svg'
      ? nativeSvgPicture(NativeSvg.of(part.source)!, part.source)
      : nativeDiagramPicture(part.source);

  @override
  Widget build(BuildContext context) {
    final pictures = [for (final part in parts) _picture(part)];
    return NativePictureScope(
      small: true,
      onOpen: (context, picture) => openPictures(
        context,
        pictures,
        math.max(
          0,
          pictures.indexWhere((other) => other.source == picture.source),
        ),
      ),
      child: parts.length == 1
          ? _single(context, pictures.single)
          : PircPictureAlbum(
              key: const ValueKey('message-album'),
              borderRadius: BubbleCorners.of(context),
              count: parts.length,
              labelOf: (index) => pictures[index].name,
              onOpen: (index) => openPictures(context, pictures, index),
              tileBuilder: (context, index) => _tile(context, parts[index]),
            ),
    );
  }

  Widget _tile(BuildContext context, NativeChatPart part) {
    final svg = part.language == 'svg' ? NativeSvg.of(part.source)! : null;
    if (svg == null) {
      return Padding(
        padding: _inset,
        // One that cannot be drawn is its source, which is as tall as it is.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: 282,
            child: NativeMermaid(source: part.source),
          ),
        ),
      );
    }
    // A picture with a ground of its own fills the tile, as a photo does.
    if (svg.covered) return NativeSvgDrawing(svg: svg, fit: BoxFit.cover);
    final drawing = NativeSvgDrawing(svg: svg);
    return svg.paper(Theme.of(context).brightness) == null
        ? Padding(padding: _inset, child: drawing)
        : drawing;
  }

  Widget _single(BuildContext context, NativePicture picture) {
    final part = parts.single;
    if (part.language != 'svg') {
      return _PictureCard(child: NativeMermaid(source: part.source));
    }
    final svg = NativeSvg.of(part.source)!;
    final drawing = NativeSvgDrawing(svg: svg);
    final grounded =
        svg.covered || svg.paper(Theme.of(context).brightness) != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth;
        final wanted = svg.fixedSize
            ? math.max(_minWidth, svg.size.width)
            : room;
        final width = math.min(
          math.min(wanted, room),
          _maxHeight * svg.size.aspectRatio,
        );
        return SizedBox(
          width: width,
          height: width / svg.size.aspectRatio,
          child: NativePictureButton(
            key: const ValueKey('message-picture'),
            picture: picture,
            child: grounded
                ? ClipRRect(
                    borderRadius: BubbleCorners.of(context),
                    child: drawing,
                  )
                : _PictureCard(child: drawing),
          ),
        );
      },
    );
  }
}

/// The card of a picture that has no ground of its own.
class _PictureCard extends StatelessWidget {
  const _PictureCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Container(
      padding: MessagePictures._inset,
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: BubbleCorners.of(context),
        border: Border.all(color: colors['line.default']),
      ),
      child: child,
    );
  }
}
