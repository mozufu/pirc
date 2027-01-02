import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../composer/attachment_strip.dart';
import '../composer/image_viewer.dart';
import '../connection/data.dart';
import '../format.dart';
import 'save_button.dart';
import 'saves.dart';

/// A file of a conversation and where it is kept: of Chat at the Gateway, of
/// Work on its host.
@immutable
class PlacedFile {
  const PlacedFile.chat(String this.thread, this.file) : session = null;
  const PlacedFile.work(String this.session, this.file) : thread = null;

  final String? thread;
  final String? session;
  final SharedFile file;

  SaveItem get save => thread != null
      ? SaveItem.chat(thread!, file.id, name: file.name)
      : SaveItem.sent(session!, file.id, name: file.name);

  (String, Map<String, String>) get _address => thread != null
      ? TransfersApi.threadFile(thread!, file.id)
      : TransfersApi.sentFile(session!, file.id);

  @override
  bool operator ==(Object other) =>
      other is PlacedFile &&
      other.thread == thread &&
      other.session == session &&
      other.file.id == file.id;

  @override
  int get hashCode => Object.hash(thread, session, file.id);
}

/// Pictures read lately, so that scrolling back does not read them again. They
/// stay in memory and end with the sign-in.
class _Pictures {
  static const _most = 48 * 1024 * 1024;

  final _kept = <PlacedFile, Uint8List>{};
  int _size = 0;

  Uint8List? operator [](PlacedFile file) {
    final bytes = _kept.remove(file);
    if (bytes != null) _kept[file] = bytes;
    return bytes;
  }

  void keep(PlacedFile file, Uint8List bytes) {
    if (bytes.length > _most ~/ 2 || _kept.containsKey(file)) return;
    _kept[file] = bytes;
    _size += bytes.length;
    while (_size > _most) {
      _size -= _kept.remove(_kept.keys.first)!.length;
    }
  }
}

final _picturesProvider = Provider<_Pictures>((ref) {
  ref.watch(snapshotIdentityProvider);
  return _Pictures();
});

/// The content of a picture.
final sharedPictureProvider = FutureProvider.autoDispose
    .family<Uint8List, PlacedFile>((ref, placed) async {
      final pictures = ref.watch(_picturesProvider);
      if (pictures[placed] case final known?) return known;
      final cancel = TransferCancel();
      ref.onDispose(cancel.cancel);
      final bytes = BytesBuilder(copy: false);
      await TransfersApi(requireApi(ref)).download(
        placed._address,
        cancel: cancel,
        write: (part) async => bytes.add(part),
      );
      final read = bytes.takeBytes();
      pictures.keep(placed, read);
      return read;
    }, retry: (_, _) => null);

