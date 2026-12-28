import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'shell_worker.dart';

ShellWorker? browserShellWorker() =>
    // Not there on plain HTTP and in some private windows.
    (web.window.navigator as JSObject).has('serviceWorker')
    ? _BrowserShellWorker()
    : null;

class _BrowserShellWorker implements ShellWorker {
  _BrowserShellWorker() {
    final container = web.window.navigator.serviceWorker;
    container.addEventListener('message', _receive.toJS);
    // A listener added this way gets nothing before this.
    container.startMessages();
    // A first visit gets its first worker: that is no new build.
    var controller = container.controller;
    container.addEventListener(
      'controllerchange',
      ((web.Event _) {
        final had = controller;
        controller = container.controller;
        if (had != null) _takenOver.add(null);
      }).toJS,
    );
    unawaited(_watch());
  }

  @override
  Future<void> keep(List<String> paths) async {
    final registration = await web.window.navigator.serviceWorker.ready.toDart;
    registration.active?.postMessage(
      {'type': 'pirc:keep', 'paths': paths}.jsify(),
    );
  }

  final _waits = StreamController<void>.broadcast();
  final _takenOver = StreamController<void>.broadcast();

  /// Tells when a worker installed beside the one in charge.
  Future<void> _watch() async {
    final container = web.window.navigator.serviceWorker;
    final registration = await container.ready.toDart;
    void follow(web.ServiceWorker? worker) {
      worker?.addEventListener(
        'statechange',
        ((web.Event _) {
          if (worker.state == 'installed') _waits.add(null);
        }).toJS,
      );
    }

    follow(registration.installing);
    registration.addEventListener(
      'updatefound',
      ((web.Event _) => follow(registration.installing)).toJS,
    );
  }

  @override
  Stream<void> get waits => _waits.stream;

  @override
  Stream<void> get takenOver => _takenOver.stream;

  final _opens = StreamController<String>.broadcast();

  /// The messages of web/sw.js.
  void _receive(web.MessageEvent event) {
    final data = event.data?.dartify();
    if (data is! Map) return;
    if (data['type'] case 'pirc:open') {
      if (data['target'] case final String target) _opens.add(target);
    } else if (data['type'] case 'pirc:where') {
      // The router's location: the worker cannot see hash routes by itself.
      final hash = web.window.location.hash;
      event.ports.toDart.firstOrNull?.postMessage(
        {'location': hash.startsWith('#') ? hash.substring(1) : hash}.jsify(),
      );
    }
  }

  @override
  Stream<String> get opens => _opens.stream;

  @override
  Future<void> tellLanguage(String language) async {
    // Waits for a worker on a first visit; never ends without one.
    final registration = await web.window.navigator.serviceWorker.ready.toDart;
    registration.active?.postMessage(
      {'type': 'pirc:language', 'language': language}.jsify(),
    );
  }

  @override
  bool get online => web.window.navigator.onLine;

  @override
  Future<ShellRegistration?> registration() async {
    final found = await web.window.navigator.serviceWorker
        .getRegistration()
        .toDart;
    return found == null ? null : _Registration(found);
  }
}

class _Registration implements ShellRegistration {
  _Registration(this._registration);

  final web.ServiceWorkerRegistration _registration;

  static BuildWorker? _of(web.ServiceWorker? worker) =>
      worker == null ? null : _Worker(worker);

  @override
  bool get hasActive => _registration.active != null;

  @override
  BuildWorker? get installing => _of(_registration.installing);

  @override
  BuildWorker? get waiting => _of(_registration.waiting);

  /// The check `registration.update()` makes, asked for by registering the
  /// same script again with another `updateViaCache`. Chrome queues `update()`
  /// as a best-effort task, which the turning progress ring of Reload holds
  /// back for about a minute in a browser that draws without a GPU; a
  /// registration is not queued that way. The next load's registration
  /// (web/flutter_bootstrap.js) sets the default back.
  @override
  Future<void> update() async {
    final newest =
        _registration.installing ??
        _registration.waiting ??
        _registration.active;
    // Gone meanwhile (site data cleared): there is nothing to ask about.
    if (newest == null) return;
    await web.window.navigator.serviceWorker
        .register(
          newest.scriptURL.toJS,
          web.RegistrationOptions(
            scope: _registration.scope,
            updateViaCache: _registration.updateViaCache == 'none'
                ? 'imports'
                : 'none',
          ),
        )
        .toDart;
  }
}

class _Worker implements BuildWorker {
  _Worker(this._worker);

  final web.ServiceWorker _worker;

  @override
  BuildWorkerState get state =>
      // `parsed` comes before `installing`.
      BuildWorkerState.values.asNameMap()[_worker.state] ??
      BuildWorkerState.installing;

  @override
  Future<void> leaves(BuildWorkerState from) {
    final left = Completer<void>();
    late final JSFunction listener;
    void check() {
      if (left.isCompleted || state == from) return;
      _worker.removeEventListener('statechange', listener);
      left.complete();
    }

    listener = ((web.Event _) => check()).toJS;
    _worker.addEventListener('statechange', listener);
    check();
    return left.future;
  }

  @override
  void takeOver() =>
      // The message web/sw.js calls `skipWaiting` for.
      _worker.postMessage({'type': 'pirc:take-over'}.jsify());
}
