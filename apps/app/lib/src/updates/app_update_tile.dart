import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../settings/settings_widgets.dart';
import 'app_update.dart';
import 'updates.dart';

/// **Update the app** in Settings → About and updates (P70): Android only,
/// shown while the Gateway's report offers a release with an APK newer than
/// this app. It downloads the APK from the GitHub release, checks it against
/// the release file and hands it to Android's installer. Nothing shows where
/// the app cannot install itself (Web, macOS, the Tailscale build).
class AppUpdateTile extends ConsumerStatefulWidget {
  const AppUpdateTile({super.key});

  @override
  ConsumerState<AppUpdateTile> createState() => _AppUpdateTileState();
}

class _AppUpdateTileState extends ConsumerState<AppUpdateTile> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from the system's "Install unknown apps" setting.
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          unawaited(ref.read(appUpdateControllerProvider.notifier).returned()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// "12.3 MB".
  static String _size(int bytes) =>
      '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  Future<void> _start(AppUpdate update) async {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(appUpdateControllerProvider.notifier);
    final now = ref.read(clockProvider)();
    if (!update.ready(now)) {
      // As for the Gateway's update (P54): inside the waiting period, after
      // an extra confirmation that shows the release's age.
      final hours = now.toUtc().difference(update.publishedAt).inHours;
      final sure = await showPircConfirmSheet(
        context,
        key: const Key('app-update-confirm'),
        title: l10n.appUpdateConfirmTitle,
        message: l10n.updateSheetConfirmBody(hours, update.waitHours),
        cancelLabel: l10n.cancel,
        confirmLabel: l10n.appUpdateAction,
        confirmKey: const Key('app-update-confirm-yes'),
      );
      if (!sure) return;
    }
    await controller.start(update);
  }

  String _problem(AppLocalizations l10n, AppUpdateProblem problem) =>
      switch (problem) {
        AppUpdateProblem.network => l10n.appUpdateProblemNetwork,
        AppUpdateProblem.http => l10n.appUpdateProblemHttp,
        AppUpdateProblem.tooLarge => l10n.appUpdateProblemTooLarge,
        AppUpdateProblem.mismatch => l10n.appUpdateProblemMismatch,
        AppUpdateProblem.foreignHost => l10n.appUpdateProblemForeignHost,
        AppUpdateProblem.storage => l10n.appUpdateProblemStorage,
        AppUpdateProblem.invalid => l10n.appUpdateProblemInvalid,
        AppUpdateProblem.signature => l10n.appUpdateProblemSignature,
        AppUpdateProblem.incompatible => l10n.appUpdateProblemIncompatible,
        AppUpdateProblem.failed => l10n.appUpdateProblemFailed,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final offered = ref.watch(appUpdateProvider);
    // Without an offer there is nothing to show unless a run is going on.
    if (offered == null && !ref.watch(appUpdateControllerProvider.exists)) {
      return const SizedBox.shrink();
    }
    final run = ref.watch(appUpdateControllerProvider);
    // A run in progress stays on screen even if a new report no longer offers it.
    final update = run.update ?? offered;
    if (update == null) return const SizedBox.shrink();
    final controller = ref.read(appUpdateControllerProvider.notifier);
    final version = update.version.text;
    final installAllowed =
        ref.watch(updatesProvider).value?.check.installAllowed ?? false;
    switch (run.phase) {
      case AppUpdatePhase.downloading:
        return GroupedRow(
          key: const Key('app-update-downloading'),
          leading: const SettingsLeadingIcon(LucideIcons.download),
          title: l10n.appUpdateDownloading(version),
          subtitleWidget: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    key: const Key('app-update-progress'),
                    value: run.received == 0 ? null : run.progress,
                  ),
                ),
                Text(l10n.appUpdatePercent((run.progress * 100).floor())),
              ],
            ),
          ),
          trailing: TextButton(
            key: const Key('app-update-cancel'),
            onPressed: controller.cancel,
            child: Text(l10n.cancel),
          ),
        );
      case AppUpdatePhase.needsPermission:
        return GroupedRow(
          key: const Key('app-update-allow'),
          leading: const SettingsLeadingIcon(LucideIcons.shield),
          title: l10n.appUpdateAllowTitle,
          subtitleWidget: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(l10n.appUpdateAllowBody),
              FilledButton(
                key: const Key('app-update-open-settings'),
                onPressed: () => unawaited(controller.openInstallSettings()),
                child: Text(l10n.appUpdateOpenSettings),
              ),
            ],
          ),
        );
      case AppUpdatePhase.installing:
        return GroupedRow(
          key: const Key('app-update-installing'),
          leading: const PircProgress(size: PircProgressSize.block),
          title: l10n.appUpdateInstalling,
          subtitle: l10n.appUpdateInstallingBody,
          wrapSubtitle: true,
        );
      case AppUpdatePhase.failed:
        return GroupedRow(
          key: const Key('app-update-failed'),
          leading: const SettingsLeadingIcon(LucideIcons.circleAlert),
          title: _problem(l10n, run.problem ?? AppUpdateProblem.failed),
          subtitleWidget: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              children: [
                if (run.problem != AppUpdateProblem.signature &&
                    run.problem != AppUpdateProblem.incompatible)
                  FilledButton(
                    key: const Key('app-update-retry'),
                    onPressed: () => unawaited(_start(update)),
                    child: Text(l10n.appUpdateTryAgain),
                  ),
                TextButton(
                  key: const Key('app-update-dismiss'),
                  onPressed: controller.dismiss,
                  child: Text(l10n.close),
                ),
              ],
            ),
          ),
        );
      case AppUpdatePhase.idle:
        return GroupedRow(
          key: const Key('app-update'),
          enabled: installAllowed,
          leading: const SettingsLeadingIcon(LucideIcons.download),
          title: l10n.appUpdateDetail(version, _size(update.asset.size)),
          subtitle: installAllowed ? null : l10n.appUpdateCheckFirst,
          wrapSubtitle: true,
          trailing: FilledButton(
            key: const Key('app-update-start'),
            onPressed: installAllowed ? () => unawaited(_start(update)) : null,
            child: Text(l10n.appUpdateAction),
          ),
        );
    }
  }
}
