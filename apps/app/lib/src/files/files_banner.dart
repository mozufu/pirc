import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../connection/storage.dart';

const filesLocation = '/settings/files';

/// How much the files of Chat take; null where the Gateway does not say.
final fileSpaceProvider = FutureProvider.autoDispose<FileSpace?>((ref) async {
  final lists = ref.watch(
    knownCapabilitiesProvider.select((c) => c?.listsFiles ?? false),
  );
  if (!lists) return null;
  watchHint(ref, 'threads_changed');
  return FilesApi(requireApi(ref)).space();
}, retry: (_, _) => null);

/// The level the user hid the banner for, on this device.
class HiddenFileLevel extends Notifier<int> {
  @override
  int build() =>
      ref.read(sharedPreferencesProvider).getInt(PrefKeys.hiddenFileLevel) ?? 0;

  void hide(int level) {
    if (level == state) return;
    state = level;
    unawaited(
      ref
          .read(sharedPreferencesProvider)
          .setInt(PrefKeys.hiddenFileLevel, level),
    );
  }
}

final hiddenFileLevelProvider = NotifierProvider<HiddenFileLevel, int>(
  HiddenFileLevel.new,
);

/// Says on the Chat tab that the space for files is nearly used up (P91),
/// once at 80% and once at 95%.
class FilesBanner extends ConsumerWidget {
  const FilesBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // With room again, the next time is told again.
    ref.listen(fileSpaceProvider, (_, next) {
      final level = next.value?.level;
      if (level != null && level < ref.read(hiddenFileLevelProvider)) {
        ref.read(hiddenFileLevelProvider.notifier).hide(level);
      }
    });
    final space = ref.watch(fileSpaceProvider).value;
    final hidden = ref.watch(hiddenFileLevelProvider);
    return PircStatusBannerSlot(
      child: space == null || space.level <= hidden
          ? null
          : PircStatusBanner(
              key: const ValueKey('files-banner'),
              kind: PircStatusBannerKind.warning,
              icon: const Icon(LucideIcons.hardDrive),
              title: l10n.filesSpaceLevel(space.level),
              detail: l10n.filesSpaceNothingRemoved,
              actions: [
                TextButton(
                  key: const ValueKey('files-banner-open'),
                  onPressed: () => context.push(filesLocation),
                  child: Text(l10n.filesShowAll),
                ),
              ],
              onDismiss: () =>
                  ref.read(hiddenFileLevelProvider.notifier).hide(space.level),
              dismissTooltip: l10n.close,
              dismissKey: const ValueKey('files-banner-hide'),
            ),
    );
  }
}
