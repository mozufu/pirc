// Reload of the Web build (lib/src/updates/web_reload.dart): the new build's
// service worker is waited for and told to take over, and the page reloads once.
// A fake registration stands in for the browser's (web/sw.js is tested by
// scripts/test/web-sw.test.ts).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/shell_worker.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_app/src/updates/web_reload.dart';

typedef _Harness = ({
  FakeWebPage page,
  FakeShellWorker shell,
  ProviderContainer container,
});

_Harness _harness(FakeShellRegistration? registration) {
  final page = FakeWebPage();
  final shell = FakeShellWorker(found: registration);
  final container = ProviderContainer(
    overrides: [
      webPageProvider.overrideWithValue(page),
      shellWorkerProvider.overrideWithValue(shell),
    ],
  );
  addTearDown(container.dispose);
  return (page: page, shell: shell, container: container);
}

extension on _Harness {
  void press() =>
      unawaited(container.read(webReloadProvider.notifier).reload());
  bool get busy => container.read(webReloadProvider).busy;
  ReloadFailure? get failure => container.read(webReloadProvider).failure;
}

/// A worker that takes over as a browser's does: at once, when asked.
FakeBuildWorker _obeys([BuildWorkerState state = BuildWorkerState.installed]) {
  final worker = FakeBuildWorker(state);
  worker.onTakeOver = () => worker.state = BuildWorkerState.activating;
  return worker;
}

void main() {
  testWidgets('reloads at once where there is no worker', (tester) async {
    for (final registration in [
      null,
      // Still installing for the first time: nothing answers from a cache.
      FakeShellRegistration(hasActive: false)..installing = FakeBuildWorker(),
    ]) {
      final h = _harness(registration);
      h.press();
      await tester.pump();
      expect(h.page.reloads, 1);
      expect(registration?.updates ?? 0, 0);
    }
  });

  testWidgets('reloads once when the server has no other build', (
    tester,
  ) async {
    final registration = FakeShellRegistration();
    final h = _harness(registration);
    h.press();
    await tester.pump();
    expect(registration.updates, 1);
    expect(h.page.reloads, 1);
    // The page is going away: a second press does nothing.
    h.press();
    await tester.pump();
    expect(h.page.reloads, 1);
    expect(h.busy, isTrue);
  });

  testWidgets('tells the waiting worker to take over, then reloads once', (
    tester,
  ) async {
    final worker = FakeBuildWorker(BuildWorkerState.installed);
    final h = _harness(FakeShellRegistration()..waiting = worker);
    h.press();
    await tester.pump();
    expect(worker.takeOvers, 1);
    expect(h.page.reloads, 0);
    worker.state = BuildWorkerState.activating;
    await tester.pump();
    expect(h.page.reloads, 0);
    worker.state = BuildWorkerState.activated;
    await tester.pump();
    expect(h.page.reloads, 1);
    expect(worker.takeOvers, 1);
  });

  testWidgets('waits for a worker that is still installing', (tester) async {
    final worker = _obeys(BuildWorkerState.installing);
    final registration = FakeShellRegistration();
    registration.onUpdate = () async => registration.installing = worker;
    final h = _harness(registration);
    h.press();
    await tester.pump(const Duration(minutes: 4));
    expect(h.busy, isTrue);
    expect(worker.takeOvers, 0);
    // Pressed again meanwhile: nothing more is asked.
    h.press();
    await tester.pump();
    expect(registration.updates, 1);
    registration
      ..installing = null
      ..waiting = worker;
    worker.state = BuildWorkerState.installed;
    await tester.pump();
    worker.state = BuildWorkerState.activated;
    await tester.pump();
    expect(worker.takeOvers, 1);
    expect(h.page.reloads, 1);
  });

  testWidgets('says that a download failed, and tries again', (tester) async {
    final first = FakeBuildWorker();
    final registration = FakeShellRegistration()..installing = first;
    final h = _harness(registration);
    h.press();
    await tester.pump();
    // The browser drops the registration's reference a moment later.
    first.state = BuildWorkerState.redundant;
    await tester.pump();
    expect(h.failure, ReloadFailure.download);
    expect(h.busy, isFalse);
    expect(h.page.reloads, 0);

    final second = _obeys(BuildWorkerState.installed);
    registration
      ..installing = null
      ..waiting = second;
    h.press();
    await tester.pump();
    expect(h.failure, isNull);
    second.state = BuildWorkerState.activated;
    await tester.pump();
    expect(h.page.reloads, 1);
  });

  testWidgets('follows the build that replaces the one it waited for', (
    tester,
  ) async {
    final older = FakeBuildWorker(BuildWorkerState.installed);
    final newer = _obeys(BuildWorkerState.installing);
    final registration = FakeShellRegistration()..waiting = older;
    older.onTakeOver = () {
      registration.installing = newer;
      older.state = BuildWorkerState.redundant;
    };
    final h = _harness(registration);
    h.press();
    await tester.pump();
    expect(h.failure, isNull);
    newer.state = BuildWorkerState.installed;
    await tester.pump();
    newer.state = BuildWorkerState.activated;
    await tester.pump();
    expect(newer.takeOvers, 1);
    expect(h.page.reloads, 1);
  });

  testWidgets('gives up after its time limit, and then does nothing more', (
    tester,
  ) async {
    final worker = _obeys(BuildWorkerState.installing);
    final h = _harness(FakeShellRegistration()..installing = worker);
    h.press();
    await tester.pump(reloadTimeLimit);
    expect(h.failure, ReloadFailure.timedOut);
    expect(h.busy, isFalse);
    // The download finishing later neither takes over nor reloads.
    worker.state = BuildWorkerState.installed;
    await tester.pump();
    expect(worker.takeOvers, 0);
    expect(h.page.reloads, 0);
    // Trying again uses what has arrived.
    h.press();
    await tester.pump();
    worker.state = BuildWorkerState.activated;
    await tester.pump();
    expect(h.page.reloads, 1);
  });

  testWidgets('says so when the worker does not take over', (tester) async {
    // A build from before Reload asked for it (after a rollback) ignores it.
    final worker = FakeBuildWorker(BuildWorkerState.installed);
    final h = _harness(FakeShellRegistration()..waiting = worker);
    h.press();
    await tester.pump(takeOverTimeLimit);
    expect(h.failure, ReloadFailure.takeOver);
    expect(h.page.reloads, 0);
  });

  group('an update check that fails', () {
    Future<void> fail() async => throw StateError('no network');

    testWidgets('says that there is no network', (tester) async {
      final h = _harness(FakeShellRegistration()..onUpdate = fail);
      h.shell.online = false;
      h.press();
      await tester.pump();
      expect(h.failure, ReloadFailure.offline);
      expect(h.page.reloads, 0);
    });

    testWidgets('reloads otherwise, which can reach a sign-in page', (
      tester,
    ) async {
      final h = _harness(FakeShellRegistration()..onUpdate = fail);
      h.press();
      await tester.pump();
      expect(h.page.reloads, 1);
    });

    testWidgets('still starts a build that already waits', (tester) async {
      final worker = _obeys();
      final h = _harness(
        FakeShellRegistration()
          ..waiting = worker
          ..onUpdate = fail,
      );
      h.shell.online = false;
      h.press();
      await tester.pump();
      worker.state = BuildWorkerState.activated;
      await tester.pump();
      expect(h.page.reloads, 1);
    });
  });
}
