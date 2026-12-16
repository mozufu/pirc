import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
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
    if (!update.offer.ready) {
      // As for the Gateway's update (P54): inside the waiting period, after
      // an extra confirmation that shows the release's age.
      final hours = ref
          .read(clockProvider)()
          .toUtc()
          .difference(update.offer.publishedAt)
          .inHours;
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('app-update-confirm'),
          title: Text(l10n.appUpdateConfirmTitle),
          content: Text(
            l10n.updateSheetConfirmBody(hours, update.offer.waitHours),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              key: const Key('app-update-confirm-yes'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.appUpdateAction),
            ),
          ],
        ),
      );
      if (sure != true) return;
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
        return ListTile(
          key: const Key('app-update-downloading'),
          leading: const Icon(Icons.downloading),
          title: Text(l10n.appUpdateDownloading(version)),
          subtitle: Padding(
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
        return ListTile(
          key: const Key('app-update-allow'),
          leading: const Icon(Icons.shield_outlined),
          title: Text(l10n.appUpdateAllowTitle),
          subtitle: Column(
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
        return ListTile(
          key: const Key('app-update-installing'),
          leading: const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          title: Text(l10n.appUpdateInstalling),
          subtitle: Text(l10n.appUpdateInstallingBody),
        );
      case AppUpdatePhase.failed:
        return ListTile(
          key: const Key('app-update-failed'),
          leading: const Icon(Icons.error_outline),
          title: Text(_problem(l10n, run.problem ?? AppUpdateProblem.failed)),
          subtitle: Padding(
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
        return ListTile(
          key: const Key('app-update'),
          enabled: installAllowed,
          leading: const Icon(Icons.system_update),
          title: Text(l10n.appUpdateDetail(version, _size(update.asset.size))),
          subtitle: installAllowed ? null : Text(l10n.appUpdateCheckFirst),
          trailing: FilledButton(
            key: const Key('app-update-start'),
            onPressed: installAllowed ? () => unawaited(_start(update)) : null,
            child: Text(l10n.appUpdateAction),
          ),
        );
    }
  }
}
