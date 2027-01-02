import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../platform/files.dart';
import 'file_destinations.dart';
import 'saves.dart';

/// Saves [item] on this device. While it is on its way the button shows how
/// far it is and ends it.
class SaveButton extends ConsumerWidget {
  const SaveButton({super.key, required this.item});

  final SaveItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final job = ref.watch(savesProvider.select((jobs) => jobs[item.key]));
    if (job != null) {
      final progress = job.progress;
      return Semantics(
        value: progress == null ? null : '${(progress * 100).floor()}%',
        child: IconButton(
          tooltip: l10n.saveCancel(item.name),
          onPressed: () => ref.read(savesProvider.notifier).cancel(item.key),
          icon: SizedBox.square(
            dimension: PircSize.iconBar,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (progress == null)
                  const PircProgress(size: PircProgressSize.block)
                else
                  CustomPaint(
                    size: const Size.square(PircSize.iconBar),
                    painter: _ProgressPainter(
                      progress,
                      track: colors['line.default'],
                      done: colors['accent.default'],
                    ),
                  ),
                Icon(LucideIcons.x, size: 10, color: colors['text.secondary']),
              ],
            ),
          ),
        ),
      );
    }
    final places =
        ref.watch(fileDestinationsProvider)?.places ??
        const [SavePlace.document];
    if (places.length == 1) {
      return IconButton(
        tooltip: l10n.saveNamed(item.name),
        icon: Icon(
          LucideIcons.download,
          size: PircSize.iconBar,
          color: colors['text.secondary'],
        ),
        onPressed: () => _save(context, ref, places.single),
      );
    }
    return PircActionMenu<SavePlace>(
      icon: LucideIcons.download,
      tooltip: l10n.saveNamed(item.name),
      items: [
        for (final place in places)
          PircSelectOption(
            value: place,
            label: switch (place) {
              SavePlace.downloads => l10n.saveToDownloads,
              SavePlace.document => l10n.saveToPlace,
              SavePlace.share => l10n.share,
            },
            icon: switch (place) {
              SavePlace.downloads => LucideIcons.download,
              SavePlace.document => LucideIcons.folderOpen,
              SavePlace.share => LucideIcons.share2,
            },
          ),
      ],
      onSelected: (place) => _save(context, ref, place),
    );
  }

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    SavePlace place,
  ) async {
    final l10n = AppLocalizations.of(context);
    // The page may be gone when a long save ends.
    final toast = PircToastScope.maybeOf(context);
    final result = await ref.read(savesProvider.notifier).save(item, place);
    if (result == null || result.cancelled) return;
    final error = result.error;
    final said = error == null
        ? switch (result.name) {
            final name? => l10n.saveDone(name),
            null => null,
          }
        : error.isEmpty
        ? l10n.saveFailedHere(item.name)
        : [
            l10n.saveFailed(item.name, error),
            if (result.errorId case final id?) l10n.requestIdLabel(id),
          ].join('\n');
    if (said == null) return;
    toast?.show(
      PircToastData(
        message: said,
        visibleFor: error == null
            ? PircToast.visibleFor
            : const Duration(seconds: 6),
      ),
    );
  }
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter(this.progress, {required this.track, required this.done});

  final double progress;
  final Color track;
  final Color done;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = PircSize.progressStrokeWidth
      ..strokeCap = StrokeCap.round;
    final rect = (Offset.zero & size).deflate(PircSize.progressStrokeWidth / 2);
    canvas
      ..drawOval(rect, paint..color = track)
      ..drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        paint..color = done,
      );
  }

  @override
  bool shouldRepaint(_ProgressPainter old) =>
      progress != old.progress || track != old.track || done != old.done;
}