/// The files of one message: the pictures together, as in a chat app, and a
/// card for every other file.
class SharedPictures extends StatelessWidget {
  const SharedPictures({
    super.key,
    required this.files,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(PircRadius.bubble),
    ),
  });

  /// Pictures only ([SharedFile.isPicture]).
  final List<PlacedFile> files;
  final BorderRadius borderRadius;

  static const _maxHeight = 320.0;

  /// A tiny picture still is one that can be seen and tapped.
  static const _minSide = 96.0;

  void _open(BuildContext context, int first) => showImageViewer(
    context,
    initial: first,
    images: [
      for (final placed in files)
        ViewerImage.drawn(
          id: placed,
          name: placed.file.name,
          builder: (_) => _Picture(placed: placed, whole: true),
        ),
    ],
    actions: [
      ViewerAction.control(
        (_, image) => SaveButton(
          key: const ValueKey('viewer-save'),
          item: (image.id as PlacedFile).save,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (files.length > 1) {
      return PircPictureAlbum(
        key: const ValueKey('shared-album'),
        count: files.length,
        borderRadius: borderRadius,
        labelOf: (index) => files[index].file.name,
        onOpen: (index) => _open(context, index),
        tileBuilder: (_, index) => _Picture(placed: files[index]),
      );
    }
    final placed = files.single;
    final ratio = placed.file.width! / placed.file.height!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth;
        var width = placed.file.width!.toDouble().clamp(_minSide, room);
        var height = width / ratio;
        if (height > _maxHeight) {
          height = _maxHeight;
          width = (height * ratio).clamp(_minSide, room);
        }
        height = height < _minSide ? _minSide : height;
        final colors = PircColorTokens.of(context);
        return Semantics(
          image: true,
          button: true,
          label: placed.file.name,
          excludeSemantics: true,
          onTap: () => _open(context, 0),
          child: Container(
            key: const ValueKey('shared-picture'),
            width: width,
            height: height,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: colors['surface.layer'],
              borderRadius: borderRadius,
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(color: colors['line.default']),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _Picture(placed: placed),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: () => _open(context, 0)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A picture as it arrives, over the whole of its place.
class _Picture extends ConsumerWidget {
  const _Picture({required this.placed, this.whole = false});

  final PlacedFile placed;

  /// On the whole screen: all of it, with nothing cut off.
  final bool whole;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final picture = ref.watch(sharedPictureProvider(placed));
    Widget unreadable() => Center(
      child: whole
          ? Text(
              l10n.imageUnreadable,
              style: Theme.of(context).textTheme.bodySmall,
            )
          : Icon(
              LucideIcons.imageOff,
              size: PircSize.iconBar,
              color: colors['text.muted'],
            ),
    );
    final bytes = picture.value;
    if (bytes == null) {
      if (picture.isLoading) {
        return const Center(child: PircProgress(size: PircProgressSize.block));
      }
      if (!whole) return unreadable();
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            unreadable(),
            TextButton(
              key: const ValueKey('picture-retry'),
              onPressed: () => ref.invalidate(sharedPictureProvider(placed)),
              child: Text(l10n.retry),
            ),
          ],
        ),
      );
    }
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return Image(
      image: whole
          ? ResizeImage(
              MemoryImage(bytes),
              width: 4096,
              height: 4096,
              policy: ResizeImagePolicy.fit,
            )
          : ThumbnailImage(bytes, Size.square(320 * ratio)),
      fit: whole ? BoxFit.contain : BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => unreadable(),
    );
  }
}

/// A file as a card: its name and size, and Save. One that was deleted keeps
/// its name.
class FileCard extends ConsumerWidget {
  const FileCard({
    super.key,
    required this.file,
    this.placed,
    this.borderRadius = const BorderRadius.all(Radius.circular(PircRadius.md)),
  });

  final SharedFile file;

  /// Where it can be saved from.
  final PlacedFile? placed;
  final BorderRadius borderRadius;

  /// As wide as a bubble of Chat.
  static const width = 282.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final placed = this.placed;
    final saves =
        placed != null &&
        !file.deleted &&
        ref.watch(
          knownCapabilitiesProvider.select(
            (c) =>
                (placed.thread != null
                    ? c?.takesChatFiles
                    : c?.takesLargeFiles) ??
                false,
          ),
        );
    final detail = file.deleted
        ? l10n.fileDeleted
        : switch (file.byteSize) {
            final size? => formatBytes(size),
            null => null,
          };
    return Container(
      constraints: const BoxConstraints(
        maxWidth: width,
        minHeight: PircSize.touchTargetPreferred,
      ),
      padding: const EdgeInsets.only(left: PircSpacing.stackMd),
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: borderRadius,
        border: Border.all(color: colors['line.default']),
      ),
      child: Row(
        children: [
          Icon(
            file.deleted ? LucideIcons.fileX : fileTypeIcon(file.mimeType),
            size: PircSize.avatarMd,
            color: colors[file.deleted ? 'text.muted' : 'text.secondary'],
          ),
          const SizedBox(width: PircSpacing.stackMd),
          Expanded(
            child: Semantics(
              label: [file.name, ?detail].join(', '),
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: PircSpacing.stackMd,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MiddleEllipsis(
                        file.name,
                        maxLines: 1,
                        style: (text.bodyMedium ?? const TextStyle()).copyWith(
                          color:
                              colors[file.deleted
                                  ? 'text.muted'
                                  : 'text.primary'],
                        ),
                      ),
                      if (detail != null)
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall?.copyWith(
                            color: colors['text.muted'],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (saves)
            SaveButton(item: placed.save)
          else
            const SizedBox(width: PircSpacing.stackMd),
        ],
      ),
    );
  }
}
