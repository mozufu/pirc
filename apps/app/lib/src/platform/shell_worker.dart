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

  /// The targets of notifications clicked while this window is open, as the
  /// JSON `NotificationOpen.parse` reads.
  Stream<String> get opens;

  /// Tells the worker the language the app shows (`en` or `zh-TW`); it keeps
  /// it and words notifications in it.
  Future<void> tellLanguage(String language);

  /// Has the worker store these files of the build that the page already
  /// loaded.
  Future<void> keep(List<String> paths);

  /// A newer build's worker has its files and waits.
  Stream<void> get waits;

  /// Another worker took over this page: a tab asked the newer build to.
  Stream<void> get takenOver;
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

  final _opens = StreamController<String>.broadcast();

  /// What the app told the worker, in order.
  final languages = <String>[];

  /// The files the page asked the worker to store.
  final kept = <String>{};

  @override
  Future<void> keep(List<String> paths) async => kept.addAll(paths);

  final _waits = StreamController<void>.broadcast(sync: true);
  final _takenOver = StreamController<void>.broadcast(sync: true);

  @override
  Stream<void> get waits => _waits.stream;

  @override
  Stream<void> get takenOver => _takenOver.stream;

  /// A newer build's worker finished installing.
  void install() => _waits.add(null);

  /// The newer build took over.
  void takeOver() => _takenOver.add(null);

  /// A click on a notification, as the worker posts it.
  void open(String target) => _opens.add(target);

  @override
  Stream<String> get opens => _opens.stream;

  @override
  Future<void> tellLanguage(String language) async => languages.add(language);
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
