import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connection/connection.dart';
import '../platform/shell_worker.dart';
import '../platform/web_page.dart';

/// How often an open page asks whether a newer build was published.
const _askEvery = Duration(hours: 1);

/// Whether a newer build of the Web app waits to take over this page. The
/// browser asks for one only when a page is opened, so an open page asks too:
/// each hour, when it comes back, and when the Gateway changed. When a tab
/// has the newer build take over, every other tab reloads into it.
final newBuildProvider = NotifierProvider<NewBuild, bool>(NewBuild.new);

class NewBuild extends Notifier<bool> with WidgetsBindingObserver {
  @override
  bool build() {
    final workers = ref.watch(shellWorkerProvider);
    final page = ref.watch(webPageProvider);
    if (workers == null || page == null) return false;
    final waits = workers.waits.listen((_) => state = true);
    final takenOver = workers.takenOver.listen((_) => page.reload());
    final timer = Timer.periodic(_askEvery, (_) => unawaited(_ask()));
    WidgetsBinding.instance.addObserver(this);
    ref.listen(
      connectionProvider.select(
        (status) => status.connection?.capabilities.serverVersion,
      ),
      (previous, next) {
        if (previous != null && next != null) unawaited(_ask());
      },
    );
    ref.onDispose(() {
      unawaited(waits.cancel());
      unawaited(takenOver.cancel());
      timer.cancel();
      WidgetsBinding.instance.removeObserver(this);
    });
    unawaited(_look());
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_ask());
  }

  /// A build that was already waiting when the page opened.
  Future<void> _look() async {
    try {
      final found = await ref.read(shellWorkerProvider)?.registration();
      if (ref.mounted && found != null && found.hasActive) {
        if (found.waiting != null) state = true;
      }
    } on Object {
      // The browser refused: nothing to offer.
    }
  }

  Future<void> _ask() async {
    try {
      final found = await ref.read(shellWorkerProvider)?.registration();
      await found?.update();
    } on Object {
      // Offline, or refused: the next time asks again.
    }
  }
}
