import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../platform/shell_worker.dart';
import '../platform/web_page.dart';

/// How long Reload waits for a new build's files. They are about 30 MB, which
/// takes minutes on a slow link; a browser itself gives an installing worker
/// about five minutes, so this is past that.
const reloadTimeLimit = Duration(minutes: 6);

/// How long a downloaded build may take to take over. It only has to delete
/// the old build's cache; past this it is not going to (a worker of a build
/// from before Reload asked it to, after a rollback).
const takeOverTimeLimit = Duration(seconds: 30);

/// Why Reload did not start the new build.
enum ReloadFailure { offline, download, timedOut, takeOver }

/// Where Reload stands.
@immutable
class ReloadState {
  const ReloadState({this.busy = false, this.failure});

  /// The new build is on its way, and the page reloads when it is there.
  final bool busy;
  final ReloadFailure? failure;
}

/// Reload of the Web build, for every place that offers it. A plain reload
/// would keep the old build: its worker answers from its cache while a page of
/// that build is open, and the new build's worker waits. So this asks the
/// server for the new worker, waits until it has the files, tells it to take
/// over and reloads once it has. With no worker, or none waiting, it reloads
/// at once.
class WebReload extends Notifier<ReloadState> {
  var _attempt = 0;

  @override
  ReloadState build() => const ReloadState();

  Future<void> reload() async {
    final page = ref.read(webPageProvider);
    if (page == null || state.busy) return;
    final workers = ref.read(shellWorkerProvider);
    if (workers == null) return page.reload();
    final attempt = ++_attempt;
    bool current() => ref.mounted && attempt == _attempt;
    state = const ReloadState(busy: true);
    ReloadFailure? failure;
    try {
      failure = await _newBuild(workers, current).timeout(reloadTimeLimit);
    } on TimeoutException {
      failure = ReloadFailure.timedOut;
    } on Object {
      // The browser refused one of these calls: reload, as without a worker.
      failure = null;
    }
    if (!current()) return;
    // What timed out goes on waiting but does nothing more.
    _attempt++;
    if (failure == null) {
      // Stays busy: the page is going away.
      page.reload();
    } else {
      state = ReloadState(failure: failure);
    }
  }

  /// Brings the newest build in charge. Null when the page can be reloaded.
  Future<ReloadFailure?> _newBuild(
    ShellWorker workers,
    bool Function() current,
  ) async {
    final registration = await workers.registration();
    // Nothing answers from a cache, so a reload reads the server.
    if (registration == null || !registration.hasActive) return null;

    BuildWorker? newer() => [
      registration.installing,
      registration.waiting,
    ].nonNulls.where((w) => w.state != BuildWorkerState.redundant).firstOrNull;

    try {
      await registration.update();
    } on Object {
      if (newer() == null) {
        // Offline a reload would only show this build again. Otherwise the
        // reload is what reaches whatever answered in place of the worker
        // file, such as the proxy's sign-in page.
        return workers.online ? null : ReloadFailure.offline;
      }
    }

    var worker = newer();
    while (worker != null && current()) {
      switch (worker.state) {
        case BuildWorkerState.installing:
          await worker.leaves(BuildWorkerState.installing);
        case BuildWorkerState.installed:
          worker.takeOver();
          try {
            await worker
                .leaves(BuildWorkerState.installed)
                .timeout(takeOverTimeLimit);
          } on TimeoutException {
            return ReloadFailure.takeOver;
          }
        case BuildWorkerState.activating:
          await worker.leaves(BuildWorkerState.activating);
        case BuildWorkerState.activated:
          return null;
        case BuildWorkerState.redundant:
          // A newer build replaced it, or its download failed.
          worker = newer();
          if (worker == null) return ReloadFailure.download;
      }
    }
    return null;
  }
}

final webReloadProvider = NotifierProvider<WebReload, ReloadState>(
  WebReload.new,
);

/// The words for [failure], shown beside the Reload button.
String reloadFailureText(AppLocalizations l10n, ReloadFailure failure) =>
    switch (failure) {
      ReloadFailure.offline => l10n.reloadOffline,
      ReloadFailure.download => l10n.reloadDownloadFailed,
      ReloadFailure.timedOut => l10n.reloadTimedOut,
      ReloadFailure.takeOver => l10n.reloadTakeOverFailed,
    };

/// The **Reload** button: progress while the new build comes, and **Try
/// again** after a failure.
class ReloadButton extends ConsumerWidget {
  const ReloadButton({super.key, required this.builder});

  /// The button of this place around [onPressed] and [child].
  final Widget Function(VoidCallback? onPressed, Widget child) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(webReloadProvider);
    if (state.busy) {
      return builder(
        null,
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: PircSpacing.stackSm,
          children: [
            const PircProgress(),
            Flexible(child: Text(l10n.reloadWorking)),
          ],
        ),
      );
    }
    return builder(
      () => unawaited(ref.read(webReloadProvider.notifier).reload()),
      Text(state.failure == null ? l10n.updatesReload : l10n.retry),
    );
  }
}
