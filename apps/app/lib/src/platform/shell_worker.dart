import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'shell_worker_stub.dart'
    if (dart.library.js_interop) 'shell_worker_web.dart';

/// Where a service worker stands (`ServiceWorker.state`).
enum BuildWorkerState {
  installing,
  installed,
  activating,
  activated,
  redundant,
}

/// The app-shell service worker of one build (web/sw.js).
abstract interface class BuildWorker {
  BuildWorkerState get state;

  /// Completes once [state] is no longer [from].
  Future<void> leaves(BuildWorkerState from);

  /// Tells an installed worker to take over now. It never does by itself
  /// while pages of the build before it are open.
  void takeOver();
}

/// This origin's registration of the app-shell worker.
abstract interface class ShellRegistration {
  /// Whether a worker serves this origin already, from its own cache.
  bool get hasActive;

  /// The worker of a newer build that is still fetching its files.
  BuildWorker? get installing;

  /// The worker of a newer build that waits to take over.
  BuildWorker? get waiting;

  /// Asks the server for the worker file again. Throws when it cannot.
  Future<void> update();
}

/// The service worker of the Web build, as the app uses it. Null outside the
/// Web build and in a browser without service workers.
abstract interface class ShellWorker {
  /// Null when this page has no worker registered.
  Future<ShellRegistration?> registration();

  /// False when the browser knows it has no network.
  bool get online;
}

final shellWorkerProvider = Provider<ShellWorker?>(
  (ref) => browserShellWorker(),
);

/// For tests: a registration whose workers the test moves along.
class FakeShellWorker implements ShellWorker {
  FakeShellWorker({this.found});

  /// What [registration] finds.
  FakeShellRegistration? found;

  @override
  bool online = true;

  @override
  Future<ShellRegistration?> registration() async => found;
}

class FakeShellRegistration implements ShellRegistration {
  FakeShellRegistration({this.hasActive = true});

  @override
  bool hasActive;

  @override
  FakeBuildWorker? installing;

  @override
  FakeBuildWorker? waiting;

  var updates = 0;

  /// What an update check does: find a worker, fail, or neither.
  Future<void> Function()? onUpdate;

  @override
  Future<void> update() async {
    updates++;
    await onUpdate?.call();
  }
}

class FakeBuildWorker implements BuildWorker {
  FakeBuildWorker([this._state = BuildWorkerState.installing]);

  BuildWorkerState _state;
  final _changes = StreamController<void>.broadcast(sync: true);
  var takeOvers = 0;

  /// What the worker does when asked to take over.
  void Function()? onTakeOver;

  @override
  BuildWorkerState get state => _state;

  set state(BuildWorkerState value) {
    _state = value;
    _changes.add(null);
  }

  @override
  Future<void> leaves(BuildWorkerState from) async {
    while (state == from) {
      await _changes.stream.first;
    }
  }

  @override
  void takeOver() {
    takeOvers++;
    onTakeOver?.call();
  }
}
